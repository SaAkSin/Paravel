# 라우트와 컨트롤러

[문서 목록](README.md)

라우트는 어떤 주소에 어떤 함수가 답할지 정합니다. `Paravel.Routing`과 `Paravel.Http`를 씁니다.

## 라우트

라우트를 적은 프로시저를 `RegisterRoutes`로 등록합니다. 프로그램이 시작할 때 불립니다.

```pascal
procedure WebRoutes;
begin
  Route.Get('/', TPostController.Index).Name('home');
  Route.Get('/posts/{post}', TPostController.Show).Name('posts.show').WhereNumber('post');
  Route.Post('/posts', TPostController.Store).Name('posts.store');
  Route.View('/about', 'about');
  Route.Redirect('/old', '/');
  Route.Fallback(TPostController.Missing);
end;

initialization
  RegisterRoutes(WebRoutes);
```

- 메서드마다 `Get`, `Post`, `Put`, `Patch`, `Delete`가 있습니다. `Any`는 모든 메서드, `Match`는 목록에 적은 메서드에 답합니다.
- 중괄호 안의 이름은 매개 변수입니다. `Where`는 정규식으로, `WhereNumber`는 숫자로, `WhereIn`은 정해진 값으로 제한합니다.
- 이름을 붙이면 `RouteUrl('posts.show', [5])`로 주소를 만들고, 뷰에서는 `route('posts.show', $post)`를 씁니다.
- `route:list` 명령은 모든 라우트를 보여 줍니다.

### 모델 찾기

매개 변수의 모델을 컨트롤러 앞에서 찾습니다. 없으면 404입니다.

```pascal
Route.Get('/posts/{post}', TPostController.Show).Bind('post', TPost);
Post := TPost(Request.Model('post'));
```

`{post:slug}`는 키 대신 `slug` 열로 찾습니다. `Route.Model('post', TPost)`는 모든 라우트에 정하고, `ScopeBindings`는 `/users/1/posts/5`에서 그 사용자의 글만 찾습니다.

### 서명된 주소

아무도 고칠 수 없는 주소입니다. 메일의 링크에 씁니다. `APP_KEY`가 필요합니다.

```pascal
Link := SignedUrl('invites.show', [Invite.Id], 60);   // 60분 동안
Route.Get('/invites/{invite}', ShowInvite).Name('invites.show').Middleware(['signed']);
```

### 리소스

`Route.Resource`는 흔히 쓰는 일곱 라우트를 하나씩 더합니다. 필요한 것만 적습니다.

| 함수 | 라우트 | 이름 |
| --- | --- | --- |
| `Index` | `GET /posts` | `posts.index` |
| `CreateForm` | `GET /posts/create` | `posts.create` |
| `Store` | `POST /posts` | `posts.store` |
| `Show` | `GET /posts/{post}` | `posts.show` |
| `Edit` | `GET /posts/{post}/edit` | `posts.edit` |
| `Update` | `PUT`, `PATCH /posts/{post}` | `posts.update` |
| `Delete` | `DELETE /posts/{post}` | `posts.destroy` |

```pascal
Route.Resource('posts').Index(TPostController.Index).Show(TPostController.Show);
```

### 그룹

`Route.Group`과 `Route.EndGroup` 사이의 라우트는 주소 앞부분, 이름 앞부분, 미들웨어를 함께 씁니다.

```pascal
Route.Group.Prefix('admin').Name('admin.').Middleware(['member']);
Route.Get('/posts', TPostController.Index).Name('posts');
Route.EndGroup;
```

## 컨트롤러

요청을 받아 응답을 돌려주는 함수나 `static` 클래스 함수입니다.

```pascal
class function TPostController.Show(Request: TRequest): TResponse;
begin
  Result := View('posts.show', ['post', TPost.FindOrFail(Request.Param('post'))]);
end;
```

모델과 목록, 응답은 요청이 끝날 때 저절로 해제됩니다.

## 요청

| 쓰는 법 | 결과 |
| --- | --- |
| `Request['title']`, `Request.Input('title')` | 폼, JSON, 주소에서 온 값 |
| `Request.Param('post')` | 라우트의 매개 변수 |
| `Request.All`, `Request.Only([...])`, `Request.Without([...])` | 값 여러 개 |
| `Request.Has('title')`, `Request.Filled('title')` | 보냈는지, 비어 있지 않은지 |
| `Request.Bool('agree')` | `1`, `true`, `on`, `yes`이면 참 |
| `Request.UploadedFile('photo')` | 올라온 파일. 없으면 `nil` |
| `Request.Header('Accept')`, `Request.Cookie('theme')` | 헤더와 쿠키 |
| `Request.Validate([...])` | [입력 검사](validation.md) |

