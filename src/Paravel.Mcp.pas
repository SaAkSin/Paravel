{ Tools for the programs of others that have a language model, with the Model Context Protocol
  (MCP). A server has a name and tools, and each tool says what it needs and does it:

    type
      TOrderStatus = class(TMcpTool)
      protected
        function Description: string; override;
        function Parameters: TData; override;
        function Handle(Call: TMcpCall): TMcpAnswer; override;
      end;

      TShopServer = class(TMcpServer)
      protected
        function Tools: TMcpTools; override;
      end;

    function TOrderStatus.Parameters: TData;
    begin
      Result := Mcp.Fields(['number', Mcp.Str('The number of the order').Max(20).Required]);
    end;

    function TOrderStatus.Handle(Call: TMcpCall): TMcpAnswer;
    begin
      Call.Validate(['number', 'required|string|max:20']);
      Result := Mcp.Text(StatusOf(Call['number'].AsString));
    end;

    Mcp.Web('/mcp', TShopServer).Middleware(['auth.token']);
    Mcp.Local('shop', TShopServer);

  Web is for the routes: other computers ask this address. Local is for a program on the same
  computer, which starts "MyProgram mcp:start shop" and writes to it.

  There are tools, and no resources and prompts. Programs get the same answers as from
  laravel/mcp 1.1. }
unit Paravel.Mcp;

{$mode delphi}{$H+}

interface

uses
  Paravel.Support, Paravel.Routing;

type
  { For Handle of a tool: the model reads this text and can try something else. The text of any
    other exception goes into the log, and the model only learns that the tool has failed. }
  EMcpTool = class(EParavel);

  { What a value has to be, as JSON Schema: Mcp.Str('Its name').Max(100).Required }
  TMcpField = record
  private
    FData: TData;
    function Put(const Name: string; const Value: TData): TMcpField;
    function PutLimit(const Start: string; Value: Double): TMcpField;
  public
    function Description(const Text: string): TMcpField;
    function Title(const Text: string): TMcpField;
    { For Mcp.Fields: it may not be left out }
    function Required: TMcpField;
    { NULL is possible as well }
    function Nullable: TMcpField;
    { The least and the most: letters of a text, elements of a list, or a number }
    function Min(Value: Double): TMcpField;
    function Max(Value: Double): TMcpField;
    function OneOf(const Values: array of TData): TMcpField;
    function Default(const Value: TData): TMcpField;
    { A regular expression of JavaScript }
    function Pattern(const Expression: string): TMcpField;
    { date, date-time, email, uri and so on }
    function Format(const Name: string): TMcpField;
    { For Mcp.Fields: no other names }
    function NothingElse: TMcpField;
    class operator Implicit(const Field: TMcpField): TData;
  end;

  { One call of a tool }
  TMcpCall = class(TDataObject)
  private
    FInput, FMeta: TData;
    function GetValue(const Name: string): TData;
  public
    { The values come from the model, which may have them from anybody. Parameters only tells it
      what to send. So check them here, with the rules of Paravel.Validation. The model reads the
      messages. }
    function Validate(const Rules: array of string): TData; overload;
    function Validate(const Rules, Messages: array of string): TData; overload;
    { A map }
    property Input: TData read FInput;
    { What the other program says besides, or NULL }
    property Meta: TData read FMeta;
    property Values[const Name: string]: TData read GetValue; default;
  end;

  { From Mcp.Text and the others }
  TMcpAnswer = class(TDataObject)
  private
    FParts, FMeta, FStructured: TData;
    FIsError: Boolean;
    function Add(const Part: TData): TMcpAnswer;
  public
    constructor Create; override;
    function AddText(const Text: string): TMcpAnswer;
    { Content is what is in the file. }
    function AddImage(const Content, ContentType: string): TMcpAnswer;
    { For programs, besides the text for the model. A map }
    function WithStructured(const Data: TData): TMcpAnswer;
    { For the other program, not for the model }
    function WithMeta(const Name: string; const Value: TData): TMcpAnswer;
    { The same, for the last text or image }
    function WithPartMeta(const Name: string; const Value: TData): TMcpAnswer;
    { What the other program gets }
    function ToData: TData; override;
    property IsError: Boolean read FIsError;
  end;

  TMcpTool = class(TDataObject)
  protected
    { Without it, the name of the class: order-status for TOrderStatus }
    function Name: string; virtual;
    { For people. Without it, the name of the class: Order Status }
    function Title: string; virtual;
    { What it does and when it helps. The model decides by this text. }
    function Description: string; virtual; abstract;
    { What it needs to know, from Mcp.Fields. Without it, nothing }
    function Parameters: TData; virtual;
    { What is in WithStructured, from Mcp.Fields. Without it, nobody is told }
    function Output: TData; virtual;
    { What the other program should know before it asks its user. A map with True or False for
      readOnlyHint, destructiveHint, idempotentHint and openWorldHint }
    function Hints: TData; virtual;
    { Whether there is this tool now }
    function IsAvailable: Boolean; virtual;
    { CurrentRequest is the request, or nil for a local server. }
    function Handle(Call: TMcpCall): TMcpAnswer; virtual; abstract;
  end;
  TMcpTools = array of TMcpTool;

  { There is a new one for each message. }
  TMcpServer = class(TDataObject)
  protected
    { Without it, APP_NAME }
    function Name: string; virtual;
    function Version: string; virtual;
    { What the model should know about all tools together }
    function Instructions: string; virtual;
    function Tools: TMcpTools; virtual; abstract;
  end;
  TMcpServerClass = class of TMcpServer;

  Mcp = class
  public
    { For the routes. Everybody can ask this address, so give it a middleware. A server that
      browsers can reach should look at the header Origin there as well. }
    class function Web(const Path: string; Server: TMcpServerClass): TRoute; static;
    { For the command mcp:start }
    class procedure Local(const Name: string; Server: TMcpServerClass); static;

    { The form of data. Values has names and what they are, in turn }
    class function Fields(const Values: array of TData): TMcpField; static;
    class function Str(const Description: string = ''): TMcpField; static;
    class function Int(const Description: string = ''): TMcpField; static;
    class function Float(const Description: string = ''): TMcpField; static;
    class function Bool(const Description: string = ''): TMcpField; static;
    class function ListOf(const Item: TData; const Description: string = ''): TMcpField; static;

    { Answers of tools }
    class function Text(const Value: string): TMcpAnswer; static;
    { The model reads why it does not work. }
    class function Error(const Value: string): TMcpAnswer; static;
    { A map, for programs, and the same as a text for the model }
    class function Structured(const Data: TData): TMcpAnswer; static;
    class function Image(const Content, ContentType: string): TMcpAnswer; static;

    { Answers one message, for tests and for other ways to send it. '' when it needs no answer,
      and a line for each when there are several. }
    class function Answer(Server: TMcpServerClass; const Message: string): string; static;
  end;

