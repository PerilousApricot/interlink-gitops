# User-level sidecar install (no root)

The zero-root variant of the sidecar install: everything lands under
`$HOME` (= `/mnt/ceph/home/mltfpilot`), run via `systemctl --user`.

```bash
# as mltfpilot, on the submit host:
cd submit-host
./install-user.sh
```

That's the whole thing. Details:

- **Binary** → `~/.local/bin/interlink-sidecar-slurm` (0.6.3, sha256-pinned)
- **Config** → `~/.config/interlink/SlurmConfig.yaml` (unit points at it via
  `SLURMCONFIGPATH`; check the `command -v` paths on the real box)
- **Unit** → `~/.config/systemd/user/interlink-sidecar.service`
- **Linger** — required or the sidecar dies at logout. `install-user.sh` tries
  `loginctl enable-linger`; if polkit refuses, one root favor needed:
  `loginctl enable-linger mltfpilot`

Ops:
```bash
systemctl --user status interlink-sidecar
journalctl --user -u interlink-sidecar -f
curl -s localhost:4001/health   # EnableProbes: true
```

Still required regardless of rootless install (see README.md here): firewall
`:4001` to the k8s node CIDR (the sidecar API is unauthenticated) and the
preflight (`./preflight-check.sh`) to prove CephFS + SLURM auth.

vs. the system variant (`interlink-sidecar.system.service` +
`enable-system-mode.sh`): identical behavior and config; pick
one. Trade-offs — user unit: no root for install/upgrades, upgrades are just
`./install-user.sh && systemctl --user restart`. System unit: survives even if
user-session/linger setup regresses, and journald tagging is system-wide.
