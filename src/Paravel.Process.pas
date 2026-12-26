{ Other programs. The parts of a command are a list, and no shell reads them, so nothing in them
  has a meaning of its own:

    Answer := Process.Path(Dir).Timeout(120).Run(['git', 'log', '-1', '--format=%H']);
    Commit := Trim(Answer.Throw.Output);

  Run waits for the end. Start does not, and one can talk with the program:

    Child := Process.Timeout(0).Start(['bin/import']);
    Child.Write(Orders + #10);
    while Child.ReadLine(Line) do
      ShowProgress(Line);
    Child.Wait.Throw;

  A program gets the environment of this one, but not the values from .env. Tests say what comes
  back instead of starting anything:

    Process.Fake('git *', 'a1b2c3'); }
unit Paravel.Process;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support;

type
  { The program could not start, or Throw found an error }
  EProcessFailed = class(EParavel)
  private
    FExitCode: Integer;
  public
    { -1 when it did not start }
    property ExitCode: Integer read FExitCode;
  end;

  { It has taken too long, or it was silent for too long, and was stopped. }
  EProcessTimeout = class(EParavel);

  { Part of what the program writes }
  TProcessReceiver = procedure(const Part: string; IsError: Boolean) of object;

  IProcessResult = interface
    { 0 means that all went well. On macOS and Linux, it is 128 and the number of the signal when a
      signal has ended the program. }
    function ExitCode: Integer;
    function Successful: Boolean;
    function Failed: Boolean;
    function Output: string;
    function ErrorOutput: string;
    { Raises EProcessFailed unless all went well }
    function Throw: IProcessResult;
  end;

  { A program that runs. When nobody holds the interface any more, the program is stopped. What it
    reads and writes only moves while one of these functions is called. All of them can raise
    EProcessTimeout. }
  IRunningProcess = interface
    { The number that the system gave to it }
    function Id: Integer;
    function Running: Boolean;
    { For its input. Does not wait until the program has read it }
    function Write(const Text: string): IRunningProcess;
    { The program sees the end of its input. }
    procedure CloseInput;
    { The next line of its output, without the end of the line. Waits so many milliseconds for it,
      or without a limit for -1. False when there is none, and also after the last one. }
    function ReadLine(out Line: string; Milliseconds: Integer = -1): Boolean;
    { Closes its input and waits for the end. Output is what ReadLine has not taken. }
    function Wait: IProcessResult;
    { Asks it to end, and ends it by force after so many seconds. Windows always uses force. }
    function Stop(Seconds: Double = 10): IProcessResult;
  end;

  IProcessRequest = interface
    { Where the program starts. Without this it is the directory of the project. }
    function Path(const Directory: string): IProcessRequest;
    { Seconds until it is stopped, 60 without this. 0 for no limit }
    function Timeout(Seconds: Double): IProcessRequest;
    { Seconds without any output until it is stopped }
    function IdleTimeout(Seconds: Double): IProcessRequest;
    function WithEnv(const Name, Value: string): IProcessRequest;
    { The program does not see this variable. }
    function WithoutEnv(const Name: string): IProcessRequest;
    { What it reads. Without this, Run gives it an empty input. }
    function Input(const Text: string): IProcessRequest;
    { Gets the output while it comes. It is in the result as well. }
    function Receive(Receiver: TProcessReceiver): IProcessRequest;
    { A program is stopped and EProcessFailed is raised when more than this has to be kept. What
      ReadLine has taken does not count. }
    function MaxOutput(Bytes: Int64): IProcessRequest;
    { The first part is the program, with a path or from PATH. }
    function Run(const Command: array of string): IProcessResult;
    function Start(const Command: array of string): IRunningProcess;
  end;

  Process = class
  public
    class function Request: IProcessRequest; static;
    class function Path(const Directory: string): IProcessRequest; static;
    class function Timeout(Seconds: Double): IProcessRequest; static;
    class function IdleTimeout(Seconds: Double): IProcessRequest; static;
    class function WithEnv(const Name, Value: string): IProcessRequest; static;
    class function WithoutEnv(const Name: string): IProcessRequest; static;
    class function Input(const Text: string): IProcessRequest; static;
    class function Receive(Receiver: TProcessReceiver): IProcessRequest; static;
    class function MaxOutput(Bytes: Int64): IProcessRequest; static;
    class function Run(const Command: array of string): IProcessResult; static;
    class function Start(const Command: array of string): IRunningProcess; static;

    { For tests: every program ends at once with 0 and writes nothing. }
    class procedure Fake; overload; static;
    { Pattern is for the parts of the command with spaces between them, and can have * for any text.
      Several answers for one pattern come one after the other, and the last one stays. }
    class procedure Fake(const Pattern, Output: string; ExitCode: Integer = 0;
      const ErrorOutput: string = ''); overload; static;
    { What was started since Fake: maps with command, path, input and env. A variable of
      WithoutEnv is null. }
    class function Recorded: TData; static;
    { Real programs again }
    class procedure StopFaking; static;
  end;

implementation

uses
  {$ifdef UNIX}BaseUnix, {$endif}Math, Paravel.Platform;

const
  NoHandle = THandle(-1);

type
  TProcessResult = class(TInterfacedObject, IProcessResult)
  private
    FProgram, FOutput, FErrorOutput: string;
    FExitCode: Integer;
  public
    function ExitCode: Integer;
    function Successful: Boolean;
    function Failed: Boolean;
    function Output: string;
    function ErrorOutput: string;
    function Throw: IProcessResult;
  end;

  TProcessRequest = class(TInterfacedObject, IProcessRequest)
  private
    FPath, FInput: string;
    FTimeout, FIdleTimeout: Double;
    FMaxOutput: Int64;
    { Names and values in turn, and the names of WithoutEnv }
    FEnv, FHidden: TStringArray;
    FReceiver: TProcessReceiver;
  public
    constructor Create;
    function Path(const Directory: string): IProcessRequest;
    function Timeout(Seconds: Double): IProcessRequest;
    function IdleTimeout(Seconds: Double): IProcessRequest;
    function WithEnv(const Name, Value: string): IProcessRequest;
    function WithoutEnv(const Name: string): IProcessRequest;
    function Input(const Text: string): IProcessRequest;
    function Receive(Receiver: TProcessReceiver): IProcessRequest;
    function MaxOutput(Bytes: Int64): IProcessRequest;
    function Run(const Command: array of string): IProcessResult;
    function Start(const Command: array of string): IRunningProcess;
  end;

  TRunningProcess = class(TInterfacedObject, IRunningProcess)
  private
    FChild: TOtherProgram;
    FProgram: string;
    FReceiver: TProcessReceiver;
    FTimeout, FIdleTimeout: Double;
    FMaxOutput: Int64;
    FBegin, FLastOutput: QWord;
    { What goes to the program. FSent bytes of it have gone. }
    FInput: string;
    FSent: Integer;
    FInputEnds, FStopping: Boolean;
    { Ends of the pipes, or NoHandle }
    FInputPipe, FOutputPipe, FErrorPipe: THandle;
    { Output starts at FTaken + 1, and there is no end of a line before FSeen + 1. }
    FOutput, FErrorOutput: string;
    FTaken, FSeen: Integer;
    FEnded: Boolean;
    FExitCode: Integer;
    procedure Launch(Request: TProcessRequest; const Command: TStringArray);
    procedure Send;
    function ReadFrom(var Pipe: THandle; IsError: Boolean): Boolean;
    procedure Move(Milliseconds: Integer);
    procedure CheckLimits;
    procedure Kill(Seconds: Double);
    function MakeResult: IProcessResult;
  public
    constructor Create(Request: TProcessRequest; const Command: TStringArray);
    destructor Destroy; override;
    function Id: Integer;
    function Running: Boolean;
    function Write(const Text: string): IRunningProcess;
    procedure CloseInput;
    function ReadLine(out Line: string; Milliseconds: Integer = -1): Boolean;
    function Wait: IProcessResult;
    function Stop(Seconds: Double = 10): IProcessResult;
  end;

  TFakeAnswer = record
    Pattern, Output, ErrorOutput: string;
    ExitCode: Integer;
  end;

var
  Lock: TRTLCriticalSection;
  Faking: Boolean = False;
  Fakes: array of TFakeAnswer;
  { As JSON, because several threads may write }
  Started: TStringArray;

{ Returns False when nothing is faked }
function FakeAnswer(Request: TProcessRequest; const Command: TStringArray;
  out Answer: TFakeAnswer): Boolean;
var
  I, Last: Integer;
  Data, Parts, Env: TData;
  Line: string;
begin
  EnterCriticalSection(Lock);
  try
    if not Faking then Exit(False);
    Result := True;
    Parts := TData.List;
    Line := '';
    for I := 0 to High(Command) do
    begin
      Parts.Add(Command[I]);
      if I > 0 then
        Line := Line + ' ';
      Line := Line + Command[I];
    end;
    Env := TData.Map;
    for I := 0 to Length(Request.FEnv) div 2 - 1 do
      Env[Request.FEnv[I * 2]] := Request.FEnv[I * 2 + 1];
    for I := 0 to High(Request.FHidden) do
      Env[Request.FHidden[I]] := TData.Null;
    Data := TData.Map;
    Data['command'] := Parts;
    Data['path'] := Request.FPath;
    Data['input'] := Request.FInput;
    Data['env'] := Env;
    SetLength(Started, Length(Started) + 1);
    Started[High(Started)] := ToJson(Data);
    for I := 0 to High(Fakes) do
    begin
      if not MatchesPattern(Fakes[I].Pattern, Line) then Continue;
      Answer := Fakes[I];
      { The last one for a pattern stays. }
      Last := High(Fakes);
      while Fakes[Last].Pattern <> Answer.Pattern do
        Dec(Last);
      if Last > I then
        System.Delete(Fakes, I, 1);
      Exit;
    end;
    raise EParavel.CreateFmt('Process.Fake has no answer for %s.', [Line]);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

function Failure(const Text: string; ExitCode: Integer): EProcessFailed;
begin
  Result := EProcessFailed.Create(Text);
  Result.FExitCode := ExitCode;
end;

{ The file of a program. A name without a directory is only looked for in PATH, and not in the
  current directory. }
function FindProgram(const Name, Directory: string): string;
var
  Place: string;
begin
  Result := '';
  if (Pos('/', Name) > 0) {$ifdef WINDOWS}or (Pos('\', Name) > 0){$endif} then
  begin
    Result := Name;
    if not IsFullPath(Name) then
      Result := IncludeTrailingPathDelimiter(Directory) + Name;
    {$ifdef WINDOWS}
    if not FileExists(UTF8Decode(Result)) then
      Result := Result + '.exe';
    {$endif}
    if not FileExists(UTF8Decode(Result)) then
      Result := '';
  end
  else if Name <> '' then
    for Place in SplitText(EnvironmentValue('PATH'), PathSeparator) do
      if IsFullPath(Place) then
      begin
        Result := IncludeTrailingPathDelimiter(Place) + Name;
        {$ifdef UNIX}
        if FileExists(Result) and (fpAccess(Result, X_OK) = 0) then Break;
        {$else}
        if FileExists(UTF8Decode(Result)) and (ExtractFileExt(Result) <> '') then Break;
        Result := Result + '.exe';
        if FileExists(UTF8Decode(Result)) then Break;
        {$endif}
        Result := '';
      end;
  if Result = '' then
    raise Failure(Format('There is no program "%s".', [Name]), -1);
  {$ifdef WINDOWS}
  { Its shell would read the arguments once more. }
  if SameText(ExtractFileExt(Result), '.bat') or SameText(ExtractFileExt(Result), '.cmd') then
    raise Failure(Format('"%s" is not a program. Start cmd.exe with it.', [Name]), -1);
  {$endif}
end;

{ TProcessResult }

function TProcessResult.ExitCode: Integer;
begin
  Result := FExitCode;
end;

function TProcessResult.Successful: Boolean;
begin
  Result := FExitCode = 0;
end;

function TProcessResult.Failed: Boolean;
begin
  Result := FExitCode <> 0;
end;

function TProcessResult.Output: string;
begin
  Result := FOutput;
end;

function TProcessResult.ErrorOutput: string;
begin
  Result := FErrorOutput;
end;

function TProcessResult.Throw: IProcessResult;
var
  Text: string;
begin
  if Failed then
  begin
    { Its arguments are not in the text, because one of them could be secret. }
    Text := Trim(FErrorOutput);
    if Text = '' then
      Text := Trim(FOutput);
    raise Failure(Trim(Format('%s has ended with %d. %s', [FProgram, FExitCode,
      CharCopy(Text, 1, 1000)])), FExitCode);
  end;
  Result := Self;
end;

{ TProcessRequest }

constructor TProcessRequest.Create;
begin
  FPath := BasePath('');
  FTimeout := 60;
end;

function TProcessRequest.Path(const Directory: string): IProcessRequest;
begin
  FPath := Directory;
  if not IsFullPath(Directory) then
    FPath := BasePath(Directory);
  Result := Self;
end;

function TProcessRequest.Timeout(Seconds: Double): IProcessRequest;
begin
  FTimeout := Seconds;
  Result := Self;
end;

function TProcessRequest.IdleTimeout(Seconds: Double): IProcessRequest;
begin
  FIdleTimeout := Seconds;
  Result := Self;
end;

function TProcessRequest.WithEnv(const Name, Value: string): IProcessRequest;
begin
  FEnv := Concat(FEnv, [Name, Value]);
  Result := Self;
end;

function TProcessRequest.WithoutEnv(const Name: string): IProcessRequest;
begin
  FHidden := Concat(FHidden, [Name]);
  Result := Self;
end;

function TProcessRequest.Input(const Text: string): IProcessRequest;
begin
  FInput := Text;
  Result := Self;
end;

function TProcessRequest.Receive(Receiver: TProcessReceiver): IProcessRequest;
begin
  FReceiver := Receiver;
  Result := Self;
end;

function TProcessRequest.MaxOutput(Bytes: Int64): IProcessRequest;
begin
  FMaxOutput := Bytes;
  Result := Self;
end;

function TProcessRequest.Run(const Command: array of string): IProcessResult;
begin
  Result := Start(Command).Wait;
end;

function TProcessRequest.Start(const Command: array of string): IRunningProcess;
var
  Parts: TStringArray;
  I: Integer;
begin
  SetLength(Parts, Length(Command));
  for I := 0 to High(Command) do
    Parts[I] := Command[I];
  if Parts = nil then
    raise EParavel.Create('A process needs a command.');
  for I := 0 to High(Parts) do
    if Pos(#0, Parts[I]) > 0 then
      raise EParavel.Create('A part of a command cannot have a zero byte.');
  Result := TRunningProcess.Create(Self, Parts);
end;

{ TRunningProcess }

constructor TRunningProcess.Create(Request: TProcessRequest; const Command: TStringArray);
var
  Answer: TFakeAnswer;
begin
  FProgram := ExtractFileName(Command[0]);
  FReceiver := Request.FReceiver;
  FTimeout := Request.FTimeout;
  FIdleTimeout := Request.FIdleTimeout;
  FMaxOutput := Request.FMaxOutput;
  FInput := Request.FInput;
  FInputPipe := NoHandle;
  FOutputPipe := NoHandle;
  FErrorPipe := NoHandle;
  FBegin := GetTickCount64;
  FLastOutput := FBegin;
  if FakeAnswer(Request, Command, Answer) then
  begin
    FEnded := True;
    FExitCode := Answer.ExitCode;
    FOutput := Answer.Output;
    FErrorOutput := Answer.ErrorOutput;
    if Assigned(FReceiver) and (FOutput <> '') then
      FReceiver(FOutput, False);
    if Assigned(FReceiver) and (FErrorOutput <> '') then
      FReceiver(FErrorOutput, True);
  end
  else
    Launch(Request, Command);
end;

destructor TRunningProcess.Destroy;
begin
  FReceiver := nil;
  if (FChild <> nil) and not FEnded then
    Kill(1);
  FChild.Free;
  inherited Destroy;
end;

procedure TRunningProcess.Launch(Request: TProcessRequest; const Command: TStringArray);
var
  Parts: TStringArray;
begin
  if not DirectoryExists({$ifdef WINDOWS}UTF8Decode{$endif}(Request.FPath)) then
    raise Failure(Format('There is no directory %s for a process.', [Request.FPath]), -1);
  Parts := Copy(Command);
  Parts[0] := FindProgram(Command[0], Request.FPath);
  IgnoreBrokenPipes;
  try
    FChild := TOtherProgram.Create(Parts, Request.FPath, Request.FEnv, Request.FHidden);
  except
    on E: Exception do
      raise Failure(Format('%s did not start. %s', [FProgram, E.Message]), -1);
  end;
  FInputPipe := FChild.InputPipe;
  FOutputPipe := FChild.OutputPipe;
  FErrorPipe := FChild.ErrorPipe;
  Send;
end;

{ What the pipe takes now }
procedure TRunningProcess.Send;
var
  Count: Integer;
begin
  Count := 0;
  while (FInputPipe <> NoHandle) and (FSent < Length(FInput)) do
  begin
    Count := WritePipe(FInputPipe, FInput[FSent + 1], Min(Length(FInput) - FSent, 65536));
    if Count <= 0 then Break;
    Inc(FSent, Count);
  end;
  { A program need not read everything. }
  if (Count < 0) or (FInputPipe = NoHandle) then
    FSent := Length(FInput);
  if FSent < Length(FInput) then Exit;
  FInput := '';
  FSent := 0;
  if (FInputPipe <> NoHandle) and ((Count < 0) or FInputEnds) then
  begin
    FInputPipe := NoHandle;
    FChild.CloseInput;
  end;
end;

{ False when there is nothing at the moment }
function TRunningProcess.ReadFrom(var Pipe: THandle; IsError: Boolean): Boolean;
var
  Part: string;
  Count: Integer;
begin
  if Pipe = NoHandle then Exit(False);
  SetLength(Part, 65536);
  Count := ReadPipe(Pipe, Part[1], Length(Part));
  Result := Count > 0;
  if Count < 0 then
    Pipe := NoHandle;
  if not Result then Exit;
  SetLength(Part, Count);
  FLastOutput := GetTickCount64;
  if IsError then
    FErrorOutput := FErrorOutput + Part
  else
    FOutput := FOutput + Part;
  if Assigned(FReceiver) then
    FReceiver(Part, IsError);
  if (FMaxOutput > 0) and (Length(FOutput) - FTaken + Length(FErrorOutput) > FMaxOutput) then
  begin
    if FStopping then
    begin
      { Only its end matters now. }
      SetLength(FErrorOutput, 0);
      SetLength(FOutput, FTaken);
      Exit;
    end;
    Kill(0);
    raise Failure(Format('%s has written more than %d bytes.', [FProgram, FMaxOutput]), FExitCode);
  end;
end;

{ Reads and writes what is possible, and waits for a while when nothing is }
procedure TRunningProcess.Move(Milliseconds: Integer);
var
  Writer: THandle;
  Ended, Any: Boolean;
begin
  if FEnded then Exit;
  { First this question, and then the pipes: they hold all that the program has written. }
  Ended := ProgramHasEnded(FChild.Handle, FExitCode);
  Send;
  Any := ReadFrom(FOutputPipe, False);
  if ReadFrom(FErrorPipe, True) then
    Any := True;
  if Ended then
  begin
    FEnded := True;
    { A program that it has started may still have the pipes, so their end may never come. }
    while ReadFrom(FOutputPipe, False) or ReadFrom(FErrorPipe, True) do;
    FInputPipe := NoHandle;
    Exit;
  end;
  CheckLimits;
  if Any or (Milliseconds <= 0) then Exit;
  Writer := NoHandle;
  if FSent < Length(FInput) then
    Writer := FInputPipe;
  if (FOutputPipe = NoHandle) and (FErrorPipe = NoHandle) and (Writer = NoHandle) then
    Sleep(Min(Milliseconds, 10))
  else
    { Not for long, because the end of the program may show nowhere }
    WaitForPipes([FOutputPipe, FErrorPipe], Writer, Min(Milliseconds, 50));
end;

procedure TRunningProcess.CheckLimits;
var
  Time: QWord;
begin
  if FStopping then Exit;
  Time := GetTickCount64;
  if (FTimeout > 0) and (Time - FBegin > FTimeout * 1000) then
  begin
    Kill(2);
    raise EProcessTimeout.CreateFmt('%s has taken more than %s seconds.', [FProgram,
      FormatFloat('0.###', FTimeout, PlainFormat)]);
  end;
  if (FIdleTimeout > 0) and (Time - FLastOutput > FIdleTimeout * 1000) then
  begin
    Kill(2);
    raise EProcessTimeout.CreateFmt('%s has written nothing for %s seconds.', [FProgram,
      FormatFloat('0.###', FIdleTimeout, PlainFormat)]);
  end;
end;

{ Its limits do not count any more. }
procedure TRunningProcess.Kill(Seconds: Double);
var
  Start: QWord;
begin
  FStopping := True;
  if FEnded or (FChild = nil) then Exit;
  Start := GetTickCount64;
  EndProgram(FChild.Handle, Seconds <= 0);
  while not FEnded and (GetTickCount64 - Start < Seconds * 1000) do
    Move(20);
  if FEnded then Exit;
  EndProgram(FChild.Handle, True);
  while not FEnded do
    Move(20);
end;

function TRunningProcess.MakeResult: IProcessResult;
var
  Answer: TProcessResult;
begin
  Answer := TProcessResult.Create;
  Result := Answer;
  Answer.FProgram := FProgram;
  Answer.FExitCode := FExitCode;
  Answer.FOutput := Copy(FOutput, FTaken + 1, MaxInt);
  Answer.FErrorOutput := FErrorOutput;
end;

function TRunningProcess.Id: Integer;
begin
  Result := 0;
  if FChild <> nil then
    Result := FChild.Id;
end;

function TRunningProcess.Running: Boolean;
begin
  Move(0);
  Result := not FEnded;
end;

function TRunningProcess.Write(const Text: string): IRunningProcess;
begin
  if FInputEnds then
    raise EParavel.Create('The input of the process is closed.');
  Result := Self;
  if FEnded then Exit;
  FInput := FInput + Text;
  Move(0);
end;

procedure TRunningProcess.CloseInput;
begin
  FInputEnds := True;
  Move(0);
end;

function TRunningProcess.ReadLine(out Line: string; Milliseconds: Integer): Boolean;
var
  I: Integer;
  Start: QWord;
  Rest: Int64;
begin
  Start := GetTickCount64;
  Line := '';
  repeat
    if FSeen < FTaken then
      FSeen := FTaken;
    I := Pos(#10, FOutput, FSeen + 1);
    if (I = 0) and FEnded and (Length(FOutput) > FTaken) then
      { The last line need not have an end. }
      I := Length(FOutput) + 1;
    if I > 0 then
    begin
      Line := Copy(FOutput, FTaken + 1, I - FTaken - 1);
      if EndsWith(#13, Line) then
        SetLength(Line, Length(Line) - 1);
      FTaken := Min(I, Length(FOutput));
      { Not for each line, because the rest has to move }
      if (FTaken = Length(FOutput)) or (FTaken > 65536) and (FTaken > Length(FOutput) div 2) then
      begin
        Delete(FOutput, 1, FTaken);
        FTaken := 0;
        FSeen := 0;
      end;
      Exit(True);
    end;
    FSeen := Length(FOutput);
    if FEnded then Exit(False);
    Rest := 50;
    if Milliseconds >= 0 then
    begin
      Rest := Milliseconds - Int64(GetTickCount64 - Start);
      if (Rest <= 0) and (Milliseconds > 0) then Exit(False);
    end;
    Move(Max(Rest, 0));
    if (Milliseconds = 0) and (Pos(#10, FOutput, FSeen + 1) = 0) and not FEnded then Exit(False);
  until False;
end;

function TRunningProcess.Wait: IProcessResult;
begin
  FInputEnds := True;
  while not FEnded do
    Move(50);
  Result := MakeResult;
end;

function TRunningProcess.Stop(Seconds: Double): IProcessResult;
begin
  Kill(Seconds);
  Result := MakeResult;
end;

{ Process }

class function Process.Request: IProcessRequest;
begin
  Result := TProcessRequest.Create;
end;

class function Process.Path(const Directory: string): IProcessRequest;
begin
  Result := Request.Path(Directory);
end;

class function Process.Timeout(Seconds: Double): IProcessRequest;
begin
  Result := Request.Timeout(Seconds);
end;

class function Process.IdleTimeout(Seconds: Double): IProcessRequest;
begin
  Result := Request.IdleTimeout(Seconds);
end;

class function Process.WithEnv(const Name, Value: string): IProcessRequest;
begin
  Result := Request.WithEnv(Name, Value);
end;

class function Process.WithoutEnv(const Name: string): IProcessRequest;
begin
  Result := Request.WithoutEnv(Name);
end;

class function Process.Input(const Text: string): IProcessRequest;
begin
  Result := Request.Input(Text);
end;

class function Process.Receive(Receiver: TProcessReceiver): IProcessRequest;
begin
  Result := Request.Receive(Receiver);
end;

class function Process.MaxOutput(Bytes: Int64): IProcessRequest;
begin
  Result := Request.MaxOutput(Bytes);
end;

class function Process.Run(const Command: array of string): IProcessResult;
begin
  Result := Request.Run(Command);
end;

class function Process.Start(const Command: array of string): IRunningProcess;
begin
  Result := Request.Start(Command);
end;

class procedure Process.Fake;
begin
  Fake('*', '');
end;

class procedure Process.Fake(const Pattern, Output: string; ExitCode: Integer;
  const ErrorOutput: string);
begin
  EnterCriticalSection(Lock);
  try
    Faking := True;
    SetLength(Fakes, Length(Fakes) + 1);
    Fakes[High(Fakes)].Pattern := Pattern;
    Fakes[High(Fakes)].Output := Output;
    Fakes[High(Fakes)].ErrorOutput := ErrorOutput;
    Fakes[High(Fakes)].ExitCode := ExitCode;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

class function Process.Recorded: TData;
var
  I: Integer;
begin
  Result := TData.List;
  EnterCriticalSection(Lock);
  try
    for I := 0 to High(Started) do
      Result.Add(ParseJson(Started[I]));
  finally
    LeaveCriticalSection(Lock);
  end;
end;

class procedure Process.StopFaking;
begin
  EnterCriticalSection(Lock);
  try
    Faking := False;
    Fakes := nil;
    Started := nil;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

initialization
  InitCriticalSection(Lock);
end.
