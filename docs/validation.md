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
| `required_if:필드,값`, `required_unless:필드,값` | 그 필드가 그 값이면, 그 값이 아니면 필수 |
| `required_if_accepted:필드`, `required_if_declined:필드` | 그 필드에 동의하면, 거절하면 필수 |
| `required_with:a,b`, `required_without:a,b` | 하나라도 있으면, 없으면 필수 |
| `required_with_all:a,b`, `required_without_all:a,b` | 모두 있으면, 모두 없으면 필수 |
| `filled` | 보냈으면 비어 있지 않아야 함 |
| `present`, `missing` | 보내야 함, 보내면 안 됨. `_if`, `_unless`, `_with`, `_with_all`을 붙일 수 있습니다 |
| `nullable` | 비어 있어도 됨. `required`가 없으면 적지 않아도 같습니다 |
| `sometimes` | 보냈을 때만 나머지 규칙을 검사 |
| `prohibited` | 비어 있어야 함. `_if`, `_unless`, `_if_accepted`, `_if_declined`를 붙일 수 있습니다 |
| `prohibits:a,b` | 이 값이 있으면 다른 필드는 비어 있어야 함 |
| `exclude` | 결과에서 뺌. `_if`, `_unless`, `_with`, `_without`을 붙일 수 있습니다 |
| `string`, `integer`, `numeric`, `boolean`, `array`, `json` | 그 형의 값 |
| `accepted`, `declined` | `1`, `true`, `on`, `yes`나 `0`, `false`, `off`, `no`. `_if`를 붙일 수 있습니다 |
| `email`, `url`, `ip`, `ipv4`, `ipv6`, `mac_address`, `uuid`, `ulid`, `hex_color`, `timezone` | 그 형식의 글 |
| `active_url` | 이름이 있는 서버의 주소. DNS에 물어봅니다 |
| `ascii`, `lowercase`, `uppercase` | 영문자와 기호만, 소문자만, 대문자만 |
| `alpha`, `alpha_num`, `alpha_dash` | 글자, 글자와 숫자, 여기에 `-`와 `_`까지 |
| `digits:4`, `digits_between:4,6`, `min_digits:4`, `max_digits:6` | 자릿수가 맞는 숫자 |
| `decimal:2`, `decimal:1,3`, `multiple_of:5` | 소수점 아래 자릿수, 배수 |
| `min:1`, `max:255`, `size:10`, `between:1,10` | 숫자의 크기, 글자 수, 목록의 개수, 파일의 KB |
| `gt:필드`, `gte:필드`, `lt:필드`, `lte:필드` | 다른 필드나 숫자와 비교 |
| `in:a,b`, `not_in:a,b` | 목록에 있는 값, 없는 값 |
| `same:필드`, `different:필드` | 다른 필드와 같은 값, 다른 값 |
| `confirmed` | `필드_confirmation`과 같은 값 |
| `starts_with:a,b`, `ends_with:a,b` | 하나로 시작하거나 끝나는 글. 앞에 `doesnt_`를 붙이면 반대 |
| `password:8,letters,mixed,numbers,symbols` | 8자 이상이고 글자, 대소문자, 숫자, 기호가 있는 비밀번호. 필요한 것만 적습니다 |
| `current_password` | 로그인한 사용자의 비밀번호 |
| `list`, `array:a,b`, `required_array_keys:a,b`, `in_array_keys:a,b` | 순서 있는 목록, 이 키만 있음, 이 키가 모두 있음, 하나라도 있음 |
| `contains:a,b`, `doesnt_contain:a,b`, `in_array:필드.*` | 목록에 값이 있음, 없음, 다른 필드의 목록에 있는 값 |
| `distinct` | `items.*.id`처럼 여러 값에 같은 것이 없음 |
| `regex:/식/`, `not_regex:/식/` | 정규식에 맞는 글, 맞지 않는 글 |
| `date`, `after:날짜`, `before:날짜`, `after_or_equal:날짜`, `before_or_equal:날짜` | 날짜. 날짜 자리에 다른 필드를 적어도 됩니다 |
| `date_equals:날짜`, `date_format:Y-m-d` | 같은 날짜, 이 형식의 날짜 |
| `unique:테이블,열,제외할 id` | 테이블에 없는 값. 열을 적지 않으면 필드 이름을 씁니다 |
| `exists:테이블,열` | 테이블에 있는 값 |
| `file`, `image`, `mimes:jpg,pdf`, `mimetypes:image/*`, `extensions:jpg` | 올라온 파일. `extensions`는 이름만 보므로 `mimes`와 함께 쓰세요 |
| `inspected` | 올라온 파일을 모듈이 검사해 통과함. [파일 업로드](uploads.md) |
| `dimensions:min_width=100,ratio=3/2` | 그림의 크기. `width`, `height`와 `min_`, `max_`도 있습니다 |

`min`과 `max`는 `integer`나 `numeric`과 함께 쓰면 숫자의 크기를, 아니면 글자 수를 봅니다.

`exists`와 `unique`의 테이블 앞에 `reports.users`처럼 [접속의 이름](database.md#접속-여러-개)을 적을 수 있고, 뒤에는 조건을 더할 수 있습니다: `exists:users,id,role,admin,deleted_at,NULL`. `unique`에서는 제외할 id와 그 열 뒤에 적습니다.

목록의 안쪽은 `items.*.price`로 적습니다. 규칙에 적은 `items.*.count`는 같은 항목의 값입니다.

## 폼 요청

규칙이 길어지면 클래스로 옮깁니다. `Paravel.Http`에 있습니다.

```pascal
type
  TStorePost = class(TFormRequest)
  public
    function Authorize: Boolean; override;
    function Rules: TStringArray; override;
    procedure Check(Errors: TErrorBag); override;
  end;

function TStorePost.Rules: TStringArray;
begin
  Result := ['title', 'required|max:255', 'from', 'date', 'until', 'date'];
end;
```

```pascal
TPost.CreateFrom(TStorePost.Validate(Request));
```

`Authorize`가 거짓이면 403으로 답합니다. `Prepare`는 규칙을 보기 전에 `Input`을 바꾸고, `Check`는 규칙 뒤에 더 볼 것을 봅니다. `Messages`와 `Passed`도 있습니다.

## 메시지

`.env`에 `APP_LOCALE=ko`를 적으면 메시지가 한국어로 나옵니다. 모두 바꾸려면 [언어 파일](localization.md#입력-검사의-메시지)에, 하나만 바꾸려면 둘째 목록에 적습니다.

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
