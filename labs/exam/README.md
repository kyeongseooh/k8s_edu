# 종합 실습 — bookstore 서비스를 인계받았다

00장부터 13장까지, 그리고 이미지 빌드에서 배운 것을 한 번에 써 보는 실습입니다. CKA/CKAD처럼 **문제만 주어지고, 방법은 스스로 정합니다.**

| 항목 | 내용 |
|---|---|
| 문제 수 | 18문제 (100점) |
| 제한 시간 | 120분 |
| 합격 기준 | 66점 |
| 참고 자료 | 교재(`docs/`), [치트시트](../../docs/cheatsheet.md), `kubectl explain`, 공식 문서. 풀이(`solutions.md`)는 끝난 뒤에 봅니다 |

## 상황

여러분은 온라인 서점 **bookstore**의 운영 담당자로 오늘 처음 출근했습니다. 전임자는 인수인계 문서 한 장 없이 떠났고, 네임스페이스에는 반쯤 동작하는 서비스들이 남아 있습니다.

| 이름 | 역할 | 상태 |
|---|---|---|
| `catalog` | 도서 목록 웹 | 아직 없음. 새로 배포해야 한다 |
| `orders` | 주문 | 어제 누군가 새 버전을 배포한 뒤로 배포가 끝나지 않고 있다 |
| `payment` | 결제 | Pod는 떠 있는데 접속이 안 된다는 신고가 들어왔다 |
| `cache` | 캐시 | Pod가 한 번도 뜬 적이 없다 |
| `db` | 데이터베이스 | 아직 없음. 새로 만들어야 한다 |
| `api`, `intruder` | 접속 확인용 클라이언트 Pod | 정상. 지우지 않는다 |

## 시작하기

저장소 디렉터리(`README.md`와 `examples/`가 보이는 곳)에서 실행합니다.

```bash
./labs/exam/setup.sh
```

1분쯤 뒤 `준비 완료`가 나오면 시작합니다. 시계를 확인하세요.

> **여러 명이 같은 클러스터를 쓴다면** 네임스페이스가 겹치지 않게 이름을 정해서 실행하고, 문제에 나오는 `exam-lab`을 자기 네임스페이스로 바꿔 읽으세요. 채점과 정리 때도 같은 값을 줍니다.
>
> ```text
> export EXAM_NS=exam-hong
> export EXAM_DIR=~/exam-answers-hong
> ./labs/exam/setup.sh
> ```
>
> 18번은 작업 서버의 Docker를 쓰므로, 서버 계정까지 함께 쓴다면 18번은 한 사람씩 풀어야 합니다.

## 규칙

- 모든 리소스는 네임스페이스 **`exam-lab`** 에 만듭니다. 이름이 지정된 것은 **그 이름 그대로** 만듭니다(채점기가 이름으로 찾습니다).
- "파일에 적으시오"라는 답은 **`~/exam-answers/`** 아래에 지정된 파일 이름으로 저장합니다.
- 이미지는 따로 말이 없으면 `nginx:1.27-alpine`과 `busybox:1.36`을 씁니다.
- 문제는 순서대로 푸는 것이 가장 쉽습니다. 뒤 문제가 앞 문제의 결과를 쓰는 곳은 문제에 적혀 있습니다. 막히면 건너뛰고 나중에 돌아오세요.
- **노드에 레이블이나 taint를 추가하지 않습니다.** 노드 상태를 바꾸는 것은 17번뿐이고, 끝나면 반드시 되돌립니다.
- 채점은 언제든, 몇 번이든 할 수 있습니다. 채점기는 읽기만 합니다.

```text
./labs/exam/grade.sh          # 전체 채점
./labs/exam/grade.sh 7 14     # 7번과 14번만
```

---

## 문제

### 1. 작업 환경 (3점) — [00장](../../docs/00-시작하기-전에.md)

- 매번 `-n`을 붙이지 않도록 현재 컨텍스트의 기본 네임스페이스를 `exam-lab`으로 바꾸시오.
- 이 클러스터의 컨트롤 플레인 노드 이름을 `~/exam-answers/01-control-plane.txt`에 적으시오.

### 2. 컨테이너 2개짜리 Pod (4점) — [01장](../../docs/01-pod.md)

다음 조건의 Pod `healthcheck`를 만드시오.

- 레이블: `app=healthcheck`, `tier=frontend`
- 컨테이너 `web`: 이미지 `nginx:1.27-alpine`
- 컨테이너 `checker`: 이미지 `busybox:1.36`. 5초마다 같은 Pod의 `web` 컨테이너에 HTTP 요청을 보내고, 성공하면 `OK`가 들어간 한 줄을 표준 출력에 찍는다.
-       while true; do
        wget -q -O /dev/null http://127.0.0.1:80/ && echo "$(date +%T) web OK" || echo "$(date +%T) web FAIL"
        sleep 5

