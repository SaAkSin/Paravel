{ Tests of other programs. The other program is this one, with --helper. }
unit ProcessTests;

{$mode delphi}{$H+}

interface

procedure TestProcess;
{ What the tests start: ParamStr(2) says what to do }
procedure HelpProcess;

implementation

uses
  {$ifdef UNIX}BaseUnix, {$else}Windows, ShellApi, {$endif}SysUtils, Classes, Testing, Paravel.Support, Paravel.Platform,
  Paravel.Process;

type
  TListener = class
    Text, Errors: string;
    procedure Hear(const Part: string; IsError: Boolean);
  end;

  { Runs a program that reads its input to the end }
  TRunner = class(TThread)
  protected
    procedure Execute; override;
  public
    Error: string;
  end;

procedure Print(Handle: THandle; const Text: string);
begin
  if Text <> '' then
    FileWrite(Handle, Text[1], Length(Text));
end;

procedure PrintOut(const Text: string);
begin
  Print(StdOutputHandle, Text);
end;

{ The input to its end }
function ReadInput: string;
var
  Part: string;
  Count: Integer;
begin
  Result := '';
  repeat
    SetLength(Part, 65536);
    Count := FileRead(StdInputHandle, Part[1], Length(Part));
    if Count > 0 then
      Result := Result + Copy(Part, 1, Count);
  until Count <= 0;
end;

{ All after the second one }
procedure PrintArguments;
var
  I: Integer;
  {$ifdef WINDOWS}
  Parts: PPWideChar;
  Count: Integer;
  {$endif}
begin
  {$ifdef UNIX}
  for I := 3 to ParamCount do
    PrintOut('[' + ParamStr(I) + ']');
  {$else}
  { ParamStr does not know the rules of C. }
  Parts := CommandLineToArgvW(GetCommandLineW, @Count);
  for I := 3 to Count - 1 do
    PrintOut('[' + UTF8Encode(UnicodeString(Parts[I])) + ']');
  {$endif}
end;

{$ifdef UNIX}
procedure Ignore(Number: cint); cdecl;
begin
end;
{$endif}

procedure HelpProcess;
var
  What, Line: string;
  I: Integer;
  {$ifdef UNIX}
  Action: SigActionRec;
  {$endif}
