{ Tests of a server that something goes wrong with. It is another program, this one with --server,
  because it ends. }
unit RecoveryTests;

{$mode delphi}{$H+}

interface

procedure TestRecovery;
{ What the tests start }
procedure HelpServer;

implementation

uses
  SysUtils, Classes, Testing, Paravel.Support, Paravel.Platform, Paravel.Process, Paravel.HttpClient,
  Paravel.Http, Paravel.Server, Paravel.Routing, Paravel.Application;

type
  { Asks for one page, while the test goes on }
  TVisitor = class(TThread)
  private
    FAddress: string;
  protected
    procedure Execute; override;
  public
    { The status, or 0 without an answer }
    Status: Integer;
    Body: string;
    { How many seconds it waits }
    Patience: Integer;
    constructor Create(const Address: string; APatience: Integer = 20);
  end;

  { A server with its address }
  TSite = record
    Program_: IRunningProcess;
    Base, Directory: string;
  end;

{ The server }

function FinePage(Request: TRequest): TResponse;
begin
  Result := PlainText('fine');
end;

function SlowPage(Request: TRequest): TResponse;
begin
  Sleep(1500);
  Result := PlainText('slow');
end;

function HangingPage(Request: TRequest): TResponse;
begin
  Sleep(60000);
  Result := PlainText('never');
end;

function BrokenPage(Request: TRequest): TResponse;
var
  Nothing: TStringList;
begin
  Nothing := nil;
  Nothing.Text := 'a';
  Result := PlainText(Nothing.Text);
end;

function WrongPage(Request: TRequest): TResponse;
begin
  Result := nil;
  raise Exception.Create('An error that breaks nothing');
end;

procedure WriteSlowly(Output: TOutput);
var
  I: Integer;
begin
  for I := 1 to 5 do
  begin
    Output.Write('part ');
    Sleep(500);
  end;
end;

function StreamPage(Request: TRequest): TResponse;
begin
  Result := Paravel.Http.Stream(WriteSlowly);
end;

procedure HangLoop(const Text: string);
begin
  Sleep(60000);
end;

function LoopPage(Request: TRequest): TResponse;
begin
  Application.Server.Post(HangLoop, '');
  Result := PlainText('soon');
end;

procedure Routes;
begin
  Route.Get('/recovery/fine', FinePage);
  Route.Get('/recovery/slow', SlowPage);
  Route.Get('/recovery/hanging', HangingPage);
  Route.Get('/recovery/broken', BrokenPage);
  Route.Get('/recovery/wrong', WrongPage);
  Route.Get('/recovery/stream', StreamPage);
  Route.Get('/recovery/loop', LoopPage);
end;

procedure HelpServer;
begin
  RegisterRoutes(Routes);
  SetBasePath(GetEnvironmentVariable('PARAVEL_BASE_PATH'));
  Application.RunCommand('serve', [ParamStr(2)]);
end;

{ The tests }

constructor TVisitor.Create(const Address: string; APatience: Integer);
begin
  Patience := APatience;
  FAddress := Address;
  inherited Create(False);
end;

procedure TVisitor.Execute;
var
  Scope: TScope;
  Answer: IHttpResponse;
begin
  Scope := TScope.Create;
  try
    try
      Answer := Http.Timeout(Patience).Get(FAddress);
      Status := Answer.Status;
      Body := Answer.Body;
    except
      Status := 0;
    end;
  finally
    Scope.Free;
  end;
end;

function StartSite(const Name: string; Limit, Errors: Integer): TSite;
var
  Line: string;
  Port, Try_: Integer;
begin
  Result.Program_ := nil;
  Result.Directory := BasePath('storage/recovery-' + Name + '/');
  ForceDirectories(Result.Directory + 'resources/views');
  DeleteFile(Result.Directory + 'storage/logs/paravel.log');
  Randomize;
  for Try_ := 1 to 5 do
  begin
    Port := 20000 + Random(20000);
    Result.Base := 'http://127.0.0.1:' + IntToStr(Port);
    Result.Program_ := Process.Timeout(0)
      .WithEnv('PARAVEL_BASE_PATH', Result.Directory)
      .WithEnv('APP_ENV', 'production').WithEnv('APP_DEBUG', 'false')
      .WithEnv('DB_CONNECTION', 'sqlite').WithEnv('DB_DATABASE', ':memory:')
      .WithEnv('SERVER_WORKERS', '2')
      .WithEnv('SERVER_TIMEOUT', IntToStr(Limit))
      .WithEnv('SERVER_MEMORY_ERRORS', IntToStr(Errors))
      .Start([ProgramFile, '--server', '--port=' + IntToStr(Port)]);
    while Result.Program_.ReadLine(Line, 10000) do
      if Pos('Server running on', Line) = 1 then Exit;
  end;
  Check(False, 'the server ' + Name + ' has started');
