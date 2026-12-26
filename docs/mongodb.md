# MongoDB

[문서 목록](README.md)

`Paravel.Mongo`를 쓰는 프로그램은 MongoDB의 문서를 읽고 씁니다. 표가 있는 [데이터베이스](database.md)와 따로 움직이고, 둘을 함께 쓸 수도 있습니다.

## 접속

`.env`에 적습니다.

```ini
MONGODB_URI=mongodb://127.0.0.1:27017
MONGODB_DATABASE=blog
```

`MONGODB_URI`에는 [MongoDB의 주소](https://www.mongodb.com/docs/manual/reference/connection-string/)에 적을 수 있는 것을 모두 적을 수 있습니다. 데이터베이스의 이름이 주소에 있으면 `MONGODB_DATABASE`는 필요 없습니다.

MongoDB의 C 드라이버가 있어야 합니다. 처음 쓸 때 읽습니다.

| 운영체제 | 설치 |
| --- | --- |
| macOS | `brew install mongo-c-driver` |
| Debian, Ubuntu | `libmongoc2-2`, 없는 버전에서는 `libmongoc-1.0-0`(우분투 24.04는 `libmongoc-1.0-0t64`) |
| Amazon Linux 2023처럼 패키지가 없는 리눅스 | [직접 만들기](#패키지가-없는-리눅스) |
| 윈도우즈 | `mongoc2.dll`과 `bson2.dll`을 실행 파일 옆에 |

- 리눅스에서는 실행 파일 옆의 `libmongoc2.so.2`를 먼저 찾습니다. 다른 위치는 환경 변수 `PARAVEL_LIBMONGOC`에 적습니다.
- MongoDB 9.0은 드라이버 2.5부터 모두 지원합니다. 오래된 드라이버는 [지원하는 서버의 표](https://www.mongodb.com/docs/languages/c/c-driver/current/compatibility)를 확인하세요.

### 패키지가 없는 리눅스

`scripts/build-mongoc.sh`가 드라이버의 소스를 받아 체크섬을 확인하고 폴더에 라이브러리 두 개를 만듭니다. 서버에서 실행하거나, 같은 배포판의 컨테이너에서 만들어 서버로 옮깁니다. Amazon Linux 2023에서는 이렇게 합니다.

```sh
sudo dnf install -y tar gzip gcc gcc-c++ make cmake openssl-devel
curl -fsSLO https://raw.githubusercontent.com/saaksin/paravel/main/scripts/build-mongoc.sh
sudo sh build-mongoc.sh /usr/local/lib/mongoc
echo /usr/local/lib/mongoc | sudo tee /etc/ld.so.conf.d/mongoc.conf
sudo ldconfig
```

압축(snappy, zstd), Kerberos, AWS IAM 로그인, 필드 암호화는 넣지 않습니다. 비밀번호 로그인, TLS, `mongodb+srv` 주소는 됩니다.

## 문서 찾기

문서는 맵입니다. `Doc['title']`로 읽고, 키의 순서는 저장된 그대로입니다.

```pascal
uses
  Paravel.Mongo;

Posts := Mongo.Collection('posts').Where('status', 'published').OrderBy('title').Get;

for Post in Mongo.Collection('posts').WhereIn('kind', ['news', 'notice']).Cursor do
  WriteLn(Post['title'].AsString, ' ', Post.Get('source.date').AsString);

Post := Mongo.Collection('posts').FindOrFail(Request.Param('post'));
Page := Mongo.Collection('posts').OrderByDesc('_id').Paginate(20);
```

- `Get`은 목록을, `Cursor`는 하나씩 차례로 돌려줍니다. 문서가 많으면 `Cursor`를 씁니다. `First`는 없으면 `NULL`이고, `FirstOrFail`과 `FindOrFail`은 404 페이지가 됩니다.
- 조건: `Where`, `OrWhere`, `WhereIn`, `WhereNotIn`, `WhereNull`, `WhereNotNull`, `WhereBetween`. 연산자는 `=`, `!=`, `<`, `<=`, `>`, `>=`, `like`, `regexp`와 `$size`처럼 `$`로 시작하는 MongoDB의 것입니다. `WhereNull`은 필드가 없는 문서도 찾습니다.
- `Matching`에는 MongoDB의 조건을 그대로 적습니다. **사용자의 입력을 맵으로 바꿔 넣지 마세요.** `Where('name', Value)`의 값은 맵이어도 연산자가 되지 않습니다.
- `Select`, `Limit`, `Offset`, `Value`, `Pluck`, `Count`, `Exists`는 [모델](models.md#쿼리)과 같습니다. `Options(Pairs(['maxTimeMS', 500]))`로 MongoDB의 옵션을 더합니다.
- `Aggregate`는 파이프라인을 실행합니다. 앞에 적은 조건이 첫 단계가 됩니다.

```pascal
for Row in Mongo.Collection('posts').Where('status', 'published')
  .Aggregate([ParseJson('{"$group": {"_id": "$kind", "count": {"$sum": 1}}}')]) do
  WriteLn(Row['_id'].AsString, ' ', Row['count'].AsString);
```

## 쓰기

```pascal
Id := Mongo.Collection('posts').Insert(['title', '첫 글', 'created_at', Now]);

Mongo.Collection('posts').Where('_id', Id).UpdateOne(Pairs(['title', '고친 글']));
Mongo.Collection('posts').Where('_id', Id).UpdateOne(Pairs(['$unset', Pairs(['draft', ''])]));

Mongo.Collection('settings').Where('key', 'theme').UpdateOne(Pairs(['value', 'dark']), True);
```

- 값만 적으면 그 필드를 바꾸고, `$set`이나 `$inc` 같은 연산자를 적으면 그대로 실행합니다. `Replace`는 문서를 통째로 바꿉니다.
- 마지막의 `True`는 맞는 문서가 없으면 새로 만듭니다.
- 결과의 `Matched`는 조건에 맞은 수, `Modified`는 값이 달라진 수입니다. 조건에 지금의 값을 함께 적고 `Matched`를 보면, 다른 프로그램이 먼저 바꾸었는지 알 수 있습니다.
- `FindAndUpdate`는 문서 하나를 바꾸고 바로 돌려줍니다. 여러 프로그램이 일을 나누어 가질 때 씁니다.
- `created_at`과 `updated_at`은 저절로 바뀌지 않습니다.

```pascal
Mongo.Collection('posts').CreateIndex(Pairs(['slug', 1]), Pairs(['unique', True]));

try
  Mongo.Collection('posts').Insert(['slug', 'hello']);
except
  on E: EMongo do
    if not E.IsDuplicate then raise;
end;
```

그 밖의 일은 `Mongo.Command(Pairs(['ping', 1]))`처럼 명령으로 합니다.

## 값의 형식

| MongoDB | 읽은 값 |
| --- | --- |
| 문자열, 참과 거짓, 정수, 실수, null | 같은 뜻의 값. 정수는 크기에 따라 32비트나 64비트로 씁니다 |
| 날짜 | 이 컴퓨터의 시각인 `TDateTime`. 1000분의 1초까지 남습니다 |
| 배열, 문서 | 목록, 맵. 빈 목록과 빈 맵을 구별합니다 |
| ObjectId | `AsString`이 24글자인 객체 |
| 정규식, 이진 자료, Decimal128 등 | `TBsonValue`. 다시 쓰면 원래의 바이트 그대로입니다 |

- `_id`를 `Where`나 `Find`에서 24글자의 16진수와 비교하면 ObjectId로 바꿉니다. 다른 필드와 `Matching`에서는 `ObjectId('...')`를 직접 적습니다.
- ObjectId 두 개는 `A.AsString = B.AsString`으로 비교합니다.
- `ObjectId`는 새 id를, `MongoRegex('^첫', 'i')`는 정규식을, `MongoBinary`는 이진 자료를 만듭니다. 입력으로 정규식을 만들 때는 `QuoteRegex`를 씁니다.
- ObjectId처럼 객체인 값은 요청이나 명령이 끝나면 사라집니다. 더 오래 둘 때는 `AsString`을 저장합니다.

## 테스트

`Paravel.Testing`의 테스트는 `.env`의 MongoDB를 쓰지 않습니다. 시험할 서버와 데이터베이스는 `.env.testing`에 적습니다.

## 아직 없는 것

문서를 위한 모델, 트랜잭션, 변경 스트림, GridFS가 없습니다. 캐시, 세션과 마이그레이션은 MongoDB를 쓰지 않습니다. [큐](queue.md#mongodb에-저장하기)와 [로그인](auth.md#사용자가-mongodb에-있으면)은 쓸 수 있습니다.
