# 11. RBAC — 누가 무엇을 할 수 있는가

**이 장을 마치면**

- Role, RoleBinding, ServiceAccount가 각각 무엇이고 어떻게 연결되는지 설명할 수 있습니다.
- 읽기 전용 계정을 만들고, 허용된 것과 거부되는 것을 직접 확인합니다.
- Role의 `apiGroups`에 무엇을 적어야 하는지 `apiVersion`에서 찾아낼 수 있습니다.
- ServiceAccount뿐 아니라 사람(User)과 그룹(Group)에게도 권한을 줄 수 있습니다.
- `Forbidden` 오류가 났을 때 `kubectl auth can-i`로 원인을 찾을 수 있습니다.

---

## 1. 왜 필요한가

지금까지는 무엇이든 할 수 있는 관리자 계정으로 실습했습니다. 하지만 실제 클러스터는 여러 사람과 프로그램이 함께 씁니다.

- 신입 사원이 운영 DB의 Secret을 조회할 수 있으면 안 된다.
- 모니터링 프로그램은 Pod 목록을 **읽기만** 하면 되고, 지울 수 있으면 안 된다.
- 배포 자동화 도구는 자기 팀 네임스페이스에만 배포할 수 있어야 한다.

**RBAC(Role-Based Access Control, 역할 기반 접근 제어)** 은 쿠버네티스의 권한 체계입니다. "필요한 만큼만 허용한다"가 기본 원칙입니다.

## 2. 세 가지 조각

![RBAC 구조](../images/11-rbac.svg)

| 조각 | 답하는 질문 | 설명 |
|---|---|---|
| **Subject** (주체) | 누가? | 사람(User), 그룹(Group), 프로그램(**ServiceAccount**) |
| **Role** | 무엇을? | 허용할 **리소스**(pods, secrets…)와 **동작**(get, list, create, delete…)의 목록 |
| **RoleBinding** | 누구에게 무엇을? | Subject와 Role을 연결 |

**ServiceAccount**는 사람이 아니라 **프로그램(Pod)을 위한 계정**입니다. Pod 안의 앱이 쿠버네티스 API를 호출할 때 이 계정의 권한으로 호출합니다.
**User**와 **Group**은 `kubectl`을 쓰는 **사람**과 그 사람이 속한 묶음입니다.

3~4절은 ServiceAccount로 실습하고, 5절에서 같은 방법을 User와 Group에 적용합니다. 주체의 종류만 다를 뿐 Role과 RoleBinding을 쓰는 방법은 같습니다.

RBAC은 **허용만** 적습니다. Role에 적히지 않은 것은 모두 거부됩니다. "이것은 금지"라고 적는 방법은 없습니다.

### 범위: 네임스페이스 vs 클러스터

| | 네임스페이스 안에서만 | 클러스터 전체 |
|---|---|---|
| 권한 목록 | Role | ClusterRole |
| 연결 | RoleBinding | ClusterRoleBinding |

처음에는 Role과 RoleBinding만 알아도 충분합니다. ClusterRole은 4절에서 한 가지 쓰임새만 봅니다.

## 3. 실습 ① — 읽기 전용 계정 만들기

### 3-1. 지금 내 권한 확인

`kubectl auth can-i`는 "내가 이 동작을 할 수 있나?"를 물어보는 명령입니다.

```bash
kubectl auth can-i list pods
kubectl auth can-i '*' '*'
```

```
yes
yes
```

두 번째는 "모든 리소스에 모든 동작"입니다. 지금 계정은 관리자입니다.

### 3-2. ServiceAccount, Role, RoleBinding 만들기

([examples/11-rbac/rbac.yaml](../examples/11-rbac/rbac.yaml))

```yaml
# 1) 누가: ServiceAccount
apiVersion: v1
kind: ServiceAccount
metadata:
  name: viewer
---
# 2) 무엇을: Role (권한 목록)
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: pod-reader
rules:
- apiGroups: [""]                    # ""는 core 그룹 (Pod, Service, ConfigMap 등)
  resources: ["pods"]                # 대상 리소스
  verbs: ["get", "list", "watch"]    # 허용할 동작 (읽기만)
---
# 3) 연결: RoleBinding (viewer에게 pod-reader를 준다)
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: viewer-pod-reader
subjects:                            # 누구에게
- kind: ServiceAccount
  name: viewer
  namespace: edu-lab                 # ServiceAccount가 있는 네임스페이스
roleRef:                             # 어떤 권한을
  kind: Role
  name: pod-reader
  apiGroup: rbac.authorization.k8s.io
```

