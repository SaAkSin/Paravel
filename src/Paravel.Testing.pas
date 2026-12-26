{ Tests for programs with Paravel, as Laravel has them: tests/Unit for single classes, and
  tests/Feature for requests, with everything between the route and the database.

    type
      TNoteTest = class(TFeatureTestCase)
      protected
        procedure SetUp; override;
      published
        procedure TestANoteCanBeAdded;
      end;

    procedure TNoteTest.SetUp;
    begin
      inherited SetUp;
      RefreshDatabase;
    end;

    procedure TNoteTest.TestANoteCanBeAdded;
    begin
      Post('/notes', ['body', 'Milk']).AssertRedirect('/');
      Get('/').AssertOk.AssertSee('Milk');
      AssertDatabaseHas('notes', ['body', 'Milk']);
    end;

    initialization
      RegisterTest(TNoteTest);

  The published methods are the tests. The program of the tests calls RunTests, and
  Paravel.TestRunner tells what its command line can be.

  Tests never use the database of .env. They have SQLite in memory, or what .env.testing
  says. }
unit Paravel.Testing;

{$mode delphi}{$H+}
{ See Paravel.TestRunner }
{$stackframes on}

interface

uses
  Paravel.Application, SysUtils, Classes, fpcunit, Paravel.Support, Paravel.Server,
  Paravel.Model, Paravel.Queue, Paravel.Events, Paravel.Notifications, Paravel.Ai,
  Paravel.TestRunner;

type
  { For tests/Unit: Check, CheckEquals and so on, as in DUnit. Models and views live until
    the end of the test. }
  TTestCase = class(TCheckCase)
  private
    FScope: TScope;
  protected
    procedure RunBare; override;
  public
    { The clock of Paravel stands still at this time until the test ends. Now, Date and Time are
      those of Paravel.Support. }
    procedure TravelTo(At: TDateTime); overload;
    { '2026-01-31' or '2026-01-31 09:30:00' }
    procedure TravelTo(const At: string); overload;
    { So many seconds on, or back when they are negative }
    procedure Travel(Seconds: Int64);
    { Only stops the clock }
    procedure FreezeTime;
    { The real time again }
    procedure TravelBack;
  end;
  TTestCaseClass = class of TTestCase;

  { What came back. Each check returns the response again, for the next one. }
  ITestResponse = interface
    function AssertStatus(Status: Integer): ITestResponse;
    { 200 }
    function AssertOk: ITestResponse;
    { 201 }
    function AssertCreated: ITestResponse;
    { 204 }
    function AssertNoContent: ITestResponse;
    { 401 }
    function AssertUnauthorized: ITestResponse;
    { 403 }
    function AssertForbidden: ITestResponse;
    { 404 }
    function AssertNotFound: ITestResponse;
    { 422 }
    function AssertUnprocessable: ITestResponse;
    { Any 2xx }
    function AssertSuccessful: ITestResponse;
    { Leads to another page. Without Target, to any. }
    function AssertRedirect(const Target: string = ''): ITestResponse;
    { The text as a reader sees it: AssertSee('a < b') finds a &lt; b. }
    function AssertSee(const Text: string): ITestResponse;
    function AssertDontSee(const Text: string): ITestResponse;
    { With tags }
    function AssertSeeHtml(const Html: string): ITestResponse;
    function AssertDontSeeHtml(const Html: string): ITestResponse;
    function AssertSeeInOrder(const Texts: array of string): ITestResponse;
    { The value at a place in the JSON: AssertJsonPath('user.name', 'Kim') }
    function AssertJsonPath(const Path: string; const Value: TData): ITestResponse;
    { The number of elements at Path, or of all with '' }
    function AssertJsonCount(Count: Integer; const Path: string = ''): ITestResponse;
    function AssertHeader(const Name: string; const Value: string = ''): ITestResponse;
    function AssertSessionHas(const Name: string): ITestResponse; overload;
    function AssertSessionHas(const Name: string; const Value: TData): ITestResponse; overload;
    { The fields that were wrong in a form }
    function AssertSessionHasErrors(const Fields: array of string): ITestResponse;
    function AssertSessionHasNoErrors: ITestResponse;
    { The same for JSON }
    function AssertJsonValidationErrors(const Fields: array of string): ITestResponse;
    function Status: Integer;
    function Content: string;
    function Header(const Name: string): string;
    function Json(const Path: string = ''): TData;
    { Writes the page into the output of the test }
    function Dump: ITestResponse;
  end;

  { A Livewire component without its page. Everything that changes it is a request, as in a browser,
    and the checks are about what the last one has left. }
  ILivewireTest = interface
    { As wire:model does }
    function SetValue(const Name: string; const Value: TData): ILivewireTest;
    { Several in one request, with names and values in turn }
    function Fill(const Values: array of TData): ILivewireTest;
    { An action, as wire:click="remove(5)" does: Call('remove', [5]) }
    function Call(const Action: string): ILivewireTest; overload;
    function Call(const Action: string; const Args: array of TData): ILivewireTest; overload;
    { An event for the component. Values are names and values in turn. }
    function Dispatch(const Event: string): ILivewireTest; overload;
    function Dispatch(const Event: string; const Values: array of TData): ILivewireTest; overload;
    { Shows it once more }
    function Refresh: ILivewireTest;

    { A property, with dots for a part of it: AssertValue('tags.0', 'new'). A model is its key. }
    function AssertValue(const Name: string; const Value: TData): ILivewireTest;
    function AssertSee(const Text: string): ILivewireTest;
    function AssertDontSee(const Text: string): ILivewireTest;
    function AssertSeeHtml(const Html: string): ILivewireTest;
    function AssertDontSeeHtml(const Html: string): ILivewireTest;
    function AssertSeeInOrder(const Texts: array of string): ILivewireTest;
    { What was wrong with the values }
    function AssertHasErrors(const Fields: array of string): ILivewireTest;
    function AssertHasNoErrors: ILivewireTest;
    { Events that the component has sent }
    function AssertDispatched(const Event: string): ILivewireTest;
    function AssertNotDispatched(const Event: string): ILivewireTest;
    { Without Target, to any page }
    function AssertRedirect(const Target: string = ''): ILivewireTest;
    function AssertNoRedirect: ILivewireTest;
    { When an action has ended with an error. All other checks need 200. }
    function AssertStatus(Status: Integer): ILivewireTest;
    function AssertForbidden: ILivewireTest;
    function AssertNotFound: ILivewireTest;

    function Value(const Name: string): TData;
    { What the action of the last Call has given back to the script, or NULL }
    function Returned: TData;
    { Without the values that the browser keeps }
    function Html: string;
  end;

  { For tests/Feature. Each test is a browser of its own, with cookies and a session. }
  TFeatureTestCase = class(TTestCase)
  private
    FCookies: TStringList;
    FHeaders, FOnce: string;
    FFollow: Boolean;
    function SessionId: string;
    procedure KeepCookies(Reply: TServerReply);
    procedure ChangeSession(const Names: array of TData);
    function ShowComponent(const Name: string; const Params: TData): ITestResponse;
    function UpdateComponent(const Body: string): ITestResponse;
    { Whether there is such a row }
    function CountRows(const Table: string; const Values: array of TData): Int64;
  protected
    procedure RunBare; override;
  public
    { Any request. Data has names and values in turn. }
    function Call(const Method, Path: string; const Data: array of TData;
      Json: Boolean = False): ITestResponse;
    function Get(const Path: string): ITestResponse;
    { With the token that forms need }
    function Post(const Path: string; const Data: array of TData): ITestResponse; overload;
    function Post(const Path: string): ITestResponse; overload;
    function Put(const Path: string; const Data: array of TData): ITestResponse;
    function Patch(const Path: string; const Data: array of TData): ITestResponse;
    function Delete(const Path: string): ITestResponse;
    { The body is JSON, and the answer should be JSON too. }
    function GetJson(const Path: string): ITestResponse;
    function PostJson(const Path: string; const Data: array of TData): ITestResponse;
    function PutJson(const Path: string; const Data: array of TData): ITestResponse;
    function PatchJson(const Path: string; const Data: array of TData): ITestResponse;
    function DeleteJson(const Path: string): ITestResponse;

    { A component that is only there for the test, with parameters as in <livewire:name>. The name can
      have a query for values in the address: Livewire('post-list?search=milk') }
    function Livewire(const Name: string): ILivewireTest; overload;
    function Livewire(const Name: string; const Params: array of TData): ILivewireTest; overload;

    { For all following requests of this test }
    procedure WithHeader(const Name, Value: string);
    procedure WithCookie(const Name, Value: string);
    { What a cookie has now, or '' }
    function Cookie(const Name: string): string;
    { Names and values in turn: WithSession(['user', 5]) }
    procedure WithSession(const Values: array of TData);
    { This user has logged in, for all following requests }
    procedure ActingAs(User: TModel);
    { The same for an API: all following requests have a token with these abilities. The
      table of Paravel.Tokens has to be there. }
    procedure ActingWithToken(User: TModel; const Abilities: array of string);
    { For the next request: goes on until a page comes }
    procedure FollowingRedirects;

    { Makes the tables, and undoes at the end of the test what it writes into them. Call it
      in SetUp. }
    procedure RefreshDatabase;
    { Runs the seeders }
    procedure Seed;
    { Names and values of columns in turn }
    procedure AssertDatabaseHas(const Table: string; const Values: array of TData);
    procedure AssertDatabaseMissing(const Table: string; const Values: array of TData);
    procedure AssertDatabaseCount(const Table: string; Count: Integer);

    { Whether this user, or anybody, has logged in }
    procedure AssertAuthenticated(User: TModel = nil);
    procedure AssertGuest;

    { Mails are never sent in tests. Address can be '' for anybody. }
    procedure AssertMailSent(const Mailable: string; const Address: string = '');
    procedure AssertNothingMailed;
    { After Queue.Fake. Without it, tests do each job at once. }
    procedure AssertPushed(JobClass: TJobClass; Count: Integer = -1);
    { These jobs, one after the other }
    procedure AssertChained(const Jobs: array of TJobClass);
    { A batch with this name, and with so many jobs }
    procedure AssertBatched(const Name: string; Count: Integer = -1);
    procedure AssertNothingPushed;
    { After Notify.Fake. Channel can be '' for any. }
    procedure AssertNotified(User: TModel; Notification: TNotificationClass;
      const Channel: string = '');
    procedure AssertNothingNotified;
    { After Broadcast.Fake. Channel can be '' for any. }
    procedure AssertBroadcast(const Event: string; const Channel: string = '');
    procedure AssertNothingBroadcast;
    { After Ai.Fake. Text can have * for any text. }
    procedure AssertPrompted(Agent: TAgentClass; const Text: string = '*');
    procedure AssertNothingPrompted;
    { After Event.Fake }
    procedure AssertDispatched(EventClass: TEventClass; Count: Integer = -1);
    { After Http.Fake. Url can have * for any text. }
    procedure AssertHttpSent(const Url: string; const Method: string = '');
    procedure AssertNothingHttpSent;
    { After Process.Fake. Command can have * for any text: "git push*" }
    procedure AssertProcessRan(const Command: string);
    procedure AssertNothingRan;
  end;

