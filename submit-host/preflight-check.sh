#!/usr/bin/env bash
# Preflight for the interLink sidecar on the submit host (submit-host) — run as mltfpilot BEFORE
# enabling the service. The shared FS is the CephFS home: /mnt/ceph/home/mltfpilot.
set -uo pipefail
fail=0
ok()  { echo "  OK   $*"; }
bad() { echo "  FAIL $*"; fail=1; }

ROOT="${ROOT:-/mnt/ceph/home/mltfpilot/.interlink/jobs}"   # override: ROOT=/some/shared/path

echo "== paths/binaries on submit host =="
for b in sbatch scancel squeue sinfo apptainer; do
  command -v $b >/dev/null && ok "$b -> $(command -v $b)" || bad "$b not on PATH (fix SlurmConfig.yaml paths)"
done

echo "== SLURM auth as $(whoami) =="
scontrol ping >/dev/null 2>&1 && ok "$(scontrol ping)" || bad "scontrol ping — munge/SLURM_CONF broken for this account"
squeue -u "$(whoami)" >/dev/null 2>&1 && ok "squeue works" || bad "squeue denied"

echo "== shared FS on submit host =="
mkdir -p "$ROOT" && touch "$ROOT/.rw" && rm -f "$ROOT/.rw" \
  && ok "$ROOT writable" || bad "$ROOT not writable"

echo "== shared FS + apptainer on EVERY idle compute node =="
# Probe each idle node with a pinned job. Results travel back as EXIT CODES
# read from the controller (0=ok 17=no-ceph 18=no-apptainer 19=both-missing),
# so a node with a broken ceph can still report itself.
MAXN=${PREFLIGHT_NODES:-24}
NODES=$(scontrol show nodes -o 2>/dev/null | awk '{n="";s="";for(i=1;i<=NF;i++){if($i~/^NodeName=/)n=substr($i,10);if($i~/^State=/)s=substr($i,7)} if (s~/IDLE/ && s!~/DRAIN|DOWN|FAIL|INVALID_REG/) print n}' | head -"$MAXN")
if [ -z "$NODES" ]; then
  bad "no idle nodes to probe (queue up a long sleep job or run during slack)"
else
  probe='if test -w '"$ROOT"'; then m=0; else m=17; fi; if command -v apptainer >/dev/null 2>&1 || command -v singularity >/dev/null 2>&1; then a=0; else a=1; fi; if [ $m -ne 0 ] && [ $a -ne 0 ]; then exit 19; elif [ $m -ne 0 ]; then exit 17; elif [ $a -ne 0 ]; then exit 18; else exit 0; fi'
  declare -A NJOB=(); ids=""
  for n in $NODES; do
    j=$(sbatch --parsable -w "$n" --time=00:02:00 --output=/dev/null --error=/dev/null --wrap="$probe" 2>/dev/null)
    [ -n "$j" ] || j=$(sbatch --parsable -w "$n" --time=00:02:00 --wrap="$probe" 2>/dev/null)  # some sites reject /dev/null output
    if [ -n "$j" ]; then NJOB[$j]=$n; ids="$ids,$j"; else bad "could not submit probe pinned to $n"; fi
  done
  ids=${ids#,}
  if [ -n "$ids" ]; then
    scontrol wait_jobid="$ids" MaxWait=180 >/dev/null 2>&1 || true
    oknodes=""; failn=0
    for j in "${!NJOB[@]}"; do
      n=${NJOB[$j]}
      info=$(scontrol show job "$j" 2>/dev/null | tr ' ' '\n')
      st=$(echo "$info" | sed -n 's/^JobState=\([A-Za-z_]*\).*/\1/p' | head -1 | tr '[:lower:]' '[:upper:]')
      ec=$(echo "$info" | sed -n 's/^ExitCode=\([0-9]*\).*/\1/p' | head -1)
      rsn=$(echo "$info" | sed -n 's/^Reason=\([^ ]*\).*/\1/p' | head -1)
      case "$st:$ec" in
        *:0)   oknodes="$oknodes $n" ;;
        *:17)  bad "$n — $ROOT NOT writable"; failn=$((failn+1)) ;;
        *:18)  bad "$n — apptainer/singularity NOT on PATH (module load? jobs exit 127)"; failn=$((failn+1)) ;;
        *:19)  bad "$n — ceph NOT writable AND no apptainer"; failn=$((failn+1)) ;;
        PENDING:*) bad "$n — never scheduled ($rsn)"; failn=$((failn+1)) ;;
        *)     bad "$n — probe inconclusive (state=$st exit=$ec)"; failn=$((failn+1)) ;;
      esac
      squeue -j "$j" -h 2>/dev/null | grep -q . && scancel "$j" 2>/dev/null
    done
    [ -n "$oknodes" ] && ok "healthy:$oknodes"
    [ $failn -gt 0 ] && bad "$failn node(s) failed — interlink will randomly land pods on broken nodes; fix them or drain them"
  fi
  unset NJOB
fi

echo
[ $fail -eq 0 ] && echo "PREFLIGHT PASS" || echo "PREFLIGHT FAIL — fix above before step 3 of the README"
exit $fail
