# 8장 흐름 제어와 다중 모델 라우팅

- **검증 경로**: `flow-control`
- **GPU**: 4장
- **네임스페이스**: `llm-d-flow-control`
- **노트북**: [`notebooks/08_Flow_Control.ipynb`](../../notebooks/08_Flow_Control.ipynb)

## 무엇을 하는가

흐름 제어를 켠 라우터에서 추론 목표(InferenceObjective)별 우선순위와 공정성을 봅니다. 두 테넌트 부하 실험과 사다리 벤치(게이트 99)를 돌립니다.

## 실행

명령은 저장소 루트에서 실행합니다. 먼저 [README](../../README.md)의 환경 준비(setup/00~03)를 마쳐야 합니다.

```bash
bash code/ch08/run.sh deploy
bash code/ch08/run.sh objectives                 # 추론 목표 적용
bash code/ch08/run.sh router on                  # 또는 router off
bash code/ch08/run.sh tenants tenants-on         # 두 테넌트 부하 → tenants-on/
bash code/ch08/run.sh bench ladder-on
bash code/ch08/run.sh teardown
```
동시성 상한 계산은 가이드의 `tuning_wizard.py`를 씁니다(→ `tuning_wizard.out`).

## 결과 파일

이 폴더에 책을 쓸 때 잰 기록이 들어 있습니다. 노트북은 기본값(`RUN_GPU=0`)에서 이 파일들로 표와 그래프를 다시 만듭니다.

- `tenants-*/`, `ladder-on/results`, `goodput_ladder.out`(2.58)
