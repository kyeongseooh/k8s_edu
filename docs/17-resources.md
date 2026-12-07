# 17. Requests / Limits, LimitRange, ResourceQuota — 자원 예약과 상한

**이 장을 마치면**

- requests와 limits의 차이를 설명하고, CPU와 메모리 단위를 정확히 쓸 수 있습니다.
- CPU 상한을 넘으면 느려지고, 메모리 상한을 넘으면 죽는다는 것을 직접 확인합니다.
- `Insufficient cpu`와 `OOMKilled`의 원인을 찾을 수 있습니다.
- LimitRange로 네임스페이스의 기본값과 범위를, ResourceQuota로 전체 한도를 정하고, `exceeded quota` 오류의 원인을 찾을 수 있습니다.

---

## 1. 왜 필요한가

노드 한 대에는 여러 Pod가 함께 삽니다. 아무 제한이 없다면 이런 일이 생깁니다.

- 한 Pod가 메모리를 계속 먹어서 **같은 노드의 다른 Pod까지 죽는다.**
- 스케줄러가 이미 꽉 찬 노드에 Pod를 계속 올린다. 얼마나 필요한지 모르기 때문이다.

그래서 컨테이너마다 두 가지 숫자를 적습니다.

![requests와 limits](../images/17-resources.svg)

| | requests (예약) | limits (상한) |
|---|---|---|
| 의미 | 최소한 이만큼은 필요하다 | 이 이상은 쓰면 안 된다 |
| 누가 쓰나 | **스케줄러** — 노드를 고를 때 | **노드(kubelet)** — 실행 중에 |
| 모자라면/넘으면 | 줄 수 있는 노드가 없으면 `Pending` | CPU: 느려짐 / 메모리: 강제 종료 |

> **비유**: requests는 식당 예약 인원입니다. 자리가 모자라면 예약을 받지 않습니다. limits는 "1인당 최대 3접시"라는 규칙입니다.

### 단위

| 자원 | 쓰는 법 | 의미 |
|---|---|---|
| CPU | `1` | 코어 1개 |
| CPU | `500m` | 0.5 코어 (`m`은 1/1000. "밀리코어"라고 읽는다) |
| CPU | `100m` | 0.1 코어 |
| 메모리 | `128Mi` | 128 메비바이트 (128 × 1024 × 1024 바이트) |
| 메모리 | `1Gi` | 1 기비바이트 |

**단위를 빠뜨리거나 잘못 쓰면 전혀 다른 값이 됩니다.** 가장 흔한 실수 두 가지입니다.

- `cpu: 500` → 0.5 코어가 아니라 **500 코어** (6절에서 실습)
- `memory: 128m` → 128 메가바이트가 아니라 **0.128 바이트**. 메모리에는 `Mi`, `Gi`를 씁니다

## 2. 실습 ① — requests와 limits 지정하기

([examples/17-resources/pod.yaml](../examples/17-resources/pod.yaml))

```yaml
spec:
  containers:
  - name: nginx
    image: nginx:1.27-alpine
    resources:
      requests:              # 예약: 이만큼은 보장해 달라 (스케줄러가 이 값으로 노드를 고른다)
        cpu: 100m            #   0.1 코어
        memory: 64Mi
      limits:                # 상한: 이 이상은 쓰지 못한다
        cpu: 200m            #   0.2 코어
        memory: 128Mi
```

`resources`는 **컨테이너마다** 적습니다. Pod에 컨테이너가 2개면 각각 적어야 합니다.

```bash
kubectl apply -f examples/17-resources/pod.yaml
kubectl wait --for=condition=Ready pod/web --timeout=60s
kubectl describe pod web | grep -A5 'Limits:'
```

```
    Limits:
      cpu:     200m
      memory:  128Mi
    Requests:
      cpu:        100m
      memory:     64Mi
```

이 Pod가 배치된 노드에서 자원이 얼마나 예약되어 있는지 봅니다.

```bash
NODE=$(kubectl get pod web -o jsonpath='{.spec.nodeName}')
kubectl describe node $NODE | grep -A6 '^Allocatable'
kubectl describe node $NODE | grep -A5 'Allocated resources'
```

```
Allocatable:
  cpu:                4
  ephemeral-storage:  88009706965
  hugepages-1Gi:      0
  hugepages-2Mi:      0
  memory:             16146924Ki
  pods:               110

Allocated resources:
  (Total limits may be over 100 percent, i.e., overcommitted.)
  Resource           Requests      Limits
  --------           --------      ------
  cpu                2215m (55%)   25850m (646%)
  memory             5366Mi (34%)  17960Mi (113%)
```

