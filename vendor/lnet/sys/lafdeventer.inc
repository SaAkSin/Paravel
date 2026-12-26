{% lafdeventer.inc included by levents.pas }

{$ifdef LAFD}

{ TLAfdEventer }

const
  AFD_POLL_RECEIVE      = $001;
  AFD_POLL_SEND         = $004;
  AFD_POLL_DISCONNECT   = $008; // the other end sends no more
  AFD_POLL_ABORT        = $010;
  AFD_POLL_LOCAL_CLOSE  = $020; // this program has closed the socket
  AFD_POLL_ACCEPT       = $080;
  AFD_POLL_CONNECT_FAIL = $100;

  AFD_READ  = AFD_POLL_RECEIVE or AFD_POLL_DISCONNECT or AFD_POLL_ABORT or AFD_POLL_ACCEPT;
  AFD_WRITE = AFD_POLL_SEND or AFD_POLL_ABORT or AFD_POLL_CONNECT_FAIL;

  IOCTL_AFD_POLL = $12024;

  // so many sockets share one way to the driver, as in wepoll
  DEVICE_SIZE = 32;

  STATUS_PENDING_   = LongInt($00000103);
  STATUS_CANCELLED_ = LongInt($C0000120);
  STATUS_BAD_HANDLE = LongInt($C0000008);

  SIO_BASE_HANDLE_     = DWord($48000022);
  SIO_BSP_HANDLE_POLL_ = DWord($4800001D);

  SYNCHRONIZE_          = $100000;
  FILE_SHARE_ALL        = 3;
  FILE_OPEN_            = 1;
  SKIP_EVENT_ON_HANDLE  = 2;
  WAIT_TIMEOUT_         = 258;
  WAIT_FOREVER          = High(DWord);
  NO_HANDLE             = THandle(-1);

type
  TLNtText = record
    Length, MaximumLength: Word;
    Buffer: PWideChar;
  end;

  TLNtAttributes = record
    Length: DWord;
    RootDirectory: THandle;
    ObjectName: ^TLNtText;
    Attributes: DWord;
    SecurityDescriptor, SecurityQuality: Pointer;
  end;

function NtCreateFile(out Handle: THandle; Access: DWord; const Attributes: TLNtAttributes;
  out IoStatus: TLIoStatus; AllocationSize: Pointer; FileAttributes, ShareAccess, Disposition,
  Options: DWord; EaBuffer: Pointer; EaLength: DWord): LongInt; stdcall; external 'ntdll.dll';
function NtDeviceIoControlFile(Handle, Event: THandle; Apc, Context: Pointer;
  IoStatus: Pointer; Code: DWord; Input: Pointer; InputSize: DWord; Output: Pointer;
  OutputSize: DWord): LongInt; stdcall; external 'ntdll.dll';
function NtCancelIoFileEx(Handle: THandle; IoStatus: Pointer;
  out Result_: TLIoStatus): LongInt; stdcall; external 'ntdll.dll';
function RtlNtStatusToDosError(Status: LongInt): DWord; stdcall; external 'ntdll.dll';
function CreateIoCompletionPort(Handle, Port: THandle; Key: PtrUInt;
  Threads: DWord): THandle; stdcall; external 'kernel32.dll';
function GetQueuedCompletionStatusEx(Port: THandle; Entries: Pointer; Count: DWord;
  out Removed: DWord; Timeout: DWord; Alertable: LongBool): LongBool; stdcall; external 'kernel32.dll';
function SetFileCompletionNotificationModes(Handle: THandle;
  Flags: Byte): LongBool; stdcall; external 'kernel32.dll';
function CloseHandle(Handle: THandle): LongBool; stdcall; external 'kernel32.dll';

function IoStatusOf(aWatch: PLAfdWatch): LongInt; inline;
begin
  Result := PLongInt(@aWatch^.IoStatus.Status)^;
end;

// Other programs can put layers over a socket. The driver only knows the one at the bottom.
function BaseSocket(const aSocket: THandle): THandle;

  function Below(const aFrom: THandle; const aCode: DWord; out aBase: THandle): Boolean;
  var
    Bytes: DWord;
  begin
    aBase := NO_HANDLE;
    Result := (WSAIoctl(aFrom, aCode, nil, 0, @aBase, SizeOf(aBase), @Bytes, nil, nil) = 0)
      and (aBase <> NO_HANDLE);
  end;

