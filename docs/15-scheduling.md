# 15. 스케줄링 — Pod가 놓일 노드 정하기

**이 장을 마치면**

- 스케줄러가 노드를 고르는 과정을 설명할 수 있습니다.
- nodeSelector와 nodeAffinity의 차이를 설명하고, 상황에 맞는 것을 골라 쓸 수 있습니다.
- taint/toleration으로 전용 노드를 만들 수 있습니다.
- podAffinity, podAntiAffinity로 Pod를 서로 붙이거나 흩어 놓을 수 있습니다.
- `FailedScheduling` 메시지를 읽고 Pod가 `Pending`인 이유를 찾을 수 있습니다.

---

## 1. 스케줄러는 어떻게 노드를 고르나

지금까지는 Pod를 만들면 "어딘가의 노드"에 알아서 떴습니다. 그 "알아서"를 하는 것이 **스케줄러**입니다.

![스케줄러의 두 단계](../images/15-scheduler.svg)

1. **걸러 내기**: 이 Pod를 실행할 수 없는 노드를 제외합니다.
2. **점수 매기기**: 남은 노드 중 가장 적당한 노드를 고릅니다.

걸러 내고 나서 **남는 노드가 하나도 없으면** Pod는 `Pending`에 머물고, Events에 `FailedScheduling`이 남습니다. [01장](01-pod.md)에서 이미 한 번 봤습니다.

대부분의 Pod는 스케줄러에게 맡기면 됩니다. 하지만 이런 요구가 생기면 직접 조건을 걸어야 합니다.

- GPU나 SSD가 달린 **특정 노드에만** 띄우고 싶다.
- 어떤 노드는 **특정 팀 전용**으로 쓰고 싶다.
- 같은 앱의 Pod가 **한 노드에 몰리지 않게** 하고 싶다.

## 2. 조건을 거는 방법

![노드를 고르는 두 방향](../images/15-scheduling.svg)

| 방법 | 어디에 적나 | 뜻 | 방향 |
|---|---|---|---|
| **nodeSelector** | Pod | "이 레이블이 있는 노드로 가겠다" | Pod → 노드 (끌어당김) |
| **nodeAffinity** | Pod | nodeSelector의 확장판. "ssd 또는 nvme", "가능하면"(선호) 같은 조건도 쓸 수 있다 | Pod → 노드 (끌어당김) |
| **taint** | 노드 | "허가 없는 Pod는 오지 마라" | 노드 → Pod (밀어냄) |
| **toleration** | Pod | "그 taint가 있어도 나는 들어갈 수 있다"는 허가증 | taint와 짝 |
| **podAffinity** | Pod | "이런 Pod가 있는 노드로 가겠다" | Pod ↔ Pod (붙임) |
| **podAntiAffinity** | Pod | "이런 Pod가 있는 노드는 피하겠다" | Pod ↔ Pod (떨어뜨림) |

이름이 비슷해서 헷갈리기 쉬운데, **무엇을 보고 고르는가**로 나누면 간단합니다.

- **노드의 레이블**을 보고 고른다 → nodeSelector, nodeAffinity (3절, 4절)
- **노드의 taint**를 보고 걸러진다 → taint와 toleration (5절)
- **그 노드에 이미 떠 있는 Pod의 레이블**을 보고 고른다 → podAffinity, podAntiAffinity (6절)

> **이 장의 실습에 대해**: 노드에 레이블과 taint를 붙였다 뗍니다. 노드는 모두가 함께 쓰는 자원이니 각 실습 끝의 **되돌리기 명령을 빠뜨리지 마세요.**

실습에 쓸 워커 노드 두 대를 변수에 담아 둡니다. (`$NODE2`는 4절에서만 씁니다.)

```bash
NODE=$(kubectl get nodes -l '!node-role.kubernetes.io/control-plane' -o jsonpath='{.items[0].metadata.name}')
NODE2=$(kubectl get nodes -l '!node-role.kubernetes.io/control-plane' -o jsonpath='{.items[1].metadata.name}')
echo $NODE $NODE2
```

```
oks2.dd.io oks3.dd.io
```

## 3. 실습 ① — nodeSelector: 특정 노드로 보내기

`disktype=ssd` 레이블이 붙은 노드에만 가겠다는 Deployment입니다. ([examples/15-scheduling/nodeselector.yaml](../examples/15-scheduling/nodeselector.yaml))

```yaml
    spec:
      nodeSelector:
        disktype: ssd              # Pod가 노드를 고른다
```

아직 그런 레이블이 붙은 노드가 없는 상태에서 만들어 봅니다.

```bash
kubectl apply -f examples/15-scheduling/nodeselector.yaml
sleep 4
kubectl get pod -o wide
```

```
NAME                       READY   STATUS    RESTARTS   AGE   IP       NODE     ...
ssd-app-68b6cbd544-8kvm6   0/1     Pending   0          4s    <none>   <none>   ...
ssd-app-68b6cbd544-bckwz   0/1     Pending   0          4s    <none>   <none>   ...
ssd-app-68b6cbd544-ppt4m   0/1     Pending   0          4s    <none>   <none>   ...
```

전부 `Pending`이고 `NODE`가 비어 있습니다. 노드에 레이블을 붙입니다.

```bash
kubectl label node $NODE disktype=ssd
kubectl rollout status deployment/ssd-app
kubectl get pod -o wide
```

```
NAME                       READY   STATUS    RESTARTS   AGE   IP               NODE         ...
ssd-app-68b6cbd544-8kvm6   1/1     Running   0          6s    192.168.30.208   oks2.dd.io   ...
ssd-app-68b6cbd544-bckwz   1/1     Running   0          6s    192.168.30.209   oks2.dd.io   ...
ssd-app-68b6cbd544-ppt4m   1/1     Running   0          6s    192.168.30.210   oks2.dd.io   ...
```

기다리던 Pod 3개가 **모두 그 노드**에 떴습니다. 스케줄러는 `Pending`인 Pod를 계속 다시 시도하고 있었고, 조건에 맞는 노드가 생기자 바로 배치했습니다.

nodeSelector에 대해 기억할 것은 세 가지입니다.

