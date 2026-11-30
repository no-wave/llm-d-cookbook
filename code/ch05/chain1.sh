#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
while kubectl get pods -n llm-d-std-k8s --no-headers 2>/dev/null | grep -q .; do sleep 10; done
nvidia-smi --query-gpu=index,memory.used --format=csv,noheader
./run.sh deploy
./run.sh calibrate
