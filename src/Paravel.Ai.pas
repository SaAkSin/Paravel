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

  AI_PROVIDER in .env says who is asked, and each has a key of its own:

    openai       GPT, with OPENAI_API_KEY. This is the one without AI_PROVIDER.
    anthropic    Claude, with ANTHROPIC_API_KEY
    gemini       Gemini, with GEMINI_API_KEY
    xai          Grok, with XAI_API_KEY

  AI_MODEL can name another model than the usual one of the provider. An agent can also choose for
  itself, with Provider and Model.

  Vectors for a search by meaning come from OpenAI, whoever answers the questions:

    Vectors := Ai.Embed(['A red bicycle', 'A blue car']);
    Ai.Similarity(Vectors.At(0), Vectors.At(1))    // 1 is the same meaning

  Tests ask nobody: Ai.Fake(TCoach, ['Well done.']). }
unit Paravel.Ai;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Paravel.Support, Paravel.Model, Paravel.Http, Paravel.HttpClient;

const
  DefaultProvider = 'openai';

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
    { end_turn, max_tokens or stopped, whoever has answered. Claude has some more. }
    property StopReason: string read FStopReason;
    { The one that wrote it }
    property Model: string read FModel;
    { input_tokens, output_tokens, cache_read_input_tokens, cache_creation_input_tokens, of all
      steps together. What came from the cache or went into it is not in input_tokens. }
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
    { As FProvider writes them, so that they go back exactly as they came }
    FMessages: TData;
    FProvider: string;
    { Files for the next prompt: maps with type and data }
    FAttached: TData;
    { Of everything that the thoughts in FMessages belong to }
    FPrint: string;
    FOwnerType, FOwnerKey, FId: string;
    FVersion: Integer;
    FSaved: Boolean;
    FPrompt: string;
    FOutput: TOutput;
    function UseTools(const Calls: TData; const Tools: TAiTools; Answer: TAiAnswer): TData;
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
    { Who is asked: openai, anthropic, gemini or xai. Without it, AI_PROVIDER in .env, or
      DefaultProvider }
    function Provider: string; virtual;
    { Without it, AI_MODEL in .env, or the usual one of the provider. AI_MODEL is only for the
      provider in .env, because no other one knows it. }
    function Model: string; virtual;
    { How hard it thinks: low, medium, high, xhigh or max. '' leaves it to the model. Without this,
      AI_EFFORT in .env. Who does not know such a high one takes the highest that it has. }
    function Effort: string; virtual;
    { The most that one step may write, thoughts included. 64000 without it }
    function MaxTokens: Integer; virtual;
    { How often the model may be asked for one prompt, when it uses tools. 20 without it }
    function MaxSteps: Integer; virtual;
    { After so many seconds without any sign of life it gives up. 120 without it }
    function Timeout: Double; virtual;
    { The last look at the request, in the form of the provider. Here you can set what this unit
      does not know. }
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

    { A list with a list of numbers for each text. It comes from OpenAI with OPENAI_API_KEY, or
      from another service that speaks its language, see AI_EMBEDDINGS_URL, AI_EMBEDDINGS_KEY and
      AI_EMBEDDINGS_MODEL. }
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
    { Maps with agent, prompt, instructions, provider and model }
    class function Prompted: TData; static;
    class procedure StopFaking; static;
  end;

implementation

uses
  Classes, Math, Paravel.Crypto, Paravel.Database, Paravel.Logging;

const
  { It is not from a service, but from a receiver that returned False. }
  Stopped = 'stopped';