- **레이블이 정확히 같은 노드**만 고릅니다. `disktype: ssd`라고 적으면 `disktype=ssd`인 노드뿐입니다.
- 여러 줄을 적으면 **모두 만족하는(AND)** 노드만 고릅니다. "ssd 또는 nvme" 같은 조건은 쓸 수 없습니다.
- **필수 조건**입니다. 맞는 노드가 없으면 방금 본 것처럼 `Pending`으로 기다립니다.

**되돌리기**

```bash
kubectl delete -f examples/15-scheduling/nodeselector.yaml
kubectl label node $NODE disktype-
```

## 4. nodeAffinity — nodeSelector로 부족할 때

nodeSelector는 단순해서 좋지만, 이런 요구는 표현하지 못합니다.

- 디스크가 `ssd` **또는** `nvme`인 노드면 된다.
- `gpu` 레이블이 **없는** 노드로만 보내고 싶다.
- **가능하면** ssd 노드에 두되, 자리가 없으면 다른 노드라도 괜찮다.

이럴 때 쓰는 것이 **nodeAffinity**입니다. 하는 일은 nodeSelector와 같습니다(노드의 레이블을 보고 고른다). 조건을 쓰는 방법이 더 풍부할 뿐입니다.

![nodeSelector와 nodeAffinity](../images/15-node-affinity.svg)

### 4-1. nodeSelector와 nodeAffinity 비교

| | nodeSelector | nodeAffinity |
|---|---|---|
| 보는 것 | 노드의 레이블 | 노드의 레이블 (같다) |
| 조건 쓰는 법 | `키: 값` — "같다"만 | 연산자: `In`, `NotIn`, `Exists`, `DoesNotExist`, `Gt`, `Lt` |
| "A 또는 B" | 쓸 수 없다 | 쓸 수 있다 (`values`에 여러 값, 또는 조건 묶음 여러 개) |
| "~가 아닌 노드" | 쓸 수 없다 | 쓸 수 있다 (`NotIn`, `DoesNotExist`) |
| 필수 / 선호 | **필수만** | **필수**(`required...`)와 **선호**(`preferred...`) 둘 다 |
| 맞는 노드가 없으면 | `Pending` | 필수는 `Pending`, 선호는 다른 노드에 배치 |
| YAML 길이 | 2줄 | 8줄 이상 |

두 가지를 **한 Pod에 함께 적으면 둘 다 만족하는(AND)** 노드만 고릅니다.

> **무엇을 쓸까?** "이 레이블이 붙은 노드로 보낸다"가 전부라면 **nodeSelector**가 읽기 쉽고 충분합니다.
> "또는", "~가 아닌", "가능하면" 중 하나라도 필요해지면 **nodeAffinity**로 바꿉니다.

### 4-2. YAML 읽는 법

같은 조건(`disktype=ssd`인 노드로만)을 두 방법으로 적으면 이렇습니다.

```yaml
# nodeSelector
    spec:
      nodeSelector:
        disktype: ssd
```

```yaml
# nodeAffinity (필수)
    spec:
      affinity:
        nodeAffinity:
          requiredDuringSchedulingIgnoredDuringExecution:
            nodeSelectorTerms:
            - matchExpressions:
              - key: disktype
                operator: In
                values:
                - ssd
```

`matchExpressions`의 조건 한 줄은 **키 + 연산자 + 값 목록**으로 이루어집니다.

| 연산자(operator) | 뜻 | 예 |
|---|---|---|
| `In` | 레이블 값이 목록 중 하나다 | `disktype In (ssd, nvme)` |
| `NotIn` | 레이블 값이 목록에 없다 (레이블이 아예 없는 노드도 해당) | `disktype NotIn (hdd)` |
| `Exists` | 그 키의 레이블이 있다 (값은 상관없음, `values`를 적지 않는다) | `gpu Exists` |
| `DoesNotExist` | 그 키의 레이블이 없다 (`values`를 적지 않는다) | `gpu DoesNotExist` |
| `Gt` / `Lt` | 레이블 값(정수)이 주어진 수보다 크다 / 작다 | `cpu-count Gt (8)` |

조건을 여러 개 적을 때는 **어디에 나란히 적느냐**에 따라 "그리고"와 "또는"이 갈립니다.

```yaml
            nodeSelectorTerms:
            - matchExpressions:            # 묶음 ①: 아래 두 조건을 모두 만족 (AND)
              - key: disktype              #   disktype이 ssd 또는 nvme 이고
                operator: In
                values: [ssd, nvme]
              - key: gpu                   #   gpu 레이블이 없는 노드
                operator: DoesNotExist
            - matchExpressions:            # 묶음 ②: 묶음끼리는 하나만 만족해도 된다 (OR)
              - key: dedicated             #   dedicated=edu 인 노드
                operator: In
                values: [edu]
```

이 예는 "**(ssd/nvme 디스크이면서 GPU가 없는 노드) 또는 (dedicated=edu 노드)**"라는 뜻입니다.

- `matchExpressions` **안의** 조건들 → 모두 만족 (**AND**)
- `nodeSelectorTerms` **아래의** 묶음들 → 하나만 만족 (**OR**)
- `values` **안의** 값들 → 하나만 같으면 됨 (**OR**)

### 4-3. 실습 ② — 필수 조건: "ssd 또는 nvme"

노드 두 대에 서로 다른 레이블을 붙입니다.

```bash
kubectl label node $NODE disktype=ssd
kubectl label node $NODE2 disktype=nvme
kubectl get nodes -L disktype
```

```
node/oks2.dd.io labeled
node/oks3.dd.io labeled
NAME         STATUS   ROLES           AGE    VERSION    DISKTYPE
oks1.dd.io   Ready    control-plane   553d   v1.29.15
oks2.dd.io   Ready    <none>          553d   v1.29.15   ssd
oks3.dd.io   Ready    <none>          553d   v1.29.15   nvme
oks4.dd.io   Ready    <none>          553d   v1.29.15
oks5.dd.io   Ready    <none>          553d   v1.29.15
```

`disktype`이 `ssd` 또는 `nvme`인 노드에만 가겠다는 Deployment입니다. ([examples/15-scheduling/nodeaffinity-required.yaml](../examples/15-scheduling/nodeaffinity-required.yaml))

