"""8장 — 두 테넌트 열린 루프 부하(표준 라이브러리만).

테넌트마다 포아송 도착으로 스트리밍 완성 요청을 보내고 요청별 TTFT·완료 시각·상태를 CSV 로 남긴다.
요청 모양은 4장 워크로드와 같다(공유 시스템 프롬프트 약 6000 토큰 + 질문 약 1200 토큰, 출력 1000 토큰).

사용: python3 mt_load.py <URL> <모델> <출력 폴더>
환경 변수: TENANTS="tenant-a:premium-traffic:3,tenant-b:best-effort-traffic:3" (이름:목표:QPS)
          DURATION=600  TIMEOUT=300  SEED=20261115
"""
import csv, json, os, random, statistics, sys, threading, time, urllib.error, urllib.request

URL, MODEL, OUT = sys.argv[1], sys.argv[2], sys.argv[3]
TENANTS = [t.split(":") for t in os.environ.get(
    "TENANTS", "tenant-a:premium-traffic:3,tenant-b:best-effort-traffic:3").split(",")]
DURATION, TIMEOUT = float(os.environ.get("DURATION", 600)), float(os.environ.get("TIMEOUT", 300))
SEED = int(os.environ.get("SEED", 20261115))
WORDS = "alpha beta gamma delta kube pod node cache token route prefill decode".split()
SYS_WORDS, Q_WORDS = 5450, 1090              # 1장에서 잰 단어당 약 1.1 토큰으로 6000·1200 토큰을 맞춘다

rnd = random.Random(SEED)
SYSTEM = [f"[sys {i}] " + " ".join(rnd.choice(WORDS) for _ in range(SYS_WORDS)) for i in range(150)]
rows, lock = [], threading.Lock()


# ── 요청 하나: 첫 청크 시각과 끝 시각, HTTP 상태를 잰다
def one(tenant, objective, seq):
    r = random.Random(hash((tenant, seq)))
    prompt = SYSTEM[r.randrange(150)] + "\n" + " ".join(r.choice(WORDS) for _ in range(Q_WORDS))
    body = json.dumps({"model": MODEL, "prompt": prompt, "max_tokens": 1000, "ignore_eos": True,
                       "stream": True, "temperature": 0}).encode()
    req = urllib.request.Request(URL + "/v1/completions", body, {
        "Content-Type": "application/json",
        "x-llm-d-inference-fairness-id": tenant, "x-llm-d-inference-objective": objective})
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
        rows.append(dict(tenant=tenant, start=t0, ttft_ms=ttft and ttft * 1e3, e2e_s=time.time() - t0,
                         chunks=chunks, status=status))


# ── 테넌트마다 포아송 도착 스레드
def arrivals(tenant, objective, qps):
    r = random.Random(f"{SEED}-{tenant}"); t_end = time.time() + DURATION; seq = 0
    while time.time() < t_end:
        time.sleep(r.expovariate(qps))
        threading.Thread(target=one, args=(tenant, objective, seq), daemon=True).start(); seq += 1


gens = [threading.Thread(target=arrivals, args=(t, o, float(q))) for t, o, q in TENANTS]
print(f"start {time.strftime('%H:%M:%S')}  tenants={TENANTS}  duration={DURATION}s", flush=True)
[g.start() for g in gens]; [g.join() for g in gens]
deadline = time.time() + TIMEOUT + 30          # 마지막 요청이 제한 시간에 걸릴 때까지 기다린다
while threading.active_count() > 1 and time.time() < deadline:
    time.sleep(5)

os.makedirs(OUT, exist_ok=True)
with open(os.path.join(OUT, "requests.csv"), "w", newline="") as fh:
    w = csv.DictWriter(fh, fieldnames=list(rows[0])); w.writeheader(); w.writerows(rows)


# ── 테넌트별 요약
def pct(v, p):
    v = sorted(v); return v[min(len(v) - 1, int(p / 100 * len(v)))] if v else float("nan")

lines = [f"{'tenant':<10} {'sent':>5} {'ok':>5} {'other':>6} {'ttft50':>8} {'ttft90':>8} {'ttft99':>8} {'e2e50':>7}"]
for t, o, q in TENANTS:
    rs = [r for r in rows if r["tenant"] == t]; ok = [r for r in rs if r["status"] == "ok"]
    tt = [r["ttft_ms"] for r in ok if r["ttft_ms"]]
    lines.append(f"{t:<10} {len(rs):>5} {len(ok):>5} {len(rs) - len(ok):>6} {pct(tt, 50):>8.0f} {pct(tt, 90):>8.0f} "
                 f"{pct(tt, 99):>8.0f} {statistics.median(r['e2e_s'] for r in ok) if ok else float('nan'):>7.1f}")
other = {}
for r in rows:
    if r["status"] != "ok":
        other[(r["tenant"], r["status"])] = other.get((r["tenant"], r["status"]), 0) + 1
lines.append("non-ok: " + ", ".join(f"{k[0]}/{k[1]}={v}" for k, v in sorted(other.items())) if other else "non-ok: none")
open(os.path.join(OUT, "summary.txt"), "w").write("\n".join(lines) + "\n")
print("\n".join(lines))
