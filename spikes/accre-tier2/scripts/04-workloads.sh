#!/usr/bin/env bash
# Gateway + pool + routes (exported live objects), stub oracle, SLURM pods.
# Set SITE_COMPUTE_IP to the SLURM NodeAddr (L3 routable from gateway pods).
set -euo pipefail
cd "$(dirname "$0")/.."
export KUBECONFIG=${KUBECONFIG:-~/.kube/tier2.yaml}
: "${SITE_COMPUTE_IP:?export SITE_COMPUTE_IP=<SLURM NodeAddr, e.g. 172.28.0.3>}"
sed "s/172\.28\.0\.3/${SITE_COMPUTE_IP}/g" manifests/live/gatewayclass.yaml | kubectl apply -f -
kubectl apply -f manifests/live/configmap-fake-vllm-script.yaml
kubectl apply -f manifests/live/sa-epp.yaml -f manifests/live/rbac-epp.yaml -f manifests/live/epp-plugins-config.yaml
sed "s/172\.28\.0\.3/${SITE_COMPUTE_IP}/g" manifests/live/stack.yaml | kubectl apply -f -
sed "s/172\.28\.0\.3/${SITE_COMPUTE_IP}/g" manifests/endpoints-external.yaml | kubectl apply -f -
kubectl apply -f manifests/llama-endpoints.yaml
kubectl apply -f manifests/vk-slurm-vllm.yaml
echo "GATE workloads-applied; wait for pod tier2-vllm-cpu 1/1 (model download + ~30s warmup)"
# Drift #10 found on rebuild 12-06: the AIG xds-translator caches "custom backend
# not found" if InferencePools weren't resolvable when it started. One re-translation
# nudge after workloads land:
kubectl rollout restart deploy -n envoy-ai-gateway-system >/dev/null
kubectl rollout restart deploy -n envoy-gateway-system envoy-gateway >/dev/null
kubectl rollout status deploy -n envoy-gateway-system envoy-gateway --timeout=3m >/dev/null
echo GATE controllers-retranslated
