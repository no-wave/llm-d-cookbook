"""단계별 굿풋 — TTFT 와 TPOT 상한을 모두 지킨 요청의 초당 개수.

처리량과 같은 분모(단계의 첫 요청 시작부터 마지막 요청 종료까지, BR v0.2 의 duration)로 나눈다.
CSV 와 같은 폴더에 benchmark_report_v0.2,_stage_N_*.yaml 이 있어야 한다.

사용: python3 goodput.py <per_request.csv> [ttft_ms tpot_ms]
"""
import csv, os, re, sys
from collections import defaultdict

path = sys.argv[1]
TTFT, TPOT = (float(sys.argv[2]), float(sys.argv[3])) if len(sys.argv) > 3 else (2000.0, 100.0)
st = defaultdict(lambda: dict(n=0, ok=0, fail=0, t0=1e18, t1=0))
for r in csv.DictReader(open(path)):
    s = st[int(r["stage"])]; t = float(r["start"])
    s["n"] += 1; s["t0"] = min(s["t0"], t); s["t1"] = max(s["t1"], t)
    if r["error"]:
        s["fail"] += 1
    elif r["ttft_ms"] and r["tpot_ms"] and float(r["ttft_ms"]) <= TTFT and float(r["tpot_ms"]) <= TPOT:
        # 토큰이 하나뿐인 응답은 TPOT 을 잴 수 없으므로 상한을 지키지 못한 것으로 센다
        s["ok"] += 1


def wall(stage):
    """단계 전체 길이(초). 처리량(request_rate)과 같은 구간이다."""
    f = os.path.join(os.path.dirname(path), f"benchmark_report_v0.2,_stage_{stage}_lifecycle_metrics.json.yaml")
    m = re.search(r"duration: PT(?:(\d+)H)?(?:(\d+)M)?([\d.]+)S", open(f).read())
    return int(m.group(1) or 0) * 3600 + int(m.group(2) or 0) * 60 + float(m.group(3))


print(f"SLO: TTFT <= {TTFT:.0f} ms, TPOT <= {TPOT:.0f} ms")
print(f"{'stage':>5} {'reqs':>5} {'fail':>5} {'met%':>6} {'goodput':>8}")
for k in sorted(st):
    s = st[k]; dur = wall(k)        # 처리량과 같은 구간으로 나눈다
    print(f"{k:>5} {s['n']:>5} {s['fail']:>5} {100*s['ok']/s['n']:>5.1f}% {s['ok']/dur:>8.2f}")
