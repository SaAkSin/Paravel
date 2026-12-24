{ What the program does by itself at certain times.

    initialization
      Schedule.Command('cache:prune').DailyAt('03:00');
      Schedule.Call('send-reports', SendReports).Weekdays.At('08:00').WithoutOverlapping;
      Schedule.Job('sync-stock', TSyncStock).EveryFiveMinutes;

  The program itself is not there all the time, so something has to start it. On a server that
  is one line for cron:

    * * * * * /srv/shop/shop schedule:run

  Without cron, schedule:work runs all the time and does the same. The tasks of one minute run
  one after the other, so a long one belongs into a job. }
unit Paravel.Schedule;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support, Paravel.Queue;

type
  TScheduleTest = function: Boolean;

  TScheduledTask = class
  private
    FName, FCommand, FEnvironments: string;
    FArgs: TStringArray;
    FProc: TProcedure;
    FJob: TJobClass;
    { Minute, hour, day, month and day of the week }
    FFields: array[0..4] of string;
    FFrom, FUntil: string;
    FTest: TScheduleTest;
    FOverlapMinutes: Integer;
    FOneServer, FInMaintenance: Boolean;
    function SetTime(const Text: string): TScheduledTask;
    function Field(Index: Integer; const Value: string): TScheduledTask;
  public
    { As cron has it: '*/5 8-18 * * 1-5' }
    function Cron(const Expression: string): TScheduledTask;
    function EveryMinute: TScheduledTask;
    function EveryMinutes(Count: Integer): TScheduledTask;
    function EveryFiveMinutes: TScheduledTask;
    function EveryTenMinutes: TScheduledTask;
    function EveryFifteenMinutes: TScheduledTask;
    function EveryThirtyMinutes: TScheduledTask;
    function Hourly: TScheduledTask;
    function HourlyAt(Minute: Integer): TScheduledTask;
    function Daily: TScheduledTask;
    { '13:30' }
    function DailyAt(const Time: string): TScheduledTask;
    { Another time for the days that were chosen: Weekdays.At('08:00') }
    function At(const Time: string): TScheduledTask;
    { On Sunday }
    function Weekly: TScheduledTask;
    { Sunday is 0. }
    function WeeklyOn(Day: Integer; const Time: string = '0:0'): TScheduledTask;
    { On the first }
    function Monthly: TScheduledTask;
    function MonthlyOn(Day: Integer; const Time: string = '0:0'): TScheduledTask;
    function Yearly: TScheduledTask;
    function Weekdays: TScheduledTask;
    function Weekends: TScheduledTask;
    { Days of the week, Sunday is 0 }
    function Days(const Numbers: array of Integer): TScheduledTask;
    { Only at this time of the day. It can go past midnight: '22:00', '6:00' }
    function Between(const First, Last: string): TScheduledTask;
    { Only when Test is true at that time }
    function OnlyIf(Test: TScheduleTest): TScheduledTask;
    { Only with one of these names in APP_ENV }
    function Environments(const Names: array of string): TScheduledTask;
    { Left out while the last one still runs. After so many minutes, that one counts as lost. }
    function WithoutOverlapping(Minutes: Integer = 1440): TScheduledTask;
    { On one of several servers. They need the same cache: CACHE_STORE=database }
    function OnOneServer: TScheduledTask;
    { Whether it belongs into the minute of Time }
    { Not left out while the program is down for maintenance }
    function EvenInMaintenanceMode: TScheduledTask;
    function IsDue(Time: TDateTime): Boolean;
    function Expression: string;
    property Name: string read FName;
  end;

  { Each task needs one of the times of TScheduledTask. Without it, it runs every minute. }
  Schedule = class
  public
    { A command of this program with its arguments: 'queue:clear --queue=mail' }
    class function Command(const Line: string): TScheduledTask; static;
    class function Call(const Name: string; Proc: TProcedure): TScheduledTask; static;
    { Puts a job into the queue }
    class function Job(const Name: string; JobClass: TJobClass): TScheduledTask; static;
    class function Count: Integer; static;
    class function Task(Index: Integer): TScheduledTask; static;
    { Runs what belongs into the minute of Time, and returns how many }
    class function Run(Time: TDateTime): Integer; static;
  end;

implementation

uses
  {$ifdef UNIX}BaseUnix,{$endif} Classes, DateUtils, StrUtils, Process, Paravel.Database, Paravel.Cache,
  Paravel.Lang, Paravel.Logging, Paravel.Maintenance, Paravel.Application;

var
  Tasks: TList;
  Stopping: Boolean = False;

{ TScheduledTask }

function TScheduledTask.Field(Index: Integer; const Value: string): TScheduledTask;
begin
  FFields[Index] := Value;
  Result := Self;
end;

