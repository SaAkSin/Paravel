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

## 구조

프로젝트의 코드와 Paravel을 함께 컴파일하면 실행 파일 하나가 됩니다. 이 파일을 그냥 실행하면 웹서버이고, `migrate`나 `queue:work` 같은 이름을 붙이면 그 명령입니다. PHP-FPM처럼 요청마다 프로그램을 새로 띄우지 않고, 라우트와 읽은 뷰를 메모리에 둔 채로 요청을 계속 받습니다.

```mermaid
flowchart LR
  Browser["브라우저"] --> Proxy["nginx 같은 프록시<br>HTTPS"]
  subgraph Server["웹서버 bin/Notes: 프로세스 하나"]
    Loop["이벤트 루프<br>epoll, kqueue, IOCP<br>모든 연결을 읽고 씀"]
    Workers["작업 스레드 8개<br>라우트, 컨트롤러, 뷰"]
    Loop -- 요청 --> Workers
    Workers -- 응답 --> Loop
  end
  Proxy --> Loop
  Workers --> Data[("데이터베이스")]
  Workers --> Files[("storage<br>세션, 캐시, 로그")]
  Queue["bin/Notes queue:work<br>쓸 때만 따로 실행"] --> Data
  Schedule["bin/Notes schedule:run<br>쓸 때만 cron이 실행"] --> Data
```

- **이벤트 루프**는 스레드 하나로 모든 연결을 맡습니다. 요청이 다 오면 작업 스레드에 넘기고, 응답과 파일을 브라우저에 보냅니다. 웹소켓도 여기에서 돕니다.
- **작업 스레드**는 한 번에 요청 하나를 처리합니다. 수는 `SERVER_WORKERS`로 바꿉니다. 모두 일하고 있으면 다음 요청은 기다립니다. 스트리밍 응답은 새 스레드가 자리를 채우므로 이 수를 줄이지 않습니다.
- **데이터베이스 접속**은 스레드마다 따로 있고, 다음 요청에서 다시 씁니다.
- **큐와 스케줄**은 같은 실행 파일을 다른 명령으로 실행한 프로세스입니다. 큐는 `QUEUE_CONNECTION`을 정하지 않으면 요청 안에서 바로 실행합니다.

이벤트 루프는 운영체제의 이벤트 알림을 씁니다. 연결마다 스레드를 두거나 `select`로 모든 연결을 훑지 않습니다.

| 운영체제 | 이벤트 루프가 기다리는 방법 |
| --- | --- |
| 리눅스 | epoll |
| macOS | kqueue |
| 윈도우즈 | IOCP(I/O 완료 포트). 소켓의 상태는 소켓 드라이버 AFD에 물어봅니다. AFD를 쓸 수 없으면 `WSAPoll` |

웹서버에는 HTTPS가 없어서 공개된 서버에서는 프록시 뒤에 둡니다. 개발할 때는 브라우저가 웹서버에 바로 연결합니다.

### 서버에 놓이는 모습

아띠 스튜디오에서는 이 구조를 배치 다이어그램으로 그리고 그대로 배포합니다. 아래 그림에서는 Caddy가 HTTPS로 받은 요청을 같은 서버의 `Shop`에 넘기고, `Shop`은 다른 서버의 MySQL을 씁니다.

![아띠 스튜디오의 배치 다이어그램. 앱 서버에 Caddy와 Shop이, 데이터베이스 서버에 MySQL이 있음](docs/images/deployment.png)