```yaml
      affinity:
        nodeAffinity:
          requiredDuringSchedulingIgnoredDuringExecution:    # 필수: 맞는 노드가 없으면 Pending
            nodeSelectorTerms:
            - matchExpressions:
              - key: disktype
                operator: In       # 값이 목록 중 하나이면 된다
                values:
                - ssd
                - nvme
```

```bash
kubectl apply -f examples/15-scheduling/nodeaffinity-required.yaml
kubectl rollout status deployment/fast-app
kubectl get pod -l app=fast-app -o wide --sort-by=.spec.nodeName
```

```
NAME                        READY   STATUS    RESTARTS   AGE   IP                NODE         ...
fast-app-84f96b6484-2lw79   1/1     Running   0          2s    192.168.30.225    oks2.dd.io   ...
fast-app-84f96b6484-42tj2   1/1     Running   0          2s    192.168.30.228    oks2.dd.io   ...
fast-app-84f96b6484-5hrjt   1/1     Running   0          2s    192.168.201.100   oks3.dd.io   ...
fast-app-84f96b6484-vfnpd   1/1     Running   0          2s    192.168.201.104   oks3.dd.io   ...
```

Pod 4개가 **레이블을 붙인 두 노드에만** 나뉘어 떴습니다. 레이블이 없는 `oks4`, `oks5`에는 하나도 없습니다.
3절의 nodeSelector였다면 `ssd` 노드 한 대밖에 쓰지 못했을 것입니다.

"필수"이므로 nodeSelector와 마찬가지로, 맞는 노드가 하나도 없으면 Pod는 `Pending`이 되고 Events에 똑같은 메시지가 남습니다.

```text
0/5 nodes are available: 1 node(s) had untolerated taint {node-role.kubernetes.io/control-plane: }, 4 node(s) didn't match Pod's node affinity/selector.
```

**되돌리기** — Deployment를 지우고 두 노드의 레이블을 뗍니다.

```bash
kubectl delete -f examples/15-scheduling/nodeaffinity-required.yaml
kubectl label node $NODE disktype-
kubectl label node $NODE2 disktype-
```

### 4-4. 실습 ③ — 선호 조건: "가능하면 ssd"

이번에는 같은 조건을 **선호**로 겁니다. ([examples/15-scheduling/nodeaffinity-preferred.yaml](../examples/15-scheduling/nodeaffinity-preferred.yaml))

```yaml
      affinity:
        nodeAffinity:
          preferredDuringSchedulingIgnoredDuringExecution:   # 선호: 맞는 노드가 없어도 배치한다
          - weight: 100            # 1~100. 조건에 맞는 노드에 더해 줄 점수
            preference:
              matchExpressions:
              - key: disktype
                operator: In
                values:
                - ssd
```

필수 조건과 모양이 조금 다릅니다. `nodeSelectorTerms` 대신 **`weight`(가중치)와 `preference`(조건)** 의 목록을 적습니다.
선호 조건을 여러 개 적으면, 스케줄러는 노드마다 만족하는 조건의 `weight`를 더해서 점수가 높은 노드를 우선합니다.

지금은 `disktype=ssd` 레이블이 붙은 노드가 **하나도 없습니다.** 이 상태로 만들어 봅니다.

```bash
kubectl apply -f examples/15-scheduling/nodeaffinity-preferred.yaml
kubectl rollout status deployment/prefer-ssd
kubectl get pod -l app=prefer-ssd -o wide --sort-by=.spec.nodeName
```

```
NAME                          READY   STATUS    RESTARTS   AGE   IP                NODE         ...
prefer-ssd-75fdcd9744-d5pz6   1/1     Running   0          1s    192.168.30.240    oks2.dd.io   ...
prefer-ssd-75fdcd9744-q9zcv   1/1     Running   0          1s    192.168.201.106   oks3.dd.io   ...
prefer-ssd-75fdcd9744-j2txb   1/1     Running   0          1s    192.168.139.115   oks4.dd.io   ...
prefer-ssd-75fdcd9744-qgtbs   1/1     Running   0          1s    192.168.96.75     oks5.dd.io   ...
```

3절에서는 전부 `Pending`이었는데, 이번에는 **조건에 맞는 노드가 없어도 그냥 떴습니다.** 선호 조건은 1절 그림의 "걸러 내기"가 아니라 "점수 매기기" 단계에서만 쓰이기 때문입니다.

이제 노드에 레이블을 붙여 봅니다.

```bash
kubectl label node $NODE disktype=ssd
sleep 3
kubectl get pod -l app=prefer-ssd -o wide --sort-by=.spec.nodeName
```

```
node/oks2.dd.io labeled
NAME                          READY   STATUS    RESTARTS   AGE   IP                NODE         ...
prefer-ssd-75fdcd9744-d5pz6   1/1     Running   0          4s    192.168.30.240    oks2.dd.io   ...
prefer-ssd-75fdcd9744-q9zcv   1/1     Running   0          4s    192.168.201.106   oks3.dd.io   ...
prefer-ssd-75fdcd9744-j2txb   1/1     Running   0          4s    192.168.139.115   oks4.dd.io   ...
prefer-ssd-75fdcd9744-qgtbs   1/1     Running   0          4s    192.168.96.75     oks5.dd.io   ...
```

**아무 일도 일어나지 않습니다.** 이미 떠 있는 Pod는 더 좋은 노드가 생겨도 옮겨 가지 않습니다. 조건 이름 뒤쪽의 `IgnoredDuringExecution`("실행 중에는 무시한다")이 바로 이 뜻입니다.
조건은 Pod가 **새로 배치될 때만** 적용됩니다. Pod를 새로 만들게 해 봅니다.

```bash
kubectl rollout restart deployment/prefer-ssd
kubectl rollout status deployment/prefer-ssd
sleep 3
kubectl get pod -l app=prefer-ssd -o wide --sort-by=.spec.nodeName
```

