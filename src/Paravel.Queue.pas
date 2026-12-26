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
    mongodb    the same in a collection of MongoDB, with the unit Paravel.MongoQueue
    null       never

  Jobs one after the other, where the next one starts when the one before it is done:

    Queue.Chain([Download, Resize, Publish]);

  Many jobs whose end somebody waits for. The table is made with Queue.CreateBatchTable:

    Batch := Queue.Batch(Jobs).Named('Import').OnSuccess(TellUser).Dispatch;
    Queue.FindBatch(Batch.Id).Progress     // 0 to 100

  What comes at the end is a job as well, because it may run in another program. Its Batch says
  how it went, and its Cause is the error.

  A job that fails is tried again, as often as Tries says. After that it is in the table
  failed_jobs, and queue:retry gives it another chance. }
unit Paravel.Queue;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support, Paravel.Database;

type
  TJob = class;
  TJobs = array of TJob;

  { Jobs that belong together. The numbers are those of the moment when it was read. }
  TBatch = class(TDataObject)
  private
    FId, FName: string;
    FTotal, FPending, FFailed: Integer;
    FCreated, FCancelled, FFinished: TData;
  public
    { Reads the numbers again }
    procedure Refresh;
    { More jobs, for a job that finds out what there is to do }
    procedure Add(const Jobs: array of TJob);
    { The jobs that wait still run, so they have to look at Batch.IsCancelled. }
    procedure Cancel;
    { In percent }
    function Progress: Integer;
    { Done or failed }
    function Processed: Integer;
    { All jobs have run, though some may have failed }
    function IsFinished: Boolean;
    function IsCancelled: Boolean;
    function ToData: TData; override;
    function GetMember(const Name: string; out Value: TData): Boolean; override;
    property Id: string read FId;
    property Name: string read FName;
    property Total: Integer read FTotal;
    { Those that have not succeeded, also the failed ones }
    property Pending: Integer read FPending;
    property Failed: Integer read FFailed;
  end;

  { What Queue.Batch returns, up to Dispatch }
  IBatchPlan = interface
    function Named(const Name: string): IBatchPlan;
    function OnQueue(const QueueName: string): IBatchPlan;
    function OnConnection(const Connection: string): IBatchPlan;
    { When all jobs have succeeded }
    function OnSuccess(Job: TJob): IBatchPlan;
    { When the first one fails }
    function OnFailure(Job: TJob): IBatchPlan;
    { When all have run, however they ended }
    function OnFinish(Job: TJob): IBatchPlan;
    { Without it, the first job that fails cancels the batch. }
    function AllowFailures: IBatchPlan;
    function Dispatch: TBatch;
  end;

  {$M+}
  TJob = class(TDataObject)
  private
    FQueueName, FConnection: string;
    FDelay, FAttempts, FReleaseDelay: Integer;
    FReleaseWanted, FFailWanted: Boolean;
    FFailText, FCause, FBatchId: string;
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
    { The batch that it belongs to, or whose end it is for. nil without one. It is read each
      time, so keep it in a variable. }
    function Batch: TBatch;
    { For the job that comes when another one has failed: the error }
    property Cause: string read FCause;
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
    { One after the other. When one fails for good, those after it are left out, and OnFailure is
      done. UniqueId does not matter here. }
    class procedure Chain(const Jobs: array of TJob; OnFailure: TJob = nil); static;
    { Many at the same time. UniqueId does not matter here. }
    class function Batch(const Jobs: array of TJob): IBatchPlan; static;
    { nil when there is none }
    class function FindBatch(const Id: string): TBatch; static;
    { Where all jobs of a class go, so that not each Push has to say it }
    class procedure Route(JobClass: TJobClass; const QueueName: string;
      const Connection: string = ''); static;
    { How many wait. Without a Connection, it is the one from .env. }
    class function Size(const QueueName: string = 'default';
      const Connection: string = ''): Integer; static;
    { The tables jobs and failed_jobs of the connection database, for a migration }
    class procedure CreateTables; static;
    class procedure DropTables; static;
    { The table job_batches }
    class procedure CreateBatchTable; static;
    class procedure DropBatchTable; static;
    { For tests: jobs are written down and not done. }
    class procedure Fake; static;
    { Maps with job, queue, delay and data. The first job of a chain has chain, a list of the
      names after it. A job of a batch has batch, the name of the batch. }
    class function Pushed: TData; static;
    class procedure StopFaking; static;
  end;

  { A job that a worker has taken }
  TReservedJob = record
    Id, QueueName, Payload: string;
    { With this one }
    Attempts: Integer;
  end;

  { Where jobs wait. The store database is here, and Paravel.MongoQueue has another one. Several
    workers use it at the same time, and each of them can end at any moment. }
  TQueueStore = class
  public
    { Leaves the job out when another one with this UniqueKey is there. '' for any number }
    procedure Insert(const QueueName, Payload, UniqueKey: string; Delay: Integer); virtual; abstract;
    { The oldest job that may run now. One that was taken RetryAfter seconds ago counts too,
      because its worker must have died. }
    function Take(const QueueName: string; RetryAfter: Integer; out Job: TReservedJob): Boolean;
      virtual; abstract;
    procedure PutBack(const Job: TReservedJob; Seconds: Integer); virtual; abstract;
    { Takes a job away that has ended, stores what comes next with StoreFollowing and returns the
      same. With an Error, the job is written down as failed. Does nothing when another worker has
      the job by now. }
    function Finish(const Job: TReservedJob; const Error: string): TDataArray; virtual; abstract;
    { How many wait or run }
    function Size(const QueueName: string): Integer; virtual; abstract;
    { Returns how many it has deleted }
    function Clear(const QueueName: string): Integer; virtual; abstract;
    { Maps with id, queue, payload, exception and failed_at }
    function Failures: TDataArray; virtual; abstract;
    { nil when there is none }
    function FindFailure(const Id: string): TDataArray; virtual; abstract;
    { Puts a failed job into its queue again }
    procedure Retry(const Failure: TData); virtual; abstract;
    procedure Forget(const Failure: TData); virtual; abstract;
  end;

  TWorkOptions = record
    { The name of the store }
    Connection: string;
    { In the order of their importance, with commas }
    Queues: string;
    Tries, Timeout, Sleep, MaxJobs, MaxSeconds: Integer;
    { One job, or all until there are no more }
    Once, StopWhenEmpty: Boolean;
    { Also while the program is down for maintenance }
    Force: Boolean;
  end;