type
  { What one request has brought, the same for all providers }
  TStep = record
    { end_turn, max_tokens, tool_use, refusal, schema_enforcement_failed, pause_turn or stopped }
    Reason: string;
    { Why it was refused }
    Explanation: string;
    Model: string;
    { All of it, and what came after the last interruption }
    Text, LastText: string;
    Usage: TData;
    { Maps with id, name and input }
    Calls: TData;
    { What goes into the conversation, in the form of the provider }
    Messages: TData;
  end;

  { One request to a provider: how it is written, and how its stream is read. The class functions
    say how a conversation with this provider looks. }
  TService = class
  private
    FBuffer: string;
    FReceiver: TAiReceiver;
    { There was text before this one }
    FGap: Boolean;
    FPage: TOutput;
    FWritten, FEnded, FStopped: Boolean;
    function Take(const Part: string): Boolean;
    function Write(const Text: string): Boolean;
  protected
    function Body(Agent: TAgent; const Messages: TData; const Tools: TAiTools): TData; virtual;
      abstract;
    { Where it goes, after the address and the key are set }
    function Path(Agent: TAgent): string; virtual; abstract;
    procedure Sign(const Request: IHttpRequest; const Key: string; const Body: TData); virtual;
    { One event of the stream }
    procedure Event(const Data: TData); virtual; abstract;
    procedure Finish(var Step: TStep); virtual; abstract;
  public
    class function Provider: string; virtual; abstract;
    class function UsualModel: string; virtual; abstract;
    { Of the service itself. The one that is used can be another, see Address. }
    class function OwnUrl: string; virtual; abstract;
    { The names in .env begin with it: OPENAI_API_KEY and OPENAI_URL }
    class function Prefix: string; virtual; abstract;
    class function Address: string;
    { The service itself, and not a gateway that may know less }
    class function IsOwn: Boolean;
    { A message with only a text }
    class function Say(const Role, Text: string): TData; virtual; abstract;
    class function Question(const Text: string; const Files: TData): TData; virtual; abstract;
    { The messages for what UseTools returns }
    class function Results(const Items: TData): TData; virtual; abstract;
    { The text of a message and who said it. '' for thoughts, calls and results }
    class function Said(const Message: TData; out Role: string): string; virtual; abstract;
    { When this changes, the service does not take the thoughts in a conversation any more. }
    class function Print(Agent: TAgent; const Tools: TAiTools): string; virtual;
    { The conversation for such a case. Without anything better, only what was said }
    class function WithoutThoughts(const Messages: TData): TData; virtual;
    { Sends the request and waits for the end }
    function Ask(Agent: TAgent; const Messages: TData; const Tools: TAiTools): TStep;
  end;
  TServiceClass = class of TService;

  { The Responses API. Its messages, thoughts, calls and results are items of one list. }
  TOpenAi = class(TService)
  private
    FResponse, FItems: TData;
  protected
    { Who gives the instructions }
    class function Boss: string; virtual;
    class function EffortOf(const Effort: string): string; virtual;
    { Whether tools and forms can do without strict }
    class function HasStrict: Boolean; virtual;
    function Body(Agent: TAgent; const Messages: TData; const Tools: TAiTools): TData; override;
    function Path(Agent: TAgent): string; override;
    procedure Event(const Data: TData); override;
    procedure Finish(var Step: TStep); override;
  public
    class function Provider: string; override;
    class function UsualModel: string; override;
    class function OwnUrl: string; override;
    class function Prefix: string; override;
    class function Say(const Role, Text: string): TData; override;
    class function Question(const Text: string; const Files: TData): TData; override;
    class function Results(const Items: TData): TData; override;
    class function Said(const Message: TData; out Role: string): string; override;
  end;

  { Grok speaks the language of OpenAI. }
  TXai = class(TOpenAi)
  protected
    class function Boss: string; override;
    class function EffortOf(const Effort: string): string; override;
    class function HasStrict: Boolean; override;
  public
    class function Provider: string; override;
    class function UsualModel: string; override;
    class function OwnUrl: string; override;
    class function Prefix: string; override;
    class function Print(Agent: TAgent; const Tools: TAiTools): string; override;
  end;

  { The Messages API of Claude }
  TAnthropic = class(TService)
  private
    FMessage, FContent: TData;
    { The JSON of each block, which comes in pieces }
    FInputs: TStringArray;
    procedure Change(Index: Integer; const Delta: TData);
    procedure EndBlock(Index: Integer);
  protected
    function Body(Agent: TAgent; const Messages: TData; const Tools: TAiTools): TData; override;
    function Path(Agent: TAgent): string; override;
    procedure Sign(const Request: IHttpRequest; const Key: string; const Body: TData); override;
    procedure Event(const Data: TData); override;
    procedure Finish(var Step: TStep); override;
  public
    class function Provider: string; override;
    class function UsualModel: string; override;
    class function OwnUrl: string; override;
    class function Prefix: string; override;
    class function Say(const Role, Text: string): TData; override;
    class function Question(const Text: string; const Files: TData): TData; override;
    class function Results(const Items: TData): TData; override;
    class function Said(const Message: TData; out Role: string): string; override;
    class function Print(Agent: TAgent; const Tools: TAiTools): string; override;
    class function WithoutThoughts(const Messages: TData): TData; override;
  end;

  { generateContent }
  TGemini = class(TService)
  private
    FParts, FUsage: TData;
    FReason, FExplanation, FModel: string;
  protected
    function Body(Agent: TAgent; const Messages: TData; const Tools: TAiTools): TData; override;
    function Path(Agent: TAgent): string; override;
    procedure Sign(const Request: IHttpRequest; const Key: string; const Body: TData); override;
    procedure Event(const Data: TData); override;
    procedure Finish(var Step: TStep); override;
  public
    class function Provider: string; override;
    class function UsualModel: string; override;
    class function OwnUrl: string; override;
    class function Prefix: string; override;
    class function Say(const Role, Text: string): TData; override;
    class function Question(const Text: string; const Files: TData): TData; override;
    class function Results(const Items: TData): TData; override;
    class function Said(const Message: TData; out Role: string): string; override;
    class function Print(Agent: TAgent; const Tools: TAiTools): string; override;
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

{ TService }

function ServiceOf(const Provider: string): TServiceClass;
const
  All: array[0..3] of TServiceClass = (TOpenAi, TAnthropic, TGemini, TXai);
var
  I: Integer;
begin
  for I := 0 to High(All) do
    if All[I].Provider = Provider then
      Exit(All[I]);
  raise EParavel.CreateFmt('There is no AI provider "%s", only openai, anthropic, gemini and xai.',
    [Provider]);
end;

{ A conversation that goes on with another provider. It cannot read the thoughts and the calls of
  the first one, so only what was said goes with it. }
function Carry(const Messages: TData; const Old, New: string): TData;
var
  I: Integer;
  Role, Text, LastRole, LastText: string;
begin
  Result := TData.List;
  LastRole := '';
  LastText := '';
  for I := 0 to Messages.Count - 1 do
  begin
    Text := ServiceOf(Old).Said(Messages.At(I), Role);
    if Text = '' then Continue;
    { Without the calls between them, there can be two answers in a row. }
    if Role = LastRole then
      LastText := LastText + #10#10 + Text
    else
    begin
      if LastText <> '' then
        Result.Add(ServiceOf(New).Say(LastRole, LastText));
      LastRole := Role;
      LastText := Text;
    end;
  end;
  if LastText <> '' then
    Result.Add(ServiceOf(New).Say(LastRole, LastText));
end;

{ What a model wants to give to a tool. UseTools gives half of a JSON back to it as a mistake. }
function InputOf(const Json: string): TData;
begin
  try
    Result := ParseJson(Json);
  except
    on E: EParavel do Result := TData.Null;
  end;
  if Result.Kind <> dkMap then
    Result := Pairs(['INVALID_JSON', Json]);
end;

class function TService.Address: string;
begin
  Result := Setting(Prefix + '_URL', OwnUrl);
end;

class function TService.IsOwn: Boolean;
begin
  Result := Address = OwnUrl;
end;

class function TService.Print(Agent: TAgent; const Tools: TAiTools): string;
begin
  Result := '';
end;

class function TService.WithoutThoughts(const Messages: TData): TData;
begin
  Result := Carry(Messages, Provider, Provider);
end;

procedure TService.Sign(const Request: IHttpRequest; const Key: string; const Body: TData);
begin
  Request.WithToken(Key);
end;

