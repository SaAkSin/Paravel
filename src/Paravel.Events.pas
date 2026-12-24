{ Something has happened, and other parts of the program want to know it.

    type
      TOrderShipped = class(TEvent)
      private
        FOrder: TOrder;
      published
        property Order: TOrder read FOrder write FOrder;
      end;

    procedure SendReceipt(Event: TEvent);
    begin
      Mail.SendTo(TOrderShipped(Event).Order.Email, TReceipt.Create);
    end;

    initialization
      Event.Listen(TOrderShipped, SendReceipt);

    Shipped := TOrderShipped.Create;
    Shipped.Order := Order;
    Event.Dispatch(Shipped);

  A listener with ListenQueued is a job, see Paravel.Queue. The published properties of the
  event go with it. }
unit Paravel.Events;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support;

type
  {$M+}
  TEvent = class(TDataObject)
  private
    FStopped: Boolean;
    FExceptSocket: string;
  public
    { The listeners after this one are not called. }
    procedure Stop;
    property Stopped: Boolean read FStopped;

    { The channels whose browsers get it after the listeners, see Paravel.Broadcast. None
      without a change }
    function BroadcastOn: TStringArray; virtual;
    { Its name for the browser: OrderShipped for TOrderShipped }
    function BroadcastAs: string; virtual;
    { The published properties, and models with their columns that are not hidden }
    function BroadcastWith: TData; virtual;
    { Without the queue }
    function BroadcastNow: Boolean; virtual;
    { Leaves out the browser that has sent this request, because it knows already }
    procedure ToOthers;
    property ExceptSocket: string read FExceptSocket write FExceptSocket;
  end;
  {$M-}
  TEventClass = class of TEvent;
  TListener = procedure(Event: TEvent);

  Event = class
  public
    { Listeners are called in this order. One for a class also gets the classes below it, so
      TEvent gets everything. }
    class procedure Listen(EventClass: TEventClass; Listener: TListener); static;
    { The name finds the listener again, also after the program was built again. }
    class procedure ListenQueued(EventClass: TEventClass; const Name: string; Listener: TListener;
      const QueueName: string = ''); static;
    class procedure Dispatch(Event: TEvent); reintroduce; static;
    class function HasListeners(EventClass: TEventClass): Boolean; static;
    { For tests: events are written down, and no listener is called. }
    class procedure Fake; static;
    { Maps with event and data }
    class function Dispatched: TData; static;
    class procedure StopFaking; static;
  end;

var
  { Set by Paravel.Broadcast }
  OnBroadcast: procedure(Event: TEvent) = nil;
  OnToOthers: procedure(Event: TEvent) = nil;

implementation

uses
  TypInfo, Paravel.Model, Paravel.Queue;

type
  TNamedListener = record
    EventClass: TEventClass;
    { '' for one that is called at once }
    Name, QueueName: string;
    Listener: TListener;
  end;

  TCallListener = class(TJob)
  private
    FListener, FData, FEvent: string;
  public
    procedure Handle; override;
  published
    property Listener: string read FListener write FListener;
    property Event: string read FEvent write FEvent;
    property Data: string read FData write FData;
  end;

var
  Listeners: array of TNamedListener;
  Faking: Boolean = False;
  FakeEvents: TStringArray;

procedure TEvent.Stop;
begin
  FStopped := True;
end;

function TEvent.BroadcastOn: TStringArray;
begin
  Result := nil;
end;

function TEvent.BroadcastAs: string;
begin
  Result := ClassName;
  if (Length(Result) > 1) and (Result[1] = 'T') and (Result[2] in ['A'..'Z']) then
    Delete(Result, 1, 1);
end;

function TEvent.BroadcastWith: TData;
var
  List: PPropList;
  I, Count: Integer;
  Item: TObject;
begin
  Result := PackObject(Self);
  if ClassInfo = nil then Exit;
  Count := GetPropList(PTypeInfo(ClassInfo), List);
  if Count = 0 then Exit;
  try
    for I := 0 to Count - 1 do
      if List^[I]^.PropType^.Kind = tkClass then
      begin
        Item := GetObjectProp(Self, List^[I]);
        if Item is TModel then
          Result[SnakeCase(List^[I]^.Name)] := TModel(Item).ToData;
      end;
  finally
    FreeMem(List);
  end;
