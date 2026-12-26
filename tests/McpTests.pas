{ Tests of the server for the Model Context Protocol. The answers have been compared with those of
  laravel/mcp 1.1.2 for the same tools. }
unit McpTests;

{$mode delphi}{$H+}

interface

procedure TestMcp;

implementation

uses
  SysUtils, Testing, Paravel.Support, Paravel.Server, Paravel.Http, Paravel.Routing, Paravel.Auth,
  Paravel.Application, Paravel.Mcp;

type
  TOrderStatus = class(TMcpTool)
  protected
    function Description: string; override;
    function Parameters: TData; override;
    function Hints: TData; override;
    function Handle(Call: TMcpCall): TMcpAnswer; override;
  end;

  TReport = class(TMcpTool)
  protected
    function Name: string; override;
    function Title: string; override;
    function Description: string; override;
    function Output: TData; override;
    function Handle(Call: TMcpCall): TMcpAnswer; override;
  end;

  { Does what its input says }
  TOddTool = class(TMcpTool)
  protected
    function Description: string; override;
    function Handle(Call: TMcpCall): TMcpAnswer; override;
  end;

  THiddenTool = class(TOddTool)
  protected
    function IsAvailable: Boolean; override;
  end;

  TShopServer = class(TMcpServer)
  protected
    function Name: string; override;
    function Version: string; override;
    function Instructions: string; override;
    function Tools: TMcpTools; override;
  end;

  TNumberedTool = class(TOddTool)
  private
    FNumber: Integer;
  protected
    function Name: string; override;
  end;

  TManyServer = class(TMcpServer)
  protected
    function Tools: TMcpTools; override;
  end;

const
  Modern = '"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28",' +
    '"io.modelcontextprotocol/clientCapabilities":{}}';

function TOrderStatus.Description: string;
begin
  Result := '주문의 <상태>';
end;

function TOrderStatus.Parameters: TData;
begin
  Result := Mcp.Fields([
    'number', Mcp.Str('주문 번호').Min(1).Max(20).Required,
    'limit', Mcp.Int.Min(1).Max(50).Default(5).Title('개수'),
    'score', Mcp.Float.Min(0.5).Max(9),
    'kind', Mcp.Str.OneOf(['a', 'b']).Nullable,
    'date', Mcp.Str.Pattern('^\d{4}$').Format('date'),
    'tags', Mcp.ListOf(Mcp.Str.Max(3)).Min(1).Max(2),
    'place', Mcp.Fields(['city', Mcp.Str.Required, 'open', Mcp.Bool]).NothingElse.Required]);
end;

function TOrderStatus.Hints: TData;
begin
  Result := TData.Map;
  Result['readOnlyHint'] := True;
  Result['openWorldHint'] := False;
end;

