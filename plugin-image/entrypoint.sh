#!/bin/bash
# In-cluster sidecar entrypoint: stand up munged from a mounted munge.key,
# materialize the SLURM user by uid, then drop privileges and exec the sidecar
# so munge signs the *SLURM account's* uid (controller trusts the key, not the
# source host — but the uid must map to a real SLURM user).
#
# Required env (set via helm values, plugin.envs):
#   SLURM_USER      SLURM account name        (e.g. mltfpilot)
#   SLURM_UID       its uid, as the cluster knows it (munge signs uids!)
#   SLURMCONFIGPATH path to plugin.yaml       (/etc/interlink/plugin.yaml from the chart)
#   SHARED_FS=true  mandatory when pods mount configmaps/secrets/projected vols
# Mounted volumes (see values):
#   /var/secrets/munge/munge.key   from SealedSecret (mode 0400 contents)
#   /etc/slurm/slurm.conf          from the same SealedSecret
set -euo pipefail

: "${SLURM_USER:?entrypoint: SLURM_USER required}"
: "${SLURM_UID:?entrypoint: SLURM_UID required}"

echo "== munge =="
mkdir -p /run/munge /var/lib/munge /var/log/munge
chown munge:munge /run/munge /var/lib/munge /var/log/munge
chmod 0755 /run/munge                     # clients must traverse to the socket
chmod 0700 /var/lib/munge /var/log/munge  # munge-only (silences munged warning)
# copy off the read-only secret mount; munged reads --key-file directly (no
# /etc/munge/munge.key, no munged.seed, no mungekey — see munged(8)).
install -m 0400 -o munge -g munge /var/secrets/munge/munge.key /run/munge.key
munged --key-file=/run/munge.key --socket=/run/munge/munge.socket.2 --seed-file=/run/munge.seed --force
sleep 0.5
munge -n | unmunge >/dev/null && echo "  munge OK (roundtrip)" || { echo "  munge FAILED"; exit 1; }

echo "== slurm user =="
getent group  "$SLURM_USER"  >/dev/null 2>&1 || groupadd -g "$SLURM_UID" "$SLURM_USER"
getent passwd "$SLURM_USER"  >/dev/null 2>&1 || useradd -u "$SLURM_UID" -g "$SLURM_UID" -M -N -s /usr/sbin/nologin "$SLURM_USER"
command -v sbatch >/dev/null || { echo "  sbatch missing from image"; exit 1; }
scontrol ping 2>&1 | head -1 || echo "  (scontrol ping failed — check slurm.conf mount + slurmctld reachability)"

echo "== sidecar as uid $(id -u "$SLURM_USER") ($SLURM_USER) =="
exec runuser -u "$SLURM_USER" -- "$@"
