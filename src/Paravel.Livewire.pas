{ Livewire: parts of a page that keep their values and run Pascal when somebody
  clicks or types, without a word of JavaScript. A component is a class and a view.

    type
      TCounter = class(TLivewireComponent)
      private
        FCount: Integer;
        procedure Increment;
      protected
        procedure Define; override;
      published
        property Count: Integer read FCount write FCount;
      end;

    procedure TCounter.Define;
    begin
      Action('increment', Increment);
    end;

    initialization
      RegisterLivewire('counter', TCounter);

  resources/views/livewire/counter.blade.html:

    <div>
      <button wire:click="increment">+</button> $count in double braces
    </div>

  <livewire:counter /> puts it into any view.

  The browser runs the script of Livewire 4 itself, and this unit answers it as the
  PHP side of Livewire does. Between two requests the browser keeps the values of a
  component. They are signed, so that nobody can change what the server has not
  offered to change. }
unit Paravel.Livewire;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, TypInfo, Paravel.Support, Paravel.Http, Paravel.Routing,
  Paravel.Validation;

type
  { What a browser may call. The compiler checks that the method fits. }
  TLivewireAction = procedure of object;
  { wire:click="remove(5)" }
  TLivewireIdAction = procedure(Id: Int64) of object;
  { wire:click="sort('title')" }
  TLivewireTextAction = procedure(const Text: string) of object;
  { Any number of values. For events with names, it is a map: Args['id'] }
  TLivewireDataAction = procedure(const Args: TData) of object;
  { The script that calls it gets the result: const rows = await $wire.compare(5) }
  TLivewireAnswerAction = function(const Args: TData): TData of object;

  TActionKind = (akPlain, akId, akText, akData, akAnswer);
  TNamedAction = record
    Name: string;
    Kind: TActionKind;
    Code: TMethod;
  end;
  TNamedActions = array of TNamedAction;

  TBoundData = record
    Name: string;
    Value: ^TData;
  end;

  TUrlValue = record
    Name, Alias: string;
    History, Keep: Boolean;
    { The value that does not need to be in the address }
    Default: TData;
  end;

  { Published properties are the values that the browser has as well. NewNote is
    $newNote in the view and in wire:model. They can be numbers, texts, booleans,
    dates, enumerations and models. }
  TLivewireComponent = class(TDataObject)
  private
    FId, FName, FKey, FPath, FTitle, FLayout, FRedirect: string;
    FNavigate, FSkipRender, FMounting, FUsesPage: Boolean;
    { This request is the first one with pages. }
    FPagesAreNew: Boolean;
    { A lazy component has not been mounted until the browser asks for it. }
    FIsLazy, FWaiting: Boolean;
    FPage: Integer;
    FActions, FListeners: TNamedActions;
    FBound: array of TBoundData;
    FUrls: array of TUrlValue;
    FLocked, FReactive, FRules, FMessages: TStringArray;
    FErrors: TErrorBag;
    FDispatches, FScripts, FNewScripts, FCalls: TData;
    { From the key to the tag and the id }
    FChildren, FOldChildren, FPlaces, FParent: TData;
    procedure AddAction(var List: TNamedActions; const Name: string; Kind: TActionKind;
      const Code: TMethod);
    function FindBound(const Name: string): Integer;
    function HasValue(const Name: string): Boolean;
    function GetValue(const Name: string): TData;
    procedure SetValue(const Name: string; const Value: TData);
    procedure NeedValue(const Name: string);
    function IsProtected(const Name: string): Boolean;
    procedure Change(const Path: string; const Value: TData);
    function EventName(const Name: string): string;
    function Run(const List: TNamedActions; const Name: string; const Args: TData): TData;
    { What the action gives back, or NULL }
    function Call(const Name: string; const Args: TData): TData;
    procedure CallUpdated(const Name: string);
    procedure LoadLazy(const Args: TData);
    procedure ReadUrl;
    function Snapshot: TData;
    procedure AddEffects(var Effects: TData);
    function RenderHtml: string;
    procedure AddDispatch(const Name: string; const Values: array of TData; const Where: string;
      const Target: TData);
  protected
    { Says what the names of the properties do not, and is the place for their first
      values. It runs in every request, before the values are filled in. }
    procedure Define; virtual;
    { When the component is first shown. Properties with the name of a parameter
      have its value already. }
    procedure Mount(const Params: TData); virtual;
    { In every later request, before anything else }
    procedure Hydrate; virtual;
    { After the browser has changed a value: 'search', or 'items.0.title' }
    procedure Updated(const Name: string); virtual;
    { The view has all properties as variables. Without this method it is
      livewire.<name>. }
    function Render: TResponse; virtual;
    { HTML for the place of a lazy component, with one tag around it }
    function Placeholder: string; virtual;

    { For Define }
    procedure Action(const Name: string; Method: TLivewireAction); overload;
    procedure Action(const Name: string; Method: TLivewireIdAction); overload;
    procedure Action(const Name: string; Method: TLivewireTextAction); overload;
    procedure Action(const Name: string; Method: TLivewireDataAction); overload;
    procedure Action(const Name: string; Method: TLivewireAnswerAction); overload;
    (* Runs the method when any component or script dispatches the event. One from the server
      comes with Laravel Echo, see Paravel.Broadcast. A value in braces is put in:
        Listen('echo-private:orders.{orderId},.OrderShipped', Reload) *)
    procedure Listen(const Event: string; Method: TLivewireAction); overload;
    procedure Listen(const Event: string; Method: TLivewireIdAction); overload;
    procedure Listen(const Event: string; Method: TLivewireTextAction); overload;
    procedure Listen(const Event: string; Method: TLivewireDataAction); overload;
    { A field with a list or a map, which cannot be a property: Bind('tags', FTags) }
    procedure Bind(const Name: string; var Field: TData);
    { The browser sees these values, but cannot change them. }
    procedure Locked(const Names: array of string);
    { They follow the component around this one whenever it renders. }
    procedure Reactive(const Names: array of string);
    { Keeps the value in the address: ?search=x. With History, the back button
      goes to the last value. }
    procedure Url(const Name: string; const Alias: string = ''; History: Boolean = False;
      Keep: Boolean = False);
    { As for Request.Validate }
    procedure Rules(const Items: array of string);
    procedure Messages(const Items: array of string);
    { For a page of Route.Livewire. Without them: layouts.app, and its own title }
    procedure Layout(const ViewName: string);
    procedure Title(const Text: string);

    { For actions }
    { Checks the values with Rules, and shows the errors when something is wrong.
      What follows does not run then. Returns the values that have rules. }
    function Validate: TData; overload;
    function Validate(const Items: array of string): TData; overload;
    { Only this value, for Updated }
    procedure ValidateOnly(const Name: string);
    procedure AddError(const Field, Text: string);
    procedure ResetErrors;
    { Gives properties the values that a new component has }
    procedure Reset(const Names: array of string);
    { An event for all components and scripts of the page. Values are names and
      values in turn. }
    procedure Dispatch(const Event: string); overload;
    procedure Dispatch(const Event: string; const Values: array of TData); overload;
    procedure DispatchSelf(const Event: string; const Values: array of TData);
    { To the components with this name }
    procedure DispatchTo(const Component, Event: string; const Values: array of TData);
    { With Navigate, the browser only loads what is different. }
    procedure Redirect(const Address: string; Navigate: Boolean = False);
    procedure RedirectRoute(const Name: string; const Params: array of TData;
      Navigate: Boolean = False);
    { Runs JavaScript in the browser. Never put input into it. }
    procedure Js(const Expression: string);
    { The page stays as it is in this request. }
    procedure SkipRender;
    { Shows a text in the tag with wire:stream="name" while the action still runs. It goes behind
      what is there, or takes its place with Replace. What stays afterwards is what the view
      shows. False when the browser has gone }
    function Stream(const Name, Text: string; Replace: Boolean = False): Boolean;
    { The same with HTML. Never put input into it without EscapeHtml. }
    function StreamHtml(const Name, Html: string; Replace: Boolean = False): Boolean;
    { For Paginate: after a search, for example }
    procedure ResetPage;
    procedure SetPage(Page: Integer);
  public
    constructor Create; override;
    function GetMember(const Name: string; out Value: TData): Boolean; override;
    function CallMember(const Name: string; const Args: array of TData;
      out Value: TData): Boolean; override;
    { All values }
    function ToData: TData; override;
    property Id: string read FId;
    property ComponentName: string read FName;
    property Errors: TErrorBag read FErrors;
  end;
  TLivewireClass = class of TLivewireComponent;

  { Route.Livewire('/notes', 'note-list') is a page with nothing but a component
    in its layout. Mount gets the parameters of the path. }
  TLivewireRoute = class helper for Route
    class function Livewire(const Path, Component: string): TRoute; static;
  end;

procedure RegisterLivewire(const Name: string; ComponentClass: TLivewireClass);
{ The HTML of a component, as <livewire:name> makes it }
function MountLivewire(const Name: string; const Params: array of TData): string;
{ For tests: the body of a POST to /livewire/update, as a browser sends it. Snapshot
  is from the attribute wire:snapshot or from the last answer, Updates is a map, and
  Calls has the name of an action and a list with its values in turn. }
