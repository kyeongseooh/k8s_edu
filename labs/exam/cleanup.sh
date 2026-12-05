#!/usr/bin/env bash
# 종합 실습 정리: 네임스페이스, Retain으로 남은 PV, 실습용 컨테이너/이미지를 지운다.
#   사용법: ./labs/exam/cleanup.sh          (setup.sh 에 EXAM_NS 를 줬다면 같은 값을 준다)
set -uo pipefail

NS=${EXAM_NS:-exam-lab}
DIR=${EXAM_DIR:-$HOME/exam-answers}

echo "[1/4] 네임스페이스 $NS 삭제"
kubectl delete namespace "$NS" --ignore-not-found --timeout=180s

echo "[2/4] $NS 의 PVC와 연결됐던 PV 정리 (Retain -> Delete)"
for pv in $(kubectl get pv -o jsonpath="{range .items[?(@.spec.claimRef.namespace==\"$NS\")]}{.metadata.name}{\"\n\"}{end}"); do
  kubectl patch pv "$pv" -p '{"spec":{"persistentVolumeReclaimPolicy":"Delete"}}'
done

echo "[3/4] 실습용 컨테이너와 이미지 삭제"
if command -v docker >/dev/null 2>&1; then
  docker rm -f bookstore-api >/dev/null 2>&1
  docker rmi bookstore-api:v1 bookstore-api:v2 >/dev/null 2>&1
fi

echo "[4/4] 기본 네임스페이스와 노드 상태 확인"
if [ "$(kubectl config view --minify -o jsonpath='{..namespace}')" = "$NS" ]; then
  kubectl config set-context --current --namespace=default >/dev/null
  echo "기본 네임스페이스를 default 로 되돌렸습니다."
fi
cordoned=$(kubectl get nodes -o jsonpath='{range .items[?(@.spec.unschedulable==true)]}{.metadata.name}{"\n"}{end}')
if [ -n "$cordoned" ]; then
  echo "주의: 아직 cordon 상태인 노드가 있습니다. 본인이 한 것이라면 kubectl uncordon 으로 되돌리세요."
  echo "$cordoned"
fi

echo
echo "정리 완료. 답안 파일은 $DIR 에 남아 있습니다 (필요 없으면 직접 지우세요)."
