# llm-d Cookbook

「llm-d로 구축하는 분산 LLM 추론 서빙」의 실행 튜토리얼과 Jupyter 노트북입니다.
llm-d v1.0의 검증 경로(well-lit path)를 GPU 서버 한 대 위의 쿠버네티스에 하나씩 올립니다.
같은 워크로드로 벤치마크를 돌려 Prism에 공개된 H100×8 결과와 견줍니다.

- **튜토리얼** — `code/chNN/README.md`: 장마다 배포 → 검증 → 벤치 → 정리 명령과 기대 결과를 적었습니다.
- **노트북** — `notebooks/NN_*.ipynb`: 같은 절차를 셀로 담았고, 책을 쓸 때 실제로 실행한 출력이 저장돼 있습니다.

## 실습 환경

실측은 모두 아래 서버 한 대에서 했습니다. 다른 하드웨어에서는 숫자가 달라집니다.

| 항목 | 값 |
|---|---|
| GPU | NVIDIA H200 NVL 141GB × 4, 단일 노드, GPU 사이 NVLink 없음(PCIe, NUMA 2개) |
| 호스트 | RAM 1TB, CPU 192 스레드, NVMe 여유 6.4TB |
| 쿠버네티스 | k3s v1.37.2+k3s1 (Traefik·servicelb 끔), NVIDIA GPU Operator v26.7.2 (호스트 드라이버 사용) |
| llm-d | `release-1.0` @ `e7732dc` (2026-10-19), Router chart·EPP v1.0.0, GAIE CRD v1.6.2 |
| vLLM | `vllm/vllm-openai:v0.31.0` |
| 벤치마크 | llm-d-benchmark @ `d716a9f`, inference-perf, Benchmark Report v0.2 |
| 클라이언트 | helm 3.19.0, helmfile 1.8.4, kustomize 5.8.3, yq 4.54.3 |
| 모델 | Qwen/Qwen3-32B-FP8 (4~12, 14~16장), Qwen/Qwen3-30B-A3B-Instruct-2507 (13장) |

GPU가 4장보다 적으면 4~16장 실측은 그대로 돌지 않습니다. 10·11장은 호스트 메모리 600GiB 이상을 CPU KV 층으로 씁니다.

## 두 가지 실행 방식

**1. 저장된 결과로 다시 보기 (GPU 불필요)** — 노트북은 기본값(`RUN_GPU=0`)에서 저장된 기록과 벤치 결과(`code/chNN/`)만 읽어 표·그래프·굿풋을 다시 만듭니다.

```bash
python3 -m venv .venv && . .venv/bin/activate
pip install -r requirements.txt
jupyter lab notebooks/
```

노트북의 작업 폴더는 저장소 루트입니다(셀의 경로가 `code/…`, `figures/…`로 시작합니다). Jupyter를 저장소 루트에서 띄우세요.
5장(`yq`)과 13·14장(`kubectl kustomize`)의 일부 셀은 해당 도구를 씁니다. 2·3장은 실제 클러스터 상태를 읽습니다.

**2. 처음부터 다시 재기 (GPU 4장)** — 아래 순서로 환경을 만든 뒤 장마다 `run.sh`를 돌립니다. 노트북에서는 `RUN_GPU=1`로 띄우면 같은 셀이 `run.sh`를 부릅니다.

```bash
sudo bash setup/00_host_sudo.sh      # apt 패키지, sysctl, k3s, kubeconfig, 모델 캐시 폴더
bash setup/01_client_tools.sh         # helm·yq·helmfile·kustomize → ~/.local/bin
bash setup/02_gpu_operator.sh         # GPU Operator (k3s containerd 경로)
bash setup/03_llmd_prereqs.sh         # vendor/ 에 고정 커밋 클론, CRD, 모델 다운로드, 벤치 도구
```

