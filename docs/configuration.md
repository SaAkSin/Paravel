# 설정, 명령, 배포

[문서 목록](README.md)

## 설정

프로젝트 폴더의 `.env`에서 읽습니다. 같은 이름의 환경 변수가 있으면 그것이 먼저입니다. `.env`에는 비밀번호가 들어가므로 저장소에 넣지 말고, `.env.example`을 대신 넣으세요.

| 이름 | 적지 않으면 | 뜻 |
| --- | --- | --- |
| `APP_ENV` | `production` | 개발할 때는 `local` |
| `APP_DEBUG` | `false` | 오류 페이지에 자세한 내용 표시 |
| `APP_LOCALE` | `en` | `ko`이면 입력 검사의 메시지가 한국어 |
| `APP_URL` | `http://localhost` | 요청에서 주소를 알 수 없을 때 쓰는 주소 |
| `ASSET_URL` | 없음 | CSS, JavaScript, 그림을 내보내는 다른 서버의 주소. [CSS와 JavaScript](assets.md) |
| `SERVER_HOST` | `127.0.0.1` | 받을 주소. `0.0.0.0`은 모든 주소 |
| `SERVER_PORT` | `8000` | 포트 |
| `SERVER_WORKERS` | `8` | 동시에 답하는 스레드 수 |
| `SERVER_BODY_LIMIT` | `32` | 요청 본문의 최대 크기(MB) |
| `SESSION_LIFETIME` | `120` | 세션을 두는 시간(분) |
| `SESSION_COOKIE` | `paravel_session` | 세션 쿠키의 이름 |
| `TRUSTED_PROXIES` | 없음 | `X-Forwarded-` 헤더를 믿을 프록시의 주소. 쉼표로 잇고, `*`는 모두 |
| `DB_CONNECTION` | `sqlite` | `sqlite`나 `mysql` |
| `DB_DATABASE` | `database/database.sqlite`, MySQL은 `laravel` | 파일이나 데이터베이스 이름 |
| `DB_HOST`, `DB_PORT`, `DB_SOCKET` | `127.0.0.1`, `3306`, 없음 | MySQL의 위치 |
| `DB_USERNAME`, `DB_PASSWORD` | `root`, 없음 | MySQL의 사용자 |

환경 변수로만 정하는 것은 두 가지입니다. `PARAVEL_BASE_PATH`는 프로젝트 폴더이고, `PARAVEL_LIBMYSQL`은 MySQL 클라이언트 라이브러리의 파일 이름입니다.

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
| `storage:link` | `public/storage`를 `storage/app/public`으로 연결 |
| `session:clear` | 모든 세션 지우기 |
| `vite:install` | [Vite](assets.md)에 필요한 파일 만들기 |
| `list` | 모든 명령 |

`APP_ENV`가 `production`이면 데이터베이스를 바꾸는 명령에 `--force`를 붙여야 합니다. `migrate:fresh`는 자료를 모두 지웁니다.

개발할 때 포트를 쓰고 있으면 다음 포트를 차례로 써 봅니다. `--port`로 정했거나 `production`이면 오류를 내고 멈춥니다.

프로그램의 명령은 `RegisterCommand('report', '보고서 만들기', MakeReport)`로 더합니다.

## 서버에 올리기

1. `.env`에 `APP_ENV=production`과 `APP_DEBUG=false`를 적습니다.
2. 실행 파일과 함께 `resources`, `public`을 올립니다. 뷰는 실행 파일에 들어 있지 않습니다. [Vite](assets.md)를 쓰면 올리기 전에 `npm run build`를 실행합니다. `public/hot`은 올리지 않습니다.
3. `migrate --force`를 실행합니다.
4. 서버를 systemd 같은 서비스로 등록합니다. `SIGTERM`을 받으면 끝납니다.
5. 웹서버에는 HTTPS가 없으므로 nginx 같은 프록시 뒤에 둡니다. 프록시의 주소를 `TRUSTED_PROXIES`에 적어야 `https` 주소와 방문자의 IP를 바르게 압니다.

오류는 `storage/logs/paravel.log`에 적습니다. `Log('글')`로 직접 적을 수도 있습니다.

## 아직 없는 것

로그인, PostgreSQL, 큐, 메일, 웹소켓, HTTPS
