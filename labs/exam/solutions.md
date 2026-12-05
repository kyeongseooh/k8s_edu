# 종합 실습 풀이

[문제지](README.md)를 먼저 풀고 나서 보세요. 여기 적힌 것은 **한 가지 풀이**입니다. 채점기는 결과만 보므로 `kubectl edit`으로 고치든 YAML을 새로 쓰든 상관없습니다.

- 네임스페이스는 `exam-lab`, 답안 디렉터리는 `~/exam-answers`를 기준으로 적었습니다. 다르게 정했다면 바꿔서 실행하세요.
- 회색 상자(`bash`)의 명령은 위에서부터 순서대로 실행하면 그대로 100점이 나옵니다.

---

## 1. 작업 환경

```bash
kubectl config set-context --current --namespace=exam-lab
kubectl config view --minify -o jsonpath='{..namespace}{"\n"}'

kubectl get nodes
kubectl get nodes -l node-role.kubernetes.io/control-plane -o jsonpath='{.items[*].metadata.name}{"\n"}' > ~/exam-answers/01-control-plane.txt
cat ~/exam-answers/01-control-plane.txt
```

`kubectl get nodes`의 `ROLES`가 `control-plane`인 노드입니다. 눈으로 보고 이름을 직접 적어도 됩니다.

## 2. 컨테이너 2개짜리 Pod

같은 Pod의 컨테이너는 네트워크를 공유하므로 `checker`는 `localhost`로 `web`에 접속합니다.

```bash
cat <<'EOF' | kubectl apply -f -
apiVersion: v1
kind: Pod
metadata:
  name: healthcheck
  labels:
    app: healthcheck
    tier: frontend
spec:
  containers:
  - name: web
    image: nginx:1.27-alpine
    ports:
    - containerPort: 80
  - name: checker
    image: busybox:1.36
    command: ["sh", "-c"]
    args:
    - |
      while true; do
        wget -q -O /dev/null http://127.0.0.1:80/ && echo "$(date +%T) web OK" || echo "$(date +%T) web FAIL"
        sleep 5
      done
EOF

kubectl wait --for=condition=Ready pod/healthcheck --timeout=90s
kubectl logs healthcheck -c checker --tail=3
```

컨테이너가 2개이므로 `logs`와 `exec`에는 `-c 컨테이너이름`이 필요합니다.

## 3. 뜨지 않는 Pod 고치기

```bash
kubectl get pod cache
kubectl describe pod cache | grep -A6 '^Events'
```

```
Warning  FailedScheduling  ...  0/5 nodes are available: ... didn't match Pod's node affinity/selector ...
```

**원인 ①**: `nodeSelector: disktype=ssd`인데 그런 레이블을 가진 노드가 없어서 `Pending`입니다. 노드를 건드릴 수 없으니 `nodeSelector`를 빼야 합니다.
**원인 ②**: `nodeSelector`만 빼고 다시 만들면 이번에는 `ImagePullBackOff`가 됩니다. 이미지 이름이 `nginx:1.27-alpime`(오타)입니다. 스케줄링이 먼저 실패해서 이미지 문제는 가려져 있었습니다.

Pod의 `nodeSelector`는 실행 중에 고칠 수 없으므로 지우고 다시 만듭니다.

```bash
kubectl delete pod cache
cat <<'EOF' | kubectl apply -f -
apiVersion: v1
kind: Pod
metadata:
  name: cache
  labels:
    app: cache
spec:
  containers:
  - name: nginx
    image: nginx:1.27-alpine
    ports:
    - containerPort: 80
EOF

kubectl wait --for=condition=Ready pod/cache --timeout=90s
kubectl get pod cache -o wide
```

> `kubectl get pod cache -o yaml > cache.yaml`로 꺼내서 두 줄을 고친 뒤 `kubectl replace --force -f cache.yaml`을 해도 됩니다.

## 4. Deployment 배포, 업데이트, 스케일

```bash
kubectl create deployment catalog --image=nginx:1.26-alpine --replicas=3
kubectl rollout status deployment/catalog
kubectl annotate deployment catalog kubernetes.io/change-cause="nginx 1.26 최초 배포"

kubectl set image deployment/catalog nginx=nginx:1.27-alpine
kubectl annotate deployment catalog --overwrite kubernetes.io/change-cause="nginx 1.27 업그레이드"
kubectl rollout status deployment/catalog

kubectl scale deployment catalog --replicas=5
kubectl rollout status deployment/catalog
kubectl rollout history deployment/catalog
kubectl get rs -l app=catalog
```

