"""16장 — fail-open 구간에서 클라이언트가 보낸 요청과 EPP 가 센 요청을 사건 시각 기준으로 겹쳐 그린다.

사용: python3 failopen.py <출력 png> <실행 이름...>
runs/<이름>/requests.csv(클라이언트)와 prom_epp_req_by_pod.json(파드별 llm_d_epp_request_total, 10초 스크레이프)을 쓴다.
EPP 쪽은 파드마다 창 시작 값을 0 으로 두고 늘어난 양을 더한다. 창 안에서 새로 생긴 시계열은 0 에서 시작한 것으로 보고 값이 줄면 카운터가 초기화된 것으로 본다.
"""
import csv, json, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
THEME = os.environ.get("COOKBOOK_THEME", os.path.join(HERE, "..", "theme.json"))
T0, T1 = -30, 100


def series(run):
    d = os.path.join(HERE, "runs", run)
    t_ev = float(open(os.path.join(d, "mark.txt")).read().split()[0])
    starts = sorted(float(r["start"]) - t_ev for r in csv.DictReader(open(os.path.join(d, "requests.csv"))))
    res = json.load(open(os.path.join(d, "prom_epp_req_by_pod.json")))["data"]["result"]
    grid = sorted({float(t) - t_ev for s in res for t, _ in s["values"] if T0 <= float(t) - t_ev <= T1})
    epp = [0.0] * len(grid)
    for s in res:
        pts = {float(t) - t_ev: float(v) for t, v in s["values"]}
        before = [v for t, v in pts.items() if t < T0]
        base = before[-1] if before else 0.0                    # 창 이전부터 있던 시계열은 그 값을 0 점으로
        last, acc = base, 0.0
        for i, t in enumerate(grid):
            v = pts.get(t, last)                                 # 스크레이프가 빈 곳은 앞 값을 잇는다
            acc += v if v < last else v - last                   # 값이 줄면 프로세스가 다시 떠 0 부터 센 것이다
            last = v
            epp[i] += acc
    client = [sum(1 for s in starts if T0 <= s <= t) for t in grid]
    return grid, client, epp


def main(out, runs):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    th = json.load(open(THEME)); c = th["color"]
    plt.rcParams["font.family"] = [th["font"]["figure"], th["font"]["figureFallback"]]
    fig, axes = plt.subplots(1, len(runs), figsize=(7.4, 3.0), dpi=220, sharey=True)
    for ax, run in zip(axes, runs):
        g, cl, ep = series(run)
        ax.plot(g, cl, "-", color="#" + c["gray"], lw=1.8, label="클라이언트가 보낸 요청")
        ax.step(g, ep, "-", where="post", color="#" + c["red"], lw=1.8, label="EPP 가 센 요청")
        ax.axvline(0, color="#" + c["caption"], lw=0.8, ls="--")
        ax.set_title(run, fontsize=9); ax.set_xlabel("사건 기준 시각 (s)")
        ax.grid(alpha=0.3); ax.spines[["top", "right"]].set_visible(False)
        gap = [cl[i] - ep[i] for i in range(len(g))]
        print(f"{run}: client {cl[-1]}  epp {ep[-1]:.0f}  max gap {max(gap):.0f}")
    axes[0].set_ylabel("누적 요청 수 (-30 s 부터)")
    h, l = axes[0].get_legend_handles_labels()
    fig.legend(h, l, loc="upper center", ncol=2, fontsize=7, frameon=False)
    fig.tight_layout(rect=(0, 0, 1, 0.9))
    os.makedirs(os.path.dirname(out), exist_ok=True)
    fig.savefig(out); print("figure ->", out)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2:])
