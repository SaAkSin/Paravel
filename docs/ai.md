# AI

[문서 목록](README.md)

언어 모델에게 묻고, 답을 글이나 자료로 받습니다. `Paravel.Ai`를 쓰고 libcurl이 필요합니다. 기본은 OpenAI의 GPT이고 `.env`에 `OPENAI_API_KEY`를 적으면 됩니다. 요금은 쓴 만큼 고른 회사에 냅니다.

```pascal
Text := Ai.Ask('이 글을 한 문장으로 줄여 줘: ' + Post.Body);
```

## 회사와 모델 고르기

`.env`의 `AI_PROVIDER`로 고릅니다. 코드는 바꾸지 않아도 됩니다.

| `AI_PROVIDER` | 모델 | 기본 모델 | 키 |
| --- | --- | --- | --- |
| `openai` (기본) | GPT | `gpt-6.2-sol` | `OPENAI_API_KEY` |
| `anthropic` | Claude | `claude-opus-5-6` | `ANTHROPIC_API_KEY` |
| `gemini` | Gemini | `gemini-3.8-flash` | `GEMINI_API_KEY` |
| `xai` | Grok | `grok-4.7` | `XAI_API_KEY` |

```ini
AI_PROVIDER=gemini
AI_MODEL=gemini-4-argon
GEMINI_API_KEY=...
```

에이전트마다 다르게 하려면 `Provider`와 `Model`을 바꿉니다. `AI_MODEL`은 `AI_PROVIDER`의 회사에만 쓰므로, 다른 회사를 고른 에이전트는 그 회사의 기본 모델을 씁니다. Arti Pascal Studio에서는 마인드맵의 **AI**에서 고릅니다.

## 에이전트

하는 일이 정해져 있으면 클래스로 만듭니다.

```pascal
type
  TCoach = class(TAgent)
  protected
    function Instructions: string; override;
    function Output: TData; override;
  end;

function TCoach.Instructions: string;
begin
  Result := '너는 영업 코치다. 통화 기록을 읽고 점수를 매긴다.';
end;

function TCoach.Output: TData;
begin
  Result := Ai.Fields([
    'score', Ai.Int('0에서 100까지'),
    'mood', Ai.OneOf(['good', 'bad']),
    'next_step', Ai.Maybe(Ai.Str('다음에 할 일'))]);
end;
```

```pascal
Answer := TCoach.Create.Prompt(Transcript);
Score := Answer.Data['score'].AsInteger;
```

`Output`이 없으면 답은 `Answer.Text`에 있습니다. 답의 모양은 `Str`, `Int`, `Float`, `Bool`, `OneOf`, `ListOf`, `Fields`, `Maybe`로 적습니다.

| 바꿀 수 있는 것 | 적지 않으면 |
| --- | --- |
| `Provider` | `AI_PROVIDER`, 없으면 `openai` |
| `Model` | `AI_MODEL`, 없으면 그 회사의 기본 모델 |
| `Effort` | `AI_EFFORT`, 없으면 모델이 정합니다. `low`, `medium`, `high`, `xhigh`, `max` 순서로 오래 생각하고 비쌉니다. Gemini는 `high`, Grok은 `xhigh`가 가장 높고 더 높은 값은 거기에 맞춥니다 |
| `MaxTokens` | 64000. 넘어서 잘린 답은 `Answer.IsCut`입니다 |
| `MaxSteps` | 20. 도구를 쓰며 다시 묻는 횟수 |
| `Timeout` | 120초 동안 아무것도 오지 않으면 그만둡니다 |

이미지, PDF, 텍스트 파일은 `Attach(Content, 'image/png')`로 함께 보냅니다. 답은 몇 분이 걸릴 수도 있으니 화면에서는 스트리밍하거나 [큐](queue.md)의 일 안에서 `Prompt`를 부르세요.

## 도구

모델이 필요할 때 부르는 함수입니다.

```pascal
type
  TOrderStatus = class(TAiTool)
  public
    User: TUser;
  protected
    function Description: string; override;
    function Parameters: TData; override;
    function Handle(const Input: TData): string; override;
  end;

function TOrderStatus.Description: string;
begin
  Result := '주문의 배송 상태를 알려 준다. 주문 번호를 알 때만 쓴다.';
end;

function TOrderStatus.Parameters: TData;
begin
  Result := Ai.Fields(['number', Ai.Str('A-17 같은 주문 번호')]);
end;

function TOrderStatus.Handle(const Input: TData): string;
var
  Order: TOrder;
begin
  Order := TOrder.Where('number', Input['number']).Where('user_id', User.Id).First;
  if Order = nil then
    raise EAiTool.Create('그런 주문이 없다.');
  Result := Order.Status;
end;
```

에이전트의 `Tools`가 `[TOrderStatus.Create]`처럼 돌려줍니다.