function SplitTime(const Text: string; out Hour, Minute: Integer): Boolean;
begin
  Result := (Pos(':', Text) > 0) and TryStrToInt(Copy(Text, 1, Pos(':', Text) - 1), Hour) and
    TryStrToInt(Copy(Text, Pos(':', Text) + 1, MaxInt), Minute) and (Hour in [0..23]) and
    (Minute in [0..59]);
end;

function TScheduledTask.SetTime(const Text: string): TScheduledTask;
var
  Hour, Minute: Integer;
begin
  if not SplitTime(Text, Hour, Minute) then
    raise EParavel.CreateFmt('"%s" is no time for %s. It looks like 13:30.', [Text, FName]);
  Field(0, IntToStr(Minute));
  Result := Field(1, IntToStr(Hour));
end;

function FieldFits(const Text: string; Value, Least, Most: Integer): Boolean; forward;

function TScheduledTask.Cron(const Expression: string): TScheduledTask;
const
  Least: array[0..4] of Integer = (0, 0, 1, 1, 0);
  Most: array[0..4] of Integer = (59, 23, 31, 12, 7);
var
  Parts: TStringArray;
  I: Integer;
begin
  Parts := SplitText(DelSpace1(Trim(Expression)), ' ');
  if Length(Parts) <> 5 then
    raise EParavel.CreateFmt('"%s" needs five parts, as in "0 3 * * *".', [Expression]);
  for I := 0 to 4 do
  begin
    { Finds mistakes now, and not at some time in the night }
    FieldFits(Parts[I], Least[I], Least[I], Most[I]);
    FFields[I] := Parts[I];
  end;
  Result := Self;
end;

function TScheduledTask.EveryMinute: TScheduledTask;
begin
  Result := Cron('* * * * *');
end;

function TScheduledTask.EveryMinutes(Count: Integer): TScheduledTask;
begin
  if (Count < 1) or (Count > 59) then
    raise EParavel.Create('EveryMinutes needs a number from 1 to 59.');
  Result := Field(0, '*/' + IntToStr(Count));
end;

function TScheduledTask.EveryFiveMinutes: TScheduledTask;
begin
  Result := EveryMinutes(5);
end;

function TScheduledTask.EveryTenMinutes: TScheduledTask;
begin
  Result := EveryMinutes(10);
end;

function TScheduledTask.EveryFifteenMinutes: TScheduledTask;
begin
  Result := EveryMinutes(15);
end;

function TScheduledTask.EveryThirtyMinutes: TScheduledTask;
begin
  Result := EveryMinutes(30);
end;

function TScheduledTask.Hourly: TScheduledTask;
begin
  Result := HourlyAt(0);
end;

function TScheduledTask.HourlyAt(Minute: Integer): TScheduledTask;
begin
  Result := Field(0, IntToStr(Minute));
end;

function TScheduledTask.Daily: TScheduledTask;
begin
  Result := SetTime('0:0');
end;

function TScheduledTask.DailyAt(const Time: string): TScheduledTask;
begin
  Result := SetTime(Time);
end;

function TScheduledTask.At(const Time: string): TScheduledTask;
begin
  Result := SetTime(Time);
end;

function TScheduledTask.Weekly: TScheduledTask;
begin
  Result := WeeklyOn(0);
end;

function TScheduledTask.WeeklyOn(Day: Integer; const Time: string): TScheduledTask;
begin
  Field(4, IntToStr(Day));
  Result := SetTime(Time);
end;

function TScheduledTask.Monthly: TScheduledTask;
begin
  Result := MonthlyOn(1);
end;

function TScheduledTask.MonthlyOn(Day: Integer; const Time: string): TScheduledTask;
begin
  Field(2, IntToStr(Day));
  Result := SetTime(Time);
end;

function TScheduledTask.Yearly: TScheduledTask;
begin
  Field(3, '1');
  Result := MonthlyOn(1);
end;

function TScheduledTask.Weekdays: TScheduledTask;
begin
  Result := Field(4, '1-5');
end;

function TScheduledTask.Weekends: TScheduledTask;
begin
  Result := Field(4, '0,6');
end;

function TScheduledTask.Days(const Numbers: array of Integer): TScheduledTask;
var
  Text: string;
  I: Integer;
begin
  Text := '';
  for I := 0 to High(Numbers) do
    Text := Text + IfThen(I > 0, ',') + IntToStr(Numbers[I]);
  Result := Field(4, Text);
end;

function TScheduledTask.Between(const First, Last: string): TScheduledTask;
var
  Hour, Minute: Integer;
begin
  if not SplitTime(First, Hour, Minute) or not SplitTime(Last, Hour, Minute) then
    raise EParavel.CreateFmt('Between of %s needs two times, such as 8:00 and 18:00.', [FName]);
  FFrom := First;
  FUntil := Last;
  Result := Self;
end;