procedure RegisterJob(JobClass: TJobClass);
{ Name is for QUEUE_CONNECTION. }
procedure RegisterQueueStore(const Name: string; Store: TQueueStore);
{ Raises an error when there is none }
function FindQueueStore(const Name: string): TQueueStore;
{ For a store: puts what comes after a job into the queues, and returns it. Error is '' when the
  job was done. }
function StoreFollowing(const Payload: TData; const Error: string): TDataArray;
{ Does those of the jobs that are for now }
procedure RunPlans(const Plans: TDataArray);
{ Published properties as a map, and back again. A model becomes its key. }
function PackObject(Item: TDataObject): TData;
procedure UnpackObject(Item: TDataObject; const Data: TData);

function DefaultWork: TWorkOptions;
{ Does the jobs that wait. Returns how many. Note gets a line for each one. }
function WorkQueue(const Options: TWorkOptions; Note: TNoteEvent = nil): Integer;

implementation

uses
  StrUtils, Classes, TypInfo, DateUtils, Math, Paravel.Platform, Paravel.Model,
  Paravel.Lang, Paravel.Logging, Paravel.Maintenance, Paravel.Application;

type
  TQueueRoute = record
    JobClass: TJobClass;
    QueueName, Connection: string;
  end;

  TNamedStore = record
    Name: string;
    Store: TQueueStore;
  end;

  { The tables jobs and failed_jobs }
  TTableStore = class(TQueueStore)
  public
    procedure Insert(const QueueName, Payload, UniqueKey: string; Delay: Integer); override;
    function Take(const QueueName: string; RetryAfter: Integer; out Job: TReservedJob): Boolean;
      override;
    procedure PutBack(const Job: TReservedJob; Seconds: Integer); override;
    function Finish(const Job: TReservedJob; const Error: string): TDataArray; override;
    function Size(const QueueName: string): Integer; override;
    function Clear(const QueueName: string): Integer; override;
    function Failures: TDataArray; override;
    function FindFailure(const Id: string): TDataArray; override;
    procedure Retry(const Failure: TData); override;
    procedure Forget(const Failure: TData); override;
  end;

var
  Stores: array of TNamedStore;
  JobClasses: array of TJobClass;
  Routes: array of TQueueRoute;
  Faking: Boolean = False;
  FakePushed: TStringArray;
  Stopping: Boolean = False;

function UnixNow: Int64;
begin
  Result := DateTimeToUnix(Now, False);
end;

{ Stores }

procedure RegisterQueueStore(const Name: string; Store: TQueueStore);
begin
  SetLength(Stores, Length(Stores) + 1);
  Stores[High(Stores)].Name := Name;
  Stores[High(Stores)].Store := Store;
end;

function FindQueueStore(const Name: string): TQueueStore;
var
  Item: TNamedStore;
  Names: string;
begin
  Names := 'sync, null';
  for Item in Stores do
  begin
    if Item.Name = Name then Exit(Item.Store);
    Names := Names + ', ' + Item.Name;
  end;
  if Name = 'mongodb' then
    raise EParavel.Create('The queue connection mongodb needs Paravel.MongoQueue in the uses ' +
      'clause of the program.');
  raise EParavel.CreateFmt('There is no queue connection "%s". It can be %s.', [Name, Names]);
end;

{ For workers and commands. With sync, only jobs that ask for another connection wait. }
function UsualConnection: string;
begin
  Result := Env('QUEUE_CONNECTION', 'sync');
  if (Result = 'sync') or (Result = 'null') then
    Result := 'database';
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

{ What is stored for a job. Besides these, there can be

    chain       a list of planned jobs that come after it, and chain_failure, one for an error
    batch       the number of the batch whose job it is
    of_batch    the same for a job that comes at the end of a batch
    cause       the error that it is about }