**Deploy**를 누르면 리눅스용으로 컴파일해 SSH로 올리고, `migrate`를 실행한 뒤 systemd 서비스로 켭니다. 새 버전이 답하지 않으면 앞 버전으로 되돌립니다([아띠 스튜디오의 배치와 배포](https://github.com/SaAkSin/arti-studio/blob/main/docs/deployment.md)). 아띠 스튜디오 없이 올리는 방법은 [서버에 올리기](docs/configuration.md#서버에-올리기)에 있습니다.

### 요청 하나가 지나는 길

1. `public`에 있는 파일이면 그 파일로 답하고 끝납니다.
2. CORS의 사전 요청과 점검 모드를 확인합니다.
3. 주소와 메서드에 맞는 라우트를 찾습니다. 없으면 404나 405입니다.
4. `api` 라우트가 아니면 다른 사이트에서 보낸 요청(CSRF)인지 확인합니다.
5. 모든 라우트에 거는 미들웨어, 그 라우트의 미들웨어, 컨트롤러의 차례로 부릅니다.
6. 컨트롤러가 돌려준 뷰나 JSON을 응답으로 만들고, 세션과 쿠키를 저장해서 보냅니다.
7. 끝내지 않은 트랜잭션을 되돌리고, 요청에서 만든 모델을 해제합니다. 그래서 컨트롤러에서 `Free`를 부르지 않습니다.

예외가 나면 그 요청만 오류 페이지나 JSON으로 답합니다. 메모리에 있는 전역 변수는 모든 요청이 함께 쓰므로, 요청마다 다른 값은 전역 변수에 두지 않습니다.

### 프로젝트의 폴더

폴더의 이름과 하는 일은 Laravel과 같습니다.

```text
Notes/
  Notes.dpr                 프로그램 파일. 쓰는 유닛을 모두 적음
  .env                      이 컴퓨터의 설정
  app/controllers/          컨트롤러
  app/models/               모델
  database/migrations/      마이그레이션
  routes/                   라우트
  resources/views/          블레이드 템플릿
  public/                   그대로 내보내는 파일
  tests/                    테스트
  storage/                  세션, 캐시, 로그, 올라온 파일
```

Laravel처럼 폴더를 뒤져 클래스를 찾지 않습니다. 라우트와 마이그레이션 같은 유닛은 `initialization`에서 스스로 등록하고, `Notes.dpr`의 `uses`에 있어야 프로그램에 들어갑니다. `.pas` 파일은 컴파일되어 실행 파일에 들어가지만 `resources`와 `public`, `.env`는 실행할 때 읽으므로 서버에 함께 둡니다.

### 프레임워크의 유닛

`src`의 유닛은 하는 일로 나누면 이렇습니다. 필요한 것만 `uses`에 적으면 되고, `queue:work` 같은 명령도 그 유닛을 쓸 때만 생깁니다.

| 하는 일 | 유닛 `Paravel.*` |
| --- | --- |
| 시작과 명령, 웹서버 | `Application`, `Server` |
| 요청 처리 | `Routing`, `Http`, `Session`, `Validation`, `Cors`, `RateLimiter`, `Maintenance` |
| 로그인과 보안 | `Auth`, `Accounts`, `Tokens`, `Oidc`, `Jwt`, `Crypto` |
| 화면 | `View`, `Livewire`, `Vite`, `Lang` |
| 자료 | `Database`, `Model`, `Resource`, `Factory`, `Mongo` |
| 뒤에서 하는 일과 저장 | `Queue`, `Schedule`, `Events`, `Cache`, `Storage`, `Uploads`, `Logging` |
| 바깥과 주고받기 | `HttpClient`, `Mail`, `Notifications`, `Broadcast`, `Ai`, `Mcp`, `Process` |
| 시험 | `Testing`, `TestRunner`, `LoadTest` |
| 바탕 | `Support`, `Platform` |

소켓은 [arti-lnet](https://github.com/SaAkSin/arti-lnet)이 맡고, 데이터베이스와 libcurl, OpenSSL의 라이브러리는 처음 쓸 때 읽습니다. 모든 유닛의 설명은 [소스 구성과 시험](docs/development.md)에 있습니다.

## 개발 환경

설치에 쓴 도구만 있으면 됩니다. 시험은 프레임워크와 예제를 빌드해서 실행합니다.

```sh
tests/run.sh
```

유닛이 하는 일은 [소스 구성과 시험](docs/development.md)에 있습니다.

## 릴리스 이력

* 0.8.0
    * 추가: 올라온 파일을 [misihi-nano](https://github.com/SaAkSin/misihi-nano)의 모듈이 VM 안에서 검사하고, 통과한 파일만 저장하는 `Paravel.Uploads`. 방문자는 받는 중, 검사 중, 저장 중의 상태와 진행률을 물어봅니다. [파일 업로드](docs/uploads.md)
    * 추가: 올릴 수 있는 형식과 크기를 정하는 `UPLOAD_ALLOW`, `UPLOAD_BLOCK`, `UPLOAD_MAX`와 그 밖의 `UPLOAD_` 설정
    * 추가: 큰 파일을 조각으로 받아 디스크에 이어 쓰기. S3에는 나누어 보냅니다
    * 변경: 모듈을 정한 프로그램에서는 `Store`와 `PutFile`도 검사를 통과한 파일만 저장. 모듈을 정하지 않으면 전과 같습니다
* 0.7.0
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
