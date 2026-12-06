#!/usr/bin/env bash
# Recreate the kind cluster used by the Tier-2 spike.
set -euo pipefail
cd "$(dirname "$0")"
kind get clusters | grep -qx tier2 && { echo "cluster tier2 exists"; exit 0; }
kind create cluster --name tier2 --config kind-config.yaml
kubectl --kubeconfig ~/.kube/tier2.yaml wait --for=condition=Ready nodes --all --timeout=300s
echo GATE kind-ready

# Drift #8 found on rebuild 12-06: SLURM jobs from a previous cluster SURVIVE
# `kind delete` — they keep the node allocated and hostPort 8000 bound. Cancel
# interLink jobs (named <pod-uuid>) before rebuilding:
squeue -h -o '%i %j' 2>/dev/null | grep -E '^[0-9]+ [0-9a-f]{8}-' | awk '{print $1}' | xargs -r scancel && echo "cancelled stale interLink SLURM jobs" || true
