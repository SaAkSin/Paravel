# 캐시와 잠금

[문서 목록](README.md)

계산이 오래 걸리는 값을 얼마 동안 두고 씁니다. `Paravel.Cache`를 씁니다. 시간은 모두 초입니다.

```pascal
function CountOrders(const Key: string): TData;
begin
  Result := TOrder.Count;
end;

Total := Cache.Remember('orders.count', 60, CountOrders).AsInteger;
```

`Get`, `Put`, `Add`, `Has`, `Pull`, `Forget`, `Flush`, `Increment`, `Decrement`, `Touch`도 있습니다. 값은 JSON으로 저장하므로 모델은 맵이 되어 돌아옵니다.

| `CACHE_STORE` | 두는 곳 |
| --- | --- |
| `file` | `storage/cache`. 적지 않으면 이것입니다 |
| `memory` | 프로그램의 메모리. 가장 빠르지만 다시 시작하면 비어 있습니다 |
| `database` | 데이터베이스. 마이그레이션에서 `Cache.CreateTables`를 부릅니다. 서버가 여러 대일 때 씁니다 |

다른 곳에 두려면 `TCacheStore`를 이어 만들고 `RegisterCacheStore`로 등록합니다. `cache:clear`는 모두 지우고, `cache:prune`은 시간이 지난 것을 지웁니다.

## 잠금

한 번에 하나만 해야 하는 일에 씁니다. 저장소가 같으면 다른 서버와도 겹치지 않습니다.

```pascal
Lock := Cache.Lock('import', 120);
if Lock.Get then
  ImportOrders;
```

`Lock`은 `ICacheLock` 변수이고, 함수를 벗어나면 풀립니다. `Block(5)`는 5초까지 기다립니다. 120초가 지나면 프로그램이 멈췄다고 보고 다른 쪽이 가져갈 수 있습니다.
