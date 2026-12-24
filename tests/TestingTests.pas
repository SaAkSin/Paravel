{ The tests that programs with Paravel have: what they accept, and what they say. }
unit TestingTests;

{$mode delphi}{$H+}

interface

procedure TestTesting;

implementation

uses
  SysUtils, fpcunit, Testing, Paravel.Support, Paravel.Database, Paravel.Http, Paravel.Routing,
  Paravel.Application, Paravel.Testing;

type
  TProbe = class(TFeatureTestCase)
  published
    procedure TestPages;
    procedure TestForms;
    procedure TestJson;
    procedure TestRows;
    procedure TestRowsAreGone;
    procedure FailStatus;
    procedure FailError;
    procedure FailSee;
    procedure FailRedirect;
    procedure FailJson;
    procedure FailErrors;
    procedure FailRow;
    procedure FailEquals;
  end;

function Visit(Request: TRequest): TResponse;
begin
  Request.Session['visits'] := Request.Session['visits'].AsInteger + 1;
  Result := HtmlText('<p>visit <b>' + Request.Session['visits'].AsString + '</b> &lt;of&gt; ' +
    EscapeHtml(Request.Session['user'].AsString) + ' ' + Request.Cookie('color') + ' ' +
    Request.Header('X-Extra') + '</p>');
end;

function Save(Request: TRequest): TResponse;
begin
  Request.Validate(['title', 'required']);
  DB.Statement('insert into probes (title) values (?)', [Request.Input('title')]);
  { It is undone although the request has ended it. }
  with DB.Transaction do
    Commit;
  Result := Redirect('/testing/visit').WithFlash('status', 'saved').WithCookie('color', 'blue');
end;

function Tags(Request: TRequest): TResponse;
begin
  Result := Json(Request.Input('tags'));
end;

function Broken(Request: TRequest): TResponse;
begin
  raise EParavel.Create('it is broken');
end;

procedure ProbeRoutes;
begin
  Route.Get('/testing/visit', Visit);
  Route.Post('/testing/save', Save);
  Route.Put('/testing/tags', Tags);
  Route.Get('/testing/broken', Broken);
end;

procedure TProbe.TestPages;
begin
  Get('/testing/visit').AssertOk.AssertSee('visit 1 <of>').AssertSeeHtml('<b>1</b>')
    .AssertDontSee('<b>').AssertSeeInOrder(['visit', '1', 'of']).AssertSessionHas('visits', 1);
  WithSession(['user', 'Kim & Lee']);
  WithCookie('color', 'red');
  WithHeader('X-Extra', 'more');
  Get('testing/visit').AssertSee('visit 2 <of> Kim & Lee red more');
  Get('/testing/nowhere').AssertNotFound;
end;

procedure TProbe.TestForms;
begin
  { Each test begins with a new session. }
  RefreshDatabase;
  Get('/testing/visit').AssertSee('visit 1').AssertDontSee('Kim');
  Post('/testing/save', ['title', '']).AssertRedirect.AssertSessionHasErrors(['title']);
  FollowingRedirects;
  Post('/testing/save', ['title', 'a&b=c']).AssertOk.AssertSee('visit 2').AssertSee('blue');
  Post('/testing/save', ['title', 'b']).AssertRedirect('http://localhost/testing/visit')
    .AssertSessionHasNoErrors.AssertSessionHas('status', 'saved');
  AssertDatabaseHas('probes', ['title', 'a&b=c']);
end;

procedure TProbe.TestJson;
var
  List: TData;
begin
  List := TData.List;
  List.Add('a');
  List.Add(5);
  PutJson('/testing/tags', ['tags', List]).AssertOk.AssertJsonCount(2).AssertJsonPath('1', 5)
    .AssertHeader('Content-Type');
  Put('/testing/tags', ['tags', List]).AssertJsonPath('1', '5');
  PostJson('/testing/save', ['title', '']).AssertUnprocessable.AssertJsonValidationErrors(['title']);