```
NAME                         READY   STATUS    RESTARTS   AGE   IP               NODE         ...
prefer-ssd-bfd49b67c-gl6fh   1/1     Running   0          5s    192.168.30.229   oks2.dd.io   ...
prefer-ssd-bfd49b67c-hxlnq   1/1     Running   0          5s    192.168.30.194   oks2.dd.io   ...
prefer-ssd-bfd49b67c-lzfdh   1/1     Running   0          4s    192.168.30.204   oks2.dd.io   ...
prefer-ssd-bfd49b67c-crgvm   1/1     Running   0          4s    192.168.96.103   oks5.dd.io   ...
```

새로 만들어진 Pod 4개 중 3개가 `ssd` 노드(`oks2`)로 갔습니다. 하지만 **전부는 아닙니다.** 하나는 `oks5`에 떴습니다(몇 개가 어디로 가는지는 실행할 때마다 조금씩 다릅니다).
스케줄러는 선호 조건 말고도 "Pod를 여러 노드에 고르게 나눈다", "자원이 여유로운 노드를 고른다" 같은 점수를 함께 더하기 때문입니다.
선호는 **보장이 아니라 우선순위**입니다. 반드시 그 노드여야 한다면 필수 조건을 써야 합니다.

| | 필수 (`required...`) | 선호 (`preferred...`) |
|---|---|---|
| 스케줄러의 단계 | 걸러 내기 | 점수 매기기 |
| 맞는 노드가 없으면 | `Pending` | 다른 노드에 배치 |
| 맞는 노드가 있으면 | 반드시 그 노드 | 대체로 그 노드 (보장은 아님) |
| 알맞은 곳 | GPU처럼 **없으면 실행이 안 되는** 조건 | 빠른 디스크처럼 **있으면 좋은** 조건 |

필수와 선호는 함께 쓸 수도 있습니다. "ssd 또는 nvme 노드에만(필수), 그중에서는 가능하면 nvme로(선호)" 같은 식입니다.

**되돌리기**

```bash
kubectl delete -f examples/15-scheduling/nodeaffinity-preferred.yaml
kubectl label node $NODE disktype-
```

## 5. 실습 ④ — taint와 toleration: 전용 노드 만들기

nodeSelector와 nodeAffinity는 "내 Pod를 그 노드로 보내는" 것까지만 합니다. **다른 Pod가 그 노드에 오는 것은 막지 못합니다.**
노드를 특정 용도 전용으로 쓰려면, 노드 쪽에서 다른 Pod를 밀어내야 합니다. 그것이 taint입니다.

### 5-1. 지금 있는 taint 보기

```bash
kubectl describe nodes | grep -E '^Name:|^Taints:'
```

```
Name:               oks1.dd.io
Taints:             node-role.kubernetes.io/control-plane:NoSchedule
Name:               oks2.dd.io
Taints:             <none>
...
```

컨트롤 플레인 노드에는 이미 taint가 있습니다. 지금까지 우리 Pod가 한 번도 `oks1`에 뜨지 않은 이유입니다. taint의 형식은 **`키=값:효과`** 입니다(값은 생략할 수 있습니다).

| 효과(effect) | 의미 |
|---|---|
| `NoSchedule` | toleration이 없는 Pod는 **새로 배치하지 않는다.** 이미 있는 Pod는 그대로 둔다 |
| `PreferNoSchedule` | 가능하면 배치하지 않는다 (다른 곳이 없으면 배치한다) |
| `NoExecute` | 새로 배치하지 않고, **이미 실행 중인 Pod도 내보낸다** |

### 5-2. 노드에 taint 붙이기

```bash
kubectl taint node $NODE dedicated=edu:NoSchedule
kubectl describe node $NODE | grep Taints
```

```
node/oks2.dd.io tainted
Taints:             dedicated=edu:NoSchedule
```

아무 조건 없는 평범한 Deployment(Pod 8개)를 만들어 봅니다. ([examples/15-scheduling/web.yaml](../examples/15-scheduling/web.yaml))

```bash
kubectl apply -f examples/15-scheduling/web.yaml
kubectl rollout status deployment/web
kubectl get pod -o wide --sort-by=.spec.nodeName
```

```
NAME                   READY   STATUS    RESTARTS   AGE   IP                NODE         ...
web-76f47dbd5b-85c6r   1/1     Running   0          2s    192.168.201.91    oks3.dd.io   ...
web-76f47dbd5b-dt7hk   1/1     Running   0          2s    192.168.201.90    oks3.dd.io   ...
web-76f47dbd5b-8vkbq   1/1     Running   0          2s    192.168.139.94    oks4.dd.io   ...
web-76f47dbd5b-cfbrv   1/1     Running   0          2s    192.168.139.103   oks4.dd.io   ...
web-76f47dbd5b-zzgr8   1/1     Running   0          2s    192.168.139.107   oks4.dd.io   ...
web-76f47dbd5b-2n8l6   1/1     Running   0          2s    192.168.96.95     oks5.dd.io   ...
web-76f47dbd5b-dklr9   1/1     Running   0          2s    192.168.96.86     oks5.dd.io   ...
web-76f47dbd5b-m5kmb   1/1     Running   0          2s    192.168.96.94     oks5.dd.io   ...
```

8개가 나머지 세 노드에만 나뉘었고, **taint를 붙인 노드(`oks2`)에는 하나도 없습니다.**

### 5-3. toleration으로 들어가기

이 노드에 들어가려면 Pod에 toleration이 있어야 합니다. ([examples/15-scheduling/dedicated.yaml](../examples/15-scheduling/dedicated.yaml))

```yaml
    spec:
      tolerations:                 # 허가증: dedicated=edu taint가 있는 노드에도 들어갈 수 있다
      - key: dedicated
        operator: Equal
        value: edu
        effect: NoSchedule
      nodeSelector:                # 지정: dedicated=edu 레이블이 있는 노드로만 간다
        dedicated: edu
```

**toleration은 "들어갈 수 있다"는 허가일 뿐, "그 노드로 가라"는 지시가 아닙니다.** toleration만 있으면 이 Pod는 다른 노드에도 뜰 수 있습니다.
"이 노드에서만 돌게" 하려면 `nodeSelector`를 함께 써야 합니다. 그래서 전용 노드는 **taint + 레이블** 두 가지를 붙이고, Pod에는 **toleration + nodeSelector** 두 가지를 적습니다.

