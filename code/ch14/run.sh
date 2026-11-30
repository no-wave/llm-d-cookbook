#!/usr/bin/env bash
# 14장 — workload-autoscaling(keda-epp, inflight 신호): optimized-baseline 라우터 + TP1 vLLM 을 KEDA 로 1→4 레플리카 확장한다.
# 사용: run.sh keda | monitoring | deploy | scaledobject <guide|fastup> | verify | experiment <이름> | plot <이름> | teardown | keda-remove
# 선행: keda(KEDA 2.20.1)와 monitoring(kube-prometheus-stack, llm-d-monitoring)을 한 번씩. 둘 다 이 클러스터에는 아직 없다.
# GPU 4장을 다 쓸 수 있어야 한다(확장 상한 4). 다른 장의 파드와 벤치가 GPU 를 비운 뒤에 돌린다.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
export PATH=~/.local/bin:$PATH
export REPO_ROOT=$HERE/../../vendor/llm-d GUIDE_NAME=optimized-baseline NAMESPACE=llm-d-autoscaling
source "$REPO_ROOT/guides/env.sh"
# 가이드 환경 변수(keda-epp/README.md) — 이름은 가이드 기본값, 네임스페이스와 모델만 바꾼다.
export MODEL=Qwen/Qwen3-32B-FP8 KEDA_VERSION=${KEDA_VERSION:-2.20.1} KEDA_NAMESPACE=keda MONITORING_NAMESPACE=llm-d-monitoring
export TARGET_DEPLOYMENT=optimized-baseline-nvidia-gpu-vllm-decode SCALEDOBJECT_NAME=optimized-baseline-keda-epp
export HPA_NAME=keda-hpa-optimized-baseline EPP_SERVICE=optimized-baseline-epp INFERENCE_POOL=optimized-baseline
VARS='$NAMESPACE $MODEL $TARGET_DEPLOYMENT $EPP_SERVICE $INFERENCE_POOL'
PROM_SVC=llmd-kube-prometheus-stack-prometheus

gpu_free() {   # 다른 프로세스가 GPU 메모리를 쥐고 있거나 Pending·CrashLoop 파드가 있으면 멈춘다(WRITING.md 함정)
  local used; used=$(nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits | awk '$1>1024' | wc -l)
  [ "$used" -eq 0 ] || { echo "GPU $used 장이 사용 중이다. FORCE=1 로 무시할 수 있다." >&2; [ "${FORCE:-0}" = 1 ] || exit 1; }
  if kubectl get pods -A --no-headers | grep -E 'Pending|CrashLoopBackOff' | grep -v "$NAMESPACE"; then
    echo "Pending/CrashLoop 파드가 있다." >&2; [ "${FORCE:-0}" = 1 ] || exit 1
  fi
}

prom_query() {   # 호스트에서 Prometheus 서비스 ClusterIP 로 바로 질의한다(단일 노드 k3s)
  local ip; ip=$(kubectl get svc $PROM_SVC -n $MONITORING_NAMESPACE -o jsonpath='{.spec.clusterIP}')
  curl -s --max-time 5 "http://$ip:9090/api/v1/query" --data-urlencode "query=$1" | jq -r '.data.result[0].value[1] // ""'
}

sampler() {   # $1 = 출력 CSV. 5초마다 HPA 목표·Deployment 사양·Ready 수와 EPP 진행 중 요청을 적는다
  echo "ts,desired,spec,ready,inflight" > "$1"
  while :; do
    local d s r q
    d=$(kubectl get hpa $HPA_NAME -n $NAMESPACE -o jsonpath='{.status.desiredReplicas}' 2>/dev/null || true)
    s=$(kubectl get deploy $TARGET_DEPLOYMENT -n $NAMESPACE -o jsonpath='{.spec.replicas}' 2>/dev/null || true)
    r=$(kubectl get deploy $TARGET_DEPLOYMENT -n $NAMESPACE -o jsonpath='{.status.readyReplicas}' 2>/dev/null || true)
    q=$(prom_query "sum(llm_d_epp_inflight_requests{namespace=\"$NAMESPACE\",producer_name=\"inflight-load-producer\"})" || true)
    echo "$(date +%s.%N | cut -c1-14),$d,$s,${r:-0},$q" >> "$1"
    sleep 5
  done
}

case "${1:-}" in
# ── 선행 설치 1: KEDA (slo-aware 가이드가 고정한 2.20.1, keda-epp 가이드는 2.20 문서를 가리킨다)
keda)
  kubectl apply --server-side -f https://github.com/kedacore/keda/releases/download/v${KEDA_VERSION}/keda-${KEDA_VERSION}.yaml
  kubectl rollout status -n $KEDA_NAMESPACE deploy/keda-operator --timeout=5m
  kubectl rollout status -n $KEDA_NAMESPACE deploy/keda-metrics-apiserver --timeout=5m
  kubectl get crd | grep keda.sh
  kubectl get apiservice v1beta1.external.metrics.k8s.io ;;
keda-remove)
  kubectl delete -f https://github.com/kedacore/keda/releases/download/v${KEDA_VERSION}/keda-${KEDA_VERSION}.yaml --ignore-not-found ;;