var
  Current, Next: THandle;
begin
  Current := aSocket;
  repeat
    if Below(Current, SIO_BASE_HANDLE_, Result) then
      Exit;
    // some layers answer that one wrongly
    if not Below(Current, SIO_BSP_HANDLE_POLL_, Next) or (Next = Current) then
      Exit(NO_HANDLE);
    Current := Next;
  until False;
end;

// A way to the socket driver that is no socket itself
function OpenDevice(const aPort: THandle; out aError: Integer): THandle;
const
  Name: WideString = '\Device\Afd\lNet';
var
  Text: TLNtText;
  Attributes: TLNtAttributes;
  IoStatus: TLIoStatus;
  Status: LongInt;
begin
  Text.Buffer := PWideChar(Name);
  Text.Length := Length(Name) * SizeOf(WideChar);
  Text.MaximumLength := Text.Length;
  FillChar(Attributes, SizeOf(Attributes), 0);
  Attributes.Length := SizeOf(Attributes);
  Attributes.ObjectName := @Text;
  aError := 0;
  Status := NtCreateFile(Result, SYNCHRONIZE_, Attributes, IoStatus, nil, 0, FILE_SHARE_ALL,
    FILE_OPEN_, 0, nil, 0);
  if Status <> 0 then begin
    aError := RtlNtStatusToDosError(Status);
    Exit(NO_HANDLE);
  end;
  if (CreateIoCompletionPort(Result, aPort, 0, 0) = 0)
  or not SetFileCompletionNotificationModes(Result, SKIP_EVENT_ON_HANDLE) then begin
    aError := GetLastOSError;
    CloseHandle(Result);
    Result := NO_HANDLE;
  end;
end;

constructor TLAfdEventer.Create;
begin
  inherited Create;
  FPort := CreateIoCompletionPort(NO_HANDLE, 0, 0, 1);
  if FPort = 0 then
    raise Exception.Create('Unable to create a completion port: ' + LStrError(GetLastOSError));
end;

destructor TLAfdEventer.Destroy;
var
  i: Integer;
  Watch: PLAfdWatch;
begin
  inherited Destroy; // the handles unregister here
  if FPort <> 0 then begin
    while Assigned(FQueue) do begin
      Watch := FQueue;
      FQueue := Watch^.Next;
      Watch^.Queued := False;
      FreeWatch(Watch);
    end;
    // The system writes into the memory of the others until it has told of them.
    while (FReadyAt < FReadyCount) or ((FPending > 0) and Wait(5000)) do begin
      Inc(FReadyAt);
      Answer(PLAfdWatch(FReady[FReadyAt - 1].Context));
    end;
    for i := 0 to High(FDevices) do
      CloseHandle(FDevices[i].Handle);
    CloseHandle(FPort);
  end;
end;

// False when this Windows does not have what the eventer needs
class function TLAfdEventer.Works: Boolean;
var
  Port, Device: THandle;
  Error: Integer;
begin
  Port := CreateIoCompletionPort(NO_HANDLE, 0, 0, 1);
  if Port = 0 then
    Exit(False);
  Device := OpenDevice(Port, Error);
  Result := Device <> NO_HANDLE;
  if Result then
    CloseHandle(Device);
  CloseHandle(Port);
end;

function TLAfdEventer.GetTimeout: Integer;
begin
  Result := FTimeout;
end;

procedure TLAfdEventer.SetTimeout(const Value: Integer);
begin
  if Value >= 0 then
    FTimeout := Value
  else
    FTimeout := -1;
end;

procedure TLAfdEventer.HandleIgnoreRead(aHandle: TLHandle);
begin
  if not aHandle.IgnoreRead and Assigned(aHandle.FInternalData) then
    Enqueue(aHandle.FInternalData);
end;

procedure TLAfdEventer.HandleIgnoreWrite(aHandle: TLHandle);
begin
  if not aHandle.IgnoreWrite and Assigned(aHandle.FInternalData) then
    Enqueue(aHandle.FInternalData);
end;

function TLAfdEventer.TakeDevice: Integer;
var
  Error: Integer;
  Device: THandle;
