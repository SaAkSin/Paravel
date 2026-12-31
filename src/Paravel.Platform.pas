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

  { A program that this one has started, with a pipe for each of its three files. It goes on when
    this object is freed. }
  TOtherProgram = class
  private
    {$ifdef WINDOWS}
    FProcess: TObject;
    {$endif}
    FHandle, FInputPipe, FOutputPipe, FErrorPipe: THandle;
    FId: Integer;
  public
    { The first part of Command is a file with its directory. Env has names and values in turn. The program does not
      get the variables in Hidden. }
    constructor Create(const Command: TStringArray; const Directory: string; const Env,
      Hidden: TStringArray);
    destructor Destroy; override;
    procedure CloseInput;
    property Id: Integer read FId;
    property Handle: THandle read FHandle;
    { None of them makes this program wait. }
    property InputPipe: THandle read FInputPipe;
    property OutputPipe: THandle read FOutputPipe;
    property ErrorPipe: THandle read FErrorPipe;
  end;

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
{ Whether Path, below the directory Root, is not what the file is called there. Windows also gives
  files a short name: HIDDEN~1 can be .hidden. }
function IsShortName(const Root, Path: string): Boolean;
{ Others can still replace or delete the file while it is open. }
function OpenToRead(const FileName: string): TStream;
{ Gives Source the name of Target, whether there is a Target or not }
function ReplaceFile(const Source, Target: string): Boolean;
{ The same file under a second name, or a copy of it where that cannot be. False when it cannot
  be written }
function DuplicateFile(const Source, Target: string): Boolean;
{ Bytes that this program can still write into the folder, or -1 }
function FreeSpace(const Dir: string): Int64;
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
{ Ends the program at once, for one that something may be wrong with: nothing is freed, and no
  thread is waited for. }
procedure LeaveNow(Code: Integer);
{ The same without a code, when even that may not work any more. It works in any thread, and does not
  use the heap. }
procedure KillNow(const Text: ShortString);

{ For other programs. A Handle is the end of a pipe that belongs to this program. }

{ Writing to somebody who has gone must not end this program. }
procedure IgnoreBrokenPipes;
{ How many bytes there were, 0 for none at the moment, and -1 when no more will come }
function ReadPipe(Handle: THandle; out Data; Count: Integer): Integer;
{ How many bytes went in, 0 when the pipe is full, and -1 when nobody reads it any more }
function WritePipe(Handle: THandle; const Data; Count: Integer): Integer;
{ Until one of the pipes can go on, or for so many milliseconds. The handle -1 does not count. }
procedure WaitForPipes(const Readers: array of THandle; Writer: THandle; Milliseconds: Integer);
{ ExitCode is 128 and the number of the signal when a signal has ended the program. }
function ProgramHasEnded(Handle: THandle; out ExitCode: Integer): Boolean;
{ Asks it to end, or ends it with Force. Windows only knows the second way. }
procedure EndProgram(Handle: THandle; Force: Boolean);
{ What the program with this number has needed so far: seconds of the processor, and the bytes of
  memory that it has now, or the most it has had. False when it has ended }
function ProgramUsage(Id: Integer; out Cpu: Double; out Memory: Int64): Boolean;

{ For the server }

{ Waits for so many milliseconds }
function PollSockets(Items: PPollItem; Count, Timeout: Integer): Integer;
{ What is written to the second one can be read from the first one. They do not block. }
function MakeSocketPair(out ReadEnd, WriteEnd: THandle): Boolean;
{ Programs that this one starts do not get the socket. }
procedure KeepSocket(Handle: THandle);
{ Small pieces go out without waiting for the other end to confirm the ones before. }
procedure SendAtOnce(Handle: THandle);
{ The other end sees that nothing more will come. }
procedure EndSending(Handle: THandle);
procedure FreeSocket(Handle: THandle);

implementation

{$ifdef UNIX}
uses
  {$ifdef LINUX}Syscall, Math, StrUtils, {$endif}Unix, Sockets, NetDb;

const
  FD_CLOEXEC = 1;
  F_DUPFD = 0;
{$else}
uses
  Windows, WinSock2, lws2tcpip, Process, ProcessUnicode;
{$endif}

var
  StopCall: TProcedure = nil;
  EndText: string;