### 3. 뜨지 않는 Pod 고치기 (6점) — [01장](../../docs/01-pod.md)

Pod `cache`가 한 번도 실행된 적이 없다. 원인을 찾아 `Running`으로 만드시오.

- Pod 이름(`cache`)과 레이블(`app=cache`)은 그대로 둔다.
- 이미지는 `nginx:1.27-alpine`이어야 한다.
- 노드는 건드리지 않는다. 이 Pod는 어느 노드에서 실행되어도 된다.
- 원인은 하나가 아닐 수 있다.

### 4. Deployment 배포, 업데이트, 스케일 (5점) — [02장](../../docs/02-deployment.md)

1. Deployment `catalog`를 만드시오. 이미지 `nginx:1.26-alpine`, Pod 3개, Pod 레이블 `app=catalog`, 컨테이너 이름 `nginx`.
2. 배포 이력에 메모(`change-cause`)를 남기시오. 내용은 자유.
3. 이미지를 `nginx:1.27-alpine`으로 **롤링 업데이트**하시오. (Deployment를 지우고 다시 만들면 안 된다. 이력이 남아야 한다)
4. Pod를 5개로 늘리시오.

### 5. 잘못된 배포 되돌리기 (5점) — [02장](../../docs/02-deployment.md)

Deployment `orders`의 마지막 배포가 끝나지 않고 있다.

- 무엇이 잘못됐는지 찾아, 문제가 된 이미지 이름(`이름:태그`)을 `~/exam-answers/05-bad-image.txt`에 적으시오.
- **바로 직전의 정상 버전으로 되돌리시오.** Pod 3개가 모두 그 버전으로 실행되어야 한다.

### 6. Service 만들기 (5점) — [03장](../../docs/03-service.md)

4번의 `catalog` Pod들 앞에 Service 두 개를 만드시오.

- `catalog`: ClusterIP, 포트 80 → 컨테이너 포트 80
- `catalog-np`: NodePort, 포트 80 → 컨테이너 포트 80. NodePort 번호는 자동으로 배정받는다.
- 배정된 NodePort 번호를 `~/exam-answers/06-nodeport.txt`에 적으시오.
- 클러스터 안에서는 `kubectl exec api -- wget -qO- -T 3 http://catalog`로, 밖에서는 `curl http://<노드IP>:<NodePort>`로 접속되어야 한다.

### 7. 접속되지 않는 Service 고치기 (6점) — [03장](../../docs/03-service.md)

`kubectl exec api -- wget -qO- -T 3 http://payment`가 실패한다. 원인을 찾아 `payment page ...`가 응답되게 하시오.

- **Deployment `payment`는 수정하지 않는다.** Service만 고친다.
- 원인은 하나가 아닐 수 있다.

### 8. ConfigMap (6점) — [04장](../../docs/04-configmap.md)

1. ConfigMap `catalog-config`를 만드시오.

   | key | value |
   |---|---|
   | `APP_MODE` | `production` |
   | `index.html` | `bookstore catalog v1` |

2. Deployment `catalog`를 수정하시오. (4번에서 만든 이미지·Pod 수·이력은 유지한다)
   - 컨테이너의 환경변수 `APP_MODE`에 ConfigMap의 `APP_MODE` 값이 들어간다.
   - ConfigMap의 `index.html`이 `/usr/share/nginx/html/index.html` 파일로 나타난다.
3. `kubectl exec api -- wget -qO- -T 3 http://catalog`가 `bookstore catalog v1`을 응답해야 한다.

### 9. Secret (5점) — [05장](../../docs/05-secret.md)

1. Secret `db-cred`를 만드시오. `username=bookstore`, `password=S3cret-2026`
2. Pod `db-client`를 만드시오. 이미지 `busybox:1.36`, 계속 떠 있도록 `sleep`을 실행한다.
   - 환경변수 `DB_USER` ← Secret의 `username`, `DB_PASSWORD` ← Secret의 `password` (값을 YAML에 직접 적지 않는다)
   - Secret 전체를 `/etc/db-cred` 디렉터리에 파일로 마운트한다.
3. 전임자가 남긴 Secret `legacy-token`의 key `token`에 들어 있는 **원래 값**을 `~/exam-answers/09-token.txt`에 적으시오.

### 10. PVC와 회수 정책 (5점) — [06장](../../docs/06-pv-pvc.md)

매출 보고서를 보관할 저장소가 필요하다.

