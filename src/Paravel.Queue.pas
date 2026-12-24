{ Work that nobody has to wait for. A job is a class, and its published properties are what
  it has to know:

    type
      TSendReport = class(TJob)
      private
        FOrderId: Int64;
      public
        procedure Handle; override;
      published
        property OrderId: Int64 read FOrderId write FOrderId;
      end;

    initialization
      RegisterJob(TSendReport);

    Job := TSendReport.Create;
    Job.OrderId := 5;
    Queue.Push(Job);

  A property can also be a model. Only its key is stored, and the job reads the row again.

  QUEUE_CONNECTION in .env says how it runs:

    sync       at once, in the same request. This is the default.
    database   in the table jobs, which Queue.CreateTables makes in a migration. The command
               queue:work does the jobs, in a program of its own.
    null       never

  A job that fails is tried again, as often as Tries says. After that it is in the table
  failed_jobs, and queue:retry gives it another chance. }
unit Paravel.Queue;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support, Paravel.Database;

type
  {$M+}
  TJob = class(TDataObject)
  private
    FQueueName, FConnection: string;
    FDelay, FAttempts, FReleaseDelay: Integer;
    FReleaseWanted, FFailWanted: Boolean;
    FFailText: string;
  public
    constructor Create; override;
    procedure Handle; virtual; abstract;
    { How many times it may be tried. 0 takes --tries of queue:work, which is 1 without it. }
    function Tries: Integer; virtual;
    { The seconds before it is tried again, after so many attempts }
    function Backoff(Attempt: Integer): Integer; virtual;
    { After so many seconds, queue:work gives up. 0 takes --timeout, which is 60 without it. }
    function Timeout: Integer; virtual;
    { After the last try }
    procedure Failed(const Error: string); virtual;
    { While a job with this text waits or runs, another one is left out. '' for any number }
    function UniqueId: string; virtual;
    { For Handle: tries it again after so many seconds. It counts as a try, but not as an
      error. }
    procedure Release(Seconds: Integer = 0);
    { For Handle: ends it as failed, without any other try }
    procedure Fail(const Text: string);
    { Which attempt this is, from 1 }
    property Attempts: Integer read FAttempts;
    { '' takes the one from Queue.Route, or default }
    property QueueName: string read FQueueName write FQueueName;
    property Connection: string read FConnection write FConnection;
    { In seconds }
    property Delay: Integer read FDelay write FDelay;
  end;
  {$M-}
  TJobClass = class of TJob;

  Queue = class
  public
    class procedure Push(Job: TJob); static;
    class procedure PushOn(const QueueName: string; Job: TJob); static;
    { After so many seconds }
    class procedure Later(Seconds: Integer; Job: TJob); static;
    { At once, whatever .env says }
    class procedure PushSync(Job: TJob); static;
    { Where all jobs of a class go, so that not each Push has to say it }
    class procedure Route(JobClass: TJobClass; const QueueName: string;
      const Connection: string = ''); static;
    { How many wait }
    class function Size(const QueueName: string = 'default'): Integer; static;
    { The tables jobs and failed_jobs, for a migration }
    class procedure CreateTables; static;
    class procedure DropTables; static;
    { For tests: jobs are written down and not done. }
    class procedure Fake; static;
    { Maps with job, queue, delay and data }
    class function Pushed: TData; static;
    class procedure StopFaking; static;
  end;

  TWorkOptions = record
    { In the order of their importance, with commas }
    Queues: string;
    Tries, Timeout, Sleep, MaxJobs, MaxSeconds: Integer;
    { One job, or all until there are no more }
    Once, StopWhenEmpty: Boolean;
    { Also while the program is down for maintenance }
    Force: Boolean;
  end;

procedure RegisterJob(JobClass: TJobClass);
{ Published properties as a map, and back again. A model becomes its key. }
function PackObject(Item: TDataObject): TData;
procedure UnpackObject(Item: TDataObject; const Data: TData);

function DefaultWork: TWorkOptions;
{ Does the jobs of the table. Returns how many. Note gets a line for each one. }
function WorkQueue(const Options: TWorkOptions; Note: TNoteEvent = nil): Integer;

implementation