- `Input`은 모델이 만든 값입니다. 사용자가 시킨 것일 수 있으므로 권한을 도구 안에서 확인하세요.
- `EAiTool`의 글은 모델이 읽습니다. 다른 예외는 로그에만 적고 모델에는 실패했다고만 알립니다.

## 스트리밍

```pascal
Result := TCoach.Create.Respond(Request.Input('question').AsString);
```

```js
const source = new EventSource('/coach?question=' + encodeURIComponent(question))
source.onmessage = (e) => answer.textContent += JSON.parse(e.data).text
source.addEventListener('done', () => source.close())
source.addEventListener('failed', () => source.close())
```

브라우저가 떠나면 모델도 멈춥니다. Livewire에서는 `Agent.Stream(Question, Write)`로 받아 [`Stream`](livewire.md#쓰는-대로-보여-주기)에 넘깁니다. 받는 함수가 `False`를 돌려주면 그만둡니다.

## 대화

에이전트 객체 하나가 대화 하나입니다. 다음 `Prompt`는 앞의 말을 기억합니다. 요청이 끝난 뒤에도 두려면 마이그레이션에서 `Ai.CreateTable`을 부르고 이렇게 씁니다.

```pascal
Answer := TCoach.Create.ForUser(User).Prompt('안녕');
Answer := TCoach.Create.ContinueWith(Answer.ConversationId, User).Prompt('아까 뭐라고 했지?');
```

회사나 모델을 바꾸어도 저장한 대화는 이어집니다. 회사가 바뀌면 주고받은 글만 넘어가고, 도구의 결과와 첨부한 파일은 넘어가지 않습니다.

다른 사람의 대화는 404입니다. `Ai.ConversationsOf(User)`, `Ai.MessagesOf(Id, User)`, `Ai.DeleteConversation(Id, User)`로 화면을 만듭니다.

## 뜻으로 찾기

글을 숫자의 목록으로 바꾸어 뜻이 가까운 것을 찾습니다. 답하는 회사와 관계없이 OpenAI의 임베딩을 쓰고 키는 `OPENAI_API_KEY`입니다. 규약이 같은 다른 서비스는 `AI_EMBEDDINGS_URL`에 적습니다.

```pascal
Vectors := Ai.Embed(['빨간 자전거', '파란 자동차']);
Near := Ai.Similarity(Vectors.At(0), Ai.Embed('이동할 때 타는 물건을 찾습니다'));
```

점수 하나로 판단하지 말고 여러 글의 점수를 비교해 높은 것부터 고르세요. 낱말 하나보다 문장으로 물어야 잘 찾습니다.

## 설정

| 이름 | 적지 않으면 | 뜻 |
| --- | --- | --- |
| `AI_PROVIDER` | `openai` | 묻는 회사 |
| `AI_MODEL`, `AI_EFFORT` | 회사의 기본 모델, 없음 | 에이전트가 정하지 않았을 때의 모델과 생각의 깊이 |
| `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GEMINI_API_KEY`, `XAI_API_KEY` | 없음 | 회사의 키 |
| `OPENAI_URL`, `ANTHROPIC_URL`, `GEMINI_URL`, `XAI_URL` | 회사의 주소 | 요청을 전달하는 다른 서버. `https://api.openai.com/v1`처럼 버전까지 적습니다 |
| `AI_FALLBACK` | `true` | Claude가 안전 기준으로 답을 거절하면 Anthropic이 고른 다른 모델이 이어서 답합니다. 그 모델의 요금이 나옵니다 |
| `AI_EMBEDDINGS_KEY`, `AI_EMBEDDINGS_MODEL` | `OPENAI_API_KEY`, `text-embedding-3-small` | 임베딩의 키와 모델 |
| `AI_EMBEDDINGS_URL` | `https://api.openai.com/v1` | 임베딩 서비스의 주소. 바꾸면 키도 `AI_EMBEDDINGS_KEY`에 따로 적습니다 |

OpenAI, Gemini, Grok에는 대화를 보관하지 말라고 요청합니다(`store: false`). `claude-opus-5-6`은 Anthropic이 자료를 30일 동안 보관하는 조직에서만 쓸 수 있습니다. 보관하지 않기로 계약했다면 `AI_MODEL`에 다른 모델을 적으세요.

## 오류

연결, 요금, 형식의 문제는 `EAi`이고 `Kind`와 `Status`가 있습니다. 모델이 답을 거절하면 `EAiRefused`입니다. 잠시 바쁜 것은 세 번까지 다시 묻습니다.

[테스트](testing.md#보내지-않고-확인하기)에서는 `Ai.Fake(TCoach, [Pairs(['score', 87, 'mood', 'good', 'next_step', TData.Null])])`로 답을 정합니다. 답을 적지 않으면 `Output`에 맞는 값을 만듭니다.

## 아직 없는 것

이미지와 음성 만들기, 웹 검색 같은 서비스 쪽 도구, 도구를 쓰기 전에 사람에게 묻기는 아직 없습니다. 요청에 직접 더할 것은 고른 회사의 형식으로 `Prepare`에 씁니다.
