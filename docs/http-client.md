# 다른 서버에 요청하기

[문서 목록](README.md)

`Paravel.HttpClient`를 씁니다. libcurl이 필요합니다. macOS에는 들어 있고, Linux에서는 `apt install libcurl4`로 설치합니다. 윈도우즈에서는 [DLL](windows.md#dll)을 실행 파일 옆에 둡니다.

```pascal
Response := Http.WithToken(Token).Timeout(5).Retry(3, 200)
  .Post('https://api.example.com/orders', ['item', 5]);
Id := Response.Throw.Json('order.id').AsInteger;
```

- `Response`는 `IHttpResponse` 변수입니다. `Status`, `Successful`, `Failed`, `Body`, `Json`, `Header`로 읽습니다.
- 4xx와 5xx는 예외가 아닙니다. `Throw`를 부르면 `EHttpFailed`가 됩니다. 연결하지 못하면 `EHttpConnection`이 납니다.
- 값은 JSON으로 보냅니다. 폼으로 보내려면 `AsForm`, 파일은 `Attach`, 다른 내용은 `WithBody`를 씁니다.
- 적지 않으면 30초까지 기다립니다.
- `MaxSize(바이트)`보다 긴 응답은 끝까지 받지 않고 `EHttpConnection`을 냅니다. 믿을 수 없는 서버에 요청할 때 씁니다.
- 사설 인증 기관의 인증서를 쓰는 서버에는 `WithCertificates(파일)`로 그 기관의 PEM 파일을 알립니다. 이 요청에서는 시스템의 인증 기관을 믿지 않습니다.
- 긴 응답은 `Receive(함수)`로 오는 대로 받습니다. 함수가 `False`를 돌려주면 끝냅니다.

## 여러 요청을 한꺼번에

서로 기다릴 필요가 없는 요청은 `Http.Pool`로 함께 보냅니다. 가장 느린 요청만큼만 기다립니다.

```pascal
Answers := Http.Pool
  .Add('GET', 'https://api.example.com/orders')
  .Add('POST', 'https://api.example.com/search', Http.WithToken(Token).WithBody(Text, 'text/plain'))
  .Send;
if Answers[0].Successful then
  Orders := Answers[0].Json('data');
```

- `Answers`는 `THttpResponses` 변수이고, 답은 `Add`를 부른 순서대로 들어 있습니다.
- 연결하지 못한 요청은 예외가 아니라 `Status`가 0이고 `Failed`가 참인 답입니다. 다른 요청의 답은 그대로 있습니다. `Throw`를 부르면 까닭을 담은 `EHttpConnection`이 납니다.
- 더한 요청은 모두 동시에 나갑니다. 많으면 몇 개씩 나눠 보내세요.

## 시험

[테스트](testing.md#보내지-않고-확인하기)에서는 `Http.Fake`로 정말 보내지 않고 답을 정합니다.
