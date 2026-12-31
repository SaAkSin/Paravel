# 파일 저장소

[문서 목록](README.md)

이 컴퓨터의 폴더와 S3 같은 서비스를 같은 방법으로 씁니다. `Paravel.Storage`를 씁니다.

```pascal
Storage.Put('reports/may.txt', Text);
Text := Storage.Get('reports/may.txt');
Result := Storage.Download('reports/may.txt');

Path := Storage.Disk('s3').PutFile('photos', Request.UploadedFile('photo'));
```

| 디스크 | 위치 |
| --- | --- |
| `local` | `storage/app` |
| `public` | `storage/app/public`. `storage:link` 명령을 한 번 실행하면 브라우저에서 볼 수 있습니다 |
| `s3` | S3나 같은 방식의 서비스 |

`Storage`는 `FILESYSTEM_DISK`에 적은 디스크를 쓰고, 적지 않으면 `local`입니다.

| 하는 일 | 함수 |
| --- | --- |
| 읽고 쓰기 | `Get`, `Put`, `PutFile`, `PutFileAs`, `Append`, `Prepend` |
| 옮기기 | `Copy`, `Move`, `Delete` |
| 살피기 | `Exists`, `Missing`, `Size`, `LastModified`, `MimeType` |
| 폴더 | `Files`, `AllFiles`, `Directories`, `MakeDirectory`, `DeleteDirectory` |
| 주소와 응답 | `Url`, `TemporaryUrl`, `Response`, `Download` |

- `..`이 있거나 `/`로 시작하는 경로는 받지 않습니다.
- `TemporaryUrl(Path, 5)`는 5분 동안만 쓸 수 있는 주소입니다. 이 컴퓨터의 디스크에는 `APP_KEY`가 필요합니다.
- 방문자가 올린 파일을 저장하기 전에 검사하려면 [파일 업로드](uploads.md)를 보세요.
- `Get`과 `Put`은 파일의 내용을 모두 메모리에 올립니다. 큰 파일을 올려 저장하는 `PutFile`은 디스크에서 바로 옮기고, S3에는 나누어 보냅니다.

## S3

```ini
AWS_ACCESS_KEY_ID=
AWS_SECRET_ACCESS_KEY=
AWS_DEFAULT_REGION=ap-northeast-2
AWS_BUCKET=photos
```

다른 서비스는 `AWS_ENDPOINT`에 주소를 적습니다. MinIO처럼 버킷을 경로에 적는 곳에는 `AWS_USE_PATH_STYLE_ENDPOINT=true`를, 파일을 보여 주는 주소가 따로 있으면 `AWS_URL`을 적습니다. libcurl이 필요합니다([설치](http-client.md)).

`Put`의 세 번째 값이 참이면 누구나 볼 수 있는 파일이 됩니다.

## 디스크 더하기

이름을 정하고 `.env`에 적습니다. 이름이 `backup`이면 `Storage.Disk('backup')`입니다.

```ini
DISK_BACKUP_DRIVER=local
DISK_BACKUP_ROOT=/mnt/backup
```

`DISK_BACKUP_DRIVER=s3`이면 `DISK_BACKUP_BUCKET`, `DISK_BACKUP_KEY`, `DISK_BACKUP_SECRET`, `DISK_BACKUP_REGION`, `DISK_BACKUP_ENDPOINT`를 씁니다. 적지 않은 것은 `AWS_`의 값과 같습니다.
