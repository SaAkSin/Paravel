{ Livewire, without a browser: the tests send what its script would send. }
unit LivewireTests;

{$mode delphi}{$H+}

interface

procedure TestLivewire;

implementation

uses
  SysUtils, fpsha256, Testing, Paravel.Support, Paravel.Database, Paravel.Model, Paravel.Server,
  Paravel.Http, Paravel.Routing, Paravel.Application, Paravel.Livewire, Paravel.LivewireScript;

type
  TMemo = class;

  TMemo = class(TModel<TMemo>)
  private
    FId: Int64;
    FTitle: string;
    FCreatedAt, FUpdatedAt: TDateTime;
  protected
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Title: string read FTitle write FTitle;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
  end;

  TSize = (Small, Large);

  TPad = class(TLivewireComponent)
  private
    FCount: Integer;
    FSmall: Byte;
    FNewTitle, FOwner, FSeen: string;
    FSize: TSize;
    FDay: TDateTime;
    FOpen: Boolean;
    FMemo: TMemo;
    FTags: TData;
    procedure Increment;
    procedure Add(Step: Int64);
    procedure Rename(const Text: string);
    procedure Join(const Args: TData);
    procedure Save;
    procedure Plan;
    procedure Leave;
    procedure Quiet;
    procedure Clear;
    procedure Flash;
    function Sum(const Args: TData): TData;
    procedure Told(const Args: TData);
  protected
    procedure Define; override;
    procedure Mount(const Params: TData); override;
    procedure Updated(const Name: string); override;
  published
    property Count: Integer read FCount write FCount;
    property Small: Byte read FSmall write FSmall;
    property NewTitle: string read FNewTitle write FNewTitle;
    property Owner: string read FOwner write FOwner;
    property Seen: string read FSeen write FSeen;
    property Size: TSize read FSize write FSize;
    property Day: TDateTime read FDay write FDay;
    property Open: Boolean read FOpen write FOpen;
    property Memo: TMemo read FMemo write FMemo;
  end;

  TOuter = class(TLivewireComponent)
  private
    FTotal: Integer;
    FShown: Boolean;
    procedure More;
    procedure Hide;
  protected
    procedure Define; override;
    procedure Mount(const Params: TData); override;
  published
    property Total: Integer read FTotal write FTotal;
    property Shown: Boolean read FShown write FShown;
  end;

  TInner = class(TLivewireComponent)
  private
    FTotal: Integer;
  protected
    procedure Define; override;
  published
    property Total: Integer read FTotal write FTotal;
  end;

  TPager = class(TLivewireComponent)
  protected
    function Render: TResponse; override;
  end;

  { Reads its rows in a later request }
  TLatePager = class(TPager)
  private
    FReady: Boolean;
    FKey: string;
    procedure Load;
  protected
    procedure Define; override;
    function Render: TResponse; override;
  published
    property Ready: Boolean read FReady write FReady;
    property Key: string read FKey write FKey;
  end;

  TSlow = class(TLivewireComponent)
  private
    FText: string;
  protected
    procedure Mount(const Params: TData); override;
    function Placeholder: string; override;
  published
    property Text: string read FText write FText;
  end;

  TGone = class(TLivewireComponent)
  protected
    procedure Mount(const Params: TData); override;
  end;

var
  DoorOpen: Boolean = True;

class procedure TMemo.Define(Model: TModelInfo);
begin
  Model.Fillable(['title']);
end;

{ TPad }

procedure TPad.Define;
begin
  Action('increment', Increment);
  Action('add', Add);
  Action('rename', Rename);
  Action('join', Join);
  Action('save', Save);
  Action('leave', Leave);
  Action('quiet', Quiet);
  Action('clear', Clear);
  Action('flash', Flash);
  Listen('told', Told);
  Bind('tags', FTags);
  Locked(['owner']);
  Url('newTitle', 'q');
  Action('plan', Plan);
  Action('sum', Sum);
  Rules(['newTitle', 'required|max:5']);