- `03_llmd_prereqs.sh`는 `hf`(huggingface_hub CLI)와 `uv`가 PATH에 있어야 합니다.
- 모델 캐시는 `/var/lib/llm-d-cookbook/model-cache`에 받고 모든 파드가 hostPath로 공유합니다. 경로를 바꾸려면 `MODEL_CACHE`를 지정하고 `code/components/host-model-cache/kustomization.yaml`, `code/ch12/2p1d/kustomization.yaml`의 hostPath도 함께 고칩니다.
- 가이드가 `llm-d-hf-token` 시크릿을 요구해 `run.sh`가 빈 값으로 만듭니다. 쓰는 모델은 게이트 모델이 아니라서 토큰 없이 받아집니다. 토큰이 필요하면 직접 시크릿을 만들고, 파일에는 남기지 마세요.
- 한 장이 GPU 4장을 모두 씁니다. 다음 장으로 가기 전에 `run.sh teardown`으로 모델 서버를 내리세요.

## 장 목록

| 장 | 주제 | 검증 경로 | GPU | 튜토리얼 | 노트북 |
|---|---|---|---|---|---|
| 1 | 대규모 언어 모델 추론의 계산 구조 | vLLM 단독 | 선택 | [ch01](code/ch01/README.md) | [01](notebooks/01_LLM_Inference_Compute_Structure.ipynb) |
| 2 | llm-d 아키텍처와 구성 요소 | — | 없음 | [ch02](code/ch02/README.md) | [02](notebooks/02_LLM_D_Architecture.ipynb) |
| 3 | 단일 노드 GPU 쿠버네티스 실습 환경 | 시뮬레이터 스모크 테스트 | 없음 | [ch03](code/ch03/README.md) | [03](notebooks/03_Single_Node_GPU_Kubernetes.ipynb) |
| 4 | 추론 벤치마크 방법론과 Prism 비교 | `standard-k8s` | 4 | [ch04](code/ch04/README.md) | [04](notebooks/04_Benchmark_Methodology.ipynb) |
| 5 | 최적화 기준선 라우팅 | `optimized-baseline` | 4 | [ch05](code/ch05/README.md) | [05](notebooks/05_Optimized_Baseline_Routing.ipynb) |
| 6 | 정밀 접두사 캐시 인지 라우팅 | `precise-prefix-cache-routing` | 4 | [ch06](code/ch06/README.md) | [06](notebooks/06_Precise_Prefix_Cache_Routing.ipynb) |
| 7 | 예측 지연 시간 기반 부하 분산 | `predicted-latency-routing` | 4 | [ch07](code/ch07/README.md) | [07](notebooks/07_Predicted_Latency_Routing.ipynb) |
| 8 | 흐름 제어와 다중 모델 라우팅 | `flow-control` | 4 | [ch08](code/ch08/README.md) | [08](notebooks/08_Flow_Control.ipynb) |
| 9 | 에이전트 인지형 서빙 | `agentic-api`, `turn-priority-fairness` | 4 | [ch09](code/ch09/README.md) | [09](notebooks/09_Agentic_Serving.ipynb) |
| 10 | 계층형 접두사 캐시 | `tiered-prefix-cache` | 4 | [ch10](code/ch10/README.md) | [10](notebooks/10_Tiered_Prefix_Cache.ipynb) |
| 11 | 피어 간 접두사 캐시 공유 | `p2p-kv-cache-sharing` | 4 | [ch11](code/ch11/README.md) | [11](notebooks/11_P2P_KV_Cache_Sharing.ipynb) |
| 12 | 프리필·디코드 분리 서빙 | `pd-disaggregation` | 4 | [ch12](code/ch12/README.md) | [12](notebooks/12_PD_Disaggregation.ipynb) |
| 13 | 와이드 전문가 병렬(단일 노드 축소) | `wide-ep-lws` | 4 | [ch13](code/ch13/README.md) | [13](notebooks/13_Wide_Expert_Parallelism.ipynb) |
| 14 | 워크로드 기반 자동 확장 | `workload-autoscaling` | 4 | [ch14](code/ch14/README.md) | [14](notebooks/14_Workload_Autoscaling.ipynb) |
| 15 | 배치 게이트웨이와 비동기 처리 | `batch-gateway`, `asynchronous-processing` | 4 | [ch15](code/ch15/README.md) | [15](notebooks/15_Batch_Gateway.ipynb) |
| 16 | 관측성과 무중단 운영 | `rollouts`, observability | 4 | [ch16](code/ch16/README.md) | [16](notebooks/16_Observability_and_Zero_Downtime_Operations.ipynb) |

## 공통 벤치마크와 굿풋