function LivewirePayload(const Snapshot, Token: string; const Updates: TData;
  const Calls: array of TData): string;
{ For tests: the values in a snapshot. A model is its key. }
function LivewireValues(const Snapshot: string): TData;

implementation

uses
  {$ifdef UNIX}BaseUnix, {$endif}StrUtils, Math, zstream, base64, fpsha256, Paravel.Platform, Paravel.Server,
  Paravel.View,
  Paravel.Model, Paravel.Application, Paravel.LivewireScript, Paravel.Vite;

const
  { More than this is an attack. }
  MaxBody = 1024 * 1024;
  MaxComponents = 200;
  MaxCalls = 50;
  MaxDepth = 10;

  LazyName = '__lazy';

type
  TNamedClass = record
    Name: string;
    ComponentClass: TLivewireClass;
  end;

  TPage = record
    Route: TRoute;
    Component: string;
  end;

  { What belongs to one request }
  TState = class(TDataObject)
  public
    Stack: array of TLivewireComponent;
    { Whether the page needs the script, and whether the view has it already }
    Used, HasScripts, HasStyles: Boolean;
    { What a parent has just given to children that the browser has }
    Given: TData;
    { From the ids of such children to their parents }
    Parents: TData;
    { Children that a parent does not show any more }
    Removed: TData;
    constructor Create; override;
    destructor Destroy; override;
    function Top: TLivewireComponent;
    procedure Push(Component: TLivewireComponent);
    procedure Pop;
  end;

threadvar
  State: TState;

var
  Known: array of TNamedClass;
  Pages: array of TPage;
  Lock: TRTLCriticalSection;
  Key, KeyFile, Packed_, Plain: string;
  OldPage: function: Integer;
  OldPageUrl: function(Page: Integer): string;

{ TState }

constructor TState.Create;
begin
  inherited Create;
  Given := TData.Map;
  Parents := TData.Map;
  Removed := TData.Map;
end;

destructor TState.Destroy;
begin
  if State = Self then
    State := nil;
  inherited Destroy;
end;

function TState.Top: TLivewireComponent;
begin
  Result := nil;
  if Length(Stack) > 0 then
    Result := Stack[High(Stack)];
end;

procedure TState.Push(Component: TLivewireComponent);
begin
  SetLength(Stack, Length(Stack) + 1);
  Stack[High(Stack)] := Component;
end;

procedure TState.Pop;
begin
  SetLength(Stack, Length(Stack) - 1);
end;

{ The end of the request frees it. }
function NeedState: TState;
begin
  if State = nil then
    State := TState.Create;
  Result := State;
end;

function CurrentComponent: TLivewireComponent;
begin
  Result := nil;
  if State <> nil then
    Result := State.Top;
end;

{ Signatures }

function SecretKey: string;
var
  Name, Temporary: string;
begin
  Result := Env('APP_KEY');
  if Result <> '' then
  begin
    if Length(Result) < 32 then
      raise EParavel.Create('APP_KEY needs at least 32 characters.');
    Exit;
  end;
  Name := BasePath('storage/livewire.key');
  EnterCriticalSection(Lock);
  try
    if (Key = '') or (KeyFile <> Name) then
    begin
      if not FileExists(Name) then
      begin
        ForceDirectories(ExtractFileDir(Name));
        Temporary := Name + '.' + RandomToken(4);
        WriteFileText(Temporary, RandomToken(32));
        {$ifdef UNIX}
        fpChmod(Temporary, &600);
        {$endif}
        if not ReplaceFile(Temporary, Name) then
          DeleteFile(Temporary);
      end;
      Key := Trim(ReadFileText(Name));
      KeyFile := Name;
      if Length(Key) < 32 then
      begin
        Key := '';
        raise EParavel.CreateFmt('There is no key in %s. Delete the file to get a new one.', [Name]);
      end;
    end;
    Result := Key;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

{ The browser changes the list of children, so they are left out. }
function SignatureOf(const Snapshot: TData): string;
var
  Copied, Memo: TData;
  Hex: AnsiString;
begin
  Copied := Snapshot.Copy;
  Copied.Remove('checksum');
  if Copied['memo'].Kind = dkMap then
  begin
    Memo := Copied['memo'].Copy;
    Memo.Remove('children');
    Copied['memo'] := Memo;
  end;
  if not TSHA256.HMACHexa(BytesOf(SecretKey), BytesOf(ToJson(Copied)), Hex) then
    raise EParavel.Create('The signature could not be made.');
  Result := LowerCase(Hex);
end;

{ The JSON of the snapshot with its signature }
function Sign(const Snapshot: TData): string;
var
  Written: TData;
begin
  { As it will look when it comes back: dates are texts then, for example. }
  Written := ParseJson(ToJson(Snapshot));
  Written['checksum'] := SignatureOf(Written);
  Result := ToJson(Written);
end;

{ Raises 419, which makes the browser offer to load the page again }
function ReadSigned(const Text: string): TData;
begin
  try
    Result := ParseJson(Text);
  except
    on E: EParavel do raise EHttp.Create(419);
  end;
  if (Result.Kind <> dkMap) or (Result['data'].Kind <> dkMap) or (Result['memo'].Kind <> dkMap) or
    (Result['checksum'].Kind <> dkString) or
    not SameSecret(SignatureOf(Result), Result['checksum'].AsString) then
    raise EHttp.Create(419, 'The values of the component have been changed, or the key is new.');
end;

// Values. A list or a map has a second part that says so: [[1, 2], {"s": "arr"}].
// Without it, the script could not tell a list from such a pair.

function Dehydrate(const Value: TData): TData;
var
  Inner, Kind: TData;
  I: Integer;
begin
  case Value.Kind of
    dkObject:
      raise EParavel.CreateFmt('%s cannot be a value in a list of a component. Use its columns.',
        [Value.AsObject.ClassName]);
    dkHtml: Result := Value.AsString;
    dkDateTime:
      if Value.AsDateTime = 0 then
        Result := TData.Null
      else if Frac(Value.AsDateTime) = 0 then
        { As <input type="date"> wants it }
        Result := FormatDate('Y-m-d', Value.AsDateTime)
      else
        Result := Value.AsString;
    dkList, dkMap:
      begin
        if Value.Kind = dkList then
          Inner := TData.List
        else
          Inner := TData.Map;
        for I := 0 to Value.Count - 1 do
          if Value.Kind = dkList then
            Inner.Add(Dehydrate(Value.At(I)))
          else
            Inner[Value.KeyAt(I)] := Dehydrate(Value.At(I));
        Kind := TData.Map;
        Kind['s'] := 'arr';
        Result := TData.List;
        Result.Add(Inner);
        Result.Add(Kind);
      end;
  else
    Result := Value;
  end;
end;

function HydrateData(const Value: TData): TData;
var
  Inner: TData;
  I: Integer;
begin
  if Value.Kind <> dkList then
    Exit(Value);
  Inner := Value.At(0);
  if Inner.Kind = dkMap then
    Result := TData.Map
  else
    Result := TData.List;
  for I := 0 to Inner.Count - 1 do
    if Inner.Kind = dkMap then
      Result[Inner.KeyAt(I)] := HydrateData(Inner.At(I))
    else
      Result.Add(HydrateData(Inner.At(I)));
end;

{ Value with a part of it changed. The old one stays as it is. }
function ChangedData(const Value: TData; const Path: TStringArray; Index: Integer;
  const Part: TData): TData;
var
  Name: string;
  Inner: TData;
begin
  if Index > High(Path) then
    Exit(Part);
  Name := Path[Index];
  if Value.Kind in [dkList, dkMap] then
    Result := Value.Copy
  else if Name = '0' then
    Result := TData.List
  else
    Result := TData.Map;
  if (Index = High(Path)) and (Part.Kind = dkString) and (Part.AsString = '__rm__') then
  begin
    Result.Remove(Name);
    Exit;
  end;
  Inner := ChangedData(Result[Name], Path, Index + 1, Part);
  if (Result.Kind = dkList) and (Name = IntToStr(Result.Count)) then
    Result.Add(Inner)
  else
    Result[Name] := Inner;
end;

{ Properties }

{ NewNote is newNote. }
function PublicName(const Name: string): string;
begin
  Result := Name;
  if UpperCase(Result) = Result then
    Result := LowerCase(Result)
  else
    Result[1] := LowerCase(Result[1]);
end;

function PropertiesOf(Component: TLivewireComponent): TStringArray;
var
  List: PPropList;
  I, Count: Integer;
begin
  Result := nil;
  List := nil;
  Count := GetPropList(PTypeInfo(Component.ClassInfo), List);
  try
    SetLength(Result, Count);
    for I := 0 to Count - 1 do
      Result[I] := string(List^[I]^.Name);
  finally
    if List <> nil then
      FreeMem(List);
  end;
end;

function FindProperty(Component: TLivewireComponent; const Name: string): PPropInfo;
begin
  Result := nil;
  if Name = '' then Exit;
  Result := GetPropInfo(Component, Name);
  { Pascal does not tell NewNote from newnote, but the browser does. }
  if (Result <> nil) and (PublicName(string(Result^.Name)) <> Name) then
    Result := nil;
