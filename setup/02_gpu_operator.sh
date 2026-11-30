#!/usr/bin/env bash
# NVIDIA GPU Operator — 호스트 드라이버를 그대로 쓰고(driver.enabled=false) toolkit 만 k3s containerd 에 붙인다.
set -euo pipefail
export PATH=~/.local/bin:$PATH
helm repo add nvidia https://helm.ngc.nvidia.com/nvidia && helm repo update
K3S_CTD=/var/lib/rancher/k3s/agent/etc/containerd/config.toml
helm upgrade --install gpu-operator nvidia/gpu-operator --version v26.7.2 \
  -n gpu-operator --create-namespace \
  --set driver.enabled=false \
  --set toolkit.env[0].name=CONTAINERD_CONFIG       --set toolkit.env[0].value=$K3S_CTD \
  --set toolkit.env[1].name=CONTAINERD_SOCKET       --set toolkit.env[1].value=/run/k3s/containerd/containerd.sock \
  --set toolkit.env[2].name=RUNTIME_CONFIG_SOURCE   --set toolkit.env[2].value=file=$K3S_CTD \
  --wait --timeout 15m
# toolkit 이 containerd 설정을 바꾸면 k3s 가 한 번 재시작한다. GPU 가 잡힐 때까지 기다린다.
until [ "$(kubectl get node -o jsonpath='{.items[0].status.allocatable.nvidia\.com/gpu}' 2>/dev/null)" -gt 0 ] 2>/dev/null; do sleep 10; done
kubectl get node -o jsonpath='{.items[0].status.allocatable.nvidia\.com/gpu}{"\n"}'
