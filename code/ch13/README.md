# 13장 와이드 전문가 병렬 (단일 노드 축소)

- **검증 경로**: `wide-ep-lws`
- **GPU**: 4장 (갈래 하나씩, 벤치 1회 한 시간 남짓)
- **네임스페이스**: `llm-d-wide-ep`
- **노트북**: [`notebooks/13_Wide_Expert_Parallelism.ipynb`](../../notebooks/13_Wide_Expert_Parallelism.ipynb)

## 무엇을 하는가

원본 가이드는 여러 노드의 H200 32장과 RDMA를 씁니다. 여기서는 노드 하나에서 Qwen3-30B-A3B를 DP4/EP4와 TP4로 띄우고 같은 워크로드로 견줍니다.

## 실행

명령은 저장소 루트에서 실행합니다. 먼저 [README](../../README.md)의 환경 준비(setup/00~03)를 마쳐야 합니다.

```bash
bash code/ch13/run.sh deploy ep4                 # 또는 tp4 (한 번에 하나만)
bash code/ch13/run.sh verify                     # 랭크별 처리 수 → verify_ep4.log
bash code/ch13/run.sh bench ep4
bash code/ch13/run.sh teardown ep4
```
노드 하나·PCIe·`allgather_reducescatter`로 줄인 구성이라 노드 사이 올투올과 DeepEP는 재지 못합니다. TP4는 2~5 QPS에서 TPOT이 100 ms를 넘었고, 확인 측정(`tp4-probe`)에서도 되풀이됐지만 원인은 가리지 못했습니다.

## 결과 파일

이 폴더에 책을 쓸 때 잰 기록이 들어 있습니다. 노트북은 기본값(`RUN_GPU=0`)에서 이 파일들로 표와 그래프를 다시 만듭니다.

- `ep4/`, `tp4/`, `tp4-probe/`, `goodput_*.out` (TP4 4.48 → EP4 8.11)
