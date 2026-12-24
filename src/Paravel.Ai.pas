{ Texts and answers from a language model. An agent is a class that knows what it is for:

    type
      TCoach = class(TAgent)
      protected
        function Instructions: string; override;
        function Tools: TAiTools; override;    // what it may do
        function Output: TData; override;      // when the answer has to be data and not text
      end;

    Answer := TCoach.Create.Prompt('How was this call? ' + Text);
    Answer.Text              // or Answer.Data['score'] with an Output

  A page gets the text while it is written, with new EventSource('/coach?question=...'):

    Result := TCoach.Create.Respond(Request.Input('question').AsString);

  A tool is a class as well, and the model decides when it needs it:

    type
      TOrderStatus = class(TAiTool)
      protected
        function Description: string; override;
        function Parameters: TData; override;
        function Handle(const Input: TData): string; override;
      end;

    function TOrderStatus.Parameters: TData;
    begin
      Result := Ai.Fields(['number', Ai.Str('The number of the order, such as A-17')]);
    end;

  The models are those of Claude, over the Messages API of Anthropic. .env needs
  ANTHROPIC_API_KEY, and AI_MODEL can name another model.

  Vectors for a search by meaning come from another service, because Claude has none:

    Vectors := Ai.Embed(['A red bicycle', 'A blue car']);
    Ai.Similarity(Vectors.At(0), Vectors.At(1))    // 1 is the same meaning

  Tests ask nobody: Ai.Fake(TCoach, ['Well done.']). }
unit Paravel.Ai;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support, Paravel.Model, Paravel.Http, Paravel.HttpClient;

const
  DefaultModel = 'claude-opus-5-6';

type
  { The service says no, cannot be reached, or gives an answer that is of no use }
  EAi = class(EParavel)
  private
    FStatus: Integer;
    FKind: string;
  public
    constructor Create(const Kind, Text: string; Status: Integer = 0); reintroduce;
    { Of the HTTP answer. 0 when it is not about that }
    property Status: Integer read FStatus;
    { As the service calls it, such as rate_limit_error }
    property Kind: string read FKind;
  end;

  { The model does not want to answer this. Asking the same again does not help. }
  EAiRefused = class(EAi);

  { For Handle of a tool: the model reads this text and can try something else. The text of any
    other exception goes into the log, and the model only learns that the tool has failed. }
  EAiTool = class(EParavel);

  { Gets the text while it is written. False ends the answer. }
  TAiReceiver = function(const Text: string): Boolean of object;

  { What the model can do besides writing }
  TAiTool = class(TDataObject)
  protected
    { Without it, the name of the class: order_status for TOrderStatus }
    function Name: string; virtual;
    { What it does and when it helps. The model decides by this text. }
    function Description: string; virtual; abstract;
    { What it needs to know, from Ai.Fields. Without it, nothing }
    function Parameters: TData; virtual;
    { Does it. Input is a map that fits Parameters, but its values come from the model, which may
      have them from anybody. So look here whether the user may do this. }
    function Handle(const Input: TData): string; virtual; abstract;
    { The service holds the model to Parameters. Only for a schema of your own that it does not
      take, this can be False. }
    function Strict: Boolean; virtual;
  end;
  TAiTools = array of TAiTool;

  TAiAnswer = class(TDataObject)
  private
    FText, FStopReason, FModel, FConversationId: string;
    FData, FUsage, FToolCalls: TData;
    FSteps: Integer;
  public
    constructor Create; override;
    { There was no more room, see MaxTokens. The end of the text is missing. }
    function IsCut: Boolean;
    { The receiver did not want more }
    function IsStopped: Boolean;
    function GetMember(const Name: string; out Value: TData): Boolean; override;
    function ToData: TData; override;
    function ToText: string; override;
    property Text: string read FText;
    { For an agent with an Output }
    property Data: TData read FData;
    { end_turn, max_tokens and others, as the service calls them, or stopped }
    property StopReason: string read FStopReason;
    { The one that wrote it }
    property Model: string read FModel;
    { input_tokens, output_tokens, cache_read_input_tokens, cache_creation_input_tokens, of all
      steps together }
    property Usage: TData read FUsage;
    { Maps with name, input, result and failed }
    property ToolCalls: TData read FToolCalls;
    { How often the model was asked }
    property Steps: Integer read FSteps;
    { For ContinueWith. '' without ForUser }
    property ConversationId: string read FConversationId;
  end;

  { One object is one conversation: a second Prompt knows what was said before. }
  TAgent = class(TDataObject)
  private
    FMessages, FAttached: TData;
    { Of everything that the thoughts in FMessages belong to }
    FPrint: string;
    FOwnerType, FOwnerKey, FId: string;
    FVersion: Integer;
    FSaved: Boolean;
    FPrompt: string;
    FOutput: TOutput;
    function NewPrint(const Tools: TAiTools): string;
    function RequestBody(const Messages: TData; const Tools: TAiTools): TData;
    function Ask(const Messages: TData; const Tools: TAiTools; Receiver: TAiReceiver;
      var Written: Boolean): TData;
    function UseTools(const Content: TData; const Tools: TAiTools; Answer: TAiAnswer): TData;
    function Run(const Text: string; Receiver: TAiReceiver): TAiAnswer;
    procedure Save(const Text: string; Before: Integer);
    procedure RespondTo(Output: TOutput);
    function SendText(const Text: string): Boolean;
  protected
    { Who it is and what it has to do }
    function Instructions: string; virtual;
    function Tools: TAiTools; virtual;
    { From Ai.Fields: the answer is data of this form. Without it, text }
    function Output: TData; virtual;
    { AI_MODEL in .env, or DefaultModel }
    function Model: string; virtual;
    { How hard it thinks: low, medium, high, xhigh or max. '' leaves it to the model. Without this,
      AI_EFFORT in .env }
    function Effort: string; virtual;
    { The most that one step may write, thoughts included. 64000 without it }
    function MaxTokens: Integer; virtual;
    { How often the model may be asked for one prompt, when it uses tools. 20 without it }
    function MaxSteps: Integer; virtual;
    { After so many seconds without any sign of life it gives up. 120 without it }
    function Timeout: Double; virtual;
    { The last look at the request. Here you can set what this unit does not know. }
    procedure Prepare(const Body: TData); virtual;
  public
    constructor Create; override;
    function Prompt(const Text: string): TAiAnswer;
    { The same, and the receiver gets the text while it is written }
    function Stream(const Text: string; Receiver: TAiReceiver): TAiAnswer;
    (* The same for an EventStream of your own. The events have {"text": "..."}. *)
    function StreamTo(const Text: string; Output: TOutput): TAiAnswer;
    (* A whole answer to a browser: events with {"text": "..."}, and at the end one with the name
       done, or failed when something went wrong. The page has to close its EventSource then. *)
    function Respond(const Text: string): TResponse;
    { An image or a PDF for the next prompt, or a text file. Content is what is in the file. }
    function Attach(const Content, ContentType: string): TAgent;
    { What was said before: 'user', a text, 'assistant', a text ... }
    function WithMessages(const Values: array of string): TAgent;
    { Keeps the conversation in the table of Ai.CreateTable }
    function ForUser(User: TModel): TAgent;
    { Goes on with one that was kept. One of somebody else, or of another agent, is
      EModelNotFound, and so a page 404. }
    function ContinueWith(const Id: string; User: TModel): TAgent;
  end;
  TAgentClass = class of TAgent;

  Ai = class
  public
    { A question without a class for it }
    class function Ask(const Text: string; const Instructions: string = ''): string; static;

    { The form of data. Values has names and what they are, in turn:
      Ai.Fields(['score', Ai.Int('From 0 to 100'), 'tags', Ai.ListOf(Ai.Str)]) }
    class function Fields(const Values: array of TData): TData; static;
    class function Str(const Description: string = ''): TData; static;
    class function Int(const Description: string = ''): TData; static;
    class function Float(const Description: string = ''): TData; static;
    class function Bool(const Description: string = ''): TData; static;
    class function OneOf(const Values: array of string; const Description: string = ''): TData;
      static;
    class function ListOf(const Item: TData; const Description: string = ''): TData; static;
    { This, or NULL when there is nothing to say. Without it the model invents something. }
    class function Maybe(const Item: TData): TData; static;

    { A list with a list of numbers for each text. The service is one that speaks the language of
      OpenAI, see AI_EMBEDDINGS_URL, AI_EMBEDDINGS_KEY and AI_EMBEDDINGS_MODEL. }
    class function Embed(const Texts: array of string; Dimensions: Integer = 0): TData; overload;
      static;
    class function Embed(const Text: string): TData; overload; static;
    { 1 for the same direction, about 0 when two texts have nothing to do with each other }
    class function Similarity(const A, B: TData): Double; static;

    { The table for ForUser, in a migration }
    class procedure CreateTable; static;
    class procedure DropTable; static;
    { Maps with id, title, agent, created_at and updated_at. The newest is first. }
    class function ConversationsOf(User: TModel; Limit: Integer = 50): TData; static;
    { What a page shows of one: maps with role (user or assistant) and text }
    class function MessagesOf(const Id: string; User: TModel): TData; static;
    class procedure DeleteConversation(const Id: string; User: TModel); static;

    { For tests: every agent gives an answer that somebody made up. }
    class procedure Fake; overload; static;
    { These answers one after the other, and the last one stays. A map is for an agent with an
      Output. After this, an agent without an answer is an error. }
    class procedure Fake(Agent: TAgentClass; const Answers: array of TData); overload; static;
    { It raises EAi. }
    class procedure FakeFailure(Agent: TAgentClass); static;
    { Maps with agent, prompt, instructions and model }
    class function Prompted: TData; static;
    class procedure StopFaking; static;
  end;

