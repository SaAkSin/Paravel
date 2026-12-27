# 테스트

[문서 목록](README.md)

Laravel처럼 테스트를 `tests/Unit`과 `tests/Feature`에 나누어 둡니다. 아띠 파스칼 스튜디오에서는 테스트 창이 이 폴더를 읽어 실행하고 결과를 보여 줍니다. 이 문서는 IDE 없이도 통하는 내용입니다.

| 폴더 | 시험하는 것 | 기초 클래스 |
| --- | --- | --- |
| `tests/Unit` | 클래스나 함수 하나 | `TTestCase` |
| `tests/Feature` | 라우트, 미들웨어, 뷰, 데이터베이스를 모두 거치는 요청 | `TFeatureTestCase` |

## 테스트 쓰기

유닛 하나에 클래스 하나를 둡니다. `published`에 적은 메서드가 하나씩 테스트입니다.

```pascal
unit NotesTest;

interface

uses
  Paravel.Testing;

type
  TNotesTest = class(TFeatureTestCase)
  protected
    procedure SetUp; override;
  published
    procedure TestANoteCanBeAdded;
    procedure TestANoteNeedsText;
  end;

implementation

procedure TNotesTest.SetUp;
begin
  inherited SetUp;
  RefreshDatabase;
end;

procedure TNotesTest.TestANoteCanBeAdded;
begin
  Post('/notes', ['body', 'Milk']).AssertRedirect('/').AssertSessionHasNoErrors;
  Get('/').AssertOk.AssertSee('Milk');
  AssertDatabaseHas('notes', ['body', 'Milk']);
end;

procedure TNotesTest.TestANoteNeedsText;
begin
  Post('/notes', ['body', '']).AssertRedirect.AssertSessionHasErrors(['body']);
end;

initialization
  RegisterTest(TNotesTest);
end.
```

`Unit`은 Pascal의 예약어라서 유닛 이름에 쓸 수 없습니다. 그래서 유닛 이름은 폴더 없이 `NotesTest`처럼 짓고, 두 폴더에서 서로 달라야 합니다.

값을 비교할 때는 DUnit의 이름을 씁니다. `Check`, `CheckEquals(기대한 값, 나온 값)`, `CheckNotEquals`, `CheckTrue`, `CheckFalse`, `CheckNull`, `CheckIs`, `CheckException` 등이 있고, `AssertEquals`와 `AssertTrue`도 됩니다. `Ignore('이유')`는 그 테스트를 건너뜁니다.

## 테스트 프로그램

테스트는 따로 컴파일하는 프로그램이라서 완성된 앱에는 들어가지 않습니다. 앱의 유닛과 테스트의 유닛을 모두 `uses`에 적습니다. 마이그레이션과 라우트도 있어야 합니다.

```pascal
program NotesTests;

{$APPTYPE CONSOLE}

uses
  Paravel.Testing,
  Models.Note in '..\app\models\Models.Note.pas',
  M2026_01_01_000000_create_notes_table in '..\database\migrations\M2026_01_01_000000_create_notes_table.pas',
  Controllers.Note in '..\app\controllers\Controllers.Note.pas',
  Routes.Web in '..\routes\Routes.Web.pas',
  NoteTest in 'Unit\NoteTest.pas',
  NotesTest in 'Feature\NotesTest.pas';

begin
  RunTests;
end.
```

```sh
FPCFLAGS=-gl scripts/build.sh examples/Notes/tests/NotesTests.dpr
examples/Notes/tests/bin/NotesTests
```

`-gl`이 있으면 실패한 줄의 번호까지 나옵니다. 하나라도 실패하면 프로그램이 1로 끝나므로 CI에서도 그대로 쓸 수 있습니다.

| 옵션 | 하는 일 |
| --- | --- |
| `--filter=Note` | 이름에 이 글이 있는 테스트만 실행합니다. `*`는 아무 글입니다. |
| `--stop-on-failure` | 처음 실패하면 멈춥니다. |
| `--list` | 이름만 보여 줍니다. |

## 요청

서버를 켜지 않고 프로그램 안에서 요청을 처리합니다. 테스트마다 쿠키와 세션이 비어 있는 새 브라우저로 시작하고, 폼의 CSRF 토큰은 저절로 붙습니다.

