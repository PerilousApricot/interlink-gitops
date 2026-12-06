#!/usr/bin/env bash
# interLink virtual-node 0.6.2 -> local slurmctld. Edit ../values/interlink-values.host.yaml first
# (slurmctld address, jobs dir, apptainer options; tunnel ON; customTemplate named ports).
set -euo pipefail
cd "$(dirname "$0")/.."
export KUBECONFIG=${KUBECONFIG:-~/.kube/tier2.yaml}
# PREREQ (drift #2 found on rebuild 12-06): the interLink SLURM plugin runs on the
# HOST (not in-cluster) and must be listening on :4000 (kind bridge 172.18.0.1).
# See ../plugin/{start-plugin.sh,SlurmConfig.yaml,resources.sh,env.sh} for the host
# side; adapt paths/slurm.conf in env.sh per site, then:
ss -tln | grep -q ':4000 ' || { echo "start the host plugin first (plugin/start-plugin.sh)"; exit 1; }
helm upgrade -i virtual-node oci://ghcr.io/interlink-hq/interlink-helm-chart/interlink \
  --version 0.6.2 -n interlink --create-namespace -f values/interlink-values.host.yaml
# VK kubelet CSRs need approval (manual/ArgoCD flow — see docs/mustard-bringup.md):
kubectl certificate approve $(kubectl get csr -o name) 2>/dev/null || true
kubectl wait --for=condition=Ready node/interlink-slurm-node --timeout=5m
echo GATE vk-ready
