# 파일 업로드

[문서 목록](README.md)

방문자가 올린 파일을 [misihi-nano](https://github.com/SaAkSin/misihi-nano)의 모듈 `Upload`가 VM 안에서 검사하고, 통과한 파일만 저장합니다. 방문자는 기다리지 않고 상태와 진행률을 물어봅니다. `Paravel.Uploads`를 씁니다.

```pascal
type
  TPhotoUpload = class(TUploadHandler)
  public
    function Rules: string; override;
    procedure Store(Upload: TUploadedFile); override;
  end;

function TPhotoUpload.Rules: string;
begin
  Result := 'mimes:jpg,png|max:10240';
end;

procedure TPhotoUpload.Store(Upload: TUploadedFile);
begin
  Path := Upload.Store('photos');
  Data['name'] := Upload.ClientName;
end;
```

프로그램 파일에서 모듈을 정합니다. 첫 유닛은 `cthreads`여야 합니다.

```pascal
uses
  cthreads, Paravel.Application, Paravel.Uploads, Misihi.Modules;

begin
  Uploads.InspectWith(CallModule);
  Application.Run;
end.
```

라우트에는 한 줄을 적습니다. 그룹 안에 두면 `auth` 같은 미들웨어가 함께 붙습니다.

```pascal
Uploads.Routes('/photos/upload', TPhotoUpload);
```

## 주소

| 요청 | 답 |
| --- | --- |
| `POST /photos/upload` | 작업 번호를 만듭니다. `201`과 `id`, `url` |
| `POST /photos/upload/{id}` | 폼의 `file`로 파일을 받습니다. 다 받으면 검사를 기다리지 않고 `202`로 답합니다 |
| `GET /photos/upload/{id}` | 지금의 상태. 파일을 보내는 동안에도 물어볼 수 있습니다 |

```json
{"id": "8de22f25...", "state": "checking", "progress": 59,
 "file": {"name": "명단.xlsx", "size": 388488}}
```

| `state` | 뜻 | `progress` |
| --- | --- | --- |
| `waiting` | 파일을 기다림 | 0 |
| `receiving` | 파일을 받는 중. `received`와 `total`은 바이트 수 | 받은 만큼 |
| `queued` | 다 받았고 차례를 기다림 | 0 |
| `checking` | 모듈이 검사하는 중 | 모듈이 알린 만큼 |
| `storing` | 저장하는 중 | 0 |
| `done` | 저장함. `data`는 `Store`가 적은 값 | 100 |
| `failed` | 저장하지 않음. `reason`과 방문자에게 보일 `message`가 있음 | 100 |

`progress`는 그 상태 안에서 0부터 100까지입니다.

## 화면에서 쓰기

```js
const headers = { Accept: 'application/json', 'X-CSRF-TOKEN': token };

async function upload(file, show) {
  const { url } = await (await fetch('/photos/upload', { method: 'POST', headers })).json();

  const body = new FormData();
  body.append('file', file);
  let refused = false;
  fetch(url, { method: 'POST', headers, body })
    .then(answer => { refused = !answer.ok; }, () => { refused = true; });

  for (;;) {
    const wasRefused = refused;
    const now = await (await fetch(url, { headers })).json();
    show(now.state, now.progress);
    if (now.state === 'done' || now.state === 'failed') return now;
    if (wasRefused && now.state === 'waiting') return { ...now, state: 'failed' };
    await new Promise(next => setTimeout(next, 500));
  }
}
```

`token`은 뷰의 `{{ csrf_token() }}`입니다. 너무 큰 파일은 상태도 `failed`가 됩니다. `refused`는 파일이 서버에 닿지도 못한 때를 위한 것입니다.

## 실패한 까닭

| `reason` | 뜻 |
| --- | --- |
| `empty`, `unsupported`, `broken`, `hidden_data`, `encrypted`, `active_content`, `bad_name` | 모듈이 거절함. [뜻과 받는 형식](https://github.com/SaAkSin/misihi-nano#올라온-파일을-검사하는-모듈) |
| `too_large` | 너무 크거나, 풀면 너무 커짐 |
| `unreadable` | 검사하던 모듈이 멈췄거나 시간이 지남 |
| `invalid` | `Rules`에 맞지 않음 |
| `not_stored` | `Store`에서 오류가 남 |
| `interrupted` | 전송이 끊기거나 프로그램이 끝남 |
| `unavailable` | 모듈을 쓸 수 없거나, 차례를 기다리는 파일이 너무 많음 |

서버의 잘못(`not_stored`, `unavailable`)은 로그에 자세히 적습니다. 모듈을 쓸 수 없으면 검사 없이 저장하지 않고 실패합니다. 받는 중에 끊기거나 너무 많아서 거절된 작업은 같은 번호로 다시 보낼 수 있습니다. 검사까지 간 작업은 새 번호가 필요합니다.

메시지는 영어와 한국어가 있습니다. 바꾸려면 `lang/ko/validation.json`에 `{"inspected": {"broken": "..."}}`처럼 적습니다([여러 언어](localization.md)).

## 저장한 파일 찾기

`Uploads.Find(id)`는 방문자에게 보이지 않는 `path`까지 줍니다. 폼을 저장할 때 번호를 받아 파일과 잇습니다.

```pascal
Found := Uploads.Find(Request.Input('photo_id').AsString);
if Found['state'].AsString = 'done' then
  Photo['path'] := Found['path'];
```

- 로그인한 사용자가 만든 작업은 그 사용자만 볼 수 있습니다. 다른 사람에게는 `404`입니다.
- 로그인하지 않았으면 번호를 아는 사람이 볼 수 있습니다. 번호는 짐작할 수 없습니다.
- 상태는 하루 동안 캐시에 있습니다. 아무 데도 잇지 않은 파일을 지우는 일은 프로그램이 합니다.

## 상태 없이 검사만 하기

`Uploads.InspectWith`를 부른 뒤에는 `Upload.Store`, `Storage.PutFile` 등도 파일을 먼저 검사합니다. 통과하지 못하면 `EUploadRefused`(422)가 납니다. 요청은 검사가 끝날 때까지 기다립니다. 폼의 오류로 보이려면 규칙 `inspected`를 씁니다.

```pascal
Request.Validate(['photo', 'required|inspected|mimes:jpg,png|max:10240']);
```

검사한 파일의 `MimeType`과 `Extension`은 모듈이 알아낸 형식입니다. 파일은 한 번만 검사합니다. `Upload.Content`를 `Storage.Put`으로 직접 쓰면 검사하지 않습니다.

## 모듈 준비하기

1. misihi-nano에서 `scripts/build.sh`를 실행합니다.
2. `build/modules/Upload` 폴더를 서버 프로그램 옆 `misihi/upload`에 복사합니다.
3. `misihi/modules.json`에 적습니다.

```json
{"version": 1, "modules": {"upload": {}}}
```

아띠 스튜디오의 배치 다이어그램에서 앱과 모듈을 이으면 2와 3을 해 줍니다. 모듈의 이름이 `upload`가 아니면 `Uploads.InspectWith(CallModule, '이름')`으로 적습니다. 모듈이 다른 컴퓨터에 있어도 코드는 같습니다.

`Misihi.Modules`는 윈도우즈에서 컴파일되지 않습니다. 윈도우즈 서버에서는 이 기능을 쓸 수 없습니다.

## 설정

| 이름 | 기본값 | 뜻 |
| --- | --- | --- |
| `UPLOAD_WORKERS` | `2` | 동시에 검사할 파일의 수. 모듈의 `max`보다 크지 않게 합니다 |
| `UPLOAD_QUEUE_LIMIT` | `256` | 차례를 기다리는 파일의 크기(MB). 넘으면 `503` |
| `SERVER_BODY_LIMIT` | `32` | 받을 수 있는 가장 큰 요청(MB). 모듈은 63MB까지 받습니다 |

- 서버가 여러 대면 `CACHE_STORE=database`처럼 함께 쓰는 캐시가 필요합니다. 그래야 어느 서버에 물어도 같은 상태가 나옵니다.
- nginx를 앞에 두면 파일을 다 받은 뒤에 넘깁니다. 받는 중의 진행률을 보려면 그 주소에 `proxy_request_buffering off;`를 적습니다.
- 파일은 저장할 때까지 메모리에 있습니다. 프로그램이 끝나면 하던 일은 10초까지 기다리고, 차례를 기다리던 파일은 `interrupted`가 됩니다.