function TOrderStatus.Handle(Call: TMcpCall): TMcpAnswer;
begin
  Call.Validate(['number', 'required|string|max:20', 'limit', 'integer|max:50']);
  Result := Mcp.Text('<b> & ''' + Call['number'].AsString + '''');
end;

function TReport.Name: string;
begin
  Result := 'report';
end;

function TReport.Title: string;
begin
  Result := '보고';
end;

function TReport.Description: string;
begin
  Result := 'A report';
end;

function TReport.Output: TData;
begin
  Result := Mcp.Fields(['url', Mcp.Str.Required]);
end;

function TReport.Handle(Call: TMcpCall): TMcpAnswer;
var
  Data: TData;
begin
  Data := TData.Map;
  Data['url'] := 'https://a.kr/?a=1&b=<한글>';
  Result := Mcp.Structured(Data).WithMeta('shop.state', 1).WithPartMeta('shop.part', 2);
end;

function TOddTool.Description: string;
begin
  Result := 'Odd';
end;

function TOddTool.Handle(Call: TMcpCall): TMcpAnswer;
var
  Way: string;
begin
  Way := Call['way'].AsString;
  if Way = 'crash' then
    raise Exception.Create('The password is 1234.')
  else if Way = 'tool' then
    raise EMcpTool.Create('Try another day.')
  else if Way = 'denied' then
    raise EDenied.Create('Not for you.')
  else if Way = 'nothing' then
    Result := nil
  else if Way = 'image' then
    Result := Mcp.Text('one').AddImage(#$89'PNG', 'image/png')
  else if Way = 'request' then
    Result := Mcp.Text(BoolToStr(CurrentRequest <> nil, 'web', 'local'))
  else
    Result := Mcp.Error('Refused ' + ToJson(Call.Input) + ToJson(Call.Meta));
end;

function THiddenTool.IsAvailable: Boolean;
begin
  Result := False;
end;

function TShopServer.Name: string;
begin
  Result := 'Shop';
end;

function TShopServer.Version: string;
begin
  Result := '2.1.0';
end;

function TShopServer.Instructions: string;
begin
  Result := '가게의 도구';
end;

function TShopServer.Tools: TMcpTools;
begin
  Result := [TOrderStatus.Create, TReport.Create, TOddTool.Create, THiddenTool.Create];
end;

function TNumberedTool.Name: string;
begin
  Result := 'tool-' + IntToStr(FNumber);
end;

function TManyServer.Tools: TMcpTools;
var
  I: Integer;
  Tool: TNumberedTool;
begin
  Result := nil;
  for I := 1 to 18 do
  begin
    Tool := TNumberedTool.Create;
    Tool.FNumber := I;
    Result := Result + [Tool];
  end;
end;

function Message(const Method: string; const Params: string = ''; const Id: string = '1'): string;
begin
  Result := '{"jsonrpc":"2.0","id":' + Id + ',"method":"' + Method + '"';
  if Params <> '' then
    Result := Result + ',"params":' + Params;
  Result := Result + '}';
end;

function Ask(const Text: string; Server: TMcpServerClass = nil): TData;
begin
  if Server = nil then
    Server := TShopServer;
  Result := ParseJson(Mcp.Answer(Server, Text));
end;

procedure CheckError(const Text: string; Code: Integer; const Part: string);
var
  Error: TData;
begin
  Error := Ask(Text)['error'];
  CheckEquals(Code, Error['code'].AsInteger, 'code for ' + Text);
  CheckHas(Part, Error['message'].AsString, 'message for ' + Text);
end;

procedure TestMessages;
var
  Answer: TData;
begin
  Answer := Ask(Message('initialize', '{"protocolVersion":"2025-06-18"}'));
  CheckEquals('2025-06-18', Answer['result']['protocolVersion'].AsString, 'version that was asked');
  CheckEquals('{"name":"Shop","version":"2.1.0"}', ToJson(Answer['result']['serverInfo']), 'server');
  CheckEquals('가게의 도구', Answer['result']['instructions'].AsString, 'instructions');
  CheckEquals('{"listChanged":false}', ToJson(Answer['result']['capabilities']['tools']), 'can');
  Answer := Ask(Message('initialize', '{"protocolVersion":"1999-01-01"}'));
  CheckEquals('2025-11-25', Answer['result']['protocolVersion'].AsString, 'version of ours');
  Answer := Ask(Message('initialize'), TManyServer);
  Check(not Answer['result'].Has('instructions'), 'no instructions');

  CheckEquals('', Mcp.Answer(TShopServer,
    '{"jsonrpc":"2.0","method":"notifications/initialized"}'), 'notification');
  CheckEquals('{"jsonrpc":"2.0","id":"a","result":{"_meta":{"io.modelcontextprotocol/serverInfo":' +
    '{"name":"Shop","version":"2.1.0"}}}}', Mcp.Answer(TShopServer, Message('ping', '', '"a"')),
    'ping of an older version');
  Answer := Ask(Message('ping', '{' + Modern + '}'));
  CheckEquals('complete', Answer['result']['resultType'].AsString, 'ping');
  Answer := Ask(Message('server/discover', '{' + Modern + '}'));
  CheckEquals('["2026-07-28"]', ToJson(Answer['result']['supportedVersions']), 'versions');
  CheckEquals('private', Answer['result']['cacheScope'].AsString, 'cache');
  CheckEquals('[]', ToJson(Ask(Message('resources/list'))['result']['resources']), 'resources');
  CheckEquals('[]', ToJson(Ask(Message('prompts/list'))['result']['prompts']), 'prompts');

  CheckError('{"a":', -32700, 'Invalid JSON');
  CheckError('', -32700, 'Invalid JSON');
  CheckError(Message('x'#$ff), -32700, 'Invalid JSON');
  CheckError('5', -32600, 'must be an object');
  CheckError('[' + Message('ping') + ']', -32600, 'must be an object');
  CheckError(Message('ping', '', 'null'), -32600, '[id]');
  CheckError(Message('ping', '', '1.5'), -32600, '[id]');
  CheckError('{"id":1,"method":"ping"}', -32600, '[jsonrpc]');
  CheckError('{"jsonrpc":"2.0","id":1}', -32600, '[method]');
  CheckError(Message('ping', '[1]'), -32602, '[params]');
  CheckError(Message('tools/call', '{"name":"report","arguments":"x"}'), -32602, '[arguments]');
  CheckError(Message('foo'), -32601, '[foo]');
  CheckError(Message('completion/complete'), -32601, 'completions');
  CheckError(Message('resources/read', '{"uri":"a://b"}'), -32602, '[a://b] not found');
  CheckError(Message('prompts/get', '{"name":"p"}'), -32602, '[p] not found');
  Check(not Ask('{"jsonrpc":"1.0","method":"x"}').Has('id'), 'error without an id');
  CheckEquals('7', Ask(Message('foo', '', '7'))['id'].AsString, 'error with an id');

  CheckError(Message('ping', '{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}}'),
    -32602, 'clientCapabilities');
  CheckError(Message('ping', '{"_meta":{"io.modelcontextprotocol/clientCapabilities":{}}}'),
    -32602, 'protocolVersion');
  Answer := Ask(Message('ping', '{' + StringReplace(Modern, '2026', '2030', []) + '}'));
  CheckEquals('{"code":-32022,"message":"Unsupported protocol version","data":{"supported":' +
    '["2026-07-28"],"requested":"2030-07-28"}}', ToJson(Answer['error']), 'version of the future');
end;

procedure TestTools;
var
  List, Answer: TData;
  Cursor: string;

  function Call(const Name, Input: string): TData;
  begin
    Result := Ask(Message('tools/call', '{"name":"' + Name + '","arguments":' + Input + '}'))
      ['result'];
  end;

begin
  List := Ask(Message('tools/list'))['result'];
  CheckEquals(3, List['tools'].Count, 'tools');
  Check(not List.Has('nextCursor'), 'all tools at once');
  CheckEquals(0, List['ttlMs'].AsInteger, 'time');
  CheckEquals('{"name":"order-status","title":"Order Status","description":"주문의 <상태>",' +
    '"inputSchema":{"type":"object","properties":{' +
    '"number":{"type":"string","description":"주문 번호","minLength":1,"maxLength":20},' +
    '"limit":{"type":"integer","minimum":1,"maximum":50,"default":5,"title":"개수"},' +
    '"score":{"type":"number","minimum":0.5,"maximum":9},' +
    '"kind":{"type":["string","null"],"enum":["a","b"]},' +
    '"date":{"type":"string","pattern":"^\\d{4}$","format":"date"},' +
    '"tags":{"type":"array","items":{"type":"string","maxLength":3},"minItems":1,"maxItems":2},' +
    '"place":{"type":"object","properties":{"city":{"type":"string"},"open":{"type":"boolean"}},' +
    '"required":["city"],"additionalProperties":false}},"required":["number","place"]},' +
    '"annotations":{"title":"Order Status","readOnlyHint":true,"openWorldHint":false}}',
    ToJson(List['tools'].At(0), False, False), 'what a tool needs');
  CheckEquals('보고', List['tools'].At(1)['title'].AsString, 'own title');
  CheckEquals('{"type":"object","properties":{}}', ToJson(List['tools'].At(1)['inputSchema']),
    'needs nothing');
  CheckEquals('{"type":"object","properties":{"url":{"type":"string"}},"required":["url"]}',
    ToJson(List['tools'].At(1)['outputSchema']), 'what comes out');
  Check(not List['tools'].At(0).Has('outputSchema'), 'nothing about what comes out');
  CheckEquals('odd-tool', List['tools'].At(2)['name'].AsString, 'name from the class');

  List := Ask(Message('tools/list'), TManyServer)['result'];
  CheckEquals(15, List['tools'].Count, 'first page');
  Cursor := List['nextCursor'].AsString;
  List := Ask(Message('tools/list', '{"cursor":"' + Cursor + '"}'), TManyServer)['result'];
  CheckEquals(3, List['tools'].Count, 'second page');
  CheckEquals('tool-16', List['tools'].At(0)['name'].AsString, 'first of the second page');
  Check(not List.Has('nextCursor'), 'no third page');
  List := Ask(Message('tools/list', '{"per_page":2,"cursor":"?"}'), TManyServer)['result'];
  CheckEquals('tool-1,tool-2', List['tools'].At(0)['name'].AsString + ',' +
    List['tools'].At(1)['name'].AsString, 'a cursor that is not ours');
  CheckEquals(2, List['tools'].Count, 'size of the page');
  (* {"offset":99} *)
  List := Ask(Message('tools/list', '{"cursor":"eyJvZmZzZXQiOjk5fQ=="}'), TManyServer)['result'];
  CheckEquals(0, List['tools'].Count, 'after the last one');

  Answer := Call('order-status', '{"number":"가-1"}');
  CheckEquals('{"type":"text","text":"<b> & ''가-1''"}', ToJson(Answer['content'].At(0), False,
    False), 'text');
  Check(not Answer['isError'].AsBoolean, 'worked');
  CheckHas('"text":"<b> & ''가-1''"', Mcp.Answer(TShopServer, Message('tools/call',
    '{"name":"order-status","arguments":{"number":"가-1"}}')), 'as it is');
  Answer := Call('order-status', '{"number":"123456789012345678901","limit":99}');
  Check(Answer['isError'].AsBoolean, 'wrong input');
  CheckEquals('The number must not be greater than 20 characters. The limit must not be greater ' +
    'than 50.', Answer['content'].At(0)['text'].AsString, 'both messages');

  Answer := Call('report', '{}');
  CheckEquals('{"url":"https://a.kr/?a=1&b=<한글>"}', Answer['content'].At(0)['text'].AsString,
    'the same as a text');
  CheckEquals('https://a.kr/?a=1&b=<한글>', Answer['structuredContent']['url'].AsString,
    'for programs');
  CheckEquals('{"shop.state":1,"io.modelcontextprotocol/serverInfo":{"name":"Shop",' +
    '"version":"2.1.0"}}', ToJson(Answer['_meta']), 'besides the answer');
  CheckEquals('{"shop.part":2}', ToJson(Answer['content'].At(0)['_meta']), 'besides the text');

  Answer := Call('odd-tool', '{"way":"image"}');
  CheckEquals('[{"type":"text","text":"one"},{"type":"image","data":"iVBORw==",' +
    '"mimeType":"image/png"}]', ToJson(Answer['content']), 'two parts');
  Answer := Call('odd-tool', '{"way":"crash"}');
  Check(Answer['isError'].AsBoolean, 'crashed');
  CheckEquals('An internal server error occurred.', Answer['content'].At(0)['text'].AsString,
    'the reason is a secret');
  Answer := Call('odd-tool', '{"way":"nothing"}');
  CheckEquals('An internal server error occurred.', Answer['content'].At(0)['text'].AsString,
    'no answer');
  CheckEquals('Try another day.', Call('odd-tool', '{"way":"tool"}')['content'].At(0)['text']
    .AsString, 'the reason is for the model');
  CheckEquals('Not for you.', Call('odd-tool', '{"way":"denied"}')['content'].At(0)['text']
    .AsString, 'denied');
  CheckEquals('local', Call('odd-tool', '{"way":"request"}')['content'].At(0)['text'].AsString,
    'without a request');
  Answer := Ask(Message('tools/call', '{"name":"odd-tool","_meta":{"progressToken":5}}'));
  CheckEquals('Refused {}{"progressToken":5}', Answer['result']['content'].At(0)['text'].AsString,
    'no input');

  CheckError(Message('tools/call', '{"name":"hidden-tool"}'), -32602, '[hidden-tool] not found');
  CheckError(Message('tools/call'), -32602, '[name]');
end;

function RefuseAll(Request: TRequest; const Next: TNext): TResponse;
begin
  if Request.BearerToken = 'secret' then
    Result := Next.Call(Request)
  else
    Result := Json('Unauthenticated.', 401);
end;

procedure TestWeb;
var
  Reply: TServerReply;

  procedure Send(const Body: string; const Headers: string = ''; const Path: string = '/mcp-test');
  begin
    Reply.Free;
    Reply := Application.Handle('POST', Path, Body, 'application/json', '', Headers);
  end;

const
  Call = '{"name":"report",' + Modern + '}';
  Version = 'MCP-Protocol-Version: 2026-07-28';
begin
  Reply := nil;
  Send(Message('ping'));
  CheckEquals(200, Reply.Status, 'status');
  CheckEquals('application/json', Reply.Headers['Content-Type'], 'type');
  CheckEquals('1', ParseJson(Reply.Body)['id'].AsString, 'answer');
  Send('{"jsonrpc":"2.0","method":"notifications/initialized"}');
  CheckEquals(202, Reply.Status, 'status of a notification');
  CheckEquals('', Reply.Body, 'no answer');
  Send('{"a":');
  CheckEquals(400, Reply.Status, 'status without JSON');
  CheckHas('-32700', Reply.Body, 'answer without JSON');
  Send(Message('foo'));
  CheckEquals(404, Reply.Status, 'status of an unknown method');
  Send(Message('tools/call', '{"name":"foo"}'));
  CheckEquals(400, Reply.Status, 'status of an unknown tool');
  Send(Message('tools/call', '{"name":"odd-tool","arguments":{"way":"request"}}'));
  CheckHas('"text":"web"', Reply.Body, 'with a request');
  Send(Message('subscriptions/listen', '', '"s"'));
  CheckEquals('text/event-stream', Reply.Headers['Content-Type'], 'events');
  CheckHas('data: {"jsonrpc":"2.0","method":"notifications/subscriptions/acknowledged"',
    Reply.Body, 'first event');
  CheckHas(#10#10'data: {"jsonrpc":"2.0","id":"s","result"', Reply.Body, 'second event');

  Send(Message('ping'), 'MCP-Protocol-Version: 2025-06-18');
  CheckEquals(200, Reply.Status, 'header with a version');
  Send(Message('ping'), 'MCP-Protocol-Version: 2024-01-01');
  CheckEquals(400, Reply.Status, 'header with an unknown version');
  CheckHas('-32022', Reply.Body, 'answer to an unknown version');
  Send(Message('tools/call', Call), Version + #10'Mcp-Method: tools/call'#10'Mcp-Name: report');
  CheckEquals(200, Reply.Status, 'headers that fit');
  Send(Message('tools/call', Call), Version +
    #10'Mcp-Method: tools/call'#10'Mcp-Name: =?base64?cmVwb3J0?=');
  CheckEquals(200, Reply.Status, 'a name in Base64');
  Send(Message('tools/call', Call), Version + #10'Mcp-Method: tools/call'#10'Mcp-Name: other');
  CheckEquals(400, Reply.Status, 'another name');
  CheckHas('Header mismatch: The [Mcp-Name] header value [other] does not match the request body ' +
    'value [report].', Reply.Body, 'why');
  CheckHas('-32020', Reply.Body, 'code');
  Send(Message('tools/call', Call), Version + #10'Mcp-Method: tools/list'#10'Mcp-Name: report');
  CheckHas('[Mcp-Method] header value [tools/list]', Reply.Body, 'another method');
  Send(Message('tools/call', Call), Version + #10'Mcp-Method: tools/call');
  CheckHas('The [Mcp-Name] header is required.', Reply.Body, 'no name');
  Send(Message('ping', '{' + Modern + '}'), 'Mcp-Method: ping');
  CheckHas('The [MCP-Protocol-Version] header is required.', Reply.Body, 'no version');

  Send(Message('ping'), '', '/mcp-closed');
  CheckEquals(401, Reply.Status, 'status without a token');
  CheckEquals('Bearer realm="mcp", error="invalid_token"', Reply.Headers['WWW-Authenticate'],
    'how to get in');
  Send(Message('ping'), 'Authorization: Bearer secret', '/mcp-closed');
  CheckEquals(200, Reply.Status, 'status with a token');
  Reply.Free;

  Reply := Application.Handle('GET', '/mcp-test');
  CheckEquals(405, Reply.Status, 'GET');
  CheckEquals('POST', Reply.Headers['Allow'], 'only POST');
  Reply.Free;
  { Other routes still refuse it before their handler. }
  Reply := Application.Handle('POST', '/mcp-other', '{"a":', 'application/json');
  CheckEquals(400, Reply.Status, 'JSON that is not valid');
  Check(Pos('reached', Reply.Body) = 0, 'the handler has not run');
  Reply.Free;
  Reply := Application.Handle('POST', '/mcp-other', '{"a":"'#$ff'"}', 'application/json');
  CheckEquals(400, Reply.Status, 'JSON that is not UTF-8');
  Reply.Free;
end;

function Other(Request: TRequest): TResponse;
begin
  Result := HtmlText('reached');
end;

procedure TestMcp;
begin
  TestMessages;
  TestTools;
  TestWeb;
end;

procedure McpRoutes;
begin
  Mcp.Web('/mcp-test', TShopServer);
  Mcp.Web('/mcp-closed', TShopServer).Middleware(['mcp-closed']);
  Route.Post('/mcp-other', Other).Middleware(['api']);
end;

initialization
  RegisterMiddleware('mcp-closed', RefuseAll);
  RegisterRoutes(McpRoutes);
end.
