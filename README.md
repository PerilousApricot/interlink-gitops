# interlink-gitops — GitOps for the interLink SLURM virtual node (prod)

ArgoCD **app-of-apps** deployment of [interLink](https://github.com/interlink-hq)
(virtual-kubelet + API + **SLURM sidecar** all in-cluster), backed by a site
SLURM cluster. Everything you control lives in k8s and flows through git;
the SLURM cluster is treated as an external dependency you consume, not
operate. Origin: the six-layer demo in
[slurm-interlink-vllm](https://github.com/PerilousApricot/slurm-interlink-vllm)
(NOTES.md there is the build log).

```
your k8s cluster (all ArgoCD-managed)              site SLURM cluster (external)
┌─────────────────────────────────────────┐
│ virtual-node pod                        │
│  ├ vk        (virtual-kubelet)          │   sbatch via munge
│  ├ interlink (API)  localhost:4001 ─────┼──────────────────► slurmctld :6817
│  └ plugin    (SLURM sidecar)            │                        │
│       ▲ munge.key + slurm.conf          │                        ▼
│       │   (SealedSecret)                │              compute nodes run
│       └ shared FS /mnt/ceph (hostPath) ─┼── same path ──► apptainer jobs
└─────────────────────────────────────────┘     exposed ports ride wstunnel
                                                back through the ingress
```

The sidecar container image (SLURM + munge clients + pinned sidecar binary,
munged bootstrapped from the mounted key, privilege-drop to the SLURM uid
before exec — unit-tested) is built from `plugin-image/` and published to
`ghcr.io/PerilousApricot/interlink-gitops/sidecar-slurm` by the
`build-plugin-image` Actions workflow (one-time: flip repo Settings →
Actions → Workflow permissions to "Read and write"). Manual fallback:
`docker build -f plugin-image/Containerfile -t <ref> plugin-image/ && docker push <ref>`.

## Layout

| Path | What | Managed by ArgoCD? |
|---|---|---|
| `root/root-app.yaml` | app-of-apps root — the only hand-applied manifest | bootstrap |
| `apps/` | one Application per component (`sealed-secrets`, `interlink`) | yes |
| `environments/<site>/` | per-cluster helm values (currently `prod`) | via app refs |
| `manifests/` | plain manifests: CSR approver + `sealed/` SealedSecrets | yes |
| `secrets/` | kubeseal workflow docs (no material in git) | — |
| `plugin-image/` | Containerfile + entrypoint for the sidecar image | build-time |
| `submit-host/` | FALLBACK: systemd sidecar on a submit host (if you ever get host access) | no |
| `ops/` | rollback + runbook scripts | no |
| `samples/` | smoke test + example workloads | no |
| `docs/` | pitfalls, follow-ups | no |

## What the SLURM site still owns (you can't gitops these)

Nothing runs on SLURM-side hosts, but four facts must be true. Three are
one-time handoffs; ask your site admin:

1. **Munge key + `slurm.conf`** — handed to you once, then committed ONLY as
   a SealedSecret (`secrets/README.md`). The sidecar container bootstraps
   munged from the key (`munged --key-file`), so no host install is needed.
2. **Network**: the k8s **nodes** must be able to reach `slurmctld:6817/tcp`
   (sbatch talks to the controller directly; SLURM trusts any host holding
   the munge key — it authenticates the *uid*, not the machine).
3. **Shared FS**: the k8s node(s) running the virtual-node pod must mount
   the site shared FS (here CephFS `/mnt/ceph`) **at the same path the
   compute nodes use** — job scripts and mounted pod data cross that
   boundary. hostPath is wired in values; swap for CephFS CSI if preferred.
4. **UID parity**: the pod runs sbatch as `SLURM_UID` (values), which must be
   the uid the cluster maps to the SLURM account (`mltfpilot`). Munge signs
   uids; drift = auth failures or wrong-owner files on the shared FS.

Still needed for exposed-port pods: DNS wildcard `*.k8s.vampire A <private
ingress IP>`, and compute-side apptainer (site already has both).

## Secrets policy (this repo is PUBLIC)

No plaintext secrets, tokens, or keys — ever, not even in comments. The munge
key and slurm.conf live ONLY as SealedSecret material that this cluster's
sealed-secrets controller alone can decrypt (that is the designed usage of
sealed-secrets, public repo included). See `secrets/README.md`.

## Bootstrap (once per cluster)

```bash
argocd app create -f root/root-app.yaml
argocd app sync sealed-secrets        # controller FIRST (CRD + cert)
# seal + commit the munge secret (secrets/README.md), then:
argocd app sync interlink-platform    # creates child app(s) from apps/
argocd app sync interlink
```

Renamed the repo? `grep -rl PerilousApricot/interlink-gitops root apps | xargs
sed -i 's#PerilousApricot/interlink-gitops#<owner>/<repo>#g'`.

## Bring-up checks (each gates the next)

1. **Secrets**: `kubectl -n interlink get secret interlink-slurm-secrets`
   exists (SealedSecret became a real Secret) before expecting a Ready pod.
2. **Sidecar container log**: `== munge OK (roundtrip) ==` and
   `sidecar as uid <SLURM_UID>`; the `scontrol ping` line in that log must
   show the controller reachable (else: item 2 of the site list).
3. **Values sanity**: `kubectl -n interlink get cm -o yaml | grep -E
   "SidecarURL|WildcardDNS|EnableTunnel"` — chart defaults installed =
   failure mode #1.
4. **VK CSR**: auto-approved by the csr-approver CronJob within ~1 min of
   any VK restart (or `kubectl certificate approve <csr>` once by hand).
5. **Smoke**: `kubectl apply -f samples/smoke-pod.yaml` → job in `squeue`
   (visible from any login node), `kubectl logs` works, delete → scancel.
6. **Flip automation** on `root/root-app.yaml` + `apps/interlink.yaml`
   (`automated: {prune, selfHeal}`), commit, sync root.

## Version discipline

Four trains drift: **helm chart / API+VK images / sidecar binary / plugin
image tag**. Chart 0.6.2 defaults component images to `:latest`; values pin
`0.6.3`. **Verified triple: chart 0.6.2 + images 0.6.3 + sidecar
0.6.3** — the plugin image `ghcr.io/perilousapricot/interlink-gitops/sidecar-slurm:0.6.3`
embeds sidecar 0.6.3 + a **SLURM 25.11.8 client built from SchedMD source on
Rocky 9** (must match the controller: `scontrol -V` on submit-host = 25.11.8; SLURM
user commands only work within ~1 release of slurmctld). Upgrade = bump all
in one commit + rebuild the plugin image. Values changes do NOT restart the VK pod
(no checksum annotation in the chart) →
`kubectl -n interlink rollout restart deploy interlink-slurm-node-node`,
CSR re-approves itself.

## Day-2 ops

- Rollback: `ops/rollback.sh k8s` (cluster) / `ops/rollback.sh host` (only if
  using fallback submit-host mode). With `automated`, delete the Application
  first or selfHeal resurrects everything.
- `helm uninstall` of a hand-made release needs `--no-hooks` (the chart's
  pre-delete hook pins a dead `bitnami/kubectl` image).
- Never `helm upgrade` by hand against the ArgoCD-managed release — commit to
  git and sync.
- `kubectl get node interlink-slurm-node -o jsonpath='{.status.allocatable}'`
  shows what the scheduler believes; keep `virtualNode.resources` ≈ `sinfo`.
- Deeper trap list: `docs/pitfalls.md`. Not yet ported (see
  `docs/followups.md`): the Agent Router / AI Gateway front-door stack from
  the demo.