> 네임스페이스 이름이 `edu-lab`이 아니라면, 이 장의 YAML 파일들에서 `namespace: edu-lab` 부분과 아래 명령의 `edu-lab`을 자기 네임스페이스로 바꾸세요.

```bash
kubectl apply -f examples/11-rbac/rbac.yaml
kubectl get serviceaccount,role,rolebinding
```

```
NAME                     SECRETS   AGE
serviceaccount/default   0         38m
serviceaccount/viewer    0         0s

NAME                                        CREATED AT
role.rbac.authorization.k8s.io/pod-reader   2026-11-20T10:48:46Z

NAME                                                      ROLE              AGE
rolebinding.rbac.authorization.k8s.io/viewer-pod-reader   Role/pod-reader   0s
```

> `default` ServiceAccount는 네임스페이스마다 자동으로 생깁니다. Pod에 ServiceAccount를 지정하지 않으면 이것이 쓰입니다.

### 3-3. `apiGroups`에는 무엇을 적나요?

Role의 `rules`에서 가장 헷갈리는 칸이 `apiGroups`입니다. 한 번 정리하고 넘어갑니다.

쿠버네티스의 리소스 종류는 수십 가지이고, 성격이 비슷한 것끼리 **API 그룹**이라는 묶음으로 나뉘어 있습니다. 파일을 폴더에 나눠 담은 것과 같습니다.
그래서 Role에서 리소스를 가리킬 때는 **"어느 그룹의(`apiGroups`) 어떤 리소스(`resources`)"** 를 함께 적습니다.

그룹 이름은 새로 외울 필요가 없습니다. **그 리소스를 만들 때 쓰는 YAML의 `apiVersion`에 이미 적혀 있습니다.** `apiVersion`은 `그룹/버전` 형식이고, `/` 앞부분이 그룹입니다.

![apiVersion에서 apiGroups 찾기](../images/11-apigroups.svg)

| 리소스 | 그 리소스 YAML의 `apiVersion` | 그룹 | Role의 `apiGroups`에 적을 값 |
|---|---|---|---|
| pods, services, configmaps, secrets | `v1` | 이름 없음 (core 그룹) | `""` (빈 문자열) |
| deployments, statefulsets, daemonsets | `apps/v1` | `apps` | `"apps"` |
| jobs, cronjobs | `batch/v1` | `batch` | `"batch"` |
| ingresses, networkpolicies | `networking.k8s.io/v1` | `networking.k8s.io` | `"networking.k8s.io"` |

- **`/`가 없는 `v1`** 은 그룹 이름이 없다는 뜻입니다. Pod, Service처럼 쿠버네티스 초기부터 있던 리소스가 여기에 속하고, 이 묶음을 **core 그룹**이라고 부릅니다. 이름이 없으므로 빈 문자열 `""`을 적습니다. 앞의 `pod-reader`가 `apiGroups: [""]`인 이유입니다.
- **버전(`v1`)은 Role에 적지 않습니다.** 그룹 이름만 적습니다.

YAML을 보지 않고 명령으로도 확인할 수 있습니다. `kubectl explain`의 첫 줄에 그룹이 나옵니다.

```bash
kubectl explain deployment | head -3
kubectl explain pod | head -3
```

```
GROUP:      apps
KIND:       Deployment
VERSION:    v1

KIND:       Pod
VERSION:    v1
```

Deployment는 `GROUP: apps`이고, Pod는 `GROUP` 줄이 아예 없습니다(core 그룹). 그룹에 속한 리소스를 한꺼번에 보려면 `kubectl api-resources`를 씁니다.

```bash
kubectl api-resources --api-group=apps
```

```
NAME                  SHORTNAMES   APIVERSION   NAMESPACED   KIND
controllerrevisions                apps/v1      true         ControllerRevision
daemonsets            ds           apps/v1      true         DaemonSet
deployments           deploy       apps/v1      true         Deployment
replicasets           rs           apps/v1      true         ReplicaSet
statefulsets          sts          apps/v1      true         StatefulSet
```