end;

function TEvent.BroadcastNow: Boolean;
begin
  Result := False;
end;

procedure NeedBroadcast(Item: TEvent);
begin
  if not Assigned(OnBroadcast) then
    raise EParavel.CreateFmt('%s goes to browsers, so the program needs Paravel.Broadcast in ' +
      'its uses.', [Item.ClassName]);
end;

procedure TEvent.ToOthers;
begin
  NeedBroadcast(Self);
  OnToOthers(Self);
end;

procedure TCallListener.Handle;
var
  I: Integer;
  Item: TEvent;
begin
  for I := 0 to High(Listeners) do
    if Listeners[I].Name = Listener then
    begin
      { The class of the listener. An event of a class below it has all of its properties. }
      Item := Listeners[I].EventClass.Create;
      UnpackObject(Item, ParseJson(Data));
      Listeners[I].Listener(Item);
      Exit;
    end;
  raise EParavel.CreateFmt('The program has no listener %s.', [Listener]);
end;

procedure AddListener(EventClass: TEventClass; const Name, QueueName: string; Listener: TListener);
begin
  SetLength(Listeners, Length(Listeners) + 1);
  Listeners[High(Listeners)].EventClass := EventClass;
  Listeners[High(Listeners)].Name := Name;
  Listeners[High(Listeners)].QueueName := QueueName;
  Listeners[High(Listeners)].Listener := Listener;
end;

class procedure Event.Listen(EventClass: TEventClass; Listener: TListener);
begin
  AddListener(EventClass, '', '', Listener);
end;

class procedure Event.ListenQueued(EventClass: TEventClass; const Name: string;
  Listener: TListener; const QueueName: string);
var
  I: Integer;
begin
  if Name = '' then
    raise EParavel.Create('A listener for the queue needs a name.');
  for I := 0 to High(Listeners) do
    if Listeners[I].Name = Name then
      raise EParavel.CreateFmt('There are two listeners with the name %s.', [Name]);
  AddListener(EventClass, Name, QueueName, Listener);
end;

class procedure Event.Dispatch(Event: TEvent);
var
  I: Integer;
  Job: TCallListener;
  Data: TData;
begin
  if Faking then
  begin
    Data := TData.Map;
    Data['event'] := Event.ClassName;
    Data['data'] := PackObject(Event);
    SetLength(FakeEvents, Length(FakeEvents) + 1);
    FakeEvents[High(FakeEvents)] := ToJson(Data);
    Exit;
  end;
  for I := 0 to High(Listeners) do
  begin
    if Event.Stopped then Exit;
    if not Event.InheritsFrom(Listeners[I].EventClass) then Continue;
    if Listeners[I].Name = '' then
      Listeners[I].Listener(Event)
    else
    begin
      Job := TCallListener.Create;
      Job.Listener := Listeners[I].Name;
      Job.Event := Event.ClassName;
      Job.Data := ToJson(PackObject(Event));
      Job.QueueName := Listeners[I].QueueName;
      Queue.Push(Job);
    end;
  end;
  if Event.Stopped or (Event.BroadcastOn = nil) then Exit;
  NeedBroadcast(Event);
  OnBroadcast(Event);
end;

class function Event.HasListeners(EventClass: TEventClass): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(Listeners) do
    Result := Result or EventClass.InheritsFrom(Listeners[I].EventClass);
end;

class procedure Event.Fake;
begin
  Faking := True;
  FakeEvents := nil;
end;

class function Event.Dispatched: TData;
var
  I: Integer;
begin
  Result := TData.List;
  for I := 0 to High(FakeEvents) do
    Result.Add(ParseJson(FakeEvents[I]));
end;

class procedure Event.StopFaking;
begin
  Faking := False;
  FakeEvents := nil;
end;

initialization
  RegisterJob(TCallListener);
end.
