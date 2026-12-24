{ Tests of agents. The answers have the form that each service gives them, and no test asks a real
  one. What is the same for all providers is tested with Claude, whose streams have the most
  parts. }
unit AiTests;

{$mode delphi}{$H+}

interface

procedure TestAgents;
procedure TestProviders;
procedure TestConversations;
procedure TestAgentStreams;
procedure TestEmbeddings;

implementation

uses
  SysUtils, Testing, RealtimeTests, Paravel.Support, Paravel.Database, Paravel.Model,
  Paravel.Http, Paravel.Routing, Paravel.Server, Paravel.HttpClient, Paravel.Logging,
  Paravel.Application, Paravel.Ai;

const
  Address = 'https://api.anthropic.com/v1/messages';
  OpenAi = 'https://api.openai.com/v1/responses';
  Grok = 'https://api.x.ai/v1/responses';
  Gemini = 'https://generativelanguage.googleapis.com/v1beta/models/*';

type
  TGuest = class;
  TGuest = class(TModel<TGuest>)
  private
    FId: Int64;
    FName: string;
  protected
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property Name: string read FName write FName;
  end;

  TOrderStatus = class(TAiTool)
  protected
    function Description: string; override;
    function Parameters: TData; override;
    function Handle(const Input: TData): string; override;
  end;

  THelper = class(TAgent)
  public
    Says: string;
  protected
    function Instructions: string; override;
    function Tools: TAiTools; override;
    function MaxSteps: Integer; override;
  end;

  TCoach = class(TAgent)
  protected
    function Output: TData; override;
    function Effort: string; override;
  end;

  TPlain = class(TAgent)
  private
    FGot: string;
    FEnough: Integer;
  public
    function Take(const Text: string): Boolean;
  protected
    procedure Prepare(const Body: TData); override;
  end;

  TGoogler = class(TAgent)
  protected
    function Provider: string; override;
    function Instructions: string; override;
  end;

  TAiTables = class(TMigration)
  public
    procedure Up; override;
    procedure Down; override;
  end;

var
  Logged: string;
  Asked: Integer;

class procedure TGuest.Define(Model: TModelInfo);
begin
  Model.Table('ai_guests');
  Model.Fillable(['name']);
end;

procedure TAiTables.Up;
begin
  Ai.CreateTable;
  with Schema.CreateTable('ai_guests') do
  begin
    Id;
    Str('name');
  end;
end;

procedure TAiTables.Down;
begin
  Schema.DropIfExists('ai_guests');
  Ai.DropTable;
end;

function TOrderStatus.Description: string;
begin
  Result := 'The status of an order';
end;

function TOrderStatus.Parameters: TData;
begin
  Result := Ai.Fields(['number', Ai.Str('Such as A-17'), 'lines', Ai.Maybe(Ai.Int)]);
end;

function TOrderStatus.Handle(const Input: TData): string;
begin
  if Input['number'].AsString = 'secret' then
    raise EParavel.Create('Password 1234 is wrong.');
  if Input['number'].AsString = 'none' then
    raise EAiTool.Create('There is no such order.');
  Result := Input['number'].AsString + ' is on its way';
end;

function THelper.Instructions: string;
begin
  Result := 'You help.' + Says;
end;

function THelper.Tools: TAiTools;
begin
  Result := [TOrderStatus.Create];
end;

function THelper.MaxSteps: Integer;
begin
  Result := 3;
end;

function TCoach.Output: TData;
begin
  Result := Ai.Fields(['score', Ai.Int('From 0 to 100'), 'mood', Ai.OneOf(['good', 'bad']),
    'tags', Ai.ListOf(Ai.Str)]);
end;

function TCoach.Effort: string;
begin
  Result := 'low';
end;

function TPlain.Take(const Text: string): Boolean;
begin
  FGot := FGot + '[' + Text + ']';
  Dec(FEnough);
  Result := FEnough <> 0;
end;

procedure TPlain.Prepare(const Body: TData);
begin
  Body['metadata'] := Pairs(['user_id', 'x']);
end;

function TGoogler.Provider: string;
begin
  Result := 'gemini';
end;

function TGoogler.Instructions: string;
begin
  Result := 'You search.';
end;

procedure KeepLog(const Level, Text: string);
begin
  Logged := Logged + Text + #10;
end;

{ An event of the stream }
function Line(const Json: string): string;
begin
  Result := 'event: x'#10'data: ' + Json + #10#10;
end;

function TextBlock(Index: Integer; const Text: string): string;
var
  Half: Integer;
begin
  Half := Length(Text) div 2;
  Result := Line(Format('{"type":"content_block_start","index":%d,"content_block":' +
    '{"type":"text","text":""}}', [Index])) +
    Line(Format('{"type":"content_block_delta","index":%d,"delta":{"type":"text_delta",' +
    '"text":%s}}', [Index, JsonText(Copy(Text, 1, Half))])) +
    Line(Format('{"type":"content_block_delta","index":%d,"delta":{"type":"text_delta",' +
    '"text":%s}}', [Index, JsonText(Copy(Text, Half + 1, MaxInt))])) +
    Line(Format('{"type":"content_block_stop","index":%d}', [Index]));
end;

function ThoughtBlock(Index: Integer; const Signature: string): string;
begin
  Result := Line(Format('{"type":"content_block_start","index":%d,"content_block":' +
    '{"type":"thinking","thinking":"","signature":""}}', [Index])) +
    Line(Format('{"type":"content_block_delta","index":%d,"delta":{"type":"signature_delta",' +
    '"signature":"%s"}}', [Index, Signature])) +
    Line(Format('{"type":"content_block_stop","index":%d}', [Index]));
end;

function ToolBlock(Index: Integer; const Id, Input: string; const Name: string = 'order_status'):
  string;