implementation

uses
  Classes, Math, Paravel.Crypto, Paravel.Database, Paravel.Logging;

const
  ServiceUrl = 'https://api.anthropic.com';
  ServiceVersion = '2026-10-21';
  FallbackHeader = 'server-side-fallback-2026-07-01';
  { It is not from the service, but from a receiver that returned False. }
  Stopped = 'stopped';

type
  { Puts the parts of a stream together, so that Message is what a request without a stream would
    have got }
  TStreamReader = class
  private
    FBuffer: string;
    FMessage, FContent: TData;
    { The JSON of each block, which comes in pieces }
    FInputs: TStringArray;
    FReceiver: TAiReceiver;
    { There was text before this step }
    FGap: Boolean;
    FPage: TOutput;
    FWritten, FEnded, FStopped: Boolean;
    procedure Event(const Data: TData);
    procedure Change(Index: Integer; const Delta: TData);
    procedure EndBlock(Index: Integer);
    function Write(const Text: string): Boolean;
  public
    function Take(const Part: string): Boolean;
  end;

  TQuestion = class(TAgent)
  private
    FInstructions: string;
  protected
    function Instructions: string; override;
  end;

  TFakeAgent = record
    Agent: TAgentClass;
    { As JSON, because several threads may ask }
    Answers: TStringArray;
    { Makes something up }
    Any, Fails: Boolean;
  end;

var
  Lock: TRTLCriticalSection;
  Faking: Boolean = False;
  Fakes: array of TFakeAgent;
  FakePrompts: TStringArray;

{ EAi }

constructor EAi.Create(const Kind, Text: string; Status: Integer);
begin
  inherited Create(Text);
  FKind := Kind;
  FStatus := Status;
end;

{ A line without a value in .env, such as AI_MODEL=, is as good as none. }
function Setting(const Name, Default: string): string;
begin
  Result := Env(Name);
  if Result = '' then
    Result := Default;
end;

{ The API of the service itself, and not a gateway that may know less }
function IsOwnService: Boolean;
begin
  Result := Setting('AI_URL', ServiceUrl) = ServiceUrl;
end;

{ These hand a prompt that they refuse to another model, when the request asks for it. }
function HasFallback(const Model: string): Boolean;
begin
  Result := StartsWith('claude-opus-5', Model) or StartsWith('claude-fable-5', Model) or
    StartsWith('claude-sonnet-5-', Model);
end;

{ Schemas }

function Described(const Kind, Description: string): TData;
begin
  Result := Pairs(['type', Kind]);
  if Description <> '' then
    Result['description'] := Description;
end;

{ '' when Value fits, or what is wrong. It knows what the functions of Ai make, and lets the rest
  of a schema of your own through. }
function Mistake(const Schema, Value: TData; const Path: string = 'input'): string;
var
  I: Integer;
  Kind, Name: string;
  Found: Boolean;