implementation

uses
  SysUtils, Classes, Paravel.Http, Paravel.Crypto, Paravel.Validation, Paravel.Auth,
  Paravel.Logging, Paravel.Application;

const
  ParseError = -32700;
  InvalidRequest = -32600;
  MethodNotFound = -32601;
  InvalidParams = -32602;
  InternalError = -32603;
  HeaderMismatch = -32020;
  UnsupportedVersion = -32022;

  { Since this version there is no initialize. Every message says its version. }
  Latest = '2026-07-28';
  { Those with initialize. The first is for a program that wants another one. }
  Older: array[0..2] of string = ('2025-11-25', '2025-06-18', '2025-03-26');

  MetaStart = 'io.modelcontextprotocol/';
  { Fields takes it away again. }
  RequiredMark = '?required';
  DefaultPage = 15;
  LargestPage = 50;

type
  { The answer is an error of the protocol. }
  EMcp = class(EParavel)
  private
    FCode: Integer;
    FData: TData;
  public
    constructor Create(ACode: Integer; const Text: string); reintroduce;
  end;

  { What one message leads to }
  TReply = record
    Lines: TStringArray;
    { The code of the error, or 0 }
    Code: Integer;
    { They go out as events, even if it is only one. }
    IsStream: Boolean;
  end;

  TPlace = record
    Name: string;
    Server: TMcpServerClass;
  end;

var
  WebServers, LocalServers: array of TPlace;

constructor EMcp.Create(ACode: Integer; const Text: string);
begin
  inherited Create(Text);
  FCode := ACode;
  FData := TData.Null;
end;

{ As other programs write it. A text for the model must not have the \u003c in it that a page
  needs. }
function Plain(const Value: TData): string;
begin
  Result := ToJson(Value, False, False);
end;

{ TOrderStatus becomes OrderStatus. }
function PlainClassName(Item: TObject): string;
begin
  Result := Item.ClassName;
  if (Length(Result) > 1) and (Result[1] = 'T') and (Result[2] in ['A'..'Z']) then
    Delete(Result, 1, 1);
end;

function TextOf(const Map: TData; const Name: string): string;
begin
  Result := '';
  if Map[Name].Kind = dkString then
    Result := Map[Name].AsString;
end;

{ An empty list is what PHP makes of an empty map. }
function IsMap(const Value: TData): Boolean;
begin
  Result := (Value.Kind = dkMap) or (Value.Kind = dkList) and (Value.Count = 0);
end;

function ListOfTexts(const Values: array of string): TData;
var
  Value: string;
begin
  Result := TData.List;
  for Value in Values do
    Result.Add(Value);
end;

function IsOneOf(const Text: string; const Values: array of string): Boolean;
var
  Value: string;
begin
  for Value in Values do
    if Value = Text then Exit(True);
  Result := False;
end;

{ TMcpField }

function TMcpField.Put(const Name: string; const Value: TData): TMcpField;
begin
  { Another one, so that a field can be the start of several }
  Result.FData := FData.Copy;
  Result.FData[Name] := Value;
