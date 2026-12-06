#!/bin/bash
# Resource report for the interLink SLURM plugin (PingResponse JSON).
# Reports what this host can actually spare right now:
#  - cpu: all cores minus what SLURM has allocated
#  - memory: MemAvailable minus a 2Gi safety margin (host + in-cluster overhead),
#    floor 2Gi — SLURM's own FreeMem is useless here (buff/cache counted as used)
#  - pods: fixed ceiling
set -euo pipefail

CPU_TOTAL=$(nproc)
CPU_ALLOC=0
if command -v squeue >/dev/null 2>&1 && [ -n "${SLURM_CONF:-}" ]; then
  CPU_ALLOC=$(squeue --me --json 2>/dev/null \
    | python3 -c "import json,sys
try:
    d=json.load(sys.stdin)
    print(sum(int(j.get('cpus',0) or 0) for j in d.get('jobs',[])))
except Exception:
    print(0)" 2>/dev/null || echo 0)
fi
CPU_AVAIL=$((CPU_TOTAL - CPU_ALLOC)); [ "$CPU_AVAIL" -lt 1 ] && CPU_AVAIL=1

MEM_AVAIL_KB=$(awk '/^MemAvailable:/{print $2}' /proc/meminfo)
MEM_MARGIN_KB=$((2048*1024))
MEM_FREE_KB=$((MEM_AVAIL_KB - MEM_MARGIN_KB))
MEM_FREE_KB=$(( (MEM_FREE_KB / 1024) * 1024 ))   # round down to Mi
MEM_FREE_MI=$((MEM_FREE_KB / 1024))
[ "$MEM_FREE_MI" -lt 2048 ] && MEM_FREE_MI=2048

cat <<EOF
{
  "status": "ok",
  "resources": {
    "cpu": "${CPU_AVAIL}",
    "memory": "${MEM_FREE_MI}Mi",
    "pods": "50"
  }
}
EOF
