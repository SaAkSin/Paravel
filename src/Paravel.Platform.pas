{ What Windows does in another way than macOS and Linux. The other units of Paravel ask this
  one, so that they need not know where they run. }
unit Paravel.Platform;

{$mode delphi}{$H+}

interface

uses
  {$ifdef UNIX}BaseUnix, {$endif}SysUtils, Classes, DynLibs;

type
  { One socket to wait for, and what has happened to it }
  {$ifdef UNIX}
  TPollItem = TPollFd;
  {$else}
  TPollItem = record
    fd: PtrUInt;
    events, revents: SmallInt;
  end;
  {$endif}
  PPollItem = ^TPollItem;

const
  {$ifdef UNIX}
  POLL_READ = POLLIN;
  POLL_WRITE = POLLOUT;
  POLL_BROKEN = POLLHUP or POLLERR;
  {$else}
  POLL_READ = $300;
  POLL_WRITE = $10;
  { POLLNVAL as well: Windows tells it for a socket that has been closed. }
  POLL_BROKEN = $7;
  {$endif}

{ Bytes that nobody can guess }
procedure RandomBytes(out Data; Count: Integer);
{ Also C:\site and \\server\site on Windows }
function IsFullPath(const Path: string): Boolean;
{ Whether every part of a path with slashes can be the name of a file. On Windows, some names
  mean something else: "con" is the console, "a.txt." is a.txt, and "a.txt::$DATA" too. }
function IsPlainPath(const Path: string): Boolean;
{ Others can still replace or delete the file while it is open. }
function OpenToRead(const FileName: string): TStream;
{ Gives Source the name of Target, whether there is a Target or not }
function ReplaceFile(const Source, Target: string): Boolean;
{ Waits until no other thread or program has the lock. THandle(-1) when Name cannot be written }
function LockByFile(const Name: string): THandle;
procedure UnlockByFile(Handle: THandle);
{ Link leads to the directory Target. Raises an exception when it cannot be made }
procedure LinkDirectory(const Target, Link: string);
{ Whether the name of a computer has an address }
function HostHasAddress(const Host: string): Boolean;
{ With all letters, also those that the language of Windows does not have }
function EnvironmentValue(const Name: string): string;
{ The file of this program with its directory }
function ProgramFile: string;
{ The first library that is there. A name can have a place. NilHandle when there is none }
function LoadFirstLibrary(const Names: array of string): TLibHandle;

{ Calls it when somebody wants to stop the program: with Ctrl+C, by closing the console, or with
  kill. It can come in any thread and at any time, so it must only set a variable or so. }
procedure WhenStopped(Call: TProcedure);
{ Ends the program with this text after so many seconds. 0 calls it off. }
procedure EndAfter(Seconds: Integer; const Text: string);

{ For the server }

{ Waits for so many milliseconds }
function PollSockets(Items: PPollItem; Count, Timeout: Integer): Integer;
{ What is written to the second one can be read from the first one. They do not block. }
function MakeSocketPair(out ReadEnd, WriteEnd: THandle): Boolean;
{ Programs that this one starts do not get the socket. }
procedure KeepSocket(Handle: THandle);
{ The other end sees that nothing more will come. }
procedure EndSending(Handle: THandle);
procedure FreeSocket(Handle: THandle);

implementation

{$ifdef UNIX}
uses
  Unix, Sockets, NetDb;

const
  FD_CLOEXEC = 1;
{$else}
uses
  Windows, WinSock2, lws2tcpip;
{$endif}

var
  StopCall: TProcedure = nil;
  EndText: string;

{$ifdef UNIX}

procedure RandomBytes(out Data; Count: Integer);
var
  Stream: TFileStream;
begin
  Stream := TFileStream.Create('/dev/urandom', fmOpenRead or fmShareDenyNone);
  try
    Stream.ReadBuffer(Data, Count);
  finally
    Stream.Free;
  end;
end;