end;

function IsModel(Prop: PPropInfo): Boolean;
begin
  Result := (Prop <> nil) and (Prop^.PropType^.Kind = tkClass) and
    GetTypeData(Prop^.PropType)^.ClassType.InheritsFrom(TModel);
end;

function IsDate(Prop: PPropInfo): Boolean;
begin
  Result := (Prop^.PropType = TypeInfo(TDateTime)) or (Prop^.PropType = TypeInfo(TDate)) or
    (Prop^.PropType = TypeInfo(TTime));
end;

function ReadProperty(Component: TLivewireComponent; Prop: PPropInfo): TData;
var
  Date: TDateTime;
  Number: Double;
begin
  case Prop^.PropType^.Kind of
    tkInteger: Result := Int64(GetOrdProp(Component, Prop));
    tkBool: Result := GetOrdProp(Component, Prop) <> 0;
    tkEnumeration: Result := GetEnumProp(Component, Prop);
    tkInt64, tkQWord: Result := GetInt64Prop(Component, Prop);
    tkFloat:
      if IsDate(Prop) then
      begin
        Date := GetFloatProp(Component, Prop);
        { No date, so that the rule required finds it missing }
        if Date = 0 then
          Result := TData.Null
        else
          Result := Date;
      end
      else
      begin
        Number := GetFloatProp(Component, Prop);
        Result := Number;
      end;
    tkSString, tkLString, tkAString, tkWString, tkUString: Result := GetStrProp(Component, Prop);
  else
    if not IsModel(Prop) then
      raise EParavel.CreateFmt('%s.%s has a type that a component cannot keep. Only numbers, ' +
        'texts, booleans, dates, enumerations and models can be published. Bind takes lists.',
        [Component.ClassName, Prop^.Name]);
    Result := TDataObject(GetObjectProp(Component, Prop));
  end;
end;

procedure WriteProperty(Component: TLivewireComponent; Prop: PPropInfo; const Value: TData);
var
  Text: string;
  Number: Int64;
  Limits: PTypeData;
begin
  Limits := GetTypeData(Prop^.PropType);
  case Prop^.PropType^.Kind of
    tkInteger:
      begin
        { A number that is too large must not become another one. }
        Number := Value.AsInteger;
        if Limits^.OrdType = otULong then
          Number := EnsureRange(Number, 0, High(LongWord))
        else
          Number := EnsureRange(Number, Limits^.MinValue, Limits^.MaxValue);
        SetOrdProp(Component, Prop, Number);
      end;
    tkBool:
      begin
        Text := LowerCase(Value.AsString);
        SetOrdProp(Component, Prop, Ord(Value.AsBoolean and (Text <> 'false') and (Text <> 'off')));
      end;
    tkEnumeration:
      begin
        Text := Value.AsString;
        Number := 0;
        if Text <> '' then
          Number := GetEnumValue(Prop^.PropType, Text);
        if Number < 0 then
          raise EHttp.Create(419, Format('"%s" is no value for %s.', [Text, Prop^.Name]));
        SetOrdProp(Component, Prop, Number);
      end;
    tkInt64, tkQWord: SetInt64Prop(Component, Prop, Value.AsInteger);
    tkFloat:
      if IsDate(Prop) then
        SetFloatProp(Component, Prop, Value.AsDateTime)
      else
        SetFloatProp(Component, Prop, Value.AsFloat);
    tkSString, tkLString, tkAString, tkWString, tkUString:
      SetStrProp(Component, Prop, Value.AsString);
  else
    if not IsModel(Prop) or not (Value.IsNull or (Value.Kind = dkObject) and
      Value.AsObject.InheritsFrom(GetTypeData(Prop^.PropType)^.ClassType)) then
      raise EParavel.CreateFmt('%s.%s cannot have this value.', [Component.ClassName, Prop^.Name]);
    SetObjectProp(Component, Prop, Value.AsObject);
  end;
end;

{ TLivewireComponent }

constructor TLivewireComponent.Create;
begin
  inherited Create;
  FErrors := TErrorBag.Create;
  FDispatches := TData.List;
  FScripts := TData.List;
  FNewScripts := TData.Map;
  FCalls := TData.List;
  FChildren := TData.Map;
  FOldChildren := TData.Map;
  FPlaces := TData.Map;
  FPage := 1;
  FLayout := 'layouts.app';
end;

procedure TLivewireComponent.Define;
begin
end;

procedure TLivewireComponent.Mount(const Params: TData);
begin
end;

procedure TLivewireComponent.Hydrate;
begin
end;

procedure TLivewireComponent.Updated(const Name: string);
begin
end;

function TLivewireComponent.Render: TResponse;
begin
  Result := View('livewire.' + FName);
end;

function TLivewireComponent.Placeholder: string;
begin
  Result := '<div></div>';
end;

procedure TLivewireComponent.AddAction(var List: TNamedActions; const Name: string;
  Kind: TActionKind; const Code: TMethod);
begin
  SetLength(List, Length(List) + 1);
  List[High(List)].Name := Name;
  List[High(List)].Kind := Kind;
  List[High(List)].Code := Code;
end;

procedure TLivewireComponent.Action(const Name: string; Method: TLivewireAction);
begin
  AddAction(FActions, Name, akPlain, TMethod(Method));
end;

procedure TLivewireComponent.Action(const Name: string; Method: TLivewireIdAction);
begin
  AddAction(FActions, Name, akId, TMethod(Method));
end;

procedure TLivewireComponent.Action(const Name: string; Method: TLivewireTextAction);
begin
  AddAction(FActions, Name, akText, TMethod(Method));
end;

procedure TLivewireComponent.Action(const Name: string; Method: TLivewireDataAction);
begin
  AddAction(FActions, Name, akData, TMethod(Method));
end;

procedure TLivewireComponent.Action(const Name: string; Method: TLivewireAnswerAction);
begin
  AddAction(FActions, Name, akAnswer, TMethod(Method));
end;

procedure TLivewireComponent.Listen(const Event: string; Method: TLivewireAction);
begin
  AddAction(FListeners, Event, akPlain, TMethod(Method));
end;

procedure TLivewireComponent.Listen(const Event: string; Method: TLivewireIdAction);
begin
  AddAction(FListeners, Event, akId, TMethod(Method));
end;

procedure TLivewireComponent.Listen(const Event: string; Method: TLivewireTextAction);
begin
  AddAction(FListeners, Event, akText, TMethod(Method));
end;

procedure TLivewireComponent.Listen(const Event: string; Method: TLivewireDataAction);
begin
  AddAction(FListeners, Event, akData, TMethod(Method));
end;

procedure TLivewireComponent.Bind(const Name: string; var Field: TData);
begin
  SetLength(FBound, Length(FBound) + 1);
  FBound[High(FBound)].Name := Name;
  FBound[High(FBound)].Value := @Field;
  if Field.IsNull then
    Field := TData.List;
end;

procedure AddNames(var List: TStringArray; const Names: array of string);
var
  I: Integer;
begin
  for I := 0 to High(Names) do
  begin
    SetLength(List, Length(List) + 1);
    List[High(List)] := Names[I];
  end;
end;

function InList(const Name: string; const List: TStringArray): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(List) do
    Result := Result or (List[I] = Name);
end;

procedure TLivewireComponent.Locked(const Names: array of string);
var
  I: Integer;
begin
  { A name with a mistake would leave the value open. }
  for I := 0 to High(Names) do
    NeedValue(Names[I]);
  AddNames(FLocked, Names);
end;

procedure TLivewireComponent.Reactive(const Names: array of string);
var
  I: Integer;
begin
  for I := 0 to High(Names) do
    NeedValue(Names[I]);
  AddNames(FReactive, Names);
end;

procedure TLivewireComponent.Url(const Name, Alias: string; History, Keep: Boolean);
begin
  NeedValue(Name);
  if IsProtected(Name) then
    raise EParavel.CreateFmt('%s: "%s" is locked, so it cannot come from the address.',
      [ClassName, Name]);
  SetLength(FUrls, Length(FUrls) + 1);
  FUrls[High(FUrls)].Name := Name;
  FUrls[High(FUrls)].Alias := IfThen(Alias = '', Name, Alias);
  FUrls[High(FUrls)].History := History;
  FUrls[High(FUrls)].Keep := Keep;
end;

procedure TLivewireComponent.Rules(const Items: array of string);
begin
  AddNames(FRules, Items);
end;

procedure TLivewireComponent.Messages(const Items: array of string);
begin
  AddNames(FMessages, Items);
end;

procedure TLivewireComponent.Layout(const ViewName: string);
begin
  FLayout := ViewName;
end;

procedure TLivewireComponent.Title(const Text: string);
begin
  FTitle := Text;
end;

{ Values }

function TLivewireComponent.FindBound(const Name: string): Integer;
begin
  Result := High(FBound);
  while (Result >= 0) and (FBound[Result].Name <> Name) do
    Dec(Result);
end;