**NAME** 열이 `resources`에 적을 이름이고, **APIVERSION** 열의 `/` 앞부분이 `apiGroups`에 적을 값입니다. (`--api-group=apps`를 빼면 모든 리소스가 나옵니다.)

**그룹을 틀리게 적으면 어떻게 되나요?** 아래 Role은 오류 없이 만들어집니다.

```yaml
rules:
- apiGroups: [""]                    # 틀림: Deployment는 core 그룹이 아니라 apps 그룹
  resources: ["deployments"]
  verbs: ["get", "list"]
```

하지만 이것은 "core 그룹의 deployments"라는 **존재하지 않는 리소스**에 권한을 준 것이어서, 실제 Deployment는 여전히 조회할 수 없습니다.
쿠버네티스는 이런 실수를 알려 주지 않습니다. `apiGroups`와 `resources`는 항상 짝으로 맞춰 적어야 합니다.

그룹이 다른 리소스를 한 Role에 담을 때는 `rules` 항목을 나눠 적습니다. 5절의 예제에서 써 봅니다.

```yaml
rules:
- apiGroups: [""]                    # core 그룹
  resources: ["pods", "services"]
  verbs: ["get", "list"]
- apiGroups: ["apps"]                # apps 그룹
  resources: ["deployments"]
  verbs: ["get", "list"]
```

### 3-4. viewer의 권한 확인

`--as` 옵션을 붙이면 **다른 계정인 척** 명령을 실행해 볼 수 있습니다. ServiceAccount의 정식 이름은 `system:serviceaccount:네임스페이스:이름`입니다.

```bash
SA=system:serviceaccount:edu-lab:viewer

kubectl auth can-i list pods --as=$SA
kubectl auth can-i delete pods --as=$SA
kubectl auth can-i list secrets --as=$SA
kubectl auth can-i list pods --as=$SA -n default
```

```
yes
no
no
no
```

| 질문 | 답 | 이유 |
|---|---|---|
| Pod 목록 조회 | yes | Role에 `pods` + `list`가 있다 |
| Pod 삭제 | no | `verbs`에 `delete`가 없다 |
| Secret 목록 조회 | no | `resources`에 `secrets`가 없다 |
| `default` 네임스페이스의 Pod 조회 | no | Role과 RoleBinding은 `edu-lab` 안에서만 유효하다 |

### 3-5. 실제로 해 보기

`can-i`는 묻기만 합니다. 실제로 명령을 실행해 봅니다.

```bash
kubectl run hello --image=nginx:1.27-alpine

kubectl get pods --as=$SA
kubectl delete pod hello --as=$SA
kubectl get secrets --as=$SA
```

```
NAME    READY   STATUS    RESTARTS   AGE
hello   1/1     Running   0          5s

Error from server (Forbidden): pods "hello" is forbidden: User "system:serviceaccount:edu-lab:viewer" cannot delete resource "pods" in API group "" in the namespace "edu-lab"

Error from server (Forbidden): secrets is forbidden: User "system:serviceaccount:edu-lab:viewer" cannot list resource "secrets" in API group "" in the namespace "edu-lab"
```

**`Forbidden` 메시지에는 필요한 정보가 다 들어 있습니다.** 읽는 법을 익혀 두세요.

```
User "system:serviceaccount:edu-lab:viewer"   ← 누가
cannot delete                                 ← 어떤 동작을 (verb)
resource "pods"                               ← 어떤 리소스에 (resource)
in API group ""                               ← 어느 그룹의 (apiGroups, ""는 core 그룹)
in the namespace "edu-lab"                    ← 어느 네임스페이스에서
```

이 다섯 가지를 그대로 Role의 `rules`와 RoleBinding에 채워 넣으면 해결됩니다.

### 3-6. Pod 안에서 확인하기

`--as`는 흉내였습니다. 이번에는 **실제로 `viewer` 계정으로 실행되는 Pod**를 만들어 그 안에서 API를 호출합니다.
([examples/11-rbac/pod-viewer.yaml](../examples/11-rbac/pod-viewer.yaml))

```yaml
spec:
  serviceAccountName: viewer         # 이 Pod는 viewer의 권한으로 API를 호출한다
  containers:
  - name: app
    image: curlimages/curl:8.10.1
    command: ["sleep", "3600"]
```

