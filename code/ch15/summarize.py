"""15장 — 실험 팔(arm)별 요약(표준 라이브러리만).

각 팔 폴더에는 run.sh experiment 가 남긴 다음 파일이 있다.
  interactive/requests.csv  8장 mt_load.py 의 요청별 기록(tenant,start,ttft_ms,e2e_s,chunks,status)
  vllm.tsv                  5초 간격 표본: ts pod running waiting kv_usage gen_tokens_total
  batch.tsv                 표본: ts done failed (게이트웨이는 request_counts, 비동기는 결과 목록 길이)
  epp_before.txt / epp_after.txt   EPP /metrics 의 흐름 제어 줄
사용: python3 summarize.py <팔 폴더>...
"""
import csv, os, re, sys


def pct(v, p):
    v = sorted(v); return v[min(len(v) - 1, int(p / 100 * len(v)))] if v else float("nan")


def revocations(path):                    # llm_d_epp_flow_control_revocations_total 합
    if not os.path.exists(path):
        return 0.0
    return sum(float(l.rsplit(" ", 1)[1]) for l in open(path)
               if l.startswith("llm_d_epp_flow_control_revocations_total"))


print(f"{'arm':<14} {'i_ok':>5} {'ttft50':>7} {'ttft90':>7} {'ttft99':>7} {'tpot50':>7} {'tpot90':>7} "
      f"{'run/pod':>7} {'tok/s':>7} {'b_tok/s':>7} {'b_done':>6} {'evict':>6}")
for d in sys.argv[1:]:
    # ── 대화형 요청: TTFT 와 TPOT(첫 청크 뒤 청크당 시간)
    p = os.path.join(d, "interactive", "requests.csv")
    rows = list(csv.DictReader(open(p))) if os.path.exists(p) else []
    ok = [r for r in rows if r["status"] == "ok" and r["ttft_ms"]]
    ttft = [float(r["ttft_ms"]) for r in ok]
    tpot = [(float(r["e2e_s"]) - float(r["ttft_ms"]) / 1e3) / (int(r["chunks"]) - 1) * 1e3
            for r in ok if int(r["chunks"]) > 1]
    if rows:
        t0 = min(float(r["start"]) for r in rows); t1 = max(float(r["start"]) for r in rows)
    else:                                  # 대화형 없는 팔(batch-only)은 표본 전체 구간
        ts = [float(l.split()[0]) for l in open(os.path.join(d, "vllm.tsv"))]
        t0, t1 = min(ts) + 60, max(ts)
    win = max(t1 - t0, 1.0)
    i_tok = sum(int(r["chunks"]) for r in rows if t0 <= float(r["start"]) <= t1)  # 청크 하나가 토큰 하나
    # ── vLLM 표본: 구간 안의 평균 동시 실행 수와 생성 토큰 카운터 증가분
    run, gen = {}, {}
    for l in open(os.path.join(d, "vllm.tsv")):
        ts, pod, running, waiting, kv, g = l.split()
        if t0 <= float(ts) <= t1:
            run.setdefault(pod, []).append(float(running))
            gen.setdefault(pod, []).append(float(g))
    run_pod = sum(sum(v) / len(v) for v in run.values()) / max(len(run), 1)
    tok_s = sum(v[-1] - v[0] for v in gen.values()) / win
    b_tok_s = tok_s - i_tok / win if rows else tok_s
    # ── 배치 진행: 구간 동안 끝난 요청 수
    b_done = 0
    bp = os.path.join(d, "batch.tsv")
    if os.path.exists(bp):
        pts = [tuple(map(float, l.split()[:2])) for l in open(bp) if re.match(r"^[0-9.]+\s+[0-9]+", l)]
        inside = [n for t, n in pts if t0 <= t <= t1]
        b_done = int(inside[-1] - inside[0]) if len(inside) > 1 else 0
    ev = revocations(os.path.join(d, "epp_after.txt")) - revocations(os.path.join(d, "epp_before.txt"))
    print(f"{os.path.basename(d.rstrip('/')):<14} {len(ok):>5} {pct(ttft, 50):>7.0f} {pct(ttft, 90):>7.0f} "
          f"{pct(ttft, 99):>7.0f} {pct(tpot, 50):>7.1f} {pct(tpot, 90):>7.1f} {run_pod:>7.1f} {tok_s:>7.0f} "
          f"{b_tok_s:>7.0f} {b_done:>6} {ev:>6.0f}")
