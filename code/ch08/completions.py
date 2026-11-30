"""8장 — 실행마다 테넌트별로 끝까지 받은 응답과 중간에 끊긴 응답을 센다.

진행 중 퇴출은 이미 스트리밍 중인 응답을 끊는다. 클라이언트는 HTTP 200 을 받은 뒤 스트림이 일찍 끝나므로
상태만 보면 성공처럼 보인다. 출력 1000 토큰 가운데 990 청크 이상 받았으면 끝까지 받은 것으로 센다.
사용: python3 completions.py <실행 폴더> [...]
"""
import csv, sys

for d in sys.argv[1:]:
    rows = [r for r in csv.DictReader(open(f"{d}/requests.csv")) if r["status"] == "ok"]
    for t in sorted({r["tenant"] for r in rows}):
        rs = [r for r in rows if r["tenant"] == t]
        full = sum(int(r["chunks"]) >= 990 for r in rs)
        print(f"{d:22} {t}  http200={len(rs):5}  full={full:5}  cut={len(rs) - full:4}")