function TService.Write(const Text: string): Boolean;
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

function TService.Take(const Part: string): Boolean;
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
    if StartsWith('data:', Line) and (Trim(Copy(Line, 6, MaxInt)) <> '[DONE]') then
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

function TService.Ask(Agent: TAgent; const Messages: TData; const Tools: TAiTools): TStep;
var
  Request: IHttpRequest;
  Reply: IHttpResponse;
  Data, Trouble: TData;
  Key, Kind, Text: string;
begin
  Key := Env(Prefix + '_API_KEY');
  if Key = '' then
    raise EAi.Create('authentication_error', Prefix + '_API_KEY is missing in .env.');
  Data := Body(Agent, Messages, Tools);
  Agent.Prepare(Data);
  Request := Http.BaseUrl(Address);
  Sign(Request, Key, Data);
  try
    Reply := Request.Timeout(Agent.Timeout).Retry(3, 1000).Receive(Take).Post(Path(Agent), Data);
  except
    on E: EHttpConnection do
      raise EAi.Create('connection', E.Message);
  end;
  Result := Default(TStep);
  Result.Usage := TData.Map;
  Result.Calls := TData.List;
  Result.Messages := TData.List;
  Result.Reason := Stopped;
  if FStopped then Exit;
  if not Reply.Successful then
  begin
    { A map with a message, or at Grok sometimes only the message }
    Trouble := Reply.Json('error');
    if Trouble.Kind = dkMap then
    begin
      Text := Trouble['message'].AsString;
      Kind := Trouble['type'].AsString;
      if Kind = '' then
        Kind := Trouble['status'].AsString;
      if Kind = '' then
        Kind := Trouble['code'].AsString;
    end
    else
    begin
      Text := Trouble.AsString;
      Kind := Reply.Json('code').AsString;
    end;
    raise EAi.Create(Kind, Format('The model cannot be asked (%d): %s', [Reply.Status, Text]),
      Reply.Status);
  end;
  if not FEnded then
    raise EAi.Create('stream', 'The answer of the model ended in the middle.');
  Finish(Result);
end;

{ TOpenAi }

class function TOpenAi.Provider: string;
begin
  Result := 'openai';
end;

class function TOpenAi.UsualModel: string;
begin
  Result := 'gpt-6.2-sol';
end;

class function TOpenAi.OwnUrl: string;
begin
  Result := 'https://api.openai.com/v1';
end;

class function TOpenAi.Prefix: string;
begin
  Result := 'OPENAI';
end;

class function TOpenAi.Boss: string;
begin
  Result := 'developer';
end;

class function TOpenAi.EffortOf(const Effort: string): string;
begin
  Result := Effort;
end;

class function TOpenAi.HasStrict: Boolean;
begin
  Result := True;
end;

class function TOpenAi.Say(const Role, Text: string): TData;
begin
  Result := Pairs(['role', Role, 'content', Text]);
end;

class function TOpenAi.Question(const Text: string; const Files: TData): TData;
var
  I: Integer;
  Kind, Url: string;
  Content: TData;
begin
  if Files.Count = 0 then
    Exit(Say('user', Text));
  Content := TData.List;
  for I := 0 to Files.Count - 1 do
  begin
    Kind := Files.At(I)['type'].AsString;
    if StartsWith('text/', Kind) then
    begin
      Content.Add(Pairs(['type', 'input_text', 'text', Files.At(I)['data']]));
      Continue;
    end;
    Url := 'data:' + Kind + ';base64,' + ToBase64(Files.At(I)['data'].AsString);
    if StartsWith('image/', Kind) then
      Content.Add(Pairs(['type', 'input_image', 'image_url', Url, 'detail', 'auto']))
    else
      Content.Add(Pairs(['type', 'input_file', 'filename', 'document.pdf', 'file_data', Url]));
  end;
  Content.Add(Pairs(['type', 'input_text', 'text', Text]));
  Result := Pairs(['role', 'user', 'content', Content]);
end;

class function TOpenAi.Results(const Items: TData): TData;
var
  I: Integer;
begin
  Result := TData.List;
  { There is no mark for a mistake, but the text says it. }
  for I := 0 to Items.Count - 1 do
    Result.Add(Pairs(['type', 'function_call_output', 'call_id', Items.At(I)['id'], 'output',
      Items.At(I)['text']]));
end;

class function TOpenAi.Said(const Message: TData; out Role: string): string;
var
  I: Integer;
  Content, Part: TData;
begin
  Result := '';
  Role := Message['role'].AsString;
  Content := Message['content'];
  if Role = '' then Exit;
  if Content.Kind <> dkList then
    Exit(Content.AsString);
  for I := 0 to Content.Count - 1 do
  begin
    Part := Content.At(I);
    if Part['type'].AsString = 'output_text' then
      Result := Result + Part['text'].AsString
    { Text files come before the question. }
    else if Part['type'].AsString = 'input_text' then
      Result := Part['text'].AsString;
  end;
end;

function TOpenAi.Body(Agent: TAgent; const Messages: TData; const Tools: TAiTools): TData;
var
  Input, List, Item: TData;
  I: Integer;
begin
  Input := TData.List;
  if Agent.Instructions <> '' then
    Input.Add(Say(Boss, Agent.Instructions));
  for I := 0 to Messages.Count - 1 do
    Input.Add(Messages.At(I));
  { Without store, the service would keep everything for a month. }
  Result := Pairs(['model', Agent.Model, 'max_output_tokens', Agent.MaxTokens, 'stream', True,
    'store', False, 'input', Input]);
  if Tools <> nil then
  begin
    List := TData.List;
    for I := 0 to High(Tools) do
    begin
      Item := Pairs(['type', 'function', 'name', Tools[I].Name, 'description',
        Tools[I].Description, 'parameters', Tools[I].Parameters]);
      if HasStrict then
        Item['strict'] := Tools[I].Strict;
      List.Add(Item);
    end;
    Result['tools'] := List;
  end;
  if Agent.Effort <> '' then
    Result['reasoning'] := Pairs(['effort', EffortOf(Agent.Effort)]);
  if not Agent.Output.IsNull then
  begin
    Item := Pairs(['type', 'json_schema', 'name', 'answer', 'schema', Agent.Output]);
    if HasStrict then
      Item['strict'] := True;
    Result['text'] := Pairs(['format', Item]);
  end;
