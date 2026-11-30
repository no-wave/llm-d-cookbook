"""구성별 굿풋 최고치와 그때의 목표 QPS. goodput*.out(처리량과 같은 분모)을 읽는다."""
import glob, os, re
R = os.path.dirname(os.path.abspath(__file__))
RATE = {1:1.0,2:2.0,3:3.0,4:4.0,5:4.5,6:5.0,7:5.5,8:6.0,9:6.5,10:7.0,11:8.0,12:9.0}
C = [("k8s Service","ch04/results","ch04/goodput.out"),("optimized-baseline","ch05/default/results","ch05/goodput_default.out"),
 ("baseline calibrated","ch05/calibrated/results","ch05/goodput_calibrated.out"),("precise","ch06/precise/results","ch06/goodput_precise.out"),
 ("predicted","ch07/predicted/results","ch07/goodput_predicted.out"),("flow gate99","ch08/ladder-on/results","ch08/goodput_ladder.out"),
 ("tiered HBM","ch10/hbm-only/results","ch10/goodput_hbm-only.out"),("native CPU","ch10/native-cpu/results","ch10/goodput_native-cpu.out"),
 ("LMCache","ch10/lmcache-cpu/results","ch10/goodput_lmcache-cpu.out"),("token-aware","ch11/nopull/results","ch11/goodput_nopull.out"),
 ("P2P","ch11/p2p/results","ch11/goodput_p2p.out"),("MoE TP4","ch13/tp4/results","ch13/goodput_tp4.out"),("MoE EP4","ch13/ep4/results","ch13/goodput_ep4.out")]
def dur(d, s):
    t = open(f"{R}/{d}/benchmark_report_v0.2,_stage_{s}_lifecycle_metrics.json.yaml").read()
    m = re.search(r"duration: PT(?:(\d+)H)?(?:(\d+)M)?([\d.]+)S", t)
    return int(m.group(1) or 0)*3600 + int(m.group(2) or 0)*60 + float(m.group(3))
if __name__ == "__main__":
    for name, d, g in C:
        rows = {int(p[0]): float(p[4]) for p in map(str.split, open(f"{R}/{g}")) if p and p[0].isdigit() and int(p[0]) >= 1}
        b = max(rows, key=rows.get)
        print(f"{name:20s} {rows[b]:.2f} @ {RATE[b]}")
