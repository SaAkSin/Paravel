# 모델

[문서 목록](README.md)

테이블 하나를 클래스 하나로 씁니다. `Paravel.Model`을 씁니다.

```pascal
type
  TPost = class;

  TPost = class(TModel<TPost>)
  private
    FId, FUserId: Int64;
    FTitle: string;
    FVotes: Integer;
    FCreatedAt, FUpdatedAt, FDeletedAt: TDateTime;
  protected
    class procedure Define(Model: TModelInfo); override;
  published
    property Id: Int64 read FId write FId;
    property UserId: Int64 read FUserId write FUserId;
    property Title: string read FTitle write FTitle;
    property Votes: Integer read FVotes write FVotes;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
    property DeletedAt: TDateTime read FDeletedAt write FDeletedAt;
  end;

class procedure TPost.Define(Model: TModelInfo);
begin
  Model.Fillable(['title', 'votes', 'user_id']);
  Model.BelongsTo('user', TUser);
  Model.HasMany('comments', TComment);
  Model.SoftDeletes;
end;
```

- `published` 속성이 열입니다. `UserId`는 `user_id`입니다.
- 테이블 이름은 클래스 이름에서 옵니다. `TBlogPost`는 `blog_posts`입니다. 다르면 `Model.Table('이름')`으로 정합니다.
- `Fillable`에 적은 열만 `CreateFrom`, `Fill`, `Update`로 바꿀 수 있습니다. 그래서 입력을 그대로 넘겨도 다른 열은 바뀌지 않습니다.
- `Hidden`에 적은 열은 JSON에 나오지 않습니다. `Nullable`에 적은 열은 0이나 빈 글을 `NULL`로 저장합니다.
- `created_at`과 `updated_at`은 속성이 있으면 저절로 채웁니다.

## 만들고 고치기

```pascal
Post := TPost.CreateFrom(['title', '첫 글', 'user_id', 1]);
Post.Title := '고친 제목';
Post.Save;
Post.Update(['votes', 10]);
Post.Delete;
```

`Save`는 바뀐 열만 씁니다. `FirstOrCreate`와 `UpdateOrCreate`는 찾고, 없으면 만듭니다.

## 쿼리

```pascal
Posts := TPost.Where('votes', '>', 10).WhereNotNull('title').Latest.Limit(5).Get;
for Post in Posts do
  WriteLn(Post.Title);

Post := TPost.FindOrFail(5);
Total := TPost.Where('user_id', 1).Count;
```

| 종류 | 함수 |
| --- | --- |
| 조건 | `Where`, `OrWhere`, `WhereExists`, `WhereJsonContains`, `WhereJsonLength`, `WhereIn`, `WhereNotIn`, `WhereNull`, `WhereNotNull`, `WhereBetween`, `WhereColumn`, `WhereHas`, `WhereDoesntHave`, `WhereRaw` |
| 괄호 | `WhereGroup`과 `EndGroup` |
| 순서와 개수 | `OrderBy`, `OrderByDesc`, `Latest`, `Oldest`, `InRandomOrder`, `Limit`, `Offset` |
| 묶기 | `Join`, `LeftJoin`, `GroupBy`, `Having`, `Distinct`, `Union`, `UnionAll` |
| 잠그기 | `LockForUpdate`, `SharedLock`. 트랜잭션 안에서 씁니다. SQLite에서는 아무 일도 하지 않습니다 |
| 결과 | `Get`, `First`, `FirstOrFail`, `Find`, `FindOrFail`, `Value`, `Pluck`, `Exists`, `Count`, `Sum`, `Avg`, `Min`, `Max`, `Paginate`, `CursorPaginate`, `Chunks` |
| 한꺼번에 바꾸기 | `Insert`, `InsertMany`, `InsertOrIgnore`, `Upsert`, `Update`, `Delete`, `Increment`, `Decrement` |

`First`와 `Find`는 없으면 `nil`을 돌려줍니다. `OrFail`이 붙은 함수는 404 페이지가 됩니다. 이름에 `Raw`가 있는 함수만 SQL을 받고, 나머지는 값을 SQL과 따로 보냅니다.

JSON 열의 안쪽은 `Where('options->theme', 'dark')`처럼 찾습니다. 행이 많으면 `Chunks`로 나누어 읽습니다. 한 묶음이 끝날 때마다 메모리를 비웁니다.

```pascal
for Posts in TPost.Query.Chunks(500) do
  for Post in Posts do
    Send(Post);
```

`Upsert`는 있으면 고치고 없으면 넣습니다. 둘째 목록의 열에는 유니크 인덱스가 있어야 합니다.

```pascal
TCity.Query.Upsert([Pairs(['code', 'SEL', 'name', '서울'])], ['code']);
```

## 관계