end;

function TOpenAi.Path(Agent: TAgent): string;
begin
  Result := '/responses';
end;

procedure TOpenAi.Event(const Data: TData);
var
  Kind: string;
  Trouble: TData;
begin
  if FItems.Kind <> dkList then
    FItems := TData.List;
  Kind := Data['type'].AsString;
  if Kind = 'response.output_text.delta' then
    Write(Data['delta'].AsString)
  else if Kind = 'response.output_item.added' then
    { GPT may say what it is going to do, and then write its answer as another message. }
    FGap := FGap or FWritten
  else if Kind = 'response.output_item.done' then
    FItems.Add(Data['item'])
  else if (Kind = 'response.completed') or (Kind = 'response.incomplete') then
  begin
    FResponse := Data['response'];
    FEnded := True;
  end
  else if (Kind = 'response.failed') or (Kind = 'error') then
  begin
    Trouble := Data;
    if Kind = 'response.failed' then
      Trouble := Data.Get('response.error')
    else if Data['error'].Kind = dkMap then
      Trouble := Data['error'];
    raise EAi.Create(Trouble['code'].AsString, 'The model broke off: ' +
      Trouble['message'].AsString);
  end;
end;

procedure TOpenAi.Finish(var Step: TStep);
var
  I, J: Integer;
  Item, Usage: TData;
  Why, Role, Text: string;
begin
  Step.Reason := 'end_turn';
  Step.Model := FResponse['model'].AsString;
  for I := 0 to FItems.Count - 1 do
  begin
    Item := FItems.At(I);
    if Item['type'].AsString = 'function_call' then
      Step.Calls.Add(Pairs(['id', Item['call_id'], 'name', Item['name'], 'input',
        InputOf(Item['arguments'].AsString)]))
    else if Item['type'].AsString = 'message' then
    begin
      Text := Said(Item, Role);
      if Text <> '' then
      begin
        if Step.Text <> '' then
          Step.Text := Step.Text + #10#10;
        Step.Text := Step.Text + Text;
        Step.LastText := Text;
      end;
      for J := 0 to Item['content'].Count - 1 do
        if Item['content'].At(J)['type'].AsString = 'refusal' then
        begin
          Step.Reason := 'refusal';
          Step.Explanation := Item['content'].At(J)['refusal'].AsString;
        end;
    end;
  end;
  Usage := FResponse['usage'];
  Step.Usage['output_tokens'] := Usage['output_tokens'].AsInteger;
  Step.Usage['cache_read_input_tokens'] := Usage.Get('input_tokens_details.cached_tokens')
    .AsInteger;
  Step.Usage['cache_creation_input_tokens'] :=
    Usage.Get('input_tokens_details.cache_write_tokens').AsInteger;
  Step.Usage['input_tokens'] := Max(0, Usage['input_tokens'].AsInteger -
    Step.Usage['cache_read_input_tokens'].AsInteger -
    Step.Usage['cache_creation_input_tokens'].AsInteger);
  Why := FResponse.Get('incomplete_details.reason').AsString;
  if Why = 'content_filter' then
    Step.Reason := 'refusal'
  else if (Why <> '') or (FResponse['status'].AsString = 'incomplete') then
  begin
    { A call or a thought may be cut in the middle, so only the text is kept. }
    Step.Reason := 'max_tokens';
    Step.Calls := TData.List;
    if Step.Text <> '' then
      Step.Messages.Add(Say('assistant', Step.Text));
    Exit;
  end
  else if (Step.Calls.Count > 0) and (Step.Reason <> 'refusal') then
    Step.Reason := 'tool_use';
  Step.Messages := FItems;
end;

{ TXai }

class function TXai.Provider: string;
begin
  Result := 'xai';
end;

class function TXai.UsualModel: string;
begin
  Result := 'grok-4.7';
end;

class function TXai.OwnUrl: string;
begin
  Result := 'https://api.x.ai/v1';
end;

class function TXai.Prefix: string;
begin
  Result := 'XAI';
end;

class function TXai.Boss: string;
begin
  Result := 'system';
end;

class function TXai.EffortOf(const Effort: string): string;
begin
  Result := Effort;
  if Effort = 'max' then
    Result := 'xhigh';
end;

{ It is always strict. }
class function TXai.HasStrict: Boolean;
begin
  Result := False;
end;

class function TXai.Print(Agent: TAgent; const Tools: TAiTools): string;
begin
  Result := Agent.Model;
end;

{ TAnthropic }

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

function IsThought(const Block: TData): Boolean;
begin
  Result := (Block['type'].AsString = 'thinking') or
    (Block['type'].AsString = 'redacted_thinking');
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

{ These hand a prompt that they refuse to another model, when the request asks for it. }
function HasFallback(const Model: string): Boolean;
begin
  Result := StartsWith('claude-opus-5', Model) or StartsWith('claude-fable-5', Model) or
    StartsWith('claude-sonnet-5-', Model);
end;

function ClaudeTools(const Tools: TAiTools; Eager: Boolean): TData;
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

class function TAnthropic.Provider: string;
begin
  Result := 'anthropic';
end;

class function TAnthropic.UsualModel: string;
begin
  Result := 'claude-opus-5-6';
end;

class function TAnthropic.OwnUrl: string;
begin
  Result := 'https://api.anthropic.com/v1';
end;

class function TAnthropic.Prefix: string;
begin
  Result := 'ANTHROPIC';
end;

class function TAnthropic.Say(const Role, Text: string): TData;
begin
  Result := Pairs(['role', Role, 'content', Text]);
end;

class function TAnthropic.Question(const Text: string; const Files: TData): TData;
var
  I: Integer;
  Media, Kind: string;
  Content, Source: TData;
