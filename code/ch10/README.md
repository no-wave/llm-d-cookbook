# 10장 계층형 접두사 캐시

- **검증 경로**: `tiered-prefix-cache`
- **GPU**: 4장, 호스트 메모리 600~800 GiB
- **네임스페이스**: `llm-d-tiered-prefix-cache`
- **노트북**: [`notebooks/10_Tiered_Prefix_Cache.ipynb`](../../notebooks/10_Tiered_Prefix_Cache.ipynb)

## 무엇을 하는가

HBM에서 밀려난 KV 블록을 CPU 메모리로 내렸다가 다시 씁니다. native 오프로드와 LMCache 커넥터를 HBM 대조군과 비교합니다.

## 실행

명령은 저장소 루트에서 실행합니다. 먼저 [README](../../README.md)의 환경 준비(setup/00~03)를 마쳐야 합니다.

```bash
bash code/ch10/run.sh deploy native-cpu          # 또는 lmcache-cpu
bash code/ch10/run.sh verify                     # 공유 접두사 요청 10개 뒤 파드별 오프로드 지표
bash code/ch10/run.sh bench native-cpu
bash code/ch10/run.sh teardown native-cpu
```

## 결과 파일

이 폴더에 책을 쓸 때 잰 기록이 들어 있습니다. 노트북은 기본값(`RUN_GPU=0`)에서 이 파일들로 표와 그래프를 다시 만듭니다.

- `hbm-only/`, `native-cpu/`, `lmcache-cpu/`, `goodput_*.out` (HBM 3.71, native 2.75, LMCache 3.70)
