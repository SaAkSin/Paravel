{ The web server. Its structure is the one of lhttp, which belongs to lNet: a
  loop waits for all sockets at once and reads the requests in steps. Unlike
  there, the program answers in worker threads, so that a slow query does not
  hold up the others. This unit only knows HTTP. Paravel.Application connects it to
  the routes. }
unit Paravel.Server;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, lNet, lEvents, Paravel.Support;

type
  EServer = class(EParavel);

  { Names are the same in small and capital letters. }
  THeaders = class
  private
    FItems: TStringList;
    function GetCount: Integer;
    function GetName(Index: Integer): string;
    function GetValue(const Name: string): string;
    function GetValueAt(Index: Integer): string;
    procedure SetValue(const Name, Value: string);
    function IndexOf(const Name: string): Integer;
  public
    constructor Create;
    destructor Destroy; override;
    { Keeps the values that are there, as for Set-Cookie }
    procedure Add(const Name, Value: string);
    function Has(const Name: string): Boolean;
    procedure Remove(const Name: string);
    procedure Assign(Source: THeaders);
    property Count: Integer read GetCount;
    property Names[Index: Integer]: string read GetName;
    property ValueAt[Index: Integer]: string read GetValueAt;
    property Values[const Name: string]: string read GetValue write SetValue; default;
  end;

  TServerRequest = class
  public
    Method: string;
    { As it came: the path and what follows the question mark }
    Target: string;
    Headers: THeaders;
    Body: string;
    RemoteAddress: string;
    constructor Create;
    destructor Destroy; override;
  end;

  TSocketHandler = class;

  TServerReply = class
  private
    FBegun: Boolean;
  public
    Status: Integer;
    Headers: THeaders;
    Body: string;
    { Sends a part of a file instead of Body }
    FileName: string;
    FileStart, FileSize: Int64;
    { With the status 101: the connection becomes a websocket, and this gets what comes. }
    Upgrade: TSocketHandler;
    { The answer has broken off. The browser gets to know it. }
    Broken: Boolean;
    constructor Create;
    destructor Destroy; override;
    { Sends the head now. Status and Headers stay as they are from here on, and the body is what
      Write gets. False when there are too many such answers already. Without a server, Write
      puts everything into Body. }
    function BeginStream: Boolean; virtual;
    { Returns at once, unless the browser is slow. False when it has gone, or the server stops }
    function Write(const Text: string): Boolean; virtual;
    function IsOpen: Boolean; virtual;
    property Begun: Boolean read FBegun;
  end;

  { One websocket. Everything of it belongs to the thread of the loop. }
  TServerSocket = class
  private
    FClient: TObject;
  public
    { For the handler, which has to free it in Closed }
    Data: TObject;
    procedure Send(const Text: string);
    procedure Close(Code: Integer; const Reason: string = '');
  end;

  { Its methods are called in the thread of the loop. All browsers wait while they run, so they
    must not ask a database or another server. }
  TSocketHandler = class
  public
    procedure Opened(Socket: TServerSocket); virtual;
    procedure Received(Socket: TServerSocket; const Text: string); virtual; abstract;
    procedure Closed(Socket: TServerSocket); virtual;
  end;

  { For Post }
  TLoopCall = procedure(const Text: string);

  { For OnLate }
  TLateEvent = procedure(const What: string; Seconds: Integer);

  { It is called in a worker thread, and must not raise. }
  TServerHandler = procedure(Request: TServerRequest; Reply: TServerReply);

  TWebServer = class;

  { A request in the hands of a worker. It lives longer than the socket when the
    browser goes away. }
  TServerJob = class
  public
    Request: TServerRequest;
    Reply: TServerReply;
    { Only for the thread of the loop. nil when the browser has gone }
    Client: TLSocket;
    { Who answers it }
    Worker: TThread;
    { For streams, under the lock of the server: what the loop has not taken yet }
    Pieces: string;
    Gone: Boolean;
    { Rings when Pieces was taken, and when the browser goes }
    Taken: PRTLEvent;
    constructor Create;
    destructor Destroy; override;
  end;

  TServerWorker = class(TThread)
  private
    FServer: TWebServer;
    { Under the lock of the server: what it does and since when. 0 when it waits for a request, and
      while it writes a stream, which may take as long as it wants }
    FBegun: QWord;
    FWhat: string;
    FLate: Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(AServer: TWebServer);
  end;

  TWebServer = class
  private
    FTcp: TLTcp;
    FHandler: TServerHandler;
    FOnThreadEnd: TProcedure;
    FHost: string;
    FPort: Word;
    FBodyLimit: Int64;
    FWorkerCount: Integer;
    { Those of FRetired have stopped, or will soon. }
    FWorkers, FRetired: TList;
    FLock: TRTLCriticalSection;
    FWaiting, FDone: TList;
    { Jobs with new Pieces }
    FStreamed: TList;
    FStreams, FStreamLimit: Integer;
    { Of Post }
    FCalls: array of record
      Call: TLoopCall;
      Text: string;
    end;
    FWork: PRTLEvent;
    { Workers write into one end, and the loop waits for the other one. }
    FBell: TLHandle;
    FBellIn, FBellOut: THandle;
    FBusy: Integer;
    FHasBell, FStop, FFailed: Boolean;
    FTimeLimit: Integer;
    FOnLate: TLateEvent;
    { Changes while the loop goes on }
    FBeat: LongWord;
    FGuard: TThread;
    FGuardStop: PRTLEvent;
    { When CloseIdle comes next }
    FNextCheck: QWord;
    FError: string;
    procedure SocketAccepted(Socket: TLSocket);
    procedure SocketReceived(Socket: TLSocket);
    procedure SocketCanSend(Socket: TLSocket);
    procedure SocketError(const Text: string; Socket: TLSocket);
    procedure BellRings(Handle: TLHandle);
    procedure Ring;
    procedure Queue(Job: TServerJob);
    function TakeJob: TServerJob;
    procedure FinishJob(Job: TServerJob);
    procedure CloseIdle;
    procedure CheckLate;
    function Unfinished: Integer;
    procedure Retire(Worker: TServerWorker);
    procedure FreeRetired;
  public
    constructor Create(AHandler: TServerHandler);
    destructor Destroy; override;
    { Raises EServer when the port is in use }
    procedure Listen(const AHost: string; APort: Word);
    { Returns after Stop }
    procedure Run;
    { For any thread, and for a signal }
    procedure Stop;
    { The same for a server that cannot be trusted any more. Failed is True after Run then, and
      the program should end with an error, so that what watches over it starts it again. When the
      server cannot even stop, the program is ended. }
    procedure Fail;
    { Calls it with this text in the thread of the loop, soon. For any thread }
    procedure Post(Call: TLoopCall; const Text: string);
    property Host: string read FHost;
    property Port: Word read FPort;
    { In bytes. 32 MB without a change }
    property BodyLimit: Int64 read FBodyLimit write FBodyLimit;
    property WorkerCount: Integer read FWorkerCount write FWorkerCount;
    { How many answers can be streams at the same time. Each has a thread for itself, so that the
      workers stay free for the others. 200 without a change }
    property StreamLimit: Integer read FStreamLimit write FStreamLimit;
    { In seconds. The server fails when an answer takes longer, because a thread that hangs cannot
      be ended alone, and nobody gets an answer when all of them do. The others get theirs first.
      Streams may take longer once they have begun. 0 is without a limit. }
    property TimeLimit: Integer read FTimeLimit write FTimeLimit;
    { In the thread of the loop, for each answer that took too long: such as GET /reports }
    property OnLate: TLateEvent read FOnLate write FOnLate;
    property Failed: Boolean read FFailed;
    { In each worker before it ends, for its connection to the database }
    property OnThreadEnd: TProcedure read FOnThreadEnd write FOnThreadEnd;
  end;