begin
  if Files.Count = 0 then
    Exit(Say('user', Text));
  Content := TData.List;
  for I := 0 to Files.Count - 1 do
  begin
    Media := Files.At(I)['type'].AsString;
    if StartsWith('text/', Media) then
      Source := Pairs(['type', 'text', 'media_type', 'text/plain', 'data', Files.At(I)['data']])
    else
      Source := Pairs(['type', 'base64', 'media_type', Media, 'data',
        ToBase64(Files.At(I)['data'].AsString)]);
    Kind := 'document';
    if StartsWith('image/', Media) then
      Kind := 'image';
    Content.Add(Pairs(['type', Kind, 'source', Source]));
  end;
  Content.Add(Pairs(['type', 'text', 'text', Text]));
  Result := Pairs(['role', 'user', 'content', Content]);
end;

class function TAnthropic.Results(const Items: TData): TData;
var
  I: Integer;
  Content, Item: TData;
begin
  Content := TData.List;
  for I := 0 to Items.Count - 1 do
  begin
    Item := Pairs(['type', 'tool_result', 'tool_use_id', Items.At(I)['id'], 'content',
      Items.At(I)['text']]);
    if Items.At(I)['failed'].AsBoolean then
      Item['is_error'] := True;
    Content.Add(Item);
  end;
  Result := TData.List;
  Result.Add(Pairs(['role', 'user', 'content', Content]));
end;

class function TAnthropic.Said(const Message: TData; out Role: string): string;
begin
  Role := Message['role'].AsString;
  Result := TextOf(Message['content']);
end;

{ Thoughts are signed together with everything before them. }
class function TAnthropic.Print(Agent: TAgent; const Tools: TAiTools): string;
begin
  Result := ToHex(Sha256(Agent.Model + #0 + Agent.Instructions + #0 +
    ToJson(ClaudeTools(Tools, False))));
end;

{ The service refuses thoughts that do not fit, but it takes a conversation without any. }
class function TAnthropic.WithoutThoughts(const Messages: TData): TData;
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

function TAnthropic.Body(Agent: TAgent; const Messages: TData; const Tools: TAiTools): TData;
var
  Config: TData;
begin
  Result := Pairs(['model', Agent.Model, 'max_tokens', Agent.MaxTokens, 'stream', True]);
  if Agent.Instructions <> '' then
    Result['system'] := Agent.Instructions;
  if Tools <> nil then
    Result['tools'] := ClaudeTools(Tools, IsOwn);
  Result['messages'] := Messages;
  Config := TData.Map;
  if Agent.Effort <> '' then
    Config['effort'] := Agent.Effort;
  if not Agent.Output.IsNull then
    Config['format'] := Pairs(['type', 'json_schema', 'schema', Agent.Output]);
  if Config.Count > 0 then
    Result['output_config'] := Config;
  if IsOwn then
  begin
    { What was sent before costs a fraction when it comes again within minutes, as it does with
      tools and in a conversation. For a single question it would only cost more. }
    if (Tools <> nil) or (Messages.Count > 1) then
      Result['cache_control'] := Pairs(['type', 'ephemeral']);
    if HasFallback(Agent.Model) and Env('AI_FALLBACK', True) then
      Result['fallbacks'] := 'default';
  end;
end;

function TAnthropic.Path(Agent: TAgent): string;
begin
  Result := '/messages';
end;

procedure TAnthropic.Sign(const Request: IHttpRequest; const Key: string; const Body: TData);
begin
  Request.WithHeaders(['x-api-key', Key, 'anthropic-version', '2026-10-21']);
  if Body.Has('fallbacks') then
    Request.WithHeader('anthropic-beta', 'server-side-fallback-2026-07-01');
end;

procedure TAnthropic.Change(Index: Integer; const Delta: TData);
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

procedure TAnthropic.EndBlock(Index: Integer);
begin
  if FInputs[Index] <> '' then
    FContent.At(Index)['input'] := InputOf(FInputs[Index]);
end;

procedure TAnthropic.Event(const Data: TData);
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

procedure TAnthropic.Finish(var Step: TStep);
var
  I: Integer;
  Block, Content: TData;
begin
  Step.Reason := FMessage['stop_reason'].AsString;
  Step.Explanation := FMessage.Get('stop_details.explanation').AsString;
  Step.Model := FMessage['model'].AsString;
  Step.Usage := FMessage['usage'];
  Content := ForHistory(FContent, Step.Reason = 'tool_use');
  if Content.Count > 0 then
    Step.Messages.Add(Pairs(['role', 'assistant', 'content', Content]));
  Step.Text := TextOf(Content);
  for I := 0 to Content.Count - 1 do
  begin
    Block := Content.At(I);
    if Block['type'].AsString = 'text' then
      Step.LastText := Block['text'].AsString
    else if Block['type'].AsString = 'tool_use' then
      Step.Calls.Add(Pairs(['id', Block['id'], 'name', Block['name'], 'input', Block['input']]));
  end;
end;

{ TGemini }

class function TGemini.Provider: string;
begin
  Result := 'gemini';
end;

class function TGemini.UsualModel: string;
begin
  Result := 'gemini-3.8-flash';
end;

class function TGemini.OwnUrl: string;
begin
  Result := 'https://generativelanguage.googleapis.com/v1beta';
end;

class function TGemini.Prefix: string;
begin
  Result := 'GEMINI';
end;

function OnePart(const Part: TData): TData;
begin
  Result := TData.List;
  Result.Add(Part);
end;

class function TGemini.Say(const Role, Text: string): TData;
var
  Name: string;
begin
  Name := Role;
  if Role = 'assistant' then
    Name := 'model';
  Result := Pairs(['role', Name, 'parts', OnePart(Pairs(['text', Text]))]);
end;

class function TGemini.Question(const Text: string; const Files: TData): TData;
var
  I: Integer;
  Parts: TData;
  Kind: string;