begin
  What := ParamStr(2);
  if What = 'echo' then
    PrintOut(ReadInput)
  else if What = 'args' then
    PrintArguments
  else if What = 'where' then
    PrintOut(GetCurrentDir)
  else if What = 'env' then
    PrintOut(EnvironmentValue('PARAVEL_A') + ',' + EnvironmentValue('PARAVEL_B') + ',' +
      BoolToStr(EnvironmentValue('PATH') <> '', 'path', 'no path'))
  else if What = 'fail' then
  begin
    PrintOut('half');
    Print(StdErrorHandle, 'It is wrong.'#10);
    Halt(7);
  end
  else if What = 'talk' then
  begin
    PrintOut('ready'#13#10);
    while not Eof(Input) do
    begin
      ReadLn(Line);
      PrintOut('heard ' + Line + #10);
    end;
    PrintOut('bye');
  end
  else if What = 'flood' then
    while True do
      PrintOut(StringOfChar('x', 10000))
  else if What = 'lines' then
    for I := 1 to 100000 do
      PrintOut('line ' + IntToStr(I) + #10)
  else if What = 'stay' then
  begin
    PrintOut('up'#10);
    Sleep(30000);
  end
  {$ifdef UNIX}
  else if What = 'stubborn' then
  begin
    fpSignal(SIGTERM, Ignore);
    PrintOut('up'#10);
    for I := 1 to 300 do
      Sleep(100);
  end
  else if What = 'die' then
    fpKill(fpGetPid, SIGABRT)
  else if What = 'files' then
  begin
    { Those that are open, and what happens at a broken pipe }
    for I := 0 to 200 do
      if fpFcntl(I, F_GETFD) >= 0 then
        PrintOut(IntToStr(I) + ' ');
    fpSigAction(SIGPIPE, nil, @Action);
    PrintOut(BoolToStr(PPtrUInt(@Action)^ = SIG_DFL, 'default', 'ignored'));
  end
  else if What = 'leave' then
  begin
    { Somebody else keeps the pipes. }
    if fpFork = 0 then
    begin
      Sleep(3000);
      fpExit(0);
    end;
    PrintOut('gone');
  end
  {$endif};
end;

procedure TListener.Hear(const Part: string; IsError: Boolean);
begin
  if IsError then
    Errors := Errors + Part
  else
    Text := Text + Part;
end;

procedure TRunner.Execute;
var
  I: Integer;
begin
  try
    for I := 1 to 10 do
      if Process.Timeout(20).Input('abc').Run([ProgramFile, '--helper', 'echo']).Output <> 'abc' then
        Error := 'another output';
  except
    on E: Exception do Error := E.Message;
  end;
end;

procedure TestRuns;
var
  Big, Text: string;
  Answer: IProcessResult;
  Listener: TListener;
  I: Integer;
begin
  Answer := Process.Input('one'#10'two').Run([ProgramFile, '--helper', 'echo']);
  CheckEquals('one'#10'two', Answer.Output, 'the input and the output');
  Check(Answer.Successful and not Answer.Failed and (Answer.ExitCode = 0), 'it went well');
  CheckEquals('', Process.Run([ProgramFile, '--helper', 'echo']).Output, 'no input');
  SetLength(Big, 3000000);
  for I := 1 to Length(Big) do
    Big[I] := Chr(I mod 251);
  Check(Process.Input(Big).Run([ProgramFile, '--helper', 'echo']).Output = Big,
    'much in both directions');
  CheckEquals('ready'#13#10'bye', Process.Run([ProgramFile, '--helper', 'talk']).Output, 'an end');
  Check(Process.Input(Big).Run([ProgramFile, '--helper', 'args']).Successful, 'nobody reads it');

  { No shell }
  CheckEquals('[a b][$HOME;ls][*][][say "hi"][c:\dir\][\\"][한글][%PATH%]',
    Process.Run([ProgramFile, '--helper', 'args', 'a b', '$HOME;ls', '*', '', 'say "hi"', 'c:\dir\',
    '\\"', '한글', '%PATH%']).Output, 'the parts of the command');

  Answer := Process.Run([ProgramFile, '--helper', 'fail']);
  CheckEquals(7, Answer.ExitCode, 'the exit code');
  CheckEquals('half', Answer.Output, 'the output before');
  CheckEquals('It is wrong.'#10, Answer.ErrorOutput, 'the output for errors');
  Text := '';
  try
    Answer.Throw;
  except
    on E: EProcessFailed do Text := IntToStr(E.ExitCode) + ' ' + E.Message;
  end;
  CheckEquals('7 ' + ExtractFileName(ProgramFile) + ' has ended with 7. It is wrong.', Text, 'Throw');
  Text := '';
  try
    Process.Run(['paravel-no-such-program', 'x']);
  except
    on E: EProcessFailed do Text := IntToStr(E.ExitCode) + ' ' + E.Message;
  end;
  CheckEquals('-1 There is no program "paravel-no-such-program".', Text, 'no program');

  { Where, and with what }
  ForceDirectories(BasePath('storage/work'));
  CheckHas('work', Process.Path('storage/work').Run([ProgramFile, '--helper', 'where']).Output,
    'Path');
  CheckEquals(ExcludeTrailingPathDelimiter(BasePath('')),
    Process.Run([ProgramFile, '--helper', 'where']).Output, 'the project');
  CheckEquals('1,,path', Process.WithEnv('PARAVEL_A', '1').Run([ProgramFile, '--helper', 'env'])
    .Output, 'WithEnv');
  CheckEquals(',two words,no path', Process.WithEnv('PARAVEL_B', 'two words').WithoutEnv('PATH')
    .Run([ProgramFile, '--helper', 'env']).Output, 'WithoutEnv');

  Listener := TListener.Create;
  try
    Answer := Process.Receive(Listener.Hear).Run([ProgramFile, '--helper', 'fail']);
    CheckEquals('half', Listener.Text, 'Receive');
    CheckEquals('It is wrong.'#10, Listener.Errors, 'Receive for errors');
    CheckEquals('half', Answer.Output, 'the result has it as well');
  finally
    Listener.Free;
  end;
end;

procedure TestTalks;
var
  Child: IRunningProcess;
  Line, Text: string;
  Count: Integer;
begin
  Child := Process.Start([ProgramFile, '--helper', 'talk']);
  Check(Child.Id > 0, 'Id');
  Check(Child.ReadLine(Line), 'a line');
  CheckEquals('ready', Line, 'without its end');
  Check(not Child.ReadLine(Line, 50), 'nothing comes');
  Check(not Child.ReadLine(Line, 0), 'nothing is there');
  Check(Child.Running, 'it still runs');
  Child.Write('one'#10).Write('two'#10);
  Check(Child.ReadLine(Line, 10000) and (Line = 'heard one'), 'the first answer');
  Check(Child.ReadLine(Line, 10000) and (Line = 'heard two'), 'the second answer');
  Child.Write('three'#10);
  Child.CloseInput;
  Check(Child.ReadLine(Line) and (Line = 'heard three'), 'before the end');
  Check(Child.ReadLine(Line) and (Line = 'bye'), 'the last line has no end');
  Check(not Child.ReadLine(Line), 'after the last line');
  Check(not Child.Running, 'it has ended');
  CheckEquals('', Child.Wait.Output, 'nothing is left');
  Text := '';
  try
    Child.Write('x');
  except
    on E: EParavel do Text := E.Message;
  end;
  CheckHas('closed', Text, 'after CloseInput');

  Child := Process.MaxOutput(1000000).Start([ProgramFile, '--helper', 'lines']);
  Count := 0;
  Text := '';
  while Child.ReadLine(Line) do
  begin
    Inc(Count);
    if Line <> 'line ' + IntToStr(Count) then
      Text := Line;
  end;
  CheckEquals(100000, Count, 'many lines');
  CheckEquals('', Text, 'all of them are right');

  Child := Process.Start([ProgramFile, '--helper', 'talk']);
  Child.ReadLine(Line);
  CheckEquals('bye', Child.Wait.Output, 'Wait has the rest');
end;

procedure TestEnds;
var
  Child: IRunningProcess;
  Line, Text: string;
  Start: QWord;
  Threads: array[0..5] of TRunner;
  I: Integer;
  {$ifdef UNIX}
  Id: TPid;
  {$endif}
begin
  Start := GetTickCount64;
  Text := '';
  try
    Process.Timeout(0.3).Run([ProgramFile, '--helper', 'stay']);
  except
    on E: EProcessTimeout do Text := E.Message;
  end;
  CheckHas('has taken more than 0.3 seconds', Text, 'Timeout');
  Text := '';
  try
    Process.IdleTimeout(0.3).Run([ProgramFile, '--helper', 'stay']);
  except
    on E: EProcessTimeout do Text := E.Message;
  end;
  CheckHas('has written nothing for 0.3 seconds', Text, 'IdleTimeout');
  Text := '';
  try
    Process.MaxOutput(50000).Run([ProgramFile, '--helper', 'flood']);
  except
    on E: EProcessFailed do Text := E.Message;
  end;
  CheckHas('more than 50000 bytes', Text, 'MaxOutput');
  Child := Process.Start([ProgramFile, '--helper', 'stay']);
  Child.ReadLine(Line);
  Check(Child.Stop.Failed, 'Stop');
  Check(not Child.Running, 'it is stopped');
  Check(GetTickCount64 - Start < 10000, 'nobody has waited for the end');

  {$ifdef UNIX}
  Child := Process.Start([ProgramFile, '--helper', 'stay']);
  Child.ReadLine(Line);
  CheckEquals(128 + SIGTERM, Child.Stop.ExitCode, 'it was asked');
  Child := Process.Start([ProgramFile, '--helper', 'stubborn']);
  Child.ReadLine(Line);
  CheckEquals(128 + SIGKILL, Child.Stop(0.2).ExitCode, 'it did not listen');
  Child := Process.Start([ProgramFile, '--helper', 'stay']);
  Id := Child.Id;
  Child := nil;
  Check(fpKill(Id, 0) <> 0, 'nobody holds it any more');
  CheckEquals(128 + SIGABRT, Process.Run([ProgramFile, '--helper', 'die']).ExitCode, 'a signal');
  CheckEquals('0 1 2 default', Process.Run([ProgramFile, '--helper', 'files']).Output,
    'only its own files');
  Start := GetTickCount64;
  CheckEquals('gone', Process.Run([ProgramFile, '--helper', 'leave']).Output, 'a grandchild');
  Check(GetTickCount64 - Start < 2000, 'its end does not matter');
  {$endif}

  { The pipes of one program must not stay open in another one. }
  for I := 0 to High(Threads) do
    Threads[I] := TRunner.Create(False);
  for I := 0 to High(Threads) do
  begin
    Threads[I].WaitFor;
    CheckEquals('', Threads[I].Error, 'a thread');
    Threads[I].Free;
  end;
end;

procedure TestFakes;
var
  Child: IRunningProcess;
  Line, Text: string;
begin
  Process.Fake('git log*', 'first');
  Process.Fake('git log*', 'second');
  Process.Fake('git push*', 'one'#10'two', 1, 'rejected');
  try
    CheckEquals('first', Process.Input('in').WithEnv('A', '1').WithoutEnv('B').Run(['git', 'log'])
      .Output, 'the first answer');
    CheckEquals('second', Process.Run(['git', 'log', '-1']).Output, 'the second one');
    CheckEquals('second', Process.Run(['git', 'log']).Output, 'which stays');
    Child := Process.Start(['git', 'push']);
    Child.Write('x');
    Check(Child.ReadLine(Line) and (Line = 'one'), 'a line');
    Check(Child.ReadLine(Line) and (Line = 'two') and not Child.ReadLine(Line), 'the last line');
    CheckEquals('rejected', Child.Wait.ErrorOutput, 'its errors');
    CheckEquals(1, Child.Stop.ExitCode, 'its exit code');
    Text := '';
    try
      Process.Run(['rm', '-r', 'x']);
    except
      on E: EParavel do Text := E.Message;
    end;
    CheckEquals('Process.Fake has no answer for rm -r x.', Text, 'nothing really starts');
    CheckEquals(5, Process.Recorded.Count, 'all of them');
    CheckEquals('["git","log"]', ToJson(Process.Recorded.At(0)['command']), 'the command');
    CheckEquals('in', Process.Recorded.At(0)['input'].AsString, 'its input');
    CheckEquals('{"A":"1","B":null}', ToJson(Process.Recorded.At(0)['env']), 'its environment');
  finally
    Process.StopFaking;
  end;
  Process.Fake;
  Check(Process.Run(['anything']).Successful, 'everything goes well');
  Process.StopFaking;
end;

procedure TestProcess;
begin
  TestRuns;
  TestTalks;
  TestEnds;
  TestFakes;
end;

end.
