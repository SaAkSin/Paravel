# Paravel

Laravel의 구조와 이름을 따른 Object Pascal 웹 프레임워크입니다. 라우트, 컨트롤러, 미들웨어, 모델, 마이그레이션, 블레이드 템플릿을 Pascal로 씁니다. 컴파일한 실행 파일 하나가 웹서버이고 명령이기도 합니다.

Free Pascal용 Mac IDE인 아띠 스튜디오의 웹 프로젝트가 이 프레임워크를 씁니다. IDE 없이 Free Pascal만으로도 쓸 수 있습니다. Laravel의 공식 프로젝트는 아닙니다.

```pascal
Route.Get('/posts/{post}', TPostController.Show).Name('posts.show').WhereNumber('post');
Route.Get('/admin', TAdminController.Index).Middleware(['admin', 'throttle:60,1']);

Posts := TPost.Where('votes', '>', 10).WithRelated(['comments']).Latest.Paginate(15);
Result := View('posts.index', ['posts', Posts]);
```

```html
@extends('layouts.app')
@section('content')
  @foreach ($posts as $post)
    <a href="{{ route('posts.show', $post) }}">{{ $post->title }}</a>
  @endforeach
@endsection
```

## 시작하기

Free Pascal 3.2.4가 필요합니다. SQLite를 쓰려면 SQLite 라이브러리가, MySQL을 쓰려면 MySQL 클라이언트 라이브러리가 있어야 합니다. macOS에는 SQLite가 들어 있습니다.

```sh
scripts/build.sh examples/Notes/Notes.dpr
cd examples/Notes
cp .env.example .env
bin/Notes migrate
bin/Notes
```

브라우저에서 `http://127.0.0.1:8000`을 엽니다. `bin/Notes list`는 모든 명령을 보여 줍니다.

직접 만든 프로그램은 `src`와 `vendor/lnet`을 유닛 검색 경로(`-Fu`)에, `vendor/lnet`을 포함 파일 경로(`-Fi`)에 더하고 `-Mdelphi -Fcutf8`로 컴파일합니다. 프로그램에는 `Paravel.Application`을 첫 유닛으로 적고 `Application.Run`을 부릅니다.

## 구성

| 유닛 | 내용 |
| --- | --- |
| `Paravel.Application` | 프로그램의 시작점과 명령(`serve`, `migrate`, `db:seed`, `route:list` 등) |
| `Paravel.Routing` | 라우트, 그룹, 미들웨어, 라우트의 주소 |
| `Paravel.Http` | 요청과 응답 |
| `Paravel.Session` | 세션 |
| `Paravel.Validation` | `required\|max:255` 같은 규칙으로 하는 입력 검사 |
| `Paravel.View` | 블레이드 템플릿 |
| `Paravel.Model` | 쿼리 빌더와 모델 |
| `Paravel.Database` | SQLite와 MySQL 접속, 스키마, 마이그레이션, 시더 |
| `Paravel.Server` | 웹서버 |
| `Paravel.Support` | 다른 유닛이 함께 쓰는 값, 목록, 환경 변수 |
| `Paravel.MySqlLib` | MySQL 클라이언트 라이브러리 |

- 모델의 `published` 속성이 열입니다. 관계(`HasMany`, `BelongsTo` 등), 소프트 삭제, 트랜잭션, 페이지 나누기가 있습니다.
- 뷰는 `resources/views`의 `.blade.html` 파일이고 실행 중에 읽습니다. PHP 코드는 쓸 수 없고, 변수, 연산자와 자주 쓰는 함수만 됩니다.
- 폼은 `@csrf`가 있어야 받습니다.
- 설정은 `.env`에서 읽습니다. 프로젝트 폴더는 스스로 찾고, 환경 변수 `PARAVEL_BASE_PATH`로 정할 수도 있습니다. MySQL 라이브러리가 다른 위치에 있으면 `PARAVEL_LIBMYSQL`에 파일 이름을 정합니다.
- 웹서버에는 HTTPS가 없으므로 공개할 때는 nginx 같은 프록시 뒤에 두세요.

아직 없는 것: 로그인, PostgreSQL, 큐, 메일, 웹소켓, HTTPS

## 시험

```sh
tests/run.sh
```

## 라이선스

MIT입니다(`LICENSE`). `vendor/lnet`은 네트워크 라이브러리 [lNet](https://github.com/almindor/lnet) 0.6.2에서 필요한 유닛만 가져온 것으로, LGPL이며 프로그램에 링크해도 소스를 공개할 의무가 없다는 예외가 붙어 있습니다(`vendor/lnet/LICENSE`, `LICENSE.ADDON`).