```bash
kubectl apply -f examples/11-rbac/pod-viewer.yaml
kubectl wait --for=condition=Ready pod/viewer-pod --timeout=90s
kubectl exec viewer-pod -- ls /var/run/secrets/kubernetes.io/serviceaccount
```

```
ca.crt
namespace
token
```

쿠버네티스가 Pod 안에 **`token`** 파일을 넣어 주었습니다. 이것이 `viewer`의 신분증입니다. 앱은 이 토큰을 붙여서 API 서버를 호출합니다.

토큰으로 API를 호출하고 HTTP 상태 코드를 출력하는 스크립트([examples/11-rbac/api-call.sh](../examples/11-rbac/api-call.sh))를 Pod 안에서 실행합니다.

```bash
kubectl exec -i viewer-pod -- sh -s pods < examples/11-rbac/api-call.sh
kubectl exec -i viewer-pod -- sh -s secrets < examples/11-rbac/api-call.sh
```

```
pods: HTTP 200
secrets: HTTP 403
```

Pod 목록 조회는 **200(성공)**, Secret 목록 조회는 **403(Forbidden)** 입니다. 3-4에서 `can-i`로 확인한 결과와 같습니다.

## 4. 실습 ② — 미리 만들어진 권한 묶음 쓰기

리소스마다 Role을 일일이 쓰기는 번거롭습니다. 쿠버네티스에는 자주 쓰는 권한 묶음이 **ClusterRole**로 미리 만들어져 있습니다.

| ClusterRole | 권한 |
|---|---|
| `view` | 대부분의 리소스 **읽기** (Secret 제외) |
| `edit` | 읽기 + 대부분의 리소스 만들기/고치기/지우기 |
| `admin` | `edit` + 그 네임스페이스의 Role/RoleBinding 관리 |
| `cluster-admin` | 클러스터의 모든 것 |

ClusterRole을 **RoleBinding**으로 연결하면, 그 권한이 **그 네임스페이스 안에서만** 적용됩니다.
([examples/11-rbac/rolebinding-view.yaml](../examples/11-rbac/rolebinding-view.yaml))

```yaml
roleRef:
  kind: ClusterRole                  # Role 대신 ClusterRole을 가리킨다
  name: view
  apiGroup: rbac.authorization.k8s.io
```

```bash
kubectl apply -f examples/11-rbac/rolebinding-view.yaml

kubectl auth can-i list services --as=$SA
kubectl auth can-i list deployments --as=$SA
kubectl auth can-i list secrets --as=$SA
kubectl auth can-i create deployments --as=$SA
kubectl auth can-i list services --as=$SA -n default
```

```
yes
yes
no
no
no
```

Service와 Deployment도 읽을 수 있게 됐습니다. Secret은 `view`에 포함되지 않아 여전히 안 되고, 만들기도 안 되고, 다른 네임스페이스도 안 됩니다.

> **주의**: `cluster-admin`을 ClusterRoleBinding으로 연결하면 그 계정은 클러스터의 모든 것을 할 수 있게 됩니다.
> "일단 되게 하려고" 이 권한을 주는 것은 가장 흔하고 위험한 실수입니다.

## 5. 실습 ③ — 사람(User)과 그룹(Group)에게 권한 주기

지금까지는 프로그램용 계정인 ServiceAccount에 권한을 줬습니다. 이번에는 `kubectl`을 쓰는 **사람**에게 줍니다.

### 5-1. 쿠버네티스에는 User라는 리소스가 없습니다

ServiceAccount는 `kubectl`로 만들고 조회할 수 있는 리소스입니다. User는 그렇지 않습니다.

```bash
kubectl get serviceaccount
kubectl get users
```

```
NAME      SECRETS   AGE
default   0         11d
viewer    0         5m

error: the server doesn't have a resource type "users"
```

쿠버네티스는 **사람 계정을 직접 관리하지 않습니다.** 사용자 이름과 소속 그룹은 클러스터에 접속할 때 내는 **신분증에 적혀 있고**, API 서버는 그것을 읽을 뿐입니다.

| 신분증 | 사용자 이름이 적힌 곳 | 그룹이 적힌 곳 |
|---|---|---|
| 클라이언트 인증서 (kubeconfig에 들어 있는 것) | 인증서의 CN | 인증서의 O |
| 로그인 시스템이 발급한 토큰 (OIDC, 예: Keycloak) | 토큰의 사용자 항목 | 토큰의 그룹 항목 |

