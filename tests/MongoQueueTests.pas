{ The queue connection mongodb, with TEST_MONGODB=mongodb://... The tests delete the database
  paravel_test there. }
unit MongoQueueTests;

{$mode delphi}{$H+}

interface

procedure TestMongoQueue;

implementation

uses
  SysUtils, Classes, Testing, Paravel.Support, Paravel.Model, Paravel.Database, Paravel.Mongo,
  Paravel.Queue, Paravel.MongoQueue, Paravel.Application;

type
  { Writes its Text down }
  TNoteJob = class(TJob)
  private
    FText: string;
  public
    procedure Handle; override;
    procedure Failed(const Error: string); override;
    function Backoff(Attempt: Integer): Integer; override;
    function UniqueId: string; override;
  published
    property Text: string read FText write FText;
  end;

  TWorker = class(TThread)
  protected
    procedure Execute; override;
  public
    Count: Integer;
    Error: string;
  end;

const
  Many = 200;

var
  Notes: string;
  Times: array[0..Many - 1] of Integer;

procedure TNoteJob.Handle;
begin
  if StartsWith('number ', Text) then
  begin
    InterlockedIncrement(Times[StrToInt(Copy(Text, 8, MaxInt))]);
    Exit;
  end;
  if Text = 'broken' then
    raise EParavel.Create('It is broken.');
  if (Text = 'released') and (Attempts = 1) then
  begin
    Release;
    Exit;
  end;
  Notes := Notes + Text;
  if Cause <> '' then
    Notes := Notes + '[' + Cause + ']';
  Notes := Notes + ' ';
end;

procedure TNoteJob.Failed(const Error: string);
begin
  Notes := Notes + 'failed ';
end;

function TNoteJob.Backoff(Attempt: Integer): Integer;
begin
  Result := 100;
end;

function TNoteJob.UniqueId: string;
begin
  Result := '';
  if StartsWith('only', Text) then
    Result := Text;
end;

function Note(const Text: string; const QueueName: string = ''): TNoteJob;
begin
  Result := TNoteJob.Create;
  Result.Text := Text;
  Result.QueueName := QueueName;
end;

function Work(const Queues: string = 'default'; Tries: Integer = 1): string;
var
  Options: TWorkOptions;
begin
  Notes := '';
  Options := DefaultWork;
  Options.Queues := Queues;
  Options.Tries := Tries;
  Options.StopWhenEmpty := True;
  WorkQueue(Options);
  Result := Trim(Notes);
end;

procedure TWorker.Execute;
var
  Scope: TScope;
  Options: TWorkOptions;
begin
  Scope := TScope.Create;
  try
    try
      Options := DefaultWork;
      Options.StopWhenEmpty := True;
      Options.Timeout := 0;
      Count := WorkQueue(Options);
    except
      on E: Exception do Error := E.Message;
    end;
  finally
    Scope.Free;
  end;
end;

procedure Command(const Name: string; const Args: TStringArray);
begin
  Application.Quiet := True;
  try
    Application.RunCommand(Name, Args);
  finally
    Application.Quiet := False;
  end;
end;

function ErrorOf(const Name, Arg: string): string;
begin
  Result := '';
  try
    Command(Name, [Arg]);
  except
    on E: EParavel do Result := E.Message;
  end;
end;

function Jobs: IMongoQuery;
begin
  Result := Mongo.Collection('jobs');
end;

function FailedJobs: IMongoQuery;
begin
  Result := Mongo.Collection('failed_jobs');
end;

procedure TestJobs;
begin
  Queue.Push(Note('a'));
  Queue.Push(Note('b'));
  CheckEquals(2, Queue.Size, 'they wait');
  CheckEquals(2, Queue.Size('default', 'mongodb'), 'Size of a connection');
  Check(Jobs.Indexes.Count >= 4, 'the indexes are made');
  CheckEquals('a b', Work, 'in their order');
  CheckEquals(0, Queue.Size, 'and they are gone');
  Queue.PushOn('low', Note('c'));
  Queue.PushOn('high', Note('d'));
  CheckEquals('', Work, 'another queue');
  CheckEquals('d c', Work('high,low'), 'the first queue comes first');
  Queue.Later(60, Note('e'));
  CheckEquals('', Work, 'one that has to wait');
  Jobs.Update(['available_at', 1]);
  CheckEquals('e', Work, 'after its time');
  Queue.Push(Note('released'));
  CheckEquals('released', Work('default', 2), 'released by itself');

  Queue.Push(Note('only this'));
  Queue.Push(Note('only this'));
  Queue.Push(Note('only that'));
  CheckEquals('only this only that', Work, 'no doubles');
  Queue.Push(Note('only this'));
  CheckEquals('only this', Work, 'and later again');

  { Documents of another program }
  Jobs.Insert(Pairs(['queue', 'default', 'payload', '{}', 'attempts', 0, 'reserved_at', TData.Null,
    'available_at', 1]));
  FailedJobs.Insert(Pairs(['queue', 'default', 'payload', '{}', 'uuid', 'x']));
  Queue.Push(Note('mine'));
  CheckEquals(1, Queue.Size, 'they do not count');
  CheckEquals('mine', Work, 'they are left alone');
  Queue.Push(Note('broken'));
  Work;
  Command('queue:clear', []);
  Command('queue:forget', ['all']);
  CheckEquals(1, Jobs.Count, 'not cleared');
  CheckEquals(1, FailedJobs.Count, 'not forgotten');
  Jobs.Delete;
  FailedJobs.Delete;