begin
  Result := Line(Format('{"type":"content_block_start","index":%d,"content_block":' +
    '{"type":"tool_use","id":"%s","name":"%s","input":{}}}', [Index, Id, Name])) +
    Line(Format('{"type":"content_block_delta","index":%d,"delta":{"type":"input_json_delta",' +
    '"partial_json":%s}}', [Index, JsonText(Copy(Input, 1, 5))])) +
    Line(Format('{"type":"content_block_delta","index":%d,"delta":{"type":"input_json_delta",' +
    '"partial_json":%s}}', [Index, JsonText(Copy(Input, 6, MaxInt))])) +
    Line(Format('{"type":"content_block_stop","index":%d}', [Index]));
end;

{ A whole stream }
function Reply(const Blocks: string; const Reason: string = 'end_turn'; const More: string = ''):
  string;
begin
  Result := Line('{"type":"message_start","message":{"id":"msg_1","type":"message",' +
    '"role":"assistant","model":"claude-opus-5-6","content":[],"stop_reason":null,' +
    '"usage":{"input_tokens":10,"output_tokens":1}}}') + Line('{"type":"ping"}') + Blocks +
    Line('{"type":"message_delta","delta":{"stop_reason":"' + Reason + '"' + More +
    '},"usage":{"output_tokens":5}}') + Line('{"type":"message_stop"}');
end;

{ Streams of GPT and Grok }

function GptItem(const Json: string): string;
begin
  Result := Line('{"type":"response.output_item.added","item":{}}') +
    Line('{"type":"response.output_item.done","item":' + Json + '}');
end;

function GptText(const Text: string; const Phase: string = 'final_answer'): string;
begin
  Result := Line('{"type":"response.output_item.added","item":{}}') +
    Line('{"type":"response.output_text.delta","delta":' + JsonText(Text) + '}') +
    Line('{"type":"response.output_item.done","item":{"id":"m1","type":"message","role":' +
    '"assistant","phase":"' + Phase + '","content":[{"type":"output_text","text":' +
    JsonText(Text) + '}]}}');
end;

function GptCall(const Id, Input: string): string;
begin
  Result := GptItem('{"type":"function_call","call_id":"' + Id + '","name":"order_status",' +
    '"arguments":' + JsonText(Input) + '}');
end;

{ Why is empty for a whole answer. }
function GptReply(const Items: string; const Why: string = ''): string;
var
  Kind, More: string;
begin
  Kind := 'completed';
  More := '';
  if Why <> '' then
  begin
    Kind := 'incomplete';
    More := ',"incomplete_details":{"reason":"' + Why + '"}';
  end;
  Result := Line('{"type":"response.created","response":{}}') + Items +
    Line('{"type":"response.' + Kind + '","response":{"model":"gpt-6.2-sol-1","status":"' + Kind +
    '"' + More + ',"usage":{"input_tokens":10,"input_tokens_details":{"cached_tokens":4},' +
    '"output_tokens":5}}}');
end;

{ A piece of a stream of Gemini }
function Piece(const Parts: string; const Reason: string = ''): string;
begin
  Result := '{"candidates":[{"content":{"role":"model","parts":[' + Parts + ']}';
  if Reason <> '' then
    Result := Result + ',"finishReason":"' + Reason + '"';
  Result := Line(Result + '}],"usageMetadata":{"promptTokenCount":10,' +
    '"cachedContentTokenCount":4,"candidatesTokenCount":3,"thoughtsTokenCount":2},' +
    '"modelVersion":"gemini-3.8-flash-1"}');
end;

{ The request with this number, as it was sent }
function Body(Index: Integer): TData;
begin
  Result := ParseJson(Http.Recorded.At(Index)['body'].AsString);
end;

{ The kind of the error that a prompt ends with }
function Trouble(Agent: TAgent): string;
begin
  Result := '';
  try
    Agent.Prompt('x');
  except
    on E: EAiRefused do Result := 'refused ' + E.Message;
    on E: EAi do Result := E.Kind + ' ' + IntToStr(E.Status);
  end;
end;

procedure Answers(const Texts: array of string; const Url: string = Address);
var
  Text: string;
begin
  Http.StopFaking;
  for Text in Texts do
    Http.Fake(Url, Text);
end;

procedure TestAgents;
var
  Scope: TScope;
  Answer: TAiAnswer;
  Data: TData;
  Plain: TPlain;
  Helper: THelper;
