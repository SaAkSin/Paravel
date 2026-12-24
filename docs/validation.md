# 입력 검사

[문서 목록](README.md)

`Request.Validate`에 필드와 규칙을 번갈아 적습니다. 규칙은 `|`로 잇습니다. 규칙이 있는 필드만 돌려줍니다.

```pascal
Input := Request.Validate(['title', 'required|max:255', 'email', 'required|email|unique:users']);
TPost.CreateFrom(Input);
```

틀린 값이 있으면 폼으로 돌아가고, 뷰에서 `@error`와 `old()`로 메시지와 쓴 값을 보여 줍니다([뷰](views.md#폼)). JSON을 기다리는 요청에는 상태 422와 `errors`로 답합니다.

## 규칙

| 규칙 | 맞는 값 |
| --- | --- |
| `required` | 비어 있지 않은 값 |
| `required_if:필드,값` | 그 필드가 그 값이면 필수 |
| `required_with:필드`, `required_without:필드` | 그 필드가 있으면, 없으면 필수 |
| `nullable` | 비어 있어도 됨. `required`가 없으면 적지 않아도 같습니다 |
| `sometimes` | 보냈을 때만 나머지 규칙을 검사 |
| `prohibited` | 비어 있어야 함 |
| `string`, `integer`, `numeric`, `boolean`, `array`, `json` | 그 형의 값 |
| `accepted` | `1`, `true`, `on`, `yes` |
| `email`, `url`, `ip`, `uuid` | 그 형식의 글 |
| `alpha`, `alpha_num`, `alpha_dash` | 글자, 글자와 숫자, 여기에 `-`와 `_`까지 |
| `digits:4`, `digits_between:4,6` | 자릿수가 맞는 숫자 |
| `min:1`, `max:255`, `size:10`, `between:1,10` | 숫자의 크기, 글자 수, 목록의 개수, 파일의 KB |
| `gt:필드`, `gte:필드`, `lt:필드`, `lte:필드` | 다른 필드나 숫자와 비교 |
| `in:a,b`, `not_in:a,b` | 목록에 있는 값, 없는 값 |
| `same:필드`, `different:필드` | 다른 필드와 같은 값, 다른 값 |
| `confirmed` | `필드_confirmation`과 같은 값 |
| `starts_with:a,b`, `ends_with:a,b` | 하나로 시작하거나 끝나는 글 |
| `regex:/식/`, `not_regex:/식/` | 정규식에 맞는 글, 맞지 않는 글 |
| `date`, `after:날짜`, `before:날짜`, `after_or_equal:날짜`, `before_or_equal:날짜` | 날짜. 날짜 자리에 다른 필드를 적어도 됩니다 |
| `unique:테이블,열,제외할 id` | 테이블에 없는 값. 열을 적지 않으면 필드 이름을 씁니다 |
| `exists:테이블,열` | 테이블에 있는 값 |
| `file`, `image`, `mimes:jpg,pdf` | 올라온 파일 |

`min`과 `max`는 `integer`나 `numeric`과 함께 쓰면 숫자의 크기를, 아니면 글자 수를 봅니다.

## 메시지

`.env`에 `APP_LOCALE=ko`를 적으면 메시지가 한국어로 나옵니다. 하나만 바꾸려면 둘째 목록에 적습니다.

```pascal
Request.Validate(['title', 'required'], ['title.required', '제목을 적어 주세요.']);
```

프로그램만 아는 오류는 직접 일으킵니다.

```pascal
raise EValidation.CreateFor('email', '비밀번호가 맞지 않습니다.');
```

## 규칙 만들기

메시지를 돌려주면 틀린 값, 빈 문자열을 돌려주면 맞는 값입니다. 비어 있는 값에는 불리지 않습니다.

```pascal
function EvenRule(const Field: string; const Value: TData; const Args: TStringArray;
  const Input: TData): string;
begin
  Result := '';
  if Odd(Value.AsInteger) then
    Result := '짝수여야 합니다.';
end;

initialization
  RegisterRule('even', EvenRule);
```