{ Called by the unit with the tests, in its initialization }
procedure RegisterTest(TestClass: fpcunit.TTestCaseClass);
{ The whole program of the tests }
procedure RunTests;

implementation

uses
  {$ifdef UNIX}BaseUnix,{$endif} StrUtils, DateUtils, testregistry, Paravel.Platform,
  Paravel.Database, Paravel.Session, Paravel.Cache, Paravel.Broadcast, Paravel.HttpClient,
  Paravel.Process, Paravel.Routing, Paravel.Http, Paravel.Livewire, Paravel.Mail, Paravel.Storage, Paravel.Tokens, Paravel.Lang, Paravel.RateLimiter;

type
  TTestResponse = class(TInterfacedObject, ITestResponse)
  private
    FBody, FRequest, FError, FSession: string;
    FHeaders: THeaders;
    FStatus: Integer;
    procedure Fail(const Text: string);
    procedure FailStatus(const Expected: string);
    { A value of the session as the next request would find it }
    function SessionValue(const Name: string): TData;
    { The text of the page }
    function PlainBody: string;
    function CheckFields(const Errors: TData; const Fields: array of string): ITestResponse;
  public
    constructor Create(Reply: TServerReply; const Request, Error, Session: string);
    { Only a part of a page }
    constructor CreatePart(const Body, Request: string);
    destructor Destroy; override;
    function AssertStatus(Status: Integer): ITestResponse;
    function AssertOk: ITestResponse;
    function AssertCreated: ITestResponse;
    function AssertNoContent: ITestResponse;
    function AssertUnauthorized: ITestResponse;
    function AssertForbidden: ITestResponse;
    function AssertNotFound: ITestResponse;
    function AssertUnprocessable: ITestResponse;
    function AssertSuccessful: ITestResponse;
    function AssertRedirect(const Target: string): ITestResponse;
    function AssertSee(const Text: string): ITestResponse;
    function AssertDontSee(const Text: string): ITestResponse;
    function AssertSeeHtml(const Html: string): ITestResponse;
    function AssertDontSeeHtml(const Html: string): ITestResponse;
    function AssertSeeInOrder(const Texts: array of string): ITestResponse;
    function AssertJsonPath(const Path: string; const Value: TData): ITestResponse;
    function AssertJsonCount(Count: Integer; const Path: string): ITestResponse;
    function AssertHeader(const Name, Value: string): ITestResponse;
    function AssertSessionHas(const Name: string): ITestResponse; overload;
    function AssertSessionHas(const Name: string; const Value: TData): ITestResponse; overload;
    function AssertSessionHasErrors(const Fields: array of string): ITestResponse;
    function AssertSessionHasNoErrors: ITestResponse;
    function AssertJsonValidationErrors(const Fields: array of string): ITestResponse;
    function Status: Integer;
    function Content: string;
    function Header(const Name: string): string;
    function Json(const Path: string): TData;
    function Dump: ITestResponse;
  end;

  TLivewireTest = class(TInterfacedObject, ILivewireTest)
  private
    { The test, which lives longer }
    FCase: TFeatureTestCase;
    FName, FSnapshot, FHtml, FRedirect: string;
    { After the last request }
    FEffects: TData;
    FResponse: ITestResponse;
    procedure Read(const Html: string);
    procedure Update(const Updates: TData; const Calls: array of TData);
    procedure Fail(const Text: string);
    { Fails when the last request did }
    procedure NeedAnswer;
    function Page: ITestResponse;
    function HasDispatched(const Event: string): Boolean;
  public
    constructor Create(ACase: TFeatureTestCase; const Name: string; const Params: TData);
    function SetValue(const Name: string; const Value: TData): ILivewireTest;
    function Fill(const Values: array of TData): ILivewireTest;
    function Call(const Action: string): ILivewireTest; overload;
    function Call(const Action: string; const Args: array of TData): ILivewireTest; overload;
    function Dispatch(const Event: string): ILivewireTest; overload;
    function Dispatch(const Event: string; const Values: array of TData): ILivewireTest; overload;
    function Refresh: ILivewireTest;
    function AssertValue(const Name: string; const Value: TData): ILivewireTest;
    function AssertSee(const Text: string): ILivewireTest;
    function AssertDontSee(const Text: string): ILivewireTest;
    function AssertSeeHtml(const Html: string): ILivewireTest;
    function AssertDontSeeHtml(const Html: string): ILivewireTest;
    function AssertSeeInOrder(const Texts: array of string): ILivewireTest;
    function AssertHasErrors(const Fields: array of string): ILivewireTest;
    function AssertHasNoErrors: ILivewireTest;
    function AssertDispatched(const Event: string): ILivewireTest;
    function AssertNotDispatched(const Event: string): ILivewireTest;
    function AssertRedirect(const Target: string): ILivewireTest;
    function AssertNoRedirect: ILivewireTest;
    function AssertStatus(Status: Integer): ILivewireTest;
    function AssertForbidden: ILivewireTest;
    function AssertNotFound: ILivewireTest;
    function Value(const Name: string): TData;
    function Returned: TData;
    function Html: string;
  end;

