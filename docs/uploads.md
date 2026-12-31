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

## 받을 파일 정하기

`.env`에 허용할 형식과 차단할 형식을 적습니다. 확장자나 묶음의 이름을 쉼표로 잇습니다. 둘 다에 있으면 차단합니다.

```ini
UPLOAD_ALLOW=default,svg,video
UPLOAD_BLOCK=zip
UPLOAD_MAX=5000
```

| 묶음 | 형식 | 처음부터 허용(`default`) |
| --- | --- | --- |
| `images` | png, jpg, gif, bmp, webp, heic, avif, tiff, ico | png, jpg, gif, bmp, webp |
| `documents` | pdf, xlsx, docx, pptx, hwpx, hwp, doc, xls, ppt, odt, ods, odp, epub | pdf, xlsx, docx, pptx, hwpx |
| `text` | txt, log, md, csv, tsv, json | 모두 |
| `archives` | zip, 7z, rar, gz, tar | zip |
| `video` | mp4, mov, webm, mkv, avi | 없음 |
| `audio` | mp3, m4a, wav, ogg, flac | 없음 |
| `macros` | xlsm, docm, pptm | 없음 |
| `programs` | exe, elf, macho, wasm, class | 없음 |
| 묶음 없음 | svg, bin | 없음 |

- `UPLOAD_ALLOW`를 적으면 처음의 목록을 대신합니다. 더하려면 `default`를 함께 적습니다.
- `*`는 모두입니다. 모르는 형식도 `bin`으로 받습니다. `UPLOAD_ALLOW=*`와 `UPLOAD_BLOCK=programs`처럼 씁니다.
- 이름이 아니라 파일의 내용으로 정합니다. `그림.jpg`라는 이름의 PNG는 `png`입니다.
- 허용한 형식도 검사는 그대로 합니다. 손상되었거나 다른 파일을 숨긴 것은 거절합니다. 매크로가 있는 문서는 `macros`를 허용했을 때만 받습니다.
- 동영상, 소리, HEIC, 7z 같은 형식은 앞부분과 틀만 봅니다. 자세한 것은 [misihi-nano의 표](https://github.com/SaAkSin/misihi-nano#올라온-파일을-검사하는-모듈)에 있습니다.
- 이름을 잘못 적으면 파일을 받지 않고 `unavailable`이 되며, 로그에 잘못된 이름을 적습니다.

주소마다 다르게 하려면 클래스에서 정합니다.

```pascal
function TFilmUpload.Allow: string;
begin
  Result := 'video';
end;

function TFilmUpload.MaxSize: Int64;   // MB. 0이면 제한 없음
begin
  Result := 0;
end;
```

## 주소

| 요청 | 답 |
| --- | --- |
| `POST /photos/upload` | 작업 번호를 만듭니다. `201`과 `id`, `url`. 큰 파일은 `name`과 `size`를 보내고 `part`를 받습니다 |
| `PUT /photos/upload/{id}?at=0` | 파일의 한 조각. 본문은 바이트 그대로입니다. 마지막 조각이면 `202` |
| `POST /photos/upload/{id}` | 작은 파일을 폼의 `file`로 한 번에 보냅니다. `202` |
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

## 큰 파일

파일을 `part`의 크기로 나누어 차례로 보냅니다. 요청 하나는 작으므로 `SERVER_BODY_LIMIT`과 앞에 둔 프록시의 제한에 걸리지 않습니다.

- 서버는 조각을 디스크의 파일에 이어 쓰고, 모듈은 그 파일에서 필요한 곳만 읽습니다. 그래서 파일이 커도 메모리는 거의 늘지 않습니다.
- 답을 받지 못했으면 같은 조각을 다시 보냅니다. 이미 받은 조각이면 `409`와 함께 `received`가 오고, 거기서부터 이어 보냅니다.
- 끊긴 작업은 `failed`이지만 `open`이 참이고, 하루 안에는 `received`부터 이어 보낼 수 있습니다.
- `UPLOAD_MAX=0`이면 크기에 제한이 없습니다. 남은 디스크가 모자라면 `503`으로 거절합니다. 누구나 올릴 수 있는 주소에는 제한을 두고 `throttle` 미들웨어를 함께 쓰세요.
- 압축 파일은 풀었을 때 256MB나 파일의 열 배 가운데 큰 쪽까지 받습니다.

## 화면에서 쓰기

```js
const headers = { Accept: 'application/json', 'X-CSRF-TOKEN': token };
const wait = time => new Promise(next => setTimeout(next, time));

async function upload(file, show) {
  const form = new URLSearchParams({ name: file.name, size: file.size, type: file.type });
  const started = await fetch('/photos/upload', { method: 'POST', headers, body: form });
  let now = await started.json();
  if (!started.ok) return { state: 'failed', message: now.message };
  const { url, part } = now;

  for (let at = 0, tries = 0; at < file.size;) {
    try {
      const answer = await fetch(`${url}?at=${at}`, {
        method: 'PUT', headers: { ...headers, 'Content-Type': 'application/octet-stream' },
        body: file.slice(at, at + part),
      });
      if (answer.status >= 500) throw new Error(answer.status);
      now = await answer.json();
      if (!answer.ok && now.received === undefined) return { state: 'failed', message: now.message };
      at = answer.status === 202 ? file.size : now.received;
      tries = 0;
      show(now.state, now.progress);
    } catch (error) {
      if (++tries > 5) return { state: 'failed', message: String(error) };
      await wait(1000 * tries);
    }
  }

  while (now.state !== 'done' && now.state !== 'failed') {
    await wait(500);
    now = await (await fetch(url, { headers })).json();
    show(now.state, now.progress);
  }
  return now;
}
```

`token`은 뷰의 `{{ csrf_token() }}`입니다. 다른 화면이나 프로그램에서도 `url`로 같은 상태를 볼 수 있습니다.

## 실패한 까닭

| `reason` | 뜻 |
| --- | --- |
| `not_allowed` | 설정에서 허용하지 않은 형식 |
| `empty`, `unsupported`, `broken`, `hidden_data`, `encrypted`, `active_content`, `bad_name` | 모듈이 거절함. [뜻과 받는 형식](https://github.com/SaAkSin/misihi-nano#올라온-파일을-검사하는-모듈) |
| `too_large` | 너무 크거나, 풀면 너무 커짐 |
| `unreadable` | 검사하던 모듈이 멈췄거나 시간이 지남 |
| `invalid` | `Rules`에 맞지 않음 |
| `not_stored` | `Store`에서 오류가 남 |
| `interrupted` | 전송이 끊기거나 프로그램이 끝남 |
| `unavailable` | 모듈을 쓸 수 없거나 설정이 틀림 |

서버의 잘못(`not_stored`, `unavailable`)은 로그에 자세히 적습니다. 모듈을 쓸 수 없으면 검사 없이 저장하지 않고 실패합니다. `open`이 참이면 같은 번호로 이어 보낼 수 있습니다. 검사까지 간 작업은 새 번호가 필요합니다.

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

`Upload.Content`는 파일을 모두 메모리에 올립니다. 큰 파일은 `Upload.Part(위치, 크기)`로 나누어 읽거나 `Upload.FileName`을 다른 프로그램에 넘깁니다. 이 파일은 `Store`가 끝나면 지워집니다.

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
| `UPLOAD_ALLOW`, `UPLOAD_BLOCK` | `default`, 빈 값 | [받을 파일 정하기](#받을-파일-정하기) |
| `UPLOAD_MAX` | `1024` | 파일 하나의 최대 크기(MB). `0`은 제한 없음 |
| `UPLOAD_PIXELS` | `100` | 사진의 최대 화소(백만) |
| `UPLOAD_PART` | `8` | 조각의 크기(MB). `SERVER_BODY_LIMIT`보다 크면 그것을 따릅니다 |
| `UPLOAD_PATH` | `storage/uploads` | 저장할 때까지 파일을 두는 폴더 |

- 서버가 여러 대면 `CACHE_STORE=database`처럼 함께 쓰는 캐시가 필요합니다. 그래야 어느 서버에 물어도 같은 상태가 나옵니다. 조각이 여러 서버로 갈 수 있으면 `UPLOAD_PATH`도 함께 쓰는 폴더로 정합니다.
- nginx를 앞에 두면 `client_max_body_size`를 조각보다 크게 정합니다. 처음 값은 1MB입니다. 폼으로 한 번에 보내는 파일의 진행률을 보려면 `proxy_request_buffering off;`도 적습니다.
- 저장하는 디스크가 `UPLOAD_PATH`와 같은 파일 시스템이면 복사하지 않고 바로 저장합니다. S3에는 나누어 보냅니다.
- 끝나지 않은 파일은 하루 뒤에 지웁니다. 프로그램이 끝나면 하던 일은 10초까지 기다리고, 차례를 기다리던 파일은 `interrupted`가 됩니다.