uses
  {$ifdef UNIX}BaseUnix,{$endif} StrUtils, Classes, TypInfo, DateUtils, Math, Paravel.Model,
  Paravel.Lang, Paravel.Logging, Paravel.Maintenance, Paravel.Application;

type
  TQueueRoute = record
    JobClass: TJobClass;
    QueueName, Connection: string;
  end;

  { A row of the table jobs that this worker has taken }
  TReserved = record
    Id: Int64;
    QueueName, Payload: string;
    Attempts: Integer;
  end;

var
  JobClasses: array of TJobClass;
  Routes: array of TQueueRoute;
  Faking: Boolean = False;
  FakePushed: TStringArray;
  Stopping: Boolean = False;

function UnixNow: Int64;
begin
  Result := DateTimeToUnix(Now, False);
end;

{ Published properties }

function PackObject(Item: TDataObject): TData;
var
  List: PPropList;
  I, Count: Integer;
  Prop: PPropInfo;
  Name: string;
  Date: TDateTime;
  Number: Double;
  Model: TObject;
begin
  Result := TData.Map;
  if Item.ClassInfo = nil then Exit;
  Count := GetPropList(PTypeInfo(Item.ClassInfo), List);
  if Count = 0 then Exit;
  try
    for I := 0 to Count - 1 do
    begin
      Prop := List^[I];
      Name := SnakeCase(Prop^.Name);
      case Prop^.PropType^.Kind of
        tkInteger: Result[Name] := Int64(GetOrdProp(Item, Prop));
        tkBool: Result[Name] := GetOrdProp(Item, Prop) <> 0;
        tkEnumeration: Result[Name] := GetEnumProp(Item, Prop);
        tkInt64, tkQWord: Result[Name] := GetInt64Prop(Item, Prop);
        tkFloat:
          if (Prop^.PropType = TypeInfo(TDateTime)) or (Prop^.PropType = TypeInfo(TDate)) then
          begin
            Date := GetFloatProp(Item, Prop);
            if Date <> 0 then
              Result[Name] := DateTimeText(Date);
          end
          else
          begin
            Number := GetFloatProp(Item, Prop);
            Result[Name] := Number;
          end;
        tkAString, tkUString, tkSString, tkLString: Result[Name] := GetStrProp(Item, Prop);
        tkClass:
          begin
            Model := GetObjectProp(Item, Prop);
            if Model = nil then Continue;
            if not (Model is TModel) then
              raise EParavel.CreateFmt('%s.%s is no model, so it cannot be stored.',
                [Item.ClassName, Prop^.Name]);
            if not TModel(Model).Exists then
              raise EParavel.CreateFmt('%s.%s has to be saved first.', [Item.ClassName, Prop^.Name]);
            Result[Name] := TModel(Model).Key;
          end;
      else
        raise EParavel.CreateFmt('%s.%s has a type that cannot be stored.', [Item.ClassName,
          Prop^.Name]);
      end;
    end;
  finally
    FreeMem(List);
  end;
end;

{ The row again, also when it is in the trash }
function ReadModel(Prop: PPropInfo; const Key: TData): TModel;
var
  ModelClass: TModelClass;
  Core: TQueryCore;
begin
  ModelClass := TModelClass(GetTypeData(Prop^.PropType)^.ClassType);
  Core := TQueryCore.Create(ModelClass.Info.TableName, ModelClass);
  try
    Core.SetTrash(tmWith);
    Result := Core.Find(Key);
    if Result = nil then
      raise EModelNotFound.CreateFmt('There is no %s with the key %s any more.',
        [ModelClass.ClassName, Key.AsString]);
  finally
    Core.Free;
  end;
end;

procedure UnpackObject(Item: TDataObject; const Data: TData);
var
  I, J: Integer;
  Prop: PPropInfo;
  Value: TData;
  List: PPropList;
  Count: Integer;
