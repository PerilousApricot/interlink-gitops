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
# VK kubelet needs TWO CSR rounds (client cert at startup, then serving cert),
# and the node object appears only after them — poll (plain `kubectl wait` on a
# not-yet-existing node errors immediately; blanket-approve races the rounds):
for i in $(seq 1 24); do
  kubectl get csr -o name 2>/dev/null | xargs -r kubectl certificate approve >/dev/null 2>&1
  ST=$(kubectl get node interlink-slurm-node -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || true)
  [ "$ST" = "True" ] && break
  sleep 5
done
kubectl wait --for=condition=Ready node/interlink-slurm-node --timeout=2m
echo GATE vk-ready
