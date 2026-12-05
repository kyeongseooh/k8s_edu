#!/usr/bin/env bash
# 종합 실습 준비: 네임스페이스를 만들고, 문제에서 "이미 운영 중"이라고 가정하는 리소스(일부는 고장 난 상태)를 배치한다.
#   사용법: ./labs/exam/setup.sh            (여러 명이 같은 클러스터를 쓰면: EXAM_NS=exam-hong ./labs/exam/setup.sh)
set -euo pipefail

NS=${EXAM_NS:-exam-lab}
DIR=${EXAM_DIR:-$HOME/exam-answers}

kubectl get nodes >/dev/null || { echo "클러스터에 연결할 수 없습니다. kubectl get nodes 부터 확인하세요." >&2; exit 1; }

if kubectl get namespace "$NS" >/dev/null 2>&1; then
  echo "네임스페이스 $NS 가 이미 있습니다. 처음부터 다시 하려면 ./labs/exam/cleanup.sh 를 먼저 실행하세요." >&2
  exit 1
fi
if [ -n "$(kubectl get nodes -l disktype=ssd -o name)" ]; then
  echo "경고: disktype=ssd 레이블이 붙은 노드가 있습니다. 3번 문제가 의도대로 고장 나지 않습니다." >&2
fi

echo "[1/4] 네임스페이스 $NS 생성"
kubectl create namespace "$NS"
mkdir -p "$DIR"

echo "[2/4] 운영 중인 리소스 배치"
kubectl -n "$NS" apply -f - <<EOF
# --- 3번: 뜨지 않는 Pod ---
apiVersion: v1
kind: Pod
metadata:
  name: cache
  labels:
    app: cache
spec:
  nodeSelector:
    disktype: ssd
  containers:
  - name: nginx
    image: nginx:1.27-alpime
    ports:
    - containerPort: 80
---
# --- 5번, 14번, 17번: orders ---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: orders
spec:
  replicas: 3
  selector:
    matchLabels:
      app: orders
  template:
    metadata:
      labels:
        app: orders
    spec:
      terminationGracePeriodSeconds: 5
      containers:
      - name: nginx
        image: nginx:1.26-alpine
        command: ["sh", "-c"]
        args:
        - echo "orders page (pod \$(hostname))" > /usr/share/nginx/html/index.html && exec nginx -g 'daemon off;'
        ports:
        - containerPort: 80
---
apiVersion: v1
kind: Service
metadata:
  name: orders
spec:
  selector:
    app: orders
  ports:
  - port: 80
    targetPort: 80
---
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: orders-pdb
spec:
  minAvailable: 3
  selector:
    matchLabels:
      app: orders
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: orders
spec:
  ingressClassName: nginx
  rules:
  - host: orders.$NS.example.com
    http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service:
            name: orders
            port:
              number: 8080
---
# --- 7번, 14번: payment ---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: payment
spec:
  replicas: 2
  selector:
    matchLabels:
      app: payment
  template:
    metadata:
      labels:
        app: payment
    spec:
      terminationGracePeriodSeconds: 5
      containers:
      - name: nginx
        image: nginx:1.27-alpine
        command: ["sh", "-c"]
        args:
        - echo "payment page (pod \$(hostname))" > /usr/share/nginx/html/index.html && exec nginx -g 'daemon off;'
        ports:
        - containerPort: 80
---
apiVersion: v1
kind: Service
metadata:
  name: payment
spec:
  selector:
    app: payments
  ports:
  - port: 80
    targetPort: 8080
---
# --- 9번: 값을 꺼내야 하는 Secret ---
apiVersion: v1
kind: Secret
metadata:
  name: legacy-token
stringData:
  token: bk-7f3a91c2e5d8
---
# --- 15번: 권한이 동작하지 않는 계정 ---
apiVersion: v1
kind: ServiceAccount
metadata:
  name: monitor
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: pod-monitor
rules:
- apiGroups: ["apps"]
  resources: ["pods", "pods/log"]
  verbs: ["get", "list", "watch"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: monitor-binding
subjects:
- kind: ServiceAccount
  name: monitor
  namespace: default
roleRef:
  kind: Role
  name: pod-monitor
  apiGroup: rbac.authorization.k8s.io
---
# --- 접속 확인용 클라이언트 (12번, 16번) ---
apiVersion: v1
kind: Pod
metadata:
  name: api
  labels:
    role: api
spec:
  terminationGracePeriodSeconds: 1
  containers:
  - name: app
    image: busybox:1.36
    command: ["sleep", "infinity"]
---
apiVersion: v1
kind: Pod
metadata:
  name: intruder
  labels:
    role: other
spec:
  terminationGracePeriodSeconds: 1
  containers:
  - name: app
    image: busybox:1.36
    command: ["sleep", "infinity"]
EOF

echo "[3/4] orders 배포 이력 만들기 (1분쯤 걸립니다)"
kubectl -n "$NS" annotate deployment orders kubernetes.io/change-cause="nginx 1.26 최초 배포" >/dev/null
kubectl -n "$NS" rollout status deployment/orders --timeout=180s >/dev/null
kubectl -n "$NS" set image deployment/orders nginx=nginx:1.27-alpine >/dev/null
kubectl -n "$NS" annotate deployment orders --overwrite kubernetes.io/change-cause="nginx 1.27 업그레이드" >/dev/null
kubectl -n "$NS" rollout status deployment/orders --timeout=180s >/dev/null
kubectl -n "$NS" set image deployment/orders nginx=nginx:1.72-alpine >/dev/null
kubectl -n "$NS" annotate deployment orders --overwrite kubernetes.io/change-cause="nginx 최신 버전 업그레이드" >/dev/null

echo "[4/4] 클라이언트 Pod 대기"
kubectl -n "$NS" wait --for=condition=Ready pod/api pod/intruder --timeout=120s >/dev/null

cat <<EOF

준비 완료.
  네임스페이스 : $NS
  답안 디렉터리: $DIR
  문제지       : labs/exam/README.md
  채점         : ./labs/exam/grade.sh   (몇 번이든 실행할 수 있습니다)
EOF
