# 7장 예측 지연 시간 기반 부하 분산

- **검증 경로**: `predicted-latency-routing`
- **GPU**: 4장 (벤치 1회 약 1시간 45분)
- **네임스페이스**: `llm-d-predicted-latency`
- **노트북**: [`notebooks/07_Predicted_Latency_Routing.ipynb`](../../notebooks/07_Predicted_Latency_Routing.ipynb)

## 무엇을 하는가

라우터 파드 안의 온라인 XGBoost 예측기로 TTFT를 예측해 엔드포인트를 고릅니다(SLO_AWARE=false).

## 실행

명령은 저장소 루트에서 실행합니다. 먼저 [README](../../README.md)의 환경 준비(setup/00~03)를 마쳐야 합니다.

```bash
bash code/ch07/run.sh deploy
bash code/ch07/run.sh verify
bash code/ch07/run.sh bench predicted
bash code/ch07/run.sh teardown
```

## 결과 파일

이 폴더에 책을 쓸 때 잰 기록이 들어 있습니다. 노트북은 기본값(`RUN_GPU=0`)에서 이 파일들로 표와 그래프를 다시 만듭니다.

- `predicted/results`, `verify.out`, `goodput_predicted.out`(3.77)