function PackJob(Job: TJob): TData;
begin
  FindJobClass(Job.ClassName);
  Result := TData.Map;
  Result['uuid'] := RandomToken(16);
  Result['job'] := Job.ClassName;
  Result['data'] := PackObject(Job);
end;

{ Without the properties, so that Failed can be called when a model is gone }
function EmptyJob(const Payload: TData): TJob;
begin
  Result := FindJobClass(Payload['job'].AsString).Create;
  Result.FCause := Payload['cause'].AsString;
  Result.FBatchId := Payload['batch'].AsString + Payload['of_batch'].AsString;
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

{ A job that is ready to go into its queue, now or after another one }
function PlanJob(Job: TJob): TData;
var
  Name, Connection: string;
begin
  FindRoute(Job, Name, Connection);
  Result := TData.Map;
  Result['queue'] := Name;
  Result['connection'] := Connection;
  Result['delay'] := Job.Delay;
  Result['payload'] := PackJob(Job);
end;

procedure RunNow(const Payload: string); forward;

{ Puts a planned job into its queue, unless it is for now }
procedure StorePlan(const Plan: TData; const UniqueKey: string = '');
var
  Connection: string;
begin
  Connection := Plan['connection'].AsString;
  if (Connection <> 'sync') and (Connection <> 'null') then
    FindQueueStore(Connection).Insert(Plan['queue'].AsString, ToJson(Plan['payload']), UniqueKey,
      Plan['delay'].AsInteger);
end;

{ Does a planned job, if it is for now. This is apart from StorePlan, because the jobs must not
  run in the transaction that stores the others. }
procedure RunPlan(const Plan: TData);
begin
  if Plan['connection'].AsString = 'sync' then
    RunNow(ToJson(Plan['payload']));
end;

procedure RememberPlan(const Plan: TData);
var
  Data, Names: TData;
  I: Integer;
begin
  Data := TData.Map;
  Data['job'] := Plan['payload']['job'];
  Data['queue'] := Plan['queue'];
  Data['delay'] := Plan['delay'];
  Data['data'] := Plan['payload']['data'];
  if Plan['payload'].Has('chain') then
  begin
    Names := TData.List;
    for I := 0 to Plan['payload']['chain'].Count - 1 do
      Names.Add(Plan['payload']['chain'].At(I)['payload']['job']);
    Data['chain'] := Names;
  end;
  if Plan.Has('batch') then
    Data['batch'] := Plan['batch'];
  SetLength(FakePushed, Length(FakePushed) + 1);
  FakePushed[High(FakePushed)] := ToJson(Data);
end;

class procedure Queue.Push(Job: TJob);
var
  Plan: TData;
  UniqueKey: string;
begin
  Plan := PlanJob(Job);
  if Faking then
  begin
    RememberPlan(Plan);
    Exit;
  end;
  UniqueKey := '';
  if Job.UniqueId <> '' then
    UniqueKey := Job.ClassName + ':' + Job.UniqueId;
  StorePlan(Plan, UniqueKey);
  RunPlan(Plan);
end;

class procedure Queue.PushSync(Job: TJob);
begin
  RunNow(ToJson(PackJob(Job)));
end;

{ Chains }

class procedure Queue.Chain(const Jobs: array of TJob; OnFailure: TJob);
var
  Plan, Rest: TData;
  I: Integer;
begin
  if Length(Jobs) = 0 then Exit;
  Plan := PlanJob(Jobs[0]);
  Rest := TData.List;
  for I := 1 to High(Jobs) do
    Rest.Add(PlanJob(Jobs[I]));
  Plan['payload']['chain'] := Rest;
  if OnFailure <> nil then
    Plan['payload']['chain_failure'] := PlanJob(OnFailure);
  if Faking then
  begin
    RememberPlan(Plan);
    Exit;
  end;
  StorePlan(Plan);
  RunPlan(Plan);
end;

{ The next job of the chain takes the rest of it along. }
procedure AddNext(const Payload: TData; var Plans: TDataArray);
var
  Plan, Rest: TData;
  I: Integer;
begin
  if not Payload.Has('chain') or (Payload['chain'].Count = 0) then Exit;
  Plan := Payload['chain'].At(0);
  Rest := TData.List;
  for I := 1 to Payload['chain'].Count - 1 do
    Rest.Add(Payload['chain'].At(I));
  Plan['payload']['chain'] := Rest;
  if Payload.Has('chain_failure') then
    Plan['payload']['chain_failure'] := Payload['chain_failure'];
  Plans := Concat(Plans, [Plan]);
end;

{ Batches }

type
  TBatchPlan = class(TInterfacedObject, IBatchPlan)
  private
    { Copies, because the jobs may be gone before Dispatch }
    FJobs: TDataArray;
    FName, FQueueName, FConnection: string;
    FOptions: TData;
  public
    constructor Create(const Jobs: array of TJob);
    function Named(const Name: string): IBatchPlan;
    function OnQueue(const QueueName: string): IBatchPlan;
    function OnConnection(const Connection: string): IBatchPlan;
    function OnSuccess(Job: TJob): IBatchPlan;
    function OnFailure(Job: TJob): IBatchPlan;
    function OnFinish(Job: TJob): IBatchPlan;
    function AllowFailures: IBatchPlan;
    function Dispatch: TBatch; reintroduce;
  end;

