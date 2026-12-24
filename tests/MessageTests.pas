{ Tests of chains and batches of jobs, and of notifications }
unit MessageTests;

{$mode delphi}{$H+}

interface

procedure TestChains;
procedure TestBatches;
procedure TestNotifications;

implementation

uses
  SysUtils, Testing, Paravel.Support, Paravel.Database, Paravel.Model, Paravel.Application,
  Paravel.Queue, Paravel.Mail, Paravel.HttpClient, Paravel.Notifications;

type
  TStep = class(TJob)
  private
    FName: string;
  public
    procedure Handle; override;
    function UniqueId: string; override;
  published
    property Name: string read FName write FName;
  end;

  TPerson = class;
  TPerson = class(TModel<TPerson>)
  private
    FId: Int64;
    FName, FEmail: string;
  protected
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Email: string read FEmail write FEmail;
  end;

  TPaid = class(TNotification)
  public
    Amount: Integer;
    Ways: TStringArray;
  protected
    function Via(const Receiver: TData): TStringArray; override;
    function ToMail(const Receiver: TData): TMailable; override;
    function ToDatabase(const Receiver: TData): TData; override;
    function ToSlack(const Receiver: TData): TSlackMessage; override;
    function ToChannel(const Channel: string; const Receiver: TData): TData; override;
    function RouteFor(const Channel: string; const Receiver: TData): TData; override;
    function ShouldSend(const Channel: string; const Receiver: TData): Boolean; override;
  end;

  TMessageTables = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

var
  Done: string;

class procedure TPerson.Define(Model: TModelInfo);
begin
  Model.Table('people');
  Model.Fillable(['name', 'email']);
end;

procedure TMessageTables.Up;
begin
  Queue.CreateBatchTable;
  Notify.CreateTable;
  with Schema.CreateTable('people') do
  begin
    Id;
    Str('name');
    Str('email');
  end;
end;

procedure TMessageTables.Down;
begin
  Schema.DropIfExists('people');
  Notify.DropTable;
  Queue.DropBatchTable;
end;

procedure TStep.Handle;
var
  Mine: TBatch;
begin
  Done := Done + Name;
  Mine := Batch;
  if Mine <> nil then
    Done := Done + '(' + IntToStr(Mine.Progress) + ')';
  if Cause <> '' then
    Done := Done + '[' + Cause + ']';
  Done := Done + ' ';
  if Name = 'more' then
    Mine.Add([Self.ClassType.Create as TStep]);
  if Name = 'broken' then
    raise EParavel.Create('Broken.');
end;

{ All the same, which must not matter }
function TStep.UniqueId: string;
begin
  Result := 'step';
end;

function Step(const Name: string; const QueueName: string = ''): TStep;
begin
  Result := TStep.Create;
  Result.Name := Name;
  Result.QueueName := QueueName;
end;

function Work: string;
var
  Options: TWorkOptions;
begin
  Done := '';
  Options := DefaultWork;
  Options.StopWhenEmpty := True;
  WorkQueue(Options);
  Result := Trim(Done);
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

procedure TestChains;
var
  Scope: TScope;
  Raised: Boolean;
  Transaction: ITransaction;
