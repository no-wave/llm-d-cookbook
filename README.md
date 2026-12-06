# llm-d로 구축하는 분산 LLM 추론 서빙 with 쿠버네티스


<img src="https://github.com/no-wave/llm-d-cookbook/blob/main/llm-d_Book.png" width="500" height="707"/>


「llm-d로 구축하는 분산 LLM 추론 서빙 with 쿠버테니스」의 실행 튜토리얼과 Jupyter 노트북입니다.
llm-d v1.0의 검증 경로(well-lit path)를 GPU 서버 한 대 위의 쿠버네티스에 하나씩 올립니다.
같은 워크로드로 벤치마크를 돌려 Prism에 공개된 H100×8 결과와 견줍니다.

- **튜토리얼** — `code/chNN/README.md`: 장마다 배포 → 검증 → 벤치 → 정리 명령과 기대 결과를 적었습니다.
- **노트북** — `notebooks/NN_*.ipynb`: 같은 절차를 셀로 담았고, 책을 쓸 때 실제로 실행한 출력이 저장돼 있습니다.

## 책 소개

### llm-d는 무엇인가

[llm-d](https://github.com/llm-d/llm-d)는 쿠버네티스 위에서 대규모 언어 모델을 분산 서빙하는 오픈소스 스택입니다.
vLLM 모델 서버 앞에 추론 인지형 라우터(EPP)를 두고, Gateway API Inference Extension(GAIE)의 `InferencePool`로 모델 서버 묶음을 다룹니다.
라우터는 요청을 라운드로빈으로 나누지 않습니다. 접두사 캐시 적중, 대기열 길이, 예측 지연 같은 신호를 보고 파드를 고릅니다.
그 위에 KV 캐시 계층화, 프리필·디코드 분리, 전문가 병렬, 자동 확장 같은 기능을 「검증 경로」라는 배포 레시피로 묶어 제공합니다.

### 이 쿡북에서 하는 일

검증 경로 하나를 장 하나로 다룹니다. 장마다 같은 순서를 밟습니다.

1. 고정 커밋의 llm-d 가이드로 배포하고, 이 서버(H200×4)에 맞게 바꾼 부분은 kustomize 오버레이·values로 따로 둡니다.
2. 스모크 테스트로 라우터와 모델 서버가 제대로 붙었는지 확인합니다.
3. 공통 워크로드로 벤치마크를 돌리고 결과를 Benchmark Report v0.2로 남깁니다.
4. 굿풋(SLO를 지킨 초당 요청 수)을 계산하고, 4장의 k8s Service 기준선과 Prism 공개 결과에 견줍니다.
5. 모델 서버를 내려 GPU를 비웁니다.

잘된 결과만 싣지 않았습니다. 12장 P/D 분리처럼 이 하드웨어에서 이득이 없던 구성도 원인과 함께 남겼습니다.

### 이런 분께 맞습니다

- vLLM은 써 봤고, 여러 레플리카 앞의 라우팅·캐시·분리 서빙이 실제로 얼마나 차이를 내는지 숫자로 보고 싶은 분
- llm-d 공식 가이드를 GPU 8장 클러스터가 아닌 서버 한 대에서 따라 해 보려는 분
- GPU 없이 책의 실측 기록과 그래프를 직접 다시 만들어 보고 싶은 분

쿠버네티스 기본 개념(파드, 서비스, 헬름 차트)과 셸·파이썬을 읽을 수 있으면 충분합니다.

## 빠른 시작 (GPU 없이 5분)

저장된 실측 결과로 5장 그래프와 굿풋을 다시 만들어 봅니다. Python 3.11에서 확인했습니다.

```bash
git clone https://github.com/no-wave/llm-d-cookbook.git
cd llm-d-cookbook
python3 -m venv .venv && . .venv/bin/activate
pip install -r requirements.txt

# 4장 기준선과 5장 llm-d 라우팅을 한 그래프로 비교
MPLBACKEND=Agg python3 code/compare.py --out /tmp/ch05_knee.png \
  "k8s Service=code/ch04/results" "llm-d=code/ch05/default/results"

# 5장 단계별 SLO 충족률과 굿풋 (TTFT 2000 ms, TPOT 100 ms)
python3 code/goodput.py code/ch05/default/results/per_request.csv 2000 100
```

노트북으로 보려면 저장소 루트에서 `jupyter lab notebooks/`를 띄우고 `05_Optimized_Baseline_Routing.ipynb`를 엽니다.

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

## 사용법

### 장 하나를 따라가는 순서

1. **책의 해당 장 또는 튜토리얼을 읽습니다.** `code/chNN/README.md` 맨 위에 검증 경로, 필요한 GPU, 걸리는 시간, 네임스페이스가 있습니다.
2. **노트북을 `RUN_GPU=0`으로 엽니다.** 저장된 출력과 그래프로 무엇을 재는지 먼저 봅니다.
3. **GPU가 있다면 튜토리얼의 명령을 그대로 실행합니다.** 모두 저장소 루트에서 실행합니다.

   ```bash
   nvidia-smi                               # 다른 작업이 GPU를 쓰고 있지 않은지 먼저 확인
   bash code/ch05/run.sh deploy             # 배포와 스모크 테스트
   bash code/ch05/run.sh bench default      # 벤치 → code/ch05/default/results/
   bash code/ch05/run.sh teardown           # 모델 서버를 내려 GPU를 비운다
   ```

   `run.sh`의 하위 명령(`deploy`, `bench`, `teardown` 등)은 장마다 조금씩 다릅니다. 장별 README의 「실행」 절을 따르세요.
4. **결과를 비교합니다.** 새 결과는 저장된 결과와 같은 자리에 덮어씁니다. 저장본과 견주려면 실행 전에 `git stash`나 별도 브랜치를 쓰세요.

### 노트북 실행 모드

| 모드 | 띄우는 법 | 하는 일 |
|---|---|---|
| 다시 보기 (기본) | `jupyter lab notebooks/` | `code/chNN/`의 기록과 결과만 읽어 표·그래프·굿풋을 다시 만든다. GPU·클러스터 불필요 |
| 다시 재기 | `RUN_GPU=1 jupyter lab notebooks/` | 배포·벤치 셀이 `code/chNN/run.sh`를 부른다. 셀 하나가 1~2시간 걸릴 수 있다 |

노트북은 `code/nb/NN.yaml`의 셀 목록에서 만들어집니다. 셀을 고쳤다면 YAML을 고친 뒤 아래처럼 다시 만들면 전 셀을 실행해 출력까지 저장합니다.

```bash
python3 code/make_nb.py code/nb/05.yaml   # → notebooks/05_Optimized_Baseline_Routing.ipynb
```

### 결과를 직접 다루기

| 도구 | 쓰임 | 예 |
|---|---|---|
| `code/goodput.py` | 요청별 CSV에서 단계별 SLO 충족률과 굿풋 계산. SLO 상한을 바꿔 볼 수 있다 | `python3 code/goodput.py code/ch04/results/per_request.csv 1000 50` |
| `code/compare.py` | BR v0.2 결과 폴더와 Prism 번들(`code/prism/runs/*.json`)을 한 표·그래프로 비교 | `python3 code/compare.py --out out.png "H100x8=code/prism/runs/run-20260901-h100-standard-k8s.json" "H200x4=code/ch04/results"` |
| `code/appendix_c.py` | 4~16장 굿풋·효율 요약표와 `figures/nb/apC_efficiency.png`를 다시 만든다 | `python3 code/appendix_c.py` |
| `code/bench/bench.sh` | 공통 워크로드로 하네스를 돌리는 벤치 진입점. 보통은 `run.sh bench`가 부른다 | `WORKLOAD=<워크로드.yaml.in>`으로 워크로드를 바꿀 수 있다 |

그래프 색·글꼴은 `code/theme.json`에서 옵니다. 다른 테마 파일을 쓰려면 `COOKBOOK_THEME=<경로>`를 지정합니다.

### 다른 하드웨어에서 돌릴 때

- **GPU 종류가 다르면** 숫자가 달라집니다. 특히 GPU 메모리가 작으면 KV 캐시에 쓸 자리가 줄어, 지연이 꺾이는 QPS 단계가 달라질 수 있습니다.
- **GPU가 4장보다 적으면** 장별 kustomize 오버레이에서 레플리카 수나 텐서 병렬 크기를 줄여야 합니다. 이때는 저장된 결과와 직접 견주지 말고 같은 서버에서 4장 기준선을 다시 재서 비교하세요.
- **k3s가 아닌 클러스터**(kubeadm, EKS 등)에서는 `setup/00`과 `setup/02`를 건너뛰고 GPU Operator와 기본 StorageClass를 직접 준비합니다. 모델 캐시는 hostPath라서 노드가 여럿이면 PVC로 바꿔야 합니다.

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

## 문제 해결

| 증상 | 확인할 것 |
|---|---|
| 노트북 셀이 `code/...` 파일을 못 찾는다 | Jupyter를 저장소 루트에서 띄웠는지 확인합니다. 노트북의 작업 폴더는 저장소 루트입니다 |
| 5·13·14장 일부 셀이 `yq`·`kubectl`이 없다며 실패한다 | `yq`는 `bash setup/01_client_tools.sh`가 `~/.local/bin`에 받습니다(PATH에 추가). `kubectl`은 `setup/00`이 설치하는 k3s에 들어 있습니다 |
| `vendor/...`가 없다는 오류 | `bash setup/03_llmd_prereqs.sh`가 고정 커밋으로 클론합니다. GPU 실측 경로에서만 필요합니다 |
| 모델 서버 파드가 `Pending`에 머문다 | 앞 장의 모델 서버가 GPU를 잡고 있는지 봅니다. `kubectl get pods -A`로 찾아 그 장의 `run.sh teardown`을 실행합니다 |
| 모델 서버가 `CrashLoopBackOff`, 로그에 다운로드 오류 | `MODEL_CACHE` 경로에 모델이 받아졌는지, kustomization의 hostPath가 같은 경로인지 확인합니다 |
| 벤치 결과가 저장본과 크게 다르다 | 하드웨어·드라이버·vLLM 이미지 태그를 [실습 환경](#실습-환경) 표와 견줍니다. 같은 서버에서도 실행마다 몇 % 흔들립니다 |

## 빠진 것

- **원시 벤치 작업 공간**(`ws-*/…/workspace.tar.zst`, 장마다 0.3~0.8GB)은 용량 때문에 넣지 않았습니다. 요청별 CSV와 BR v0.2 결과는 들어 있습니다. `code/post.sh`로 요청별 CSV를 다시 만드는 셀은 `RUN_GPU=1`일 때만 돕니다.
- 13장 `ep4`·`tp4-probe`는 요청별 CSV가 남지 않아, 굿풋을 저장된 단계별 SLO 충족률에서 계산했습니다(오차 0.01 req/s 안쪽).
- 노트북 출력 중 굿풋 줄은 굿풋 분모를 고친 뒤 새 계산값으로 바꾼 것입니다. 실험 클러스터를 지운 뒤라 노트북 전체를 다시 실행하지는 않았습니다.

## 라이선스

[Apache License 2.0](LICENSE). `setup/03_llmd_prereqs.sh`가 받는 llm-d, llm-d-router, llm-d-benchmark는 각 저장소의 라이선스를 따릅니다.
