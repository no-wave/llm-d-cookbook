# 16장 관측성과 무중단 운영

- **검증 경로**: `rollouts`, observability
- **GPU**: 4장 (실험마다 10~30분)
- **네임스페이스**: `llm-d-ops`
- **노트북**: [`notebooks/16_Observability_and_Zero_Downtime_Operations.ipynb`](../../notebooks/16_Observability_and_Zero_Downtime_Operations.ipynb)

## 무엇을 하는가

Prometheus·Grafana 모니터링 스택을 올리고, 일정 부하 아래에서 롤링 업데이트(graceful/abrupt)와 EPP 재시작·장애(sidecar, leader, priority HA)의 실패 요청 수를 셉니다.

## 실행

명령은 저장소 루트에서 실행합니다. 먼저 [README](../../README.md)의 환경 준비(setup/00~03)를 마쳐야 합니다.

```bash
bash code/ch16/run.sh monitoring
bash code/ch16/run.sh deploy graceful            # 또는 abrupt
bash code/ch16/run.sh rollout                    # 롤링 업데이트 실험 → runs/
bash code/ch16/run.sh router leader              # sidecar | leader | priority
bash code/ch16/run.sh epp                        # EPP 장애·fail-open 실험
python3 code/ch16/analyze.py graceful-300 graceful-3000 abrupt-300
bash code/ch16/run.sh teardown
```
정확한 인자는 `code/ch16/run.sh` 머리말의 사용법을 보세요.

## 결과 파일

이 폴더에 책을 쓸 때 잰 기록이 들어 있습니다. 노트북은 기본값(`RUN_GPU=0`)에서 이 파일들로 표와 그래프를 다시 만듭니다.

- `runs/<실험>/`, `analyze.out`, `promql.txt`