begin
  RegisterMigration('2026_01_01_000004_create_message_tables', TMessageTables);
  RunMigrations;
  Scope := TScope.Create;
  try
    Table('failed_jobs').Delete;
    SetEnv('QUEUE_CONNECTION', 'sync');
    Done := '';
    Queue.Chain([Step('a'), Step('b'), Step('c')]);
    CheckEquals('a b c', Trim(Done), 'at once');
    Done := '';
    Raised := False;
    try
      Queue.Chain([Step('a'), Step('broken'), Step('c')], Step('sorry'));
    except
      on E: EParavel do Raised := E.Message = 'Broken.';
    end;
    Check(Raised, 'the error comes out');
    CheckEquals('a broken sorry[EParavel: Broken.]', Trim(Done), 'the rest is left out');

    SetEnv('QUEUE_CONNECTION', 'database');
    Queue.Chain([Step('a'), Step('b'), Step('c')]);
    CheckEquals(1, Queue.Size, 'only the first one waits');
    CheckEquals('a b c', Work, 'by the worker');
    Queue.Chain([Step('a'), Step('b', 'other'), Step('c')]);
    CheckEquals('a', Work, 'the next is in another queue');
    CheckEquals(1, Queue.Size('other'), 'where it waits');
    Table('jobs').Delete;
    Transaction := DB.Transaction;
    Queue.Chain([Step('a'), Step('b')]);
    Transaction.Rollback;
    CheckEquals('', Work, 'undone with the transaction');

    Queue.Chain([Step('a'), Step('broken'), Step('c')], Step('sorry'));
    CheckEquals('a broken sorry[EParavel: Broken.]', Work, 'an error');
    CheckEquals(1, Table('failed_jobs').Count, 'one has failed');
    { What was wrong is right now. }
    Table('failed_jobs').Update(['payload', StringReplace(
      DB.Select('select `payload` from `failed_jobs`')[0]['payload'].AsString, '"broken"', '"mended"',
      [rfReplaceAll])]);
    Command('queue:retry', ['all']);
    CheckEquals('mended c', Work, 'the chain goes on');
    Table('failed_jobs').Delete;
    Queue.Fake;
    Queue.Chain([Step('a'), Step('b')]);
    CheckEquals('["TStep"]', ToJson(Queue.Pushed.At(0)['chain']), 'faked');
    Queue.StopFaking;
  finally
    SetEnv('QUEUE_CONNECTION', 'sync');
    Scope.Free;
  end;
end;

procedure TestBatches;
var
  Scope: TScope;
  Batch: TBatch;
  Id: string;
begin
  Scope := TScope.Create;
  try
    SetEnv('QUEUE_CONNECTION', 'database');
    Batch := Queue.Batch([Step('a'), Step('b')]).Named('Two').OnSuccess(Step('good'))
      .OnFailure(Step('bad')).OnFinish(Step('end')).Dispatch;
    CheckEquals('Two 2 2 0', Format('%s %d %d %d', [Batch.Name, Batch.Total, Batch.Pending,
      Batch.Progress]), 'a new one');
    CheckEquals('a(0) b(50) good(100) end(100)', Work, 'all of it');
    Batch.Refresh;
    Check(Batch.IsFinished and not Batch.IsCancelled and (Batch.Progress = 100), 'finished');
    CheckEquals('100', TData(Batch)['progress'].AsString, 'for a view');

    Batch := Queue.Batch([Step('broken'), Step('b')]).OnSuccess(Step('good'))
      .OnFailure(Step('bad')).OnFinish(Step('end')).Dispatch;
    CheckEquals('broken(0) b(50) bad(100)[EParavel: Broken.] end(100)', Work, 'with an error');
    Batch.Refresh;
    Check(Batch.IsFinished and Batch.IsCancelled, 'cancelled by the error');
    CheckEquals(1, Batch.Failed, 'one has failed');
    Table('failed_jobs').Update(['payload', StringReplace(
      DB.Select('select `payload` from `failed_jobs`')[0]['payload'].AsString, '"broken"', '"mended"',
      [rfReplaceAll])]);
    Command('queue:retry', ['--batch=' + Batch.Id]);
    CheckEquals('mended(50) good(100)', Work, 'a success after all, but only one end');

    Batch := Queue.Batch([Step('broken'), Step('b')]).AllowFailures.OnQueue('default').Dispatch;
    Work;
    Batch.Refresh;
    Check(Batch.IsFinished and not Batch.IsCancelled, 'errors are allowed');
    Batch := Queue.Batch([Step('more')]).OnSuccess(Step('good')).Dispatch;
    CheckEquals('more(0) (50) good(100)', Work, 'a job adds another one');
    Batch := Queue.Batch([Step('a')]).Dispatch;
    Batch.Cancel;
    Check(Queue.FindBatch(Batch.Id).IsCancelled, 'cancelled');
    Work;
    Check(Queue.FindBatch('nothing') = nil, 'no such batch');

    Done := '';
    Batch := Queue.Batch([]).OnSuccess(Step('good')).Dispatch;
    Check(Batch.IsFinished, 'an empty one is finished');
    CheckEquals('good(100)', Work, 'and is a success');
    Done := '';
    Id := Queue.Batch([Step('a'), Step('broken'), Step('c')]).OnConnection('sync')
      .OnFinish(Step('end', '')).Dispatch.Id;
    CheckEquals('a(0) broken(33) c(66)', Trim(Done), 'at once, in spite of an error');
    CheckEquals('end(100)', Work, 'the end is in its own queue');
    Check(Queue.FindBatch(Id).IsFinished, 'it is finished');
    Command('queue:prune-batches', ['--hours=1']);
    Check(Queue.FindBatch(Id) <> nil, 'not old enough');
    Table('job_batches').Update(['finished_at', 1]);
    Command('queue:prune-batches', []);
    Check(Queue.FindBatch(Id) = nil, 'deleted');
    Queue.Fake;
    Queue.Batch([Step('a'), Step('b')]).Named('Faked').Dispatch;
    CheckEquals('Faked', Queue.Pushed.At(1)['batch'].AsString, 'a fake batch');
    Queue.StopFaking;
  finally
    Table('failed_jobs').Delete;
    SetEnv('QUEUE_CONNECTION', 'sync');
    Scope.Free;
  end;
