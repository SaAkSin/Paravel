(* Files that visitors upload. A module of misihi-nano looks at each one, in a virtual machine
  of its own, and only what passes is stored. The visitor does not wait for that: the page asks
  how far it is.

    type
      TPhotoUpload = class(TUploadHandler)
      public
        function Rules: string; override;
        procedure Store(Upload: TUploadedFile); override;
      end;

    Uploads.InspectWith(CallModule);                    // of Misihi.Modules, when the program starts
    Uploads.Routes('/photos/upload', TPhotoUpload);     // among the routes

  These are three routes:

    POST /photos/upload        makes a number: {"id": "...", "url": "/photos/upload/..."}
    POST /photos/upload/{id}   takes the file, as the field file of a form
    GET  /photos/upload/{id}   says how far it is, also while the file still comes:

      {"id": "...", "state": "checking", "progress": 40, ...}

    waiting -> receiving -> queued -> checking -> storing -> done or failed

  progress is that of the state, from 0 to 100. A failed one has reason and message.

  The program calls Uploads.Find with the number, to get what Store has done with the file.

  The states are in the cache, so that all programs with the same cache know them. The files
  themselves wait in the memory of the program that got them. *)
unit Paravel.Uploads;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support, Paravel.Http;

type
  TUploadProgress = procedure(Percent: Integer) of object;
  { CallModule of Misihi.Modules is one. This unit does not use that unit, because it does not
    compile on Windows. }
  TModuleCall = function(const Module, Func: string; const Data: RawByteString;
    Progress: TUploadProgress): RawByteString;

  { What a program does with the files of one address. It lives for one file, in a thread of its
    own without a request. }
  TUploadHandler = class
  private
    FId, FUserId, FPath: string;
    FData: TData;
  public
    constructor Create; virtual;
    { For the file, such as mimes:jpg,png|max:10240. The report is there already. }
    function Rules: string; virtual;
    { Stores the file, and sets Path. This one takes the folder uploads of the usual disk. }
    procedure Store(Upload: TUploadedFile); virtual;
    property Id: string read FId;
    { The key of the user who has uploaded it, or '' }
    property UserId: string read FUserId;
    { Only for Uploads.Find. The visitor does not see it. }
    property Path: string read FPath write FPath;
    { A map for the visitor, as data of the answer. Empty at first }
    property Data: TData read FData write FData;
  end;
  TUploadHandlerClass = class of TUploadHandler;

  Uploads = class
  public
    { From here on, every file is looked at before it is stored, also with Store and with
      Paravel.Storage. Module is its name in the deployment diagram. }
    class procedure InspectWith(Call: TModuleCall; const Module: string = 'upload'); static;
    { See above. A group can give them a middleware, such as auth. }
    class procedure Routes(const Path: string; Handler: TUploadHandlerClass); static;
    { What there is about an upload: state, path, file, data and so on. NULL when there is none,
      or when it belongs to another user than that of this request. It is kept for a day. }
    class function Find(const Id: string): TData; static;
    { Whether nothing is in work }
    class function IsIdle: Boolean; static;
  end;

implementation

uses
  Classes, DateUtils, Math, Paravel.Server, Paravel.Database, Paravel.Validation, Paravel.Cache,
  Paravel.Lang, Paravel.Logging, Paravel.Routing;

const
  KeepTime = 24 * 3600;
  { Milliseconds between two looks at what has changed }
  FlushTime = 250;
  { Seconds until a state is written again without a change, and until nobody seems to work on it }
  BeatTime = 10;
  SilentTime = 45;
  { A module takes 64 MB with the name of the file. }
  ModuleLimit = 63 * 1024 * 1024;
  IdSize = 40;
  { For what is in work when the program ends }
  EndTime = 10 * 1000;

