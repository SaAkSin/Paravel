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

  TServerReply = class
  public
    Status: Integer;
    Headers: THeaders;
    Body: string;
    { Sends a part of a file instead of Body }
    FileName: string;
    FileStart, FileSize: Int64;
    constructor Create;
    destructor Destroy; override;
  end;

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
    destructor Destroy; override;
  end;

  TServerWorker = class(TThread)
  private
    FServer: TWebServer;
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
    FWorkers: array of TServerWorker;
    FLock: TRTLCriticalSection;
    FWaiting, FDone: TList;
    FWork: PRTLEvent;
    { Workers write into one end, and the loop waits for the other one. }
    FBell: TLHandle;
    FBellIn, FBellOut: Integer;
    FBusy: Integer;
    FStop: Boolean;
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
  public
    constructor Create(AHandler: TServerHandler);
    destructor Destroy; override;
    { Raises EServer when the port is in use }
    procedure Listen(const AHost: string; APort: Word);
    { Returns after Stop }
    procedure Run;
    { For any thread, and for a signal }
    procedure Stop;
    property Host: string read FHost;
    property Port: Word read FPort;
    { In bytes. 32 MB without a change }
    property BodyLimit: Int64 read FBodyLimit write FBodyLimit;
    property WorkerCount: Integer read FWorkerCount write FWorkerCount;
    { In each worker before it ends, for its connection to the database }
    property OnThreadEnd: TProcedure read FOnThreadEnd write FOnThreadEnd;
  end;

function StatusText(Status: Integer): string;

implementation

uses
  {$ifdef UNIX}BaseUnix, Sockets,{$endif} lCommon, Math;

const
  HeadLimit = 32 * 1024;
  FD_CLOEXEC = 1;
  { Milliseconds until a silent connection is closed }
  IdleTime = 60 * 1000;
  { For all lines of the head. Without a limit, a few clients that send a letter
    per minute could take all connections. }
  HeadTime = 20 * 1000;
  ChunkSize = 64 * 1024;

type
  { Waits for the sockets with poll. The version of lNet for Linux can leave
    connections waiting when several come at once, and it writes outside of its
    lists on the Mac when there are many. This one is the same everywhere. }
  TPollEventer = class(TLEventer)
  private
    FTimeout: Integer;
    FPolls: array of TPollFd;
    FHandles: array of TLHandle;
  protected
    function GetTimeout: Integer; override;
    procedure SetTimeout(const Value: Integer); override;
  public
    function CallAction: Boolean; override;
  end;

  TClientState = (csHead, csBody, csChunkHead, csChunkData, csTrailer, csBusy, csSending,
    csClosing);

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
    FKeep: Boolean;
    FJob: TServerJob;
    FOutput: string;
    FSent: Integer;
    FFile: TFileStream;
    FFileLeft: Int64;
    FSeen, FBegun: QWord;
    procedure Read;
    procedure Advance;
    function TakeLine(out Line: string): Boolean;
    procedure TakeBody(Count: Integer);
    procedure ReadHead;
    procedure ReadRequestLine(const Line: string);
    procedure HeadIsComplete;
    procedure RequestIsComplete;
    procedure Refuse(Status: Integer);
    procedure Answer(Reply: TServerReply; const Method: string);
    procedure SendMore;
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

destructor TServerJob.Destroy;
begin
  Request.Free;
  Reply.Free;
  inherited Destroy;
end;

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
      Wanted := POLLIN;
    if not Handle.IgnoreWrite then
      Wanted := Wanted or POLLOUT;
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
  Result := fpPoll(@FPolls[0], Count, FTimeout) > 0;
  if not Result then Exit;
  { Handles that go away in here are freed at the end. }
  FInLoop := True;
  try
    for I := 0 to Count - 1 do
    begin
      Got := FPolls[I].revents;
      if Got = 0 then Continue;
      Handle := FHandles[I];
      if (Got and POLLOUT <> 0) and not Handle.Dispose and not Handle.IgnoreWrite and
        Assigned(Handle.OnWrite) then
        Handle.OnWrite(Handle);
      { Reading finds out what is wrong as well. }
      if (Got and (POLLIN or POLLHUP or POLLERR) <> 0) and not Handle.Dispose and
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

{ TClient }

destructor TClient.Destroy;
begin
  if FJob <> nil then
    FJob.Client := nil;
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
    on E: ERefuse do Refuse(E.Status);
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
  FKeep := Parts[2] = 'HTTP/1.1';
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
  FJob.Reply := TServerReply.Create;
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

procedure TClient.Answer(Reply: TServerReply; const Method: string);
var
  Head: string;
  I: Integer;
  Size: Int64;
  NoBody: Boolean;
