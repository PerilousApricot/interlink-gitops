#!/usr/bin/env bash
# Recreate the kind cluster used by the Tier-2 spike.
set -euo pipefail
cd "$(dirname "$0")"
kind get clusters | grep -qx tier2 && { echo "cluster tier2 exists"; exit 0; }
kind create cluster --name tier2 --config kind-config.yaml
kubectl --kubeconfig ~/.kube/tier2.yaml wait --for=condition=Ready nodes --all --timeout=300s
echo GATE kind-ready