```bash
kubectl label node $NODE dedicated=edu
kubectl apply -f examples/15-scheduling/dedicated.yaml
kubectl rollout status deployment/batch
kubectl get pod -o wide --field-selector spec.nodeName=$NODE
```

```
NAME                    READY   STATUS    RESTARTS   AGE   IP               NODE         ...
batch-f8cc5489d-bd9bx   1/1     Running   0          1s    192.168.30.213   oks2.dd.io   ...
batch-f8cc5489d-csspt   1/1     Running   0          1s    192.168.30.212   oks2.dd.io   ...
batch-f8cc5489d-kt2nr   1/1     Running   0          1s    192.168.30.211   oks2.dd.io   ...
```

이 노드에는 `batch`만 있고 `web`은 없습니다. 전용 노드가 됐습니다.

| | 노드에 | Pod에 | 효과 |
|---|---|---|---|
| 다른 Pod를 막는다 | taint | (허가받을 Pod에만) toleration | `web`이 못 온다 |
| 내 Pod를 보낸다 | 레이블 | nodeSelector | `batch`가 이 노드로만 간다 |

[09장](09-daemonset.md)에서 DaemonSet을 컨트롤 플레인 노드에도 띄울 때 쓴 것이 바로 이 toleration입니다. `operator: Exists`는 값과 상관없이 그 키의 taint를 모두 허용한다는 뜻입니다.

**되돌리기**

```bash
kubectl delete -f examples/15-scheduling/web.yaml -f examples/15-scheduling/dedicated.yaml
kubectl taint node $NODE dedicated-
kubectl label node $NODE dedicated-
```

## 6. podAffinity와 podAntiAffinity — 다른 Pod를 기준으로 고르기

지금까지는 **노드의 레이블**을 보고 골랐습니다. 그런데 이런 요구는 노드 레이블로는 표현할 수 없습니다.

- 같은 앱의 Pod가 **한 노드에 몰리지 않게** 하고 싶다. (그 노드가 죽으면 서비스 전체가 멈춘다)
- 웹 서버를 **캐시 Pod와 같은 노드**에 두고 싶다. (네트워크를 덜 거쳐서 빠르다)

이때는 "어떤 노드인가"가 아니라 **"그 노드에 어떤 Pod가 이미 떠 있는가"** 를 봐야 합니다.

![podAffinity와 podAntiAffinity](../images/15-pod-affinity.svg)

| | 보는 것 | 뜻 | 주로 쓰는 곳 |
|---|---|---|---|
| nodeAffinity | **노드**의 레이블 | 이런 노드로 간다 | 특정 하드웨어, 특정 구역 |
| podAffinity | 이미 떠 있는 **Pod**의 레이블 | 이런 Pod가 있는 곳으로 간다 | 자주 통신하는 Pod끼리 붙이기 |
| podAntiAffinity | 이미 떠 있는 **Pod**의 레이블 | 이런 Pod가 있는 곳은 피한다 | 같은 앱의 Pod를 흩어 놓기 (고가용성) |

### 6-1. YAML 읽는 법

```yaml
      affinity:
        podAntiAffinity:           # "이런 Pod가 있는 곳은 피한다"
          requiredDuringSchedulingIgnoredDuringExecution:
          - labelSelector:
              matchLabels:
                app: cache         # ① 어떤 Pod를 기준으로?  → app=cache 레이블이 붙은 Pod
            topologyKey: kubernetes.io/hostname              # ② "같은 곳"의 단위는?  → 노드 한 대
```

읽는 순서는 이렇습니다. "**`app=cache` Pod가 이미 있는(①) 같은 노드(②)에는 가지 않는다.**"

- **`labelSelector`** 는 노드가 아니라 **Pod**를 고릅니다. 기본으로 **같은 네임스페이스**의 Pod만 봅니다.
- **`topologyKey`** 는 "같은 곳"이 무엇인지 정하는 **노드 레이블의 키**입니다. 이 키의 값이 같은 노드들을 한 곳으로 봅니다.

| topologyKey | "같은 곳"의 단위 | 효과 (podAntiAffinity일 때) |
|---|---|---|
| `kubernetes.io/hostname` | 노드 한 대 (노드마다 값이 다르다) | 노드마다 하나씩 |
| `topology.kubernetes.io/zone` | 가용 영역(zone) 하나 | 영역마다 하나씩 (클라우드에서 주로 사용) |

`kubernetes.io/hostname`은 모든 노드에 자동으로 붙는 레이블입니다.

```bash
kubectl get nodes -L kubernetes.io/hostname
```

```
NAME         STATUS   ROLES           AGE    VERSION    HOSTNAME
oks1.dd.io   Ready    control-plane   553d   v1.29.15   oks1.dd.io
oks2.dd.io   Ready    <none>          553d   v1.29.15   oks2.dd.io
oks3.dd.io   Ready    <none>          553d   v1.29.15   oks3.dd.io
oks4.dd.io   Ready    <none>          553d   v1.29.15   oks4.dd.io
oks5.dd.io   Ready    <none>          553d   v1.29.15   oks5.dd.io
```

nodeAffinity와 마찬가지로 **필수**(`required...`)와 **선호**(`preferred...`)가 있습니다.

### 6-2. 실습 ⑤ — podAntiAffinity: 노드마다 하나씩

캐시 Pod 3개를 **서로 다른 노드에** 띄웁니다. 자기 자신과 같은 레이블(`app=cache`)의 Pod를 피하게 하면 됩니다.
([examples/15-scheduling/pod-antiaffinity.yaml](../examples/15-scheduling/pod-antiaffinity.yaml))

```bash
kubectl apply -f examples/15-scheduling/pod-antiaffinity.yaml
kubectl rollout status deployment/cache
kubectl get pod -l app=cache -o wide --sort-by=.spec.nodeName
```

```
NAME                     READY   STATUS    RESTARTS   AGE   IP                NODE         ...
cache-548c746d6b-hvjbt   1/1     Running   0          1s    192.168.30.203    oks2.dd.io   ...
cache-548c746d6b-p9w28   1/1     Running   0          1s    192.168.139.119   oks4.dd.io   ...
cache-548c746d6b-hrhrs   1/1     Running   0          1s    192.168.96.71     oks5.dd.io   ...
```

