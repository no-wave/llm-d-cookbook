# 9장 에이전트 인지형 서빙

- **검증 경로**: `agentic-api`, `turn-priority-fairness`
- **GPU**: 4장 (갈래마다 약 2시간 40분)
- **네임스페이스**: `llm-d-turn-priority`
- **노트북**: [`notebooks/09_Agentic_Serving.ipynb`](../../notebooks/09_Agentic_Serving.ipynb)

## 무엇을 하는가

agentic-api(Responses API, `previous_response_id`)를 배포해 검증하고, 대화 깊이 순 디스패치(턴 우선순위)와 FCFS를 같은 스택에서 비교합니다.

## 실행

명령은 저장소 루트에서 실행합니다. 먼저 [README](../../README.md)의 환경 준비(setup/00~03)를 마쳐야 합니다.

```bash
# agentic-api 는 떠 있는 라우터 앞에 얹는다(기본: 8장 flow-control, NAMESPACE·ROUTER 로 바꾼다)
bash code/ch09/agentic.sh deploy                 # agentic-api + Postgres(비밀번호는 무작위 생성해 Secret 에만 둔다)
bash code/ch09/agentic.sh verify
bash code/ch09/run.sh deploy
bash code/ch09/run.sh router turn && bash code/ch09/run.sh verify && bash code/ch09/run.sh bench turn
bash code/ch09/run.sh reset                      # 갈래 사이에 vLLM 캐시 비우기
bash code/ch09/run.sh router fcfs && bash code/ch09/run.sh bench fcfs
python3 code/ch09/summarize.py turn fcfs         # → summarize.out
bash code/ch09/run.sh teardown
```
GPU 4장을 쓰는 단일 레플리카라 `strategy: Recreate`로 둡니다. 9000초 워크로드라 `WAIT_TIMEOUT`을 늘려 bench.sh를 부릅니다.

## 결과 파일

이 폴더에 책을 쓸 때 잰 기록이 들어 있습니다. 노트북은 기본값(`RUN_GPU=0`)에서 이 파일들로 표와 그래프를 다시 만듭니다.

- `turn/`, `fcfs/`, `summarize.out`, `sessions.out`
