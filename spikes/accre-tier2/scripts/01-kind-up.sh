#!/usr/bin/env bash
# Create the kind cluster for the Tier-2 spike.
# REBUILD = `kind delete cluster --name ${KIND_NAME:-tier2}` then re-run this.
# (Drift lesson from the scripted rebuilds: exiting 0 when the cluster already
# exists turns a "rebuild" into a silent no-op against a STALE cluster — always
# delete explicitly first.)
set -euo pipefail
cd "$(dirname "$0")"
KIND_NAME=${KIND_NAME:-tier2}
export KUBECONFIG=${KUBECONFIG:-$HOME/.kube/$KIND_NAME.yaml}
kind get clusters | grep -qx "$KIND_NAME" || kind create cluster --name "$KIND_NAME" --config kind-config.yaml
kubectl wait --for=condition=Ready nodes --all --timeout=300s
echo GATE kind-ready

# Drift #8 found on rebuild 12-06: SLURM jobs from a previous cluster SURVIVE
# `kind delete` — they keep the node allocated and hostPort 8000 bound. Cancel
# interLink jobs (named <pod-uuid>) before rebuilding:
squeue -h -o '%i %j' 2>/dev/null | grep -E '^[0-9]+ [0-9a-f]{8}-' | awk '{print $1}' | xargs -r scancel && echo "cancelled stale interLink SLURM jobs" || true