end;

function TMcpField.PutLimit(const Start: string; Value: Double): TMcpField;
var
  Kind, Name: string;
begin
  Kind := FData['type'].AsString;
  if FData['type'].Kind = dkList then
    Kind := FData['type'].At(0).AsString;
  if Kind = 'string' then
    Name := Start + 'Length'
  else if Kind = 'array' then
    Name := Start + 'Items'
  else
    Name := Start + 'imum';
  if Frac(Value) = 0 then
    Result := Put(Name, Trunc(Value))
  else
    Result := Put(Name, Value);
end;

function TMcpField.Description(const Text: string): TMcpField;
begin
  Result := Put('description', Text);
end;

function TMcpField.Title(const Text: string): TMcpField;
begin
  Result := Put('title', Text);
end;

function TMcpField.Required: TMcpField;
begin
  Result := Put(RequiredMark, True);
end;

function TMcpField.Nullable: TMcpField;
var
  Kinds: TData;
begin
  if FData['type'].Kind = dkList then Exit(Self);
  Kinds := TData.List;
  Kinds.Add(FData['type']);
  Kinds.Add('null');
  Result := Put('type', Kinds);
end;

function TMcpField.Min(Value: Double): TMcpField;
begin
  Result := PutLimit('min', Value);
end;

function TMcpField.Max(Value: Double): TMcpField;
begin
  Result := PutLimit('max', Value);
end;

function TMcpField.OneOf(const Values: array of TData): TMcpField;
var
  List, Value: TData;
begin
  List := TData.List;
  for Value in Values do
    List.Add(Value);
  Result := Put('enum', List);
end;

function TMcpField.Default(const Value: TData): TMcpField;
begin
  Result := Put('default', Value);
end;

function TMcpField.Pattern(const Expression: string): TMcpField;
begin
  Result := Put('pattern', Expression);
end;

function TMcpField.Format(const Name: string): TMcpField;
begin
  Result := Put('format', Name);
end;

function TMcpField.NothingElse: TMcpField;
begin
  Result := Put('additionalProperties', False);
end;

class operator TMcpField.Implicit(const Field: TMcpField): TData;
begin
  Result := Field.FData;
end;

{ TMcpCall }

function TMcpCall.GetValue(const Name: string): TData;
begin
  Result := FInput[Name];
end;

function TMcpCall.Validate(const Rules: array of string): TData;
begin
  Result := ValidateData(FInput, Rules);
end;

function TMcpCall.Validate(const Rules, Messages: array of string): TData;
begin
  Result := ValidateData(FInput, Rules, Messages);
end;

{ TMcpAnswer }

constructor TMcpAnswer.Create;
begin
  inherited Create;
  FParts := TData.List;
  FMeta := TData.Map;
  FStructured := TData.Null;
end;

function TMcpAnswer.Add(const Part: TData): TMcpAnswer;
begin
  FParts.Add(Part);
  Result := Self;
end;

function TMcpAnswer.AddText(const Text: string): TMcpAnswer;
var
  Part: TData;
begin
  Part := TData.Map;
  Part['type'] := 'text';
  Part['text'] := Text;
  Result := Add(Part);
end;

function TMcpAnswer.AddImage(const Content, ContentType: string): TMcpAnswer;
var
  Part: TData;
begin
  Part := TData.Map;
  Part['type'] := 'image';
  Part['data'] := ToBase64(Content);
  Part['mimeType'] := ContentType;
  Result := Add(Part);
end;

function TMcpAnswer.WithStructured(const Data: TData): TMcpAnswer;
begin
  if Data.Kind <> dkMap then
    raise EParavel.Create('The structured part of an answer has to be a map.');
  FStructured := Data;
  Result := Self;
end;

function TMcpAnswer.WithMeta(const Name: string; const Value: TData): TMcpAnswer;
begin
  FMeta[Name] := Value;
  Result := Self;
end;

function TMcpAnswer.WithPartMeta(const Name: string; const Value: TData): TMcpAnswer;
var
  Part, Meta: TData;
begin
  if FParts.Count = 0 then
    raise EParavel.Create('The answer has no text or image yet.');
  Part := FParts.At(FParts.Count - 1);
  Meta := Part['_meta'];
  if Meta.IsNull then
  begin
    Meta := TData.Map;
    Part['_meta'] := Meta;
  end;
  Meta[Name] := Value;
  Result := Self;
end;

function TMcpAnswer.ToData: TData;
begin
  Result := TData.Map;
  Result['content'] := FParts;
  Result['isError'] := FIsError;
  if FMeta.Count > 0 then
    Result['_meta'] := FMeta;
  if not FStructured.IsNull then
    Result['structuredContent'] := FStructured;
end;

{ TMcpTool }

function TMcpTool.Name: string;
begin
  Result := StringReplace(SnakeCase(PlainClassName(Self)), '_', '-', [rfReplaceAll]);
end;

function TMcpTool.Title: string;
var
  Text: string;
  I: Integer;
