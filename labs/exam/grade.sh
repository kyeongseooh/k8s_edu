#!/usr/bin/env bash
# 종합 실습 채점: 클러스터의 현재 상태와 답안 파일을 읽기만 한다. 몇 번이든 실행할 수 있다.
#   사용법: ./labs/exam/grade.sh            (setup.sh 에 EXAM_NS 를 줬다면 같은 값을 준다)
#           ./labs/exam/grade.sh 7 14       (7번과 14번만 채점)
set -uo pipefail

NS=${EXAM_NS:-exam-lab}
DIR=${EXAM_DIR:-$HOME/exam-answers}
PASS=66
ONLY=" $* "

k()    { kubectl -n "$NS" "$@"; }
jp()   { k get "$1" -o jsonpath="$2"; }                       # jp <리소스> <jsonpath>
web()  { k exec "$1" -- wget -qO- -T 3 "$2"; }                # web <Pod> <URL>: Pod 안에서 접속
ans()  { tr -d '[:space:]' < "$DIR/$1"; }                     # 답안 파일 (공백/줄바꿈 무시)
cache_ok() { [ "$(jp pod/cache "{.status.phase}/{.status.containerStatuses[0].ready}")" = Running/true ]; }
allow() { [ "$(kubectl auth can-i "$@" 2>/dev/null)" = yes ]; }
deny()  { [ "$(kubectl auth can-i "$@" 2>/dev/null)" = no ]; }

total=0; score=0; qno=0; qmax=0; qgot=0; summary=""; skip=0

endq() {
  [ "$qno" != 0 ] && [ "$skip" = 0 ] && summary+=$(printf '%3s번  %2d / %2d' "$qno" "$qgot" "$qmax")$'\n'
}
q() {                                                         # q <번호> <제목>
  endq
  qno=$1; qmax=0; qgot=0; skip=0
  if [ "$ONLY" != "  " ] && [[ "$ONLY" != *" $1 "* ]]; then skip=1; return; fi
  printf '\n%s번. %s\n' "$1" "$2"
}
check() {                                                     # check <배점> <설명> <조건식>
  [ "$skip" = 1 ] && return
  total=$((total + $1)); qmax=$((qmax + $1))
  if ( eval "$3" ) >/dev/null 2>&1; then
    score=$((score + $1)); qgot=$((qgot + $1)); printf '  [O] %-2s %s\n' "$1" "$2"
  else
    printf '  [X] %-2s %s\n' "$1" "$2"
  fi
}

kubectl get namespace "$NS" >/dev/null 2>&1 || { echo "네임스페이스 $NS 가 없습니다. ./labs/exam/setup.sh 를 먼저 실행하세요." >&2; exit 1; }

SA_NS="system:serviceaccount:$NS"
NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')
ING=$(kubectl -n ingress-nginx get service ingress-nginx-controller -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null)
[ -z "$ING" ] && ING=$NODE_IP:$(kubectl -n ingress-nginx get service ingress-nginx-controller -o jsonpath='{.spec.ports[?(@.port==80)].nodePort}' 2>/dev/null)

q 1 "작업 환경"
check 1 "기본 네임스페이스가 $NS" \
  '[ "$(kubectl config view --minify -o jsonpath="{..namespace}")" = "$NS" ]'
check 2 "01-control-plane.txt 에 컨트롤 플레인 노드 이름" \
  '[ "$(ans 01-control-plane.txt)" = "$(kubectl get nodes -l node-role.kubernetes.io/control-plane -o jsonpath="{.items[*].metadata.name}" | tr -d "[:space:]")" ]'

q 2 "컨테이너 2개짜리 Pod"
check 1 "healthcheck 의 컨테이너 2개가 모두 준비됨" \
  '[ "$(jp pod/healthcheck "{.status.containerStatuses[*].ready}")" = "true true" ]'
