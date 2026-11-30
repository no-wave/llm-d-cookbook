#!/usr/bin/env bash
# 11장 — p2p-kv-cache-sharing: 소비 파드가 피어의 CPU 층에서 접두사 KV 를 NIXL(TCP)로 끌어온다.
# 모델 서버는 Qwen3-32B-FP8 TP2 × 2, 레플리카당 CPU 층 300 GiB(10장 native-cpu 와 같다).
# 사용: run.sh deploy [p2p|nopull] | verify | calibrate | bench <p2p|nopull> | teardown
#   p2p    — 가이드 라우터(토큰 인지 배치 + p2p-source-producer), minCachedTokenDelta=$DELTA(기본 2048)
#   nopull — 같은 배치에서 minCachedTokenDelta 를 프롬프트보다 크게 두어 끌어오기를 끈 대조군
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
export PATH=~/.local/bin:$PATH
export REPO_ROOT=$HERE/../../vendor/llm-d GUIDE_NAME=p2p-kv-cache-sharing NAMESPACE=llm-d-p2p-kv-cache-sharing
source "$REPO_ROOT/guides/env.sh"
MODEL=Qwen/Qwen3-32B-FP8
DELTA=${DELTA:-2048}          # calibrate 결과로 바꿀 수 있다
NOPULL_DELTA=1000000          # 어떤 프롬프트(최대 40960 토큰)보다 커서 출처 헤더가 붙지 않는다
SEL=llm-d.ai/guide=$GUIDE_NAME

values() {   # 가이드 값에서 모델 이름, minCachedTokenDelta, EPP 이미지·레플리카 수만 바꾼다
  local delta=$1
  # EPP 이미지: 가이드는 main(떠다니는 태그)을 쓰지만 v1.0.0 차트 기본 이미지가 p2p-source-producer 를 담고 있다.
  # EPP 레플리카: 가이드는 2(능동-능동)이지만 token-load-scorer 의 진행 중 토큰 집계가 EPP 마다 따로라 1로 둔다(6장).
  yq ".router.epp.replicas = 1 | del(.router.epp.image) |
      .router.epp.pluginsCustomConfig.\"$GUIDE_NAME-plugins.yaml\" |= (sub(\"modelName: openai/gpt-oss-120b\", \"modelName: $MODEL\") | sub(\"minCachedTokenDelta: 2048\", \"minCachedTokenDelta: $delta\"))" \
    "$REPO_ROOT/guides/$GUIDE_NAME/router/$GUIDE_NAME.values.yaml" > "$HERE/router.values.yaml"
  grep -E 'replicas: |modelName|minCachedTokenDelta: [0-9]' "$HERE/router.values.yaml"
}

router() {   # 라우터를 설치·갱신하고 EPP 를 새로 띄운다(색인을 비운다)
  local delta=$DELTA; [ "${1:-p2p}" = nopull ] && delta=$NOPULL_DELTA
  values $delta
  helm upgrade --install $GUIDE_NAME ${ROUTER_STANDALONE_CHART} \
    -f "$REPO_ROOT/guides/recipes/router/base.values.yaml" -f "$HERE/router.values.yaml" \
    -n $NAMESPACE --version ${ROUTER_CHART_VERSION} --wait --timeout 10m
  kubectl rollout restart -n $NAMESPACE deploy/$GUIDE_NAME-epp
  kubectl rollout status -n $NAMESPACE deploy/$GUIDE_NAME-epp --timeout=5m
}

pod_metrics() {   # 파드별 접두사 캐시·외부(CPU 층·피어) 적중·오프로드·선점 지표. 엔진 포트 8200 에서 읽는다.
  for pod in $(kubectl get pods -n $NAMESPACE -l $SEL -o jsonpath='{.items[*].metadata.name}'); do
    echo "== $pod"
    kubectl get --raw "/api/v1/namespaces/$NAMESPACE/pods/$pod:8200/proxy/metrics" \
      | grep -E '^vllm:(prefix_cache_(hits|queries)_total|external_prefix_cache_(hits|queries)_total|kv_offload_(store|load)_bytes_total|num_preemptions_total|request_success_total)' \
      | sed 's/{[^}]*}//' || true
    echo "sidecar P2P pulls: $(kubectl logs -n $NAMESPACE $pod -c routing-proxy --tail=-1 | grep -c 'running P2P source protocol' || true)"
  done
}

case "${1:-}" in
deploy)
  kubectl create namespace $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  kubectl create secret generic llm-d-hf-token --from-literal=HF_TOKEN= -n $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  router "${2:-p2p}"
  kubectl apply -n $NAMESPACE -k "$HERE/modelserver"
  kubectl rollout status -n $NAMESPACE deploy/$GUIDE_NAME-decode --timeout=40m
  # render Service 는 Ready 파드만 고르므로 모델 서버 뒤에 올린다(가이드 순서)
  kubectl apply -n $NAMESPACE -k "$REPO_ROOT/guides/$GUIDE_NAME/render/"
  kubectl get pods,svc,inferencepool -n $NAMESPACE -o wide ;;
