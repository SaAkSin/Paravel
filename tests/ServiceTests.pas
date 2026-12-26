{ Tests of the cache, the log, requests to other servers, the queue, events, mail, the schedule
  and of what Paravel.Accounts does }
unit ServiceTests;

{$mode delphi}{$H+}

interface

procedure TestCache;
procedure TestLog;
procedure TestHttp;
procedure TestQueue;
procedure TestMail;
procedure TestSchedule;
procedure TestAccounts;

implementation

uses
  {$ifdef UNIX}cthreads, BaseUnix,{$endif} Classes, SysUtils, DateUtils, ssockets, Testing,
  Paravel.Support, Paravel.Database, Paravel.Model, Paravel.Server, Paravel.Http, Paravel.Routing,
  Paravel.Crypto, Paravel.Auth, Paravel.Application, Paravel.Cache, Paravel.Logging,
  Paravel.HttpClient, Paravel.Queue, Paravel.Events, Paravel.Mail, Paravel.Schedule,
  Paravel.Accounts, Paravel.Testing;

{ Cache }

var
  Calls: Integer;

function Calculate(const Key: string): TData;
begin
  Inc(Calls);
  Result := Pairs(['key', Key, 'calls', Calls]);
end;

type
  TCounter = class(TThread)
  protected
    procedure Execute; override;
  end;

procedure TCounter.Execute;
var
  I: Integer;
begin
  for I := 1 to 50 do
    Cache.Increment('threads');
  DB.Disconnect;
end;

procedure TestStore(const Name: string);
var
  Lock, Other: ICacheLock;
  Threads: array[0..3] of TCounter;
  I: Integer;
  Owner: string;
  Late: Boolean;