check 1 "컨테이너 이름과 이미지 (web=nginx:1.27-alpine, checker=busybox:1.36)" \
  '[ "$(jp pod/healthcheck "{range .spec.containers[*]}{.name}={.image}{\"\\n\"}{end}" | sort | xargs)" = "checker=busybox:1.36 web=nginx:1.27-alpine" ]'
check 1 "레이블 app=healthcheck, tier=frontend" \
  '[ "$(jp pod/healthcheck "{.metadata.labels.app}/{.metadata.labels.tier}")" = healthcheck/frontend ]'
check 1 "checker 로그에 OK 가 찍힘" \
  'k logs healthcheck -c checker --tail=20 | grep -q OK'

q 3 "뜨지 않는 Pod 고치기"
check 3 "cache 가 Running 이고 준비됨" \
  'cache_ok'
check 1 "이미지가 nginx:1.27-alpine" \
  '[ "$(jp pod/cache "{.spec.containers[0].image}")" = nginx:1.27-alpine ]'
check 1 "레이블 app=cache 유지" \
  'cache_ok && [ "$(jp pod/cache "{.metadata.labels.app}")" = cache ]'
check 1 "노드에 레이블을 붙이지 않음" \
  'cache_ok && [ -z "$(kubectl get nodes -l disktype=ssd -o name)" ]'

q 4 "Deployment 배포, 업데이트, 스케일"
check 1 "catalog 이미지가 nginx:1.27-alpine" \
  '[ "$(jp deploy/catalog "{.spec.template.spec.containers[0].image}")" = nginx:1.27-alpine ]'
check 1 "replicas 5, 모두 준비됨" \
  '[ "$(jp deploy/catalog "{.spec.replicas}/{.status.readyReplicas}")" = 5/5 ]'
check 2 "nginx:1.26-alpine 으로 배포했던 이력(ReplicaSet)이 남아 있음" \
  'k get rs -l app=catalog -o jsonpath="{.items[*].spec.template.spec.containers[0].image}" | grep -q "nginx:1.26-alpine"'
check 1 "change-cause 메모가 있음" \
  '[ -n "$(jp deploy/catalog "{.metadata.annotations.kubernetes\.io/change-cause}")" ]'

q 5 "잘못된 배포 되돌리기"
check 2 "orders 이미지가 nginx:1.27-alpine" \
  '[ "$(jp deploy/orders "{.spec.template.spec.containers[0].image}")" = nginx:1.27-alpine ]'
check 2 "orders Pod 3개가 모두 새 설정으로 준비됨" \
  '[ "$(jp deploy/orders "{.status.updatedReplicas}/{.status.readyReplicas}/{.status.replicas}")" = 3/3/3 ]'
check 1 "05-bad-image.txt 에 문제의 이미지 이름" \
  '[ "$(ans 05-bad-image.txt)" = nginx:1.72-alpine ]'

q 6 "Service 만들기"
check 1 "catalog 는 ClusterIP, 포트 80" \
  '[ "$(jp svc/catalog "{.spec.type}/{.spec.ports[0].port}")" = ClusterIP/80 ]'
check 1 "클러스터 안에서 http://catalog 접속" \
  'web api http://catalog'
check 1 "catalog-np 는 NodePort" \
  '[ "$(jp svc/catalog-np "{.spec.type}")" = NodePort ]'
check 1 "노드 IP와 NodePort 로 접속" \
  '[ "$(curl -s -m 5 -o /dev/null -w "%{http_code}" http://$NODE_IP:$(jp svc/catalog-np "{.spec.ports[0].nodePort}")/)" = 200 ]'
check 1 "06-nodeport.txt 에 NodePort 번호" \
  'np=$(jp svc/catalog-np "{.spec.ports[0].nodePort}"); [ -n "$np" ] && [ "$(ans 06-nodeport.txt)" = "$np" ]'

q 7 "접속되지 않는 Service 고치기"
check 2 "payment Service 의 엔드포인트가 2개" \
  '[ "$(jp endpoints/payment "{.subsets[*].addresses[*].ip}" | wc -w)" = 2 ]'
check 3 "http://payment 가 payment page 를 응답" \
  'web api http://payment | grep -q "payment page"'
