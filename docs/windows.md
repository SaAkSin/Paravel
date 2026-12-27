# 윈도우즈

[문서 목록](README.md)

웹 앱을 64비트 윈도우즈(x86_64) 프로그램으로 만듭니다. 컴파일은 macOS나 Linux에서 하고, 만든 `.exe`를 윈도우즈로 옮겨 실행합니다. 윈도우즈 10 1803과 Windows Server 2019 이후가 대상입니다.

자동 시험은 Wine과 윈도우즈 11에서 돌려 보았습니다. 윈도우즈 11(한국어)에서는 `storage` 시험 하나가 실패합니다. 한글 이름이 있으면 파일 목록의 순서가 다른 운영체제와 다릅니다.

## 컴파일

아띠 파스칼 스튜디오에서는 **Project > Target Platform**에서 Windows 64-bit를 고릅니다. 컴파일러는 처음 한 번 IDE가 만듭니다([윈도우즈 타겟](https://github.com/SaAkSin/arti-studio/blob/main/docs/windows.md)).

IDE 없이 하려면 아띠 파스칼 스튜디오 저장소의 `scripts/setup-windows.sh`로 컴파일러를 만들고, 그 폴더를 `ARTI_WINDOWS`에 적습니다.

```sh
/path/to/arti-studio/scripts/setup-windows.sh ~/windows-compiler
TARGET=win64 ARTI_WINDOWS=~/windows-compiler scripts/build.sh examples/Notes/Notes.dpr
```

`cthreads`와 `BaseUnix`는 윈도우즈에 없습니다. 프로젝트의 소스에서 쓰면 `{$ifdef UNIX}` 안에 적습니다.

## 실행

실행 파일을 `resources`, `public`, `lang`, `.env`와 함께 옮깁니다. 프로젝트 폴더를 찾는 순서는 [다른 운영체제와 같습니다](getting-started.md#프로젝트-폴더를-찾는-순서). 프로젝트 폴더에 두거나 그 아래의 `bin`에 두면 됩니다.

```bat
cd C:\Sites\Notes
bin\Notes.exe migrate
bin\Notes.exe
```

`Ctrl+C`를 누르거나 창을 닫으면 서버가 끝납니다.

## DLL

SQLite만 쓰면 따로 둘 것이 없습니다. 나머지는 쓸 때만 필요하고, 64비트 DLL을 실행 파일 옆에 둡니다. 함께 배포된 다른 DLL도 같이 둡니다.

| 쓰는 것 | 파일 | 환경 변수 |
| --- | --- | --- |
| SQLite | `sqlite3.dll`. 없으면 윈도우즈에 들어 있는 `winsqlite3.dll`을 씁니다 | |
| MySQL | `libmysql.dll` | `PARAVEL_LIBMYSQL` |
| PostgreSQL | `libpq.dll` | `PARAVEL_LIBPQ` |
| MongoDB | C 드라이버의 `mongoc2.dll`과 `bson2.dll` | `PARAVEL_LIBMONGOC` |
| SMTP 메일, HTTP 요청, S3, AI | [curl](https://curl.se/windows/)의 `libcurl-x64.dll` | `PARAVEL_LIBCURL` |
| [다른 서버의 계정으로 로그인](oidc.md) | OpenSSL의 `libcrypto-3-x64.dll` | `PARAVEL_LIBCRYPTO` |

- MySQL 서버 8.0과 8.4, PostgreSQL 13부터 19까지를 `Program Files`의 기본 위치에 설치했으면 그 안의 DLL을 찾습니다.
- 환경 변수에는 DLL의 전체 경로를 적습니다.
- HTTPS 인증서는 윈도우즈에 있는 것으로 확인합니다.

## 서버로 쓰기

- 실행 파일은 윈도우즈 서비스가 아닙니다. 컴퓨터가 켜질 때 시작하려면 작업 스케줄러에 등록하거나, 프로그램을 서비스로 돌려 주는 NSSM 같은 도구를 씁니다. `queue:work`도 같습니다.
- 스케줄은 작업 스케줄러가 1분마다 `schedule:run`을 실행하게 하거나 `schedule:work`를 켜 둡니다.
- HTTPS는 IIS나 nginx 같은 프록시가 맡습니다. [서버에 올리기](configuration.md#서버에-올리기)의 나머지는 같습니다.
- 실행 중인 `.exe`는 덮어쓸 수 없습니다. 새 버전을 올리기 전에 서버를 멈춥니다.

## 다른 점

- `storage:link`는 심볼릭 링크 대신 정션을 만듭니다. 관리자 권한은 필요 없지만 NTFS 디스크여야 합니다.
- `CON`이나 `NUL` 같은 장치 이름, `:`이 든 이름, 점이나 빈칸으로 끝나는 이름은 파일 저장소와 주소에서 받지 않습니다.
- 윈도우즈가 긴 이름의 파일에 붙이는 짧은 이름(`HIDDEN~1`)도 받지 않습니다. 원래 이름에 `~`가 있는 파일은 쓸 수 있습니다.
- 로그 파일의 줄은 다른 운영체제처럼 LF로 끝납니다.
