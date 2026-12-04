# Submit-host sidecar — FALLBACK mode (NOT managed by ArgoCD)

**Default deployment is in-cluster** (chart `plugin.enabled: true` — the
sidecar runs as a container in the virtual-node pod; see the root README +
`plugin-image/`). Keep this directory for the day you have shell access to a
SLURM submit host and prefer a host-side sidecar: point
`interlink.pluginEndpoint.url/port` at it and set `plugin.enabled: false`.

> Earlier-draft directory names are gone; the only host
> requirements are: `sbatch` works as the run-as user, shared FS at the same
> path as the compute nodes, `:4001` reachable from the k8s node CIDR.

## Host prerequisites (root / out-of-band — never in git)

```bash
# 1. SLURM client + cluster config (NO slurmctld/slurmd — this is a submit
#    host; keep those units disabled)
apt install slurm-wlm slurm-wlm-basic-plugins munge   # or dnf install slurm munge
#    copy from a login node / config management:
#      /etc/slurm/slurm.conf      (clients find SlurmctldHost from this)
#      /etc/munge/munge.key       <<< THE MUNGE KEY: scp/ansible/vault here,
#                                      chown munge:munge; chmod 0400. NEVER commit.
systemctl enable --now munge

# 2. run-as account with the SAME uid the cluster knows (LDAP/SSSD = free)
#    munge signs uids — uid drift = auth failures or wrong-owner CephFS files
id mltfpilot

# 3. firewall: submit host -> slurmctld:6817/tcp ; k8s-node-CIDR -> :4001/tcp
```

## Enable (pick ONE path)

**One-shot, user variant (recommended)** — as `mltfpilot`:

```bash
curl -fsSL https://raw.githubusercontent.com/PerilousApricot/interlink-gitops/main/submit-host/enable-user-mode.sh -o enable-user-mode.sh
less enable-user-mode.sh && bash enable-user-mode.sh    # preflight -> linger -> install -> start
```

**Manual, user variant**: run `./preflight-check.sh` first (it submits a REAL
job to prove SLURM auth + CephFS + compute-node apptainer; `PREFLIGHT PASS`
required), then details in `user-variant.md`.

**System variant** (no systemd user manager, e.g. uid<1000 service accounts):
`bash enable-system-mode.sh` — needs sudo once; without sudo it falls back to
a clearly-labeled nohup interim mode.

**Verify**: `curl -s localhost:4001/health` (needs `EnableProbes: true` in
SlurmConfig.yaml) and the k8s smoke pod in `../samples/`.

## Files here

| File | Role |
|---|---|
| `preflight-check.sh` | run FIRST, as the sidecar user, any cluster/path (`ROOT=` override) |
| `SlurmConfig.yaml` | sidecar config — see the two loud comments (`SingularityDefaultOptions`!) |
| `install-user.sh` + `interlink-sidecar.user.service` | user variant |
| `interlink-sidecar.system.service` + `enable-system-mode.sh` | system variant |
| `enable-user-mode.sh` | one-shot user-variant enabler (fetches this repo as a tarball) |

## What must ALSO be true (all verified by preflight except the firewall)

- Shared FS (CephFS home `/mnt/ceph/home/mltfpilot`) present + writeable on
  **every compute node**, same path everywhere — `DataRootFolder` lives there.
- Compute nodes have apptainer + (first run only) egress to github.com for
  the wstunnel binary, or pre-cache it in the shared home.
- `SHARED_FS=true` is set in BOTH unit files — mandatory when pods mount
  configmaps/secrets/projected volumes, else apptainer binds fail with
  container exit 255 while the SLURM job reports exit 0.
