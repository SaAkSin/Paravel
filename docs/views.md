# 뷰

[문서 목록](README.md)

뷰는 `resources/views`의 `.blade.html` 파일입니다. 이름의 점은 폴더를 뜻해서 `posts.index`는 `posts/index.blade.html`입니다. 서버가 실행 중에 읽으므로, 고친 뒤 브라우저를 새로 고치면 됩니다.

PHP 코드는 쓸 수 없습니다. 변수, 연산자, 아래에 있는 함수만 됩니다.

## 출력과 조건

```html
{{-- 주석 --}}
<h1>{{ $post->title }}</h1>
<p>{{ $post->summary ?? '요약 없음' }}</p>

@if ($post->votes > 100)
  <strong>인기 글</strong>
@elseif ($post->votes > 0)
  {{ $post->votes }}표
@else
  아직 표가 없습니다.
@endif

@forelse ($comments as $comment)
  <p>{{ $loop->iteration }}. {{ $comment->body }}</p>
@empty
  <p>댓글이 없습니다.</p>
@endforelse
```

`{{ }}`는 HTML 기호를 안전하게 바꿉니다. `{!! !!}`는 그대로 내보내므로 사용자가 쓴 글에는 쓰지 마세요.

## 레이아웃과 조각

```html
<!-- layouts/app.blade.html -->
<title>@yield('title', 'Blog')</title>
@yield('content')
@stack('scripts')
```

```html
<!-- posts/index.blade.html -->
@extends('layouts.app')
@section('title', '글 목록')
@section('content')
  @include('posts.list', ['posts' => $posts])
@endsection
```

컴포넌트는 `components` 폴더에 두고 태그로 씁니다. `components/alert.blade.html`은 `<x-alert>`입니다.

```html
<!-- components/alert.blade.html -->
@props(['type' => 'info'])
<div class="alert-{{ $type }}">{{ $slot }}</div>
```

```html
<x-alert type="warning">저장하지 않았습니다.</x-alert>
```

## 폼

```html
<form method="post" action="{{ route('posts.update', $post) }}">
  @csrf
  @method('PUT')
  <input name="title" value="{{ old('title', $post->title) }}">
  @error('title')<p>{{ $message }}</p>@enderror
  <button>저장</button>
</form>
```

`@csrf`가 없는 폼은 받지 않습니다. `@method`는 폼이 보낼 수 없는 `PUT`, `PATCH`, `DELETE`를 대신 적습니다.

## 지시어

| 하는 일 | 지시어 |
| --- | --- |
| 조건 | `@if`, `@elseif`, `@else`, `@unless`, `@isset`, `@empty`, `@switch`, `@env`, `@production` |
| 반복 | `@foreach`, `@forelse`, `@for`, `@while`, `@break`, `@continue` |
| 레이아웃 | `@extends`, `@section`, `@yield`, `@parent`, `@hasSection`, `@sectionMissing` |
| 조각 | `@include`, `@includeIf`, `@includeWhen`, `@includeUnless`, `@includeFirst`, `@each`, `@props` |
| 쌓기 | `@push`, `@pushOnce`, `@prepend`, `@stack`, `@once` |
| CSS와 JavaScript | `@vite`, `@viteReactRefresh`([설명](assets.md)) |
| 폼과 태그 | `@csrf`, `@method`, `@error`, `@checked`, `@selected`, `@disabled`, `@readonly`, `@required`, `@class`, `@style` |
| Livewire | `@livewire`, `@script`, `@entangle`, `@this`, `@persist`, `@teleport`, `@livewireStyles`, `@livewireScripts`. [Livewire](livewire.md)를 보세요. |
| 로그인과 권한 | `@auth`, `@guest`, `@can`, `@cannot`, `@canany`([설명](auth.md)) |
| 그 밖 | `@json`, `@choice`, `@js`, `@session`, `@lang`, `@dump`, `@verbatim` |

값을 스크립트에 넘길 때 `<script>` 안에서는 `@json($items)`이나 `@js($items)`를, 속성 안에서는 `@js($items)`를 씁니다. `@js`가 쓴 글에는 큰따옴표가 없습니다.

```html
<ul x-data="list(@js($items))">...</ul>
```

## 함수

| 종류 | 함수 |
| --- | --- |
| 주소 | `route`, `route_is`, `url`, `url_previous`, `asset`, `Vite::asset` |
| 요청 | `request`, `session`, `old`, `csrf_token`, `csrf_field` |
| 글 | `strlen`, `strtoupper`, `strtolower`, `ucfirst`, `ucwords`, `trim`, `str_replace`, `substr`, `str_repeat`, `str_contains`, `nl2br`, `e`, `Str::limit`, `Str::slug`, `Str::plural`, `Str::title` |
| 숫자와 날짜 | `number_format`, `round`, `floor`, `ceil`, `abs`, `min`, `max`, `date`, `now` |
| 목록 | `count`, `implode`, `explode`, `in_array`, `array_keys`, `array_values`, `range` |
| 그 밖 | `env`, `json_encode`, `is_null`, `__`, `trans_choice`([여러 언어](localization.md)), `auth`, `app` |

함수와 지시어를 더하려면 서버가 시작되기 전에 등록합니다. `ShareView`는 모든 뷰에 변수를 줍니다.

```pascal
function FnWon(const Args: array of TData): TData;
begin
  Result := Args[0].AsString + '원';
end;

initialization
  RegisterViewFunction('won', FnWon);
  ShareView('site', 'My Blog');
```
