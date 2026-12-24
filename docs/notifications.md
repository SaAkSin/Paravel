# 알림

[문서 목록](README.md)

한 소식을 메일, 화면의 종, Slack처럼 여러 길로 보냅니다. `Paravel.Notifications`를 씁니다. 알림 하나가 클래스 하나입니다.

```pascal
type
  TInvoicePaid = class(TNotification)
  public
    Invoice: TInvoice;
  protected
    function Via(const Receiver: TData): TStringArray; override;
    function ToMail(const Receiver: TData): TMailable; override;
    function ToDatabase(const Receiver: TData): TData; override;
  end;

function TInvoicePaid.Via(const Receiver: TData): TStringArray;
begin
  Result := ['mail', 'database'];
end;

function TInvoicePaid.ToMail(const Receiver: TData): TMailable;
begin
  Result := MailLines.Title('결제했습니다').Line('고맙습니다.').Action('영수증 보기', Invoice.Url);
end;

function TInvoicePaid.ToDatabase(const Receiver: TData): TData;
begin
  Result := Pairs(['invoice_id', Invoice.Id]);
end;
```

```pascal
Paid := TInvoicePaid.Create;
Paid.Invoice := Invoice;
Notify.Send(User, Paid);
```

- `Notify.Queue`는 [큐](queue.md)에서, `Notify.Later(60, ...)`는 60초 뒤에 보냅니다. 받는 사람과 길마다 일이 하나씩이라 하나가 실패해도 나머지는 갑니다. 내용은 큐에 넣기 전에 만듭니다.
- 받는 사람은 모델이나 모델의 목록입니다. 계정이 없는 사람에게는 `Notify.Route(['mail', 'kim@example.com'], Paid)`로 보냅니다.
- `MailLines`의 모양을 바꾸려면 `resources/views/mail/notification.blade.html`을 만듭니다. `ToMail`은 [메일](mail.md) 클래스도 돌려줄 수 있습니다.

## 길

| `Via`에 적는 이름 | 내용 | 받는 곳 |
| --- | --- | --- |
| `mail` | `ToMail` | `email` 열 |
| `database` | `ToDatabase` | `notifications` 테이블. 마이그레이션에서 `Notify.CreateTable`을 부릅니다 |
| `broadcast` | `ToBroadcast`. 없으면 `ToDatabase` | 비공개 채널 `user.5`([실시간](realtime.md#실시간-방송)) |
| `slack` | `ToSlack` | `slack_route` 열. 없으면 `.env`의 주소 |

받는 곳을 바꾸려면 `RouteFor`를, 마지막에 그만두려면 `ShouldSend`를 바꿉니다. SMS 같은 다른 길은 `RegisterChannel`로 더하고 내용은 `ToChannel`에 씁니다.

Slack은 `.env`에 `SLACK_WEBHOOK_URL`을 적거나, `SLACK_BOT_TOKEN`과 `SLACK_CHANNEL`을 적습니다.

```pascal
Result := SlackMessage.Header('새 주문').Section('*A-17* 주문이 왔습니다.').Button('보기', Url);
```

## 화면에 보여 주기

```pascal
Notes := Notify.UnreadOf(User);
Notify.MarkAllAsRead(User);
```

`ListOf`, `CountUnread`, `Find(User, Id)`도 있습니다. 하나에는 `Data`, `Kind`, `ReadAt`, `MarkAsRead`, `Delete`가 있습니다.
