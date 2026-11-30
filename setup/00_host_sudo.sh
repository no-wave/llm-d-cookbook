#!/usr/bin/env bash
# 실습 호스트 준비 — sudo 가 필요한 단계만 모았다.
# 실행: sudo bash setup/00_host_sudo.sh
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "sudo 로 실행하세요"; exit 1; }
TARGET_USER="${SUDO_USER:-user}"

echo "== 1. apt 패키지 (curl, jq, TeX, LibreOffice)"
apt-get update -q
DEBIAN_FRONTEND=noninteractive apt-get install -y -q curl jq git openssl

echo "== 2. 커널 파라미터 (inotify·파일 핸들 — k8s 다중 파드에서 자주 부족)"
cat > /etc/sysctl.d/90-llm-d-cookbook.conf <<'S'
fs.inotify.max_user_instances = 8192
fs.inotify.max_user_watches = 1048576
fs.file-max = 2097152
S
sysctl --system >/dev/null

echo "== 3. k3s (단일 노드, Traefik·servicelb 끔 — llm-d 의 Envoy/Gateway 와 겹치지 않게)"
curl -sfL https://get.k3s.io | INSTALL_K3S_CHANNEL=stable sh -s - \
  --disable traefik --disable servicelb \
  --write-kubeconfig-mode 644 \
  --kubelet-arg=max-pods=250

echo "== 4. kubeconfig 를 ${TARGET_USER} 에게"
H=$(getent passwd "$TARGET_USER" | cut -d: -f6)
install -d -o "$TARGET_USER" -g "$TARGET_USER" "$H/.kube"
install -m 600 -o "$TARGET_USER" -g "$TARGET_USER" /etc/rancher/k3s/k3s.yaml "$H/.kube/config"

echo "== 5. 공용 모델 캐시 (모든 장의 파드가 hostPath 로 공유한다)"
MODEL_CACHE="${MODEL_CACHE:-/var/lib/llm-d-cookbook/model-cache}"
install -d -m 777 "$MODEL_CACHE" "$MODEL_CACHE/hub"

echo "== 확인"
k3s --version | head -1
k3s kubectl get nodes -o wide
echo "완료. 이후 단계(helm·GPU Operator·llm-d)는 sudo 없이 진행합니다."