{ The variables of this program with the changes }
function NewEnvironment(const Env, Hidden: TStringArray): TStringArray;
var
  Line, Name: string;
  Changed: Boolean;
  I, J: Integer;

  function SameName(const Other: string): Boolean;
  begin
    Result := {$ifdef UNIX}Name = Other{$else}SameText(Name, Other){$endif};
  end;

begin
  Result := nil;
  for I := 1 to GetEnvironmentVariableCount do
  begin
    Line := {$ifdef WINDOWS}UTF8Encode{$endif}(GetEnvironmentString(I));
    { A name on Windows can begin with "=". }
    Name := Copy(Line, 1, Pos('=', Copy(Line, 2, MaxInt)));
    Changed := False;
    for J := 0 to High(Hidden) do
      Changed := Changed or SameName(Hidden[J]);
    for J := 0 to Length(Env) div 2 - 1 do
      Changed := Changed or SameName(Env[J * 2]);
    if not Changed then
      Result := Concat(Result, [Line]);
  end;
  for I := 0 to Length(Env) div 2 - 1 do
    Result := Concat(Result, [Env[I * 2] + '=' + Env[I * 2 + 1]]);
end;

{ In pieces, so that the size does not matter }
function CopyOf(const Source, Target: string): Boolean;
var
  Input: TStream;
  Output: TFileStream;
begin
  Result := False;
  try
    Input := OpenToRead(Source);
    try
      Output := TFileStream.Create(Target, fmCreate);
      try
        if Input.Size > 0 then
          Output.CopyFrom(Input, Input.Size);
        Result := True;
      finally
        Output.Free;
      end;
    finally
      Input.Free;
    end;
  except
    on E: EStreamError do ;
  end;
end;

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

function IsShortName(const Root, Path: string): Boolean;
begin
  Result := False;
end;

function OpenToRead(const FileName: string): TStream;
begin
  Result := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
end;

function ReplaceFile(const Source, Target: string): Boolean;
begin
  Result := RenameFile(Source, Target);
end;

function DuplicateFile(const Source, Target: string): Boolean;
begin
  Result := (fpLink(PChar(Source), PChar(Target)) = 0) or CopyOf(Source, Target);
end;

function FreeSpace(const Dir: string): Int64;
var
  Info: TStatFS;
begin
  Result := -1;
  if fpStatFS(PChar(Dir), @Info) = 0 then
    Result := Int64(Info.bavail) * Info.bsize;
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

procedure LeaveNow(Code: Integer);
begin
  fpExit(Code);
end;

procedure KillNow(const Text: ShortString);
begin
  fpWrite(2, Text[1], Length(Text));
  fpKill(fpGetPid, SIGKILL);
end;

procedure IgnoreBrokenPipes;
begin
  fpSignal(SIGPIPE, SignalHandler(SIG_IGN));
end;

procedure MakePipeQuick(Handle: THandle);
begin
  fpFcntl(Handle, F_SETFL, fpFcntl(Handle, F_GETFL) or O_NONBLOCK);
end;

function ReadPipe(Handle: THandle; out Data; Count: Integer): Integer;
begin
  repeat
    Result := fpRead(Handle, @Data, Count);
  until (Result >= 0) or (fpGetErrno <> ESysEINTR);
  if Result = 0 then
    Result := -1
  else if (Result < 0) and (fpGetErrno = ESysEAGAIN) then
    Result := 0;
end;

function WritePipe(Handle: THandle; const Data; Count: Integer): Integer;
begin
  repeat
    Result := fpWrite(Handle, @Data, Count);
  until (Result >= 0) or (fpGetErrno <> ESysEINTR);
  if (Result < 0) and (fpGetErrno = ESysEAGAIN) then
    Result := 0;
end;

procedure WaitForPipes(const Readers: array of THandle; Writer: THandle; Milliseconds: Integer);
var
  Items: array[0..7] of TPollItem;
  Handle: THandle;
  Count: Integer;
begin
  Count := 0;
  for Handle in Readers do
    if Handle <> THandle(-1) then
    begin
      Items[Count].fd := Handle;
      Items[Count].events := POLL_READ;
      Inc(Count);
    end;
  if Writer <> THandle(-1) then
  begin
    Items[Count].fd := Writer;
    Items[Count].events := POLL_WRITE;
    Inc(Count);
  end;
  fpPoll(@Items[0], Count, Milliseconds);
end;

function ProgramHasEnded(Handle: THandle; out ExitCode: Integer): Boolean;
var
  Status: cint;
  Found: TPid;