function PlanJobs(const Jobs: array of TJob): TDataArray;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Jobs));
  for I := 0 to High(Jobs) do
    Result[I] := PlanJob(Jobs[I]);
end;

procedure RunPlans(const Plans: TDataArray);
var
  Plan: TData;
begin
  for Plan in Plans do
    RunPlan(Plan);
end;

{ One job of a batch must not keep the others from running. Its error is counted, and is in the
  log. }
procedure RunBatchPlans(const Plans: TDataArray);
var
  Plan: TData;
begin
  for Plan in Plans do
    try
      RunPlan(Plan);
    except
      on E: Exception do
        Logger.Error(Plan['payload']['job'].AsString + ' failed. ' + ErrorText(E));
    end;
end;

{ The numbers of the batch have to change in one transaction with its jobs. }
procedure CheckBatch(const Plan: TData);
begin
  if (Plan['connection'].AsString <> 'sync') and (Plan['connection'].AsString <> 'database') then
    raise EParavel.CreateFmt('A batch cannot have jobs in the queue connection %s. It can be ' +
      'database or sync.', [Plan['connection'].AsString]);
end;

procedure StoreBatchPlans(const Plans: TDataArray; const Id: string);
var
  Plan: TData;
begin
  for Plan in Plans do
  begin
    Plan['payload']['batch'] := Id;
    StorePlan(Plan);
  end;
end;

constructor TBatchPlan.Create(const Jobs: array of TJob);
begin
  inherited Create;
  FJobs := PlanJobs(Jobs);
  FOptions := TData.Map;
end;

function TBatchPlan.Named(const Name: string): IBatchPlan;
begin
  FName := Name;
  Result := Self;
end;

function TBatchPlan.OnQueue(const QueueName: string): IBatchPlan;
begin
  FQueueName := QueueName;
  Result := Self;
end;

function TBatchPlan.OnConnection(const Connection: string): IBatchPlan;
begin
  FConnection := Connection;
  Result := Self;
end;

function TBatchPlan.OnSuccess(Job: TJob): IBatchPlan;
begin
  FOptions['success'] := PlanJob(Job);
  Result := Self;
end;

function TBatchPlan.OnFailure(Job: TJob): IBatchPlan;
begin
  FOptions['failure'] := PlanJob(Job);
  Result := Self;
end;

function TBatchPlan.OnFinish(Job: TJob): IBatchPlan;
begin
  FOptions['finish'] := PlanJob(Job);
  Result := Self;
end;

function TBatchPlan.AllowFailures: IBatchPlan;
begin
  FOptions['allow_failures'] := True;
  Result := Self;
end;

{ What comes at the end of a batch }
procedure AddEnding(const Id: string; const Options: TData; const Name, Cause: string;
  var Plans: TDataArray);
begin
  if not Options.Has(Name) then Exit;
  Options[Name]['payload']['of_batch'] := Id;
  if Cause <> '' then
    Options[Name]['payload']['cause'] := Cause;
  Plans := Concat(Plans, [Options[Name]]);
end;

function TBatchPlan.Dispatch: TBatch;
var
  Transaction: ITransaction;
  Plan: TData;
  Id: string;
  Finished: TData;
  Ending: TDataArray;
begin
  for Plan in FJobs do
  begin
    if FQueueName <> '' then
      Plan['queue'] := FQueueName;
    if FConnection <> '' then
      Plan['connection'] := FConnection;
    if Plan['connection'].AsString = 'null' then
      raise EParavel.Create('A batch would never end with the queue connection null.');
    CheckBatch(Plan);
  end;
  Id := RandomToken(16);
  if Faking then
  begin
    for Plan in FJobs do
    begin
      Plan['batch'] := FName;
      RememberPlan(Plan);
    end;
    Result := TBatch.Create;
    Result.FId := Id;
    Result.FName := FName;
    Result.FTotal := Length(FJobs);
    Result.FPending := Result.FTotal;
    Exit;
  end;
  Finished := TData.Null;
  Ending := nil;
  if FJobs = nil then
  begin
    { Nothing to do is also a success. }
    Finished := UnixNow;
    AddEnding(Id, FOptions, 'success', '', Ending);
    AddEnding(Id, FOptions, 'finish', '', Ending);
  end;
  Transaction := DB.Transaction;
  DB.Statement('insert into `job_batches` (`id`, `name`, `total_jobs`, `pending_jobs`, ' +
    '`failed_jobs`, `options`, `created_at`, `finished_at`) values (?, ?, ?, ?, 0, ?, ?, ?)',
    [Id, FName, Length(FJobs), Length(FJobs), ToJson(FOptions), UnixNow, Finished]);
  StoreBatchPlans(FJobs, Id);
  for Plan in Ending do
    StorePlan(Plan);
  Transaction.Commit;
  RunBatchPlans(FJobs);
  RunPlans(Ending);
  Result := Queue.FindBatch(Id);
