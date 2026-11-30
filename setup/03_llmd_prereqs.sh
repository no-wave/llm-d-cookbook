#!/usr/bin/env bash
# llm-d 공통 준비 — 저장소 고정, GAIE CRD, 공용 모델 캐시, 벤치마크 도구.
set -euo pipefail
BOOK=$(cd "$(dirname "$0")/.." && pwd); export PATH=~/.local/bin:$PATH
MODEL_CACHE="${MODEL_CACHE:-/var/lib/llm-d-cookbook/model-cache}"   # 00_host_sudo.sh 가 만든다
mkdir -p $BOOK/vendor && cd $BOOK/vendor
[ -d llm-d ] || git clone -b release-1.0 https://github.com/llm-d/llm-d.git
git -C llm-d checkout -q e7732dc910d4becb731f73c6a4ed6e4c582221db
[ -d llm-d-benchmark ] || git clone https://github.com/llm-d/llm-d-benchmark.git
git -C llm-d-benchmark checkout -q d716a9f
[ -d llm-d-router ] || git clone https://github.com/llm-d/llm-d-router.git
git -C llm-d-router checkout -q b9393d1
source llm-d/guides/env.sh
kubectl apply -f https://github.com/kubernetes-sigs/gateway-api-inference-extension/${GAIE_URL}/v1-manifests.yaml
# llm-d-router 의 CRD(InferenceObjective·InferenceModelRewrite) — 8장 흐름 제어부터 쓴다. 고정 소스(v1.0.0)에서 적용한다
kubectl apply -f $BOOK/vendor/llm-d-router/config/crd/bases/llm-d.ai_inferenceobjectives.yaml \
              -f $BOOK/vendor/llm-d-router/config/crd/bases/llm-d.ai_inferencemodelrewrites.yaml
# 모델 캐시 — 모든 장이 hostPath 로 공유한다
# (hostPath 는 code/components/host-model-cache 와 code/ch12/2p1d 에 적혀 있다. 경로를 바꾸면 두 곳도 고친다)
for m in Qwen/Qwen3-0.6B Qwen/Qwen3-32B-FP8 Qwen/Qwen3-30B-A3B-Instruct-2507; do
  HF_HOME=$MODEL_CACHE hf download $m --exclude "original/*" >/dev/null && echo "$m ok"; done
HF_HOME=$MODEL_CACHE hf download Qwen/Qwen3-32B config.json >/dev/null   # 1장 계산용 설정 파일만
# 벤치마크 — 설치 스크립트는 sudo apt-get update 를 부르므로 uv 로 직접 깐다
cd llm-d-benchmark && uv venv -q -p 3.14 .venv && VIRTUAL_ENV=$PWD/.venv uv pip install -q -e . -e benchmark-report
.venv/bin/llmdbenchmark --version
# 벤치 PVC — k3s local-path 는 RWX 를 못 만든다. 단일 노드이므로 RWO 로 미리 만든다
kubectl create namespace llm-d-bench --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -n llm-d-bench -f - <<'Y'
apiVersion: v1
kind: PersistentVolumeClaim
metadata: {name: workload-pvc}
spec: {accessModes: [ReadWriteOnce], storageClassName: local-path, resources: {requests: {storage: 200Gi}}}
Y