`kubectl create deployment`는 Pod 레이블을 `app=<이름>`으로, 컨테이너 이름을 이미지 이름(`nginx`)으로 만들어 줍니다.
스케일은 Pod 템플릿을 바꾸지 않으므로 이력(revision)이 늘지 않습니다.

## 5. 잘못된 배포 되돌리기

```bash
kubectl get pod -l app=orders
kubectl rollout history deployment/orders
kubectl describe pod -l app=orders | grep -E 'Image:|Failed' | sort | uniq -c
```

새 Pod 하나가 `ImagePullBackOff`입니다. 이미지가 `nginx:1.72-alpine`(없는 태그)입니다. 옛 Pod 3개가 그대로 서비스하고 있어서 장애는 아니지만 배포는 영원히 끝나지 않습니다.

```bash
kubectl get deployment orders -o jsonpath='{.spec.template.spec.containers[0].image}{"\n"}' > ~/exam-answers/05-bad-image.txt

kubectl rollout undo deployment/orders
kubectl rollout status deployment/orders
kubectl get deployment orders -o wide
```

`rollout undo`는 바로 직전 버전으로 되돌립니다. 특정 버전으로 가려면 `--to-revision=번호`를 씁니다.

## 6. Service 만들기

```bash
kubectl expose deployment catalog --name=catalog --port=80 --target-port=80
kubectl expose deployment catalog --name=catalog-np --type=NodePort --port=80 --target-port=80

kubectl get service catalog catalog-np
kubectl get endpoints catalog

kubectl get service catalog-np -o jsonpath='{.spec.ports[0].nodePort}{"\n"}' > ~/exam-answers/06-nodeport.txt

kubectl exec api -- wget -qO- -T 3 http://catalog | head -4
NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')
curl -s -o /dev/null -w '%{http_code}\n' http://$NODE_IP:$(cat ~/exam-answers/06-nodeport.txt)/
```

`kubectl expose`는 Deployment의 selector를 그대로 가져와 Service를 만듭니다. YAML로 써도 됩니다.

## 7. 접속되지 않는 Service 고치기

[치트시트](../../docs/cheatsheet.md)의 Service 점검 순서대로 봅니다.

```bash
kubectl get endpoints payment
kubectl get service payment -o wide
kubectl get pod -l app=payment --show-labels
```

**원인 ①**: 엔드포인트가 비어 있습니다(`<none>`). Service의 selector는 `app=payments`인데 Pod 레이블은 `app=payment`입니다.
**원인 ②**: selector만 고치면 엔드포인트는 생기지만 `Connection refused`가 납니다. `targetPort`가 8080인데 nginx는 80에서 듣고 있습니다.

```bash
cat <<'EOF' | kubectl apply -f -
apiVersion: v1
kind: Service
metadata:
  name: payment
spec:
  selector:
    app: payment
  ports:
  - port: 80
    targetPort: 80
EOF

kubectl get endpoints payment
kubectl exec api -- wget -qO- -T 3 http://payment
```

## 8. ConfigMap

```bash
kubectl create configmap catalog-config \
  --from-literal=APP_MODE=production \
  --from-literal=index.html='bookstore catalog v1'
kubectl describe configmap catalog-config
```

Deployment에는 환경변수(`configMapKeyRef`)와 볼륨(`configMap`) 두 가지를 추가합니다. `kubectl edit deployment catalog`로 아래 부분을 넣어도 되고, 전체 YAML을 써서 `apply`해도 됩니다.

```bash
cat <<'EOF' | kubectl apply -f -
apiVersion: apps/v1
kind: Deployment
metadata:
  name: catalog
spec:
  replicas: 5
  selector:
    matchLabels:
      app: catalog
  template:
    metadata:
      labels:
        app: catalog
    spec:
      containers:
      - name: nginx
        image: nginx:1.27-alpine
        env:
        - name: APP_MODE
          valueFrom:
            configMapKeyRef:
              name: catalog-config
              key: APP_MODE
        volumeMounts:
        - name: html
          mountPath: /usr/share/nginx/html
      volumes:
      - name: html
        configMap:
          name: catalog-config
          items:
          - key: index.html
            path: index.html
EOF

kubectl rollout status deployment/catalog
kubectl exec deploy/catalog -- printenv APP_MODE
kubectl exec api -- wget -qO- -T 3 http://catalog
```

