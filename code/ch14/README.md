# 14장 워크로드 기반 자동 확장

- **검증 경로**: `workload-autoscaling` (keda-epp)
- **GPU**: 4장 (실험 1회 약 1시간)
- **네임스페이스**: `llm-d-autoscaling`
- **노트북**: [`notebooks/14_Workload_Autoscaling.ipynb`](../../notebooks/14_Workload_Autoscaling.ipynb)

## 무엇을 하는가

optimized-baseline 라우터 뒤의 TP1 vLLM을 KEDA와 EPP 지표(inflight)로 1→4 레플리카 확장합니다. 계단 부하에서 확장·축소를 기록합니다.

## 실행

명령은 저장소 루트에서 실행합니다. 먼저 [README](../../README.md)의 환경 준비(setup/00~03)를 마쳐야 합니다.

```bash
bash code/ch14/run.sh keda                       # KEDA 2.20.1 (한 번)
bash code/ch14/run.sh monitoring                 # kube-prometheus-stack (한 번)
bash code/ch14/run.sh deploy
bash code/ch14/run.sh scaledobject guide         # 또는 fastup
bash code/ch14/run.sh verify
bash code/ch14/run.sh experiment guide
bash code/ch14/run.sh plot guide
bash code/ch14/run.sh teardown
```

## 결과 파일

이 폴더에 책을 쓸 때 잰 기록이 들어 있습니다. 노트북은 기본값(`RUN_GPU=0`)에서 이 파일들로 표와 그래프를 다시 만듭니다.

- `guide/`, `fastup/` (replicas.csv, requests.csv, stages.csv, summary.txt)
