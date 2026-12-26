# CSS와 JavaScript

[문서 목록](README.md)

`public` 폴더의 파일은 그대로 나갑니다. CSS 파일 하나면 되는 프로젝트는 이것으로 충분하고, Node.js가 필요 없습니다.

```html
<link rel="stylesheet" href="{{ asset('app.css') }}">
```

npm 패키지, Sass, TypeScript, Tailwind를 쓰거나 고친 것을 브라우저에서 바로 보고 싶으면 [Vite](https://vite.dev)를 더합니다. Laravel과 같은 플러그인 [laravel-vite-plugin](https://github.com/laravel/vite-plugin)을 쓰므로 설정하는 방법도 같습니다.

## Vite 더하기

Node.js 20.19, 22.12 또는 그보다 새 버전이 필요합니다.

```sh
bin/Notes vite:install
npm install
```

`vite:install`은 아래 파일을 만들고, `layouts/app.blade.html`의 `<head>`에 `@vite`를 넣습니다. 이미 있는 CSS와 JavaScript 파일은 바꾸지 않습니다.

| 파일 | 내용 |
| --- | --- |
| `package.json` | npm 패키지와 명령 |
| `vite.config.js` | 묶을 파일의 목록(`input`) |
| `resources/css/app.css`, `resources/js/app.js` | 직접 쓰는 CSS와 JavaScript |
| `.gitignore` | `node_modules`, `public/build`, `public/hot` 추가 |

## 개발할 때와 올릴 때

개발할 때는 서버와 함께 Vite를 켜 둡니다. CSS를 고치면 새로 고치지 않아도 바뀌고, 뷰를 고치면 페이지를 다시 엽니다.

```sh
npm run dev
```

서버에 올리기 전에는 빌드합니다. 결과는 `public/build`에 생기고, 서버에는 Node.js가 필요 없습니다.

```sh
npm run build
```

`@vite`는 Vite가 켜져 있으면(`public/hot`이 있으면) 그 서버의 주소를, 아니면 `public/build/manifest.json`에 있는 빌드 결과의 주소를 씁니다. `APP_ENV`가 `production`이면 `public/hot`을 보지 않습니다.

Vite를 강제로 끝내면 `public/hot`이 남아 페이지에 CSS가 나오지 않습니다. 그 파일을 지우거나 `npm run dev`를 다시 실행하세요.

## 뷰에서 쓰기

```html
<head>
  @vite(['resources/css/app.css', 'resources/js/app.js'])
</head>
<body>
  <img src="{{ Vite::asset('resources/images/logo.svg') }}">
</body>
```

- `@vite`에 적는 파일은 `vite.config.js`의 `input`에 있어야 합니다. 그 파일이 가져오는 CSS와 JavaScript의 태그도 함께 나옵니다.
- `Vite::asset`은 `resources/images`의 그림처럼 `assets`에 적은 파일의 주소입니다.
- React는 `@vite` 앞에 `@viteReactRefresh`를 적습니다.
- 빌드 폴더를 바꿨으면 `@vite('resources/js/admin.js', 'admin-build')`처럼 두 번째 값으로 적습니다.

Tailwind는 `npm install -D tailwindcss @tailwindcss/vite`로 설치하고, `vite.config.js`의 `plugins`에 `tailwindcss()`를, `app.css`에 `@import 'tailwindcss';`를 더합니다.

## 주소와 캐시

`.env`의 `ASSET_URL`에 CDN의 주소를 적으면 `asset`, `@vite`, `Vite::asset`의 주소가 그것으로 시작합니다. Vite도 이 값을 읽으므로 `npm run build`를 하기 전에 정합니다.

이름에 해시가 있는 `public/build/assets`의 파일은 브라우저가 1년 동안 다시 묻지 않습니다. 내용이 바뀌면 이름도 바뀌기 때문입니다. [Livewire](livewire.md)를 쓰면 `wire:navigate`로 다니던 사람도 다음 페이지에서 새 파일을 받습니다. `public`의 다른 파일은 쓸 때마다 바뀌었는지 묻고, 그대로면 내용을 다시 받지 않습니다.