type
  { A file that is still on its way }
  TArrival = class
    Id: string;
    Got, Total: Int64;
    Fault: Integer;
    Changed: Boolean;
    Written: Int64;
  end;

  { A file that is here }
  TItem = class
  private
    FCheck: Integer;
    procedure Progress(Percent: Integer);
  public
    Id, UserId, Locale, State: string;
    Handler: TUploadHandlerClass;
    Name, Kind, Content: string;
    Percent: Integer;
    Size, Written: Int64;
    { The answer of the module, and what the handler says }
    Report, Data: TData;
    Path, Reason, Message: string;
    Changed: Boolean;
    function Record_: TData;
  end;

  TKeeper = class(TThread)
  protected
    procedure Execute; override;
  end;

  TWorker = class(TThread)
  protected
    procedure Execute; override;
  end;

  TRegistered = record
    Route: TObject;
    Handler: TUploadHandlerClass;
  end;

var
  { Guards the lists and what is in them, and is only held for a moment }
  Lock: TRTLCriticalSection;
  { Held while a state goes to the cache, so that an old one never follows a new one. It comes
    before Lock. }
  Writing: TRTLCriticalSection;
  Arrivals: TStringList;
  { All that are here. Those from Waiting on have not begun. }
  Items: TList;
  Waiting: TList;
  WaitingSize: Int64;
  Threads: TList;
  Keeper: TThread;
  Work, Wake: PRTLEvent;
  Stopping, HasStopped, AllEnded: Boolean;
  Registered: array of TRegistered;
  Inspector: TModuleCall = nil;
  InspectorModule: string;

threadvar
  { The one that this thread works on }
  InWork: TItem;

function UnixNow: Int64;
begin
  Result := DateTimeToUnix(Now, False);
end;

function KeyOf(const Id: string): string;
begin
  Result := 'upload:' + Id;
end;

function IsId(const Id: string): Boolean;
var
  I: Integer;
begin
  Result := Length(Id) = IdSize;
  for I := 1 to Length(Id) do
    Result := Result and (Id[I] in ['0'..'9', 'a'..'f']);
end;

procedure SaveRecord(const Id: string; const Data: TData);
begin
  Data['seen'] := UnixNow;
  Cache.Put(KeyOf(Id), Data, KeepTime);
end;

{ Name may be '' }
function MessageFor(const Reason, Name: string): string;
var
  Shown: string;
begin
  Shown := Name;
  if (Name = '') and (Copy(Lang.Locale, 1, 2) <> 'ko') then
    Shown := 'file';
  Result := Trim(StringReplace(RuleMessage('inspected.' + Reason), ':attribute', Shown, []));
end;

{ For messages and for the visitor, and not for the name of a file }
function CleanName(const Name: string): string;
var
  I: Integer;
