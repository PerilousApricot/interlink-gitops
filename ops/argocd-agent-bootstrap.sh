#!/usr/bin/env bash
# ArgoCD agent bootstrap for the mustard site (run as a hlb-ArgoCD admin,
# i.e. root@mustard with the k3s kubeconfig). Idempotent.
# Gives the Hermes agent a 7-day, 2-app-scoped ArgoCD API token:
#   get+sync on interlink-platform + interlink (project default, controller
#   namespace hlb), logs on the interlink namespace. NO other rights; revoke:
#     kubectl -n hlb patch cm argocd-cm --type merge -p '{"data":{"accounts.agent":"apiKey,disabled"}}'
# Notes (all verified on mustard's Argo CD v3.6.3; sources: server/account/
# account.go CanI + util/security.RBACName):
#  - applications is PROJECT-SCOPED and the server NORMALIZES the RBAC object:
#    apps living in the controller's own namespace collapse to
#    `<project>/<app-name>` (e.g. default/interlink). `<proj>/<ns>/<name>` and
#    `<ns>/<name>` rule objects NEVER match for same-namespace apps.
#    logs is NOT project-scoped: use `<project>/<resource-ns>/<app-name>`.
#  - casbin does NOT trim whitespace inside rule tokens: single spaces only,
#    no column alignment, no trailing spaces (padding silently 403s).
#  - casbin subject for an apiKey token is the BARE account name (`agent`),
#    NOT the JWT sub `agent:apiKey` (v3 uses claims.Username). Proven by A/B:
#    a byte-identical logs rule flipped yes->no exactly when the bare-agent
#    line was removed. `g, agent:apiKey, role:x` bindings never match either.
#  - v3 has no offline `argocd admin account generate-token`; mint via the API
#    using the initial admin password, inside the argocd image.
#  - verify with: GET /api/v1/account/can-i/{resource}/{action}/{subresource}
#    using the agent token (authoritative yes/no per object).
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
    p, agent, applications, get, default/interlink-platform, allow
    p, agent, applications, get, default/interlink, allow
    p, agent, applications, sync, default/interlink-platform, allow
    p, agent, applications, sync, default/interlink, allow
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
echo "Paste the eyJ... token to the agent if the old one expires. Revoke:"
echo "  kubectl -n $NS patch cm argocd-cm --type merge -p '{\"data\":{\"accounts.agent\":\"apiKey,disabled\"}}'"