function TLivewireComponent.HasValue(const Name: string): Boolean;
begin
  Result := (FindBound(Name) >= 0) or (FindProperty(Self, Name) <> nil);
end;

procedure TLivewireComponent.NeedValue(const Name: string);
begin
  if not HasValue(Name) then
    raise EParavel.CreateFmt('%s has no published property and no Bind for "%s". The names ' +
      'begin with a small letter.', [ClassName, Name]);
end;

function TLivewireComponent.GetValue(const Name: string): TData;
begin
  NeedValue(Name);
  if FindBound(Name) >= 0 then
    Result := FBound[FindBound(Name)].Value^
  else
    Result := ReadProperty(Self, FindProperty(Self, Name));
end;

procedure TLivewireComponent.SetValue(const Name: string; const Value: TData);
begin
  NeedValue(Name);
  if FindBound(Name) >= 0 then
    FBound[FindBound(Name)].Value^ := Value
  else
    WriteProperty(Self, FindProperty(Self, Name), Value);
end;

function TLivewireComponent.IsProtected(const Name: string): Boolean;
begin
  Result := InList(Name, FLocked) or InList(Name, FReactive) or IsModel(FindProperty(Self, Name));
end;

function TLivewireComponent.ToData: TData;
var
  Names: TStringArray;
  I: Integer;
begin
  Result := TData.Map;
  Names := PropertiesOf(Self);
  for I := 0 to High(Names) do
    Result[PublicName(Names[I])] := GetValue(PublicName(Names[I]));
  for I := 0 to High(FBound) do
    Result[FBound[I].Name] := FBound[I].Value^;
end;

function TLivewireComponent.GetMember(const Name: string; out Value: TData): Boolean;
begin
  Value := TData.Null;
  Result := HasValue(Name);
  if Result then
    Value := GetValue(Name);
end;

function TLivewireComponent.CallMember(const Name: string; const Args: array of TData;
  out Value: TData): Boolean;
begin
  Result := (Name = 'getId') and (Length(Args) = 0);
  if Result then
    Value := FId
  else
    Result := inherited CallMember(Name, Args, Value);
end;

{ Errors }

function TLivewireComponent.Validate: TData;
begin
  ResetErrors;
  Result := ValidateData(ToData, FRules, FMessages);
end;

function TLivewireComponent.Validate(const Items: array of string): TData;
begin
  ResetErrors;
  Result := ValidateData(ToData, Items, FMessages);
end;

procedure TLivewireComponent.ValidateOnly(const Name: string);
var
  Chosen: TStringArray;
  Rest, Wrong: TData;
  I: Integer;
  Bag: TErrorBag;
begin
  Chosen := nil;
  for I := 0 to Length(FRules) div 2 - 1 do
    if MatchesPattern(FRules[I * 2], Name) then
      AddNames(Chosen, [FRules[I * 2], FRules[I * 2 + 1]]);
  Rest := FErrors.Messages.Copy;
  Rest.Remove(Name);
  Bag := TErrorBag.Create;
  Bag.AddAll(Rest);
  FErrors := Bag;
  if Chosen = nil then Exit;
  try
    ValidateData(ToData, Chosen, FMessages);
  except
    on E: EValidation do
    begin
      { items.*.title is about the other items as well. }
      if E.Errors[Name].Count = 0 then Exit;
      Wrong := TData.Map;
      Wrong[Name] := E.Errors[Name];
      raise EValidation.Create(Wrong);
    end;
  end;
end;

procedure TLivewireComponent.AddError(const Field, Text: string);
begin
  FErrors.Add(Field, Text);
end;

procedure TLivewireComponent.ResetErrors;
begin
  FErrors := TErrorBag.Create;
end;

procedure TLivewireComponent.Reset(const Names: array of string);
var
  Fresh: TLivewireComponent;
  I: Integer;
begin
  Fresh := TLivewireClass(ClassType).Create;
  Fresh.FName := FName;
  Fresh.Define;
  for I := 0 to High(Names) do
    SetValue(Names[I], Fresh.GetValue(Names[I]).Copy);
end;

{ Effects }

procedure TLivewireComponent.AddDispatch(const Name: string; const Values: array of TData;
  const Where: string; const Target: TData);
var
  Item: TData;
begin
  Item := TData.Map;
  Item['name'] := Name;
  Item['params'] := Pairs(Values);
  if Where <> '' then
    Item[Where] := Target;
  FDispatches.Add(Item);
end;

procedure TLivewireComponent.Dispatch(const Event: string);
begin
  AddDispatch(Event, [], '', TData.Null);
end;

procedure TLivewireComponent.Dispatch(const Event: string; const Values: array of TData);
begin
  AddDispatch(Event, Values, '', TData.Null);
end;

procedure TLivewireComponent.DispatchSelf(const Event: string; const Values: array of TData);
begin
  AddDispatch(Event, Values, 'self', True);
end;

procedure TLivewireComponent.DispatchTo(const Component, Event: string;
  const Values: array of TData);
begin
  AddDispatch(Event, Values, 'component', Component);
end;

procedure TLivewireComponent.Redirect(const Address: string; Navigate: Boolean);
begin
  FRedirect := FullAddress(Address);
  FNavigate := Navigate;
end;

procedure TLivewireComponent.RedirectRoute(const Name: string; const Params: array of TData;
  Navigate: Boolean);
begin
  Redirect(RouteUrl(Name, Params), Navigate);
end;

procedure TLivewireComponent.Js(const Expression: string);
var
  Item: TData;
begin
  Item := TData.Map;
  Item['expression'] := Expression;
  Item['params'] := TData.List;
  FCalls.Add(Item);
end;

{ JSON without any character outside of ASCII. The script of the browser reads the stream in
  pieces that can end in the middle of a character. }
function AsciiJson(const Data: TData): string;
var
  Text: UnicodeString;
  I: Integer;
begin
  Text := UTF8Decode(ToJson(Data));
  Result := '';
  for I := 1 to Length(Text) do
    if Ord(Text[I]) < 127 then
      Result := Result + Chr(Ord(Text[I]))
    else
      Result := Result + '\u' + LowerCase(IntToHex(Ord(Text[I]), 4));
end;

function TLivewireComponent.StreamHtml(const Name, Html: string; Replace: Boolean): Boolean;
var
  Reply: TServerReply;
  Body, Data: TData;
begin
  Reply := CurrentReply;
  { In the first request there is no page yet. }
  if (Reply = nil) or FMounting then Exit(True);
  if not Reply.Begun then
  begin
    Reply.Status := 200;
    Reply.Headers['Content-Type'] := 'text/event-stream';
    Reply.Headers['Cache-Control'] := 'no-cache';
    Reply.Headers['X-Accel-Buffering'] := 'no';
    Reply.Headers['X-Livewire-Stream'] := '1';
    { Without one, everything comes at the end. }
    if not Reply.BeginStream then Exit(True);
  end;
  Body := TData.Map;
  Body['id'] := FId;
  Body['type'] := 'directive';
  Body['name'] := Name;
  Body['content'] := Html;
  if Replace then
    Body['mode'] := 'replace'
  else
    Body['mode'] := 'default';
  { The script finds the pieces by how they begin and end. }
  Data := TData.Map;
  Data['stream'] := True;
  Data['body'] := Body;
  Data['endStream'] := True;
  Result := Reply.Write(AsciiJson(Data));
end;

function TLivewireComponent.Stream(const Name, Text: string; Replace: Boolean): Boolean;
begin
  Result := StreamHtml(Name, EscapeHtml(Text), Replace);
end;

procedure TLivewireComponent.SkipRender;
begin
  FSkipRender := True;
end;

procedure TLivewireComponent.ResetPage;
begin
  SetPage(1);
end;

procedure TLivewireComponent.SetPage(Page: Integer);
begin
  FPage := Max(Page, 1);
end;

{ Requests }

procedure TLivewireComponent.CallUpdated(const Name: string);
begin
  try
    Updated(Name);
  except
    on E: EValidation do FErrors.AddAll(E.Errors);
  end;
end;

{ A value from the browser }
procedure TLivewireComponent.Change(const Path: string; const Value: TData);
var
  Parts: TStringArray;
  Name: string;
begin
  Parts := SplitText(Path, '.');
  if Length(Parts) > MaxDepth then
    raise EHttp.Create(419);
  Name := Parts[0];
  if (Name = 'paginators') and FUsesPage then
  begin
    if Path = 'paginators.page' then
      SetPage(EnsureRange(Value.AsInteger, 1, MaxInt));
    Exit;
  end;
  if not HasValue(Name) then
    raise EHttp.Create(419, Format('The component %s has no value "%s".', [FName, Name]));
  if IsProtected(Name) then
    raise EHttp.Create(419, Format('"%s" of %s cannot be changed from the browser.', [Name, FName]));
  if FindBound(Name) >= 0 then
    SetValue(Name, ChangedData(GetValue(Name), Parts, 1, Value))
  else if Length(Parts) = 1 then
    SetValue(Name, Value)
  else
    raise EHttp.Create(419, Format('"%s" of %s has no parts.', [Name, FName]));
end;