- **Allocatable**: 이 노드가 Pod에게 줄 수 있는 총량 (CPU 4코어, 메모리 약 16Gi)
- **Allocated resources**: 이 노드의 모든 Pod가 적어 낸 requests와 limits의 합계

스케줄러는 **requests의 합계**만 봅니다. 이 노드는 CPU 4코어 중 2.2코어(55%)가 예약되어 있으니, 새 Pod는 requests가 1.8코어 이하여야 이 노드에 올 수 있습니다.

**limits의 합계는 100%를 넘어도 됩니다** (위에서 646%). 모든 Pod가 동시에 상한까지 쓰는 일은 드물다고 보고, 겹쳐서 허용하는 것입니다.

> 스케줄러가 보는 것은 **실제 사용량이 아니라 적어 낸 requests**입니다. Pod가 실제로는 CPU를 거의 안 쓰더라도 requests를 크게 적으면 그만큼 자리를 차지합니다.

```bash
kubectl delete pod web
```

## 3. 실습 ② — CPU 상한: 넘으면 느려진다

CPU 상한만 다른 Pod 두 개에 같은 계산을 시키고 걸리는 시간을 비교합니다. ([examples/17-resources/cpu-limit.yaml](../examples/17-resources/cpu-limit.yaml))

| Pod | CPU limit |
|---|---|
| `cpu-fast` | `1` (1 코어) |
| `cpu-slow` | `100m` (0.1 코어) |

```bash
kubectl apply -f examples/17-resources/cpu-limit.yaml
kubectl wait --for=condition=Ready pod/cpu-fast pod/cpu-slow --timeout=60s
```

두 Pod에서 "0부터 30만까지 세기"를 실행하고 시간을 잽니다.

```bash
kubectl exec cpu-fast -- sh -c 'time sh -c "i=0; while [ \$i -lt 300000 ]; do i=\$((i+1)); done"'
```

```
real	0m 0.61s
user	0m 0.61s
sys	0m 0.00s
```

```bash
kubectl exec cpu-slow -- sh -c 'time sh -c "i=0; while [ \$i -lt 300000 ]; do i=\$((i+1)); done"'
```

```
real	0m 6.38s
user	0m 0.63s
sys	0m 0.00s
```

같은 계산인데 **약 10배** 오래 걸렸습니다. 재미있는 점은 `user`(실제로 CPU를 쓴 시간)는 0.6초로 같다는 것입니다.
`cpu-slow`는 0.1코어만 쓸 수 있어서, CPU를 조금 쓰고 **강제로 쉬고**, 다시 조금 쓰고 쉬기를 반복했습니다. 이것을 **쓰로틀링(throttling)** 이라고 합니다.

CPU 상한을 넘는다고 컨테이너가 죽지는 않습니다. **느려질 뿐입니다.** "앱이 이유 없이 느리다"면 CPU limit이 너무 낮지 않은지 확인해 보세요.

```bash
kubectl delete -f examples/17-resources/cpu-limit.yaml
```

## 4. 실습 ③ — 메모리 상한: 넘으면 죽는다

메모리는 CPU와 다릅니다. "조금 천천히 쓰게" 할 방법이 없기 때문에, 상한을 넘으면 **즉시 강제 종료**됩니다.

메모리를 끝없이 쓰는 Pod를 띄웁니다. 상한은 64Mi입니다. ([examples/17-resources/oom.yaml](../examples/17-resources/oom.yaml))

```yaml
    command: ["sh", "-c"]
    args:                        # 문자열을 계속 두 배로 늘려서 메모리를 점점 더 많이 쓴다
    - |
      echo "start: allocating memory..."
      a=0123456789abcdef
      while true; do a=$a$a; done
    resources:
      limits:
        cpu: 100m
        memory: 64Mi
```

```bash
kubectl apply -f examples/17-resources/oom.yaml
sleep 12
kubectl get pod mem-hog
```

```
NAME      READY   STATUS      RESTARTS      AGE
mem-hog   0/1     OOMKilled   1 (5s ago)    12s
```

`STATUS`가 **`OOMKilled`** 입니다(시점에 따라 `CrashLoopBackOff`로 보일 수도 있습니다). OOM은 Out Of Memory의 줄임말입니다.

