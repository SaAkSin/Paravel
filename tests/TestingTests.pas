{ The tests that programs with Paravel have: what they accept, and what they say. }
unit TestingTests;

{$mode delphi}{$H+}

interface

procedure TestTesting;

implementation

uses
  SysUtils, fpcunit, Testing, Paravel.Support, Paravel.Database, Paravel.Http, Paravel.Routing,
  Paravel.Application, Paravel.Cache, Paravel.RateLimiter, Paravel.Livewire, Paravel.View,
  Paravel.Testing;

type
  { A component with everything that a test of one can ask for }
  TProbeForm = class(TLivewireComponent)
  private
    FTitle, FSearch: string;
    FDue: TDateTime;
    FTags: TData;
    procedure Add(const Tag: string);
    procedure Save;
    function LengthOf(const Args: TData): TData;
    procedure Leave;
    procedure Refuse;
    procedure Break;
    procedure Rename(const Args: TData);
  protected
    procedure Define; override;
    procedure Mount(const Params: TData); override;
    function Render: TResponse; override;
  published
    property Title: string read FTitle write FTitle;
    property Search: string read FSearch write FSearch;
    property Due: TDateTime read FDue write FDue;
  end;

  TProbe = class(TFeatureTestCase)
  published
    procedure TestPages;
    procedure TestForms;
    procedure TestJson;
    procedure TestRows;
    procedure TestRowsAreGone;
    procedure TestTime;
    procedure TestTimeGoesOn;
    procedure TestComponent;
    procedure FailStatus;
    procedure FailError;
    procedure FailSee;
    procedure FailRedirect;
    procedure FailJson;
    procedure FailErrors;
    procedure FailRow;
    procedure FailEquals;
    procedure FailComponentValue;
    procedure FailComponentAction;
    procedure FailComponentEvent;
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

procedure TProbeForm.Define;
begin
  inherited Define;
  FTags := TData.List;
  Bind('tags', FTags);
  Rules(['title', 'required|min:3']);
  Url('search');
  Action('add', Add);
  Action('save', Save);
  Action('length', LengthOf);
  Action('leave', Leave);
  Action('refuse', Refuse);
  Action('break', Break);
  Listen('renamed', Rename);
end;

function TProbeForm.LengthOf(const Args: TData): TData;
begin
  Result := Length(Args.At(0).AsString);
end;

procedure TProbeForm.Mount(const Params: TData);
begin
  if Params['away'].AsBoolean then
    Redirect('/testing/visit');
  if Params['closed'].AsBoolean then
    raise EHttp.Create(403);
  Due := Date;
end;

function TProbeForm.Render: TResponse;
begin
  Result := HtmlText(RenderText('<form>{{ $title }}|<b>{{ $search }}</b>|{{ count($tags) }}</form>',
    ToData));
end;

procedure TProbeForm.Add(const Tag: string);
begin
  FTags.Add(Tag);
end;

procedure TProbeForm.Save;
begin
  Validate;
  Dispatch('saved', ['title', Title]);
end;

procedure TProbeForm.Leave;
begin
  Redirect('/testing/visit?a=1');
end;

procedure TProbeForm.Refuse;
begin
  raise EHttp.Create(403);
end;

procedure TProbeForm.Break;
begin
  raise EParavel.Create('the action is broken');
end;

procedure TProbeForm.Rename(const Args: TData);
begin
  Title := Args['title'].AsString;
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

