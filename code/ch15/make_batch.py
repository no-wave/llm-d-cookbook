"""15장 — 배치 입력 생성기(표준 라이브러리만).

요청 모양은 8장 mt_load.py 와 같다(공유 시스템 프롬프트 약 6000 토큰 + 질문 약 1200 토큰, 출력 1000 토큰).
시스템 프롬프트 150종은 대화형 부하와 다른 씨앗으로 만들어 두 부하가 접두사 캐시를 공유하지 않게 한다.

사용: python3 make_batch.py jsonl <줄 수> <출력.jsonl>      # Batch Gateway 입력(OpenAI Batch 형식)
      python3 make_batch.py resp  <줄 수> <출력.resp> <큐>   # llm-d-async 큐 적재용 redis-cli --pipe 입력
"""
import json, random, sys, time

MODEL = "Qwen/Qwen3-32B-FP8"
WORDS = "alpha beta gamma delta kube pod node cache token route prefill decode".split()
SYS_WORDS, Q_WORDS, MAX_TOKENS = 5450, 1090, 1000
mode, n, out = sys.argv[1], int(sys.argv[2]), sys.argv[3]
rnd = random.Random(20261115 + 15)
SYSTEM = [f"[batch sys {i}] " + " ".join(rnd.choice(WORDS) for _ in range(SYS_WORDS)) for i in range(150)]


def body(i):
    r = random.Random(f"batch-{i}")
    prompt = SYSTEM[r.randrange(150)] + "\n" + " ".join(r.choice(WORDS) for _ in range(Q_WORDS))
    return {"model": MODEL, "prompt": prompt, "max_tokens": MAX_TOKENS, "ignore_eos": True, "temperature": 0}


def resp(*args):                          # RESP 배열 한 개(redis-cli --pipe 가 읽는 형식)
    enc = [a.encode() for a in args]
    return b"*%d\r\n" % len(enc) + b"".join(b"$%d\r\n%s\r\n" % (len(a), a) for a in enc)


# ── 두 형식으로 쓰기
with open(out, "wb") as fh:
    if mode == "jsonl":
        for i in range(n):
            fh.write(json.dumps({"custom_id": f"req-{i:05d}", "method": "POST", "url": "/v1/completions",
                                 "body": body(i)}).encode() + b"\n")
    else:
        queue = sys.argv[4]; now = int(time.time()); dl = now + 3600
        for i in range(n):           # 다중 테넌트 가이드의 publish() 와 같은 봉투, metadata.team 은 batch
            msg = {"internal": {}, "request_kind": "plain",
                   "data": {"id": f"batch-{now}-{i:05d}", "created": now, "deadline": dl,
                            "payload": body(i), "metadata": {"team": "batch"}}}
            fh.write(resp("ZADD", queue, str(dl), json.dumps(msg, separators=(",", ":"))))
print(f"{mode} {n} -> {out}")
