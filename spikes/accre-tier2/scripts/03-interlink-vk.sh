#!/usr/bin/env bash
# interLink virtual-node 0.6.2 -> local slurmctld. Edit ../values/interlink-values.host.yaml first
# (slurmctld address, jobs dir, apptainer options; tunnel ON; customTemplate named ports).
set -euo pipefail
cd "$(dirname "$0")/.."
export KUBECONFIG=${KUBECONFIG:-~/.kube/tier2.yaml}
helm upgrade -i virtual-node oci://ghcr.io/interlink-hq/interlink-helm-chart/interlink \
  --version 0.6.2 -n interlink --create-namespace -f values/interlink-values.host.yaml
# VK kubelet CSRs need approval (manual/ArgoCD flow — see docs/mustard-bringup.md):
kubectl certificate approve $(kubectl get csr -o name) 2>/dev/null || true
kubectl wait --for=condition=Ready node/interlink-slurm-node --timeout=5m
echo GATE vk-ready
