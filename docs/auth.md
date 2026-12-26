# 로그인과 권한

[문서 목록](README.md)

`Paravel.Auth`를 씁니다. 먼저 `key:generate` 명령으로 `.env`에 `APP_KEY`를 만듭니다. 쿠키의 암호화와 서명에 쓰는 비밀이므로 저장소에 넣지 마세요.

## 준비

사용자의 테이블에는 `email`, `password`, `remember_token`이 필요합니다. 어떤 모델이 사용자인지 알립니다.

```pascal
Str('email').Unique;
Str('password');
RememberToken;
```

```pascal
initialization
  Auth.UseModel(TUser);
```

모델에 `Model.Casts(['password', 'hashed'])`를 적으면 비밀번호는 저장할 때 해시가 됩니다([모델](models.md#값의-변환)).

### 사용자가 MongoDB에 있으면

`Paravel.MongoUsers`를 `uses`에 더하고, 컬렉션의 이름을 함께 알립니다.

```pascal
Auth.UseModel(TUser, TMongoUsers.Create('users'));
```

`TUser`의 속성은 문서의 필드이고, 키 `Id: string`은 `_id`의 24글자입니다. 속성이 없는 필드는 `User['plan']`으로 읽습니다. `Auth`의 기능과 미들웨어는 그대로 쓸 수 있습니다. 모델의 `Save`와 쿼리는 테이블이 있어야 하므로, 사용자를 더하고 고치는 일은 [`Mongo.Collection`](mongodb.md#쓰기)으로 합니다.

다른 곳에 있는 사용자는 `TUserSource`를 상속한 클래스에서 `Find`와 `Store`를 만들어 같은 자리에 적습니다.

## 로그인

```pascal
class function TLoginController.Store(Request: TRequest): TResponse;
var
  Input: TData;
begin
  Input := Request.Validate(['email', 'required|email', 'password', 'required']);
  if not Auth.Attempt(['email', Input['email'], 'password', Input['password']],
    Request.Bool('remember')) then
    raise EValidation.CreateFor('email', '이메일이나 비밀번호가 맞지 않습니다.');
  Result := RedirectIntended('/');
end;
```

| 쓰는 법 | 하는 일 |
| --- | --- |
| `Auth.User`, `Auth.Id`, `Auth.Check` | 로그인한 사용자. 없으면 `nil`, `NULL`, 거짓 |
| `Auth.Login(User)`, `Auth.Logout` | 비밀번호 없이 로그인, 로그아웃 |
| `Auth.LogoutOtherDevices(Password)` | 다른 기기의 로그인을 끝냄. 라우트에 `auth.session`이 있어야 합니다 |
| `Auth.ChangePassword(User, Password)` | 비밀번호 바꾸기 |

뷰에서는 `@auth`, `@guest`, `auth()->user()`를 씁니다.

| 미들웨어 | 통과하는 사람 |
| --- | --- |
| `auth` | 로그인한 사람. 아니면 이름이 `login`인 라우트로 보냅니다 |
| `guest` | 로그인하지 않은 사람 |
| `auth.basic` | 브라우저의 창에 이메일과 비밀번호를 적은 사람 |
| `password.confirm` | 조금 전에 비밀번호를 다시 적은 사람. 아니면 `password.confirm` 라우트로 보냅니다 |
| `verified` | 이메일 주소를 확인한 사람 |
| `can:update,post` | 매개 변수 `post`의 모델을 고칠 수 있는 사람 |

로그인 라우트에는 `throttle:5,1`처럼 횟수를 제한하는 미들웨어를 붙이세요.

구글이나 회사의 계정처럼 다른 서버의 계정으로 로그인하는 방법은 [다른 서버의 계정으로 로그인](oidc.md)에 있습니다.

## 권한

모델에 관한 권한은 정책 클래스에 모읍니다. `published` 메서드 하나가 권한 하나입니다.

```pascal
type
  TPostPolicy = class(TPolicy)
  published
    function Update(User: TUser; Post: TPost): Boolean;
  end;

initialization
  Gate.Policy(TPost, TPostPolicy);
```

```pascal
Gate.Authorize('update', [Post]);          // 안 되면 403
if Gate.Allows('update', [Post]) then ...
```

모델이 없는 권한은 `Gate.Define('see-stats', CanSeeStats)`로 정합니다. 뷰에서는 `@can('update', $post)`를 씁니다.

## 비밀번호 재설정과 주소 확인

`Paravel.Accounts`가 메일을 보냅니다([메일](mail.md)). 마이그레이션에서 `Password.CreateTable`을 부르고, 새 비밀번호를 적는 페이지의 라우트에 `password.reset`이라는 이름을 붙입니다.

```pascal
Password.SendResetLink(Request['email'].AsString);
if Password.Reset(Email, Token, NewPassword) = psReset then
  Exit(RedirectRoute('login'));
```

`SendResetLink`의 결과에 따라 다른 글을 보여 주면 누가 가입했는지 알 수 있으므로 늘 같은 글을 보여 주세요.

주소 확인은 `EmailVerification.Send(User)`로 시작합니다. 테이블에 `email_verified_at`이 있어야 하고, 이름이 `verification.verify`인 라우트가 `EmailVerification.Fulfill(Request)`를 부릅니다.

메일의 내용은 뷰 `mail/reset-password.blade.html`과 `mail/verify-email.blade.html`로 바꿉니다.

## 해시와 암호화

`Paravel.Crypto`에 있습니다.

```pascal
Text := Hash.Make('비밀번호');              // bcrypt
if Hash.Check('비밀번호', Text) then ...
Text := Crypt.Encrypt('주민번호');           // APP_KEY로 AES-256
Text := Crypt.Decrypt(Text);
```

## 다른 사이트의 요청

브라우저가 보내는 `Sec-Fetch-Site`가 같은 사이트이면 폼의 요청을 받고, 그 헤더가 없으면 `@csrf`의 토큰을 봅니다. 다른 서버가 부르는 주소는 `Route.ExceptCsrf(['stripe/*'])`로 뺍니다.

다른 사이트의 페이지가 API를 부르게 하려면 `.env`에 `CORS_ALLOWED_ORIGINS=https://app.example.com`을 적습니다. 나머지 이름은 [설정](configuration.md#다른-사이트의-요청)에 있습니다.