begin
  Status := 0;
  repeat
    Found := fpWaitPid(Handle, @Status, WNOHANG);
  until (Found >= 0) or (fpGetErrno <> ESysEINTR);
  Result := Found <> 0;
  if Found < 0 then
    { Somebody else has asked first, and the code is lost. }
    ExitCode := -1
  else if wifexited(Status) then
    ExitCode := wexitstatus(Status)
  else
    ExitCode := 128 + wtermsig(Status);
end;

procedure EndProgram(Handle: THandle; Force: Boolean);
begin
  if Force then
    fpKill(Handle, SIGKILL)
  else
    fpKill(Handle, SIGTERM);
end;

{$ifdef LINUX}
function ProgramUsage(Id: Integer; out Cpu: Double; out Memory: Int64): Boolean;
var
  Text: string;
  Parts: TStringArray;
  At: Integer;

  { These files have no size. }
  function ReadAll(const Name: string): string;
  var
    Handle: THandle;
    Count: Integer;
  begin
    Result := '';
    Handle := FileOpen('/proc/' + IntToStr(Id) + '/' + Name, fmOpenRead or fmShareDenyNone);
    if Handle = THandle(-1) then Exit;
    SetLength(Result, 16384);
    Count := FileRead(Handle, Result[1], Length(Result));
    SetLength(Result, Max(Count, 0));
    FileClose(Handle);
  end;

begin
  Cpu := 0;
  Memory := 0;
  { The name comes second, in parentheses, and can have anything in it. }
  Text := ReadAll('stat');
  Parts := Copy(Text, RPos(')', Text) + 2, MaxInt).Split([' ']);
  Result := (Length(Parts) > 12) and (Parts[0] <> 'Z');
  if not Result then Exit;
  { Hundredths of a second in the program and in the system }
  Cpu := (StrToInt64Def(Parts[11], 0) + StrToInt64Def(Parts[12], 0)) / 100;
  Text := ReadAll('status');
  At := Pos('VmHWM:', Text);
  if At > 0 then
    Memory := StrToInt64Def(Trim(Copy(Text, At + 6, Pos('kB', Text, At) - At - 6)), 0) * 1024;
end;
{$else}
type
  { rusage_info_v0 }
  TUsageInfo = record
    Uuid: array[0..15] of Byte;
    UserTime, SystemTime, IdleWakeups, Interrupts, PageIns, Wired, Resident, Footprint, Started,
      Ended: QWord;
  end;
  TTimeBase = record
    Numerator, Denominator: Cardinal;
  end;

function proc_pid_rusage(Id, Flavor: cint; out Info: TUsageInfo): cint; cdecl; external 'c';
function mach_timebase_info(out Info: TTimeBase): cint; cdecl; external 'c';

function ProgramUsage(Id: Integer; out Cpu: Double; out Memory: Int64): Boolean;
var
  Info: TUsageInfo;
  Base: TTimeBase;
begin
  Cpu := 0;
  Memory := 0;
  Result := (proc_pid_rusage(Id, 0, Info) = 0) and (mach_timebase_info(Base) = 0);
  if not Result then Exit;
  { The times are in the unit of the clock of the processor. }
  Cpu := (Info.UserTime + Info.SystemTime) * (Base.Numerator / Base.Denominator) / 1e9;
  { As the activity monitor shows it }
  Memory := Info.Footprint;
end;
{$endif}

type
  { What a new program gets. The new process must not ask for memory, so all of it is made before. }
  TLaunch = record
    Parts, Variables: array of PChar;
    Directory: PChar;
    { Ends of pipes: what the program reads, writes, and writes for errors, and where the reason
      goes when it cannot start }
    Files: array[0..3] of cint;
  end;

{ A pipe whose ends are above those that the program will have }
procedure MakePipe(out ReadEnd, WriteEnd: cint);
var
  Pair: TFilDes;
  I, High: cint;
begin
  if fpPipe(Pair) <> 0 then RaiseLastOSError;
  for I := 0 to 1 do
    if Pair[I] < 4 then
    begin
      High := fpFcntl(Pair[I], F_DUPFD, 4);
      fpClose(Pair[I]);
      Pair[I] := High;
    end;
  for I := 0 to 1 do
    fpFcntl(Pair[I], F_SETFD, FD_CLOEXEC);
  ReadEnd := Pair[0];
  WriteEnd := Pair[1];
end;