`items`로 `index.html`만 골랐습니다. 생략하면 `APP_MODE`라는 파일도 함께 생깁니다(문제 조건에는 어긋나지 않습니다).

## 9. Secret

```bash
kubectl create secret generic db-cred \
  --from-literal=username=bookstore \
  --from-literal=password=S3cret-2026

cat <<'EOF' | kubectl apply -f -
apiVersion: v1
kind: Pod
metadata:
  name: db-client
spec:
  terminationGracePeriodSeconds: 1
  containers:
  - name: app
    image: busybox:1.36
    command: ["sleep", "infinity"]
    env:
    - name: DB_USER
      valueFrom:
        secretKeyRef:
          name: db-cred
          key: username
    - name: DB_PASSWORD
      valueFrom:
        secretKeyRef:
          name: db-cred
          key: password
    volumeMounts:
    - name: cred
      mountPath: /etc/db-cred
      readOnly: true
  volumes:
  - name: cred
    secret:
      secretName: db-cred
EOF

kubectl wait --for=condition=Ready pod/db-client --timeout=90s
kubectl exec db-client -- sh -c 'echo $DB_USER; ls /etc/db-cred; cat /etc/db-cred/password; echo'

kubectl get secret legacy-token -o jsonpath='{.data.token}' | base64 -d > ~/exam-answers/09-token.txt
cat ~/exam-answers/09-token.txt; echo
```

`kubectl get secret -o yaml`에 보이는 값은 base64로 **인코딩**된 것이지 암호화된 것이 아닙니다. `base64 -d`로 원래 값이 나옵니다.

## 10. PVC와 회수 정책

```bash
cat <<'EOF' | kubectl apply -f -
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: report-data
spec:
  accessModes:
  - ReadWriteOnce
  resources:
    requests:
      storage: 1Gi
---
apiVersion: v1
kind: Pod
metadata:
  name: report-writer
spec:
  terminationGracePeriodSeconds: 1
  containers:
  - name: app
    image: busybox:1.36
    command: ["sleep", "infinity"]
    volumeMounts:
    - name: data
      mountPath: /data
  volumes:
  - name: data
    persistentVolumeClaim:
      claimName: report-data
EOF

kubectl wait --for=condition=Ready pod/report-writer --timeout=120s
kubectl exec report-writer -- sh -c 'echo "2026-Q4 sales report" > /data/report.txt'

PV=$(kubectl get pvc report-data -o jsonpath='{.spec.volumeName}')
kubectl patch pv $PV -p '{"spec":{"persistentVolumeReclaimPolicy":"Retain"}}'
kubectl get pv $PV
```

`storageClassName`을 적지 않으면 기본 StorageClass가 쓰입니다. 회수 정책은 PVC가 아니라 **PV의 필드**입니다.

## 11. 지워진 PVC의 데이터 되살리기

```bash
PV=$(kubectl get pvc report-data -o jsonpath='{.spec.volumeName}')
kubectl delete pod report-writer
kubectl delete pvc report-data
kubectl get pv $PV
```

PV가 `Released`로 남았습니다. 예전 PVC의 것이라는 기록(`claimRef`)을 지워야 다른 PVC가 가져갈 수 있습니다.

```bash
kubectl patch pv $PV --type json -p '[{"op":"remove","path":"/spec/claimRef"}]'

cat <<EOF | kubectl apply -f -
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: report-restore
spec:
  accessModes:
  - ReadWriteOnce
  volumeName: $PV
  resources:
    requests:
      storage: 1Gi
---
apiVersion: v1
kind: Pod
metadata:
  name: report-reader
spec:
  terminationGracePeriodSeconds: 1
  containers:
  - name: app
    image: busybox:1.36
    command: ["sleep", "infinity"]
    volumeMounts:
    - name: data
      mountPath: /data
  volumes:
  - name: data
    persistentVolumeClaim:
      claimName: report-restore
EOF

kubectl wait --for=jsonpath='{.status.phase}'=Bound pvc/report-restore --timeout=60s
kubectl wait --for=condition=Ready pod/report-reader --timeout=120s
kubectl exec report-reader -- cat /data/report.txt
```

`volumeName`을 적지 않으면 StorageClass가 **빈 PV를 새로 만들어** 연결합니다. 그러면 `report.txt`가 없습니다.
PVC를 지우기 전에 PV 이름을 변수에 담아 두지 않았다면 `kubectl get pv | grep report-data`로 찾습니다.

## 12. StatefulSet과 Headless Service

