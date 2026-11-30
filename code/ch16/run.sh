#!/usr/bin/env bash
# 16장 — 관측성과 무중단 운영: 모니터링 스택, 일정 부하 아래 롤링 업데이트와 EPP 재시작의 실패 요청 세기.
# 사용: run.sh monitoring                     Prometheus·Grafana 설치(가이드 스크립트) + 스크레이프 대상·경보 규칙
#       run.sh deploy [graceful|abrupt]       optimized-baseline(Qwen3-32B-FP8, TP2 × 2) 배포·전환
#       run.sh router [sidecar|leader|priority]   라우터 HA 구성 전환
#       run.sh rollout <이름>                 일정 부하 중 vLLM 인자 하나를 바꿔 롤링 업데이트
#       run.sh epp <kill|restart|leader|primary> <이름>   일정 부하 중 EPP 를 죽이거나 다시 띄운다
#       run.sh snapshot <이름>                실험 구간의 Prometheus 시계열을 JSON 으로 저장
#       run.sh teardown | monitoring-uninstall
# 환경 변수: QPS(1.0) MAX_TOKENS(300) DURATION(롤아웃 1800 · EPP 600) LEAD(사건 전 부하 시간, 120)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
export PATH=~/.local/bin:$PATH
export REPO_ROOT=$HERE/../../vendor/llm-d GUIDE_NAME=optimized-baseline NAMESPACE=llm-d-ops
source "$REPO_ROOT/guides/env.sh"
MODEL=Qwen/Qwen3-32B-FP8
DEC=$GUIDE_NAME-nvidia-gpu-vllm-decode
OBS=$REPO_ROOT/guides/recipes/observability
MON_NS=llm-d-monitoring
MODE_FILE=$HERE/.router-mode

has_prom() { kubectl get crd servicemonitors.monitoring.coreos.com >/dev/null 2>&1; }

# ── 라우터: sidecar(가이드 기본) · leader(EPP 2벌 리더 선출 + 별도 프록시) · priority(주·대기 EPP)
router() {
  local mode=$1 extra=()
  case $mode in
    sidecar) ;;
    leader)   extra=(-f "$HERE/router-ha-leader.values.yaml") ;;
    priority) extra=(-f "$HERE/router-ha-priority.values.yaml") ;;
    *) echo "unknown router mode: $mode" >&2; exit 1 ;;
  esac
  has_prom && extra+=(-f "$REPO_ROOT/guides/recipes/router/features/monitoring.values.yaml")
  # 리더 선출 구성은 대기 EPP 가 NotReady 로 남으므로 --wait 대신 아래에서 프록시와 리더 하나만 기다린다
  helm upgrade --install $GUIDE_NAME ${ROUTER_STANDALONE_CHART} \
    -f "$REPO_ROOT/guides/recipes/router/base.values.yaml" \
    -f "$REPO_ROOT/guides/$GUIDE_NAME/router/$GUIDE_NAME.values.yaml" "${extra[@]}" \
    -n $NAMESPACE --version ${ROUTER_CHART_VERSION} --timeout 10m
  echo "$mode" > "$MODE_FILE"
  if [ "$mode" = sidecar ]; then
    kubectl rollout status -n $NAMESPACE deploy/$GUIDE_NAME-epp --timeout=5m
  else
    kubectl rollout status -n $NAMESPACE deploy/$GUIDE_NAME-proxy --timeout=5m
    for _ in $(seq 60); do [ -n "$(ready_epp)" ] && break; sleep 5; done
  fi
  kubectl get pods -n $NAMESPACE -o wide | grep -E 'epp|proxy'
}

ready_epp() {   # Ready 인 EPP 파드 이름(리더 선출이면 리더 하나만 Ready 다)
  kubectl get pods -n $NAMESPACE -o json | jq -r '.items[] | select(.metadata.name | test("-epp-"))
    | select(.metadata.deletionTimestamp == null)
    | select(any(.status.conditions[]?; .type == "Ready" and .status == "True")) | .metadata.name' | head -1
}

endpoint() {    # 클라이언트 진입점: sidecar 는 EPP 서비스 :80, service 모드는 프록시 서비스 :80
  local svc=$GUIDE_NAME-epp
  [ "$(cat "$MODE_FILE" 2>/dev/null || echo sidecar)" != sidecar ] && svc=$GUIDE_NAME-proxy
  echo "http://$(kubectl get service $svc -n $NAMESPACE -o jsonpath='{.spec.clusterIP}'):80"
}

