# plugin-image — in-cluster SLURM sidecar image

Rocky 9 base (site OS family). What it bakes: **SLURM client built from the
official SchedMD source tarball at `SLURM_VERSION` (currently 25.11.8 —
stage 1 rpmbuild's it with EPEL+CRB, stage 2 installs the client RPM; no el9
binary repo ships 25.x)**, **munge** client+daemon (EPEL), and the
checksum-pinned interLink sidecar binary (`SIDECAR_VERSION` ARG). Not baked:
munge key, slurm.conf (runtime SealedSecret mounts), apptainer (runs on
compute nodes).

Entrypoint flow (entrypoint.sh): munged `--key-file=<mounted key>` →
munge roundtrip self-test → create `SLURM_USER` at `SLURM_UID` → `runuser`
drop → exec sidecar. All of this needs the container to start as root — the
helm values set `plugin.privileged: true`.

## build / test locally

```bash
docker build -f Containerfile -t sidecar-slurm:test .

# unit test with a throwaway key (needs a plugin.yaml + any slurm.conf):
dd if=/dev/urandom of=/tmp/munge/munge.key bs=1024 count=1
docker run --rm -p 14001:4001 \
  -e SLURM_USER=mltfpilot -e SLURM_UID=4711 \
  -e SLURMCONFIGPATH=/etc/interlink/plugin.yaml -e SHARED_FS=true \
  -v /tmp/munge:/var/secrets/munge:ro -v $PWD/../submit-host/SlurmConfig.yaml:/etc/interlink/plugin.yaml:ro \
  -v /path/to/slurm.conf:/etc/slurm/slurm.conf:ro \
  sidecar-slurm:test
# expect in logs: "munge OK (roundtrip)" and "sidecar as uid 4711"
# (scontrol ping + DataRootFolder errors are EXPECTED off-cluster)
```

## versioning

- `SIDECAR_VERSION` must equal the interlink API/VK image pin (0.6.3 triple).
- `SLURM_VERSION` must match the site controller line — SLURM user commands
  are only compatible within ~1 release of `slurmctld -V`. Site = **25.11.8**
  (verified from submit-host `scontrol -V`, 2026-12-04). Bumping the site SLURM =
  bump this ARG and rebuild.
- Publishing: `.github/workflows/build-plugin-image.yml` pushes
  `ghcr.io/PerilousApricot/interlink-gitops/sidecar-slurm:<SIDECAR_VERSION>`
  on every push touching this directory.

## Debian variant (24.11 sites)

`Containerfile.debian` builds the same sidecar for sites whose SYSTEM SLURM is
Debian 13's 24.11.x line (mustard): no source-build stage — trixie ships the
version-matched client. The chart hardcodes `imagePullPolicy: Always`, so the
tag MUST be pushed to a registry the kubelet can reach (sideload does NOT work).

    docker build -f Containerfile.debian -t \
      ghcr.io/PERILOUSAPRICOT/interlink-gitops/sidecar-slurm:0.6.3-slurm24.11 .
