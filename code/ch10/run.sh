#!/usr/bin/env bash
# 10장 — tiered-prefix-cache: HBM 에서 밀려난 KV 블록을 CPU 메모리로 내렸다가 다시 쓴다.
# 사용: run.sh deploy <native-cpu|lmcache-cpu> | verify | bench <이름> | teardown <변형>
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
export PATH=~/.local/bin:$PATH
export REPO_ROOT=$HERE/../../vendor/llm-d GUIDE_NAME=tiered-prefix-cache NAMESPACE=llm-d-tiered-prefix-cache
source "$REPO_ROOT/guides/env.sh"
MODEL=Qwen/Qwen3-32B-FP8

case "$1" in
deploy)
  kubectl create namespace $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  kubectl create secret generic llm-d-hf-token --from-literal=HF_TOKEN= -n $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  helm upgrade --install $GUIDE_NAME ${ROUTER_STANDALONE_CHART} \
    -f "$REPO_ROOT/guides/recipes/router/base.values.yaml" \
    -f "$REPO_ROOT/guides/$GUIDE_NAME/router/single-host/$GUIDE_NAME-cpu.values.yaml" \
    -n $NAMESPACE --version ${ROUTER_CHART_VERSION} --wait --timeout 10m
  kubectl rollout restart -n $NAMESPACE deploy/$GUIDE_NAME-epp; kubectl rollout status -n $NAMESPACE deploy/$GUIDE_NAME-epp --timeout=5m
  kubectl apply -n $NAMESPACE -k "$HERE/$2"
  kubectl rollout status -n $NAMESPACE deploy/gpu-vllm-decode --timeout=40m
  kubectl get pods,inferencepool -n $NAMESPACE -o wide ;;
verify)   # 약 2k 토큰 접두사를 공유하는 요청 10개 뒤 파드별 오프로드 지표
  IP=$(kubectl get service $GUIDE_NAME-epp -n $NAMESPACE -o jsonpath='{.spec.clusterIP}')
  P=$(for i in $(seq 1 100); do printf "The llm-d router keeps a conversation on the server whose KV-cache events report its prefix. "; done)
  for i in $(seq 1 10); do curl -sS -o /dev/null -w "request $i: HTTP %{http_code}\n" http://$IP/v1/completions \
    -H 'Content-Type: application/json' -d "{\"model\":\"$MODEL\",\"prompt\":\"$P Question $i: what is llm-d?\",\"max_tokens\":16}"; done
  for pod in $(kubectl get pods -n $NAMESPACE -l llm-d.ai/guide=$GUIDE_NAME -o jsonpath='{.items[*].metadata.name}'); do
    echo "== $pod"
    kubectl get --raw "/api/v1/namespaces/$NAMESPACE/pods/$pod:8000/proxy/metrics" \
      | grep -E '^(vllm:(prefix_cache_(hits|queries)_total|kv_offload_(store|load)_bytes_total|external_prefix_cache_(hits|queries)_total|num_preemptions_total)|lmcache:(local_cache_usage|retrieve_hit_rate))' | sed 's/{[^}]*}//' | head -20 || true
  done ;;
bench)
  "$HERE/../bench/bench.sh" "$HERE/$2" "http://$GUIDE_NAME-epp.$NAMESPACE.svc.cluster.local:80" $MODEL ;;
teardown)
  kubectl delete -n $NAMESPACE -k "$HERE/$2" --wait=true ;;
esac
