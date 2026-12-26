# 부하 테스트

[문서 목록](README.md)

모든 Paravel 프로그램에는 `load:test` 명령이 있습니다. 동시에 쓰는 사용자를 1명부터 두 배씩 늘리면서 다음을 알려 줍니다.

- 몇 명이 동시에 써도 빠르게 답하는지
- 요청 하나에 CPU, 메모리, 전송량을 얼마나 쓰는지, 요청이 없을 때는 얼마나 쓰는지
- 한 달에 정한 만큼의 요청을 받으려면 클라우드에서 어떤 서버가 필요하고 얼마가 드는지

```sh
bin/Notes load:test
```

```text
  Without requests: 0.0% of a processor, 7 MB of memory

  Users  Requests/s   Average       95%  Errors  CPU/request   Memory
      1       1,201    0.8 ms    1.0 ms    0.0%      0.66 ms    16 MB
      2       1,416    1.3 ms    1.4 ms    0.0%      1.19 ms    17 MB
  ...
     32       1,642   18.5 ms   25.4 ms    0.0%      1.43 ms    23 MB

  It stays within the limits with 32 users at once.

Cost of 1,000,000 requests in a month
  The busiest time has 10 times as many as the average.

    Server               Price   Requests it takes in a month
  > t3.nano             $10.22                    184,226,531
    t3.micro            $14.96                    257,917,144
  ...
  Traffic  0.7 GB, $0.00
  Total    $10.22 in a month with t3.nano
```

`95%`는 답의 95%가 이 시간 안에 왔다는 뜻입니다. `>`는 요청을 감당하는 서버 가운데 가장 싼 것입니다.

libcurl이 필요합니다. 기본값으로는 약 40초 걸립니다.

## 무엇에 부하를 거나

명령은 시험용 서버를 빈 포트에 하나 더 띄우고, 끝나면 멈춥니다. 돌고 있는 서버는 그대로 둡니다. 시험용 서버는 `.env`의 설정에서 다음만 바꿉니다.

| 바꾸는 것 | 이유 |
| --- | --- |
| SQLite 데이터베이스, 세션, 캐시는 복사본이나 빈 폴더 | 시험이 쓴 자료가 남지 않습니다. 끝나면 지웁니다. |
| `MAIL_MAILER=log` | 메일을 보내지 않습니다. |
| `APP_DEBUG=false` | 서버에 올렸을 때와 같게 합니다. |
| 방문자마다 다른 IP | `throttle`이 모든 방문자를 한 명으로 보지 않습니다. |

다음은 `--force`를 붙여야 합니다.

- `APP_ENV`가 `production`일 때. 같은 컴퓨터의 실제 서비스가 느려질 수 있습니다.
- MySQL, PostgreSQL, MongoDB에 쓰는 시나리오. 시험이 쓴 자료가 그대로 남으므로 시험용 데이터베이스를 정합니다: `DB_DATABASE=load_test bin/Notes load:test --force`
- 다른 컴퓨터에 부하를 거는 `--url`

> 결제, Slack, AI처럼 프로그램이 부르는 다른 서비스는 실제로 불립니다. 그런 주소는 시나리오에 넣지 마세요.

## 시나리오

아무것도 적지 않으면 `GET /`만 요청합니다. `tests/load.json`에 방문자 한 명이 차례로 하는 일을 적습니다. 다른 파일은 `--file=`로 정합니다.

```json
{
  "steps": [
    {"get": "/"},
    {"post": "/login", "form": {"email": "test@example.com", "password": "secret"}},
    {"post": "/notes", "form": {"body": "메모 {n}"}},
    {"get": "/api/notes", "headers": {"Authorization": "Bearer 토큰"}},
    {"post": "/api/notes", "json": {"body": "메모 {n}"}}
  ],
  "users": 50,
  "p95": 300,
  "month": 3000000,
  "budget": 20
}
```

- `get`, `post`, `put`, `patch`, `delete`에 주소를 적습니다. 본문은 `form`이나 `json`입니다.
- 쿠키를 유지하므로 로그인한 뒤의 화면도 시험합니다. 마지막까지 하면 새 방문자가 되어 처음부터 다시 합니다. CSRF 토큰은 필요 없습니다.
- `{n}`은 요청마다 다른 숫자입니다. 겹치면 안 되는 값에 씁니다.
- 다른 주소로 보내는 답은 따라가지 않습니다. 옮겨 간 화면도 재려면 다음 단계로 적습니다.
- 브라우저가 함께 받는 CSS와 이미지도 요청과 전송량에 넣으려면 그 주소를 적습니다.
- 답이 400 이상이면 실패로 셉니다. 시작하기 전에 모든 단계를 한 번씩 해 보고, 실패하면 멈춥니다.

## 설정

파일에 적거나 `--users=50`처럼 붙입니다. 둘 다 있으면 붙인 것을 씁니다.

| 이름 | 기본값 | 뜻 |
| --- | --- | --- |
| `users` | 32 | 동시에 쓰는 사용자를 여기까지 늘립니다. 최대 1000 |
| `seconds` | 5 | 단계마다 걸리는 시간(초) |
| `pause` | 0 | 요청과 요청 사이에 쉬는 시간(초). 0이면 쉬지 않으므로 사용자 한 명이 실제 사람 여러 명의 부하를 냅니다. |
| `p95` | 500 | 답의 95%가 와야 하는 시간(ms) |
| `errors` | 1 | 실패해도 되는 요청(%) |
| `month` | 1000000 | 한 달에 받을 요청 |
| `peak` | 10 | 가장 바쁠 때 요청이 평균의 몇 배인지 |
| `slower` | 1 | 서버의 CPU가 이 컴퓨터보다 몇 배 느린지 |
| `budget` | 0 | 한 달 예산. 0이면 확인하지 않습니다. |

