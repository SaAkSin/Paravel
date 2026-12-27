(* Tells browsers at once that something has happened. The server keeps a websocket open to each
  of them, and speaks the protocol of Pusher there, so that Laravel Echo and Livewire can listen
  without any other program.

    Broadcast.Routes;                                        // with the other routes
    Broadcast.Channel('orders.{id}', MaySeeOrder);           // who may listen

    type
      TOrderShipped = class(TEvent)
        ...
        function BroadcastOn: TStringArray; override;
      end;

    function TOrderShipped.BroadcastOn: TStringArray;
    begin
      Result := [PrivateChannel('orders.' + Order.Key.AsString)];
    end;

    Event.Dispatch(Shipped);

  In the browser: Echo.private('orders.5').listen('.OrderShipped', (e) => ...)

  BROADCAST_CONNECTION in .env says where it goes:

    null      nowhere. This is the default.
    server    to the browsers of this server. Other programs of the project, such as queue:work,
              tell it to the server over HTTP: to APP_URL, or to all of BROADCAST_SERVERS.
    pusher    to a service with the same protocol, whose address is BROADCAST_URL
    log       into the log

  The command broadcast:key writes the keys that both ends need. *)
unit Paravel.Broadcast;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support, Paravel.Model;

type
  { For Broadcast.Channel. Params has what stands in the braces of the name. False or NULL is a
    no. For a presence channel, a map says what the others get to know of this user. }
  TChannelCheck = function(User: TModel; const Params: TData): TData;

  Broadcast = class
  public
    { The addresses that browsers and other servers need, for the routes of the program }
    class procedure Routes; overload; static;
    { With this middleware for the question who may listen: ['auth'] }
    class procedure Routes(const Middleware: array of string); overload; static;
    { Who may listen to private-<Pattern> and presence-<Pattern>. Without one, nobody may. }
    class procedure Channel(const Pattern: string; Check: TChannelCheck); static;
    { Sends it now, without an event. ExceptSocket is left out. }
    class procedure Send(const Channels: array of string; const Event: string; const Data: TData;
      const ExceptSocket: string = ''); static;
    { The socket of the browser that has sent this request, or '' }
    class function CurrentSocket: string; static;

    { For tests: maps with channels, event, data and except }
    class procedure Fake; static;
    class function Sent: TData; static;
    class procedure StopFaking; static;
  end;

function PrivateChannel(const Name: string): string;
{ A private one whose listeners know each other }
function PresenceChannel(const Name: string): string;

implementation

uses
  Classes, DateUtils, md5, Paravel.Server, Paravel.Http, Paravel.Routing, Paravel.Crypto,
  Paravel.HttpClient, Paravel.Logging, Paravel.Queue, Paravel.Events, Paravel.View,
  Paravel.Application;

const
  { For one browser }
  MaxChannels = 100;
  { Events that one browser may send to others in a second }
  MaxWhispers = 10;

type
  TNamedCheck = record
    Pattern: string;
    Check: TChannelCheck;
  end;

  TSendBroadcast = class(TJob)
  private
    FChannels, FEvent, FData, FExceptSocket: string;
  public
    procedure Handle; override;
  published
    property Channels: string read FChannels write FChannels;
    property Event: string read FEvent write FEvent;
    property Data: string read FData write FData;
    property ExceptSocket: string read FExceptSocket write FExceptSocket;
  end;

  { Everything from here on belongs to the thread of the loop, and needs no locks. }

  { A browser }
  TListener = class
    Socket: TServerSocket;
    Id: string;
    { The names of its channels }
    Channels: TStringList;
    Second: Int64;
    Whispers: Integer;
    constructor Create;
    destructor Destroy; override;
  end;

  { A browser in a channel. UserId and Info are only for a presence channel. }
  TSeat = class
    Listener: TListener;
    UserId, Info: string;
  end;

  TChannel = class
    Name: string;
    Seats: TList;
    constructor Create;
    destructor Destroy; override;
    function Find(Listener: TListener): Integer;
    { How many browsers this user has here }
    function CountUser(const UserId: string): Integer;
    procedure Send(const Text: string; Without: TListener);
  end;

  TListeners = class(TSocketHandler)
  private
    procedure Subscribe(Listener: TListener; const Data: TData);
    procedure Unsubscribe(Listener: TListener; const Name: string);
    procedure Whisper(Listener: TListener; const Event: string; const Message: TData);
  public
    procedure Opened(Socket: TServerSocket); override;
    procedure Received(Socket: TServerSocket; const Text: string); override;
    procedure Closed(Socket: TServerSocket); override;
  end;

  { For a wrong key. Only a websocket can tell the script why. }
  TStrangers = class(TSocketHandler)
  public
    procedure Opened(Socket: TServerSocket); override;
    procedure Received(Socket: TServerSocket; const Text: string); override;
  end;