begin
  Text := PlainClassName(Self);
  Result := Copy(Text, 1, 1);
  for I := 2 to Length(Text) do
  begin
    if Text[I] in ['A'..'Z'] then
      Result := Result + ' ';
    Result := Result + Text[I];
  end;
end;

function TMcpTool.Parameters: TData;
begin
  Result := Mcp.Fields([]);
end;

function TMcpTool.Output: TData;
begin
  Result := TData.Null;
end;

function TMcpTool.Hints: TData;
begin
  Result := TData.Map;
end;

function TMcpTool.IsAvailable: Boolean;
begin
  Result := True;
end;

{ TMcpServer }

function TMcpServer.Name: string;
begin
  Result := Env('APP_NAME', 'Paravel');
end;

function TMcpServer.Version: string;
begin
  Result := '1.0.0';
end;

function TMcpServer.Instructions: string;
begin
  Result := '';
end;

{ Messages }

function CheckMessage(const Message: TData): Boolean;
var
  Kind: TDataKind;
begin
  { Several at once are no longer part of the protocol, and so a list is wrong too. }
  if Message.Kind <> dkMap then
    raise EMcp.Create(InvalidRequest, 'Invalid Request: The message must be an object.');
  Result := Message.Has('id');
  if Result then
  begin
    Kind := Message['id'].Kind;
    if not (Kind in [dkInteger, dkString]) then
      raise EMcp.Create(InvalidRequest, 'Invalid Request: The [id] member must be a string, number.');
  end;
  if TextOf(Message, 'jsonrpc') <> '2.0' then
    raise EMcp.Create(InvalidRequest,
      'Invalid Request: The [jsonrpc] member must be exactly [2.0].');
  if Message['method'].Kind <> dkString then
    raise EMcp.Create(InvalidRequest,
      'Invalid Request: The [method] member is required and must be a string.');
  if Message.Has('params') and not IsMap(Message['params']) then
    raise EMcp.Create(InvalidParams, 'Invalid params: The [params] member must be an object.');
end;

{ What a message says about itself, as a map or NULL }
function MetaOf(const Message: TData): TData;
begin
  Result := Message['params']['_meta'];
  if not IsMap(Result) then
    Result := TData.Null;
end;

{ Whether it belongs to a version with initialize }
function IsOlder(const Message: TData): Boolean;
var
  Meta: TData;
begin
  Meta := MetaOf(Message);
  Result := not Meta.Has(MetaStart + 'protocolVersion') and
    not Meta.Has(MetaStart + 'clientCapabilities');
end;

function VersionError(const Supported: array of string; const Wanted: TData): EMcp;
begin
  Result := EMcp.Create(UnsupportedVersion, 'Unsupported protocol version');
  Result.FData := TData.Map;
  Result.FData['supported'] := ListOfTexts(Supported);
  Result.FData['requested'] := Wanted;
end;

procedure CheckVersion(const Message: TData);
const
  Missing = 'Invalid params: The request [_meta] is missing the required [%s] member.';
var
  Meta: TData;
begin
  Meta := MetaOf(Message);
  if Meta[MetaStart + 'protocolVersion'].Kind <> dkString then
    raise EMcp.Create(InvalidParams, Format(Missing, [MetaStart + 'protocolVersion']));
  if not IsMap(Meta[MetaStart + 'clientCapabilities']) then
    raise EMcp.Create(InvalidParams, Format(Missing, [MetaStart + 'clientCapabilities']));
  if TextOf(Meta, MetaStart + 'protocolVersion') <> Latest then
    raise VersionError([Latest], Meta[MetaStart + 'protocolVersion']);
end;

function Capabilities: TData;
var
  Name: string;
  Item: TData;
begin
  Result := TData.Map;
  for Name in ['tools', 'resources', 'prompts'] do
  begin
    Item := TData.Map;
    Item['listChanged'] := False;
    Result[Name] := Item;
  end;
end;

function ToolData(Tool: TMcpTool): TData;
var
  Schema, Notes, Hints, Output: TData;
  I: Integer;
begin
  Schema := Tool.Parameters.Copy;
  { Programs expect it, even if there is nothing in it. }
  if not Schema.Has('properties') then
    Schema['properties'] := TData.Map;
  Notes := TData.Map;
  Notes['title'] := Tool.Title;
  Hints := Tool.Hints;
  for I := 0 to Hints.Count - 1 do
    Notes[Hints.KeyAt(I)] := Hints.At(I);
  Result := TData.Map;
  Result['name'] := Tool.Name;
  Result['title'] := Tool.Title;
  Result['description'] := Tool.Description;
  Result['inputSchema'] := Schema;
  Result['annotations'] := Notes;
  Output := Tool.Output;
  if Output['properties'].Count > 0 then
    Result['outputSchema'] := Output;
end;

function AvailableTools(Server: TMcpServer): TMcpTools;
var
  Tool: TMcpTool;
begin
  Result := nil;
  for Tool in Server.Tools do
    if Tool.IsAvailable then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Tool;
    end;
