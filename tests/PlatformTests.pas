{ Tests of what Paravel.Platform does in another way on each system }
unit PlatformTests;

{$mode delphi}{$H+}

interface

procedure TestPlatform;
{ What the test starts as another program: a worker with a job that takes too long }
procedure WaitTooLong;

implementation

uses
  {$ifdef UNIX}BaseUnix, {$else}Windows, {$endif}SysUtils, Classes, Process, Testing,
  Paravel.Support, Paravel.Platform, Paravel.Server, Paravel.Storage, Paravel.Application;

type
  { Counts under the lock of a file, or replaces a file again and again }
  TBusyThread = class(TThread)
  protected
    procedure Execute; override;
  public
    FileName: string;
    Locks: Boolean;
    Errors: Integer;
  end;

var
  Counted: Integer;
  Stopped: Boolean;

procedure TBusyThread.Execute;
var
  I, Old: Integer;
  Handle: THandle;
  Text: string;
begin
  for I := 1 to 100 do
    try
      if Locks then
      begin
        Handle := LockByFile(FileName);
        Old := Counted;
        Sleep(0);
        Counted := Old + 1;
        UnlockByFile(Handle);
      end
      else
      begin
        Text := FileName + '.' + RandomToken(6);
        WriteFileText(Text, StringOfChar(Chr(Ord('a') + I mod 26), 5000));
        if not ReplaceFile(Text, FileName) then
          Inc(Errors);
        Text := ReadFileText(FileName);
        if (Length(Text) <> 5000) or (Text[1] <> Text[5000]) then
          Inc(Errors);
      end;
    except
      Inc(Errors);
    end;
end;

procedure RunThreads(const FileName: string; Locks: Boolean; const What: string);
var
  Threads: array[0..3] of TBusyThread;
  I, Errors: Integer;
begin
  Errors := 0;
  for I := 0 to High(Threads) do
  begin
    Threads[I] := TBusyThread.Create(True);
    Threads[I].FileName := FileName;
    Threads[I].Locks := Locks;
  end;
  for I := 0 to High(Threads) do
    Threads[I].Start;
  for I := 0 to High(Threads) do
  begin
    Threads[I].WaitFor;
    Inc(Errors, Threads[I].Errors);
    Threads[I].Free;
  end;
  CheckEquals(0, Errors, What);
end;

procedure Stop;
begin
  Stopped := True;
end;