verify)
  IP=$(kubectl get service $GUIDE_NAME-epp -n $NAMESPACE -o jsonpath='{.spec.clusterIP}')
  # 1) render Service 가 토큰 ID 를 돌려주는지, 2) 라우터를 거친 요청 하나
  kubectl run render-check --rm -i --restart=Never --image=$CURL_TEST_IMAGE -n $NAMESPACE \
    --env="MODEL=$MODEL" -- /bin/sh -c "curl -sS -X POST http://$GUIDE_NAME-render:8000/v1/completions/render \
      -H 'Content-Type: application/json' -d '{\"model\": \"$MODEL\", \"prompt\": \"render check\", \"max_tokens\": 1}' | grep -q token_ids && echo 'render: OK' || echo 'render: FAIL'"
  kubectl run curl-test --rm -i --restart=Never --image=$CURL_TEST_IMAGE -n $NAMESPACE -- \
    /bin/sh -c "curl -sS -o /dev/null -w 'router: HTTP %{http_code}\n' -X POST http://$IP/v1/completions \
      -H 'Content-Type: application/json' -d '{\"model\": \"$MODEL\", \"prompt\": \"How are you today?\", \"max_tokens\": 16}'"
  # 3) 가이드의 직접 끌어오기 검사 — 첫 파드에 새 접두사(약 2k 토큰)를 계산시키고 둘째 파드에 출처를 지정해 보낸다
  PODS=($(kubectl get pods -n $NAMESPACE -l $SEL -o jsonpath='{.items[*].metadata.name}'))
  IPS=($(kubectl get pods -n $NAMESPACE -l $SEL -o jsonpath='{.items[*].status.podIP}'))
  before=$(kubectl get --raw "/api/v1/namespaces/$NAMESPACE/pods/${PODS[1]}:8200/proxy/metrics" | awk '/^vllm:external_prefix_cache_hits_total/{s+=$NF} END{print s+0}')
  kubectl run p2p-pull-test --rm -i --restart=Never --image=$CURL_TEST_IMAGE -n $NAMESPACE \
    --env="SOURCE=${IPS[0]}" --env="CONSUMER=${IPS[1]}" --env="MODEL=$MODEL" \
    -- /bin/sh -c 'N=$(date +%s); P=$(for i in $(seq 1 100); do printf "Run ${N}: the consumer pulls this prefix from the CPU tier of the pod that computed it. "; done)
      curl -sS -o /dev/null -w "source ${SOURCE}: HTTP %{http_code} %{time_total}s\n" -X POST "http://${SOURCE}:8200/v1/completions" \
        -H "Content-Type: application/json" -d "{\"model\": \"${MODEL}\", \"prompt\": \"${P}\", \"max_tokens\": 1}"
      sleep 5
      curl -sS -o /dev/null -w "consumer ${CONSUMER}: HTTP %{http_code} %{time_total}s\n" -X POST "http://${CONSUMER}:8200/v1/completions" \
        -H "Content-Type: application/json" \
        -d "{\"model\": \"${MODEL}\", \"prompt\": \"${P}\", \"max_tokens\": 1, \"kv_transfer_params\": {\"remote_kv_source\": {\"kv_request_id\": \"p2p-check-${N}\", \"remote_host\": \"${SOURCE}\", \"remote_port\": 7777}}}"'
  after=$(kubectl get --raw "/api/v1/namespaces/$NAMESPACE/pods/${PODS[1]}:8200/proxy/metrics" | awk '/^vllm:external_prefix_cache_hits_total/{s+=$NF} END{print s+0}')
  echo "consumer external_prefix_cache_hits_total: $before -> $after"
  # 끌어오기가 0 이면 해시·블록 크기·TP 불일치다. 출처 로그의 rejecting peer 와 UCX 전송 선택을 본다.
  kubectl logs -n $NAMESPACE ${PODS[0]} -c modelserver --tail=-1 | grep -iE 'rejecting peer|ucx|nixl' | tail -5 || true
  # 4) EPP 가 두 파드의 KV 이벤트를 구독했는지
  kubectl logs -n $NAMESPACE deploy/$GUIDE_NAME-epp -c epp --tail=2000 | grep -ciE 'subscrib' | sed 's/^/epp log lines mentioning subscriptions: /' ;;
calibrate)   # 끌어오기와 재계산의 손익분기(가이드 레시피). Qwen3-32B 의 고유 길이 40960 안에서 잰다.
  NAMESPACE=$NAMESPACE POD_SELECTOR=$SEL MODEL_NAME=$MODEL \
    LENGTHS=${LENGTHS:-1024,2048,4096,8192,16384,32768} \
    "$REPO_ROOT/guides/recipes/router/calibration/calibrate-min-cached-token-delta.sh" | tee "$HERE/calibrate.out" ;;
bench)   # 팔마다 라우터를 바꾸고 모델 서버를 다시 띄워(캐시를 비워) 4장 워크로드를 건다
  arm=${2:?p2p 또는 nopull}
  router $arm
  kubectl rollout restart -n $NAMESPACE deploy/$GUIDE_NAME-decode
  kubectl rollout status -n $NAMESPACE deploy/$GUIDE_NAME-decode --timeout=40m
  pod_metrics > "$HERE/metrics_${arm}_0.txt"
  "$HERE/../bench/bench.sh" "$HERE/$arm" "http://$GUIDE_NAME-epp.$NAMESPACE.svc.cluster.local:80" $MODEL
  pod_metrics > "$HERE/metrics_${arm}.txt"
  kubectl logs -n $NAMESPACE deploy/$GUIDE_NAME-epp -c epp --tail=5000 > "$HERE/epp_${arm}.log" || true ;;
metrics)
  pod_metrics ;;
teardown)
  kubectl delete -n $NAMESPACE -k "$REPO_ROOT/guides/$GUIDE_NAME/render/" --ignore-not-found
  kubectl delete -n $NAMESPACE -k "$HERE/modelserver" --wait=true ;;
*)
  echo "사용: $0 deploy [p2p|nopull] | verify | calibrate | bench <p2p|nopull> | metrics | teardown"; exit 1 ;;
esac
