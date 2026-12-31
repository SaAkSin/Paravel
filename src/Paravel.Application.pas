{ Puts the parts of Paravel together: a program with this unit is a web
  server and the tool for its database.

    begin
      Application.Run;
    end. }
unit Paravel.Application;

{$mode delphi}{$H+}

interface

uses
  {$ifdef UNIX}cthreads,{$endif} SysUtils, Classes, Paravel.Support, Paravel.Server, Paravel.Http;

type
  TCommand = procedure(const Args: TStringArray);
  { An error in a request that became a page with 500 }
  TErrorEvent = procedure(E: Exception);

  TWebApplication = class
  private
    FServer: TWebServer;
    FQuiet: Boolean;
    procedure Serve(const Args: TStringArray);
    procedure ShowHelp;
  public
    { Does what the command line says. Without one it starts the server. }
    procedure Run;
    procedure RunCommand(const Name: string; const Args: TStringArray);
    { Answers one request without a server, for tests. Headers has a line for each
      one: 'Accept: application/json' }
    function Handle(const Method, Target: string; const Body: string = '';
      const ContentType: string = 'application/x-www-form-urlencoded';
      const Cookies: string = ''; const Headers: string = ''): TServerReply;
    { Handle does not write a line for each request. }
    property Quiet: Boolean read FQuiet write FQuiet;
    { The server of this program, or nil in another command }
    property Server: TWebServer read FServer write FServer;
    function IsProduction: Boolean;
    function IsDebug: Boolean;
  end;

{ The whole way of a request, for a TWebServer }
procedure HandleRequest(Source: TServerRequest; Reply: TServerReply);
{ Called when the program starts, so that errors in it can be shown }
procedure RegisterRoutes(Routes: TProcedure); overload;
{ First: before those of the program, which may have one for every address }
procedure RegisterRoutes(Routes: TProcedure; First: Boolean); overload;
{ Registers the routes if they are not yet. For commands that need them }
procedure PrepareRoutes;
{ The program can add commands of its own. }
procedure RegisterCommand(const Name, Description: string; Command: TCommand);
{ The value of --name=value in the arguments of a command, or Default }
function Option(const Args: TStringArray; const Name, Default: string): string;
{ Whether --name is there }
function HasOption(const Args: TStringArray; const Name: string): Boolean;
{ Writes a line for whoever has called the command }
procedure Say(const Text: string);
{ Writes a line of the file .env, in the place of an older one with this name }
procedure WriteEnv(const Name, Value: string);
{ Raises when one of them is in the environment. That goes before .env, so a line there would
  change nothing. }
procedure NeedEnvFile(const Names: array of string);
{ Finds the directory of the project: the one with resources/views or .env }
procedure FindBase;
{ The same as Logger.Write of Paravel.Logging }
procedure Log(const Text: string; const Level: string = 'info');

var
  Application: TWebApplication;
  { For tests, which show the error and not the page }
  OnRequestError: TErrorEvent = nil;

implementation

uses
  {$ifdef UNIX}BaseUnix,{$endif} StrUtils, Math, Paravel.Platform, Paravel.Database, Paravel.Model,
  Paravel.View, Paravel.Session, Paravel.Validation, Paravel.Routing, Paravel.Vite, Paravel.ViteSetup,
  Paravel.Crypto, Paravel.Cors, Paravel.Lang, Paravel.Logging, Paravel.Maintenance, Paravel.LoadTest;

type
  TNamedCommand = record
    Name, Description: string;
    Command: TCommand;
  end;

const
  { With the most important ones first }
  OwnCommands: array[0..14, 0..1] of string = (
    ('serve', 'Start the web server: --host=127.0.0.1 --port=8000'),
    ('migrate', 'Run the migrations that have not run: --seed'),
    ('migrate:rollback', 'Undo the last migrations: --step=1'),
    ('migrate:fresh', 'Drop all tables and run all migrations: --seed'),
    ('migrate:status', 'Show which migrations have run'),
    ('db:seed', 'Run the seeders'),
    ('route:list', 'Show all routes'),
    ('key:generate', 'Write a new APP_KEY into .env: --show --force'),
    ('storage:link', 'Make public/storage lead to storage/app/public'),
    ('down', 'Show a page for maintenance: --secret= --with-secret --retry=60 --refresh=15 ' +
      '--status=503 --except=api/*'),
    ('up', 'End the maintenance'),
    ('session:clear', 'Delete all sessions'),
    ('vite:install', 'Add the files that Vite needs for CSS and JavaScript'),
    ('load:test', 'Show how many users the program takes and what that costs: --users=32 ' +
      '--seconds=5 --month=1000000 --p95=500 --budget= --file=tests/load.json --url= --json'),
    ('list', 'Show the commands'));

