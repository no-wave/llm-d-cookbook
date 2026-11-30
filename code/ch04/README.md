# 4장 추론 벤치마크 방법론과 Prism 결과 비교

- **검증 경로**: `standard-k8s`
- **GPU**: 4장 (약 2시간)
- **네임스페이스**: `llm-d-std-k8s`
- **노트북**: [`notebooks/04_Benchmark_Methodology.ipynb`](../../notebooks/04_Benchmark_Methodology.ipynb)

## 무엇을 하는가

기준선입니다. vLLM(Qwen3-32B-FP8, TP2 × 2) 앞에 일반 k8s Service(라운드로빈)만 두고 `h100_knee_ladder` 워크로드를 겁니다. 결과를 BR v0.2로 바꾸고 Prism 공개 run(H100×8)과 견주며, 굿풋 SLO(TTFT ≤ 2 s, TPOT ≤ 100 ms)를 정합니다.

## 실행

명령은 저장소 루트에서 실행합니다. 먼저 [README](../../README.md)의 환경 준비(setup/00~03)를 마쳐야 합니다.

```bash
bash code/ch04/run.sh                         # 배포 → 스모크 → 벤치 → 정리 (KEEP=1 이면 남겨 둔다)
python3 code/compare.py --out figures/nb/ch04_knee.png "H200x4 k8s Service=code/ch04/results" \
  "H100x8 k8s Service=code/prism/runs/run-20260901-h100-standard-k8s.json"
python3 code/goodput.py code/ch04/results/per_request.csv
```

## 결과 파일

이 폴더에 책을 쓸 때 잰 기록이 들어 있습니다. 노트북은 기본값(`RUN_GPU=0`)에서 이 파일들로 표와 그래프를 다시 만듭니다.

- `results/` (BR v0.2, `per_request.csv`), `compare.out`, `goodput.out` — 굿풋 최고치 2.56 req/s