```bash
cat <<'EOF' | kubectl apply -f -
apiVersion: v1
kind: Service
metadata:
  name: db
spec:
  clusterIP: None
  selector:
    app: db
  ports:
  - port: 80
---
apiVersion: apps/v1
kind: StatefulSet
metadata:
  name: db
spec:
  serviceName: db
  replicas: 3
  selector:
    matchLabels:
      app: db
  template:
    metadata:
      labels:
        app: db
    spec:
      terminationGracePeriodSeconds: 5
      containers:
      - name: nginx
        image: nginx:1.27-alpine
        command: ["sh", "-c"]
        args:
        - echo "$(hostname)" > /usr/share/nginx/html/index.html && exec nginx -g 'daemon off;'
        ports:
        - containerPort: 80
        volumeMounts:
        - name: data
          mountPath: /usr/share/nginx/html
  volumeClaimTemplates:
  - metadata:
      name: data
    spec:
      accessModes:
      - ReadWriteOnce
      resources:
        requests:
          storage: 1Gi
EOF

kubectl rollout status statefulset/db --timeout=180s
kubectl get pod -l app=db
kubectl get pvc -l app=db

for i in 0 1 2; do kubectl exec api -- wget -qO- -T 3 http://db-$i.db; done

echo db-2.db.exam-lab.svc.cluster.local > ~/exam-answers/12-dns.txt
kubectl exec api -- nslookup db-2.db.exam-lab.svc.cluster.local | tail -3
```

- PVC 이름은 `<volumeClaimTemplates 이름>-<Pod 이름>`이므로 템플릿 이름이 `data`여야 `data-db-0`이 됩니다.
- `serviceName`이 Headless Service 이름과 같아야 `db-0.db` 같은 Pod별 이름이 만들어집니다.
- Pod별 DNS 이름: `<Pod 이름>.<Service 이름>.<네임스페이스>.svc.cluster.local`
- 자기 이름을 응답하게 하는 방법은 여러 가지입니다. 기본 nginx로 띄운 뒤 `kubectl exec db-0 -- sh -c 'hostname > /usr/share/nginx/html/index.html'`을 Pod마다 실행해도 됩니다. 볼륨에 쓰는 것이므로 Pod가 다시 만들어져도 남습니다.

## 13. DaemonSet

```bash
cat <<'EOF' | kubectl apply -f -
apiVersion: apps/v1
kind: DaemonSet
metadata:
  name: log-agent
spec:
  selector:
    matchLabels:
      app: log-agent
  template:
    metadata:
      labels:
        app: log-agent
    spec:
      terminationGracePeriodSeconds: 5
      tolerations:
      - key: node-role.kubernetes.io/control-plane
        operator: Exists
        effect: NoSchedule
      containers:
      - name: agent
        image: busybox:1.36
        env:
        - name: NODE_NAME
          valueFrom:
            fieldRef:
              fieldPath: spec.nodeName
        command: ["sh", "-c"]
        args:
        - while true; do echo "$(date +%T) log-agent running on $NODE_NAME"; sleep 10; done
EOF

kubectl rollout status daemonset/log-agent --timeout=120s
kubectl get daemonset log-agent
kubectl get pod -l app=log-agent -o wide
```

`tolerations`가 없으면 컨트롤 플레인 노드의 taint(`node-role.kubernetes.io/control-plane:NoSchedule`) 때문에 `DESIRED`가 워커 노드 수만큼만 나옵니다.

## 14. Ingress

입구 주소를 먼저 구합니다. `EXTERNAL-IP`가 없는 환경이면 `노드IP:NodePort`를 씁니다.

```bash
INGRESS_IP=$(kubectl -n ingress-nginx get service ingress-nginx-controller -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
if [ -z "$INGRESS_IP" ]; then
  INGRESS_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}'):$(kubectl -n ingress-nginx get service ingress-nginx-controller -o jsonpath='{.spec.ports[?(@.port==80)].nodePort}')
fi
echo $INGRESS_IP
```

```bash
cat <<'EOF' | kubectl apply -f -
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: bookstore
  annotations:
    nginx.ingress.kubernetes.io/rewrite-target: /
spec:
  ingressClassName: nginx
  rules:
  - host: bookstore.exam-lab.example.com
    http:
      paths:
      - path: /catalog
        pathType: Prefix
        backend:
          service:
            name: catalog
            port:
              number: 80
      - path: /payment
        pathType: Prefix
        backend:
          service:
            name: payment
            port:
              number: 80
EOF
```

