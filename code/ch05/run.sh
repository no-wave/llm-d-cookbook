#!/usr/bin/env bash
# 5장 — optimized-baseline: vLLM(Qwen3-32B-FP8, TP2 × 2) + llm-d Router(Standalone) 에 h100_knee_ladder 를 건다.
# 사용: run.sh [deploy|calibrate|bench <이름> [peakPrefillThroughput]|teardown]
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
export PATH=~/.local/bin:$PATH
export REPO_ROOT=$HERE/../../vendor/llm-d GUIDE_NAME=optimized-baseline NAMESPACE=llm-d-optimized-baseline
source "$REPO_ROOT/guides/env.sh"
MODEL=Qwen/Qwen3-32B-FP8

router() {   # $1 = peakPrefillThroughput (비우면 가이드 기본값 15928)
  local extra=()
  if [ -n "${1:-}" ]; then
    yq ".router.epp.pluginsCustomConfig.\"optimized-baseline-plugins.yaml\" |= sub(\"- type: prefix-cache-affinity-filter\", \"- type: prefix-cache-affinity-filter\n  parameters:\n    peakPrefillThroughput: $1\")" \
      "$REPO_ROOT/guides/$GUIDE_NAME/router/$GUIDE_NAME.values.yaml" > "$HERE/router-calibrated.values.yaml"
    extra=(-f "$HERE/router-calibrated.values.yaml")
  fi
  helm upgrade --install $GUIDE_NAME ${ROUTER_STANDALONE_CHART} \
    -f "$REPO_ROOT/guides/recipes/router/base.values.yaml" \
    -f "$REPO_ROOT/guides/$GUIDE_NAME/router/$GUIDE_NAME.values.yaml" "${extra[@]}" \
    -n $NAMESPACE --version ${ROUTER_CHART_VERSION} --wait --timeout 10m
  kubectl rollout restart -n $NAMESPACE deploy/$GUIDE_NAME-epp
  kubectl rollout status -n $NAMESPACE deploy/$GUIDE_NAME-epp --timeout=5m
}

case "${1:-deploy}" in
deploy)
  kubectl create namespace $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  kubectl create secret generic llm-d-hf-token --from-literal=HF_TOKEN= -n $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  router ""
  kubectl apply -n $NAMESPACE -k "$HERE/modelserver"
  kubectl rollout status -n $NAMESPACE deploy/optimized-baseline-nvidia-gpu-vllm-decode --timeout=40m
  kubectl get pods,inferencepool -n $NAMESPACE -o wide ;;
calibrate)
  cd "$REPO_ROOT/guides/recipes/router/calibration"
  GUIDE_NAME=$GUIDE_NAME NAMESPACE=$NAMESPACE MODEL_NAME=$MODEL CHUNK_SIZE=8192 ./calibrate.sh 2>&1 | tee "$HERE/calibration.log" ;;
bench)
  router "${3:-}"
  "$HERE/../bench/bench.sh" "$HERE/$2" "http://$GUIDE_NAME-epp.$NAMESPACE.svc.cluster.local:80" $MODEL ;;
teardown)
  kubectl delete -n $NAMESPACE -k "$HERE/modelserver" --wait=true ;;
esac
