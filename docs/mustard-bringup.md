# MUSTARD bring-up runbook (cluster side — human applies; agent never holds kubeconfig)

Site: mustard k3s + mustard's SYSTEM SLURM (same host). GitOps tree:
`root/mustard/root-app.yaml` → `apps-mustard/` (disjoint from prod's `apps/`).
SLURM itself is already up (systemd `slurmctld`/`slurmd`, `sinfo` = `mustard idle`,
run-as user `mltfpilot` uid 9228, shared FS `/mnt/storage/interlink`).

## 0. Publish the sidecar image (chart hardcodes pullPolicy: Always — a
##    sideload into `k3s ctr` will NOT work; kubelet always pulls)
DONE 2026-12-05: `ghcr.io/perilousapricot/interlink-gitops/sidecar-slurm:0.6.3-slurm24.11`
pushed; publicly readable; digest `sha256:ae08a6c5e99bb9fca1562f63c615ce6bc3081db9bf9e5c209022af695de00574`.
(Rebuild + push recipe, only if mustard's `scontrol -V` ever moves:)

```bash
docker login ghcr.io
docker push ghcr.io/perilousapricot/interlink-gitops/sidecar-slurm:0.6.3-slurm24.11
```

## 1. ArgoCD — DONE: installed on the mustard k3s in namespace **`hlb`**
(not `argocd`), API exposed via tailscale at https://argocd-home.smelt-pride.ts.net .
All Application CRs for this site therefore declare `metadata.namespace: hlb`.
Server image: quay.io/argoproj/argocd:v3.6.3 — note v3 CRD syntax
(syncPolicy.retry.backoff uses maxDuration, NOT v2's maxSteps; prod's 2.x tree
still uses maxSteps — do NOT cross-port these).

## 2. Root app (the ONE hand-applied manifest; staged posture: sync by hand)
```bash
kubectl apply -f root/mustard/root-app.yaml
```

## 3. Sealed-secrets cert → seal mustard's material
```bash
kubectl -n kube-system rollout status deploy/sealed-secrets-controller   # after app sync
kubeseal --fetch-cert --format pem \
  --controller-namespace kube-system \
  --controller-name sealed-secrets-controller > mustard-cert.pem
bash ops/seal-mustard.sh mustard-cert.pem        # writes environments/mustard/manifests/...sealed.yaml
git add environments/mustard/manifests/interlink-slurm-secrets.sealed.yaml
git commit -m "mustard: sealed slurm material" && git push
rm mustard-cert.pem
```
(Or hand `mustard-cert.pem` to the agent and let IT run ops/seal-mustard.sh —
sealing is encrypt-only; nothing secret is committed.)

## 4. Sync + verify the virtual node
Sync `interlink` (and children) in the ArgoCD UI/CLI. Expected:
```bash
kubectl -n interlink get pods                      # interlink + plugin containers Running
kubectl get nodes interlink-slurm-node             # Ready (CSR auto-approved by cronjob; allow ~1 min after any VK restart)
```
Pod not starting on the sidecar with `munge FAILED` → secret material drifted;
pod in ImagePullBackOff → step 0 not done.

## 5. Smoke test (no ingress/DNS needed)
```bash
kubectl apply -f samples/smoke-pod.yaml
kubectl get pod interlink-smoke -o wide            # NODE = interlink-slurm-node
squeue -u mltfpilot                                # job on mustard's SLURM
kubectl logs interlink-smoke                       # "hello from SLURM: mustard"
kubectl delete pod interlink-smoke                 # -> scancel (squeue empties)
```

## 6. Teardown of plaintext
Once pods are Running with materialized secrets:
```bash
shred -u /home/hermes/.interlink-provision/munge.key /home/hermes/.interlink-provision/slurm.conf
rmdir /home/hermes/.interlink-provision
```

## Notes
- Version triple: chart 0.6.2 + interlink/VK images 0.6.3 + sidecar
  0.6.3-slurm24.11 (24.11.5 clients — MUST stay within ~1 release of
  `scontrol -V` on mustard; rebuild Containerfile.debian if Debian moves).
- Tunnel is OFF (`enableTunnel: false`): exposed-port pods need mustard
  wildcard DNS + `templateType: "traefik"` — see values file comment block.
- Rollback: `ops/rollback.sh k8s|host` (helm uninstall needs --no-hooks).
