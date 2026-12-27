# 새 프로젝트 만들기

[문서 목록](README.md)

아띠 파스칼 스튜디오 없이 Free Pascal만으로 프로젝트를 만드는 방법입니다. 가장 작은 예제는 `examples/Notes`이고, 복사해서 시작해도 됩니다.

## 폴더 구조

```text
Notes/
  Notes.dpr                 프로그램 파일
  .env                      이 컴퓨터의 설정
  app/controllers/          컨트롤러
  app/models/               모델
  database/migrations/      마이그레이션
  routes/                   라우트
  resources/views/          블레이드 템플릿
  public/                   그대로 내보내는 파일(CSS, 그림)
  tests/                    테스트(tests/Unit, tests/Feature)
  storage/                  세션, 로그, 올라온 파일
```

`.pas` 파일의 위치는 정해져 있지 않습니다. `resources/views`, `public`, `storage`, `.env`는 이름이 같아야 합니다. `storage`는 필요할 때 만들어집니다. CSS와 JavaScript를 묶어 주는 Vite는 [나중에 더할 수 있습니다](assets.md).

## 프로그램 파일

`Paravel.Application`을 첫 유닛으로 적고 `Application.Run`을 부릅니다. 모델, 마이그레이션, 라우트의 유닛도 `uses`에 있어야 프로그램에 들어갑니다.

```pascal
program Notes;

{$APPTYPE CONSOLE}

uses
  Paravel.Application,
  Models.Note in 'app\models\Models.Note.pas',
  M2026_01_01_000000_create_notes_table in 'database\migrations\M2026_01_01_000000_create_notes_table.pas',
  Controllers.Note in 'app\controllers\Controllers.Note.pas',
  Routes.Web in 'routes\Routes.Web.pas';

begin
  Application.Run;
end.
```

## 컴파일

`scripts/build.sh`에 프로그램 파일을 주면 그 옆의 `bin` 폴더에 실행 파일을 만듭니다.

```sh
scripts/build.sh /path/to/Notes.dpr
```

직접 컴파일할 때는 `src`와 `vendor/arti-lnet/src`를 유닛 검색 경로에, `vendor/arti-lnet/src`를 포함 파일 경로에 더합니다. `vendor/arti-lnet`은 서브모듈이라, 폴더가 비어 있으면 `git submodule update --init`으로 받습니다.

```sh
fpc -Mdelphi -Fcutf8 -Fu/path/to/Paravel/src -Fu/path/to/Paravel/vendor/arti-lnet/src \
  -Fi/path/to/Paravel/vendor/arti-lnet/src Notes.dpr
```

아띠 파스칼 스튜디오의 명령 `arti`를 쓰면 저장소를 직접 받지 않아도 됩니다. 프로젝트 폴더에서 실행하면 Paravel의 버전을 `arti.json`과 `arti.lock`에 고정하고, 검색 경로를 `arti.cfg`에 적습니다([패키지 설치](https://github.com/SaAkSin/arti-studio/blob/main/docs/arti.md)).

```sh
arti add saaksin/paravel
fpc @arti.cfg -Mdelphi -Fcutf8 Notes.dpr
```

## 프로젝트 폴더를 찾는 순서

실행 파일은 `.env`나 `resources/views`가 있는 폴더를 프로젝트 폴더로 봅니다.

1. 환경 변수 `PARAVEL_BASE_PATH`에 적은 폴더
2. 지금 폴더
3. 실행 파일이 있는 폴더와 그 위로 세 단계까지