end;

procedure TPad.Mount(const Params: TData);
begin
  if FOwner = '' then
    FOwner := 'kim';
  FMemo := TMemo.First;
end;

procedure TPad.Updated(const Name: string);
begin
  FSeen := FSeen + Name + ';';
  if Name = 'newTitle' then
    ValidateOnly(Name);
end;

procedure TPad.Increment;
begin
  Inc(FCount);
end;

procedure TPad.Add(Step: Int64);
begin
  Inc(FCount, Step);
end;

procedure TPad.Rename(const Text: string);
begin
  FNewTitle := Text;
end;

procedure TPad.Join(const Args: TData);
begin
  FNewTitle := Args.At(0).AsString + Args.At(1).AsString;
end;

function TPad.Sum(const Args: TData): TData;
begin
  SkipRender;
  if Args.Count = 0 then
    AddError('count', 'nothing to add');
  Result := Pairs(['sum', Args.At(0).AsInteger + Args.At(1).AsInteger, 'of', Args]);
end;

procedure TPad.Save;
begin
  Validate;
  Inc(FCount, 100);
  Dispatch('saved', ['id', 5]);
  Js('window.saved = true');
end;

procedure TPad.Plan;
begin
  Validate(['day', 'required|date']);
  Inc(FCount);
end;

procedure TPad.Leave;
begin
  RedirectRoute('home', [], True);
end;

procedure TPad.Quiet;
begin
  SkipRender;
end;

procedure TPad.Clear;
begin
  Reset(['count', 'newTitle', 'tags']);
end;

procedure TPad.Flash;
begin
  CurrentRequest.Session.Flash('status', 'done');
end;

procedure TPad.Told(const Args: TData);
begin
  FNewTitle := Args['word'].AsString;
end;

{ The others }

procedure TOuter.Define;
begin
  Action('more', More);
  Action('hide', Hide);
end;

procedure TOuter.Mount(const Params: TData);
begin
  FShown := True;
end;

procedure TOuter.More;
begin
  Inc(FTotal);
end;

procedure TOuter.Hide;
begin
  FShown := False;
end;

procedure TInner.Define;
begin
  Reactive(['total']);
end;

function TPager.Render: TResponse;
begin
  Result := View('livewire.pager', ['memos', TMemo.OrderBy('id').Paginate(2)]);
end;

procedure TLatePager.Define;
begin
  Action('load', Load);
end;

procedure TLatePager.Load;
begin
  FReady := True;
end;

function TLatePager.Render: TResponse;
begin
  if FReady then
    Exit(inherited Render);
  Result := View('livewire.slow', ['text', 'no rows yet in ' + FKey]);
end;

procedure TSlow.Mount(const Params: TData);
begin
  FText := 'loaded ' + Params['word'].AsString;
end;

function TSlow.Placeholder: string;
begin
  Result := '<div>wait</div>';
end;

procedure TGone.Mount(const Params: TData);
begin
  Redirect('/elsewhere');
end;

function Door(Request: TRequest; const Next: TNext): TResponse;
begin
  if not DoorOpen then
    Exit(PlainText('closed', 403));
  Result := Next.Call(Request);
end;

procedure Routes;
begin
  Route.Livewire('/pad/{owner}', 'pad');
  Route.Livewire('/gone', 'gone');
  Route.Livewire('/guarded', 'pad').Middleware(['door']);
  Route.View('/outer', 'outer');
  Route.View('/pager', 'pager');
  Route.Livewire('/late-pager/{key}', 'late-pager');
  Route.View('/slow', 'slow');
end;

procedure SaveView(const Name, Text: string);
begin
  SaveText(BasePath('resources/views/' + Name + '.blade.html'), Text);
end;