begin
  Parts := TData.List;
  for I := 0 to Files.Count - 1 do
  begin
    Kind := Files.At(I)['type'].AsString;
    if StartsWith('text/', Kind) then
      Parts.Add(Pairs(['text', Files.At(I)['data']]))
    else
      Parts.Add(Pairs(['inlineData', Pairs(['mimeType', Kind, 'data',
        ToBase64(Files.At(I)['data'].AsString)])]));
  end;
  Parts.Add(Pairs(['text', Text]));
  Result := Pairs(['role', 'user', 'parts', Parts]);
end;

class function TGemini.Results(const Items: TData): TData;
var
  I: Integer;
  Parts, Item, Text: TData;
begin
  Parts := TData.List;
  for I := 0 to Items.Count - 1 do
  begin
    if Items.At(I)['failed'].AsBoolean then
      Text := Pairs(['error', Items.At(I)['text']])
    else
      Text := Pairs(['result', Items.At(I)['text']]);
    Item := Pairs(['name', Items.At(I)['name'], 'response', Text]);
    if not Items.At(I)['id'].IsNull then
      Item['id'] := Items.At(I)['id'];
    Parts.Add(Pairs(['functionResponse', Item]));
  end;
  Result := TData.List;
  Result.Add(Pairs(['role', 'user', 'parts', Parts]));
end;

class function TGemini.Said(const Message: TData; out Role: string): string;
var
  I: Integer;
  Part: TData;
begin
  Result := '';
  Role := Message['role'].AsString;
  if Role = 'model' then
    Role := 'assistant';
  for I := 0 to Message['parts'].Count - 1 do
  begin
    Part := Message['parts'].At(I);
    if not Part.Has('text') or Part['thought'].AsBoolean then Continue;
    { Text files come before the question. }
    if Role = 'user' then
      Result := Part['text'].AsString
    else
      Result := Result + Part['text'].AsString;
  end;
end;

{ Calls are signed by the model that made them. }
class function TGemini.Print(Agent: TAgent; const Tools: TAiTools): string;
begin
  Result := Agent.Model;
end;

function TGemini.Body(Agent: TAgent; const Messages: TData; const Tools: TAiTools): TData;
var
  List, Config: TData;
  I: Integer;
  Strict: Boolean;
  Level: string;
begin
  Result := Pairs(['contents', Messages, 'store', False]);
  if Agent.Instructions <> '' then
    Result['systemInstruction'] := Pairs(['parts', OnePart(Pairs(['text', Agent.Instructions]))]);
  if Tools <> nil then
  begin
    List := TData.List;
    Strict := True;
    for I := 0 to High(Tools) do
    begin
      List.Add(Pairs(['name', Tools[I].Name, 'description', Tools[I].Description,
        'parametersJsonSchema', Tools[I].Parameters]));
      Strict := Strict and Tools[I].Strict;
    end;
    Result['tools'] := OnePart(Pairs(['functionDeclarations', List]));
    if Strict then
      Result['toolConfig'] := Pairs(['functionCallingConfig', Pairs(['mode', 'VALIDATED'])]);
  end;
  Config := Pairs(['maxOutputTokens', Agent.MaxTokens]);
  Level := UpperCase(Agent.Effort);
  { It knows nothing above high. }
  if (Level = 'XHIGH') or (Level = 'MAX') then
    Level := 'HIGH';
  if Level <> '' then
    Config['thinkingConfig'] := Pairs(['thinkingLevel', Level]);
  if not Agent.Output.IsNull then
    Config['responseFormat'] := Pairs(['text', Pairs(['mimeType', 'APPLICATION_JSON', 'schema',
      Agent.Output])]);
  Result['generationConfig'] := Config;
end;

function TGemini.Path(Agent: TAgent): string;
begin
  Result := '/models/' + Agent.Model + ':streamGenerateContent?alt=sse';
end;

procedure TGemini.Sign(const Request: IHttpRequest; const Key: string; const Body: TData);
begin
  Request.WithHeader('x-goog-api-key', Key);
end;

{ A part that is nothing but text }
function IsPlain(const Part: TData): Boolean;
begin
  Result := Part.Has('text') and not Part.Has('thoughtSignature') and
    not Part['thought'].AsBoolean;
end;

procedure TGemini.Event(const Data: TData);
var
  Candidate, Parts, Last: TData;
  I: Integer;
begin
  if Data.Has('error') then
    raise EAi.Create(Data.Get('error.status').AsString, 'The model broke off: ' +
      Data.Get('error.message').AsString);
  if FParts.Kind <> dkList then
    FParts := TData.List;
  if Data.Has('usageMetadata') then
    FUsage := Data['usageMetadata'];
  if Data.Has('modelVersion') then
    FModel := Data['modelVersion'].AsString;
  if not Data.Get('promptFeedback.blockReason').IsNull then
  begin
    FReason := Data.Get('promptFeedback.blockReason').AsString;
    FEnded := True;
  end;
  if Data['candidates'].Count = 0 then Exit;
  Candidate := Data['candidates'].At(0);
  Parts := Candidate.Get('content.parts');
  for I := 0 to Parts.Count - 1 do
  begin
    { A signature belongs to its part, so only parts without one may become a longer one. }
    if (FParts.Count > 0) and IsPlain(Parts.At(I)) and IsPlain(FParts.At(FParts.Count - 1)) then
    begin
      Last := FParts.At(FParts.Count - 1);
      Last['text'] := Last['text'].AsString + Parts.At(I)['text'].AsString;
    end
    else
      FParts.Add(Parts.At(I));
    if not Parts.At(I)['thought'].AsBoolean then
      Write(Parts.At(I)['text'].AsString);
  end;
  if not Candidate['finishReason'].IsNull then
  begin
    FReason := Candidate['finishReason'].AsString;
    FExplanation := Candidate['finishMessage'].AsString;
    FEnded := True;
  end;
end;

procedure TGemini.Finish(var Step: TStep);
var
  I: Integer;
  Call, Message: TData;
  Role: string;