check 1 "payment Deployment 는 수정하지 않음" \
  'web api http://payment && [ "$(jp deploy/payment "{.metadata.generation}/{.spec.template.metadata.labels.app}")" = 1/payment ]'

q 8 "ConfigMap"
check 1 "catalog-config 의 APP_MODE=production" \
  '[ "$(jp cm/catalog-config "{.data.APP_MODE}")" = production ]'
check 1 "catalog-config 의 index.html" \
  'jp cm/catalog-config "{.data.index\.html}" | grep -q "bookstore catalog"'
check 1 "catalog 컨테이너의 환경변수 APP_MODE=production (ConfigMap 참조)" \
  '[ "$(k exec deploy/catalog -- printenv APP_MODE)" = production ] && k get deploy catalog -o json | grep -Eq "configMapKeyRef|configMapRef"'
check 1 "catalog-config 를 볼륨으로 마운트" \
  'jp deploy/catalog "{.spec.template.spec.volumes[*].configMap.name}" | grep -qw catalog-config'
check 2 "http://catalog 가 ConfigMap 의 index.html 을 응답" \
  'web api http://catalog | grep -q "bookstore catalog"'

q 9 "Secret"
check 1 "db-cred 의 username, password 값" \
  '[ "$(jp secret/db-cred "{.data.username}" | base64 -d)/$(jp secret/db-cred "{.data.password}" | base64 -d)" = bookstore/S3cret-2026 ]'
check 1 "db-client 의 환경변수 DB_USER, DB_PASSWORD" \
  '[ "$(k exec db-client -- sh -c "echo \$DB_USER/\$DB_PASSWORD")" = bookstore/S3cret-2026 ]'
check 1 "환경변수가 Secret 을 참조 (값을 직접 적지 않음)" \
  'k get pod db-client -o json | grep -q secretKeyRef'
check 1 "/etc/db-cred/password 파일" \
  '[ "$(k exec db-client -- cat /etc/db-cred/password)" = S3cret-2026 ]'
check 1 "09-token.txt 에 legacy-token 의 원래 값" \
  '[ "$(ans 09-token.txt)" = bk-7f3a91c2e5d8 ]'

# 10번의 PVC(report-data)는 11번에서 지운다. 11번까지 했다면 복구된 쪽(report-restore)으로 10번을 채점한다.
if k get pvc report-restore >/dev/null 2>&1; then RPVC=report-restore; RPOD=report-reader; else RPVC=report-data; RPOD=report-writer; fi

q 10 "PVC와 회수 정책"
check 1 "PVC 가 Bound (1Gi)" \
  '[ "$(jp pvc/$RPVC "{.status.phase}/{.status.capacity.storage}")" = Bound/1Gi ]'
check 2 "PV 의 회수 정책이 Retain" \
  '[ "$(kubectl get pv "$(jp pvc/$RPVC "{.spec.volumeName}")" -o jsonpath="{.spec.persistentVolumeReclaimPolicy}")" = Retain ]'
check 2 "/data/report.txt 내용" \
  '[ "$(k exec $RPOD -- cat /data/report.txt)" = "2026-Q4 sales report" ]'

q 11 "지워진 PVC의 데이터 되살리기"
check 1 "report-restore 가 Bound" \
  '[ "$(jp pvc/report-restore "{.status.phase}")" = Bound ]'
check 2 "새 PV 를 만들지 않고 남아 있던 PV 에 연결" \
  'v=$(jp pvc/report-restore "{.spec.volumeName}"); [ -n "$v" ] && [ "$v" != "pvc-$(jp pvc/report-restore "{.metadata.uid}")" ]'
check 2 "report-reader 가 report-restore 로 예전 데이터를 읽음" \
  '[ "$(jp pod/report-reader "{.spec.volumes[*].persistentVolumeClaim.claimName}")" = report-restore ] && [ "$(k exec report-reader -- cat /data/report.txt)" = "2026-Q4 sales report" ]'

