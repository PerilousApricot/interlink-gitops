#!/usr/bin/env bash
# 06-argocd.sh — install ArgoCD on the test cluster and bootstrap the tier2
# stack via GitOps (app-of-apps → AppProject + ApplicationSet → stack).
# Prereq: 01 (kind) — ArgoCD replaces scripts 02–04 for deployment; the host
# SLURM plugin (plugin/start-plugin-system.sh) must still be running for the VK.
set -euo pipefail
cd "$(dirname "$0")/.."
export KUBECONFIG=${KUBECONFIG:-~/.kube/tier2.yaml}
ARGO_VERSION=${ARGO_VERSION:-v3.6.4}
REPO=https://github.com/PerilousApricot/interlink-gitops.git
GIT_TOKEN_FILE=${GIT_TOKEN_FILE:-~/.git/tok-own}

# 1) ArgoCD core (+ applicationset controller) via the quickstart manifest.
#    v3 install.yaml has NO baked-in namespaces — `-n argocd` is mandatory or
#    everything lands in default (drift found on tier2b 12-06). Apply MUST be
#    server-side: applicationsets CRD exceeds the 262144-byte last-applied
#    annotation cap that client-side apply chokes on.
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -n argocd --server-side --force-conflicts -f "https://raw.githubusercontent.com/argoproj/argo-cd/${ARGO_VERSION}/manifests/install.yaml"
# NOTE: in ArgoCD v3 the application-controller is a STATEFULSET — waiting on
# it as a deployment fails NotFound even after a perfect install (tier2b 12-06).
kubectl -n argocd wait --timeout=8m deploy --all --for=condition=Available
kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=8m
# The quickstart argocd-cm excludes v1/Endpoint by default — that would
# silently skip our external-Endpoints fake backends. Clear exclusions (spike).
kubectl -n argocd patch cm argocd-cm --type merge -p '{"data":{"resource.exclusions":""}}' >/dev/null
kubectl -n argocd rollout restart statefulset/argocd-application-controller >/dev/null

echo "GATE argocd-installed (${ARGO_VERSION}; UI: kubectl -n argocd port-forward svc/argocd-server 8443:443; admin pass: kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d)"

# 2) repo credentials for the (private) gitops repo. Token stays in-process:
#    read from GIT_TOKEN_FILE, strip trailing newline into a 0600 scratch file,
#    never echoed, shredded after the secret is created.
TOKSCRATCH=$(mktemp); chmod 600 "$TOKSCRATCH"
python3 -c "open('$TOKSCRATCH','w').write(open('${GIT_TOKEN_FILE/#\~/$HOME}').read().strip())"
kubectl -n argocd create secret generic repo-interlink-gitops \
  --type=Opaque \
  --from-literal=type=repository \
  --from-literal=repoURL="$REPO" \
  --from-literal=username=PerilousApricot \
  --from-file=password="$TOKSCRATCH" \
  --dry-run=client -o yaml | kubectl apply -f -
shred -u "$TOKSCRATCH" 2>/dev/null || rm -f "$TOKSCRATCH"
kubectl -n argocd label secret repo-interlink-gitops argocd.argoproj.io/secret-type=repository --overwrite >/dev/null
echo GATE repo-credentials

# 3) single hand-applied object: the app-of-apps
kubectl apply -f argocd/bootstrap/root-app.yaml
echo "GATE root-app-applied — watch: kubectl -n argocd get application,applicationset -w"
echo "  healthy when: kubectl -n argocd get application tier2-root,mustard-tier2-stack -o jsonpath='{.items[*].status.health.status}' == Healthy Healthy"
echo "  canary proof: kubectl -n default logs job/tier2-canary --tail=5"
