#!/usr/bin/env bash
# 15장 — 배치 게이트웨이와 비동기 처리.
#   모델 서버: 다중 테넌트 비동기 가이드의 오버레이 + FP8 + 호스트 모델 캐시, TP2 × 2 레플리카(GPU 4장)
#   라우터:    가이드의 흐름 제어 값(퇴출 또는 holdback), maxConcurrency 만 이 서버 값으로 바꾼다
#   배치 경로: Batch Gateway(PostgreSQL + Redis + RWO PVC) 와 llm-d-async(Redis 정렬 집합)
# 사용: run.sh deploy | router <evict|noprotect|holdback> | verify | experiment <팔> | all | summary | teardown
#   팔: alone, batch-only, gw-evict, async-evict, gw-noprotect, gw-holdback
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
export PATH=~/.local/bin:$PATH
export REPO_ROOT=$HERE/../../vendor/llm-d NAMESPACE=llm-d-batch
source "$REPO_ROOT/guides/env.sh"
MT=$REPO_ROOT/guides/batch-serving/asynchronous-processing/multitenant
MODEL=Qwen/Qwen3-32B-FP8
POOL_NAME=llm-d-router            # 가이드 고정값: 라우터 릴리스 이름 = InferencePool 이름(목표의 poolRef)
MAXC=${MAXC:-150}                 # 레플리카당 동시성 상한. 가이드 10(L4·소형 요청용), 8장 실측으로 150
WORKERS=${WORKERS:-300}           # llm-d-async 작업자 수. 가이드 16. 레플리카 2 × 150 을 채울 수 있게 둔다
ASYNC_VERSION=v1.0.0              # llm-d-async 차트(태그에 v 가 붙는다)
BG_VERSION=1.0.0                  # batch-gateway 차트(태그에 v 가 없다)
IQPS=${IQPS:-1}                   # 대화형 부하. 8장 사다리 1 QPS 단계는 출력 1014 tok/s 로 포화(약 3200)의 3분의 1이다
DURATION=${DURATION:-600}         # 대화형 부하 시간(초)
WARM=${WARM:-90}                  # 배치를 먼저 흘려 GPU 를 채우는 시간(초)
NBATCH=${NBATCH:-2000}            # 배치 요청 수(줄 수)
PF=18615                          # Batch Gateway API 포트 포워드
export PYTHONHASHSEED=0           # mt_load.py 의 hash() 로 만든 질문을 실행마다 같게 한다

kc() { kubectl -n $NAMESPACE "$@"; }
redis() { kc exec -i deploy/redis -- redis-cli "$@"; }

# ── 라우터: 가이드 값 파일에서 maxConcurrency 만 바꾼다
router() {
  local mode=$1 v="$HERE/router-$1.values.yaml"
  case $mode in
    evict)     sed "s/maxConcurrency: 10$/maxConcurrency: $MAXC/" "$MT/values/router/flow-control-evictable.yaml" > "$v" ;;
    noprotect) sed -e "s/maxConcurrency: 10$/maxConcurrency: $MAXC/" -e "s/enableEviction: true/enableEviction: false/" \
                 "$MT/values/router/flow-control-evictable.yaml" > "$v" ;;
    holdback)  sed "s/maxConcurrency: 10$/maxConcurrency: $MAXC/" "$MT/values/router/flow-control-holdback.yaml" > "$v" ;;
    *) echo "router: evict|noprotect|holdback" >&2; exit 1 ;;
  esac
  grep -q "maxConcurrency: $MAXC" "$v"
  helm upgrade --install $POOL_NAME ${ROUTER_STANDALONE_CHART} \
    -f "$REPO_ROOT/guides/recipes/router/base.values.yaml" -f "$v" \
    -n $NAMESPACE --version ${ROUTER_CHART_VERSION} --wait --timeout 10m
  kc rollout restart deploy/$POOL_NAME-epp           # 설정 파일(ConfigMap)만 바뀌면 파드가 다시 뜨지 않는다
  kc rollout status deploy/$POOL_NAME-epp --timeout=5m
  echo "$mode" > "$HERE/.router-mode"
}