function StatusText(Status: Integer): string;

var
  { How much of a body has come: for each part of it, in the thread of the loop, so it must be
    quick. Total is 0 when the browser does not say it. Fault is 0, or the status with which the
    server has refused the rest, or -1 when the connection has broken. }
  OnReceive: procedure(const Target: string; Got, Total: Int64; Fault: Integer) = nil;
  { When the command serve has stopped the server, and the rest of the program is still there }
  OnServerEnd: TProcedure = nil;

implementation

uses
  Sockets, Math, Paravel.Platform;

const
  HeadLimit = 32 * 1024;
  { Milliseconds until a silent connection is closed }
  IdleTime = 60 * 1000;
  { For all lines of the head. Without a limit, a few clients that send a letter
    per minute could take all connections. }
  HeadTime = 20 * 1000;
  ChunkSize = 64 * 1024;
  { A stream waits when so much of it has not been sent. }
  PiecesLimit = 256 * 1024;
  { For one message of a websocket, and for what waits to be sent to it }
  SocketLimit = 64 * 1024;
  SocketOutputLimit = 4 * 1024 * 1024;
  { A silent websocket is asked whether it is still there, and closed without an answer. }
  PingTime = 30 * 1000;
  SilentTime = 75 * 1000;
  { For those that have begun, when the server stops }
  StopTime = 10 * 1000;
  { Seconds without a sign of the loop, in addition to TimeLimit }
  BeatTime = 10;
  { Between two looks for connections that are late }
  CheckTime = 250;

type
  {$ifdef WINDOWS}
  { For a Windows where TLAfdEventer does not work. lNet would take select there, which has
    room for 64 sockets. }
  TPollEventer = class(TLEventer)
  private
    FTimeout: Integer;
    FPolls: array of TPollItem;
    FHandles: array of TLHandle;
  protected
    function GetTimeout: Integer; override;
    procedure SetTimeout(const Value: Integer); override;
  public
    function CallAction: Boolean; override;
  end;
  {$endif}

  TClientState = (csHead, csBody, csChunkHead, csChunkData, csTrailer, csBusy, csSending,
    csSocket, csClosing);

  TClient = class(TLSocket)
  private
    FServer: TWebServer;
    FState: TClientState;
    { What came and is not used yet: FInput from FAt to FUsed }
    FInput: string;
    FAt, FUsed: Integer;
    FRequest: TServerRequest;
    FBodyUsed: Integer;
    FNeeded: Int64;
    { FNewer: the browser speaks HTTP/1.1 }
    FKeep, FNewer: Boolean;
    FJob: TServerJob;
    FOutput: string;
    FSent: Integer;
    FFile: TStream;
    FFileLeft: Int64;
    FSeen, FBegun: QWord;
    { The end of a stream whose job is over }
    FRest: string;
    FStreaming, FSkipBody, FBroken: Boolean;
    FSocket: TServerSocket;
    FHandler: TSocketHandler;
    { The parts of a message that have come }
    FMessage: string;
    FHeard, FAsked: QWord;
    { FEnding: closes after the output. FDrop: closes soon, without sending any more }
    FInMessage, FEnding, FDrop: Boolean;
    procedure Read;
    procedure Advance;
    function TakeLine(out Line: string): Boolean;
    procedure TakeBody(Count: Integer);
    procedure TellBody(Fault: Integer);
    procedure ReadHead;
    procedure ReadRequestLine(const Line: string);
    procedure HeadIsComplete;
    procedure RequestIsComplete;
    procedure Refuse(Status: Integer);
    procedure Answer(Reply: TServerReply; const Method: string);
    function HeadOf(Reply: TServerReply; const More: string): string;
    procedure TakePieces;
    procedure EndStream(Job: TServerJob);
    procedure SendMore;
    procedure OpenSocket;
    procedure ReadFrame;
    procedure SendFrame(Kind: Byte; const Text: string);
    procedure CloseSocket(Code: Integer; const Reason: string);
    procedure SetPaused(Value: Boolean);
  public
    destructor Destroy; override;
  end;

  ERefuse = class(Exception)
    Status: Integer;
    constructor Create(AStatus: Integer);
  end;

constructor ERefuse.Create(AStatus: Integer);
begin
  inherited Create('');
  Status := AStatus;
end;

function StatusText(Status: Integer): string;
begin
  case Status of
    101: Result := 'Switching Protocols';
    200: Result := 'OK';
    201: Result := 'Created';
    202: Result := 'Accepted';
    204: Result := 'No Content';
    206: Result := 'Partial Content';
    301: Result := 'Moved Permanently';
    302: Result := 'Found';
    303: Result := 'See Other';
    304: Result := 'Not Modified';
    307: Result := 'Temporary Redirect';
    308: Result := 'Permanent Redirect';
    400: Result := 'Bad Request';
    401: Result := 'Unauthorized';
    402: Result := 'Payment Required';
    403: Result := 'Forbidden';
    404: Result := 'Not Found';
    405: Result := 'Method Not Allowed';
    406: Result := 'Not Acceptable';
    408: Result := 'Request Timeout';
    409: Result := 'Conflict';
    410: Result := 'Gone';
    413: Result := 'Content Too Large';
    414: Result := 'URI Too Long';
    415: Result := 'Unsupported Media Type';
    416: Result := 'Range Not Satisfiable';
    418: Result := 'I''m a teapot';
    419: Result := 'Page Expired';
    422: Result := 'Unprocessable Content';
    426: Result := 'Upgrade Required';
    429: Result := 'Too Many Requests';
    431: Result := 'Request Header Fields Too Large';
    500: Result := 'Internal Server Error';
    501: Result := 'Not Implemented';
    502: Result := 'Bad Gateway';
    503: Result := 'Service Unavailable';
    504: Result := 'Gateway Timeout';
    505: Result := 'HTTP Version Not Supported';
  else
    Result := 'Status ' + IntToStr(Status);
  end;
end;

{ THeaders }

constructor THeaders.Create;
begin
  inherited Create;
  { Names and values in turn }
  FItems := TStringList.Create;
end;

destructor THeaders.Destroy;
begin
  FItems.Free;
  inherited Destroy;
end;

function THeaders.GetCount: Integer;
begin
  Result := FItems.Count div 2;
end;

function THeaders.GetName(Index: Integer): string;
begin
  Result := FItems[Index * 2];
end;

function THeaders.GetValueAt(Index: Integer): string;
begin
  Result := FItems[Index * 2 + 1];
end;

function THeaders.IndexOf(const Name: string): Integer;
begin
  for Result := 0 to Count - 1 do
    if SameText(GetName(Result), Name) then Exit;
  Result := -1;
end;

function THeaders.GetValue(const Name: string): string;
var
  Index: Integer;
begin
  Index := IndexOf(Name);
  if Index < 0 then
    Result := ''
  else
    Result := GetValueAt(Index);
end;

function THeaders.Has(const Name: string): Boolean;
begin
  Result := IndexOf(Name) >= 0;
end;

procedure THeaders.Add(const Name, Value: string);
var
  I: Integer;