end;

{ Notifications }

function TPaid.Via(const Receiver: TData): TStringArray;
begin
  Result := Ways;
end;

function TPaid.ToMail(const Receiver: TData): TMailable;
begin
  Result := MailLines.Title('Paid').Greeting('Hello').Line('We got ' + IntToStr(Amount) + ' < 100.')
    .Action('Show', 'https://example.com/?a=1&b=2').Line('Bye');
end;

function TPaid.ToDatabase(const Receiver: TData): TData;
begin
  Result := Pairs(['amount', Amount]);
end;

function TPaid.ToSlack(const Receiver: TData): TSlackMessage;
begin
  Result := SlackMessage.Text('Paid').Section('*Paid*').Fields(['Amount', IntToStr(Amount)])
    .Button('Show', 'https://example.com');
end;

function TPaid.ToChannel(const Channel: string; const Receiver: TData): TData;
begin
  Result := 'paid ' + IntToStr(Amount);
end;

function TPaid.RouteFor(const Channel: string; const Receiver: TData): TData;
begin
  Result := inherited RouteFor(Channel, Receiver);
  if (Channel = 'pager') and Result.IsNull then
    Result := '010';
end;

function TPaid.ShouldSend(const Channel: string; const Receiver: TData): Boolean;
begin
  Result := Amount > 0;
end;

function Paid(Amount: Integer; const Ways: TStringArray): TPaid;
begin
  Result := TPaid.Create;
  Result.Amount := Amount;
  Result.Ways := Ways;
end;

procedure Pager(const Address, Content: TData);
begin
  Done := Done + Address.AsString + ':' + Content.AsString + ';';
end;

procedure TestNotifications;
var
  Scope: TScope;
  Kim, Lee: TPerson;
  Notes: TNotes;
  Item: TData;
  Raised: Boolean;