end;

function ListTools(Server: TMcpServer; const Params: TData): TData;
var
  All: TMcpTools;
  List, Cursor: TData;
  Size, First, I: Integer;
  Text: string;
begin
  All := AvailableTools(Server);
  Size := DefaultPage;
  if Params['per_page'].Kind = dkInteger then
    if Params['per_page'].AsInteger < 1 then
      Size := 1
    else if Params['per_page'].AsInteger > LargestPage then
      Size := LargestPage
    else
      Size := Params['per_page'].AsInteger;
  { One that is not from here begins again. After the last tool, there are none. }
  First := 0;
  Text := FromBase64(TextOf(Params, 'cursor'));
  if Text <> '' then
    try
      Cursor := ParseJson(Text)['offset'];
      if (Cursor.Kind = dkInteger) and (Cursor.AsInteger > 0) then
        if Cursor.AsInteger > Length(All) then
          First := Length(All)
        else
          First := Cursor.AsInteger;
    except
      on EParavel do ;
    end;
  List := TData.List;
  for I := First to High(All) do
    if I < First + Size then
      List.Add(ToolData(All[I]));
  Result := TData.Map;
  Result['tools'] := List;
  if First + Size < Length(All) then
  begin
    Cursor := TData.Map;
    Cursor['offset'] := First + Size;
    Result['nextCursor'] := ToBase64(Plain(Cursor));
  end;
end;

{ All messages of a form, as one text }
function MessagesOf(const Errors: TData): string;
var
  I, J: Integer;
begin
  Result := '';
  for I := 0 to Errors.Count - 1 do
    for J := 0 to Errors.At(I).Count - 1 do
      Result := Trim(Result + ' ' + Errors.At(I).At(J).AsString);
end;

function CallTool(Server: TMcpServer; const Message: TData): TData;
var
  Params: TData;
  Tool, Found: TMcpTool;
  Call: TMcpCall;
  Answer: TMcpAnswer;
begin
  Params := Message['params'];
  if Params['name'].IsNull then
    raise EMcp.Create(InvalidParams, 'Missing [name] parameter.');
  Found := nil;
  for Tool in AvailableTools(Server) do
    if (Found = nil) and (Tool.Name = TextOf(Params, 'name')) then
      Found := Tool;
  if Found = nil then
    raise EMcp.Create(InvalidParams, Format('Tool [%s] not found.', [Params['name'].AsString]));
  Call := TMcpCall.Create;
  Call.FInput := TData.Map;
  if Params['arguments'].Kind = dkMap then
    Call.FInput := Params['arguments'];
  Call.FMeta := MetaOf(Message);
  try
    Answer := Found.Handle(Call);
    if Answer = nil then
      raise EParavel.CreateFmt('The tool %s has no answer.', [Found.ClassName]);
  except
    on E: EMcpTool do Answer := Mcp.Error(E.Message);
    on E: EDenied do Answer := Mcp.Error(E.Message);
    on E: EValidation do Answer := Mcp.Error(MessagesOf(E.Errors));
    on E: Exception do
    begin
      Logger.Error(Format('The tool %s has failed. %s: %s', [Found.ClassName, E.ClassName,
        E.Message]));
      Answer := Mcp.Error('An internal server error occurred.');
    end;
  end;
  Result := Answer.ToData;
end;

function EmptyList(const Name: string): TData;
begin
  Result := TData.Map;
  Result[Name] := TData.List;
end;

{ What a method answers. Raises EMcp }
function ResultOf(Server: TMcpServer; const Method: string; const Message: TData): TData;
var
  Params, Info: TData;
  Wanted: string;
begin
  Params := Message['params'];
  if Method = 'tools/list' then
    Result := ListTools(Server, Params)
  else if Method = 'tools/call' then
    Result := CallTool(Server, Message)
  else if Method = 'ping' then
    Result := TData.Map
  else if Method = 'initialize' then
  begin
    Wanted := TextOf(Params, 'protocolVersion');
    if not IsOneOf(Wanted, Older) then
      Wanted := Older[0];
    Info := TData.Map;
    Info['name'] := Server.Name;
    Info['version'] := Server.Version;
    Result := TData.Map;
    Result['protocolVersion'] := Wanted;
    Result['capabilities'] := Capabilities;
    Result['serverInfo'] := Info;
    if Server.Instructions <> '' then
      Result['instructions'] := Server.Instructions;
  end
  else if Method = 'server/discover' then
  begin
    Result := TData.Map;
    Result['supportedVersions'] := ListOfTexts([Latest]);
    Result['capabilities'] := Capabilities;
    if Server.Instructions <> '' then
      Result['instructions'] := Server.Instructions;
  end
  { There are none, but programs ask for them. }
  else if Method = 'resources/list' then
    Result := EmptyList('resources')
  else if Method = 'resources/templates/list' then
    Result := EmptyList('resourceTemplates')
  else if Method = 'prompts/list' then
    Result := EmptyList('prompts')
  else if Method = 'resources/read' then
  begin
    if TextOf(Params, 'uri') = '' then
      raise EMcp.Create(InvalidParams, 'Missing [uri] parameter.');
    raise EMcp.Create(InvalidParams, Format('Resource [%s] not found.', [TextOf(Params, 'uri')]));
  end
  else if Method = 'prompts/get' then
  begin
    if TextOf(Params, 'name') = '' then
      raise EMcp.Create(InvalidParams, 'Missing [name] parameter.');
    raise EMcp.Create(InvalidParams, Format('Prompt [%s] not found.', [TextOf(Params, 'name')]));
  end
  else if Method = 'completion/complete' then
    raise EMcp.Create(MethodNotFound, 'Server does not support completions capability.')
  else
    raise EMcp.Create(MethodNotFound, Format('The method [%s] was not found.', [Method]));