end;

{ Counts a job of a batch that has ended, and finds what comes now. This has to be in a
  transaction: the row stays locked from the update on, so exactly one job is the last one. }
procedure CountInBatch(const Id, Error: string; var Plans: TDataArray);
var
  Rows: TDataArray;
  Row, Options: TData;
begin
  if Error = '' then
    DB.Statement('update `job_batches` set `pending_jobs` = `pending_jobs` - 1 where `id` = ?', [Id])
  else
    DB.Statement('update `job_batches` set `failed_jobs` = `failed_jobs` + 1 where `id` = ?', [Id]);
  Rows := DB.Select('select * from `job_batches` where `id` = ?', [Id]);
  { Somebody has deleted it. }
  if Rows = nil then Exit;
  Row := Rows[0];
  Options := ParseJson(Row['options'].AsString);
  if Error <> '' then
  begin
    if not Options['allow_failures'].AsBoolean then
      DB.Statement('update `job_batches` set `cancelled_at` = ? where `id` = ? and ' +
        '`cancelled_at` is null', [UnixNow, Id]);
    if Row['failed_jobs'].AsInteger = 1 then
      AddEnding(Id, Options, 'failure', Error, Plans);
  end
  else if Row['pending_jobs'].AsInteger = 0 then
    AddEnding(Id, Options, 'success', '', Plans);
  { Not again after queue:retry }
  if (Row['pending_jobs'].AsInteger = Row['failed_jobs'].AsInteger) and
    Row['finished_at'].IsNull then
  begin
    DB.Statement('update `job_batches` set `finished_at` = ? where `id` = ?', [UnixNow, Id]);
    AddEnding(Id, Options, 'finish', '', Plans);
  end;
end;

{ Stores what comes after a job that has ended for good, and returns what RunPlans has to do
  after the transaction. Error is '' when it was done. }
function StoreFollowing(const Payload: TData; const Error: string): TDataArray;
var
  Plan: TData;
begin
  Result := nil;
  if Error = '' then
    AddNext(Payload, Result)
  else if Payload.Has('chain_failure') then
  begin
    Plan := Payload['chain_failure'];
    Plan['payload']['cause'] := Error;
    Result := Concat(Result, [Plan]);
  end;
  if Payload.Has('batch') then
    CountInBatch(Payload['batch'].AsString, Error, Result);
  for Plan in Result do
    StorePlan(Plan);
end;

procedure Follow(const Payload: TData; const Error: string);
var
  Transaction: ITransaction;
  Plans: TDataArray;
begin
  { Most jobs need no database for this. }
  if not Payload.Has('chain') and not Payload.Has('batch') then Exit;
  if Payload.Has('batch') then
    Transaction := DB.Transaction;
  Plans := StoreFollowing(Payload, Error);
  if Transaction <> nil then
    Transaction.Commit;
  RunPlans(Plans);
end;

{ The way through the text finds what was not published, before it matters elsewhere. }
procedure RunNow(const Payload: string);
var
  Data: TData;
  Job: TJob;
begin
  Data := ParseJson(Payload);
  Job := EmptyJob(Data);
  try
    UnpackObject(Job, Data['data']);
    RunJob(Job);
  except
    on E: Exception do
    begin
      TellFailed(Job, ErrorText(E));
      Follow(Data, ErrorText(E));
      raise;
    end;
  end;
  Follow(Data, '');
end;

class function Queue.Batch(const Jobs: array of TJob): IBatchPlan;
begin
  Result := TBatchPlan.Create(Jobs);
end;

procedure ReadBatch(Batch: TBatch; const Row: TData);
begin
  Batch.FId := Row['id'].AsString;
  Batch.FName := Row['name'].AsString;
  Batch.FTotal := Row['total_jobs'].AsInteger;
  Batch.FPending := Row['pending_jobs'].AsInteger;
  Batch.FFailed := Row['failed_jobs'].AsInteger;
  Batch.FCreated := Row['created_at'];
  Batch.FCancelled := Row['cancelled_at'];
  Batch.FFinished := Row['finished_at'];
end;

class function Queue.FindBatch(const Id: string): TBatch;
var
  Rows: TDataArray;
begin
  Rows := DB.Select('select * from `job_batches` where `id` = ?', [Id]);
  if Rows = nil then Exit(nil);
  Result := TBatch.Create;
  ReadBatch(Result, Rows[0]);
end;

procedure TBatch.Refresh;
var
  Rows: TDataArray;
begin
  Rows := DB.Select('select * from `job_batches` where `id` = ?', [FId]);
  if Rows <> nil then
    ReadBatch(Self, Rows[0]);
end;

procedure TBatch.Add(const Jobs: array of TJob);
var
  Plan: TData;
  Plans: TDataArray;
  Transaction: ITransaction;
