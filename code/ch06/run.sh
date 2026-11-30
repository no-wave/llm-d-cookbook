#!/usr/bin/env bash
# 6장 — precise-prefix-cache-routing: vLLM(Qwen3-32B-FP8, TP2 × 2, 블록 64) 의 KV 이벤트로 라우팅한다.
# 사용: run.sh [deploy|verify|bench <이름>|teardown]
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
export PATH=~/.local/bin:$PATH
export REPO_ROOT=$HERE/../../vendor/llm-d GUIDE_NAME=precise-prefix-cache-routing NAMESPACE=llm-d-precise-prefix
source "$REPO_ROOT/guides/env.sh"
MODEL=Qwen/Qwen3-32B-FP8
PEAK=${PEAK:-13143}          # 5장에서 같은 하드웨어·모델·청크 8192 로 보정한 값

values() {   # 가이드 값에서 모델 이름과 peakPrefillThroughput 만 바꾼다
  yq ".router.epp.pluginsCustomConfig.\"$GUIDE_NAME-plugins.yaml\" |= (sub(\"modelName: Qwen/Qwen3-32B\", \"modelName: $MODEL\") | sub(\"peakPrefillThroughput: 15926\", \"peakPrefillThroughput: $PEAK\"))" \
    "$REPO_ROOT/guides/$GUIDE_NAME/router/$GUIDE_NAME.values.yaml" > "$HERE/router.values.yaml"
  grep -E 'modelName|peakPrefillThroughput: [0-9]' "$HERE/router.values.yaml"
}

case "${1:-deploy}" in
deploy)
  kubectl create namespace $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  kubectl create secret generic llm-d-hf-token --from-literal=HF_TOKEN= -n $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  values
  helm upgrade --install $GUIDE_NAME ${ROUTER_STANDALONE_CHART} \
    -f "$REPO_ROOT/guides/recipes/router/base.values.yaml" -f "$HERE/router.values.yaml" \
    -n $NAMESPACE --version ${ROUTER_CHART_VERSION} --wait --timeout 10m
  kubectl apply -n $NAMESPACE -k "$HERE/modelserver"
  kubectl rollout status -n $NAMESPACE deploy/$GUIDE_NAME-gpu-vllm-decode --timeout=40m
  kubectl get pods,inferencepool -n $NAMESPACE -o wide ;;
verify)
  IP=$(kubectl get service $GUIDE_NAME-epp -n $NAMESPACE -o jsonpath='{.spec.clusterIP}')
  POD_IPS=$(kubectl get pods -n $NAMESPACE -l llm-d.ai/guide=$GUIDE_NAME -o jsonpath='{.items[*].status.podIP}')
  # 모델 서버마다 render 엔드포인트가 토큰 ID 를 돌려주는지
  kubectl run render-check --rm -i --restart=Never --image=$CURL_TEST_IMAGE -n $NAMESPACE \
    --env="POD_IPS=$POD_IPS" --env="MODEL=$MODEL" -- /bin/sh -c 'for ip in $POD_IPS; do
      curl -sS -X POST "http://$ip:8000/v1/completions/render" -H "Content-Type: application/json" \
        -d "{\"model\": \"$MODEL\", \"prompt\": \"render check\", \"max_tokens\": 1}" | grep -q token_ids && echo "OK: $ip" || echo "FAIL: $ip"; done'
  # 약 2k 토큰 접두사를 공유하는 요청 10개를 3초 간격으로(추측 색인 TTL 2초를 넘겨 KV 이벤트로 라우팅되게)
  before=$(for p in $(kubectl get pods -n $NAMESPACE -l llm-d.ai/guide=$GUIDE_NAME -o name); do
    kubectl exec -n $NAMESPACE $p -- sh -c 'curl -s localhost:8000/metrics' | awk '/^vllm:request_success_total/{s+=$NF} END{print s+0}'; done | paste -sd' ')
  kubectl run prefix-test --rm -i --restart=Never --image=$CURL_TEST_IMAGE -n $NAMESPACE \
    --env="IP=$IP" --env="MODEL=$MODEL" -- /bin/sh -c 'P=$(for i in $(seq 1 100); do printf "The llm-d router keeps a conversation on the server whose KV-cache events report its prefix. "; done)
      for i in $(seq 1 10); do curl -sS -o /dev/null -w "request $i: HTTP %{http_code}\n" -X POST "http://$IP/v1/completions" \
        -H "Content-Type: application/json" -d "{\"model\": \"$MODEL\", \"prompt\": \"$P Question $i: what is llm-d?\", \"max_tokens\": 16}"; sleep 3; done'
  after=$(for p in $(kubectl get pods -n $NAMESPACE -l llm-d.ai/guide=$GUIDE_NAME -o name); do
    kubectl exec -n $NAMESPACE $p -- sh -c 'curl -s localhost:8000/metrics' | awk '/^vllm:request_success_total/{s+=$NF} END{print s+0}'; done | paste -sd' ')
  echo "requests per pod before: $before  after: $after"
  kubectl logs -n $NAMESPACE deploy/$GUIDE_NAME-epp -c epp --tail=2000 | grep -ciE 'kv.?event|subscrib' | sed 's/^/epp log lines mentioning kv events: /' ;;
bench)
  "$HERE/../bench/bench.sh" "$HERE/$2" "http://$GUIDE_NAME-epp.$NAMESPACE.svc.cluster.local:80" $MODEL ;;
teardown)
  kubectl delete -n $NAMESPACE -k "$HERE/modelserver" --wait=true ;;
esac