```bash
kubectl describe pod mem-hog | grep -A10 'State:'
```

```
    State:          Terminated
      Reason:       OOMKilled
      Exit Code:    137
      Started:      Fri, 20 Nov 2026 20:11:32 +0900
      Finished:     Fri, 20 Nov 2026 20:11:33 +0900
    Last State:     Terminated
      Reason:       OOMKilled
      Exit Code:    137
      Started:      Fri, 20 Nov 2026 20:11:29 +0900
      Finished:     Fri, 20 Nov 2026 20:11:31 +0900
    Ready:          False
```

| 단서 | 의미 |
|---|---|
| `Reason: OOMKilled` | 메모리 상한을 넘어서 강제 종료됨 |
| `Exit Code: 137` | 강제 종료(SIGKILL)됐을 때의 종료 코드. 128 + 9 |
| `Last State` | 직전에 죽었을 때의 정보. 재시작이 반복될 때 여기를 본다 |

앱 로그에는 아무 오류도 남지 않습니다. 앱이 스스로 죽은 것이 아니라 **밖에서 죽인** 것이기 때문입니다.
그래서 "로그에 아무것도 없는데 컨테이너가 재시작된다"면 `describe`의 `Last State`에서 `OOMKilled`를 찾아야 합니다.

**하지만 이 Pod 덕분에 같은 노드의 다른 Pod는 무사합니다.** 상한이 없었다면 노드의 메모리를 전부 먹고 다른 Pod들까지 죽였을 것입니다. limits가 있는 이유입니다.

```bash
kubectl delete pod mem-hog
```

### CPU와 메모리의 차이

| | 상한을 넘으려 하면 | 증상 |
|---|---|---|
| CPU | 강제로 쉬게 한다 (쓰로틀링) | 느려진다. 죽지 않는다 |
| 메모리 | 강제 종료한다 | `OOMKilled`, 종료 코드 137, `RESTARTS` 증가 |

## 5. QoS 등급

노드의 메모리가 정말로 바닥나면 쿠버네티스는 Pod를 내보내야 합니다. 그때 **누구부터 내보낼지**를 정하는 등급이 QoS(Quality of Service)입니다. requests와 limits를 어떻게 적었는지에 따라 자동으로 정해집니다.

| QoS 등급 | 조건 | 내보내는 순서 |
|---|---|---|
| `Guaranteed` | 모든 컨테이너의 requests = limits (CPU와 메모리 모두) | 가장 나중 |
| `Burstable` | requests나 limits를 적었지만 위 조건은 아님 | 중간 |
| `BestEffort` | 아무것도 안 적음 | **가장 먼저** |

```text
kubectl get pod 이름 -o jsonpath='{.status.qosClass}{"\n"}'
```

지금까지 이 교재에서 `resources` 없이 만든 Pod들은 모두 `BestEffort`였습니다. 실습에서는 괜찮지만, 실제 서비스에는 반드시 requests와 limits를 적습니다.

## 6. 고장 내고 고쳐 보기 — Pod가 Pending에서 멈춘다

0.5코어를 예약하려던 Deployment입니다.

```bash
kubectl apply -f examples/17-resources/broken.yaml
sleep 5
kubectl get pod -l app=calc
```

```
NAME                   READY   STATUS    RESTARTS   AGE
calc-6f8bd74bc-4ggb5   0/1     Pending   0          5s
```

[15장](15-scheduling.md)에서 배운 대로 Events를 읽어 보세요.

```bash
kubectl describe pod -l app=calc | grep -A4 '^Events'
kubectl describe pod -l app=calc | grep -A5 'Limits:'
```

<details><summary>원인과 해결 방법</summary>

```
Warning  FailedScheduling  5s  default-scheduler  0/5 nodes are available: 1 node(s) had untolerated taint {node-role.kubernetes.io/control-plane: }, 4 Insufficient cpu. ...

    Limits:
      cpu:     500
      memory:  128Mi
    Requests:
      cpu:        500
      memory:     64Mi
```

`4 Insufficient cpu` — 워커 노드 4대 모두 CPU가 모자랍니다. 그런데 2절에서 본 것처럼 노드에는 여유가 있었습니다.

요청량을 보면 `cpu: 500`입니다. **`m`이 빠졌습니다.** 0.5코어(`500m`)가 아니라 **500코어**를 요청한 것입니다. 노드는 4코어뿐이니 어디에도 갈 수 없습니다.