function IsFullPath(const Path: string): Boolean;
begin
  Result := (Path <> '') and (Path[1] = '/');
end;

function IsPlainPath(const Path: string): Boolean;
begin
  Result := True;
end;

function OpenToRead(const FileName: string): TStream;
begin
  Result := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
end;

function ReplaceFile(const Source, Target: string): Boolean;
begin
  Result := RenameFile(Source, Target);
end;

function LockByFile(const Name: string): THandle;
begin
  Result := fpOpen(PChar(Name), O_RDWR or O_CREAT, &600);
  if Result = THandle(-1) then Exit;
  { Each opening counts for itself, so threads wait for each other as well. }
  while (fpFlock(Result, LOCK_EX) <> 0) and (fpGetErrno = ESysEINTR) do ;
end;

procedure UnlockByFile(Handle: THandle);
begin
  FileClose(Handle);
end;

procedure LinkDirectory(const Target, Link: string);
begin
  if fpSymlink(PChar(ExtractRelativePath(Link, Target)), PChar(Link)) <> 0 then
    raise Exception.Create('The link could not be made: ' + SysErrorMessage(fpGetErrno));
end;

function HostHasAddress(const Host: string): Boolean;
var
  Found: THostEntry;
begin
  Found := Default(THostEntry);
  Result := GetHostByName(Host, Found) or ResolveHostByName(Host, Found);
end;

function EnvironmentValue(const Name: string): string;
begin
  Result := SysUtils.GetEnvironmentVariable(Name);
end;

function ProgramFile: string;
begin
  Result := ExpandFileName(ParamStr(0));
end;

function LoadFirstLibrary(const Names: array of string): TLibHandle;
var
  Name: string;
begin
  Result := NilHandle;
  for Name in Names do
    if Result = NilHandle then
      Result := LoadLibrary(Name);
end;

procedure Stopped(Number: cint); cdecl;
begin
  if Assigned(StopCall) then
    StopCall();
end;

procedure WhenStopped(Call: TProcedure);
begin
  StopCall := Call;
  fpSignal(SIGTERM, Stopped);
  fpSignal(SIGINT, Stopped);
end;

procedure TooLong(Number: cint); cdecl;
begin
  fpWrite(2, PChar(EndText)^, Length(EndText));
  fpKill(fpGetPid, SIGKILL);
end;

procedure EndAfter(Seconds: Integer; const Text: string);
begin
  fpAlarm(0);
  EndText := Text;
  fpSignal(SIGALRM, TooLong);
  if Seconds > 0 then
    fpAlarm(Seconds);
end;

function PollSockets(Items: PPollItem; Count, Timeout: Integer): Integer;
begin
  Result := fpPoll(Items, Count, Timeout);
end;

procedure KeepSocket(Handle: THandle);
begin
  fpFcntl(Handle, F_SETFD, FD_CLOEXEC);
end;

function MakeSocketPair(out ReadEnd, WriteEnd: THandle): Boolean;
var
  Pair: array[0..1] of LongInt;
  I: Integer;
begin
  Result := fpSocketPair(AF_UNIX, SOCK_STREAM, 0, @Pair[0]) = 0;
  if not Result then Exit;
  for I := 0 to 1 do
  begin
    fpFcntl(Pair[I], F_SETFL, fpFcntl(Pair[I], F_GETFL) or O_NONBLOCK);
    KeepSocket(Pair[I]);
  end;
  ReadEnd := Pair[0];
  WriteEnd := Pair[1];
end;

procedure EndSending(Handle: THandle);
begin
  fpShutdown(Handle, 1);
end;

procedure FreeSocket(Handle: THandle);
begin
  fpClose(Handle);
end;

{$else}

const
  { How long another program, such as a scanner for viruses, may keep a file }
  PatienceTime = 1000;
  { With its own directory for the libraries that a library needs }
  LOAD_WITH_ALTERED_SEARCH_PATH = 8;
  BCRYPT_USE_SYSTEM_PREFERRED_RNG = 2;

