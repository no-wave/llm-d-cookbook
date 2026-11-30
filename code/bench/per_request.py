"""inference-perf 의 per_request_lifecycle_metrics.json 을 요청당 한 줄 CSV 로 줄인다.

사용: python3 per_request.py <raw 폴더> <출력.csv>
요청에는 단계 표지가 없으므로 시작 시각 순으로 늘어놓고 stage_N 파일의 요청 수대로 잘라 단계를 매긴다.
"""
import csv, glob, json, os, re, sys

raw, out = sys.argv[1], sys.argv[2]
counts = {}
for f in glob.glob(os.path.join(raw, "stage_*_lifecycle_metrics.json")):
    counts[int(re.search(r"stage_(\d+)_", f).group(1))] = json.load(open(f))["load_summary"]["count"]
reqs = sorted(json.load(open(os.path.join(raw, "per_request_lifecycle_metrics.json"))), key=lambda r: r["start_time"])
assert len(reqs) == sum(counts.values()), (len(reqs), counts)

with open(out, "w", newline="") as fh:
    w = csv.writer(fh)
    w.writerow(["stage", "start", "ttft_ms", "tpot_ms", "out_tokens", "error"])
    i = 0
    for s in sorted(counts):
        for r in reqs[i:i + counts[s]]:
            t = (r["info"] or {}).get("response_metrics") or {}
            times = t.get("output_token_times") or []
            err = (r["error"] or {}).get("error_type", "") if r["error"] else ""
            ttft = (times[0] - r["start_time"]) * 1e3 if times else ""
            n = int(t.get("output_tokens") or len(times))          # 청크 하나에 토큰이 여럿 실릴 수 있다
            tpot = (times[-1] - times[0]) / (n - 1) * 1e3 if len(times) > 1 and n > 1 else ""
            w.writerow([s, f"{r['start_time']:.3f}", ttft and f"{ttft:.1f}", tpot and f"{tpot:.2f}", t.get("output_tokens", 0), err])
        i += counts[s]
print(out, sum(counts.values()), "requests")