var
  Commands: array of TNamedCommand;
  RouteLists: array of TProcedure;
  OutputLock, TraceLock: TRTLCriticalSection;
  RoutesReady: Boolean = False;

threadvar
  { The last statements of this request, for the page with an error }
  Statements: TStringArray;

procedure RegisterRoutes(Routes: TProcedure);
begin
  SetLength(RouteLists, Length(RouteLists) + 1);
  RouteLists[High(RouteLists)] := Routes;
end;

procedure RegisterRoutes(Routes: TProcedure; First: Boolean);
var
  I: Integer;
begin
  RegisterRoutes(Routes);
  if not First then Exit;
  for I := High(RouteLists) downto 1 do
    RouteLists[I] := RouteLists[I - 1];
  RouteLists[0] := Routes;
end;

procedure RegisterCommand(const Name, Description: string; Command: TCommand);
begin
  SetLength(Commands, Length(Commands) + 1);
  Commands[High(Commands)].Name := Name;
  Commands[High(Commands)].Description := Description;
  Commands[High(Commands)].Command := Command;
end;

{ An IDE shows what a program writes at once, so nothing may wait. }
procedure Say(const Text: string);
begin
  EnterCriticalSection(OutputLock);
  try
    Writeln(Text);
    Flush(Output);
  except
    { Nobody reads it any more. The server goes on. }
  end;
  LeaveCriticalSection(OutputLock);
end;

procedure Log(const Text, Level: string);
begin
  Logger.Write(Level, Text);
end;

procedure RememberStatement(const Sql: string; Milliseconds: Integer);
begin
  if Length(Statements) >= 50 then
    Delete(Statements, 0, 1);
  SetLength(Statements, Length(Statements) + 1);
  Statements[High(Statements)] := Format('%d ms  %s', [Milliseconds, Sql]);
end;

{ The program can be in the directory, or in one for programs below it. }
procedure FindBase;
var
  Dir: string;
  I: Integer;

  function IsBase(const Dir: string): Boolean;
  begin
    Result := FileExists(IncludeTrailingPathDelimiter(Dir) + '.env') or
      DirectoryExists(IncludeTrailingPathDelimiter(Dir) + 'resources/views');
  end;

begin
  Dir := SysUtils.GetEnvironmentVariable('PARAVEL_BASE_PATH');
  if Dir <> '' then
  begin
    SetBasePath(Dir);
    Exit;
  end;
  Dir := GetCurrentDir;
  if not IsBase(Dir) then
  begin
    Dir := ExtractFileDir(ProgramFile);
    for I := 1 to 3 do
      if not IsBase(Dir) then
        Dir := ExtractFileDir(Dir);
    if not IsBase(Dir) then
      Dir := GetCurrentDir;
  end;
  SetBasePath(Dir);
end;

procedure PrepareRoutes;
var
  I: Integer;
begin
  if RoutesReady then Exit;
  RoutesReady := True;
  for I := 0 to High(RouteLists) do
    RouteLists[I]();
  CheckRoutes;
end;

{ Errors }

{ The places in the source. The program needs line numbers for it (-gl), which it
  has when an IDE builds it. }
function TraceOf: string;
var
  I: Integer;
  Frames: PCodePointer;
begin
  Result := '';
  { It reads the lines from the program and keeps them in one place for all
    threads. }
  EnterCriticalSection(TraceLock);
  try
    try
      Result := Trim(BackTraceStrFunc(ExceptAddr));
      Frames := ExceptFrames;
      for I := 0 to ExceptFrameCount - 1 do
        Result := Result + #10 + Trim(BackTraceStrFunc(Frames[I]));
    except
      { The message has to do. }
    end;
  finally
    LeaveCriticalSection(TraceLock);
  end;
end;

function PageHead(const Title: string): string;
begin
  Result := '<!DOCTYPE html>'#10'<html><head><meta charset="utf-8"><title>' + EscapeHtml(Title) +
    '</title><meta name="viewport" content="width=device-width, initial-scale=1"><style>' +
    ':root{color-scheme:light dark}body{margin:0;font:16px/1.6 system-ui,sans-serif;' +
    'background:light-dark(#f7f7f8,#18181b);color:light-dark(#27272a,#e4e4e7)}' +
    'main{max-width:60rem;margin:0 auto;padding:3rem 1.5rem}h1{font-size:1.5rem;' +
    'overflow-wrap:anywhere}h2{font-size:1rem;margin-top:2rem}pre{padding:1rem;overflow:auto;' +
    'border-radius:.5rem;background:light-dark(#fff,#27272a);font-size:.85rem}' +
    '.plain{min-height:90vh;display:grid;place-content:center;text-align:center}' +
    '.muted{opacity:.7}</style></head><body>';
end;

{ For everybody. It tells nothing about the program. }
function PlainPage(Status: Integer; const Text: string): TResponse;
var
  Name: string;
