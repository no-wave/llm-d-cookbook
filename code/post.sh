#!/usr/bin/env bash
# 벤치 후처리 — 결과 폴더 하나에서 요청별 CSV 와 굿풋 표를 만든다.
# 사용: post.sh <장 폴더> <갈래 이름>     예: post.sh ch12 2p1d-calibrated  →  ch12/goodput_2p1d-calibrated.out
# 원시 workspace.tar.zst 는 크므로 세션 임시 폴더에 푼다(SCRATCH 로 바꿀 수 있다).
set -euo pipefail
cd "$(dirname "$0")"
CH=$1 NAME=$2
SCRATCH=${SCRATCH:-${TMPDIR:-/tmp}}
W=$(find "$CH/$NAME" -name workspace.tar.zst -path '*/user-*' | sort | tail -1)   # 가장 늦은 실행
[ -n "$W" ] || { echo "no workspace.tar.zst under $CH/$NAME" >&2; exit 1; }
X="$SCRATCH/raw-$CH-$NAME"; rm -rf "$X"; mkdir -p "$X"
tar --zstd -xf "$W" -C "$X"
python3 bench/per_request.py "$X" "$X/per_request.csv"
python3 goodput.py "$X/per_request.csv" | tee "$CH/goodput_$NAME.out"