procedure WaitTooLong;
begin
  EndAfter(20, 'never');
  EndAfter(0, '');
  EndAfter(1, 'It took too long.'#10);
  Sleep(20000);
end;

{ The status of a file in public }
function StatusOf(const Target: string): Integer;
var
  Reply: TServerReply;
begin
  Reply := Application.Handle('GET', Target);
  try
    Result := Reply.Status;
  finally
    Reply.Free;
  end;
end;

{$ifdef WINDOWS}
{ The other name that Windows has given a file. A disk can also have none. }
function ShortNameOf(const FileName: string): string;
var
  Name, Short: UnicodeString;
begin
  Name := UTF8Decode(StringReplace(FileName, '/', '\', [rfReplaceAll]));
  SetLength(Short, 1000);
  SetLength(Short, GetShortPathNameW(PWideChar(Name), PWideChar(Short), Length(Short)));
  Result := ExtractFileName(UTF8Encode(Short));
end;

procedure TestShortNames;
var
  Name: string;
  Failed: Boolean;
begin
  SaveText(BasePath('public/.secrets/a.css'), 'a');
  SaveText(BasePath('public/a long name.css'), 'a');
  CheckEquals(404, StatusOf('/' + ShortNameOf(BasePath('public/.hidden'))), 'the short name of a hidden file');
  CheckEquals(404, StatusOf('/' + ShortNameOf(BasePath('public/.secrets')) + '/a.css'),
    'and of a hidden directory');
  CheckEquals(200, StatusOf('/a%20long%20name.css'), 'a long name');
  Name := ShortNameOf(BasePath('public/a long name.css'));
  { Without short names, there is nothing more to see. }
  if Pos('~', Name) = 0 then Exit;
  CheckEquals(404, StatusOf('/' + Name), 'its short name');
  Storage.Put('a long folder/a long file.txt', 'a');
  Storage.Put('own~1.txt', 'a');
  CheckEquals('a', Storage.Get('own~1.txt'), 'such a name in the storage');
  Name := ShortNameOf(BasePath('storage/app/a long folder'));
  Failed := False;
  try
    Storage.Put(Name + '/new.txt', 'a');
  except
    on E: EStorage do Failed := True;
  end;
  Check(Failed, 'no short name in the storage');
end;
{$endif}

procedure TestPlatform;
var
  Dir, Name: string;
  Stream: TStream;
  Child: TProcess;
  Error: TStringStream;
  Start: QWord;
  First, Second: TWebServer;
  Port: Integer;
  Failed: Boolean;
begin
  Check(RandomToken(20) <> RandomToken(20), 'random numbers');
  CheckEquals(40, Length(RandomToken(20)), 'and all of them');
  Check(FileExists(ProgramFile), 'the file of the program');
  Check(IsFullPath('/srv/site') and not IsFullPath('site/a') and not IsFullPath(''), 'full paths');

  Dir := BasePath('storage/플랫폼/');
  Name := Dir + 'a.txt';
  SaveText(Name, 'old');
  SaveText(Dir + 'b.txt', 'new');
  Stream := OpenToRead(Name);
  try
    CheckEquals(3, Stream.Size, 'an open file');
  finally
    Stream.Free;
  end;
  Check(ReplaceFile(Dir + 'b.txt', Name), 'a file takes the place of another one');
  CheckEquals('new', ReadFileText(Name), 'its text');
  Check(not FileExists(Dir + 'b.txt'), 'the old name is gone');
  Check(not ReplaceFile(Dir + 'none.txt', Name), 'without a source');
  Failed := False;
  try
    ReadFileText(Dir + 'none.txt');
  except
    on E: EFOpenError do Failed := True;
  end;
  Check(Failed, 'a file that is not there');
  RunThreads(Name, False, 'threads that replace one file');
  Counted := 0;
  RunThreads(Dir + 'lock', True, 'threads with a lock');
  CheckEquals(400, Counted, 'one after the other');

  { What must not reach a file }
  SaveText(BasePath('public/plain.css'), 'a');
  SaveText(BasePath('public/.hidden'), 'a');
  CheckEquals(200, StatusOf('/plain.css'), 'a file');
  for Name in ['/plain.css::$DATA', '/plain.css.', '/plain.css%20', '/con', '/NUL.txt', '/com1.css',
    '/.hidden', '/..%5cplain.css', '/C:%5cplain.css', '/HIDDEN~1'] do
    CheckEquals(404, StatusOf(Name), Name);
  SaveText(BasePath('public/own~1.css'), 'a');
  CheckEquals(200, StatusOf('/own~1.css'), 'a file with such a name of its own');
  {$ifdef WINDOWS}
  Check(IsFullPath('C:\site') and IsFullPath('c:/site') and IsFullPath('\\server\site') and
    not IsFullPath('C:site'), 'full paths of Windows');
  Check(IsPlainPath('a/한글 file.txt') and IsPlainPath('console/community.txt') and
    IsPlainPath('com10'), 'plain names');
  Check(not IsPlainPath('a/b:c') and not IsPlainPath('a\b') and not IsPlainPath('aux.txt') and
    not IsPlainPath('a./b') and not IsPlainPath('a//b'), 'names with another meaning');
  Failed := False;
  try
    Storage.Put('note.txt:hidden', 'a');
  except
    on E: EStorage do Failed := True;
  end;
  Check(Failed, 'no stream of a file in the storage');
  TestShortNames;
  {$endif}

  { Two servers never share a port. }
  First := TWebServer.Create(nil);
  Second := TWebServer.Create(nil);
  try
    Port := 18200;
    repeat
      Failed := False;
      try
        First.Listen('127.0.0.1', Port);
      except
        on E: EServer do Failed := True;
      end;
      if Failed then
        Inc(Port);
    until not Failed or (Port > 18300);
    try
      Second.Listen('127.0.0.1', Port);
    except
      on E: EServer do Failed := True;
    end;
    Check(Failed, 'a port that is in use');
  finally
    Second.Free;
    First.Free;
  end;

  { Ctrl+C and kill }
  WhenStopped(Stop);
  {$ifdef UNIX}
  fpKill(fpGetPid, SIGTERM);
  {$else}
  { Only a console has a Ctrl+C. }
  Stopped := not GenerateConsoleCtrlEvent(CTRL_C_EVENT, 0);
  if Stopped then
    WriteLn('Without a console, the test of Ctrl+C is left out.');
  {$endif}
  Start := GetTickCount64;
  while not Stopped and (GetTickCount64 - Start < 5000) do
    Sleep(10);
  Check(Stopped, 'the program gets to know it');

  { A job that takes too long ends the program. }
  Child := TProcess.Create(nil);
  Error := TStringStream.Create('');
  try
    Child.Executable := ProgramFile;
    Child.Parameters.Add('--too-long');
    Child.Options := [poUsePipes];
    Start := GetTickCount64;
    Child.Execute;
    Child.WaitOnExit;
    Check(GetTickCount64 - Start < 10000, 'the end comes in time');
    Error.CopyFrom(Child.Stderr, Child.Stderr.NumBytesAvailable);
    CheckHas('It took too long.', Error.DataString, 'the reason');
    Check(Child.ExitStatus <> 0, 'it is an error');
  finally
    Error.Free;
    Child.Free;
  end;
end;

end.