`kubectl set resources`로 고칩니다(YAML을 고쳐 다시 `apply`해도 됩니다).

```bash
kubectl set resources deployment calc --requests=cpu=500m,memory=64Mi --limits=cpu=500m,memory=128Mi
kubectl rollout status deployment/calc
kubectl get pod -l app=calc
```

```
NAME                    READY   STATUS    RESTARTS   AGE
calc-758c49497f-978gs   1/1     Running   0          2s
```

</details>

**`Insufficient cpu` / `Insufficient memory`를 만났을 때**

| 확인할 것 | 명령 |
|---|---|
| Pod가 요청한 양이 맞는가 (단위 실수는 없는가) | `kubectl describe pod 이름` 의 `Requests` |
| 노드에 남은 예약 여유가 얼마인가 | `kubectl describe node 이름` 의 `Allocated resources` |
| 정말 자원이 모자란 것이라면 | requests를 줄이거나, 다른 Pod를 정리하거나, 노드를 추가한다 |

이 실습은 여기까지입니다. 다음 절에서 네임스페이스 전체의 자원을 세어 볼 것이므로 지금 지우고, Pod가 사라질 때까지 기다립니다.

```bash
kubectl delete -f examples/17-resources/broken.yaml
kubectl wait --for=delete pod -l app=calc --timeout=60s
```

## 7. LimitRange — 안 적으면 기본값을 넣어 주고, 범위를 벗어나면 거절한다

지금까지는 Pod를 만드는 사람이 `resources`를 **스스로 잘 적어 주기를** 기대했습니다. 하지만 여러 사람이 함께 쓰는 클러스터에서는 그렇게 되지 않습니다.

- 누군가는 `resources`를 아예 적지 않는다 → `BestEffort` Pod가 노드의 자원을 마음대로 쓴다.
- 누군가는 `memory: 64Gi`처럼 터무니없이 큰 값을 적는다.
- 한 팀이 Pod를 수백 개 띄워서 다른 팀이 쓸 자원이 남지 않는다.

그래서 플랫폼 관리자는 **네임스페이스마다 규칙**을 걸어 둡니다. 규칙은 두 종류입니다.

![LimitRange와 ResourceQuota](../images/17-limitrange-quota.svg)

| | LimitRange | ResourceQuota |
|---|---|---|
| 무엇을 보나 | 컨테이너(또는 Pod) **하나하나** | 네임스페이스 **전체 합계** |
| 하는 일 | 빈 `resources`에 기본값을 넣는다. min/max를 벗어나면 거절한다 | 합계나 개수가 한도를 넘으면 거절한다 |
| 비유 | "1인당 기본 1접시, 최대 3접시" | "이 테이블은 모두 합쳐 10접시까지" |

둘 다 **Pod를 만드는 순간** API 서버가 검사합니다. 규칙에 걸리면 Pod가 `Pending`이 되는 것이 아니라 **아예 만들어지지 않습니다.**

먼저 LimitRange입니다. ([examples/17-resources/limitrange.yaml](../examples/17-resources/limitrange.yaml))

```yaml
apiVersion: v1
kind: LimitRange
metadata:
  name: lab-limits
spec:
  limits:
  - type: Container
    defaultRequest:          # requests를 안 적은 컨테이너에 넣어 줄 기본 requests
      cpu: 100m
      memory: 64Mi
    default:                 # limits를 안 적은 컨테이너에 넣어 줄 기본 limits
      cpu: 200m
      memory: 128Mi
    min:                     # 이보다 작게 적으면 거절
      cpu: 50m
      memory: 16Mi
    max:                     # 이보다 크게 적으면 거절
      cpu: "1"
      memory: 512Mi
```

> 이름이 헷갈립니다. `default`는 "기본 **limits**"이고, 기본 requests는 `defaultRequest`입니다.

LimitRange는 네임스페이스 안에 만드는 리소스이고, **그 네임스페이스에만** 적용됩니다.

```bash
kubectl get pod
kubectl apply -f examples/17-resources/limitrange.yaml
kubectl describe limitrange lab-limits
```

```
No resources found in edu-lab namespace.
limitrange/lab-limits created
Name:       lab-limits
Namespace:  edu-lab
Type        Resource  Min   Max    Default Request  Default Limit  Max Limit/Request Ratio
----        --------  ---   ---    ---------------  -------------  -----------------------
Container   memory    16Mi  512Mi  64Mi             128Mi          -
Container   cpu       50m   1      100m             200m           -
```