end;

{ With what every result has }
function Finish(Server: TMcpServer; const Method: string; const Message, Content: TData): TData;
var
  Params, Meta, Info: TData;
  I: Integer;
begin
  Params := Message['params'];
  Result := TData.Map;
  { Programs of the older versions can refuse an answer to ping that has something in it. }
  if (Method <> 'ping') or not IsOlder(Message) then
    Result['resultType'] := 'complete';
  if IsOneOf(Method, ['server/discover', 'tools/list', 'prompts/list', 'resources/list',
    'resources/templates/list']) and Params['inputResponses'].IsNull and
    Params['requestState'].IsNull then
  begin
    { Tools can come and go, and they can depend on the user. }
    Result['ttlMs'] := 0;
    Result['cacheScope'] := 'private';
  end;
  for I := 0 to Content.Count - 1 do
    Result[Content.KeyAt(I)] := Content.At(I);
  Info := TData.Map;
  Info['name'] := Server.Name;
  Info['version'] := Server.Version;
  Meta := TData.Map;
  if IsMap(Result['_meta']) then
    Meta := Result['_meta'].Copy;
  Meta[MetaStart + 'serverInfo'] := Info;
  Result['_meta'] := Meta;
end;

procedure AddLine(var Reply: TReply; const Id: TData; const Name: string; const Value: TData);
var
  Line: TData;
begin
  Line := TData.Map;
  Line['jsonrpc'] := '2.0';
  if not Id.IsNull then
    Line['id'] := Id;
  if Name = 'params' then
    Line['method'] := 'notifications/subscriptions/acknowledged';
  Line[Name] := Value;
  SetLength(Reply.Lines, Length(Reply.Lines) + 1);
  Reply.Lines[High(Reply.Lines)] := Plain(Line);
end;

procedure AddError(var Reply: TReply; const Id: TData; Code: Integer; const Text: string;
  const Data: TData);
var
  Error: TData;
begin
  Error := TData.Map;
  Error['code'] := Code;
  Error['message'] := Text;
  if not Data.IsNull then
    Error['data'] := Data;
  Reply.Code := Code;
  AddLine(Reply, Id, 'error', Error);
end;

function ReplyTo(ServerClass: TMcpServerClass; const Text: string): TReply;
var
  Server: TMcpServer;
  Message, Id, Content, Meta: TData;
  Method: string;
begin
  Result.Lines := nil;
  Result.Code := 0;
  Result.IsStream := False;
  Id := TData.Null;
  try
    try
      if not IsUtf8(Text) then
        raise EParavel.Create('This is not valid UTF-8.');
      Message := ParseJson(Text);
    except
      on EParavel do
        raise EMcp.Create(ParseError, 'Parse error: Invalid JSON was received by the server.');
    end;
    if Message['id'].Kind in [dkInteger, dkString] then
      Id := Message['id'];
    { Without an id nobody waits for an answer. }
    if not CheckMessage(Message) then Exit;
    if not IsOlder(Message) then
      CheckVersion(Message);
    if Message['params'].Has('arguments') and not IsMap(Message['params']['arguments']) then
      raise EMcp.Create(InvalidParams,
        'Invalid params: The [arguments] member must be an object.');
    Server := ServerClass.Create;
    Method := Message['method'].AsString;
    if Method = 'subscriptions/listen' then
    begin
      { Nothing here ever changes, so it ends at once. }
      Result.IsStream := True;
      Meta := TData.Map;
      Meta[MetaStart + 'subscriptionId'] := Id;
      Content := TData.Map;
      Content['_meta'] := Meta;
      Content['notifications'] := TData.Map;
      AddLine(Result, TData.Null, 'params', Content);
      Content := TData.Map;
      Content['_meta'] := Meta;
    end
    else
      Content := ResultOf(Server, Method, Message);
    AddLine(Result, Id, 'result', Finish(Server, Method, Message, Content));
  except
    on E: EMcp do
      AddError(Result, Id, E.FCode, E.Message, E.FData);
    on E: Exception do
    begin
      Logger.Error(Format('The MCP server %s has failed. %s: %s', [ServerClass.ClassName,
        E.ClassName, E.Message]));
      Result.Lines := nil;
      AddError(Result, Id, InternalError, 'Something went wrong while processing the request.',
        TData.Null);
    end;
  end;
