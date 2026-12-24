{ What happens in the program, line by line.

    Logger.Info('The order was sent.', ['order', Order.Id]);

  .env decides where it goes:

    LOG_CHANNEL   single: storage/logs/paravel.log. This is the default.
                  daily: a file for each day, such as paravel-2026-01-31.log
                  stderr: for a container, whose platform collects the lines
                  null: nowhere
                  Several with commas between them: daily,stderr
    LOG_LEVEL     the least important level that is still written. The default is debug.
    LOG_DAILY_DAYS  how many files daily keeps, 14 at first. 0 keeps all. }
unit Paravel.Logging;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support;

type
  { For tests, and for programs that send errors somewhere else as well }
  TLogEvent = procedure(const Level, Text: string);

  { Context has names and values in turn, and becomes JSON behind the text. }
  Logger = class
  public
    class procedure Write(const Level, Text: string; const Context: array of TData); overload; static;
    class procedure Write(const Level, Text: string); overload; static;
    class procedure Debug(const Text: string); overload; static;
    class procedure Debug(const Text: string; const Context: array of TData); overload; static;
    class procedure Info(const Text: string); overload; static;
    class procedure Info(const Text: string; const Context: array of TData); overload; static;
    class procedure Notice(const Text: string); overload; static;
    class procedure Notice(const Text: string; const Context: array of TData); overload; static;
    class procedure Warning(const Text: string); overload; static;
    class procedure Warning(const Text: string; const Context: array of TData); overload; static;
    class procedure Error(const Text: string); overload; static;
    class procedure Error(const Text: string; const Context: array of TData); overload; static;
    class procedure Critical(const Text: string); overload; static;
    class procedure Critical(const Text: string; const Context: array of TData); overload; static;
    { For all lines of this thread until the end of the request or the job. A map. }
    class procedure Share(const Name: string; const Value: TData); static;
    class procedure ClearShared; static;
  end;

var
  { Gets every line that is important enough }
  OnLog: TLogEvent = nil;

implementation

uses
  Classes;

const
  Levels: array[0..7] of string = ('debug', 'info', 'notice', 'warning', 'error', 'critical',
    'alert', 'emergency');

var
  Lock: TRTLCriticalSection;
  LastClean: string;

threadvar
  { As JSON, because a TData in a thread variable would never be freed }
  Shared: string;

function LevelNumber(const Level: string): Integer;
begin
  Result := High(Levels);
  while (Result > 0) and not SameText(Levels[Result], Level) do
    Dec(Result);
end;

procedure DeleteOldFiles(const Dir: string; Keep: Integer);
var
  Search: TSearchRec;
  Names: TStringList;
begin
  Names := TStringList.Create;
  try
    if FindFirst(Dir + 'paravel-????-??-??.log', 0, Search) = 0 then
      repeat
        Names.Add(Search.Name);
      until FindNext(Search) <> 0;
    FindClose(Search);
    { The date is in the name, so the oldest comes first. }
    Names.Sort;
    while Names.Count > Keep do
    begin
      DeleteFile(Dir + Names[0]);
      Names.Delete(0);
    end;
  finally
    Names.Free;
  end;
end;

procedure WriteInto(const Name, Line: string);
var
  Handle: THandle;
begin
  ForceDirectories(ExtractFileDir(Name));
  if FileExists(Name) then
    Handle := FileOpen(Name, fmOpenWrite or fmShareDenyNone)
  else
    Handle := FileCreate(Name);
  if Handle = THandle(-1) then Exit;
  FileSeek(Handle, 0, fsFromEnd);
  FileWrite(Handle, Line[1], Length(Line));
  FileClose(Handle);
end;

procedure WriteDaily(const Line: string);
var
  Today: string;
  Days: Integer;
begin
  Today := FormatDateTime('yyyy-mm-dd', Now);
  WriteInto(BasePath('storage/logs/paravel-' + Today + '.log'), Line);
  if LastClean = Today then Exit;
  LastClean := Today;
  Days := Env('LOG_DAILY_DAYS', 14);
  if Days > 0 then
    DeleteOldFiles(BasePath('storage/logs/'), Days);
end;

class procedure Logger.Write(const Level, Text: string; const Context: array of TData);
var
  Line, Channel: string;
  Extra: TData;
  I: Integer;
begin
  if LevelNumber(Level) < LevelNumber(Env('LOG_LEVEL', 'debug')) then Exit;
  Line := Text;
  if Shared <> '' then
    Extra := ParseJson(Shared)
  else
    Extra := TData.Map;
  for I := 0 to Length(Context) div 2 - 1 do
    Extra[Context[I * 2].AsString] := Context[I * 2 + 1];
  if Extra.Count > 0 then
    Line := Line + ' ' + ToJson(Extra);
  if Assigned(OnLog) then
    OnLog(Level, Line);
  Line := '[' + DateTimeText(Now) + '] ' + Level + ': ' + Line + LineEnding;
  EnterCriticalSection(Lock);
  try
    for Channel in SplitText(Env('LOG_CHANNEL', 'single'), ',') do
      if Trim(Channel) = 'daily' then
        WriteDaily(Line)
      else if Trim(Channel) = 'stderr' then
      begin
        System.Write(StdErr, Line);
        Flush(StdErr);
      end
      else if Trim(Channel) <> 'null' then
        WriteInto(BasePath('storage/logs/paravel.log'), Line);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

class procedure Logger.Write(const Level, Text: string);
begin
  Write(Level, Text, []);
end;

class procedure Logger.Debug(const Text: string);
begin
  Write('debug', Text, []);
end;

class procedure Logger.Debug(const Text: string; const Context: array of TData);
begin
  Write('debug', Text, Context);
end;

class procedure Logger.Info(const Text: string);
begin
  Write('info', Text, []);
end;

class procedure Logger.Info(const Text: string; const Context: array of TData);
begin
  Write('info', Text, Context);
end;

class procedure Logger.Notice(const Text: string);
begin
  Write('notice', Text, []);
end;

class procedure Logger.Notice(const Text: string; const Context: array of TData);
begin
  Write('notice', Text, Context);
end;

class procedure Logger.Warning(const Text: string);
begin
  Write('warning', Text, []);
end;

class procedure Logger.Warning(const Text: string; const Context: array of TData);
begin
  Write('warning', Text, Context);
end;

class procedure Logger.Error(const Text: string);
begin
  Write('error', Text, []);
end;

class procedure Logger.Error(const Text: string; const Context: array of TData);
begin
  Write('error', Text, Context);
end;

class procedure Logger.Critical(const Text: string);
begin
  Write('critical', Text, []);
end;

class procedure Logger.Critical(const Text: string; const Context: array of TData);
begin
  Write('critical', Text, Context);
end;

class procedure Logger.Share(const Name: string; const Value: TData);
var
  Data: TData;
begin
  if Shared <> '' then
    Data := ParseJson(Shared)
  else
    Data := TData.Map;
  Data[Name] := Value;
  Shared := ToJson(Data);
end;

class procedure Logger.ClearShared;
begin
  Shared := '';
end;

initialization
  InitCriticalSection(Lock);
  SetTextCodePage(StdErr, CP_UTF8);
end.