end;

procedure TestFailures;
var
  Job: TNoteJob;
  Id: string;
begin
  Queue.Push(Note('broken'));
  Queue.Push(Note('after'));
  CheckEquals('', StringReplace(Work('default', 2), 'after', '', []), 'the first try');
  CheckEquals(1, Queue.Size, 'it waits for the second');
  CheckEquals(0, FailedJobs.Count, 'it has not failed yet');
  Jobs.Update(['available_at', 1]);
  CheckEquals('failed', Work('default', 2), 'the second try');
  CheckEquals(0, Queue.Size, 'it is gone');
  CheckEquals('EParavel: It is broken.', FailedJobs.First['exception'].AsString, 'written down');
  Check(not FailedJobs.First['failed_at'].IsNull, 'with the time');

  Command('queue:failed', []);
  Id := FailedJobs.First['_id'].AsString;
  CheckHas('There is no such job', ErrorOf('queue:retry', '5'), 'not an id');
  CheckHas('There is no such job', ErrorOf('queue:retry', '000000000000000000000000'), 'another id');
  Command('queue:retry', [Id]);
  CheckEquals(0, FailedJobs.Count, 'retry takes it away');
  CheckEquals(1, Queue.Size, 'and it waits again');
  CheckEquals('failed', Work, 'broken as before');
  Command('queue:retry', ['all']);
  CheckEquals(1, Queue.Size, 'retry all');
  Work;
  Command('queue:forget', [FailedJobs.First['_id'].AsString]);
  CheckEquals(0, FailedJobs.Count, 'forgotten');
  Queue.Push(Note('a'));
  Command('queue:clear', ['--queue=other']);
  CheckEquals(1, Queue.Size, 'another queue is cleared');
  Command('queue:clear', []);
  CheckEquals(0, Queue.Size, 'cleared');

  { The other store, by its name }
  SetEnv('QUEUE_CONNECTION', 'sync');
  Job := Note('broken');
  Job.Connection := 'mongodb';
  Queue.Push(Job);
  Command('queue:work', ['--connection=mongodb', '--stop-when-empty']);
  CheckEquals(1, FailedJobs.Count, 'the connection of a job and of a worker');
  Command('queue:forget', ['all', '--connection=mongodb']);
  CheckEquals(0, FailedJobs.Count, 'and of the commands');
  SetEnv('QUEUE_CONNECTION', 'mongodb');
end;

{ Every place where a worker can die }
procedure TestDeadWorkers;
begin
  { In the job }
  Queue.Push(Note('lost'));
  Jobs.Update(['reserved_at', 1, 'attempts', 1]);
  CheckEquals('lost', Work('default', 2), 'another worker takes it');
  Queue.Push(Note('lost'));
  Jobs.Update(['reserved_at', 1, 'attempts', 1]);
  CheckEquals('failed', Work, 'it was the last try');
  CheckHas('too many times', FailedJobs.First['exception'].AsString, 'the reason');
  FailedJobs.Delete;

  { After the mark of a job that was done }
  Queue.Chain([Note('a'), Note('b')]);
  Jobs.Update(['reserved_at', 1, 'attempts', 1, 'ended_at', 1, 'error', '']);
  CheckEquals('b', Work, 'the chain goes on, and nothing is done twice');
  CheckEquals(0, Jobs.Count, 'nothing is left');

  { After the mark of a job that failed }
  Queue.Chain([Note('a'), Note('b')], Note('sorry'));
  Jobs.Update(['reserved_at', 1, 'attempts', 1, 'ended_at', 1, 'error', 'Broken.']);
  CheckEquals('sorry[Broken.]', Work, 'the job for a failure');
  CheckEquals(1, FailedJobs.Count, 'it is written down');

  { After the failure was written down. Then somebody wants another try. }
  Jobs.Insert(Pairs(['_id', FailedJobs.First['_id'], 'queue', 'default', 'job', 'TNoteJob', 'uuid',
    ParseJson(FailedJobs.First['payload'].AsString)['uuid'], 'payload', FailedJobs.First['payload'],
    'attempts', 1, 'reserved_at', 1, 'available_at', 1, 'ended_at', 1, 'error', 'Broken.']));
  CheckEquals('sorry[Broken.]', Work, 'the same once more');
  CheckEquals(1, FailedJobs.Count, 'only one failure');
  Jobs.Insert(Pairs(['_id', FailedJobs.First['_id'], 'queue', 'default', 'job', 'TNoteJob', 'uuid',
    ParseJson(FailedJobs.First['payload'].AsString)['uuid'], 'payload', FailedJobs.First['payload'],
    'attempts', 1, 'reserved_at', 1, 'available_at', 1, 'ended_at', 1, 'error', 'Broken.']));
  Command('queue:retry', ['all']);
  CheckEquals('a b', Work, 'the new try wins');
  CheckEquals(0, FailedJobs.Count, 'no failure is left');
