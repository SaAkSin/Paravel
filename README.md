# Paravel
> Laravel의 구조와 이름을 따른 Object Pascal 웹 프레임워크

[![MIT 라이선스][license-image]][license]
[![Free Pascal 3.2.4][fpc-image]][fpc-url]

Laravel을 아는 사람이 라우트, 컨트롤러, 미들웨어, 모델, 마이그레이션, 블레이드 템플릿을 Pascal로 쓸 수 있습니다. 컴파일한 실행 파일 하나가 웹서버이고 명령이기도 합니다.

Free Pascal용 Mac IDE인 아띠 스튜디오의 웹 프로젝트가 이 프레임워크를 씁니다. IDE 없이 Free Pascal만으로도 쓸 수 있습니다. Laravel의 공식 프로젝트는 아닙니다.

![예제 Notes에 메모 세 개를 더한 화면](docs/images/notes.png)

## 설치

Free Pascal 3.2.4가 필요합니다. SQLite, MySQL, PostgreSQL, MongoDB 가운데 쓰려는 것의 클라이언트 라이브러리가 있어야 합니다. 메일을 SMTP로 보내거나 다른 서버에 요청하거나 S3를 쓰려면 libcurl도, 다른 서버의 계정으로 로그인하려면 OpenSSL도 필요합니다. macOS에는 SQLite와 libcurl이 들어 있습니다. 64비트 윈도우즈용 실행 파일은 macOS나 Linux에서 컴파일합니다([윈도우즈](docs/windows.md)).

저장소를 받아 예제 `Notes`를 빌드합니다.

```sh
git clone --recurse-submodules https://github.com/SaAkSin/Paravel.git
cd Paravel
scripts/build.sh examples/Notes/Notes.dpr
```

## 사용 예

예제의 폴더에서 테이블을 만들고 서버를 시작합니다.

```sh
cd examples/Notes
cp .env.example .env
bin/Notes migrate
bin/Notes
```

서버가 시작되면 주소가 나옵니다.

```text
Server running on http://127.0.0.1:8000
```

브라우저에서 이 주소를 열고 메모를 적은 뒤 **Add**를 누르면 목록에 더해집니다. `Ctrl+C`로 멈춥니다. `bin/Notes list`는 모든 명령을 보여 줍니다.

코드는 Laravel과 비슷합니다. 라우트와 쿼리는 이렇게 씁니다.

```pascal
Route.Get('/posts/{post}', TPostController.Show).Name('posts.show').WhereNumber('post');
Route.Get('/admin', TAdminController.Index).Middleware(['admin', 'throttle:60,1']);

Posts := TPost.Where('votes', '>', 10).WithRelated(['comments']).Latest.Paginate(15);
Result := View('posts.index', ['posts', Posts]);
```

뷰는 블레이드 템플릿입니다.

```html
@extends('layouts.app')
@section('content')
  @foreach ($posts as $post)
    <a href="{{ route('posts.show', $post) }}">{{ $post->title }}</a>
  @endforeach
@endsection
```