(* echo:orders.{orderId} -> echo:orders.5 *)
function TLivewireComponent.EventName(const Name: string): string;
var
  Start, Stop: Integer;
  Value: string;
begin
  Result := Name;
  repeat
    Start := Pos('{', Result);
    Stop := Pos('}', Result);
    if (Start = 0) or (Stop < Start) then Exit;
    Value := Copy(Result, Start + 1, Stop - Start - 1);
    NeedValue(Value);
    Result := Copy(Result, 1, Start - 1) + StringReplace(GetValue(Value).AsString, '{', '',
      [rfReplaceAll]) + Copy(Result, Stop + 1, MaxInt);
  until False;
end;

function TLivewireComponent.Run(const List: TNamedActions; const Name: string;
  const Args: TData): TData;
var
  I: Integer;
begin
  Result := TData.Null;
  for I := 0 to High(List) do
    if EventName(List[I].Name) = Name then
    begin
      if List[I].Kind in [akId, akText] then
        if Args.Count = 0 then
          raise EHttp.Create(419, Format('"%s" of %s needs a value.', [Name, FName]));
      case List[I].Kind of
        akPlain: TLivewireAction(List[I].Code)();
        akId:
          begin
            if not Args.At(0).IsNumeric then
              raise EHttp.Create(419, Format('"%s" of %s needs a number.', [Name, FName]));
            TLivewireIdAction(List[I].Code)(Args.At(0).AsInteger);
          end;
        akText: TLivewireTextAction(List[I].Code)(Args.At(0).AsString);
        akAnswer: Result := TLivewireAnswerAction(List[I].Code)(Args);
      else
        TLivewireDataAction(List[I].Code)(Args);
      end;
      Exit;
    end;
  raise EHttp.Create(419, Format('%s has no action "%s". Define names them with Action.',
    [ClassName, Name]));
end;

function TLivewireComponent.Call(const Name: string; const Args: TData): TData;
begin
  Result := TData.Null;
  if FWaiting and (Name <> '__lazyLoad') then
    raise EHttp.Create(419);
  { The script has done its part of these already. }
  if (Name = '$refresh') or (Name = '$set') or (Name = '$sync') or (Name = '$commit') then Exit;
  if Name = '__lazyLoad' then
    LoadLazy(Args)
  else if Name = '__dispatch' then
  begin
    if Args.At(1).Kind in [dkList, dkMap] then
      Run(FListeners, Args.At(0).AsString, Args.At(1))
    else
      Run(FListeners, Args.At(0).AsString, TData.List);
  end
  else if FUsesPage and ((Name = 'gotoPage') or (Name = 'setPage')) then
    SetPage(EnsureRange(Args.At(0).AsInteger, 1, MaxInt))
  else if FUsesPage and (Name = 'nextPage') then
    SetPage(FPage + 1)
  else if FUsesPage and (Name = 'previousPage') then
    SetPage(FPage - 1)
  else if FUsesPage and (Name = 'resetPage') then
    SetPage(1)
  else
    Result := Run(FActions, Name, Args);
end;

procedure TLivewireComponent.ReadUrl;
var
  I: Integer;
begin
  for I := 0 to High(FUrls) do
    if not (GetValue(FUrls[I].Name).Kind in [dkList, dkMap]) then
      FUrls[I].Default := Dehydrate(GetValue(FUrls[I].Name));
  { While a component is updated, the address is that of the update. }
  if (CurrentRequest = nil) or CurrentRequest.IsMethod('POST') then Exit;
  for I := 0 to High(FUrls) do
    if CurrentRequest.Query.Has(FUrls[I].Alias) then
      try
        SetValue(FUrls[I].Name, CurrentRequest.Query[FUrls[I].Alias]);
      except
        { Anybody can write an address. The value stays as it was. }
        on E: EHttp do ;
      end;
end;

{ The parameters of a lazy component were given to the browser until now. }
procedure TLivewireComponent.LoadLazy(const Args: TData);
var
  Saved: TData;
begin
  if not FWaiting then Exit;
  try
    Saved := ReadSigned(DecodeStringBase64(Args.At(0).AsString));
  except
    on E: EBase64DecodingException do raise EHttp.Create(419);
  end;
  if (Saved['memo']['name'].AsString <> LazyName) or (Saved['memo']['id'].AsString <> FId) then
    raise EHttp.Create(419);
  FWaiting := False;
  FMounting := True;
  Mount(Saved['data']);
end;

function TLivewireComponent.Snapshot: TData;
var
  Values, Memo, Data, Item, Wrong, List: TData;
  I: Integer;
  Name: string;
  Model: TModel;
begin
  Data := TData.Map;
  Values := ToData;
  for I := 0 to Values.Count - 1 do
  begin
    Name := Values.KeyAt(I);
    if (Values.At(I).Kind = dkObject) and (FindBound(Name) < 0) then
    begin
      Model := TModel(Values.At(I).AsObject);
      { One that has just been deleted still has its key. }
      if not Model.Exists and (Model.Key.AsInteger = 0) then
        raise EParavel.CreateFmt('%s.%s has a model that is not saved yet. Only its key stays ' +
          'between two requests.', [ClassName, Name]);
      List := TData.Map;
      List['class'] := Model.ClassName;
      List['key'] := Model.Key;
      List['s'] := 'mdl';
      Item := TData.List;
      Item.Add(TData.Null);
      Item.Add(List);
      Data[Name] := Item;
    end
    else
      Data[Name] := Dehydrate(Values.At(I));
  end;
  if FUsesPage then
  begin
    Item := TData.Map;
    Item['page'] := FPage;
    Data['paginators'] := Dehydrate(Item);
  end;
  Memo := TData.Map;
  Memo['id'] := FId;
  Memo['name'] := FName;
  Memo['path'] := FPath;
  Memo['method'] := 'GET';
  Memo['children'] := FChildren;
  Memo['scripts'] := FScripts;
  { Errors of other names are only for this answer. }
  Wrong := TData.Map;
  for I := 0 to FErrors.Messages.Count - 1 do
  begin
    Name := FErrors.Messages.KeyAt(I);
    if HasValue(SplitText(Name, '.')[0]) then
      Wrong[Name] := FErrors.Messages.At(I);
  end;
  Memo['errors'] := Wrong;
  { With props, the script sends the component together with its parent. A lazy one
    cannot answer that yet. }
  if (Length(FReactive) > 0) and not FWaiting then
  begin
    List := TData.List;
    for I := 0 to High(FReactive) do
      List.Add(FReactive[I]);
    Memo['props'] := List;
  end;
  if FIsLazy then
  begin
    Memo['lazyLoaded'] := not FWaiting;
    Memo['lazyIsolated'] := True;
  end;
  { From the address, for a list that comes later }
  if not FUsesPage and (FPage <> 1) then
    Memo['page'] := FPage;
  if FKey <> '' then
    Memo['key'] := FKey;
  if not FParent.IsNull then
    Memo['parent'] := FParent;
  Result := TData.Map;
  Result['data'] := Data;
  Result['memo'] := Memo;
end;

procedure TLivewireComponent.AddEffects(var Effects: TData);
var
  List, Item: TData;
  I: Integer;

  procedure AddUrl(const Name, Alias: string; History, Keep: Boolean; const Default: TData);
  begin
    Item := TData.Map;
    Item['as'] := Alias;
    Item['use'] := IfThen(History, 'push', 'replace');
    Item['alwaysShow'] := Keep;
    Item['except'] := Default;
    List[Name] := Item;
  end;

begin
  if FMounting and not FWaiting then
  begin
    List := TData.List;
    for I := 0 to High(FListeners) do
      List.Add(EventName(FListeners[I].Name));
    if List.Count > 0 then
      Effects['listeners'] := List;
  end;
  List := TData.Map;
  if FMounting and not FWaiting then
    for I := 0 to High(FUrls) do
      AddUrl(FUrls[I].Name, FUrls[I].Alias, FUrls[I].History, FUrls[I].Keep,
        FUrls[I].Default);
  if FPagesAreNew then
    AddUrl('paginators.page', 'page', True, False, 1);
  if List.Count > 0 then
    Effects['url'] := List;
  if FDispatches.Count > 0 then
    Effects['dispatches'] := FDispatches;
  if FCalls.Count > 0 then
    Effects['xjs'] := FCalls;
  if FNewScripts.Count > 0 then
    Effects['scripts'] := FNewScripts;
  if FRedirect <> '' then
  begin
    Effects['redirect'] := FRedirect;
    if FNavigate then
      Effects['redirectUsingNavigate'] := True;
  end;
end;

{ HTML }

{ The place after the name of the first tag }
function RootTag(const Html: string; out Tag: string): Integer;
var
  I, Start: Integer;
begin
  I := 1;
  while I < Length(Html) do
  begin
    if Copy(Html, I, 4) = '<!--' then
    begin
      I := PosEx('-->', Html, I);
      if I = 0 then Break;
    end
    else if (Html[I] = '<') and (Html[I + 1] in ['a'..'z', 'A'..'Z']) then
    begin
      Start := I + 1;
      I := Start;
      while (I <= Length(Html)) and (Html[I] in ['a'..'z', 'A'..'Z', '0'..'9', '-']) do
        Inc(I);
      Tag := LowerCase(Copy(Html, Start, I - Start));
      Exit(I);
    end;
    Inc(I);
  end;
  raise EParavel.Create('The view of a component needs one tag around everything in it.');