procedure SaveViews;
begin
  SaveView('livewire/pad',
    '<div><b>{{ $count }}</b><i>{{ $this->newTitle }}</i>{{ $memo->title }}' +
    '@error(''newTitle'')<em>{{ $message }}</em>@enderror ' +
    '@session(''status'')<u>{{ $value }}</u>@endsession ' +
    '@foreach ($tags as $tag)<s @if ($loop->first) class="a" @endif>{{ $tag }}</s>@endforeach' +
    '</div>@script<script>$wire.ready = {{ $count }}</script>@endscript');
  SaveView('livewire/outer',
    '<section>{{ $total }}@if ($shown)<livewire:inner :total="$total" />@endif</section>');
  SaveView('livewire/inner', '<p>inner {{ $total }}</p>');
  SaveView('livewire/pager', '<div>@foreach ($memos as $memo)<p wire:key="{{ $memo->id }}">' +
    '{{ $memo->title }}</p>@endforeach {!! $memos->links() !!}</div>');
  SaveView('livewire/slow', '<div>{{ $text }}</div>');
  SaveView('outer', '<html><head>@livewireStyles</head><body><livewire:outer></livewire:outer>' +
    '@livewireScripts</body></html>');
  SaveView('pager', '@livewire(''pager'')');
  SaveView('slow', '<livewire:slow word="now" lazy /><livewire:slow defer />');
end;

{ Requests }

var
  Cookie, Token, Page, CacheHeader: string;
  Status: Integer;
  Answer, Effects: TData;

function Between(const Text, Before, After: string; From: Integer = 1): string;
var
  Start: Integer;
begin
  Start := Pos(Before, Text, From);
  if Start = 0 then Exit('');
  Inc(Start, Length(Before));
  Result := Copy(Text, Start, Pos(After, Text, Start) - Start);
end;

