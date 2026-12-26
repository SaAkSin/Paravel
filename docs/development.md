# 소스 구성과 시험

[문서 목록](README.md)

## 구성

| 유닛 | 내용 |
| --- | --- |
| `Paravel.Application` | 프로그램의 시작점과 명령(`serve`, `migrate`, `db:seed`, `route:list` 등) |
| `Paravel.Routing` | 라우트, 그룹, 미들웨어, 라우트의 주소 |
| `Paravel.Http` | 요청과 응답 |
| `Paravel.Session` | 세션 |
| `Paravel.Auth`, `Paravel.Accounts`, `Paravel.Tokens` | 로그인과 권한, 비밀번호 재설정과 주소 확인, API 토큰 |
| `Paravel.Oidc`, `Paravel.Jwt` | 다른 서버의 계정으로 하는 로그인, 다른 서버가 서명한 토큰 |
| `Paravel.Crypto` | 해시와 암호화. SHA-256, AES, bcrypt를 직접 계산합니다. |
| `Paravel.Cors` | 다른 사이트의 요청 |
| `Paravel.Validation` | `required\|max:255` 같은 규칙으로 하는 입력 검사 |
| `Paravel.View` | 블레이드 템플릿 |
| `Paravel.Livewire` | Livewire 컴포넌트 |
| `Paravel.LivewireScript` | 브라우저에서 도는 Livewire 4의 스크립트. `scripts/livewire-script.sh`가 만듭니다. |
| `Paravel.Vite` | `@vite`와 Vite가 만든 파일의 주소 |
| `Paravel.ViteSetup` | 프로젝트에 Vite를 더하는 `vite:install` |
| `Paravel.Model` | 쿼리 빌더와 모델 |
| `Paravel.Resource` | API에 보여 줄 값과 JSON:API |
| `Paravel.Factory` | 테스트와 시더의 모델 |
| `Paravel.Cache`, `Paravel.Queue`, `Paravel.Events`, `Paravel.Schedule`, `Paravel.Logging` | 캐시와 잠금, 큐, 이벤트, 스케줄, 로그 |
| `Paravel.RateLimiter`, `Paravel.Maintenance` | 요청 제한, 점검 모드 |
| `Paravel.Notifications`, `Paravel.Broadcast` | 알림, 웹소켓으로 하는 실시간 방송 |
| `Paravel.Ai` | 언어 모델의 에이전트, 도구, 대화, 임베딩 |
| `Paravel.Mcp` | 다른 프로그램의 언어 모델이 쓰는 도구. MCP 서버 |
| `Paravel.Mail`, `Paravel.HttpClient`, `Paravel.Storage` | 메일, 다른 서버에 하는 요청, 파일 저장소 |
| `Paravel.Process` | 다른 프로그램 실행 |
| `Paravel.Lang` | 여러 언어의 글 |
| `Paravel.Database` | SQLite, MySQL, PostgreSQL 접속, 스키마, 마이그레이션, 시더 |
| `Paravel.Mongo` | MongoDB의 접속, 쿼리, BSON |
| `Paravel.MongoQueue`, `Paravel.MongoUsers` | 일을 MongoDB에 두는 큐, MongoDB에 있는 사용자의 로그인 |
| `Paravel.Server` | 웹서버, 스트림, 웹소켓 |
| `Paravel.Testing` | 프로젝트의 테스트가 쓰는 기초 클래스와 응답 확인([테스트](testing.md)) |
| `Paravel.TestRunner` | 테스트를 실행하고 결과를 터미널이나 IDE에 알려 줍니다. |
| `Paravel.LoadTest` | 부하 테스트와 클라우드 비용 계산. 명령 `load:test`([부하 테스트](load-testing.md)) |
| `Paravel.Support` | 다른 유닛이 함께 쓰는 값, 목록, 환경 변수 |
| `Paravel.Platform` | 운영체제마다 다른 일. 소켓, 파일 바꾸기와 잠금, 난수, 종료 신호, 라이브러리 읽기 |
| `Paravel.TimeZones` | 시간대의 이름. 시간대 파일이 없는 윈도우즈에서 입력 검사가 씁니다. |
| `Paravel.MySqlLib`, `Paravel.PgLib`, `Paravel.MongoLib`, `Paravel.CurlLib`, `Paravel.SslLib` | MySQL, PostgreSQL, MongoDB, libcurl, OpenSSL의 라이브러리. 처음 쓸 때 읽습니다. |

`vendor/lnet`은 네트워크 라이브러리 [lNet](https://github.com/almindor/lnet) 0.6.2에서 필요한 유닛만 가져온 것입니다. `lws2tcpip.pp`는 원래의 것에 틀린 선언이 있어 새로 썼고, `lcommon.pp`는 오류의 글을 UTF-8로 돌려줍니다. epoll, kqueue, select으로 기다리는 부분과 `Disconnect(False)`의 버그도 고쳤습니다. 고친 곳에는 `arti-studio:`로 시작하는 주석이 있고, 시험은 `tests/LnetTests.pas`에 있습니다. 윈도우즈용 `sys/lafdeventer.inc`는 lNet에 없던 것으로, 새로 썼습니다.

웹서버는 lNet 위에 새로 만들었고, 구조는 lNet의 `lhttp`를 따랐습니다. 이벤트 루프 하나가 모든 연결을 읽고, 작업 스레드가 답합니다. 루프는 리눅스에서는 epoll, macOS에서는 kqueue, 윈도우즈에서는 소켓 드라이버(AFD)에 물어보고 I/O 완료 포트(IOCP)로 답을 받아 기다립니다. AFD를 쓸 수 없는 윈도우즈에서는 `WSAPoll`을 씁니다. 그래서 느린 쿼리 하나가 다른 요청을 막지 않습니다.

## 시험

```sh
tests/run.sh
```

시험 프로그램을 빌드해서 실행하고, `examples`의 예제를 빌드해서 예제의 테스트, 마이그레이션과 라우트 목록까지 확인합니다. 결과는 `build/tests`에 남습니다.

MySQL이나 PostgreSQL에서도 시험하려면 빌드된 프로그램을 다시 실행합니다. 그 데이터베이스의 테이블은 모두 지워집니다.

```sh
TEST_DB=pgsql DB_DATABASE=paravel_test DB_USERNAME=postgres build/tests/ParavelTests build/tests/work
```

MongoDB의 시험은 `TEST_MONGODB`가 있을 때만 하고, 그 서버의 데이터베이스 `paravel_test`를 지웁니다.

```sh
TEST_MONGODB=mongodb://127.0.0.1:27017 tests/run.sh
```

윈도우즈용 시험 프로그램은 `TARGET=win64`로 빌드하고 윈도우즈에서 실행합니다. 컴파일러를 만드는 방법은 [윈도우즈](windows.md#컴파일)에 있습니다.

```sh
TARGET=win64 ARTI_WINDOWS=/path/to/windows tests/run.sh
```

다른 컴파일러를 쓰려면 환경 변수 `FPC`에 경로를, 옵션을 더하려면 `FPCFLAGS`에 적습니다.

서버 없이 요청 하나를 시험하려면 `Application.Handle('GET', '/')`을 부릅니다. 상태는 `Status`, 내용은 `Body`에 있습니다.
