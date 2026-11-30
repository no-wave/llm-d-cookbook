# 2장 llm-d 아키텍처와 구성 요소

- **검증 경로**: —
- **GPU**: 없음
- **네임스페이스**: `llm-d-sim`
- **노트북**: [`notebooks/02_LLM_D_Architecture.ipynb`](../../notebooks/02_LLM_D_Architecture.ipynb)

## 무엇을 하는가

3장에서 띄운 시뮬레이터 라우터를 읽기만 하면서 Router(EPP), InferencePool, 플러그인 구성을 살펴봅니다.

## 실행

명령은 저장소 루트에서 실행합니다. 먼저 [README](../../README.md)의 환경 준비(setup/00~03)를 마쳐야 합니다.

```bash
helm get manifest sim-router -n llm-d-sim > code/ch02/router-manifest.yaml
kubectl get inferencepool -n llm-d-sim -o yaml
```

## 결과 파일

이 폴더에 책을 쓸 때 잰 기록이 들어 있습니다. 노트북은 기본값(`RUN_GPU=0`)에서 이 파일들로 표와 그래프를 다시 만듭니다.

- `router-manifest.yaml` (렌더된 라우터 매니페스트)