| 하고 싶은 일 | 문서 |
| --- | --- |
| 내 프로젝트를 처음부터 만들기 | [새 프로젝트 만들기](docs/getting-started.md) |
| 주소를 정하고 요청에 답하기 | [라우트와 컨트롤러](docs/routing.md), [입력 검사](docs/validation.md) |
| 로그인과 권한 | [로그인과 권한](docs/auth.md), [다른 서버의 계정으로 로그인](docs/oidc.md) |
| 화면 만들기 | [뷰](docs/views.md), [여러 언어](docs/localization.md) |
| JavaScript 없이 움직이는 화면 만들기 | [Livewire](docs/livewire.md) |
| CSS와 JavaScript를 Vite로 묶기 | [CSS와 JavaScript](docs/assets.md) |
| 자료를 저장하고 찾기 | [데이터베이스](docs/database.md), [모델](docs/models.md), [MongoDB](docs/mongodb.md) |
| 다른 프로그램에 API 내주기 | [API](docs/api.md) |
| Claude 같은 프로그램에 도구 내주기 | [MCP 서버](docs/mcp.md) |
| 파일을 두고 S3에 올리기 | [파일 저장소](docs/storage.md) |
| 메일, 뒤로 미루는 일, 정해진 시간의 일 | [메일](docs/mail.md), [큐, 이벤트, 스케줄](docs/queue.md) |
| 여러 길로 알리기, 열려 있는 페이지에 바로 보내기 | [알림](docs/notifications.md), [스트리밍과 실시간 방송](docs/realtime.md) |
| 언어 모델에게 묻기 | [AI](docs/ai.md) |
| 다른 서버의 API 쓰기, 값을 얼마 동안 두기 | [다른 서버에 요청하기](docs/http-client.md), [캐시와 잠금](docs/cache.md) |
| 다른 프로그램 실행하기 | [다른 프로그램 실행하기](docs/process.md) |
| 프로젝트의 테스트를 쓰고 실행하기 | [테스트](docs/testing.md) |
| 몇 명이 쓸 수 있고 클라우드에서 얼마가 드는지 알아보기 | [부하 테스트](docs/load-testing.md) |
| 설정을 바꾸고 서버에 올리기 | [설정, 명령, 배포](docs/configuration.md) |

_모든 문서는 [문서 목록](docs/README.md)에 있습니다._

## 개발 환경

설치에 쓴 도구만 있으면 됩니다. 시험은 프레임워크와 예제를 빌드해서 실행합니다.

```sh
tests/run.sh
```

유닛이 하는 일은 [소스 구성과 시험](docs/development.md)에 있습니다.

## 릴리스 이력

* 다음 버전
    * 추가: 답이 너무 오래 걸리거나 메모리 오류가 잇따르면 서버가 오류로 끝나서 systemd가 다시 켜게 하는 `SERVER_TIMEOUT`과 `SERVER_MEMORY_ERRORS`. 적지 않으면 전과 같습니다
* 0.6.2
    * 수정: `key:generate`와 `broadcast:key`는 같은 이름의 환경 변수가 있으면 `.env`에 쓰지 않고 알려 줌. 환경 변수가 먼저라서 새 키가 쓰이지 않았습니다
* 0.6.1
    * 고침: CSS 같은 정적 파일을 같은 연결로 이어서 받으면 파일마다 약 40ms씩 늦어지던 문제