지금 내가 누구로 접속해 있는지는 `kubectl auth whoami`로 봅니다.

```bash
kubectl auth whoami
```

```
ATTRIBUTE   VALUE
Username    kubernetes-admin
Groups      [system:masters system:authenticated]
```

> 출력은 접속 방법에 따라 다릅니다. 여기서는 관리자 인증서로 접속했고, 사용자 이름은 `kubernetes-admin`, 그룹은 두 개입니다.
> `system:masters`는 모든 권한을 가진 특별한 그룹이고(3-1에서 전부 `yes`가 나온 이유), `system:authenticated`는 인증에 성공한 모든 사용자가 자동으로 속하는 그룹입니다.

세 가지 주체를 비교하면 다음과 같습니다.

| | ServiceAccount | User | Group |
|---|---|---|---|
| 누구인가 | 프로그램(Pod) | 사람 한 명 | 사람들의 묶음 |
| 쿠버네티스 리소스인가 | 예 (`kubectl create serviceaccount`) | 아니요 (신분증에 적힌 이름) | 아니요 (신분증에 적힌 그룹) |
| 네임스페이스에 속하는가 | 예 | 아니요 | 아니요 |
| `subjects`에 적는 것 | `kind`, `name`, `namespace` | `kind`, `name`, `apiGroup` | `kind`, `name`, `apiGroup` |

### 5-2. User와 Group에 RoleBinding 연결하기

사용자 `jane` 한 명에게는 3절에서 만든 `pod-reader`를, `dev-team` 그룹 전체에게는 Pod와 Deployment를 읽는 새 Role `app-viewer`를 줍니다.
([examples/11-rbac/user-group.yaml](../examples/11-rbac/user-group.yaml))

```yaml
# 1) 무엇을: Pod와 Deployment를 읽는 Role (그룹이 다른 리소스는 rules 항목을 나눠 적는다)
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: app-viewer
rules:
- apiGroups: [""]                    # Pod는 core 그룹 (apiVersion: v1)
  resources: ["pods"]
  verbs: ["get", "list", "watch"]
- apiGroups: ["apps"]                # Deployment는 apps 그룹 (apiVersion: apps/v1)
  resources: ["deployments"]
  verbs: ["get", "list", "watch"]
---
# 2) 사용자 한 명에게: jane에게 pod-reader를 준다
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: jane-pod-reader
subjects:
- kind: User                         # 사람 한 명
  name: jane                         # 인증서나 로그인 토큰에 적힌 사용자 이름
  apiGroup: rbac.authorization.k8s.io
roleRef:
  kind: Role
  name: pod-reader
  apiGroup: rbac.authorization.k8s.io
---
# 3) 그룹 전체에게: dev-team 그룹에 속한 모든 사용자에게 app-viewer를 준다
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: dev-team-app-viewer
subjects:
- kind: Group                        # 그룹에 속한 모든 사용자
  name: dev-team
  apiGroup: rbac.authorization.k8s.io
roleRef:
  kind: Role
  name: app-viewer
  apiGroup: rbac.authorization.k8s.io
```

ServiceAccount 때와 달라진 곳은 `subjects`뿐입니다.

- `kind`가 `User` 또는 `Group`입니다.
- `namespace`가 없습니다. User와 Group은 네임스페이스에 속하지 않습니다.
- `apiGroup: rbac.authorization.k8s.io`를 적습니다. (ServiceAccount는 core 그룹이라 생략했습니다.)

```bash
kubectl apply -f examples/11-rbac/user-group.yaml
kubectl get rolebinding -o wide
```

```
role.rbac.authorization.k8s.io/app-viewer created
rolebinding.rbac.authorization.k8s.io/jane-pod-reader created
rolebinding.rbac.authorization.k8s.io/dev-team-app-viewer created

NAME                  ROLE               AGE   USERS   GROUPS     SERVICEACCOUNTS
dev-team-app-viewer   Role/app-viewer    0s            dev-team
jane-pod-reader       Role/pod-reader    0s    jane
viewer-pod-reader     Role/pod-reader    5m                       edu-lab/viewer
viewer-view           ClusterRole/view   2m                       edu-lab/viewer
```

