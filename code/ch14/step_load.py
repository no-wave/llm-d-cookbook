"""14장 — 계단 부하 열린 루프 클라이언트(표준 라이브러리만).

포아송 도착률을 단계마다 바꿔 가며 스트리밍 완성 요청을 보낸다. 단계 경계에서 진행 중인 요청을
기다리지 않으므로 부하가 끊기지 않고 이어진다(자동 확장 신호가 단계 사이에 0으로 떨어지지 않는다).
요청 모양은 4장 워크로드와 같다(공유 시스템 프롬프트 약 6000 토큰 + 질문 약 1200 토큰, 출력 1000 토큰).

사용: python3 step_load.py <URL> <모델> <출력 폴더>
환경 변수: STAGES="600:0.5,1500:3.0,1200:0.5" (초:QPS 를 쉼표로)  TIMEOUT=300  SEED=20261116
"""
import csv, json, os, random, sys, threading, time, urllib.error, urllib.request

URL, MODEL, OUT = sys.argv[1], sys.argv[2], sys.argv[3]
STAGES = [(float(d), float(q)) for d, q in (s.split(":") for s in
          os.environ.get("STAGES", "600:0.5,1500:3.0,1200:0.5").split(","))]
TIMEOUT, SEED = float(os.environ.get("TIMEOUT", 300)), int(os.environ.get("SEED", 20261116))
WORDS = "alpha beta gamma delta kube pod node cache token route prefill decode".split()
SYS_WORDS, Q_WORDS = 5450, 1090              # 1장에서 잰 단어당 약 1.1 토큰으로 6000·1200 토큰을 맞춘다

rnd = random.Random(SEED)
SYSTEM = [f"[sys {i}] " + " ".join(rnd.choice(WORDS) for _ in range(SYS_WORDS)) for i in range(150)]
rows, lock = [], threading.Lock()


# ── 요청 하나: 첫 청크 시각과 끝 시각, HTTP 상태를 잰다
def one(stage, seq):
    r = random.Random(f"{SEED}-{seq}")
    prompt = SYSTEM[r.randrange(150)] + "\n" + " ".join(r.choice(WORDS) for _ in range(Q_WORDS))
    body = json.dumps({"model": MODEL, "prompt": prompt, "max_tokens": 1000, "ignore_eos": True,
                       "stream": True, "temperature": 0}).encode()
    req = urllib.request.Request(URL + "/v1/completions", body, {"Content-Type": "application/json"})
    t0 = time.time(); ttft = None; status = "ok"; chunks = 0
    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT) as resp:
            for line in resp:
                if line.startswith(b"data: ") and not line.startswith(b"data: [DONE]"):
                    chunks += 1
                    if ttft is None:
                        ttft = time.time() - t0
                if time.time() - t0 > TIMEOUT:
                    status = "timeout"; break
    except urllib.error.HTTPError as e:
        status = f"http{e.code}"
    except Exception as e:                      # 소켓 시간 초과·연결 끊김
        status = type(e).__name__
    with lock:
        rows.append(dict(stage=stage, start=f"{t0:.3f}", ttft_ms=ttft and f"{ttft * 1e3:.1f}",
                         e2e_s=f"{time.time() - t0:.2f}", chunks=chunks, status=status))


# ── 단계마다 도착률을 바꾸는 포아송 도착 — 단계 경계에서 쉬지 않는다
def main():
    os.makedirs(OUT, exist_ok=True)
    r = random.Random(SEED); seq = 0; threads = []; t_start = time.time()
    with open(os.path.join(OUT, "stages.csv"), "w") as fh:
        fh.write("stage,start,end,qps\n"); t = t_start
        for i, (d, q) in enumerate(STAGES):
            fh.write(f"{i},{t:.3f},{t + d:.3f},{q}\n"); t += d
    for i, (d, q) in enumerate(STAGES):
        t_end = time.time() + d
        print(f"stage {i}: {q} QPS for {d:.0f}s", flush=True)
        while True:
            gap = r.expovariate(q)
            if time.time() + gap >= t_end:
                time.sleep(max(0.0, t_end - time.time())); break
            time.sleep(gap)
            th = threading.Thread(target=one, args=(i, seq), daemon=True); th.start(); threads.append(th); seq += 1
    for th in threads:
        th.join(TIMEOUT + 30)

    # ── 요청별 CSV 와 단계별 요약
    with open(os.path.join(OUT, "requests.csv"), "w", newline="") as fh:
        w = csv.DictWriter(fh, fieldnames=list(rows[0])); w.writeheader()
        w.writerows(sorted(rows, key=lambda x: float(x["start"])))
    for i, (d, q) in enumerate(STAGES):
        st = [x for x in rows if x["stage"] == i]
        ok = sorted(float(x["ttft_ms"]) for x in st if x["status"] == "ok" and x["ttft_ms"])
        p = lambda k: ok[min(len(ok) - 1, int(k * len(ok)))] if ok else float("nan")
        print(f"stage {i} qps={q} reqs={len(st)} ok={len(ok)} ttft50={p(.5):.0f}ms ttft99={p(.99):.0f}ms")


if __name__ == "__main__":
    main()
