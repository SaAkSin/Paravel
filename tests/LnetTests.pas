{ Tests of the parts of vendor/lnet that wait for many sockets: epoll, kqueue and select }
unit LnetTests;

{$mode delphi}{$H+}

interface

procedure TestLnet;

implementation

{$ifndef UNIX}
procedure TestLnet;
begin
end;
{$else}

uses
  SysUtils, BaseUnix, Sockets, Testing, lEvents, lNet;

type
  { Counts what it hears, by the number in UserData }
  TListener = class
  public
    Reads: array of Integer;
    Accepted, Errors, Gone: Integer;
    CloseWhenRead: Boolean;
    constructor Create(Count: Integer);
    procedure Read(Handle: TLHandle);
    procedure Accept(Socket: TLSocket);
    procedure Disconnected(Socket: TLSocket);
    procedure Receive(Socket: TLSocket);
    procedure Error(const Text: string; Socket: TLSocket);
  end;

  {$ifdef LINUX}
  TBestEventer = class(TLEpollEventer)
  {$else}
  TBestEventer = class(TLKQueueEventer)
  {$endif}
  public
    function LengthAfter(Times: Integer): Integer;
  end;

  TPair = array[0..1] of cint;

constructor TListener.Create(Count: Integer);
begin
  SetLength(Reads, Count);
end;

procedure TListener.Read(Handle: TLHandle);
var
  Waste: array[0..15] of Byte;
begin
  Inc(Reads[PtrInt(Handle.UserData)]);
  fpRecv(Handle.Handle, @Waste, SizeOf(Waste), 0);
end;

procedure TListener.Accept(Socket: TLSocket);
begin
  Inc(Accepted);
end;

procedure TListener.Disconnected(Socket: TLSocket);
begin
  Inc(Gone);
end;

procedure TListener.Receive(Socket: TLSocket);
var
  Text: string;
begin
  if CloseWhenRead then
    Socket.Disconnect(True)
  else
    Socket.GetMessage(Text);
end;

procedure TListener.Error(const Text: string; Socket: TLSocket);
begin
  Inc(Errors);
end;

function TBestEventer.LengthAfter(Times: Integer): Integer;
begin
  while Times > 0 do
  begin
    Inflate;
    Dec(Times);
  end;
  Result := Length(FEvents);
end;

function NewPair: TPair;
begin
  if fpSocketPair(AF_UNIX, SOCK_STREAM, 0, @Result) <> 0 then
    raise Exception.Create('no pair of sockets');
end;

procedure ClosePair(const Pair: TPair);
begin
  fpClose(Pair[0]);
  fpClose(Pair[1]);
end;

procedure SendByte(Socket: cint);
var
  Sound: Byte;
begin
  Sound := 1;
  fpSend(Socket, @Sound, 1, 0);
end;

function NewHandle(Socket: cint; Listener: TListener; Number: Integer = 0): TLHandle;
begin
  Result := TLHandle.Create;
  Result.Handle := Socket;
  Result.UserData := Pointer(PtrInt(Number));
  Result.OnRead := Listener.Read;
end;

{ Until nothing comes for a moment }
procedure Turn(Eventer: TLEventer; Times: Integer = 1000);
begin
  Eventer.Timeout := 50;
  while Eventer.CallAction and (Times > 0) do
    Dec(Times);
end;

procedure TestTimeout(Kind: TLEventerClass);
var
  Eventer: TLEventer;
  Listener: TListener;
  Pair: TPair;
  Start, Took: QWord;
begin
  Eventer := Kind.Create;
  Listener := TListener.Create(1);
  Pair := NewPair;
  try
    Eventer.AddHandle(NewHandle(Pair[0], Listener));
    { It can be written to, which select tells again and again. }
    Eventer.Timeout := 0;
    Eventer.CallAction;
    Eventer.Timeout := 1250;
    CheckEquals(1250, Eventer.Timeout, Kind.ClassName + ': the timeout');
    Eventer.Timeout := -1;
    CheckEquals(-1, Eventer.Timeout, Kind.ClassName + ': no timeout');
    if Kind = TLSelectEventer then Exit;
    Eventer.Timeout := 200;
    Start := GetTickCount64;
    Eventer.CallAction;
    Took := GetTickCount64 - Start;
    Check((Took >= 190) and (Took < 2000), Format('%s: waited %d ms instead of 200',
      [Kind.ClassName, Took]));
  finally
    Eventer.Free;
    Listener.Free;
    ClosePair(Pair);
  end;