end;

{ Requests }

function RawJson(const Text: string; Status: Integer): TResponse;
begin
  Result := HtmlText(Text, Status).WithType('application/json');
end;

function HandleWeb(Request: TRequest): TResponse;
var
  Place: TPlace;
  Reply: TReply;
  Line, Text: string;
  Status: Integer;
begin
  for Place in WebServers do
    if Place.Name = TRoute(Request.Route).Path then
    begin
      Reply := ReplyTo(Place.Server, Request.Body);
      if Reply.Lines = nil then
        Exit(RawJson('', 202));
      if Reply.IsStream then
      begin
        Text := '';
        for Line in Reply.Lines do
          Text := Text + 'data: ' + Line + #10#10;
        Exit(HtmlText(Text).WithType('text/event-stream').WithHeader('X-Accel-Buffering', 'no'));
      end;
      case Reply.Code of
        0: Status := 200;
        MethodNotFound: Status := 404;
        InternalError: Status := 500;
      else
        Status := 400;
      end;
      Exit(RawJson(Reply.Lines[0], Status));
    end;
  raise EHttp.Create(404);
end;

{ Some programs open the address to listen, and this answer tells them that there is nothing. }
function RefuseWeb(Request: TRequest): TResponse;
begin
  Result := RawJson('', 405).WithHeader('Allow', 'POST');
end;

{ What is wrong with a header that repeats a part of the message, or '' }
function Mismatch(Request: TRequest; const Name, Expected: string; Required, Known: Boolean): string;
const
  Start = '=?base64?';
  Ending = '?=';
var
  Value, Bytes: string;
begin
  Result := '';
  Value := Request.Header(Name);
  if Value = '' then
  begin
    if Required then
      Result := Format('Header mismatch: The [%s] header is required.', [Name]);
    Exit;
  end;
  if (Name = 'Mcp-Name') and StartsWith(Start, Value) and EndsWith(Ending, Value) then
  begin
    Bytes := FromBase64(Copy(Value, Length(Start) + 1, Length(Value) - Length(Start) -
      Length(Ending)));
    if Bytes <> '' then
      Value := Bytes;
  end;
  if Known and (Value <> Expected) then
    Result := Format('Header mismatch: The [%s] header value [%s] does not match the request ' +
      'body value [%s].', [Name, Value, Expected]);
end;

{ The first middleware of Web. What is between here and the server reads the headers, and must not
  see another method than the server. }
function CheckHeaders(Request: TRequest; const Next: TNext): TResponse;
var
  Message, Version: TData;
  Reply: TReply;
  Method, Key, Text, Wanted: string;
  Error: EMcp;
begin
  Message := TData.Null;
  try
    Message := ParseJson(Request.Body);
  except
    { The server says so. }
    on EParavel do ;
  end;
  Reply.Lines := nil;
  if (Message.Kind = dkMap) and not Message['id'].IsNull and (Message['method'].Kind = dkString) then
  begin
    Method := Message['method'].AsString;
    if IsOlder(Message) then
    begin
      Wanted := Request.Header('MCP-Protocol-Version');
      if (Wanted <> '') and not IsOneOf(Wanted, Older) then
      begin
        Error := VersionError(Older, Wanted);
        AddError(Reply, Message['id'], Error.FCode, Error.Message, Error.FData);
        Error.Free;
      end;
    end
    else
    begin
      Version := MetaOf(Message)[MetaStart + 'protocolVersion'];
      Key := '';
      if (Method = 'tools/call') or (Method = 'prompts/get') then
        Key := 'name'
      else if Method = 'resources/read' then
        Key := 'uri';
      Text := Mismatch(Request, 'MCP-Protocol-Version', Version.AsString, True,
        Version.Kind = dkString);
      if Text = '' then
        Text := Mismatch(Request, 'Mcp-Method', Method, True, True);
      if Text = '' then
        Text := Mismatch(Request, 'Mcp-Name', TextOf(Message['params'], Key), Key <> '',
          (Key <> '') and (Message['params'][Key].Kind = dkString));
      if Text <> '' then
        AddError(Reply, Message['id'], HeaderMismatch, Text, TData.Null);
    end;
  end;
  if Reply.Lines <> nil then
    Exit(RawJson(Reply.Lines[0], 400));
  Result := Next.Call(Request);
  if (Result.Status = 401) and (Result.Headers['WWW-Authenticate'] = '') then
    Result.WithHeader('WWW-Authenticate', 'Bearer realm="mcp", error="invalid_token"');
end;

{ Command }