end;

{ Names and values in turn }
function WithAttributes(const Html: string; const Values: array of string): string;
var
  At, I: Integer;
  Tag, Text: string;
begin
  At := RootTag(Html, Tag);
  Text := '';
  for I := 0 to Length(Values) div 2 - 1 do
    Text := Text + ' ' + Values[I * 2] + '="' + EscapeHtml(Values[I * 2 + 1]) + '"';
  Result := Copy(Html, 1, At - 1) + Text + Copy(Html, At, MaxInt);
end;

function TLivewireComponent.RenderHtml: string;
var
  Response: TResponse;
  Values, Old: TData;
  I: Integer;
begin
  Response := Render;
  if Response = nil then
    raise EParavel.CreateFmt('%s.Render returned nothing.', [ClassName]);
  if Response.ViewName = '' then
    Result := Response.Content
  else
  begin
    Values := ToData;
    Values['this'] := Self;
    Values['errors'] := FErrors;
    for I := 0 to Response.ViewData.Count - 1 do
      Values[Response.ViewData.KeyAt(I)] := Response.ViewData.At(I);
    { Blade components in the view do not get its variables. }
    Old := RequestShare('errors');
    ShareRequest('errors', FErrors);
    try
      Result := RenderView(Response.ViewName, Values, True);
    finally
      ShareRequest('errors', Old);
    end;
  end;
  Result := WithAttributes(Result, ['wire:id', FId, 'wire:name', FName]);
end;

{ Components }

procedure RegisterLivewire(const Name: string; ComponentClass: TLivewireClass);
var
  I: Integer;
begin
  for I := 1 to Length(Name) do
    if not (Name[I] in ['a'..'z', '0'..'9', '-', '_', '.']) then
      raise EParavel.CreateFmt('"%s" is no name for a component: note-list.', [Name]);
  SetLength(Known, Length(Known) + 1);
  Known[High(Known)].Name := Name;
  Known[High(Known)].ComponentClass := ComponentClass;
end;

function NewComponent(const Name, Id: string): TLivewireComponent;
var
  I: Integer;
begin
  Result := nil;
  for I := High(Known) downto 0 do
    if (Known[I].Name = Name) and (Result = nil) then
      Result := Known[I].ComponentClass.Create;
  if Result = nil then
    raise EParavel.CreateFmt('There is no component "%s". RegisterLivewire adds it, and its unit ' +
      'has to be in the uses clause of the program.', [Name]);
  Result.FName := Name;
  Result.FId := Id;
  Result.Define;
end;

{ A component that the browser has already stays there. It gets an empty tag, and
  the script leaves everything in it alone. }
function KeptChild(Parent: TLivewireComponent; const Name, Key: string;
  const Params: TData): string;
var
  Child, Mark: TData;
  Tag, Id: string;
  I: Integer;
begin
  Child := Parent.FOldChildren[Key];
  Tag := Child.At(0).AsString;
  Id := Child.At(1).AsString;
  { They came from the browser without a signature. }
  for I := 1 to Length(Tag) do
    if not (Tag[I] in ['a'..'z', '0'..'9', '-']) then
      raise EHttp.Create(419);
  for I := 1 to Length(Id) do
    if not (Id[I] in ['a'..'z', '0'..'9']) then
      raise EHttp.Create(419);
  if (Tag = '') or (Id = '') then
    raise EHttp.Create(419);
  Mark := TData.List;
  Mark.Add(Parent.FId);
  Mark.Add(Key);
  State.Parents[Id] := Mark;
  State.Given[Id] := Params;
  Parent.FChildren[Key] := Child;
  Result := '<' + Tag + ' wire:id="' + Id + '" wire:name="' + EscapeHtml(Name) + '" wire:key="' +
    EscapeHtml(Key) + '"></' + Tag + '>';
end;

{ An answer that leads to another page, in place of the page that was asked for }
function RedirectError(const Address: string): EHttp;
begin
  Result := EHttp.Create(302);
  Result.Headers['Location'] := Address;
end;

{ show-all is the property ShowAll. }
function ValueName(const Name: string): string;
begin
  Result := Name;
  if Pos('-', Name) > 0 then
    Result := PublicName(StudlyCase(Name));
end;

function MountNew(const Name: string; const AllParams: TData; const Place: string;
  out Component: TLivewireComponent): string;
var
  Parent: TLivewireComponent;
  Params, Rest, Child, Effects, Saved, Memo: TData;
  Key, Item, Tag: string;
  I: Integer;
  Lazy: Boolean;