`-o wide`를 붙이면 RoleBinding마다 누구에게 연결됐는지가 USERS / GROUPS / SERVICEACCOUNTS 열로 나뉘어 보입니다.

`jane`이라는 사용자나 `dev-team`이라는 그룹을 **미리 만들지 않았는데도** 오류가 없습니다. RoleBinding은 "앞으로 이 이름으로 접속하는 요청이 오면 이 권한을 준다"는 약속일 뿐입니다.

### 5-3. jane의 권한 확인

`--as=사용자이름`으로 그 사용자인 척 물어봅니다.

```bash
kubectl auth can-i list pods --as=jane
kubectl auth can-i list deployments --as=jane
kubectl auth can-i delete pods --as=jane
kubectl get deployments --as=jane
```

```
yes
no
no
Error from server (Forbidden): deployments.apps is forbidden: User "jane" cannot list resource "deployments" in API group "apps" in the namespace "edu-lab"
```

`jane`은 `pod-reader`만 받았으므로 Pod 읽기만 됩니다. `Forbidden` 메시지의 주체가 이번에는 `User "jane"`입니다.

### 5-4. 그룹으로 받은 권한 확인

`bob`이라는 사용자에게는 아무 RoleBinding도 만들지 않았습니다. `--as-group`을 붙여 **`dev-team` 그룹에 속한 bob**인 척해 봅니다.

```bash
kubectl auth can-i list pods --as=bob
kubectl auth can-i list pods --as=bob --as-group=dev-team
kubectl auth can-i list deployments --as=bob --as-group=dev-team
kubectl auth can-i list secrets --as=bob --as-group=dev-team
kubectl auth whoami --as=bob --as-group=dev-team
```

```
no
yes
yes
no
ATTRIBUTE   VALUE
Username    bob
Groups      [dev-team system:authenticated]
```

| 질문 | 답 | 이유 |
|---|---|---|
| 그룹이 없는 bob의 Pod 조회 | no | bob 개인에게 연결된 RoleBinding이 없다 |
| `dev-team`에 속한 bob의 Pod 조회 | yes | 그룹에 연결된 `app-viewer`의 첫 번째 규칙 (core 그룹의 pods) |
| `dev-team`에 속한 bob의 Deployment 조회 | yes | `app-viewer`의 두 번째 규칙 (apps 그룹의 deployments) |
| `dev-team`에 속한 bob의 Secret 조회 | no | `app-viewer`에 secrets가 없다 |

**사람이 많을 때는 그룹에 권한을 주는 편이 좋습니다.** 새 사람이 오면 로그인 시스템에서 그룹에 넣기만 하면 되고, RoleBinding은 고치지 않아도 됩니다. 한 사용자가 받는 권한은 **개인에게 연결된 것과 속한 그룹들에 연결된 것을 모두 합친 것**입니다.

> `--as`와 `--as-group`은 관리자가 권한을 **미리 확인해 보는** 기능입니다. 실제로 `jane`으로 접속하려면 `jane`이라고 적힌 인증서나 로그인 토큰이 있어야 합니다.
> 사람이 자기 계정으로 로그인하고 그룹에 따라 권한을 받는 실습은 플랫폼 과정 [05. Keycloak 계정으로 kubectl 쓰기](../platform/docs/05-keycloak-kubectl.md)에서 합니다.

## 6. 고장 내고 고쳐 보기 — 권한을 줬는데 Forbidden

배포 자동화용 계정 `deployer`에게 Deployment를 관리할 권한을 주려고 합니다.

```bash
kubectl apply -f examples/11-rbac/broken.yaml

D=system:serviceaccount:edu-lab:deployer
kubectl auth can-i create deployments --as=$D
kubectl create deployment test --image=nginx:1.27-alpine --as=$D
```

```
serviceaccount/deployer created
role.rbac.authorization.k8s.io/deploy-manager created
rolebinding.rbac.authorization.k8s.io/deployer-deploy-manager created

no

error: failed to create deployment: deployments.apps is forbidden: User "system:serviceaccount:edu-lab:deployer" cannot create resource "deployments" in API group "apps" in the namespace "edu-lab"
```

세 가지 모두 오류 없이 만들어졌는데 권한이 없습니다. 2절의 그림처럼 **누가 / 무엇을 / 연결** 세 조각을 차례로 확인합니다.