| 메서드 | 하는 일 |
| --- | --- |
| `Get`, `Post`, `Put`, `Patch`, `Delete` | 폼처럼 보냅니다. 값은 `['이름', 값, ...]`으로 적습니다. |
| `GetJson`, `PostJson`, `PutJson`, `PatchJson`, `DeleteJson` | JSON으로 보내고 받습니다. |
| `WithSession(['user', 5])` | 세션에 값을 미리 넣습니다. |
| `ActingAs(User)` | 이 사용자가 로그인한 것으로 합니다. |
| `ActingWithToken(User, ['posts:read'])` | API에 이 사용자의 [토큰](api.md#토큰)으로 요청합니다. |
| `WithHeader`, `WithCookie` | 그 테스트의 다음 요청부터 모두 붙입니다. |
| `FollowingRedirects` | 다음 요청 하나는 이동하는 곳까지 따라갑니다. |

Vite를 쓰는 페이지도 빌드 없이 시험할 수 있습니다. 매니페스트가 없으면 `@vite`는 아무것도 쓰지 않습니다.

돌아온 응답의 확인은 이어서 쓸 수 있습니다.

| 확인 | 내용 |
| --- | --- |
| `AssertOk`, `AssertCreated`, `AssertNoContent`, `AssertNotFound`, `AssertForbidden`, `AssertUnauthorized`, `AssertUnprocessable`, `AssertSuccessful`, `AssertStatus(n)` | 상태 |
| `AssertRedirect('/')` | 이동하는 곳. 주소를 비우면 이동하는지만 봅니다. |
| `AssertSee`, `AssertDontSee`, `AssertSeeInOrder` | 화면에 보이는 글 |
| `AssertSeeHtml`, `AssertDontSeeHtml` | 태그까지 그대로 |
| `AssertJsonPath('user.name', 'Kim')`, `AssertJsonCount(3)` | JSON |
| `AssertSessionHas`, `AssertSessionHasErrors(['title'])`, `AssertSessionHasNoErrors`, `AssertJsonValidationErrors(['title'])` | 세션과 입력 검사 |
| `AssertHeader` | 헤더 |

`Status`, `Content`, `Json`, `Header`로 값을 직접 읽을 수도 있고, `Dump`는 페이지를 출력합니다. 요청이 500으로 끝나면 그 예외가 실패한 이유에 함께 나옵니다.

## Livewire 컴포넌트

페이지 없이 컴포넌트만 시험합니다. 한 번 부를 때마다 브라우저처럼 요청을 하나 보내고, 확인은 마지막 요청의 결과를 봅니다.

```pascal
Livewire('todo-list', ['project', Project])
  .SetValue('newTodo', 'Milk').Call('add')
  .AssertHasNoErrors.AssertValue('newTodo', '').AssertSee('Milk');
```

| 하는 일 | 확인 |
| --- | --- |
| `SetValue('title', 'a')`, `Fill(['title', 'a', 'done', True])` | `AssertValue('tags.0', 'new')`. 모델은 키로 비교합니다 |
| `Call('remove', [5])` | `AssertSee`, `AssertDontSee`, `AssertSeeHtml`, `AssertDontSeeHtml`, `AssertSeeInOrder` |
| `Dispatch('renamed', ['title', 'b'])` | `AssertDispatched('saved')`, `AssertNotDispatched` |
| `Call('total', [1, 2]).Returned` | 액션이 스크립트에 돌려준 값 |
| `Refresh` | `AssertHasErrors(['title'])`, `AssertHasNoErrors`, `AssertRedirect('/')`, `AssertNoRedirect` |
| `Livewire('post-list?search=milk')`로 주소의 값 주기 | `AssertForbidden`, `AssertNotFound`, `AssertStatus(n)` |

`Value`와 `Html`로 직접 읽을 수도 있습니다. `ActingAs`와 `WithSession`도 통합니다. `Route.Livewire`에 붙인 미들웨어는 거치지 않으므로, 권한은 그 주소에 `Get`으로 요청해서 확인하세요. 안에 든 컴포넌트의 글은 처음 보여 줄 때만 있습니다.

## 시각

`TravelTo('2026-01-31 09:30:00')`는 시계를 그 시각에 세웁니다. `Travel(60)`은 60초 뒤로, `Travel(-60)`은 앞으로 옮기고, `FreezeTime`은 지금에 세웁니다. 세션, 캐시, 로그인, 요청 제한과 모델의 `created_at`이 모두 이 시각을 씁니다. 테스트가 끝나거나 `TravelBack`을 부르면 진짜 시각으로 돌아옵니다.

프로그램의 코드에서는 `Paravel.Support`의 `Now`, `Date`, `Time`이 이 시각을 돌려줍니다. `uses`에서 `Paravel.Support`를 `SysUtils`보다 뒤에 적으세요. `DateUtils`의 `Today`와 데이터베이스의 `now()`는 진짜 시각입니다.

## 데이터베이스

테스트는 `.env`의 데이터베이스를 쓰지 않습니다. 메모리에 만든 SQLite를 쓰고, 프로그램이 끝나면 사라집니다. 세션도 임시 폴더에 둡니다.

`SetUp`에서 `RefreshDatabase`를 부르면 처음에 마이그레이션을 실행하고, 테스트가 끝날 때마다 쓴 것을 되돌립니다. `Seed`는 시더를 실행합니다. `AssertDatabaseHas`, `AssertDatabaseMissing`, `AssertDatabaseCount`로 테이블을 확인합니다.

MySQL이나 PostgreSQL로 시험하려면 `.env.testing`에 적습니다. `RefreshDatabase`는 그 데이터베이스의 테이블을 모두 지우고 새로 만드므로 테스트에만 쓰는 것이어야 합니다. `.env`와 같은 데이터베이스를 적으면 지우지 않고 테스트가 실패합니다.

## 팩토리

그럴듯한 값이 든 모델을 만듭니다. 시더에서도 쓸 수 있습니다. `Paravel.Factory`를 씁니다.

```pascal
type
  TPostFactory = class(TFactory<TPost>)
  protected
    function Definition: TData; override;
  end;

function TPostFactory.Definition: TData;
begin
  Result := Pairs(['title', Fake.Sentence, 'user_id', TUserFactory.Create]);
end;
```

```pascal
Post := TPostFactory.Create.State(['votes', 5]).Save;
Posts := TPostFactory.Create.ForModel('user', User).SaveMany(10);
User := TUserFactory.Create.Has('posts', TPostFactory.Create, 3).Save;
```

- 값에 다른 팩토리를 적으면 필요할 때 그 모델을 먼저 만듭니다.
- `Make`는 데이터베이스에 넣지 않습니다. `Sequence`는 값을 차례로 돌려 씁니다.
- `Fake`에는 `Name`, `Email`, `Phone`, `Address`, `Sentence`, `Paragraph`, `Number`, `PastDate` 등이 있습니다. `APP_LOCALE=ko`이면 이름과 주소가 한국어입니다.

## 보내지 않고 확인하기

테스트에서는 메일을 보내지 않고, 큐의 일은 바로 실행합니다. 가짜로 바꾸면 하지 않고 적어만 둡니다. 테스트가 끝나면 원래대로 돌아옵니다.

| 준비 | 확인 |
| --- | --- |
| 필요 없음 | `AssertMailSent('TWelcome', 'kim@example.com')`, `AssertNothingMailed` |
| `Queue.Fake` | `AssertPushed(TSendReport)`, `AssertChained`, `AssertBatched('가져오기')`, `AssertNothingPushed` |
| `Notify.Fake` | `AssertNotified(User, TInvoicePaid, 'mail')`, `AssertNothingNotified` |
| `Broadcast.Fake` | `AssertBroadcast('OrderShipped', 'private-orders.5')`, `AssertNothingBroadcast` |
| `Ai.Fake(TCoach, ['잘했다.'])` | `AssertPrompted(TCoach, '*통화*')`, `AssertNothingPrompted` |
| `Event.Fake` | `AssertDispatched(TOrderShipped)` |
| `Http.Fake('api.example.com/*', Pairs(['id', 5]))` | `AssertHttpSent('*/orders', 'POST')`, `AssertNothingHttpSent` |
| `Process.Fake('git *', 'a1b2c3')` | `AssertProcessRan('git log*')`, `AssertNothingRan` |
| `Storage.Fake('s3')` | `Storage.Disk('s3').Exists('a.jpg')` |

로그인은 `AssertAuthenticated`와 `AssertGuest`로 봅니다.

## 아직 없는 것

업로드하는 파일을 시험하는 도구가 아직 없습니다. `Schema`로 테이블을 바꾸는 일은 MySQL에서 되돌려지지 않습니다.