begin
  Plans := PlanJobs(Jobs);
  for Plan in Plans do
    CheckBatch(Plan);
  Transaction := DB.Transaction;
  DB.Statement('update `job_batches` set `total_jobs` = `total_jobs` + ?, `pending_jobs` = ' +
    '`pending_jobs` + ?, `finished_at` = null where `id` = ?', [Length(Plans), Length(Plans), FId]);
  StoreBatchPlans(Plans, FId);
  Transaction.Commit;
  RunBatchPlans(Plans);
  Refresh;
end;

procedure TBatch.Cancel;
begin
  DB.Statement('update `job_batches` set `cancelled_at` = ? where `id` = ? and `cancelled_at` ' +
    'is null', [UnixNow, FId]);
  Refresh;
end;

function TBatch.Processed: Integer;
begin
  Result := FTotal - FPending + FFailed;
end;

function TBatch.Progress: Integer;
begin
  Result := 100;
  if FTotal > 0 then
    Result := Processed * 100 div FTotal;
end;

function TBatch.IsFinished: Boolean;
begin
  Result := not FFinished.IsNull;
end;

function TBatch.IsCancelled: Boolean;
begin
  Result := not FCancelled.IsNull;
end;

{ Seconds since 1970 as a date, or NULL }
function MomentOf(const Value: TData): TData;
begin
  Result := TData.Null;
  if not Value.IsNull then
    Result := UnixToDateTime(Value.AsInteger, False);
end;

function TBatch.ToData: TData;
begin
  Result := TData.Map;
  Result['id'] := FId;
  Result['name'] := FName;
  Result['total'] := FTotal;
  Result['pending'] := FPending;
  Result['failed'] := FFailed;
  Result['processed'] := Processed;
  Result['progress'] := Progress;
  Result['created_at'] := MomentOf(FCreated);
  Result['cancelled_at'] := MomentOf(FCancelled);
  Result['finished_at'] := MomentOf(FFinished);
end;

function TBatch.GetMember(const Name: string; out Value: TData): Boolean;
var
  Data: TData;
begin
  Data := ToData;
  Result := Data.Has(SnakeCase(Name));
  if Result then
    Value := Data[SnakeCase(Name)];
end;

function TJob.Batch: TBatch;
begin
  Result := nil;
  if FBatchId <> '' then
    Result := Queue.FindBatch(FBatchId);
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

class function Queue.Size(const QueueName, Connection: string): Integer;
begin
  if Connection = '' then
    Result := FindQueueStore(UsualConnection).Size(QueueName)
  else
    Result := FindQueueStore(Connection).Size(QueueName);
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

class procedure Queue.CreateBatchTable;
begin
  with Schema.CreateTable('job_batches') do
  begin
    Str('id').Primary;
    Str('name');
    Int('total_jobs');
    Int('pending_jobs');
    Int('failed_jobs');
    LongText('options');
    BigInt('created_at');
    BigInt('cancelled_at').Nullable;
    BigInt('finished_at').Nullable;
  end;
end;

class procedure Queue.DropBatchTable;
begin
  Schema.DropIfExists('job_batches');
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

{ The tables }

procedure TTableStore.Insert(const QueueName, Payload, UniqueKey: string; Delay: Integer);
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

function TTableStore.Take(const QueueName: string; RetryAfter: Integer;
  out Job: TReservedJob): Boolean;
var
  Rows: TDataArray;
begin
  repeat
    Rows := DB.Select('select `id`, `payload`, `attempts` from `jobs` where `queue` = ? and ' +
      '`available_at` <= ? and (`reserved_at` is null or `reserved_at` <= ?) order by `id` limit 1',
      [QueueName, UnixNow, UnixNow - RetryAfter]);
    if Rows = nil then Exit(False);
    Job.Id := Rows[0]['id'].AsString;
    Job.QueueName := QueueName;
    Job.Payload := Rows[0]['payload'].AsString;
    Job.Attempts := Rows[0]['attempts'].AsInteger + 1;
    { Only one worker can find the old number of attempts. }
  until DB.Statement('update `jobs` set `reserved_at` = ?, `attempts` = ? where `id` = ? and ' +
    '`attempts` = ?', [UnixNow, Job.Attempts, StrToInt64(Job.Id), Job.Attempts - 1]) = 1;
  Result := True;
end;

procedure TTableStore.PutBack(const Job: TReservedJob; Seconds: Integer);
begin
  DB.Statement('update `jobs` set `reserved_at` = null, `available_at` = ? where `id` = ?',
    [UnixNow + Seconds, StrToInt64(Job.Id)]);
end;

function TTableStore.Finish(const Job: TReservedJob; const Error: string): TDataArray;
var
  Transaction: ITransaction;
begin
  Result := nil;
  Transaction := DB.Transaction;
  { A row that is gone was given to another worker, because this one took too long. That one says
    what comes next. }
  if DB.Statement('delete from `jobs` where `id` = ? and `attempts` = ?', [StrToInt64(Job.Id),
    Job.Attempts]) = 1 then
  begin
    if Error <> '' then
      DB.Statement('insert into `failed_jobs` (`uuid`, `connection`, `queue`, `payload`, ' +
        '`exception`, `failed_at`) values (?, ?, ?, ?, ?, ?)', [RandomToken(16), 'database',
        Job.QueueName, Job.Payload, Error, Now]);
    Result := StoreFollowing(ParseJson(Job.Payload), Error);
  end;
  Transaction.Commit;
