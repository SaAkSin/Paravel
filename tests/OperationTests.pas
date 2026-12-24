{ Tests of limits, of sessions in the database and of the maintenance }
unit OperationTests;

{$mode delphi}{$H+}

interface

procedure TestLimits;
procedure TestSessions;
procedure TestMaintenance;

implementation

uses
  SysUtils, DateUtils, Testing, Paravel.Support, Paravel.Database, Paravel.Model, Paravel.Server,
  Paravel.Http, Paravel.Routing, Paravel.Session, Paravel.Application, Paravel.Cache,
  Paravel.RateLimiter, Paravel.Maintenance, Paravel.Queue, Paravel.Schedule;

var
  { The last answer }
  Status: Integer;
  Body, Cookies: string;

function HeaderOf(Reply: TServerReply; const Name: string): string;
begin
  Result := Reply.Headers[Name];
end;

{ Asks as a browser that keeps its cookie. Returns one of the headers. }
function Ask(const Target: string; const Header: string = ''; const Headers: string = ''): string;
var
  Reply: TServerReply;
  Cookie: string;
begin
  Reply := Application.Handle('GET', Target, '', '', Cookies, Headers);
  try
    Status := Reply.Status;
    Body := Reply.Body;
    Result := HeaderOf(Reply, Header);
    Cookie := Reply.Headers['Set-Cookie'];
    if Cookie <> '' then
      Cookies := Copy(Cookie, 1, Pos(';', Cookie) - 1);
  finally
    Reply.Free;
  end;
end;

{ Limits }

function LimitedPage(Request: TRequest): TResponse;
begin
  Result := PlainText('through');
end;

function TwoLimits(Request: TRequest): TLimits;
begin
  if Request.Has('free') then Exit(nil);
  Result := [Limit.PerMinute(3).By('all'), Limit.PerHour(2).By(Request.Input('who').AsString)];
end;

procedure TestCounts(const Name: string);
begin
  CheckEquals(0, RateLimiter.Attempts('a'), Name + ': nothing yet');
  CheckEquals(0, RateLimiter.AvailableIn('a'), Name + ': no need to wait');
  CheckEquals(1, RateLimiter.Hit('a', 100), Name + ': the first');
  CheckEquals(2, RateLimiter.Hit('a', 5), Name + ': the second');
  Check(RateLimiter.AvailableIn('a') in [98..100], Name + ': the first one starts the time');
  Check(RateLimiter.TooMany('a', 2) and not RateLimiter.TooMany('a', 3), Name + ': too many');
  CheckEquals(1, RateLimiter.Remaining('a', 3), Name + ': how many are left');
  CheckEquals(0, RateLimiter.Attempts('A'), Name + ': another key');
  RateLimiter.Clear('a');
  CheckEquals(0, RateLimiter.Attempts('a'), Name + ': cleared');
  RateLimiter.Hit('short', 1);
  Sleep(2100);
  CheckEquals(1, RateLimiter.Hit('short', 1), Name + ': the time is over');
end;

procedure TestLimits;
var
  I: Integer;
begin
  SetEnv('THROTTLE_STORE', '');
  SetEnv('CACHE_STORE', 'file');
  TestCounts('memory');
  Check(not Cache.Has('throttle:short'), 'not in the files');
  SetEnv('CACHE_STORE', 'database');
  TestCounts('database');
  CheckEquals(1, Table('cache').Where('key', 'like', '%throttle:%').Count, 'in the table');
  { One route with two limits }
  Ask('/limited?who=kim');
  CheckEquals(200, Status, 'the first');
  CheckEquals('0', Ask('/limited?who=kim', 'X-RateLimit-Remaining'), 'the tighter one is shown');
  CheckEquals('3', Ask('/limited?who=lee', 'X-RateLimit-Limit'), 'now the one for all');
  { The limit for all counts first. }
  Check(StrToIntDef(Ask('/limited?who=park', 'Retry-After'), 0) in [50..60], 'when to come back');
  CheckEquals(429, Status, 'too many for all');
  for I := 1 to 5 do
    Ask('/limited?free=1');
  CheckEquals(200, Status, 'no limit');
  Ask('/unknown-limit');
  CheckEquals(500, Status, 'a limit that nobody has defined');
  SetEnv('CACHE_STORE', 'file');
end;

{ Sessions }

function CountVisits(Request: TRequest): TResponse;
begin
  Request.Session['visits'] := Request.Session['visits'].AsInteger + 1;
  if Request.Has('again') then
    Request.Session.Regenerate;
  if Request.Has('open') then
    { Never committed }
    DB.Connection.BeginTransaction;
  Result := PlainText(Request.Session['visits'].AsString);
end;

type
  TSessionTable = class(TMigration)
  public
    procedure Up; override;
  end;

procedure TSessionTable.Up;
begin
  TSession.CreateTable;
end;

function Rows: Integer;
begin
  Result := Table('sessions').Count;
end;

procedure TestSessions;
var
  Old: string;
