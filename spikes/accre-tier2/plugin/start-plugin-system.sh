#!/bin/bash
# Start the interLink SLURM plugin against mustard's SYSTEM slurmctld
# (no SLURM_CONF -> /etc/slurm/slurm.conf + system munge; jobs submit as hermes).
set -e
cd /home/hermes/slurm-demo
unset SLURM_CONF SLURM_CONFDIR 2>/dev/null || true
export SLURMCONFIGPATH=/home/hermes/tier2-spike/SlurmConfig-system.yaml
export SHARED_FS=true
if ss -tln 2>/dev/null | grep -q ':4000 '; then
  echo "interlink-plugin already listening on :4000 (kill it first to restart)"
  exit 0
fi
nohup ./interlink-plugin >> /home/hermes/tier2-spike/plugin.log 2>&1 &
disown
sleep 3
if ss -tln 2>/dev/null | grep -q ':4000 '; then
  echo "interlink-plugin listening on :4000, log: tier2-spike/plugin.log"
else
  echo "FAILED to start — see tier2-spike/plugin.log" >&2
  exit 1
fi
