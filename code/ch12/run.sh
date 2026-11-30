#!/usr/bin/env bash
# 12장 — pd-disaggregation: 프리필과 디코드를 다른 파드로 나누고 KV 를 NIXL 로 옮긴다(Qwen3-32B-FP8, H200 NVL 4장).
# 사용: run.sh lws | deploy [2p1d|1p3d] | verify | calibrate | bench <이름> [peakPrefillThroughput] | teardown [2p1d|1p3d]
#   lws        LWS 컨트롤러를 DisaggregatedSet API 와 함께 설치한다(클러스터에 한 번).
#   deploy     라우터(Standalone)와 DisaggregatedSet 을 올린다. 기본 배치는 2p1d(2P TP1 + 1D TP2).
#   verify     가이드의 P/D 확인 절차(약 1k 토큰 요청 5개) 뒤 역할별 지표·NIXL 지표·GPU 배치를 찍는다.
#   calibrate  P/D 경로 전체로 peakPrefillThroughput 을 잰다(5장과 같은 레시피).
#   bench      5장의 h100_knee_ladder 를 건다. 셋째 인자를 주면 라우터의 peakPrefillThroughput 을 바꾼 뒤 건다.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
export PATH=~/.local/bin:$PATH
export REPO_ROOT=$HERE/../../vendor/llm-d GUIDE_NAME=pd-disaggregation NAMESPACE=llm-d-pd-disaggregation
source "$REPO_ROOT/guides/env.sh"
MODEL=Qwen/Qwen3-32B-FP8
VARIANT=${2:-2p1d}
GUIDE_VALUES="$REPO_ROOT/guides/$GUIDE_NAME/router/$GUIDE_NAME.values.yaml"

gpu_free() {   # 다른 장의 GPU 파드(Pending·CrashLoop 포함)가 남아 있으면 멈춘다
  local busy
  busy=$(kubectl get pods -A -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name} {.status.phase} {.spec.containers[*].resources.requests.nvidia\.com/gpu}{"\n"}{end}' \
    | awk '$3 != "" && $2 != "Succeeded" && $2 != "Failed"' | grep -v "^$NAMESPACE/" || true)
  if [ -n "$busy" ]; then echo "GPU 를 잡은 파드가 있다:"; echo "$busy"; exit 1; fi
}

router() {   # $1 = peakPrefillThroughput (비우면 가이드 값 33821, gpt-oss-120b TP1 H200 기준)
  local vals=$GUIDE_VALUES
  if [ -n "${1:-}" ]; then
    sed "s/peakPrefillThroughput: 33821/peakPrefillThroughput: $1/" "$GUIDE_VALUES" > "$HERE/router-calibrated.values.yaml"
    grep -q "peakPrefillThroughput: $1" "$HERE/router-calibrated.values.yaml"
    vals=$HERE/router-calibrated.values.yaml
  fi
  helm upgrade --install $GUIDE_NAME ${ROUTER_STANDALONE_CHART} \
    -f "$REPO_ROOT/guides/recipes/router/base.values.yaml" -f "$vals" \
    -n $NAMESPACE --version ${ROUTER_CHART_VERSION} --wait --timeout 10m
  kubectl rollout restart -n $NAMESPACE deploy/$GUIDE_NAME-epp
  kubectl rollout status -n $NAMESPACE deploy/$GUIDE_NAME-epp --timeout=5m
}

case "${1:-}" in
lws)
  cd "$(mktemp -d)"
  helm pull oci://registry.k8s.io/lws/charts/lws --version=${LWS_VERSION} --untar
  kubectl apply --server-side --force-conflicts -f lws/crds
  helm upgrade --install lws oci://registry.k8s.io/lws/charts/lws --version=${LWS_VERSION} \
    -n lws-system --create-namespace --set enableDisaggregatedSet=true --wait --timeout 300s
  kubectl get crd | grep -E 'leaderworkersets|disaggregatedsets' ;;
deploy)
  gpu_free
  kubectl create namespace $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  kubectl create secret generic llm-d-hf-token --from-literal=HF_TOKEN= -n $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  router ""
  kubectl apply -n $NAMESPACE -k "$HERE/$VARIANT"
  sleep 20   # DisaggregatedSet 컨트롤러가 역할별 LeaderWorkerSet 과 파드를 만들 시간
  kubectl wait -n $NAMESPACE --for=condition=Ready pod -l llm-d.ai/guide=$GUIDE_NAME --timeout=40m
  kubectl get disaggregatedset,leaderworkerset,pods,inferencepool -n $NAMESPACE -o wide ;;
verify)
  IP=$(kubectl get service $GUIDE_NAME-epp -n $NAMESPACE -o jsonpath='{.spec.clusterIP}')
  P=$(for i in $(seq 1 60); do printf "The prefill pod computes the KV cache and the decode pod pulls it to generate tokens. "; done)
  for i in $(seq 1 5); do
    curl -sS -o /dev/null -w "request $i: HTTP %{http_code} %{time_total}s\n" -X POST "http://$IP/v1/completions" \
      -H 'Content-Type: application/json' \
      -d "{\"model\":\"$MODEL\",\"prompt\":\"$P Question $i: what is llm-d?\",\"max_tokens\":16}"
  done
  for role in prefill decode; do
    port=8000; [ $role = decode ] && port=8200
    for pod in $(kubectl get pods -n $NAMESPACE -l llm-d.ai/guide=$GUIDE_NAME,llm-d.ai/role=$role -o jsonpath='{.items[*].metadata.name}'); do
      echo "== $role: $pod  GPU $(kubectl exec -n $NAMESPACE $pod -c modelserver -- nvidia-smi --query-gpu=pci.bus_id --format=csv,noheader | tr '\n' ' ')"
      kubectl get --raw "/api/v1/namespaces/$NAMESPACE/pods/$pod:$port/proxy/metrics" \
        | grep -E '^vllm:(request_success_total|prompt_tokens_total|external_prefix_cache_hits_total|nixl_(xfer_time_seconds|bytes_transferred)_(sum|count)|nixl_num_failed_transfers)' \
        | sed 's/{[^}]*}//' || true
      kubectl logs -n $NAMESPACE $pod -c modelserver | grep -i -E 'nixl|ucx' | tail -3 || true
    done
  done
  nvidia-smi --query-gpu=index,pci.bus_id --format=csv,noheader   # 호스트 GPU 번호(NUMA0: 0·1, NUMA1: 2·3)와 맞춰 본다
  ;;
calibrate)
  cd "$REPO_ROOT/guides/recipes/router/calibration"
  GUIDE_NAME=$GUIDE_NAME NAMESPACE=$NAMESPACE MODEL_NAME=$MODEL CHUNK_SIZE=8192 ./calibrate.sh 2>&1 | tee "$HERE/calibration.log" ;;
bench)
  [ -n "${2:-}" ] || { echo "bench <이름> [peakPrefillThroughput]"; exit 1; }
  router "${3:-}"
  "$HERE/../bench/bench.sh" "$HERE/$2" "http://$GUIDE_NAME-epp.$NAMESPACE.svc.cluster.local:80" $MODEL ;;
teardown)
  kubectl delete -n $NAMESPACE -k "$HERE/$VARIANT" --wait=true ;;
*)
  sed -n 2,9p "$0"; exit 1 ;;
esac