begin
  if Item.ClassInfo = nil then Exit;
  Count := GetPropList(PTypeInfo(Item.ClassInfo), List);
  if Count = 0 then Exit;
  try
    for I := 0 to Count - 1 do
    begin
      Prop := List^[I];
      if not Data.Has(SnakeCase(Prop^.Name)) or (Prop^.SetProc = nil) then Continue;
      Value := Data[SnakeCase(Prop^.Name)];
      case Prop^.PropType^.Kind of
        tkInteger: SetOrdProp(Item, Prop, Value.AsInteger);
        tkBool: SetOrdProp(Item, Prop, Ord(Value.AsBoolean));
        tkEnumeration:
          begin
            J := GetEnumValue(Prop^.PropType, Value.AsString);
            if J >= 0 then
              SetOrdProp(Item, Prop, J);
          end;
        tkInt64, tkQWord: SetInt64Prop(Item, Prop, Value.AsInteger);
        tkFloat:
          if (Prop^.PropType = TypeInfo(TDateTime)) or (Prop^.PropType = TypeInfo(TDate)) then
            SetFloatProp(Item, Prop, Value.AsDateTime)
          else
            SetFloatProp(Item, Prop, Value.AsFloat);
        tkClass: SetObjectProp(Item, Prop, ReadModel(Prop, Value));
      else
        SetStrProp(Item, Prop, Value.AsString);
      end;
    end;
  finally
    FreeMem(List);
  end;
end;

{ TJob }

constructor TJob.Create;
begin
  inherited Create;
  FAttempts := 1;
end;

function TJob.Tries: Integer;
begin
  Result := 0;
end;

function TJob.Backoff(Attempt: Integer): Integer;
begin
  Result := 0;
end;

function TJob.Timeout: Integer;
begin
  Result := 0;
end;

procedure TJob.Failed(const Error: string);
begin
end;

function TJob.UniqueId: string;
begin
  Result := '';
end;

procedure TJob.Release(Seconds: Integer);
begin
  FReleaseWanted := True;
  FReleaseDelay := Seconds;
end;

procedure TJob.Fail(const Text: string);
begin
  FFailWanted := True;
  FFailText := Text;
end;

{ Jobs as texts }

procedure RegisterJob(JobClass: TJobClass);
begin
  SetLength(JobClasses, Length(JobClasses) + 1);
  JobClasses[High(JobClasses)] := JobClass;
end;

function FindJobClass(const Name: string): TJobClass;
var
  I: Integer;
begin
  for I := 0 to High(JobClasses) do
    if SameText(JobClasses[I].ClassName, Name) then
      Exit(JobClasses[I]);
  raise EParavel.CreateFmt('The program has no job %s. RegisterJob(%s) in the initialization of ' +
    'its unit makes it known.', [Name, Name]);
end;

function PackJob(Job: TJob): string;
var
  Data: TData;
begin
  FindJobClass(Job.ClassName);
  Data := TData.Map;
  Data['uuid'] := RandomToken(16);
  Data['job'] := Job.ClassName;
  Data['data'] := PackObject(Job);
  Result := ToJson(Data);
end;

{ Without the properties, so that Failed can be called when a model is gone }
function EmptyJob(const Payload: string): TJob;
begin
  Result := FindJobClass(ParseJson(Payload)['job'].AsString).Create;
end;

procedure RunJob(Job: TJob);
begin
  Job.Handle;
  if Job.FFailWanted then
    raise EParavel.Create(Job.FFailText);
end;

function ErrorText(E: Exception): string;
begin
  Result := E.ClassName + ': ' + E.Message;
end;

{ An error in Failed must not hide the first one. }
procedure TellFailed(Job: TJob; const Error: string);
begin
  try
    Job.Failed(Error);
  except
    on E: Exception do
      Logger.Error(Job.ClassName + '.Failed: ' + ErrorText(E));
  end;
end;

{ Queue }

procedure FindRoute(Job: TJob; out Name, Connection: string);
var
  I: Integer;
begin
  Name := Job.QueueName;
  Connection := Job.Connection;
  for I := High(Routes) downto 0 do
    if Job.InheritsFrom(Routes[I].JobClass) then
    begin
      if Name = '' then
        Name := Routes[I].QueueName;
      if Connection = '' then
        Connection := Routes[I].Connection;
    end;
  if Name = '' then
    Name := Env('DB_QUEUE', 'default');
  if Connection = '' then
    Connection := Env('QUEUE_CONNECTION', 'sync');
end;