# ── 선행 설치 2: Prometheus(관측성 레시피, 평문 HTTP — 가이드의 k8s ScaledObject 가 이 주소를 쓴다)
monitoring)
  "$REPO_ROOT/guides/recipes/observability/install-prometheus-grafana.sh"
  kubectl get svc $PROM_SVC -n $MONITORING_NAMESPACE ;;
# ── 배포: 모니터링을 켠 optimized-baseline 라우터 + TP1 vLLM 레플리카 하나
deploy)
  gpu_free
  kubectl get crd scaledobjects.keda.sh >/dev/null || { echo "KEDA 가 없다. 먼저 run.sh keda" >&2; exit 1; }
  kubectl get svc $PROM_SVC -n $MONITORING_NAMESPACE >/dev/null || { echo "Prometheus 가 없다. 먼저 run.sh monitoring" >&2; exit 1; }
  kubectl create namespace $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  kubectl create secret generic llm-d-hf-token --from-literal=HF_TOKEN= -n $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  helm upgrade --install $GUIDE_NAME ${ROUTER_STANDALONE_CHART} \
    -f "$REPO_ROOT/guides/recipes/router/base.values.yaml" \
    -f "$REPO_ROOT/guides/$GUIDE_NAME/router/$GUIDE_NAME.values.yaml" \
    -f "$REPO_ROOT/guides/recipes/router/features/monitoring.values.yaml" \
    -n $NAMESPACE --version ${ROUTER_CHART_VERSION} --wait --timeout 10m
  T0=$(date +%s)
  kubectl apply -n $NAMESPACE -k "$HERE/modelserver"
  kubectl rollout status -n $NAMESPACE deploy/$TARGET_DEPLOYMENT --timeout=40m
  echo "TP1 레플리카 하나가 Ready 가 되기까지 $(( $(date +%s) - T0 ))초"
  kubectl get pods,inferencepool,servicemonitor -n $NAMESPACE -o wide ;;
# ── ScaledObject: guide(가이드 값, 상한 4) 또는 fastup(확장 창 0초)
scaledobject)
  kubectl scale deployment $TARGET_DEPLOYMENT -n $NAMESPACE --replicas=1
  kubectl rollout status deployment/$TARGET_DEPLOYMENT -n $NAMESPACE --timeout=15m
  kubectl kustomize "$HERE/scaledobject/${2:?guide|fastup}" | envsubst "$VARS" | kubectl apply -f -
  kubectl wait --for=condition=Ready scaledobject/$SCALEDOBJECT_NAME -n $NAMESPACE --timeout=120s ;;
# ── 검증: 지표가 EPP → Prometheus → KEDA → HPA 로 흐르는지 단계마다 본다
verify)
  kubectl run curl-test -n $NAMESPACE --rm -i --restart=Never --image=$CURL_TEST_IMAGE -- \
    bash -c "curl -s http://$EPP_SERVICE/v1/completions -H 'Content-Type: application/json' \
      -d '{\"model\":\"$MODEL\",\"prompt\":\"Kubernetes is\",\"max_tokens\":24}' | jq -c '{model,choices:[.choices[0].text]}'"
  echo "Prometheus: $(prom_query "sum(llm_d_epp_inflight_requests{namespace=\"$NAMESPACE\",producer_name=\"inflight-load-producer\"})")"
  kubectl get scaledobject $SCALEDOBJECT_NAME -n $NAMESPACE
  kubectl get hpa $HPA_NAME -n $NAMESPACE
  kubectl get hpa $HPA_NAME -n $NAMESPACE -o jsonpath='{.status.currentMetrics}' | jq
  kubectl get hpa $HPA_NAME -n $NAMESPACE -o jsonpath='{.spec.behavior}' | jq -c ;;
# ── 실험: 계단 부하(기본 600초 0.5 QPS → 1500초 3.0 QPS → 1200초 0.5 QPS)와 레플리카 시계열
experiment)
  OUT="$HERE/${2:?이름}"; mkdir -p "$OUT"
  kubectl get hpa $HPA_NAME -n $NAMESPACE -o jsonpath='{.spec.behavior}' > "$OUT/hpa_behavior.json"
  sampler "$OUT/replicas.csv" & SP=$!
  trap 'kill $SP 2>/dev/null || true' EXIT
  kubectl get events -n $NAMESPACE -w --output-watch-events -o json > "$OUT/events.json" & EP=$!
  trap 'kill $SP $EP 2>/dev/null || true' EXIT
  URL=http://$(kubectl get service $EPP_SERVICE -n $NAMESPACE -o jsonpath='{.spec.clusterIP}'):80
  python3 "$HERE/step_load.py" "$URL" $MODEL "$OUT" | tee "$OUT/summary.txt"
  sleep 120                                   # 축소 창이 끝나는 모습까지 남긴다
  kubectl get hpa $HPA_NAME -n $NAMESPACE -o yaml > "$OUT/hpa_final.yaml" ;;
plot)
  MPLBACKEND=Agg python3 "$HERE/plot.py" "$HERE/$2" "$HERE/../../figures/nb/ch14_${2}.png" ;;
teardown)
  kubectl kustomize "$HERE/scaledobject/guide" | envsubst "$VARS" | kubectl delete --ignore-not-found -f -
  kubectl delete -n $NAMESPACE -k "$HERE/modelserver" --ignore-not-found --wait=true
  helm uninstall $GUIDE_NAME -n $NAMESPACE --ignore-not-found ;;
*) sed -n 2,5p "$0"; exit 1 ;;
esac