procedure TProbe.TestTime;
begin
  TravelTo('2030-01-31 09:30:00');
  CheckEquals('2030-01-31 09:30:00', DateTimeText(Now), 'TravelTo');
  Sleep(20);
  CheckEquals('2030-01-31 09:30:00', DateTimeText(Now), 'the clock stands');
  CheckEquals('2030-01-31', FormatDateTime('yyyy-mm-dd', Date), 'Date');
  CheckEquals('09:30', FormatDateTime('hh:nn', Time), 'Time');
  CheckEquals('2030', RenderText('{{ now()->format("Y") }}', TData.Map), 'in a view');
  { What ends after some time }
  Cache.Put('probe', 'a', 60);
  Get('/testing/visit').AssertSee('visit 1');
  Travel(59);
  CheckEquals('a', Cache.Get('probe').AsString, 'it is still there');
  Travel(1);
  Check(Cache.Get('probe').IsNull, 'it has ended');
  Get('/testing/visit').AssertSee('visit 2');
  Travel(3 * 60 * 60);
  Get('/testing/visit').AssertSee('visit 1');
  { Back, too }
  TravelTo('2001-01-01');
  Get('/testing/visit').AssertSee('visit 2');
  CheckEquals(1, RateLimiter.Hit('probe', 60), 'counted');
  CheckEquals(60, RateLimiter.AvailableIn('probe'), 'for a minute');
  Travel(50);
  CheckEquals(2, RateLimiter.Hit('probe', 60), 'in the same minute');
  CheckEquals(10, RateLimiter.AvailableIn('probe'), 'what is left of it');
  Travel(10);
  CheckEquals(1, RateLimiter.Hit('probe', 60), 'in the next one');
  TravelTo('2001-01-01');
  FreezeTime;
  CheckEquals('2001-01-01 00:00:00', DateTimeText(Now), 'FreezeTime');
  TravelBack;
  Check(Now > 46000, 'the real time');
  TravelTo('2030-01-31');
end;

procedure TProbe.TestTimeGoesOn;
begin
  Check(Abs(Now - SysUtils.Now) < 1, 'the next test has the real time');
end;

procedure TProbe.TestComponent;
var
  Form: ILivewireTest;
begin
  TravelTo('2030-01-31 09:30:00');
  Form := Livewire('probe-form', ['title', 'a"<b>&']);
  Form.AssertSee('a"<b>&').AssertValue('title', 'a"<b>&').AssertValue('due', '2030-01-31')
    .AssertDontSee('wire:snapshot').AssertHasNoErrors.AssertNoRedirect.AssertStatus(200);
  Form.SetValue('title', 'ab').AssertSee('ab').AssertDontSee('a"<b>&');
  Form.Call('save').AssertHasErrors(['title']).AssertNotDispatched('saved');
  Form.Fill(['title', 'abc', 'search', 'x']).Call('save').AssertHasNoErrors.AssertDispatched('saved')
    .AssertSeeHtml('<b>x</b>').AssertDontSeeHtml('<i>').AssertSeeInOrder(['abc', 'x']);
  Form.Call('add', ['new']).AssertValue('tags.0', 'new').AssertSee('|1').AssertNotDispatched('saved');
  CheckEquals(1, Form.Value('tags').Count, 'Value');
  CheckEquals(3, Form.Call('length', ['abc']).Returned.AsInteger, 'Returned');
  Check(Form.Refresh.Returned.IsNull, 'nothing is returned');
  Form.Dispatch('renamed', ['title', 'other']).AssertValue('title', 'other').Refresh.AssertSee('other');
  Check(Pos('<form', Form.Html) = 1, 'Html');
  Form.Call('leave').AssertRedirect.AssertRedirect('/testing/visit?a=1');
  Livewire('probe-form').Call('refuse').AssertForbidden;
  Livewire('probe-form').Call('break').AssertStatus(500);
  Livewire('probe-form?search=milk').AssertValue('search', 'milk');
  Livewire('probe-form', ['away', True]).AssertRedirect('/testing/visit');
  Livewire('probe-form', ['closed', True]).AssertForbidden;
  { Nobody else can ask for it. }
  Get('/livewire/test-component').AssertNotFound;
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

procedure TProbe.FailComponentValue;
begin
  Livewire('probe-form', ['title', '5']).AssertValue('title', 5);
end;

procedure TProbe.FailComponentAction;
begin
  Livewire('probe-form').Call('break').AssertSee('x');
end;

procedure TProbe.FailComponentEvent;
begin
  Livewire('probe-form', ['title', 'abc']).Call('save').AssertDispatched('removed');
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
    CheckEquals(19, Outcome.RunTests, 'tests');
    CheckEquals(11, Outcome.NumberOfFailures, 'failures');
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
    Says('FailComponentValue', 'The component probe-form: title expected: <5> but was: <"5">');
    Says('FailComponentAction', 'EParavel: the action is broken');
    Says('FailComponentEvent', 'it has not sent removed. The events: [{"name":"saved"');
  finally
    Outcome.Free;
    Suite.Free;
    DB.Disconnect;
  end;
end;

initialization
  RegisterLivewire('probe-form', TProbeForm);
  RegisterRoutes(ProbeRoutes);
end.