- 워크로드는 Prism 기준 워크로드(`h100_knee_ladder`)입니다. 공유 접두사 요청을 1~9 QPS 단계로 올리며, 정의는 `code/bench/*.yaml.in`에 있습니다.
- `code/bench/bench.sh`가 llm-d-benchmark로 하네스를 돌리고 결과를 Benchmark Report v0.2(`results/benchmark_report_v0.2,_stage_N_*.yaml`)로 바꿉니다.
- 굿풋은 TTFT ≤ 2000 ms이면서 TPOT ≤ 100 ms인 요청의 초당 처리 수입니다. 분모는 처리량과 같은 단계 실행 시간(BR v0.2 `duration`)입니다. 계산은 `code/goodput.py`, 장별 결과는 `code/chNN/goodput*.out`에 있습니다.
- 장별 효율을 한데 모은 표는 `python3 code/appendix_c.py`로 다시 만듭니다.

같은 서버에서 잰 굿풋 최고치(req/s)는 다음과 같습니다.

| 구성 | 굿풋 | 구성 | 굿풋 |
|---|---|---|---|
| vLLM + k8s Service (4장) | 2.56 | 계층형 캐시 HBM 대조군 (10장) | 3.71 |
| optimized-baseline (5장) | 3.64 | CPU 오프로드 native (10장) | 2.75 |
| optimized-baseline 보정 (5장) | 3.69 | CPU 오프로드 LMCache (10장) | 3.70 |
| 정밀 접두사 라우팅 (6장) | 3.78 | 토큰 인지 CPU 층 (11장) | 3.76 |
| 예측 지연 라우팅 (7장) | 3.77 | 피어 간 KV 공유 (11장) | 3.52 |
| 흐름 제어 게이트 99 (8장) | 2.58 | MoE TP4 → DP4/EP4 (13장) | 4.48 → 8.11 |

12장 P/D 분리 구성은 이 워크로드에서 SLO를 지킨 요청이 없어 굿풋이 0입니다. 원인과 한계는 튜토리얼에 적었습니다.

## 저장소 구조

```
setup/            호스트·클러스터 준비 스크립트 (00 은 sudo)
code/
  bench/          공통 벤치 하네스(bench.sh)와 워크로드, 요청별 CSV 변환
  components/     장들이 함께 쓰는 kustomize 컴포넌트(호스트 모델 캐시, 모델 서버)
  chNN/           장별 run.sh, values·kustomize 오버레이, 저장된 기록과 결과, README.md
  prism/          비교에 쓴 Prism 공개 run 번들(H100×8)
  nb/             노트북 원본(셀 목록 YAML). make_nb.py 가 실행해 notebooks/ 로 낸다
  compare.py      BR v0.2 결과와 Prism 번들을 같은 표·그래프로 비교
  goodput.py      요청별 CSV 에서 단계별 SLO 충족률·굿풋 계산
  theme.json      그래프 색·글꼴
notebooks/        장별 Jupyter 노트북 (실행 출력 포함)
figures/nb/       노트북이 만든 그래프
vendor/           (git 에 없음) setup/03 이 llm-d·llm-d-benchmark·llm-d-router 를 고정 커밋으로 받는다
```

## 빠진 것

- **원시 벤치 작업 공간**(`ws-*/…/workspace.tar.zst`, 장마다 0.3~0.8GB)은 용량 때문에 넣지 않았습니다. 요청별 CSV와 BR v0.2 결과는 들어 있습니다. `code/post.sh`로 요청별 CSV를 다시 만드는 셀은 `RUN_GPU=1`일 때만 돕니다.
- 13장 `ep4`·`tp4-probe`는 요청별 CSV가 남지 않아, 굿풋을 저장된 단계별 SLO 충족률에서 계산했습니다(오차 0.01 req/s 안쪽).
- 노트북 출력 중 굿풋 줄은 굿풋 분모를 고친 뒤 새 계산값으로 바꾼 것입니다. 실험 클러스터를 지운 뒤라 노트북 전체를 다시 실행하지는 않았습니다.

## 라이선스

[Apache License 2.0](LICENSE). `setup/03_llmd_prereqs.sh`가 받는 llm-d, llm-d-router, llm-d-benchmark는 각 저장소의 라이선스를 따릅니다.
