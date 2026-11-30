#!/usr/bin/env bash
# 3장 스모크 테스트 — 시뮬레이터 두 벌 + llm-d Router(Standalone, Envoy 사이드카)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
export PATH=~/.local/bin:$PATH
export REPO_ROOT=$HERE/../../vendor/llm-d
export GUIDE_NAME=optimized-baseline NAMESPACE=llm-d-sim
source "$REPO_ROOT/guides/env.sh"

# ── 네임스페이스와 모델 서버
kubectl create namespace $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -n $NAMESPACE -k "$HERE/sim"

# ── llm-d Router 설치
helm upgrade --install sim-router ${ROUTER_STANDALONE_CHART} \
  -f "$REPO_ROOT/guides/recipes/router/base.values.yaml" \
  -f "$REPO_ROOT/guides/optimized-baseline/router/optimized-baseline.values.yaml" \
  -f "$HERE/router-sim.values.yaml" \
  -n $NAMESPACE --version ${ROUTER_CHART_VERSION} --wait --timeout 10m
kubectl rollout status -n $NAMESPACE deploy/sim-decode --timeout=5m
kubectl get pods,svc,inferencepool -n $NAMESPACE

# ── 라우터를 거친 요청
kubectl run curl-test -n $NAMESPACE --rm -i --restart=Never --image=${CURL_TEST_IMAGE} -- \
  bash -c 'for i in 1 2 3 4; do curl -s http://sim-router-epp:80/v1/completions -H "Content-Type: application/json" \
    -d "{\"model\":\"Qwen/Qwen3-32B\",\"prompt\":\"llm-d smoke test $i\",\"max_tokens\":8}" | jq -c "{id,model,usage}"; done'

# ── 분산 확인: 20건을 보내기 전후로 파드마다 처리한 요청 수(/metrics)의 차이를 센다
IPS=$(kubectl get pod -n $NAMESPACE -l llm-d.ai/guide=sim-smoke -o jsonpath='{range .items[*]}{.metadata.name}={.status.podIP} {end}')
kubectl run curl-dist -n $NAMESPACE --rm -i --restart=Never --image=${CURL_TEST_IMAGE} --env="IPS=$IPS" -- bash -c '
  count() { curl -s http://$1:8000/metrics | grep -E "^vllm:request_success_total" | awk "{s+=\$2} END {print s+0}"; }
  declare -A before; for kv in $IPS; do before[${kv%%=*}]=$(count ${kv#*=}); done
  for i in $(seq 1 20); do curl -s -o /dev/null http://sim-router-epp:80/v1/completions -H "Content-Type: application/json" \
    -d "{\"model\":\"Qwen/Qwen3-32B\",\"prompt\":\"distribution check $i\",\"max_tokens\":4}"; done
  for kv in $IPS; do n=${kv%%=*}; echo "$n +$(( $(count ${kv#*=}) - ${before[$n]} ))"; done'
