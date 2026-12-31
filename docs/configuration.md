# 설정, 명령, 배포

[문서 목록](README.md)

## 설정

프로젝트 폴더의 `.env`에서 읽습니다. 같은 이름의 환경 변수가 있으면 그것이 먼저입니다. `.env`에는 비밀번호가 들어가므로 저장소에 넣지 말고, `.env.example`을 대신 넣으세요.

| 이름 | 적지 않으면 | 뜻 |
| --- | --- | --- |
| `APP_ENV` | `production` | 개발할 때는 `local` |
| `APP_DEBUG` | `false` | 오류 페이지에 자세한 내용 표시 |
| `APP_LOCALE` | `en` | 화면과 메시지의 언어([여러 언어](localization.md)) |
| `APP_FALLBACK_LOCALE` | `en` | 글이 없을 때 쓰는 언어 |
| `APP_KEY` | 없음 | 암호화와 서명에 쓰는 비밀. `key:generate`가 만듭니다. 바꾸면 전에 암호화한 것을 읽을 수 없습니다 |
| `APP_URL` | `http://localhost` | 요청에서 주소를 알 수 없을 때 쓰는 주소 |
| `ASSET_URL` | 없음 | CSS, JavaScript, 그림을 내보내는 다른 서버의 주소. [CSS와 JavaScript](assets.md) |
| `SERVER_HOST` | `127.0.0.1` | 받을 주소. `0.0.0.0`은 모든 주소 |
| `SERVER_PORT` | `8000` | 포트 |
| `SERVER_WORKERS` | `8` | 동시에 답하는 스레드 수 |
| `SERVER_STREAMS` | `200` | 한꺼번에 열어 둘 [스트림](realtime.md)의 수 |
| `SERVER_TIMEOUT` | `0` | 요청 하나에 답할 최대 시간(초). `0`은 제한 없음. [멈춘 서버 다시 켜기](#멈춘-서버-다시-켜기) |
| `SERVER_MEMORY_ERRORS` | `0` | 메모리 오류가 잇따라 이만큼 나면 서버를 끝냅니다. `0`은 끝내지 않음 |
| `SERVER_BODY_LIMIT` | `32` | 요청 본문의 최대 크기(MB) |
| `SESSION_DRIVER` | `file` | `database`는 데이터베이스에 둡니다. [여러 서버](#서버가-여러-대일-때)에 필요합니다 |
| `SESSION_LIFETIME` | `120` | 세션을 두는 시간(분) |
| `SESSION_COOKIE` | `paravel_session` | 세션 쿠키의 이름 |
| `CSRF_ORIGIN_ONLY`, `CSRF_ALLOW_SAME_SITE` | `false`, `false` | 토큰 대신 브라우저가 알려 주는 출처만 보기, 같은 사이트의 다른 하위 도메인도 허락하기 |
| `TRUSTED_PROXIES` | 없음 | `X-Forwarded-` 헤더를 믿을 프록시의 주소. 쉼표로 잇고, `*`는 모두 |
| `DB_CONNECTION` | `sqlite` | `sqlite`, `mysql`, `pgsql` |
| `DB_DATABASE` | `database/database.sqlite`, 나머지는 `laravel` | 파일이나 데이터베이스 이름 |
| `DB_HOST`, `DB_PORT`, `DB_SOCKET` | `127.0.0.1`, `3306`이나 `5432`, 없음 | 서버의 위치 |
| `DB_USERNAME`, `DB_PASSWORD` | `root`나 `postgres`, 없음 | 서버의 사용자 |
| `MONGODB_URI`, `MONGODB_DATABASE` | 없음, 주소에 있는 것 | [MongoDB](mongodb.md#접속) |
| `BCRYPT_ROUNDS` | `12` | 비밀번호 해시에 들이는 시간. 하나 늘리면 두 배 |
| `AUTH_PASSWORD_TIMEOUT` | `10800` | `password.confirm`이 다시 묻기까지의 시간(초) |
| `AUTH_PASSWORD_RESET_EXPIRE`, `AUTH_VERIFICATION_EXPIRE` | `60`, `60` | 메일의 링크를 쓸 수 있는 시간(분) |
| `API_TOKEN_EXPIRATION`, `API_TOKEN_PREFIX` | 끝없이, 없음 | [토큰](api.md#토큰)의 시간(분)과 첫머리 |
| `CACHE_STORE`, `CACHE_PATH` | `file`, `storage/cache` | [캐시](cache.md) |
| `THROTTLE_STORE` | `CACHE_STORE`가 `database`이면 그것, 아니면 `memory` | `throttle`이 횟수를 적는 캐시 |
| `QUEUE_CONNECTION` | `sync` | [큐](queue.md). `database`와 `mongodb`는 `queue:work`가 실행 |
| `DB_QUEUE_RETRY_AFTER` | `90` | 끝나지 않은 일을 다른 프로그램이 가져가는 시간(초). `Timeout`보다 길어야 합니다 |
| `UPLOAD_ALLOW`, `UPLOAD_BLOCK` | `default`, 빈 값 | 올릴 수 있는 파일의 형식과 막을 형식. [파일 업로드](uploads.md) |
| `UPLOAD_MAX`, `UPLOAD_PIXELS` | `1024`, `100` | 올릴 수 있는 파일의 크기(MB)와 사진의 화소(백만). `UPLOAD_MAX=0`은 제한 없음 |
| `UPLOAD_PART`, `UPLOAD_PATH`, `UPLOAD_WORKERS` | `8`, `storage/uploads`, `2` | 조각의 크기(MB), 파일을 잠시 두는 폴더, 동시에 검사할 파일의 수 |
| `FILESYSTEM_DISK` | `local` | [파일 저장소](storage.md) |
| `LOG_CHANNEL` | `single` | `single`, `daily`, `stderr`, `null`. 쉼표로 이을 수 있음 |
| `LOG_LEVEL`, `LOG_DAILY_DAYS` | `debug`, `14` | 적을 가장 낮은 단계, `daily`가 두는 날 수 |

메일의 이름은 [메일](mail.md#보내는-곳)에, S3의 이름은 [파일 저장소](storage.md#s3)에, `BROADCAST_`로 시작하는 이름은 [실시간 방송](realtime.md#설정)에, `SLACK_`은 [알림](notifications.md#길)에, `OIDC_`는 [다른 서버의 계정으로 로그인](oidc.md#설정)에, `AI_`는 [AI](ai.md#설정)에 있습니다.

환경 변수로만 정하는 것도 있습니다. `PARAVEL_BASE_PATH`는 프로젝트 폴더이고, `PARAVEL_LIBMYSQL`, `PARAVEL_LIBPQ`, `PARAVEL_LIBMONGOC`, `PARAVEL_LIBCURL`, `PARAVEL_LIBCRYPTO`는 MySQL, PostgreSQL, MongoDB, libcurl, OpenSSL의 라이브러리 파일입니다. 윈도우즈에서는 [DLL](windows.md#dll)의 경로입니다.

### 다른 사이트의 요청

다른 주소의 페이지가 API를 부를 수 있게 합니다.

| 이름 | 적지 않으면 | 뜻 |
| --- | --- | --- |
| `CORS_ALLOWED_ORIGINS` | 없음 | `https://app.example.com`. 쉼표로 잇고, `*`는 모두 |
| `CORS_PATHS` | `api/*` | 허락할 주소 |
| `CORS_ALLOWED_METHODS`, `CORS_ALLOWED_HEADERS` | `*`, `*` | 허락할 메서드와 헤더 |
| `CORS_EXPOSED_HEADERS`, `CORS_MAX_AGE` | 없음, `0` | 스크립트가 읽을 헤더, 브라우저가 기억할 시간(초) |
| `CORS_SUPPORTS_CREDENTIALS` | `false` | 쿠키를 함께 받을지 |

## 명령

실행 파일에 명령을 붙입니다. 명령이 없으면 `serve`입니다.

| 명령 | 하는 일 |
| --- | --- |
| `serve --host=127.0.0.1 --port=8000` | 웹서버 시작 |
| `migrate --seed` | 실행하지 않은 마이그레이션 실행. `--seed`는 시더까지 |
| `migrate:rollback --step=1` | 마지막에 함께 실행한 마이그레이션 되돌리기. `--step`은 개수 |
| `migrate:fresh --seed` | 모든 테이블을 지우고 처음부터 실행 |
| `migrate:status` | 마이그레이션의 실행 여부 |
| `db:seed` | 시더 실행 |
| `route:list --json` | 모든 라우트 |
| `key:generate --show` | `.env`에 새 `APP_KEY` 쓰기. `--show`는 보여 주기만. 환경 변수에 `APP_KEY`가 있으면 쓰지 않고 알려 줍니다 |
| `down --secret=비밀 --retry=60`, `up` | [점검 모드](#점검-모드) 시작과 끝 |
| `storage:link` | `public/storage`를 `storage/app/public`으로 연결 |
| `session:clear` | 모든 세션 지우기 |
| `vite:install` | [Vite](assets.md)에 필요한 파일 만들기 |
| `load:test --users=32 --month=1000000` | [부하 테스트](load-testing.md)와 클라우드 비용 계산 |
| `list` | 모든 명령 |

다음 명령은 프로그램이 그 유닛을 쓸 때만 있습니다.

| 명령 | 하는 일 |
| --- | --- |
| `queue:work --queue=default --tries=1 --timeout=60` | [큐](queue.md)의 일을 계속 하기 |
| `queue:failed`, `queue:retry`, `queue:forget` | 실패한 일 보기, 다시 하기, 지우기 |
| `queue:prune-batches --hours=24` | 끝난 지 오래된 배치 지우기 |
| `queue:clear`, `queue:restart` | 기다리는 일 지우기, 일하는 프로그램 끝내기 |
| `queue:work --connection=mongodb` | `QUEUE_CONNECTION`과 다른 곳의 일. `queue:failed`, `queue:retry`, `queue:forget`, `queue:clear`도 받습니다 |
| `schedule:run`, `schedule:work`, `schedule:list` | 정해진 시간의 일 |
| `cache:clear`, `cache:prune` | 캐시를 모두, 또는 지난 것만 지우기 |
| `tokens:prune --hours=24` | 지난 토큰 지우기 |
| `mcp:start 이름` | [MCP](mcp.md#표준-입출력으로-답하기) 서버로 표준 입출력에 답하기 |
| `broadcast:key` | `.env`에 [실시간 방송](realtime.md#실시간-방송)의 키 쓰기. 환경 변수에 있으면 쓰지 않고 알려 줍니다 |

`APP_ENV`가 `production`이면 데이터베이스를 바꾸는 명령에 `--force`를 붙여야 합니다. `migrate:fresh`는 자료를 모두 지웁니다.

개발할 때 포트를 쓰고 있으면 다음 포트를 차례로 써 봅니다. `--port`로 정했거나 `production`이면 오류를 내고 멈춥니다.

프로그램의 명령은 `RegisterCommand('report', '보고서 만들기', MakeReport)`로 더합니다.

## 서버에 올리기

1. `.env`에 `APP_ENV=production`과 `APP_DEBUG=false`를 적습니다.
2. 실행 파일과 함께 `resources`, `public`, `lang`을 올립니다. 뷰는 실행 파일에 들어 있지 않습니다. [Vite](assets.md)를 쓰면 올리기 전에 `npm run build`를 실행합니다. `public/hot`은 올리지 않습니다.
3. `migrate --force`를 실행합니다.
4. 서버를 systemd 같은 서비스로 등록합니다. `SIGTERM`을 받으면 끝납니다.
5. 웹서버에는 HTTPS가 없으므로 nginx 같은 프록시 뒤에 둡니다. 프록시의 주소를 `TRUSTED_PROXIES`에 적어야 `https` 주소와 방문자의 IP를 바르게 압니다.

윈도우즈 서버에 올리는 방법은 [윈도우즈](windows.md#서버로-쓰기)에 있습니다.

큐를 쓰면 `queue:work`도 서비스로 등록하고, 스케줄을 쓰면 cron에 `schedule:run`을 적습니다([큐, 이벤트, 스케줄](queue.md)).

### 멈춘 서버 다시 켜기

프로세스가 죽으면 systemd가 다시 켭니다. 하지만 죽지 않고 답만 못 하는 서버는 그대로 둡니다. 다음 두 설정은 그런 서버가 스스로 오류로 끝나게 합니다. 다시 켜 줄 것이 있을 때만 쓰세요. systemd 서비스에는 `Restart=on-failure`나 `Restart=always`가 있어야 하고, `RestartSec=0.2`처럼 짧게 적으면 비는 시간이 줄어듭니다. 이때 `[Unit]`에 `StartLimitIntervalSec=0`도 적어야 여러 번 끝난 뒤에 포기하지 않습니다.

- `SERVER_TIMEOUT=60`: 60초 안에 답하지 못한 요청이 있으면 `GET /reports takes more than 60 seconds`처럼 로그에 적고 서버를 끝냅니다. 멈춘 스레드 하나만 안전하게 끝낼 수는 없기 때문입니다. 다른 요청은 10초까지 마저 답합니다. 이미 보내기 시작한 [스트림](realtime.md)과 웹소켓은 시간을 재지 않습니다. 오래 걸리는 일은 [큐](queue.md)로 옮기거나 스트림으로 보내세요.
- `SERVER_MEMORY_ERRORS=5`: `EAccessViolation` 같은 메모리 오류가 다섯 번 잇따르고 그사이에 제대로 답한 페이지가 없으면 서버를 끝냅니다. 한 페이지의 실수로 가끔 나는 오류는 그 요청만 500이 됩니다.

서버가 끝나면 웹소켓이 끊기고, `memory` 캐시와 메모리에 세던 `throttle` 횟수가 지워집니다. 개발할 때는 켜지 마세요. 중단점에서 멈춘 시간도 답하는 시간으로 셉니다.

### 점검 모드

`down`을 실행하면 `up`을 실행할 때까지 모든 요청에 503으로 답합니다. `--secret=비밀`을 붙이면 `/비밀`을 연 브라우저만 평소처럼 씁니다. `--with-secret`은 비밀을 만들어 보여 줍니다. `--except=api/*`는 그 주소를 그대로 둡니다. 페이지는 `resources/views/errors/503.blade.html`로 바꿉니다.

그동안 `queue:work`는 기다리고 스케줄은 쉽니다. 그래도 해야 하는 일은 `queue:work --force`와 `EvenInMaintenanceMode`로 합니다. 서버마다 따로 실행해야 합니다.

### 서버가 여러 대일 때

- `CACHE_STORE=database`를 적고 마이그레이션에서 `Cache.CreateTables`를 부릅니다. `throttle`도 함께 셉니다.
- `SESSION_DRIVER=database`를 적고 `TSession.CreateTable`을 부릅니다.
- 모든 서버의 `APP_KEY`가 같아야 합니다.
- 실시간 방송을 쓰면 `BROADCAST_SERVERS`에 모든 서버의 주소를 적습니다.

## 로그

오류는 `storage/logs/paravel.log`에 적습니다. `Paravel.Logging`으로 직접 적을 수도 있습니다.

```pascal
Logger.Info('주문을 보냈습니다.', ['order', Order.Id]);
```

단계는 `Debug`, `Info`, `Notice`, `Warning`, `Error`, `Critical`입니다. `Logger.Share`로 넣은 값은 그 요청의 모든 줄에 붙습니다.

## 아직 없는 것

HTTPS, Redis, 소셜 로그인