> `kubectl get pod`에 다른 Pod가 남아 있다면 먼저 지우세요. 8절에서 네임스페이스의 Pod를 모두 합산합니다.

### 기본값이 들어가는지 확인

`resources`를 **전혀 적지 않은** Pod를 만듭니다.

```bash
kubectl run plain --image=nginx:1.27-alpine
kubectl wait --for=condition=Ready pod/plain --timeout=60s
kubectl describe pod plain | grep -A5 'Limits:'
```

```
    Limits:
      cpu:     200m
      memory:  128Mi
    Requests:
      cpu:        100m
      memory:     64Mi
```

적지 않았는데 LimitRange의 기본값이 들어가 있습니다. 누가 넣었는지는 Pod의 annotation에 남습니다.

```bash
kubectl describe pod plain | grep limit-ranger
kubectl get pod plain -o jsonpath='{.status.qosClass}{"\n"}'
```

```
                  kubernetes.io/limit-ranger: LimitRanger plugin set: cpu, memory request for container plain; cpu, memory limit for container plain
Burstable
```

QoS 등급도 `BestEffort`가 아니라 `Burstable`이 되었습니다. LimitRange를 걸어 두면 그 네임스페이스에는 "아무 제한 없는 Pod"가 생기지 않습니다.

### 범위를 벗어나면 거절된다

메모리 상한을 `1Gi`로 적은 Pod입니다. LimitRange의 `max`는 512Mi입니다. ([examples/17-resources/too-big.yaml](../examples/17-resources/too-big.yaml))

```bash
kubectl apply -f examples/17-resources/too-big.yaml
kubectl get pod
```

```
Error from server (Forbidden): error when creating "examples/17-resources/too-big.yaml": pods "too-big" is forbidden: maximum memory usage per Container is 512Mi, but limit is 1Gi
NAME    READY   STATUS    RESTARTS   AGE
plain   1/1     Running   0          8s
```

`kubectl apply`가 그 자리에서 실패했고, `too-big` Pod는 목록에 없습니다. 오류 메시지에 **무엇이 얼마를 넘었는지**가 그대로 적혀 있습니다.

**알아 둘 점**

- LimitRange는 **새로 만드는 Pod**에만 적용됩니다. 이미 실행 중인 Pod는 바뀌지 않습니다.
- 직접 적은 값이 있으면 기본값으로 덮어쓰지 않습니다. 기본값은 빈 곳에만 들어갑니다.

## 8. ResourceQuota — 네임스페이스 전체의 한도

LimitRange는 Pod 하나하나만 봅니다. 작은 Pod를 1,000개 만드는 것은 막지 못합니다. **합계**를 제한하는 것이 ResourceQuota입니다. ([examples/17-resources/quota.yaml](../examples/17-resources/quota.yaml))

```yaml
apiVersion: v1
kind: ResourceQuota
metadata:
  name: lab-quota
spec:
  hard:
    requests.cpu: "1"        # 모든 Pod의 CPU requests 합계는 1코어까지
    requests.memory: 1Gi     # 모든 Pod의 메모리 requests 합계
    limits.cpu: "2"          # 모든 Pod의 CPU limits 합계
    limits.memory: 2Gi       # 모든 Pod의 메모리 limits 합계
    pods: "10"               # Pod 개수
```

```bash
kubectl apply -f examples/17-resources/quota.yaml
kubectl describe quota lab-quota
```

```
resourcequota/lab-quota created
Name:            lab-quota
Namespace:       edu-lab
Resource         Used   Hard
--------         ----   ----
limits.cpu       200m   2
limits.memory    128Mi  2Gi
pods             1      10
requests.cpu     100m   1
requests.memory  64Mi   1Gi
```

- **Hard**: 한도
- **Used**: 지금 쓰고 있는 양. 7절에서 만든 `plain` Pod 하나(requests 100m/64Mi, limits 200m/128Mi)가 이미 잡혀 있습니다

`Used`는 실제 사용량이 아니라 **적어 낸 requests와 limits의 합계**입니다. 2절에서 본 노드의 `Allocated resources`와 같은 방식입니다.

Pod 하나가 CPU 0.2코어를 예약하는 Deployment를 3개짜리로 만듭니다. ([examples/17-resources/quota-web.yaml](../examples/17-resources/quota-web.yaml))