function TScheduledTask.OnlyIf(Test: TScheduleTest): TScheduledTask;
begin
  FTest := Test;
  Result := Self;
end;

function TScheduledTask.Environments(const Names: array of string): TScheduledTask;
var
  Name: string;
begin
  FEnvironments := ',';
  for Name in Names do
    FEnvironments := FEnvironments + Name + ',';
  Result := Self;
end;

function TScheduledTask.WithoutOverlapping(Minutes: Integer): TScheduledTask;
begin
  FOverlapMinutes := Minutes;
  Result := Self;
end;

function TScheduledTask.OnOneServer: TScheduledTask;
begin
  FOneServer := True;
  Result := Self;
end;

{ Lists, ranges and steps: 1,5-10,*/15 }
function FieldFits(const Text: string; Value, Least, Most: Integer): Boolean;
var
  Part, Range: string;
  Step, First, Last: Integer;

  procedure Wrong;
  begin
    raise EParavel.CreateFmt('"%s" is no part of a time for cron.', [Text]);
  end;

begin
  Result := False;
  for Part in SplitText(Text, ',') do
  begin
    Range := Part;
    Step := 1;
    if Pos('/', Part) > 0 then
    begin
      Range := Copy(Part, 1, Pos('/', Part) - 1);
      if not TryStrToInt(Copy(Part, Pos('/', Part) + 1, MaxInt), Step) or (Step < 1) then
        Wrong;
    end;
    First := Least;
    Last := Most;
    if Range <> '*' then
      if Pos('-', Range) > 0 then
      begin
        if not TryStrToInt(Copy(Range, 1, Pos('-', Range) - 1), First) or
          not TryStrToInt(Copy(Range, Pos('-', Range) + 1, MaxInt), Last) then
          Wrong;
      end
      else
      begin
        if not TryStrToInt(Range, First) then
          Wrong;
        { 5/15 goes on to the end. }
        if Step = 1 then
          Last := First;
      end;
    if (First < Least) or (Last > Most) or (First > Last) then
      Wrong;
    Result := Result or (Value >= First) and (Value <= Last) and ((Value - First) mod Step = 0);
  end;
end;

function TScheduledTask.EvenInMaintenanceMode: TScheduledTask;
begin
  FInMaintenance := True;
  Result := Self;
end;

function TScheduledTask.IsDue(Time: TDateTime): Boolean;
var
  Weekday, Start, Stop, Minute, H, M: Integer;
  OnDay, OnWeekday: Boolean;
begin
  if (FEnvironments <> '') and (Pos(',' + Env('APP_ENV', 'production') + ',', FEnvironments) = 0) then
    Exit(False);
  if not FInMaintenance and Maintenance.IsDown then
    Exit(False);
  Weekday := DayOfTheWeek(Time) mod 7;
  OnDay := FieldFits(FFields[2], DayOf(Time), 1, 31);
  { Sunday is 7 as well. }
  OnWeekday := FieldFits(FFields[4], Weekday, 0, 7) or (Weekday = 0) and (FFields[4] <> '*') and
    FieldFits(FFields[4], 7, 0, 7);
  Result := FieldFits(FFields[0], MinuteOf(Time), 0, 59) and
    FieldFits(FFields[1], HourOf(Time), 0, 23) and FieldFits(FFields[3], MonthOf(Time), 1, 12);
  { With both a day and a weekday, cron takes either of them. }
  if (FFields[2] <> '*') and (FFields[4] <> '*') then
    Result := Result and (OnDay or OnWeekday)
  else
    Result := Result and OnDay and OnWeekday;
  if Result and (FFrom <> '') then
  begin
    Minute := HourOf(Time) * 60 + MinuteOf(Time);
    SplitTime(FFrom, H, M);
    Start := H * 60 + M;
    SplitTime(FUntil, H, M);
    Stop := H * 60 + M;
    if Start <= Stop then
      Result := (Minute >= Start) and (Minute <= Stop)
    else
      Result := (Minute >= Start) or (Minute <= Stop);
  end;
end;

function TScheduledTask.Expression: string;
begin
  Result := string.Join(' ', FFields);
end;

{ Schedule }

function AddTask(const Name: string): TScheduledTask;
begin
  Result := TScheduledTask.Create;
  Result.FName := Name;
  Result.EveryMinute;
  Tasks.Add(Result);
end;

class function Schedule.Command(const Line: string): TScheduledTask;
var
  Parts: TStringArray;
begin
  Parts := SplitText(DelSpace1(Trim(Line)), ' ');
  Result := AddTask(Trim(Line));
  Result.FCommand := Parts[0];
  Result.FArgs := Copy(Parts, 1, MaxInt);
end;

class function Schedule.Call(const Name: string; Proc: TProcedure): TScheduledTask;
begin
  Result := AddTask(Name);
  Result.FProc := Proc;
