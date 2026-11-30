# 3장 단일 노드 GPU 쿠버네티스 실습 환경의 구축

- **검증 경로**: 시뮬레이터 스모크 테스트
- **GPU**: 없음
- **네임스페이스**: `llm-d-sim`
- **노트북**: [`notebooks/03_Single_Node_GPU_Kubernetes.ipynb`](../../notebooks/03_Single_Node_GPU_Kubernetes.ipynb)

## 무엇을 하는가

k3s, GPU Operator, 클라이언트 도구, llm-d CRD를 설치합니다. 그다음 llm-d-inference-sim 두 벌 앞에 Router를 올려 요청이 라우터를 거쳐 고르게 나뉘는지 확인합니다.

## 실행

명령은 저장소 루트에서 실행합니다. 먼저 [README](../../README.md)의 환경 준비(setup/00~03)를 마쳐야 합니다.

```bash
sudo bash setup/00_host_sudo.sh
bash setup/01_client_tools.sh
bash setup/02_gpu_operator.sh
bash setup/03_llmd_prereqs.sh
bash code/ch03/run.sh          # 시뮬레이터 + Router 배포, 요청 4건과 분산 확인
```
노트북은 기본값에서 설치가 끝난 클러스터 상태만 읽습니다. 설치 셀은 `RUN_INSTALL=1`일 때만 돌고, sudo 스크립트는 터미널에서 직접 실행합니다.

## 결과 파일

이 폴더에 책을 쓸 때 잰 기록이 들어 있습니다. 노트북은 기본값(`RUN_GPU=0`)에서 이 파일들로 표와 그래프를 다시 만듭니다.

- `run.log`, `env_outputs.txt`