class procedure Queue.PushSync(Job: TJob);
var
  Copy: TJob;
  Payload: string;
begin
  { The way through the text finds what was not published, before it matters elsewhere. }
  Payload := PackJob(Job);
  Copy := EmptyJob(Payload);
  UnpackObject(Copy, ParseJson(Payload)['data']);
  try
    RunJob(Copy);
  except
    on E: Exception do
    begin
      TellFailed(Copy, ErrorText(E));
      raise;
    end;
  end;
end;

procedure InsertJob(const QueueName, Payload, UniqueKey: string; Delay: Integer);
var
  Transaction: ITransaction;
  Key: TData;
begin
  Key := TData.Null;
  if UniqueKey <> '' then
    Key := UniqueKey;
  try
    { An error must not spoil a transaction around it. }
    if (UniqueKey <> '') and (DB.Connection.Level > 0) then
      Transaction := DB.Transaction;
    DB.Statement('insert into `jobs` (`queue`, `payload`, `attempts`, `available_at`, ' +
      '`created_at`, `unique_key`) values (?, ?, 0, ?, ?, ?)', [QueueName, Payload, UnixNow + Delay,
      UnixNow, Key]);
    if Transaction <> nil then
      Transaction.Commit;
  except
    on E: EDatabase do
      { The same job waits already. }
      if (UniqueKey = '') or not E.IsDuplicate then
        raise;
  end;
end;

class procedure Queue.Push(Job: TJob);
var
  Name, Connection, UniqueKey: string;
  Data: TData;
begin
  FindRoute(Job, Name, Connection);
  if Faking then
  begin
    Data := TData.Map;
    Data['job'] := Job.ClassName;
    Data['queue'] := Name;
    Data['delay'] := Job.Delay;
    Data['data'] := PackObject(Job);
    SetLength(FakePushed, Length(FakePushed) + 1);
    FakePushed[High(FakePushed)] := ToJson(Data);
    Exit;
  end;
  if Connection = 'sync' then
    PushSync(Job)
  else if Connection = 'database' then
  begin
    UniqueKey := '';
    if Job.UniqueId <> '' then
      UniqueKey := Job.ClassName + ':' + Job.UniqueId;
    InsertJob(Name, PackJob(Job), UniqueKey, Job.Delay);
  end
  else if Connection <> 'null' then
    raise EParavel.CreateFmt('There is no queue connection "%s". It can be sync, database or null.',
      [Connection]);
end;

class procedure Queue.PushOn(const QueueName: string; Job: TJob);
begin
  Job.QueueName := QueueName;
  Push(Job);
end;

class procedure Queue.Later(Seconds: Integer; Job: TJob);
begin
  Job.Delay := Seconds;
  Push(Job);
end;

class procedure Queue.Route(JobClass: TJobClass; const QueueName, Connection: string);
begin
  SetLength(Routes, Length(Routes) + 1);
  Routes[High(Routes)].JobClass := JobClass;
  Routes[High(Routes)].QueueName := QueueName;
  Routes[High(Routes)].Connection := Connection;
end;

class function Queue.Size(const QueueName: string): Integer;
begin
  Result := DB.Select('select count(*) as total from `jobs` where `queue` = ?',
    [QueueName])[0]['total'].AsInteger;
end;

class procedure Queue.CreateTables;
begin
  with Schema.CreateTable('jobs') do
  begin
    Id;
    Str('queue').Index;
    LongText('payload');
    Int('attempts');
    BigInt('reserved_at').Nullable;
    BigInt('available_at');
    BigInt('created_at');
    Str('unique_key').Nullable.Unique;
  end;
  with Schema.CreateTable('failed_jobs') do
  begin
    Id;
    Str('uuid').Unique;
    Str('connection');
    Str('queue');
    LongText('payload');
    LongText('exception');
    Timestamp('failed_at');
  end;
end;

class procedure Queue.DropTables;
begin
  Schema.DropIfExists('failed_jobs');
  Schema.DropIfExists('jobs');
end;

class procedure Queue.Fake;
begin
  Faking := True;
  FakePushed := nil;
end;

class function Queue.Pushed: TData;
var
  I: Integer;