q 12 "StatefulSet과 Headless Service"
check 1 "db Service 가 Headless" \
  '[ "$(jp svc/db "{.spec.clusterIP}")" = None ]'
check 2 "db StatefulSet: serviceName=db, Pod 3개 준비됨" \
  '[ "$(jp sts/db "{.spec.serviceName}/{.status.readyReplicas}")" = db/3 ]'
check 1 "Pod 마다 PVC (data-db-0, 1, 2) 가 Bound" \
  '[ "$(k get pvc data-db-0 data-db-1 data-db-2 -o jsonpath="{.items[*].status.phase}")" = "Bound Bound Bound" ]'
check 2 "Pod 별 이름으로 접속하면 자기 이름을 응답" \
  'for i in 0 1 2; do [ "$(web api http://db-$i.db | tr -d "[:space:]")" = db-$i ] || exit 1; done'
check 1 "12-dns.txt 에 db-2 의 전체 DNS 이름" \
  '[ "$(ans 12-dns.txt)" = "db-2.db.$NS.svc.cluster.local" ]'

q 13 "DaemonSet"
check 2 "log-agent 가 컨트롤 플레인을 포함한 모든 노드에 배치됨" \
  '[ "$(jp ds/log-agent "{.status.desiredNumberScheduled}")" = "$(kubectl get nodes --no-headers | wc -l)" ]'
check 1 "배치된 Pod 가 모두 준비됨" \
  'd=$(jp ds/log-agent "{.status.desiredNumberScheduled}"); [ -n "$d" ] && [ "$(jp ds/log-agent "{.status.numberReady}")" = "$d" ]'
check 1 "NODE_NAME 환경변수가 노드 이름을 받아 옴" \
  '[ "$(jp ds/log-agent "{.spec.template.spec.containers[0].env[?(@.name==\"NODE_NAME\")].valueFrom.fieldRef.fieldPath}")" = spec.nodeName ]'

q 14 "Ingress"
check 1 "bookstore Ingress 가 nginx 클래스를 사용" \
  '[ "$(jp ingress/bookstore "{.spec.ingressClassName}")" = nginx ]'
check 2 "bookstore.$NS.example.com/catalog -> catalog" \
  'curl -s -m 5 -H "Host: bookstore.$NS.example.com" http://$ING/catalog | grep -q "bookstore catalog"'
check 2 "bookstore.$NS.example.com/payment -> payment" \
  'curl -s -m 5 -H "Host: bookstore.$NS.example.com" http://$ING/payment | grep -q "payment page"'
check 2 "orders.$NS.example.com -> orders (503 해결)" \
  'curl -s -m 5 -H "Host: orders.$NS.example.com" http://$ING/ | grep -q "orders page"'

q 15 "RBAC"
check 1 "deployer: Deployment 조회/생성/수정 가능" \
  'allow list deployments -n $NS --as=$SA_NS:deployer && allow create deployments -n $NS --as=$SA_NS:deployer && allow patch deployments -n $NS --as=$SA_NS:deployer'
check 1 "deployer: Deployment 삭제, Secret 조회, 다른 네임스페이스는 불가" \
  'allow list deployments -n $NS --as=$SA_NS:deployer && deny delete deployments -n $NS --as=$SA_NS:deployer && deny list secrets -n $NS --as=$SA_NS:deployer && deny list deployments -n default --as=$SA_NS:deployer'
check 1 "jane: 이 네임스페이스의 리소스 읽기 가능" \
  'allow list services -n $NS --as=jane && allow list deployments -n $NS --as=jane'
check 1 "jane: 만들기, Secret 조회, 다른 네임스페이스는 불가" \
  'allow list services -n $NS --as=jane && deny create deployments -n $NS --as=jane && deny list secrets -n $NS --as=jane && deny list pods -n default --as=jane'
check 1 "dev-team 그룹: 이 네임스페이스에서만 Deployment 생성 가능 (그룹이 없는 사용자는 불가)" \
  'allow create deployments -n $NS --as=bob --as-group=dev-team && deny create deployments -n $NS --as=bob && deny create deployments -n default --as=bob --as-group=dev-team'