begin
  Name := 'errors.' + IntToStr(Status);
  if ViewExists(Name) then
    try
      Result := View(Name, ['status', Status, 'message', Text]);
      Result.Status := Status;
      Result.Prepare;
      Exit;
    except
      on E: Exception do Log('The view ' + Name + ' has an error: ' + E.Message, 'error');
    end;
  Result := HtmlText(PageHead(Text) + '<main class="plain"><h1>' + IntToStr(Status) + '</h1><p>' +
    EscapeHtml(Text) + '</p></main></body></html>', Status);
end;

{ For the programmer }
function DebugPage(E: Exception; const Trace: string; Request: TRequest): TResponse;
var
  Text, Title: string;
  I: Integer;
begin
  { The statement gets a place of its own. }
  Title := E.Message;
  if (E is EDatabase) and (Pos(#10'SQL: ', Title) > 0) then
    Title := Copy(Title, 1, Pos(#10'SQL: ', Title) - 1);
  Text := PageHead(Title) + '<main><p class="muted">' + EscapeHtml(E.ClassName) + '</p><h1>' +
    EscapeHtml(Title) + '</h1>';
  if Request <> nil then
    Text := Text + '<p>' + EscapeHtml(Request.Method + ' ' + UrlDecode(Request.Path)) + '</p>';
  if (E is EDatabase) and (EDatabase(E).Sql <> '') then
    Text := Text + '<h2>SQL</h2><pre>' + EscapeHtml(EDatabase(E).Sql) + '</pre>';
  if Trace <> '' then
    Text := Text + '<h2>Stack</h2><pre>' + EscapeHtml(Trace) + '</pre>';
  if Length(Statements) > 0 then
  begin
    Text := Text + '<h2>Statements</h2><pre>';
    for I := 0 to High(Statements) do
      Text := Text + EscapeHtml(Statements[I]) + #10;
    Text := Text + '</pre>';
  end;
  Text := Text + '<p class="muted">This page is only shown while APP_DEBUG=true is in .env.</p>' +
    '</main></body></html>';
  Result := HtmlText(Text, 500);
end;

function ErrorJson(Status: Integer; const Text: string): TResponse;
var
  Data: TData;
begin
  Data := TData.Map;
  Data['message'] := Text;
  Result := Json(Data, Status);
end;

var
  { Memory errors in a row, without a page in between that worked }
  MemoryErrors: LongInt = 0;
  MemoryErrorLimit: Integer = 0;

{ One of them may be a small mistake, and only that page fails. But it may also have broken the memory
  of the program, and then every page fails from now on, while the program seems to run. }
procedure CountMemoryError(E: Exception);
begin
  if (MemoryErrorLimit <= 0) or not ((E is EAccessViolation) or (E is EInvalidPointer) or
    (E is EStackOverflow) or (E is EObjectCheck)) then Exit;
  if (InterlockedIncrement(MemoryErrors) <> MemoryErrorLimit) or (Application.Server = nil) then Exit;
  Application.Server.Fail;
  Log(Format('%d memory errors in a row. The server ends, to start again.', [MemoryErrorLimit]), 'critical');
end;

procedure TellLate(const What: string; Seconds: Integer);
begin
  Say(Format('  %s takes more than %d seconds.', [What, Seconds]));
  Log(Format('%s takes more than %d seconds. The server ends, to start again.', [What, Seconds]), 'critical');
end;

{ E as an answer }
function ErrorResponse(E: Exception; Request: TRequest): TResponse;
var
  Data: TData;
  Trace: string;
  I, Status: Integer;
  JsonWanted: Boolean;
begin
  JsonWanted := (Request <> nil) and Request.WantsJson;
  if E is EValidation then
  begin
    if JsonWanted then
    begin
      Data := TData.Map;
      Data['message'] := E.Message;
      Data['errors'] := EValidation(E).Errors;
      Exit(Json(Data, 422));
    end;
    Exit(Back.WithInput.WithErrors(EValidation(E).Errors));
  end;
  Status := 500;
  if E is EHttp then
    Status := EHttp(E).Status
  else if E is EModelNotFound then
    Status := 404;
  if Status < 500 then
  begin
    if JsonWanted then
      Result := ErrorJson(Status, E.Message)
    else if E is EModelNotFound then
      Result := PlainPage(Status, StatusText(Status))
    else
      Result := PlainPage(Status, E.Message);
  end
  else
  begin
    CountMemoryError(E);
    Trace := TraceOf;
    Log(E.ClassName + ': ' + E.Message + #10 + Trace, 'error');
    if not Application.Quiet then
      Say('  ' + E.ClassName + ': ' + E.Message);
    if Assigned(OnRequestError) then
      OnRequestError(E);
    if not Application.IsDebug then
      if JsonWanted then
        Result := ErrorJson(Status, StatusText(Status))
      else
        Result := PlainPage(Status, StatusText(Status))
    else if JsonWanted then
    begin
      Data := TData.Map;
      Data['message'] := E.Message;
      Data['exception'] := E.ClassName;
      Data['trace'] := Trace;
      Result := Json(Data, Status);
    end
    else
      Result := DebugPage(E, Trace, Request);
  end;
  if E is EHttp then
    for I := 0 to EHttp(E).Headers.Count - 1 do
      Result.WithHeader(EHttp(E).Headers.KeyAt(I), EHttp(E).Headers.At(I).AsString);
end;

{ A file in public, or nil }
function PublicFile(Request: TRequest): TResponse;
var
  Parts: TStringArray;
  Name: string;
  I: Integer;
begin
  Result := nil;
  if not Request.IsMethod('GET') and not Request.IsMethod('HEAD') then Exit;
  Parts := SplitText(Copy(Request.Path, 2, MaxInt), '/');
  Name := '';
  for I := 0 to High(Parts) do
  begin
    Parts[I] := UrlDecode(Parts[I]);
    { Nothing outside of public, and no hidden files }
    if (Parts[I] = '') or (Parts[I][1] = '.') or (Pos('/', Parts[I]) > 0) or
      (Pos('\', Parts[I]) > 0) then Exit;
    Name := Name + '/' + Parts[I];
  end;
  if (Name = '') or not IsPlainPath(Copy(Name, 2, MaxInt)) or
    IsShortName(BasePath('public'), Copy(Name, 2, MaxInt)) then Exit;
  Name := BasePath('public') + Name;
  if not FileExists(Name) or DirectoryExists(Name) then Exit;
  Result := SendFile(Name);
  { Without this, browsers guess how long they can show an old file. With no-cache they
    keep it too, but ask first, and a short 304 is the answer. }
  if IsHashedAsset(Request.Path) then
    Result.WithHeader('Cache-Control', 'public, max-age=31536000, immutable')
  else
    Result.WithHeader('Cache-Control', 'no-cache');
end;

{ nil unless the program is down for this request }
function MaintenancePage(Request: TRequest): TResponse;
var
  Options: TData;
  Status: Integer;
begin
  Result := nil;
  if not Maintenance.IsDown then Exit;
  Options := Maintenance.State;
  if Options.IsNull or Maintenance.LetsIn(Request, Options, Result) or (Result <> nil) then Exit;
  Status := 503;
  if Options.Has('status') then
    Status := Options['status'].AsInteger;
  if Request.WantsJson then
    Result := ErrorJson(Status, StatusText(Status))
  else
  begin
    { The page needs no session, which may be in a database that is not there. }
    Request.Stateless := True;
    Result := PlainPage(Status, StatusText(Status));
  end;
  if Options.Has('retry') then
    Result.WithHeader('Retry-After', Options['retry'].AsString);
  if Options.Has('refresh') then
    Result.WithHeader('Refresh', Options['refresh'].AsString);
end;

procedure AddCookie(Request: TRequest; Response: TResponse);
begin
  Request.Session.Save;
  Response.WithCookie(Env('SESSION_COOKIE', 'paravel_session'), Request.Session.Id, SessionLifetime);
end;

{ An address for the console, where control characters could do anything }
function ShortLine(const S: string): string;
var
  I: Integer;
begin
  Result := Copy(S, 1, 200);
  for I := 1 to Length(Result) do
    if Result[I] < ' ' then
      Result[I] := '?';
end;

{ One request, from the bytes to the bytes }
{ Everything around it is as in the request itself, also the connection to the database. An
  error can no longer become a page, because the head has been sent. }
procedure RunStream(Request: TRequest; Response: TResponse; Reply: TServerReply);
begin
  if not Reply.BeginStream then
  begin
    { Too many of them }
    Response := PlainPage(503, StatusText(503));
    Response.WithHeader('Retry-After', '5');
    Response.SendTo(Reply);
    Exit;
  end;
  if Request.IsMethod('HEAD') then Exit;
  try
    Response.RunStream(Reply);
  except
    on E: Exception do
    begin
      ErrorResponse(E, Request);
      Reply.Broken := True;
    end;
  end;
end;

{ A page belongs to who has asked for it, and may be another one a moment later. Without a header
  of the program, browsers have to ask again, and proxies may not keep it. }
procedure AddCacheHeader(Request: TRequest; Response: TResponse);
begin
  if (Response.Headers['Cache-Control'] <> '') or (Response.FileName <> '') then Exit;
  if Request.NeverStored then
    Response.WithHeader('Cache-Control', 'no-cache, no-store, must-revalidate, max-age=0, private')
  { Some answers are meant to be kept: the other address of a page, for example. }
  else if (Response.Status <> 101) and (Response.Status <> 301) and (Response.Status <> 308) then
    Response.WithHeader('Cache-Control', 'no-cache, private');
end;

procedure HandleRequest(Source: TServerRequest; Reply: TServerReply);
var
  Scope: TScope;
  Request: TRequest;
  Response: TResponse;
  Start: QWord;
  Static: Boolean;
begin
  Start := GetTickCount64;
  Static := False;
  Statements := nil;
  SetCurrentReply(Reply);
  Scope := TScope.Create;
  try
    Request := nil;
    Response := nil;
    try
      try
        Request := TRequest.Create(Source);
        SetCurrentRequest(Request);
        Response := PublicFile(Request);
        Static := Response <> nil;
        if Response = nil then
          Response := CorsPreflight(Request);
        if Response = nil then
          Response := MaintenancePage(Request);
        if Response = nil then
          Response := Dispatch(Request);
        { Views read from the database as well. }
        Response.Prepare;
        if not Static then
          InterlockedExchange(MemoryErrors, 0);
      except
        on E: Exception do
          { A body with an error in it: there is no request then. }
          if (Request = nil) and (Pos('json', LowerCase(Source.Headers['Content-Type'])) > 0) and
            (E is EHttp) then
            Response := ErrorJson(EHttp(E).Status, E.Message)
          else
            Response := ErrorResponse(E, Request);
      end;
      if Request <> nil then
      begin
        Request.SendQueuedCookies(Response);
        if Request.HasSession then
        begin
          { The session has to stay, whatever the program has left open. }
          DB.RollbackAll;
          AddCookie(Request, Response);
        end;
        AddCorsHeaders(Request, Response);
        if not Static then
          AddCacheHeader(Request, Response);
      end;
      if Reply.Begun then
        { A component of Livewire has streamed something already. }
        Reply.Write(Response.Content)
      else
      begin
        Response.SendTo(Reply);
        if Response.IsStream then
          RunStream(Request, Response, Reply);
      end;
    except
      { An error while an error was shown, such as a full disk }
      on E: Exception do
      begin
        Say('  ' + E.ClassName + ': ' + E.Message);
        Reply.Broken := True;
        Reply.Status := 500;
        Reply.FileName := '';
        Reply.Headers['Content-Type'] := 'text/plain; charset=utf-8';
        Reply.Body := '500 ' + StatusText(500);
      end;
    end;
  finally
    try
      DB.RollbackAll;
    except
      { The connection is broken. The next request gets a new one. }
      DB.Disconnect;
    end;
    ClearRequestShare;
    Logger.ClearShared;
    Lang.SetLocale('');
    SetCurrentRequest(nil);
    SetCurrentReply(nil);
    Statements := nil;
    Scope.Free;
  end;
  if not Application.Quiet and (not Static or (Reply.Status >= 400)) then
    Say(Format('%s  %s %s  %d  %d ms', [FormatDateTime('hh:nn:ss', Now), Source.Method,
      ShortLine(Source.Target), Reply.Status, GetTickCount64 - Start]));
end;

{ Commands }

function Option(const Args: TStringArray; const Name, Default: string): string;
var
  I: Integer;
begin
  Result := Default;
  for I := 0 to High(Args) do
    if StartsWith('--' + Name + '=', Args[I]) then
      Result := Copy(Args[I], Length(Name) + 4, MaxInt)
    else if (Args[I] = '--' + Name) and (I < High(Args)) and not StartsWith('-', Args[I + 1]) then
      Result := Args[I + 1];
end;

function HasOption(const Args: TStringArray; const Name: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(Args) do
    Result := Result or (Args[I] = '--' + Name);
end;

procedure Note(const Text: string);
begin
  Say('  ' + Text);
end;

{ In production these commands destroy what nobody can bring back. }
procedure NeedForce(const Args: TStringArray);
begin
  if Application.IsProduction and not HasOption(Args, 'force') then
    raise EParavel.Create('APP_ENV is production. Add --force to do it anyway.');
end;

procedure Migrate(const Args: TStringArray);
begin
  NeedForce(Args);
  if RunMigrations(Note) = 0 then
    Say('There is nothing to migrate.');
  if HasOption(Args, 'seed') then
    RunSeeders(Note);
end;

procedure MigrateRollback(const Args: TStringArray);
begin
  NeedForce(Args);
  if RollbackMigrations(Note, StrToIntDef(Option(Args, 'step', '0'), 0)) = 0 then
    Say('There is nothing to roll back.');
end;

procedure MigrateFresh(const Args: TStringArray);
begin
  NeedForce(Args);
  DropAllTables;
  Say('All tables are dropped.');
  RunMigrations(Note);
  if HasOption(Args, 'seed') then
    RunSeeders(Note);
end;

procedure MigrateStatus;
var
  States: TMigrationStates;
  I: Integer;
  Text: string;
begin
  States := MigrationStates;
  if Length(States) = 0 then
    Say('There are no migrations.');
  for I := 0 to High(States) do
  begin
    Text := 'pending';
    if States[I].Batch > 0 then
      Text := 'ran in batch ' + IntToStr(States[I].Batch);
    if not States[I].Known then
      Text := Text + ', but the program does not have it any more';
    Say('  ' + States[I].Name + '  ' + Text);
  end;
end;

function JoinTexts(const Texts: TStringArray; const Separator: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(Texts) do
    Result := Result + IfThen(I > 0, Separator) + Texts[I];
end;

procedure RouteList(const Args: TStringArray);
var
  I, Width: Integer;
  Item: TRoute;
  List, Row: TData;
begin
  PrepareRoutes;
  Width := 0;
  List := TData.List;
  for I := 0 to RouteCount - 1 do
  begin
    Item := RouteAt(I);
    Width := Max(Width, Length(Item.Path));
    Row := TData.Map;
    Row['method'] := JoinTexts(Item.Methods, '|');
    Row['path'] := Item.Path;
    Row['name'] := Item.RouteName;
    Row['middleware'] := JoinTexts(Item.MiddlewareNames, ', ');
    List.Add(Row);
  end;
  if HasOption(Args, 'json') then
  begin
    Say(ToJson(List));
    Exit;
  end;
  for I := 0 to List.Count - 1 do
    Say(TrimRight(Format('  %-10s %-*s  %s', [IfThen(Length(List.At(I)['method'].AsString) > 10,
      'ANY', List.At(I)['method'].AsString), Width, List.At(I)['path'].AsString,
      List.At(I)['name'].AsString + IfThen(List.At(I)['middleware'].AsString <> '',
      '  [' + List.At(I)['middleware'].AsString + ']')])));
end;

procedure StorageLink;
var
  Link: string;
begin
  Link := BasePath('public/storage');
  ForceDirectories(BasePath('storage/app/public'));
  if DirectoryExists(Link) or FileExists(Link) then
    raise EParavel.Create('public/storage exists already.');
  LinkDirectory(BasePath('storage/app/public'), Link);
  Say('public/storage leads to storage/app/public now.');
end;

procedure SessionClear;
begin
  Say(Format('%d sessions deleted.', [TSession.DeleteAll]));
end;

procedure GoDown(const Args: TStringArray);
var
  Options, Except_: TData;
  Name, Value: string;
  Number: Integer;
begin
  Options := TData.Map;
  for Name in ['retry', 'refresh', 'status'] do
  begin
    Value := Option(Args, Name, '');
    if Value = '' then Continue;
    if not TryStrToInt(Value, Number) or (Number < 1) then
      raise EParavel.CreateFmt('--%s needs a number.', [Name]);
    Options[Name] := Number;
  end;
  if Options.Has('status') and ((Options['status'].AsInteger < 200) or
    (Options['status'].AsInteger > 599)) then
    raise EParavel.Create('--status is the status of the answer, such as 503.');
  Options['secret'] := Option(Args, 'secret', '');
  if HasOption(Args, 'with-secret') then
    Options['secret'] := RandomToken(16);
  Except_ := TData.List;
  for Value in SplitText(Option(Args, 'except', ''), ',') do
    if Trim(Value) <> '' then
      { As in Request.Matches, without the slash in front }
      Except_.Add(IfThen(StartsWith('/', Trim(Value)), Copy(Trim(Value), 2, MaxInt), Trim(Value)));
  Options['except'] := Except_;
  Maintenance.Down(Options);
  Say('The program is down for maintenance. The command up ends it.');
  if Options['secret'].AsString <> '' then
    Say('This address lets you in: ' + ExcludeTrailingPathDelimiter(Env('APP_URL',
      'http://localhost')) + '/' + UrlEncode(Options['secret'].AsString));
end;

procedure GoUp;
begin
  if Maintenance.Up then
    Say('The program is up again.')
  else
    Say('The program was not down.');
end;

procedure WriteEnv(const Name, Value: string);
var
  FileName, Text: string;
  Lines: TStringList;
  I, At: Integer;
begin
  FileName := BasePath('.env');
  Text := '';
  if FileExists(FileName) then
    Text := ReadFileText(FileName);
  Lines := TStringList.Create;
  try
    Lines.LineBreak := #10;
    Lines.Text := Text;
    At := -1;
    for I := 0 to Lines.Count - 1 do
      if StartsWith(Name + '=', Trim(Lines[I])) then
        At := I;
    if At < 0 then
      Lines.Add(Name + '=' + Value)
    else
      Lines[At] := Name + '=' + Value;
    WriteFileText(FileName, Lines.Text);
  finally
    Lines.Free;
  end;
end;

procedure NeedEnvFile(const Names: array of string);
var
  Name: string;
begin
  for Name in Names do
    if EnvironmentValue(Name) <> '' then
      raise EParavel.CreateFmt('%s comes from the environment of the program, which goes before .env. ' +
        'Change it where it is set, such as in the deployment diagram of Arti Studio.', [Name]);
end;

procedure KeyGenerate(const Args: TStringArray);
var
  Key: string;
begin
  Key := Crypt.NewKey;
  if HasOption(Args, 'show') then
  begin
    Say(Key);
    Exit;
  end;
  NeedEnvFile(['APP_KEY']);
  { Everything that was encrypted with the old key would be lost. }
  if (Env('APP_KEY') <> '') and not HasOption(Args, 'force') then
    raise EParavel.Create('.env has an APP_KEY already. What was encrypted with it cannot be ' +
      'read with another one. Add --force to replace it anyway.');
  WriteEnv('APP_KEY', Key);
  Say('APP_KEY is in .env now.');
end;

procedure ViteInstall;
var
  Line: string;
begin
  for Line in InstallVite(BasePath) do
    Say('  ' + Line);
end;

{ TWebApplication }

function TWebApplication.IsProduction: Boolean;
begin
  Result := Env('APP_ENV', 'production') = 'production';
end;

function TWebApplication.IsDebug: Boolean;
begin
  Result := Env('APP_DEBUG', False);
end;

procedure CloseDatabase;
begin
  DB.Disconnect;
end;

procedure StopServer;
begin
  if (Application <> nil) and (Application.FServer <> nil) then
    Application.FServer.Stop;
end;

procedure TWebApplication.Serve(const Args: TStringArray);
var
  Host, PortText: string;
  Port, Tries, I, Pending: Integer;
  States: TMigrationStates;
begin
  PrepareRoutes;
  Host := Option(Args, 'host', Env('SERVER_HOST', '127.0.0.1'));
  if Host = 'localhost' then
    Host := '127.0.0.1';
  PortText := Option(Args, 'port', Env('SERVER_PORT', '8000'));
  if not TryStrToInt(PortText, Port) or (Port < 1) or (Port > 65535) then
    raise EParavel.CreateFmt('"%s" is not a port.', [PortText]);
  { Another project may run already. A port that was asked for has to be free. }
  Tries := 1;
  if (Option(Args, 'port', '') = '') and not IsProduction then
    Tries := 10;
  FServer := TWebServer.Create(HandleRequest);
  try
    FServer.WorkerCount := EnsureRange(Env('SERVER_WORKERS', 8), 1, 256);
    FServer.BodyLimit := Int64(EnsureRange(Env('SERVER_BODY_LIMIT', 32), 1, 1024)) * 1024 * 1024;
    FServer.StreamLimit := EnsureRange(Env('SERVER_STREAMS', 200), 1, 10000);
    FServer.OnThreadEnd := CloseDatabase;
    FServer.TimeLimit := EnsureRange(Env('SERVER_TIMEOUT', 0), 0, 24 * 3600);
    FServer.OnLate := TellLate;
    MemoryErrors := 0;
    MemoryErrorLimit := EnsureRange(Env('SERVER_MEMORY_ERRORS', 0), 0, 1000);
    for I := 1 to Tries do
      try
        FServer.Listen(Host, Port);
        Break;
      except
        on E: EServer do
          if I = Tries then
            raise
          else
            Inc(Port);
      end;
    if IsDebug then
      OnQuery := RememberStatement;
    { A browser that closes a connection must not end the program. }
    IgnoreBrokenPipes;
    WhenStopped(StopServer);
    { A table that is missing is the first error of nearly everybody. }
    Pending := 0;
    try
      States := MigrationStates;
      for I := 0 to High(States) do
        if States[I].Batch = 0 then
          Inc(Pending);
    except
      on E: EParavel do Say('  ' + E.Message);
    end;
    if Pending > 0 then
      Say(Format('  %d migrations have not run. The command migrate runs them.', [Pending]));
    DB.Disconnect;
    { Arti Studio looks for this line. }
    if Host = '0.0.0.0' then
      Say(Format('Server running on http://127.0.0.1:%d and all addresses of this computer', [Port]))
    else
      Say(Format('Server running on http://%s:%d', [Host, Port]));
    FServer.Run;
    if FServer.Failed then
    begin
      Say('Server stopped, because something is wrong with it');
      { Threads may still hang, and the memory may be broken. }
      LeaveNow(1);
    end;
    if Assigned(OnServerEnd) then
      OnServerEnd;
    Say('Server stopped');
  finally
    FreeAndNil(FServer);
  end;
end;

procedure TWebApplication.ShowHelp;
var
  I: Integer;
begin
  Say('Paravel');
  Say('');
  Say(Format('  %s <command>', [ExtractFileName(ParamStr(0))]));
  Say('');
  for I := 0 to High(OwnCommands) do
    Say(Format('  %-18s %s', [OwnCommands[I, 0], OwnCommands[I, 1]]));
  for I := 0 to High(Commands) do
    Say(Format('  %-18s %s', [Commands[I].Name, Commands[I].Description]));
end;

procedure TWebApplication.RunCommand(const Name: string; const Args: TStringArray);
var
  I: Integer;
begin
  for I := 0 to High(Commands) do
    if Commands[I].Name = Name then
    begin
      Commands[I].Command(Args);
      Exit;
    end;
  if Name = 'serve' then
    Serve(Args)
  else if Name = 'migrate' then
    Migrate(Args)
  else if Name = 'migrate:rollback' then
    MigrateRollback(Args)
  else if Name = 'migrate:fresh' then
    MigrateFresh(Args)
  else if Name = 'migrate:status' then
    MigrateStatus
  else if Name = 'db:seed' then
  begin
    NeedForce(Args);
    RunSeeders(Note);
  end
  else if Name = 'route:list' then
    RouteList(Args)
  else if Name = 'key:generate' then
    KeyGenerate(Args)
  else if Name = 'storage:link' then
    StorageLink
  else if Name = 'down' then
    GoDown(Args)
  else if Name = 'up' then
    GoUp
  else if Name = 'session:clear' then
    SessionClear
  else if Name = 'vite:install' then
    ViteInstall
  else if Name = 'load:test' then
    RunLoadTest(Args)
  else if (Name = 'list') or (Name = 'help') or (Name = '--help') or (Name = '-h') then
    ShowHelp
  else
    raise EParavel.CreateFmt('There is no command "%s". The command list shows all of them.', [Name]);
end;

procedure TWebApplication.Run;
var
  Args: TStringArray;
  Name: string;
  I, First: Integer;
  Scope: TScope;
begin
  FindBase;
  LoadEnv(BasePath('.env'));
  { Only options: they are for the server. }
  Name := 'serve';
  First := 1;
  if (ParamCount > 0) and (not StartsWith('--', ParamStr(1)) or (ParamStr(1) = '--help')) then
  begin
    Name := ParamStr(1);
    First := 2;
  end;
  Args := nil;
  for I := First to ParamCount do
  begin
    SetLength(Args, Length(Args) + 1);
    Args[High(Args)] := ParamStr(I);
  end;
  Scope := nil;
  { Each request has a scope of its own. }
  if Name <> 'serve' then
    Scope := TScope.Create;
  try
    RunCommand(Name, Args);
  except
    on E: Exception do
    begin
      Say('Error: ' + E.Message);
      if (E is EDatabase) and (EDatabase(E).Sql <> '') then
        Say('  ' + EDatabase(E).Sql);
      ExitCode := 1;
    end;
  end;
  Scope.Free;
  DB.Disconnect;
end;

function TWebApplication.Handle(const Method, Target, Body, ContentType, Cookies,
  Headers: string): TServerReply;
var
  Request: TServerRequest;
  Line: string;
begin
  PrepareRoutes;
  Result := TServerReply.Create;
  Request := TServerRequest.Create;
  try
    Request.Method := Method;
    Request.Target := Target;
    Request.Body := Body;
    Request.RemoteAddress := '127.0.0.1';
    Request.Headers['Host'] := 'localhost';
    if Body <> '' then
      Request.Headers['Content-Type'] := ContentType;
    if Cookies <> '' then
      Request.Headers['Cookie'] := Cookies;
    for Line in SplitText(Headers, #10) do
      if Pos(':', Line) > 0 then
        Request.Headers[Trim(Copy(Line, 1, Pos(':', Line) - 1))] :=
          Trim(Copy(Line, Pos(':', Line) + 1, MaxInt));
    HandleRequest(Request, Result);
  finally
    Request.Free;
  end;
end;

{ locale:en,ko chooses one of these languages: the one in the session as locale, or the one
  that the browser asks for, or the first one. }
function ChooseLocale(Request: TRequest; const Next: TNext): TResponse;
var
  Wanted: string;
begin
  Wanted := '';
  if not Request.Stateless then
    Wanted := Request.Session['locale'].AsString;
  if (Wanted = '') or (IndexStr(Wanted, Next.Args) < 0) then
    Wanted := Request.PreferredLanguage(Next.Args);
  Lang.SetLocale(Wanted);
  Result := Next.Call(Request);
end;

initialization
  RegisterMiddleware('locale', ChooseLocale);
  InitCriticalSection(OutputLock);
  InitCriticalSection(TraceLock);
  SetTextCodePage(Output, CP_UTF8);
  Application := TWebApplication.Create;

finalization
  FreeAndNil(Application);
end.
