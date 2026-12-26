# 다른 서버의 계정으로 로그인

[문서 목록](README.md)

`Paravel.Oidc`는 OpenID Connect를 지원하는 서버(발급자)의 계정으로 로그인하게 합니다. 인가 코드 방식에 PKCE, `state`, `nonce`를 함께 씁니다.

[libcurl](http-client.md)과 OpenSSL의 libcrypto(1.1이나 3)가 필요합니다. Linux에서는 보통 libcurl과 함께 설치되어 있습니다. macOS에서는 `brew install openssl@3`으로 설치하고, 윈도우즈에서는 [DLL](windows.md#dll)을 실행 파일 옆에 둡니다.

## 설정

발급자에 이 프로그램을 등록하고 받은 값을 `.env`에 적습니다.

```sh
OIDC_ISSUER=https://id.example.com
OIDC_CLIENT_ID=my-app
OIDC_CLIENT_SECRET=비밀
OIDC_REDIRECT_URI=https://app.example.com/auth/callback
```

| 이름 | 적지 않으면 | 뜻 |
| --- | --- | --- |
| `OIDC_ISSUER` | 없음 | 발급자의 주소. 발급자가 알리는 이름과 글자까지 같아야 하고, `https`만 됩니다 |
| `OIDC_CLIENT_ID`, `OIDC_CLIENT_SECRET` | 없음 | 발급자가 이 프로그램을 알아보는 이름과 비밀 |
| `OIDC_REDIRECT_URI` | 없음 | 로그인한 뒤 돌아올 이 사이트의 주소. 발급자에 등록한 것과 같아야 합니다 |
| `OIDC_SCOPES` | `openid profile email` | 받을 정보. 빈칸으로 잇습니다 |
| `OIDC_POST_LOGOUT_REDIRECT_URI` | 없음 | 발급자에서 로그아웃한 뒤 돌아올 주소 |
| `OIDC_ALLOWED_ALGS` | `RS256` | 받을 서명 방식. `RS256`, `RS384`, `RS512`를 쉼표로 잇습니다 |
| `OIDC_CLOCK_SKEW` | `30` | 두 서버의 시계가 다를 수 있는 시간(초) |
| `OIDC_FLOW_TTL` | `600` | 로그인을 시작하고 돌아오기까지의 시간(초) |
| `OIDC_HTTP_TIMEOUT` | `5` | 발급자의 답을 기다리는 시간(초) |
| `OIDC_METADATA_CACHE` | `600` | 발급자의 주소와 키를 [캐시](cache.md)에 두는 시간(초). `0`이면 두지 않습니다 |
| `OIDC_CA_FILE` | 없음 | 발급자의 인증서를 확인할 인증 기관의 PEM 파일. 적으면 시스템의 것은 믿지 않습니다 |

## 로그인

라우트 두 개가 필요합니다. 하나는 발급자로 보내고, 하나는 돌아온 브라우저를 받습니다.

```pascal
function LogIn(Request: TRequest): TResponse;
begin
  Result := Redirect(Oidc.Start(Request, Request.Query['return'].AsString));
end;

function Callback(Request: TRequest): TResponse;
var
  Login: TOidcLogin;
begin
  try
    Login := Oidc.Finish(Request);
  except
    on E: EOidc do
    begin
      Logger.Warning(E.Message);
      Exit(Redirect('/').WithFlash('error', '로그인하지 못했습니다.'));
    end;
  end;
  Auth.Login(FindOrMake(Login.Claims));
  Request.Session['id_token'] := Login.IdToken;
  Result := Redirect(Login.ReturnTo);
end;
```

- `Login.Claims`는 확인을 마친 ID 토큰의 내용입니다. 사용자는 바뀌지 않는 `sub`로 찾으세요. 이메일은 바뀔 수 있고, `email_verified`가 참일 때만 믿을 수 있습니다.
- `Start`에 적은 주소는 `ReturnTo`로 돌아옵니다. 다른 사이트의 주소는 `/`로 바뀝니다.
- 액세스 토큰과 갱신 토큰은 읽지 않습니다.

실패하면 `EOidc`가 납니다. `Reason`이 까닭을 알려 주고, `ReturnTo`에는 다시 시도할 때 쓸 주소가 있습니다. 메시지는 로그에 적을 것이고, 토큰이나 비밀은 들어 있지 않습니다.

| `Reason` | 까닭 |
| --- | --- |
| `orNotConfigured` | `.env`에 빠지거나 잘못된 것이 있음 |
| `orUnavailable` | 발급자가 답하지 않거나 답이 잘못됨. 나중에 다시 하면 될 수 있음 |
| `orCancelled` | 사용자가 그만두었거나 발급자가 거절함 |
| `orRejected` | 다른 브라우저의 답이거나, 너무 늦었거나, 서명과 내용이 맞지 않음 |

## 로그아웃

이 사이트에서 로그아웃한 뒤 발급자에서도 로그아웃하게 보냅니다. 발급자가 지원하지 않거나 답하지 않으면 `LogoutUrl`은 빈 글입니다.

```pascal
Target := Oidc.LogoutUrl(Request.Session['id_token'].AsString);
Auth.Logout;
if Target = '' then
  Target := '/';
Result := Redirect(Target);
```

## 서명된 토큰 확인하기

`Paravel.Jwt`로 다른 서버가 서명한 토큰을 직접 확인할 수 있습니다. `Keys`는 그 서버의 `jwks_uri`에 있는 JSON입니다.

```pascal
Claims := Jwt.Decode(Token, Keys, ['RS256'], 30);
```

서명과 시간(`exp`, `nbf`, `iat`)이 맞지 않으면 `EJwt`가 납니다. 누가 누구에게 준 토큰인지(`iss`, `aud`)는 프로그램이 확인해야 합니다. 서명이 없는 토큰과 비밀로 서명한 토큰(`HS256`)은 받지 않습니다.
