#!/usr/bin/env bash
# Gateway + pool + routes (exported live objects), stub oracle, SLURM pods.
# Set SITE_COMPUTE_IP to the SLURM NodeAddr (L3 routable from gateway pods).
set -euo pipefail
cd "$(dirname "$0")/.."
export KUBECONFIG=${KUBECONFIG:-~/.kube/tier2.yaml}
: "${SITE_COMPUTE_IP:?export SITE_COMPUTE_IP=<SLURM NodeAddr, e.g. 172.28.0.3>}"
sed "s/172\.28\.0\.3/${SITE_COMPUTE_IP}/g" manifests/live/gatewayclass.yaml | kubectl apply -f -
kubectl apply -f manifests/live/configmap-fake-vllm-script.yaml
sed "s/172\.28\.0\.3/${SITE_COMPUTE_IP}/g" manifests/live/stack.yaml | kubectl apply -f -
kubectl apply -f manifests/vk-slurm-vllm.yaml
echo "GATE workloads-applied; wait for pod tier2-vllm-cpu 1/1 (model download + ~30s warmup)"