1. PVC `report-data`를 만드시오. 1Gi, `ReadWriteOnce`, 클러스터의 기본 StorageClass.
2. 이 PVC를 `/data`에 마운트한 Pod `report-writer`를 만드시오. 이미지 `busybox:1.36`, `sleep` 실행.
3. Pod 안에서 `/data/report.txt` 파일에 `2026-Q4 sales report` 한 줄을 쓰시오.
4. PVC가 지워져도 데이터가 남도록, 연결된 PV의 회수 정책을 `Retain`으로 바꾸시오.

### 11. 지워진 PVC의 데이터 되살리기 (5점) — [06장](../../docs/06-pv-pvc.md)

누군가 실수로 PVC를 지웠다고 가정한다. **10번을 먼저 끝내야 한다.**

1. 사고를 재현한다: Pod `report-writer`와 PVC `report-data`를 지우시오.
2. 남아 있는 PV를 새 PVC `report-restore`에 연결하시오. **새 PV가 만들어지면 안 된다.**
3. `report-restore`를 `/data`에 마운트한 Pod `report-reader`(`busybox:1.36`, `sleep`)를 만들어, `kubectl exec report-reader -- cat /data/report.txt`로 10번에서 쓴 내용이 나오게 하시오.

### 12. StatefulSet과 Headless Service (7점) — [07장](../../docs/07-statefulset.md), [08장](../../docs/08-headless-service.md)

Pod마다 고정된 이름과 자기만의 저장소를 가지는 `db`를 만드시오. (실제 DB 대신 nginx를 쓴다)

- Headless Service `db`: 포트 80, 대상 Pod 레이블 `app=db`
- StatefulSet `db`: Pod 3개, 이미지 `nginx:1.27-alpine`, Pod 레이블 `app=db`
- Pod마다 1Gi PVC를 하나씩 가진다. PVC 이름은 `data-db-0`, `data-db-1`, `data-db-2`가 되어야 하고, `/usr/share/nginx/html`에 마운트한다.
- 각 Pod는 요청을 받으면 **자기 Pod 이름**(`db-0` 등)을 응답한다. 예: `kubectl exec api -- wget -qO- -T 3 http://db-1.db` → `db-1`
- `db-2` Pod의 **전체 DNS 이름**(`.cluster.local`로 끝나는 이름)을 `~/exam-answers/12-dns.txt`에 적으시오.

### 13. DaemonSet (4점) — [09장](../../docs/09-daemonset.md)

로그 수집기 역할의 DaemonSet `log-agent`를 만드시오.

- 이미지 `busybox:1.36`, Pod 레이블 `app=log-agent`
- **컨트롤 플레인을 포함한 모든 노드**에 하나씩 실행된다.
- 환경변수 `NODE_NAME`에 자기가 실행 중인 노드의 이름이 들어가고, 10초마다 그 이름이 들어간 한 줄을 출력한다.

### 14. Ingress (7점) — [10장](../../docs/10-ingress.md)

**7번과 8번을 먼저 끝내야 한다.** Ingress 컨트롤러는 `ingress-nginx`(IngressClass `nginx`)가 설치되어 있다.

1. Ingress `bookstore`를 만드시오. 호스트 `bookstore.exam-lab.example.com` 하나에서 경로로 나눈다.

   | 요청 경로 | 보낼 곳 | 뒤쪽 앱이 받는 경로 |
   |---|---|---|
   | `/catalog` | Service `catalog`의 80 | `/` |
   | `/payment` | Service `payment`의 80 | `/` |

2. 이미 있는 Ingress `orders`(호스트 `orders.exam-lab.example.com`)로 접속하면 503이 나온다. 원인을 찾아 `orders page ...`가 응답되게 하시오.

확인 방법: `curl -H "Host: <호스트>" http://<Ingress 입구 주소>/<경로>`

### 15. RBAC (7점) — [11장](../../docs/11-rbac.md)

1. 배포 자동화용 ServiceAccount `deployer`를 만들고, Role `deploy-manager`와 RoleBinding `deployer-binding`으로 권한을 주시오.
   - Deployment를 조회(`get`, `list`, `watch`)하고 만들고 고칠(`create`, `update`, `patch`) 수 있다.
   - Deployment를 **지울 수는 없다.** 그 밖의 권한은 주지 않는다.
2. 사용자 `jane`은 이 네임스페이스의 리소스를 **읽기만** 할 수 있어야 한다. 미리 만들어져 있는 ClusterRole을 쓰고, RoleBinding 이름은 `jane-view`로 한다.
3. 그룹 `dev-team`에 속한 사용자는 이 네임스페이스의 리소스를 만들고 고치고 지울 수 있어야 한다. 미리 만들어져 있는 ClusterRole을 쓰고, RoleBinding 이름은 `dev-team-edit`으로 한다.
4. 전임자가 ServiceAccount `monitor`에게 Pod와 Pod 로그를 읽는 권한을 주려고 Role `pod-monitor`와 RoleBinding `monitor-binding`을 만들어 두었는데 동작하지 않는다. 고치시오. (원인은 하나가 아닐 수 있다)

