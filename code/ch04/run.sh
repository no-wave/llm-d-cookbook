#!/usr/bin/env bash
# 4장 기준선 — vLLM(Qwen3-32B-FP8, TP2 × 2) 앞에 일반 k8s Service 만 두고 h100_knee_ladder 를 건다.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
export PATH=~/.local/bin:$PATH NAMESPACE=llm-d-std-k8s

# ── 배포
kubectl create namespace $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic llm-d-hf-token --from-literal=HF_TOKEN= -n $NAMESPACE \
  --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -n $NAMESPACE -k "$HERE/standard-k8s"
kubectl rollout status -n $NAMESPACE deploy/std-optimized-baseline-nvidia-gpu-vllm-decode --timeout=40m
kubectl get pods -n $NAMESPACE -o wide

# ── 스모크 요청
kubectl run curl-test -n $NAMESPACE --rm -i --restart=Never --image=cfmanteiga/alpine-bash-curl-jq:latest -- \
  bash -c 'curl -s http://std-k8s-service:8000/v1/completions -H "Content-Type: application/json" \
    -d "{\"model\":\"Qwen/Qwen3-32B-FP8\",\"prompt\":\"Kubernetes is\",\"max_tokens\":24}" | jq -c "{model,choices:[.choices[0].text],usage}"'

# ── 벤치
"$HERE/../bench/bench.sh" "$HERE" "http://std-k8s-service.$NAMESPACE.svc.cluster.local:8000" Qwen/Qwen3-32B-FP8

# ── 정리 (GPU 반납)
[ "${KEEP:-0}" = 1 ] || kubectl delete -n $NAMESPACE -k "$HERE/standard-k8s" --wait=true
