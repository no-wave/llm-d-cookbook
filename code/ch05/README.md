# 5장 최적화 기준선 라우팅

- **검증 경로**: `optimized-baseline`
- **GPU**: 4장 (벤치 1회 약 1시간 45분)
- **네임스페이스**: `llm-d-optimized-baseline`
- **노트북**: [`notebooks/05_Optimized_Baseline_Routing.ipynb`](../../notebooks/05_Optimized_Baseline_Routing.ipynb)

## 무엇을 하는가

llm-d Router(Standalone)의 접두사 캐시 친화 필터와 부하 점수기로 같은 워크로드를 다시 잽니다. 가이드의 보정 잡으로 피크 프리필 처리량(`peakPrefillThroughput`)을 이 서버에 맞춥니다.

## 실행

명령은 저장소 루트에서 실행합니다. 먼저 [README](../../README.md)의 환경 준비(setup/00~03)를 마쳐야 합니다.

```bash
bash code/ch05/run.sh deploy
bash code/ch05/run.sh calibrate                  # → calibration.log (이 서버 실측 13143 tokens/s)
bash code/ch05/run.sh bench default
bash code/ch05/run.sh bench calibrated 13143
bash code/ch05/run.sh teardown
```

## 결과 파일

이 폴더에 책을 쓸 때 잰 기록이 들어 있습니다. 노트북은 기본값(`RUN_GPU=0`)에서 이 파일들로 표와 그래프를 다시 만듭니다.

- `default/results`, `calibrated/results`, `goodput_default.out`(3.64), `goodput_calibrated.out`(3.69)
