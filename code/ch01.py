"""1장 — 모델 설정에서 KV 캐시 크기와 디코드 산술 강도를 계산한다(GPU 불필요)."""
import json, glob, os

CACHE = os.path.join(os.environ.get("MODEL_CACHE", "/var/lib/llm-d-cookbook/model-cache"), "hub")


# ── 모델 설정 읽기
def load_config(repo):
    d = glob.glob(f"{CACHE}/models--{repo.replace('/', '--')}/snapshots/*/config.json")[0]
    return json.load(open(d))


# ── 토큰 하나의 KV 캐시 바이트
def kv_bytes_per_token(cfg, dtype_bytes=2):
    head_dim = cfg.get("head_dim") or cfg["hidden_size"] // cfg["num_attention_heads"]
    return 2 * cfg["num_hidden_layers"] * cfg["num_key_value_heads"] * head_dim * dtype_bytes


cfg = load_config("Qwen/Qwen3-32B-FP8")
print("layers", cfg["num_hidden_layers"], "q_heads", cfg["num_attention_heads"],
      "kv_heads", cfg["num_key_value_heads"], "head_dim", cfg.get("head_dim"))
b = kv_bytes_per_token(cfg)
print(f"KV bytes/token (bf16 KV): {b:,} = {b/1024:.0f} KiB")

# ── 가중치 실측 (safetensors 합)
snap = os.path.dirname(glob.glob(f"{CACHE}/models--Qwen--Qwen3-32B-FP8/snapshots/*/config.json")[0])
w = sum(os.path.getsize(os.path.realpath(p)) for p in glob.glob(f"{snap}/*.safetensors"))
print(f"FP8 weights on disk: {w/2**30:.1f} GiB")

# ── 요청 하나와 배치 전체의 KV 캐시
isl, osl = 7200, 1000                          # Prism 워크로드: 6000 + 1200 입력, 1000 출력
per_req = b * (isl + osl)
print(f"one request ({isl}+{osl} tokens): {per_req/2**30:.2f} GiB")
hbm, weights = 143771 / 1024, w / 2**30       # H200 NVL HBM 143,771 MiB(nvidia-smi), 가중치는 실측
for tp in (1, 2):
    free = tp * hbm * 0.92 - weights             # vLLM v0.31 기본 gpu-memory-utilization 0.92, 활성화 메모리는 무시
    print(f"TP{tp}: KV room ~{free:.0f} GiB -> ~{free*2**30/per_req:.0f} concurrent requests")

# ── 접두사 공유가 아끼는 양
shared = 6000
print(f"shared 6000-token prefix = {b*shared/2**30:.2f} GiB per copy; 150 prefixes = {150*b*shared/2**30:.0f} GiB")