begin
  Result := TData.List;
  for I := 0 to High(FakePushed) do
    Result.Add(ParseJson(FakePushed[I]));
end;

class procedure Queue.StopFaking;
begin
  Faking := False;
  FakePushed := nil;
end;

{ The worker }

function DefaultWork: TWorkOptions;
begin
  Result.Queues := Env('DB_QUEUE', 'default');
  Result.Tries := 1;
  Result.Timeout := 60;
  Result.Sleep := 3;
  Result.MaxJobs := 0;
  Result.MaxSeconds := 0;
  Result.Once := False;
  Result.StopWhenEmpty := False;
  Result.Force := False;
end;

{ Takes the oldest job that may run now. Several workers can ask at the same time. }
function TakeJob(const Queues: TStringArray; out Job: TReserved): Boolean;
var
  Name: string;
  Rows: TDataArray;
  Lost: Int64;
begin
  { Somebody took it so long ago that the worker must have died. }
  Lost := UnixNow - Env('DB_QUEUE_RETRY_AFTER', 90);
  for Name in Queues do
    repeat
      Rows := DB.Select('select `id`, `payload`, `attempts` from `jobs` where `queue` = ? and ' +
        '`available_at` <= ? and (`reserved_at` is null or `reserved_at` <= ?) order by `id` limit 1',
        [Trim(Name), UnixNow, Lost]);
      if Rows = nil then Break;
      Job.Id := Rows[0]['id'].AsInteger;
      Job.QueueName := Trim(Name);
      Job.Payload := Rows[0]['payload'].AsString;
      Job.Attempts := Rows[0]['attempts'].AsInteger + 1;
      { Only one worker can find the old number of attempts. }
      if DB.Statement('update `jobs` set `reserved_at` = ?, `attempts` = ? where `id` = ? and ' +
        '`attempts` = ?', [UnixNow, Job.Attempts, Job.Id, Job.Attempts - 1]) = 1 then
        Exit(True);
    until False;
  Result := False;
end;

procedure PutBack(const Job: TReserved; Seconds: Integer);
begin
  DB.Statement('update `jobs` set `reserved_at` = null, `available_at` = ? where `id` = ?',
    [UnixNow + Seconds, Job.Id]);
end;

procedure StoreFailure(const Job: TReserved; const Error: string);
var
  Transaction: ITransaction;
begin
  Transaction := DB.Transaction;
  DB.Statement('insert into `failed_jobs` (`uuid`, `connection`, `queue`, `payload`, `exception`, ' +
    '`failed_at`) values (?, ?, ?, ?, ?, ?)', [RandomToken(16), 'database', Job.QueueName,
    Job.Payload, Error, Now]);
  DB.Statement('delete from `jobs` where `id` = ?', [Job.Id]);
  Transaction.Commit;
end;

{$ifdef UNIX}
{ The job cannot be ended alone, because nobody knows what it holds. So the program ends, and
  what watches over it starts it again. }
procedure TooLong(Number: cint); cdecl;
const
  Text: string = 'A job took too long. The worker ends.'#10;
begin
  fpWrite(2, PChar(Text)^, Length(Text));
  fpKill(fpGetPid, SIGKILL);
end;

procedure StopWorking(Number: cint); cdecl;
begin
  Stopping := True;
end;
{$endif}

{ Without a limit when Seconds is 0 }
procedure SetAlarm(Seconds: Integer);
begin
  {$ifdef UNIX}
  fpSignal(SIGALRM, TooLong);
  fpAlarm(Max(Seconds, 0));
  {$endif}
end;

procedure DoJob(const Reserved: TReserved; const Options: TWorkOptions; Note: TNoteEvent);
var
  Scope: TScope;
  Job: TJob;
  Name, Error: string;
  Tries: Integer;
  Start: QWord;

  procedure Tell(const What: string);
  begin
    if Assigned(Note) then
      Note(Format('%s  %s  %s  %d ms', [FormatDateTime('hh:nn:ss', Now), Name, What,
        GetTickCount64 - Start]));
  end;

