#!/usr/bin/env bash
# 13장 — wide-ep 를 노드 하나로 줄여 Qwen3-30B-A3B 를 DP4/EP4 와 TP4 로 띄우고 같은 워크로드로 견준다.
# 사용: run.sh deploy <ep4|tp4> | verify | bench <이름> | teardown <ep4|tp4>
# 두 갈래 모두 GPU 4장을 다 쓰므로 한 번에 하나만 띄운다. 다른 장의 파드와 다른 작업이 GPU 를 비운 뒤에 돌린다.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
export PATH=~/.local/bin:$PATH
export REPO_ROOT=$HERE/../../vendor/llm-d GUIDE_NAME=wide-ep NAMESPACE=llm-d-wide-ep
source "$REPO_ROOT/guides/env.sh"
MODEL=Qwen/Qwen3-30B-A3B-Instruct-2507
DEPLOY=$GUIDE_NAME-gpu-vllm-decode

ports() { [ "$1" = ep4 ] && echo "8000 8001 8002 8003" || echo "8000"; }

gpu_free() {   # 다른 프로세스가 GPU 메모리를 쥐고 있거나 Pending·CrashLoop 파드가 있으면 멈춘다(WRITING.md 함정)
  local used i   # 앞 갈래 파드가 내려가며 GPU 를 돌려주는 데 시간이 걸리므로 5분까지 기다린다
  for i in $(seq 1 30); do
    used=$(nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits | awk '$1>1024' | wc -l)
    [ "$used" -eq 0 ] && break; sleep 10; done
  [ "$used" -eq 0 ] || { echo "GPU $used 장이 사용 중이다. FORCE=1 로 무시할 수 있다." >&2; [ "${FORCE:-0}" = 1 ] || exit 1; }
  if kubectl get pods -A --no-headers | grep -E 'Pending|CrashLoopBackOff' | grep -v "$NAMESPACE"; then
    echo "Pending/CrashLoop 파드가 있다." >&2; [ "${FORCE:-0}" = 1 ] || exit 1
  fi
}

router() {   # optimized-baseline 라우터 값에서 대상 레이블과 targetPorts 만 바꾼다. ep4 는 랭크 포트 넷을 모두 엔드포인트로 둔다.
  local v="$HERE/router-$1.values.yaml" tp
  tp=$(for p in $(ports "$1"); do printf '{"number": %s},' "$p"; done | sed 's/,$//')
  yq ".router.modelServers.matchLabels = {\"llm-d.ai/guide\": \"$GUIDE_NAME\"} | .router.modelServers.targetPorts = [$tp]" \
    "$REPO_ROOT/guides/optimized-baseline/router/optimized-baseline.values.yaml" > "$v"
  helm upgrade --install $GUIDE_NAME ${ROUTER_STANDALONE_CHART} \
    -f "$REPO_ROOT/guides/recipes/router/base.values.yaml" -f "$v" \
    -n $NAMESPACE --version ${ROUTER_CHART_VERSION} --wait --timeout 10m
  kubectl rollout restart -n $NAMESPACE deploy/$GUIDE_NAME-epp
  kubectl rollout status -n $NAMESPACE deploy/$GUIDE_NAME-epp --timeout=5m
}

variant() { local a; a=$(kubectl get deploy $DEPLOY -n $NAMESPACE -o jsonpath='{.spec.template.spec.containers[0].args}')
  case "$a" in *enable-expert-parallel*) echo ep4 ;; *) echo tp4 ;; esac; }

case "${1:-}" in
deploy)
  [ "${2:-}" = ep4 ] || [ "${2:-}" = tp4 ] || { echo "deploy <ep4|tp4>" >&2; exit 2; }
  kubectl create namespace $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  kubectl create secret generic llm-d-hf-token --from-literal=HF_TOKEN= -n $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  # 같은 이름의 Deployment 를 쓰므로 앞 갈래가 남아 있으면 먼저 내린다(GPU 를 돌려받은 뒤 검사).
  kubectl delete deploy $DEPLOY -n $NAMESPACE --ignore-not-found --wait=true
  gpu_free
  router "$2"
  kubectl apply -n $NAMESPACE -k "$HERE/$2"
  kubectl rollout status -n $NAMESPACE deploy/$DEPLOY --timeout=60m
  kubectl get pods,inferencepool -n $NAMESPACE -o wide
  # 기동 로그에서 병렬 구성과 KV 자리를 남긴다(원고 13.5 의 근거)
  kubectl logs -n $NAMESPACE deploy/$DEPLOY --tail=-1 \
    | grep -E 'all2all|[Ee]xpert parallel|EP rank|DP rank|data.parallel|GPU KV cache size|Maximum concurrency|Model loading took' \
    | head -40 > "$HERE/startup_$2.log" || true
  echo "startup log -> $HERE/startup_$2.log" ;;
verify)   # 접두사를 공유하지 않는 ~1k 토큰 요청 32개(가이드의 dp_requests)를 보내고 랭크별 처리 수를 센다
  V=$(variant)
  IP=$(kubectl get service $GUIDE_NAME-epp -n $NAMESPACE -o jsonpath='{.spec.clusterIP}')
  P=$(for i in $(seq 1 60); do printf "Expert parallel ranks dispatch each token to the experts its router picked. "; done)
  for i in $(seq 1 32); do
    curl -sS -o /dev/null -w "%{http_code}\n" http://$IP/v1/completions -H 'Content-Type: application/json' \
      -d "{\"model\":\"$MODEL\",\"prompt\":\"Request $i. $P What is wide expert parallelism?\",\"max_tokens\":32}" &
    [ $((i % 8)) -eq 0 ] && wait
  done | sort | uniq -c
  pod=$(kubectl get pods -n $NAMESPACE -l llm-d.ai/guide=$GUIDE_NAME,llm-d.ai/role=decode \
    --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}')
  echo "variant: $V  pod: $pod"
  for port in $(ports "$V"); do
    kubectl get --raw "/api/v1/namespaces/$NAMESPACE/pods/$pod:$port/proxy/metrics" \
      | awk -v p=$port '/^vllm:request_success_total\{/ {
          e = match($0, /engine="[^"]*"/) ? substr($0, RSTART + 8, RLENGTH - 9) : "0"; r[e] += $NF }
          END { for (x in r) printf "port %s engine %s: %d requests\n", p, x, r[x] }'
  done ;;
bench)
  "$HERE/../bench/bench.sh" "$HERE/$2" "http://$GUIDE_NAME-epp.$NAMESPACE.svc.cluster.local:80" $MODEL
  # 벤치 중 런타임 JIT 컴파일·경고가 있었는지 남긴다(TP4 첫 실행에서 부하가 늘수록 TPOT 이 줄어든 까닭을 가리기 위해)
  kubectl logs -n $NAMESPACE deploy/$DEPLOY --tail=-1 --timestamps \
    | grep -iE 'jit|deep_gemm|compil|warn|cudagraph' > "$HERE/engine_$2.log" || true ;;
teardown)
  kubectl delete -n $NAMESPACE -k "$HERE/$2" --wait=true ;;
*) echo "run.sh deploy <ep4|tp4> | verify | bench <이름> | teardown <ep4|tp4>" >&2; exit 2 ;;
esac
