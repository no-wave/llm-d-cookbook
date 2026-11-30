# 1장 대규모 언어 모델 추론의 계산 구조

- **검증 경로**: vLLM 단독
- **GPU**: 선택(실측에 vLLM 서버 1개, Qwen3-32B-FP8 TP2)
- **노트북**: [`notebooks/01_LLM_Inference_Compute_Structure.ipynb`](../../notebooks/01_LLM_Inference_Compute_Structure.ipynb)

## 무엇을 하는가

모델 설정만으로 KV 캐시 크기와 디코드 산술 강도를 계산합니다(GPU 불필요). 이어서 vLLM 서버 하나에 입력 길이별 TTFT와 동시성별 TPOT을 잽니다.

## 실행

명령은 저장소 루트에서 실행합니다. 먼저 [README](../../README.md)의 환경 준비(setup/00~03)를 마쳐야 합니다.

```bash
MODEL_CACHE=/var/lib/llm-d-cookbook/model-cache python3 code/ch01.py      # KV 캐시 계산 → kv_calc.out
# vLLM 서버가 있을 때(예: 4장 레플리카 하나를 port-forward)
python3 code/ch01/sweep.py http://127.0.0.1:18000 Qwen/Qwen3-32B-FP8      # → sweep.out
```

## 결과 파일

이 폴더에 책을 쓸 때 잰 기록이 들어 있습니다. 노트북은 기본값(`RUN_GPU=0`)에서 이 파일들로 표와 그래프를 다시 만듭니다.

- `kv_calc.out`, `tokens.out`, `sweep.out`, `vllm_startup.log`
