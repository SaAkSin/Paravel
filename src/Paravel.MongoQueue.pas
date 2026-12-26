{ The queue connection mongodb, for Paravel.Queue. A program that has this unit in its uses clause
  can have QUEUE_CONNECTION=mongodb in .env. Then jobs wait in the collection jobs of
  Paravel.Mongo, and failed ones are in failed_jobs. The indexes are made when they are needed.

  It works with a single server too, and so there are no transactions. A job that has ended is
  marked, then what comes next is stored, and then the job is deleted. When a worker dies in
  between, the next one goes on from the mark. }
unit Paravel.MongoQueue;

{$mode delphi}{$H+}

interface

uses
  Paravel.Queue;

implementation

uses
  SysUtils, DateUtils, Paravel.Support, Paravel.Model, Paravel.Mongo, Paravel.Logging;

type
  TMongoStore = class(TQueueStore)
  private
    FHasIndexes: Boolean;
    function Jobs: IMongoQuery;
  public
    procedure Insert(const QueueName, Payload, UniqueKey: string; Delay: Integer); override;
    function Take(const QueueName: string; RetryAfter: Integer; out Job: TReservedJob): Boolean;
      override;
    procedure PutBack(const Job: TReservedJob; Seconds: Integer); override;
    function Finish(const Job: TReservedJob; const Error: string): TDataArray; override;
    function Size(const QueueName: string): Integer; override;
    function Clear(const QueueName: string): Integer; override;
    function Failures: TDataArray; override;
    function FindFailure(const Id: string): TDataArray; override;
    procedure Retry(const Failure: TData); override;
    procedure Forget(const Failure: TData); override;
  end;

function UnixNow: Int64;
begin
  Result := DateTimeToUnix(Now, False);
end;

function FailedJobs: IMongoQuery;
begin
  { Another program, such as one in Laravel, can have its own documents in the collection. }
  Result := Mongo.Collection('failed_jobs').WhereNotNull('job');
end;

{ Nothing happens when the same document is there. }
procedure InsertOnce(const Collection: string; const Document: TData);
begin
  try
    Mongo.Collection(Collection).Insert(Document);
  except
    on E: EMongo do
      if not E.IsDuplicate then raise;
  end;
end;

{ What Finish does after the mark. Every step can be done twice. }
function EndJob(const Document: TData): TDataArray;
var
  Payload: TData;
  Error: string;
begin
  Payload := ParseJson(Document['payload'].AsString);
  Error := Document['error'].AsString;
  if Error <> '' then
    InsertOnce('failed_jobs', Pairs(['_id', Document['_id'], 'connection', 'mongodb', 'queue',
      Document['queue'], 'job', Document['job'], 'payload', Document['payload'], 'exception', Error,
      'failed_at', Now]));
  Result := StoreFollowing(Payload, Error);
  Mongo.Collection('jobs').Where('_id', Document['_id']).DeleteOne;
end;

{ TMongoStore }

function TMongoStore.Jobs: IMongoQuery;
begin
  if not FHasIndexes then
  begin
    Result := Mongo.Collection('jobs');
    Result.CreateIndex(Pairs(['queue', 1, '_id', 1]));
    Result.CreateIndex(Pairs(['uuid', 1]), Pairs(['unique', True, 'sparse', True]));
    Result.CreateIndex(Pairs(['unique_key', 1]), Pairs(['unique', True, 'sparse', True]));
    FHasIndexes := True;
  end;
  Result := Mongo.Collection('jobs').WhereNotNull('job');
end;

procedure TMongoStore.Insert(const QueueName, Payload, UniqueKey: string; Delay: Integer);
var
  Data, Document: TData;