begin
  Component := nil;
  NeedState;
  State.Used := True;
  Parent := State.Top;
  Params := TData.Map;
  Key := '';
  Lazy := False;
  for I := 0 to AllParams.Count - 1 do
  begin
    Item := AllParams.KeyAt(I);
    { A page has the names of its path, whatever they are. }
    if Place = '' then
      Params[ValueName(Item)] := AllParams.At(I)
    else if (Item = 'wire:key') or (Item = 'key') then
      Key := AllParams.At(I).AsString
    else if (Item = 'lazy') or (Item = 'defer') then
      Lazy := Lazy or AllParams.At(I).AsBoolean
    else if StartsWith('wire:', Item) then
      raise EParavel.CreateFmt('%s cannot be used on a component yet.', [Item])
    else
      Params[ValueName(Item)] := AllParams.At(I);
  end;
  if Parent <> nil then
  begin
    if Key = '' then
    begin
      { The same tag at the same turn }
      I := Parent.FPlaces[Place].AsInteger;
      Parent.FPlaces[Place] := I + 1;
      Key := 'lw-' + StringReplace(Place, ':', '-', [rfReplaceAll]) + '-' + IntToStr(I);
    end;
    if (Pos('}', Key) > 0) then
      raise EParavel.Create('wire:key cannot have a } in it.');
    if Parent.FChildren.Has(Key) then
      raise EParavel.CreateFmt('Two components have the wire:key "%s".', [Key]);
    if Parent.FOldChildren.Has(Key) then
      Exit(KeptChild(Parent, Name, Key, Params));
  end;
  Component := NewComponent(Name, RandomToken(10));
  Component.FMounting := True;
  Component.FKey := Key;
  if Parent <> nil then
  begin
    Component.FPath := Parent.FPath;
    Component.FParent := TData.List;
    Component.FParent.Add(Parent.FId);
    Component.FParent.Add(Key);
  end
  else if CurrentRequest <> nil then
  begin
    Component.FPath := CurrentRequest.Path;
    CurrentRequest.NeverStored := True;
  end;
  if Assigned(OldPage) and (CurrentRequest <> nil) and not CurrentRequest.IsMethod('POST') then
    Component.FPage := OldPage;
  Rest := TData.Map;
  for I := 0 to Params.Count - 1 do
    if Component.HasValue(Params.KeyAt(I)) then
      Component.SetValue(Params.KeyAt(I), Params.At(I))
    else
      Rest[Params.KeyAt(I)] := Params.At(I);
  Component.ReadUrl;
  State.Push(Component);
  try
    if Lazy then
    begin
      Component.FIsLazy := True;
      Component.FWaiting := True;
      for I := 0 to Params.Count - 1 do
        if (Params.At(I).Kind = dkObject) and Rest.Has(Params.KeyAt(I)) then
          raise EParavel.CreateFmt('The component %s is lazy, so "%s" needs a published property.',
            [Name, Params.KeyAt(I)]);
      { Models are loaded again by their property. }
      Memo := TData.Map;
      Memo['id'] := Component.FId;
      Memo['name'] := LazyName;
      Saved := TData.Map;
      Saved['data'] := Rest;
      Saved['memo'] := Memo;
      Item := 'x-intersect';
      if AllParams['defer'].AsBoolean or (AllParams['lazy'].AsString = 'on-load') then
        Item := 'x-init';
      Result := WithAttributes(Component.Placeholder, ['wire:id', Component.FId, 'wire:name', Name,
        Item, '$wire.__lazyLoad(''' + EncodeStringBase64(Sign(Saved)) + ''')']);
    end
    else
    begin
      Component.Mount(Params);
      if Component.FRedirect <> '' then
        Result := '<div></div>'
      else
        Result := Component.RenderHtml;
    end;
  finally
    State.Pop;
  end;
  if (Component.FRedirect <> '') and (CurrentRequest <> nil) and
    not CurrentRequest.IsMethod('POST') then
    { There is no page yet that could go somewhere else. }
    raise RedirectError(Component.FRedirect);
  Effects := TData.Map;
  Component.AddEffects(Effects);
  Result := WithAttributes(Result, ['wire:snapshot', Sign(Component.Snapshot), 'wire:effects',
    ToJson(Effects)]);
  if Key <> '' then
    Result := WithAttributes(Result, ['wire:key', Key]);
  if Parent <> nil then
  begin
    RootTag(Result, Tag);
    Child := TData.List;
    Child.Add(Tag);
    Child.Add(Component.FId);
    Parent.FChildren[Key] := Child;
  end;
end;

{ For <livewire:name> }
function MountTag(const Name: string; const Params: TData; const Place: string): string;
var
  Component: TLivewireComponent;
begin
  Result := MountNew(Name, Params, Place, Component);
end;

function MountLivewire(const Name: string; const Params: array of TData): string;
begin
  Result := MountTag(Name, Pairs(Params), 'code');
end;

procedure KeepComponentScript(const Place, Html: string);
var
  Component: TLivewireComponent;
  I: Integer;
begin
  Component := CurrentComponent;
  if Component = nil then
    raise EParavel.Create('@script only works in the view of a Livewire component.');
  { It runs once for each component. }
  for I := 0 to Component.FScripts.Count - 1 do
    if Component.FScripts.At(I).AsString = Place then Exit;
  Component.FScripts.Add(Place);
  Component.FNewScripts[Place] := Html;
end;

{ Updates }

{ One component of a request. Payload has its updates and calls. }
function UpdateComponent(const Saved, Payload: TData): TData;
var
  Component: TLivewireComponent;
  Memo, Data, Effects, Returns, Answer, Given, Item: TData;
  Names: TStringArray;
  I: Integer;
  Name, Html: string;
  Prop: PPropInfo;
  Kind: TModelClass;
  Model: TModel;
  Core: TQueryCore;
begin
  Memo := Saved['memo'];
  Data := Saved['data'];
  Component := NewComponent(Memo['name'].AsString, Memo['id'].AsString);
  Component.FPath := Memo['path'].AsString;
  Component.FParent := Memo['parent'];
  Component.FKey := Memo['key'].AsString;
  if State.Parents.Has(Component.FId) and
    (ToJson(State.Parents[Component.FId]) <> ToJson(Component.FParent)) then
    raise EHttp.Create(419);
  for I := 0 to Data.Count - 1 do
  begin
    Name := Data.KeyAt(I);
    if Name = 'paginators' then
    begin
      Component.FUsesPage := True;
      Component.SetPage(HydrateData(Data.At(I))['page'].AsInteger);
      Continue;
    end;
    { The program may be a newer one. }
    if not Component.HasValue(Name) then Continue;
    Prop := FindProperty(Component, Name);
    if (Component.FindBound(Name) < 0) and IsModel(Prop) then
    begin
      if Data.At(I).IsNull then Continue;
      Kind := TModelClass(GetTypeData(Prop^.PropType)^.ClassType);
      Core := TQueryCore.Create(Kind.Info.TableName, Kind);
      try
        Model := Core.Find(Data.At(I).At(1)['key']);
      finally
        Core.Free;
      end;
      if Model = nil then
        raise EHttp.Create(404);
      Component.SetValue(Name, Model);
    end
    else
      Component.SetValue(Name, HydrateData(Data.At(I)));
  end;
  Component.FErrors.AddAll(Memo['errors']);
  if Memo['scripts'].Kind = dkList then
    Component.FScripts := Memo['scripts'].Copy;
  if Memo['children'].Kind = dkMap then
    Component.FOldChildren := Memo['children'];
  if Memo.Has('lazyLoaded') then
  begin
    Component.FIsLazy := True;
    Component.FWaiting := not Memo['lazyLoaded'].AsBoolean;
  end;
  if Memo.Has('page') then
    Component.SetPage(Memo['page'].AsInteger);
  State.Push(Component);
  try
    if not Component.FWaiting then
      Component.Hydrate;
    { Its parent has just rendered, and may have new values for it. }
    if State.Given.Has(Component.FId) then
    begin
      Given := State.Given[Component.FId];
      for I := 0 to High(Component.FReactive) do
      begin
        Name := Component.FReactive[I];
        if Given.Has(Name) and
          (ToJson(Given[Name]) <> ToJson(Component.GetValue(Name))) then
        begin
          Component.SetValue(Name, Given[Name]);
          Component.CallUpdated(Name);
        end;
      end;
    end;
    Item := Payload['updates'];
    if Component.FWaiting and (Item.Count > 0) then
      raise EHttp.Create(419);
    Names := nil;
    for I := 0 to Item.Count - 1 do
    begin
      Component.Change(Item.KeyAt(I), Item.At(I));
      AddNames(Names, [Item.KeyAt(I)]);
    end;
    for I := 0 to High(Names) do
      Component.CallUpdated(Names[I]);
    Returns := TData.List;
    Item := Payload['calls'];
    if Item.Count > MaxCalls then
      raise EHttp.Create(419);
    for I := 0 to Item.Count - 1 do
    begin
      Answer := TData.Null;
      try
        Answer := Component.Call(Item.At(I)['method'].AsString, Item.At(I)['params']);
      except
        on E: EValidation do Component.FErrors.AddAll(E.Errors);
      end;
      Returns.Add(Answer);
    end;
    Effects := TData.Map;
    Effects['returns'] := Returns;
    if Component.FWaiting then
      raise EHttp.Create(419);
    if Component.FSkipRender or (Component.FRedirect <> '') or
      State.Removed.Has(Component.FId) then
      Component.FChildren := Component.FOldChildren
    else
    begin
      Html := Component.RenderHtml;
      if Component.FKey <> '' then
        Html := WithAttributes(Html, ['wire:key', Component.FKey]);
      Effects['html'] := Html;
      for I := 0 to Component.FOldChildren.Count - 1 do
        if not Component.FChildren.Has(Component.FOldChildren.KeyAt(I)) then
          State.Removed[Component.FOldChildren.At(I).At(1).AsString] := True;
    end;
    Component.AddEffects(Effects);
  finally
    State.Pop;
  end;
  Result := TData.Map;
  Result['snapshot'] := Sign(Component.Snapshot);
  Result['effects'] := Effects;
end;

function HandleUpdate(Request: TRequest): TResponse;
var
  Payloads, Saved, Answers, Answer: TData;
  I: Integer;
  Path, Asked: string;
  Redirected: Boolean;
begin
  if Request.Header('X-Livewire') = '' then
    raise EHttp.Create(404);
  Request.NeverStored := True;
  if Length(Request.Body) > MaxBody then
    raise EHttp.Create(413);
  Payloads := Request.Input('components');
  if (Payloads.Kind <> dkList) or (Payloads.Count = 0) or (Payloads.Count > MaxComponents) then
    raise EHttp.Create(404);
  NeedState;
  Saved := TData.List;
  Asked := #0;
  for I := 0 to Payloads.Count - 1 do
  begin
    Saved.Add(ReadSigned(Payloads.At(I)['snapshot'].AsString));
    if Saved.At(I)['memo']['name'].AsString = LazyName then
      raise EHttp.Create(419);
    { Who may not see the page any more may not use what was on it. }
    Path := Saved.At(I)['memo']['path'].AsString;
    if (Path <> '') and (Path <> Asked) then
    begin
      Result := AskMiddleware(Request, Path);
      if Result <> nil then Exit;
      Asked := Path;
    end;
  end;
  ShareForViews;
  Answers := TData.List;
  Redirected := False;
  for I := 0 to Payloads.Count - 1 do
  begin
    Answer := UpdateComponent(Saved.At(I), Payloads.At(I));
    Redirected := Redirected or Answer['effects'].Has('redirect');
    Answers.Add(Answer);
  end;
  { The page has shown it. Only another page needs it again. }
  if not Redirected then
    Request.Session.DropFlash;
  Answer := TData.Map;
  Answer['components'] := Answers;
  Answer['assets'] := TData.Map;
  Result := Json(Answer);
end;

{ Pages }

function PageHandler(Request: TRequest): TResponse;
var
  I: Integer;
  Html, Source: string;
  Component: TLivewireComponent;
  Values: TData;
begin
  Html := '';
  Component := nil;
  for I := 0 to High(Pages) do
    if Pages[I].Route = Request.Route then
      Html := MountNew(Pages[I].Component, Request.Params, '', Component);
  if Component = nil then
    raise EHttp.Create(404);
  Values := TData.Map;
  Values['layout'] := Component.FLayout;
  Values['title'] := Component.FTitle;
  Values['slot'] := TData.Html(Html);
  Source := '@extends($layout)';
  if Component.FTitle <> '' then
    Source := Source + '@section(''title'', $title)'
  else
    Values.Remove('title');
  Source := Source + '@section(''content''){{ $slot }}@endsection';
  ShareForViews;
  Result := HtmlText(PageFilter(RenderText(Source, Values)));
end;

class function TLivewireRoute.Livewire(const Path, Component: string): TRoute;
begin
  Result := Route.Get(Path, PageHandler);
  SetLength(Pages, Length(Pages) + 1);
  Pages[High(Pages)].Route := Result;
  Pages[High(Pages)].Component := Component;
end;

{ The script }

{ It is packed in the program. }
procedure Unpack;
var
  I: Integer;
  Text: string;
  Source: TStringStream;
  Unpacked: TDecompressionStream;
  Target: TStringStream;
begin
  EnterCriticalSection(Lock);
  try
    if Plain <> '' then Exit;
    Text := '';
    for I := 0 to High(LivewireLines) do
      Text := Text + LivewireLines[I];
    Packed_ := DecodeStringBase64(Text);
    { The head of a gzip file without a name has ten bytes. }
    Source := TStringStream.Create(Copy(Packed_, 11, MaxInt));
    Target := TStringStream.Create('');
    Unpacked := nil;
    try
      Unpacked := TDecompressionStream.Create(Source, True);
      SetLength(Text, 65536);
      repeat
        I := Unpacked.Read(Text[1], Length(Text));
        Target.WriteBuffer(Text[1], I);
      until I < Length(Text);
      Plain := Target.DataString;
    finally
      Unpacked.Free;
      Target.Free;
      Source.Free;
    end;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

function HandleScript(Request: TRequest): TResponse;
begin
  Unpack;
  Result := TResponse.Create;
  Result.WithType('text/javascript; charset=utf-8');
  { The address has the sum of the script in it. }
  Result.WithHeader('Cache-Control', 'public, max-age=31536000, immutable');
  Result.WithHeader('Vary', 'Accept-Encoding');
  if Pos('gzip', LowerCase(Request.Header('Accept-Encoding'))) > 0 then
  begin
    Result.WithHeader('Content-Encoding', 'gzip');
    Result.Content := Packed_;
  end
  else
    Result.Content := Plain;
end;

procedure LivewireRoutes;
begin
  Route.Post('/livewire/update', HandleUpdate).Name('livewire.update');
  Route.Get('/livewire/livewire.js', HandleScript).Name('livewire.script');
end;

function Styles: string;
const
  Hidden: array[0..19] of string = ('loading', 'loading.delay', 'loading.list-item',
    'loading.inline-block', 'loading.inline', 'loading.block', 'loading.flex', 'loading.table',
    'loading.grid', 'loading.inline-flex', 'loading.delay.none', 'loading.delay.shortest',
    'loading.delay.shorter', 'loading.delay.short', 'loading.delay.default', 'loading.delay.long',
    'loading.delay.longer', 'loading.delay.longest', 'offline', 'cloak');
var
  I: Integer;
  Name: string;
begin
  Result := '';
  if NeedState.HasStyles then Exit;
  State.HasStyles := True;
  Result := '<style data-livewire-style>';
  for I := 0 to High(Hidden) do
  begin
    { Twice, so that it wins over a class }
    Name := '[wire\:' + StringReplace(Hidden[I], '.', '\.', [rfReplaceAll]) + ']';
    Result := Result + IfThen(I > 0, ',') + Name + Name;
  end;
  Result := Result + ',[wire\:dirty]:not(textarea):not(input):not(select)' +
    '{display:none}[x-cloak]{display:none!important}' +
    ':root{--livewire-progress-bar-color:#2299dd}' +
    'dialog#livewire-error::backdrop{background-color:rgba(0,0,0,.6)}</style>';
end;

function Scripts: string;
var
  Token: string;
begin
  Result := '';
  if NeedState.HasScripts then Exit;
  State.HasScripts := True;
  Token := '';
  if (CurrentRequest <> nil) and not CurrentRequest.Stateless then
    Token := CurrentRequest.Session.Token;
  Result := '<script src="/livewire/livewire.js?id=' + Copy(LivewireSum, 1, 12) + '" data-csrf="' +
    Token + '" data-module-url="/livewire" data-update-uri="/livewire/update" ' +
    'data-navigate-once="true"></script>';
end;

{ Every page with a component gets the script, unless it has it already. }
function AddScripts(const Html: string): string;
var
  Lower, Head: string;
  At, Next: Integer;
begin
  Result := Html;
  if (State = nil) or not State.Used then Exit;
  Head := Styles;
  At := Pos('</head>', LowerCase(Result));
  if At > 0 then
    Insert(Head, Result, At)
  else
    Result := Head + Result;
  Lower := LowerCase(Result);
  { The last one, as a text on the page could have another }
  At := 0;
  repeat
    Next := PosEx('</body>', Lower, At + 1);
    if Next > 0 then
      At := Next;
  until Next = 0;
  if At > 0 then
    Insert(Scripts, Result, At)
  else
    Result := Result + Scripts;
end;

{ For views }

function DirStyles(const Args: array of TData): TData;
begin
  Result := Styles;
end;

function DirScripts(const Args: array of TData): TData;
begin
  Result := Scripts;
end;

function DirThis(const Args: array of TData): TData;
begin
  if CurrentComponent = nil then
    raise EParavel.Create('@this and @entangle only work in the view of a Livewire component.');
  Result := 'window.Livewire.find(''' + CurrentComponent.Id + ''')';
end;

function NameOf(const Args: array of TData): string;
begin
  if Length(Args) = 0 then
    raise EParavel.Create('The directive needs a name.');
  Result := Args[0].AsString;
end;

function DirEntangle(const Args: array of TData): TData;
begin
  Result := DirThis([]).AsString + '.entangle(''' + EscapeHtml(NameOf(Args)) + ''')';
end;

function DirPersist(const Args: array of TData): TData;
begin
  Result := '<div x-persist="' + EscapeHtml(NameOf(Args)) + '">';
end;

function DirEndPersist(const Args: array of TData): TData;
begin
  Result := '</div>';
end;

function DirTeleport(const Args: array of TData): TData;
begin
  Result := '<template x-teleport="' + EscapeHtml(NameOf(Args)) + '">';
end;

function DirEndTeleport(const Args: array of TData): TData;
begin
  Result := '</template>';
end;

{ @livewire('note', [], key($note->id)) }
function FnKey(const Args: array of TData): TData;
begin
  Result := NameOf(Args);
end;

{ Pages of a list. In a component the number is one of its values. }

function PageOfComponent: Integer;
var
  Component: TLivewireComponent;
begin
  Component := CurrentComponent;
  if Component <> nil then
  begin
    Component.FPagesAreNew := Component.FPagesAreNew or not Component.FUsesPage;
    Component.FUsesPage := True;
    Result := Component.FPage;
  end
  else if Assigned(OldPage) then
    Result := OldPage
  else
    Result := 1;
end;

function PageUrlOfComponent(Page: Integer): string;
begin
  if CurrentComponent <> nil then
    Result := FullAddress(CurrentComponent.FPath) + '?page=' + IntToStr(Page)
  else if Assigned(OldPageUrl) then
    Result := OldPageUrl(Page)
  else
    Result := '?page=' + IntToStr(Page);
end;

function PageAttributesOfComponent(Page: Integer): string;
begin
  Result := '';
  if CurrentComponent <> nil then
    Result := ' wire:click.prevent="gotoPage(' + IntToStr(Page) + ')"';
end;

function IsAnswer(E: Exception): Boolean;
begin
  Result := (E is EHttp) or (E is EModelNotFound);
end;

{ For tests }

function LivewirePayload(const Snapshot, Token: string; const Updates: TData;
  const Calls: array of TData): string;
var
  Body, Item, List, One: TData;
  I: Integer;
begin
  List := TData.List;
  for I := 0 to Length(Calls) div 2 - 1 do
  begin
    One := TData.Map;
    One['method'] := Calls[I * 2];
    One['params'] := Calls[I * 2 + 1];
    List.Add(One);
  end;
  Item := TData.Map;
  Item['snapshot'] := Snapshot;
  Item['updates'] := Updates;
  Item['calls'] := List;
  List := TData.List;
  List.Add(Item);
  Body := TData.Map;
  Body['_token'] := Token;
  Body['components'] := List;
  Result := ToJson(Body);
end;

function LivewireValues(const Snapshot: string): TData;
var
  Data, Item: TData;
  I: Integer;
begin
  Data := ParseJson(Snapshot)['data'];
  Result := TData.Map;
  for I := 0 to Data.Count - 1 do
  begin
    Item := Data.At(I);
    if (Item.Kind = dkList) and (Item.At(1)['s'].AsString = 'mdl') then
      Result[Data.KeyAt(I)] := Item.At(1)['key']
    else
      Result[Data.KeyAt(I)] := HydrateData(Item);
  end;
end;

initialization
  InitCriticalSection(Lock);
  OldPage := CurrentPage;
  OldPageUrl := PageUrl;
  CurrentPage := PageOfComponent;
  PageUrl := PageUrlOfComponent;
  PageAttributes := PageAttributesOfComponent;
  PageFilter := AddScripts;
  BuiltTagAttributes := ' data-navigate-track="reload"';
  MountComponent := MountTag;
  KeepScript := KeepComponentScript;
  KeepError := IsAnswer;
  RegisterRoutes(LivewireRoutes, True);
  RegisterViewFunction('key', FnKey);
  RegisterDirective('livewireStyles', DirStyles);
  RegisterDirective('livewireScripts', DirScripts);
  RegisterDirective('this', DirThis);
  RegisterDirective('entangle', DirEntangle);
  RegisterDirective('persist', DirPersist);
  RegisterDirective('endpersist', DirEndPersist);
  RegisterDirective('teleport', DirTeleport);
  RegisterDirective('endteleport', DirEndTeleport);
end.
