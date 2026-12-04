#!/usr/bin/env bash
# User-level install of the interLink SLURM sidecar — run as mltfpilot on the
# submit host. Installs everything under $HOME (binary, config, systemd --user
# unit); the only root touchpoint is linger, if polkit refuses it for you.
set -euo pipefail
cd "$(dirname "$0")"

VER=0.6.3
ASSET=interlink-sidecar-slurm_Linux_x86_64
BASE=https://github.com/interlink-hq/interlink-slurm-plugin/releases/download/$VER
BIN=$HOME/.local/bin/interlink-sidecar-slurm

mkdir -p "$HOME/.local/bin" "$HOME/.config/interlink" "$HOME/.config/systemd/user"

# 1. binary, checksum-verified
if [ ! -x "$BIN" ] || ! curl -fsSL "$BASE/checksums.txt" | grep "$ASSET" \
     | sed "s|-|-$BIN|" | sha256sum -c - >/dev/null 2>&1; then
  echo "downloading $ASSET $VER..."
  curl -fL -o "$BIN.tmp" "$BASE/$ASSET"
  echo "$(curl -fsSL "$BASE/checksums.txt" | awk -v a="$ASSET" '$2==a{print $1}')  $BIN.tmp" | sha256sum -c -
  mv "$BIN.tmp" "$BIN" && chmod 755 "$BIN"
fi
echo "binary: $BIN"

# 2. config
install -m 0644 SlurmConfig.yaml "$HOME/.config/interlink/SlurmConfig.yaml"
echo "config: $HOME/.config/interlink/SlurmConfig.yaml (CHECK apptainer/sbatch paths)"

# 3. unit
# source is *.user.service; installed under the unit name systemd expects
install -m 0644 interlink-sidecar.user.service "$HOME/.config/systemd/user/interlink-sidecar.service"
systemctl --user daemon-reload
systemctl --user enable --now interlink-sidecar

# 4. survive logout/reboot without a login session
loginctl enable-linger "$(whoami)" 2>/dev/null \
  || echo "NOTE: ask root to run: loginctl enable-linger $(whoami)"

sleep 3
systemctl --user status interlink-sidecar --no-pager -l | head -6
ss -tln 2>/dev/null | grep -q ':4001 ' \
  && echo "OK: listening on :4001" \
  || { echo "FAIL: not listening — journalctl --user -u interlink-sidecar" >&2; exit 1; }
