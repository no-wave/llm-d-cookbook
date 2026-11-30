"""16장 — 일정 속도 부하(표준 라이브러리만). 롤아웃·EPP 재시작 동안 실패한 요청을 하나씩 센다.

요청을 1/QPS 초 간격으로 똑같이 보내고(포아송이 아니다) 요청마다 시작·끝 시각, TTFT, 받은 토큰 수,
결과 분류를 CSV 로 남긴다. HTTP 200 으로 시작했어도 [DONE] 을 받지 못했거나 토큰이 MAX_TOKENS 보다
적으면 truncated 로 센다(서버가 드레인 시한을 넘겨 스트림을 끊은 경우).

사용: python3 steady_load.py <URL> <모델> <출력 폴더>
환경 변수: QPS=1.0 DURATION=1800 MAX_TOKENS=300 PROMPT_WORDS=900 TIMEOUT=300 SEED=20261116
          MARK_FILE=<경로>  (run.sh 가 사건 시각을 적는 파일. 요약의 시간축 0점이 된다)
"""
import csv, json, os, random, sys, threading, time, urllib.error, urllib.request
from collections import Counter

URL, MODEL, OUT = sys.argv[1].rstrip("/"), sys.argv[2], sys.argv[3]
QPS, DURATION = float(os.environ.get("QPS", 1.0)), float(os.environ.get("DURATION", 1800))
MAX_TOKENS, PROMPT_WORDS = int(os.environ.get("MAX_TOKENS", 300)), int(os.environ.get("PROMPT_WORDS", 900))
TIMEOUT, SEED = float(os.environ.get("TIMEOUT", 300)), int(os.environ.get("SEED", 20261116))
WORDS = "alpha beta gamma delta kube pod node cache token route prefill decode drain rollout".split()
rows, lock = [], threading.Lock()


# ── 요청 하나의 결과 분류
def one(seq):
    r = random.Random(f"{SEED}-{seq}")
    prompt = f"[req {seq}] " + " ".join(r.choice(WORDS) for _ in range(PROMPT_WORDS))
    body = json.dumps({"model": MODEL, "prompt": prompt, "max_tokens": MAX_TOKENS, "ignore_eos": True,
                       "stream": True, "stream_options": {"include_usage": True}, "temperature": 0}).encode()
    req = urllib.request.Request(URL + "/v1/completions", body, {"Content-Type": "application/json"})
    t0 = time.time(); ttft = None; done = False; tokens = 0; chunks = 0; status = "ok"
    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT) as resp:
            for line in resp:
                if not line.startswith(b"data: "):
                    continue
                if line.startswith(b"data: [DONE]"):
                    done = True; break
                msg = json.loads(line[6:])
                if msg.get("error"):
                    status = "stream_error"; break
                if msg.get("choices") and msg["choices"][0].get("text"):
                    chunks += 1
                    if ttft is None:
                        ttft = time.time() - t0
                if msg.get("usage"):
                    tokens = msg["usage"].get("completion_tokens", tokens)
        tokens = tokens or chunks
        if status == "ok" and (not done or tokens < MAX_TOKENS):
            status = "truncated"
    except urllib.error.HTTPError as e:
        status = f"http{e.code}"
    except Exception as e:                       # 연결 거부·끊김·시간 초과
        reason = getattr(e, "reason", None)
        status = type(reason).__name__ if reason is not None and not isinstance(reason, str) else type(e).__name__
    with lock:
        rows.append(dict(seq=seq, start=round(t0, 3), end=round(time.time(), 3),
                         ttft_ms=ttft and round(ttft * 1e3, 1), tokens=tokens or chunks, status=status))


# ── 일정 간격 도착
print(f"start {time.strftime('%H:%M:%S')} qps={QPS} duration={DURATION}s max_tokens={MAX_TOKENS}", flush=True)
t_start = time.time(); seq = 0
while time.time() < t_start + DURATION:
    threading.Thread(target=one, args=(seq,), daemon=True).start(); seq += 1
    time.sleep(max(0.0, t_start + seq / QPS - time.time()))
deadline = time.time() + TIMEOUT + 30
while threading.active_count() > 1 and time.time() < deadline:
    time.sleep(2)

os.makedirs(OUT, exist_ok=True)
rows.sort(key=lambda r: r["seq"])
with open(os.path.join(OUT, "requests.csv"), "w", newline="") as fh:
    w = csv.DictWriter(fh, fieldnames=list(rows[0])); w.writeheader(); w.writerows(rows)


# ── 요약: 결과별 개수와 사건 기준 10초 구간별 실패
mark = t_start
mf = os.environ.get("MARK_FILE")
if mf and os.path.exists(mf):
    mark = float(open(mf).readline().split()[0])
lines = [f"sent {len(rows)}  " + "  ".join(f"{k}={v}" for k, v in sorted(Counter(r['status'] for r in rows).items()))]
bad = [r for r in rows if r["status"] != "ok"]
if bad:
    lines.append("non-ok by start time (s from event, 10 s bins):")
    bins = Counter((int((r["start"] - mark) // 10) * 10, r["status"]) for r in bad)
    for (b, s), n in sorted(bins.items()):
        lines.append(f"  {b:+6d}s  {s:<22} {n}")
    lines.append(f"first non-ok {min(r['start'] for r in bad) - mark:+.1f}s  last non-ok {max(r['start'] for r in bad) - mark:+.1f}s")
ok = sorted(r["ttft_ms"] for r in rows if r["status"] == "ok" and r["ttft_ms"])
if ok:
    lines.append(f"ttft ms p50 {ok[len(ok) // 2]:.0f}  p99 {ok[min(len(ok) - 1, int(0.99 * len(ok)))]:.0f}  max {ok[-1]:.0f}")
open(os.path.join(OUT, "summary.txt"), "w").write("\n".join(lines) + "\n")
print("\n".join(lines))
