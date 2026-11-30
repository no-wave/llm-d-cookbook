"""Prism 공개 run(JSON 번들) 또는 우리 BR v0.2 리포트에서 단계별 지표를 뽑는다.

사용: python3 prism_summary.py runs/<label>.json [...]
출력: 단계, 목표 QPS, 달성 QPS, 출력 토큰/s, TTFT p50·p99(ms), TPOT p50(ms), 실패 수
"""
import json, re, sys


# ── 단계별 지표 추출
def stage_rows(bundle):
    rows = []
    for e in bundle["entries"]:
        r = e["raw_report"]
        st = re.search(r"stage_(\d+)", e["filename"])
        stage = int(st.group(1)) if st else -1
        load = r["scenario"]["load"]["standardized"]
        agg = r["results"]["request_performance"]["aggregate"]
        lat, thr, req = agg["latency"], agg["throughput"], agg["requests"]
        rows.append(dict(
            stage=stage, rate=load.get("rate_qps"),
            qps=thr["request_rate"]["mean"], otps=thr["output_token_rate"]["mean"],
            ttft50=lat["time_to_first_token"]["p50"] * 1e3, ttft99=lat["time_to_first_token"]["p99"] * 1e3,
            tpot50=lat["time_per_output_token"]["p50"] * 1e3, fail=req.get("failures", 0)))
    return sorted(rows, key=lambda x: x["stage"])


def main(paths):
    for p in paths:
        b = json.load(open(p))
        hw = b.get("hardware", {})
        print(f"# {b.get('runLabel')}  {b.get('model_name')}  {hw.get('hardware_name')}x{hw.get('accelerator_count')}  vllm {b.get('inference_tool_version')}")
        print(f"{'stage':>5} {'rate':>5} {'qps':>6} {'out_tok/s':>9} {'ttft50':>8} {'ttft99':>8} {'tpot50':>7} {'fail':>4}")
        for r in stage_rows(b):
            print(f"{r['stage']:>5} {str(r['rate']):>5} {r['qps']:>6.2f} {r['otps']:>9.0f} {r['ttft50']:>8.0f} {r['ttft99']:>8.0f} {r['tpot50']:>7.1f} {str(r['fail']):>4}")
        print()


if __name__ == "__main__":
    main(sys.argv[1:])