begin
  Result := '';
  if not IsUtf8(Name) then Exit;
  Result := Copy(Name, LastDelimiter('/\', Name) + 1, MaxInt);
  for I := 1 to Length(Result) do
    if Result[I] < ' ' then
      Result[I] := ' ';
  if Length(Result) <= 255 then Exit;
  { Not in the middle of a letter }
  I := 256;
  while (I > 1) and (Ord(Result[I]) and $C0 = $80) do
    Dec(I);
  SetLength(Result, I - 1);
end;

{ An extension: letters and digits only }
function IsPlainName(const Name: string): Boolean;
var
  I: Integer;
begin
  Result := (Name <> '') and (Length(Name) <= 10);
  for I := 1 to Length(Name) do
    Result := Result and (Name[I] in ['a'..'z', '0'..'9']);
end;

{ TUploadHandler }

constructor TUploadHandler.Create;
begin
  inherited Create;
  FData := TData.Map;
end;

function TUploadHandler.Rules: string;
begin
  Result := '';
end;

procedure TUploadHandler.Store(Upload: TUploadedFile);
begin
  Path := Upload.Store('uploads');
end;

{ TItem }

function TItem.Record_: TData;
var
  Info: TData;
  Name_: string;
begin
  Result := TData.Map;
  Result['state'] := State;
  Result['progress'] := Percent;
  Result['user'] := UserId;
  Info := TData.Map;
  Info['name'] := Name;
  Info['size'] := Size;
  for Name_ in TStringArray.Create('type', 'extension', 'width', 'height', 'charset') do
    if Report.Has(Name_) then
      Info[Name_] := Report[Name_];
  Result['file'] := Info;
  if State = 'failed' then
  begin
    Result['reason'] := Reason;
    Result['message'] := Message;
  end;
  if State = 'done' then
  begin
    Result['path'] := Path;
    Result['data'] := Data;
  end;
end;

{ In the thread of the call }
procedure TItem.Progress(Percent: Integer);
begin
  if Stopping then
    raise EAbort.Create('The program ends.');
  EnterCriticalSection(Lock);
  Self.Percent := EnsureRange(Percent, 0, 100);
  Changed := True;
  LeaveCriticalSection(Lock);
end;

{ The module }

{ Whether the file is to blame, or the computer. The classes are those of misihi-nano. }
function BlameOf(E: Exception): string;
begin
  if (E.ClassName = 'EModuleGone') or (E.ClassName = 'EModuleTimeout') or
    (E.ClassName = 'EModuleFailed') then
    Result := 'unreadable'
  else
    Result := 'unavailable';
end;

function Refused(const Reason: string): TData;
begin
  Result := TData.Map;
  Result['ok'] := False;
  Result['reason'] := Reason;
end;

function AskModule(Upload: TUploadedFile; Progress: TUploadProgress): TData;
var
  Name: string;
  Data: RawByteString;
begin
  if Upload.Size > ModuleLimit then
    Exit(Refused('too_large'));
  Name := Copy(Upload.ClientName, Max(1, Length(Upload.ClientName) - 1000), MaxInt);
  SetLength(Data, 2 + Length(Name) + Upload.Size);
  Data[1] := AnsiChar(Length(Name) and $FF);
  Data[2] := AnsiChar(Length(Name) shr 8);
  if Name <> '' then
    Move(Name[1], Data[3], Length(Name));
  if Upload.Size > 0 then
    Move(Upload.Content[1], Data[3 + Length(Name)], Upload.Size);
  Data := Inspector(InspectorModule, 'inspect', Data, Progress);
  { Not all of it is trusted: the module has seen the file. }
  if Length(Data) > 64 * 1024 then
    Exit(Refused('unreadable'));
  try
    Result := ParseJson(Data);
  except
    on EParavel do Exit(Refused('unreadable'));
  end;
  if (Result.Kind <> dkMap) or (Result['ok'].Kind <> dkBoolean) then
    Exit(Refused('unreadable'));
  if Result['ok'].AsBoolean and not IsPlainName(Result['extension'].AsString) then
    Exit(Refused('unreadable'));
  if not Result['ok'].AsBoolean and
    (Pos(' ' + Result['reason'].AsString + ' ', ' empty unsupported broken hidden_data too_large encrypted ' +
    'active_content bad_name ') = 0) then
    Exit(Refused('unreadable'));
end;

{ For Store without Routes. The request waits. }
function InspectNow(Upload: TUploadedFile): TData;
begin
  try
    if InWork <> nil then
      Result := AskModule(Upload, InWork.Progress)
    else
      Result := AskModule(Upload, nil);
  except
    on E: Exception do
    begin
      if E is EAbort then raise;
      if BlameOf(E) = 'unreadable' then
      begin
        Logger.Warning('A file has ended the upload module: ' + E.Message);
        Exit(Refused('unreadable'));
      end;
      if InWork <> nil then raise;
      Logger.Error('The upload module cannot be used: ' + E.Message);
      raise EHttp.Create(503, MessageFor('unavailable', Upload.ClientName));
    end;
  end;
end;

{ The rule inspected }
function InspectedRule(const Field: string; const Value: TData; const Args: TStringArray;
  const Input: TData): string;
var
  Report: TData;
begin
  Result := '';
  if (Value.Kind <> dkObject) or not (Value.AsObject is TUploadedFile) then
    Exit(RuleMessage('file'));
  if not Assigned(Inspector) then
    raise EParavel.Create('The rule inspected needs Uploads.InspectWith.');
  Report := TUploadedFile(Value.AsObject).Inspect;
  if not Report['ok'].AsBoolean then
    Result := RuleMessage('inspected.' + Report['reason'].AsString);
end;

{ What still comes. This is the thread of the server that reads for all, so it only takes notes. }

procedure Arrives(const Target: string; Got, Total: Int64; Fault: Integer);
var
  Id: string;
  I: Integer;
  Item: TArrival;
begin
  I := Pos('?', Target);
  if I = 0 then
    I := Length(Target) + 1;
  { The slash and the number }
  if (I < IdSize + 2) or (Target[I - IdSize - 1] <> '/') then Exit;
  Id := Copy(Target, I - IdSize, IdSize);
  if not IsId(Id) then Exit;
  EnterCriticalSection(Lock);
  try
    if Stopping then Exit;
    I := Arrivals.IndexOf(Id);
    if I < 0 then
    begin
      Item := TArrival.Create;
      Item.Id := Id;
      Arrivals.AddObject(Id, Item);
    end
    else
      Item := TArrival(Arrivals.Objects[I]);
    Item.Got := Got;
    Item.Total := Total;
    Item.Fault := Fault;
    Item.Changed := True;
    if Keeper = nil then
      Keeper := TKeeper.Create(False);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

{ The callers have Lock. }
procedure ForgetArrival(const Id: string);
var
  I: Integer;
begin
  I := Arrivals.IndexOf(Id);
  if I < 0 then Exit;
  Arrivals.Objects[I].Free;
  Arrivals.Delete(I);
end;

procedure Describe(const Data: TData; Got, Total: Int64);
begin
  Data['state'] := 'receiving';
  Data['received'] := Got;
  Data['total'] := Total;
  Data['progress'] := 0;
  if Total > 0 then
    Data['progress'] := Got * 100 div Total;
  Data.Remove('reason');
  Data.Remove('message');
end;

{ Only these can get a file. }
function IsOpen(const Data: TData): Boolean;
var
  State: string;
begin
  State := Data['state'].AsString;
  Result := (State = 'waiting') or (State = 'receiving') or
    (State = 'failed') and Data['open'].AsBoolean;
end;

{ Writes what has changed }
procedure Flush;
var
  Ids: TStringArray;
  I, At, Fault: Integer;
  Data: TData;
  Got, Total: Int64;
  Item: TItem;
  Arrival: TArrival;
begin
  Ids := nil;
  EnterCriticalSection(Lock);
  for I := 0 to Arrivals.Count - 1 do
  begin
    Arrival := TArrival(Arrivals.Objects[I]);
    if Arrival.Changed or (UnixNow - Arrival.Written >= BeatTime) then
    begin
      SetLength(Ids, Length(Ids) + 1);
      Ids[High(Ids)] := Arrival.Id;
    end;
  end;
  LeaveCriticalSection(Lock);
  for I := 0 to High(Ids) do
  begin
    EnterCriticalSection(Writing);
    try
      EnterCriticalSection(Lock);
      At := Arrivals.IndexOf(Ids[I]);
      if At >= 0 then
      begin
        Arrival := TArrival(Arrivals.Objects[At]);
        Got := Arrival.Got;
        Total := Arrival.Total;
        Fault := Arrival.Fault;
        Arrival.Changed := False;
        Arrival.Written := UnixNow;
        if Fault <> 0 then
          ForgetArrival(Ids[I]);
      end;
      LeaveCriticalSection(Lock);
      if At < 0 then Continue;
      Data := Cache.Get(KeyOf(Ids[I]));
      { It may be no number of this program. }
      if (Data.Kind <> dkMap) or not IsOpen(Data) then Continue;
      Describe(Data, Got, Total);
      if Fault <> 0 then
      begin
        Data['state'] := 'failed';
        Data['open'] := True;
        Data['reason'] := 'interrupted';
        if Fault = 413 then
          Data['reason'] := 'too_large';
      end;
      SaveRecord(Ids[I], Data);
    finally
      LeaveCriticalSection(Writing);
    end;
  end;

  I := 0;
  repeat
    Data := TData.Null;
    EnterCriticalSection(Writing);
    try
      EnterCriticalSection(Lock);
      while (I < Items.Count) and Data.IsNull do
      begin
        Item := TItem(Items[I]);
        if Item.Changed or (UnixNow - Item.Written >= BeatTime) then
        begin
          Item.Changed := False;
          Item.Written := UnixNow;
          SetLength(Ids, 1);
          Ids[0] := Item.Id;
          Data := Item.Record_;
        end;
        Inc(I);
      end;
      LeaveCriticalSection(Lock);
      if not Data.IsNull then
        SaveRecord(Ids[0], Data);
    finally
      LeaveCriticalSection(Writing);
    end;
  until Data.IsNull;
end;

{ TKeeper }

procedure TKeeper.Execute;
begin
  while not Stopping do
  begin
    RTLEventWaitFor(Wake, FlushTime);
    try
      Flush;
    except
      { The next one may work. The states are in the memory meanwhile. }
      on E: Exception do
      begin
        Logger.Error('The states of uploads cannot be written: ' + E.Message);
        RTLEventWaitFor(Wake, 5000);
      end;
    end;
  end;
  DB.Disconnect;
end;

{ TWorker }

procedure SetState(Item: TItem; const State: string);
begin
  EnterCriticalSection(Lock);
  Item.State := State;
  Item.Percent := 0;
  Item.Changed := True;
  LeaveCriticalSection(Lock);
end;

procedure Finish(Item: TItem);
begin
  EnterCriticalSection(Writing);
  try
    Item.Changed := False;
    Item.Percent := 100;
    try
      SaveRecord(Item.Id, Item.Record_);
    except
      on E: Exception do
        Logger.Error('The end of an upload cannot be written: ' + E.Message);
    end;
    EnterCriticalSection(Lock);
    Items.Remove(Item);
    LeaveCriticalSection(Lock);
  finally
    LeaveCriticalSection(Writing);
  end;
end;

procedure Fail(Item: TItem; const Reason: string; const Text: string = '');
begin
  EnterCriticalSection(Lock);
  Item.State := 'failed';
  Item.Reason := Reason;
  Item.Message := Text;
  if Text = '' then
    Item.Message := MessageFor(Reason, Item.Name);
  LeaveCriticalSection(Lock);
end;

procedure DoWork(Item: TItem);
var
  Upload: TUploadedFile;
  Handler: TUploadHandler;
  Input, Report: TData;
begin
  Handler := nil;
  try
    try
      SetState(Item, 'checking');
      Upload := TUploadedFile.CreateFrom(Item.Name, Item.Kind, Item.Content);
      Report := Upload.Inspect;
      EnterCriticalSection(Lock);
      Item.Report := Report;
      Item.Content := '';
      LeaveCriticalSection(Lock);
      if not Report['ok'].AsBoolean then
      begin
        Fail(Item, Report['reason'].AsString);
        Exit;
      end;
      Handler := Item.Handler.Create;
      Handler.FId := Item.Id;
      Handler.FUserId := Item.UserId;
      if Handler.Rules <> '' then
      begin
        Input := TData.Map;
        Input['file'] := Upload;
        ValidateData(Input, ['file', Handler.Rules]);
      end;
      SetState(Item, 'storing');
      Handler.Store(Upload);
      EnterCriticalSection(Lock);
      Item.State := 'done';
      Item.Path := Handler.Path;
      Item.Data := Handler.Data;
      LeaveCriticalSection(Lock);
    except
      on E: EValidation do Fail(Item, 'invalid', E.Message);
      on E: EAbort do Fail(Item, 'interrupted');
      on E: Exception do
      begin
        Logger.Error(Format('An upload has failed while %s: %s: %s', [Item.State, E.ClassName, E.Message]));
        if Item.State = 'storing' then
          Fail(Item, 'not_stored')
        else
          Fail(Item, 'unavailable');
      end;
    end;
  finally
    Handler.Free;
  end;
end;

procedure TWorker.Execute;
var
  Item: TItem;
  Scope: TScope;
begin
  repeat
    Item := nil;
    EnterCriticalSection(Lock);
    if (Waiting.Count > 0) and not Stopping then
    begin
      Item := TItem(Waiting[0]);
      Waiting.Delete(0);
      Dec(WaitingSize, Item.Size);
      if Waiting.Count > 0 then
        RTLEventSetEvent(Work);
    end;
    LeaveCriticalSection(Lock);
    if Item = nil then
    begin
      if Stopping then Break;
      RTLEventWaitFor(Work, 1000);
      Continue;
    end;
    Scope := TScope.Create;
    InWork := Item;
    try
      Lang.SetLocale(Item.Locale);
      DoWork(Item);
      Finish(Item);
    finally
      InWork := nil;
      Item.Free;
      Scope.Free;
      { It may take long until the next file. }
      DB.Disconnect;
    end;
  until False;
end;

{ Routes }

function HandlerOf(Request: TRequest): TUploadHandlerClass;
var
  I: Integer;
begin
  for I := High(Registered) downto 0 do
    if Registered[I].Route = Request.Route then
      Exit(Registered[I].Handler);
  raise EParavel.Create('The route belongs to no upload.');
end;

function UserKey(Request: TRequest): string;
begin
  Result := '';
  if Assigned(FindUser) and (Request.User <> nil) then
    Result := Request.User.Key.AsString;
end;

{ As it is now, for whoever may see it. NULL without one }
function Load(const Id: string; Request: TRequest): TData;
var
  I: Integer;
  State: string;
begin
  Result := TData.Null;
  if not IsId(Id) then Exit;
  EnterCriticalSection(Lock);
  for I := 0 to Items.Count - 1 do
    if TItem(Items[I]).Id = Id then
      Result := TItem(Items[I]).Record_;
  LeaveCriticalSection(Lock);
  if Result.IsNull then
  begin
    Result := Cache.Get(KeyOf(Id));
    if Result.Kind <> dkMap then
      Exit(TData.Null);
    if IsOpen(Result) then
    begin
      EnterCriticalSection(Lock);
      I := Arrivals.IndexOf(Id);
      if I >= 0 then
        with TArrival(Arrivals.Objects[I]) do
          if Fault = 0 then
          begin
            Describe(Result, Got, Total);
            Result['seen'] := UnixNow;
          end;
      LeaveCriticalSection(Lock);
    end;
    State := Result['state'].AsString;
    if (State <> 'waiting') and (State <> 'done') and (State <> 'failed') and
      (UnixNow - Result['seen'].AsInteger > SilentTime) then
    begin
      { The program that had it has ended. }
      Result['open'] := State = 'receiving';
      Result['state'] := 'failed';
      Result['reason'] := 'interrupted';
    end;
  end;
  if (Request <> nil) and (Result['user'].AsString <> '') and
    (Result['user'].AsString <> UserKey(Request)) then
    Exit(TData.Null);
  if (Result['state'].AsString = 'failed') and (Result['message'].AsString = '') then
    Result['message'] := MessageFor(Result['reason'].AsString, '');
  Result['id'] := Id;
end;

{ Without what is only for the program }
function Shown(const Data: TData): TData;
var
  Name: string;
begin
  Result := TData.Map;
  for Name in TStringArray.Create('id', 'state', 'progress', 'received', 'total', 'reason', 'message',
    'file', 'data') do
    if Data.Has(Name) then
      Result[Name] := Data[Name];
end;

function BeginUpload(Request: TRequest): TResponse;
var
  Data: TData;
  Id: string;
begin
  if not Assigned(Inspector) then
    raise EParavel.Create('Uploads.InspectWith has to say which module looks at the files.');
  Id := RandomToken(IdSize div 2);
  Data := TData.Map;
  Data['state'] := 'waiting';
  Data['progress'] := 0;
  Data['user'] := UserKey(Request);
  SaveRecord(Id, Data);
  Data := TData.Map;
  Data['id'] := Id;
  Data['state'] := 'waiting';
  Data['url'] := ExcludeTrailingPathDelimiter(Request.Path) + '/' + Id;
  Result := Json(Data, 201);
end;

{ The bytes are all here. }
function TakeUpload(Request: TRequest): TResponse;
var
  Id: string;
  Upload: TUploadedFile;
  Item: TItem;
  Data: TData;
  Limit: Int64;
  IsFull: Boolean;
begin
  Id := Request.Param('upload');
  Item := nil;
  EnterCriticalSection(Writing);
  try
    Data := Load(Id, Request);
    EnterCriticalSection(Lock);
    ForgetArrival(Id);
    LeaveCriticalSection(Lock);
    if Data.IsNull then
      Abort(404);
    if not IsOpen(Data) then
      Abort(409, 'This upload has its file already.');
    { Until the file is good, the visitor can send another one. }
    Data := TData.Map;
    Data['state'] := 'waiting';
    Data['progress'] := 0;
    Data['user'] := UserKey(Request);
    SaveRecord(Id, Data);
    Upload := Request.UploadedFile('file');
    if Upload = nil then
      Abort(422, StringReplace(RuleMessage('file'), ':attribute', 'file', []));

    Item := TItem.Create;
    Item.Id := Id;
    Item.UserId := UserKey(Request);
    Item.Locale := Lang.Locale;
    Item.Handler := HandlerOf(Request);
    Item.Name := CleanName(Upload.ClientName);
    Item.Kind := Upload.ClientType;
    Item.Content := Upload.Content;
    Item.Size := Upload.Size;
    Item.State := 'queued';
    Item.Report := TData.Map;
    Item.Written := UnixNow;
    Data := Item.Record_;
    Limit := Int64(EnsureRange(Env('UPLOAD_QUEUE_LIMIT', 256), 1, 65536)) * 1024 * 1024;
    EnterCriticalSection(Lock);
    IsFull := Stopping or (WaitingSize > 0) and (WaitingSize + Item.Size > Limit);
    if not IsFull then
    begin
      Items.Add(Item);
      Waiting.Add(Item);
      Inc(WaitingSize, Item.Size);
    end;
    LeaveCriticalSection(Lock);
    if IsFull then
    begin
      FreeAndNil(Item);
      Data := TData.Map;
      Data['state'] := 'failed';
      Data['open'] := True;
      Data['progress'] := 100;
      Data['reason'] := 'unavailable';
      Data['user'] := UserKey(Request);
      SaveRecord(Id, Data);
      Abort(503, MessageFor('unavailable', Upload.ClientName));
    end;
    { Before the workers can write something newer }
    SaveRecord(Id, Data);
  finally
    LeaveCriticalSection(Writing);
  end;
  EnterCriticalSection(Lock);
  if Keeper = nil then
    Keeper := TKeeper.Create(False);
  if (Threads.Count < EnsureRange(Env('UPLOAD_WORKERS', 2), 1, 64)) and not Stopping then
    Threads.Add(TWorker.Create(False));
  LeaveCriticalSection(Lock);
  RTLEventSetEvent(Work);
  Data['id'] := Id;
  Result := Json(Shown(Data), 202);
end;

function ShowUpload(Request: TRequest): TResponse;
var
  Data: TData;
begin
  Data := Load(Request.Param('upload'), Request);
  if Data.IsNull then
    Abort(404);
  Result := Json(Shown(Data));
end;

{ Uploads }

procedure StopAll; forward;

class procedure Uploads.InspectWith(Call: TModuleCall; const Module: string);
begin
  Inspector := Call;
  InspectorModule := Module;
  InspectUpload := nil;
  if Assigned(Call) then
    InspectUpload := InspectNow;
end;

class procedure Uploads.Routes(const Path: string; Handler: TUploadHandlerClass);

  procedure Keep(Route: TRoute);
  begin
    SetLength(Registered, Length(Registered) + 1);
    Registered[High(Registered)].Route := Route;
    Registered[High(Registered)].Handler := Handler;
  end;

var
  Base: string;
begin
  Base := ExcludeTrailingPathDelimiter(Path);
  Route.Post(Path, BeginUpload);
  Keep(Route.Post(Base + '/{upload}', TakeUpload));
  Route.Get(Base + '/{upload}', ShowUpload);
  OnReceive := Arrives;
  OnServerEnd := StopAll;
end;

class function Uploads.Find(const Id: string): TData;
begin
  Result := Load(Id, CurrentRequest);
end;

class function Uploads.IsIdle: Boolean;
begin
  EnterCriticalSection(Lock);
  Result := (Items.Count = 0) and (Arrivals.Count = 0);
  LeaveCriticalSection(Lock);
end;

{ What is in work gets a little time. What waits is told to the visitors as interrupted. }
procedure StopAll;
var
  I: Integer;
  Limit: QWord;
  Item: TItem;
begin
  if HasStopped then Exit;
  HasStopped := True;
  OnReceive := nil;
  EnterCriticalSection(Lock);
  Stopping := True;
  LeaveCriticalSection(Lock);
  RTLEventSetEvent(Wake);
  Limit := GetTickCount64 + EndTime;
  repeat
    { Each time wakes one of them. }
    RTLEventSetEvent(Work);
    AllEnded := (Keeper = nil) or Keeper.Finished;
    for I := 0 to Threads.Count - 1 do
      AllEnded := AllEnded and TThread(Threads[I]).Finished;
    if not AllEnded then
      Sleep(5);
  until AllEnded or (GetTickCount64 > Limit);
  while Waiting.Count > 0 do
  begin
    Item := TItem(Waiting[0]);
    Waiting.Delete(0);
    Fail(Item, 'interrupted');
    Finish(Item);
    Item.Free;
  end;
end;

procedure FreeAll;
var
  I: Integer;
begin
  StopAll;
  { A thread that still runs needs all of this until the program is gone. }
  if not AllEnded then Exit;
  for I := 0 to Threads.Count - 1 do
  begin
    TThread(Threads[I]).WaitFor;
    TThread(Threads[I]).Free;
  end;
  if Keeper <> nil then
  begin
    Keeper.WaitFor;
    Keeper.Free;
  end;
  while Arrivals.Count > 0 do
    ForgetArrival(Arrivals[0]);
  Threads.Free;
  Waiting.Free;
  Items.Free;
  Arrivals.Free;
  RTLEventDestroy(Work);
  RTLEventDestroy(Wake);
  DoneCriticalSection(Lock);
  DoneCriticalSection(Writing);
end;

initialization
  InitCriticalSection(Lock);
  InitCriticalSection(Writing);
  Arrivals := TStringList.Create;
  Arrivals.CaseSensitive := True;
  Items := TList.Create;
  Waiting := TList.Create;
  Threads := TList.Create;
  Work := RTLEventCreate;
  Wake := RTLEventCreate;
  UploadMessage := MessageFor;
  RegisterRule('inspected', InspectedRule);

finalization
  FreeAll;
end.
