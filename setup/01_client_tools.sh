#!/usr/bin/env bash
# 클라이언트 도구 — sudo 없이 ~/.local/bin 에 둔다. helm 은 llm-d client-setup 이 고정한 v3.19.0.
set -euo pipefail
B=~/.local/bin; mkdir -p $B; T=$(mktemp -d); cd $T
wget -q https://get.helm.sh/helm-v3.19.0-linux-amd64.tar.gz && tar xzf helm-*.tar.gz && cp linux-amd64/helm $B/
wget -q -O $B/yq https://github.com/mikefarah/yq/releases/download/v4.54.3/yq_linux_amd64 && chmod +x $B/yq
wget -q https://github.com/helmfile/helmfile/releases/download/v1.8.4/helmfile_1.8.4_linux_amd64.tar.gz && tar xzf helmfile_*.tar.gz helmfile && cp helmfile $B/
wget -q https://github.com/kubernetes-sigs/kustomize/releases/download/kustomize%2Fv5.8.3/kustomize_v5.8.3_linux_amd64.tar.gz && tar xzf kustomize_*.tar.gz && cp kustomize $B/
helm version --short; yq --version; helmfile --version; kustomize version
