#!/usr/bin/env bash
# ArgoCD agent bootstrap for the mustard site (run as a hlb-ArgoCD admin,
# i.e. root@mustard with the k3s kubeconfig). Idempotent.
# Gives the Hermes agent a 7-day, 2-app-scoped ArgoCD API token:
#   get+sync on hlb/interlink-platform + hlb/interlink, logs on the interlink
#   namespace. NO other rights; revoke by disabling the account (step 4 at the
#   bottom) or letting the token expire.
# Notes (all verified on mustard's Argo CD v3.6.3):
#  - v3 RBAC object = <project>/<app-ns>/<app-name>; 1- and 2-segment forms
#    silently 403.
#  - Role indirection (g -> role) did NOT bind on this server; rules must name
#    the subject directly (both agent:apiKey and agent spellings included).
#  - v3 has no offline `argocd admin account generate-token`; token minting
#    goes through the API using the initial admin password, inside the argocd
#    image (no local CLI needed).
set -euo pipefail

NS=hlb
URL=argocd-home.smelt-pride.ts.net
IMG=quay.io/argoproj/argocd:v3.6.3
KCTL="kubectl -n $NS"

echo "== 1/3 agent account + scoped policy (replaces argocd-cm/rbac-cm keys)"
$KCTL patch cm argocd-cm --type merge -p '
data:
  accounts.agent: apiKey'
$KCTL patch cm argocd-rbac-cm --type merge -p '
data:
  policy.csv: |
    p, agent:apiKey, applications, get,  default/hlb/interlink-platform, allow
    p, agent:apiKey, applications, get,  default/hlb/interlink,          allow
    p, agent:apiKey, applications, sync, default/hlb/interlink-platform, allow
    p, agent:apiKey, applications, sync, default/hlb/interlink,          allow
    p, agent:apiKey, logs, get, default/interlink/interlink, allow
    p, agent, applications, get,  default/hlb/interlink-platform, allow
    p, agent, applications, get,  default/hlb/interlink,          allow
    p, agent, applications, sync, default/hlb/interlink-platform, allow
    p, agent, applications, sync, default/hlb/interlink,          allow
    p, agent, logs, get, default/interlink/interlink, allow'

echo "== 2/3 wait for the agent account to appear in argocd-cm view"
for i in $(seq 1 10); do
  $KCTL get cm argocd-cm -o yaml | grep -q 'accounts.agent' && break; sleep 2
done

echo "== 3/3 mint 7-day token via the API (admin login inside the argocd image)"
# password piped via stdin: no assignment line, no argv exposure
docker run --rm -i "$IMG" sh -c \
  "read -r INIT; argocd login $URL --grpc-web --username admin --password \"\$INIT\" >/dev/null && \
   argocd account generate-token --account agent --expires-in 168h" \
  < <($KCTL get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d)

echo
echo "Paste the eyJ... token to the agent. Revoke anytime:"
echo "  kubectl -n $NS patch cm argocd-cm --type merge -p '{\"data\":{\"accounts.agent\":\"apiKey,disabled\"}}'"