type
  { TFileStream lets nobody delete a file that it reads. }
  TSharedStream = class(THandleStream)
  public
    destructor Destroy; override;
  end;

function BCryptGenRandom(Algorithm: Pointer; Data: Pointer; Size, Flags: ULONG): LongInt; stdcall;
  external 'bcrypt.dll';
function WSAPoll(Items: PPollItem; Count: ULONG; Timeout: LongInt): LongInt; stdcall;
  external 'ws2_32.dll';
function CreateTimerQueueTimer(out Timer: THandle; Queue: THandle; Call, Data: Pointer;
  Due, Period: DWORD; Flags: ULONG): BOOL; stdcall; external 'kernel32.dll';
function DeleteTimerQueueTimer(Queue, Timer, Finished: THandle): BOOL; stdcall;
  external 'kernel32.dll';

var
  Timer: THandle = 0;

{ Whether the error may be over soon, because somebody else has the file open }
function IsHeld(Error: DWORD): Boolean;
begin
  Result := (Error = ERROR_SHARING_VIOLATION) or (Error = ERROR_LOCK_VIOLATION) or
    (Error = ERROR_ACCESS_DENIED);
end;

procedure RandomBytes(out Data; Count: Integer);
begin
  if BCryptGenRandom(nil, @Data, Count, BCRYPT_USE_SYSTEM_PREFERRED_RNG) <> 0 then
    raise Exception.Create('Windows has no random numbers.');
end;

