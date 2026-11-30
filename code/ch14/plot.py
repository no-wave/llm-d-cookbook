"""14장 — 레플리카 수 시계열과 요청별 TTFT 를 한 그림에 그린다.

사용: MPLBACKEND=Agg python3 plot.py <실험 폴더> <출력.png>
실험 폴더에는 run.sh experiment 가 남긴 replicas.csv, requests.csv, stages.csv 가 있어야 한다.
"""
import csv, os, sys
import matplotlib.pyplot as plt

d, out = sys.argv[1], sys.argv[2]
rd = lambda f: list(csv.DictReader(open(os.path.join(d, f))))
reps, reqs, stages = rd("replicas.csv"), rd("requests.csv"), rd("stages.csv")
t0 = float(stages[0]["start"])

# ── 위: 원하는 레플리카·Ready 레플리카·진행 중 요청
fig, (a1, a2) = plt.subplots(2, 1, figsize=(9, 5.6), sharex=True)
t = [(float(x["ts"]) - t0) / 60 for x in reps]
a1.step(t, [int(x["desired"] or 0) for x in reps], where="post", label="HPA desired", color="#E32C24")
a1.step(t, [int(x["ready"] or 0) for x in reps], where="post", label="Ready", color="#1C1C1A")
a1.set_ylabel("replicas"); a1.set_ylim(0, 4.6); a1.legend(loc="upper left", frameon=False)
b1 = a1.twinx()
b1.plot(t, [float(x["inflight"] or 0) for x in reps], color="#9A9A96", lw=1)
b1.set_ylabel("EPP in-flight", color="#575753")

# ── 아래: 요청 시작 시각별 TTFT(로그 축), 실패는 위쪽 띠에 표시
ok = [x for x in reqs if x["status"] == "ok" and x["ttft_ms"]]
a2.scatter([(float(x["start"]) - t0) / 60 for x in ok], [float(x["ttft_ms"]) / 1e3 for x in ok], s=3, color="#1C1C1A")
bad = [x for x in reqs if x["status"] != "ok"]
if bad:
    a2.scatter([(float(x["start"]) - t0) / 60 for x in bad], [300] * len(bad), s=6, marker="x", color="#E32C24", label="failed")
    a2.legend(loc="upper left", frameon=False)
a2.axhline(2.0, ls="--", lw=0.8, color="#E32C24")            # TTFT SLO 2초(4장)
a2.set_yscale("log"); a2.set_ylabel("TTFT (s)"); a2.set_xlabel("minutes from load start")
for s in stages[1:]:
    for a in (a1, a2):
        a.axvline((float(s["start"]) - t0) / 60, color="#C9C9C9", lw=0.8)
fig.tight_layout(); fig.savefig(out, dpi=200)
print(out)
