# 11장 피어 간 접두사 캐시 공유

- **검증 경로**: `p2p-kv-cache-sharing` (실험 기능)
- **GPU**: 4장, 호스트 메모리 600 GiB 이상
- **네임스페이스**: `llm-d-p2p-kv-cache-sharing`
- **노트북**: [`notebooks/11_P2P_KV_Cache_Sharing.ipynb`](../../notebooks/11_P2P_KV_Cache_Sharing.ipynb)

## 무엇을 하는가

소비 파드가 피어의 CPU 층에서 접두사 KV를 NIXL(TCP)로 끌어옵니다. 끌어오기와 재계산의 손익분기를 보정한 뒤, 끌어오기를 끈 토큰 인지 CPU 층과 비교합니다.

## 실행

명령은 저장소 루트에서 실행합니다. 먼저 [README](../../README.md)의 환경 준비(setup/00~03)를 마쳐야 합니다.

```bash
bash code/ch11/run.sh deploy p2p                 # 또는 nopull
bash code/ch11/run.sh verify
bash code/ch11/run.sh calibrate                  # → calibrate.out
bash code/ch11/run.sh bench p2p
bash code/ch11/run.sh bench nopull
bash code/ch11/run.sh teardown
```

## 결과 파일

이 폴더에 책을 쓸 때 잰 기록이 들어 있습니다. 노트북은 기본값(`RUN_GPU=0`)에서 이 파일들로 표와 그래프를 다시 만듭니다.

- `p2p/`, `nopull/`, `goodput_p2p.out`(3.52), `goodput_nopull.out`(3.76)