end;

class function Schedule.Job(const Name: string; JobClass: TJobClass): TScheduledTask;
begin
  Result := AddTask(Name);
  Result.FJob := JobClass;
end;

class function Schedule.Count: Integer;
begin
  Result := Tasks.Count;
end;

class function Schedule.Task(Index: Integer): TScheduledTask;
begin
  Result := TScheduledTask(Tasks[Index]);
end;

{ An error of one task must not keep the others from running. Returns whether it ran. }
function RunTask(Task: TScheduledTask; Time: TDateTime): Boolean;
var
  Scope: TScope;
  Lock: ICacheLock;
begin
  Result := False;
  Scope := TScope.Create;
  try
    try
      if Assigned(Task.FTest) and not Task.FTest() then Exit;
      if Task.FOneServer and not Cache.Add('schedule:' + Task.Name + ':' +
        FormatDateTime('yyyymmddhhnn', Time), 1, 3600) then Exit;
      if Task.FOverlapMinutes > 0 then
      begin
        Lock := Cache.Lock('schedule:' + Task.Name, Task.FOverlapMinutes * 60);
        if not Lock.Get then Exit;
      end;
      Result := True;
      if Task.FJob <> nil then
        Queue.Push(Task.FJob.Create)
      else if Assigned(Task.FProc) then
        Task.FProc()
      else
        Application.RunCommand(Task.FCommand, Task.FArgs);
      if Lock <> nil then
        Lock.Release;
    except
      on E: Exception do
      begin
        Logger.Error('The task ' + Task.Name + ' failed. ' + E.ClassName + ': ' + E.Message);
        Say('  ' + Task.Name + ': ' + E.Message);
      end;
    end;
  finally
    Lock := nil;
    DB.RollbackAll;
    Logger.ClearShared;
    Lang.SetLocale('');
    Scope.Free;
  end;
end;

class function Schedule.Run(Time: TDateTime): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to Tasks.Count - 1 do
    if Task(I).IsDue(Time) and RunTask(Task(I), Time) then
      Inc(Result);
end;

{ Commands }

procedure RunNow(const Args: TStringArray);
var
  I: Integer;
  Time: TDateTime;
begin
  Time := Now;
  for I := 0 to Schedule.Count - 1 do
    if Schedule.Task(I).IsDue(Time) then
    begin
      Say(FormatDateTime('hh:nn:ss', Now) + '  ' + Schedule.Task(I).Name);
      RunTask(Schedule.Task(I), Time);
    end;
end;

{$ifdef UNIX}
procedure StopWorking(Number: cint); cdecl;
begin
  Stopping := True;
end;
{$endif}

{ A program of its own for each minute, so that a long task does not hold up the next one }
procedure WorkAllTime(const Args: TStringArray);
var
  Children: TList;
  Child: TProcess;
  Last: Int64;
  I: Integer;
begin
  {$ifdef UNIX}
  fpSignal(SIGTERM, StopWorking);
  fpSignal(SIGINT, StopWorking);
  {$endif}
  Say(Format('%d tasks are scheduled.', [Schedule.Count]));
  Children := TList.Create;
  try
    Last := DateTimeToUnix(Now) div 60;
    while not Stopping do
    begin
      Sleep(200);
      for I := Children.Count - 1 downto 0 do
        if not TProcess(Children[I]).Running then
        begin
          TProcess(Children[I]).Free;
          Children.Delete(I);
        end;
      if DateTimeToUnix(Now) div 60 = Last then Continue;
      Last := DateTimeToUnix(Now) div 60;
      for I := 0 to Schedule.Count - 1 do
        if Schedule.Task(I).IsDue(Now) then
        begin
          Child := TProcess.Create(nil);
          Child.Executable := ExpandFileName(ParamStr(0));
          Child.Parameters.Add('schedule:run');
          Child.Execute;
          Children.Add(Child);
          Break;
        end;
    end;
    { What has begun may end. }
    for I := 0 to Children.Count - 1 do
    begin
      TProcess(Children[I]).WaitOnExit;
      TProcess(Children[I]).Free;
    end;
  finally
    Children.Free;
  end;
end;

procedure ListTasks(const Args: TStringArray);
var
  I: Integer;
begin
  if Schedule.Count = 0 then
    Say('There are no tasks.');
  for I := 0 to Schedule.Count - 1 do
    Say(Format('  %-16s  %s', [Schedule.Task(I).Expression, Schedule.Task(I).Name]));
end;

initialization
  Tasks := TList.Create;
  RegisterCommand('schedule:run', 'Run the tasks of this minute, for cron', RunNow);
  RegisterCommand('schedule:work', 'Run all tasks at their time, without cron', WorkAllTime);
  RegisterCommand('schedule:list', 'Show the tasks and their times', ListTasks);
end.