begin
  Result := '';
  if Schema.Has('anyOf') then
  begin
    for I := 0 to Schema['anyOf'].Count - 1 do
      if Mistake(Schema['anyOf'].At(I), Value, Path) = '' then Exit;
    Exit(Path + ' has the wrong form.');
  end;
  if Schema.Has('enum') then
  begin
    Found := False;
    for I := 0 to Schema['enum'].Count - 1 do
      Found := Found or (ToJson(Schema['enum'].At(I)) = ToJson(Value));
    if not Found then
      Exit(Path + ' is none of ' + ToJson(Schema['enum']) + '.');
  end;
  if Schema['type'].Kind <> dkString then Exit;
  Kind := Schema['type'].AsString;
  if (Kind = 'string') and (Value.Kind <> dkString) or
    (Kind = 'boolean') and (Value.Kind <> dkBoolean) or
    (Kind = 'null') and not Value.IsNull or
    (Kind = 'number') and not Value.IsNumber or
    (Kind = 'integer') and not (Value.IsNumber and (Frac(Value.AsFloat) = 0)) or
    (Kind = 'array') and (Value.Kind <> dkList) or
    (Kind = 'object') and (Value.Kind <> dkMap) then
    Exit(Path + ' has to be of the type ' + Kind + '.');
  if Kind = 'array' then
  begin
    if Schema.Has('items') then
      for I := 0 to Value.Count - 1 do
        if Result = '' then
          Result := Mistake(Schema['items'], Value.At(I), Path + '.' + IntToStr(I));
  end
  else if Kind = 'object' then
  begin
    for I := 0 to Schema['required'].Count - 1 do
      if not Value.Has(Schema['required'].At(I).AsString) then
        Exit(Path + '.' + Schema['required'].At(I).AsString + ' is missing.');
    for I := 0 to Schema['properties'].Count - 1 do
    begin
      Name := Schema['properties'].KeyAt(I);
      if (Result = '') and Value.Has(Name) then
        Result := Mistake(Schema['properties'].At(I), Value[Name], Path + '.' + Name);
    end;
  end;
end;

{ Something that fits, for a test that does not say what the answer is }
function Sample(const Schema: TData): TData;
var
  I: Integer;
  Kind: string;
begin
  if Schema.Has('anyOf') then
    Exit(Sample(Schema['anyOf'].At(0)));
  if Schema.Has('enum') then
    Exit(Schema['enum'].At(0));
  Kind := Schema['type'].AsString;
  if Kind = 'string' then
    Result := 'text'
  else if Kind = 'boolean' then
    Result := False
  else if (Kind = 'integer') or (Kind = 'number') then
    Result := 1
  else if Kind = 'array' then
  begin
    Result := TData.List;
    Result.Add(Sample(Schema['items']));
  end
  else if Kind = 'object' then
  begin
    Result := TData.Map;
    for I := 0 to Schema['properties'].Count - 1 do
      Result[Schema['properties'].KeyAt(I)] := Sample(Schema['properties'].At(I));
  end
  else
    Result := TData.Null;
end;

{ Messages }

function IsThought(const Block: TData): Boolean;
begin
  Result := (Block['type'].AsString = 'thinking') or
    (Block['type'].AsString = 'redacted_thinking');
end;

{ All text of a message }
function TextOf(const Content: TData): string;
var
  I: Integer;
begin
  if Content.Kind <> dkList then
    Exit(Content.AsString);
  Result := '';
  for I := 0 to Content.Count - 1 do
    if Content.At(I)['type'].AsString = 'text' then
      Result := Result + Content.At(I)['text'].AsString;
end;

{ Thoughts are signed together with everything before them. When that changes, the service refuses
  them, but it takes a conversation without any. }
function WithoutThoughts(const Messages: TData): TData;
var
  I, J: Integer;
  Message, Content: TData;
begin
  Result := TData.List;
  for I := 0 to Messages.Count - 1 do
  begin
    Message := Messages.At(I).Copy;
    if Message['content'].Kind = dkList then
    begin
      Content := TData.List;
      for J := 0 to Message['content'].Count - 1 do
        if not IsThought(Message['content'].At(J)) then
          Content.Add(Message['content'].At(J));
      if Content.Count = 0 then Continue;
      Message['content'] := Content;
    end;
    Result.Add(Message);
  end;
end;

{ What of an answer goes into the conversation. When a model gave up in the middle and another one
  went on, the thoughts and the tools of the first one must not come back, though the mark between
  the two has to stay. A tool that was not used must not be there either, because the service
  expects a result for each. }
function ForHistory(const Content: TData; ToolsUsed: Boolean): TData;
var
  I, Mark: Integer;
  Kind: string;
begin
  Mark := -1;
  for I := 0 to Content.Count - 1 do
    if Content.At(I)['type'].AsString = 'fallback' then
      Mark := I;
  Result := TData.List;
  for I := 0 to Content.Count - 1 do
  begin
    Kind := Content.At(I)['type'].AsString;
    if (I < Mark) and (IsThought(Content.At(I)) or (Kind = 'tool_use')) then Continue;
    if (Kind = 'tool_use') and not ToolsUsed then Continue;
    { The service does not take an empty text back. }
    if (Kind = 'text') and (Content.At(I)['text'].AsString = '') then Continue;
    Result.Add(Content.At(I));
  end;
end;

{ TStreamReader }