2번과 3번의 권한은 **다른 네임스페이스에서는 적용되면 안 된다.**

### 16. NetworkPolicy (5점) — [12장](../../docs/12-networkpolicy.md)

**12번을 먼저 끝내야 한다.** NetworkPolicy `db-allow-api`를 만드시오.

- 적용 대상: 레이블 `app=db`인 Pod
- 레이블 `role=api`인 Pod에서 오는 TCP 80번 접속만 허용하고, 나머지 들어오는 접속은 모두 막는다.
- `kubectl exec api -- wget -qO- -T 3 http://db-0.db`는 성공하고, `kubectl exec intruder -- wget -qO- -T 3 http://db-0.db`는 실패해야 한다.
- `api`와 `intruder` Pod는 수정하지 않는다.

### 17. 노드 점검과 PodDisruptionBudget (7점) — [13장](../../docs/13-cordon-drain.md)

**4번과 5번을 먼저 끝내야 한다.** 다음 주에 워커 노드의 OS 패치가 예정되어 있다.

1. PodDisruptionBudget `catalog-pdb`를 만드시오. `catalog` Pod 5개 중 **4개 이상**은 항상 준비 상태여야 한다.
2. `orders` Pod가 실행 중인 노드 하나를 골라, 그 이름을 `~/exam-answers/17-node.txt`에 적으시오.
3. 그 노드에서 **`orders` Pod만** 내보내시오(drain). 이 클러스터에는 다른 서비스도 돌고 있으므로 `--pod-selector=app=orders`로 대상을 제한하고, DaemonSet의 Pod는 무시한다.
4. drain이 끝나지 않는다면 원인을 찾아 고치시오. 단 `orders`의 Pod 수(3개)는 바꾸지 않고, `orders-pdb`를 지우지도 않는다. 점검 중에도 `orders` Pod가 **2개 이상**은 준비 상태로 남아야 한다.
5. 점검이 끝났다고 가정하고 노드를 원래대로 되돌리시오. **cordon 상태로 남은 노드가 없어야 한다.**

### 18. 이미지 빌드 (8점) — [플랫폼 01장](../../platform/docs/01-harbor.md) 2절

개발팀이 `labs/exam/app/app.py`(8080 포트에서 응답하는 작은 웹 서버)를 넘겨주었다. 이 디렉터리에 `Dockerfile`을 작성해 이미지를 만드시오.

- 바탕 이미지 `python:3.12-alpine`, 작업 디렉터리 `/app`, `app.py`를 그 안에 복사한다.
- 빌드 인자 `APP_VERSION`(기본값 `v1`)을 받아, 같은 이름의 환경변수로 컨테이너에 전달한다.
- root가 아닌 사용자(UID `65534`)로 실행하고, 사용하는 포트 8080을 표시한다.
- 컨테이너가 시작되면 `python app.py`를 실행한다.

그리고

1. 기본값 그대로 `bookstore-api:v1`을 빌드하시오.
2. 빌드 인자로 버전을 `v2`로 바꿔 `bookstore-api:v2`를 빌드하시오. (Dockerfile은 고치지 않는다)
3. `bookstore-api:v2`를 이름 `bookstore-api`인 컨테이너로 백그라운드 실행하고, 작업 서버의 18080 포트로 접속되게 하시오. `curl http://localhost:18080/`의 응답에 `version=v2`가 있어야 한다.

---

## 끝난 뒤

```text
./labs/exam/grade.sh          # 최종 채점
./labs/exam/cleanup.sh        # 네임스페이스, 남은 PV, 실습용 컨테이너와 이미지를 지운다
```

틀린 문제는 [풀이](solutions.md)에서 해당 번호만 확인하고, **정리한 뒤 처음부터 다시** 풀어 보세요. 두 번째에는 90분 안에 끝내는 것을 목표로 합니다.

## 보너스 (채점하지 않음) — 내가 만든 이미지를 클러스터에서 실행하기

Harbor를 쓸 수 있는 환경이라면 18번의 이미지를 클러스터에 올려 보세요. ([플랫폼 01장](../../platform/docs/01-harbor.md) 3~5절)

1. `bookstore-api:v2`를 Harbor의 비공개 프로젝트에 push한다.
2. `docker-registry` 타입 Secret을 만들고, `imagePullSecrets`로 그 이미지를 받아 실행하는 Deployment `bookstore-api`(Pod 2개)와 Service(포트 80 → 8080)를 만든다.
3. 14번의 Ingress `bookstore`에 `/api` 경로를 추가해 `version=v2` 응답을 확인한다.
