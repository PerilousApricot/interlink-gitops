# ACCRE Tier-2 spike — reproducible package

Everything needed to recreate the Tier-2 proof from `docs/accre-tier2.md`:
Kubernetes (kind) → interLink virtual-node → SLURM jobs → EPP endpoint-picking
→ Envoy Gateway → OpenAI-compatible responses, with compute **behind** SLURM.

Proven on `mustard` 2026-12-06 (see `notes/NOTES.md` for the full log, including
the §8→§8d retraction).

## Layout

```
values/            helm values captured from the live deployment (`helm get values`)
  eg.yaml                 Envoy Gateway v1.10.0 (extensionManager → aieg)
  aieg.yaml, aieg-crd.yaml  Envoy AI Gateway v1.3.0 (empty overrides)
  interlink-values.host.yaml  working interLink chart 0.6.2 values (mustard; tunnel ON,
                              customTemplate with named ports — see portability notes)
manifests/
  vk-slurm-vllm.yaml      real CPU vLLM as SLURM pod (pod-ip annotation = Option A)
  vk-slurm-pod.yaml       stub replica on the SLURM node
  fake-vllm.py            chunked-TE-aware stub backend oracle (/admin/last, /admin/set)
  live/stack.yaml         22 objects exported from the live cluster (pool, routes,
                          EPP, deployments, policies, services, endpoints)
  live/gatewayclass.yaml, live/configmap-fake-vllm-script.yaml
scripts/
  kind-config.yaml        the exact kind cluster config (v1.37.0, 1 worker)
  01-kind-up.sh … 05-verify.sh
  bisect2.sh, bisect-results2.jsonl   data-plane version matrix (pre-correction)
raw-envoy/                minimal single-filter Envoy repros (bootstrap.yaml, -bidi,
                          -noext control) + runners — kept for regression testing
echo-extproc/             ~90-line ext_proc echo processor (Go, FROM scratch image)
notes/NOTES.md            full spike log; §8d is the authoritative correction
```

## Recreate (mustard-style)

```
export KUBECONFIG=~/.kube/tier2.yaml
bash scripts/01-kind-up.sh        # kind cluster `tier2`
bash scripts/02-gateway-stack.sh  # EG v1.10.0 + AIG v1.3.0 (documented OCI sequence)
bash scripts/03-interlink-vk.sh   # interLink VK 0.6.2 against local slurmctld
bash scripts/04-workloads.sh      # configmaps, exported stack, vLLM + stub pods
bash scripts/05-verify.sh         # payload canaries: /real and EPP /mix paths
```

The scripts were distilled from individually-verified manual steps on
2026-12-06; run them in order and read the echoed gates. `05-verify.sh` is the
truth-check: canaries must appear in the backends' `/admin/last`.

## Portability checklist (what to change per site)

1. **`SITE_COMPUTE_IP`** — the compute-side **L3-routable** address (SLURM
   `NodeAddr`). It appears in: `manifests/vk-slurm-vllm.yaml`
   (`interlink.eu/pod-ip` annotation — this is the Option-A lever) and the
   `tier2-real` Endpoints in `manifests/live/stack.yaml`. Everything the EPP
   dials must be reachable *from the gateway pod's network*, not just from the
   control host.
2. **Single-host masking**: on mustard, kind + slurmctld + slurmd share one
   host, so `127.0.0.1` coincidences can fake success (this exact trap produced
   the §8 false alarm). On multi-node sites re-run `05-verify.sh` — canary
   probes, not connectivity pings — from an in-cluster pod.
3. **GPU vs CPU**: mustard is CPU-only (`--nv` dropped in `SlurmConfig.yaml`;
   keep `--no-eval --containall`). For GPU sites re-add `--nv` and swap the CPU
   image for `vllm/vllm-openai:<pin>`.
4. **Container tmpfs = memory budget** in the SLURM+Apptainer path: HF cache →
   hostPath volume (interLink supports `hostPath` binds), `HF_HUB_DISABLE_XET=1`,
   `TORCHINDUCTOR_CACHE_DIR`/`TORCH_EXTENSIONS_DIR` off-tmpfs, and
   `--enforce-eager` unless the JIT toolchain + writable cache are guaranteed.
   First inference ~30 s (warmup): raise gateway timeouts or pre-warm.
5. **k8s ≥1.37** requires *named* container ports; the VK `customTemplate` in
   `values/interlink-values.host.yaml` emits `name: p<port>` fallbacks — needed
   for chart 0.6.2 on new clusters (chart 0.6.2 pulls images 0.6.4-pre2).
6. **Slurm account/partition/quality-of-service** names and the jobs dir are
   in `values/interlink-values.host.yaml`; also CSR auto-approval for the VK's
   kubelet certs (see `docs/mustard-bringup.md` for the production flow).
7. **Stub oracle**: if you write your own test backend, it MUST parse
   `Transfer-Encoding: chunked` (Envoy streamed/full-duplex re-injection drops
   Content-Length). See NOTES §8d before trusting any "body was wiped" result.

## Verification matrix (last run, mustard 2026-12-06)

| path                                   | result |
|----------------------------------------|--------|
| kind → gateway /real → SLURM vLLM      | `E2E-OK`, model `tier2/qwen05` |
| SSE through gateway                    | 42 chunks / 2.2 s |
| EPP pool `/mix` (full-duplex ext_proc) | real vLLM completions; stub canaries intact |
| metrics steering (saturate stubs)      | 4/4 selection flips to SLURM replica |

*This package was AI-generated (Hermes agent).*