end;

function TTableStore.Size(const QueueName: string): Integer;
begin
  Result := DB.Select('select count(*) as total from `jobs` where `queue` = ?',
    [QueueName])[0]['total'].AsInteger;
end;

function TTableStore.Clear(const QueueName: string): Integer;
begin
  Result := DB.Statement('delete from `jobs` where `queue` = ?', [QueueName]);
end;

function TTableStore.Failures: TDataArray;
begin
  Result := DB.Select('select * from `failed_jobs` order by `id`');
end;

function TTableStore.FindFailure(const Id: string): TDataArray;
var
  Number: Int64;
begin
  Result := nil;
  if TryStrToInt64(Id, Number) then
    Result := DB.Select('select * from `failed_jobs` where `id` = ?', [Number]);
end;

procedure TTableStore.Retry(const Failure: TData);
var
  Payload: TData;
  Transaction: ITransaction;
begin
  Transaction := DB.Transaction;
  Insert(Failure['queue'].AsString, Failure['payload'].AsString, '', 0);
  Forget(Failure);
  Payload := ParseJson(Failure['payload'].AsString);
  { It waits again, and the batch may succeed after all. }
  if Payload.Has('batch') then
    DB.Statement('update `job_batches` set `failed_jobs` = `failed_jobs` - 1, `cancelled_at` = ' +
      'null where `id` = ?', [Payload['batch']]);
  Transaction.Commit;
end;

procedure TTableStore.Forget(const Failure: TData);
begin
  DB.Statement('delete from `failed_jobs` where `id` = ?', [Failure['id']]);
end;

{ The worker }

function DefaultWork: TWorkOptions;
begin
  Result.Connection := UsualConnection;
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

{ The seconds after which the worker of a job counts as dead }
function RetryAfter: Integer;
begin
  Result := Env('DB_QUEUE_RETRY_AFTER', 90);
end;

procedure StopWorking;
begin
  Stopping := True;
end;

{ The job cannot be ended alone, because nobody knows what it holds. So the program ends, and
  what watches over it starts it again. Without a limit when Seconds is 0 }