S3 같은 곳에 두려면 [파일 저장소](storage.md)를 보세요. 올라온 파일은 `Store('public/photos')`로 `storage/app` 아래에 새 이름으로 저장합니다. `storage:link` 명령을 한 번 실행하면 `public`에 저장한 파일을 브라우저에서 볼 수 있습니다. `ClientName`은 브라우저가 보낸 이름이므로 파일 이름으로 쓰지 마세요.

## 응답

| 함수 | 결과 |
| --- | --- |
| `View('posts.index', ['posts', Posts])` | 뷰. 이름과 값을 번갈아 적습니다 |
| `Json(Data)` | JSON |
| `HtmlText(Text)`, `PlainText(Text)`, `NoContent` | HTML, 텍스트, 빈 응답 |
| `Redirect('/posts')`, `RedirectRoute('posts.show', [5])`, `Back` | 다른 주소로 보내기 |
| `SendFile(FileName)`, `Download(FileName, Name)` | 파일 보여 주기, 내려받기 |
| `Stream(Proc)`, `EventStream(Proc)`, `StreamDownload(Proc, Name)` | [만드는 대로 보내기](realtime.md) |
| `Abort(403)` | 오류 페이지 |

응답에는 `WithStatus`, `WithHeader`, `WithCookie`, `WithFlash`, `WithInput`, `WithErrors`를 이어 쓸 수 있습니다.

```pascal
Result := RedirectRoute('home').WithFlash('status', '저장했습니다.');
```

응답에 `Cache-Control`이 없으면 `no-cache, private`를 붙여, 브라우저가 옛 페이지를 보여 주거나 프록시가 다른 사람에게 주지 않게 합니다. 오래 두어도 되는 응답에는 `WithHeader`로 직접 적습니다.

오류 페이지를 바꾸려면 `resources/views/errors/404.blade.html`처럼 상태 번호로 뷰를 만듭니다. `$status`와 `$message`를 쓸 수 있습니다.

## 미들웨어

컨트롤러보다 먼저 실행되고, 대신 답할 수도 있습니다.

로그인에 쓰는 것은 들어 있습니다([로그인과 권한](auth.md)). 직접 만들 때는 이렇게 합니다.

```pascal
function MemberOnly(Request: TRequest; const Next: TNext): TResponse;
begin
  if not Request.Session.Has('user') then
    Exit(Redirect('/login'));
  Result := Next.Call(Request);
end;

initialization
  RegisterMiddleware('member', MemberOnly);
```

- 라우트에 `.Middleware(['member'])`로 붙입니다. `role:admin,editor`처럼 적으면 콜론 뒤의 값이 `Next.Args`에 들어갑니다.
- `Route.Global`은 모든 요청에 붙입니다. `WithoutMiddleware`는 그룹이 붙인 것을 뺍니다.
- `throttle:60,1`은 한 주소에서 1분에 60번까지만 받습니다. 요청마다 다르게 하려면 [이름 있는 제한](#요청-제한)을 씁니다.
- `api`는 세션과 CSRF 토큰을 쓰지 않고, 오류를 JSON으로 답합니다.
- JSON이라고 보낸 본문이 JSON이 아니면 핸들러 전에 400으로 답합니다. 라우트에 `RawBody`를 붙이면 핸들러가 `Request.Body`와 `Request.BodyError`를 보고 직접 답합니다.

### 요청 제한

`Paravel.RateLimiter`를 씁니다.

```pascal
function ApiLimits(Request: TRequest): TLimits;
begin
  Result := [Limit.PerMinute(60).By(Request.Ip)];
  if Request.User <> nil then
    Result := [Limit.PerMinute(600).By(Request.User.Key.AsString)];
end;

RateLimiter.Define('api', ApiLimits);
Route.Get('/posts', ListPosts).Middleware(['throttle:api']);
```

`RateLimiter.Hit`, `TooMany`, `AvailableIn`, `Clear`로 로그인 시도 같은 다른 일도 셀 수 있습니다. 서버가 여러 대이면 [횟수를 함께 적을 곳](configuration.md#서버가-여러-대일-때)을 정하세요.

## 세션

```pascal
Request.Session['user'] := User.Id;
Request.Session.Regenerate;
```

- `Pull`은 읽고 지웁니다. `Flash`는 다음 요청까지만 둡니다. `Flush`는 모두 지웁니다.
- 직접 만든 로그인에서는 `Regenerate`를 불러 세션 번호를 바꾸세요. `Auth`는 저절로 바꿉니다.
- 값은 `storage/sessions`에 있고, 브라우저에는 번호만 갑니다. `SESSION_DRIVER=database`이면 데이터베이스에 둡니다.

`GET`이 아닌 폼에는 `@csrf`가 있어야 합니다([뷰](views.md#폼)).
