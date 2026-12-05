# Follow-ups (validated in the demo, not yet ported to this repo)

## Agent Router / AI Gateway front door
The demo ran Envoy Gateway + AI Gateway in front of the vLLM pod with model
routing by the `model` field and pod-level endpoint tracking (kill/resubmit
drain test: drain <5s, recovery fully automatic). To port, add Applications
under `apps/` for, in install order (all charts on docker.io — the ghcr
paths 403):
1. `envoyproxy/gateway-crds-helm` v1.10.0 (apply CRDs server-side)
2. `envoyproxy/gateway-helm` v1.10.0 with the AI-Gateway hooks values
   (the `aieg` `enableBackend: true` values from the old repo
   `agent-router/aieg-eg-values.yaml`)
3. `envoyproxy/ai-gateway-crds-helm` v1.3.0
4. `envoyproxy/ai-gateway-helm` v1.3.0
5. a plain-manifests app from the old repo's `agent-router/manifests.yaml`
   (GatewayClass/Gateway/AIGatewayRoute/AIServiceBackend/EG Backend +
   ReferenceGrant). Two hard lessons documented there: the EG Backend MUST
   share the namespace of the shadow Service (refs have no namespace field)
   and the ReferenceGrant is required or routes go ResolvedRefs=False → 500.

## Sample vLLM workload
`vllm/vllm-pod.yaml` in the old demo repo shows an LLM pod on the virtual
node (SIF image, singularity-mounts annotation form, exposed port 8000 →
shadow ingress). Prod version needs the model/SIF paths on CephFS + a
partition/account QoS annotations before adding it as an Application.

## Multi-site
IMPLEMENTED for the mustard cluster (12-2026) via per-cluster disjoint trees,
because each cluster runs its OWN ArgoCD (destinations are all
`https://kubernetes.default.svc`): prod = root/root-app.yaml → apps/;
mustard = root/mustard/root-app.yaml → apps-mustard/. Per-site SealedSecrets
live under `environments/<site>/manifests/` — NEVER under `manifests/`, which
the prod app syncs recursively (a foreign SealedSecret there fails to decrypt
on prod and wedges its sync). Shared manifests are pinned per-file via
`directory.include` (e.g. csr-approver.yaml only). If sites multiply further,
switch to kustomize overlays instead of copying files.

## Security hardening worth doing
- Secrets policy: repo is public; any future in-cluster secret material goes
  in as a SealedSecret (sealed-secrets plugin), never a bare Secret.
- Custom AppProject instead of `default` (restrict source repos + dest
  namespaces; Application CRs live in `argocd` ns — scope its RBAC).
- Sidecar `:4001` has no auth (chart's OAUTH disabled): keep it firewalled to
  the k8s node CIDR; revisit interLink OIDC options when the sidecar supports
  enforcement.
- Pin chart + images by digest (`@sha256:`) if GHCR tag mutability worries you.
