"""Prism 공개 run 과 우리 실측(BR v0.2)을 같은 표와 그래프로 비교한다.

사용: python3 compare.py --out figures/nb/ch05_knee.png  이름=경로 [이름=경로 ...]
경로는 Prism 번들(.json) 또는 BR v0.2 stage 파일이 든 results 폴더다.
"""
import argparse, glob, json, os, re
import yaml

THEME = os.environ.get("COOKBOOK_THEME", os.path.join(os.path.dirname(os.path.abspath(__file__)), "theme.json"))


# ── 단계별 지표 한 줄
def row(stage, report):
    load = report["scenario"]["load"]["standardized"]
    agg = report["results"]["request_performance"]["aggregate"]
    lat, thr, req = agg.get("latency", {}), agg.get("throughput", {}), agg.get("requests", {})
    nan = float("nan")
    g = lambda d, k, q: (d.get(k) or {}).get(q, nan)          # 모든 요청이 실패한 단계에는 지표가 없다
    return dict(stage=stage, rate=load.get("rate_qps"), qps=g(thr, "request_rate", "mean"),
                otps=g(thr, "output_token_rate", "mean"),
                ttft50=g(lat, "time_to_first_token", "p50") * 1e3, ttft99=g(lat, "time_to_first_token", "p99") * 1e3,
                tpot50=g(lat, "time_per_output_token", "p50") * 1e3, fail=req.get("failures", 0))


# ── Prism 번들 또는 results 폴더 읽기 (요약 단계 -1 은 뺀다)
def load(path):
    rows = []
    if path.endswith(".json"):
        for e in json.load(open(path))["entries"]:
            m = re.search(r"stage_(\d+)", e["filename"])
            if m:
                rows.append(row(int(m.group(1)), e["raw_report"]))
    else:
        for f in glob.glob(os.path.join(path, "benchmark_report_v0.2,_stage_*.yaml")):
            rows.append(row(int(re.search(r"stage_(\d+)", f).group(1)), yaml.safe_load(open(f))))
    return sorted(rows, key=lambda r: r["stage"])


def table(name, rows):
    print(f"# {name}")
    print(f"{'stage':>5} {'rate':>5} {'qps':>6} {'out_tok/s':>9} {'ttft50':>8} {'ttft99':>8} {'tpot50':>7} {'fail':>4}")
    for r in rows:
        print(f"{r['stage']:>5} {str(r['rate']):>5} {r['qps']:>6.2f} {r['otps']:>9.0f} {r['ttft50']:>8.0f} "
              f"{r['ttft99']:>8.0f} {r['tpot50']:>7.1f} {str(r['fail']):>4}")
    print()


# ── 무릎 그래프: 목표 QPS 대 TTFT p50(로그), 출력 토큰 처리량
def plot(series, out):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    t = json.load(open(THEME))
    c = t["color"]
    plt.rcParams["font.family"] = [t["font"]["figure"], t["font"]["figureFallback"]]
    palette = ["#" + c["gray"], "#" + c["red"], "#" + c["caption"], "#" + c["ink"]]
    styles = ["-", "-", "--", "--"]
    fig, (a1, a2) = plt.subplots(1, 2, figsize=(7.4, 3.0), dpi=220)
    for i, (name, rows) in enumerate(series):
        rows = [r for r in rows if r["stage"] >= 1]          # 0 단계는 예열
        x = [r["rate"] for r in rows]
        a1.plot(x, [r["ttft50"] for r in rows], styles[i % 4], color=palette[i % 4], marker="o", ms=3, lw=1.6, label=name)
        a2.plot(x, [r["otps"] for r in rows], styles[i % 4], color=palette[i % 4], marker="o", ms=3, lw=1.6, label=name)
    a1.set_yscale("log"); a1.set_xlabel("목표 QPS"); a1.set_ylabel("TTFT p50 (ms)")
    a2.set_xlabel("목표 QPS"); a2.set_ylabel("출력 토큰/s")
    for a in (a1, a2):
        a.grid(alpha=0.3); a.spines[["top", "right"]].set_visible(False)
    h, l = a1.get_legend_handles_labels()                    # 범례는 곡선을 가리지 않게 그림 위에 한 줄로
    fig.legend(h, l, loc="upper center", ncol=len(series), fontsize=7, frameon=False)
    fig.tight_layout(rect=(0, 0, 1, 0.9))
    os.makedirs(os.path.dirname(out), exist_ok=True)
    fig.savefig(out)
    print("figure ->", out)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--out")
    ap.add_argument("runs", nargs="+")
    a = ap.parse_args()
    series = []
    for spec in a.runs:
        name, path = spec.split("=", 1)
        rows = load(path)
        table(name, rows)
        series.append((name, rows))
    if a.out:
        plot(series, a.out)