{ In the new process. Only calls of the system are safe here, because another thread may have held a
  lock at the moment of the fork. }
procedure Become(const Launch: TLaunch);
var
  I, Reason: cint;
  Signals: TSigSet;
begin
  for I := 0 to 3 do
    fpDup2(Launch.Files[I], I);
  fpFcntl(3, F_SETFD, FD_CLOEXEC);
  { The other files belong to this program. One of them could be the pipe of somebody else, who would
    wait for its end. }
  {$ifdef LINUX}
  { close_range, since Linux 5.9 }
  if do_syscall(436, 4, TSysParam(High(Cardinal)), 0) <> 0 then
  {$endif}
    for I := 4 to 4095 do
      fpClose(I);
  fpSignal(SIGPIPE, SignalHandler(SIG_DFL));
  fpSigEmptySet(Signals);
  fpSigProcMask(SIG_SETMASK, @Signals, nil);
  if fpChDir(Launch.Directory) = 0 then
    fpExecve(Launch.Parts[0], @Launch.Parts[0], @Launch.Variables[0]);
  Reason := fpGetErrno;
  fpWrite(3, @Reason, SizeOf(Reason));
  fpExit(127);
end;

constructor TOtherProgram.Create(const Command: TStringArray; const Directory: string; const Env,
  Hidden: TStringArray);
var
  Launch: TLaunch;
  Lines: TStringArray;
  Line: string;
  I: Integer;
  Ends: array[0..3] of cint;
  Reason: cint;
  Found: TPid;
begin
  inherited Create;
  SetLength(Launch.Parts, Length(Command) + 1);
  for I := 0 to High(Command) do
    Launch.Parts[I] := PChar(Command[I]);
  Lines := NewEnvironment(Env, Hidden);
  SetLength(Launch.Variables, Length(Lines) + 1);
  for I := 0 to High(Lines) do
    Launch.Variables[I] := PChar(Lines[I]);
  Line := Directory;
  Launch.Directory := PChar(Line);
  for I := 0 to 3 do
  begin
    Ends[I] := -1;
    Launch.Files[I] := -1;
  end;
  try
    MakePipe(Launch.Files[0], Ends[0]);
    for I := 1 to 3 do
      MakePipe(Ends[I], Launch.Files[I]);
    Found := fpFork;
    if Found = 0 then
      Become(Launch);
    if Found < 0 then RaiseLastOSError;
    for I := 0 to 3 do
    begin
      fpClose(Launch.Files[I]);
      Launch.Files[I] := -1;
    end;
    { It closes when the other program has begun. }
    repeat
      I := fpRead(Ends[3], @Reason, SizeOf(Reason));
    until (I >= 0) or (fpGetErrno <> ESysEINTR);
    if I = SizeOf(Reason) then
    begin
      fpWaitPid(Found, nil, 0);
      raise Exception.Create(SysErrorMessage(Reason));
    end;
    fpClose(Ends[3]);
    Ends[3] := -1;
  except
    for I := 0 to 3 do
    begin
      if Ends[I] >= 0 then
        fpClose(Ends[I]);
      if Launch.Files[I] >= 0 then
        fpClose(Launch.Files[I]);
    end;
    raise;
  end;
  FHandle := Found;
  FId := Found;
  FInputPipe := Ends[0];
  FOutputPipe := Ends[1];
  FErrorPipe := Ends[2];
  for I := 0 to 2 do
    MakePipeQuick(Ends[I]);
end;

destructor TOtherProgram.Destroy;
begin
  if FHandle <> 0 then
  begin
    CloseInput;
    fpClose(FOutputPipe);
    fpClose(FErrorPipe);
  end;
  inherited Destroy;
end;

procedure TOtherProgram.CloseInput;
begin
  if FInputPipe <> THandle(-1) then
    fpClose(FInputPipe);
  FInputPipe := THandle(-1);
end;

function PollSockets(Items: PPollItem; Count, Timeout: Integer): Integer;
begin
  Result := fpPoll(Items, Count, Timeout);
end;

procedure KeepSocket(Handle: THandle);
begin
  fpFcntl(Handle, F_SETFD, FD_CLOEXEC);
end;

procedure SendAtOnce(Handle: THandle);
const
  { The same for Linux and macOS }
  NoDelay = 1;
var
  One: LongInt;
begin
  One := 1;
  fpSetSockOpt(Handle, IPPROTO_TCP, NoDelay, @One, SizeOf(One));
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