begin
  Scope := TScope.Create;
  SetEnv('AI_PROVIDER', 'anthropic');
  SetEnv('ANTHROPIC_API_KEY', 'key-1');
  OnLog := KeepLog;
  try
    { One question }
    Answers([Reply(ThoughtBlock(0, 's1') + TextBlock(1, '안녕하세요 <b>'))]);
    CheckEquals('안녕하세요 <b>', Ai.Ask('Hello', 'Be kind.'), 'a text');
    Data := Http.Recorded.At(0);
    CheckEquals('key-1', Data.Get('headers.x-api-key').AsString, 'the key');
    CheckEquals('2026-10-21', Data.Get('headers.anthropic-version').AsString, 'the version');
    CheckEquals('server-side-fallback-2026-07-01', Data.Get('headers.anthropic-beta').AsString,
      'the beta header');
    CheckEquals('{"model":"claude-opus-5-6","max_tokens":64000,"stream":true,' +
      '"system":"Be kind.","messages":[{"role":"user","content":"Hello"}],"fallbacks":"default"}',
      Data['body'].AsString, 'the request');

    { Other settings }
    SetEnv('AI_MODEL', 'claude-haiku-5-5');
    SetEnv('AI_EFFORT', 'high');
    Answers([Reply(TextBlock(0, 'x'))]);
    Ai.Ask('Hello');
    Check(not Body(0).Has('fallbacks'), 'this model has no fallback');
    CheckEquals('high', Body(0).Get('output_config.effort').AsString, 'the effort');
    SetEnv('AI_MODEL', '');
    SetEnv('AI_EFFORT', '');

    { Tools: a good one, a wrong input, an error for the model, and an error for the log }
    Logged := '';
    Answers([
      Reply(ThoughtBlock(0, 's1') + ToolBlock(1, 't1', '{"number":"A-17","lines":2}') +
        ToolBlock(2, 't2', '{"number":17,"lines":null}') +
        ToolBlock(3, 't3', '{"number":"none","lines":null}'), 'tool_use'),
      Reply(ToolBlock(0, 't4', '{"number":"secret","lines":null}') +
        ToolBlock(1, 't5', '{"number":"A') + ToolBlock(2, 't6', '{}', 'other'), 'tool_use'),
      Reply(TextBlock(0, 'It comes.'))]);
    Helper := THelper.Create;
    Answer := Helper.Prompt('Where is A-17?');
    CheckEquals('It comes.', Answer.Text, 'after the tools');
    CheckEquals(3, Answer.Steps, 'steps');
    CheckEquals(30, Answer.Usage['input_tokens'].AsInteger, 'tokens of all steps');
    CheckEquals(15, Answer.Usage['output_tokens'].AsInteger, 'written tokens');
    CheckEquals(6, Answer.ToolCalls.Count, 'calls');
    Data := Body(0)['tools'].At(0);
    CheckEquals('order_status', Data['name'].AsString, 'the name of a tool');
    CheckEquals('{"type":"object","properties":{"number":{"type":"string","description":' +
      '"Such as A-17"},"lines":{"anyOf":[{"type":"integer"},{"type":"null"}]}},"required":' +
      '["number","lines"],"additionalProperties":false}', ToJson(Data['input_schema']), 'a schema');
    Check(Data['strict'].AsBoolean and Data['eager_input_streaming'].AsBoolean, 'its flags');
    Check(Body(0).Has('cache_control'), 'a cache for the steps');
    Data := Body(1)['messages'];
    CheckEquals(3, Data.Count, 'question, call, results');
    CheckEquals('{"type":"thinking","thinking":"","signature":"s1"}',
      ToJson(Data.Get('1.content.0')), 'a thought goes back as it came');
    CheckEquals('{"number":"A-17","lines":2}', ToJson(Data.Get('1.content.1.input')), 'its input');
    CheckEquals('[{"type":"tool_result","tool_use_id":"t1","content":"A-17 is on its way"},' +
      '{"type":"tool_result","tool_use_id":"t2","content":"input.number has to be of the type ' +
      'string.","is_error":true},{"type":"tool_result","tool_use_id":"t3","content":"There is no ' +
      'such order.","is_error":true}]', ToJson(Data.Get('2.content')), 'the results');
    Data := Body(2).Get('messages.4.content');
    CheckEquals('The tool has failed.', Data.At(0)['content'].AsString, 'no secrets');
    CheckHas('Password 1234', Logged, 'the log knows it');
    CheckEquals('{"INVALID_JSON":"{\"number\":\"A"}', Data.At(1)['content'].AsString, 'half JSON');
    CheckEquals('There is no such tool.', Data.At(2)['content'].AsString, 'an unknown tool');

    { The same object goes on }
    Answers([Reply(TextBlock(0, 'Tomorrow.'))]);
    Helper.Prompt('When?');
    Data := Body(0)['messages'];
    CheckEquals(7, Data.Count, 'what was said before');
    CheckEquals('s1', Data.Get('1.content.0.signature').AsString, 'with its thoughts');
    { Thoughts belong to the instructions. }
    Helper.Says := ' Now.';
    Helper.Prompt('And then?');
    Data := Body(1)['messages'];
    CheckEquals('tool_use', Data.Get('1.content.0.type').AsString, 'without its thoughts');

    { Never without an end, and no tool of an answer that was cut }
    Answers([Reply(ToolBlock(0, 't1', '{"number":"A","lines":1}'), 'tool_use')]);
    CheckEquals('steps 0', Trouble(THelper.Create), 'too many steps');
    CheckEquals(3, Http.Recorded.Count, 'three of them');
    Answers([Reply(TextBlock(0, 'I look') + ToolBlock(1, 't1', '{"number":"A","lines":1}'),
      'max_tokens')]);
    Helper := THelper.Create;
    Answer := Helper.Prompt('x');
    Check(Answer.IsCut and (Answer.ToolCalls.Count = 0), 'cut off');
    Helper.Prompt('Go on');
    CheckEquals('[{"type":"text","text":"I look"}]', ToJson(Body(1).Get('messages.1.content')),
      'no tool without a result');

    { Another model went on in the middle. }
    Answers([Reply(ThoughtBlock(0, 'old') + TextBlock(1, 'One ') + ToolBlock(2, 't0', '{}') +
      Line('{"type":"content_block_start","index":3,"content_block":{"type":"fallback",' +
      '"from":{"model":"a"},"to":{"model":"b"}}}') + Line('{"type":"content_block_stop",' +
      '"index":3}') + ThoughtBlock(4, 'new') + TextBlock(5, 'two'))]);
    Helper := THelper.Create;
    CheckEquals('One two', Helper.Prompt('x').Text, 'both texts');
    Helper.Prompt('y');
    Data := Body(1).Get('messages.1.content');
    CheckEquals(4, Data.Count, 'without the thought and the tool of the first');
    CheckEquals('One ', Data.At(0)['text'].AsString, 'its text');
    CheckEquals('fallback', Data.At(1)['type'].AsString, 'the mark');
    CheckEquals('new', Data.At(2)['signature'].AsString, 'the thought of the second');

    { Data }
    Answers([Reply(TextBlock(0, '{"score":87,"mood":"good","tags":["a"]}'))]);
    Answer := TCoach.Create.Prompt('x');
    CheckEquals(87, Answer.Data['score'].AsInteger, 'data');
    CheckEquals('json_schema', Body(0).Get('output_config.format.type').AsString, 'its form');
    CheckEquals('low', Body(0).Get('output_config.effort').AsString, 'with the effort');
    Answers([Reply(TextBlock(0, '{"score":"much","mood":"good","tags":[]}'))]);
    CheckEquals('schema 0', Trouble(TCoach.Create), 'a wrong form');
    Answers([Reply(TextBlock(0, '{"score":8'), 'max_tokens')]);
    CheckEquals('max_tokens 0', Trouble(TCoach.Create), 'half of the data');
    Answers([Reply('', 'schema_enforcement_failed'),
      Reply(TextBlock(0, '{"score":1,"mood":"bad","tags":[]}'))]);
    CheckEquals('bad', TCoach.Create.Prompt('x').Data['mood'].AsString, 'the second try');
    Answers([Reply('', 'schema_enforcement_failed')]);
    CheckEquals('schema_enforcement_failed 0', Trouble(TCoach.Create), 'not for ever');
    CheckEquals(2, Http.Recorded.Count, 'two tries');

    { What goes wrong }
    Answers([Reply('', 'refusal', ',"stop_details":{"type":"refusal","category":"cyber",' +
      '"explanation":"Not this."}')]);
    CheckEquals('refused The model refuses to answer. Not this.', Trouble(TPlain.Create), 'no');
    Http.StopFaking;
    Http.Fake(Address, Pairs(['type', 'error', 'error', Pairs(['type', 'invalid_request_error',
      'message', 'Bad.'])]), 400);
    CheckEquals('invalid_request_error 400', Trouble(TPlain.Create), 'an error of ours');
    CheckEquals(1, Http.Recorded.Count, 'which no retry helps');
    Http.StopFaking;
    Http.Fake(Address, Pairs(['error', Pairs(['type', 'overloaded_error'])]), 529);
    Http.Fake(Address, Reply(TextBlock(0, 'Now.')));
    CheckEquals('Now.', TPlain.Create.Prompt('x').Text, 'after a while');
    Answers([Copy(Reply(TextBlock(0, 'Half')), 1, 500)]);
    CheckEquals('stream 0', Trouble(TPlain.Create), 'broken off');
    Answers([Line('{"type":"error","error":{"type":"overloaded_error","message":"Busy"}}')]);
    CheckEquals('overloaded_error 0', Trouble(TPlain.Create), 'an error in the stream');
    Http.StopFaking;
    Http.FakeFailure('*');
    CheckEquals('connection 0', Trouble(TPlain.Create), 'no connection');
    SetEnv('ANTHROPIC_API_KEY', '');
    CheckEquals('authentication_error 0', Trouble(TPlain.Create), 'no key');
    SetEnv('ANTHROPIC_API_KEY', 'key-1');

    { Files, earlier messages, and fields that nobody foresaw }
    Answers([Reply(TextBlock(0, 'A cat.'))]);
    Plain := TPlain.Create;
    Plain.WithMessages(['user', 'Hi', 'assistant', 'Hello']).Attach('PNG', 'image/png')
      .Attach('a,b', 'text/csv').Prompt('What is it?');
    CheckEquals('{"role":"user","content":[{"type":"image","source":{"type":"base64",' +
      '"media_type":"image/png","data":"UE5H"}},{"type":"document","source":{"type":"text",' +
      '"media_type":"text/plain","data":"a,b"}},{"type":"text","text":"What is it?"}]}',
      ToJson(Body(0).Get('messages.2')), 'files');
    CheckEquals('x', Body(0).Get('metadata.user_id').AsString, 'a field of our own');
    Plain.Prompt('Sure?');
    CheckEquals('Sure?', Body(1).Get('messages.4.content').AsString,
      'the files are not sent twice');

    { A server of somebody else }
    SetEnv('ANTHROPIC_URL', 'http://gateway.test/v1/');
    Http.StopFaking;
    Http.Fake('http://gateway.test/v1/messages', Reply(TextBlock(0, 'x')));
    THelper.Create.Prompt('x');
    Check(not Body(0).Has('fallbacks') and not Body(0).Has('cache_control') and
      not Body(0)['tools'].At(0).Has('eager_input_streaming'), 'nothing that it may not know');
    SetEnv('ANTHROPIC_URL', '');
    Http.StopFaking;

    { Fakes }
    Ai.Fake(TPlain, ['First.', 'Second.']);
    CheckEquals('First.', TPlain.Create.Prompt('one').Text, 'the first fake');
    TPlain.Create.Prompt('two');
    CheckEquals('Second.', TPlain.Create.Prompt('three').Text, 'the last one stays');
    CheckEquals(3, Ai.Prompted.Count, 'written down');
    CheckEquals('TPlain', Ai.Prompted.At(0)['agent'].AsString, 'who was asked');
    Ai.Fake(TCoach, [Pairs(['score', 5, 'mood', 'bad', 'tags', TData.List])]);
    CheckEquals(5, TCoach.Create.Prompt('x').Data['score'].AsInteger, 'a fake with data');
    Ai.Fake(TCoach, []);
    CheckEquals('{"score":1,"mood":"good","tags":["text"]}', ToJson(TCoach.Create.Prompt('x').Data),
      'something that fits');
    Ai.FakeFailure(TPlain);
    CheckEquals('fake 0', Trouble(TPlain.Create), 'a fake failure');
    Ai.StopFaking;
    Ai.Fake;
    CheckEquals('A fake answer.', Ai.Ask('x'), 'any agent');
  finally
    Ai.StopFaking;
    Http.StopFaking;
    OnLog := nil;
    SetEnv('AI_PROVIDER', '');
    SetEnv('ANTHROPIC_API_KEY', '');
    SetEnv('OPENAI_API_KEY', '');
    Scope.Free;
  end;
