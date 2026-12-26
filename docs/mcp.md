# MCP 서버

[문서 목록](README.md)

`Paravel.Mcp`는 이 프로그램이 할 줄 아는 일을 Claude나 ChatGPT 같은 다른 프로그램의 언어 모델이 쓰게 합니다. 규약은 MCP(Model Context Protocol)이고, 웹 주소와 표준 입출력 두 길로 답합니다. 이 프로그램 안의 에이전트가 쓰는 도구는 [AI 에이전트](ai.md#도구)에 있습니다.

## 서버와 도구

서버는 이름과 도구를 가진 클래스이고, 도구는 받을 값을 알리고 일을 하는 클래스입니다.

```pascal
type
  TOrderStatus = class(TMcpTool)
  protected
    function Description: string; override;
    function Parameters: TData; override;
    function Handle(Call: TMcpCall): TMcpAnswer; override;
  end;

  TShopServer = class(TMcpServer)
  protected
    function Name: string; override;
    function Instructions: string; override;
    function Tools: TMcpTools; override;
  end;

function TOrderStatus.Description: string;
begin
  Result := '주문 번호로 배송 상태를 찾습니다.';
end;

function TOrderStatus.Parameters: TData;
begin
  Result := Mcp.Fields([
    'number', Mcp.Str('주문 번호').Max(20).Required,
    'language', Mcp.Str('답할 언어').OneOf(['ko', 'en']).Default('ko')]);
end;

function TOrderStatus.Handle(Call: TMcpCall): TMcpAnswer;
var
  Order: TOrder;
begin
  Call.Validate(['number', 'required|string|max:20', 'language', 'in:ko,en']);
  Order := TOrder.Where('number', Call['number'].AsString).First;
  if Order = nil then
    Exit(Mcp.Error('그런 주문이 없습니다. 번호를 다시 확인하세요.'));
  Result := Mcp.Text(Order.Status);
end;

function TShopServer.Name: string;
begin
  Result := 'Shop';
end;

function TShopServer.Instructions: string;
begin
  Result := '가게의 주문을 찾는 서버입니다.';
end;

function TShopServer.Tools: TMcpTools;
begin
  Result := [TOrderStatus.Create];
end;
```

`TMcpTool`에서 다시 정의할 수 있는 것은 다음과 같습니다.

| 함수 | 다시 정의하지 않으면 | 뜻 |
| --- | --- | --- |
| `Name` | 클래스 이름. `TOrderStatus`는 `order-status` | 모델이 부르는 이름 |
| `Title` | `Order Status` | 사람에게 보이는 이름 |
| `Description` | 꼭 있어야 함 | 하는 일. 모델은 이 글을 보고 쓸지 정합니다 |
| `Parameters` | 받을 값 없음 | 받을 값 |
| `Output` | 알리지 않음 | `WithStructured`에 넣을 값 |
| `Hints` | 없음 | `readOnlyHint`, `destructiveHint`, `idempotentHint`, `openWorldHint`에 참이나 거짓을 담은 맵 |
| `IsAvailable` | 참 | 지금 이 도구가 있는지 |

`TMcpServer`에는 `Name`(없으면 `APP_NAME`), `Version`(없으면 `1.0.0`), `Instructions`, `Tools`가 있습니다. 서버와 도구는 메시지마다 새로 만들어집니다.

### 값의 모양

`Mcp.Str`, `Mcp.Int`, `Mcp.Float`, `Mcp.Bool`, `Mcp.ListOf`, `Mcp.Fields`로 적고, 뒤에 조건을 이어 붙입니다.

| 조건 | 뜻 |
| --- | --- |
| `Required` | 빠지면 안 됨 |
| `Min(1)`, `Max(20)` | 글의 길이, 목록의 개수, 숫자의 크기 |
| `OneOf(['a', 'b'])` | 이 가운데 하나 |
| `Default(5)` | 빠졌을 때의 값. 알리기만 하고 채우지는 않습니다 |
| `Pattern('^\d+$')`, `Format('date')` | 글의 모양 |
| `Nullable` | `null`도 됨 |
| `Title`, `Description` | 이름과 설명 |
| `NothingElse` | `Mcp.Fields`에 적지 않은 이름은 안 됨 |

`Parameters`는 모델에게 알리는 글일 뿐이고 값을 막지 않습니다. 값은 `Handle`에서 `Call.Validate`로 확인하세요. 규칙은 [입력 검사](validation.md)와 같고, 어긋나면 모델이 그 메시지를 읽고 다시 해 볼 수 있습니다.

### 답

| 함수 | 결과 |
| --- | --- |
| `Mcp.Text(Text)` | 글 |
| `Mcp.Structured(Data)` | 프로그램이 읽을 맵과, 같은 내용을 JSON으로 적은 글 |
| `Mcp.Image(Content, 'image/png')` | 그림 |
| `Mcp.Error(Text)` | 실패한 까닭. 모델이 읽습니다 |

- `AddText`, `AddImage`로 여럿을 함께 보냅니다. `WithStructured`는 글과 다른 내용의 맵을 붙입니다.
- `WithMeta`는 답에, `WithPartMeta`는 마지막 글이나 그림에 `_meta`를 붙입니다. 모델이 아니라 상대 프로그램이 읽는 값입니다.
- 깊은 곳에서 그만두려면 `EMcpTool`을 냅니다. 모델은 그 메시지를 읽습니다. 그 밖의 예외는 [로그](configuration.md)에만 적고, 모델에게는 실패했다고만 알립니다.

## 웹 주소로 답하기

라우트를 적는 곳에서 주소를 정합니다.

```pascal
Mcp.Web('/mcp', TShopServer).Middleware(['auth.token', 'throttle:60,1']);
```

- 주소를 아는 누구나 도구를 쓸 수 있으므로 미들웨어로 막으세요. `auth.token`은 [API 토큰](api.md)을 받습니다. 도구 안에서는 `CurrentRequest`가 요청이고, `Request.User`로 누구인지 봅니다.
- 브라우저가 닿을 수 있는 곳에 둔 서버는 미들웨어에서 `Origin` 헤더도 확인하세요. Paravel은 확인하지 않습니다.
- 세션과 CSRF 토큰은 쓰지 않습니다. 401로 답할 때는 `WWW-Authenticate` 헤더가 붙습니다.
- 요청마다 답이 하나입니다. 서버가 먼저 말을 거는 연결은 없으므로 `GET`과 `DELETE`에는 405로 답합니다.

## 표준 입출력으로 답하기

같은 컴퓨터의 프로그램이 이 프로그램을 직접 실행해서 쓰는 길입니다. 이름을 붙이고, 명령 `mcp:start`에 그 이름을 적습니다.

```pascal
Mcp.Local('shop', TShopServer);
```

```json
{
  "mcpServers": {
    "shop": { "command": "/srv/shop/shop", "args": ["mcp:start", "shop"] }
  }
}
```

표준 출력은 답이 나가는 길이므로 도구 안에서 `Say`나 `WriteLn`으로 쓰면 안 됩니다. 요청이 없으므로 `CurrentRequest`는 `nil`입니다.

## 시험

`Mcp.Answer`는 메시지 하나를 받아 답을 돌려줍니다.

```pascal
Text := Mcp.Answer(TShopServer,
  '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"order-status","arguments":{"number":"7"}}}');
```

## 되는 것과 안 되는 것

규약의 판은 `2026-07-28`, `2025-11-25`, `2025-06-18`, `2025-03-26`을 압니다. 답은 laravel/mcp 1.1과 같은 도구로 견주었습니다. 다른 곳은 다음과 같습니다.

- 옛 판의 `ping`에는 `resultType`을 넣지 않습니다. 공식 TypeScript 클라이언트가 모르는 값이 있는 답을 거절하기 때문입니다.
- 잘못된 메시지에 500으로 답하던 경우에는 무엇이 잘못되었는지 알립니다.
- 내용이 여럿인 답도 이벤트가 아니라 JSON 하나로 보냅니다.

리소스와 프롬프트, 일하는 동안의 진행 알림, OAuth로 하는 로그인은 아직 없습니다.
