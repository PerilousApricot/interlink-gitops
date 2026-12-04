# SealedSecret placeholder — manifests/sealed/
#
# The real `interlink-slurm-secrets.sealed.yaml` is generated with kubeseal
# (workflow in ../../secrets/README.md) and committed here. The interlink
# Application applies everything in manifests/ recursively, excluding
# *.example.yaml, so this placeholder is inert until the real file lands.
#
# Two keys, both from the SLURM site admin / cluster config management:
#   munge.key   the cluster munge key   (chmod-read at rest; sealed here)
#   slurm.conf  the cluster slurm.conf  (not secret per se, but site-specific
#               and full of internal hostnames — sealed alongside for hygiene)
#
# The virtual-node pod mounts them (see environments/<site>/ values):
#   munge.key  -> /var/secrets/munge/munge.key  (plugin container)
#   slurm.conf -> /etc/slurm/slurm.conf         (plugin container)
