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
| 조건 | `Where`, `OrWhere`, `WhereIn`, `WhereNotIn`, `WhereNull`, `WhereNotNull`, `WhereBetween`, `WhereColumn`, `WhereHas`, `WhereDoesntHave`, `WhereRaw` |
| 괄호 | `WhereGroup`과 `EndGroup` |
| 순서와 개수 | `OrderBy`, `OrderByDesc`, `Latest`, `Oldest`, `InRandomOrder`, `Limit`, `Offset` |
| 묶기 | `Join`, `LeftJoin`, `GroupBy`, `Having`, `Distinct` |
| 결과 | `Get`, `First`, `FirstOrFail`, `Find`, `FindOrFail`, `Value`, `Pluck`, `Exists`, `Count`, `Sum`, `Avg`, `Min`, `Max`, `Paginate` |
| 한꺼번에 바꾸기 | `Insert`, `Update`, `Delete`, `Increment`, `Decrement` |

`First`와 `Find`는 없으면 `nil`을 돌려줍니다. `OrFail`이 붙은 함수는 404 페이지가 됩니다. 이름에 `Raw`가 있는 함수만 SQL을 받고, 나머지는 값을 SQL과 따로 보냅니다.

## 관계

| `Define`에 적는 것 | 외래 키가 있는 곳 |
| --- | --- |
| `BelongsTo('user', TUser)` | 이 테이블의 `user_id` |
| `HasOne('profile', TProfile)`, `HasMany('comments', TComment)` | 상대 테이블의 `post_id` |
| `BelongsToMany('tags', TTag)` | 중간 테이블 `post_tag`의 `post_id`와 `tag_id` |

```pascal
Posts := TPost.WithRelated(['user', 'comments']).WithCount(['comments']).Get;
User := TUser(Post.Related('user').AsObject);
Comments := TModels<TComment>.From(Post, 'comments');
Recent := TComment.RelatedTo(Post, 'comments').Latest.Get;
```

`WithRelated`는 관계를 한꺼번에 읽어 쿼리의 수를 줄입니다. 뷰에서는 `$post->user->name`처럼 씁니다. 중간 테이블은 `Attach`, `Detach`, `Sync`로 고칩니다.

## 소프트 삭제

`Model.SoftDeletes`가 있으면 `Delete`는 `deleted_at`만 채우고, 쿼리에는 나오지 않습니다. `WithTrashed`와 `OnlyTrashed`로 찾고, `Restore`로 되살리고, `ForceDelete`로 정말 지웁니다.

## 페이지 나누기

```pascal
Result := View('posts.index', ['posts', TPost.Latest.Paginate(15)]);
```

지금 페이지는 주소의 `?page=2`에서 읽습니다. 뷰에서는 목록처럼 돌고, 링크는 `{!! $posts->links() !!}`로 넣습니다.