begin
  Scope := TScope.Create;
  try
    Kim := TPerson.CreateFrom(['name', 'Kim', 'email', 'kim@example.com']);
    Lee := TPerson.CreateFrom(['name', 'Lee', 'email', 'lee@example.com']);
    Mail.Fake;
    Notify.Send(Kim, Paid(5, ['mail', 'database']));
    CheckEquals(1, Mail.Sent.Count, 'one mail');
    Item := Mail.Sent.At(0);
    CheckEquals('Paid kim@example.com', Item['subject'].AsString + ' ' +
      Item['to'].At(0).AsString, 'to whom');
    CheckHas('We got 5 &lt; 100.', Item['html'].AsString, 'a line');
    CheckHas('href="https://example.com/?a=1&amp;b=2"', Item['html'].AsString, 'the button');
    CheckHas('Show: https://example.com/?a=1&b=2', Item['plain'].AsString, 'without HTML');
    Check(Pos('Bye', Item['html'].AsString) > Pos('href', Item['html'].AsString), 'after it');

    Notify.Send(TPerson.Query.Get, Paid(6, ['database']));
    Notes := Notify.ListOf(Kim);
    CheckEquals(2, Length(Notes), 'the rows of one user');
    CheckEquals(6, Notes[0].Data['amount'].AsInteger, 'the newest first');
    CheckEquals('TPaid', Notes[0].Kind, 'its class');
    CheckEquals(2, Notify.CountUnread(Kim), 'nothing is read');
    Notes[0].MarkAsRead;
    CheckEquals(1, Length(Notify.UnreadOf(Kim)), 'one is read');
    Check(Notify.Find(Kim, Notes[0].Id).IsRead, 'found again');
    Check(Notify.Find(Lee, Notes[0].Id) = nil, 'not for somebody else');
    CheckEquals('6', TData(Notes[0])['data']['amount'].AsString, 'for a view');
    Notes[0].MarkAsUnread;
    Notify.MarkAllAsRead(Kim);
    CheckEquals('0 1', Format('%d %d', [Notify.CountUnread(Kim), Notify.CountUnread(Lee)]),
      'all of one user');
    Notes[0].Delete;
    CheckEquals(1, Length(Notify.ListOf(Kim)), 'deleted');
    Notify.Send(Kim, Paid(0, ['database']));
    CheckEquals(1, Length(Notify.ListOf(Kim)), 'it should not be sent');

    { Slack }
    Http.Fake('https://hooks.slack.com/*', 'ok');
    Http.Fake('https://slack.com/*', Pairs(['ok', False, 'error', 'channel_not_found']));
    SetEnv('SLACK_WEBHOOK_URL', 'https://hooks.slack.com/services/x');
    Notify.Send(Kim, Paid(7, ['slack']));
    CheckHas('"blocks":[{"type":"section"', Http.Recorded.At(0)['body'].AsString, 'the blocks');
    SetEnv('SLACK_BOT_TOKEN', 'xoxb-1');
    Raised := False;
    try
      Notify.Route(['slack', '#sales'], Paid(7, ['slack', 'mail']));
    except
      on E: EParavel do Raised := Pos('channel_not_found', E.Message) > 0;
    end;
    Check(Raised, 'an error that comes with 200');
    CheckHas('"channel":"#sales"', Http.Recorded.At(1)['body'].AsString, 'the channel');
    Http.StopFaking;
    Notify.Route(['mail', 'max@example.com'], Paid(8, ['slack', 'mail']));
    CheckEquals('max@example.com', Mail.Sent.At(1)['to'].At(0).AsString, 'without an account');

    { In the queue }
    SetEnv('QUEUE_CONNECTION', 'database');
    Done := '';
    Notify.Queue(Lee, Paid(9, ['pager', 'database']));
    CheckEquals(2, Queue.Size, 'one job for each way');
    CheckEquals(1, Notify.CountUnread(Lee), 'nothing has come');
    CheckEquals('010:paid 9;', Work, 'a channel of the program');
    CheckEquals(2, Notify.CountUnread(Lee), 'the row has come');

    Notify.Fake;
    Notify.Later(5, Kim, Paid(1, ['mail', 'database']));
    CheckEquals('person:' + Kim.Key.AsString, Notify.Sent.At(1)['to'].AsString, 'a fake');
    CheckEquals(0, Queue.Size, 'nothing was sent');
    Notify.StopFaking;
  finally
    Mail.StopFaking;
    Http.StopFaking;
    SetEnv('QUEUE_CONNECTION', 'sync');
    Scope.Free;
  end;
end;

initialization
  RegisterJob(TStep);
  RegisterChannel('pager', Pager);
end.
