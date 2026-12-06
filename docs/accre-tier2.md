# ACCRE Tier-2: inference endpoint-picking across the SLURM boundary

Spike record, 2026-12-05/06, host `mustard` (kind cluster `tier2`, not mustard's
production k3s). Goal: validate the design in which **all GPUs live behind SLURM
and never join Kubernetes** (ACCRE policy: *"In the ACCRE case we would ALWAYS
use slurm and never directly deploy GPU in kubernetes"*), while still using the
Gateway API Inference Extension (GIE) + Envoy AI Gateway (AIG) + Envoy Gateway
(EG) stack — "Tier-2" — for metrics-based endpoint picking (EPP).

**Outcome: the Tier-2 path works end-to-end across the SLURM boundary.**

## Components as deployed

- **interLink virtual-node** (`interlink-helm-chart` 0.6.2, images 0.6.4-pre2)
  against mustard's **system slurmctld** (24.11.5). `interlink-slurm-node`
  advertises 12 CPU / ~9 GiB. Jobs run as `srun` + Apptainer.
- **Envoy Gateway** `gateway-helm-v1.10.0` + **Envoy AI Gateway** v1.3.0
  (hard dependency: aieg supplies the InferencePool → xDS translation; removing
  it leaves `ResolvedRefs=False`) + **GIE** v1.0.1 / llm-d EPP images.
- Gateway `tier2-gateway` :8080, class `aigw-run`. kind has no LB, so always
  probe from an in-cluster pod.

## Proven

1. **SLURM job = cluster-visible Pod.** interLink VK creates pods on
   `interlink-slurm-node`; job churn is invisible to mustard tenants.
2. **Option A (direct L3 `podIP`) works today**: the
   `interlink.eu/pod-ip: "<compute-node L3>"` pod annotation makes the VK
   publish a real routable `podIP` (verified: `172.28.0.3`, `1/1 Ready`); the
   EPP discovers, health-scrapes and **dials that IP directly** — traffic
   crossed the boundary through the full EPP path with intact payloads.
3. **Tunnel mode (Option B) also works**: wstunnel shadow pod gives a
   cluster-routable podIP; 8/8 metrics-steered requests crossed the boundary.
   (Retrospective: that run also carried the pod-ip annotation, so it was
   already riding Option A.) Without either, `podIP: 127.0.0.1` and the EPP
   health-filters the endpoint (2430 probes, 0 selections) — degrades safely.
4. **EPP endpoint picking is real**: saturating the two in-cluster stub
   replicas via their admin gauge flipped selection to the SLURM-side replica
   **4/4**; selection follows live vLLM `/metrics`; cache-aware skew 40:2
   in-cluster.
5. **Gateway → real vLLM on the SLURM side**:
   - Remote GPU box (`llama-flash-slurm…`, tailnet): `/v1/models`, a chat
     completion generating `GW-ROUTE-OK`, SSE 41 chunks (plain route).
   - **CPU-only vLLM in a SLURM job** (`vllm/vllm-openai-cpu:v0.34.0`,
     Qwen2.5-0.5B-Instruct, real `/health` readiness): plain route returned
     `GW-VLLM-OK` + 42 SSE chunks; **inside the InferencePool, via the full
     ext_proc full-duplex EPP path, it returned real completions 4/4 with
     request bodies intact.**
   - Ops gotchas: SLURM-container tmpfs = memory budget → HF cache via
     hostPath bind (interLink supports `hostPath` volumes) +
     `HF_HUB_DISABLE_XET=1`; `--enforce-eager` avoids torch-inductor JIT
     writing PCHs into the small tmpfs; first inference after boot is ~30 s
     (oneDNN warmup) — gateway timeouts can bite cold replicas.

## Resolved false alarm: "request bodies arrive empty"

Earlier in the spike we believed request bodies were wiped whenever ext_proc
full-duplex (`FULL_DUPLEX_STREAMED`) was active — "reproduced" on Envoy
v1.33.2–dev-main, with a trivial echo processor, and in raw single-filter
Envoy. **That verdict was wrong and is retracted.** Root cause was the spike's
test backend: `fake-vllm.py` (a `BaseHTTPRequestHandler` stub) read bodies via
`Content-Length` only, while Envoy's streamed/full-duplex re-injection
legitimately re-encodes the body as `Transfer-Encoding: chunked`. The stub
parsed chunked bodies as empty and recorded `{}`; every downstream conclusion
inherited that artifact. A hand-written chunked POST sent **directly** to the
stub (no Envoy anywhere) reproduced the "wipe" exactly; the moment a
standards-compliant server (uvicorn/vLLM) joined the pool, bodies arrived
intact. After making the stub chunked-aware, all three repro classes were
re-run and flipped:

| repro class (ext_proc full-duplex active)                          | before | after |
|---------------------------------------------------------------------|--------|-------|
| in-cluster EPP `/mix` → stub replica                                | `{}`   | full JSON + canary |
| in-cluster `EnvoyExtensionPolicy` `request.body=FullDuplexStreamed` | `{}`   | 500-byte payload intact |
| raw vanilla Envoy v1.40.2, single filter, bidi full-duplex          | `{}`   | `survived=YES` |

Superseded claims (kept for the record in `~/tier2-spike/NOTES.md` §8→§8d):
the v1.33.2–v1.40.2 "WIPED" version matrix, the trace-level "zero body bytes
written" observation (chunked framing simply logs different sizes), and
"BUFFERED is the only surviving mode". Still true: llm-d's EPP refuses
non-full-duplex body modes (BUFFERED → gRPC abort). Nothing was ever filed
upstream; no upstream defect exists here.

## What this means for ACCRE

- **Full Tier-2 is viable**: SLURM-hosted vLLM replicas advertised into
  Kubernetes via interLink with a real L3 `podIP` (`interlink.eu/pod-ip`),
  selected by the EPP on live metrics, proxied by Envoy Gateway — payloads
  intact. CPU-only proven on mustard; the same path serves a GPU vLLM over
  the tailnet.
- Productionization work remaining: have the VK report the compute-side
  `NodeAddr` as `podIP` automatically instead of the manual annotation (hook
  exists plugin-side); chart 0.6.2 → images 0.6.4-pre2 drift; k8s ≥1.37
  named-port strictness (VK customTemplate patched); single-host loopback
  coincidences in this spike mean prod should re-run the same probes with
  distinct nodes.

## Artifacts

- `~/tier2-spike/NOTES.md` — full spike log incl. §8d correction.
- `~/tier2-spike/raw-envoy/` — raw bootstraps (`bootstrap.yaml`, `-bidi`,
  `-buffered`, `-noext` control) and runners.
- `~/tier2-spike/echo-extproc/` — echo + `echo-eppstyle` processors (static).
- `~/tier2-spike/{vk-slurm-pod.yaml,vk-slurm-vllm.yaml,fake-vllm.py}` — SLURM
  pool members (chunked-aware stub + real CPU vLLM manifest).
- `~/tier2-spike/bisect2.sh` + results — version matrix (all "WIPED" rows
  invalid per §8d).

*This document was AI-generated (Hermes agent).*
