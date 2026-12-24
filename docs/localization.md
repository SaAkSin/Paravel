# 여러 언어

[문서 목록](README.md)

글을 `lang` 폴더에 언어마다 나누어 둡니다. `Paravel.Lang`을 씁니다.

`lang/ko/messages.json`:

```json
{
  "welcome": ":name 님, 반갑습니다",
  "apples": "{0} 사과가 없습니다|[1,*] 사과 :count개"
}
```

```pascal
Text := Trans('messages.welcome', ['name', 'Kim']);
Text := TransChoice('messages.apples', 3);
```

뷰에서는 `{{ __('messages.welcome', ['name' => $name]) }}`, `trans_choice('messages.apples', 3)`, `app()->getLocale()`을 씁니다.

- 영어 문장을 그대로 열쇠로 쓰려면 `lang/ko.json`에 `"Log in": "로그인"`처럼 적습니다.
- 글이 없으면 `APP_FALLBACK_LOCALE`(적지 않으면 `en`)에서 찾고, 거기에도 없으면 열쇠를 그대로 보여 줍니다.
- 개수에 따라 다른 글은 `|`로 나눕니다. `one apple|:count apples`처럼 적으면 언어의 규칙으로 고릅니다.
- 서버에 올릴 때 `lang` 폴더도 함께 올립니다.

## 언어 정하기

적지 않으면 `APP_LOCALE`입니다. 요청마다 바꾸려면 `Lang.SetLocale('ko')`를 부르거나 미들웨어를 붙입니다.

```pascal
Route.Global(['locale:en,ko']);
```

`locale`은 세션의 `locale`, 브라우저가 원하는 언어, 목록의 첫 언어 순서로 고릅니다. 언어를 고르는 버튼은 `Request.Session['locale'] := 'ko'`로 저장하면 됩니다.

## 입력 검사의 메시지

영어와 한국어는 들어 있습니다. 바꾸거나 다른 언어를 더하려면 `lang/ko/validation.json`에 적습니다.

```json
{
  "required": ":attribute 항목을 적어 주세요.",
  "max": { "string": ":attribute 항목은 :max자까지입니다." },
  "attributes": { "title": "제목" },
  "custom": { "title": { "required": "제목이 필요합니다." } }
}
```
