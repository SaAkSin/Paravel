# 다른 프로그램 실행하기

[문서 목록](README.md)

`Paravel.Process`를 씁니다. 명령은 값의 목록이고 셸을 거치지 않으므로, 사용자가 준 값에 공백이나 `;`가 있어도 한 값으로 갑니다.

```pascal
Answer := Process.Path(Dir).Timeout(120).Run(['git', 'log', '-1', '--format=%H']);
Commit := Trim(Answer.Throw.Output);
```

- `Answer`는 `IProcessResult` 변수입니다. `ExitCode`, `Successful`, `Failed`, `Output`, `ErrorOutput`으로 읽습니다.
- 0이 아닌 종료 코드는 예외가 아닙니다. `Throw`를 부르면 `EProcessFailed`가 됩니다. 프로그램이 없거나 시작하지 못하면 바로 `EProcessFailed`가 납니다.
- 이름만 적은 프로그램은 `PATH`에서 찾습니다. 현재 폴더에서는 찾지 않습니다.
- 파이프나 `*`처럼 셸이 하는 일이 필요하면 `['sh', '-c', 'ls *.txt | wc -l']`로 적습니다. 이때는 사용자가 준 값을 넣지 마세요.

| 하고 싶은 일 | 방법 |
| --- | --- |
| 실행할 폴더 | `Path`. 적지 않으면 프로젝트 폴더 |
| 최대 시간(초) | `Timeout`. 적지 않으면 60, `0`은 제한 없음. 넘기면 끝내고 `EProcessTimeout` |
| 아무것도 쓰지 않는 최대 시간 | `IdleTimeout` |
| 읽을 내용 주기 | `Input(글)` |
| 환경 변수 | `WithEnv(이름, 값)`, `WithoutEnv(이름)` |
| 나오는 대로 받기 | `Receive(메서드)`. 결과에도 남습니다 |
| 출력의 최대 크기 | `MaxOutput(바이트)`. 넘기면 끝내고 `EProcessFailed` |

프로그램은 이 프로그램의 환경 변수를 그대로 받습니다. `.env`의 값은 받지 않으므로, 필요한 것만 `WithEnv`로 줍니다.

## 실행해 두고 주고받기

`Start`는 끝나기를 기다리지 않습니다.

```pascal
Child := Process.Timeout(0).Start(['bin/import']);
Child.Write(Orders + #10);
while Child.ReadLine(Line) do
  ShowProgress(Line);
Child.Wait.Throw;
```

- `ReadLine`은 다음 줄을 기다립니다. `ReadLine(Line, 500)`은 0.5초까지만 기다리므로, 그 사이에 다른 일을 확인할 수 있습니다. `False`이면 `Running`으로 끝났는지 봅니다.
- `CloseInput`은 더 보낼 것이 없다고 알립니다. `Wait`도 알리고 나서 끝나기를 기다립니다.
- `Stop(초)`은 끝내 달라고 하고, 그동안 끝나지 않으면 강제로 끝냅니다. 윈도우즈에서는 바로 강제로 끝냅니다.
- 주고받기와 시간의 확인은 이 함수들을 부르는 동안에만 합니다.
- `Child`를 갖고 있는 변수가 모두 없어지면 프로그램도 끝납니다. 계속 켜 둘 프로그램은 systemd 같은 서비스로 등록하세요.

[큐](queue.md)의 일에서 쓸 때는 `Timeout`을 그 일의 최대 시간보다 짧게 정하세요. 일이 시간을 넘기면 워커가 강제로 끝나고, 실행한 프로그램은 남습니다.

[테스트](testing.md#보내지-않고-확인하기)에서는 `Process.Fake`로 정말 실행하지 않고 답을 정합니다.