function Unescape(const Text: string): string;
begin
  Result := Text.Replace('&quot;', '"').Replace('&#039;', '''').Replace('&lt;', '<')
    .Replace('&gt;', '>').Replace('&amp;', '&');
end;

{ The snapshot of the component with this name }
function SnapshotIn(const Html, Name: string): string;
var
  At: Integer;
begin
  At := 1;
  repeat
    At := Pos('wire:snapshot="', Html, At);
    if At = 0 then Exit('');
    Result := Unescape(Between(Html, 'wire:snapshot="', '"', At));
    Inc(At);
  until ParseJson(Result)['memo']['name'].AsString = Name;
end;

procedure Open(const Address: string);
var
  Reply: TServerReply;
begin
  Reply := Application.Handle('GET', Address, '', '', Cookie);
  try
    Status := Reply.Status;
    Page := Reply.Body;
    if Reply.Headers['Set-Cookie'] <> '' then
      Cookie := Copy(Reply.Headers['Set-Cookie'], 1, Pos(';', Reply.Headers['Set-Cookie']) - 1);
    Token := Between(Page, 'data-csrf="', '"');
    CacheHeader := Reply.Headers['Cache-Control'];
  finally
    Reply.Free;
  end;
end;

procedure SendBody(const Body: string);
var
  Reply: TServerReply;
begin
  Reply := Application.Handle('POST', '/livewire/update', Body, 'application/json', Cookie,
    'X-Livewire: 1');
  try
    Status := Reply.Status;
    Page := Reply.Body;
    CacheHeader := Reply.Headers['Cache-Control'];
    Answer := TData.Null;
    Effects := TData.Null;
    if Status <> 200 then Exit;
    Answer := ParseJson(Page)['components'];
    Effects := Answer.At(0)['effects'];
  finally
    Reply.Free;
  end;
end;

procedure Send(var Snapshot: string; const Updates: TData; const Calls: array of TData);
begin
  SendBody(LivewirePayload(Snapshot, Token, Updates, Calls));
  if Status = 200 then
    Snapshot := Answer.At(0)['snapshot'].AsString;
end;

function Args(const Values: array of TData): TData;
var
  I: Integer;
begin
  Result := TData.List;
  for I := 0 to High(Values) do
    Result.Add(Values[I]);
end;

function Change(const Name: string; const Value: TData): TData;
begin
  Result := TData.Map;
  Result[Name] := Value;
end;

function ValueOf(const Snapshot, Name: string): TData;
begin
  Result := ParseJson(Snapshot)['data'][Name];
end;

function None: TData;
begin
  Result := TData.List;
end;

{ Tests }

procedure TestScript;
var
  Reply: TServerReply;
  Digest: AnsiString;
begin
  Reply := Application.Handle('GET', '/livewire/livewire.js');
  try
    CheckEquals(200, Reply.Status, 'the script');
    TSHA256.DigestHexa(BytesOf(Reply.Body), Digest);
    CheckEquals(LivewireSum, LowerCase(Digest), 'it is the one of Livewire');
  finally
    Reply.Free;
  end;
  Reply := Application.Handle('GET', '/livewire/livewire.js', '', '', '',
    'Accept-Encoding: gzip, br');
  try
    CheckEquals('gzip', Reply.Headers['Content-Encoding'], 'packed');
    Check(Length(Reply.Body) < 120000, 'it is small');
  finally
    Reply.Free;
  end;
end;

{ Returns the snapshot of the component on the page }
function TestPage: string;
var
  First: TData;
begin
  Open('/pad/lee?q=hey');
  Check(Pos('no-store', CacheHeader) > 0, 'the button to go back asks for the page again');
  CheckEquals(200, Status, 'a page');
  CheckHas('<title>Paravel</title>', Page, 'the layout');
  CheckHas('<b>0</b><i>hey</i>', Page, 'a value from the address');
  CheckHas('/livewire/livewire.js?id=', Page, 'the script is added');
  CheckHas('data-livewire-style', Page, 'and the styles');
  Check(Token <> '', 'a token');
  Result := SnapshotIn(Page, 'pad');
  CheckEquals('lee', ValueOf(Result, 'owner').AsString, 'a parameter of the path');
  CheckEquals('Small', ValueOf(Result, 'size').AsString, 'an enumeration');
  CheckEquals('null', ToJson(ValueOf(Result, 'day')), 'no date');
  CheckEquals('mdl', ValueOf(Result, 'memo').At(1)['s'].AsString, 'a model is a key');
  First := ParseJson(Unescape(Between(Page, 'wire:effects="', '"')));
  CheckEquals('["told"]', ToJson(First['listeners']), 'listeners');
  CheckEquals('q', First['url']['newTitle']['as'].AsString, 'the name in the address');
  CheckHas('$wire.ready = 0', First['scripts'].At(0).AsString, 'the script of the view');
end;

procedure TestActions(var Pad: string);
begin
  Send(Pad, TData.Map, ['increment', None]);
  CheckEquals(200, Status, 'an action');
  CheckHas('<b>1</b>', Effects['html'].AsString, 'the new HTML');
  CheckHas('wire:id="' + ParseJson(Pad)['memo']['id'].AsString + '"', Effects['html'].AsString,
    'the id stays');
  CheckEquals('[null]', ToJson(Effects['returns']), 'what the action returns');
  Check(not Effects.Has('scripts'), 'the script only once');
  Send(Pad, TData.Map, ['add', Args([5]), 'increment', None]);
  CheckEquals(7, ValueOf(Pad, 'count').AsInteger, 'two actions');
  Send(Pad, TData.Map, ['rename', Args(['글'])]);
  CheckEquals('글', ValueOf(Pad, 'newTitle').AsString, 'a text');
  Send(Pad, TData.Map, ['join', Args(['a', 'b'])]);
  CheckEquals('ab', ValueOf(Pad, 'newTitle').AsString, 'many values');
  Send(Pad, TData.Map, ['__dispatch', Args(['told', Change('word', 'hi')])]);
  CheckEquals('hi', ValueOf(Pad, 'newTitle').AsString, 'an event');
  Send(Pad, TData.Map, ['quiet', None]);
  Check(not Effects.Has('html'), 'no HTML');
  Send(Pad, TData.Map, ['increment', None, 'sum', Args([2, 3])]);
  CheckEquals('[null,{"sum":5,"of":[2,3]}]', ToJson(Effects['returns']), 'a value for the script');
  Check(not Effects.Has('html'), 'and no HTML with it');
  Send(Pad, TData.Map, ['flash', None]);
  CheckHas('<u>done</u>', Effects['html'].AsString, 'a message');
  Send(Pad, TData.Map, ['$refresh', None]);
  Check(Pos('<u>', Effects['html'].AsString) = 0, 'it is gone');
end;

procedure TestValues(var Pad: string);
var
  Updates: TData;
begin
  Updates := TData.Map;
  Updates['count'] := '12';
  Updates['small'] := 300;
  Updates['size'] := 'Large';
  Updates['day'] := '2026-12-24';
  Updates['open'] := True;
  Updates['tags'] := Args(['x', '<y>']);
  Send(Pad, Updates, []);
  CheckEquals(12, ValueOf(Pad, 'count').AsInteger, 'a number');
  CheckEquals(255, ValueOf(Pad, 'small').AsInteger, 'a number that is too large');
  CheckEquals('Large', ValueOf(Pad, 'size').AsString, 'an enumeration from the browser');
  CheckEquals('2026-12-24', ValueOf(Pad, 'day').AsString, 'a date');
  CheckEquals('true', ToJson(ValueOf(Pad, 'open')), 'a boolean');
  CheckEquals('[["x","\u003cy\u003e"],{"s":"arr"}]', ToJson(ValueOf(Pad, 'tags')), 'a list');
  CheckHas(' class="a" >x</s>', Effects['html'].AsString, 'no marks in a tag');
  CheckHas('<!--[if BLOCK]><![endif]--><s', Effects['html'].AsString, 'marks around a loop');
  CheckHas('count;small;', ValueOf(Pad, 'seen').AsString, 'Updated');
  Send(Pad, Change('tags.1', 'z'), []);
  CheckEquals('["x","z"]', ToJson(ValueOf(Pad, 'tags').At(0)), 'a part of a list');
  Send(Pad, Change('tags.0', '__rm__'), []);
  CheckEquals('["z"]', ToJson(ValueOf(Pad, 'tags').At(0)), 'an item less');
  Send(Pad, TData.Map, ['clear', None]);
  CheckEquals('0[]', ValueOf(Pad, 'count').AsString + ToJson(ValueOf(Pad, 'tags').At(0)), 'Reset');
end;

procedure TestChecks(var Pad: string);
begin
  Send(Pad, TData.Map, ['save', None]);
  CheckHas('<em>', Effects['html'].AsString, 'an error');
  CheckEquals(0, ValueOf(Pad, 'count').AsInteger, 'the rest does not run');
  Check(ParseJson(Pad)['memo']['errors'].Has('newTitle'), 'it stays');
  Send(Pad, Change('newTitle', 'much too long'), []);
  CheckHas('<em>', Effects['html'].AsString, 'one value is checked');
  Send(Pad, Change('newTitle', 'good'), ['save', None]);
  CheckEquals(100, ValueOf(Pad, 'count').AsInteger, 'saved');
  Check(Pos('<em>', Effects['html'].AsString) = 0, 'no error any more');
  CheckEquals('[{"name":"saved","params":{"id":5}}]', ToJson(Effects['dispatches']), 'dispatched');
  CheckHas('window.saved', ToJson(Effects['xjs']), 'JavaScript');
  Send(Pad, Change('day', ''), ['plan', None]);
  Check(ParseJson(Pad)['memo']['errors'].Has('day'), 'a date that is missing');
  Send(Pad, Change('day', '2026-12-25'), ['plan', None]);
  CheckEquals(101, ValueOf(Pad, 'count').AsInteger, 'a date');
  Check(not ParseJson(Pad)['memo']['errors'].Has('day'), 'without an error');
  Send(Pad, TData.Map, ['leave', None]);
  CheckHas('localhost', Effects['redirect'].AsString, 'another page');
  CheckEquals('true', ToJson(Effects['redirectUsingNavigate']), 'without loading all');
end;

procedure TestAttacks(Pad: string);
var
  Changed: string;
  Reply: TServerReply;
begin
  Send(Pad, Change('owner', 'me'), []);
  CheckEquals(419, Status, 'a locked value');
  Send(Pad, Change('memo', 2), []);
  CheckEquals(419, Status, 'a model');
  Send(Pad, Change('nope', 2), []);
  CheckEquals(419, Status, 'an unknown value');
  Send(Pad, Change('size', 'Huge'), []);
  CheckEquals(419, Status, 'an unknown name of an enumeration');
  Send(Pad, TData.Map, ['define', None]);
  CheckEquals(419, Status, 'a method that is no action');
  Send(Pad, TData.Map, ['add', None]);
  CheckEquals(419, Status, 'an action without its value');
  Changed := Pad.Replace('"count":101', '"count":999');
  Check(Changed <> Pad, 'the count is there');
  Send(Changed, TData.Map, []);
  CheckEquals(419, Status, 'a changed snapshot');
  Check(Pos('no-store', CacheHeader) > 0, 'an error is not kept');
  SendBody(LivewirePayload(Pad, 'wrong', TData.Map, []));
  CheckEquals(419, Status, 'a wrong token');
  Reply := Application.Handle('POST', '/livewire/update',
    LivewirePayload(Pad, Token, TData.Map, []), 'application/json', Cookie);
  try
    CheckEquals(404, Reply.Status, 'not from the script');
    CheckEquals('no-cache, private', Reply.Headers['Cache-Control'], 'a missing page');
  finally
    Reply.Free;
  end;
end;

procedure TestGuard;
var
  Pad: string;
begin
  Open('/guarded');
  Pad := SnapshotIn(Page, 'pad');
  Send(Pad, TData.Map, []);
  CheckEquals(200, Status, 'open');
  DoorOpen := False;
  try
    Send(Pad, TData.Map, ['increment', None]);
    CheckEquals(403, Status, 'closed since the page was loaded');
  finally
    DoorOpen := True;
  end;
  Open('/gone');
  CheckEquals(302, Status, 'Mount sends away');
end;

procedure TestNested;
var
  Outer, Inner, Changed: string;
  Both, Part: TData;
  I: Integer;
begin
  Open('/outer');
  Outer := SnapshotIn(Page, 'outer');
  Inner := SnapshotIn(Page, 'inner');
  CheckHas('inner 0', Page, 'the inner one');
  CheckEquals(2, Length(Page.Split(['livewire.js?'])), 'the script is there once');
  CheckEquals(2, Length(Page.Split(['data-livewire-style'])), 'and the styles');
  CheckEquals('["total"]', ToJson(ParseJson(Inner)['memo']['props']), 'its props');
  Both := ParseJson(LivewirePayload(Outer, Token, TData.Map, ['more', None]));
  Part := ParseJson(LivewirePayload(Inner, Token, TData.Map, ['$commit', None]));
  Part := Part['components'].At(0);
  Both['components'].Add(Part);
  SendBody(ToJson(Both));
  CheckEquals(200, Status, 'both');
  CheckHas('</p>', Effects['html'].AsString, 'a place for the inner one');
  Check(Pos('inner 1', Effects['html'].AsString) = 0, 'without its HTML');
  CheckHas('inner 1', Answer.At(1)['effects']['html'].AsString, 'it follows');
  Outer := Answer.At(0)['snapshot'].AsString;
  Part := ParseJson(Outer);
  for I := 0 to Part['memo']['children'].Count - 1 do
    Part['memo']['children'][Part['memo']['children'].KeyAt(I)] := Args(['p onclick=x', 'a']);
  Changed := ToJson(Part);
  Send(Changed, TData.Map, ['more', None]);
  CheckEquals(419, Status, 'a changed tag');
  Send(Inner, Change('total', 9), []);
  CheckEquals(419, Status, 'a value of the parent');
  Send(Outer, TData.Map, ['hide', None]);
  CheckEquals('{}', ToJson(ParseJson(Outer)['memo']['children']), 'no inner one any more');
end;

procedure TestPagesOfList;
var
  Pager: string;
begin
  Open('/pager');
  Pager := SnapshotIn(Page, 'pager');
  CheckHas('wire:click.prevent="gotoPage(2)"', Page, 'links');
  Send(Pager, TData.Map, ['nextPage', None]);
  CheckEquals(2, ValueOf(Pager, 'paginators').At(0)['page'].AsInteger, 'the next page');
  CheckHas('memo3', Effects['html'].AsString, 'its rows');
  CheckHas('gotoPage(1)', Effects['html'].AsString, 'its links');
  Open('/pager?page=2');
  CheckHas('memo3', Page, 'a page from the address');
  Open('/late-pager/list?page=2');
  Pager := SnapshotIn(Page, 'late-pager');
  CheckHas('no rows yet in list', Page, 'a parameter with the name key');
  Send(Pager, TData.Map, ['load', None]);
  CheckHas('memo3', Effects['html'].AsString, 'the page from the address, in a later request');
  CheckEquals('page', Effects['url']['paginators.page']['as'].AsString, 'it follows the pages');
  Send(Pager, TData.Map, ['previousPage', None]);
  CheckHas('memo1', Effects['html'].AsString, 'the page before it');
  Check(not Effects.Has('url'), 'it follows them already');
end;

procedure TestLazy;
var
  Slow, Params: string;
begin
  Open('/slow');
  Slow := SnapshotIn(Page, 'slow');
  CheckHas('>wait</div>', Page, 'the placeholder');
  CheckHas('x-intersect="', Page, 'when it is seen');
  CheckHas('x-init="', Page, 'or at once');
  Params := Between(Unescape(Page), '__lazyLoad(''', '''');
  Send(Slow, TData.Map, ['$refresh', None]);
  CheckEquals(419, Status, 'nothing before it is loaded');
  Send(Slow, TData.Map, ['__lazyLoad', Args(['e30='])]);
  CheckEquals(419, Status, 'other parameters');
  Send(Slow, TData.Map, ['__lazyLoad', Args([Params])]);
  CheckHas('loaded now', Effects['html'].AsString, 'loaded');
end;

procedure TestLivewire;
var
  Scope: TScope;
  Pad: string;
  I: Integer;
begin
  Scope := TScope.Create;
  try
    with Schema.CreateTable('memos') do
    begin
      Id;
      Str('title');
      Timestamps;
    end;
    Schema.Flush;
    for I := 1 to 5 do
      TMemo.CreateFrom(['title', 'memo' + IntToStr(I)]);
    SaveViews;
    TestScript;
    Pad := TestPage;
    TestActions(Pad);
    TestValues(Pad);
    TestChecks(Pad);
    TestAttacks(Pad);
    TestGuard;
    TestNested;
    TestPagesOfList;
    TestLazy;
  finally
    Answer := TData.Null;
    Effects := TData.Null;
    Scope.Free;
  end;
end;

initialization
  RegisterMiddleware('door', Door);
  RegisterRoutes(Routes);
  RegisterLivewire('pad', TPad);
  RegisterLivewire('outer', TOuter);
  RegisterLivewire('inner', TInner);
  RegisterLivewire('pager', TPager);
  RegisterLivewire('late-pager', TLatePager);
  RegisterLivewire('slow', TSlow);
  RegisterLivewire('gone', TGone);
end.