var
  Checks: array of TNamedCheck;
  Faking: Boolean = False;
  FakeSent: TStringArray;
  Listeners: TListeners;
  Strangers: TStrangers;
  { TChannel by name }
  Channels: TStringList;
  Lock: TRTLCriticalSection;

function PrivateChannel(const Name: string): string;
begin
  Result := 'private-' + Name;
end;

function PresenceChannel(const Name: string): string;
begin
  Result := 'presence-' + Name;
end;

function AppId: string;
begin
  Result := Env('BROADCAST_APP_ID', 'paravel');
end;

{ Raises when the program has no keys }
function KeyOf(const Name: string): string;
begin
  Result := Env(Name);
  if Result = '' then
    raise EParavel.CreateFmt('There is no %s, neither in the environment nor in .env. ' +
      'The command broadcast:key writes one into .env.', [Name]);
end;

function Signature(const Text: string): string;
begin
  Result := ToHex(HmacSha256(Text, KeyOf('BROADCAST_APP_SECRET')));
end;

function UnixNow: Int64;
begin
  Result := DateTimeToUnix(Now, False);
end;

{ The channels in the server }

constructor TListener.Create;
begin
  inherited Create;
  Channels := TStringList.Create;
end;

destructor TListener.Destroy;
begin
  Channels.Free;
  inherited Destroy;
end;

constructor TChannel.Create;
begin
  inherited Create;
  Seats := TList.Create;
end;

destructor TChannel.Destroy;
var
  I: Integer;
begin
  for I := 0 to Seats.Count - 1 do
    TObject(Seats[I]).Free;
  Seats.Free;
  inherited Destroy;
end;

function TChannel.Find(Listener: TListener): Integer;
begin
  for Result := 0 to Seats.Count - 1 do
    if TSeat(Seats[Result]).Listener = Listener then Exit;
  Result := -1;
end;

