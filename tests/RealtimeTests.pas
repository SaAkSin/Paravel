{ Tests of streams, of websockets and of broadcasting, with a real server }
unit RealtimeTests;

{$mode delphi}{$H+}

interface

uses
  Paravel.Server;

procedure TestStreams;
procedure TestLivewireStream;
procedure TestBroadcast;

{ A server for a test, with the routes of all tests }
procedure StartServer;
procedure StopServer;
{ Asks for a page like a browser, and hangs up as soon as Text has come }
procedure CloseEarly(const Path, Text: string);

var
  Server: TWebServer;

implementation

uses
  SysUtils, Classes, ssockets, Testing, Paravel.Support, Paravel.Http,
  Paravel.Routing, Paravel.Application, Paravel.HttpClient, Paravel.Livewire,
  Paravel.Model, Paravel.Events, Paravel.Queue, Paravel.Notifications, Paravel.Broadcast,
  Paravel.Database;

type
  TLoop = class(TThread)
  protected
    procedure Execute; override;
  end;

  TTyping = class(TLivewireComponent)
  private
    FText: string;
    procedure Write;
  protected
    procedure Define; override;
    function Render: TResponse; override;
  published
    property Text: string read FText write FText;
  end;

  { Listeners with the name of a channel }
  THearing = class(TLivewireComponent)
  private
    FOrderId: Integer;
    FHeard: string;
    procedure Hear(const Args: TData);
  protected
    procedure Define; override;
    function Render: TResponse; override;
  published
    property OrderId: Integer read FOrderId write FOrderId;
    property Heard: string read FHeard write FHeard;
  end;

  TVisitor = class;
  TVisitor = class(TModel<TVisitor>)
  private
    FId: Int64;
    FName, FSecret: string;
  protected
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
    property Secret: string read FSecret write FSecret;
  end;

  TCame = class(TEvent)
  private
    FVisitor: TVisitor;
    FCount: Integer;
  public
    function BroadcastOn: TStringArray; override;
  published
    property Visitor: TVisitor read FVisitor write FVisitor;
    property Count: Integer read FCount write FCount;
  end;

  TRing = class(TNotification)
  protected
    function Via(const Receiver: TData): TStringArray; override;
    function ToBroadcast(const Receiver: TData): TData; override;
  end;

  TVisitorTable = class(TMigration)
  public
    procedure Up; override;
  end;

var
  Loop: TLoop;
  { What the streams have done }
  Written: Integer;
  Stopped: Boolean;

procedure TLoop.Execute;
begin
  Server.Run;
end;

procedure StartServer;
var
  Port: Integer;
begin
  Server := TWebServer.Create(HandleRequest);
  Server.WorkerCount := 1;
  for Port := 18261 to 18290 do
    try
      Server.Listen('127.0.0.1', Port);
      Break;
    except
      on E: EServer do Continue;
    end;
  Application.Server := Server;
  Application.Quiet := True;
  Loop := TLoop.Create(False);
end;

procedure StopServer;
begin
  Server.Stop;
  Loop.WaitFor;
  Loop.Free;
  Application.Server := nil;
  Application.Quiet := False;
  Server.Free;
end;

{ Streams }

procedure Count(Output: TOutput);
var
  I: Integer;
begin
  for I := 1 to 3 do
    Output.WriteLine(CurrentRequest.Input('name').AsString + IntToStr(I));
end;