"뒤쪽 앱이 받는 경로가 `/`"라는 조건이 `rewrite-target: /` 애너테이션입니다. 없으면 nginx가 `/catalog`라는 파일을 찾다가 404를 냅니다.

이제 `orders`입니다. 503은 "규칙은 있는데 보낼 곳이 없다"는 뜻이므로 backend를 봅니다.

```bash
kubectl describe ingress orders | grep -A6 '^Rules'
kubectl get service orders
```

Ingress는 `orders` Service의 **8080** 포트로 보내라고 되어 있는데, Service에는 80 포트만 있습니다.

```bash
kubectl patch ingress orders --type json \
  -p '[{"op":"replace","path":"/spec/rules/0/http/paths/0/backend/service/port/number","value":80}]'

sleep 5
curl -s -H "Host: bookstore.exam-lab.example.com" http://$INGRESS_IP/catalog
curl -s -H "Host: bookstore.exam-lab.example.com" http://$INGRESS_IP/payment
curl -s -H "Host: orders.exam-lab.example.com" http://$INGRESS_IP/
```

`kubectl edit ingress orders`로 `number: 8080`을 `80`으로 고치는 편이 더 쉽습니다.

## 15. RBAC

```bash
cat <<'EOF' | kubectl apply -f -
apiVersion: v1
kind: ServiceAccount
metadata:
  name: deployer
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: deploy-manager
rules:
- apiGroups: ["apps"]
  resources: ["deployments"]
  verbs: ["get", "list", "watch", "create", "update", "patch"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: deployer-binding
subjects:
- kind: ServiceAccount
  name: deployer
  namespace: exam-lab
roleRef:
  kind: Role
  name: deploy-manager
  apiGroup: rbac.authorization.k8s.io
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: jane-view
subjects:
- kind: User
  name: jane
  apiGroup: rbac.authorization.k8s.io
roleRef:
  kind: ClusterRole
  name: view
  apiGroup: rbac.authorization.k8s.io
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: dev-team-edit
subjects:
- kind: Group
  name: dev-team
  apiGroup: rbac.authorization.k8s.io
roleRef:
  kind: ClusterRole
  name: edit
  apiGroup: rbac.authorization.k8s.io
EOF
```

- Deployment는 `apps` 그룹입니다(`kubectl api-resources | grep deployments`).
- ClusterRole(`view`, `edit`)을 **RoleBinding**으로 연결하면 그 네임스페이스 안에서만 적용됩니다. ClusterRoleBinding으로 연결하면 모든 네임스페이스에 적용되어 오답입니다.

`monitor`는 `Forbidden` 메시지를 읽으면 원인이 나옵니다.

```bash
kubectl get pods --as=system:serviceaccount:exam-lab:monitor
kubectl describe rolebinding monitor-binding
kubectl describe role pod-monitor
```

**원인 ①**: RoleBinding의 subjects가 `default` 네임스페이스의 `monitor`를 가리킵니다. 실제 ServiceAccount는 `exam-lab`에 있습니다.
**원인 ②**: Role의 `apiGroups`가 `apps`입니다. Pod는 core 그룹(`""`)입니다.

```bash
cat <<'EOF' | kubectl apply -f -
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: pod-monitor
rules:
- apiGroups: [""]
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
  namespace: exam-lab
roleRef:
  kind: Role
  name: pod-monitor
  apiGroup: rbac.authorization.k8s.io
EOF

kubectl auth can-i create deployments --as=system:serviceaccount:exam-lab:deployer
kubectl auth can-i delete deployments --as=system:serviceaccount:exam-lab:deployer
kubectl auth can-i list services --as=jane
kubectl auth can-i list services --as=jane -n default
kubectl auth can-i create deployments --as=bob --as-group=dev-team
kubectl auth can-i list pods --as=system:serviceaccount:exam-lab:monitor
kubectl auth can-i get pods --subresource=log --as=system:serviceaccount:exam-lab:monitor
```

위에서부터 `yes no yes no yes yes yes`가 나오면 됩니다. RoleBinding의 `roleRef`는 수정할 수 없지만 `subjects`는 수정할 수 있어서 `apply`로 고쳐집니다.

## 16. NetworkPolicy

```bash
cat <<'EOF' | kubectl apply -f -
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: db-allow-api
spec:
  podSelector:
    matchLabels:
      app: db
  policyTypes:
  - Ingress
  ingress:
  - from:
    - podSelector:
        matchLabels:
          role: api
    ports:
    - protocol: TCP
      port: 80
EOF

sleep 3
kubectl exec api -- wget -qO- -T 3 http://db-0.db
kubectl exec intruder -- wget -qO- -T 3 http://db-0.db
```