# ── 다른 장의 GPU 파드가 남아 있으면 멈춘다(8장 함정: Pending·CrashLoop 도 본다)
gpu_guard() {
  local busy
  busy=$(kubectl get pods -A -o json | jq -r --arg ns $NAMESPACE '.items[]
    | select(.metadata.namespace != $ns) | select(.status.phase == "Running" or .status.phase == "Pending")
    | select([.spec.containers[].resources.requests["nvidia.com/gpu"] // empty] | length > 0)
    | "\(.metadata.namespace)/\(.metadata.name)"')
  if [ -n "$busy" ] && [ "${FORCE:-0}" != 1 ]; then echo "GPU 를 쓰는 파드가 남아 있다:"; echo "$busy"; exit 1; fi
}

# ── EPP 흐름 제어 지표(8장과 같은 방법: 서비스 계정 토큰으로 :9090/metrics)
epp_metrics() {
  kubectl run fc-metrics-$RANDOM --rm -i --restart=Never --image=$CURL_TEST_IMAGE -n $NAMESPACE --env="G=$POOL_NAME" -- \
    /bin/sh -c 'T=$(cat /var/run/secrets/kubernetes.io/serviceaccount/token); curl -s -H "Authorization: Bearer $T" http://$G-epp:9090/metrics' \
    | grep -E '^llm_d_epp_flow_control_(pool_saturation|queue_size|requests_total|revocations|request_queue_duration_seconds_count)' || true
}

# ── vLLM 표본: API 서버의 파드 프록시로 /metrics 를 읽는다(Prometheus 없이)
sampler() {   # sampler <출력 tsv> <멈춤 파일>
  local out=$1 stop=$2 pods p m
  pods=$(kc get pods -l llm-d.ai/guide=async-multitenant -o jsonpath='{.items[*].metadata.name}')
  while [ ! -e "$stop" ]; do
    for p in $pods; do
      m=$(kubectl get --raw "/api/v1/namespaces/$NAMESPACE/pods/$p:8000/proxy/metrics" 2>/dev/null) || continue
      echo "$m" | awk -v ts="$(date +%s.%N)" -v pod="$p" '
        /^vllm:num_requests_running[{ ]/ {r+=$NF} /^vllm:num_requests_waiting[{ ]/ {w+=$NF}
        /^vllm:kv_cache_usage_perc[{ ]/ {k+=$NF}  /^vllm:generation_tokens_total[{ ]/ {g+=$NF}
        END {printf "%s %s %d %d %.4f %d\n", ts, pod, r, w, k, g}' >> "$out"
    done
    sleep 5
  done
}

drain() {     # 남은 요청이 다 끝날 때까지 기다린다(최대 15분)
  local i pods p m busy
  pods=$(kc get pods -l llm-d.ai/guide=async-multitenant -o jsonpath='{.items[*].metadata.name}')
  for i in $(seq 180); do
    busy=0
    for p in $pods; do
      m=$(kubectl get --raw "/api/v1/namespaces/$NAMESPACE/pods/$p:8000/proxy/metrics" 2>/dev/null || true)
      busy=$((busy + $(echo "$m" | awk '/^vllm:num_requests_(running|waiting)[{ ]/ {s+=$NF} END {printf "%d", s}')))
    done
    [ "$busy" = 0 ] && return 0; sleep 5
  done
  echo "drain: 15분 안에 비지 않았다" >&2
}

# ── Batch Gateway: 포트 포워드, 업로드, 작업 생성, 진행 표본, 취소
pf_start() {   # API 서버가 준비된 뒤 포워드를 걸고, 죽으면 다섯 번까지 다시 건다(첫 연쇄 실행에서 바로 죽었다)
  local i
  kc rollout status deploy/batch-gateway-apiserver --timeout=5m >/dev/null
  for i in 1 2 3 4 5; do
    while ss -ltn | grep -q ":$PF "; do PF=$((PF + 1)); done   # 남은 포워드가 포트를 잡고 있으면 다음 포트로
    kc port-forward svc/batch-gateway-apiserver $PF:8000 >"$HERE/port-forward.log" 2>&1 & PF_PID=$!
    sleep 5
    if kill -0 $PF_PID 2>/dev/null && curl -s -o /dev/null -m 5 localhost:$PF/; then return 0; fi
    kill $PF_PID 2>/dev/null || true; sleep 5
  done
  cat "$HERE/port-forward.log" >&2; return 1
}
pf_stop()  { kill ${PF_PID:-} 2>/dev/null || true; }
trap pf_stop EXIT                              # 중간에 실패해도 포워드를 남기지 않는다
api() {       # 일시 오류에 대비해 세 번까지 재시도한다
  local i
  for i in 1 2 3; do
    curl -sf -H "X-MaaS-Username: batch-team" "$@" && return 0
    sleep 3
  done
  return 22
}
gw_submit() {  # gw_submit <줄 수> <폴더> -> 폴더/batch_id
  python3 "$HERE/make_batch.py" jsonl "$1" "$2/batch_input.jsonl"
  local fid bid
  fid=$(api -X POST localhost:$PF/v1/files -F purpose=batch -F "file=@$2/batch_input.jsonl" | jq -r .id)
  [ -n "$fid" ] && [ "$fid" != null ] || { echo "파일 업로드 실패" >&2; return 1; }
  bid=$(api -X POST localhost:$PF/v1/batches -H 'Content-Type: application/json' \
          -d "{\"input_file_id\":\"$fid\",\"endpoint\":\"/v1/completions\",\"completion_window\":\"24h\"}" | jq -r .id)
  echo "$bid" > "$2/batch_id"; echo "file=$fid batch=$bid"
}
gw_poll() {    # gw_poll <폴더> <멈춤 파일> -> 폴더/batch.tsv (ts completed failed status)
  local bid; bid=$(cat "$1/batch_id")
  while [ ! -e "$2" ]; do
    aimd=$(kubectl get --raw "/api/v1/namespaces/$NAMESPACE/pods/batch-gateway-processor-0:9090/proxy/metrics" 2>/dev/null \
           | awk '/^batch_processor_aimd_concurrency_limit[{ ]/ {s+=$NF} END {printf "%d", s}' || true)
    api localhost:$PF/v1/batches/$bid | jq -r --arg ts "$(date +%s.%N)" --arg aimd "${aimd:-}" \
      '"\($ts) \(.request_counts.completed) \(.request_counts.failed) \(.status) aimd=\($aimd)"' >> "$1/batch.tsv" || true
    sleep 15
  done
}
async_submit() { # 가이드 Scenario B 처럼 team-batch 큐에 한꺼번에 넣는다(argv 대신 --pipe)
  python3 "$HERE/make_batch.py" resp "$1" "$2/batch_input.resp" team-batch
  kc exec -i deploy/redis -- redis-cli --pipe < "$2/batch_input.resp"
}
async_poll() {
  local ap inflight
  ap=$(kc get pods -l app.kubernetes.io/name=llm-d-async -o jsonpath='{.items[0].metadata.name}')
  while [ ! -e "$2" ]; do
    inflight=$(kubectl get --raw "/api/v1/namespaces/$NAMESPACE/pods/$ap:9090/proxy/metrics" 2>/dev/null \
               | awk '/^llm_d_async_async_inflight_requests[{ ]/ {s+=$NF} END {printf "%d", s}' || true)
    echo "$(date +%s.%N) $(redis LLEN results-list | tr -d '\r') 0 queued=$(redis ZCARD team-batch | tr -d '\r') inflight=${inflight:-}" >> "$1/batch.tsv"
    sleep 5
  done
}

experiment() {
  local arm=$1 mode batch inter=1 out="$HERE/results/$1" stop
  case $arm in
    alone)        mode=evict;     batch=none ;;
    batch-only)   mode=evict;     batch=gw; inter=0 ;;
    gw-evict)     mode=evict;     batch=gw ;;
    async-evict)  mode=evict;     batch=async ;;
    gw-noprotect) mode=noprotect; batch=gw ;;
    gw-holdback)  mode=holdback;  batch=gw ;;
    *) echo "팔: alone batch-only gw-evict async-evict gw-noprotect gw-holdback" >&2; exit 1 ;;
  esac
  [ "$(cat "$HERE/.router-mode" 2>/dev/null)" = "$mode" ] || router $mode
  rm -rf "$out"; mkdir -p "$out"; stop="$out/.stop"
  # AIMD 한도는 처리기 메모리에 남는다. 앞 팔의 퇴출로 줄어든 한도(첫 실행에서 300 → 24)를 물려받지 않게 재시작한다
  if [ $batch = gw ]; then
    kc rollout restart statefulset/batch-gateway-processor
    kc rollout status statefulset/batch-gateway-processor --timeout=5m
  fi
  redis DEL team-batch team-premium team-standard results-list quota:team:batch >/dev/null
  epp_metrics > "$out/epp_before.txt"
  sampler "$out/vllm.tsv" "$stop" & local SPID=$!
  case $batch in
    gw)    pf_start; gw_submit $NBATCH "$out"; gw_poll "$out" "$stop" & ;;
    async) async_submit $NBATCH "$out"; async_poll "$out" "$stop" & ;;
  esac
  [ $batch = none ] || sleep $WARM
  if [ $inter = 1 ]; then
    local url="http://$(kc get svc $POOL_NAME-epp -o jsonpath='{.spec.clusterIP}'):80"
    DURATION=$DURATION TENANTS="realtime:reserved-interactive:$IQPS" python3 "$HERE/../ch08/mt_load.py" "$url" $MODEL "$out/interactive"
  else
    sleep $DURATION
  fi
  # 멈춤: 게이트웨이는 작업을 취소하고 비동기는 남은 큐를 지운다. 이미 보낸 요청은 끝까지 간다
  case $batch in
    gw)    api -X POST localhost:$PF/v1/batches/$(cat "$out/batch_id")/cancel > "$out/batch_cancel.json" || true ;;
    async) redis DEL team-batch > /dev/null ;;
  esac
  epp_metrics > "$out/epp_after.txt"
  drain
  touch "$stop"; wait $SPID 2>/dev/null || true
  [ $batch = gw ] && { api localhost:$PF/v1/batches/$(cat "$out/batch_id") > "$out/batch_final.json" || true; pf_stop; }
  [ $batch = async ] && redis LRANGE results-list 0 -1 | python3 -c '
