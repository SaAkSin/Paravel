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
- 긴 응답은 `Receive(함수)`로 오는 대로 받습니다. 함수가 `False`를 돌려주면 끝냅니다.

[테스트](testing.md#보내지-않고-확인하기)에서는 `Http.Fake`로 정말 보내지 않고 답을 정합니다.
