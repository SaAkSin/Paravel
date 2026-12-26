# Livewire

[문서 목록](README.md)

클릭하거나 입력할 때 Pascal 코드가 실행되고 화면에서 바뀐 부분만 고쳐지는 컴포넌트입니다. JavaScript를 쓰지 않아도 됩니다. Laravel의 [Livewire](https://livewire.laravel.com)와 이름과 쓰는 법이 같습니다.

브라우저에서는 Livewire 4.4.13의 스크립트가 그대로 돌고, 서버 쪽은 Pascal로 새로 만들었습니다. 스크립트는 실행 파일에 들어 있으므로 Node.js와 Vite가 필요 없습니다. `wire:` 속성의 자세한 설명은 [Livewire 문서](https://livewire.laravel.com/docs)를 보세요.

![예제 Todos의 화면](images/todos.png)

전체 예제는 `examples/Todos`에 있습니다.

```sh
scripts/build.sh examples/Todos/Todos.dpr
cd examples/Todos
cp .env.example .env
bin/Todos migrate
bin/Todos
```

## 첫 컴포넌트

컴포넌트는 클래스 하나와 뷰 하나입니다.

```pascal
unit Livewire.Counter;

interface

uses
  Paravel.Livewire;

type
  TCounter = class(TLivewireComponent)
  private
    FCount: Integer;
    procedure Increment;
  protected
    procedure Define; override;
  published
    property Count: Integer read FCount write FCount;
  end;

implementation

procedure TCounter.Define;
begin
  Action('increment', Increment);
end;

procedure TCounter.Increment;
begin
  Inc(FCount);
end;

initialization
  RegisterLivewire('counter', TCounter);
end.
```

```html
<!-- resources/views/livewire/counter.blade.html -->
<div>
  <button wire:click="increment">+</button> {{ $count }}
</div>
```

프로그램 파일의 `uses`에 유닛을 더한 뒤, 아무 뷰에나 `<livewire:counter />`를 적습니다. 컴포넌트가 있는 페이지에는 스크립트와 스타일이 저절로 들어갑니다. 넣을 곳을 직접 정하려면 레이아웃에 `@livewireStyles`와 `@livewireScripts`를 적습니다.

- 뷰는 태그 하나로 전체를 감싸야 합니다.
- 반복문 안의 태그에는 `wire:key`를 붙입니다.
- Alpine은 Livewire 스크립트에 들어 있습니다. `app.js`에서 따로 불러오지 마세요.

## 값

`published` 속성은 브라우저도 아는 값입니다. 다음 요청까지 유지됩니다. 뷰와 `wire:model`에서는 첫 글자가 소문자입니다. `NewTitle`은 `$newTitle`과 `wire:model="newTitle"`입니다.

| 종류 | 예 |
| --- | --- |
| 숫자, 글, 참과 거짓 | `Integer`, `Int64`, `Double`, `string`, `Boolean` |
| 날짜 | `TDateTime`. 비어 있으면 Pascal에서는 0, 뷰와 입력 검사에서는 `null`입니다. 시각이 없으면 `<input type="date">`에 맞습니다. |
| 열거형 | `(Small, Large)`는 `Small`, `Large`라는 글이 됩니다. |
| 모델 | 저장된 모델. 브라우저에는 키만 가고, 요청마다 다시 읽습니다. |

목록과 맵은 속성이 될 수 없습니다. `TData` 필드를 `Bind`로 잇습니다.

```pascal
procedure TPostForm.Define;
begin
  Bind('tags', FTags);            // wire:model="tags", wire:model="tags.0"
  Locked(['ownerId']);            // 브라우저가 바꿀 수 없음
  Url('search', 'q');             // 주소에 ?q=... 로 남음
  Rules(['title', 'required|max:60']);
  Action('save', Save);
  FPerPage := 20;                 // 처음 값
end;
```

`Define`은 요청마다 실행되고, 그다음에 저장된 값이 채워집니다. 그래서 처음 값도 여기에 적습니다.

> 브라우저는 `published` 속성을 모두 볼 수 있고, `Locked`가 아니면 바꿀 수도 있습니다. 비밀은 두지 말고, 권한을 정하는 번호는 `Locked`로 막으세요. 모델은 언제나 막혀 있습니다.

## 액션

브라우저는 `Action`으로 등록한 메서드만 부를 수 있습니다. 메서드의 모양은 다섯 가지이고, 다르면 컴파일되지 않습니다.

| 메서드 | 뷰 |
| --- | --- |
| `procedure Save;` | `wire:click="save"` |
| `procedure Remove(Id: Int64);` | `wire:click="remove({{ $post->id }})"` |
| `procedure Sort(const Column: string);` | `wire:click="sort('title')"` |
| `procedure Move(const Args: TData);` | `wire:click="move(1, 2)"`. 값은 `Args.At(0)`, `Args.At(1)` |
| `function Total(const Args: TData): TData;` | 스크립트가 결과를 받습니다. `const sum = await $wire.total(1, 2)` |

`Remove(Id)`의 번호는 누구나 바꿔서 보낼 수 있습니다. 그 사람이 지워도 되는 글인지 메서드 안에서 확인하세요.

액션 안에서 쓸 수 있는 것:

| 하는 일 | 코드 |
| --- | --- |
| 처음 값으로 되돌리기 | `Reset(['title', 'search'])` |
| 다른 페이지로 가기 | `Redirect('/posts')`, `RedirectRoute('posts.show', [Id])`. 끝에 `True`를 더하면 `wire:navigate`처럼 갑니다. |
| 화면을 그대로 두기 | `SkipRender` |
| JavaScript 실행 | `Js('alert("saved")')`. 사용자가 쓴 글을 넣지 마세요. |
| 한 번 보일 메시지 | `CurrentRequest.Session.Flash('status', '저장했습니다.')`와 뷰의 `@session('status')` |

## 때에 맞춰 실행되는 메서드

| 메서드 | 때 |
| --- | --- |
| `Mount(const Params: TData)` | 처음 보일 때 한 번 |
| `Hydrate` | 그 뒤의 요청마다 |
| `Updated(const Name: string)` | 브라우저가 값을 바꾼 뒤 |
| `Render: TResponse` | 화면을 만들 때. 없으면 `livewire.<이름>` 뷰를 씁니다. |

뷰에 다른 값을 더 주려면 `Render`에 적습니다.

```pascal
function TPostList.Render: TResponse;
begin
  Result := View('livewire.post-list', ['posts',
    TPost.Where('title', 'like', '%' + FSearch + '%').Latest.Paginate(10)]);
end;
```

`Paginate`의 `{{ $posts->links() }}`는 컴포넌트 안에서 페이지를 새로 읽지 않고 넘어갑니다. 검색어가 바뀌면 `Updated`에서 `ResetPage`를 부르세요. 한 컴포넌트에는 페이지로 나눈 목록이 하나만 있을 수 있습니다.

## 입력 검사

```pascal
procedure TPostForm.Save;
begin
  TPost.CreateFrom(Validate);
  Reset(['title']);
end;

procedure TPostForm.Updated(const Name: string);
begin
  ValidateOnly(Name);
end;
```

`Validate`는 `Rules`로 검사합니다. 틀리면 그 뒤는 실행되지 않고, 뷰의 `@error('title')`에 메시지가 나옵니다. 규칙은 [입력 검사](validation.md)와 같고, 메시지는 `Messages([...])`로 바꿉니다. 직접 확인한 오류는 `AddError('title', '이미 있습니다.')`로 더합니다.

## 컴포넌트 안의 컴포넌트

```html
<livewire:todo-item :todo="$todo" wire:key="todo-{{ $todo->id }}" />
@livewire('todo-item', ['todo' => $todo], key($todo->id))
```

이름이 같은 속성에 값이 들어가고, 나머지는 `Mount`의 `Params`에 있습니다. 한 번 보인 뒤에는 부모가 바뀌어도 자식은 그대로입니다. 부모를 따라가야 하는 값은 자식의 `Define`에 `Reactive(['total'])`로 적습니다.

컴포넌트끼리는 이벤트로 알립니다.

```pascal
Dispatch('todo-added', ['id', Todo.Id]);     // 보내기
Listen('todo-added', Refresh);               // Define에서 받기
```

받는 메서드의 모양은 액션과 같습니다. 이벤트의 값은 이름으로 오므로 `TData`로 받아 `Args['id']`로 읽습니다. 브라우저의 스크립트에서는 `$wire.on('todo-added', e => ...)`로 받습니다. `DispatchTo('todo-count', ...)`는 그 이름의 컴포넌트에만, `DispatchSelf`는 자신에게만 보냅니다.

## 늦게 읽기

오래 걸리는 컴포넌트에 `lazy`를 붙이면 페이지가 먼저 나오고, 컴포넌트가 화면에 보일 때 읽습니다. `defer`는 보이지 않아도 페이지가 뜬 직후에 읽습니다. 그동안 보일 HTML은 `Placeholder`에 적습니다.

```html
<livewire:report lazy />
```

## 페이지 전체

```pascal
uses Paravel.Routing, Paravel.Livewire;

Route.Livewire('/todos', 'todo-list').Name('todos.index').Middleware(['admin']);
```

레이아웃 `layouts.app`의 `@yield('content')`에 들어갑니다. 다른 레이아웃과 제목은 `Define`의 `Layout('layouts.admin')`, `Title('할 일')`로 정합니다. `/todos/{list}`의 값은 `list`라는 속성이나 `Params['list']`에 있습니다.

컴포넌트가 있는 페이지는 브라우저에 남지 않습니다(`no-store`). 뒤로 가기를 누르면 서버에서 새로 읽습니다.

그 뒤의 요청도 페이지의 미들웨어를 다시 거칩니다. 페이지를 연 뒤 권한이 없어진 사람은 버튼도 쓸 수 없습니다. 컴포넌트의 요청은 모두 `POST /livewire/update`로 오고, 페이지의 `throttle`은 이 요청을 세지 않습니다.

## JavaScript와 함께

```html
<div x-data="{ open: @entangle('open') }">...</div>

@script
<script>
  $wire.on('saved', () => console.log($wire.title))
</script>
@endscript
```

`@persist('player')`와 `@endpersist` 사이는 `wire:navigate`로 다른 페이지에 가도 그대로 있습니다. `@teleport('body')`와 `@endteleport` 사이는 그 자리로 옮겨집니다.

## 쓰는 대로 보여 주기

액션이 끝나기 전에 글을 보냅니다. [AI](ai.md)의 답처럼 오래 걸리는 글에 씁니다.

```pascal
Stream('answer', '한 부분');
```

```html
<p wire:stream="answer">{{ $answer }}</p>
```

글은 뒤에 이어지고, 셋째 값이 `True`이면 바꿔 씁니다. 액션이 끝나면 뷰의 내용이 남으므로 전체 글을 속성에도 넣으세요. HTML은 `StreamHtml`로 보냅니다.

다른 사람이 한 일을 바로 보여 주려면 [실시간 방송](realtime.md#실시간-방송)을 듣습니다.

## 배포

브라우저에 있는 값은 서버의 키로 서명합니다. 키는 처음 쓸 때 `storage/livewire.key`에 만들어집니다. 서버가 여러 대이면 모든 서버의 `.env`에 같은 `APP_KEY`를 32자 이상으로 적으세요. 키가 바뀌면 열려 있던 페이지는 새로고침해야 합니다.

## 시험

[테스트](testing.md#livewire-컴포넌트)에서 `Livewire('todo-list')`로 컴포넌트만 시험합니다.

## 아직 없는 것

파일 올리기, 아일랜드(`@island`), 컴포넌트 태그 안의 내용(슬롯), 컴포넌트에 붙이는 `wire:model`, `@assets`, 폼 객체는 아직 없습니다.

## 스크립트 바꾸기

프레임워크를 고치는 사람만 필요합니다. Livewire의 새 버전에서 `dist/livewire.min.js`를 받아 실행하면 `src/Paravel.LivewireScript.pas`가 다시 만들어집니다. 규약이 바뀔 수 있으므로 시험과 예제를 브라우저에서 확인하세요.

```sh
scripts/livewire-script.sh livewire.min.js 4.4.13
```
