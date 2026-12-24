# 데이터베이스

[문서 목록](README.md)

SQLite와 MySQL을 쓸 수 있습니다. 접속할 곳은 `.env`에 적습니다.

```ini
DB_CONNECTION=sqlite
DB_DATABASE=database/database.sqlite
```

```ini
DB_CONNECTION=mysql
DB_HOST=127.0.0.1
DB_PORT=3306
DB_DATABASE=blog
DB_USERNAME=root
DB_PASSWORD=
```

SQLite는 SQLite 라이브러리가, MySQL은 MySQL 클라이언트 라이브러리가 있어야 합니다. macOS에는 SQLite가 들어 있고, MySQL은 `brew install mysql-client@8.4`로 설치합니다. 라이브러리가 다른 위치에 있으면 환경 변수 `PARAVEL_LIBMYSQL`에 파일 이름을 정합니다.

## 마이그레이션

테이블을 만들고 바꾸는 코드입니다. 이름의 순서로 실행되므로 날짜로 시작합니다.

```pascal
procedure TCreatePostsTable.Up;
begin
  with Schema.CreateTable('posts') do
  begin
    Id;
    ForeignId('user_id').Constrained.CascadeOnDelete;
    Str('title');
    Text('body').Nullable;
    Int('votes').Default(0);
    Timestamps;
    SoftDeletes;
  end;
end;

procedure TCreatePostsTable.Down;
begin
  Schema.DropIfExists('posts');
end;

initialization
  RegisterMigration('2026_01_02_000000_create_posts_table', TCreatePostsTable);
```

- 열의 형: `Id`, `Str`, `Text`, `LongText`, `Int`, `BigInt`, `SmallInt`, `TinyInt`, `Bool`, `Decimal`, `Double`, `Date`, `Time`, `DateTime`, `Timestamp`, `Json`, `Binary`, `ForeignId`
- 열의 성질: `Nullable`, `Default`, `UseCurrent`, `Unique`, `Index`, `Primary`, `Unsigned`, `Comment`, `After`(MySQL만)
- 외래 키: `Constrained`는 `user_id`를 보고 `users`를 가리킵니다. `CascadeOnDelete`, `NullOnDelete`, `RestrictOnDelete`로 지울 때 할 일을 정합니다.

있는 테이블은 `Schema.Table`로 바꿉니다. 열의 형을 바꿀 때는 끝에 `Change`를 붙입니다. SQLite에는 열을 바꾸는 문장이 없어서 테이블을 새로 만들어 내용을 옮깁니다.

```pascal
with Schema.Table('posts') do
begin
  RenameColumn('title', 'headline');
  Int('votes').Default(1).Change;
  DropForeign('user_id');
end;
```

실행하고 되돌리는 명령은 [설정, 명령, 배포](configuration.md#명령)에 있습니다.

## 시더

처음 넣을 자료입니다. `db:seed`가 등록한 순서대로 실행합니다.

```pascal
procedure TPostSeeder.Run;
begin
  Table('users').Insert(['name', 'Kim']);
end;

initialization
  RegisterSeeder(TPostSeeder);
```

## 모델 없이 쓰기

`Table`은 [모델](models.md#쿼리)과 같은 쿼리를 모델 없이 만듭니다. 결과는 `Row['name']`으로 읽습니다.

```pascal
for Row in Table('users').Where('name', 'like', 'K%').OrderBy('name').Get do
  WriteLn(Row['name'].AsString);
```

SQL을 직접 쓸 때는 값을 물음표로 넘깁니다. 입력을 SQL에 이어 붙이지 마세요.

```pascal
Rows := DB.Select('select * from users where id = ?', [5]);
Changed := DB.Statement('update posts set votes = 0 where votes < ?', [0]);
```

## 트랜잭션

`Commit`을 부르지 않고 함수를 벗어나면 되돌립니다.

```pascal
Transaction := DB.Transaction;
TPost.CreateFrom(['title', '첫 글', 'user_id', 1]);
Transaction.Commit;
```

`Transaction`은 `ITransaction` 변수여야 합니다.