{ The name that the last part of an existing FileName really has, or '' }
function LongNameOf(const FileName: UnicodeString): UnicodeString;
var
  Size: DWORD;
  I: Integer;
begin
  Size := GetLongPathNameW(PWideChar(FileName), nil, 0);
  Result := '';
  if Size = 0 then Exit;
  SetLength(Result, Size);
  Size := GetLongPathNameW(PWideChar(FileName), PWideChar(Result), Size);
  if Size >= Length(Result) then
    Size := 0;
  SetLength(Result, Size);
  for I := Length(Result) downto 1 do
    if (Result[I] = '\') or (Result[I] = '/') then
      Exit(Copy(Result, I + 1, MaxInt));
end;

function IsShortName(const Root, Path: string): Boolean;
var
  Part, Name: string;
  Wide: UnicodeString;
begin
  Result := False;
  Name := Root;
  for Part in Path.Split(['/']) do
  begin
    Name := Name + '/' + Part;
    { Windows puts a ~ in every short name. A file can also be called so itself. }
    if Pos('~', Part) = 0 then Continue;
    Wide := UTF8Decode(Name);
    if GetFileAttributesW(PWideChar(Wide)) = INVALID_FILE_ATTRIBUTES then Exit;
    if UnicodeUpperCase(LongNameOf(Wide)) <> UnicodeUpperCase(UTF8Decode(Part)) then Exit(True);
  end;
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

function DuplicateFile(const Source, Target: string): Boolean;
begin
  Result := CopyOf(Source, Target);
end;

function FreeSpace(const Dir: string): Int64;
var
  Free, Total, All: ULARGE_INTEGER;
begin
  Result := -1;
  if GetDiskFreeSpaceExW(PWideChar(UTF8Decode(Dir)), @Free, @Total, @All) then
    Result := Free.QuadPart;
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

procedure LeaveNow(Code: Integer);
begin
  TerminateProcess(GetCurrentProcess, Code);
end;

procedure KillNow(const Text: ShortString);
var
  Count: DWORD;
begin
  Count := 0;
  WriteFile(GetStdHandle(STD_ERROR_HANDLE), Text[1], Length(Text), Count, nil);
  TerminateProcess(GetCurrentProcess, 1);
end;

{ One line, from which a program in C gets the same parts again }
function CommandLine(const Command: TStringArray): string;
var
  Part: string;
  C: Char;
  Slashes: Integer;
begin
  Result := '';
  for Part in Command do
  begin
    if Result <> '' then
      Result := Result + ' ';
    Result := Result + '"';
    Slashes := 0;
    for C in Part do
    begin
      { Backslashes only mean something before a quote. }
      if C = '"' then
        Result := Result + StringOfChar('\', Slashes + 1);
      if C = '\' then
        Inc(Slashes)
      else
        Slashes := 0;
      Result := Result + C;
    end;
    Result := Result + StringOfChar('\', Slashes) + '"';
  end;
end;

procedure IgnoreBrokenPipes;
begin
end;

procedure MakePipeQuick(Handle: THandle);
var
  Mode: DWORD;
begin
  Mode := PIPE_NOWAIT;
  SetNamedPipeHandleState(Handle, Mode, nil, nil);
end;

function ReadPipe(Handle: THandle; out Data; Count: Integer): Integer;
var
  Waiting: DWORD;
begin
  if not PeekNamedPipe(Handle, nil, 0, nil, @Waiting, nil) then Exit(-1);
  if Waiting = 0 then Exit(0);
  if Waiting < DWORD(Count) then
    Count := Waiting;
  Result := FileRead(Handle, Data, Count);
  if Result = 0 then
    Result := -1;
end;

function WritePipe(Handle: THandle; const Data; Count: Integer): Integer;
var
  Written: DWORD;
begin
  { A full pipe takes nothing at all when not everything fits. }
  if Count > 512 then
    Count := 512;
  Written := 0;
  if WriteFile(Handle, Data, Count, Written, nil) then
    Result := Written
  else
    Result := -1;
end;

procedure WaitForPipes(const Readers: array of THandle; Writer: THandle; Milliseconds: Integer);
var
  Handle: THandle;
  Waiting: DWORD;
  Start: QWord;
begin
  { Windows cannot wait for such pipes. }
  Start := GetTickCount64;
  repeat
    for Handle in Readers do
      if (Handle <> THandle(-1)) and (not PeekNamedPipe(Handle, nil, 0, nil, @Waiting, nil) or
        (Waiting > 0)) then Exit;
    Sleep(5);
  until (Writer <> THandle(-1)) or (GetTickCount64 - Start >= QWord(Milliseconds));
end;

function ProgramHasEnded(Handle: THandle; out ExitCode: Integer): Boolean;
var
  Code: DWORD;
begin
  Result := WaitForSingleObject(Handle, 0) <> WAIT_TIMEOUT;
  Code := 0;
  if Result then
    GetExitCodeProcess(Handle, Code);
  ExitCode := Integer(Code);
end;

procedure EndProgram(Handle: THandle; Force: Boolean);
begin
  TerminateProcess(Handle, 1);
end;

type
  { PROCESS_MEMORY_COUNTERS }
  TMemoryCounters = record
    Size, PageFaults: DWORD;
    PeakWorkingSet, WorkingSet, PeakPagedPool, PagedPool, PeakNonPagedPool, NonPagedPool, PageFile,
      PeakPageFile: PtrUInt;
  end;

function K32GetProcessMemoryInfo(Handle: THandle; out Info: TMemoryCounters; Size: DWORD): BOOL;
  stdcall; external 'kernel32.dll';

function ProgramUsage(Id: Integer; out Cpu: Double; out Memory: Int64): Boolean;
const
  PROCESS_QUERY_LIMITED_INFORMATION = $1000;
  STILL_ACTIVE = 259;
var
  Handle: THandle;
  Created, Ended, InSystem, InProgram: Windows.TFileTime;
  Info: TMemoryCounters;
  Code: DWORD;
begin
  Cpu := 0;
  Memory := 0;
  Handle := OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, False, DWORD(Id));
  if Handle = 0 then Exit(False);
  Result := GetExitCodeProcess(Handle, Code) and (Code = STILL_ACTIVE) and
    GetProcessTimes(Handle, Created, Ended, InSystem, InProgram) and
    K32GetProcessMemoryInfo(Handle, Info, SizeOf(Info));
  CloseHandle(Handle);
  if not Result then Exit;
  { In units of 100 nanoseconds }
  Cpu := (Int64(InSystem) + Int64(InProgram)) / 1e7;
  Memory := Info.PeakWorkingSet;
end;

constructor TOtherProgram.Create(const Command: TStringArray; const Directory: string; const Env,
  Hidden: TStringArray);
var
  Child: TProcess;
  Line: string;
begin
  inherited Create;
  Child := TProcess.Create(nil);
  FProcess := Child;
  Child.ApplicationName := UTF8Decode(Command[0]);
  Child.CommandLine := UTF8Decode(CommandLine(Command));
  Child.CurrentDirectory := UTF8Decode(Directory);
  for Line in NewEnvironment(Env, Hidden) do
    Child.Environment.Add(UTF8Decode(Line));
  Child.PipeBufferSize := 65536;
  Child.Options := [poUsePipes, poNoConsole];
  Child.Execute;
  FHandle := Child.Handle;
  FId := Child.ProcessID;
  FInputPipe := Child.Input.Handle;
  FOutputPipe := Child.Output.Handle;
  FErrorPipe := Child.Stderr.Handle;
  MakePipeQuick(FInputPipe);
end;

destructor TOtherProgram.Destroy;
begin
  FProcess.Free;
  inherited Destroy;
end;

procedure TOtherProgram.CloseInput;
begin
  TProcess(FProcess).CloseInput;
end;

function PollSockets(Items: PPollItem; Count, Timeout: Integer): Integer;
begin
  Result := WSAPoll(Items, Count, Timeout);
end;

procedure KeepSocket(Handle: THandle);
begin
  SetHandleInformation(Handle, HANDLE_FLAG_INHERIT, 0);
end;

procedure SendAtOnce(Handle: THandle);
var
  One: LongInt;
begin
  One := 1;
  setsockopt(Handle, IPPROTO_TCP, TCP_NODELAY, PAnsiChar(@One), SizeOf(One));
end;

{ Windows has no pair of sockets, so two of them connect inside of this computer. }
function MakeSocketPair(out ReadEnd, WriteEnd: THandle): Boolean;
var
  Listener: TSocket;
  Address, Other: TSockAddrIn;
  Size: LongInt;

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
    SendAtOnce(WriteEnd);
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