두 번째 명령은 3초 뒤 `download timed out`으로 실패해야 정상입니다. 정책이 하나라도 적용된 Pod는 허용된 것 외의 접속이 모두 막히므로 "나머지는 차단"을 따로 적을 필요가 없습니다.

## 17. 노드 점검과 PodDisruptionBudget

```bash
kubectl create poddisruptionbudget catalog-pdb --selector=app=catalog --min-available=4
kubectl get pdb

kubectl get pod -l app=orders -o wide
NODE=$(kubectl get pod -l app=orders -o jsonpath='{.items[0].spec.nodeName}')
echo $NODE > ~/exam-answers/17-node.txt

kubectl drain $NODE --ignore-daemonsets --pod-selector=app=orders --timeout=20s
```

```
error when evicting pods/"orders-..." -n "exam-lab" (will retry after 5s): Cannot evict pod as it would violate the pod's disruption budget.
```

`kubectl get pdb`를 보면 `orders-pdb`의 `ALLOWED DISRUPTIONS`가 0입니다. Pod가 3개인데 `minAvailable`도 3이라 하나도 내보낼 수 없습니다. 조건(2개 이상 유지)에 맞게 2로 낮춥니다.

```bash
kubectl patch pdb orders-pdb --type merge -p '{"spec":{"minAvailable":2}}'
sleep 3
kubectl get pdb orders-pdb

kubectl drain $NODE --ignore-daemonsets --pod-selector=app=orders --timeout=120s
kubectl get pod -l app=orders -o wide

kubectl uncordon $NODE
kubectl rollout status deployment/orders
kubectl get nodes
```

- drain이 실패해도 노드는 cordon된 채로 남습니다. 마지막의 `uncordon`을 잊으면 감점입니다.
- `catalog-pdb`는 `--max-unavailable=1`로 만들어도 같은 뜻입니다.
- 실제 점검에서는 `--pod-selector` 없이 노드의 모든 Pod를 내보냅니다. 이 실습에서만 범위를 제한한 것입니다.

## 18. 이미지 빌드

```bash
cd labs/exam/app

cat > Dockerfile <<'EOF'
FROM python:3.12-alpine
WORKDIR /app
COPY app.py .
ARG APP_VERSION=v1
ENV APP_VERSION=${APP_VERSION}
USER 65534
EXPOSE 8080
CMD ["python", "app.py"]
EOF

docker build -t bookstore-api:v1 .
docker build --build-arg APP_VERSION=v2 -t bookstore-api:v2 .
docker images bookstore-api

docker run -d --name bookstore-api -p 18080:8080 bookstore-api:v2
sleep 2
curl http://localhost:18080/
docker logs bookstore-api

cd ../../..
```

- `ARG`는 빌드할 때만 존재하는 값이라, 실행 중인 컨테이너에 전달하려면 `ENV`로 옮겨 적어야 합니다.
- `-p 18080:8080`은 `작업서버포트:컨테이너포트` 순서입니다. `EXPOSE`는 설명일 뿐이고 실제로 포트를 여는 것은 `-p`입니다.
- `docker build` 마지막의 `.`을 빠뜨리지 마세요.

## 채점과 정리

```bash
./labs/exam/grade.sh
```

```text
./labs/exam/cleanup.sh
```

## 보너스 풀이 요약

Harbor 주소와 프로젝트 이름은 환경에 맞게 바꿉니다. 자세한 설명은 [플랫폼 01장](../../platform/docs/01-harbor.md)에 있습니다.

```text
docker tag bookstore-api:v2 harbor.10.0.1.230.nip.io/edu/bookstore-api:v2
docker push harbor.10.0.1.230.nip.io/edu/bookstore-api:v2

kubectl create secret docker-registry harbor-pull \
  --docker-server=harbor.10.0.1.230.nip.io \
  --docker-username='robot$edu+puller' \
  --docker-password='<로봇 계정 secret>'
```

Deployment의 Pod 템플릿에 `imagePullSecrets: [{name: harbor-pull}]`을 넣고 이미지를 `harbor.10.0.1.230.nip.io/edu/bookstore-api:v2`로 지정합니다. Service는 `port: 80`, `targetPort: 8080`으로 만들고, Ingress `bookstore`의 `paths`에 `/api` → `bookstore-api:80`을 추가합니다.
