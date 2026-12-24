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

모델이 바뀌는 것만 들으려면 [관찰자](models.md#관찰자)를 쓰세요.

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