const
  { The page with nothing but the component that a test wants }
  ComponentPath = '/livewire/test-component';

var
  { For this page }
  ShownName: string;
  ShownParams: TData;
  { What went wrong in the last request with 500 }
  LastError: string;
  SessionPath: string;
  { The database of .env, which tests must not touch }
  RealDatabase: string;
  HasTables: Boolean = False;

{ What fpcunit says about two values. An IDE shows them below each other. }
function Compared(const Text, Expected, Actual: string): string;
begin
  Result := Text + ' expected: <' + Expected + '> but was: <' + Actual + '>';
end;

procedure RememberError(E: Exception);
begin
  LastError := E.ClassName + ': ' + E.Message;
end;

{ TTestCase }

procedure TTestCase.RunBare;
begin
  FScope := TScope.Create;
  try
    inherited RunBare;
  finally
    StartClock;
    FreeAndNil(FScope);
  end;
end;

procedure TTestCase.TravelTo(At: TDateTime);
begin
  StopClock(At);
end;

procedure TTestCase.TravelTo(const At: string);
var
  Time: TDateTime;
begin
  if not TryParseDateTime(At, Time) then
    raise EParavel.CreateFmt('"%s" is not a time.', [At]);
  StopClock(Time);
end;

procedure TTestCase.Travel(Seconds: Int64);
begin
  StopClock(IncSecond(Now, Seconds));
end;

procedure TTestCase.FreezeTime;
begin
  StopClock(Now);
end;

procedure TTestCase.TravelBack;
begin
  StartClock;
end;

{ TTestResponse }

constructor TTestResponse.Create(Reply: TServerReply; const Request, Error, Session: string);
begin
  inherited Create;
  FStatus := Reply.Status;
  FBody := Reply.Body;
  if Reply.FileName <> '' then
    FBody := Copy(ReadFileText(Reply.FileName), Reply.FileStart + 1, Reply.FileSize);
  FHeaders := THeaders.Create;
  FHeaders.Assign(Reply.Headers);
  FRequest := Request;
  FError := Error;
  FSession := Session;
end;

constructor TTestResponse.CreatePart(const Body, Request: string);
begin
  inherited Create;
  FStatus := 200;
  FBody := Body;
  FHeaders := THeaders.Create;
  FRequest := Request;
end;

destructor TTestResponse.Destroy;
begin
  FHeaders.Free;
  inherited Destroy;
end;

procedure TTestResponse.Fail(const Text: string);
var
  S: string;
begin
  S := FRequest + ': ' + Text;
  { This is what the reader has to know, and not that the status is 500. }
  if FError <> '' then
    S := S + #10 + FError;
  raise EAssertionFailedError.Create(S);
end;

procedure TTestResponse.FailStatus(const Expected: string);
var
  Text: string;
  Errors: TData;
begin
  Text := Compared('the status', Expected, IntToStr(FStatus));
  if (FStatus in [201..255]) or (FStatus = 302) and (FHeaders['Location'] <> '') then
    Text := Text + #10'It leads to ' + FHeaders['Location'];
  Errors := SessionValue('errors');
  if Errors.Count > 0 then
    Text := Text + #10'The form has errors: ' + ToJson(Errors)
  else if (FStatus = 422) then
    Text := Text + #10 + FBody;
  Fail(Text);
end;

function TTestResponse.SessionValue(const Name: string): TData;
var
  Session: TSession;
begin
  Result := TData.Null;
  if FSession = '' then Exit;
  Session := TSession.Create(FSession);
  try
    { A session that is gone gets another number. }
    if Session.Id = FSession then
      Result := Session[Name];
  finally
    Session.Free;
  end;
end;

function TTestResponse.PlainBody: string;
var
  I: Integer;
  InTag: Boolean;
begin
  { Tags are taken out, so that a text is found though a part of it is bold. }
  SetLength(Result, 0);
  InTag := False;
  for I := 1 to Length(FBody) do
    if (FBody[I] = '<') and (I < Length(FBody)) and (FBody[I + 1] in ['a'..'z', 'A'..'Z', '/', '!']) then
      InTag := True
    else if InTag then
      InTag := FBody[I] <> '>'
    else
      Result := Result + FBody[I];
end;

function TTestResponse.AssertStatus(Status: Integer): ITestResponse;
begin
  Result := Self;
  if FStatus <> Status then
    FailStatus(IntToStr(Status));
end;

function TTestResponse.AssertOk: ITestResponse;
begin
  Result := AssertStatus(200);
end;

function TTestResponse.AssertCreated: ITestResponse;
begin
  Result := AssertStatus(201);
end;

function TTestResponse.AssertNoContent: ITestResponse;
begin
  Result := AssertStatus(204);
  if FBody <> '' then
    Fail('the answer is not empty.');
end;

function TTestResponse.AssertUnauthorized: ITestResponse;
begin
  Result := AssertStatus(401);
end;

function TTestResponse.AssertForbidden: ITestResponse;
begin
  Result := AssertStatus(403);
end;

function TTestResponse.AssertNotFound: ITestResponse;
begin
  Result := AssertStatus(404);
end;

function TTestResponse.AssertUnprocessable: ITestResponse;
begin
  Result := AssertStatus(422);
end;

function TTestResponse.AssertSuccessful: ITestResponse;
begin
  Result := Self;
  if (FStatus < 200) or (FStatus > 299) then
    FailStatus('2xx');
end;

