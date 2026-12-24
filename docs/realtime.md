# 스트리밍과 실시간 방송

[문서 목록](README.md)

## 만드는 대로 보내기

긴 응답을 다 만들기 전에 보내기 시작합니다. `Paravel.Http`에 있습니다.

```pascal
procedure ExportOrders(Output: TOutput);
var
  Order: TOrder;
begin
  for Order in TOrder.Query.Get do
    if not Output.WriteLine(Order.Number + ',' + IntToStr(Order.Total)) then
      Exit;
end;

Result := StreamDownload(ExportOrders, 'orders.csv');
```

`Write`와 `Wait`는 브라우저가 떠나면 `False`를 돌려줍니다. 응답의 앞부분을 이미 보냈으므로 이 안에서 바꾼 세션은 저장되지 않고, 오류가 나도 오류 페이지로 바뀌지 않습니다.

## 서버가 보내는 이벤트(SSE)

```pascal
procedure Progress(Output: TOutput);
begin
  while Output.Event(Pairs(['done', CountDone]), 'progress') and Output.Wait(1000) do;
end;

Result := EventStream(Progress);
```

```js
new EventSource('/progress').addEventListener('progress', (e) => console.log(JSON.parse(e.data)))
```

스트림은 작업 스레드를 차지하지 않습니다. 한꺼번에 열 수 있는 수는 `SERVER_STREAMS`이고, 넘으면 503으로 답합니다.

## 실시간 방송

서버에서 일어난 일을 열려 있는 페이지에 바로 알립니다. `Paravel.Broadcast`를 씁니다. Pusher와 같은 규약의 웹소켓이라 Laravel Echo를 그대로 쓰고, 다른 프로그램은 필요 없습니다.

먼저 `.env`에 키를 만듭니다.

```sh
bin/Shop broadcast:key
```

라우트에 주소를 더하고, 누가 들을 수 있는지 정합니다.

```pascal
function MaySeeOrder(User: TModel; const Params: TData): TData;
begin
  Result := TOrder.Where('id', Params['id']).Where('user_id', User.Key).Exists;
end;

Broadcast.Routes(['web', 'auth']);
Broadcast.Channel('orders.{id}', MaySeeOrder);
```

[이벤트](queue.md#이벤트)에 채널을 적으면 `Event.Dispatch`가 브라우저에도 보냅니다. `published` 속성이 함께 갑니다.

```pascal
function TOrderShipped.BroadcastOn: TStringArray;
begin
  Result := [PrivateChannel('orders.' + Order.Key.AsString)];
end;
```

- 이름은 `BroadcastAs`, 내용은 `BroadcastWith`로 바꿉니다. 큐를 거치지 않으려면 `BroadcastNow`가 `True`를 돌려주게 합니다.
- `Shipped.ToOthers`는 이 요청을 보낸 브라우저를 뺍니다.
- `PresenceChannel`은 듣는 사람끼리 서로 보입니다. 확인 함수가 돌려준 맵이 다른 사람에게 갑니다.
- 이벤트 클래스 없이 `Broadcast.Send(['news'], 'Published', Data)`로 보낼 수도 있습니다.

### 브라우저

`npm install laravel-echo pusher-js` 뒤에 이렇게 씁니다.

```js
import Echo from 'laravel-echo'
import Pusher from 'pusher-js'

window.Pusher = Pusher
window.Echo = new Echo({
  broadcaster: 'reverb',
  key: document.querySelector('meta[name=broadcast-key]').content,
  wsHost: location.hostname,
  wsPort: location.port || 80,
  wssPort: location.port || 443,
  forceTLS: location.protocol === 'https:',
  enabledTransports: ['ws', 'wss'],
})

Echo.private('orders.5').listen('.OrderShipped', (e) => console.log(e))
```

페이지의 `head`에 `<meta name="csrf-token" content="{{ csrf_token() }}">`와 `<meta name="broadcast-key" content="{{ broadcast_key() }}">`를 넣습니다. 이벤트 이름 앞에는 점을 찍습니다.

[Livewire](livewire.md) 컴포넌트는 `Define`에서 듣습니다.

```pascal
Listen('echo-private:orders.{orderId},.OrderShipped', Reload);
```

### 설정

| 이름 | 적지 않으면 | 뜻 |
| --- | --- | --- |
| `BROADCAST_CONNECTION` | `null` | `server`는 이 서버의 웹소켓, `pusher`는 같은 규약의 다른 서비스, `log`는 로그 |
| `BROADCAST_APP_ID`, `BROADCAST_APP_KEY`, `BROADCAST_APP_SECRET` | `paravel`, 없음, 없음 | `broadcast:key`가 만듭니다 |
| `BROADCAST_URL` | 없음 | `pusher`일 때 그 서비스의 주소 |
| `BROADCAST_SERVERS` | `APP_URL` | 서버가 여러 대일 때 모든 서버의 주소. 쉼표로 잇습니다 |

`queue:work`와 다른 명령은 HTTP로 서버에 알리므로 `APP_URL`이 서버에 닿는 주소여야 합니다.

## 프록시

nginx 뒤에 둘 때는 웹소켓과 스트리밍을 위해 몇 줄이 더 필요합니다.

```nginx
location / {
    proxy_pass http://127.0.0.1:8000;
    proxy_http_version 1.1;
    proxy_set_header Host $http_host;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection $connection_upgrade;
    proxy_buffering off;
    proxy_read_timeout 120s;
}
```

`http` 블록에는 이것을 넣습니다.

```nginx
map $http_upgrade $connection_upgrade {
    default upgrade;
    ''      '';
}
```
