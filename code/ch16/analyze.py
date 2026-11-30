"""16장 — runs/<이름> 의 파드 시각표와 요청 결과를 사건 시각 기준으로 정리한다(표준 라이브러리만).

사용: python3 analyze.py <실행 이름...>
pods_timeline.txt 에서 파드마다 처음 보인 때(first), Ready 가 된 때(ready), Ready 가 풀린 때(unready)와 다시 Ready 가
된 때(back), Terminating 이 붙은 때(term), 사라진 때(gone)를 뽑고
requests.csv 에서 사건 전후 진행 중 요청 수와 결과별 개수를 센다. 시각은 모두 mark.txt 의 사건 시각이 0 이다.
"""
import csv, os, sys
from collections import Counter

HERE = os.path.dirname(os.path.abspath(__file__))


def short(name):                      # optimized-baseline-nvidia-gpu-vllm-decode-95dd7c445-7wfq2 → decode-7wfq2
    for k in ("decode", "epp", "proxy"):
        if f"-{k}" in name:
            return f"{k}-{name.rsplit('-', 1)[1]}"
    return name


def timeline(run):
    d = os.path.join(HERE, "runs", run)
    mark = [l.split() for l in open(os.path.join(d, "mark.txt"))]
    t_ev, t_done = float(mark[0][0]), float(mark[-1][0])
    pods, state = {}, {}
    for line in open(os.path.join(d, "pods_timeline.txt")):
        f = line.split()
        if len(f) < 4:
            continue
        t, name, ready = float(f[0]) - t_ev, f[1], f[3]
        dele = f[4] if len(f) > 4 else "<none>"
        p = pods.setdefault(name, dict(first=t, last=t, ready=None, unready=None, back=None, term=None))
        p["last"] = t
        ok = ready != "<none>" and all(x == "true" for x in ready.split(","))
        was = state.get(name)
        if was is not None and ok != was:                  # 준비 상태가 바뀐 시각만 남긴다
            if ok and p["unready"] is None and p["ready"] is None:
                p["ready"] = t
            elif not ok and p["unready"] is None:
                p["unready"] = t
            elif ok and p["unready"] is not None and p["back"] is None:
                p["back"] = t
        state[name] = ok
        if dele != "<none>" and p["term"] is None:
            p["term"] = t
    return t_ev, t_done - t_ev, pods


def requests(run, t_ev):
    rows = list(csv.DictReader(open(os.path.join(HERE, "runs", run, "requests.csv"))))
    for r in rows:
        r["s"], r["e"] = float(r["start"]) - t_ev, float(r["end"]) - t_ev
    return rows


def report(run):
    t_ev, dur, pods = timeline(run)
    rows = requests(run, t_ev)
    ok = [r for r in rows if r["status"] == "ok"]
    e2e = sorted(r["e"] - r["s"] for r in ok)
    inflight = sum(1 for r in rows if r["s"] <= 0 < r["e"])
    print(f"== {run}  event {dur:.0f}s  e2e p50 {e2e[len(e2e)//2]:.1f}s  in-flight@0 {inflight}")
    print(f"   {'pod':<13}{'first':>7}{'ready':>7}{'unready':>8}{'back':>6}{'term':>6}{'gone':>6}")
    span = max(p["last"] for p in pods.values())
    f = lambda v: "-" if v is None else f"{v:+.0f}"
    for name, p in sorted(pods.items(), key=lambda kv: kv[1]["first"]):
        first = p["first"] if p["first"] > -100 else None
        gone = p["last"] if p["last"] < span - 3 and p["last"] > -100 else None
        marks = [v for v in (first, p["ready"], p["unready"], p["back"], p["term"], gone) if v is not None]
        if not marks or max(marks) < -60:
            continue                                     # 사건 무렵에 아무 일도 없던 파드는 뺀다
        print(f"   {short(name):<13}{f(first):>7}{f(p['ready']):>7}{f(p['unready']):>8}{f(p['back']):>6}"
              f"{f(p['term']):>6}{f(gone):>6}")
    bad = Counter(r["status"] for r in rows if r["status"] != "ok")
    print("   non-ok:", dict(bad) or "none")


if __name__ == "__main__":
    for run in sys.argv[1:]:
        report(run)
