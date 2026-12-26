# 큐, 이벤트, 스케줄

[문서 목록](README.md)

## 큐

기다릴 필요가 없는 일을 뒤로 미룹니다. `Paravel.Queue`를 씁니다. 일 하나가 클래스 하나이고, `published` 속성이 함께 저장됩니다.

```pascal
type
  TSendReport = class(TJob)
  private
    FOrderId: Int64;
  public
    procedure Handle; override;
  published
    property OrderId: Int64 read FOrderId write FOrderId;
  end;

initialization
  RegisterJob(TSendReport);
```

```pascal
Job := TSendReport.Create;
Job.OrderId := 5;
Queue.Push(Job);
```

`.env`에 `QUEUE_CONNECTION=database`를 적고, 마이그레이션에서 `Queue.CreateTables`를 부릅니다. 적지 않으면 그 자리에서 바로 실행합니다. 일은 따로 켜 둔 프로그램이 합니다.

```sh
bin/Shop queue:work --queue=high,default --tries=3
```

| 하고 싶은 일 | 방법 |
| --- | --- |
| 나중에, 다른 줄에 넣기 | `Queue.Later(60, Job)`, `Queue.PushOn('mail', Job)` |
| 다시 시도할 횟수와 간격 | 클래스에서 `Tries`, `Backoff`를 바꿉니다 |
| 최대 시간 | `Timeout`(초). 넘기면 프로그램이 끝나므로 systemd 같은 서비스가 다시 켜야 합니다 |
| 같은 일을 하나만 | `UniqueId`가 같은 글을 돌려주게 합니다 |
| 실패했을 때 할 일 | `Failed`를 바꿉니다 |
| 실패한 일 다시 하기 | `queue:failed`로 보고 `queue:retry 5`나 `queue:retry all` |

새 프로그램을 올린 뒤에는 `queue:restart`로 끝내야 새 코드로 다시 시작합니다. 하던 일은 마치고 끝납니다.

### MongoDB에 저장하기

[MongoDB](mongodb.md)를 쓰는 프로그램은 일도 그곳에 둘 수 있습니다. 관계형 데이터베이스가 없어도 됩니다. 프로그램의 `uses`에 `Paravel.MongoQueue`를 더하고, `.env`에 적습니다.

```ini
QUEUE_CONNECTION=mongodb
```

기다리는 일은 `jobs`, 실패한 일은 `failed_jobs` 컬렉션에 있습니다. 색인은 처음 쓸 때 만들어지므로 마이그레이션이 없습니다. 쓰는 방법과 명령은 같고, 다음이 다릅니다.

- 여러 일을 묶는 `Queue.Batch`는 쓸 수 없습니다. `Queue.Chain`은 됩니다.
- `DB.Transaction`을 되돌려도 넣은 일은 남습니다.
- 체인에서 앞의 일을 마치는 순간에 프로그램이 죽으면 다음 일을 두 번 할 수도 있습니다.
- 실패한 일의 번호는 `6b2fb78542d37447019e7313`처럼 생겼습니다.

일부만 다른 곳에 두려면 `Queue.Route(TSendReport, 'reports', 'mongodb')`로 정하고, `queue:work --connection=mongodb`를 따로 켭니다. 큐의 다른 명령도 `--connection`을 받습니다.

### 두 번 할 수도 있는 일

프로그램이 일을 하다가 죽으면 `DB_QUEUE_RETRY_AFTER`초 뒤에 다른 프로그램이 그 일을 가져갑니다. 그래서 한 일을 두 번 할 수도 있습니다. `Handle`은 두 번 실행해도 괜찮게 만드세요. `Tries`가 1이면 다시 하지 않고 실패로 적습니다.

### 차례로 하기

앞의 일이 끝나야 다음 일을 시작합니다. 하나가 실패하면 나머지는 하지 않고, 두 번째 값의 일을 합니다.

```pascal
Queue.Chain([Download, Resize, Publish], TellAdmin);
```

### 여러 일을 묶기

여러 프로그램이 나누어 하고, 모두 끝난 때를 압니다. 마이그레이션에서 `Queue.CreateBatchTable`을 부릅니다.

```pascal
Batch := Queue.Batch(Jobs).Named('가져오기').OnSuccess(TellUser).OnFailure(TellAdmin).Dispatch;
Percent := Queue.FindBatch(Batch.Id).Progress;
```

- 끝에 할 일도 큐의 일입니다. 그 안에서 `Batch`로 결과를, `Cause`로 오류를 봅니다.
- 하나가 실패하면 묶음이 취소됩니다. `AllowFailures`는 계속합니다. 취소되어도 기다리던 일은 실행되므로 `Handle`에서 `Batch.IsCancelled`를 보고 끝내세요.
- `queue:retry --batch=번호`는 실패한 것만 다시 합니다.
- `UniqueId`는 체인과 묶음에서 보지 않습니다. 체인을 묶음에 넣을 수는 없습니다.

## 이벤트

일어난 일을 알리고, 다른 유닛이 듣습니다. `Paravel.Events`를 씁니다.

```pascal
initialization
  Event.Listen(TOrderShipped, SendReceipt);
  Event.ListenQueued(TOrderShipped, 'update-stock', UpdateStock);
```

```pascal
Shipped := TOrderShipped.Create;
Shipped.Order := Order;
Event.Dispatch(Shipped);
```

`TOrderShipped`는 `TEvent`를 잇고, 듣는 쪽은 `procedure(Event: TEvent)`입니다. `ListenQueued`는 큐에서 실행합니다.

열려 있는 페이지에도 알리려면 [실시간 방송](realtime.md#실시간-방송)을, 모델이 바뀌는 것만 들으려면 [관찰자](models.md#관찰자)를 쓰세요.

## 스케줄

정해진 시간에 하는 일입니다. `Paravel.Schedule`을 씁니다.

```pascal
initialization
  Schedule.Command('cache:prune').DailyAt('03:00');
  Schedule.Call('send-reports', SendReports).Weekdays.At('08:00').WithoutOverlapping;
  Schedule.Job('sync-stock', TSyncStock).EveryFiveMinutes;
```

서버의 cron에 한 줄을 적습니다. cron이 없으면 `schedule:work`를 켜 둡니다.

```text
* * * * * /srv/shop/bin/Shop schedule:run
```

- `Cron('*/5 8-18 * * 1-5')`처럼 직접 적을 수도 있습니다. `schedule:list`는 정한 시간을 보여 줍니다.
- `OnOneServer`는 여러 서버 가운데 한 곳에서만 실행합니다. `CACHE_STORE=database`가 필요합니다.
- 같은 시각의 일은 차례로 실행하므로 오래 걸리는 일은 `Schedule.Job`으로 큐에 넣으세요.