end;

procedure TProbe.TestRows;
begin
  RefreshDatabase;
  AssertDatabaseCount('probes', 0);
  Post('/testing/save', ['title', 'x']);
  AssertDatabaseHas('probes', ['title', 'x', 'note', TData.Null]);
  AssertDatabaseMissing('probes', ['title', 'y']);
end;

procedure TProbe.TestRowsAreGone;
begin
  RefreshDatabase;
  AssertDatabaseCount('probes', 0);
end;

procedure TProbe.FailStatus;
begin
  Get('/testing/nowhere').AssertOk;
end;

procedure TProbe.FailError;
begin
  Get('/testing/broken').AssertOk;
end;

procedure TProbe.FailSee;
begin
  Get('/testing/visit').AssertSee('nothing');
end;

procedure TProbe.FailRedirect;
begin
  RefreshDatabase;
  Post('/testing/save', ['title', 'x']).AssertRedirect('/other');
end;

procedure TProbe.FailJson;
begin
  PutJson('/testing/tags', ['tags', 5]).AssertJsonPath('', '5');
end;

procedure TProbe.FailErrors;
begin
  Post('/testing/save', ['title', '']).AssertOk;
end;

procedure TProbe.FailRow;
begin
  RefreshDatabase;
  AssertDatabaseHas('probes', ['title', 'x']);
end;

procedure TProbe.FailEquals;
begin
  CheckEquals('a', 'b', 'letters');
end;

type
  TCreateProbes = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

procedure TCreateProbes.Up;
begin
  with Schema.CreateTable('probes') do
  begin
    Id;
    Str('title');
    Str('note').Nullable;
  end;
end;

procedure TCreateProbes.Down;
begin
  Schema.DropIfExists('probes');
end;

procedure TestTesting;
var
  Suite: TTestSuite;
  Outcome: TTestResult;
  I: Integer;

  procedure Says(const Name, Part: string);
  var
    I: Integer;
    Text: string;
  begin
    Text := '';
    for I := 0 to Outcome.Failures.Count - 1 do
      if Pos('.' + Name + ':', TTestFailure(Outcome.Failures[I]).AsString) > 0 then
        Text := TTestFailure(Outcome.Failures[I]).ExceptionMessage;
    CheckHas(Part, Text, Name);
  end;

begin
  DB.Disconnect;
  SetEnv('DB_DATABASE', ':memory:');
  RegisterMigration('2026_01_03_000000_create_probes', TCreateProbes);
  Suite := TTestSuite.Create(TProbe);
  Outcome := TTestResult.Create;
  try
    Suite.Run(Outcome);
    CheckEquals(13, Outcome.RunTests, 'tests');
    CheckEquals(8, Outcome.NumberOfFailures, 'failures');
    for I := 0 to Outcome.Errors.Count - 1 do
      Check(False, TTestFailure(Outcome.Errors[I]).AsString);
    for I := 0 to Outcome.Failures.Count - 1 do
      if Pos('.Test', TTestFailure(Outcome.Failures[I]).AsString) > 0 then
        Check(False, TTestFailure(Outcome.Failures[I]).AsString);
    Says('FailStatus', 'GET /testing/nowhere: the status expected: <200> but was: <404>');
    Says('FailError', 'expected: <200> but was: <500>'#10'EParavel: it is broken');
    Says('FailSee', '"nothing" is not in the page');
    Says('FailRedirect', 'expected: </other> but was: </testing/visit>');
    Says('FailJson', 'expected: <"5"> but was: <5>');
    Says('FailErrors', 'The form has errors: {"title"');
    Says('FailRow', 'no row with title = "x". It has 0 rows');
    Says('FailEquals', 'letters expected: <a> but was: <b>');
  finally
    Outcome.Free;
    Suite.Free;
    DB.Disconnect;
  end;
end;

initialization
  RegisterRoutes(ProbeRoutes);
end.
