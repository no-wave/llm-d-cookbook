# 12장 프리필·디코드 분리 서빙

- **검증 경로**: `pd-disaggregation`
- **GPU**: 4장 (벤치 1회 두 시간 남짓)
- **네임스페이스**: `llm-d-pd-disaggregation`
- **노트북**: [`notebooks/12_PD_Disaggregation.ipynb`](../../notebooks/12_PD_Disaggregation.ipynb)

## 무엇을 하는가

프리필과 디코드를 다른 파드로 나누고 KV를 NIXL로 옮깁니다. 원본 가이드(GPU 5장)를 4장(2P1D, 1P3D)으로 줄였고, NVLink 없이 PCIe·NUMA를 건너는 경로의 영향을 봅니다.

## 실행

명령은 저장소 루트에서 실행합니다. 먼저 [README](../../README.md)의 환경 준비(setup/00~03)를 마쳐야 합니다.

```bash
bash code/ch12/run.sh lws                        # LWS + DisaggregatedSet API (클러스터에 한 번)
bash code/ch12/run.sh deploy 2p1d                # 또는 1p3d
bash code/ch12/run.sh verify                     # 역할별 파드와 GPU 버스 ID
bash code/ch12/run.sh calibrate
bash code/ch12/run.sh bench 2p1d-calibrated <peakPrefillThroughput>
bash code/ch12/run.sh teardown 2p1d
```
이 서버와 워크로드에서는 SLO를 지킨 요청이 없어 굿풋이 0입니다. 끝까지 완료된 요청은 3.8%뿐이며, TPOT은 이 요청들만으로 잰 값입니다.
IB NIC는 있지만 파드에 RDMA 장치가 노출되지 않아 NIXL이 TCP로 동작했습니다.

## 결과 파일

이 폴더에 책을 쓸 때 잰 기록이 들어 있습니다. 노트북은 기본값(`RUN_GPU=0`)에서 이 파일들로 표와 그래프를 다시 만듭니다.

- `2p1d-calibrated/`, `1p3d-calibrated/`, `calibration_*.log`, `verify*.log`, `goodput_*.out`