function TStreamReader.Write(const Text: string): Boolean;
begin
  Result := True;
  if (Text = '') or not Assigned(FReceiver) then Exit;
  if FGap then
    Result := FReceiver(#10#10);
  FGap := False;
  FWritten := True;
  Result := Result and FReceiver(Text);
  FStopped := not Result;
end;

procedure TStreamReader.Change(Index: Integer; const Delta: TData);
var
  Block, Citations: TData;
  Kind: string;
begin
  { Maps are shared, so this changes the one in the list. }
  Block := FContent.At(Index);
  Kind := Delta['type'].AsString;
  if Kind = 'text_delta' then
  begin
    Block['text'] := Block['text'].AsString + Delta['text'].AsString;
    Write(Delta['text'].AsString);
  end
  else if Kind = 'input_json_delta' then
    FInputs[Index] := FInputs[Index] + Delta['partial_json'].AsString
  else if Kind = 'thinking_delta' then
    Block['thinking'] := Block['thinking'].AsString + Delta['thinking'].AsString
  else if Kind = 'signature_delta' then
    Block['signature'] := Block['signature'].AsString + Delta['signature'].AsString
  else if Kind = 'citations_delta' then
  begin
    if Block['citations'].Kind <> dkList then
      Block['citations'] := TData.List;
    Citations := Block['citations'];
    Citations.Add(Delta['citation']);
  end;
end;

procedure TStreamReader.EndBlock(Index: Integer);
var
  Input: TData;
begin
  if FInputs[Index] = '' then Exit;
  try
    Input := ParseJson(FInputs[Index]);
  except
    on E: EParavel do Input := TData.Null;
  end;
  { UseTools gives this back to the model as a mistake. }
  if Input.Kind <> dkMap then
    Input := Pairs(['INVALID_JSON', FInputs[Index]]);
  FContent.At(Index)['input'] := Input;
end;

procedure TStreamReader.Event(const Data: TData);
var
  Kind: string;
  I, Index: Integer;
  Usage: TData;
begin
  Kind := Data['type'].AsString;
  if Kind = 'message_start' then
  begin
    FMessage := Data['message'];
    FContent := TData.List;
    FMessage['content'] := FContent;
    FInputs := nil;
  end
  else if Kind = 'error' then
    raise EAi.Create(Data.Get('error.type').AsString, 'The model broke off: ' +
      Data.Get('error.message').AsString)
  else if FMessage.Kind <> dkMap then
    { A ping can come first. }
    Exit
  else if Kind = 'content_block_start' then
  begin
    FContent.Add(Data['content_block']);
    SetLength(FInputs, FContent.Count);
    Write(Data.Get('content_block.text').AsString);
  end
  else if (Kind = 'content_block_delta') or (Kind = 'content_block_stop') then
  begin
    Index := Data['index'].AsInteger;
    if (Index < 0) or (Index >= FContent.Count) then
      raise EAi.Create('stream', 'The model wrote into a part that it had not begun.');
    if Kind = 'content_block_delta' then
      Change(Index, Data['delta'])
    else
      EndBlock(Index);
  end
  else if Kind = 'message_delta' then
  begin
    for I := 0 to Data['delta'].Count - 1 do
      FMessage[Data['delta'].KeyAt(I)] := Data['delta'].At(I);
    if FMessage['usage'].Kind <> dkMap then
      FMessage['usage'] := TData.Map;
    Usage := FMessage['usage'];
    for I := 0 to Data['usage'].Count - 1 do
      Usage[Data['usage'].KeyAt(I)] := Data['usage'].At(I);
  end
  else if Kind = 'message_stop' then
    FEnded := True;
end;

function TStreamReader.Take(const Part: string): Boolean;
var
  At, From: Integer;
  Line: string;
begin
  FBuffer := FBuffer + Part;
  From := 1;
  At := Pos(#10, FBuffer);
  while (At > 0) and not FStopped do
  begin
    Line := TrimRight(Copy(FBuffer, From, At - From));
    From := At + 1;
    { The name of the event is in its data as well. }
    if StartsWith('data:', Line) then
      Event(ParseJson(Copy(Line, 6, MaxInt)));
    At := Pos(#10, FBuffer, From);
  end;
  Delete(FBuffer, 1, From - 1);
  { The model may think for minutes. This tells the browser that the connection is alive, and it
    tells us whether the browser is. }
  if not FStopped and (FPage <> nil) and not FPage.Wait(0) then
    FStopped := True;
  Result := not FStopped;
end;

{ TAiTool }

function TAiTool.Name: string;
begin
  Result := SnakeCase(Copy(ClassName, 2, MaxInt));
end;

function TAiTool.Parameters: TData;
begin
  Result := Ai.Fields([]);
end;

function TAiTool.Strict: Boolean;
begin
  Result := True;
end;

{ TAiAnswer }

constructor TAiAnswer.Create;
begin
  inherited Create;
  FData := TData.Null;
  FUsage := TData.Map;
  FToolCalls := TData.List;
end;

function TAiAnswer.IsCut: Boolean;
begin
  Result := (FStopReason = 'max_tokens') or (FStopReason = 'model_context_window_exceeded');
end;

function TAiAnswer.IsStopped: Boolean;
begin
  Result := FStopReason = Stopped;
end;

function TAiAnswer.ToData: TData;
begin
  Result := Pairs(['text', FText, 'data', FData, 'conversation_id', FConversationId]);
end;

function TAiAnswer.GetMember(const Name: string; out Value: TData): Boolean;
begin
  Value := ToData;
  Result := Value.Has(Name);
  if Result then
    Value := Value[Name];
end;

function TAiAnswer.ToText: string;
begin
  Result := FText;
end;

{ TAgent }

constructor TAgent.Create;
begin
  inherited Create;
  FMessages := TData.List;
  FAttached := TData.List;
end;

function TAgent.Instructions: string;
begin
  Result := '';
end;

function TAgent.Tools: TAiTools;
begin
  Result := nil;
end;

function TAgent.Output: TData;
begin
  Result := TData.Null;
end;

function TAgent.Model: string;
begin
  Result := Setting('AI_MODEL', DefaultModel);
end;

function TAgent.Effort: string;
begin
  Result := Env('AI_EFFORT');
end;

function TAgent.MaxTokens: Integer;
begin
  Result := 64000;
end;

function TAgent.MaxSteps: Integer;
begin
  Result := 20;
end;

function TAgent.Timeout: Double;
begin
  Result := 120;
end;

procedure TAgent.Prepare(const Body: TData);
begin
end;

function TAgent.Attach(const Content, ContentType: string): TAgent;
var
  Source: TData;
  Kind: string;
begin
  if StartsWith('text/', ContentType) then
    Source := Pairs(['type', 'text', 'media_type', 'text/plain', 'data', Content])
  else
    Source := Pairs(['type', 'base64', 'media_type', ContentType, 'data', ToBase64(Content)]);
  Kind := 'document';
  if StartsWith('image/', ContentType) then
    Kind := 'image'
  else if not StartsWith('text/', ContentType) and (ContentType <> 'application/pdf') then
    raise EParavel.CreateFmt('An agent cannot read %s, only images, PDF and text.', [ContentType]);
  FAttached.Add(Pairs(['type', Kind, 'source', Source]));
  Result := Self;
end;

function TAgent.WithMessages(const Values: array of string): TAgent;
var
  I: Integer;
begin
  if Odd(Length(Values)) then
    raise EParavel.Create('Messages have a role and a text in turn, but the last text is missing.');
  for I := 0 to Length(Values) div 2 - 1 do
  begin
    { Instructions that come from a page would be those of the user. }
    if (Values[I * 2] <> 'user') and (Values[I * 2] <> 'assistant') then
      raise EParavel.CreateFmt('The role of a message is user or assistant, not "%s".',
        [Values[I * 2]]);
    FMessages.Add(Pairs(['role', Values[I * 2], 'content', Values[I * 2 + 1]]));
  end;
  Result := Self;
end;

function TAgent.ForUser(User: TModel): TAgent;
begin
  FSaved := True;
  FOwnerType := User.Info.MorphType;
  FOwnerKey := User.Key.AsString;
  Result := Self;
end;

function FindConversation(const Id, OwnerType, OwnerKey: string; const Agent: string = ''): TData;
var
  Rows: TDataArray;
begin
  Rows := DB.Select('select * from `ai_conversations` where `id` = ? and `owner_type` = ? and ' +
    '`owner_id` = ?', [Id, OwnerType, OwnerKey]);
  if (Rows = nil) or (Agent <> '') and (Rows[0]['agent'].AsString <> Agent) then
    raise EModelNotFound.Create('There is no such conversation.');
  Result := Rows[0];
end;

function TAgent.ContinueWith(const Id: string; User: TModel): TAgent;
var
  Row: TData;
begin
  Result := ForUser(User);
  Row := FindConversation(Id, FOwnerType, FOwnerKey, ClassName);
  FId := Id;
  FVersion := Row['version'].AsInteger;
  FPrint := Row['fingerprint'].AsString;
  FMessages := ParseJson(Row['messages'].AsString);
end;

{ Before is how many messages there were when this prompt began. }
procedure TAgent.Save(const Text: string; Before: Integer);
var
  Guard: ITransaction;
  Mine, All: TData;
  I: Integer;
begin
  Guard := DB.Transaction;
  if FId = '' then
  begin
    FId := RandomToken(16);
    FVersion := 1;
    DB.Statement('insert into `ai_conversations` (`id`, `owner_type`, `owner_id`, `agent`, ' +
      '`title`, `fingerprint`, `messages`, `version`, `created_at`, `updated_at`) values ' +
      '(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)', [FId, FOwnerType, FOwnerKey, ClassName,
      CharCopy(Trim(StringReplace(Text, #10, ' ', [rfReplaceAll])), 1, 100), FPrint,
      ToJson(FMessages), FVersion, Now, Now]);
  end
  else
  begin
    if DB.Statement('update `ai_conversations` set `fingerprint` = ?, `messages` = ?, ' +
      '`version` = ?, `updated_at` = ? where `id` = ? and `version` = ?', [FPrint,
      ToJson(FMessages), FVersion + 1, Now, FId, FVersion]) = 0 then
    begin
      { Another request went on with it meanwhile. Nothing of it is lost, but the thoughts of this
        prompt do not know the other one. }
      Mine := TData.List;
      for I := Before to FMessages.Count - 1 do
        Mine.Add(FMessages.At(I));
      Mine := WithoutThoughts(Mine);
      with FindConversation(FId, FOwnerType, FOwnerKey) do
      begin
        FVersion := Items['version'].AsInteger;
        FPrint := Items['fingerprint'].AsString;
        All := ParseJson(Items['messages'].AsString);
      end;
      for I := 0 to Mine.Count - 1 do
        All.Add(Mine.At(I));
      if DB.Statement('update `ai_conversations` set `messages` = ?, `version` = ?, ' +
        '`updated_at` = ? where `id` = ? and `version` = ?', [ToJson(All), FVersion + 1, Now,
        FId, FVersion]) = 0 then
        raise EAi.Create('conversation', 'Too many requests go on with this conversation at once.');
      FMessages := All;
    end;
    Inc(FVersion);
  end;
  Guard.Commit;
end;

function ToolsData(const Tools: TAiTools; Eager: Boolean): TData;
var
  I: Integer;
  Item: TData;
begin
  Result := TData.List;
  for I := 0 to High(Tools) do
  begin
    Item := Pairs(['name', Tools[I].Name, 'description', Tools[I].Description, 'input_schema',
      Tools[I].Parameters]);
    if Tools[I].Strict then
      Item['strict'] := True;
    { Long values come while they are written, so the connection is not silent. UseTools looks
      whether they fit. A gateway may not know it. }
    if Eager then
      Item['eager_input_streaming'] := True;
    Result.Add(Item);
  end;
end;

function TAgent.NewPrint(const Tools: TAiTools): string;
begin
  Result := ToHex(Sha256(Model + #0 + Instructions + #0 + ToJson(ToolsData(Tools, False))));
end;

function TAgent.RequestBody(const Messages: TData; const Tools: TAiTools): TData;
var
  Config: TData;
begin
  Result := Pairs(['model', Model, 'max_tokens', MaxTokens, 'stream', True]);
  if Instructions <> '' then
    Result['system'] := Instructions;
  if Tools <> nil then
    Result['tools'] := ToolsData(Tools, IsOwnService);
  Result['messages'] := Messages;
  Config := TData.Map;
  if Effort <> '' then
    Config['effort'] := Effort;
  if not Output.IsNull then
    Config['format'] := Pairs(['type', 'json_schema', 'schema', Output]);
  if Config.Count > 0 then
    Result['output_config'] := Config;
  if IsOwnService then
  begin
    { What was sent before costs a fraction when it comes again within minutes, as it does with
      tools and in a conversation. For a single question it would only cost more. }
    if (Tools <> nil) or (Messages.Count > 1) then
      Result['cache_control'] := Pairs(['type', 'ephemeral']);
    if HasFallback(Model) and Env('AI_FALLBACK', True) then
      Result['fallbacks'] := 'default';
  end;
  Prepare(Result);
end;

{ Asks once, and returns the message of the model. NULL when the receiver has ended it }
function TAgent.Ask(const Messages: TData; const Tools: TAiTools; Receiver: TAiReceiver;
  var Written: Boolean): TData;
var
  Reader: TStreamReader;
  Request: IHttpRequest;
  Reply: IHttpResponse;
  Body: TData;
  Key: string;
begin
  Key := Env('ANTHROPIC_API_KEY');
  if Key = '' then
    raise EAi.Create('authentication_error', 'ANTHROPIC_API_KEY is missing in .env.');
  Body := RequestBody(Messages, Tools);
  Reader := TStreamReader.Create;
  try
    Reader.FReceiver := Receiver;
    Reader.FGap := Written;
    Reader.FPage := FOutput;
    Request := Http.BaseUrl(Setting('AI_URL', ServiceUrl))
      .WithHeaders(['x-api-key', Key, 'anthropic-version', ServiceVersion]);
    if Body.Has('fallbacks') then
      Request.WithHeader('anthropic-beta', FallbackHeader);
    try
      Reply := Request.Timeout(Timeout).Retry(3, 1000).Receive(Reader.Take)
        .Post('/v1/messages', Body);
    except
      on E: EHttpConnection do
        raise EAi.Create('connection', E.Message);
    end;
    Written := Written or Reader.FWritten;
    if Reader.FStopped then
      Exit(TData.Null);
    if not Reply.Successful then
      raise EAi.Create(Reply.Json('error.type').AsString, Format(
        'The model cannot be asked (%d): %s', [Reply.Status,
        Reply.Json('error.message').AsString]), Reply.Status);
    if not Reader.FEnded then
      raise EAi.Create('stream', 'The answer of the model ended in the middle.');
    Result := Reader.FMessage;
  finally
    Reader.Free;
  end;
end;

{ Returns the message with the results }
function TAgent.UseTools(const Content: TData; const Tools: TAiTools; Answer: TAiAnswer): TData;
var
  I, J: Integer;
  Block, Results, Item: TData;
  Tool: TAiTool;
  Text: string;
  Failed: Boolean;
begin
  Results := TData.List;
  for I := 0 to Content.Count - 1 do
  begin
    Block := Content.At(I);
    if Block['type'].AsString <> 'tool_use' then Continue;
    Tool := nil;
    for J := 0 to High(Tools) do
      if Tools[J].Name = Block['name'].AsString then
        Tool := Tools[J];
    Failed := True;
    if Tool = nil then
      Text := 'There is no such tool.'
    else if Block['input'].Has('INVALID_JSON') then
      Text := ToJson(Block['input'])
    else
    begin
      Text := Mistake(Tool.Parameters, Block['input']);
      if Text = '' then
      try
        Text := Tool.Handle(Block['input']);
        Failed := False;
      except
        on E: EAiTool do
          Text := E.Message;
        on E: Exception do
        begin
          Logger.Error('The tool ' + Tool.Name + ' has failed: ' + E.Message, ['input',
            Block['input']]);
          Text := 'The tool has failed.';
        end;
      end;
    end;
    { A result without any text looks to the model as if something was missing. }
    if Text = '' then
      Text := '(nothing)';
    Item := Pairs(['type', 'tool_result', 'tool_use_id', Block['id'], 'content', Text]);
    if Failed then
      Item['is_error'] := True;
    Results.Add(Item);
    Answer.FToolCalls.Add(Pairs(['name', Block['name'], 'input', Block['input'], 'result', Text,
      'failed', Failed]));
  end;
  Result := Pairs(['role', 'user', 'content', Results]);
end;

procedure AddUsage(const Sum, Usage: TData);
const
  Names: array[0..3] of string = ('input_tokens', 'output_tokens', 'cache_read_input_tokens',
    'cache_creation_input_tokens');
var
  Name: string;
begin
  for Name in Names do
    Sum[Name] := Sum[Name].AsInteger + Usage[Name].AsInteger;
end;

{ The JSON is in the last text. When two models wrote it, it can be in all of them together. }
function DataOf(const Content, Schema: TData): TData;
var
  I: Integer;
  Text, Last: string;
begin
  Last := '';
  for I := 0 to Content.Count - 1 do
    if (Content.At(I)['type'].AsString = 'text') and (Content.At(I)['text'].AsString <> '') then
      Last := Content.At(I)['text'].AsString;
  for Text in [Last, TextOf(Content)] do
  try
    Result := ParseJson(Text);
    if Mistake(Schema, Result, 'answer') = '' then Exit;
  except
    on E: EParavel do ;
  end;
  raise EAi.Create('schema', 'The answer of the model does not have the form of Output.');
end;

{ Returns False when nothing is faked }
function FakeAnswer(Agent: TAgent; const Text: string; out Answer: TData): Boolean;
var
  I: Integer;
begin
  EnterCriticalSection(Lock);
  try
    if not Faking then Exit(False);
    Result := True;
    SetLength(FakePrompts, Length(FakePrompts) + 1);
    FakePrompts[High(FakePrompts)] := ToJson(Pairs(['agent', Agent.ClassName, 'prompt', Text,
      'instructions', Agent.Instructions, 'model', Agent.Model]));
    { The last one comes first, so a test can say something else than what its Setup says. }
    for I := High(Fakes) downto 0 do
    begin
      if not Agent.InheritsFrom(Fakes[I].Agent) then Continue;
      if Fakes[I].Fails then
        raise EAi.Create('fake', 'The model cannot be asked: it is a fake failure.');
      if Fakes[I].Any and Agent.Output.IsNull then
        Answer := 'A fake answer.'
      else if Fakes[I].Any then
        Answer := Sample(Agent.Output)
      else
      begin
        Answer := ParseJson(Fakes[I].Answers[0]);
        if Length(Fakes[I].Answers) > 1 then
          Delete(Fakes[I].Answers, 0, 1);
      end;
      Exit;
    end;
    raise EParavel.CreateFmt('Ai.Fake has no answer for %s.', [Agent.ClassName]);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

{ A message like that of the service }
function FakeMessage(const Answer: TData; Receiver: TAiReceiver; Written: Boolean): TData;
var
  Reader: TStreamReader;
  Text, Word: string;
begin
  Text := Answer.AsString;
  Reader := TStreamReader.Create;
  try
    Reader.FReceiver := Receiver;
    Reader.FGap := Written;
    { Word by word, so that a test sees that it comes in parts }
    for Word in SplitText(StringReplace(Text, ' ', ' '#0, [rfReplaceAll]), #0) do
      if not Reader.Write(Word) then
        Exit(TData.Null);
  finally
    Reader.Free;
  end;
  Result := Pairs(['model', 'fake', 'stop_reason', 'end_turn', 'usage', TData.Map, 'content',
    ParseJson('[{"type":"text","text":' + JsonText(Text) + '}]')]);
end;

function TAgent.Run(const Text: string; Receiver: TAiReceiver): TAiAnswer;
var
  Mine: TAiTools;
  Messages, Message, Content, Reply, Faked: TData;
  I, Before, Tries: Integer;
  Print, Reason: string;
  Written, UsesTools: Boolean;
begin
  Result := TAiAnswer.Create;
  Mine := Tools;
  { FMessages stays as it is until the end. After an error the conversation goes on from there. }
  Print := NewPrint(Mine);
  if (FPrint <> '') and (Print <> FPrint) then
    Messages := WithoutThoughts(FMessages)
  else
    Messages := FMessages.Copy;
  Before := Messages.Count;
  if FAttached.Count > 0 then
  begin
    Content := FAttached.Copy;
    Content.Add(Pairs(['type', 'text', 'text', Text]));
  end
  else
    Content := Text;
  Messages.Add(Pairs(['role', 'user', 'content', Content]));
  Written := False;
  UsesTools := False;
  Tries := 0;
  repeat
    if Result.FSteps >= MaxSteps then
      raise EAi.Create('steps', Format('%s is not done after %d steps, see MaxSteps.', [ClassName,
        MaxSteps]));
    Inc(Result.FSteps);
    if FakeAnswer(Self, Text, Faked) then
      Reply := FakeMessage(Faked, Receiver, Written)
    else
      Reply := Ask(Messages, Mine, Receiver, Written);
    if Reply.IsNull then
    begin
      Result.FStopReason := Stopped;
      Exit;
    end;
    AddUsage(Result.FUsage, Reply['usage']);
    Reason := Reply['stop_reason'].AsString;
    Content := Reply['content'];
    { Nothing of such an answer may be used, but the next one can be right. }
    if (Reason = 'schema_enforcement_failed') and (Tries = 0) and not Written then
    begin
      Inc(Tries);
      Continue;
    end;
    if Reason = 'schema_enforcement_failed' then
      raise EAi.Create(Reason, 'The model found no answer that has the form of the schema.');
    if Reason = 'refusal' then
      raise EAiRefused.Create(Reason, Trim('The model refuses to answer. ' +
        Reply.Get('stop_details.explanation').AsString));
    UsesTools := Reason = 'tool_use';
    Content := ForHistory(Content, UsesTools);
    if Content.Count > 0 then
      Messages.Add(Pairs(['role', 'assistant', 'content', Content]));
    if UsesTools then
    begin
      Message := UseTools(Content, Mine, Result);
      if Message['content'].Count = 0 then
        raise EAi.Create('stream', 'The model wants a tool but does not say which.');
      Messages.Add(Message);
    end;
  { pause_turn: a tool of the service itself needs more time, and it wants to be asked again. }
  until not UsesTools and (Reason <> 'pause_turn') and (Reason <> 'schema_enforcement_failed');
  Result.FStopReason := Reason;
  Result.FModel := Reply['model'].AsString;
  Result.FText := TextOf(Content);
  if not Output.IsNull then
  begin
    if Result.IsCut then
      raise EAi.Create(Reason, 'The answer is cut off, see MaxTokens.');
    Result.FData := DataOf(Content, Output);
  end;
  FMessages := Messages;
  FPrint := Print;
  FAttached := TData.List;
  if FSaved then
    Save(Text, Before);
  Result.FConversationId := FId;
end;

function TAgent.Prompt(const Text: string): TAiAnswer;
begin
  Result := Run(Text, nil);
end;

function TAgent.Stream(const Text: string; Receiver: TAiReceiver): TAiAnswer;
begin
  Result := Run(Text, Receiver);
end;

function TAgent.SendText(const Text: string): Boolean;
begin
  Result := FOutput.Event(Pairs(['text', Text]), '', '1');
end;

function TAgent.StreamTo(const Text: string; Output: TOutput): TAiAnswer;
begin
  FOutput := Output;
  try
    Result := Run(Text, SendText);
  finally
    FOutput := nil;
  end;
end;

procedure TAgent.RespondTo(Output: TOutput);
var
  Answer: TAiAnswer;
begin
  try
    Answer := StreamTo(FPrompt, Output);
    if not Answer.IsStopped then
      Output.Event(Pairs(['conversation_id', Answer.ConversationId, 'cut', Answer.IsCut]), 'done',
        '1');
  except
    on E: Exception do
    begin
      { The page learns that it went wrong, but not how. }
      if not (E is EAiRefused) then
        Logger.Error(ClassName + ': ' + E.Message);
      Output.Event(Pairs(['refused', E is EAiRefused]), 'failed', '1');
    end;
  end;
end;

function TAgent.Respond(const Text: string): TResponse;
begin
  { A browser whose connection broke asks again by itself, and would pay for the same answer over
    and over. It says which event was the last one, and 204 tells it to give up. }
  if (CurrentRequest <> nil) and (CurrentRequest.Header('Last-Event-ID') <> '') then
    Exit(NoContent);
  FPrompt := Text;
  Result := EventStream(RespondTo);
end;

{ TQuestion }

function TQuestion.Instructions: string;
begin
  Result := FInstructions;
end;

{ Ai }

class function Ai.Ask(const Text, Instructions: string): string;
var
  Question: TQuestion;
begin
  Question := TQuestion.Create;
  Question.FInstructions := Instructions;
  Result := Question.Prompt(Text).Text;
end;

class function Ai.Fields(const Values: array of TData): TData;
var
  Properties, Required: TData;
  I: Integer;
begin
  Properties := Pairs(Values);
  Required := TData.List;
  for I := 0 to Properties.Count - 1 do
    Required.Add(Properties.KeyAt(I));
  Result := Pairs(['type', 'object', 'properties', Properties, 'required', Required,
    'additionalProperties', False]);
end;

class function Ai.Str(const Description: string): TData;
begin
  Result := Described('string', Description);
end;

class function Ai.Int(const Description: string): TData;
begin
  Result := Described('integer', Description);
end;

class function Ai.Float(const Description: string): TData;
begin
  Result := Described('number', Description);
end;

class function Ai.Bool(const Description: string): TData;
begin
  Result := Described('boolean', Description);
end;

class function Ai.OneOf(const Values: array of string; const Description: string): TData;
var
  List: TData;
  Value: string;
begin
  List := TData.List;
  for Value in Values do
    List.Add(Value);
  Result := Described('string', Description);
  Result['enum'] := List;
end;

class function Ai.ListOf(const Item: TData; const Description: string): TData;
begin
  Result := Described('array', Description);
  Result['items'] := Item;
end;

class function Ai.Maybe(const Item: TData): TData;
var
  Kinds: TData;
begin
  Kinds := TData.List;
  Kinds.Add(Item);
  Kinds.Add(Pairs(['type', 'null']));
  Result := Pairs(['anyOf', Kinds]);
end;

class function Ai.Embed(const Texts: array of string; Dimensions: Integer): TData;
var
  Input, Body, Rows, Numbers: TData;
  Request: IHttpRequest;
  Reply: IHttpResponse;
  Text, Key: string;
  I, J, Size: Integer;
begin
  Input := TData.List;
  for Text in Texts do
    Input.Add(Text);
  Result := TData.List;
  if Input.Count = 0 then Exit;
  if Faking then
  begin
    { The same text has the same vector. }
    Size := Dimensions;
    if Size = 0 then
      Size := 8;
    for Text in Texts do
    begin
      Numbers := TData.List;
      for J := 0 to Size - 1 do
        Numbers.Add(StrToInt('$' + Copy(ToHex(Sha256(Text + #0 + IntToStr(J))), 1, 4)) / 32768 - 1);
      Result.Add(Numbers);
    end;
    Exit;
  end;
  Body := Pairs(['model', Setting('AI_EMBEDDINGS_MODEL', 'text-embedding-3-small'), 'input',
    Input]);
  if Dimensions > 0 then
    Body['dimensions'] := Dimensions;
  Request := Http.BaseUrl(Setting('AI_EMBEDDINGS_URL', 'https://api.openai.com/v1')).Timeout(60)
    .Retry(3, 1000);
  { A server of your own may need none. }
  Key := Env('AI_EMBEDDINGS_KEY');
  if Key <> '' then
    Request.WithToken(Key);
  try
    Reply := Request.Post('/embeddings', Body);
  except
    on E: EHttpConnection do
      raise EAi.Create('connection', E.Message);
  end;
  if not Reply.Successful then
    raise EAi.Create(Reply.Json('error.type').AsString, Format('There are no vectors (%d): %s',
      [Reply.Status, Reply.Json('error.message').AsString]), Reply.Status);
  Rows := Reply.Json('data');
  if Rows.Count <> Input.Count then
    raise EAi.Create('embeddings', 'There is not one vector for each text.');
  { Each one says to which text it belongs. }
  for I := 0 to Input.Count - 1 do
    for J := 0 to Rows.Count - 1 do
      if Rows.At(J)['index'].AsInteger = I then
      begin
        Result.Add(Rows.At(J)['embedding']);
        Break;
      end;
  if Result.Count <> Input.Count then
    raise EAi.Create('embeddings', 'There is not one vector for each text.');
end;

class function Ai.Embed(const Text: string): TData;
begin
  Result := Embed([Text], 0).At(0);
end;

class function Ai.Similarity(const A, B: TData): Double;
var
  I: Integer;
  X, Y, Both, OfA, OfB: Double;
begin
  if A.Count <> B.Count then
    raise EParavel.CreateFmt('Vectors of %d and %d numbers cannot be compared.', [A.Count,
      B.Count]);
  Both := 0;
  OfA := 0;
  OfB := 0;
  for I := 0 to A.Count - 1 do
  begin
    X := A.At(I).AsFloat;
    Y := B.At(I).AsFloat;
    Both := Both + X * Y;
    OfA := OfA + X * X;
    OfB := OfB + Y * Y;
  end;
  if (OfA = 0) or (OfB = 0) then Exit(0);
  Result := Both / Sqrt(OfA * OfB);
end;

class procedure Ai.CreateTable;
begin
  with Schema.CreateTable('ai_conversations') do
  begin
    Str('id').Primary;
    Str('owner_type');
    Str('owner_id');
    Str('agent');
    Str('title');
    Str('fingerprint');
    LongText('messages');
    Int('version');
    Timestamp('created_at').Nullable;
    Timestamp('updated_at').Nullable;
    Index(['owner_type', 'owner_id']);
  end;
end;

class procedure Ai.DropTable;
begin
  Schema.DropIfExists('ai_conversations');
end;

class function Ai.ConversationsOf(User: TModel; Limit: Integer): TData;
var
  Row: TData;
begin
  Result := TData.List;
  for Row in DB.Select('select `id`, `title`, `agent`, `created_at`, `updated_at` from ' +
    '`ai_conversations` where `owner_type` = ? and `owner_id` = ? order by `updated_at` desc ' +
    'limit ?', [User.Info.MorphType, User.Key.AsString, Limit]) do
    Result.Add(Row);
end;

class function Ai.MessagesOf(const Id: string; User: TModel): TData;
var
  All, Message: TData;
  I: Integer;
  Text: string;
begin
  All := ParseJson(FindConversation(Id, User.Info.MorphType, User.Key.AsString)['messages']
    .AsString);
  Result := TData.List;
  for I := 0 to All.Count - 1 do
  begin
    Message := All.At(I);
    { The results of tools are messages of the user without a text. }
    Text := TextOf(Message['content']);
    if Text <> '' then
      Result.Add(Pairs(['role', Message['role'], 'text', Text]));
  end;
end;

class procedure Ai.DeleteConversation(const Id: string; User: TModel);
begin
  DB.Statement('delete from `ai_conversations` where `id` = ? and `owner_type` = ? and ' +
    '`owner_id` = ?', [Id, User.Info.MorphType, User.Key.AsString]);
end;

procedure AddFake(Agent: TAgentClass; const Answers: array of TData; Any, Fails: Boolean);
var
  I: Integer;
begin
  EnterCriticalSection(Lock);
  try
    Faking := True;
    SetLength(Fakes, Length(Fakes) + 1);
    Fakes[High(Fakes)].Agent := Agent;
    Fakes[High(Fakes)].Any := Any;
    Fakes[High(Fakes)].Fails := Fails;
    SetLength(Fakes[High(Fakes)].Answers, Length(Answers));
    for I := 0 to High(Answers) do
      Fakes[High(Fakes)].Answers[I] := ToJson(Answers[I]);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

class procedure Ai.Fake;
begin
  AddFake(TAgent, [], True, False);
end;

class procedure Ai.Fake(Agent: TAgentClass; const Answers: array of TData);
begin
  AddFake(Agent, Answers, Length(Answers) = 0, False);
end;

class procedure Ai.FakeFailure(Agent: TAgentClass);
begin
  AddFake(Agent, [], False, True);
end;

class function Ai.Prompted: TData;
var
  Item: string;
begin
  Result := TData.List;
  EnterCriticalSection(Lock);
  try
    for Item in FakePrompts do
      Result.Add(ParseJson(Item));
  finally
    LeaveCriticalSection(Lock);
  end;
end;

class procedure Ai.StopFaking;
begin
  EnterCriticalSection(Lock);
  try
    Faking := False;
    Fakes := nil;
    FakePrompts := nil;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

initialization
  InitCriticalSection(Lock);

{ The section is not freed, because a thread may still use it. }
end.
