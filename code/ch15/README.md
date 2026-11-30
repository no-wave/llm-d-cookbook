# 15장 배치 게이트웨이와 비동기 처리

- **검증 경로**: `batch-gateway`, `asynchronous-processing`
- **GPU**: 4장 (팔 하나에 15~25분)
- **네임스페이스**: `llm-d-batch`
- **노트북**: [`notebooks/15_Batch_Gateway.ipynb`](../../notebooks/15_Batch_Gateway.ipynb)

## 무엇을 하는가

대화형 부하와 배치 작업이 같은 모델 서버를 나눠 쓸 때를 봅니다. 배치 게이트웨이(OpenAI Batch API)와 llm-d-async를 흐름 제어 설정(퇴출, holdback, 보호 없음)별로 여섯 팔로 비교합니다.

## 실행

명령은 저장소 루트에서 실행합니다. 먼저 [README](../../README.md)의 환경 준비(setup/00~03)를 마쳐야 합니다.

```bash
bash code/ch15/run.sh deploy                     # 모델 서버, Redis, Postgres(무작위 비밀번호 Secret), batch-gateway, llm-d-async
bash code/ch15/run.sh verify
bash code/ch15/run.sh experiment gw-evict        # alone | batch-only | gw-evict | async-evict | gw-noprotect | gw-holdback
bash code/ch15/run.sh all                        # 여섯 팔을 차례로
bash code/ch15/run.sh summary                    # → results/summary.txt
bash code/ch15/run.sh teardown
```

## 결과 파일

이 폴더에 책을 쓸 때 잰 기록이 들어 있습니다. 노트북은 기본값(`RUN_GPU=0`)에서 이 파일들로 표와 그래프를 다시 만듭니다.

- `results/<팔>/`, `results/summary.txt`