begin
  Message := Pairs(['role', 'model', 'parts', FParts]);
  Step.Model := FModel;
  Step.Explanation := FExplanation;
  Step.Text := Said(Message, Role);
  Step.LastText := Step.Text;
  Step.Usage['cache_read_input_tokens'] := FUsage['cachedContentTokenCount'].AsInteger;
  Step.Usage['input_tokens'] := Max(0, FUsage['promptTokenCount'].AsInteger -
    FUsage['cachedContentTokenCount'].AsInteger);
  Step.Usage['output_tokens'] := FUsage['candidatesTokenCount'].AsInteger +
    FUsage['thoughtsTokenCount'].AsInteger;
  if FReason = 'STOP' then
  begin
    Step.Reason := 'end_turn';
    for I := 0 to FParts.Count - 1 do
      if FParts.At(I).Has('functionCall') then
      begin
        Call := FParts.At(I)['functionCall'];
        Step.Calls.Add(Pairs(['id', Call['id'], 'name', Call['name'], 'input', Call['args']]));
        { No arguments can be no field at all. }
        if Call['args'].IsNull then
          Step.Calls.At(Step.Calls.Count - 1)['input'] := TData.Map;
        Step.Reason := 'tool_use';
      end;
    if FParts.Count > 0 then
      Step.Messages.Add(Message);
  end
  else if (FReason = 'MAX_TOKENS') or (FReason = 'CONTINUATION') then
  begin
    { A call may be cut in the middle, so only the text is kept. }
    Step.Reason := 'max_tokens';
    if Step.Text <> '' then
      Step.Messages.Add(Say('assistant', Step.Text));
  end
  else if StartsWith('MALFORMED_', FReason) or (FReason = 'UNEXPECTED_TOOL_CALL') then
    Step.Reason := 'schema_enforcement_failed'
  else if (FReason = 'SAFETY') or (FReason = 'RECITATION') or (FReason = 'LANGUAGE') or
    (FReason = 'BLOCKLIST') or (FReason = 'PROHIBITED_CONTENT') or (FReason = 'SPII') or
    (FReason = 'ESCALATION') or (FReason = 'OTHER') then
    Step.Reason := 'refusal'
  else
    raise EAi.Create(FReason, Trim('The model broke off: ' + FReason + ' ' + FExplanation));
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

function TAgent.Provider: string;
begin
  Result := Setting('AI_PROVIDER', DefaultProvider);
end;

function TAgent.Model: string;
begin
  Result := '';
  if Provider = Setting('AI_PROVIDER', DefaultProvider) then
    Result := Env('AI_MODEL');
  if Result = '' then
    Result := ServiceOf(Provider).UsualModel;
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
begin
  if not StartsWith('text/', ContentType) and not StartsWith('image/', ContentType) and
    (ContentType <> 'application/pdf') then
    raise EParavel.CreateFmt('An agent cannot read %s, only images, PDF and text.', [ContentType]);
  FAttached.Add(Pairs(['type', ContentType, 'data', Content]));
  Result := Self;
end;

function TAgent.WithMessages(const Values: array of string): TAgent;
var
  I: Integer;
begin
  if Odd(Length(Values)) then
    raise EParavel.Create('Messages have a role and a text in turn, but the last text is missing.');
  if FProvider = '' then
    FProvider := Provider;
  for I := 0 to Length(Values) div 2 - 1 do
  begin
    { Instructions that come from a page would be those of the user. }
    if (Values[I * 2] <> 'user') and (Values[I * 2] <> 'assistant') then
      raise EParavel.CreateFmt('The role of a message is user or assistant, not "%s".',
        [Values[I * 2]]);
    FMessages.Add(ServiceOf(FProvider).Say(Values[I * 2], Values[I * 2 + 1]));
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
  FProvider := Row['provider'].AsString;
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
      '`title`, `provider`, `fingerprint`, `messages`, `version`, `created_at`, `updated_at`) ' +
      'values (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)', [FId, FOwnerType, FOwnerKey, ClassName,
      CharCopy(Trim(StringReplace(Text, #10, ' ', [rfReplaceAll])), 1, 100), FProvider, FPrint,
      ToJson(FMessages), FVersion, Now, Now]);
  end
  else
  begin
    if DB.Statement('update `ai_conversations` set `provider` = ?, `fingerprint` = ?, ' +
      '`messages` = ?, `version` = ?, `updated_at` = ? where `id` = ? and `version` = ?',
      [FProvider, FPrint, ToJson(FMessages), FVersion + 1, Now, FId, FVersion]) = 0 then
    begin
      { Another request went on with it meanwhile. Nothing of it is lost, but the thoughts of this
        prompt do not know the other one. }
      Mine := TData.List;
      for I := Before to FMessages.Count - 1 do
        Mine.Add(FMessages.At(I));
      with FindConversation(FId, FOwnerType, FOwnerKey) do
      begin
        if Items['provider'].AsString = FProvider then
          Mine := ServiceOf(FProvider).WithoutThoughts(Mine)
        else
          Mine := Carry(Mine, FProvider, Items['provider'].AsString);
        FProvider := Items['provider'].AsString;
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

{ Returns maps with id, name, text and failed. The calls have id, name and input. }
function TAgent.UseTools(const Calls: TData; const Tools: TAiTools; Answer: TAiAnswer): TData;
var
  I, J: Integer;
  Call: TData;
  Tool: TAiTool;
  Text: string;
  Failed: Boolean;
begin
  Result := TData.List;
  for I := 0 to Calls.Count - 1 do
  begin
    Call := Calls.At(I);
    Tool := nil;
    for J := 0 to High(Tools) do
      if Tools[J].Name = Call['name'].AsString then
        Tool := Tools[J];
    Failed := True;
    if Tool = nil then
      Text := 'There is no such tool.'
    else if Call['input'].Has('INVALID_JSON') then
      Text := ToJson(Call['input'])
    else
    begin
      Text := Mistake(Tool.Parameters, Call['input']);
      if Text = '' then
      try
        Text := Tool.Handle(Call['input']);
        Failed := False;
      except
        on E: EAiTool do
          Text := E.Message;
        on E: Exception do
        begin
          Logger.Error('The tool ' + Tool.Name + ' has failed: ' + E.Message, ['input',
            Call['input']]);
          Text := 'The tool has failed.';
        end;
      end;
    end;
    { A result without any text looks to the model as if something was missing. }
    if Text = '' then
      Text := '(nothing)';
    Result.Add(Pairs(['id', Call['id'], 'name', Call['name'], 'text', Text, 'failed', Failed]));
    Answer.FToolCalls.Add(Pairs(['name', Call['name'], 'input', Call['input'], 'result', Text,
      'failed', Failed]));
  end;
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
function DataOf(const Step: TStep; const Schema: TData): TData;
var
  Text: string;
begin
  for Text in [Step.LastText, Step.Text] do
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
      'instructions', Agent.Instructions, 'provider', Agent.Provider, 'model',
      Agent.Model]));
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