`--json`은 결과를 JSON으로만 씁니다. `--json-lines`는 [진행하는 대로](#다른-프로그램에서-실행하기) JSON을 한 줄씩 씁니다.

`--url=https://staging.example.com --force`는 이미 떠 있는 서버에 부하를 겁니다. 이때는 그 서버의 CPU와 메모리를 알 수 없어서 속도와 전송량만 나옵니다. 모든 요청이 한 IP에서 가므로 `throttle`이 있는 주소는 429로 실패할 수 있습니다.

## 자동으로 확인하기

`p95`, `errors`, `budget` 가운데 하나라도 넘으면 이유를 쓰고 종료 코드 1로 끝납니다. 배포하기 전에 실행하면 느려지거나 비싸진 버전을 걸러 냅니다.

```sh
bin/Notes load:test --users=16 --p95=200 --budget=15 && ./deploy.sh
```

## 다른 프로그램에서 실행하기

`--json-lines`를 붙이면 일이 있을 때마다 JSON 한 줄을 바로 씁니다. `event`가 무엇인지 알려 줍니다.

| `event` | 언제 | 값 |
| --- | --- | --- |
| `start` | 시작할 때 | `url`, `steps`, 예정된 `users`의 목록, `seconds`, `p95`, `errors`, `month`, `budget`, `currency` |
| `idle` | 요청이 없을 때를 잰 뒤. `--url`이면 없습니다 | `cpuPercent`, `memoryMB` |
| `stage` | 단계가 끝날 때마다 | `users`, `requests`, `failed`, `perSecond`, `averageMs`, `p95Ms`, `bytesPerRequest`, `cpuMsPerRequest`, `memoryMB`, `stepsP95Ms`, 실패가 있으면 마지막 `error` |
| `result` | 끝났을 때 | `--json`과 같은 내용 |
| `error` | 시작하지 못했거나 도중에 멈췄을 때 | `message` |

기준을 넘었을 때와 `error`일 때 종료 코드는 1입니다. `SIGTERM`이나 `Ctrl+C`로 멈추면 시험용 서버와 복사본을 정리하고 끝납니다.

## 비용을 계산하는 방법

서버마다 세 가지를 모두 지키면서 받을 수 있는 요청을 계산합니다.

- **늘 쓰는 CPU:** 요청이 없을 때 쓰는 것과 평균 요청이 쓰는 것을 더해 서버가 계속 낼 수 있는 CPU를 넘지 않습니다. T3 서버는 CPU가 2개여도 계속 쓸 수 있는 것은 `t3.nano`에서 0.1개, `t3.micro`에서 0.2개뿐이고, 그보다 쓰면 돈을 더 냅니다.
- **가장 바쁠 때의 CPU:** 평균의 `peak`배를 받을 때 CPU의 70%를 넘지 않습니다.
- **메모리:** 가장 많이 쓴 메모리에 운영체제의 몫 256MB를 더합니다.

기본 가격은 2026년 12월의 AWS 서울 리전 온디맨드 가격입니다. 서버에 디스크 20GB(gp3)와 공인 IPv4 주소를 더했고, 나가는 전송량은 한 달 100GB가 넘으면 GB당 0.126달러입니다. 세금은 없습니다. 가격은 바뀌므로 [AWS의 가격표](https://aws.amazon.com/ec2/pricing/on-demand/)를 확인하세요.

다른 클라우드를 쓰면 `tests/load.json`에 가격을 적습니다. 적은 것만 바뀝니다.

```json
{
  "prices": {
    "note": "우리 회사의 서버, 2026년 12월",
    "currency": "₩",
    "extra": 0,
    "traffic": 100,
    "free": 1000,
    "servers": [
      {"name": "small", "cpu": 1, "memory": 1, "price": 10000},
      {"name": "large", "cpu": 2, "base": 0.4, "memory": 4, "price": 30000}
    ]
  }
}
```

`price`와 `extra`는 한 달 가격, `traffic`은 GB당 가격, `free`는 공짜 전송량(GB)입니다. `memory`는 GB이고, `base`는 계속 쓸 수 있는 CPU의 수입니다. `base`가 없으면 `cpu`를 모두 계속 쓸 수 있는 서버입니다.

## 결과를 읽을 때 알아 둘 것

- **이 컴퓨터의 CPU로 잰 값입니다.** Mac은 보통 클라우드 서버보다 빠릅니다. 정확한 값은 쓰려는 서버에서 실행해야 나옵니다. 그럴 수 없으면 `slower`를 적습니다.
- 부하를 거는 쪽도 같은 컴퓨터의 CPU를 씁니다. 그래서 `Requests/s`는 실제 한계보다 작을 수 있습니다. 비용은 서버 프로그램이 쓴 CPU만으로 계산합니다.
- 큰 서버의 요청 수는 CPU만 보고 늘린 값입니다. SQLite는 한 번에 하나만 쓰므로 쓰기가 많으면 그만큼 늘지 않습니다.
- MySQL, PostgreSQL, MongoDB와 앞에 둔 nginx, `queue:work`가 쓰는 것은 들어 있지 않습니다.
- 자료를 더하는 시나리오는 단계마다 SQLite의 새 복사본으로 시작합니다. 그래도 한 단계 안에서는 자료가 쌓이므로, 페이지를 나누지 않은 목록이 있으면 `seconds`가 길수록 비용이 크게 나옵니다. 다른 데이터베이스에서는 단계를 넘어 계속 쌓입니다.