* 0.6.0
    * 변경: lNet을 패키지 [arti-lnet](https://github.com/SaAkSin/arti-lnet)에서 가져옴. `arti`가 함께 받아 옵니다
    * 추가: 웹서버가 리눅스에서는 epoll, macOS에서는 kqueue, 윈도우즈에서는 AFD와 IOCP로 기다림
    * 수정: 윈도우즈의 짧은 파일 이름으로는 파일을 열지 않음
    * 추가: 배포판의 패키지가 없는 리눅스에서 MongoDB의 C 드라이버를 만드는 스크립트
* 0.5.0
    * 추가: 다른 서버에 여러 요청을 한꺼번에 보내는 `Http.Pool`
    * 추가: 부하 테스트와 클라우드 비용 계산 `load:test`
* 0.4.1
    * 고침: 요청이 없어도 웹서버가 CPU 코어 하나를 거의 다 쓰던 문제
* 0.4.0
    * 추가: MongoDB나 다른 곳에 있는 사용자의 로그인
    * 추가: Livewire 액션이 브라우저의 스크립트에 값을 돌려주기
    * 바뀜: `@js`로 목록이나 맵을 HTML 속성에 넣기
    * 바뀜: 페이지는 `Cache-Control: no-cache, private`로 답하고, Livewire 컴포넌트가 있는 페이지는 브라우저에 남지 않음
    * 바뀜: CSS나 JavaScript를 새로 올리면 `wire:navigate`가 페이지 전체를 다시 읽음
    * 고침: 페이지를 연 뒤에 읽는 목록도 주소의 `?page=2`를 따름
    * 고침: `Route.Livewire`의 주소에 `{key}`나 `{lazy}`라는 이름 쓰기
* 0.3.1
    * 고침: 요청이 없어도 웹서버가 CPU 코어 하나를 거의 다 쓰던 문제
* 0.3.0
    * 추가: MongoDB와 MongoDB에 저장하는 큐
    * 추가: 다른 서버의 계정으로 로그인(OpenID Connect), 서명된 토큰(JWT) 확인
    * 추가: MCP 서버. 다른 프로그램의 언어 모델이 쓰는 도구
    * 추가: HTTP 요청마다 인증 기관 파일과 응답의 최대 크기를 정하기
    * 추가: 다른 프로그램 실행하기
    * 추가: 테스트에서 시계를 멈추고 옮기기, Livewire 컴포넌트만 시험하기
* 0.2.3
    * 추가: 64비트 윈도우즈
* 0.2.1
    * 추가: 큐의 체인과 배치, 알림(메일, 데이터베이스, Slack)
    * 추가: 스트리밍 응답과 SSE, 웹소켓과 실시간 방송, Livewire의 `wire:stream`
    * 추가: AI 에이전트(GPT, Claude, Gemini, Grok), 도구, 대화, 임베딩
    * 추가: 이름 있는 요청 제한, 데이터베이스 세션, 점검 모드
* 0.2.0
    * 추가: 로그인, 정책, 해시와 암호화, 서명된 주소, CORS
    * 추가: 캐시, 큐, 이벤트, 스케줄, 메일, HTTP 클라이언트, 로그 채널
    * 추가: PostgreSQL, 접속 여러 개, 다형 관계, 값의 변환, 관찰자, 팩토리
    * 추가: 폼 요청, API 토큰과 리소스, 파일 저장소와 S3, 여러 언어
* 0.1.0
    * 추가: 라우트, 미들웨어, 세션, 입력 검사, 블레이드 템플릿
    * 추가: SQLite와 MySQL, 마이그레이션, 시더, 모델과 관계
    * 추가: 웹서버와 명령
    * 추가: Livewire 컴포넌트와 예제 Todos
    * 추가: `tests/Unit`과 `tests/Feature`의 테스트
    * 추가: Vite, `ASSET_URL`, 정적 파일의 캐시 헤더

아직 없는 것: HTTPS, Redis, 소셜 로그인

## 정보

ARTGRAMMER – [@SaAkSin](https://github.com/SaAkSin)

Copyright 2026 ARTGRAMMER. MIT 라이선스입니다. 자세한 내용은 [LICENSE](LICENSE)에 있습니다. 함께 쓰는 네트워크 라이브러리 [arti-lnet](https://github.com/SaAkSin/arti-lnet)은 LGPL이며 프로그램에 링크해도 소스를 공개할 의무가 없다는 예외가 붙어 있습니다. `src/Paravel.LivewireScript.pas`에는 [Livewire](https://github.com/livewire/livewire) 4.4.13의 스크립트가 들어 있고, 그 안의 라이브러리까지 모두 MIT 라이선스입니다. 저작권 표시는 파일의 첫머리에 있습니다. Paravel은 Livewire의 공식 프로젝트가 아닙니다.

<https://github.com/SaAkSin/Paravel>

## 기여 방법

1. 저장소를 포크합니다(<https://github.com/SaAkSin/Paravel/fork>).
2. 기능 브랜치를 만듭니다(`git checkout -b feature/foo-bar`).
3. 고친 뒤 `tests/run.sh`가 통과하는지 확인합니다. 사용법이 바뀌면 `docs`의 문서도 함께 고칩니다.
4. 커밋하고 올립니다(`git commit -am "Add foo bar"`, `git push origin feature/foo-bar`).
5. Pull Request를 만듭니다.

<!-- 배지와 링크 -->
[license-image]: https://img.shields.io/badge/license-MIT-0B5563?style=flat-square
[license]: LICENSE
[fpc-image]: https://img.shields.io/badge/Free%20Pascal-3.2.4-FFB020?style=flat-square
[fpc-url]: https://www.freepascal.org