end;

function StatusOf(const Site: TSite; const Page: string; Patience: Integer = 20): Integer;
var
  Visitor: TVisitor;
begin
  Visitor := TVisitor.Create(Site.Base + Page, Patience);
  Visitor.WaitFor;
  Result := Visitor.Status;
  Visitor.Free;
end;

function LogOf(const Site: TSite): string;
begin
  Result := '';
  if FileExists(Site.Directory + 'storage/logs/paravel.log') then
    Result := ReadFileText(Site.Directory + 'storage/logs/paravel.log');
end;

procedure TestRecovery;
var
  Late, Loop, Memory, Plain: TSite;
  Hanging, Slow, Stream: TVisitor;
  Start: QWord;
  I: Integer;
begin
  { This one takes the longest, so the others go on meanwhile. }
  Loop := StartSite('loop', 1, 0);
  CheckEquals(0, StatusOf(Loop, '/recovery/loop', 1), 'the loop hangs, so there is no answer');

  { A stream may take longer than the limit. }
  Late := StartSite('late', 2, 0);
  Stream := TVisitor.Create(Late.Base + '/recovery/stream');
  Stream.WaitFor;
  CheckEquals('part part part part part ', Stream.Body, 'all of the stream');
  Stream.Free;
  Check(Late.Program_.Running, 'a stream is not late');
  Hanging := TVisitor.Create(Late.Base + '/recovery/hanging?token=hidden');
  Sleep(1000);
  Start := GetTickCount64;
  Slow := TVisitor.Create(Late.Base + '/recovery/slow');
  Slow.WaitFor;
  CheckEquals('slow', Slow.Body, 'the other one gets its answer');
  CheckEquals(1, Late.Program_.Wait.ExitCode, 'then the server ends with an error');
  Check(GetTickCount64 - Start < 6000, 'and does not wait for the one that hangs');
  Hanging.WaitFor;
  CheckEquals(0, Hanging.Status, 'which gets nothing');
  Slow.Free;
  Hanging.Free;
  CheckHas('critical: GET /recovery/hanging takes more than 2 seconds', LogOf(Late), 'the log says who it was');
  Check(Pos('hidden', LogOf(Late)) = 0, 'but not what is behind the question mark');

  { When all threads hang, nobody waits for ten seconds. }
  Late := StartSite('all', 1, 0);
  Hanging := TVisitor.Create(Late.Base + '/recovery/hanging');
  Slow := TVisitor.Create(Late.Base + '/recovery/hanging');
  Sleep(300);
  Start := GetTickCount64;
  CheckEquals(0, StatusOf(Late, '/recovery/fine'), 'no thread is left');
  CheckEquals(1, Late.Program_.Wait.ExitCode, 'all of them hang');
  Check(GetTickCount64 - Start < 6000, 'and the server ends soon');
  Hanging.WaitFor;
  Slow.WaitFor;
  Hanging.Free;
  Slow.Free;

  Memory := StartSite('memory', 0, 3);
  for I := 1 to 2 do
    CheckEquals(500, StatusOf(Memory, '/recovery/broken'), 'a memory error');
  CheckEquals(200, StatusOf(Memory, '/recovery/fine'), 'a page that works');
  for I := 1 to 5 do
    CheckEquals(500, StatusOf(Memory, '/recovery/wrong'), 'an error of another kind');
  for I := 1 to 2 do
    CheckEquals(500, StatusOf(Memory, '/recovery/broken'), 'counts from the beginning');
  Check(Memory.Program_.Running, 'the server runs');
  CheckEquals(500, StatusOf(Memory, '/recovery/broken'), 'the third one gets an answer');
  CheckEquals(1, Memory.Program_.Wait.ExitCode, 'and the server ends');
  CheckHas('critical: 3 memory errors in a row', LogOf(Memory), 'the log says why');

  { Without the settings, nothing of this happens. }
  Plain := StartSite('plain', 0, 0);
  for I := 1 to 5 do
    CheckEquals(500, StatusOf(Plain, '/recovery/broken'), 'an error');
  CheckEquals(200, StatusOf(Plain, '/recovery/slow'), 'a slow page');
  Check(Plain.Program_.Running, 'it still runs');
  {$ifdef UNIX}
  Plain.Program_.Stop;
  CheckEquals(0, Plain.Program_.Wait.ExitCode, 'SIGTERM is no error');
  {$endif}

  Check(Loop.Program_.Wait.Failed, 'a loop that hangs ends as well');
end;

end.