{ Without the server, as http://localhost/a and /a are the same place here }
function PathOf(const Url: string): string;
begin
  Result := Url;
  if StartsText('http://localhost', Result) and
    ((Length(Result) = 16) or (Result[17] in ['/', '?', ':'])) then
  begin
    System.Delete(Result, 1, 16);
    if StartsStr(':', Result) then
      System.Delete(Result, 1, PosEx('/', Result + '/', 1) - 1);
  end;
  if (Result = '') or (Result[1] = '?') then
    Result := '/' + Result;
end;

function TTestResponse.AssertRedirect(const Target: string): ITestResponse;
begin
  Result := Self;
  if (FStatus <> 201) and ((FStatus < 301) or (FStatus > 308) or (FStatus = 304)) then
    FailStatus('3xx');
  if (Target <> '') and (PathOf(Target) <> PathOf(FHeaders['Location'])) then
    Fail(Compared('the redirect', PathOf(Target), PathOf(FHeaders['Location'])));
end;

function TTestResponse.AssertSee(const Text: string): ITestResponse;
begin
  Result := Self;
  if (Pos(EscapeHtml(Text), FBody) = 0) and (Pos(EscapeHtml(Text), PlainBody) = 0) then
    Fail('"' + Text + '" is not in the page.');
end;

function TTestResponse.AssertDontSee(const Text: string): ITestResponse;
begin
  Result := Self;
  if (Pos(EscapeHtml(Text), FBody) > 0) or (Pos(EscapeHtml(Text), PlainBody) > 0) then
    Fail('"' + Text + '" is in the page.');
end;

function TTestResponse.AssertSeeHtml(const Html: string): ITestResponse;
begin
  Result := Self;
  if Pos(Html, FBody) = 0 then
    Fail('"' + Html + '" is not in the page.');
end;

function TTestResponse.AssertDontSeeHtml(const Html: string): ITestResponse;
begin
  Result := Self;
  if Pos(Html, FBody) > 0 then
    Fail('"' + Html + '" is in the page.');
end;

function TTestResponse.AssertSeeInOrder(const Texts: array of string): ITestResponse;
var
  Plain: string;
  I, At: Integer;
begin
  Result := Self;
  Plain := PlainBody;
  At := 1;
  for I := 0 to High(Texts) do
  begin
    At := PosEx(EscapeHtml(Texts[I]), Plain, At);
    if At = 0 then
      Fail('"' + Texts[I] + '" is not in the page' + IfThen(I > 0, ' after "' +
        Texts[I - 1 + Ord(I = 0)] + '"') + '.');
    Inc(At, Length(EscapeHtml(Texts[I])));
  end;
end;

function TTestResponse.Json(const Path: string): TData;
begin
  Result := TData.Null;
  try
    Result := ParseJson(FBody);
  except
    on E: EParavel do Fail('the answer is not JSON.');
  end;
  if Path <> '' then
    Result := Result.Get(Path);
end;

function TTestResponse.AssertJsonPath(const Path: string; const Value: TData): ITestResponse;
var
  Found: TData;
begin
  Result := Self;
  Found := Json(Path);
  { As JSON, so that "5" and 5 are different }
  if ToJson(Found) <> ToJson(Value) then
    Fail(Compared(Path, ToJson(Value), ToJson(Found)));
end;

function TTestResponse.AssertJsonCount(Count: Integer; const Path: string): ITestResponse;
var
  Found: TData;
begin
  Result := Self;
  Found := Json(Path);
  if not (Found.Kind in [dkList, dkMap]) then
    Fail(IfThen(Path = '', 'the answer', Path) + ' is not a list.');
  if Found.Count <> Count then
    Fail(Compared('the elements of ' + IfThen(Path = '', 'the answer', Path), IntToStr(Count),
      IntToStr(Found.Count)));
end;

function TTestResponse.AssertHeader(const Name, Value: string): ITestResponse;
begin
  Result := Self;
  if not FHeaders.Has(Name) then
    Fail('there is no header ' + Name + '.');
  if (Value <> '') and (FHeaders[Name] <> Value) then
    Fail(Compared('the header ' + Name, Value, FHeaders[Name]));
end;

function TTestResponse.AssertSessionHas(const Name: string): ITestResponse;
begin
  Result := Self;
  if SessionValue(Name).IsNull then
    Fail('the session has no "' + Name + '".');
end;

function TTestResponse.AssertSessionHas(const Name: string; const Value: TData): ITestResponse;
begin
  Result := AssertSessionHas(Name);
  if not SessionValue(Name).Equals(Value) then
    Fail(Compared('"' + Name + '" in the session', Value.AsString, SessionValue(Name).AsString));
end;

function TTestResponse.CheckFields(const Errors: TData; const Fields: array of string): ITestResponse;
var
  I: Integer;
begin
  Result := Self;
  if Errors.Count = 0 then
    Fail('there are no errors in the input.');
  for I := 0 to High(Fields) do
    if not Errors.Has(Fields[I]) then
      Fail('there is no error for "' + Fields[I] + '", but there is ' + ToJson(Errors));
end;

function TTestResponse.AssertSessionHasErrors(const Fields: array of string): ITestResponse;
begin
  Result := CheckFields(SessionValue('errors'), Fields);
end;

function TTestResponse.AssertSessionHasNoErrors: ITestResponse;
begin
  Result := Self;
  if SessionValue('errors').Count > 0 then
    Fail('the form has errors: ' + ToJson(SessionValue('errors')));
end;

function TTestResponse.AssertJsonValidationErrors(const Fields: array of string): ITestResponse;
begin
  Result := AssertStatus(422);
  CheckFields(Json('errors'), Fields);
end;

function TTestResponse.Status: Integer;
begin
  Result := FStatus;
end;

function TTestResponse.Content: string;
begin
  Result := FBody;
end;

function TTestResponse.Header(const Name: string): string;
begin
  Result := FHeaders[Name];
end;

function TTestResponse.Dump: ITestResponse;
begin
  Result := Self;
  WriteLn(FRequest, '  ', FStatus);
  WriteLn(FBody);
end;

{ TLivewireTest }

{ The value of the first attribute with this name, without the attribute in Html }
function TakeAttribute(var Html: string; const Name: string): string;
var
  First, Last: Integer;
begin
  Result := '';
  First := Pos(' ' + Name + '="', Html);
  if First = 0 then Exit;
  Last := PosEx('"', Html, First + Length(Name) + 3);
  Result := Copy(Html, First + Length(Name) + 3, Last - First - Length(Name) - 3);
  System.Delete(Html, First, Last - First + 1);
  Result := StringReplace(Result, '&quot;', '"', [rfReplaceAll]);
  Result := StringReplace(Result, '&#039;', '''', [rfReplaceAll]);
  Result := StringReplace(Result, '&lt;', '<', [rfReplaceAll]);
  Result := StringReplace(Result, '&gt;', '>', [rfReplaceAll]);
  Result := StringReplace(Result, '&amp;', '&', [rfReplaceAll]);
end;

constructor TLivewireTest.Create(ACase: TFeatureTestCase; const Name: string; const Params: TData);
begin
  inherited Create;
  FCase := ACase;
  FName := Name;
  FEffects := TData.Map;
  FResponse := FCase.ShowComponent(Name, Params);
  if FResponse.Status = 200 then
    Read(FResponse.Content)
  else if FResponse.Status = 302 then
    FRedirect := FResponse.Header('Location');
end;

procedure TLivewireTest.Read(const Html: string);
var
  Effects: string;
begin
  FHtml := Html;
  FSnapshot := TakeAttribute(FHtml, 'wire:snapshot');
  Effects := TakeAttribute(FHtml, 'wire:effects');
  if Effects <> '' then
    FEffects := ParseJson(Effects);
  { Those of the components in it }
  while TakeAttribute(FHtml, 'wire:snapshot') <> '' do;
  while TakeAttribute(FHtml, 'wire:effects') <> '' do;
end;

procedure TLivewireTest.Update(const Updates: TData; const Calls: array of TData);
var
  Answer: TData;
begin
  if FSnapshot = '' then
    Fail('the component is not there.');
  FResponse := FCase.UpdateComponent(LivewirePayload(FSnapshot, '', Updates, Calls));
  FEffects := TData.Map;
  FRedirect := '';
  if FResponse.Status <> 200 then Exit;
  Answer := FResponse.Json['components'].At(0);
  FSnapshot := Answer['snapshot'].AsString;
  FEffects := Answer['effects'];
  FRedirect := FEffects['redirect'].AsString;
  if FEffects.Has('html') then
    FHtml := FEffects['html'].AsString;
end;

procedure TLivewireTest.Fail(const Text: string);
begin
  raise EAssertionFailedError.Create('The component ' + FName + ': ' + Text);
end;

procedure TLivewireTest.NeedAnswer;
begin
  if (FResponse.Status <> 200) and (FRedirect = '') then
    FResponse.AssertOk;
end;

function TLivewireTest.Page: ITestResponse;
begin
  NeedAnswer;
  Result := TTestResponse.CreatePart(FHtml, 'The component ' + FName);
end;

function TLivewireTest.HasDispatched(const Event: string): Boolean;
var
  I: Integer;
begin
  NeedAnswer;
  for I := 0 to FEffects['dispatches'].Count - 1 do
    if FEffects['dispatches'].At(I)['name'].AsString = Event then Exit(True);
  Result := False;
end;

function TLivewireTest.SetValue(const Name: string; const Value: TData): ILivewireTest;
begin
  Result := Fill([Name, Value]);
end;

function TLivewireTest.Fill(const Values: array of TData): ILivewireTest;
begin
  Update(Pairs(Values), []);
  Result := Self;
end;

function TLivewireTest.Call(const Action: string): ILivewireTest;
begin
  Result := Call(Action, []);
end;

function TLivewireTest.Call(const Action: string; const Args: array of TData): ILivewireTest;
var
  List: TData;
  I: Integer;
begin
  List := TData.List;
  for I := 0 to High(Args) do
    List.Add(Args[I]);
  Update(TData.Map, [Action, List]);
  Result := Self;
end;

function TLivewireTest.Dispatch(const Event: string): ILivewireTest;
begin
  Result := Dispatch(Event, []);
end;

function TLivewireTest.Dispatch(const Event: string; const Values: array of TData): ILivewireTest;
begin
  Result := Call('__dispatch', [Event, Pairs(Values)]);
end;

function TLivewireTest.Refresh: ILivewireTest;
begin
  Result := Call('$refresh');
end;

function TLivewireTest.Value(const Name: string): TData;
begin
  NeedAnswer;
  if FSnapshot = '' then
    Fail('the component is not there.');
  Result := LivewireValues(FSnapshot).Get(Name);
end;

function TLivewireTest.Returned: TData;
begin
  NeedAnswer;
  Result := FEffects['returns'].At(0);
end;

function TLivewireTest.Html: string;
begin
  NeedAnswer;
  Result := FHtml;
end;

function TLivewireTest.AssertValue(const Name: string; const Value: TData): ILivewireTest;
var
  Expected, Found: string;
begin
  Result := Self;
  { As JSON, so that "5" and 5 are different }
  Expected := ToJson(Value);
  Found := ToJson(Self.Value(Name));
  if Expected <> Found then
    Fail(Compared(Name, Expected, Found));
end;

function TLivewireTest.AssertSee(const Text: string): ILivewireTest;
begin
  Page.AssertSee(Text);
  Result := Self;
end;

function TLivewireTest.AssertDontSee(const Text: string): ILivewireTest;
begin
  Page.AssertDontSee(Text);
  Result := Self;
end;

function TLivewireTest.AssertSeeHtml(const Html: string): ILivewireTest;
begin
  Page.AssertSeeHtml(Html);
  Result := Self;
end;

function TLivewireTest.AssertDontSeeHtml(const Html: string): ILivewireTest;
begin
  Page.AssertDontSeeHtml(Html);
  Result := Self;
end;

function TLivewireTest.AssertSeeInOrder(const Texts: array of string): ILivewireTest;
begin
  Page.AssertSeeInOrder(Texts);
  Result := Self;
end;

function TLivewireTest.AssertHasErrors(const Fields: array of string): ILivewireTest;
var
  Errors: TData;
  I: Integer;
begin
  Result := Self;
  NeedAnswer;
  Errors := ParseJson(FSnapshot)['memo']['errors'];
  if Errors.Count = 0 then
    Fail('there are no errors.');
  for I := 0 to High(Fields) do
    if not Errors.Has(Fields[I]) then
      Fail('there is no error for "' + Fields[I] + '", but there is ' + ToJson(Errors));
end;

function TLivewireTest.AssertHasNoErrors: ILivewireTest;
var
  Errors: TData;
begin
  Result := Self;
  NeedAnswer;
  if FSnapshot = '' then Exit;
  Errors := ParseJson(FSnapshot)['memo']['errors'];
  if Errors.Count > 0 then
    Fail('there are errors: ' + ToJson(Errors));
end;

function TLivewireTest.AssertDispatched(const Event: string): ILivewireTest;
begin
  Result := Self;
  if not HasDispatched(Event) then
    Fail('it has not sent ' + Event + '. The events: ' + ToJson(FEffects['dispatches']));
end;

function TLivewireTest.AssertNotDispatched(const Event: string): ILivewireTest;
begin
  Result := Self;
  if HasDispatched(Event) then
    Fail('it has sent ' + Event + '.');
end;

function TLivewireTest.AssertRedirect(const Target: string): ILivewireTest;
begin
  Result := Self;
  NeedAnswer;
  if FRedirect = '' then
    Fail('it does not lead to another page.');
  if (Target <> '') and (PathOf(Target) <> PathOf(FRedirect)) then
    Fail(Compared('the redirect', PathOf(Target), PathOf(FRedirect)));
end;

function TLivewireTest.AssertNoRedirect: ILivewireTest;
begin
  Result := Self;
  NeedAnswer;
  if FRedirect <> '' then
    Fail('it leads to ' + FRedirect);
end;

function TLivewireTest.AssertStatus(Status: Integer): ILivewireTest;
begin
  FResponse.AssertStatus(Status);
  Result := Self;
end;

function TLivewireTest.AssertForbidden: ILivewireTest;
begin
  Result := AssertStatus(403);
end;

function TLivewireTest.AssertNotFound: ILivewireTest;
begin
  Result := AssertStatus(404);
end;

function ComponentPage(Request: TRequest): TResponse;
var
  Values: array of TData;
  I: Integer;
begin
  if ShownName = '' then
    raise EHttp.Create(404);
  SetLength(Values, ShownParams.Count * 2);
  for I := 0 to ShownParams.Count - 1 do
  begin
    Values[I * 2] := ShownParams.KeyAt(I);
    Values[I * 2 + 1] := ShownParams.At(I);
  end;
  ShareForViews;
  Result := HtmlText(MountLivewire(ShownName, Values));
end;

procedure ComponentRoutes;
begin
  Route.Get(ComponentPath, ComponentPage);
end;

{ TFeatureTestCase }

procedure TFeatureTestCase.RunBare;
begin
  FCookies := TStringList.Create;
  FHeaders := '';
  FOnce := '';
  FFollow := False;
  Paravel.Application.Application.Quiet := True;
  OnRequestError := RememberError;
  try
    inherited RunBare;
  finally
    RateLimiter.Reset;
    Mail.StopFaking;
    Queue.StopFaking;
    Notify.StopFaking;
    Broadcast.StopFaking;
    Ai.StopFaking;
    Event.StopFaking;
    Http.StopFaking;
    Process.StopFaking;
    Storage.StopFaking;
    Lang.SetLocale('');
    if Env('CACHE_STORE') = 'memory' then
      Cache.Flush;
    OnRequestError := nil;
    Paravel.Application.Application.Quiet := False;
    DB.ReleaseTransaction;
    FreeAndNil(FCookies);
  end;
end;

function CookieName: string;
begin
  Result := Env('SESSION_COOKIE', 'paravel_session');
end;

function TFeatureTestCase.SessionId: string;
begin
  Result := FCookies.Values[CookieName];
end;

procedure TFeatureTestCase.ChangeSession(const Names: array of TData);
var
  Session: TSession;
  I: Integer;
begin
  Session := TSession.Create(SessionId);
  try
    { Saving must not take away what the next request should find. }
    Session.Reflash;
    for I := 0 to Length(Names) div 2 - 1 do
      Session[Names[I * 2].AsString] := Names[I * 2 + 1];
    { Makes the token }
    Session.Token;
    Session.Save;
    FCookies.Values[CookieName] := Session.Id;
  finally
    Session.Free;
  end;
end;

procedure TFeatureTestCase.KeepCookies(Reply: TServerReply);
var
  I, Equal: Integer;
  Text, Name, Value: string;
begin
  for I := 0 to Reply.Headers.Count - 1 do
    if SameText(Reply.Headers.Names[I], 'Set-Cookie') then
    begin
      Text := Reply.Headers.ValueAt[I];
      Value := Copy(Text, 1, Pos(';', Text + ';') - 1);
      Equal := Pos('=', Value);
      Name := Trim(Copy(Value, 1, Equal - 1));
      System.Delete(Value, 1, Equal);
      { An empty value takes it out of the list. }
      if (Pos('max-age=0', LowerCase(Text)) > 0) or (Pos('max-age=-', LowerCase(Text)) > 0) then
        Value := '';
      FCookies.Values[Name] := Value;
    end;
end;

{ title=a&tags%5B0%5D=b }
procedure AddField(var Body: string; const Name: string; const Value: TData);
var
  I: Integer;
begin
  if Value.Kind in [dkList, dkMap] then
  begin
    for I := 0 to Value.Count - 1 do
      AddField(Body, Name + '[' + Value.KeyAt(I) + ']', Value.At(I));
    Exit;
  end;
  if Body <> '' then
    Body := Body + '&';
  Body := Body + UrlEncode(Name) + '=';
  if Value.Kind = dkBoolean then
    Body := Body + IfThen(Value.AsBoolean, '1', '0')
  else if not Value.IsNull then
    Body := Body + UrlEncode(Value.AsString);
end;

function TFeatureTestCase.Call(const Method, Path: string; const Data: array of TData;
  Json: Boolean): ITestResponse;
var
  Reply: TServerReply;
  Body, Cookies, Headers, Target, Verb: string;
  Values: TData;
  I, Hops: Integer;
  Session: TSession;
begin
  Result := nil;
  if FCookies = nil then
    raise EParavel.Create('Requests are possible in SetUp, in TearDown and in the tests.');
  if Odd(Length(Data)) then
    raise EParavel.Create('Data has names and values in turn, but the last value is missing.');
  Verb := Method;
  Target := PathOf(Path);
  if Target[1] <> '/' then
    Target := '/' + Target;
  Body := '';
  Headers := FHeaders;
  if Json then
  begin
    Headers := Headers + 'Accept: application/json'#10;
    if Verb <> 'GET' then
    begin
      Values := TData.Map;
      for I := 0 to Length(Data) div 2 - 1 do
        Values[Data[I * 2].AsString] := Data[I * 2 + 1];
      Body := ToJson(Values);
    end;
  end
  else
    for I := 0 to Length(Data) div 2 - 1 do
      AddField(Body, Data[I * 2].AsString, Data[I * 2 + 1]);
  if Verb <> 'GET' then
  begin
    { The secret that a form of the program would have }
    ChangeSession([]);
    Session := TSession.Create(SessionId);
    try
      Headers := Headers + 'X-CSRF-TOKEN: ' + Session.Token + #10;
    finally
      Session.Free;
    end;
  end;
  Hops := 0;
  repeat
    Cookies := '';
    for I := 0 to FCookies.Count - 1 do
      Cookies := Cookies + IfThen(I > 0, '; ') + FCookies[I];
    LastError := '';
    Reply := Paravel.Application.Application.Handle(Verb, Target, Body,
      IfThen(Json, 'application/json', 'application/x-www-form-urlencoded'), Cookies, Headers);
    try
      KeepCookies(Reply);
      Result := TTestResponse.Create(Reply, Verb + ' ' + Target, LastError, SessionId);
    finally
      Reply.Free;
    end;
    if not FFollow or (Result.Status < 301) or (Result.Status > 303) then Break;
    Inc(Hops);
    if Hops > 10 then
      Fail(Method + ' ' + Path + ': the redirects do not end.');
    Verb := 'GET';
    Body := '';
    Target := PathOf(Result.Header('Location'));
    if Target[1] <> '/' then
      Fail(Method + ' ' + Path + ': it leads to another server, ' + Target);
  until False;
  FFollow := False;
end;

function TFeatureTestCase.ShowComponent(const Name: string; const Params: TData): ITestResponse;
var
  Query: Integer;
begin
  Query := Pos('?', Name + '?');
  ShownName := Copy(Name, 1, Query - 1);
  ShownParams := Params;
  try
    Result := Call('GET', ComponentPath + Copy(Name, Query, MaxInt), []);
  finally
    ShownName := '';
    ShownParams := TData.Null;
  end;
end;

function TFeatureTestCase.UpdateComponent(const Body: string): ITestResponse;
var
  Headers: string;
begin
  Headers := FHeaders;
  FHeaders := FHeaders + 'X-Livewire: 1'#10;
  try
    Result := Call('POST', '/livewire/update', ['components', ParseJson(Body)['components']], True);
  finally
    FHeaders := Headers;
  end;
end;

function TFeatureTestCase.Livewire(const Name: string): ILivewireTest;
begin
  Result := Livewire(Name, []);
end;

function TFeatureTestCase.Livewire(const Name: string; const Params: array of TData): ILivewireTest;
begin
  Result := TLivewireTest.Create(Self, Name, Pairs(Params));
end;

function TFeatureTestCase.Get(const Path: string): ITestResponse;
begin
  Result := Call('GET', Path, []);
end;

function TFeatureTestCase.Post(const Path: string; const Data: array of TData): ITestResponse;
begin
  Result := Call('POST', Path, Data);
end;

function TFeatureTestCase.Post(const Path: string): ITestResponse;
begin
  Result := Call('POST', Path, []);
end;

function TFeatureTestCase.Put(const Path: string; const Data: array of TData): ITestResponse;
begin
  Result := Call('PUT', Path, Data);
end;

function TFeatureTestCase.Patch(const Path: string; const Data: array of TData): ITestResponse;
begin
  Result := Call('PATCH', Path, Data);
end;

function TFeatureTestCase.Delete(const Path: string): ITestResponse;
begin
  Result := Call('DELETE', Path, []);
end;

function TFeatureTestCase.GetJson(const Path: string): ITestResponse;
begin
  Result := Call('GET', Path, [], True);
end;

function TFeatureTestCase.PostJson(const Path: string; const Data: array of TData): ITestResponse;
begin
  Result := Call('POST', Path, Data, True);
end;

function TFeatureTestCase.PutJson(const Path: string; const Data: array of TData): ITestResponse;
begin
  Result := Call('PUT', Path, Data, True);
end;

function TFeatureTestCase.PatchJson(const Path: string; const Data: array of TData): ITestResponse;
begin
  Result := Call('PATCH', Path, Data, True);
end;

function TFeatureTestCase.DeleteJson(const Path: string): ITestResponse;
begin
  Result := Call('DELETE', Path, [], True);
end;

procedure TFeatureTestCase.WithHeader(const Name, Value: string);
begin
  FHeaders := FHeaders + Name + ': ' + Value + #10;
end;

procedure TFeatureTestCase.WithCookie(const Name, Value: string);
begin
  FCookies.Values[Name] := UrlEncode(Value);
end;

procedure TFeatureTestCase.WithSession(const Values: array of TData);
begin
  ChangeSession(Values);
end;

function TFeatureTestCase.Cookie(const Name: string): string;
begin
  Result := FCookies.Values[Name];
end;

procedure TFeatureTestCase.ActingAs(User: TModel);
begin
  ChangeSession(['login_id', User.Key]);
end;

procedure TFeatureTestCase.ActingWithToken(User: TModel; const Abilities: array of string);
begin
  WithHeader('Authorization', 'Bearer ' + Tokens.Make(User, 'test', Abilities));
end;

procedure TFeatureTestCase.FollowingRedirects;
begin
  FFollow := True;
end;

{ Which database the settings lead to }
function DatabaseName: string;
begin
  if LowerCase(Env('DB_CONNECTION', 'sqlite')) = 'sqlite' then
  begin
    Result := Env('DB_DATABASE', 'database/database.sqlite');
    if Result <> ':memory:' then
      Result := ExpandFileName(IfThen(IsFullPath(Result), Result, BasePath(Result)));
  end
  else
    Result := LowerCase(Env('DB_HOST', '127.0.0.1') + ':' + Env('DB_PORT', '3306') + Env('DB_SOCKET') +
      '/' + Env('DB_DATABASE', 'laravel'));
end;

procedure TFeatureTestCase.RefreshDatabase;
begin
  if DB.Connection.Level > 0 then Exit;
  if not HasTables then
  begin
    { This deletes everything that is in it. }
    if (RealDatabase <> '') and (DatabaseName = RealDatabase) then
      raise EParavel.CreateFmt('The tests would delete the database of .env, %s. ' +
        'Give .env.testing another one.', [DatabaseName]);
    DropAllTables;
    RunMigrations;
    HasTables := True;
  end;
  DB.HoldTransaction;
end;

procedure TFeatureTestCase.Seed;
begin
  RunSeeders;
end;

function TFeatureTestCase.CountRows(const Table: string; const Values: array of TData): Int64;
var
  Sql: string;
  Params: TDataArray;
  I: Integer;
begin
  if Odd(Length(Values)) then
    raise EParavel.Create('Columns and values come in turn, but the last value is missing.');
  Sql := 'select count(*) as found from ' + QuoteName(Table);
  Params := nil;
  for I := 0 to Length(Values) div 2 - 1 do
  begin
    Sql := Sql + IfThen(I = 0, ' where ', ' and ') + QuoteName(Values[I * 2].AsString);
    if Values[I * 2 + 1].IsNull then
      Sql := Sql + ' is null'
    else
    begin
      Sql := Sql + ' = ?';
      SetLength(Params, Length(Params) + 1);
      Params[High(Params)] := Values[I * 2 + 1];
    end;
  end;
  Result := DB.Select(Sql, Params)[0]['found'].AsInteger;
end;

{ title = "a", votes = 5 }
function RowText(const Values: array of TData): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to Length(Values) div 2 - 1 do
    Result := Result + IfThen(I > 0, ', ') + Values[I * 2].AsString + ' = ' + ToJson(Values[I * 2 + 1]);
end;

procedure TFeatureTestCase.AssertDatabaseHas(const Table: string; const Values: array of TData);
begin
  if CountRows(Table, Values) = 0 then
    Fail(Format('The table %s has no row with %s. It has %d rows.', [Table, RowText(Values),
      CountRows(Table, [])]));
end;

procedure TFeatureTestCase.AssertDatabaseMissing(const Table: string; const Values: array of TData);
begin
  if CountRows(Table, Values) > 0 then
    Fail(Format('The table %s has a row with %s.', [Table, RowText(Values)]));
end;

procedure TFeatureTestCase.AssertDatabaseCount(const Table: string; Count: Integer);
begin
  if CountRows(Table, []) <> Count then
    Fail(Compared('The rows of ' + Table, IntToStr(Count), IntToStr(CountRows(Table, []))));
end;

procedure TFeatureTestCase.AssertAuthenticated(User: TModel);
var
  Session: TSession;
begin
  Session := TSession.Create(SessionId);
  try
    if not Session.Has('login_id') then
      Fail('Nobody has logged in.')
    else if (User <> nil) and not Session['login_id'].Equals(User.Key) then
      Fail(Compared('Who has logged in', User.Key.AsString, Session['login_id'].AsString));
  finally
    Session.Free;
  end;
end;

procedure TFeatureTestCase.AssertGuest;
var
  Session: TSession;
begin
  Session := TSession.Create(SessionId);
  try
    if Session.Has('login_id') then
      Fail('Somebody has logged in: ' + Session['login_id'].AsString);
  finally
    Session.Free;
  end;
end;

{ How many maps have this value }
function CountOf(const List: TData; const Name, Value: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to List.Count - 1 do
    if List.At(I)[Name].AsString = Value then
      Inc(Result);
end;

procedure TFeatureTestCase.AssertMailSent(const Mailable, Address: string);
var
  I, J: Integer;
  Item: TData;
begin
  for I := 0 to Mail.Sent.Count - 1 do
  begin
    Item := Mail.Sent.At(I);
    if not SameText(Item['mailable'].AsString, Mailable) then Continue;
    if Address = '' then Exit;
    for J := 0 to Item['to'].Count - 1 do
      if SameText(Item['to'].At(J).AsString, Address) then Exit;
  end;
  Fail(Format('There is no mail %s%s. The mails: %s', [Mailable, IfThen(Address <> '', ' to ' +
    Address), ToJson(Mail.Sent)]));
end;

procedure TFeatureTestCase.AssertNothingMailed;
begin
  if Mail.Sent.Count > 0 then
    Fail('There are mails: ' + ToJson(Mail.Sent));
end;

procedure TFeatureTestCase.AssertPushed(JobClass: TJobClass; Count: Integer);
var
  Found: Integer;
begin
  Found := CountOf(Queue.Pushed, 'job', JobClass.ClassName);
  if (Found = 0) and (Count < 0) or (Count >= 0) and (Found <> Count) then
    Fail(Format('%s was pushed %d times. The jobs: %s', [JobClass.ClassName, Found,
      ToJson(Queue.Pushed)]));
end;

procedure TFeatureTestCase.AssertChained(const Jobs: array of TJobClass);
var
  I, J: Integer;
  Item: TData;
  Same: Boolean;
begin
  for I := 0 to Queue.Pushed.Count - 1 do
  begin
    Item := Queue.Pushed.At(I);
    if not Item.Has('chain') or (Item['chain'].Count <> High(Jobs)) or
      (Item['job'].AsString <> Jobs[0].ClassName) then Continue;
    Same := True;
    for J := 1 to High(Jobs) do
      Same := Same and (Item['chain'].At(J - 1).AsString = Jobs[J].ClassName);
    if Same then Exit;
  end;
  Fail('There is no such chain. The jobs: ' + ToJson(Queue.Pushed));
end;

procedure TFeatureTestCase.AssertBatched(const Name: string; Count: Integer);
var
  I, Found: Integer;
begin
  Found := 0;
  for I := 0 to Queue.Pushed.Count - 1 do
    if Queue.Pushed.At(I).Has('batch') and (Queue.Pushed.At(I)['batch'].AsString = Name) then
      Inc(Found);
  if (Found = 0) and (Count < 0) or (Count >= 0) and (Found <> Count) then
    Fail(Format('The batch "%s" has %d jobs. The jobs: %s', [Name, Found, ToJson(Queue.Pushed)]));
end;

procedure TFeatureTestCase.AssertNotified(User: TModel; Notification: TNotificationClass;
  const Channel: string);
var
  I: Integer;
  Item: TData;
begin
  for I := 0 to Notify.Sent.Count - 1 do
  begin
    Item := Notify.Sent.At(I);
    if (Item['notification'].AsString = Notification.ClassName) and
      (Item['to'].AsString = User.Info.MorphType + ':' + User.Key.AsString) and
      ((Channel = '') or (Item['channel'].AsString = Channel)) then Exit;
  end;
  Fail(Format('%s was not sent to this user. The notifications: %s', [Notification.ClassName,
    ToJson(Notify.Sent)]));
end;

procedure TFeatureTestCase.AssertNothingNotified;
begin
  if Notify.Sent.Count > 0 then
    Fail('There are notifications: ' + ToJson(Notify.Sent));
end;

procedure TFeatureTestCase.AssertPrompted(Agent: TAgentClass; const Text: string);
var
  I: Integer;
begin
  for I := 0 to Ai.Prompted.Count - 1 do
    if (Ai.Prompted.At(I)['agent'].AsString = Agent.ClassName) and
      MatchesPattern(Text, Ai.Prompted.At(I)['prompt'].AsString) then Exit;
  Fail(Format('%s was not asked "%s". The prompts: %s', [Agent.ClassName, Text,
    ToJson(Ai.Prompted)]));
end;

procedure TFeatureTestCase.AssertNothingPrompted;
begin
  if Ai.Prompted.Count > 0 then
    Fail('There are prompts: ' + ToJson(Ai.Prompted));
end;

procedure TFeatureTestCase.AssertBroadcast(const Event, Channel: string);
var
  I, J: Integer;
  Item: TData;
begin
  for I := 0 to Broadcast.Sent.Count - 1 do
  begin
    Item := Broadcast.Sent.At(I);
    if Item['event'].AsString <> Event then Continue;
    if Channel = '' then Exit;
    for J := 0 to Item['channels'].Count - 1 do
      if Item['channels'].At(J).AsString = Channel then Exit;
  end;
  Fail(Format('%s was not broadcast%s. The events: %s', [Event, IfThen(Channel <> '', ' on ' +
    Channel), ToJson(Broadcast.Sent)]));
end;

procedure TFeatureTestCase.AssertNothingBroadcast;
begin
  if Broadcast.Sent.Count > 0 then
    Fail('There are events for browsers: ' + ToJson(Broadcast.Sent));
end;

procedure TFeatureTestCase.AssertNothingPushed;
begin
  if Queue.Pushed.Count > 0 then
    Fail('There are jobs: ' + ToJson(Queue.Pushed));
end;

procedure TFeatureTestCase.AssertDispatched(EventClass: TEventClass; Count: Integer);
var
  Found: Integer;
begin
  Found := CountOf(Event.Dispatched, 'event', EventClass.ClassName);
  if (Found = 0) and (Count < 0) or (Count >= 0) and (Found <> Count) then
    Fail(Format('%s was dispatched %d times. The events: %s', [EventClass.ClassName, Found,
      ToJson(Event.Dispatched)]));
end;

procedure TFeatureTestCase.AssertHttpSent(const Url, Method: string);
var
  I: Integer;
  Item: TData;
begin
  for I := 0 to Http.Recorded.Count - 1 do
  begin
    Item := Http.Recorded.At(I);
    if MatchesPattern(Url, Item['url'].AsString) and ((Method = '') or
      SameText(Method, Item['method'].AsString)) then Exit;
  end;
  Fail(Format('Nothing was sent to %s. The requests: %s', [Url, ToJson(Http.Recorded)]));
end;

procedure TFeatureTestCase.AssertNothingHttpSent;
begin
  if Http.Recorded.Count > 0 then
    Fail('There are requests: ' + ToJson(Http.Recorded));
end;

procedure TFeatureTestCase.AssertProcessRan(const Command: string);
var
  I, J: Integer;
  Parts: TData;
  Line: string;
begin
  for I := 0 to Process.Recorded.Count - 1 do
  begin
    Parts := Process.Recorded.At(I)['command'];
    Line := Parts.At(0).AsString;
    for J := 1 to Parts.Count - 1 do
      Line := Line + ' ' + Parts.At(J).AsString;
    if MatchesPattern(Command, Line) then Exit;
  end;
  Fail(Format('%s did not run. The processes: %s', [Command, ToJson(Process.Recorded)]));
end;

procedure TFeatureTestCase.AssertNothingRan;
begin
  if Process.Recorded.Count > 0 then
    Fail('There are processes: ' + ToJson(Process.Recorded));
end;

{ The program }

procedure RegisterTest(TestClass: fpcunit.TTestCaseClass);
begin
  testregistry.RegisterTest(TestClass);
end;

procedure DeleteSessions;
var
  Search: TSearchRec;
begin
  if FindFirst(SessionPath + '/*', 0, Search) = 0 then
    repeat
      DeleteFile(SessionPath + '/' + Search.Name);
    until FindNext(Search) <> 0;
  FindClose(Search);
  RemoveDir(SessionPath);
end;

procedure RunTests;
begin
  FindBase;
  if FileExists(BasePath('.env')) then
  begin
    LoadEnv(BasePath('.env'));
    RealDatabase := DatabaseName;
  end;
  SetEnv('DB_CONNECTION', 'sqlite');
  SetEnv('DB_DATABASE', ':memory:');
  SetEnv('MONGODB_URI', '');
  SetEnv('MONGODB_DATABASE', '');
  SetEnv('APP_ENV', 'testing');
  SetEnv('APP_DEBUG', 'false');
  SetEnv('APP_KEY', 'a key that only the tests of Paravel use');
  { Slow hashes and real mails have no place in tests. }
  SetEnv('BCRYPT_ROUNDS', '4');
  SetEnv('CACHE_STORE', 'memory');
  SetEnv('THROTTLE_STORE', 'memory');
  SetEnv('SESSION_DRIVER', 'file');
  SetEnv('QUEUE_CONNECTION', 'sync');
  SetEnv('MAIL_MAILER', 'array');
  LoadEnv(BasePath('.env.testing'));
  SessionPath := GetTempDir + 'paravel-tests-' + RandomToken(8);
  ForceDirectories(SessionPath);
  {$ifdef UNIX}
  fpChmod(SessionPath, &700);
  {$endif}
  SetEnv('SESSION_PATH', SessionPath);
  try
    Paravel.TestRunner.RunTests;
  finally
    DB.Disconnect;
    DeleteSessions;
  end;
end;

initialization
  RegisterRoutes(ComponentRoutes, True);
end.