scrape_targets() {   # vLLM PodMonitor, DCGM ServiceMonitor, EPP 경보 규칙(EPP ServiceMonitor 는 router 가 만든다)
  kubectl apply -n $NAMESPACE -k "$REPO_ROOT/guides/recipes/modelserver/components/monitoring"
  kubectl apply -f "$HERE/dcgm-servicemonitor.yaml"
  kubectl apply -n $NAMESPACE -f "$OBS/alerts/epp-alerting-rules.yaml"
}

# ── 파드 상태를 2초마다 기록한다(사건 시각과 맞춰 보려고)
watch_pods() {
  while :; do
    kubectl get pods -n $NAMESPACE --no-headers -o custom-columns='N:.metadata.name,P:.status.phase,R:.status.containerStatuses[*].ready,D:.metadata.deletionTimestamp' 2>/dev/null \
      | sed "s/^/$(date +%s.%N | cut -c1-14) /"
    sleep 2
  done
}

# ── 일정 부하를 깔고 LEAD 초 뒤 사건($1 = 함수 이름)을 일으킨 다음 부하가 끝날 때까지 기다린다
under_load() {
  local out=$1 event=$2; shift 2
  mkdir -p "$out"; rm -f "$out/mark.txt"
  kubectl get pods -n $NAMESPACE -o wide > "$out/pods_before.txt"
  watch_pods > "$out/pods_timeline.txt" & local W=$!
  MARK_FILE="$out/mark.txt" QPS=${QPS:-1.0} MAX_TOKENS=${MAX_TOKENS:-300} DURATION=$DURATION \
    python3 "$HERE/steady_load.py" "$(endpoint)" $MODEL "$out" > "$out/load.log" 2>&1 & local L=$!
  sleep ${LEAD:-120}
  echo "$(date +%s.%N) $event $*" > "$out/mark.txt"
  "$event" "$@" 2>&1 | tee "$out/event.log" || echo "event failed" | tee -a "$out/event.log"
  echo "$(date +%s.%N) event-done" >> "$out/mark.txt"
  wait $L || true; kill $W 2>/dev/null || true
  kubectl get events -n $NAMESPACE --sort-by=.lastTimestamp > "$out/events.txt"
  kubectl get pods -n $NAMESPACE -o wide > "$out/pods_after.txt"
  cat "$out/summary.txt"
}

# ── 롤아웃 사건: --uvicorn-log-level 값을 바꿔 파드 템플릿만 달라지게 한다(동작에는 영향 없는 인자)
ev_rollout() {
  local patch
  patch=$(kubectl get deploy $DEC -n $NAMESPACE -o jsonpath='{.spec.template.spec.containers[0].args}' | python3 -c '
import json, sys
a = json.load(sys.stdin); p = "/spec/template/spec/containers/0/args"
i = next((k for k, v in enumerate(a) if v.startswith("--uvicorn-log-level=")), None)
if i is None: print(json.dumps([{"op": "add", "path": p + "/-", "value": "--uvicorn-log-level=warning"}]))
else:
    nv = "--uvicorn-log-level=" + ("info" if a[i].endswith("=warning") else "warning")
    print(json.dumps([{"op": "replace", "path": f"{p}/{i}", "value": nv}]))')
  echo "patch: $patch"
  kubectl patch deploy $DEC -n $NAMESPACE --type=json -p "$patch"
  kubectl rollout status deploy/$DEC -n $NAMESPACE --timeout=60m
}

# ── EPP 사건 네 가지
ev_kill() {      # EPP 컨테이너만 SIGTERM 으로 끝낸다. 같은 파드의 Envoy 는 살아 있다(fail-open 경로 확인)
  local pod; pod=$(ready_epp)
  kubectl debug -n $NAMESPACE "$pod" --image=busybox:1.36 --target=epp --profile=general -- kill -TERM 1
  sleep 5; kubectl wait -n $NAMESPACE --for=condition=Ready "pod/$pod" --timeout=5m
}
ev_restart() {   # 설정 변경과 같은 EPP 재시작. sidecar 구성은 Recreate 전략이라 프록시도 함께 내려간다
  kubectl rollout restart -n $NAMESPACE deploy/$GUIDE_NAME-epp
  kubectl rollout status -n $NAMESPACE deploy/$GUIDE_NAME-epp --timeout=5m || true
}
ev_leader() {    # 리더 선출 구성에서 리더 파드를 지운다. 대기 EPP 가 리스를 넘겨받을 때까지 프록시는 fail-open
  local pod; pod=$(ready_epp); echo "leader: $pod"
  kubectl delete pod -n $NAMESPACE "$pod" --wait=false
  for _ in $(seq 120); do local p; p=$(ready_epp); [ -n "$p" ] && [ "$p" != "$pod" ] && { echo "new leader: $p"; break; }; sleep 1; done
}
ev_primary() {   # 우선순위 라우팅 구성에서 주 EPP(StatefulSet 순번 0)를 지운다
  kubectl delete pod -n $NAMESPACE $GUIDE_NAME-epp-0 --wait=false
  kubectl wait -n $NAMESPACE --for=condition=Ready pod/$GUIDE_NAME-epp-0 --timeout=5m || true
}

case "${1:-}" in
monitoring)
  kubectl create namespace $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  # 가이드 스크립트는 새 클러스터에서 kube-prometheus-stack 차트 버전을 고정하지 않는다. 설치된 버전을 기록해 둔다
  "$OBS/install-prometheus-grafana.sh"
  helm list -n $MON_NS -o json | jq -r '.[] | "\(.name) \(.chart) app \(.app_version)"' | tee "$HERE/monitoring-versions.txt"
  "$OBS/load-llm-d-dashboards.sh" $MON_NS
  scrape_targets
  [ -f "$MODE_FILE" ] && router "$(cat "$MODE_FILE")"
  kubectl get pods -n $MON_NS; kubectl get podmonitors,servicemonitors,prometheusrules -A ;;
