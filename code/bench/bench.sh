#!/usr/bin/env bash
# 책 공용 벤치 — llm-d-benchmark(run-only)로 h100_knee_ladder 워크로드를 엔드포인트에 건다.
# 사용: bench.sh <장 폴더> <엔드포인트 URL> <모델> [워크로드 파일]
set -euo pipefail
CH=$1 URL=$2 MODEL=$3
export PATH=~/.local/bin:$PATH
WL=${4:-$(cd "$(dirname "$0")" && pwd)/${WORKLOAD:-h100_knee_ladder.yaml.in}}
# 단계 시간 합(+ 단계 사이 30초)의 2배가 하네스 시한을 넘으면 돌리지 않는다 — 12장 2P1D 첫 실행이 시한 7200초에 걸려 보고서를 잃었다.
NEED=$(grep -oE 'duration: *[0-9]+' "$WL" | awk '{s+=$2+30} END{print s*2}')
[ "$NEED" -le "${WAIT_TIMEOUT:-14400}" ] || { echo "workload needs ~${NEED}s > WAIT_TIMEOUT=${WAIT_TIMEOUT:-14400}" >&2; exit 1; }
BOOK=$(cd "$(dirname "$0")/../.." && pwd)
cd "$BOOK/vendor/llm-d-benchmark"
WS="$CH/ws-$(date +%Y%m%d-%H%M%S)"
.venv/bin/llmdbenchmark --spec guides/optimized-baseline --workspace "$WS" --base-dir . run \
  -p llm-d-bench -U "$URL" -m "$MODEL" -l inference-perf --workload-file-path "$WL" \
  --wait-timeout ${WAIT_TIMEOUT:-14400}
mkdir -p "$CH/results"
R=$(find "$WS" -type d -path '*results/inference-perf-*' | head -1)
# 하네스 안의 변환기는 shared_prefix 키(num_unique_system_prompts)를 못 읽어 v0.2 를 못 만든다.
# 원시 단계 결과를 풀어 같은 뜻의 키(num_groups, num_prompts_per_group)를 더한 뒤 여기서 변환한다.
if ! ls "$R"/benchmark_report_v0.2,_stage_*.yaml >/dev/null 2>&1; then
  mkdir -p "$R/raw" && tar --zstd -xf "$R/workspace.tar.zst" -C "$R/raw" --exclude per_request_lifecycle_metrics.json
  yq -i '.data.shared_prefix.num_groups = .data.shared_prefix.num_unique_system_prompts |
         .data.shared_prefix.num_prompts_per_group = .data.shared_prefix.num_users_per_system_prompt' "$R/raw/config.yaml"
  for f in "$R"/raw/stage_*_lifecycle_metrics.json; do
    b=$(basename "$f")
    (cd "$R/raw" && "$BOOK/vendor/llm-d-benchmark/.venv/bin/benchmark-report" -w inference-perf -b 0.2 -f "$b" \
       "../benchmark_report_v0.2,_${b}.yaml" 2>/dev/null)
  done
fi
cp "$R"/benchmark_report_v0.2,_stage_*.yaml "$R"/run_metadata.yaml "$CH/results/"
echo "results -> $CH/results ($(ls "$CH/results" | wc -l) files)"