```bash
kubectl get serviceaccount
kubectl describe role deploy-manager
kubectl describe rolebinding deployer-deploy-manager
```

<details><summary>원인과 해결 방법</summary>

```
NAME       SECRETS   AGE
default    0         38m
deployer   0         0s
viewer     0         3s

Name:         deploy-manager
PolicyRule:
  Resources         Non-Resource URLs  Resource Names  Verbs
  ---------         -----------------  --------------  -----
  deployments.apps  []                 []              [get list create update patch delete]

Name:         deployer-deploy-manager
Role:
  Kind:  Role
  Name:  deploy-manager
Subjects:
  Kind            Name     Namespace
  ----            ----     ---------
  ServiceAccount  deployr  edu-lab
```

- ServiceAccount `deployer`는 있습니다.
- Role `deploy-manager`에는 `deployments` + `create`가 있습니다.
- 그런데 RoleBinding의 Subjects가 **`deployr`** 입니다. `e`가 빠졌습니다.

RoleBinding은 **존재하지 않는 계정 이름을 적어도 오류 없이 만들어집니다.** (5-2에서 `jane`을 만들지 않고도 연결할 수 있었던 것과 같은 이유입니다. User나 Group 이름의 오타도 똑같이 조용히 지나갑니다.) [03장](03-service.md)의 Service selector 오타와 같은 종류의 함정입니다. 권한은 `deployr`라는 없는 계정에게 갔고, `deployer`는 아무 권한도 받지 못했습니다.

RoleBinding의 subjects를 고칩니다.

```bash
kubectl patch rolebinding deployer-deploy-manager --type json \
  -p '[{"op":"replace","path":"/subjects/0/name","value":"deployer"}]'

kubectl auth can-i create deployments --as=$D
kubectl create deployment test --image=nginx:1.27-alpine --as=$D
```

```
rolebinding.rbac.authorization.k8s.io/deployer-deploy-manager patched
yes
deployment.apps/test created
```

YAML 파일의 오타를 고친 뒤 `kubectl apply`를 다시 해도 됩니다.

</details>

고친 뒤, `deployer`로 Pod 목록을 조회해 보세요.

```bash
kubectl get pods --as=$D
```

```
Error from server (Forbidden): pods is forbidden: User "system:serviceaccount:edu-lab:deployer" cannot list resource "pods" in API group "" in the namespace "edu-lab"
```

이것은 고장이 아닙니다. Role에 `deployments`만 적었기 때문에 **Deployment는 만들 수 있지만 Pod는 조회할 수 없습니다.** RBAC은 적힌 것만 허용합니다. 필요하다면 Role의 `rules`에 `pods`를 추가해야 합니다.

### Forbidden 문제 해결 순서

| 순서 | 확인할 것 | 명령 |
|---|---|---|
| 1 | 오류 메시지에서 누가 / 동작 / 리소스 / 그룹 / 네임스페이스를 읽는다 | — |
| 2 | 그 계정이 정말 권한이 없는가 | `kubectl auth can-i 동작 리소스 --as=계정` |
| 3 | RoleBinding의 Subjects(종류, 이름, 네임스페이스)가 정확한가 | `kubectl describe rolebinding 이름` |
| 4 | Role에 그 리소스와 동작이 있는가. `apiGroups`가 오류 메시지의 `API group`과 같은가 (3-3) | `kubectl describe role 이름` |
| 5 | Role과 RoleBinding이 **요청한 네임스페이스에** 있는가 | `kubectl get role,rolebinding -n 네임스페이스` |

## 7. 정리

```bash
kubectl delete deployment test
kubectl delete pod hello viewer-pod
kubectl delete -f examples/11-rbac/user-group.yaml -f examples/11-rbac/rolebinding-view.yaml -f examples/11-rbac/broken.yaml
kubectl delete -f examples/11-rbac/rbac.yaml
```

## 8. 알아 두면 좋은 것

- **`roleRef`는 만든 뒤에 바꿀 수 없습니다.** 다른 Role로 바꾸려면 RoleBinding을 지우고 다시 만들어야 합니다. `subjects`는 바꿀 수 있습니다.
- **명령으로도 만들 수 있습니다.**

  ```text
  kubectl create serviceaccount viewer
  kubectl create role pod-reader --verb=get,list,watch --resource=pods
  kubectl create rolebinding viewer-pod-reader --role=pod-reader --serviceaccount=edu-lab:viewer
  kubectl create rolebinding jane-pod-reader --role=pod-reader --user=jane
  kubectl create rolebinding dev-team-app-viewer --role=app-viewer --group=dev-team
  ```