monitoring-uninstall)
  "$OBS/install-prometheus-grafana.sh" -u -n $MON_NS ;;
deploy)
  kubectl create namespace $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  kubectl create secret generic llm-d-hf-token --from-literal=HF_TOKEN= -n $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  [ -f "$MODE_FILE" ] || router sidecar
  kubectl apply -n $NAMESPACE -k "$HERE/modelserver/${2:-graceful}"
  kubectl rollout status -n $NAMESPACE deploy/$DEC --timeout=60m
  has_prom && scrape_targets
  kubectl get deploy $DEC -n $NAMESPACE -o jsonpath='{.spec.strategy}{"\n"}{.spec.template.spec.terminationGracePeriodSeconds}{" "}{.spec.template.spec.containers[0].args}{"\n"}'
  kubectl get pods,inferencepool -n $NAMESPACE -o wide ;;
router) router "${2:?sidecar|leader|priority}" ;;
rollout)
  DURATION=${DURATION:-1800} under_load "$HERE/runs/${2:?이름}" ev_rollout ;;
epp)
  DURATION=${DURATION:-600} under_load "$HERE/runs/${3:?이름}" "ev_${2:?kill|restart|leader|primary}" ;;
snapshot)   # runs/<이름>/requests.csv 의 첫 요청 1분 전부터 마지막 요청 1분 뒤까지를 5초 간격으로 뽑는다
  out=$HERE/runs/${2:?이름}; t0=$(awk -F, 'NR==2{print int($2)}' "$out/requests.csv")
  t1=$(awk -F, 'NR>1 && $3>m{m=$3} END{print int(m) + 60}' "$out/requests.csv")   # 마지막 요청이 끝나고 1분 뒤까지
  kubectl port-forward -n $MON_NS svc/llmd-kube-prometheus-stack-prometheus 9090:9090 >/dev/null & PF=$!; sleep 3
  grep -v '^#' "$HERE/promql.txt" | while IFS='|' read -r name q; do
    curl -s --get http://localhost:9090/api/v1/query_range --data-urlencode "query=$q" \
      --data-urlencode "start=$((t0 - 60))" --data-urlencode "end=$t1" --data-urlencode step=5 > "$out/prom_$name.json"
    echo "$name: $(jq '.data.result | length' "$out/prom_$name.json") series"
  done
  kill $PF ;;
teardown)
  kubectl delete -n $NAMESPACE -k "$HERE/modelserver/graceful" --wait=true || true
  helm uninstall $GUIDE_NAME -n $NAMESPACE || true
  rm -f "$MODE_FILE" ;;
*) sed -n '2,10p' "$0"; exit 1 ;;
esac