function TChannel.CountUser(const UserId: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to Seats.Count - 1 do
    if TSeat(Seats[I]).UserId = UserId then
      Inc(Result);
end;

procedure TChannel.Send(const Text: string; Without: TListener);
var
  I: Integer;
begin
  for I := 0 to Seats.Count - 1 do
    if TSeat(Seats[I]).Listener <> Without then
      TSeat(Seats[I]).Listener.Socket.Send(Text);
end;

function FindChannel(const Name: string): TChannel;
var
  Index: Integer;
begin
  Result := nil;
  if Channels.Find(Name, Index) then
    Result := TChannel(Channels.Objects[Index]);
end;

{ The data of an event is a text with JSON in it. That is how the protocol wants it. }
function MessageText(const Event, Channel, Data: string): string;
var
  Map: TData;
begin
  Map := TData.Map;
  Map['event'] := Event;
  if Channel <> '' then
    Map['channel'] := Channel;
  if Data <> '' then
    Map['data'] := Data;
  Result := ToJson(Map);
end;

procedure SendError(Socket: TServerSocket; Code: Integer; const Text: string);
begin
  Socket.Send(ToJson(Pairs(['event', 'pusher:error', 'data', Pairs(['code', Code, 'message',
    Text])])));
end;

{ For TWebServer.Post: a map with channels, event, data and except }
procedure Distribute(const Text: string);
var
  Data: TData;
  I, J: Integer;
  Channel: TChannel;
  Without: TListener;
  Name: string;
begin
  Data := ParseJson(Text);
  for I := 0 to Data['channels'].Count - 1 do
  begin
    Name := Data['channels'].At(I).AsString;
    Channel := FindChannel(Name);
    if Channel = nil then Continue;
    Without := nil;
    if Data['except'].AsString <> '' then
      for J := 0 to Channel.Seats.Count - 1 do
        if TSeat(Channel.Seats[J]).Listener.Id = Data['except'].AsString then
          Without := TSeat(Channel.Seats[J]).Listener;
    Channel.Send(MessageText(Data['event'].AsString, Name, Data['data'].AsString), Without);
  end;
end;

function IsPresence(const Name: string): Boolean;
begin
  Result := StartsWith('presence-', Name);
end;

function IsGuarded(const Name: string): Boolean;
begin
  Result := StartsWith('private-', Name) or IsPresence(Name);
end;

function IsChannelName(const Name: string): Boolean;
var
  C: Char;
begin
  Result := (Name <> '') and (Length(Name) <= 164);
  for C in Name do
    Result := Result and (C in ['A'..'Z', 'a'..'z', '0'..'9', '_', '-', '=', '@', ',', '.', ';']);
end;

procedure TListeners.Opened(Socket: TServerSocket);
var
  Listener: TListener;
begin
  Listener := TListener.Create;
  Listener.Socket := Socket;
  { Two numbers, as the script and other programs expect it }
  Listener.Id := IntToStr(Random(1000000000)) + '.' + IntToStr(Random(1000000000));
  Socket.Data := Listener;
  Socket.Send(MessageText('pusher:connection_established', '', ToJson(Pairs(['socket_id',
    Listener.Id, 'activity_timeout', 30]))));
end;

procedure TListeners.Closed(Socket: TServerSocket);
var
  Listener: TListener;
begin
  Listener := TListener(Socket.Data);
  if Listener = nil then Exit;
  while Listener.Channels.Count > 0 do
    Unsubscribe(Listener, Listener.Channels[Listener.Channels.Count - 1]);
  Listener.Free;
  Socket.Data := nil;
end;

procedure TListeners.Received(Socket: TServerSocket; const Text: string);
var
  Listener: TListener;
  Message: TData;
  Event: string;
begin
  Listener := TListener(Socket.Data);
  try
    Message := ParseJson(Text);
    Event := Message['event'].AsString;
    if Event = 'pusher:ping' then
      Socket.Send(MessageText('pusher:pong', '', '{}'))
    else if Event = 'pusher:subscribe' then
      Subscribe(Listener, Message['data'])
    else if Event = 'pusher:unsubscribe' then
      Unsubscribe(Listener, Message['data']['channel'].AsString)
    else if StartsWith('client-', Event) then
      Whisper(Listener, Event, Message);
  except
    { Whatever came, the server goes on. }
    on E: Exception do
      SendError(Socket, 4200, 'The message could not be read.');
  end;
end;

(* {"presence":{"count":1,"ids":["5"],"hash":{"5":{"name":"Kim"}}}} *)
function WhoIsHere(Channel: TChannel): string;
var
  Hash, Ids: TData;
  I: Integer;
  Seat: TSeat;
begin
  Hash := TData.Map;
  Ids := TData.List;
  for I := 0 to Channel.Seats.Count - 1 do
  begin
    Seat := TSeat(Channel.Seats[I]);
    if Hash.Has(Seat.UserId) then Continue;
    Hash[Seat.UserId] := ParseJson(Seat.Info);
    Ids.Add(Seat.UserId);
  end;
  Result := ToJson(Pairs(['presence', Pairs(['count', Ids.Count, 'ids', Ids, 'hash', Hash])]));
end;

procedure TListeners.Subscribe(Listener: TListener; const Data: TData);
var
  Name, Signed: string;
  User: TData;
  Channel: TChannel;
  Seat: TSeat;
begin
  Name := Data['channel'].AsString;
  if not IsChannelName(Name) or (Listener.Channels.Count >= MaxChannels) then
  begin
    SendError(Listener.Socket, 4009, 'This channel cannot be used.');
    Exit;
  end;
  if IsGuarded(Name) then
  begin
    { /broadcasting/auth has signed that this socket may listen. }
    Signed := Listener.Id + ':' + Name;
    if Data.Has('channel_data') then
      Signed := Signed + ':' + Data['channel_data'].AsString;
    if not SameSecret(KeyOf('BROADCAST_APP_KEY') + ':' + Signature(Signed),
      Data['auth'].AsString) then
    begin
      SendError(Listener.Socket, 4009, 'Nobody has allowed this channel.');
      Exit;
    end;
  end;
  if Listener.Channels.IndexOf(Name) >= 0 then Exit;
  Channel := FindChannel(Name);
  if Channel = nil then
  begin
    Channel := TChannel.Create;
    Channel.Name := Name;
    Channels.AddObject(Name, Channel);
  end;
  Seat := TSeat.Create;
  Seat.Listener := Listener;
  if IsPresence(Name) then
  begin
    User := ParseJson(Data['channel_data'].AsString);
    Seat.UserId := User['user_id'].AsString;
    Seat.Info := ToJson(User['user_info']);
    if Channel.CountUser(Seat.UserId) = 0 then
      Channel.Send(MessageText('pusher_internal:member_added', Name,
        ToJson(Pairs(['user_id', Seat.UserId, 'user_info', User['user_info']]))), nil);
  end;
  Channel.Seats.Add(Seat);
  Listener.Channels.Add(Name);
  if IsPresence(Name) then
    Listener.Socket.Send(MessageText('pusher_internal:subscription_succeeded', Name,
      WhoIsHere(Channel)))
  else
    Listener.Socket.Send(MessageText('pusher_internal:subscription_succeeded', Name, '{}'));
end;

procedure TListeners.Unsubscribe(Listener: TListener; const Name: string);
var
  Channel: TChannel;
  Seat: TSeat;
  Index: Integer;
begin
  Index := Listener.Channels.IndexOf(Name);
  if Index < 0 then Exit;
  Listener.Channels.Delete(Index);
  Channel := FindChannel(Name);
  Index := Channel.Find(Listener);
  Seat := TSeat(Channel.Seats[Index]);
  Channel.Seats.Delete(Index);
  try
    if IsPresence(Name) and (Channel.CountUser(Seat.UserId) = 0) then
      Channel.Send(MessageText('pusher_internal:member_removed', Name,
        ToJson(Pairs(['user_id', Seat.UserId]))), nil);
  finally
    Seat.Free;
  end;
  if Channel.Seats.Count = 0 then
  begin
    Channels.Delete(Channels.IndexOf(Name));
    Channel.Free;
  end;
end;

{ An event of a browser for the others in a private channel, such as "is typing" }
procedure TListeners.Whisper(Listener: TListener; const Event: string; const Message: TData);
var
  Name: string;
  Channel: TChannel;
  Seat: TSeat;
  Copy: TData;
begin
  Name := Message['channel'].AsString;
  if not IsGuarded(Name) or (Listener.Channels.IndexOf(Name) < 0) then
  begin
    SendError(Listener.Socket, 4009, 'Only for a private channel that this browser listens to.');
    Exit;
  end;
  if Listener.Second <> UnixNow then
  begin
    Listener.Second := UnixNow;
    Listener.Whispers := 0;
  end;
  Inc(Listener.Whispers);
  if Listener.Whispers > MaxWhispers then
  begin
    SendError(Listener.Socket, 4301, 'Too many events.');
    Exit;
  end;
  Channel := FindChannel(Name);
  Copy := TData.Map;
  Copy['event'] := Event;
  Copy['channel'] := Name;
  Copy['data'] := Message['data'];
  if IsPresence(Name) then
  begin
    Seat := TSeat(Channel.Seats[Channel.Find(Listener)]);
    Copy['user_id'] := Seat.UserId;
  end;
  Channel.Send(ToJson(Copy), Listener);
end;

procedure TStrangers.Opened(Socket: TServerSocket);
begin
  SendError(Socket, 4001, 'The key is wrong.');
  Socket.Close(4001);
end;

procedure TStrangers.Received(Socket: TServerSocket; const Text: string);
begin
end;

{ Sending }

{ The service checks that this program has sent it, and when. }
procedure SendOverHttp(const Server, Body: string);
var
  Path, Query: string;
begin
  Path := '/apps/' + AppId + '/events';
  Query := 'auth_key=' + UrlEncode(KeyOf('BROADCAST_APP_KEY')) + '&auth_timestamp=' +
    IntToStr(UnixNow) + '&auth_version=1.0&body_md5=' + MD5Print(MD5String(Body));
  Query := Query + '&auth_signature=' + Signature('POST'#10 + Path + #10 + Query);
  Http.Timeout(5).WithBody(Body, 'application/json').Send('POST',
    ExcludeTrailingPathDelimiter(Trim(Server)) + Path + '?' + Query).Throw;
end;

procedure SendOut(const Channels: TData; const Event, Data, ExceptSocket: string);
var
  Connection, Server, Body: string;
  Message: TData;
begin
  Connection := Env('BROADCAST_CONNECTION', 'null');
  if Connection = 'null' then Exit;
  if Connection = 'log' then
  begin
    Logger.Info('Broadcast ' + Event + ' on ' + ToJson(Channels) + ': ' + Data);
    Exit;
  end;
  if (Connection = 'server') and (Application.Server <> nil) and (Env('BROADCAST_SERVERS') = '') then
  begin
    Application.Server.Post(Distribute, ToJson(Pairs(['channels', Channels, 'event', Event, 'data',
      Data, 'except', ExceptSocket])));
    Exit;
  end;
  Message := Pairs(['name', Event, 'channels', Channels, 'data', Data]);
  if ExceptSocket <> '' then
    Message['socket_id'] := ExceptSocket;
  Body := ToJson(Message);
  if Connection = 'pusher' then
    SendOverHttp(KeyOf('BROADCAST_URL'), Body)
  else if Connection = 'server' then
    for Server in SplitText(Env('BROADCAST_SERVERS', Env('APP_URL', 'http://127.0.0.1:8000')),
      ',') do
      SendOverHttp(Server, Body)
  else
    raise EParavel.CreateFmt('There is no broadcast connection "%s". It can be server, pusher, ' +
      'log or null.', [Connection]);
end;

procedure TSendBroadcast.Handle;
begin
  SendOut(ParseJson(Channels), Event, Data, ExceptSocket);
end;

{ Writes it down and returns True after Fake }
function Remember(const Channels: TData; const Event: string; const Data: TData;
  const ExceptSocket: string): Boolean;
begin
  Result := Faking;
  if not Result then Exit;
  EnterCriticalSection(Lock);
  try
    SetLength(FakeSent, Length(FakeSent) + 1);
    FakeSent[High(FakeSent)] := ToJson(Pairs(['channels', Channels, 'event', Event, 'data', Data,
      'except', ExceptSocket]));
  finally
    LeaveCriticalSection(Lock);
  end;
end;

function ListOf(const Texts: array of string): TData;
var
  Text: string;
begin
  Result := TData.List;
  for Text in Texts do
    Result.Add(Text);
end;

class procedure Broadcast.Send(const Channels: array of string; const Event: string;
  const Data: TData; const ExceptSocket: string);
begin
  if not Remember(ListOf(Channels), Event, Data, ExceptSocket) then
    SendOut(ListOf(Channels), Event, ToJson(Data), ExceptSocket);
end;

class function Broadcast.CurrentSocket: string;
begin
  Result := '';
  if CurrentRequest <> nil then
    Result := CurrentRequest.Header('X-Socket-ID');
end;

procedure SendEvent(Event: TEvent);
var
  Job: TSendBroadcast;
  Data: TData;
  Names: TData;
begin
  Names := ListOf(Event.BroadcastOn);
  if Names.Count = 0 then Exit;
  Data := Event.BroadcastWith;
  if Remember(Names, Event.BroadcastAs, Data, Event.ExceptSocket) then Exit;
  { Not a job for nothing }
  if Env('BROADCAST_CONNECTION', 'null') = 'null' then Exit;
  if Event.BroadcastNow then
  begin
    SendOut(Names, Event.BroadcastAs, ToJson(Data), Event.ExceptSocket);
    Exit;
  end;
  Job := TSendBroadcast.Create;
  Job.Channels := ToJson(Names);
  Job.Event := Event.BroadcastAs;
  Job.Data := ToJson(Data);
  Job.ExceptSocket := Event.ExceptSocket;
  Queue.Push(Job);
end;

procedure LeaveOutSender(Event: TEvent);
begin
  Event.ExceptSocket := Broadcast.CurrentSocket;
end;

class procedure Broadcast.Fake;
begin
  Faking := True;
  FakeSent := nil;
end;

class function Broadcast.Sent: TData;
var
  I: Integer;
begin
  Result := TData.List;
  for I := 0 to High(FakeSent) do
    Result.Add(ParseJson(FakeSent[I]));
end;

class procedure Broadcast.StopFaking;
begin
  Faking := False;
  FakeSent := nil;
end;

{ Who may listen }

class procedure Broadcast.Channel(const Pattern: string; Check: TChannelCheck);
begin
  SetLength(Checks, Length(Checks) + 1);
  Checks[High(Checks)].Pattern := Pattern;
  Checks[High(Checks)].Check := Check;
end;

(* orders.{id} fits to orders.5. What is in braces is a part without a dot. *)
function FitsPattern(const Pattern, Name: string; out Params: TData): Boolean;
var
  Parts, Names: TStringArray;
  I: Integer;
begin
  Params := TData.Map;
  Parts := SplitText(Pattern, '.');
  Names := SplitText(Name, '.');
  Result := Length(Parts) = Length(Names);
  if not Result then Exit;
  for I := 0 to High(Parts) do
    if StartsWith('{', Parts[I]) and EndsWith('}', Parts[I]) then
      Params[Copy(Parts[I], 2, Length(Parts[I]) - 2)] := Names[I]
    else if Parts[I] <> Names[I] then
      Exit(False);
end;

function IsSocketId(const Text: string): Boolean;
var
  I, Dots: Integer;
begin
  Dots := 0;
  Result := (Length(Text) > 2) and (Length(Text) < 40);
  for I := 1 to Length(Text) do
    if Text[I] = '.' then
      Inc(Dots)
    else
      Result := Result and (Text[I] in ['0'..'9']);
  Result := Result and (Dots = 1);
end;

{ POST /broadcasting/auth: the script asks before it listens to a private channel. }
function AllowChannel(Request: TRequest): TResponse;
var
  Name, Plain, Socket, Signed: string;
  Params, Said, Answer: TData;
  I: Integer;
begin
  Name := Request.Input('channel_name').AsString;
  Socket := Request.Input('socket_id').AsString;
  { The signature is over both of them, so nothing else may be hidden in there. }
  if not IsSocketId(Socket) or not IsChannelName(Name) or not IsGuarded(Name) or
    (Request.User = nil) then
    raise EHttp.Create(403);
  Plain := Copy(Name, Pos('-', Name) + 1, MaxInt);
  Said := TData.Null;
  for I := 0 to High(Checks) do
    if FitsPattern(Checks[I].Pattern, Plain, Params) then
    begin
      Said := Checks[I].Check(Request.User, Params);
      Break;
    end;
  if Said.IsNull or (Said.Kind = dkBoolean) and not Said.AsBoolean then
    raise EHttp.Create(403);
  Answer := TData.Map;
  Signed := Socket + ':' + Name;
  if IsPresence(Name) then
  begin
    if Said.Kind = dkBoolean then
      Said := TData.Map;
    Answer['channel_data'] := ToJson(Pairs(['user_id', Request.User.Key.AsString, 'user_info',
      Said]));
    Signed := Signed + ':' + Answer['channel_data'].AsString;
  end;
  Answer['auth'] := KeyOf('BROADCAST_APP_KEY') + ':' + Signature(Signed);
  Result := Json(Answer);
end;

{ GET /app/<key>: the websocket }
function OpenSocket(Request: TRequest): TResponse;
begin
  if Env('BROADCAST_CONNECTION', 'null') <> 'server' then
    raise EHttp.Create(404);
  if SameSecret(Request.Param('key'), KeyOf('BROADCAST_APP_KEY')) then
    Result := UpgradeSocket(Request, Listeners)
  else
    Result := UpgradeSocket(Request, Strangers);
end;

{ POST /apps/<id>/events: an event of another program }
function TakeEvent(Request: TRequest): TResponse;
var
  Query, Name: string;
  Names: TStringList;
  I: Integer;
  List: TData;
begin
  if (Env('BROADCAST_CONNECTION', 'null') <> 'server') or (Request.Param('id') <> AppId) then
    raise EHttp.Create(404);
  { All of the address but the signature, in the order of the names }
  Names := TStringList.Create;
  try
    for I := 0 to Request.Query.Count - 1 do
      if Request.Query.KeyAt(I) <> 'auth_signature' then
        Names.Add(Request.Query.KeyAt(I));
    Names.Sort;
    Query := '';
    for Name in Names do
      Query := Query + '&' + Name + '=' + Request.Query[Name].AsString;
  finally
    Names.Free;
  end;
  if not SameSecret(Signature('POST'#10 + Request.Path + #10 + Copy(Query, 2, MaxInt)),
    Request.Query['auth_signature'].AsString) or
    (Request.Query['body_md5'].AsString <> MD5Print(MD5String(Request.Body))) or
    (Abs(UnixNow - StrToInt64Def(Request.Query['auth_timestamp'].AsString, 0)) > 600) then
    raise EHttp.Create(401);
  List := Request.Input('channels');
  if List.Kind <> dkList then
  begin
    List := TData.List;
    List.Add(Request.Input('channel'));
  end;
  if Application.Server <> nil then
    Application.Server.Post(Distribute, ToJson(Pairs(['channels', List, 'event',
      Request.Input('name'), 'data', Request.Input('data').AsString, 'except',
      Request.Input('socket_id').AsString])));
  Result := Json(TData.Map);
end;

class procedure Broadcast.Routes(const Middleware: array of string);
begin
  Route.Post('/broadcasting/auth', AllowChannel).Middleware(Middleware).Name('broadcasting.auth');
  Route.Get('/app/{key}', OpenSocket).Middleware(['api']).Name('broadcasting.socket');
  Route.Post('/apps/{id}/events', TakeEvent).Middleware(['api']).Name('broadcasting.events');
end;

class procedure Broadcast.Routes;
begin
  Routes([]);
end;

{ broadcast_key() in a view. The key is no secret. }
function FnBroadcastKey(const Args: array of TData): TData;
begin
  Result := Env('BROADCAST_APP_KEY');
end;

procedure MakeKeys(const Args: TStringArray);
begin
  NeedEnvFile(['BROADCAST_CONNECTION', 'BROADCAST_APP_ID', 'BROADCAST_APP_KEY', 'BROADCAST_APP_SECRET']);
  if (Env('BROADCAST_APP_SECRET') <> '') and not HasOption(Args, 'force') then
    raise EParavel.Create('.env has the keys already. Add --force to replace them.');
  WriteEnv('BROADCAST_CONNECTION', 'server');
  WriteEnv('BROADCAST_APP_ID', AppId);
  WriteEnv('BROADCAST_APP_KEY', RandomToken(10));
  WriteEnv('BROADCAST_APP_SECRET', RandomToken(20));
  Say('.env has the keys for broadcasting now.');
end;

initialization
  InitCriticalSection(Lock);
  Randomize;
  Channels := TStringList.Create;
  Channels.Sorted := True;
  Channels.CaseSensitive := True;
  Listeners := TListeners.Create;
  Strangers := TStrangers.Create;
  OnBroadcast := SendEvent;
  OnToOthers := LeaveOutSender;
  RegisterJob(TSendBroadcast);
  RegisterViewFunction('broadcast_key', FnBroadcastKey);
  RegisterCommand('broadcast:key', 'Write the keys for broadcasting into .env: --force', MakeKeys);
end.