{ An answer as if it came from the service }
function FakeStep(Service: TService; const Answer: TData): TStep;
var
  Word: string;
begin
  Result := Default(TStep);
  Result.Reason := Stopped;
  Result.Model := 'fake';
  Result.Text := Answer.AsString;
  Result.LastText := Result.Text;
  Result.Usage := TData.Map;
  Result.Calls := TData.List;
  Result.Messages := TData.List;
  Result.Messages.Add(Service.Say('assistant', Result.Text));
  { Word by word, so that a test sees that it comes in parts }
  for Word in SplitText(StringReplace(Result.Text, ' ', ' '#0, [rfReplaceAll]), #0) do
    if not Service.Write(Word) then Exit;
  Result.Reason := 'end_turn';
end;

procedure Append(const List, More: TData);
var
  I: Integer;
begin
  for I := 0 to More.Count - 1 do
    List.Add(More.At(I));
end;

function TAgent.Run(const Text: string; Receiver: TAiReceiver): TAiAnswer;
var
  Mine: TAiTools;
  Messages, Faked: TData;
  Kind: TServiceClass;
  Service: TService;
  Step: TStep;
  Before, Tries: Integer;
  Print: string;
  Written: Boolean;
begin
  Result := TAiAnswer.Create;
  Mine := Tools;
  Kind := ServiceOf(Provider);
  { FMessages stays as it is until the end. After an error the conversation goes on from there. }
  Print := Kind.Print(Self, Mine);
  if (FProvider <> '') and (FProvider <> Kind.Provider) then
    Messages := Carry(FMessages, FProvider, Kind.Provider)
  else if (FPrint <> '') and (Print <> FPrint) then
    Messages := Kind.WithoutThoughts(FMessages)
  else
    Messages := FMessages.Copy;
  Before := Messages.Count;
  Messages.Add(Kind.Question(Text, FAttached));
  Written := False;
  Tries := 0;
  repeat
    if Result.FSteps >= MaxSteps then
      raise EAi.Create('steps', Format('%s is not done after %d steps, see MaxSteps.', [ClassName,
        MaxSteps]));
    Inc(Result.FSteps);
    Service := Kind.Create;
    try
      Service.FReceiver := Receiver;
      Service.FGap := Written;
      Service.FPage := FOutput;
      if FakeAnswer(Self, Text, Faked) then
        Step := FakeStep(Service, Faked)
      else
        Step := Service.Ask(Self, Messages, Mine);
      Written := Written or Service.FWritten;
    finally
      Service.Free;
    end;
    Result.FStopReason := Step.Reason;
    if Step.Reason = Stopped then Exit;
    AddUsage(Result.FUsage, Step.Usage);
    { Nothing of such an answer may be used, but the next one can be right. }
    if (Step.Reason = 'schema_enforcement_failed') and (Tries = 0) and not Written then
    begin
      Inc(Tries);
      Continue;
    end;
    if Step.Reason = 'schema_enforcement_failed' then
      raise EAi.Create(Step.Reason, 'The model found no answer that has the form of the schema.');
    if Step.Reason = 'refusal' then
      raise EAiRefused.Create(Step.Reason, Trim('The model refuses to answer. ' +
        Step.Explanation));
    Append(Messages, Step.Messages);
    if Step.Reason = 'tool_use' then
    begin
      if Step.Calls.Count = 0 then
        raise EAi.Create('stream', 'The model wants a tool but does not say which.');
      Append(Messages, Kind.Results(UseTools(Step.Calls, Mine, Result)));
    end;
  { pause_turn: a tool of the service itself needs more time, and it wants to be asked again. }
  until (Step.Reason <> 'tool_use') and (Step.Reason <> 'pause_turn') and
    (Step.Reason <> 'schema_enforcement_failed');
  Result.FModel := Step.Model;
  Result.FText := Step.Text;
  if not Output.IsNull then
  begin
    if Result.IsCut then
      raise EAi.Create(Step.Reason, 'The answer is cut off, see MaxTokens.');
    Result.FData := DataOf(Step, Output);
  end;
  FMessages := Messages;
  FProvider := Kind.Provider;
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
  Text, Key, Url: string;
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
  Url := Setting('AI_EMBEDDINGS_URL', TOpenAi.OwnUrl);
  Request := Http.BaseUrl(Url).Timeout(60).Retry(3, 1000);
  { A server of your own may need none, and it must not get the key for OpenAI. }
  Key := Env('AI_EMBEDDINGS_KEY');
  if (Key = '') and (Url = TOpenAi.OwnUrl) then
    Key := Env('OPENAI_API_KEY');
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
    Str('provider');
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
  Row, All: TData;
  Service: TServiceClass;
  I: Integer;
  Role, Text: string;
begin
  Row := FindConversation(Id, User.Info.MorphType, User.Key.AsString);
  Service := ServiceOf(Row['provider'].AsString);
  All := ParseJson(Row['messages'].AsString);
  Result := TData.List;
  for I := 0 to All.Count - 1 do
  begin
    { Calls of tools and their results have no text. }
    Text := Service.Said(All.At(I), Role);
    if Text <> '' then
      Result.Add(Pairs(['role', Role, 'text', Text]));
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