begin
  Start := GetTickCount64;
  Scope := TScope.Create;
  Job := nil;
  Error := '';
  Tries := Options.Tries;
  Name := ParseJson(Reserved.Payload)['job'].AsString;
  try
    try
      Job := EmptyJob(Reserved.Payload);
      Job.FAttempts := Reserved.Attempts;
      if Job.Tries > 0 then
        Tries := Job.Tries;
      if (Tries > 0) and (Reserved.Attempts > Tries) then
        raise EParavel.Create('It was tried too many times, or a try took too long.');
      UnpackObject(Job, ParseJson(Reserved.Payload)['data']);
      SetAlarm(IfThen(Job.Timeout > 0, Job.Timeout, Options.Timeout));
      try
        RunJob(Job);
      finally
        SetAlarm(0);
      end;
    except
      on E: Exception do
      begin
        Error := ErrorText(E);
        if E is EModelNotFound then
          { It does not come back. }
          Tries := 1;
      end;
    end;
    { What the job has left open }
    DB.RollbackAll;
    if Error = '' then
    begin
      if Job.FReleaseWanted then
      begin
        PutBack(Reserved, Job.FReleaseDelay);
        Tell('released');
      end
      else
      begin
        DB.Statement('delete from `jobs` where `id` = ?', [Reserved.Id]);
        Tell('done');
      end;
    end
    else if (Job <> nil) and not Job.FFailWanted and ((Tries <= 0) or (Reserved.Attempts < Tries)) then
    begin
      Logger.Warning(Name + ' will be tried again. ' + Error);
      PutBack(Reserved, Job.Backoff(Reserved.Attempts));
      Tell('failed, and will be tried again');
    end
    else
    begin
      Logger.Error(Name + ' failed. ' + Error);
      StoreFailure(Reserved, Error);
      if Job <> nil then
        TellFailed(Job, Error);
      Tell('failed: ' + Error);
    end;
  finally
    Logger.ClearShared;
    Lang.SetLocale('');
    Scope.Free;
  end;
end;

function RestartFile: string;
begin
  Result := BasePath('storage/queue.restart');
end;

function RestartText: string;
begin
  Result := '';
  if FileExists(RestartFile) then
    Result := ReadFileText(RestartFile);
end;

function WorkQueue(const Options: TWorkOptions; Note: TNoteEvent): Integer;
var
  Job: TReserved;
  Queues: TStringArray;
  Start: QWord;
  Restart: string;
  I: Integer;
begin
  Result := 0;
  Stopping := False;
  Queues := SplitText(Options.Queues, ',');
  Start := GetTickCount64;
  Restart := RestartText;
  while not Stopping do
  begin
    if (Options.Force or not Maintenance.IsDown) and TakeJob(Queues, Job) then
    begin
      DoJob(Job, Options, Note);
      Inc(Result);
      if Options.Once or (Options.MaxJobs > 0) and (Result >= Options.MaxJobs) then Exit;
    end
    else
    begin
      if Options.Once or Options.StopWhenEmpty then Exit;
      for I := 1 to Max(Options.Sleep, 1) * 10 do
        if not Stopping then
          Sleep(100);
    end;
    if (Options.MaxSeconds > 0) and (GetTickCount64 - Start >= QWord(Options.MaxSeconds) * 1000) then
      Exit;
    if RestartText <> Restart then Exit;
  end;
end;

{ Commands }

procedure Work(const Args: TStringArray);
var
  Options: TWorkOptions;
begin
  Options := DefaultWork;
  Options.Queues := Option(Args, 'queue', Options.Queues);
  Options.Tries := StrToIntDef(Option(Args, 'tries', ''), Options.Tries);
  Options.Timeout := StrToIntDef(Option(Args, 'timeout', ''), Options.Timeout);
  Options.Sleep := StrToIntDef(Option(Args, 'sleep', ''), Options.Sleep);
  Options.MaxJobs := StrToIntDef(Option(Args, 'max-jobs', ''), 0);
  Options.MaxSeconds := StrToIntDef(Option(Args, 'max-time', ''), 0);
  Options.Once := HasOption(Args, 'once');
  Options.StopWhenEmpty := HasOption(Args, 'stop-when-empty');
  Options.Force := HasOption(Args, 'force');
  if Options.Timeout >= Env('DB_QUEUE_RETRY_AFTER', 90) then
    raise EParavel.Create('--timeout has to be less than DB_QUEUE_RETRY_AFTER, which is 90 ' +
      'without it. Otherwise two workers would do the same job.');
  {$ifdef UNIX}
  { The job that runs is done first. }
  fpSignal(SIGTERM, StopWorking);
  fpSignal(SIGINT, StopWorking);
  {$endif}
  if not Options.Once and not Options.StopWhenEmpty then
    Say('Working on the queue ' + Options.Queues);
  WorkQueue(Options, Say);
