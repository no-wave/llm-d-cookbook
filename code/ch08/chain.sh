#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
export DURATION=600 TENANTS="tenant-a:premium-traffic:3,tenant-b:best-effort-traffic:3"
./run.sh tenants tenants-on
./run.sh metrics > tenants-on/epp_metrics.txt 2>/dev/null || true
./run.sh router off
sleep 60
./run.sh tenants tenants-off
./run.sh router on
./run.sh bench ladder-on
