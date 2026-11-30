#!/usr/bin/env bash
# 7장 — predicted-latency-routing: 라우터 파드 안 XGBoost 예측기로 TTFT 를 예측해 라우팅한다(SLO_AWARE=false).
# 사용: run.sh [deploy|verify|bench <이름>|teardown]
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
export PATH=~/.local/bin:$PATH
export REPO_ROOT=$HERE/../../vendor/llm-d GUIDE_NAME=predicted-latency-routing NAMESPACE=llm-d-predicted-latency
source "$REPO_ROOT/guides/env.sh"
MODEL=Qwen/Qwen3-32B-FP8
VALUES=$REPO_ROOT/guides/$GUIDE_NAME/router/predicted-latency.values.yaml

case "${1:-deploy}" in
deploy)
  kubectl create namespace $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  kubectl create secret generic llm-d-hf-token --from-literal=HF_TOKEN= -n $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  helm upgrade --install $GUIDE_NAME ${ROUTER_STANDALONE_CHART} \
    -f "$REPO_ROOT/guides/recipes/router/base.values.yaml" -f "$VALUES" \
    -n $NAMESPACE --version ${ROUTER_CHART_VERSION} --wait --timeout 10m
  kubectl apply -n $NAMESPACE -k "$HERE/modelserver"
  kubectl rollout status -n $NAMESPACE deploy/optimized-baseline-nvidia-gpu-vllm-decode --timeout=40m
  kubectl get pods,inferencepool -n $NAMESPACE -o wide ;;
verify)
  IP=$(kubectl get service $GUIDE_NAME-epp -n $NAMESPACE -o jsonpath='{.spec.clusterIP}')
  EPP=$(kubectl get pods -n $NAMESPACE -o name | grep "^pod/$GUIDE_NAME-epp-" | head -1 | cut -d/ -f2)
  kubectl get pod -n $NAMESPACE $EPP -o jsonpath='{range .spec.containers[*]}{.name}{"\n"}{end}'
  # 출력 길이가 16~128 토큰인 요청 200개를 10개씩 — 완료된 요청이 예측기의 학습 표본이 된다
  kubectl run train-traffic --rm -i --restart=Never --image=$CURL_TEST_IMAGE -n $NAMESPACE \
    --env="IP=$IP" --env="MODEL=$MODEL" -- /bin/sh -c 'ok=0; for b in $(seq 1 20); do
      for i in $(seq 1 10); do n=$(( (b*10+i) % 113 + 16 ));
        curl -sS -o /dev/null -w "%{http_code}\n" -X POST "http://$IP/v1/completions" -H "Content-Type: application/json" \
          -d "{\"model\": \"$MODEL\", \"prompt\": \"Request $b-$i: explain llm-d routing.\", \"max_tokens\": $n}" &
      done; wait; done | sort | uniq -c'
  # 학습 서버(8000)의 표본 수와 예측 서버(8001)의 상태 — 표본은 약 10% 를 시험용으로 떼어 175~190 개가 정상
  kubectl get --raw "/api/v1/namespaces/$NAMESPACE/pods/$EPP:8000/proxy/metrics" \
    | awk '/^training_samples_count\{model="ttft"/ {t += $NF} /^training_samples_count\{model="tpot"/ {p += $NF} END {printf "training samples: ttft=%d tpot=%d\n", t, p}'
  kubectl get --raw "/api/v1/namespaces/$NAMESPACE/pods/$EPP:8001/proxy/status"; echo ;;
bench)
  "$HERE/../bench/bench.sh" "$HERE/$2" "http://$GUIDE_NAME-epp.$NAMESPACE.svc.cluster.local:80" $MODEL ;;
teardown)
  kubectl delete -n $NAMESPACE -k "$HERE/modelserver" --wait=true ;;
esac
