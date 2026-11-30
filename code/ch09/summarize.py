"""9장 — 턴 우선순위·FCFS 두 갈래의 inference-perf 결과를 가이드 표와 같은 항목으로 정리한다.

사용: python3 summarize.py <갈래 폴더...>   (각 폴더의 results/benchmark_report_v0.2,_stage_0_lifecycle_metrics.json.yaml
      와 run_metadata.yaml 을 읽는다. 표준 라이브러리 + PyYAML)
"""
import os, sys, re
import yaml

HERE = os.path.dirname(os.path.abspath(__file__))


def load(arm):
    d = os.path.join(HERE, arm, "results")
    rep = yaml.safe_load(open(os.path.join(d, "benchmark_report_v0.2,_stage_0_lifecycle_metrics.json.yaml")))
    meta = yaml.safe_load(open(os.path.join(d, "run_metadata.yaml")))
    agg = rep["results"]["request_performance"]["aggregate"]
    lat, req = agg["latency"], agg["requests"]
    secs = float(re.findall(r"[\d.]+", meta["harness_delta"])[0])
    n, fail = req["total"], req["failures"]
    ok = n - fail
    return dict(served=n, fail=fail, secs=secs,
                lat50=lat["request_latency"]["p50"], lat90=lat["request_latency"]["p90"],
                ttft50=lat["time_to_first_token"]["p50"], tpot50=lat["time_per_output_token"]["p50"],
                in_mean=req["input_length"]["mean"], out_mean=req["output_length"]["mean"],
                otps=ok * req["output_length"]["mean"] / secs,
                ttps=ok * (req["input_length"]["mean"] + req["output_length"]["mean"]) / secs)


arms = sys.argv[1:]
rows = {a: load(a) for a in arms}
fmt = [("served", "requests served", "{:.0f}"), ("fail", "failures", "{:.0f}"),
       ("secs", "harness seconds", "{:.0f}"),
       ("lat50", "latency p50 (s)", "{:.1f}"), ("lat90", "latency p90 (s)", "{:.1f}"),
       ("ttft50", "TTFT p50 (s)", "{:.1f}"), ("tpot50", "TPOT p50 (ms)", "{:.0f}"),
       ("in_mean", "input tokens mean", "{:.0f}"), ("out_mean", "output tokens mean", "{:.0f}"),
       ("otps", "output tok/s", "{:.0f}"), ("ttps", "total tok/s", "{:.0f}")]
print(f"{'':20}" + "".join(f"{a:>12}" for a in arms))
for k, label, f in fmt:
    vals = [rows[a][k] * (1000 if k == "tpot50" else 1) for a in arms]
    print(f"{label:20}" + "".join(f"{f.format(v):>12}" for v in vals))
