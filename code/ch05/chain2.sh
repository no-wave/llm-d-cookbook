#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
snap() {   # vLLM 누적 지표 스냅숏
  for p in $(kubectl get pods -n llm-d-optimized-baseline -l llm-d.ai/role=decode -o name); do
    echo "# $p"; kubectl exec -n llm-d-optimized-baseline $p -- sh -c 'curl -s localhost:8000/metrics' |
      grep -E '^vllm:(num_preemptions_total|prefix_cache_(hits|queries)_total|request_success_total.*length)'
  done > "$1"
}
snap metrics_0.txt
./run.sh bench default
snap metrics_default.txt
./run.sh bench calibrated 13143
snap metrics_calibrated.txt
