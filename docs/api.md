# API

[문서 목록](README.md)

세션이 없는 라우트에는 `api` 미들웨어를 붙입니다. 오류도 JSON으로 답합니다.

## 토큰

휴대폰의 앱처럼 다른 프로그램이 쓰는 비밀번호입니다. `Paravel.Tokens`를 쓰고, 마이그레이션에서 `Tokens.CreateTable`을 부릅니다. 사용자의 모델은 `Auth.UseModel`로 정합니다([로그인](auth.md)).

```pascal
Text := Tokens.Make(User, 'phone', ['posts:read']);
```

이 글은 이때만 볼 수 있습니다. 테이블에는 해시만 저장합니다. 다른 프로그램은 `Authorization: Bearer` 뒤에 적어 보냅니다.

```pascal
Route.Get('/api/posts', TPostApi.Index).Middleware(['api', 'auth.token', 'abilities:posts:read']);
```

| 미들웨어 | 통과하는 요청 |
| --- | --- |
| `auth.token` | 맞는 토큰이 있거나, 브라우저로 로그인한 사람 |
| `abilities:a,b` | 토큰이 이 일을 모두 할 수 있음 |
| `ability:a,b` | 하나라도 할 수 있음 |

- 할 수 있는 일을 적지 않으면 무엇이든 할 수 있습니다. 코드에서는 `Tokens.Can('posts:read')`로 봅니다.
- `Tokens.ListOf(User)`, `Tokens.Revoke(User, Id)`, `Tokens.RevokeAll(User)`로 보여 주고 없앱니다.
- 네 번째 값이나 `API_TOKEN_EXPIRATION`으로 쓸 수 있는 시간(분)을 정합니다. 지난 토큰은 `tokens:prune` 명령이 지웁니다.

## 리소스

모델에서 무엇을 보여 줄지 정하는 클래스입니다. `Paravel.Resource`를 씁니다.

```pascal
procedure TPostResource.Build;
var
  Post: TPost;
begin
  Post := TPost(Item);
  Add('id', Post.Id);
  Add('title', Post.Title);
  AddWhen(Auth.Check, 'votes', Post.Votes);
  AddRelated('author', 'user', TUserResource);
  AddCount('comments');
end;
```

```pascal
Result := TPostResource.One(Post);
Result := TPostResource.Many(TPost.WithRelated(['user']).Paginate(20));
```

- 결과는 `data` 안에 들어가고, 페이지에는 `links`와 `meta`가 붙습니다.
- `AddRelated`는 `WithRelated`로 읽어 둔 관계만, `AddCount`는 `WithCount`로 센 것만 보여 줍니다.
- 클래스 함수 `More`는 `data` 옆에 넣을 값을, `Wrap`은 `data` 대신 쓸 이름을 돌려줍니다.

## JSON:API

`TJsonApiResource`를 이으면 [JSON:API](https://jsonapi.org) 형식이 됩니다. `Build`에는 속성을, `Relations`에는 함께 보낼 수 있는 관계를 적습니다.

```pascal
procedure TPostDocument.Relations;
begin
  AddRelation('author', 'user', TUserDocument);
end;
```

`/api/posts?include=author`는 관계를 한꺼번에 읽어 `included`에 넣고, `fields[posts]=title`은 그 속성만 보여 줍니다. 적지 않은 관계를 부르면 400으로 답합니다.