check 1 "monitor: Pod 목록 조회 가능" \
  'allow list pods -n $NS --as=$SA_NS:monitor'
check 1 "monitor: Pod 로그 조회 가능, Pod 삭제는 불가" \
  'allow get pods --subresource=log -n $NS --as=$SA_NS:monitor && deny delete pods -n $NS --as=$SA_NS:monitor'

q 16 "NetworkPolicy"
check 1 "db-allow-api 정책이 app=db Pod 에 적용됨" \
  '[ "$(jp networkpolicy/db-allow-api "{.spec.podSelector.matchLabels.app}")" = db ]'
check 2 "api Pod 는 db 에 접속됨" \
  'k get networkpolicy db-allow-api && web api http://db-0.db'
check 2 "intruder Pod 는 db 에 접속되지 않음" \
  'web api http://db-0.db && ! web intruder http://db-0.db'

q 17 "노드 점검과 PodDisruptionBudget"
check 2 "catalog-pdb: catalog Pod 5개 중 한 번에 1개만 내보낼 수 있음" \
  '[ "$(jp pdb/catalog-pdb "{.status.expectedPods}/{.status.disruptionsAllowed}")" = 5/1 ]'
check 2 "orders-pdb: replicas 3 을 유지한 채 1개를 내보낼 수 있음" \
  '[ "$(jp pdb/orders-pdb "{.status.disruptionsAllowed}")/$(jp deploy/orders "{.spec.replicas}/{.status.readyReplicas}")" = 1/3/3 ]'
check 2 "17-node.txt 의 노드에 orders Pod 가 없음" \
  'n=$(ans 17-node.txt); kubectl get node "$n" && [ -z "$(k get pod -l app=orders --field-selector spec.nodeName=$n -o name)" ]'
check 1 "cordon 상태로 남은 노드가 없음" \
  'kubectl get node "$(ans 17-node.txt)" && [ -z "$(kubectl get nodes -o jsonpath="{.items[?(@.spec.unschedulable==true)].metadata.name}")" ]'

q 18 "이미지 빌드"
check 1 "bookstore-api:v1, v2 이미지가 있음" \
  'docker image inspect bookstore-api:v1 bookstore-api:v2'
check 1 "root 가 아닌 사용자(65534)로 실행" \
  '[ "$(docker image inspect bookstore-api:v2 -f "{{.Config.User}}")" = 65534 ]'
check 1 "작업 디렉터리 /app, 포트 8080 표시" \
  '[ "$(docker image inspect bookstore-api:v2 -f "{{.Config.WorkingDir}}")" = /app ] && docker image inspect bookstore-api:v2 -f "{{json .Config.ExposedPorts}}" | grep -q 8080/tcp'
check 2 "빌드 인자로 버전이 달라짐 (v1 -> APP_VERSION=v1, v2 -> APP_VERSION=v2)" \
  'docker image inspect bookstore-api:v1 -f "{{json .Config.Env}}" | grep -q "APP_VERSION=v1\"" && docker image inspect bookstore-api:v2 -f "{{json .Config.Env}}" | grep -q "APP_VERSION=v2\""'
check 1 "bookstore-api 컨테이너가 v2 이미지로 실행 중" \
  '[ "$(docker inspect bookstore-api -f "{{.State.Running}}/{{.Config.Image}}")" = true/bookstore-api:v2 ]'
check 2 "http://localhost:18080 이 version=v2 를 응답" \
  'curl -s -m 5 http://localhost:18080/ | grep -q "version=v2"'

endq
printf '\n================ 문제별 점수 ================\n%s' "$summary"
printf '=============================================\n'
printf '총점: %d / %d\n' "$score" "$total"
if [ "$ONLY" = "  " ]; then
  if [ "$score" -ge "$PASS" ]; then echo "결과: 합격 (기준 ${PASS}점)"; else echo "결과: 불합격 (기준 ${PASS}점)"; fi
fi