3개가 **모두 다른 노드**에 있습니다(워커 4대 중 어느 3대인지는 실행할 때마다 다를 수 있습니다). 조건이 없는 Deployment도 대체로 흩어지기는 하지만(5절의 `web`은 한 노드에 2~3개씩 들어갔습니다), 필수 podAntiAffinity를 걸면 **한 노드에 둘이 들어가는 일이 절대 없습니다.**

### 6-3. 실습 ⑥ — podAffinity: 캐시 옆에 붙이기

이번에는 `front` Pod를 **`cache` Pod가 있는 노드에만** 띄웁니다. 조건이 두 개입니다.
([examples/15-scheduling/pod-affinity.yaml](../examples/15-scheduling/pod-affinity.yaml))

```yaml
      affinity:
        podAffinity:               # "이런 Pod가 있는 곳으로 간다"
          requiredDuringSchedulingIgnoredDuringExecution:
          - labelSelector:
              matchLabels:
                app: cache         # app=cache Pod가 있는
            topologyKey: kubernetes.io/hostname              # 바로 그 노드로 간다
        podAntiAffinity:           # "이런 Pod가 있는 곳은 피한다"
          requiredDuringSchedulingIgnoredDuringExecution:
          - labelSelector:
              matchLabels:
                app: front         # app=front Pod가 이미 있는
            topologyKey: kubernetes.io/hostname              # 같은 노드에는 가지 않는다
```

- `podAffinity` — `cache`가 있는 노드로 **따라간다.**
- `podAntiAffinity` — `front`끼리는 **한 노드에 모이지 않는다.**

```bash
kubectl apply -f examples/15-scheduling/pod-affinity.yaml
kubectl rollout status deployment/front
kubectl get pod -o wide --sort-by=.spec.nodeName
```

```
NAME                     READY   STATUS    RESTARTS   AGE   IP                NODE         ...
cache-548c746d6b-hvjbt   1/1     Running   0          3s    192.168.30.203    oks2.dd.io   ...
front-8956445b4-4rcbr    1/1     Running   0          1s    192.168.30.223    oks2.dd.io   ...
cache-548c746d6b-p9w28   1/1     Running   0          3s    192.168.139.119   oks4.dd.io   ...
front-8956445b4-hn2t8    1/1     Running   0          1s    192.168.139.107   oks4.dd.io   ...
cache-548c746d6b-hrhrs   1/1     Running   0          3s    192.168.96.71     oks5.dd.io   ...
front-8956445b4-5gbm6    1/1     Running   0          1s    192.168.96.107    oks5.dd.io   ...
```

`cache`가 있는 노드마다 `front`가 하나씩 짝을 지어 떴습니다. `cache`가 없는 노드(`oks3`)에는 `front`도 없습니다.
노드 이름은 어디에도 적지 않았는데도, **Pod끼리의 관계만으로** 배치가 정해졌습니다.

### 6-4. 짝이 없으면 Pending

`front`를 하나 더 늘려 봅니다.

```bash
kubectl scale deployment front --replicas=4
sleep 4
kubectl get pod -l app=front -o wide
kubectl describe pod -l app=front | grep FailedScheduling
```

```
NAME                    READY   STATUS    RESTARTS   AGE   IP                NODE         ...
front-8956445b4-4rcbr   1/1     Running   0          6s    192.168.30.223    oks2.dd.io   ...
front-8956445b4-5gbm6   1/1     Running   0          6s    192.168.96.107    oks5.dd.io   ...
front-8956445b4-hn2t8   1/1     Running   0          6s    192.168.139.107   oks4.dd.io   ...
front-8956445b4-w5hw4   0/1     Pending   0          5s    <none>            <none>       ...

Warning  FailedScheduling  4s  default-scheduler  0/5 nodes are available: 1 node(s) didn't match pod affinity rules, 1 node(s) had untolerated taint {node-role.kubernetes.io/control-plane: }, 3 node(s) didn't match pod anti-affinity rules. ...
```

네 번째 `front`는 갈 곳이 없습니다. 메시지에 이유가 노드별로 적혀 있습니다.

| 메시지 | 뜻 |
|---|---|
| `1 node(s) didn't match pod affinity rules` | 워커 1대에는 따라갈 `cache`가 없다 (podAffinity) |
| `1 node(s) had untolerated taint {...control-plane}` | 1대는 컨트롤 플레인 노드 |
| `3 node(s) didn't match pod anti-affinity rules` | `cache`가 있는 3대에는 이미 `front`가 하나씩 있다 (podAntiAffinity) |

필수 podAffinity에는 주의할 점이 있습니다. **기준이 되는 Pod(`cache`)가 하나도 없으면 `front`는 전부 `Pending`** 이 됩니다. 순서를 바꿔서 `front`를 먼저 만들면 `cache`가 뜰 때까지 기다립니다.
반대로 이미 떠 있는 `front`는 나중에 `cache`가 지워져도 그대로 실행됩니다(`IgnoredDuringExecution`).

**되돌리기**

```bash
kubectl delete -f examples/15-scheduling/pod-affinity.yaml -f examples/15-scheduling/pod-antiaffinity.yaml
```

> **더 알아보기 — topologySpreadConstraints**: podAntiAffinity는 "노드마다 **최대 하나**"만 표현할 수 있습니다. "Pod 10개를 노드 4대에 **고르게**(3, 3, 2, 2) 나눠라" 같은 요구에는 Pod의 `topologySpreadConstraints` 필드를 씁니다. 이 교재에서는 다루지 않습니다.

## 7. 고장 내고 고쳐 보기 — Pod 하나가 계속 Pending

웹 서버 5개를 "노드마다 하나씩" 흩어 놓으려고 합니다. 한 노드가 고장 나도 나머지가 살아 있게 하려는 것입니다. 6절의 `cache`와 같은 방식(필수 podAntiAffinity)입니다.
([examples/15-scheduling/spread.yaml](../examples/15-scheduling/spread.yaml))

