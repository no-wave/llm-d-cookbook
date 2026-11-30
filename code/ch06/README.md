# 6장 정밀 접두사 캐시 인지 라우팅

- **검증 경로**: `precise-prefix-cache-routing`
- **GPU**: 4장 (벤치 1회 약 1시간 45분)
- **네임스페이스**: `llm-d-precise-prefix`
- **노트북**: [`notebooks/06_Precise_Prefix_Cache_Routing.ipynb`](../../notebooks/06_Precise_Prefix_Cache_Routing.ipynb)

## 무엇을 하는가

vLLM이 내보내는 KV 이벤트(ZMQ)로 라우터가 블록 색인을 유지하고, 실제로 캐시된 접두사를 기준으로 라우팅합니다.

## 실행

명령은 저장소 루트에서 실행합니다. 먼저 [README](../../README.md)의 환경 준비(setup/00~03)를 마쳐야 합니다.

```bash
bash code/ch06/run.sh deploy
bash code/ch06/run.sh verify                     # KV 이벤트·색인 확인 → verify.out
bash code/ch06/run.sh bench precise
bash code/ch06/run.sh teardown
```

## 결과 파일

이 폴더에 책을 쓸 때 잰 기록이 들어 있습니다. 노트북은 기본값(`RUN_GPU=0`)에서 이 파일들로 표와 그래프를 다시 만듭니다.

- `precise/results`, `verify.out`, `goodput_precise.out`(3.78)