end;

procedure ListFailed(const Args: TStringArray);
var
  Row: TData;
begin
  for Row in DB.Select('select `id`, `queue`, `payload`, `exception`, `failed_at` from ' +
    '`failed_jobs` order by `id`') do
    Say(Format('  %s  %s  %s  %s', [Row['id'].AsString, Row['failed_at'].AsString,
      ParseJson(Row['payload'].AsString)['job'].AsString, CharCopy(StringReplace(
      Row['exception'].AsString, #10, ' ', [rfReplaceAll]), 1, 100)]));
end;

{ The numbers after the command, or all of them for "all" }
function ChosenFailures(const Args: TStringArray): TDataArray;
var
  Arg: string;
  Id: Int64;
begin
  Result := nil;
  for Arg in Args do
    if Arg = 'all' then
      Exit(DB.Select('select * from `failed_jobs` order by `id`'))
    else if TryStrToInt64(Arg, Id) then
      Result := Concat(Result, DB.Select('select * from `failed_jobs` where `id` = ?', [Id]));
end;

procedure RetryFailed(const Args: TStringArray);
var
  Row: TData;
  Rows: TDataArray;
  Transaction: ITransaction;
begin
  Rows := ChosenFailures(Args);
  if Rows = nil then
    raise EParavel.Create('There is no such job. queue:failed shows the numbers, and queue:retry ' +
      'needs some of them, or all.');
  for Row in Rows do
  begin
    Transaction := DB.Transaction;
    InsertJob(Row['queue'].AsString, Row['payload'].AsString, '', 0);
    DB.Statement('delete from `failed_jobs` where `id` = ?', [Row['id']]);
    Transaction.Commit;
  end;
  Say(Format('%d jobs are in the queue again.', [Length(Rows)]));
end;

procedure ForgetFailed(const Args: TStringArray);
var
  Row: TData;
  Rows: TDataArray;
begin
  Rows := ChosenFailures(Args);
  if Rows = nil then
    raise EParavel.Create('There is no such job. queue:forget needs the numbers from ' +
      'queue:failed, or all.');
  for Row in Rows do
    DB.Statement('delete from `failed_jobs` where `id` = ?', [Row['id']]);
  Say(Format('%d failed jobs are forgotten.', [Length(Rows)]));
end;

procedure ClearQueue(const Args: TStringArray);
begin
  if Application.IsProduction and not HasOption(Args, 'force') then
    raise EParavel.Create('APP_ENV is production. Add --force to do it anyway.');
  Say(Format('%d jobs deleted.', [DB.Statement('delete from `jobs` where `queue` = ?',
    [Option(Args, 'queue', DefaultWork.Queues)])]));
end;

procedure RestartWorkers(const Args: TStringArray);
begin
  ForceDirectories(ExtractFileDir(RestartFile));
  WriteFileText(RestartFile, RandomToken(8));
  Say('The workers end after the job that they do now.');
end;

initialization
  RegisterCommand('queue:work', 'Do the jobs of the queue: --queue=default --tries=1 --timeout=60 ' +
    '--sleep=3 --once --stop-when-empty --max-jobs=0 --max-time=0 --force', Work);
  RegisterCommand('queue:failed', 'Show the jobs that have failed', ListFailed);
  RegisterCommand('queue:retry', 'Try failed jobs again: 5 or all', RetryFailed);
  RegisterCommand('queue:forget', 'Forget failed jobs: 5 or all', ForgetFailed);
  RegisterCommand('queue:clear', 'Delete the jobs that wait: --queue=default', ClearQueue);
  RegisterCommand('queue:restart', 'End the workers, so that they start with a new program',
    RestartWorkers);
end.