begin
  SetEnv('SESSION_DRIVER', 'database');
  RegisterMigration('2026_01_01_000003_create_sessions_table', TSessionTable);
  RunMigrations;
  Cookies := '';
  Ask('/visits');
  Ask('/visits');
  CheckEquals('2', Body, 'the values stay');
  CheckEquals(1, Rows, 'one row');
  Check(DB.Select('select * from `sessions` where `id` = ?', [Copy(Cookies, Pos('=', Cookies) + 1,
    MaxInt)]) = nil, 'the number of the cookie is not in the table');
  Old := Cookies;
  Ask('/visits?again=1');
  Check(Cookies <> Old, 'a new number');
  CheckEquals(1, Rows, 'the old row is gone');
  Ask('/visits?open=1');
  Ask('/visits');
  CheckEquals('5', Body, 'an open transaction takes nothing away');
  Old := Cookies;
  Cookies := 'paravel_session=' + StringOfChar('a', 40);
  Ask('/visits');
  CheckEquals('1', Body, 'a number that the browser has chosen');
  Check(Pos(StringOfChar('a', 40), Cookies) = 0, 'is not taken');
  Cookies := Old;
  DB.Statement('update `sessions` set `last_activity` = ?', [DateTimeToUnix(Now, False) - 121 * 60]);
  Ask('/visits');
  CheckEquals('1', Body, 'too old');
  Check(TSession.DeleteAll > 0, 'all of them');
  CheckEquals(0, Rows, 'are gone');
  SetEnv('SESSION_DRIVER', 'redis');
  Ask('/visits');
  CheckEquals(500, Status, 'an unknown driver');
  SetEnv('SESSION_DRIVER', 'file');
  Cookies := '';
end;

{ Maintenance }

procedure Nothing;
begin
end;

procedure TestMaintenance;
var
  Count: Integer;
  Old: string;
  Options: TWorkOptions;
begin
  SaveText(BasePath('public/plain.css'), 'a {}');
  Application.RunCommand('down', ['--retry=30', '--refresh=9', '--secret=let me in',
    '--except=/limited,api/*']);
  CheckEquals('30', Ask('/visits', 'Retry-After'), 'when to come back');
  CheckEquals(503, Status, 'down');
  CheckHas('Service Unavailable', Body, 'the page');
  CheckEquals('9', Ask('/visits', 'Refresh'), 'the browser asks again');
  Ask('/visits', '', 'Accept: application/json');
  CheckHas('{"message":', Body, 'JSON for a program');
  Ask('/plain.css');
  CheckEquals(200, Status, 'files are there');
  Ask('/limited?free=1');
  CheckEquals(200, Status, 'an exception');
  Ask('/let me');
  CheckEquals(503, Status, 'a wrong secret');
  CheckEquals('', Cookies, 'and no cookie');
  Check(Ask('/let%20me%20in', 'Location') <> '', 'the secret leads to the start');
  CheckEquals(302, Status, 'at once');
  Old := Cookies;
  Ask('/limited?free=1&x=/visits');
  Cookies := Old;
  Ask('/visits');
  CheckEquals('1', Body, 'the cookie lets in');
  Cookies := Copy(Old, 1, Length(Old) - 1) + 'x';
  Ask('/visits');
  CheckEquals(503, Status, 'a wrong signature');
  { The page of the project }
  Cookies := '';
  SaveText(BasePath('resources/views/errors/503.blade.html'), 'Back at {{ $status }}');
  Ask('/visits');
  CheckEquals('Back at 503', Body, 'a page of its own');
  DeleteFile(BasePath('resources/views/errors/503.blade.html'));
  { Tasks and jobs }
  Count := Schedule.Count;
  Schedule.Call('left out', Nothing);
  Schedule.Call('always', Nothing).EvenInMaintenanceMode;
  Check(not Schedule.Task(Count).IsDue(Now), 'a task is left out');
  Check(Schedule.Task(Count + 1).IsDue(Now), 'but for this one');
  DB.Statement('insert into `jobs` (`queue`, `payload`, `attempts`, `available_at`, `created_at`) ' +
    'values (?, ?, 0, 0, 0)', ['default', '{"job":"TUnknown","data":{}}']);
  Options := DefaultWork;
  Options.StopWhenEmpty := True;
  CheckEquals(0, WorkQueue(Options), 'jobs wait');
  Options.Force := True;
  CheckEquals(1, WorkQueue(Options), 'unless they must not');
  Application.RunCommand('up', nil);
  Ask('/visits');
  CheckEquals(200, Status, 'up again');
  Check(not Maintenance.Up, 'it was up');
  Cookies := '';
end;

procedure Routes;
begin
  Route.Get('/limited', LimitedPage).Middleware(['throttle:two']);
  Route.Get('/unknown-limit', LimitedPage).Middleware(['throttle:nobody']);
  Route.Get('/visits', CountVisits);
end;

initialization
  RateLimiter.Define('two', TwoLimits);
  RegisterRoutes(Routes);
end.