```bash
kubectl apply -f examples/17-resources/quota-web.yaml
kubectl rollout status deployment/shop
kubectl describe quota lab-quota
```

```
deployment.apps/shop created
deployment "shop" successfully rolled out
Name:            lab-quota
Namespace:       edu-lab
Resource         Used   Hard
--------         ----   ----
limits.cpu       800m   2
limits.memory    512Mi  2Gi
pods             4      10
requests.cpu     700m   1
requests.memory  256Mi  1Gi
```

`requests.cpu`가 100m + 200m × 3 = **700m**이 되었습니다. 한도 1코어까지 300m 남았습니다.

### 쿼터가 있으면 resources를 반드시 적어야 한다

LimitRange를 지우고, `resources`를 적지 않은 Pod를 만들어 봅니다.

```bash
kubectl delete limitrange lab-limits
kubectl run nolimit --image=nginx:1.27-alpine
```

```
limitrange "lab-limits" deleted
Error from server (Forbidden): pods "nolimit" is forbidden: failed quota: lab-quota: must specify limits.cpu for: nolimit; limits.memory for: nolimit; requests.cpu for: nolimit; requests.memory for: nolimit
```

**`must specify ...`** — 쿼터가 CPU와 메모리의 합계를 세고 있는데, 값을 적지 않은 Pod는 셀 수가 없으니 받아 주지 않는 것입니다.
조금 전 `plain` Pod가 만들어졌던 것은 LimitRange가 기본값을 대신 넣어 주었기 때문입니다.

그래서 **ResourceQuota와 LimitRange는 보통 함께 씁니다.** 쿼터로 총량을 제한하고, LimitRange로 "안 적은 Pod"에 기본값을 채워 줍니다.

`plain` Pod를 지우면 `Used`도 바로 줄어듭니다.

```bash
kubectl delete pod plain
kubectl get quota lab-quota
```

```
pod "plain" deleted
NAME        AGE   REQUEST                                                       LIMIT
lab-quota   40s   pods: 3/10, requests.cpu: 600m/1, requests.memory: 192Mi/1Gi   limits.cpu: 600m/2, limits.memory: 384Mi/2Gi
```

## 9. 고장 내고 고쳐 보기 ② — 늘렸는데 Pod가 모자란다

주문이 몰려서 `shop`을 6개로 늘립니다.

```bash
kubectl scale deployment shop --replicas=6
sleep 8
kubectl get deployment shop
kubectl get pod -l app=shop
```

```
NAME   READY   UP-TO-DATE   AVAILABLE   AGE
shop   5/6     5            5           50s

NAME                    READY   STATUS    RESTARTS   AGE
shop-6cf476b886-8rdg8   1/1     Running   0          8s
shop-6cf476b886-g72ft   1/1     Running   0          50s
shop-6cf476b886-lw98n   1/1     Running   0          50s
shop-6cf476b886-p52cb   1/1     Running   0          50s
shop-6cf476b886-q5hst   1/1     Running   0          8s
```

`5/6`에서 멈췄습니다. 그런데 Pod 목록에는 `Pending`도, 오류 상태도 없습니다. **여섯 번째 Pod가 아예 없습니다.**
Pod가 없으니 `kubectl describe pod`로는 볼 것이 없습니다. 어디를 봐야 할까요?

> 힌트: [2장](02-deployment.md)에서 Pod를 실제로 만드는 것은 Deployment가 아니라 **ReplicaSet**이라고 했습니다.

```bash
kubectl describe rs -l app=shop | grep -m1 'exceeded quota'
kubectl describe quota lab-quota
```

<details><summary>원인과 해결 방법</summary>

```
  Warning  FailedCreate      8s    replicaset-controller  Error creating: pods "shop-6cf476b886-57fr5" is forbidden: exceeded quota: lab-quota, requested: requests.cpu=200m, used: requests.cpu=1, limited: requests.cpu=1

Name:            lab-quota
Namespace:       edu-lab
Resource         Used   Hard
--------         ----   ----
limits.cpu       1      2
limits.memory    640Mi  2Gi
pods             5      10
requests.cpu     1      1
requests.memory  320Mi  1Gi
```

**`exceeded quota: lab-quota`** — 메시지를 끊어 읽으면 원인이 다 나옵니다.

| 메시지 | 의미 |
|---|---|
| `requested: requests.cpu=200m` | 새 Pod가 요청한 양 |
| `used: requests.cpu=1` | 이미 쓰고 있는 양 (200m × 5 = 1코어) |
| `limited: requests.cpu=1` | 한도 |