begin
  FState := csSending;
  FSeen := GetTickCount64;
  Size := Length(Reply.Body);
  if Reply.FileName <> '' then
    try
      FFile := TFileStream.Create(Reply.FileName, fmOpenRead or fmShareDenyNone);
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
  Head := 'HTTP/1.1 ' + IntToStr(Reply.Status) + ' ' + StatusText(Reply.Status) + #13#10 +
    'Date: ' + HttpDate(Now) + #13#10;
  for I := 0 to Reply.Headers.Count - 1 do
    Head := Head + Reply.Headers.Names[I] + ': ' + Reply.Headers.ValueAt[I] + #13#10;
  NoBody := (Reply.Status = 204) or (Reply.Status = 304);
  if not NoBody then
    Head := Head + 'Content-Length: ' + IntToStr(Size) + #13#10;
  if FServer.FStop then
    FKeep := False;
  if FKeep then
    Head := Head + 'Connection: keep-alive'#13#10#13#10
  else
    Head := Head + 'Connection: close'#13#10#13#10;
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

procedure TClient.SendMore;
var
  Count: Integer;
begin
  if FState <> csSending then Exit;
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
    end;
  until FOutput = '';
  FreeAndNil(FFile);
  if not FKeep then
  begin
    { What still comes is thrown away until the browser closes. Closing at once
      could take the answer away from it. Disconnect(False) of lNet would do the
      same, but it never closes the socket afterwards. }
    FState := csClosing;
    FAt := 0;
    FUsed := 0;
    SetPaused(False);
    fpShutdown(Handle, 1);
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

procedure TServerWorker.Execute;
var
  Job: TServerJob;
begin
  repeat
    Job := FServer.TakeJob;
    if Job = nil then Break;
    try
      FServer.FHandler(Job.Request, Job.Reply);
    except
      { The handler should have done it. }
      Job.Reply.Status := 500;
      Job.Reply.Body := '';
    end;
    FServer.FinishJob(Job);
  until False;
  if Assigned(FServer.FOnThreadEnd) then
    FServer.FOnThreadEnd;
end;

{ TWebServer }

constructor TWebServer.Create(AHandler: TServerHandler);
var
  Pair: array[0..1] of LongInt;
begin
  inherited Create;
  FHandler := AHandler;
  FBodyLimit := 32 * 1024 * 1024;
  FWorkerCount := 8;
  InitCriticalSection(FLock);
  FWork := RTLEventCreate;
  FWaiting := TList.Create;
  FDone := TList.Create;
  if fpSocketPair(AF_UNIX, SOCK_STREAM, 0, @Pair[0]) <> 0 then
    raise EServer.Create('The server could not make a pair of sockets.');
  FBellIn := Pair[0];
  FBellOut := Pair[1];
  fpFcntl(FBellIn, F_SETFL, fpFcntl(FBellIn, F_GETFL) or O_NONBLOCK);
  fpFcntl(FBellOut, F_SETFL, fpFcntl(FBellOut, F_GETFL) or O_NONBLOCK);
  { Programs that this one starts should not get them. }
  fpFcntl(FBellIn, F_SETFD, FD_CLOEXEC);
  fpFcntl(FBellOut, F_SETFD, FD_CLOEXEC);
  FTcp := TLTcp.Create(nil);
  FTcp.SocketClass := TClient;
  FTcp.EventerClass := TPollEventer;
  FTcp.ReuseAddress := True;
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
  if FBellIn > 0 then
    fpClose(FBellIn);
  if FBellOut > 0 then
    fpClose(FBellOut);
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
  FTcp.Eventer.AddHandle(FBell);
  FTcp.Timeout := 1000;
  SetLength(FWorkers, Max(FWorkerCount, 1));
  for I := 0 to High(FWorkers) do
    FWorkers[I] := TServerWorker.Create(Self);
  while not FStop do
  begin
    FTcp.CallAction;
    CloseIdle;
  end;
  { Requests that have begun get their answers. }
  Until_ := GetTickCount64 + 10000;
  while (FBusy > 0) and (GetTickCount64 < Until_) do
    FTcp.CallAction;
  for I := 0 to High(FWorkers) do
    RTLEventSetEvent(FWork);
  { A worker that still works after ten seconds ends with the program. }
  if FBusy = 0 then
  begin
    for I := 0 to High(FWorkers) do
    begin
      FWorkers[I].WaitFor;
      FWorkers[I].Free;
    end;
    FWorkers := nil;
  end;
end;

procedure TWebServer.Stop;
begin
  FStop := True;
  Ring;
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
  Jobs: array of TServerJob;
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
  finally
    LeaveCriticalSection(FLock);
  end;
  for I := 0 to High(Jobs) do
  begin
    Dec(FBusy);
    Client := TClient(Jobs[I].Client);
    if Client <> nil then
    begin
      Client.FJob := nil;
      try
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
  fpFcntl(Socket.Handle, F_SETFD, FD_CLOEXEC);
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
      { Waiting for the next request is no reason to hurry. }
      csHead: Late := (Time > Client.FSeen + IdleTime) or (Client.FUsed > Client.FAt) and
        (Time > Client.FBegun + HeadTime);
    else
      Late := Time > Client.FSeen + IdleTime;
    end;
    if Late then
    begin
      Client.Disconnect(True);
      Client.Free;
    end;
  end;
end;

end.