begin
  { A line break would let input make headers of its own, or a second answer. }
  for I := 1 to Length(Value) do
    if Value[I] in [#0, #10, #13] then
      raise EServer.CreateFmt('The header %s has a line break.', [Name]);
  for I := 1 to Length(Name) do
    if not (Name[I] in ['A'..'Z', 'a'..'z', '0'..'9', '!', '#'..'''', '*', '+', '-', '.', '^',
      '_', '`', '|', '~']) then
      raise EServer.CreateFmt('"%s" is not the name of a header.', [Name]);
  FItems.Add(Name);
  FItems.Add(Value);
end;

procedure THeaders.SetValue(const Name, Value: string);
begin
  Remove(Name);
  Add(Name, Value);
end;

procedure THeaders.Remove(const Name: string);
var
  Index: Integer;
begin
  repeat
    Index := IndexOf(Name);
    if Index < 0 then Exit;
    FItems.Delete(Index * 2);
    FItems.Delete(Index * 2);
  until False;
end;

procedure THeaders.Assign(Source: THeaders);
begin
  FItems.Assign(Source.FItems);
end;

{ Requests and replies }

constructor TServerRequest.Create;
begin
  inherited Create;
  Headers := THeaders.Create;
end;

destructor TServerRequest.Destroy;
begin
  Headers.Free;
  inherited Destroy;
end;

constructor TServerReply.Create;
begin
  inherited Create;
  Status := 200;
  Headers := THeaders.Create;
end;

destructor TServerReply.Destroy;
begin
  Headers.Free;
  inherited Destroy;
end;

function TServerReply.BeginStream: Boolean;
begin
  FBegun := True;
  Result := True;
end;

function TServerReply.Write(const Text: string): Boolean;
begin
  Body := Body + Text;
  Result := True;
end;

function TServerReply.IsOpen: Boolean;
begin
  Result := True;
end;

type
  { The reply for a browser }
  TLiveReply = class(TServerReply)
  private
    FServer: TWebServer;
    FJob: TServerJob;
  public
    function BeginStream: Boolean; override;
    function Write(const Text: string): Boolean; override;
    function IsOpen: Boolean; override;
  end;

function TLiveReply.BeginStream: Boolean;
begin
  if FBegun then Exit(True);
  EnterCriticalSection(FServer.FLock);
  try
    if FServer.FStop or (FServer.FStreams >= FServer.FStreamLimit) then Exit(False);
    Inc(FServer.FStreams);
    { This thread is busy for long, so another one takes its place. It ends itself after this
      answer. }
    FServer.FWorkers.Add(TServerWorker.Create(FServer));
    FBegun := True;
    if FJob.Worker <> nil then
      TServerWorker(FJob.Worker).FBegun := 0;
    FServer.FStreamed.Add(FJob);
  finally
    LeaveCriticalSection(FServer.FLock);
  end;
  FServer.Ring;
  Result := True;
end;

function TLiveReply.IsOpen: Boolean;
begin
  Result := not FJob.Gone and not FServer.FStop;
end;

function TLiveReply.Write(const Text: string): Boolean;
var
  Full: Boolean;
begin
  if Text = '' then Exit(IsOpen);
  repeat
    if not IsOpen then Exit(False);
    EnterCriticalSection(FServer.FLock);
    try
      Full := Length(FJob.Pieces) >= PiecesLimit;
      if not Full then
      begin
        if FJob.Pieces = '' then
          FServer.FStreamed.Add(FJob);
        FJob.Pieces := FJob.Pieces + Text;
      end;
    finally
      LeaveCriticalSection(FServer.FLock);
    end;
    if Full then
      RTLEventWaitFor(FJob.Taken, 1000);
  until not Full;
  FServer.Ring;
  Result := True;
end;

constructor TServerJob.Create;
begin
  inherited Create;
  Taken := RTLEventCreate;
end;

{ TServerSocket }

procedure TServerSocket.Send(const Text: string);
begin
  TClient(FClient).SendFrame(1, Text);
end;

procedure TServerSocket.Close(Code: Integer; const Reason: string);
begin
  TClient(FClient).CloseSocket(Code, Reason);
end;

procedure TSocketHandler.Opened(Socket: TServerSocket);
begin
end;

procedure TSocketHandler.Closed(Socket: TServerSocket);
begin
end;

destructor TServerJob.Destroy;
begin
  RTLEventDestroy(Taken);
  Request.Free;
  Reply.Free;
  inherited Destroy;
end;

{$ifdef WINDOWS}

{ TPollEventer }

function TPollEventer.GetTimeout: Integer;
begin
  Result := FTimeout;
end;

procedure TPollEventer.SetTimeout(const Value: Integer);
begin
  FTimeout := Value;
end;

function TPollEventer.CallAction: Boolean;
var
  Handle: TLHandle;
  Count, I: Integer;
  Wanted, Got: SmallInt;
begin
  Result := False;
  if FInLoop then Exit;
  Count := 0;
  Handle := FRoot;
  while Handle <> nil do
  begin
    Wanted := 0;
    if not Handle.IgnoreRead then
      Wanted := POLL_READ;
    if not Handle.IgnoreWrite then
      Wanted := Wanted or POLL_WRITE;
    { Without anything wanted, poll would still tell again and again that the other
      end has gone. }
    if (Wanted <> 0) and not Handle.Dispose then
    begin
      if Count > High(FPolls) then
      begin
        SetLength(FPolls, Count * 2 + 64);
        SetLength(FHandles, Length(FPolls));
      end;
      FPolls[Count].fd := Handle.Handle;
      FPolls[Count].events := Wanted;
      FPolls[Count].revents := 0;
      FHandles[Count] := Handle;
      Inc(Count);
    end;
    Handle := Handle.Next;
  end;
  if Count = 0 then Exit;
  Result := PollSockets(@FPolls[0], Count, FTimeout) > 0;
  if not Result then Exit;
  { Handles that go away in here are freed at the end. }
  FInLoop := True;
  try
    for I := 0 to Count - 1 do
    begin
      Got := FPolls[I].revents;
      if Got = 0 then Continue;
      Handle := FHandles[I];
      if (Got and POLL_WRITE <> 0) and not Handle.Dispose and not Handle.IgnoreWrite and
        Assigned(Handle.OnWrite) then
        Handle.OnWrite(Handle);
      { Reading finds out what is wrong as well. }
      if (Got and (POLL_READ or POLL_BROKEN) <> 0) and not Handle.Dispose and
        not Handle.IgnoreRead and Assigned(Handle.OnRead) then
        Handle.OnRead(Handle);
      if Handle.Dispose then
        AddForFree(Handle);
    end;
  finally
    FInLoop := False;
    FreeHandles;
  end;
end;

{$endif}

{ What waits for the sockets: epoll, kqueue, or the socket driver of Windows }
function ServerEventer: TLEventerClass;
begin
  {$if defined(LINUX)}
  Result := TLEpollEventer;
  {$elseif defined(BSD)}
  Result := TLKQueueEventer;
  {$else}
  if TLAfdEventer.Works then
    Result := TLAfdEventer
  else
    Result := TPollEventer;
  {$endif}
end;

{ TClient }

destructor TClient.Destroy;
begin
  if FJob <> nil then
  begin
    FJob.Client := nil;
    FJob.Gone := True;
    RTLEventSetEvent(FJob.Taken);
  end;
  if FSocket <> nil then
    FHandler.Closed(FSocket);
  FSocket.Free;
  if FState in [csBody..csTrailer] then
    TellBody(-1);
  FRequest.Free;
  FFile.Free;
  inherited Destroy;
end;

{ Stops reading while there is more than enough }
procedure TClient.SetPaused(Value: Boolean);
begin
  if IgnoreRead <> Value then
    IgnoreRead := Value;
end;

procedure TClient.Read;
var
  Count: Integer;
begin
  repeat
    if FAt > 0 then
    begin
      if FUsed > FAt then
        Move(FInput[FAt + 1], FInput[1], FUsed - FAt);
      Dec(FUsed, FAt);
      FAt := 0;
    end;
    if Length(FInput) < FUsed + ChunkSize then
      SetLength(FInput, FUsed + ChunkSize);
    Count := Get(FInput[FUsed + 1], ChunkSize);
    if Count <= 0 then Exit;
    FSeen := GetTickCount64;
    FHeard := FSeen;
    if FState = csClosing then Continue;
    if (FState = csHead) and (FUsed = 0) then
      FBegun := FSeen;
    Inc(FUsed, Count);
    Advance;
    if (FState in [csBusy, csSending]) and (FUsed - FAt > HeadLimit) then
    begin
      SetPaused(True);
      Exit;
    end;
  until Count < ChunkSize;
end;

{ Goes on with what has come so far }
procedure TClient.Advance;
var
  Line: string;
  Before: TClientState;
  Count, Code: Integer;
  At: Integer;
begin
  try
    while (FAt < FUsed) and not (FState in [csBusy, csSending, csClosing]) do
    begin
      Before := FState;
      At := FAt;
      case FState of
        csHead: ReadHead;
        csBody:
          begin
            TakeBody(Min(FNeeded, FUsed - FAt));
            if FNeeded = 0 then
              RequestIsComplete;
          end;
        csChunkHead:
          if TakeLine(Line) then
          begin
            { After a semicolon there may be more, which nobody uses. }
            if Pos(';', Line) > 0 then
              Line := Copy(Line, 1, Pos(';', Line) - 1);
            Line := Trim(Line);
            if (Line = '') or (Length(Line) > 8) or not (Line[1] in ['0'..'9', 'a'..'f', 'A'..'F']) then
              raise ERefuse.Create(400);
            Val('$' + Line, Count, Code);
            if (Code <> 0) or (Count < 0) then
              raise ERefuse.Create(400);
            FNeeded := Count;
            if Count = 0 then
              FState := csTrailer
            else
            begin
              if FBodyUsed + FNeeded > FServer.FBodyLimit then
                raise ERefuse.Create(413);
              FState := csChunkData;
            end;
          end
          else if FUsed - FAt > 1024 then
            raise ERefuse.Create(400);
        csChunkData:
          if FNeeded > 0 then
            TakeBody(Min(FNeeded, FUsed - FAt))
          else if FUsed - FAt >= 2 then
          begin
            if (FInput[FAt + 1] <> #13) or (FInput[FAt + 2] <> #10) then
              raise ERefuse.Create(400);
            Inc(FAt, 2);
            FState := csChunkHead;
          end;
        csSocket: ReadFrame;
        csTrailer:
          if TakeLine(Line) then
          begin
            if Line = '' then
              RequestIsComplete;
          end
          else if FUsed - FAt > HeadLimit then
            raise ERefuse.Create(431);
      end;
      if (FState = Before) and (FAt = At) then Exit;
    end;
  except
    on E: ERefuse do
    begin
      TellBody(E.Status);
      Refuse(E.Status);
    end;
  end;
end;

{ A line with CRLF at its end }
function TClient.TakeLine(out Line: string): Boolean;
var
  Stop: Integer;
begin
  Line := '';
  if FAt >= FUsed then
    Exit(False);
  Stop := IndexByte(FInput[FAt + 1], FUsed - FAt, 10);
  Result := Stop >= 0;
  if not Result then Exit;
  if (Stop = 0) or (FInput[FAt + Stop] <> #13) then
    raise ERefuse.Create(400);
  Line := Copy(FInput, FAt + 1, Stop - 1);
  Inc(FAt, Stop + 1);
end;

procedure TClient.TakeBody(Count: Integer);
begin
  if Count = 0 then Exit;
  if Length(FRequest.Body) < FBodyUsed + Count then
    SetLength(FRequest.Body, Max(FBodyUsed + Count, Min(Length(FRequest.Body) * 2,
      FServer.FBodyLimit)));
  Move(FInput[FAt + 1], FRequest.Body[FBodyUsed + 1], Count);
  Inc(FBodyUsed, Count);
  Inc(FAt, Count);
  Dec(FNeeded, Count);
  TellBody(0);
end;

procedure TClient.TellBody(Fault: Integer);
var
  Total: Int64;
begin
  if not Assigned(OnReceive) or (FRequest = nil) or
    (FRequest.Method <> 'POST') and (FRequest.Method <> 'PUT') then Exit;
  Total := 0;
  if FState = csBody then
    Total := FBodyUsed + FNeeded;
  OnReceive(FRequest.Target, FBodyUsed, Total, Fault);
end;

procedure TClient.ReadRequestLine(const Line: string);
var
  Parts: TStringArray;
  I: Integer;
begin
  Parts := SplitText(Line, ' ');
  if Length(Parts) <> 3 then
    raise ERefuse.Create(400);
  if Length(Parts[1]) > 8192 then
    raise ERefuse.Create(414);
  if (Parts[0] = '') or (Length(Parts[0]) > 32) then
    raise ERefuse.Create(400);
  for I := 1 to Length(Parts[0]) do
    if not (Parts[0][I] in ['A'..'Z', 'a'..'z', '-', '_']) then
      raise ERefuse.Create(400);
  if (Parts[2] <> 'HTTP/1.1') and (Parts[2] <> 'HTTP/1.0') then
    if Copy(Parts[2], 1, 5) = 'HTTP/' then
      raise ERefuse.Create(505)
    else
      raise ERefuse.Create(400);
  FRequest.Method := Parts[0];
  FRequest.Target := Parts[1];
  FNewer := Parts[2] = 'HTTP/1.1';
  FKeep := FNewer;
  { A proxy may send the whole address. }
  if SameText(Copy(Parts[1], 1, 7), 'http://') then
  begin
    Delete(FRequest.Target, 1, 7);
    I := Pos('/', FRequest.Target);
    if I = 0 then
      FRequest.Target := '/'
    else
      Delete(FRequest.Target, 1, I - 1);
  end;
  if (FRequest.Target = '') or (FRequest.Target[1] <> '/') and
    ((FRequest.Target <> '*') or (FRequest.Method <> 'OPTIONS')) then
    raise ERefuse.Create(400);
end;

procedure TClient.ReadHead;
var
  Line, Name, Value: string;
  Colon, Stop: Integer;
begin
  { The head is read at once, when it is complete. }
  Stop := Pos(#13#10#13#10, Copy(FInput, FAt + 1, Min(FUsed - FAt, HeadLimit)));
  if Stop = 0 then
  begin
    { Empty lines before a request are allowed. }
    if (FUsed - FAt >= 2) and (FInput[FAt + 1] = #13) and (FInput[FAt + 2] = #10) then
      Inc(FAt, 2)
    else if FUsed - FAt >= HeadLimit then
      raise ERefuse.Create(431);
    Exit;
  end;
  if Stop = 1 then
  begin
    Inc(FAt, 4);
    Exit;
  end;
  if Copy(FInput, FAt + 1, 2) = #13#10 then
    Inc(FAt, 2);
  FreeAndNil(FRequest);
  FRequest := TServerRequest.Create;
  FRequest.RemoteAddress := PeerAddress;
  FBodyUsed := 0;
  TakeLine(Line);
  ReadRequestLine(Line);
  while TakeLine(Line) and (Line <> '') do
  begin
    Colon := Pos(':', Line);
    if Colon < 2 then
      raise ERefuse.Create(400);
    Name := Copy(Line, 1, Colon - 1);
    Value := Trim(Copy(Line, Colon + 1, MaxInt));
    { Some headers are for the server alone. Two of them could mean something else
      to a proxy than to this server. }
    if FRequest.Headers.Has(Name) then
      if SameText(Name, 'Host') or SameText(Name, 'Content-Length') or
        SameText(Name, 'Transfer-Encoding') then
        raise ERefuse.Create(400);
    try
      if FRequest.Headers.Has(Name) and not SameText(Name, 'Cookie') then
        FRequest.Headers[Name] := FRequest.Headers[Name] + ', ' + Value
      else if FRequest.Headers.Has(Name) then
        FRequest.Headers[Name] := FRequest.Headers[Name] + '; ' + Value
      else
        FRequest.Headers.Add(Name, Value);
    except
      on E: EServer do raise ERefuse.Create(400);
    end;
    if FRequest.Headers.Count > 100 then
      raise ERefuse.Create(431);
  end;
  HeadIsComplete;
end;

procedure TClient.HeadIsComplete;
var
  Text: string;
  I: Integer;
const
  GoOn: string = 'HTTP/1.1 100 Continue'#13#10#13#10;
begin
  if FKeep and not FRequest.Headers.Has('Host') then
    raise ERefuse.Create(400);
  Text := LowerCase(FRequest.Headers['Connection']);
  if Pos('close', Text) > 0 then
    FKeep := False
  else if Pos('keep-alive', Text) > 0 then
    FKeep := True;
  if FRequest.Headers.Has('Transfer-Encoding') then
  begin
    if FRequest.Headers.Has('Content-Length') then
      raise ERefuse.Create(400);
    if not SameText(FRequest.Headers['Transfer-Encoding'], 'chunked') then
      raise ERefuse.Create(501);
    FState := csChunkHead;
  end
  else
  begin
    Text := FRequest.Headers['Content-Length'];
    if FRequest.Headers.Has('Content-Length') then
    begin
      if (Text = '') or (Length(Text) > 18) then
        raise ERefuse.Create(400);
      for I := 1 to Length(Text) do
        if not (Text[I] in ['0'..'9']) then
          raise ERefuse.Create(400);
    end;
    FNeeded := StrToInt64Def(Text, 0);
    if FNeeded > FServer.FBodyLimit then
      raise ERefuse.Create(413);
    if FNeeded = 0 then
    begin
      RequestIsComplete;
      Exit;
    end;
    FState := csBody;
  end;
  if SameText(FRequest.Headers['Expect'], '100-continue') and (FAt = FUsed) then
    Send(GoOn[1], Length(GoOn));
end;

procedure TClient.RequestIsComplete;
begin
  SetLength(FRequest.Body, FBodyUsed);
  FState := csBusy;
  FJob := TServerJob.Create;
  FJob.Client := Self;
  FJob.Request := FRequest;
  FJob.Reply := TLiveReply.Create;
  TLiveReply(FJob.Reply).FServer := FServer;
  TLiveReply(FJob.Reply).FJob := FJob;
  FRequest := nil;
  FServer.Queue(FJob);
end;

{ The rest of what the browser sends cannot be read after this. }
procedure TClient.Refuse(Status: Integer);
var
  Reply: TServerReply;
begin
  FKeep := False;
  Reply := TServerReply.Create;
  try
    Reply.Status := Status;
    Reply.Headers['Content-Type'] := 'text/plain; charset=utf-8';
    Reply.Body := IntToStr(Status) + ' ' + StatusText(Status);
    Answer(Reply, 'GET');
  finally
    Reply.Free;
  end;
end;

{ More has the lines that say how long the body is. }
function TClient.HeadOf(Reply: TServerReply; const More: string): string;
var
  I: Integer;
begin
  Result := 'HTTP/1.1 ' + IntToStr(Reply.Status) + ' ' + StatusText(Reply.Status) + #13#10 +
    'Date: ' + HttpDate(Now) + #13#10;
  for I := 0 to Reply.Headers.Count - 1 do
    Result := Result + Reply.Headers.Names[I] + ': ' + Reply.Headers.ValueAt[I] + #13#10;
  if FServer.FStop then
    FKeep := False;
  Result := Result + More;
  if FHandler <> nil then
    Result := Result + 'Connection: Upgrade'#13#10#13#10
  else if FKeep then
    Result := Result + 'Connection: keep-alive'#13#10#13#10
  else
    Result := Result + 'Connection: close'#13#10#13#10;
end;

procedure TClient.Answer(Reply: TServerReply; const Method: string);
var
  Head, More: string;
  Size: Int64;
  NoBody: Boolean;
begin
  FState := csSending;
  FSeen := GetTickCount64;
  Size := Length(Reply.Body);
  if Reply.FileName <> '' then
    try
      FFile := OpenToRead(Reply.FileName);
      FFile.Position := Reply.FileStart;
      Size := Reply.FileSize;
    except
      on E: Exception do
      begin
        FreeAndNil(FFile);
        Reply.FileName := '';
        Refuse(404);
        Exit;
      end;
    end;
  NoBody := (Reply.Status = 204) or (Reply.Status = 304) or (Reply.Status = 101);
  if Reply.Status = 101 then
    FHandler := Reply.Upgrade;
  More := '';
  if not NoBody then
    More := 'Content-Length: ' + IntToStr(Size) + #13#10;
  Head := HeadOf(Reply, More);
  if NoBody or (Method = 'HEAD') then
    FreeAndNil(FFile)
  else if FFile = nil then
    Head := Head + Reply.Body;
  FFileLeft := 0;
  if FFile <> nil then
    FFileLeft := Size;
  FOutput := Head;
  FSent := 0;
  SendMore;
end;

{ The worker has written something, and FJob is still at work. The first time, the head goes in
  front of it. }
procedure TClient.TakePieces;
var
  More: string;
begin
  if FState = csBusy then
  begin
    FState := csSending;
    FStreaming := True;
    FBroken := False;
    FRest := '';
    FSkipBody := FJob.Request.Method = 'HEAD';
    More := '';
    { An older browser reads until the connection ends. }
    if FNewer then
      More := 'Transfer-Encoding: chunked'#13#10
    else
      FKeep := False;
    FOutput := HeadOf(FJob.Reply, More);
    FSent := 0;
  end;
  SendMore;
end;

{ The job is over, and will be freed. }
procedure TClient.EndStream(Job: TServerJob);
begin
  FRest := Job.Pieces;
  { Without its last chunk, the browser knows that the answer is not complete. }
  FBroken := Job.Reply.Broken;
  if FBroken then
    FKeep := False;
  SendMore;
end;

{ The next part of a stream for FOutput. False when there is nothing to send now }
function NextPart(Client: TClient): Boolean;
var
  Text: string;
begin
  with Client do
  begin
    if FJob <> nil then
    begin
      EnterCriticalSection(FServer.FLock);
      try
        Text := FJob.Pieces;
        FJob.Pieces := '';
      finally
        LeaveCriticalSection(FServer.FLock);
      end;
      if Text = '' then Exit(False);
      RTLEventSetEvent(FJob.Taken);
    end
    else
    begin
      Text := FRest;
      FRest := '';
      if Text = '' then
      begin
        FStreaming := False;
        if FNewer and not FBroken and not FSkipBody then
          FOutput := '0'#13#10#13#10;
        Exit(True);
      end;
    end;
    if FSkipBody then
      Exit(FJob = nil);
    if FNewer then
      FOutput := LowerCase(IntToHex(Length(Text), 1)) + #13#10 + Text + #13#10
    else
      FOutput := Text;
    Result := True;
  end;
end;

{ Websockets, as in RFC 6455 }

procedure TClient.OpenSocket;
begin
  FState := csSocket;
  FHeard := GetTickCount64;
  FAsked := FHeard;
  FMessage := '';
  FInMessage := False;
  FEnding := False;
  FSocket := TServerSocket.Create;
  FSocket.FClient := Self;
  SetPaused(False);
  FHandler.Opened(FSocket);
  { It may have sent something already. }
  Advance;
end;

procedure TClient.SendFrame(Kind: Byte; const Text: string);
var
  Head: string;
  I: Integer;
begin
  if (FState <> csSocket) or FEnding or FDrop then Exit;
  Head := Chr($80 or Kind);
  if Length(Text) < 126 then
    Head := Head + Chr(Length(Text))
  else if Length(Text) < 65536 then
    Head := Head + #126 + Chr(Length(Text) shr 8) + Chr(Length(Text) and 255)
  else
  begin
    Head := Head + #127;
    for I := 7 downto 0 do
      Head := Head + Chr((Int64(Length(Text)) shr (I * 8)) and 255);
  end;
  { One that does not read must not take the memory of the server. It is closed later, because
    somebody may just go through a list of sockets. }
  if Length(FOutput) - FSent + Length(Text) > SocketOutputLimit then
  begin
    FDrop := True;
    FServer.FNextCheck := 0;
    Exit;
  end;
  if FSent > 0 then
    Delete(FOutput, 1, FSent);
  FSent := 0;
  FOutput := FOutput + Head + Text;
  SendMore;
end;

procedure TClient.CloseSocket(Code: Integer; const Reason: string);
begin
  if (FState <> csSocket) or FEnding then Exit;
  SendFrame(8, Chr(Code shr 8) + Chr(Code and 255) + Copy(Reason, 1, 120));
  FEnding := True;
  SendMore;
end;

{ One frame, when all of it has come }
procedure TClient.ReadFrame;
var
  First, Kind: Byte;
  Size: Int64;
  Head, I: Integer;
  Text: string;
begin
  if FEnding or FDrop then
  begin
    FAt := FUsed;
    Exit;
  end;
  if FUsed - FAt < 2 then Exit;
  First := Ord(FInput[FAt + 1]);
  Kind := First and 15;
  Size := Ord(FInput[FAt + 2]) and 127;
  { A browser has to mask what it sends, and nobody has agreed on extensions. Frames for the
    connection itself are short, and in one piece. }
  if (Ord(FInput[FAt + 2]) and 128 = 0) or (First and $70 <> 0) or
    (Kind >= 8) and ((Size > 125) or (First and 128 = 0)) then
  begin
    CloseSocket(1002, '');
    Exit;
  end;
  Head := 2;
  if Size = 126 then
    Head := 4
  else if Size = 127 then
    Head := 10;
  if FUsed - FAt < Head + 4 then Exit;
  if Head > 2 then
  begin
    Size := 0;
    for I := 3 to Head do
    begin
      if Size > SocketLimit then Break;
      Size := Size * 256 + Ord(FInput[FAt + I]);
    end;
  end;
  if Size + Length(FMessage) > SocketLimit then
  begin
    CloseSocket(1009, 'The message is too long.');
    Exit;
  end;
  if FUsed - FAt < Head + 4 + Size then Exit;
  Text := Copy(FInput, FAt + Head + 5, Size);
  for I := 1 to Size do
    Text[I] := Chr(Ord(Text[I]) xor Ord(FInput[FAt + Head + 1 + (I - 1) and 3]));
  Inc(FAt, Head + 4 + Size);
  case Kind of
    0, 1:
      begin
        { A new message must not begin in another one, and the rest of one needs a beginning. }
        if (Kind = 0) <> FInMessage then
        begin
          CloseSocket(1002, '');
          Exit;
        end;
        FMessage := FMessage + Text;
        FInMessage := First and 128 = 0;
        if FInMessage then Exit;
        Text := FMessage;
        FMessage := '';
        if IsUtf8(Text) then
          FHandler.Received(FSocket, Text)
        else
          CloseSocket(1007, '');
      end;
    2: CloseSocket(1003, 'Only text.');
    8:
      if Size >= 2 then
        CloseSocket(Ord(Text[1]) * 256 + Ord(Text[2]), '')
      else
        CloseSocket(1000, '');
    9: SendFrame(10, Text);
    10: ;
  else
    CloseSocket(1002, '');
  end;
end;

procedure TClient.SendMore;
var
  Count: Integer;
begin
  if not (FState in [csSending, csSocket]) then Exit;
  repeat
    while FSent < Length(FOutput) do
    begin
      Count := Send(FOutput[FSent + 1], Length(FOutput) - FSent);
      { The rest goes when there is space again. An error has closed the socket. }
      if Count <= 0 then Exit;
      Inc(FSent, Count);
      FSeen := GetTickCount64;
    end;
    FOutput := '';
    FSent := 0;
    if FFileLeft > 0 then
    begin
      SetLength(FOutput, Min(FFileLeft, ChunkSize));
      Count := FFile.Read(FOutput[1], Length(FOutput));
      if Count <= 0 then
      begin
        { The file has become shorter. The browser sees that something is missing. }
        Disconnect(True);
        Free;
        Exit;
      end;
      SetLength(FOutput, Count);
      Dec(FFileLeft, Count);
    end
    else if FStreaming and not NextPart(Self) then Exit;
  until (FOutput = '') and not FStreaming;
  FreeAndNil(FFile);
  if (FState = csSending) and (FHandler <> nil) then
  begin
    OpenSocket;
    Exit;
  end;
  if (FState = csSocket) and not FEnding then Exit;
  if (FState = csSocket) or not FKeep then
  begin
    { What still comes is thrown away until the browser closes. Closing at once
      could take the answer away from it. Disconnect(False) of lNet closes as soon as
      anything comes, so it is no help here. }
    FState := csClosing;
    FAt := 0;
    FUsed := 0;
    SetPaused(False);
    EndSending(Handle);
    Exit;
  end;
  FState := csHead;
  FBegun := FSeen;
  { Large requests should not keep their memory. }
  if FAt = FUsed then
  begin
    FInput := '';
    FAt := 0;
    FUsed := 0;
  end;
  SetPaused(False);
  { The next request may be here already. }
  Advance;
end;

{ TServerWorker }

constructor TServerWorker.Create(AServer: TWebServer);
begin
  FServer := AServer;
  inherited Create(False);
end;

type
  { Ends the program when it cannot stop, and with a time limit also when its loop hangs. A broken
    heap can stop every thread that asks for memory, so this one must not. }
  TServerGuard = class(TThread)
  private
    FServer: TWebServer;
  protected
    procedure Execute; override;
  end;

procedure TServerGuard.Execute;
var
  Last: LongWord;
  Quiet, Stopping: Integer;
begin
  Last := FServer.FBeat;
  Quiet := 0;
  Stopping := 0;
  { The seconds are counted, and not taken from a clock: the whole program may have been paused. }
  while not Terminated do
  begin
    RTLEventWaitFor(FServer.FGuardStop, 1000);
    if Terminated then Break;
    Inc(Quiet);
    if FServer.FBeat <> Last then
      Quiet := 0;
    Last := FServer.FBeat;
    if FServer.FFailed then
      Inc(Stopping);
    if (FServer.FTimeLimit > 0) and (Quiet > FServer.FTimeLimit + BeatTime) or
      (Stopping > StopTime div 1000 + BeatTime) then
      KillNow('The server hangs. The program ends.'#10);
  end;
end;

procedure TServerWorker.Execute;
var
  Job: TServerJob;
  Streamed: Boolean;
begin
  repeat
    Job := FServer.TakeJob;
    if Job = nil then Break;
    Job.Worker := Self;
    EnterCriticalSection(FServer.FLock);
    { Without the question mark, behind which there may be secrets }
    FWhat := Job.Request.Method + ' ' + Copy(Job.Request.Target, 1, Pos('?', Job.Request.Target + '?') - 1);
    FBegun := GetTickCount64;
    LeaveCriticalSection(FServer.FLock);
    try
      FServer.FHandler(Job.Request, Job.Reply);
    except
      { The handler should have done it. }
      Job.Reply.Status := 500;
      Job.Reply.Body := '';
    end;
    { Before FinishJob, which gives the job away. The server waits for all jobs, and then for the
      threads in its lists. }
    Streamed := Job.Reply.Begun;
    EnterCriticalSection(FServer.FLock);
    FBegun := 0;
    FLate := False;
    LeaveCriticalSection(FServer.FLock);
    if Streamed then
      FServer.Retire(Self);
    FServer.FinishJob(Job);
  until Streamed;
  if Assigned(FServer.FOnThreadEnd) then
    FServer.FOnThreadEnd;
end;

{ TWebServer }

constructor TWebServer.Create(AHandler: TServerHandler);
begin
  inherited Create;
  FHandler := AHandler;
  FBodyLimit := 32 * 1024 * 1024;
  FWorkerCount := 8;
  InitCriticalSection(FLock);
  FWork := RTLEventCreate;
  FWaiting := TList.Create;
  FDone := TList.Create;
  FStreamed := TList.Create;
  FWorkers := TList.Create;
  FRetired := TList.Create;
  FStreamLimit := 200;
  FHasBell := MakeSocketPair(FBellIn, FBellOut);
  if not FHasBell then
    raise EServer.Create('The server could not make a pair of sockets.');
  FTcp := TLTcp.Create(nil);
  FTcp.SocketClass := TClient;
  FTcp.EventerClass := ServerEventer;
  { On Windows, this would let two programs use the same port at the same time. A port that was
    just in use is free there without it. }
  {$ifndef WINDOWS}
  FTcp.ReuseAddress := True;
  {$endif}
  FTcp.OnAccept := SocketAccepted;
  FTcp.OnReceive := SocketReceived;
  FTcp.OnCanSend := SocketCanSend;
  FTcp.OnError := SocketError;
  FTcp.ListenBacklog := 128;
end;

destructor TWebServer.Destroy;
var
  I: Integer;
begin
  { The handle for the bell belongs to the eventer. }
  if FTcp <> nil then
    FTcp.Disconnect(True);
  FTcp.Free;
  if FWaiting <> nil then
    for I := 0 to FWaiting.Count - 1 do
      TObject(FWaiting[I]).Free;
  FWaiting.Free;
  if FDone <> nil then
    for I := 0 to FDone.Count - 1 do
      TObject(FDone[I]).Free;
  FDone.Free;
  FStreamed.Free;
  FWorkers.Free;
  FRetired.Free;
  if FHasBell then
  begin
    FreeSocket(FBellIn);
    FreeSocket(FBellOut);
  end;
  RTLEventDestroy(FWork);
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TWebServer.Listen(const AHost: string; APort: Word);
begin
  FError := '';
  if not FTcp.Listen(APort, AHost) then
    raise EServer.CreateFmt('The server cannot use %s:%d. %s', [AHost, APort, FError]);
  FHost := AHost;
  FPort := APort;
end;

procedure TWebServer.Run;
var
  I: Integer;
  Until_: QWord;
begin
  FBell := TLHandle.Create;
  FBell.Handle := FBellIn;
  FBell.OnRead := BellRings;
  { It can always be written to, so waiting for that would never wait. }
  FBell.IgnoreWrite := True;
  FTcp.Eventer.AddHandle(FBell);
  FTcp.Timeout := 1000;
  for I := 1 to Max(FWorkerCount, 1) do
    FWorkers.Add(TServerWorker.Create(Self));
  { It exists before anything is wrong, because it needs memory. }
  FGuardStop := RTLEventCreate;
  FGuard := TServerGuard.Create(True);
  TServerGuard(FGuard).FServer := Self;
  FGuard.Start;
  while not FStop do
  begin
    FTcp.CallAction;
    Inc(FBeat);
    { This looks at every connection, so not after each event. }
    if GetTickCount64 >= FNextCheck then
    begin
      FNextCheck := GetTickCount64 + CheckTime;
      CloseIdle;
      CheckLate;
    end;
    FreeRetired;
  end;
  { Requests that have begun get their answers. }
  Until_ := GetTickCount64 + StopTime;
  while (Unfinished > 0) and (GetTickCount64 < Until_) do
  begin
    FTcp.CallAction;
    Inc(FBeat);
    CheckLate;
  end;
  RTLEventSetEvent(FWork);
  { A worker that still works after ten seconds ends with the program. }
  if FBusy = 0 then
  begin
    for I := 0 to FWorkers.Count - 1 do
    begin
      TServerWorker(FWorkers[I]).WaitFor;
      TServerWorker(FWorkers[I]).Free;
    end;
    FWorkers.Clear;
    for I := 0 to FRetired.Count - 1 do
    begin
      TServerWorker(FRetired[I]).WaitFor;
      TServerWorker(FRetired[I]).Free;
    end;
    FRetired.Clear;
  end;
  { The guard of a server that has failed watches until the program has ended. }
  if FFailed then Exit;
  FGuard.Terminate;
  RTLEventSetEvent(FGuardStop);
  FGuard.WaitFor;
  FreeAndNil(FGuard);
  RTLEventDestroy(FGuardStop);
end;

{ Finds answers that take too long }
procedure TWebServer.CheckLate;
var
  I: Integer;
  Time: QWord;
  Worker: TServerWorker;
  Found: TStringList;
begin
  if FTimeLimit <= 0 then Exit;
  Time := GetTickCount64;
  Found := nil;
  EnterCriticalSection(FLock);
  try
    for I := 0 to FWorkers.Count - 1 do
    begin
      Worker := TServerWorker(FWorkers[I]);
      if Worker.FLate or (Worker.FBegun = 0) or (Time <= Worker.FBegun + QWord(FTimeLimit) * 1000) then
        Continue;
      Worker.FLate := True;
      if Found = nil then
        Found := TStringList.Create;
      Found.Add(Worker.FWhat);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
  if Found = nil then Exit;
  try
    Fail;
    if Assigned(FOnLate) then
      try
        for I := 0 to Found.Count - 1 do
          FOnLate(Found[I], FTimeLimit);
      except
        { The disk may be full. The server ends anyway. }
      end;
  finally
    Found.Free;
  end;
end;

{ The requests that can still get an answer while the server stops }
function TWebServer.Unfinished: Integer;
var
  I, Late: Integer;
begin
  EnterCriticalSection(FLock);
  try
    Late := 0;
    for I := 0 to FWorkers.Count - 1 do
      if TServerWorker(FWorkers[I]).FLate then
        Inc(Late);
    Result := FBusy - Late;
    { Nobody is left for those that wait. }
    if Late = FWorkers.Count then
      Dec(Result, FWaiting.Count);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

{ Called by the worker itself after a stream }
procedure TWebServer.Retire(Worker: TServerWorker);
begin
  EnterCriticalSection(FLock);
  try
    Dec(FStreams);
    FWorkers.Remove(Worker);
    FRetired.Add(Worker);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TWebServer.FreeRetired;
var
  I: Integer;
  Worker: TServerWorker;
begin
  EnterCriticalSection(FLock);
  try
    for I := FRetired.Count - 1 downto 0 do
    begin
      Worker := TServerWorker(FRetired[I]);
      if not Worker.Finished then Continue;
      FRetired.Delete(I);
      Worker.Free;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TWebServer.Post(Call: TLoopCall; const Text: string);
begin
  EnterCriticalSection(FLock);
  try
    SetLength(FCalls, Length(FCalls) + 1);
    FCalls[High(FCalls)].Call := Call;
    FCalls[High(FCalls)].Text := Text;
  finally
    LeaveCriticalSection(FLock);
  end;
  Ring;
end;

procedure TWebServer.Stop;
begin
  FStop := True;
  Ring;
end;

procedure TWebServer.Fail;
begin
  FFailed := True;
  Stop;
end;

procedure TWebServer.Ring;
var
  Sound: Byte;
begin
  Sound := 1;
  { When it is full, the loop will wake up anyway. }
  fpSend(FBellOut, @Sound, 1, 0);
end;

procedure TWebServer.Queue(Job: TServerJob);
begin
  Inc(FBusy);
  EnterCriticalSection(FLock);
  try
    FWaiting.Add(Job);
  finally
    LeaveCriticalSection(FLock);
  end;
  RTLEventSetEvent(FWork);
end;

{ Waits for one. nil when the server stops }
function TWebServer.TakeJob: TServerJob;
var
  More: Boolean;
begin
  repeat
    Result := nil;
    EnterCriticalSection(FLock);
    try
      if FWaiting.Count > 0 then
      begin
        Result := TServerJob(FWaiting[0]);
        FWaiting.Delete(0);
      end;
      More := FWaiting.Count > 0;
    finally
      LeaveCriticalSection(FLock);
    end;
    { One ring wakes one thread. }
    if More or (FStop and (Result = nil)) then
      RTLEventSetEvent(FWork);
    if (Result <> nil) or FStop then Exit;
    RTLEventWaitFor(FWork);
  until False;
end;

procedure TWebServer.FinishJob(Job: TServerJob);
begin
  EnterCriticalSection(FLock);
  try
    FDone.Add(Job);
  finally
    LeaveCriticalSection(FLock);
  end;
  Ring;
end;

procedure TWebServer.BellRings(Handle: TLHandle);
var
  Waste: array[0..255] of Byte;
  Jobs, Streams: array of TServerJob;
  Calls: array of record
    Call: TLoopCall;
    Text: string;
  end;
  I: Integer;
  Client: TClient;
begin
  while fpRecv(FBellIn, @Waste, SizeOf(Waste), 0) = SizeOf(Waste) do ;
  Jobs := nil;
  EnterCriticalSection(FLock);
  try
    SetLength(Jobs, FDone.Count);
    for I := 0 to High(Jobs) do
      Jobs[I] := TServerJob(FDone[I]);
    FDone.Clear;
    { A job is in here before it is in FDone, and it is freed below. }
    SetLength(Streams, FStreamed.Count);
    for I := 0 to High(Streams) do
      Streams[I] := TServerJob(FStreamed[I]);
    FStreamed.Clear;
    SetLength(Calls, Length(FCalls));
    for I := 0 to High(Calls) do
    begin
      Calls[I].Call := FCalls[I].Call;
      Calls[I].Text := FCalls[I].Text;
    end;
    FCalls := nil;
  finally
    LeaveCriticalSection(FLock);
  end;
  for I := 0 to High(Streams) do
    if Streams[I].Client <> nil then
      TClient(Streams[I].Client).TakePieces;
  for I := 0 to High(Calls) do
    Calls[I].Call(Calls[I].Text);
  for I := 0 to High(Jobs) do
  begin
    Dec(FBusy);
    Client := TClient(Jobs[I].Client);
    if Client <> nil then
    begin
      Client.FJob := nil;
      try
        if Jobs[I].Reply.Begun then
          Client.EndStream(Jobs[I])
        else
          Client.Answer(Jobs[I].Reply, Jobs[I].Request.Method);
      except
        Client.Disconnect(True);
        Client.Free;
      end;
    end;
    Jobs[I].Free;
  end;
end;

procedure TWebServer.SocketAccepted(Socket: TLSocket);
begin
  TClient(Socket).FServer := Self;
  TClient(Socket).FSeen := GetTickCount64;
  TClient(Socket).FBegun := TClient(Socket).FSeen;
  KeepSocket(Socket.Handle);
  { The head of a file goes out before the file. Otherwise the file would wait until the browser
    confirms the head, which takes it 40 ms or more. }
  SendAtOnce(Socket.Handle);
end;

procedure TWebServer.SocketReceived(Socket: TLSocket);
begin
  try
    TClient(Socket).Read;
  except
    { One browser must not stop the server for the others. }
    Socket.Disconnect(True);
  end;
end;

procedure TWebServer.SocketCanSend(Socket: TLSocket);
begin
  try
    TClient(Socket).SendMore;
  except
    Socket.Disconnect(True);
  end;
end;

{ Browsers close connections all the time. Only Listen needs the text. }
procedure TWebServer.SocketError(const Text: string; Socket: TLSocket);
begin
  FError := Text;
end;

procedure TWebServer.CloseIdle;
var
  Client: TClient;
  Next: TLSocket;
  Time: QWord;
  Late: Boolean;
begin
  Time := GetTickCount64;
  FTcp.IterReset;
  if FTcp.Iterator = nil then Exit;
  { The first one is the socket that listens. }
  Next := FTcp.Iterator.NextSock;
  while Next <> nil do
  begin
    Client := TClient(Next);
    Next := Next.NextSock;
    case Client.FState of
      csBusy: Late := False;
      csClosing: Late := Time > Client.FSeen + 5000;
      csSocket:
        begin
          Late := Client.FDrop or (Time > Client.FHeard + SilentTime) or
            Client.FEnding and (Time > Client.FSeen + 5000);
          if not Late and (Time > Client.FHeard + PingTime) and
            (Time > Client.FAsked + PingTime) then
          begin
            Client.FAsked := Time;
            Client.SendFrame(9, '');
          end;
        end;
      { Waiting for the next request is no reason to hurry. }
      csHead: Late := (Time > Client.FSeen + IdleTime) or (Client.FUsed > Client.FAt) and
        (Time > Client.FBegun + HeadTime);
    else
      { A stream may have nothing to say for a while. }
      Late := (Time > Client.FSeen + IdleTime) and
        not (Client.FStreaming and (Client.FSent >= Length(Client.FOutput)));
    end;
    if Late then
    begin
      Client.Disconnect(True);
      Client.Free;
    end;
  end;
end;

end.
