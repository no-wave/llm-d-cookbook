"""부록 C: 장별 결과 파일(compare.out, goodput*.out)에서 효율 지표를 모아 표와 그림을 만든다.
사용: python3 code/appendix_c.py   (출력: code/appendix_c.out, figures/nb/apC_efficiency.png)
"""
import json, os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
THEME = os.environ.get("COOKBOOK_THEME", os.path.join(ROOT, "code", "theme.json"))
RATE = {1: 1.0, 2: 2.0, 3: 3.0, 4: 4.0, 5: 4.5, 6: 5.0, 7: 5.5, 8: 6.0, 9: 6.5, 10: 7.0, 11: 8.0, 12: 9.0}

# (표시 이름, 장, compare.out 의 실행 이름, goodput 파일, 모델)
CONFIGS = [
    ("vLLM + k8s Service", 4, "ch04", "H200x4 k8s Service", "goodput.out"),
    ("optimized-baseline", 5, "ch05", "H200x4 llm-d default", "goodput_default.out"),
    ("optimized-baseline 보정", 5, "ch05", "H200x4 llm-d calibrated", "goodput_calibrated.out"),
    ("정밀 접두사 라우팅", 6, "ch06", "H200x4 precise", "goodput_precise.out"),
    ("예측 지연 라우팅", 7, "ch07", "H200x4 predicted-latency", "goodput_predicted.out"),
    ("흐름 제어(게이트 99)", 8, "ch08", "H200x4 flow-control gate99", "goodput_ladder.out"),
    ("계층형 캐시 대조군(HBM)", 10, "ch10", "tiered router HBM only", "goodput_hbm-only.out"),
    ("CPU 오프로드(native)", 10, "ch10", "tiered native CPU", "goodput_native-cpu.out"),
    ("CPU 오프로드(LMCache)", 10, "ch10", "tiered LMCache", "goodput_lmcache-cpu.out"),
    ("토큰 인지 CPU 층", 11, "ch11", "H200x4 token-aware no pull", "goodput_nopull.out"),
    ("피어 간 KV 공유", 11, "ch11", "H200x4 token-aware + P2P", "goodput_p2p.out"),
    ("P/D 분리 2P1D", 12, "ch12", "H200x4 P/D 2P1D", "goodput_2p1d-calibrated.out"),
    ("P/D 분리 1P3D", 12, "ch12", "H200x4 P/D 1P3D", "goodput_1p3d-calibrated.out"),
    ("MoE TP4", 13, "ch13", "H200x4 TP4", "goodput_tp4.out"),
    ("MoE DP4/EP4", 13, "ch13", "H200x4 DP4/EP4", "goodput_ep4.out"),
]


def num(s):
    return None if s == "nan" else float(s)


def load_compare(ch, label):
    rows, cur = [], None
    for l in open(f"{ROOT}/code/{ch}/compare.out"):
        if l.startswith("#"):
            cur = l[1:].strip()
            continue
        p = l.split()
        if cur == label and p and p[0].isdigit() and int(p[0]) >= 1:
            rows.append(dict(rate=float(p[1]), qps=num(p[2]), otps=num(p[3]), t50=num(p[4]), t99=num(p[5]),
                             tp=num(p[6]), fail=int(p[7])))
    assert rows, (ch, label)
    return rows


def load_goodput(ch, f):
    best = (0.0, None)
    for l in open(f"{ROOT}/code/{ch}/{f}"):
        p = l.split()
        if p and p[0].isdigit() and int(p[0]) >= 1 and float(p[4]) > best[0]:
            best = (float(p[4]), RATE[int(p[0])])
    return best


def summarize():
    out = []
    for name, chap, ch, label, gf in CONFIGS:
        r = load_compare(ch, label)
        ok = [x for x in r if x["otps"] is not None]
        pk = max(ok, key=lambda x: x["otps"]) if ok else None
        slo = next((x["rate"] for x in r if x["t50"] is None or x["t50"] > 2000 or (x["tp"] or 0) > 100), None)
        at = {x["rate"]: x for x in r}
        g, gr = load_goodput(ch, gf)
        out.append(dict(name=name, chap=chap, peak_tok=pk["otps"] if pk else None, peak_at=pk["rate"] if pk else None,
                        peak_qps=max((x["qps"] for x in ok), default=None), slo_break=slo,
                        r3=at.get(3.0), r5=at.get(5.0), goodput=g, goodput_at=gr))
    return out


def fmt_lat(x):
    if not x or x["t50"] is None:
        return "-"
    return f"{x['t50']:.0f} / {x['tp']:.1f}"


def main():
    rows = summarize()
    lines = ["# 효율 요약 (Qwen3-32B-FP8 은 4~12장, Qwen3-30B-A3B 는 13장)",
             f"{'config':<26}{'ch':>3}{'peak_tok/s':>11}{'@QPS':>6}{'peak_req/s':>11}"
             f"{'3QPS ttft/tpot':>17}{'5QPS ttft/tpot':>17}{'goodput':>8}{'@QPS':>6}{'SLO_break':>10}"]
    for r in rows:
        pt = f"{r['peak_tok']:.0f}" if r["peak_tok"] else "-"
        pq = f"{r['peak_qps']:.2f}" if r["peak_qps"] else "-"
        lines.append(f"{r['name']:<26}{r['chap']:>3}{pt:>11}{str(r['peak_at']):>6}{pq:>11}"
                     f"{fmt_lat(r['r3']):>17}{fmt_lat(r['r5']):>17}{r['goodput']:>8.2f}{str(r['goodput_at']):>6}"
                     f"{str(r['slo_break']):>10}")
    open(f"{ROOT}/code/appendix_c.out", "w").write("\n".join(lines) + "\n")
    print("\n".join(lines))
    plot([r for r in rows if r["chap"] <= 12 and r["peak_tok"] and r["peak_tok"] > 1000])


def plot(rows):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    t = json.load(open(THEME))
    c = t["color"]
    plt.rcParams["font.family"] = [t["font"]["figure"], t["font"]["figureFallback"]]
    gray, red = "#" + c["gray"], "#" + c["red"]
    names = [r["name"] for r in rows][::-1]
    cols = [gray if r["chap"] == 4 else red for r in rows][::-1]
    base = rows[0]
    fig, (a1, a2) = plt.subplots(1, 2, figsize=(7.4, 3.6), dpi=220, sharey=True)
    a1.barh(names, [r["peak_tok"] for r in rows][::-1], color=cols)
    a1.axvline(base["peak_tok"], color=gray, lw=0.8, ls="--")
    a1.set_xlabel("최대 출력 토큰/s")
    a2.barh(names, [r["goodput"] for r in rows][::-1], color=cols)
    a2.axvline(base["goodput"], color=gray, lw=0.8, ls="--")
    a2.set_xlabel("굿풋 최고치 (req/s)")
    for a in (a1, a2):
        a.grid(axis="x", alpha=0.3)
        a.spines[["top", "right"]].set_visible(False)
        a.tick_params(axis="y", labelsize=7)
    fig.tight_layout()
    out = f"{ROOT}/figures/nb/apC_efficiency.png"
    fig.savefig(out)
    print("figure ->", out)


if __name__ == "__main__":
    main()