import sys, json, collections
c = collections.Counter()
for l in sys.stdin:
    l = l.strip()
    if l.startswith("{"):
        r = json.loads(l); c[r.get("status_code") or r.get("error_code")] += 1
print(dict(c))' > "$out/async_results.txt"
  rm -f "$out"/batch_input.*                           # 73 MB 입력은 남기지 않는다(make_batch.py 로 다시 만든다)
  python3 "$HERE/summarize.py" "$out" | tee "$out/summary.txt"
}

case "${1:-}" in
deploy)
  gpu_guard
  kubectl create namespace $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  kubectl create secret generic llm-d-hf-token --from-literal=HF_TOKEN= -n $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
  # InferenceObjective CRD 는 llm-d-router 릴리스에 있다(8장). 없으면 고정 소스의 CRD 를 넣는다
  kubectl get crd inferenceobjectives.llm-d.ai >/dev/null 2>&1 || \
    kubectl apply -f "$HERE/../../vendor/llm-d-router/config/crd/bases/llm-d.ai_inferenceobjectives.yaml"
  kc apply -k "$MT/manifests/objectives"                # 6개 차선 목표(100, 60, 30, 10, -5, -10)
  router evict
  kc apply -k "$HERE/modelserver"
  kc apply -k "$HERE/redis"
  # Postgres 비밀번호는 무작위로 만들어 Secret 에만 둔다(이미 있으면 재사용)
  PGPASS=$(kubectl get secret batch-postgres -n $NAMESPACE -o jsonpath='{.data.password}' 2>/dev/null | base64 -d || true)
  if [ -z "$PGPASS" ]; then
    PGPASS=$(openssl rand -hex 16)
    kubectl create secret generic batch-postgres -n $NAMESPACE --from-literal=password="$PGPASS"
  fi
  kc apply -k "$HERE/batch-store"
  kc rollout status deploy/redis --timeout=300s
  kc rollout status deploy/postgresql --timeout=600s
  kubectl create secret generic batch-gateway-secrets -n $NAMESPACE \
    --from-literal=redis-url="redis://redis:6379/1" \
    --from-literal=postgresql-url="postgresql://batch:$PGPASS@postgresql:5432/batchgateway?sslmode=disable" \
    --dry-run=client -o yaml | kubectl apply -f -
  helm upgrade --install batch-gateway oci://ghcr.io/llm-d/charts/batch-gateway --version $BG_VERSION \
    -f "$HERE/batch-gateway.values.yaml" -n $NAMESPACE --wait --timeout 10m
  # llm-d-async: 가이드 quota-only 값에서 작업자 수만 바꾼다
  yq ".ap.workerPools[0].workers = $WORKERS" "$MT/values/redis/quota-only.yaml" > "$HERE/async.values.yaml"
  helm upgrade --install llm-d-async oci://ghcr.io/llm-d/charts/llm-d-async --version $ASYNC_VERSION \
    -f "$HERE/async.values.yaml" -n $NAMESPACE --wait --timeout 10m
  kubectl create clusterrole $NAMESPACE-metrics-reader --verb=get --non-resource-url=/metrics --dry-run=client -o yaml | kubectl apply -f -
  kubectl create clusterrolebinding $NAMESPACE-metrics-reader --clusterrole=$NAMESPACE-metrics-reader \
    --serviceaccount=$NAMESPACE:default --dry-run=client -o yaml | kubectl apply -f -
  kc wait --for=condition=Available deployment -l llm-d.ai/guide=async-multitenant --timeout=40m
  kc get pods,pvc,inferencepool -o wide ;;
