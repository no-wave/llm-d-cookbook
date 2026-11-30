#!/usr/bin/env bash
# 9장 — turn-priority-fairness: 대화 깊이 순 디스패치(턴 우선순위)와 FCFS 를 같은 스택에서 비교한다.
# 사용: run.sh [deploy|router turn|router fcfs|verify|bench <이름>|reset|teardown]
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
export PATH=~/.local/bin:$PATH
export REPO_ROOT=$HERE/../../vendor/llm-d GUIDE_NAME=turn-priority-fairness NAMESPACE=llm-d-turn-priority
source "$REPO_ROOT/guides/env.sh"
MODEL=Qwen/Qwen3-30B-A3B-Instruct-2507
G=$REPO_ROOT/guides/$GUIDE_NAME/router/$GUIDE_NAME.values.yaml

router() {   # turn: 가이드 값 그대로 / fcfs: 세션 대역의 공정성 정책만 global-strict 로 바꾼다
  local v="$HERE/router-$1.values.yaml"
  if [ "$1" = turn ]; then cp "$G" "$v"
  else
    sed -e 's/fairnessPolicyRef: program-aware-fairness/fairnessPolicyRef: global-strict-fairness-policy/' \
        -e 's/        - type: agent-identity/        - type: agent-identity\n        - type: global-strict-fairness-policy/' "$G" > "$v"
  fi
  helm upgrade --install $GUIDE_NAME ${ROUTER_STANDALONE_CHART} \
    -f "$REPO_ROOT/guides/recipes/router/base.values.yaml" -f "$v" \
    -n $NAMESPACE --version ${ROUTER_CHART_VERSION} --wait --timeout 10m
  kubectl rollout restart -n $NAMESPACE deploy/$GUIDE_NAME-epp
  kubectl rollout status -n $NAMESPACE deploy/$GUIDE_NAME-epp --timeout=5m
}

case "${1:-deploy}" in
deploy)
  kubectl create namespace $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  kubectl create secret generic llm-d-hf-token --from-literal=HF_TOKEN= -n $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  router turn
  kubectl apply -n $NAMESPACE -k "$HERE/modelserver"
  kubectl apply -n $NAMESPACE -f "$REPO_ROOT/guides/$GUIDE_NAME/objectives.yaml"
  kubectl wait --for=condition=Available deployment -l llm-d.ai/guide=$GUIDE_NAME -n $NAMESPACE --timeout=60m
  kubectl get pods,inferencepool,inferenceobjectives -n $NAMESPACE -o wide
  kubectl create clusterrole $GUIDE_NAME-metrics-reader --verb=get --non-resource-url=/metrics --dry-run=client -o yaml | kubectl apply -f -
  kubectl create clusterrolebinding $GUIDE_NAME-metrics-reader --clusterrole=$GUIDE_NAME-metrics-reader \
    --serviceaccount=$NAMESPACE:default --dry-run=client -o yaml | kubectl apply -f - ;;
router) router "$2" ;;
verify)   # 두 턴짜리 세션을 보내고 대역 -1 에 들어갔는지 흐름 제어 지표로 본다
  IP=$(kubectl get service $GUIDE_NAME-epp -n $NAMESPACE -o jsonpath='{.spec.clusterIP}')
  for t in 1 2; do curl -s -o /dev/null -w "turn $t: HTTP %{http_code}\n" http://$IP/v1/chat/completions \
    -H 'Content-Type: application/json' -H 'x-llm-d-inference-fairness-id: session-demo' -H 'x-llm-d-inference-objective: agentic-sessions' \
    -d "{\"model\":\"$MODEL\",\"messages\":[{\"role\":\"user\",\"content\":\"turn $t: say hi\"}],\"max_tokens\":8}"; done
  # 클러스터 안 파드로 긁으면 attach 경합으로 출력이 비는 일이 있어 호스트에서 단기 토큰으로 읽는다
  T=$(kubectl create token default -n $NAMESPACE --duration=10m)
  EIP=$(kubectl get pods -n $NAMESPACE -l app.kubernetes.io/name=$GUIDE_NAME-epp -o jsonpath='{.items[0].status.podIP}' 2>/dev/null || true)
  [ -n "$EIP" ] || EIP=$(kubectl get pods -n $NAMESPACE -o wide --no-headers | awk '/-epp-/{print $6; exit}')
  curl -s -H "Authorization: Bearer $T" http://$EIP:9090/metrics > "$HERE/verify_metrics.txt"
  # 가이드의 전략 확인: program-aware 플러그인이 떠 있으면 jains_fairness_index 가 있고, las 전략이 아니면 attained_service_tokens 가 없다
  grep -c llm_d_epp_program_aware_jains_fairness_index "$HERE/verify_metrics.txt" | sed 's/^/jains_fairness_index series: /'
  grep -c llm_d_epp_program_aware_attained_service_tokens "$HERE/verify_metrics.txt" | sed 's/^/attained_service_tokens series (must be 0): /' || true
  grep -E '^llm_d_epp_flow_control_request_queue_duration_seconds_count' "$HERE/verify_metrics.txt" | sed 's/inference_pool="[^"]*",//; s/model_name="[^"]*",//; s/,target_model_name="[^"]*"//' || true ;;
reset)    # 갈래 사이에 vLLM 캐시(HBM·CPU)를 비우려고 모델 서버를 다시 띄운다
  kubectl rollout restart -n $NAMESPACE deploy/$GUIDE_NAME-nvidia-gpu-vllm-decode
  kubectl rollout status -n $NAMESPACE deploy/$GUIDE_NAME-nvidia-gpu-vllm-decode --timeout=60m ;;
bench)
  WAIT_TIMEOUT=9900 "$HERE/../bench/bench.sh" "$HERE/$2" "http://$GUIDE_NAME-epp.$NAMESPACE.svc.cluster.local:80" $MODEL "$HERE/weka_conc128.yaml.in" ;;
teardown)
  kubectl delete -n $NAMESPACE -k "$HERE/modelserver" --wait=true ;;
esac