begin
  SetEnv('CACHE_STORE', Name);
  Cache.Flush;
  Calls := 0;
  Check(Cache.Get('a').IsNull, Name + ': nothing at first');
  CheckEquals('x', Cache.Get('a', 'x').AsString, Name + ': the default');
  Cache.Put('a', '한글 '#10' text', 60);
  CheckEquals('한글 '#10' text', Cache.Get('a').AsString, Name + ': a text');
  Cache.Put('a', Pairs(['b', 5]));
  CheckEquals(5, Cache.Get('a')['b'].AsInteger, Name + ': a map in its place');
  Check(not Cache.Add('a', 1), Name + ': it is there');
  Check(Cache.Add('b', 1), Name + ': it is not there');
  CheckEquals(5, Cache.Pull('a')['b'].AsInteger, Name + ': pull');
  Check(not Cache.Has('a'), Name + ': and gone');
  Cache.Remember('r', 60, Calculate);
  CheckEquals(1, Cache.Remember('r', 60, Calculate)['calls'].AsInteger, Name + ': once');
  Check(Cache.Forget('r') and not Cache.Forget('r'), Name + ': forget');
  CheckEquals(2, Cache.RememberForever('r', Calculate)['calls'].AsInteger, Name + ': again');
  { A time that is over }
  Cache.Put('old', 1, -1);
  Check(not Cache.Has('old'), Name + ': over');
  Check(Cache.Add('old', 2, 60), Name + ': the place is free');
  Check(Cache.Touch('old', -1) and not Cache.Has('old'), Name + ': touch');
  Check(not Cache.Touch('old', 60), Name + ': too late for touch');
  Cache.Put('old', 1, -1);
  Cache.Prune;
  { Numbers, from several threads }
  CheckEquals(3, Cache.Increment('n', 3), Name + ': a new number');
  CheckEquals(2, Cache.Decrement('n'), Name + ': one less');
  for I := 0 to High(Threads) do
    Threads[I] := TCounter.Create(False);
  for I := 0 to High(Threads) do
  begin
    Threads[I].WaitFor;
    Threads[I].Free;
  end;
  CheckEquals(200, Cache.Get('threads').AsInteger, Name + ': no number is lost');
  { Locks }
  Lock := Cache.Lock('import', 60);
  Other := Cache.Lock('import', 60);
  Check(Lock.Get, Name + ': the lock');
  Check(not Other.Get, Name + ': it is taken');
  Check(not Other.Release, Name + ': nobody else can release it');
  Check(not Other.Get, Name + ': still taken');
  Late := False;
  try
    Other.Block(0);
  except
    on E: ELockTimeout do Late := True;
  end;
  Check(Late, Name + ': no time to wait');
  Check(Lock.Release and Other.Get, Name + ': the next one');
  Owner := Other.Keep;
  Other := nil;
  Check(not Lock.Get, Name + ': kept after the end');
  Check(Cache.RestoreLock('import', Owner).Release, Name + ': released by its owner');
  Lock.Get;
  Lock := nil;
  Check(Cache.Lock('import', 60).Get, Name + ': released at the end of the scope');
end;

type
  TCacheTables = class(TMigration)
  public
    procedure Up; override;
  end;

procedure TCacheTables.Up;
begin
  Cache.CreateTables;
  Queue.CreateTables;
  Password.CreateTable;
  with Schema.CreateTable('customers') do
  begin
    Id;
    Str('name');
    Str('email').Unique;
    Str('password');
    RememberToken;
    Timestamp('email_verified_at').Nullable;
  end;
end;

procedure TestCache;
var
  Scope: TScope;
begin
  RegisterMigration('2026_01_01_000002_create_service_tables', TCacheTables);
  RunMigrations;
  Scope := TScope.Create;
  try
    TestStore('memory');
    TestStore('file');
    TestStore('database');
    SetEnv('CACHE_STORE', 'memory');
  finally
    Scope.Free;
  end;
end;

{ Log }

procedure TestLog;
var
  Text, Daily: string;
begin
  Daily := BasePath('storage/logs/paravel-' + FormatDateTime('yyyy-mm-dd', Now) + '.log');
  DeleteFile(Daily);
  SaveText(BasePath('storage/logs/paravel-2020-01-01.log'), 'old');
  SetEnv('LOG_CHANNEL', 'daily');
  SetEnv('LOG_LEVEL', 'warning');
  SetEnv('LOG_DAILY_DAYS', '1');
  Logger.Info('not important');
  Logger.Share('request', 7);
  Logger.Error('broken', ['order', 5]);
  Logger.ClearShared;
  Logger.Warning('careful');
  Text := ReadFileText(Daily);
  Check(Pos('not important', Text) = 0, 'the level');
  CheckHas('error: broken {"request":7,"order":5}', Text, 'the context');
  CheckHas('warning: careful'#10, Text, 'without a context');
  Check(not FileExists(BasePath('storage/logs/paravel-2020-01-01.log')), 'old files are deleted');
  SetEnv('LOG_CHANNEL', 'null');
  SetEnv('LOG_LEVEL', '');
end;

{ Requests to other servers }

type
  TServerThread = class(TThread)
  protected
    procedure Execute; override;
  end;

var
  Server: TWebServer;
  Visits: Integer;

procedure AnswerVisit(Request: TServerRequest; Reply: TServerReply);
begin
  Reply.Status := 200;
  Reply.Headers['Content-Type'] := 'text/plain';
  if Request.Target = '/moved' then
  begin
    Reply.Status := 302;
    Reply.Headers['Location'] := '/after';
  end
  else if Request.Target = '/weak' then
  begin
    { Fails two times }
    Inc(Visits);
    if Visits < 3 then
      Reply.Status := 503;
    Reply.Body := IntToStr(Visits);
  end
  else if Request.Target = '/slow' then
    Sleep(1500)
  else if Request.Target = '/bad' then
  begin
    Reply.Status := 422;
    Reply.Body := '{"message":"no"}';
  end
  else
    Reply.Body := Request.Method + ' ' + Request.Target + #10 + Request.Headers['Content-Type'] +
      #10 + Request.Headers['Authorization'] + #10 + Request.Headers['X-Test'] + #10 + Request.Body;
end;

procedure TServerThread.Execute;
begin
  Server.Run;
end;

function ErrorOfCall(Kind: Integer): string;
begin
  Result := '';
  try
    case Kind of
      1: Http.Get('http://127.0.0.1:1/');
      3: Http.Get('file:///etc/passwd');
      4: Http.Get('http://a.test/').Throw;
      5: Http.Get('http://c.test/');
      6: Http.Get('http://b.test/');
      7: Http.WithHeader('X-Test', 'a'#10'b: c');
      8: Http.Pool.Add('GET', 'file:///etc/passwd').Add('GET', 'http://127.0.0.1:1/').Send;
      9: Http.Pool.Add('GET', 'http://127.0.0.1:1/').Send[0].Throw;
    end;
  except
    on E: Exception do
      Result := E.ClassName;
  end;
end;

{$ifdef UNIX}
{ The time that the processor has worked for this program, in hundredths of a second }
function WorkedTime: Int64;
var
  Times: TMS;
begin
  fpTimes(Times);
  Result := Int64(Times.tms_utime) + Times.tms_stime;
end;
{$endif}

procedure TestPool(const Base: string);
var
  Answers: THttpResponses;
  Started: QWord;
begin
  Started := GetTickCount64;
  Answers := Http.Pool.Add('GET', Base + '/slow').Add('GET', Base + '/slow')
    .Add('GET', Base + '/slow')
    .Add('POST', '/a', Http.BaseUrl(Base).WithToken('t').WithBody('text', 'text/plain'))
    .Add('GET', Base + '/bad').Add('GET', 'http://127.0.0.1:1/')
    .Add('GET', Base + '/slow', Http.Timeout(0.3)).Send;
  Check(GetTickCount64 - Started < 2900, 'a pool does not wait for one after the other');
  CheckEquals(7, Length(Answers), 'an answer for each');
  CheckEquals(200, Answers[2].Status, 'a slow one');
  CheckEquals('POST /a'#10'text/plain'#10'Bearer t'#10#10'text', Answers[3].Body, 'in their order');
  CheckEquals(422, Answers[4].Status, 'an error is an answer in a pool too');
  Check(Answers[5].Failed and not Answers[5].Successful, 'no server');
  CheckEquals(0, Answers[5].Status, 'no answer');
  CheckEquals(0, Answers[6].Status, 'too slow');
  CheckEquals('EParavel', ErrorOfCall(8), 'a wrong request');
  CheckEquals('EHttpConnection', ErrorOfCall(9), 'why there is no answer');
  CheckEquals(0, Length(Http.Pool.Send), 'nothing to do');
end;

procedure TestHttp;
var
  {$ifdef UNIX}
  Worked: Int64;
  {$endif}
  Thread: TServerThread;
  Base: string;
  Port: Integer;
  Answer: IHttpResponse;
  Answers: THttpResponses;
begin
  Server := TWebServer.Create(AnswerVisit);
  for Port := 18231 to 18260 do
    try
      Server.Listen('127.0.0.1', Port);
      Break;
    except
      on E: EServer do Continue;
    end;
  Base := 'http://127.0.0.1:' + IntToStr(Server.Port);
  Thread := TServerThread.Create(False);
  try
    CheckEquals('GET /a?b=1&c%5B0%5D=x+y'#10#10#10#10, StringReplace(Http.Get(Base + '/a',
      ['b', 1, 'c', ParseJson('["x y"]')]).Body, '%20', '+', []), 'get');
    {$ifdef UNIX}
    Worked := WorkedTime;
    Sleep(500);
    Check(WorkedTime - Worked < 10, 'a server without requests sleeps');
    {$endif}
    Answer := Http.WithToken('secret').WithHeader('X-Test', 'yes').BaseUrl(Base)
      .Post('/a', ['name', '김', 'n', 5]);
    CheckEquals('POST /a'#10'application/json'#10'Bearer secret'#10'yes'#10'{"name":"김","n":5}',
      Answer.Body, 'post');
    Check(Answer.Successful and not Answer.Failed, 'successful');
    CheckEquals('text/plain', Answer.Header('content-type'), 'a header');
    CheckEquals('PUT /a'#10'application/x-www-form-urlencoded'#10#10#10'a=1&b=x%26y',
      Http.AsForm.Put(Base + '/a', ['a', 1, 'b', 'x&y']).Body, 'a form');
    CheckHas('filename="a.txt"'#13#10'Content-Type: text/plain'#13#10#13#10'inside',
      Http.Request.Attach('file', 'inside', 'a.txt', 'text/plain').Post(Base + '/a', ['b', 1]).Body,
      'a file');
    CheckHas('DELETE /a', Http.Delete(Base + '/a').Body, 'delete');
    CheckEquals('', Http.Request.Head(Base + '/a').Body, 'head');
    CheckHas('GET /after', Http.Get(Base + '/moved').Body, 'a redirect');
    CheckEquals(302, Http.Request.WithoutRedirecting.Get(Base + '/moved').Status, 'no redirect');
    Visits := 0;
    CheckEquals('3', Http.Retry(3, 1).Get(Base + '/weak').Body, 'the third try');
    Visits := 0;
    CheckEquals(503, Http.Retry(2, 1).Get(Base + '/weak').Status, 'not enough tries');
    Answer := Http.Get(Base + '/bad');
    Check(Answer.Failed and Answer.ClientError and not Answer.ServerError, 'an error is an answer');
    CheckEquals('no', Answer.Json('message').AsString, 'json');
    Check(Http.Get(Base + '/a').Json.IsNull, 'no json');
    CheckEquals('EHttpConnection', ErrorOfCall(1), 'no server');
    CheckEquals('EParavel', ErrorOfCall(3), 'no files');
    CheckEquals('EParavel', ErrorOfCall(7), 'one line for a header');
    try
      Http.Timeout(0.3).Get(Base + '/slow');
      Check(False, 'too slow');
    except
      on E: EHttpConnection do Check(True, 'too slow');
    end;
    Answer := Http.Get(Base + '/a');
    CheckEquals(Answer.Body, Http.MaxSize(Length(Answer.Body)).Get(Base + '/a').Body, 'short enough');
    try
      Http.MaxSize(Length(Answer.Body) - 1).Get(Base + '/a');
      Check(False, 'too long');
    except
      on E: EHttpConnection do CheckHas('longer', E.Message, 'too long');
    end;
    TestPool(Base);
  finally
    Server.Stop;
    Thread.WaitFor;
    Thread.Free;
    Server.Free;
  end;

  { Without servers }
  Http.Fake('http://a.test/*', Pairs(['id', 1]), 500);
  Http.Fake('http://a.test/*', 'second');
  Http.FakeFailure('http://b.test/*');
  CheckEquals('EHttpFailed', ErrorOfCall(4), 'throw');
  CheckEquals('second', Http.Post('http://a.test/x', ['a', 1]).Body, 'the second answer');
  CheckEquals('second', Http.Get('http://a.test/y').Body, 'the last one stays');
  CheckEquals('EParavel', ErrorOfCall(5), 'no answer for it');
  CheckEquals('EHttpConnection', ErrorOfCall(6), 'a failure');
  CheckEquals('{"a":1}', Http.Recorded.At(1)['body'].AsString, 'what was sent');
  Http.StopFaking;
  Http.Fake('http://a.test/*', 'one');
  Http.Fake('http://a.test/*', 'two');
  Answers := Http.Pool.Add('GET', 'http://a.test/x').Add('GET', 'http://a.test/y').Send;
  CheckEquals('one two', Answers[0].Body + ' ' + Answers[1].Body, 'a faked pool has an order');
  CheckEquals('http://a.test/y', Http.Recorded.At(1)['url'].AsString, 'what a pool has sent');
  Http.StopFaking;
end;

{ Queue and events }

type
  TCustomer = class;
  TCustomer = class(TModel<TCustomer>)
  private
    FId: Int64;
    FName, FEmail, FPassword, FRememberToken: string;
    FEmailVerifiedAt: TDateTime;
  protected
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Email: string read FEmail write FEmail;
    property Password: string read FPassword write FPassword;
    property RememberToken: string read FRememberToken write FRememberToken;
    property EmailVerifiedAt: TDateTime read FEmailVerifiedAt write FEmailVerifiedAt;
  end;

  TWriteJob = class(TJob)
  private
    FText: string;
    FCustomer: TCustomer;
    FWhen: TDateTime;
    FRatio: Double;
  public
    procedure Handle; override;
    procedure Failed(const Error: string); override;
    function UniqueId: string; override;
  published
    property Text: string read FText write FText;
    property Customer: TCustomer read FCustomer write FCustomer;
    property When: TDateTime read FWhen write FWhen;
    property Ratio: Double read FRatio write FRatio;
  end;

  TPatientJob = class(TWriteJob)
  public
    function Tries: Integer; override;
    function Backoff(Attempt: Integer): Integer; override;
  end;

  TUnknownJob = class(TJob)
  public
    procedure Handle; override;
  end;

  TCustomerCame = class(TEvent)
  private
    FCustomer: TCustomer;
  published
    property Customer: TCustomer read FCustomer write FCustomer;
  end;

var
  Written: string;

class procedure TCustomer.Define(Model: TModelInfo);
begin
  Model.Fillable(['name', 'email', 'password']);
end;

procedure TWriteJob.Handle;
begin
  if Text = 'broken' then
  begin
    DB.Connection.BeginTransaction;
    raise EParavel.Create('It is broken.');
  end;
  if (Text = 'later') and (Attempts = 1) then
  begin
    Release;
    Exit;
  end;
  if Text = 'give up' then
  begin
    Fail('No sense.');
    Exit;
  end;
  Written := Written + Text;
  if Customer <> nil then
    Written := Written + ' ' + Customer.Name;
  if When > 0 then
    Written := Written + ' ' + DateTimeText(When) + ' ' + FloatToStr(Ratio, PlainFormat);
  Written := Written + ';';
end;

procedure TWriteJob.Failed(const Error: string);
begin
  Written := Written + 'failed ' + Error + ';';
end;

function TWriteJob.UniqueId: string;
begin
  Result := '';
  if StartsWith('only', Text) then
    Result := Text;
end;

function TPatientJob.Tries: Integer;
begin
  Result := 2;
end;

function TPatientJob.Backoff(Attempt: Integer): Integer;
begin
  Result := Attempt * 100;
end;

procedure TUnknownJob.Handle;
begin
end;

function NewJob(const Text: string; Patient: Boolean = False): TWriteJob;
begin
  if Patient then
    Result := TPatientJob.Create
  else
    Result := TWriteJob.Create;
  Result.Text := Text;
end;

{ Does what waits, and returns what was written }
function WorkAll(const Queues: string = 'default'): string;
var
  Options: TWorkOptions;
begin
  Options := DefaultWork;
  Options.StopWhenEmpty := True;
  Options.Queues := Queues;
  Options.Timeout := 0;
  Written := '';
  WorkQueue(Options);
  Result := Written;
end;

procedure HearAtOnce(Event: TEvent);
begin
  Written := Written + 'heard ' + TCustomerCame(Event).Customer.Name + ';';
end;

procedure HearLater(Event: TEvent);
begin
  Written := Written + 'later ' + TCustomerCame(Event).Customer.Name + ';';
end;

procedure StopThem(Event: TEvent);
begin
  if TCustomerCame(Event).Customer.Name = 'Lee' then
    Event.Stop;
end;

function CountTable(const Name: string): Integer;
begin
  Result := Table(Name).Count;
end;

procedure Command(const Name: string; const Args: array of string);
var
  List: TStringArray;
  I: Integer;
begin
  SetLength(List, Length(Args));
  for I := 0 to High(Args) do
    List[I] := Args[I];
  Application.RunCommand(Name, List);
end;

procedure TestQueue;
var
  Scope: TScope;
  Kim, Lee: TCustomer;
  Job: TWriteJob;
  Came: TCustomerCame;
  Transaction: ITransaction;
  Failed: Boolean;
begin
  Scope := TScope.Create;
  try
    Kim := TCustomer.CreateFrom(['name', 'Kim', 'email', 'kim@example.com', 'password',
      Hash.Make('old')]);
    Lee := TCustomer.CreateFrom(['name', 'Lee', 'email', 'lee@example.com', 'password', '-']);
    { At once }
    SetEnv('QUEUE_CONNECTION', 'sync');
    Written := '';
    Job := NewJob('now');
    Job.Customer := Kim;
    Job.When := EncodeDate(2026, 1, 2);
    Job.Ratio := 0.5;
    Queue.Push(Job);
    CheckEquals('now Kim 2026-01-02 00:00:00 0.5;', Written, 'at once, with all properties');
    Failed := False;
    try
      Queue.Push(TUnknownJob.Create);
    except
      on E: EParavel do Failed := Pos('RegisterJob', E.Message) > 0;
    end;
    Check(Failed, 'a job that is not registered');

    { In the table }
    SetEnv('QUEUE_CONNECTION', 'database');
    Written := '';
    Queue.Push(NewJob('a'));
    Queue.PushOn('mail', NewJob('b'));
    Queue.Later(100, NewJob('c'));
    CheckEquals('', Written, 'nothing has run');
    CheckEquals(2, Queue.Size, 'they wait');
    CheckEquals('a;', WorkAll, 'the first one');
    CheckEquals('b;', WorkAll('high,mail'), 'another queue');
    CheckEquals(1, Queue.Size, 'one that has to wait');
    Table('jobs').Update(['available_at', 1]);
    CheckEquals('c;', WorkAll, 'after its time');
    Queue.Route(TPatientJob, 'patient');
    Queue.Push(NewJob('p', True));
    CheckEquals(1, Queue.Size('patient'), 'the queue of its class');
    CheckEquals('p;', WorkAll('patient'), 'done there');

    { Only one of a kind }
    Queue.Push(NewJob('only this'));
    Transaction := DB.Transaction;
    Queue.Push(NewJob('only this'));
    Transaction.Commit;
    Queue.Push(NewJob('only that'));
    CheckEquals('only this;only that;', WorkAll, 'no doubles');
    Queue.Push(NewJob('only this'));
    CheckEquals('only this;', WorkAll, 'and later again');

    { Together with the other changes }
    Transaction := DB.Transaction;
    Queue.Push(NewJob('never'));
    Transaction.Rollback;
    CheckEquals('', WorkAll, 'undone with the transaction');

    { Errors }
    Queue.Push(NewJob('broken'));
    Queue.Push(NewJob('after'));
    CheckEquals('failed EParavel: It is broken.;after;', WorkAll, 'the next one runs');
    CheckEquals(1, CountTable('failed_jobs'), 'it is written down');
    CheckEquals(0, DB.Connection.Level, 'no transaction is left');
    Queue.Push(NewJob('give up', True));
    CheckEquals('failed EParavel: No sense.;', WorkAll('patient'), 'no other try');
    Queue.Push(NewJob('broken', True));
    CheckEquals('', WorkAll('patient'), 'the first try');
    CheckEquals(1, Queue.Size('patient'), 'it waits for the second');
    Table('jobs').Update(['available_at', 1]);
    CheckEquals('failed EParavel: It is broken.;', WorkAll('patient'), 'the second try');
    Queue.Push(NewJob('later', True));
    CheckEquals('later;', WorkAll('patient'), 'released by itself');
    { A worker that died }
    Queue.Push(NewJob('lost'));
    Table('jobs').Update(['reserved_at', 1, 'attempts', 1]);
    CheckHas('too many times', WorkAll, 'a job whose worker is gone');
    { A row that is gone }
    Job := NewJob('row');
    Job.Customer := Lee;
    Queue.Push(Job);
    Lee.Delete;
    CheckHas('failed EModelNotFound', WorkAll, 'the model is gone');

    Table('failed_jobs').Delete;
    Queue.Push(NewJob('broken'));
    WorkAll;
    Application.Quiet := True;
    Command('queue:failed', []);
    Command('queue:retry', ['all']);
    CheckEquals(0, CountTable('failed_jobs'), 'retry takes it away');
    CheckEquals(1, Queue.Size, 'and it waits again');
    WorkAll;
    Command('queue:forget', ['all']);
    CheckEquals(0, CountTable('failed_jobs'), 'forgotten');
    Queue.Push(NewJob('a'));
    Command('queue:clear', []);
    CheckEquals(0, Queue.Size, 'cleared');

    { Events }
    Lee := TCustomer.CreateFrom(['name', 'Lee', 'email', 'lee@example.com', 'password', '-']);
    Event.Listen(TCustomerCame, HearAtOnce);
    Event.Listen(TCustomerCame, StopThem);
    Event.ListenQueued(TCustomerCame, 'hear-later', HearLater);
    Written := '';
    Came := TCustomerCame.Create;
    Came.Customer := Kim;
    Event.Dispatch(Came);
    CheckEquals('heard Kim;', Written, 'a listener');
    CheckEquals('later Kim;', WorkAll, 'a listener in the queue');
    Came := TCustomerCame.Create;
    Came.Customer := Lee;
    Event.Dispatch(Came);
    CheckEquals('', WorkAll, 'stopped');

    { For tests }
    Queue.Fake;
    Event.Fake;
    Queue.Later(5, NewJob('fake'));
    Event.Dispatch(Came);
    CheckEquals('fake', Queue.Pushed.At(0)['data']['text'].AsString, 'a fake job');
    CheckEquals('TCustomerCame', Event.Dispatched.At(0)['event'].AsString, 'a fake event');
    Queue.StopFaking;
    Event.StopFaking;
    CheckEquals(0, Queue.Size, 'nothing is in the queue');
  finally
    Scope.Free;
  end;
end;

{ Mail }

type
  { Speaks SMTP with one client }
  TPostOffice = class(TThread)
  private
    FServer: TInetServer;
    procedure Connected(Sender: TObject; Data: TSocketStream);
  protected
    procedure Execute; override;
  public
    Talk: string;
    constructor Create;
    destructor Destroy; override;
    function Port: Integer;
  end;

  TWelcomeMail = class(TMailable)
  protected
    procedure Build; override;
  end;

constructor TPostOffice.Create;
var
  Port: Integer;
begin
  for Port := 18331 to 18360 do
  begin
    FServer := TInetServer.Create('127.0.0.1', Port);
    try
      FServer.Listen;
      Break;
    except
      on E: ESocketError do FreeAndNil(FServer);
    end;
  end;
  FServer.OnConnect := Connected;
  inherited Create(False);
end;

destructor TPostOffice.Destroy;
begin
  inherited Destroy;
  FServer.Free;
end;

function TPostOffice.Port: Integer;
begin
  Result := FServer.Port;
end;

procedure TPostOffice.Execute;
begin
  FServer.StartAccepting;
end;

procedure TPostOffice.Connected(Sender: TObject; Data: TSocketStream);
var
  Buffer: array[0..4095] of Char;
  Count: Integer;
  Line, Pending: string;
  InText: Boolean;

  procedure Say(const Text: string);
  var
    S: string;
  begin
    S := Text + #13#10;
    Data.WriteBuffer(S[1], Length(S));
  end;

begin
  Pending := '';
  InText := False;
  Say('220 post office');
  repeat
    Count := Data.Read(Buffer, SizeOf(Buffer));
    if Count <= 0 then Break;
    Pending := Pending + Copy(Buffer, 1, Count);
    while Pos(#13#10, Pending) > 0 do
    begin
      Line := Copy(Pending, 1, Pos(#13#10, Pending) - 1);
      Delete(Pending, 1, Length(Line) + 2);
      Talk := Talk + Line + #10;
      if InText then
      begin
        if Line = '.' then
        begin
          InText := False;
          Say('250 taken');
        end;
      end
      else if StartsWith('EHLO', Line) then
        Say('250-hello'#13#10'250 AUTH PLAIN')
      else if StartsWith('AUTH', Line) then
        Say('334 ')
      else if Line = ToBase64(#0'me'#0'pw') then
        Say('235 welcome')
      else if Line = 'DATA' then
      begin
        InText := True;
        Say('354 go on');
      end
      else if Line = 'QUIT' then
      begin
        Say('221 bye');
        Break;
      end
      else
        Say('250 ok');
    end;
  until Line = 'QUIT';
  Data.Free;
  FServer.StopAccepting;
end;

procedure TWelcomeMail.Build;
begin
  Subject := '환영합니다, 이 제목은 한 줄에 들어가지 않을 만큼 길어서 여러 조각이 됩니다';
  Html('<p>안녕하세요</p>');
  Plain('안녕하세요');
  AttachData('안내.txt', 'inside', 'text/plain');
  Bcc('secret@example.com');
  Cc('Cc <cc@example.com>');
  ReplyTo('answer@example.com');
end;

procedure TestMail;
var
  Scope: TScope;
  Office: TPostOffice;
  Text: string;
  Failed: Boolean;
begin
  Scope := TScope.Create;
  Office := TPostOffice.Create;
  try
    SetEnv('MAIL_MAILER', 'smtp');
    SetEnv('MAIL_HOST', '127.0.0.1');
    SetEnv('MAIL_PORT', IntToStr(Office.Port));
    SetEnv('MAIL_USERNAME', 'me');
    SetEnv('MAIL_PASSWORD', 'pw');
    SetEnv('MAIL_FROM_ADDRESS', 'shop@example.com');
    SetEnv('MAIL_FROM_NAME', '가게');
    SetEnv('QUEUE_CONNECTION', 'database');
    Mail.QueueTo(TCustomer.Where('name', 'Kim').First, TWelcomeMail.Create);
    CheckEquals('', Office.Talk, 'it waits in the queue');
    WorkAll;
    Office.WaitFor;
    Text := Office.Talk;
    CheckHas('EHLO example.com', Text, 'who we are');
    CheckHas('AUTH PLAIN'#10 + ToBase64(#0'me'#0'pw'), Text, 'the password');
    CheckHas('MAIL FROM:<shop@example.com>', Text, 'the sender');
    CheckHas('RCPT TO:<kim@example.com>'#10'RCPT TO:<cc@example.com>'#10 +
      'RCPT TO:<secret@example.com>', Text, 'all receivers');
    CheckHas('From: =?UTF-8?B?' + ToBase64('가게') + '?= <shop@example.com>', Text, 'the name');
    CheckHas('To: "Kim" <kim@example.com>'#10'Cc: "Cc" <cc@example.com>'#10, Text, 'the headers');
    Check(Pos('Bcc', Text) = 0, 'nobody sees Bcc');
    CheckHas('Subject: =?UTF-8?B?', Text, 'the subject');
    CheckHas('?='#10' =?UTF-8?B?', Text, 'the subject in several pieces');
    CheckHas('multipart/mixed', Text, 'with an attachment');
    CheckHas('multipart/alternative', Text, 'with two texts');
    CheckHas(ToBase64('<p>안녕하세요</p>'), Text, 'the HTML');
    CheckHas('filename*=UTF-8''''%EC%95%88%EB%82%B4.txt', Text, 'the name of the attachment');
    { Nobody is there any more. }
    Failed := False;
    try
      Mail.Raw('kim@example.com', 'a', 'b');
    except
      on E: EParavel do Failed := Pos('could not be sent', E.Message) > 0;
    end;
    Check(Failed, 'without a server');
    SetEnv('MAIL_USERNAME', '');
    SetEnv('MAIL_MAILER', 'array');
    Mail.Raw(ParseJson('["a@example.com", "B <b@example.com>"]'), 'Hello', 'Text');
    CheckEquals('["a@example.com","b@example.com"]', ToJson(Mail.Sent.At(0)['to']), 'array');
    Failed := False;
    try
      Mail.Raw('a@example.com'#13#10'RCPT TO:<x@example.com>', 'a', 'b');
    except
      on E: EParavel do Failed := True;
    end;
    Check(Failed, 'no commands in an address');
    Mail.StopFaking;
  finally
    Office.Free;
    Scope.Free;
  end;
end;

{ Schedule }

function AtTime(const Text: string): TDateTime;
begin
  TryParseDateTime(Text, Result);
end;

procedure TaskRan;
begin
  Written := Written + 'ran;';
end;

procedure TaskBroken;
begin
  raise EParavel.Create('broken');
end;

function Never: Boolean;
begin
  Result := False;
end;

procedure TestSchedule;
var
  Lock: ICacheLock;

  function Due(Task: TScheduledTask; const Time: string): Boolean;
  begin
    Result := Task.IsDue(AtTime(Time));
  end;

begin
  SetEnv('CACHE_STORE', 'memory');
  Check(Due(Schedule.Call('a', TaskRan).EveryFiveMinutes, '2026-01-01 10:55:00'), 'five minutes');
  Check(not Due(Schedule.Task(0), '2026-01-01 10:56:00'), 'not in between');
  { Friday, the second of January }
  Schedule.Call('b', TaskRan).Weekdays.At('08:30');
  Check(Due(Schedule.Task(1), '2026-01-02 08:30:59'), 'on a weekday');
  Check(not Due(Schedule.Task(1), '2026-01-03 08:30:00'), 'not on Saturday');
  Check(not Due(Schedule.Task(1), '2026-01-02 09:30:00'), 'at another hour');
  CheckEquals('30 8 * * 1-5', Schedule.Task(1).Expression, 'as cron has it');
  Schedule.Call('c', TaskRan).Cron('0 0 1,15 * 7');
  Check(Due(Schedule.Task(2), '2026-01-15 00:00:00'), 'a day of the month');
  Check(Due(Schedule.Task(2), '2026-01-04 00:00:00'), 'or a Sunday');
  Check(not Due(Schedule.Task(2), '2026-01-05 00:00:00'), 'no other day');
  Schedule.Call('d', TaskRan).Hourly.Between('22:00', '6:00');
  Check(Due(Schedule.Task(3), '2026-01-01 23:00:00') and Due(Schedule.Task(3),
    '2026-01-01 03:00:00') and not Due(Schedule.Task(3), '2026-01-01 12:00:00'), 'in the night');
  Check(not Due(Schedule.Call('e', TaskRan).Environments(['production']), '2026-01-01 00:00:00'),
    'not in tests');
  try
    Schedule.Task(4).Cron('61 * * * *');
    Check(False, 'a wrong time');
  except
    on E: EParavel do Check(True, 'a wrong time');
  end;
  { Which of them run }
  Schedule.Call('f', TaskBroken).DailyAt('5:00');
  Schedule.Call('g', TaskRan).DailyAt('5:00').OnlyIf(Never);
  Schedule.Call('h', TaskRan).DailyAt('5:00').WithoutOverlapping;
  Schedule.Call('i', TaskRan).DailyAt('5:00').OnOneServer;
  Schedule.Job('j', TWriteJob).DailyAt('5:00');
  Schedule.Command('cache:prune').DailyAt('5:00');
  SetEnv('QUEUE_CONNECTION', 'sync');
  Written := '';
  Lock := Cache.Lock('schedule:h', 60);
  Lock.Get;
  { a, d, f, i, j and the command }
  CheckEquals(6, Schedule.Run(AtTime('2026-01-01 05:00:00')), 'how many ran');
  CheckEquals('ran;ran;ran;;', Written, 'what ran');
  Lock := nil;
end;

{ Accounts }

function VerifyPage(Request: TRequest): TResponse;
begin
  Result := PlainText(BoolToStr(EmailVerification.Fulfill(Request), 'yes', 'no'));
end;

function SomePage(Request: TRequest): TResponse;
begin
  Result := PlainText('page');
end;

procedure AccountRoutes;
begin
  Route.Get('/reset-password/{token}', SomePage).Name('password.reset');
  Route.Get('/verify', SomePage).Name('verification.notice');
  Route.Get('/verify/{id}/{hash}', VerifyPage).Name('verification.verify')
    .Middleware(['auth', 'signed']);
  Route.Get('/verified', SomePage).Middleware(['verified']);
end;

type
  TAccountTest = class(TFeatureTestCase)
  protected
    procedure RunTest; override;
  public
    procedure Open;
  end;

procedure TAccountTest.Open;
begin
  RunBare;
end;

procedure TAccountTest.RunTest;
var
  Kim: TCustomer;
  Text, Token, Link: string;
begin
  Auth.UseModel(TCustomer);
  Kim := TCustomer.Where('name', 'Kim').First;
  Mail.Fake;
  SetEnv('APP_URL', 'https://shop.example.com');
  Testing.Check(Password.SendResetLink('nobody@example.com') = psUnknownUser, 'nobody');
  Testing.Check(Password.SendResetLink('kim@example.com') = psSent, 'a link');
  Testing.Check(Password.SendResetLink('kim@example.com') = psThrottled, 'not so fast');
  AssertMailSent('TAccountMail', 'kim@example.com');
  Text := Mail.Sent.At(0)['plain'].AsString;
  CheckHas('https://shop.example.com/reset-password/', Text, 'the address');
  CheckHas('?email=kim%40example.com', Text, 'the email in it');
  Token := Copy(Text, Pos('password/', Text) + 9, 64);
  Testing.Check(Password.Reset('kim@example.com', 'x' + Token, 'new') = psInvalidToken, 'a wrong token');
  Testing.Check(Password.Reset('kim@example.com', Token, 'new') = psReset, 'the right one');
  Testing.Check(Password.Reset('kim@example.com', Token, 'newer') = psInvalidToken, 'only once');
  Kim.Refresh;
  Testing.Check(Hash.Check('new', Kim.Password), 'the new password');
  Token := Password.CreateToken(Kim);
  Table('password_reset_tokens').Update(['created_at', IncHour(Now, -2)]);
  Testing.Check(Password.Reset('kim@example.com', Token, 'x') = psInvalidToken, 'too old');

  ActingAs(Kim);
  AssertAuthenticated(Kim);
  Get('/verified').AssertRedirect('/verify');
  EmailVerification.Send(Kim);
  Link := EmailVerification.LinkFor(Kim);
  CheckHas('https://shop.example.com/', Link, 'the server of .env');
  Link := Copy(Link, Pos('/verify', Link), MaxInt);
  Get(StringReplace(Link, 'signature=', 'signature=0', [])).AssertForbidden;
  Testing.CheckEquals('yes', Get(Link).Content, 'the proof');
  Testing.CheckEquals('page', Get('/verified').Content, 'verified');
  Kim.Refresh;
  Testing.Check(EmailVerification.HasVerified(Kim), 'the column');
  SetEnv('APP_URL', '');
end;

procedure TestAccounts;
var
  Test: TAccountTest;
begin
  Test := TAccountTest.Create;
  Test.Open;
  Test.Free;
end;

initialization
  RegisterJob(TWriteJob);
  RegisterJob(TPatientJob);
  RegisterRoutes(AccountRoutes);
end.