procedure Tell(Output: TOutput);
begin
  Output.Event('one'#10'two', 'news', '7');
  Output.Event('', 'empty');
  Output.Event(Pairs(['a', 1]));
  { Until the browser goes }
  while Output.Wait(20) do
    Inc(Written);
  Stopped := True;
end;

procedure Much(Output: TOutput);
var
  I: Integer;
begin
  for I := 1 to 40 do
    Output.Write(StringOfChar('x', 100000));
end;

procedure Fall(Output: TOutput);
begin
  Output.Write('before');
  raise EParavel.Create('It fell.');
end;

function CountPage(Request: TRequest): TResponse;
begin
  Result := Stream(Count);
end;

function TellPage(Request: TRequest): TResponse;
begin
  Result := EventStream(Tell);
end;

function MuchPage(Request: TRequest): TResponse;
begin
  Result := Stream(Much);
end;

function FallPage(Request: TRequest): TResponse;
begin
  Result := Stream(Fall);
end;

function SavePage(Request: TRequest): TResponse;
begin
  Result := StreamDownload(Count, 'a b.csv');
end;

function QuickPage(Request: TRequest): TResponse;
begin
  Result := PlainText('quick');
end;

procedure TTyping.Define;
begin
  Action('write', Write);
end;

procedure TTyping.Write;
begin
  Stream('answer', '한 <b>');
  StreamHtml('answer', '<i>x</i>', True);
  Text := 'all';
end;

function TTyping.Render: TResponse;
begin
  Result := HtmlText('<div><p wire:stream="answer">' + Text + '</p></div>');
end;

procedure THearing.Define;
begin
  Listen('echo-private:orders.{orderId},.Shipped', Hear);
end;

procedure THearing.Hear(const Args: TData);
begin
  Heard := Args.At(0)['a'].AsString;
end;

function THearing.Render: TResponse;
begin
  Result := HtmlText('<div>heard ' + Heard + '</div>');
end;

function Connect: TInetSocket;
begin
  Result := TInetSocket.Create('127.0.0.1', Server.Port);
  { The server closes a silent websocket after five to six seconds. }
  Result.IOTimeout := 10000;
end;

procedure SendText(Socket: TInetSocket; const Text: string);
begin
  Socket.WriteBuffer(Text[1], Length(Text));
end;

{ Reads until Text has come, or the connection ends }
function ReadTo(Socket: TInetSocket; const Text: string): string;
var
  Buffer: array[0..4095] of Char;
  Got: Integer;
begin
  Result := '';
  while (Text = '') or (Pos(Text, Result) = 0) do
  begin
    Got := Socket.Read(Buffer, SizeOf(Buffer));
    if Got <= 0 then Exit;
    Result := Result + Copy(Buffer, 1, Got);
  end;
end;

procedure CloseEarly(const Path, Text: string);
var
  Socket: TInetSocket;
begin
  Socket := Connect;
  try
    SendText(Socket, 'GET ' + Path + ' HTTP/1.1'#13#10'Host: a'#13#10#13#10);
    ReadTo(Socket, Text);
  finally
    Socket.Free;
  end;
end;

procedure WaitFor(var Flag: Boolean);
var
  I: Integer;
begin
  for I := 1 to 300 do
    if not Flag then
      Sleep(10);
end;

{ The head of a file and the file are two pieces. The second one must not wait until this end
  confirms the first one, which it does late after some requests on the same connection. }
procedure TestFilesAtOnce;
var
  Socket: TInetSocket;
  Best, Start: QWord;
  I: Integer;
begin
  SaveText(BasePath('public/quick.css'), 'the end');
  Socket := Connect;
  try
    Best := High(QWord);
    for I := 1 to 20 do
    begin
      Start := GetTickCount64;
      SendText(Socket, 'GET /quick.css HTTP/1.1'#13#10'Host: a'#13#10#13#10);
      ReadTo(Socket, 'the end');
      { The first ones are confirmed at once. The best one, because the computer may be busy. }
      if (I > 10) and (GetTickCount64 - Start < Best) then
        Best := GetTickCount64 - Start;
    end;
    Check(Best < 30, 'a file does not wait, but the best took ' + IntToStr(Best) + ' ms');
  finally
    Socket.Free;
  end;
end;

procedure TestStreams;
var
  Socket, Second: TInetSocket;
  Base, Text: string;
  Answer: IHttpResponse;
  Reply: TServerReply;
  Raised: Boolean;
begin
  StartServer;
  try
    Base := 'http://127.0.0.1:' + IntToStr(Server.Port);
    Answer := Http.Get(Base + '/stream/count', ['name', 'n']);
    CheckEquals('n1'#10'n2'#10'n3'#10, Answer.Body, 'the whole stream');
    CheckEquals('chunked', Answer.Header('Transfer-Encoding'), 'in chunks');
    CheckEquals('', Http.Request.Head(Base + '/stream/count').Body, 'only the head');
    CheckEquals(4000000, Length(Http.Get(Base + '/stream/much').Body), 'more than fits at once');
    CheckHas('filename="a b.csv"', Http.Get(Base + '/stream/save').Header('Content-Disposition'),
      'a download');
    Raised := False;
    try
      Http.Get(Base + '/stream/fall');
    except
      on E: EHttpConnection do Raised := True;
    end;
    Check(Raised, 'a stream that breaks off is no complete answer');

    { An older browser, and the connection stays for the next request with a newer one }
    Socket := Connect;
    SendText(Socket, 'GET /stream/count HTTP/1.0'#13#10#13#10);
    Text := ReadTo(Socket, '');
    CheckEquals('1'#10'2'#10'3'#10, Copy(Text, Pos(#13#10#13#10, Text) + 4, MaxInt),
      'without chunks');
    Socket.Free;
    Socket := Connect;
    SendText(Socket, 'GET /stream/count HTTP/1.1'#13#10'Host: a'#13#10#13#10 +
      'GET /quick HTTP/1.1'#13#10'Host: a'#13#10#13#10);
    CheckHas(#13#10'0'#13#10#13#10'HTTP/1.1 200', ReadTo(Socket, 'quick'), 'the next answer');
    Socket.Free;
    TestFilesAtOnce;

    { Events, while the only worker stays free for others }
    Socket := Connect;
    Second := Connect;
    Written := 0;
    Stopped := False;
    SendText(Socket, 'GET /stream/tell HTTP/1.1'#13#10'Host: a'#13#10#13#10);
    Text := ReadTo(Socket, '{"a":1}'#10#10);
    CheckHas('event: news'#10'id: 7'#10'data: one'#10'data: two'#10#10, Text, 'an event');
    CheckHas('event: empty'#10'data:'#10#10, Text, 'an event without data');
    CheckHas('Content-Type: text/event-stream', Text, 'its type');
    SendText(Second, 'GET /quick HTTP/1.1'#13#10'Host: a'#13#10#13#10);
    CheckHas('quick', ReadTo(Second, 'quick'), 'another request meanwhile');
    Check(not Stopped, 'it still runs');
    Socket.Free;
    Second.Free;
    WaitFor(Stopped);
    Check(Stopped, 'the browser has gone');

    { No more than allowed }
    Server.StreamLimit := 0;
    CheckEquals(503, Http.Get(Base + '/stream/count').Status, 'too many');
    Server.StreamLimit := 5;
    { A stream does not keep the server from ending. }
    Stopped := False;
    Socket := Connect;
    SendText(Socket, 'GET /stream/tell HTTP/1.1'#13#10'Host: a'#13#10#13#10);
    ReadTo(Socket, '{"a":1}');
  finally
    StopServer;
  end;
  Check(Stopped, 'it ends with the server');
  Socket.Free;

  { Without a server }
  Reply := Application.Handle('GET', '/stream/count');
  CheckEquals('1'#10'2'#10'3'#10, Reply.Body, 'for tests');
  Reply.Free;
  SetCurrentReply(nil);
end;

{ Livewire }

function ComponentPage(Request: TRequest): TResponse;
begin
  Result := HtmlText(MountLivewire(Request.Param('name'), ['orderId', 5]));
end;

function Between(const Text, Before, After: string): string;
var
  Start: Integer;
begin
  Start := Pos(Before, Text);
  if Start = 0 then Exit('');
  Inc(Start, Length(Before));
  Result := Copy(Text, Start, Pos(After, Text, Start) - Start);
end;

function CallComponent(const Name, Action: string; const Args: TData): TServerReply;
var
  Page: TServerReply;
  Snapshot: string;
begin
  Page := Application.Handle('GET', '/component/' + Name);
  Snapshot := Between(Page.Body, 'wire:snapshot="', '"').Replace('&quot;', '"')
    .Replace('&amp;', '&');
  CheckHas('"memo"', Snapshot, 'the component is there');
  if Name = 'hearing' then
    CheckHas('[&quot;echo-private:orders.5,.Shipped&quot;]', Page.Body, 'the name of the channel');
  Page.Free;
  Result := Application.Handle('POST', '/livewire/update', LivewirePayload(Snapshot, '', TData.Map,
    [Action, Args]), 'application/json', '', 'X-Livewire: 1'#10'Sec-Fetch-Site: same-origin');
end;

procedure TestLivewireStream;
var
  Scope: TScope;
  Reply: TServerReply;
  Args: TData;
begin
  Scope := TScope.Create;
  try
    Reply := CallComponent('typing', 'write', TData.List);
    CheckEquals(1, Pos('{"stream":true,"body":{', Reply.Body), 'it begins with a piece');
    CheckHas('"content":"\ud55c \u0026lt;b\u0026gt;"', Reply.Body,
      'a text, in ASCII');
    CheckHas('x\u003c/i\u003e","mode":"replace"},"endStream":true}{"components":', Reply.Body,
      'the answer comes behind it');
    CheckEquals('1', Reply.Headers['X-Livewire-Stream'], 'the script knows it');
    Reply.Free;
    Args := TData.List;
    Args.Add('echo-private:orders.5,.Shipped');
    Args.Add(ParseJson('[{"a":"one"}]'));
    Reply := CallComponent('hearing', '__dispatch', Args);
    CheckHas('heard one', Reply.Body, 'an event of Echo');
    Reply.Free;
  finally
    Scope.Free;
  end;
end;

{ Broadcasting }

class procedure TVisitor.Define(Model: TModelInfo);
begin
  Model.Fillable(['name', 'secret']);
  Model.Hidden(['secret']);
end;

procedure TVisitorTable.Up;
begin
  with Schema.CreateTable('visitors') do
  begin
    Id;
    Str('name');
    Str('secret');
  end;
end;

function TCame.BroadcastOn: TStringArray;
begin
  Result := [PrivateChannel('visits.1'), 'all'];
end;

function TRing.Via(const Receiver: TData): TStringArray;
begin
  Result := ['broadcast'];
end;

function TRing.ToBroadcast(const Receiver: TData): TData;
begin
  Result := Pairs(['text', 'ring']);
end;

function MayListen(User: TModel; const Params: TData): TData;
begin
  if Params['id'].AsString = '1' then
    Result := Pairs(['name', User['name']])
  else
    Result := False;
end;

function AsVisitor(Request: TRequest; const Next: TNext): TResponse;
begin
  Request.KnownUser := TVisitor.Find(StrToIntDef(Request.Header('X-Visitor'), 0));
  Result := Next.Call(Request);
end;

function ShipPage(Request: TRequest): TResponse;
var
  Came: TCame;
begin
  Came := TCame.Create;
  Came.Visitor := TVisitor.Find(1);
  Came.Count := 3;
  if Request.Has('others') then
    Came.ToOthers;
  Event.Dispatch(Came);
  Notify.Send(Came.Visitor, TRing.Create);
  Result := PlainText('sent');
end;

{ A frame as a browser sends it, with a mask }
function Frame(const Text: string; Kind: Integer = 1; Last: Boolean = True): string;
const
  Mask = 'abcd';
var
  I: Integer;
begin
  Result := Chr(Kind or Ord(Last) * 128);
  if Length(Text) < 126 then
    Result := Result + Chr(128 or Length(Text))
  else
    Result := Result + Chr(128 or 126) + Chr(Length(Text) shr 8) + Chr(Length(Text) and 255);
  Result := Result + Mask;
  for I := 1 to Length(Text) do
    Result := Result + Chr(Ord(Text[I]) xor Ord(Mask[(I - 1) and 3 + 1]));
end;

function ReadCount(Socket: TInetSocket; Count: Integer): string;
begin
  SetLength(Result, Count);
  if Count > 0 then
    Socket.ReadBuffer(Result[1], Count);
end;

{ The text of the next frame, or #<kind> and the text when it is no text }
function NextFrame(Socket: TInetSocket): string;
var
  Head: string;
  Size: Integer;
begin
  Head := ReadCount(Socket, 2);
  Size := Ord(Head[2]);
  if Size = 126 then
  begin
    Result := ReadCount(Socket, 2);
    Size := Ord(Result[1]) * 256 + Ord(Result[2]);
  end;
  Result := ReadCount(Socket, Size);
  if Ord(Head[1]) and 15 <> 1 then
    Result := Chr(Ord(Head[1]) and 15) + Result;
end;

{ Opens a websocket and returns its first message }
function Open(const Key: string; out Hello: string): TInetSocket;
var
  Head: string;
begin
  Result := Connect;
  SendText(Result, 'GET /app/' + Key + '?protocol=7 HTTP/1.1'#13#10'Host: a'#13#10 +
    'Connection: keep-alive, Upgrade'#13#10'Upgrade: websocket'#13#10 +
    'Sec-WebSocket-Version: 13'#13#10'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ=='#13#10#13#10);
  Head := '';
  while Pos(#13#10#13#10, Head) = 0 do
    Head := Head + ReadCount(Result, 1);
  CheckHas('HTTP/1.1 101', Head, 'it becomes a websocket');
  { The example of RFC 6455 }
  CheckHas('Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=', Head, 'the answer to the key');
  Hello := NextFrame(Result);
end;

procedure Say(Socket: TInetSocket; const Event: string; const Data: TData);
begin
  SendText(Socket, Frame(ToJson(Pairs(['event', Event, 'data', Data]))));
end;

function Permission(const Socket, Channel: string; Visitor: Integer = 1): IHttpResponse;
begin
  Result := Http.AsForm.WithHeader('X-Visitor', IntToStr(Visitor))
    .WithHeader('Sec-Fetch-Site', 'same-origin')
    .Post('http://127.0.0.1:' + IntToStr(Server.Port) + '/broadcasting/auth',
    ['socket_id', Socket, 'channel_name', Channel]);
end;

{ Listens to a channel that needs a permission, and returns the answer }
function Join(Socket: TInetSocket; const Id, Channel: string; Visitor: Integer): string;
var
  Data: TData;
begin
  Data := Permission(Id, Channel, Visitor).Json;
  Data['channel'] := Channel;
  Say(Socket, 'pusher:subscribe', Data);
  Result := NextFrame(Socket);
end;

procedure TestBroadcast;
var
  Scope: TScope;
  First, Second: TInetSocket;
  FirstId, SecondId, Hello, Base, Text: string;
begin
  RegisterMigration('2026_01_01_000007_create_visitors', TVisitorTable);
  RunMigrations;
  Scope := TScope.Create;
  SetEnv('BROADCAST_CONNECTION', 'server');
  SetEnv('BROADCAST_APP_KEY', 'key');
  SetEnv('BROADCAST_APP_SECRET', 'secret');
  StartServer;
  First := nil;
  Second := nil;
  try
    TVisitor.CreateFrom(['name', 'Kim', 'secret', 'x']);
    TVisitor.CreateFrom(['name', 'Lee', 'secret', 'x']);
    Base := 'http://127.0.0.1:' + IntToStr(Server.Port);
    SetEnv('APP_URL', Base);

    First := Open('wrong', Hello);
    CheckHas('"code":4001', Hello, 'a wrong key');
    CheckEquals(#8#15#161, NextFrame(First), 'and the end');
    CheckEquals('', ReadTo(First, ''), 'the server closes it');
    FreeAndNil(First);
    CheckEquals(426, Http.Get(Base + '/app/key').Status, 'only for websockets');

    First := Open('key', Hello);
    FirstId := ParseJson(ParseJson(Hello)['data'].AsString)['socket_id'].AsString;
    Check(FirstId <> '', 'its number');
    Second := Open('key', Hello);
    SecondId := ParseJson(ParseJson(Hello)['data'].AsString)['socket_id'].AsString;
    Say(First, 'pusher:ping', TData.Map);
    CheckHas('pusher:pong', NextFrame(First), 'ping of the script');
    SendText(First, Frame('hi', 9));
    CheckEquals(#10'hi', NextFrame(First), 'ping of the browser');
    { In two parts, with a ping in between }
    Text := ToJson(Pairs(['event', 'pusher:subscribe', 'data', Pairs(['channel', 'all'])]));
    SendText(First, Frame(Copy(Text, 1, 10), 1, False) + Frame('', 9) + Frame(Copy(Text, 11, 999), 0));
    CheckEquals(#10, NextFrame(First), 'the ping comes first');
    CheckEquals('{"event":"pusher_internal:subscription_succeeded","channel":"all","data":"{}"}',
      NextFrame(First), 'a public channel');
    SendText(First, Frame('no json'));
    CheckHas('"code":4200', NextFrame(First), 'what nobody can read');

    { Private channels }
    Say(Second, 'pusher:subscribe', Pairs(['channel', 'private-visits.1', 'auth', 'key:wrong']));
    CheckHas('"code":4009', NextFrame(Second), 'without a permission');
    CheckEquals(403, Permission(SecondId, 'private-visits.2').Status, 'the program says no');
    CheckEquals(403, Permission(SecondId, 'private-other.1').Status, 'nobody has said yes');
    CheckEquals(403, Permission(SecondId, 'private-visits.1', 9).Status, 'nobody has logged in');
    CheckEquals(403, Permission('1.2:private-visits.1', 'private-visits.1').Status, 'a trick');
    CheckHas('subscription_succeeded', Join(Second, SecondId, 'private-visits.1', 1), 'allowed');

    { An event }
    CheckEquals('sent', Http.Get(Base + '/ship').Body, 'the program sends it');
    Text := NextFrame(Second);
    CheckHas('"event":"Came","channel":"private-visits.1"', Text, 'it has come');
    CheckEquals('{"count":3,"visitor":{"id":1,"name":"Kim"}}',
      ToJson(Pairs(['count', ParseJson(ParseJson(Text)['data'].AsString)['count'], 'visitor',
      ParseJson(ParseJson(Text)['data'].AsString)['visitor']])), 'with its data, but no secret');
    CheckHas('"channel":"all"', NextFrame(First), 'the other channel');
    Http.WithHeader('X-Socket-ID', FirstId).Get(Base + '/ship', ['others', 1]);
    CheckHas('Came', NextFrame(Second), 'to others');
    Broadcast.Send(['all'], 'last', 'one');
    CheckHas('"event":"last"', NextFrame(First), 'but not to the one who knows');

    { From another program }
    SetEnv('BROADCAST_SERVERS', Base);
    Broadcast.Send(['all'], 'far', '한글');
    SetEnv('BROADCAST_SERVERS', '');
    CheckHas('"event":"far"', NextFrame(First), 'over HTTP');
    CheckEquals(401, Http.Post(Base + '/apps/paravel/events?auth_key=key&auth_signature=x',
      ['name', 'a']).Status, 'a wrong signature');

    { Those who are here }
    Text := Join(First, FirstId, 'presence-visits.1', 1);
    CheckEquals('{"presence":{"count":1,"ids":["1"],"hash":{"1":{"name":"Kim"}}}}',
      ParseJson(Text)['data'].AsString, 'the first one');
    CheckHas('\"count\":2', Join(Second, SecondId, 'presence-visits.1', 2), 'the second one');
    CheckHas('member_added', NextFrame(First), 'the first one gets to know it');
    SendText(Second, Frame(ToJson(Pairs(['event', 'client-typing', 'channel', 'presence-visits.1',
      'data', Pairs(['a', 1])]))));
    CheckEquals('{"event":"client-typing","channel":"presence-visits.1","data":{"a":1},' +
      '"user_id":"2"}', NextFrame(First), 'a whisper');
    SendText(Second, Frame(ToJson(Pairs(['event', 'client-typing', 'channel', 'all']))));
    CheckHas('4009', NextFrame(Second), 'not in a public channel');
    { A notification. This socket still listens to private-visits.1. }
    Say(Second, 'pusher:unsubscribe', Pairs(['channel', 'private-visits.1']));
    CheckHas('subscription_succeeded', Join(Second, SecondId, 'private-visitor.1', 1), 'its own');
    Http.Get(Base + '/ship');
    Text := NextFrame(Second);
    CheckHas('BroadcastNotificationCreated', Text, 'a notification');
    CheckHas('\"text\":\"ring\"', Text, 'its data');
    NextFrame(First);

    SendText(Second, Frame(#3#232, 8));
    CheckEquals(#8#3#232, NextFrame(Second), 'closed as asked');
    CheckHas('member_removed', NextFrame(First), 'the others get to know it');
    { Not masked }
    SendText(First, #129#2'ab');
    CheckEquals(#8#3#234, NextFrame(First), 'a frame that no browser sends');

    { For tests }
    Broadcast.Fake;
    Http.Get(Base + '/ship');
    CheckEquals('["private-visits.1","all"]', ToJson(Broadcast.Sent.At(0)['channels']), 'faked');
    Broadcast.StopFaking;
  finally
    First.Free;
    Second.Free;
    StopServer;
    SetEnv('BROADCAST_CONNECTION', 'null');
    SetEnv('APP_URL', '');
    Scope.Free;
  end;
end;

procedure Routes;
begin
  Route.Get('/stream/count', CountPage);
  Route.Get('/stream/tell', TellPage);
  Route.Get('/stream/much', MuchPage);
  Route.Get('/stream/fall', FallPage);
  Route.Get('/stream/save', SavePage);
  Route.Get('/quick', QuickPage);
  Route.Get('/component/{name}', ComponentPage);
  Route.Get('/ship', ShipPage);
  Broadcast.Routes(['as-visitor']);
end;

initialization
  RegisterRoutes(Routes);
  RegisterLivewire('typing', TTyping);
  RegisterLivewire('hearing', THearing);
  RegisterMiddleware('as-visitor', AsVisitor);
  Broadcast.Channel('visits.{id}', MayListen);
  Broadcast.Channel('visitor.{id}', MayListen);
end.