end;

{ More than the lists have room for at first, all between two waits }
procedure TestMany;
const
  Many = 230;
var
  Eventer: TLEventer;
  Listener: TListener;
  Pairs: array[0..Many - 1] of TPair;
  Handles: array[0..Many - 1] of TLHandle;
  I, Heard: Integer;
  Added: Boolean;
begin
  Eventer := BestEventerClass.Create;
  Listener := TListener.Create(Many);
  try
    Added := True;
    for I := 0 to Many - 1 do
    begin
      Pairs[I] := NewPair;
      Handles[I] := NewHandle(Pairs[I][0], Listener, I);
      Added := Eventer.AddHandle(Handles[I]) and Added;
    end;
    Check(Added, 'AddHandle says that it has worked');
    Check(not Eventer.AddHandle(Handles[0]), 'and that it is there already');
    for I := 0 to Many - 1 do
    begin
      Handles[I].IgnoreRead := True;
      Handles[I].IgnoreRead := False;
      SendByte(Pairs[I][1]);
    end;
    Turn(Eventer);
    Heard := 0;
    for I := 0 to Many - 1 do
      if Listener.Reads[I] = 1 then
        Inc(Heard);
    CheckEquals(Many, Heard, 'each has been read once');
  finally
    Eventer.Free;
    Listener.Free;
    for I := 0 to Many - 1 do
      ClosePair(Pairs[I]);
  end;
end;

procedure TestGrowth;
var
  Eventer: TBestEventer;
begin
  Eventer := TBestEventer.Create;
  try
    CheckEquals(800, Eventer.LengthAfter(3), 'the lists grow to twice their size');
  finally
    Eventer.Free;
  end;
end;

procedure TestReading;
var
  Eventer: TLEventer;
  Listener: TListener;
  Handle, Second: TLHandle;
  Pair, Other: TPair;
begin
  Eventer := BestEventerClass.Create;
  Listener := TListener.Create(2);
  Pair := NewPair;
  try
    Handle := NewHandle(Pair[0], Listener);
    Handle.IgnoreRead := True;
    Eventer.AddHandle(Handle);
    SendByte(Pair[1]);
    Turn(Eventer);
    CheckEquals(0, Listener.Reads[0], 'nobody wants to read');
    Handle.IgnoreRead := False;
    Turn(Eventer);
    CheckEquals(1, Listener.Reads[0], 'now somebody does');
    Handle.IgnoreRead := True;
    SendByte(Pair[1]);
    Turn(Eventer);
    CheckEquals(1, Listener.Reads[0], 'and not anymore');
    Handle.IgnoreRead := False;
    Turn(Eventer);
    CheckEquals(2, Listener.Reads[0], 'and again');

    { Its socket stays open. Another one is still there. }
    Other := NewPair;
    Second := NewHandle(Other[0], Listener, 1);
    Eventer.AddHandle(Second);
    Eventer.UnplugHandle(Handle);
    SendByte(Pair[1]);
    Turn(Eventer);
    CheckEquals(2, Listener.Reads[0], 'without the handle');
    Handle.Free;
    Second.Free;
    ClosePair(Other);

    { The number of a closed socket belongs to the next one. }
    Handle := NewHandle(Pair[0], Listener);
    Eventer.AddHandle(Handle);
    Turn(Eventer);
    fpClose(Pair[0]);
    Other := NewPair;
    Check(Other[0] = Pair[0], 'the number again');
    Second := NewHandle(Other[0], Listener, 1);
    Eventer.AddHandle(Second);
    Handle.Free;
    SendByte(Other[1]);
    Turn(Eventer);
    CheckEquals(1, Listener.Reads[1], 'the new socket with an old number');
    Second.Free;
    fpClose(Other[1]);
    Pair[0] := Other[0];
  finally
    Eventer.Free;
    Listener.Free;
    ClosePair(Pair);
  end;
end;

function NewServer(Listener: TListener; out Port: Word): TLTcp;
var
  Address: TInetSockAddr;
  Size: TSockLen;