1코어 한도를 5개가 다 채워서, 여섯 번째 Pod를 **만드는 것 자체가 거절**되었습니다. Pod가 만들어지지 않았으니 스케줄러까지 가지도 못했고, 그래서 `Pending` Pod가 보이지 않는 것입니다.

같은 내용이 Deployment에도 `ReplicaFailure`라는 상태로 남습니다.

```bash
kubectl describe deployment shop | grep -A5 '^Conditions'
```

```
Conditions:
  Type             Status  Reason
  ----             ------  ------
  Progressing      True    NewReplicaSetAvailable
  ReplicaFailure   True    FailedCreate
  Available        True    MinimumReplicasAvailable
```

고치는 방법은 둘 중 하나입니다.

1. **한도 안에서 쓴다** — 개수를 줄이거나, Pod 하나의 requests를 줄입니다.
2. **한도를 늘린다** — 플랫폼 관리자에게 쿼터를 늘려 달라고 요청합니다.

여기서는 1번으로, 한도에 맞게 5개로 줄입니다.

```bash
kubectl scale deployment shop --replicas=5
kubectl rollout status deployment/shop
kubectl get deployment shop
```

```
deployment.apps/shop scaled
deployment "shop" successfully rolled out
NAME   READY   UP-TO-DATE   AVAILABLE   AGE
shop   5/5     5            5           70s
```

2번처럼 쿼터를 늘리는 명령은 아래와 같습니다. 다만 **늘린 뒤에도 Pod가 바로 생기지는 않습니다.** ReplicaSet은 실패할수록 재시도 간격을 점점 늘리기 때문에, 길게는 몇 분을 기다려야 합니다.

```text
kubectl patch resourcequota lab-quota --type merge -p '{"spec":{"hard":{"requests.cpu":"2"}}}'
```

</details>

**`Pending`과 헷갈리지 마세요**

| | `Insufficient cpu` (6절) | `exceeded quota` (9절) |
|---|---|---|
| 무엇이 모자란가 | **노드**에 남은 자원 | **네임스페이스**에 허락된 한도 |
| 누가 막나 | 스케줄러 | API 서버 (Pod를 만들 때) |
| Pod는 | 만들어지고 `Pending`으로 남는다 | **만들어지지 않는다** |
| 어디를 보나 | `kubectl describe pod` | `kubectl describe rs`, `kubectl describe quota` |

노드가 텅텅 비어 있어도 쿼터를 넘으면 Pod를 만들 수 없습니다.

## 10. 정리

```bash
kubectl delete -f examples/17-resources/quota-web.yaml
kubectl delete -f examples/17-resources/quota.yaml
kubectl delete limitrange lab-limits --ignore-not-found
kubectl wait --for=delete pod -l app=shop --timeout=60s
kubectl get pod,limitrange,quota
```

```
No resources found in edu-lab namespace.
```

`quota`와 `limitrange`를 지우지 않으면 **다음 장의 실습이 `must specify ...` 오류로 실패합니다.** 꼭 지우세요.

## 11. 알아 두면 좋은 것

- **얼마로 정해야 하나?** 처음에는 정답이 없습니다. 실제 사용량을 관찰한 뒤 맞춥니다. 클러스터에 metrics-server가 설치되어 있으면 `kubectl top pod`로 현재 사용량을 볼 수 있습니다.
- **메모리는 requests = limits로** 맞추는 것을 많이 권장합니다. 메모리가 모자랄 때의 동작(강제 종료)이 워낙 치명적이라, 예약한 만큼만 쓰게 하는 편이 예측하기 쉽습니다.
- **쿼터는 개수도 제한합니다.** `pods` 외에 `services`, `configmaps`, `secrets`, `persistentvolumeclaims`, `requests.storage`(PVC 용량 합계) 등을 `hard`에 적을 수 있습니다.
- **내 네임스페이스에 규칙이 있는지** 모르겠다면 `kubectl get limitrange,quota`로 확인합니다. 아무것도 나오지 않으면 규칙이 없는 것입니다.
- LimitRange와 ResourceQuota는 보통 플랫폼 관리자가 네임스페이스를 만들 때 함께 만들어 둡니다. 사용자는 `describe`로 읽고, 한도 안에서 `resources`를 정하면 됩니다.

## 핵심 요약