procedure StartLocal(const Args: TStringArray);
var
  Place: TPlace;
  Server: TMcpServerClass;
  Input, Output: THandleStream;
  Scope: TScope;
  Rest, Line, Text: string;
  Buffer: array[0..65535] of Char;
  Count, Mark: Integer;

  procedure Take(const Message: string);
  begin
    Scope := TScope.Create;
    try
      Text := '';
      for Line in ReplyTo(Server, Message).Lines do
        Text := Text + Line + #10;
      if Text <> '' then
        Output.WriteBuffer(Text[1], Length(Text));
    finally
      Scope.Free;
    end;
  end;

begin
  { Local may be there with the routes. }
  PrepareRoutes;
  Server := nil;
  for Place in LocalServers do
    if (Length(Args) > 0) and (Place.Name = Args[0]) then
      Server := Place.Server;
  if Server = nil then
    raise EParavel.Create('Say which server of Mcp.Local you mean: mcp:start name');
  { Not ReadLn and WriteLn, which can change letters on Windows }
  Input := THandleStream.Create(StdInputHandle);
  Output := THandleStream.Create(StdOutputHandle);
  try
    Rest := '';
    repeat
      Count := Input.Read(Buffer, SizeOf(Buffer));
      if Count <= 0 then Break;
      Mark := Length(Rest);
      SetLength(Rest, Mark + Count);
      Move(Buffer, Rest[Mark + 1], Count);
      { What was there before has no end of a line. }
      Mark := Pos(#10, Rest, Mark + 1);
      while Mark > 0 do
      begin
        Take(Copy(Rest, 1, Mark - 1));
        Delete(Rest, 1, Mark);
        Mark := Pos(#10, Rest);
      end;
    until False;
    if Trim(Rest) <> '' then
      Take(Rest);
  finally
    Input.Free;
    Output.Free;
  end;
end;

{ Mcp }

class function Mcp.Web(const Path: string; Server: TMcpServerClass): TRoute;
begin
  Route.Match(['GET', 'DELETE'], Path, RefuseWeb).Middleware(['api']);
  Result := Route.Post(Path, HandleWeb).RawBody.Middleware(['api', 'mcp']);
  SetLength(WebServers, Length(WebServers) + 1);
  WebServers[High(WebServers)].Name := Result.Path;
  WebServers[High(WebServers)].Server := Server;
end;

class procedure Mcp.Local(const Name: string; Server: TMcpServerClass);
begin
  SetLength(LocalServers, Length(LocalServers) + 1);
  LocalServers[High(LocalServers)].Name := Name;
  LocalServers[High(LocalServers)].Server := Server;
end;

function NewField(const Kind, Description: string): TMcpField;
begin
  Result.FData := TData.Map;
  Result.FData['type'] := Kind;
  if Description <> '' then
    Result.FData['description'] := Description;
end;

class function Mcp.Fields(const Values: array of TData): TMcpField;
var
  Properties, Needed, Field: TData;
  I: Integer;
begin
  Result := NewField('object', '');
  Properties := TData.Map;
  Needed := TData.List;
  I := 0;
  while I < High(Values) do
  begin
    Field := Values[I + 1].Copy;
    if Field.Has(RequiredMark) then
    begin
      Field.Remove(RequiredMark);
      Needed.Add(Values[I]);
    end;
    Properties[Values[I].AsString] := Field;
    Inc(I, 2);
  end;
  if Properties.Count > 0 then
    Result.FData['properties'] := Properties;
  if Needed.Count > 0 then
    Result.FData['required'] := Needed;
end;

class function Mcp.Str(const Description: string): TMcpField;
begin
  Result := NewField('string', Description);
end;

class function Mcp.Int(const Description: string): TMcpField;
begin
  Result := NewField('integer', Description);
end;

class function Mcp.Float(const Description: string): TMcpField;
begin
  Result := NewField('number', Description);
end;

class function Mcp.Bool(const Description: string): TMcpField;
begin
  Result := NewField('boolean', Description);
end;

class function Mcp.ListOf(const Item: TData; const Description: string): TMcpField;
begin
  Result := NewField('array', Description);
  Result.FData['items'] := Item;
end;

class function Mcp.Text(const Value: string): TMcpAnswer;
begin
  Result := TMcpAnswer.Create.AddText(Value);
end;

class function Mcp.Error(const Value: string): TMcpAnswer;
begin
  Result := Mcp.Text(Value);
  Result.FIsError := True;
end;

class function Mcp.Structured(const Data: TData): TMcpAnswer;
begin
  Result := Mcp.Text(Plain(Data)).WithStructured(Data);
end;

class function Mcp.Image(const Content, ContentType: string): TMcpAnswer;
begin
  Result := TMcpAnswer.Create.AddImage(Content, ContentType);
end;

class function Mcp.Answer(Server: TMcpServerClass; const Message: string): string;
var
  Line: string;
begin
  Result := '';
  for Line in ReplyTo(Server, Message).Lines do
  begin
    if Result <> '' then
      Result := Result + #10;
    Result := Result + Line;
  end;
end;

initialization
  RegisterMiddleware('mcp', CheckHeaders);
  RegisterCommand('mcp:start', 'Answers a program on this computer: mcp:start name', StartLocal);
end.
