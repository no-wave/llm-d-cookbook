"""1장 실측 — vLLM 하나에서 입력 길이별 TTFT 와 동시성별 TPOT 을 잰다(표준 라이브러리만).

사용: python3 sweep.py http://127.0.0.1:18000 Qwen/Qwen3-32B-FP8
"""
import json, random, statistics, sys, threading, time, urllib.request

URL, MODEL = sys.argv[1], sys.argv[2]
WORDS = "alpha beta gamma delta kube pod node cache token route prefill decode".split()


# ── 스트리밍 요청 하나
def stream(prompt, max_tokens):
    body = json.dumps({"model": MODEL, "prompt": prompt, "max_tokens": max_tokens, "stream": True,
                       "ignore_eos": True, "temperature": 0}).encode()
    req = urllib.request.Request(URL + "/v1/completions", body, {"Content-Type": "application/json"})
    t0 = time.perf_counter(); times = []
    with urllib.request.urlopen(req, timeout=600) as r:
        for line in r:
            if line.startswith(b"data: ") and not line.startswith(b"data: [DONE]"):
                times.append(time.perf_counter())
    ttft = times[0] - t0
    tpot = (times[-1] - times[0]) / max(len(times) - 1, 1)
    return ttft, tpot


def prompt_of(n_words, seed):
    rnd = random.Random(seed)                  # 요청마다 다른 앞머리로 접두사 캐시 적중을 막는다
    return f"[{seed}] " + " ".join(rnd.choice(WORDS) for _ in range(n_words))


stream(prompt_of(64, -1), 8)                   # 예열

# ── 입력 길이별 TTFT (출력 1 토큰, 3회 중앙값)
print("prefill: words  ttft_ms")
for n in (250, 1000, 4000, 16000):
    vals = [stream(prompt_of(n, n * 10 + i), 1)[0] * 1e3 for i in range(3)]
    print(f"{n:>14} {statistics.median(vals):8.1f}")

# ── 동시성별 TPOT (입력 500 단어, 출력 256 토큰)
print("decode: concurrency  tpot_ms  tok_per_s")
for c in (1, 4, 16, 64):
    out = []
    def worker(i):
        out.append(stream(prompt_of(500, 10**6 + c * 1000 + i), 256))
    ts = [threading.Thread(target=worker, args=(i,)) for i in range(c)]
    t0 = time.perf_counter(); [t.start() for t in ts]; [t.join() for t in ts]
    wall = time.perf_counter() - t0
    tpot = statistics.median(o[1] for o in out) * 1e3
    print(f"{c:>19} {tpot:8.2f} {c*256/wall:10.0f}")