begin
  Result := TLTcp.Create(nil);
  Result.OnAccept := Listener.Accept;
  Result.OnReceive := Listener.Receive;
  Result.OnDisconnect := Listener.Disconnected;
  Result.OnError := Listener.Error;
  Result.ListenBacklog := 100;
  Check(Result.Listen(0, '127.0.0.1'), 'listens');
  Size := SizeOf(Address);
  fpGetSockName(Result.Iterator.Handle, @Address, @Size);
  Port := ntohs(Address.sin_port);
end;

function ConnectTo(Port: Word): cint;
var
  Address: TInetSockAddr;
begin
  Result := fpSocket(AF_INET, SOCK_STREAM, 0);
  FillChar(Address, SizeOf(Address), 0);
  Address.sin_family := AF_INET;
  Address.sin_port := htons(Port);
  Address.sin_addr := StrToNetAddr('127.0.0.1');
  if fpConnect(Result, @Address, SizeOf(Address)) <> 0 then
    raise Exception.Create('no connection');
end;

{ Many at once, and nothing comes after them }
procedure TestAccept;
const
  Many = 80;
var
  Server: TLTcp;
  Listener: TListener;
  Clients: array[0..Many - 1] of cint;
  I: Integer;
  Port: Word;
begin
  Listener := TListener.Create(0);
  Server := NewServer(Listener, Port);
  try
    Turn(Server.Eventer);
    for I := 0 to Many - 1 do
      Clients[I] := ConnectTo(Port);
    Turn(Server.Eventer);
    CheckEquals(Many, Listener.Accepted, 'all are accepted');
    for I := 0 to Many - 1 do
      fpClose(Clients[I]);
    Turn(Server.Eventer);
    CheckEquals(Many, Listener.Gone, 'all have gone');
    CheckEquals(1, Server.Count, 'only the server is left');
  finally
    Server.Free;
    Listener.Free;
  end;
end;

procedure TestClosing;
var
  Server: TLTcp;
  Listener: TListener;
  Client, Copy_, Number: cint;
  Port: Word;
begin
  Listener := TListener.Create(0);
  Server := NewServer(Listener, Port);
  try
    { A program that was started has the socket as well. }
    Client := ConnectTo(Port);
    Turn(Server.Eventer);
    Copy_ := fpDup(Server.Iterator.Handle);
    Listener.CloseWhenRead := True;
    SendByte(Client);
    Turn(Server.Eventer, 20);
    CheckEquals(1, Listener.Gone, 'the server has closed it');
    Server.Timeout := 0;
    Check(not Server.Eventer.CallAction, 'a closed socket is quiet');
    fpClose(Copy_);
    fpClose(Client);

    { Disconnect(False) waits for the other end, and closes then. }
    Listener.CloseWhenRead := False;
    Client := ConnectTo(Port);
    Turn(Server.Eventer);
    Number := Server.Iterator.Handle;
    if ssServerSocket in Server.Iterator.SocketState then
      Number := Server.Iterator.NextSock.Handle;
    Server.Socks[1].Disconnect(False);
    Turn(Server.Eventer);
    CheckEquals(1, Listener.Gone, 'the other end is still there');
    fpClose(Client);
    Turn(Server.Eventer, 20);
    CheckEquals(2, Listener.Gone, 'both have closed');
    Check(fpFcntl(Number, F_GetFd) < 0, 'the socket is closed');
  finally
    Server.Free;
    Listener.Free;
  end;
end;

procedure TestRefused;
var
  Server, Client: TLTcp;
  Listener: TListener;
  Port: Word;
begin
  Listener := TListener.Create(0);
  Server := NewServer(Listener, Port);
  Server.Free;
  Client := TLTcp.Create(nil);
  try
    Client.OnError := Listener.Error;
    Client.Connect('127.0.0.1', Port);
    Turn(Client.Eventer, 20);
    Check(Listener.Errors > 0, 'nobody listens there');
  finally
    Client.Free;
    Listener.Free;
  end;
end;

procedure TestTimeouts;
begin
  TestTimeout(BestEventerClass);
  TestTimeout(TLSelectEventer);
end;

procedure TestLnet;
begin
  Run('lnet: timeouts', TestTimeouts);
  Run('lnet: many', TestMany);
  Run('lnet: growth', TestGrowth);
  Run('lnet: reading', TestReading);
  Run('lnet: accept', TestAccept);
  Run('lnet: closing', TestClosing);
  Run('lnet: refused', TestRefused);
end;

{$endif}

end.
