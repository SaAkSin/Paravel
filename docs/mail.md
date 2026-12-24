# 메일

[문서 목록](README.md)

메일 하나를 클래스 하나로 씁니다. `Paravel.Mail`을 씁니다.

```pascal
procedure TWelcome.Build;
begin
  Subject := '환영합니다';
  View('mail.welcome', ['user', User]);
  Attach(BasePath('storage/app/guide.pdf'));
end;
```

`TWelcome`은 `TMailable`을 잇고, `User` 같은 값은 속성으로 둡니다.

```pascal
Welcome := TWelcome.Create;
Welcome.User := User;
Mail.SendTo(User, Welcome);
```

- 받는 사람은 주소, `'Kim <kim@example.com>'`, `email`과 `name`이 있는 모델, 또는 이들의 목록입니다.
- `QueueTo`는 [큐](queue.md)에서, `LaterTo(60, ...)`는 60초 뒤에 보냅니다.
- `Cc`, `Bcc`, `ReplyTo`, `From`, `Header`가 있고, `PlainView`는 HTML을 보여 주지 않는 프로그램에 줄 글입니다.

## 보내는 곳

| 이름 | 적지 않으면 | 뜻 |
| --- | --- | --- |
| `MAIL_MAILER` | `log` | `smtp`는 정말 보내고, `log`는 로그에만 적습니다 |
| `MAIL_HOST`, `MAIL_PORT` | `127.0.0.1`, `2525` | 메일 서버 |
| `MAIL_USERNAME`, `MAIL_PASSWORD` | 없음 | 메일 서버의 사용자 |
| `MAIL_ENCRYPTION` | 서버에 있으면 TLS | `tls`는 STARTTLS, `ssl`은 465번 포트처럼 처음부터, `none`은 쓰지 않음 |
| `MAIL_FROM_ADDRESS`, `MAIL_FROM_NAME` | `hello@example.com`, `APP_NAME` | 보내는 사람 |

API로 보내는 서비스는 `RegisterMailer('이름', 함수)`로 더하고 `MAIL_MAILER`에 그 이름을 적습니다.