begin
  Data := ParseJson(Payload);
  { The uuid is that of the plan. A chain that goes on after its worker has died finds the job
    that is there already. }
  Document := Pairs(['queue', QueueName, 'job', Data['job'], 'uuid', Data['uuid'], 'payload', Payload,
    'attempts', 0, 'reserved_at', TData.Null, 'available_at', UnixNow + Delay, 'created_at',
    UnixNow]);
  if UniqueKey <> '' then
    Document['unique_key'] := UniqueKey;
  Jobs;
  InsertOnce('jobs', Document);
end;

function TMongoStore.Take(const QueueName: string; RetryAfter: Integer;
  out Job: TReservedJob): Boolean;
var
  Scope: TScope;
  Document: TData;
begin
  { A worker asks for years, and each document has an id that belongs to the scope. }
  Scope := TScope.Create;
  try
    repeat
      Document := Jobs.Where('queue', QueueName).Where('available_at', '<=', UnixNow)
        .Matching(ParseJson(Format('{"$or": [{"reserved_at": null}, {"reserved_at": {"$lte": %d}}]}',
        [UnixNow - RetryAfter]))).OrderBy('_id').FindAndUpdate(Pairs(['$set',
        Pairs(['reserved_at', UnixNow]), '$inc', Pairs(['attempts', 1])]));
      if Document.IsNull then Exit(False);
      if not Document.Has('ended_at') then Break;
      { Its worker died while it was in Finish. }
      try
        RunPlans(EndJob(Document));
      except
        on E: Exception do
          Logger.Error(Format('What comes after %s failed. %s: %s', [Document['job'].AsString,
            E.ClassName, E.Message]));
      end;
    until False;
    Job.Id := Document['_id'].AsString;
    Job.QueueName := QueueName;
    Job.Payload := Document['payload'].AsString;
    Job.Attempts := Document['attempts'].AsInteger;
    Result := True;
  finally
    Scope.Free;
  end;
end;

procedure TMongoStore.PutBack(const Job: TReservedJob; Seconds: Integer);
begin
  Jobs.Where('_id', Job.Id).Where('attempts', Job.Attempts).UpdateOne(Pairs(['reserved_at',
    TData.Null, 'available_at', UnixNow + Seconds]));
end;

function TMongoStore.Finish(const Job: TReservedJob; const Error: string): TDataArray;
var
  Document: TData;
begin
  { Another worker has it when the number of attempts is another one. }
  Document := Jobs.Where('_id', Job.Id).Where('attempts', Job.Attempts).FindAndUpdate(Pairs([
    'ended_at', UnixNow, 'reserved_at', UnixNow, 'error', Error]));
  Result := nil;
  if not Document.IsNull then
    Result := EndJob(Document);
end;

function TMongoStore.Size(const QueueName: string): Integer;
begin
  Result := Jobs.Where('queue', QueueName).Count;
end;

function TMongoStore.Clear(const QueueName: string): Integer;
begin
  Result := Jobs.Where('queue', QueueName).Delete;
end;

function Rows(const Query: IMongoQuery): TDataArray;
var
  Document: TData;
begin
  Result := nil;
  for Document in Query.OrderBy('_id').Cursor do
  begin
    Document['id'] := Document['_id'].AsString;
    Result := Concat(Result, [Document]);
  end;
end;

function TMongoStore.Failures: TDataArray;
begin
  Result := Rows(FailedJobs);
end;

function TMongoStore.FindFailure(const Id: string): TDataArray;
begin
  Result := Rows(FailedJobs.Where('_id', Id));
end;

procedure TMongoStore.Retry(const Failure: TData);
begin
  { It can still be there, with the mark. }
  Jobs.Where('uuid', ParseJson(Failure['payload'].AsString)['uuid']).WhereNotNull('ended_at').Delete;
  Insert(Failure['queue'].AsString, Failure['payload'].AsString, '', 0);
  Forget(Failure);
end;

procedure TMongoStore.Forget(const Failure: TData);
begin
  FailedJobs.Where('_id', Failure['id']).DeleteOne;
end;

initialization
  RegisterQueueStore('mongodb', TMongoStore.Create);
end.