function IsFullPath(const Path: string): Boolean;
begin
  Result := (Path <> '') and (Path[1] in ['/', '\']) or
    (Length(Path) > 2) and (Path[2] = ':') and (Path[3] in ['/', '\']);
end;

function IsPlainName(const Name: string): Boolean;
var
  Device: string;
  I: Integer;
begin
  Result := False;
  if (Name = '') or (Name[Length(Name)] in ['.', ' ']) then Exit;
  for I := 1 to Length(Name) do
    if Name[I] in [#0..#31, '<', '>', ':', '"', '\', '|', '?', '*'] then Exit;
  Device := Name;
  if Pos('.', Device) > 0 then
    SetLength(Device, Pos('.', Device) - 1);
  Device := UpperCase(TrimRight(Device));
  if (Device = 'CON') or (Device = 'PRN') or (Device = 'AUX') or (Device = 'NUL') or
    (Device = 'CONIN$') or (Device = 'CONOUT$') then Exit;
  { COM1 to COM9 and LPT1 to LPT9. The small numbers 1, 2 and 3 count as well. }
  if (Copy(Device, 1, 3) = 'COM') or (Copy(Device, 1, 3) = 'LPT') then
  begin
    Delete(Device, 1, 3);
    if (Length(Device) = 1) and (Device[1] in ['0'..'9']) or (Device = #$C2#$B9) or
      (Device = #$C2#$B2) or (Device = #$C2#$B3) then Exit;
  end;
  Result := True;
end;

function IsPlainPath(const Path: string): Boolean;
var
  Part: string;
begin
  Result := True;
  for Part in Path.Split(['/']) do
    Result := Result and IsPlainName(Part);
end;

destructor TSharedStream.Destroy;
begin
  FileClose(Handle);
  inherited Destroy;
end;

function OpenToRead(const FileName: string): TStream;
var
  Name: UnicodeString;
  Handle: THandle;
  Error: DWORD;
  Start: QWord;
begin
  Name := UTF8Decode(FileName);
  Start := GetTickCount64;
  repeat
    Handle := CreateFileW(PWideChar(Name), GENERIC_READ,
      FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE, nil, OPEN_EXISTING,
      FILE_ATTRIBUTE_NORMAL, 0);
    if Handle <> INVALID_HANDLE_VALUE then
      Exit(TSharedStream.Create(Handle));
    Error := GetLastError;
    if not IsHeld(Error) or (GetTickCount64 - Start > PatienceTime) then
      raise EFOpenError.CreateFmt('Unable to open file "%s": %s', [FileName, SysErrorMessage(Error)]);
    Sleep(5);
  until False;
end;

function ReplaceFile(const Source, Target: string): Boolean;
var
  Old, New: UnicodeString;
  Start: QWord;
begin
  Old := UTF8Decode(Source);
  New := UTF8Decode(Target);
  Start := GetTickCount64;
  repeat
    Result := MoveFileExW(PWideChar(Old), PWideChar(New), MOVEFILE_REPLACE_EXISTING);
    if Result or not IsHeld(GetLastError) or (GetTickCount64 - Start > PatienceTime) then Exit;
    Sleep(5);
  until False;
end;

function LockByFile(const Name: string): THandle;
var
  Place: TOverlapped;
begin
  Result := CreateFileW(PWideChar(UTF8Decode(Name)), GENERIC_READ or GENERIC_WRITE,
    FILE_SHARE_READ or FILE_SHARE_WRITE, nil, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, 0);
  if Result = THandle(-1) then Exit;
  Place := Default(TOverlapped);
  if not LockFileEx(Result, LOCKFILE_EXCLUSIVE_LOCK, 0, 1, 0, Place) then
  begin
    FileClose(Result);
    Result := THandle(-1);
  end;
end;

procedure UnlockByFile(Handle: THandle);
begin
  { Closing would do it too, but not at once. }
  UnlockFile(Handle, 0, 0, 1, 0);
  FileClose(Handle);
end;

{ A junction, as Laravel makes it. A symbolic link needs the rights of an administrator. }
procedure LinkDirectory(const Target, Link: string);
var
  Shell: UnicodeString;
begin
  Shell := SysUtils.GetEnvironmentVariable(UnicodeString('ComSpec'));
  if Shell = '' then
    Shell := 'cmd.exe';
  if (ExecuteProcess(Shell, UTF8Decode('/c mklink /J "' + ExpandFileName(Link) + '" "' +
    ExpandFileName(Target) + '" >nul'), []) <> 0) or not DirectoryExists(Link) then
    raise Exception.Create('The link could not be made. The disk has to use NTFS.');
end;

function HostHasAddress(const Host: string): Boolean;
var
  Found: PAddrInfo;
begin
  Result := getaddrinfo(PChar(Host), nil, nil, Found) = 0;
  if Result then
    freeaddrinfo(Found);
end;

function EnvironmentValue(const Name: string): string;
begin
  Result := UTF8Encode(SysUtils.GetEnvironmentVariable(UTF8Decode(Name)));
end;

function ProgramFile: string;
var
  Name: UnicodeString;
begin
  SetLength(Name, 32768);
  SetLength(Name, GetModuleFileNameW(0, PWideChar(Name), Length(Name)));
  Result := UTF8Encode(Name);
end;

function LoadFirstLibrary(const Names: array of string): TLibHandle;
var
  Name: string;
begin
  Result := NilHandle;
  for Name in Names do
    if Result = NilHandle then
      if IsFullPath(Name) then
        Result := LoadLibraryExW(PWideChar(UTF8Decode(ExpandFileName(Name))), 0,
          LOAD_WITH_ALTERED_SEARCH_PATH)
      else
        Result := LoadLibraryW(PWideChar(UTF8Decode(Name)));
end;

{ Windows calls it in a thread of its own. }
function ConsoleEvent(Kind: DWORD): BOOL; stdcall;
begin
  Result := True;
  { A service runs on when a user signs out. }
  if (Kind = CTRL_LOGOFF_EVENT) or not Assigned(StopCall) then Exit;
  StopCall();
  { After the others, Windows ends the program as soon as this returns. It waits for a few
    seconds, and the program ends by itself before that. }
  if (Kind <> CTRL_C_EVENT) and (Kind <> CTRL_BREAK_EVENT) then
    Sleep(INFINITE);
end;

procedure WhenStopped(Call: TProcedure);
begin
  if not Assigned(StopCall) then
    SetConsoleCtrlHandler(@ConsoleEvent, True);
  StopCall := Call;
end;

procedure TooLong(Data: Pointer; Fired: ByteBool); stdcall;
var
  Count: DWORD;
begin
  WriteFile(GetStdHandle(STD_ERROR_HANDLE), PChar(EndText)^, Length(EndText), Count, nil);
  TerminateProcess(GetCurrentProcess, 1);
end;

procedure EndAfter(Seconds: Integer; const Text: string);
begin
  if Timer <> 0 then
    DeleteTimerQueueTimer(0, Timer, INVALID_HANDLE_VALUE);
  Timer := 0;
  if Seconds <= 0 then Exit;
  EndText := Text;
  { 8: only once }
  if not CreateTimerQueueTimer(Timer, 0, @TooLong, nil, DWORD(Seconds) * 1000, 0, 8) then
    Timer := 0;
end;

function PollSockets(Items: PPollItem; Count, Timeout: Integer): Integer;
begin
  Result := WSAPoll(Items, Count, Timeout);
end;

procedure KeepSocket(Handle: THandle);
begin
  SetHandleInformation(Handle, HANDLE_FLAG_INHERIT, 0);
end;

{ Windows has no pair of sockets, so two of them connect inside of this computer. }
function MakeSocketPair(out ReadEnd, WriteEnd: THandle): Boolean;
var
  Listener: TSocket;
  Address, Other: TSockAddrIn;
  Size: LongInt;
  One: LongInt;

  procedure Prepare(Handle: TSocket);
  var
    Yes: DWORD;
  begin
    Yes := 1;
    ioctlsocket(Handle, LongInt(FIONBIO), Yes);
    KeepSocket(Handle);
  end;

begin
  Result := False;
  ReadEnd := INVALID_SOCKET;
  WriteEnd := INVALID_SOCKET;
  Listener := WinSock2.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if Listener = INVALID_SOCKET then Exit;
  try
    Address := Default(TSockAddrIn);
    Address.sin_family := AF_INET;
    Address.sin_addr.S_addr := htonl(INADDR_LOOPBACK);
    Size := SizeOf(Address);
    if (bind(Listener, PSockAddr(@Address), Size) <> 0) or (listen(Listener, 1) <> 0) or
      (getsockname(Listener, PSockAddr(@Address)^, Size) <> 0) then Exit;
    WriteEnd := WinSock2.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (WriteEnd = INVALID_SOCKET) or
      (connect(WriteEnd, PSockAddr(@Address), SizeOf(Address)) <> 0) or
      (getsockname(WriteEnd, PSockAddr(@Address)^, Size) <> 0) then Exit;
    { Another program could have come first. }
    repeat
      Size := SizeOf(Other);
      ReadEnd := accept(Listener, PSockAddr(@Other), @Size);
      if ReadEnd = INVALID_SOCKET then Exit;
      Result := (Other.sin_port = Address.sin_port) and
        (Other.sin_addr.S_addr = Address.sin_addr.S_addr);
      if not Result then
        closesocket(ReadEnd);
    until Result;
    One := 1;
    setsockopt(WriteEnd, IPPROTO_TCP, TCP_NODELAY, PAnsiChar(@One), SizeOf(One));
    Prepare(ReadEnd);
    Prepare(WriteEnd);
  finally
    closesocket(Listener);
    if not Result and (WriteEnd <> INVALID_SOCKET) then
      closesocket(WriteEnd);
  end;
end;

procedure EndSending(Handle: THandle);
begin
  WinSock2.shutdown(Handle, SD_SEND);
end;

procedure FreeSocket(Handle: THandle);
begin
  closesocket(Handle);
end;

var
  SocketData: TWSAData;

initialization
  WSAStartup($202, SocketData);

{$endif}

end.
