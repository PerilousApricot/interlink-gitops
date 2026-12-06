#!/usr/bin/env bash
# Envoy Gateway v1.10.0 + Envoy AI Gateway v1.3.0 (sequence per aigateway.envoyproxy.io docs).
set -euo pipefail
cd "$(dirname "$0")/.."
export KUBECONFIG=${KUBECONFIG:-~/.kube/tier2.yaml}
helm template eg-crds oci://docker.io/envoyproxy/gateway-crds-helm \
  --version v1.10.0 --set crds.gatewayAPI.enabled=true --set crds.envoyGateway.enabled=true \
  | kubectl apply --force-conflicts --server-side -f -
helm upgrade -i eg oci://docker.io/envoyproxy/gateway-helm --version v1.10.0 \
  -n envoy-gateway-system --create-namespace -f values/eg.yaml
kubectl -n envoy-gateway-system rollout status deployment/envoy-gateway --timeout=3m
helm upgrade -i aieg-crd oci://docker.io/envoyproxy/ai-gateway-crds-helm \
  --version v1.3.0 -n envoy-ai-gateway-system --create-namespace
helm upgrade -i aieg oci://docker.io/envoyproxy/ai-gateway-helm \
  --version v1.3.0 -n envoy-ai-gateway-system
kubectl -n envoy-ai-gateway-system rollout status deployment/ai-gateway-controller --timeout=3m
# NOTE: if eg was installed BEFORE aieg, restart eg once (BackendNotFound fix learned on 12-05):
kubectl -n envoy-gateway-system rollout restart deployment/envoy-gateway
# Gateway API Inference Extension CRDs (drift #1 found on rebuild 12-06: the AIG
# charts do NOT bundle GIE CRDs; original build got them via the upstream release):
kubectl apply -f https://github.com/kubernetes-sigs/gateway-api-inference-extension/releases/download/v1.0.1/manifests.yaml
kubectl wait --timeout=2m -n envoy-gateway-system deployment/envoy-gateway --for=condition=Available
echo GATE gateway-stack-ready