router) router "$2" ;;
verify)
  kc get pods,pvc,inferencepool,inferenceobjectives
  kc get deploy llm-d-async -o yaml | grep -- --transport
  # 1) Batch Gateway: 세 줄짜리 작업 하나를 끝까지
  T=$(mktemp -d); pf_start
  gw_submit 3 "$T"
  for i in $(seq 120); do
    s=$(api localhost:$PF/v1/batches/$(cat "$T/batch_id") | jq -c '{status, request_counts}'); echo "$s"
    # request_counts 에도 "completed" 키가 있으므로 status 값만 본다(첫 실행은 이 때문에 validating 에서 빠져나왔다)
    case "$(jq -r .status <<<"$s")" in completed|failed|expired|cancelled) break ;; esac; sleep 10
  done
  oid=$(api localhost:$PF/v1/batches/$(cat "$T/batch_id") | jq -r .output_file_id)
  api localhost:$PF/v1/files/$oid/content | head -c 400; echo; pf_stop
  # 2) llm-d-async: 가이드 publish() 와 같은 작은 요청 하나
  now=$(date +%s)
  redis ZADD team-batch $((now+300)) "{\"internal\":{},\"request_kind\":\"plain\",\"data\":{\"id\":\"verify-$now\",\"created\":$now,\"deadline\":$((now+300)),\"payload\":{\"model\":\"$MODEL\",\"prompt\":\"summarize this\",\"max_tokens\":64},\"metadata\":{\"team\":\"batch\"}}}"
  sleep 20; redis LRANGE results-list 0 -1 | head -c 400; echo
  # 3) 두 경로의 요청이 어느 대역으로 분류됐는지
  epp_metrics | grep request_queue_duration_seconds_count ;;
experiment) experiment "$2" ;;
all)
  for a in alone batch-only gw-evict async-evict gw-noprotect gw-holdback; do
    echo "=== $a $(date +%H:%M:%S)"; experiment $a
  done
  python3 "$HERE/summarize.py" "$HERE"/results/{alone,batch-only,gw-evict,async-evict,gw-noprotect,gw-holdback} | tee "$HERE/results/summary.txt" ;;
summary) python3 "$HERE/summarize.py" "$HERE"/results/*/ ;;
teardown)
  helm uninstall llm-d-async batch-gateway $POOL_NAME -n $NAMESPACE || true
  kc delete -k "$HERE/modelserver" --wait=true || true
  kc delete -k "$HERE/redis" || true
  kc delete -k "$HERE/batch-store" || true
  kc delete -k "$MT/manifests/objectives" || true
  [ "${DELETE_NS:-0}" = 1 ] && kubectl delete namespace $NAMESPACE || true ;;
*) sed -n 2,8p "$0"; exit 1 ;;
esac