```yaml
      affinity:
        podAntiAffinity:           # "이런 Pod가 있는 곳은 피한다"
          requiredDuringSchedulingIgnoredDuringExecution:    # 필수: 못 지키면 배치하지 않는다
          - labelSelector:
              matchLabels:
                app: spread        # app=spread Pod가 이미 있는
            topologyKey: kubernetes.io/hostname              # 같은 노드에는 가지 않는다
```

```bash
kubectl apply -f examples/15-scheduling/spread.yaml
sleep 8
kubectl get deployment spread
kubectl get pod -o wide
```

```
NAME     READY   UP-TO-DATE   AVAILABLE   AGE
spread   4/5     5            4           8s

NAME                      READY   STATUS    RESTARTS   AGE   IP                NODE         ...
spread-7685c99456-4wlg9   1/1     Running   0          8s    192.168.201.89    oks3.dd.io   ...
spread-7685c99456-86qsd   1/1     Running   0          8s    192.168.30.194    oks2.dd.io   ...
spread-7685c99456-qn7bv   0/1     Pending   0          8s    <none>            <none>       ...
spread-7685c99456-vx5l7   1/1     Running   0          8s    192.168.96.97     oks5.dd.io   ...
spread-7685c99456-xt5xq   1/1     Running   0          8s    192.168.139.104   oks4.dd.io   ...
```

4개는 서로 다른 노드에 잘 흩어졌는데, 하나가 `Pending`입니다. 이유를 찾아보세요.

```bash
kubectl describe pod -l app=spread | grep FailedScheduling
```

<details><summary>원인과 해결 방법</summary>

```
Warning  FailedScheduling  8s  default-scheduler  0/5 nodes are available: 1 node(s) had untolerated taint {node-role.kubernetes.io/control-plane: }, 4 node(s) didn't match pod anti-affinity rules. ...
```

메시지를 노드 수대로 나눠 읽습니다. **숫자를 다 더하면 전체 노드 수(5)** 가 됩니다.

| 메시지 | 뜻 |
|---|---|
| `0/5 nodes are available` | 노드 5대 중 쓸 수 있는 곳이 0대 |
| `1 node(s) had untolerated taint {...control-plane}` | 1대는 컨트롤 플레인 taint 때문에 제외 |
| `4 node(s) didn't match pod anti-affinity rules` | 4대는 이미 `app=spread` Pod가 있어서 제외 |

"노드마다 최대 하나"를 **필수**로 걸었는데, 쓸 수 있는 노드는 4대이고 Pod는 5개입니다. 다섯 번째 Pod가 갈 곳이 없습니다.

**해결 방법 A — 개수를 노드 수에 맞춘다.**

```bash
kubectl scale deployment spread --replicas=4
kubectl get pod -o wide
```

**해결 방법 B — "필수"를 "가능하면"으로 바꾼다.** ([examples/15-scheduling/spread-preferred.yaml](../examples/15-scheduling/spread-preferred.yaml))

```yaml
        podAntiAffinity:
          preferredDuringSchedulingIgnoredDuringExecution:   # 선호: 가능하면 지키고, 안 되면 그냥 배치한다
          - weight: 100
            podAffinityTerm:
              labelSelector:
                matchLabels:
                  app: spread
              topologyKey: kubernetes.io/hostname
```

```bash
kubectl delete -f examples/15-scheduling/spread.yaml
kubectl apply -f examples/15-scheduling/spread-preferred.yaml
kubectl rollout status deployment/spread
kubectl get pod -o wide --sort-by=.spec.nodeName
```

```
NAME                      READY   STATUS    RESTARTS   AGE   IP                NODE         ...
spread-5b66f54c9d-l8hrb   1/1     Running   0          3s    192.168.30.216    oks2.dd.io   ...
spread-5b66f54c9d-p7l6v   1/1     Running   0          3s    192.168.201.93    oks3.dd.io   ...
spread-5b66f54c9d-qfmgg   1/1     Running   0          3s    192.168.139.106   oks4.dd.io   ...
spread-5b66f54c9d-c7w56   1/1     Running   0          3s    192.168.96.101    oks5.dd.io   ...
spread-5b66f54c9d-m76j2   1/1     Running   0          3s    192.168.96.106    oks5.dd.io   ...
```

5개가 모두 떴습니다. 최대한 흩어 놓되, 남는 하나는 어쩔 수 없이 다른 Pod와 같은 노드(`oks5`)에 들어갔습니다.

> **왜 지우고 다시 만들었나요?** `필수` anti-affinity가 걸린 Pod가 모든 노드를 차지하고 있으면, 롤링 업데이트로 새 Pod를 띄우려 해도 새 Pod가 갈 노드가 없어서 업데이트가 멈춥니다.
> "필수" 조건은 이렇게 예상하지 못한 곳에서 발목을 잡을 수 있으므로, 꼭 필요한 경우가 아니면 "선호"를 쓰는 편이 안전합니다.

</details>

### 조건 이름 읽는 법

`requiredDuringSchedulingIgnoredDuringExecution`은 길지만 두 부분으로 나누면 쉽습니다.

| 부분 | 의미 |
|---|---|
| `required` / `preferred` **DuringScheduling** | 배치할 때: 반드시 지킨다 / 가능하면 지킨다 |
| **IgnoredDuringExecution** | 실행 중에는: 조건이 깨져도(예: 노드 레이블이 바뀌어도) 이미 뜬 Pod는 내보내지 않는다 |

nodeAffinity, podAffinity, podAntiAffinity 모두 이 이름을 똑같이 씁니다.

## 8. 정리

```bash
kubectl delete deployment spread --ignore-not-found
kubectl describe nodes | grep -E '^Name:|^Taints:'
kubectl get nodes -L disktype,dedicated
```

```
Name:               oks1.dd.io
Taints:             node-role.kubernetes.io/control-plane:NoSchedule
Name:               oks2.dd.io
Taints:             <none>
...

NAME         STATUS   ROLES           AGE    VERSION    DISKTYPE   DEDICATED
oks1.dd.io   Ready    control-plane   538d   v1.29.15
oks2.dd.io   Ready    <none>          538d   v1.29.15
...
```

워커 노드의 `Taints`가 `<none>`이고 `DISKTYPE`, `DEDICATED` 열이 비어 있으면 정리된 것입니다. 남아 있다면 3절, 4절, 5절의 되돌리기 명령을 실행하세요.