end;

{ A worker that was too slow must not end the job of another one. }
procedure TestSlowWorker;
var
  Store: TQueueStore;
  First, Second: TReservedJob;
begin
  Store := FindQueueStore('mongodb');
  Queue.Chain([Note('a'), Note('b')]);
  Check(Store.Take('default', 90, First), 'taken');
  Check(not Store.Take('default', 90, Second), 'only once');
  Jobs.Update(['reserved_at', 1]);
  Check(Store.Take('default', 90, Second), 'after the time');
  CheckEquals(2, Second.Attempts, 'the next attempt');
  Check(Store.Finish(First, 'Too late.') = nil, 'the first one comes back');
  CheckEquals(0, FailedJobs.Count, 'nothing has failed');
  Store.PutBack(First, 0);
  Check(not Store.Take('default', 90, First), 'it is still taken');
  Store.Finish(Second, '');
  CheckEquals('b', Work, 'the second one says what comes next');
end;

procedure TestWorkers;
var
  Threads: array[0..7] of TWorker;
  I, Total, Wrong: Integer;
begin
  for I := 0 to Many - 1 do
    Queue.Push(Note('number ' + IntToStr(I)));
  for I := 0 to High(Threads) do
    Threads[I] := TWorker.Create(False);
  Total := 0;
  for I := 0 to High(Threads) do
  begin
    Threads[I].WaitFor;
    CheckEquals('', Threads[I].Error, 'a worker');
    Inc(Total, Threads[I].Count);
    Threads[I].Free;
  end;
  Wrong := 0;
  for I := 0 to Many - 1 do
    if Times[I] <> 1 then
      Inc(Wrong);
  CheckEquals(Many, Total, 'all of them together');
  CheckEquals(0, Wrong, 'every job is done once');
end;

procedure TestChains;
begin
  Queue.Chain([Note('a'), Note('b', 'other'), Note('c')]);
  CheckEquals(1, Queue.Size, 'only the first one waits');
  CheckEquals('a', Work, 'the second one is in another queue');
  CheckEquals('b c', Work('default,other'), 'a chain through two queues');
end;

procedure TestRefusals;
var
  Text: string;
begin
  Text := '';
  try
    Queue.Batch([Note('a')]).Dispatch;
  except
    on E: EParavel do Text := E.Message;
  end;
  CheckHas('A batch cannot have jobs in the queue connection mongodb', Text, 'a batch');
  CheckEquals(0, Queue.Size, 'nothing waits');
  SetEnv('QUEUE_CONNECTION', 'redis');
  Text := '';
  try
    Queue.Push(Note('a'));
  except
    on E: EParavel do Text := E.Message;
  end;
  CheckEquals('There is no queue connection "redis". It can be sync, null, database, mongodb.', Text,
    'an unknown connection');
end;

procedure TestMongoQueue;
var
  Uri: string;
  Scope: TScope;
begin
  Uri := GetEnvironmentVariable('TEST_MONGODB');
  if Uri = '' then Exit;
  Scope := TScope.Create;
  SetEnv('MONGODB_URI', Uri);
  SetEnv('MONGODB_DATABASE', 'paravel_test');
  SetEnv('QUEUE_CONNECTION', 'mongodb');
  try
    Mongo.Command(Pairs(['dropDatabase', 1]));
    TestJobs;
    TestFailures;
    TestDeadWorkers;
    TestSlowWorker;
    TestChains;
    TestWorkers;
    TestRefusals;
    Mongo.Command(Pairs(['dropDatabase', 1]));
  finally
    SetEnv('QUEUE_CONNECTION', 'sync');
    Scope.Free;
  end;
end;

initialization
  RegisterJob(TNoteJob);
end.
