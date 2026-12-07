#!/usr/bin/env bash
# repro-gitops-clean.sh — the acceptance run: wipe the validation cluster and
# prove the ENTIRE tier-2 stack rebuilds through GitOps with zero manual
# intervention: kind up -> host SLURM plugin -> ArgoCD bootstrap -> every
# Application Synced/Healthy (the workloads app's health IS the E2E proof:
# its e2e-probe readiness requires real inference through the gateway).
#
# Deliberate host-side steps only: kind itself and the SLURM-side plugin
# (a GitOps repo cannot own the SLURM submit host — that's the ACCRE boundary).
# Everything cluster-side must arrive from git.
set -euo pipefail
cd "$(dirname "$0")/.."
KIND_NAME=${KIND_NAME:-tier2b}
export KUBECONFIG=${KUBECONFIG:-$HOME/.kube/${KIND_NAME}.yaml}

echo "== [0] wipe cluster ${KIND_NAME}"
kind delete cluster --name "${KIND_NAME}" || true
pkill -f "SlurmConfig-system-4001.yaml" || true
# Cancel orphaned SLURM jobs of the OLD cluster (its plugin died with it).
# Must be scoped by the plugin's jobs dir — a co-tenant cluster may run jobs
# of the same names under the SAME slurm user.
for jid in $(squeue --me -h -o "%i" 2>/dev/null); do
  if scontrol show job "$jid" 2>/dev/null | grep -q 'WorkDir=.*tier2-spike/jobs-b'; then
    echo "  scancel orphan job $jid"; scancel "$jid"
  fi
done
sleep 3

echo "== [1] kind up"
KIND_NAME="${KIND_NAME}" ./scripts/01-kind-up.sh

echo "== [2] host SLURM plugin (port 4001, jobs-b) — outside GitOps by design"
nohup "$HOME/tier2-spike/start-plugin-4001.sh" >> "$HOME/tier2-spike/plugin-4001.log" 2>&1 &
sleep 5
pgrep -f "SlurmConfig-system-4001.yaml" >/dev/null && echo "GATE plugin-4001 up"

echo "== [3] ArgoCD + app-of-apps bootstrap"
GIT_TOKEN_FILE="${GIT_TOKEN_FILE:-$HOME/.git/tok-own}" ./scripts/06-argocd.sh

echo "== [4] converge: every app Synced/Healthy, Gateway gets LB address"
for i in $(seq 1 80); do
  sleep 30
  A=$(kubectl -n argocd get app --no-headers 2>/dev/null | awk '$1!="tier2-root"{printf "%s:%s/%s ",$1,$2,$3}')
  G=$(kubectl -n default get gateway tier2-gateway -o jsonpath='{.status.addresses[0].value}' 2>/dev/null || true)
  echo "w$((i*30))s: ${A}| gw=${G:-none}"
  NG=$(echo "$A" | tr ' ' '\n' | grep -c ':Synced/Healthy$' || true)
  TOT=$(echo "$A" | wc -w)
  if [ "${TOT}" -gt 0 ] && [ "${NG}" = "${TOT}" ] && [ -n "${G:-}" ]; then
    echo "REPRO-GREEN: all ${TOT} apps Synced/Healthy, gateway address ${G}"
    kubectl -n default logs deploy/tier2-e2e-probe --tail=2
    exit 0
  fi
done
echo "REPRO-INCOMPLETE after 40min"; exit 1