begin
  Result := High(FDevices);
  while (Result >= 0) and (FDevices[Result].Count >= DEVICE_SIZE) do
    Dec(Result);
  if Result < 0 then begin
    Device := OpenDevice(FPort, Error);
    if Device = NO_HANDLE then begin
      Bail('Error opening the socket driver', Error);
      Exit;
    end;
    Result := Length(FDevices);
    SetLength(FDevices, Result + 1);
    FDevices[Result].Handle := Device;
    FDevices[Result].Count := 0;
  end;
  Inc(FDevices[Result].Count);
end;

function TLAfdEventer.AddHandle(aHandle: TLHandle): Boolean;
var
  Watch: PLAfdWatch;
  Socket: THandle;
  Device: Integer;
begin
  Result := inherited AddHandle(aHandle);
  if not Result then
    Exit;
  Socket := BaseSocket(aHandle.FHandle);
  if Socket = NO_HANDLE then
    Exit(Bail('Error adding handle', LSocketError));
  Device := TakeDevice;
  if Device < 0 then
    Exit(False);
  New(Watch);
  FillChar(Watch^, SizeOf(Watch^), 0);
  Watch^.Handle := aHandle;
  Watch^.Socket := Socket;
  Watch^.Device := Device;
  aHandle.FInternalData := Watch;
  Enqueue(Watch);
end;

procedure TLAfdEventer.UnregisterHandle(aHandle: TLHandle);
var
  Watch: PLAfdWatch;
begin
  Watch := aHandle.FInternalData;
  if not Assigned(Watch) then
    Exit;
  aHandle.FInternalData := nil;
  Watch^.Handle := nil;
  Cancel(Watch);
  FreeWatch(Watch);
end;

procedure TLAfdEventer.InternalUnplugHandle(aHandle: TLHandle);
begin
  if (aHandle.FEventer = Self) and not FInLoop then
    UnregisterHandle(aHandle);
  inherited InternalUnplugHandle(aHandle);
end;

procedure TLAfdEventer.Enqueue(aWatch: PLAfdWatch);
begin
  if aWatch^.Queued then
    Exit;
  aWatch^.Queued := True;
  aWatch^.Next := FQueue;
  FQueue := aWatch;
end;

// When nobody needs it anymore
procedure TLAfdEventer.FreeWatch(aWatch: PLAfdWatch);
begin
  if Assigned(aWatch^.Handle) or aWatch^.Pending or aWatch^.Queued then
    Exit;
  Dec(FDevices[aWatch^.Device].Count);
  Dispose(aWatch);
end;

// The system still tells of it, as canceled or with what has happened before.
procedure TLAfdEventer.Cancel(aWatch: PLAfdWatch);
var
  IoStatus: TLIoStatus;
begin
  if aWatch^.Pending and not aWatch^.Canceled then begin
    aWatch^.Canceled := True;
    NtCancelIoFileEx(FDevices[aWatch^.Device].Handle, @aWatch^.IoStatus, IoStatus);
  end;
end;

procedure TLAfdEventer.Ask(aWatch: PLAfdWatch);
var
  Wanted: DWord;
  Status: LongInt;
begin
  Wanted := 0;
  if not aWatch^.Handle.IgnoreRead then
    Wanted := AFD_READ;
  if not aWatch^.Handle.IgnoreWrite then
    Wanted := Wanted or AFD_WRITE;
  if (Wanted = 0) or aWatch^.Handle.FDispose then
    Exit;

  if aWatch^.Pending then begin
    // A question cannot change. The next one comes when this one has ended.
    if Wanted and not aWatch^.Asked <> 0 then
      Cancel(aWatch);
    Exit;
  end;

  aWatch^.Info.Timeout := High(Int64);
  aWatch^.Info.Count := 1;
  aWatch^.Info.Exclusive := 0;
  aWatch^.Info.Socket := aWatch^.Socket;
  aWatch^.Info.Events := Wanted or AFD_POLL_LOCAL_CLOSE;
  aWatch^.Info.Status := 0;
  aWatch^.IoStatus.Status := STATUS_PENDING_;
  Status := NtDeviceIoControlFile(FDevices[aWatch^.Device].Handle, 0, nil, aWatch,
    @aWatch^.IoStatus, IOCTL_AFD_POLL, @aWatch^.Info, SizeOf(aWatch^.Info), @aWatch^.Info,
    SizeOf(aWatch^.Info));
  // An answer that is there at once comes through the port as well.
  if (Status = 0) or (Status = STATUS_PENDING_) then begin
    aWatch^.Pending := True;
    aWatch^.Canceled := False;
    aWatch^.Asked := Wanted;
    Inc(FPending);
  end else if Status <> STATUS_BAD_HANDLE then // that one is closed
    Bail('Error asking the socket driver', RtlNtStatusToDosError(Status));