end;

procedure TestProviders;
var
  Scope: TScope;
  Answer: TAiAnswer;
  Data: TData;
  Plain: TPlain;
  Helper: THelper;
  Found: Boolean;
begin
  Scope := TScope.Create;
  SetEnv('OPENAI_API_KEY', 'key-o');
  SetEnv('XAI_API_KEY', 'key-x');
  SetEnv('GEMINI_API_KEY', 'key-g');
  try
    { GPT is the one that nobody has to name. }
    Answers([GptReply(GptText('안녕 <b>'))], OpenAi);
    CheckEquals('안녕 <b>', Ai.Ask('Hello', 'Be kind.'), 'a text');
    CheckEquals('Bearer key-o', Http.Recorded.At(0).Get('headers.Authorization').AsString,
      'the key');
    CheckEquals('{"model":"gpt-6.2-sol","max_output_tokens":64000,"stream":true,"store":false,' +
      '"input":[{"role":"developer","content":"Be kind."},{"role":"user","content":"Hello"}]}',
      Http.Recorded.At(0)['body'].AsString, 'the request');

    { Its tools. Everything goes back as it came. }
    Answers([GptReply(GptItem('{"type":"reasoning","encrypted_content":"e1","summary":[]}') +
      GptText('I look.', 'commentary') + GptCall('c1', '{"number":"A-17","lines":2}') +
      GptCall('c2', '{"number":"A')), GptReply(GptText('It comes.'))], OpenAi);
    Helper := THelper.Create;
    Plain := TPlain.Create;
    Answer := Helper.Stream('Where is A-17?', Plain.Take);
    CheckEquals('It comes.', Answer.Text, 'after the tools');
    CheckEquals('[I look.]['#10#10'][It comes.]', Plain.FGot, 'the text of both steps');
    CheckEquals('gpt-6.2-sol-1 end_turn', Answer.Model + ' ' + Answer.StopReason, 'its model');
    CheckEquals('12 8 10', Answer.Usage['input_tokens'].AsString + ' ' +
      Answer.Usage['cache_read_input_tokens'].AsString + ' ' +
      Answer.Usage['output_tokens'].AsString, 'tokens');
    Data := Body(0)['tools'].At(0);
    CheckEquals('function order_status', Data['type'].AsString + ' ' + Data['name'].AsString,
      'a tool');
    Check(Data['strict'].AsBoolean and Data['parameters'].Has('required'), 'its schema');
    Data := Body(1)['input'];
    CheckEquals(8, Data.Count, 'instructions, question, four items, two results');
    CheckEquals('e1', Data.At(2)['encrypted_content'].AsString, 'the thought');
    CheckEquals('commentary', Data.At(3)['phase'].AsString, 'the phase');
    CheckEquals('{"type":"function_call_output","call_id":"c1","output":"A-17 is on its way"}',
      ToJson(Data.At(6)), 'a result');
    CheckHas('INVALID_JSON', Data.At(7)['output'].AsString, 'half JSON');

    { Data, and what goes wrong }
    Answers([GptReply(GptText('Let me see.', 'commentary') +
      GptText('{"score":87,"mood":"good","tags":[]}'))], OpenAi);
    CheckEquals(87, TCoach.Create.Prompt('x').Data['score'].AsInteger, 'the last text is the data');
    CheckEquals('json_schema answer true low', Body(0).Get('text.format.type').AsString + ' ' +
      Body(0).Get('text.format.name').AsString + ' ' +
      ToJson(Body(0).Get('text.format.strict')) + ' ' +
      Body(0).Get('reasoning.effort').AsString, 'its form');
    Answers([GptReply(GptText('Half') + GptCall('c1', '{"nu'), 'max_output_tokens')], OpenAi);
    Helper := THelper.Create;
    Answer := Helper.Prompt('x');
    Check(Answer.IsCut and (Answer.ToolCalls.Count = 0), 'cut off');
    Helper.Prompt('Go on');
    CheckEquals('{"role":"assistant","content":"Half"}', ToJson(Body(1)['input'].At(2)),
      'only its text');
    Answers([GptReply(GptItem('{"type":"message","role":"assistant","content":[{"type":' +
      '"refusal","refusal":"Not this."}]}'))], OpenAi);
    CheckEquals('refused The model refuses to answer. Not this.', Trouble(TPlain.Create), 'no');
    Answers([GptReply('', 'content_filter')], OpenAi);
    CheckEquals('refused The model refuses to answer.', Trouble(TPlain.Create), 'the filter');
    Answers([Line('{"type":"response.failed","response":{"error":{"code":"server_error",' +
      '"message":"Oh."}}}')], OpenAi);
    CheckEquals('server_error 0', Trouble(TPlain.Create), 'a failure in the stream');
    Answers([Line('{"type":"error","code":"slow_down","message":"Oh."}')], OpenAi);
    CheckEquals('slow_down 0', Trouble(TPlain.Create), 'and another one');
    Answers([GptText('Half')], OpenAi);
    CheckEquals('stream 0', Trouble(TPlain.Create), 'broken off');
    Answers([GptReply(GptText('A cat.'))], OpenAi);
    TPlain.Create.Attach('PNG', 'image/png').Attach('PDF', 'application/pdf')
      .Attach('a,b', 'text/csv').Prompt('What?');
    CheckEquals('[{"type":"input_image","image_url":"data:image/png;base64,UE5H","detail":' +
      '"auto"},{"type":"input_file","filename":"document.pdf","file_data":' +
      '"data:application/pdf;base64,UERG"},{"type":"input_text","text":"a,b"},{"type":' +
      '"input_text","text":"What?"}]', ToJson(Body(0)['input'].At(0)['content']), 'files');

    { Grok, with its own names for some things }
    SetEnv('AI_PROVIDER', 'xai');
    SetEnv('AI_EFFORT', 'max');
    Answers([GptReply(GptItem('{"type":"reasoning","encrypted_content":"e1"}') +
      GptCall('c1', '{"number":"A","lines":1}')), GptReply(GptText('Yes.'))], Grok);
    Helper := THelper.Create;
    CheckEquals('Yes.', Helper.Prompt('x').Text, 'Grok');
    CheckEquals('Bearer key-x', Http.Recorded.At(0).Get('headers.Authorization').AsString,
      'its key');
    Data := Body(1);
    CheckEquals('grok-4.7 system xhigh e1', Data['model'].AsString + ' ' +
      Data['input'].At(0)['role'].AsString + ' ' + Data.Get('reasoning.effort').AsString + ' ' +
      Data['input'].At(2)['encrypted_content'].AsString, 'its request');
    Check(not Data['tools'].At(0).Has('strict'), 'it is always strict');
    SetEnv('AI_MODEL', 'grok-5');
    Helper.Prompt('y');
    Data := Body(2)['input'];
    CheckEquals(4, Data.Count, 'another model gets only what was said');
    CheckEquals('grok-5', Body(2)['model'].AsString, 'AI_MODEL');
    SetEnv('AI_EFFORT', '');
    Http.StopFaking;
    Http.Fake(Grok, Pairs(['code', 'invalid-argument', 'error', 'Bad.']), 400);
    CheckEquals('invalid-argument 400', Trouble(TPlain.Create), 'an error without a map');

    { Gemini. AI_MODEL is for Grok, so an agent that wants Gemini does not get it. }
    Answers([Piece('{"text":"Hel"}') + Piece('{"text":"lo"}') +
      Piece('{"text":"","thoughtSignature":"s1"}', 'STOP')], Gemini);
    Answer := TGoogler.Create.Prompt('Hi');
    CheckEquals('Hello', Answer.Text, 'Gemini');
    SetEnv('AI_MODEL', '');
    SetEnv('AI_PROVIDER', 'gemini');
    CheckEquals('6 4 5', Answer.Usage['input_tokens'].AsString + ' ' +
      Answer.Usage['cache_read_input_tokens'].AsString + ' ' +
      Answer.Usage['output_tokens'].AsString, 'its tokens');
    Data := Http.Recorded.At(0);
    CheckEquals('https://generativelanguage.googleapis.com/v1beta/models/gemini-3.8-flash:' +
      'streamGenerateContent?alt=sse', Data['url'].AsString, 'its address');
    CheckEquals('key-g', Data.Get('headers.x-goog-api-key').AsString, 'its key');
    CheckEquals('{"contents":[{"role":"user","parts":[{"text":"Hi"}]}],"store":false,' +
      '"systemInstruction":{"parts":[{"text":"You search."}]},"generationConfig":' +
      '{"maxOutputTokens":64000}}', Data['body'].AsString, 'its request');
    Answers([Piece('{"text":"I "}') + Piece('{"text":"look."}') +
      Piece('{"functionCall":{"id":"f1","name":"order_status","args":{"number":"A-17",' +
      '"lines":null}},"thoughtSignature":"s2"},{"functionCall":{"id":"f2","name":' +
      '"order_status"}}') + Piece('', 'STOP'), Piece('{"text":"It comes."}', 'STOP')], Gemini);
    Helper := THelper.Create;
    Answer := Helper.Prompt('Where?');
    CheckEquals('It comes. 2', Answer.Text + ' ' + IntToStr(Answer.ToolCalls.Count), 'its tools');
    CheckEquals('VALIDATED', Body(0).Get('toolConfig.functionCallingConfig.mode').AsString,
      'held to the schema');
    CheckEquals('order_status', Body(0)['tools'].At(0)['functionDeclarations'].At(0)['name']
      .AsString, 'a tool');
    Data := Body(1)['contents'];
    CheckEquals('{"role":"model","parts":[{"text":"I look."},{"functionCall":{"id":"f1","name":' +
      '"order_status","args":{"number":"A-17","lines":null}},"thoughtSignature":"s2"},' +
      '{"functionCall":{"id":"f2","name":"order_status"}}]}', ToJson(Data.At(1)), 'as it came');
    CheckEquals('{"role":"user","parts":[{"functionResponse":{"name":"order_status","response":' +
      '{"result":"A-17 is on its way"},"id":"f1"}},{"functionResponse":{"name":"order_status",' +
      '"response":{"error":"input.number is missing."},"id":"f2"}}]}', ToJson(Data.At(2)),
      'the results');
    Answers([Piece('{"functionCall":{}}', 'MALFORMED_FUNCTION_CALL'),
      Piece('{"text":"{\"score\":1,\"mood\":\"bad\",\"tags\":[]}"}', 'STOP')], Gemini);
    CheckEquals(1, TCoach.Create.Prompt('x').Data['score'].AsInteger, 'the second try');
    CheckEquals('APPLICATION_JSON LOW',
      Body(1).Get('generationConfig.responseFormat.text.mimeType').AsString + ' ' +
      Body(1).Get('generationConfig.thinkingConfig.thinkingLevel').AsString, 'its form');
    Answers([Piece('{"text":"Half"}', 'MAX_TOKENS')], Gemini);
    Check(TPlain.Create.Prompt('x').IsCut, 'cut off');
    Answers([Piece('', 'SAFETY')], Gemini);
    CheckEquals('refused The model refuses to answer.', Trouble(TPlain.Create), 'no');
    Answers([Line('{"promptFeedback":{"blockReason":"SAFETY"}}')], Gemini);
    CheckEquals('refused The model refuses to answer.', Trouble(TPlain.Create), 'not even begun');
    Http.StopFaking;
    Http.Fake(Gemini, ParseJson('{"error":{"code":400,"message":"Bad.","status":' +
      '"INVALID_ARGUMENT"}}'), 400);
    CheckEquals('INVALID_ARGUMENT 400', Trouble(TPlain.Create), 'an error');
    Answers([Piece('{"text":"A cat."}', 'STOP')], Gemini);
    Plain := TPlain.Create;
    Plain.WithMessages(['user', 'Hi', 'assistant', 'Hello']).Attach('PNG', 'image/png')
      .Prompt('What?');
    Data := Body(0)['contents'];
    CheckEquals('model', Data.At(1)['role'].AsString, 'the name of the model');
    CheckEquals('{"inlineData":{"mimeType":"image/png","data":"UE5H"}}',
      ToJson(Data.At(2)['parts'].At(0)), 'a file');

    { The same object goes on with somebody else. }
    SetEnv('AI_PROVIDER', '');
    Answers([GptReply(GptText('Sure.'))], OpenAi);
    Plain.Prompt('Sure?');
    CheckEquals('[{"role":"user","content":"Hi"},{"role":"assistant","content":"Hello"},' +
      '{"role":"user","content":"What?"},{"role":"assistant","content":"A cat."},' +
      '{"role":"user","content":"Sure?"}]', ToJson(Body(0)['input']), 'what was said');

    { Names that nobody knows, and a missing key }
    SetEnv('AI_PROVIDER', 'claude');
    Found := False;
    try
      Ai.Ask('x');
    except
      on E: EParavel do Found := Pos('only openai, anthropic', E.Message) > 0;
    end;
    Check(Found, 'the error says the names');
    SetEnv('AI_PROVIDER', '');
    SetEnv('OPENAI_API_KEY', '');
    CheckEquals('authentication_error 0', Trouble(TPlain.Create), 'no key');
    Ai.Fake;
    CheckEquals('A fake answer.', Ai.Ask('x'), 'a fake needs none');
    CheckEquals('openai gpt-6.2-sol', Ai.Prompted.At(0)['provider'].AsString + ' ' +
      Ai.Prompted.At(0)['model'].AsString, 'who would have been asked');
  finally
    Ai.StopFaking;
    Http.StopFaking;
    SetEnv('AI_PROVIDER', '');
    SetEnv('AI_MODEL', '');
    SetEnv('AI_EFFORT', '');
    SetEnv('OPENAI_API_KEY', '');
    SetEnv('XAI_API_KEY', '');
    SetEnv('GEMINI_API_KEY', '');
    Scope.Free;
  end;
end;

procedure TestConversations;
var
  Scope: TScope;
  Ann, Ben: TGuest;
  Answer: TAiAnswer;
  First, Second: TAgent;
  Id: string;
  Data: TData;
  Found: Boolean;
begin
  RegisterMigration('2026_01_01_000008_create_ai_tables', TAiTables);
  RunMigrations;
  Scope := TScope.Create;
  SetEnv('AI_PROVIDER', 'anthropic');
  SetEnv('ANTHROPIC_API_KEY', 'key-1');
  SetEnv('OPENAI_API_KEY', 'key-2');
  try
    Ann := TGuest.CreateFrom(['name', 'Ann']);
    Ben := TGuest.CreateFrom(['name', 'Ben']);
    Answers([Reply(ThoughtBlock(0, 's1') + TextBlock(1, 'Hello 앤 😀')),
      Reply(ThoughtBlock(0, 's2') + TextBlock(1, 'Fine.'))]);
    Answer := THelper.Create.ForUser(Ann).Prompt('Hi'#10'there');
    Id := Answer.ConversationId;
    CheckEquals(32, Length(Id), 'an id');
    Answer := THelper.Create.ContinueWith(Id, Ann).Prompt('How are you?');
    CheckEquals(Id, Answer.ConversationId, 'the same one');
    CheckEquals('[{"role":"user","content":"Hi\nthere"},{"role":"assistant","content":' +
      '[{"type":"thinking","thinking":"","signature":"s1"},{"type":"text","text":' +
      '"Hello 앤 😀"}]},{"role":"user","content":"How are you?"}]', ToJson(Body(1)['messages']),
      'exactly what there was');
    Data := Ai.ConversationsOf(Ann);
    CheckEquals(1, Data.Count, 'her conversations');
    CheckEquals('Hi there', Data.At(0)['title'].AsString, 'a title');
    Data := Ai.MessagesOf(Id, Ann);
    CheckEquals(4, Data.Count, 'for a page');
    CheckEquals('Hello 앤 😀', Data.At(1)['text'].AsString, 'without thoughts');

    { Nobody else, and no other agent }
    Found := True;
    try
      THelper.Create.ContinueWith(Id, Ben);
    except
      on E: EModelNotFound do Found := False;
    end;
    Check(not Found, 'not for Ben');
    Found := True;
    try
      TPlain.Create.ContinueWith(Id, Ann);
    except
      on E: EModelNotFound do Found := False;
    end;
    Check(not Found, 'not for another agent');
    Ai.DeleteConversation(Id, Ben);
    CheckEquals(0, Ai.ConversationsOf(Ben).Count, 'Ben has none');

    { Two requests at once }
    Answers([Reply(ThoughtBlock(0, 'a') + TextBlock(1, 'A.')),
      Reply(ThoughtBlock(0, 'b') + TextBlock(1, 'B.')), Reply(TextBlock(0, 'C.'))]);
    First := THelper.Create.ContinueWith(Id, Ann);
    Second := THelper.Create.ContinueWith(Id, Ann);
    First.Prompt('one');
    Second.Prompt('two');
    THelper.Create.ContinueWith(Id, Ann).Prompt('three');
    Data := Body(2)['messages'];
    CheckEquals(9, Data.Count, 'both are there');
    CheckEquals('a', Data.Get('5.content.0.signature').AsString, 'the thoughts of the first');
    CheckEquals('[{"type":"text","text":"B."}]', ToJson(Data.Get('7.content')),
      'but none that do not know it');

    { Another provider goes on with what was said, and later the first one again. }
    SetEnv('AI_PROVIDER', '');
    Http.StopFaking;
    Http.Fake(OpenAi, GptReply(GptText('D.')));
    THelper.Create.ContinueWith(Id, Ann).Prompt('four');
    Data := Body(0)['input'];
    CheckEquals(12, Data.Count, 'all of it');
    CheckEquals('{"role":"assistant","content":"B."}', ToJson(Data.At(8)), 'only the text');
    CheckEquals('{"role":"assistant","text":"D."}', ToJson(Ai.MessagesOf(Id, Ann).At(11)),
      'for a page');
    SetEnv('AI_PROVIDER', 'anthropic');
    Answers([Reply(TextBlock(0, 'E.'))]);
    THelper.Create.ContinueWith(Id, Ann).Prompt('five');
    CheckEquals('{"role":"assistant","content":"D."}', ToJson(Body(0)['messages'].At(11)), 'back');

    { An error changes nothing. }
    Answers([Reply('', 'refusal')]);
    Trouble(THelper.Create.ContinueWith(Id, Ann));
    CheckEquals(14, Ai.MessagesOf(Id, Ann).Count, 'as before');
    Ai.DeleteConversation(Id, Ann);
    CheckEquals(0, Ai.ConversationsOf(Ann).Count, 'gone');
  finally
    Http.StopFaking;
    SetEnv('AI_PROVIDER', '');
    SetEnv('ANTHROPIC_API_KEY', '');
    SetEnv('OPENAI_API_KEY', '');
    Scope.Free;
  end;
end;

{ Streams, from the service to the browser: the server of this test plays the service as well. }

procedure Play(Output: TOutput);
var
  Text: string;
  I: Integer;
begin
  Inc(Asked);
  if Pos('forever', CurrentRequest.Body) > 0 then
  begin
    Text := Reply(TextBlock(0, 'Much'));
    Output.Write(Copy(Text, 1, Pos('event: x'#10'data: {"type":"content_block_stop"', Text) - 1));
    while Output.Write(Line('{"type":"ping"}')) do
      Sleep(20);
    Asked := 100;
    Exit;
  end;
  Text := Reply(TextBlock(0, '한국어 text'));
  for I := 0 to Length(Text) div 7 do
    Output.Write(Copy(Text, I * 7 + 1, 7));
end;

function ServicePage(Request: TRequest): TResponse;
begin
  if Pos('broken', Request.Body) > 0 then
    Exit(Json(Pairs(['error', Pairs(['type', 'api_error', 'message', 'Secret.'])]), 400));
  Result := EventStream(Play);
end;

function AgentPage(Request: TRequest): TResponse;
begin
  Result := TPlain.Create.Respond(Request.Input('q').AsString);
end;

procedure TestAgentStreams;
var
  Scope: TScope;
  Base, Text: string;
  Plain: TPlain;
  Answer: TAiAnswer;
  I: Integer;
begin
  Scope := TScope.Create;
  SetEnv('AI_PROVIDER', 'anthropic');
  SetEnv('ANTHROPIC_API_KEY', 'key-1');
  OnLog := KeepLog;
  Logged := '';
  StartServer;
  try
    Base := 'http://127.0.0.1:' + IntToStr(Server.Port);
    SetEnv('ANTHROPIC_URL', Base + '/v1');
    Plain := TPlain.Create;
    Answer := Plain.Stream('x', Plain.Take);
    CheckEquals('한국어 text', Answer.Text, 'the whole text');
    CheckHas('text]', Plain.FGot, 'in parts');
    CheckEquals('end_turn', Answer.StopReason, 'why it ended');

    { Enough }
    Asked := 0;
    Plain := TPlain.Create;
    Plain.FEnough := 1;
    Answer := Plain.Stream('forever', Plain.Take);
    Check(Answer.IsStopped, 'stopped by the receiver');
    for I := 1 to 200 do
      if Asked < 100 then
        Sleep(10);
    CheckEquals(100, Asked, 'the service learns it');

    { To a browser }
    Text := Http.Get(Base + '/ai/agent', ['q', 'x']).Body;
    CheckHas('id: 1'#10'data: {"text":"', Text, 'a part');
    CheckHas('event: done'#10'id: 1'#10'data: {"conversation_id":"","cut":false}', Text, 'the end');
    Text := Http.Get(Base + '/ai/agent', ['q', 'broken']).Body;
    CheckEquals('event: failed'#10'id: 1'#10'data: {"refused":false}'#10#10, Text, 'an error');
    CheckHas('Secret.', Logged, 'is in the log');
    CheckEquals(204, Http.WithHeader('Last-Event-ID', '1').Get(Base + '/ai/agent').Status,
      'nobody pays twice');
    Asked := 0;
    CloseEarly('/ai/agent?q=forever', '"text"');
    for I := 1 to 200 do
      if Asked < 100 then
        Sleep(10);
    CheckEquals(100, Asked, 'when the browser goes, the model stops');
  finally
    StopServer;
    OnLog := nil;
    SetEnv('ANTHROPIC_URL', '');
    SetEnv('AI_PROVIDER', '');
    SetEnv('ANTHROPIC_API_KEY', '');
    SetEnv('OPENAI_API_KEY', '');
    Scope.Free;
  end;
end;

procedure TestEmbeddings;
var
  Scope: TScope;
  Data: TData;
begin
  Scope := TScope.Create;
  SetEnv('OPENAI_API_KEY', 'key-2');
  try
    Http.Fake('https://api.openai.com/v1/embeddings', ParseJson('{"data":[{"index":1,' +
      '"embedding":[0,1.5]},{"index":0,"embedding":[2,0]}]}'));
    Data := Ai.Embed(['a', 'b'], 2);
    CheckEquals('[[2,0],[0,1.5]]', ToJson(Data), 'in the order of the texts');
    CheckEquals('{"model":"text-embedding-3-small","input":["a","b"],"dimensions":2}',
      Http.Recorded.At(0)['body'].AsString, 'the request');
    CheckEquals('Bearer key-2', Http.Recorded.At(0).Get('headers.Authorization').AsString,
      'the key');
    Check(Abs(Ai.Similarity(Data.At(0), Data.At(0)) - 1) < 0.000001, 'the same');
    Check(Abs(Ai.Similarity(Data.At(0), Data.At(1))) < 0.000001, 'nothing in common');
    Http.StopFaking;
    SetEnv('AI_EMBEDDINGS_URL', 'http://vectors.test/v1');
    Http.Fake('http://vectors.test/v1/embeddings', ParseJson('{"data":[{"index":0,' +
      '"embedding":[1]}]}'));
    Ai.Embed('a');
    Check(not Http.Recorded.At(0)['headers'].Has('Authorization'),
      'another server does not get the key');
    Ai.Fake;
    CheckEquals(3, Ai.Embed(['a'], 3).At(0).Count, 'a fake one');
    CheckEquals(ToJson(Ai.Embed('a')), ToJson(Ai.Embed('a')), 'which stays the same');
  finally
    Ai.StopFaking;
    Http.StopFaking;
    SetEnv('AI_EMBEDDINGS_URL', '');
    SetEnv('OPENAI_API_KEY', '');
    Scope.Free;
  end;
end;

procedure Routes;
begin
  Route.Post('/v1/messages', ServicePage);
  Route.ExceptCsrf(['v1/*']);
  Route.Get('/ai/agent', AgentPage);
end;

initialization
  RegisterRoutes(Routes);
end.
