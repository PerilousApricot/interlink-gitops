#!/usr/bin/env bash
# enable-system-mode.sh — system-variant sidecar install for hosts WITHOUT a
# systemd user manager (e.g. service accounts with uid<1000). Needs sudo once;
# falls back to a supervised-by-nohup process (clearly labeled interim) if no
# sudo is available, so the sidecar can come up tonight either way.
#
# Run AS mltfpilot on the submit host:
#   curl -fsSL https://raw.githubusercontent.com/PerilousApricot/interlink-gitops/main/submit-host/enable-system-mode.sh -o enable-system-mode.sh && bash enable-system-mode.sh
set -euo pipefail

REPO_TARBALL=https://codeload.github.com/PerilousApricot/interlink-gitops/tar.gz/refs/heads/main
REQ_USER=mltfpilot
PORT=4001
VER=0.6.3
ASSET=interlink-sidecar-slurm_Linux_x86_64
BASE=https://github.com/interlink-hq/interlink-slurm-plugin/releases/download/$VER
BIN=/usr/local/bin/interlink-sidecar-slurm

die() { echo; echo "ENABLE-FAILED: $*" >&2; exit 1; }

[ "$(whoami)" = "$REQ_USER" ] || die "run as $REQ_USER, not $(whoami)"
echo "  uid=$(id -u) — <1000 explains why logind refuses a user manager"
command -v sbatch >/dev/null || die "slurm client not installed"
scontrol ping >/dev/null 2>&1 || die "scontrol ping failed (slurm.conf/munge)"
echo "  slurm OK: $(scontrol ping 2>&1 | head -1)"
systemctl --user daemon-reload >/dev/null 2>&1 && \
  die "user manager DOES work now — use enable-user-mode.sh (user variant) instead"
sudo -n true 2>/dev/null || sudo -v 2>/dev/null || HAVE_SUDO=0
[ "${HAVE_SUDO:-1}" = 1 ] || echo "  NOTE: no usable sudo — falling back to NOHUP interim mode"

if true; then  # package always fetched (unit/config come from it); preflight skippable
  WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
  curl -fsSL "$REPO_TARBALL" | tar xz -C "$WORK" --strip-components=1
  PKG="$WORK/submit-host"; [ -d "$PKG" ] || die "package not found in tarball"
fi
if [ "${SKIP_PREFLIGHT:-0}" != 1 ]; then
  echo "== preflight =="
  "$PKG/preflight-check.sh" || die "preflight failed — fix and re-run (SKIP_PREFLIGHT=1 to bypass)"
fi

fetch_bin() {  # $1 = temp destination inside $WORK (download is unprivileged; caller moves it)
  curl -fL -o "$1" "$BASE/$ASSET"
  echo "$(curl -fsSL "$BASE/checksums.txt" | awk -v a="$ASSET" '$2==a{print $1}')  $1" | sha256sum -c -
  chmod 755 "$1"
}

ss -tln | grep -q ":$PORT " && ! systemctl is-active -q interlink-sidecar 2>/dev/null \
  && die "port $PORT held by something else"

if [ "${HAVE_SUDO:-1}" = 1 ]; then
  echo "== system install (binary, /etc/interlink config, systemd unit) =="
  fetch_bin "$WORK/sidecar" && sudo mv "$WORK/sidecar" "$BIN"
  sudo install -d /etc/interlink
  sudo install -m 0644 "$PKG/SlurmConfig.yaml" /etc/interlink/SlurmConfig.yaml
  sudo install -m 0644 "$PKG/interlink-sidecar.system.service" /etc/systemd/system/interlink-sidecar.service
  sudo systemctl daemon-reload
  sudo systemctl enable --now interlink-sidecar
  sleep 3
  systemctl is-active --quiet interlink-sidecar || { journalctl -u interlink-sidecar -n 20 --no-pager; die "unit not active"; }
  ss -tln | grep -q ":$PORT " || die "unit active but :$PORT not listening"
  echo "ENABLED (systemd, survives reboot). Logs: sudo journalctl -u interlink-sidecar -f"
else
  echo "== NOHUP INTERIM MODE — no sudo. Process dies if the box reboots and"
  echo "   is NOT restarted by anything. Re-run this script once sudo/root is"
  echo "   available (or root enables linger) to get the proper unit. =="
  mkdir -p ~/.local/bin ~/.config/interlink
  fetch_bin "$WORK/sidecar" && mv "$WORK/sidecar" ~/.local/bin/interlink-sidecar-slurm && chmod 755 ~/.local/bin/interlink-sidecar-slurm
  cp "$PKG/SlurmConfig.yaml" ~/.config/interlink/SlurmConfig.yaml
  SLURMCONFIGPATH="$HOME/.config/interlink/SlurmConfig.yaml" SHARED_FS=true \
    setsid nohup "$HOME/.local/bin/interlink-sidecar-slurm" >> ~/.interlink-sidecar.log 2>&1 &
  echo $! > ~/.interlink-sidecar.pid
  sleep 3
  ss -tln | grep -q ":$PORT " || { tail -20 ~/.interlink-sidecar.log; die "nohup process not listening"; }
  echo "RUNNING (interim). Stop: kill \$(cat ~/.interlink-sidecar.pid)   Log: ~/.interlink-sidecar.log"
fi
echo
echo "Manual follow-ups: firewall :$PORT to the k8s node CIDR only (API is unauthenticated);"
echo "k8s side: argocd sync + rollout restart + CSR approve (endpoint -> submit-host); README step 6 smoke."
