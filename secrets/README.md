# Sealed secrets workflow (munge.key + slurm.conf)
#
# This repo is PUBLIC. The munge key and slurm.conf NEVER appear in it as
# plaintext — they enter as a SealedSecret that only THIS cluster's controller
# can decrypt (sealed-secrets asymmetric crypto; committing sealed material to
# a public repo is the designed usage).
#
# ONE-TIME (after apps/sealed-secrets.yaml is synced):
#   kubeseal --fetch-cert \
#     --controller-namespace kube-system \
#     --controller-name sealed-secrets-controller > sealed-secrets-cert.pem
#   (kubeseal: brew/apt install kubeseal, or grab it from the sealed-secrets
#    releases page; pin the version matching controller 0.41.2)
#
# EACH TIME (re)sealing:
#   kubectl create secret generic interlink-slurm-secrets \
#     --namespace interlink \
#     --from-file=munge.key=/secure/path/munge.key \
#     --from-file=slurm.conf=/secure/path/slurm.conf \
#     --dry-run=client -o yaml \
#   | kubeseal --cert sealed-secrets-cert.pem --scope strict \
#       --namespace interlink --format yaml \
#   > manifests/sealed/interlink-slurm-secrets.sealed.yaml
#
#   git add manifests/sealed/ && git commit -m "seal slurm secrets" && git push
#   argocd app sync interlink        # controller decrypts -> real Secret appears
#
# Verify: kubectl -n interlink get secret interlink-slurm-secrets
# Strict scope (default): the SealedSecret only decrypts in namespace
# `interlink` under name `interlink-slurm-secrets` — exactly where the
# virtual-node pod mounts it.
#
# NOTE: keys are `munge.key` and `slurm.conf` — the values file mounts them at
# /var/secrets/munge/munge.key and /etc/slurm/slurm.conf respectively.
