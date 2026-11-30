#!/usr/bin/env bash
# 9장 — agentic-api(Responses API 상태 저장)를 이미 떠 있는 라우터(기본: 8장 flow-control) 앞에 얹는다.
# 사용: agentic.sh [deploy|verify|teardown]
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
export PATH=~/.local/bin:$PATH
export REPO_ROOT=$HERE/../../vendor/llm-d GUIDE=agentic-api
export NAMESPACE=${NAMESPACE:-llm-d-flow-control} ROUTER=${ROUTER:-flow-control}
export LLM_API_BASE=$ROUTER-epp.$NAMESPACE.svc.cluster.local:80
case "${1:-deploy}" in
deploy)
  # 비밀번호는 여기서 만들어 Secret 에만 둔다(파일에 남기지 않는다)
  if ! kubectl get secret agentic-api-postgres -n $NAMESPACE >/dev/null 2>&1; then
    PGPASS=$(openssl rand -hex 16)
    kubectl create secret generic agentic-api-postgres -n $NAMESPACE \
      --from-literal=password="$PGPASS" \
      --from-literal=database-url="postgres://postgres:$PGPASS@agentic-api-postgres:5432/agentic_api"
  fi
  kubectl apply -n $NAMESPACE -f "$REPO_ROOT/guides/$GUIDE/manifests/postgres.yaml"
  kubectl rollout status -n $NAMESPACE deployment/agentic-api-postgres --timeout=300s
  kubectl kustomize "$REPO_ROOT/guides/$GUIDE/manifests/base" | envsubst '${LLM_API_BASE}' | kubectl apply -n $NAMESPACE -f -
  kubectl rollout status -n $NAMESPACE deployment/agentic-api --timeout=300s
  kubectl get pods -n $NAMESPACE -l 'app in (agentic-api,agentic-api-postgres)' -o wide 2>/dev/null || kubectl get pods -n $NAMESPACE ;;
verify)
  kubectl port-forward --address 127.0.0.1 -n $NAMESPACE svc/agentic-api 9000:9000 >/dev/null 2>&1 &
  PF=$!; sleep 3
  python3 "$REPO_ROOT/guides/$GUIDE/verify.py" --base-url http://127.0.0.1:9000 || rc=$?
  kill $PF; exit ${rc:-0} ;;
teardown)
  kubectl kustomize "$REPO_ROOT/guides/$GUIDE/manifests/base" | envsubst '${LLM_API_BASE}' | kubectl delete -n $NAMESPACE -f - --ignore-not-found
  kubectl delete -n $NAMESPACE -f "$REPO_ROOT/guides/$GUIDE/manifests/postgres.yaml" --ignore-not-found
  kubectl delete secret agentic-api-postgres -n $NAMESPACE --ignore-not-found ;;
esac