end;

procedure TLAfdEventer.AskAll;
var
  Watch: PLAfdWatch;
begin
  while Assigned(FQueue) do begin
    Watch := FQueue;
    FQueue := Watch^.Next;
    Watch^.Queued := False;
    if Assigned(Watch^.Handle) then
      Ask(Watch)
    else
      FreeWatch(Watch);
  end;
end;

function TLAfdEventer.Wait(const aTimeout: DWord): Boolean;
var
  Got: DWord;
  Error: Integer;
begin
  FReadyAt := 0;
  FReadyCount := 0;
  Result := GetQueuedCompletionStatusEx(FPort, @FReady[0], Length(FReady), Got, aTimeout, False);
  if Result then
    FReadyCount := Got
  else begin
    Error := GetLastOSError;
    if Error <> WAIT_TIMEOUT_ then
      Bail('Error on the completion port', Error);
  end;
end;

// True when it was something for the handle
function TLAfdEventer.Answer(aWatch: PLAfdWatch): Boolean;
var
  Handle: TLHandle;
  Events: DWord;
begin
  Result := False;
  aWatch^.Pending := False;
  Dec(FPending);
  Handle := aWatch^.Handle;
  if not Assigned(Handle) then begin
    FreeWatch(aWatch);
    Exit;
  end;

  Events := 0;
  if IoStatusOf(aWatch) >= 0 then begin
    if aWatch^.Info.Count > 0 then
      Events := aWatch^.Info.Events;
  end else if IoStatusOf(aWatch) <> STATUS_CANCELLED_ then
    Events := AFD_POLL_ABORT; // reading finds out what is wrong
  if Events and AFD_POLL_LOCAL_CLOSE <> 0 then
    Exit;

  // Whatever is not used up now is told again.
  Enqueue(aWatch);

  if  (not Handle.FDispose) and not Handle.IgnoreWrite
  and (Events and AFD_WRITE <> 0) and Assigned(Handle.FOnWrite) then begin
    Result := True;
    Handle.FOnWrite(Handle);
  end;

  if  (not Handle.FDispose) and not Handle.IgnoreRead
  and (Events and AFD_READ <> 0) and Assigned(Handle.FOnRead) then begin
    Result := True;
    Handle.FOnRead(Handle);
  end;

  if Handle.FDispose then
    AddForFree(Handle);
end;

function TLAfdEventer.CallAction: Boolean;
var
  Start, Passed: QWord;
  Left: DWord;
begin
  Result := False;
  if FInLoop then
    Exit;

  Start := GetTickCount64;
  Passed := 0;
  repeat
    AskAll;
    Left := WAIT_FOREVER;
    if FTimeout >= 0 then
      Left := FTimeout - Passed;
    // After an exception of a handler, the rest is still here.
    if (FReadyAt >= FReadyCount) and not Wait(Left) then
      Exit;
    FInLoop := True;
    try
      while FReadyAt < FReadyCount do begin
        Inc(FReadyAt);
        if Answer(PLAfdWatch(FReady[FReadyAt - 1].Context)) then
          Result := True;
      end;
    finally
      FInLoop := False;
      if Assigned(FFreeRoot) then
        FreeHandles;
    end;
    // A question that has ended without news is no reason to return early.
    Passed := GetTickCount64 - Start;
  until Result or ((FTimeout >= 0) and (Passed >= FTimeout));
end;

function BestEventerClass: TLEventerClass;
begin
  {$IFNDEF FORCE_SELECT}
  if TLAfdEventer.Works then
    Result := TLAfdEventer
  else
  {$ENDIF}
    Result := TLSelectEventer;
end;

{$endif} // LAFD