| `Define`에 적는 것 | 외래 키가 있는 곳 |
| --- | --- |
| `BelongsTo('user', TUser)` | 이 테이블의 `user_id` |
| `HasOne('profile', TProfile)`, `HasMany('comments', TComment)` | 상대 테이블의 `post_id` |
| `BelongsToMany('tags', TTag)` | 중간 테이블 `post_tag`의 `post_id`와 `tag_id` |
| `HasManyThrough('posts', TPost, TUser)`, `HasOneThrough` | 나라, 사용자, 글처럼 사이에 있는 테이블의 `country_id`와 상대의 `user_id` |
| `MorphMany('comments', TComment, 'commentable')`, `MorphOne` | 상대 테이블의 `commentable_type`과 `commentable_id` |
| `MorphTo('commentable', [TPost, TVideo])` | 이 테이블의 두 열. 어느 클래스가 될 수 있는지 적습니다 |
| `MorphToMany('tags', TTag, 'taggable')`, `MorphedByMany` | 중간 테이블 `taggables`의 `tag_id`와 두 열 |

```pascal
Posts := TPost.WithRelated(['user', 'comments']).WithCount(['comments']).Get;
User := TUser(Post.Related('user').AsObject);
Comments := TModels<TComment>.From(Post, 'comments');
Recent := TComment.RelatedTo(Post, 'comments').Latest.Get;
```

`WithRelated`는 관계를 한꺼번에 읽어 쿼리의 수를 줄입니다. 뷰에서는 `$post->user->name`처럼 씁니다. 중간 테이블은 `Attach`, `Detach`, `Sync`로 고칩니다.

관계의 일부만 찾거나 읽으려면 쿼리를 함께 넘깁니다.

```pascal
Popular := TComment.Where('votes', '>', 3);
Posts := TPost.Query.WhereHas('comments', Popular).WithRelated('comments', Popular).Get;
```

중간 테이블의 다른 열은 `Define`에 `Model.WithPivot('tags', ['sort'])`로 적습니다. 넣을 때는 `Post.Attach('tags', Tag.Id, ['sort', 1])`, 고칠 때는 `UpdatePivot`이고, 뷰에서는 `$tag->pivot->sort`입니다. `Model.PivotTimestamps('tags')`는 시각도 채웁니다.

마이그레이션의 `Morphs('commentable')`이 두 열을 만듭니다. `_type`에는 `TBlogPost`이면 `blog_post`가 들어가고, `Model.MorphName`으로 바꿀 수 있습니다.

## 값의 변환

```pascal
Model.Casts(['options', 'json', 'secret', 'encrypted', 'password', 'hashed']);
```

| 이름 | 하는 일 |
| --- | --- |
| `json` | `Post['options']['theme']`처럼 맵이나 목록으로 읽고 씁니다. 속성은 JSON 글입니다 |
| `encrypted` | 암호화해서 저장하고, 읽을 때 풉니다. `APP_KEY`가 필요합니다 |
| `hashed` | 저장할 때 비밀번호의 해시로 바꿉니다 |

속성의 형은 모두 `string`입니다.

## UUID

키의 속성을 `string`으로 하고 `Define`에 `Model.Uuids`를 적습니다. 마이그레이션에서는 `Id` 대신 `Uuid`를 씁니다. 버전 7이라서 만든 순서대로 커집니다.

## 언제나 붙는 조건

```pascal
procedure OnlyPublished(Query: TQueryCore);
begin
  Query.Where('published', True);
end;

Model.GlobalScope('published', OnlyPublished);
```

이 모델의 모든 쿼리와 관계에 붙습니다. `WithoutGlobalScopes`로 뺍니다.

## 관찰자

모델에 일어나는 일을 다른 클래스가 듣습니다. 예외를 내면 저장하지 않습니다.

```pascal
type
  TPostObserver = class(TModelObserver)
  public
    procedure Created(Model: TModel); override;
  end;

initialization
  ObserveModel(TPost, TPostObserver);
```

`Saving`, `Creating`, `Updating`, `Deleting`은 앞에, `Saved`, `Created`, `Updated`, `Deleted`, `Restored`는 뒤에 불립니다. 쿼리로 한꺼번에 바꿀 때는 불리지 않습니다.

## 소프트 삭제

`Model.SoftDeletes`가 있으면 `Delete`는 `deleted_at`만 채우고, 쿼리에는 나오지 않습니다. `WithTrashed`와 `OnlyTrashed`로 찾고, `Restore`로 되살리고, `ForceDelete`로 정말 지웁니다.

## 페이지 나누기

```pascal
Result := View('posts.index', ['posts', TPost.Latest.Paginate(15)]);
```

지금 페이지는 주소의 `?page=2`에서 읽습니다. 뷰에서는 목록처럼 돌고, 링크는 `{!! $posts->links() !!}`로 넣습니다.

아주 긴 목록에는 `CursorPaginate`가 빠릅니다. 페이지의 번호 없이 다음과 이전만 있고, 자리는 `?cursor=`에 들어 있습니다. 순서는 `OrderBy`로 정합니다.