## 9. `FailedScheduling` 메시지 사전

`Pending`인 Pod를 만나면 `kubectl describe pod`의 Events에서 아래 문구를 찾으세요.

| 메시지 | 원인 | 다룬 곳 |
|---|---|---|
| `didn't match Pod's node affinity/selector` | nodeSelector/nodeAffinity(필수)에 맞는 노드가 없다 | 이 장 3절·4절, [01장](01-pod.md) |
| `had untolerated taint {키: 값}` | 노드에 taint가 있고 Pod에 toleration이 없다 | 이 장 5절 |
| `didn't match pod affinity rules` | podAffinity의 기준이 되는 Pod가 그 노드에 없다 | 이 장 6절 |
| `didn't match pod anti-affinity rules` | podAntiAffinity로 피하려는 Pod가 그 노드에 이미 있다 | 이 장 6절·7절 |
| `Insufficient cpu` / `Insufficient memory` | 요청한 자원을 줄 수 있는 노드가 없다 | [17장](17-resources.md) |
| `pod has unbound immediate PersistentVolumeClaims` | PVC가 아직 PV와 연결되지 않았다 | [06장](06-pv-pvc.md) |
| `node(s) were unschedulable` | 노드가 cordon되어 있다 | [13장](13-cordon-drain.md) |

## 핵심 요약

- 스케줄러는 실행할 수 없는 노드를 걸러 낸 뒤, 남은 노드 중 하나를 고른다. 남는 노드가 없으면 `Pending`이다.
- nodeSelector는 Pod가 노드를 고르는 것, taint는 노드가 Pod를 밀어내는 것이다.
- nodeAffinity는 nodeSelector의 확장판이다. 연산자(`In`, `NotIn`, `Exists` …)와 "또는" 조건, 그리고 **선호** 조건을 쓸 수 있다. 단순한 조건이면 nodeSelector로 충분하다.
- 필수(`required`)는 걸러 내기에 쓰여 `Pending`을 만들 수 있고, 선호(`preferred`)는 점수에만 쓰여 보장되지 않는다. 둘 다 **새로 배치할 때만** 적용된다.
- toleration은 허가일 뿐 지정이 아니다. 전용 노드에는 taint + 레이블, toleration + nodeSelector를 함께 쓴다.
- podAffinity/podAntiAffinity는 노드가 아니라 **이미 떠 있는 Pod의 레이블**을 본다. `topologyKey`가 "같은 곳"의 단위(노드, 영역)를 정한다.
- podAntiAffinity로 같은 앱의 Pod를 여러 노드에 흩어 놓고, podAffinity로 관련 있는 Pod를 같은 노드에 붙일 수 있다. "필수" 조건은 Pod를 `Pending`으로 만들 수 있다.
- `FailedScheduling` 메시지의 노드 수를 더하면 전체 노드 수가 된다. 노드마다 제외된 이유가 적혀 있다.

## 확인 문제

1. nodeSelector와 taint의 차이는 무엇인가요?
2. 노드에 `gpu=true:NoSchedule` taint를 붙였습니다. 이 taint에 대한 toleration만 가진 Pod는 반드시 그 노드에 뜨나요?
3. 워커 노드가 3대인 클러스터에서, 필수(required) podAntiAffinity로 "노드당 하나"를 건 Deployment의 `replicas`를 5로 하면 어떻게 되나요?
4. `0/5 nodes are available: 1 node(s) had untolerated taint ..., 4 node(s) didn't match Pod's node affinity/selector.` 이 메시지를 해석해 보세요.
5. "`zone` 레이블이 `a` 또는 `b`인 노드에만 배치한다"를 nodeSelector로 쓸 수 있나요? 쓸 수 없다면 무엇을 써야 하나요?
6. 선호(preferred) nodeAffinity로 `disktype=ssd`를 건 Pod가 ssd가 아닌 노드에서 실행 중입니다. 나중에 다른 노드에 `disktype=ssd` 레이블을 붙이면 이 Pod는 옮겨 가나요?
7. nodeAffinity와 podAffinity는 각각 무엇의 레이블을 보나요? podAffinity의 `topologyKey`는 무슨 역할을 하나요?

<details><summary>정답 보기</summary>

1. nodeSelector는 Pod에 적어서 Pod를 특정 노드로 보내는 것이고, taint는 노드에 붙여서 허가(toleration) 없는 Pod가 오지 못하게 막는 것입니다.
2. 아닙니다. toleration은 그 노드에 들어갈 수 있다는 허가일 뿐입니다. 다른 노드에도 뜰 수 있습니다. 그 노드에만 띄우려면 nodeSelector(또는 nodeAffinity)를 함께 써야 합니다.
3. 3개만 뜨고 2개는 `Pending`으로 남습니다. Events에 `didn't match pod anti-affinity rules`가 나옵니다.
4. 노드 5대 중 1대는 taint(보통 컨트롤 플레인) 때문에, 나머지 4대는 Pod의 nodeSelector/nodeAffinity 조건에 맞지 않아서 제외되어 배치할 곳이 없다는 뜻입니다.
5. 쓸 수 없습니다. nodeSelector는 "레이블이 정확히 같다"만 표현하고, 여러 줄을 적으면 모두 만족해야(AND) 합니다. nodeAffinity의 `operator: In`에 `values: [a, b]`를 적어야 합니다.
6. 옮겨 가지 않습니다. 조건은 Pod를 새로 배치할 때만 적용됩니다(`IgnoredDuringExecution`). Pod가 다시 만들어질 때(예: `kubectl rollout restart`) 새 조건으로 노드를 고릅니다. 그때도 선호 조건이므로 ssd 노드가 보장되지는 않습니다.
7. nodeAffinity는 노드의 레이블을, podAffinity는 이미 떠 있는 Pod의 레이블을 봅니다. `topologyKey`는 "같은 곳"의 단위를 정하는 노드 레이블 키입니다. `kubernetes.io/hostname`이면 같은 노드, `topology.kubernetes.io/zone`이면 같은 영역을 뜻합니다.
</details>

---

다음 장: [16. Probe — 살아 있는지, 준비됐는지 확인하기](16-probes.md)