- **ServiceAccount도 그룹에 속합니다.** `edu-lab`의 모든 ServiceAccount는 `system:serviceaccounts:edu-lab` 그룹에 자동으로 속합니다. 이 그룹을 `subjects`에 적으면 그 네임스페이스의 모든 ServiceAccount에게 한 번에 권한을 줄 수 있습니다.

- **계정의 모든 권한 보기**: `kubectl auth can-i --list --as=계정`
- **kubectl의 `Forbidden`과 앱의 HTTP 403은 다릅니다.** 앞의 것은 쿠버네티스 API의 권한 문제이고, 뒤의 것은 앱 자체의 인증/인가 문제입니다.

## 핵심 요약

- RBAC은 누가(Subject) + 무엇을(Role) + 연결(RoleBinding)로 이루어진다.
- Role에는 허용할 리소스와 동작만 적는다. 적지 않은 것은 모두 거부된다.
- ServiceAccount는 Pod(프로그램)를 위한 계정이고, Pod 안에 토큰 파일로 전달된다.
- Role/RoleBinding은 네임스페이스 안에서만 유효하다.
- `apiGroups`에는 리소스 `apiVersion`의 `/` 앞부분을 적는다. `v1`처럼 `/`가 없으면 `""`이다.
- User와 Group은 쿠버네티스 리소스가 아니라 신분증(인증서, 로그인 토큰)에 적힌 이름이다. `subjects`의 `kind`만 바꾸면 같은 방법으로 권한을 준다.
- `kubectl auth can-i ... --as=계정`(그룹은 `--as-group`)으로 권한을 미리 확인한다.
- `Forbidden` 메시지에는 누가·무엇을·어디서가 모두 적혀 있다.

## 확인 문제

1. Role만 만들고 RoleBinding을 만들지 않으면 어떻게 되나요?
2. Role에 `resources: ["pods"]`, `verbs: ["get", "list"]`만 있습니다. 이 권한으로 Pod를 삭제할 수 있나요?
3. Deployment에 대한 권한을 주려면 `apiGroups`에 무엇을 적어야 하나요?
4. `edu-lab`의 RoleBinding으로 권한을 받은 ServiceAccount가 `default` 네임스페이스의 Pod를 조회할 수 있나요?
5. 권한을 줬는데도 `Forbidden`이 납니다. RoleBinding에서 무엇을 확인해야 하나요?
6. CronJob의 `apiVersion`은 `batch/v1`입니다. CronJob 조회 권한을 주는 Role의 `apiGroups`와 `resources`에는 무엇을 적나요?
7. `dev-team` 그룹에 `app-viewer`를 연결했습니다. 내일 `dev-team`에 새로 들어오는 사용자 `carol`에게 권한을 주려면 RoleBinding을 고쳐야 하나요?

<details><summary>정답 보기</summary>

1. 아무에게도 권한이 생기지 않습니다. Role은 권한 목록일 뿐이고, RoleBinding으로 누군가에게 연결해야 효력이 생깁니다.
2. 없습니다. `verbs`에 `delete`가 없습니다. RBAC은 적힌 것만 허용합니다.
3. `"apps"`입니다. Deployment의 `apiVersion`이 `apps/v1`이기 때문입니다.
4. 없습니다. RoleBinding은 자기가 있는 네임스페이스 안에서만 권한을 줍니다.
5. `subjects`의 종류(kind), 이름, 네임스페이스가 실제 계정과 정확히 같은지, `roleRef`가 의도한 Role을 가리키는지 확인합니다.
6. `apiGroups: ["batch"]`, `resources: ["cronjobs"]`입니다. `apiVersion`의 `/` 앞부분이 그룹이고, 버전(`v1`)은 적지 않습니다.
7. 아니요. 권한은 그룹에 연결되어 있으므로, 로그인 시스템(또는 인증서)에서 `carol`이 `dev-team` 그룹에 속하기만 하면 됩니다.
</details>

---

다음 장: [12. NetworkPolicy — Pod 사이의 방화벽](12-networkpolicy.md)
