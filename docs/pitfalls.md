# Production pitfalls (every one cost hours somewhere; mechanisms verified)

## ArgoCD
- Argo CD v3 CRDs are NOT upward-compatible with v2-era manifest syntax, and
  failures are server-side at apply time (ServerSideApply typed-patch errors):
  `syncPolicy.retry.backoff.maxSteps` -> `maxDuration`;
  `source.directory.include: [list]` -> single string glob. Grep any v2-written
  manifest for these before pointing it at a v3 controller.
- Multi-source `valueFiles` cross-reference is `$<refName>/<path>` — a SLASH.
  The `$refName:<path>` colon form passes API validation but misparses the
  whole `ref:path` as a source name → sync fails with `"<ref>:<path>" is not
  one of the available sources`. Nothing flags the syntax itself.
- The chart has no checksum annotation on the values ConfigMap → values
  changes never restart the VK pod. After any values sync:
  `kubectl -n interlink rollout restart deploy interlink-slurm-node-node`,
  then let the CSR approver re-approve (or approve by hand).
- App-of-apps prune is recursive: with `automated.prune`, deleting an
  Application file under `apps/` deletes the child AND its Helm release.
  Disable by moving the file out, not by deleting it.

## Virtual node
- `SHARED_FS=true` env on the sidecar is MANDATORY whenever pods mount
  configmaps/secrets/projected volumes. Without it: apptainer bind fails,
  container exit 255, SLURM job exit 0 — completely silent.
- Empty `SingularityDefaultOptions: []` in SlurmConfig.yaml silently becomes
  `["--nv","--no-eval","--containall"]` (plugin func.go:194) → GPU flags on
  GPU-less jobs. Always set the list explicitly.
- `wstunnelCommand` is Go-Sprintf'd with EXACTLY 3 verbs (randomPassword, -R
  spec, ingress host). A template consuming fewer emits a literal
  `%!(EXTRA string=...)` into the generated job.slurm → bash syntax error.
  Keep the trailing `ws://%s:80` AND a `# %s` comment for the third verb.
- Only SLURM-side paths are ever resolved: `hostPath.path` and
  `singularity-mounts` binds mean paths ON COMPUTE NODES (write the CephFS
  path even in k8s pod specs). configmaps/secrets ship as content via the
  API. **PVCs never mount and fail silently** — no kubelet on compute nodes;
  reject PVCs on virtual-node pods.
- Annotations are `slurm-job.vk.io/*`. `singularity-mounts` /
  `singularity-options` values are appended RAW to the apptainer line —
  include the flag (`--bind src:dst:ro`); a bare path is parsed as the image.
- Pods need explicit cpu/memory LIMITS (defaults 1 CPU / 1 MiB) and explicit
  `command` (apptainer ignores docker entrypoints).
- VK kubelet-serving CSR is recreated on EVERY VK restart; unapproved = node
  NotReady-ish + `kubectl logs` silently empty. The csr-approver CronJob
  exact-matches the VK ServiceAccount username — if you rename the release,
  update the matcher.
- Exposed-port pods get a per-pod shadow Deployment+Service+Ingress created
  at RUNTIME (`<svc>-<ns>.<wildcardDNS>`). The chart itself creates zero
  Ingresses — "no ingress yet" is normal until an exposed-port pod exists.
  The bundled ingress template hardcodes class `nginx` (or `traefik` variant;
  anything else needs a customTemplate).
- If ingress TLS is ever enabled, `wstunnelCommand` must be switched to
  `wss://…:443` — the stock default keeps dialing `ws://:80`, silently.

## In-cluster plugin mode (default here)
- The chart injects the `plugin` container into the virtual-node pod, so it
  must contain SLURM + munge CLIENTS (the sidecar shells out to sbatch; the
  release tarball is a bare static binary — there is NO official
  interlink-slurm-plugin image, we build our own from `plugin-image/`).
- munged inside the container uses `--key-file=<mounted key>` — do NOT use
  `mungekey --create` (it refuses when munge.key exists, and with -f it
  REGENERATES a different key, silently breaking cross-host munge).
- The container starts root (munged bootstrap) and drops to SLURM_UID via
  runuser — munge signs the CALLING uid; if it doesn't map to a SLURM
  account, sbatch is rejected. Verify: sidecar log `sidecar as uid N`.
- SLURM authenticates the uid, not the source host — submissions from k8s
  nodes are valid as long as (a) munge.key matches and (b) slurmctld:6817 is
  reachable from those nodes. Ask the site admin before assuming (b).
- hostPath `/mnt/ceph` in values means the plugin pod must land on a node
  with the site CephFS mounted at that exact path (or switch the volume to
  CephFS CSI). `type: Directory` makes scheduling fail loudly instead of
  silently writing to the node's root fs.

## Site specifics (dev cluster, slurm.conf received 2026-12-04)
- `DefaultTime=30` on every partition: jobs WITHOUT a time annotation get
  30 minutes and are killed. Long-lived pods (servers!) must set the SLURM
  time annotation (`slurm-job.vk.io/*`, e.g. `-time=7-0` up to
  MaxTime=20160 min = 14d), else silent death at 30min.
- `EnforcePartLimits=ALL` + `DisableRootJobs=YES` + `JobSubmitPlugins=lua`:
  oversized or root-owned submissions are rejected at submit time; the
  sidecar's uid-drop to mltfpilot(9228) satisfies the latter.
- Partitions: `batch` is default (no gpu), `*_gpu` partitions exist — do not
  target them until GPU pod support is real (sidecar runs --no-eval
  --containall, NO --nv).

## Versioning
- Chart 0.6.2 defaults `interlink.image`/`virtualNode.image` to `:latest`: an
  unpinned pod restart silently advances components past the sidecar. Images
  are pinned in values; bump chart+images+sidecar in one commit.
- `helm uninstall` of this release needs `--no-hooks` — the pre-delete hook
  pins `bitnami/kubectl`, which no longer exists on Docker Hub; the hook can
  never succeed.

## Images
- The interlink chart HARDCODES `imagePullPolicy: Always` on all five
  containers (virtual-kubelet.yaml; no values hook). A locally-built sidecar
  tag sideloaded into the node's containerd (`k3s ctr images import`) is
  still pull-attempted and fails → the tag MUST be pushed to a registry the
  kubelet can reach (ghcr package is public; new tags inherit that).
- Debian-trixie slurm-wlm has no `task/compat` task plugin (.so set is
  task_cgroup/task_affinity) → `TaskPlugin=task/cgroup,task/affinity` in any
  site slurm.conf targeting Debian 24.11 system SLURM.
