#!/usr/bin/env bash
# Full rollback of the interLink deployment. Idempotent — every step tolerates
# "not present". Nothing here touches anything outside the names below.
#
#   ./rollback.sh k8s    # run against the work cluster (kubeconfig context!)
#   ./rollback.sh host   # run on the SLURM submit host (handles BOTH install variants)
set -uo pipefail

k8s_rollback() {
  # If the app is managed by ArgoCD, delete the Application FIRST (kubectl
  # delete application interlink -n argocd) — otherwise selfHeal re-creates
  # everything this function tears down.
  echo "! context: $(kubectl config current-context)"
  kubectl delete -f manifests/csr-approver.yaml --ignore-not-found
  # --no-hooks: the chart's pre-delete hook image is bitnami/kubectl, which no
  # longer exists on Docker Hub (catalog purged) — the hook can never run.
  helm uninstall interlink -n interlink --no-hooks 2>/dev/null || true
  # chart's pre-delete hook drains the VK; the node object should follow. If it lingers:
  kubectl delete node interlink-slurm-node --ignore-not-found --wait=false
  kubectl get ns interlink >/dev/null 2>&1 && kubectl delete ns interlink --wait=false
  # leftover CSRs from the VK (harmless either way, but clean):
  kubectl get csr -o json | python3 -c 'import json,sys
for c in json.load(sys.stdin)["items"]:
    if c["spec"].get("username")=="system:serviceaccount:interlink:interlink-slurm-node":
        print(c["metadata"]["name"])' | xargs -r kubectl delete csr
}

host_rollback() {
  # user variant (systemctl --user — run as mltfpilot)
  systemctl --user disable --now interlink-sidecar 2>/dev/null || true
  rm -f "$HOME/.config/systemd/user/interlink-sidecar.service" 2>/dev/null
  # system variant (needs sudo if present; harmless if not)
  sudo -n systemctl disable --now interlink-sidecar 2>/dev/null || true
  systemctl disable --now interlink-sidecar 2>/dev/null || true
  # NOTE: intentionally does NOT scancel running interlink jobs — they are real
  # SLURM jobs; cancel them deliberately: squeue -u mltfpilot | awk 'NR>1{print $1}' | xargs -r scancel
}

case "${1:-}" in
  k8s)    k8s_rollback ;;
  host)   host_rollback ;;
  *) echo "usage: $0 k8s|host" >&2; exit 2 ;;
esac
echo "rollback ($1) done — verify: kubectl get nodes / ss -tln | grep 4001"