- requests는 예약(스케줄러가 사용), limits는 상한(실행 중 강제)이다.
- CPU는 `m`(밀리코어), 메모리는 `Mi`/`Gi`로 쓴다. 단위 실수에 주의한다.
- 스케줄러는 실제 사용량이 아니라 requests의 합계를 본다.
- CPU 상한을 넘으면 느려지고, 메모리 상한을 넘으면 `OOMKilled`(종료 코드 137)로 죽는다.
- `OOMKilled`는 앱 로그에 남지 않는다. `kubectl describe pod`의 `State`/`Last State`를 본다.
- requests와 limits를 적지 않은 Pod는 `BestEffort`이고, 노드 자원이 모자랄 때 가장 먼저 내보내진다.
- LimitRange는 컨테이너 하나하나에 기본값을 넣고 min/max를 검사한다. ResourceQuota는 네임스페이스 전체의 합계와 개수를 제한한다.
- 둘 다 Pod를 만드는 순간 검사한다. 걸리면 `Pending`이 아니라 Pod가 만들어지지 않는다.
- Deployment의 Pod가 모자란데 `Pending`도 없다면 `kubectl describe rs`에서 `exceeded quota`를 찾는다.

## 확인 문제

1. requests와 limits는 각각 언제, 누가 사용하나요?
2. `cpu: 250m`은 몇 코어인가요? `memory: 512m`이라고 쓰면 무엇이 문제인가요?
3. 컨테이너가 CPU limit을 넘으려 할 때와 메모리 limit을 넘으려 할 때 각각 어떻게 되나요?
4. Pod가 계속 재시작되는데 로그에는 오류가 없습니다. `describe`에서 `Exit Code: 137`을 발견했습니다. 무엇을 의심해야 하나요?
5. 노드의 실제 CPU 사용률은 10%인데 새 Pod가 `Insufficient cpu`로 `Pending`입니다. 어떻게 이런 일이 가능한가요?
6. LimitRange와 ResourceQuota는 각각 무엇을 기준으로 제한하나요?
7. `kubectl run test --image=nginx`를 실행했더니 `must specify limits.cpu ...` 오류가 났습니다. 원인은 무엇이고, 어떻게 하면 되나요?
8. Deployment의 `READY`가 `3/5`에서 멈췄는데 `kubectl get pod`에는 `Running` Pod 3개만 보입니다. 어디를 확인해야 하나요?

<details><summary>정답 보기</summary>

1. requests는 스케줄러가 Pod를 배치할 노드를 고를 때 사용하고, limits는 Pod가 실행되는 동안 노드에서 강제됩니다.
2. 0.25 코어입니다. `512m`은 메모리에서 0.512 바이트를 뜻하므로 의도와 전혀 다른 값입니다. `512Mi`라고 써야 합니다.
3. CPU는 강제로 쉬게 해서 느려지고(쓰로틀링), 메모리는 컨테이너가 강제 종료됩니다(`OOMKilled`).
4. 메모리 limit 초과(`OOMKilled`)를 의심합니다. `Reason: OOMKilled`인지 확인하고, 메모리 limit을 늘리거나 앱의 메모리 사용을 줄입니다. (livenessProbe 실패로 죽은 경우에도 137이 나올 수 있으니 Events의 `Killing`도 함께 봅니다)
5. 스케줄러는 실제 사용량이 아니라 requests의 합계를 봅니다. 기존 Pod들이 requests를 크게 적어 두었다면, 실제로는 한가해도 예약상으로는 꽉 찬 것입니다.
6. LimitRange는 컨테이너(Pod) 하나하나의 값을 봅니다(기본값 넣기, min/max 검사). ResourceQuota는 네임스페이스 전체의 requests·limits 합계와 리소스 개수를 봅니다.
7. 네임스페이스에 CPU·메모리 ResourceQuota가 걸려 있는데 Pod에 `resources`를 적지 않았기 때문입니다. Pod에 requests와 limits를 적거나, 기본값을 넣어 주는 LimitRange를 네임스페이스에 만듭니다.
8. Pod를 만드는 ReplicaSet의 Events를 봅니다(`kubectl describe rs`). `FailedCreate ... exceeded quota`가 있으면 `kubectl describe quota`로 어느 항목이 한도에 찼는지 확인하고, 개수나 requests를 줄이거나 쿼터를 늘려 달라고 요청합니다.
</details>

---

다음 장: [18. Job / CronJob — 한 번 실행하고 끝나는 작업](18-batch.md)