procedure SetAlarm(Seconds: Integer);
begin
  EndAfter(Seconds, 'A job took too long. The worker ends.'#10);
end;

procedure DoJob(Store: TQueueStore; const Reserved: TReservedJob; const Options: TWorkOptions;
  Note: TNoteEvent);
var
  Scope: TScope;
  Job: TJob;
  Name, Error: string;
  Tries: Integer;
  Start: QWord;
  Following: TDataArray;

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
  Following := nil;
  Tries := Options.Tries;
  Name := ParseJson(Reserved.Payload)['job'].AsString;
  try
    try
      Job := EmptyJob(ParseJson(Reserved.Payload));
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
        Store.PutBack(Reserved, Job.FReleaseDelay);
        Tell('released');
      end
      else
      begin
        Following := Store.Finish(Reserved, '');
        Tell('done');
      end;
    end
    else if (Job <> nil) and not Job.FFailWanted and ((Tries <= 0) or (Reserved.Attempts < Tries)) then
    begin
      Logger.Warning(Name + ' will be tried again. ' + Error);
      Store.PutBack(Reserved, Job.Backoff(Reserved.Attempts));
      Tell('failed, and will be tried again');
    end
    else
    begin
      Logger.Error(Name + ' failed. ' + Error);
      Following := Store.Finish(Reserved, Error);
      if Job <> nil then
        TellFailed(Job, Error);
      Tell('failed: ' + Error);
    end;
    try
      RunPlans(Following);
    except
      on E: Exception do
        Logger.Error('What comes after ' + Name + ' failed. ' + ErrorText(E));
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
  Store: TQueueStore;
  Job: TReservedJob;
  Queues: TStringArray;
  Start: QWord;
  Restart: string;
  I: Integer;

  function TakeJob: Boolean;
  var
    Name: string;
  begin
    for Name in Queues do
      if Store.Take(Trim(Name), RetryAfter, Job) then Exit(True);
    Result := False;
  end;

begin
  Result := 0;
  Stopping := False;
  Store := FindQueueStore(Options.Connection);
  Queues := SplitText(Options.Queues, ',');
  Start := GetTickCount64;
  Restart := RestartText;
  while not Stopping do
  begin
    if (Options.Force or not Maintenance.IsDown) and TakeJob then
    begin
      DoJob(Store, Job, Options, Note);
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
  Options.Connection := Option(Args, 'connection', Options.Connection);
  Options.Queues := Option(Args, 'queue', Options.Queues);
  Options.Tries := StrToIntDef(Option(Args, 'tries', ''), Options.Tries);
  Options.Timeout := StrToIntDef(Option(Args, 'timeout', ''), Options.Timeout);
  Options.Sleep := StrToIntDef(Option(Args, 'sleep', ''), Options.Sleep);
  Options.MaxJobs := StrToIntDef(Option(Args, 'max-jobs', ''), 0);
  Options.MaxSeconds := StrToIntDef(Option(Args, 'max-time', ''), 0);
  Options.Once := HasOption(Args, 'once');
  Options.StopWhenEmpty := HasOption(Args, 'stop-when-empty');
  Options.Force := HasOption(Args, 'force');
  if Options.Timeout >= RetryAfter then
    raise EParavel.Create('--timeout has to be less than DB_QUEUE_RETRY_AFTER, which is 90 ' +
      'without it. Otherwise two workers would do the same job.');
  { The job that runs is done first. }
  WhenStopped(StopWorking);
  if not Options.Once and not Options.StopWhenEmpty then
    Say('Working on the queue ' + Options.Queues);
  WorkQueue(Options, Say);
end;

{ The store of --connection, or the usual one }
function StoreOf(const Args: TStringArray): TQueueStore;
begin
  Result := FindQueueStore(Option(Args, 'connection', UsualConnection));
end;

procedure ListFailed(const Args: TStringArray);
var
  Row: TData;
begin
  for Row in StoreOf(Args).Failures do
    Say(Format('  %s  %s  %s  %s', [Row['id'].AsString, Row['failed_at'].AsString,
      ParseJson(Row['payload'].AsString)['job'].AsString, CharCopy(StringReplace(
      Row['exception'].AsString, #10, ' ', [rfReplaceAll]), 1, 100)]));
end;

{ Those after the command, or all of them for "all" }
function ChosenFailures(const Args: TStringArray): TDataArray;
var
  Arg: string;
  Store: TQueueStore;
begin
  Result := nil;
  Store := StoreOf(Args);
  for Arg in Args do
    if Arg = 'all' then
      Exit(Store.Failures)
    else if not StartsWith('--', Arg) then
      Result := Concat(Result, Store.FindFailure(Arg));
end;

function FailuresOfBatch(const Id: string): TDataArray;
var
  Row: TData;
begin
  Result := nil;
  for Row in FindQueueStore('database').Failures do
    if ParseJson(Row['payload'].AsString)['batch'].AsString = Id then
      Result := Concat(Result, [Row]);
end;

procedure RetryFailed(const Args: TStringArray);
var
  Row: TData;
  Rows: TDataArray;
  Store: TQueueStore;
begin
  Store := StoreOf(Args);
  if Option(Args, 'batch', '') <> '' then
  begin
    Store := FindQueueStore('database');
    Rows := FailuresOfBatch(Option(Args, 'batch', ''));
  end
  else
    Rows := ChosenFailures(Args);
  if Rows = nil then
    raise EParavel.Create('There is no such job. queue:failed shows the ids, and queue:retry ' +
      'needs some of them, all, or --batch=.');
  for Row in Rows do
    Store.Retry(Row);
  Say(Format('%d jobs are in the queue again.', [Length(Rows)]));
end;

procedure ForgetFailed(const Args: TStringArray);
var
  Row: TData;
  Rows: TDataArray;
begin
  Rows := ChosenFailures(Args);
  if Rows = nil then
    raise EParavel.Create('There is no such job. queue:forget needs the ids from ' +
      'queue:failed, or all.');
  for Row in Rows do
    StoreOf(Args).Forget(Row);
  Say(Format('%d failed jobs are forgotten.', [Length(Rows)]));
end;

procedure ClearQueue(const Args: TStringArray);
begin
  if Application.IsProduction and not HasOption(Args, 'force') then
    raise EParavel.Create('APP_ENV is production. Add --force to do it anyway.');
  Say(Format('%d jobs deleted.', [StoreOf(Args).Clear(Option(Args, 'queue',
    DefaultWork.Queues))]));
end;

procedure PruneBatches(const Args: TStringArray);
begin
  Say(Format('%d batches deleted.', [DB.Statement('delete from `job_batches` where `finished_at` ' +
    '< ?', [UnixNow - Int64(StrToIntDef(Option(Args, 'hours', ''), 24)) * 3600])]));
end;

procedure RestartWorkers(const Args: TStringArray);
begin
  ForceDirectories(ExtractFileDir(RestartFile));
  WriteFileText(RestartFile, RandomToken(8));
  Say('The workers end after the job that they do now.');
end;

initialization
  RegisterQueueStore('database', TTableStore.Create);
  RegisterCommand('queue:work', 'Do the jobs of the queue: --queue=default --connection= --tries=1 ' +
    '--timeout=60 --sleep=3 --once --stop-when-empty --max-jobs=0 --max-time=0 --force', Work);
  RegisterCommand('queue:failed', 'Show the jobs that have failed', ListFailed);
  RegisterCommand('queue:retry', 'Try failed jobs again: 5, all or --batch=', RetryFailed);
  RegisterCommand('queue:forget', 'Forget failed jobs: 5 or all', ForgetFailed);
  RegisterCommand('queue:clear', 'Delete the jobs that wait: --queue=default', ClearQueue);
  RegisterCommand('queue:prune-batches', 'Delete batches that ended long ago: --hours=24',
    PruneBatches);
  RegisterCommand('queue:restart', 'End the workers, so that they start with a new program',
    RestartWorkers);
end.
