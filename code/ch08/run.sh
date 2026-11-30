#!/usr/bin/env bash
# 8장 — flow-control: optimized-baseline 모델 서버 + 흐름 제어를 켠 라우터.
# 사용: run.sh [deploy|router on|router off|objectives|tenants <이름>|bench <이름>|teardown]
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
export PATH=~/.local/bin:$PATH
export REPO_ROOT=$HERE/../../vendor/llm-d GUIDE_NAME=flow-control NAMESPACE=llm-d-flow-control
source "$REPO_ROOT/guides/env.sh"
MODEL=Qwen/Qwen3-32B-FP8
MAXC=${MAXC:-99}            # tuning_wizard.py 로 구한 레플리카당 값(가이드 기본 132)

router() {   # on: 가이드 값(maxConcurrency 만 바꿈) / off: 같은 점수기에서 흐름 제어만 뺀 값
  local v="$HERE/router-$1.values.yaml" g="$REPO_ROOT/guides/$GUIDE_NAME/router/$GUIDE_NAME.values.yaml"
  if [ "$1" = on ]; then
    sed "s/maxConcurrency: 132/maxConcurrency: $MAXC/" "$g" > "$v"
    # EVICT=1: 높은 대역이 막히면 이미 보낸 음수 우선순위 요청을 끊어 자리를 되찾는다(진행 중 퇴출)
    [ "${EVICT:-0}" = 1 ] && sed -i 's/^        flowControl:$/        flowControl:\n          enableEviction: true/' "$v"
  else
    yq '.router.epp.pluginsCustomConfig."custom-plugins.yaml" |= (from_yaml | del(.featureGates) | del(.flowControl)
        | .plugins |= map(select(.type | test("fairness|ordering|detector") | not)) | to_yaml)' "$g" > "$v"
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
  router on
  kubectl kustomize "$HERE/modelserver" | sed "s/optimized-baseline/$GUIDE_NAME/g" | kubectl apply -n $NAMESPACE -f -
  kubectl wait --for=condition=Available deployment -l llm-d.ai/guide=$GUIDE_NAME -n $NAMESPACE --timeout=40m
  kubectl get pods,inferencepool -n $NAMESPACE -o wide
  # 라우터 /metrics 를 읽을 권한(가이드 검증 절차와 같다)
  kubectl create clusterrole $GUIDE_NAME-metrics-reader --verb=get --non-resource-url=/metrics --dry-run=client -o yaml | kubectl apply -f -
  kubectl create clusterrolebinding $GUIDE_NAME-metrics-reader --clusterrole=$GUIDE_NAME-metrics-reader \
    --serviceaccount=$NAMESPACE:default --dry-run=client -o yaml | kubectl apply -f - ;;
router) router "$2" ;;
objectives)
  kubectl apply -n $NAMESPACE -f "$REPO_ROOT/guides/$GUIDE_NAME/objectives.yaml"
  kubectl get inferenceobjectives -n $NAMESPACE ;;
metrics)   # EPP 흐름 제어 지표
  kubectl run fc-metrics --rm -i --restart=Never --image=$CURL_TEST_IMAGE -n $NAMESPACE --env="G=$GUIDE_NAME" -- \
    /bin/sh -c 'T=$(cat /var/run/secrets/kubernetes.io/serviceaccount/token); curl -s -H "Authorization: Bearer $T" http://$G-epp:9090/metrics' \
    | grep -E '^llm_d_epp_flow_control_(pool_saturation|request_queue_duration_seconds_(count|sum)|queue_size|request_rejected|dispatch)' || true ;;
tenants)   # 두 테넌트 부하 — 결과는 $2/ 아래
  URL=http://$(kubectl get service $GUIDE_NAME-epp -n $NAMESPACE -o jsonpath='{.spec.clusterIP}'):80
  python3 "$HERE/mt_load.py" "$URL" $MODEL "$HERE/$2" ;;
bench)
  "$HERE/../bench/bench.sh" "$HERE/$2" "http://$GUIDE_NAME-epp.$NAMESPACE.svc.cluster.local:80" $MODEL ;;
teardown)
  kubectl kustomize "$HERE/modelserver" | sed "s/optimized-baseline/$GUIDE_NAME/g" | kubectl delete -n $NAMESPACE -f - --wait=true ;;
esac
