# Tier-2 (InferencePool/EPP) × interLink — mustard sandbox findings

Cluster: kind `tier2` (127.0.0.1:16444, kubeconfig ~/.kube/tier2.yaml) — production
mustard k3s NOT touched. interLink virtual node → mustard's SYSTEM SLURM (jobs
submit as hermes; sandbox SLURM retired). Date: 2026-12-05/06.

## Stack (versions as installed)
- Envoy Gateway v1.10.0 (aieg base values + inferencepool addon values:
  extensionManager.backendResources + GatewayNamespace deploy mode)
- Agent Router / AI Gateway v1.3.0 (ai-gateway-controller doubles as EG's
  extension server that resolves InferencePool backends)
- Gateway API Inference Extension CRDs v1.0.1; EPP = ghcr.io/llm-d/llm-d-router-endpoint-picker:main
  (llm-d config: queue-scorer + kv-cache-utilization-scorer + prefix-cache-scorer, weight 1)
- interlink chart 0.6.2 → API/VK images float to 0.6.4-pre2 (chart pins :latest;
  version-discipline lesson applies), plugin binary 0.6.3 on host
  (~/tier2-spike/start-plugin-system.sh + SlurmConfig-system.yaml, system slurm.conf,
  ResourceScriptPath=slurm-demo/interlink/resources.sh for real MemAvailable)
- Gateways: `tier2-gateway` (ns default, EnvoyProxy JSON accesslog incl upstream_host);
  routes: /v1→pool vllm-llama3-8b-instruct (upstream sim), /mix→pool tier2-mix
- Pool tier2-mix: selector app=tier2-mix, port 8000, EPP tier2-mix-epp (cloned from
  the llama3 EPP; SA reused). Backends: 2 in-cluster fake-vllm (Deployment),
  1 SLURM job via VK pod (~/tier2-spike/vk-slurm-pod.yaml), fake serves mutable
  metrics via GET /admin/set?queue=&cache=&running= (fake-vllm.py)

## Headline results
1. **Tier-2 core works**: ext_proc callout per request; Envoy dials
   `x-gateway-destination-endpoint` pod IP directly (upstream_host == pod IP, not
   ClusterIP). FailClose verified semantics (excludes unhealthy endpoints, keeps
   serving from healthy ones).
2. **TUNNEL-OFF VK pod**: podIP=`127.0.0.1` (job localhost). EPP discovered it,
   probed 127.0.0.1:8000 2430×, all failed, health-filtered it out. Fails
   GRACEFULLY (pool keeps serving) — but SLURM replicas are simply invisible to
   Tier-2. This is the concrete form of the ACCRE blocker.
3. **TUNNEL-ON (enableTunnel=true, pod has named containerPort)**: interLink
   auto-creates shadow wstunnel Deployment+Service (ns `<user-ns>-shadow`) AND the
   VK pod's podIP becomes the SHADOW POD's IP (10.244.1.39) — a cluster-routable
   endpoint tunneling to the job's localhost:8000.
4. **Mixed pool, metrics-steered**: set both in-cluster replicas busy
   (queue 8/9, cache 0.95/0.98) → **8/8 requests routed to `slurm-1`**
   (SLURM-executed replica, across the fabric, via tunnel). Steady-state
   metrics-driven cross-boundary routing with STOCK interLink. No fork needed.
5. Static equal metrics → EPP sticks to one replica (deterministic max-score,
   not round-robin). Not a bug; matters for autoscaling demos.

## Pitfalls hit (fixed in this tree)
- k8s 1.37 strict validation: shadow Service ports need names when >1 port →
  customTemplate port-name fallback `{{ if .Name }}…{{ else }}{{ printf "p%d" .Port }}`
  (old demo template broke with `spec.ports[1].name: Required value`); also name
  containerPort on VK pods (`ports: [{name: http, …}]`).
- ai-gateway-controller reconciles InferencePool at creation; if the EPP Service
  doesn't exist yet it sticks "custom backend InferencePool … not found" on the
  HTTPRoute until **both** controllers restart (or pool re-applied after EPP svc).
- InferencePool v1 CRD: `failureMode` belongs under `endpointPickerRef`, not spec.
- interLink image drift: chart 0.6.2 with :latest → got 0.6.4-pre2; pin for prod.
- VK allocatable memory comes from SLURM FreeMem (buff/cache) unless
  ResourceScriptPath set → 324Mi junk → pods unschedulable; resources.sh fixes.
- wstunnel dial target for in-situ demo = kind cp bridge IP 172.18.0.3:32080
  (NodePorts not on host loopback).

## Implications for ACCRE design
- Two viable Tier-2 paths, both untested-at-scale:
  A) **L3 route** (k8s→compute, SNAT egress): VK podIP=compute IP, EPP dials
     direct. Zero proxy hop. Needs network sign-off.
  B) **stock interLink tunnel (tunnel-on + exposed ports)**: proven here
     end-to-end; costs a wstunnel shadow pod per replica + WebSocket proxy hop;
     prod needs wildcard DNS + ingress for tunnel registration (existing pattern
     from the vampire site).
- Open questions to close before prod:
  - SSE streaming token throughput/latency through wstunnel with REAL vLLM
    (fake here doesn't stream; old demo proved non-stream + tunnel only)
  - EPP prefix-cache-scorer behaviour via tunneled /metrics (works; prefix trie
    is EPP-side, no compute-side requirements)
  - shadow-pod-per-replica overhead at 50–100 replica scale
  - FailClose + SLURM preemption: replica vanishes → tunnel shadow deleted →
    EPP excludes (old demo: drain <5s) ✓ acceptable
- Mustard demo is architecturally faithful for control-plane; cannot show GPU
  or real vLLM metrics realism (see slurm-demo NOTES for vllm-cpu path).

## Repro
install.sh (EG+aieg+GIE+sim pools) → gateway.yaml → mixed pool manifests in-line
in session history; plugin: tier2-spike/start-plugin-system.sh; VK pod:
tier2-spike/vk-slurm-pod.yaml; steer: GET /admin/set on any replica.
Traffic: in-cluster curl to tier2-gateway.default.svc:8080/mix/v1/chat/completions
(kind NodePorts not on host loopback; use a busybox pod).

## Option A (direct L3) — PROVEN 2026-12-06
- interlink.eu/pod-ip annotation (documented since v0.1.0, create.go passes it
  straight to Status.PodIP) + tunnel OFF → VK pod reports podIP=172.28.0.3
  (mustard's SLURM NodeAddr — system slurm.conf already pins it "so k3s pods
  reach this"). No shadow pods; kind pods reach it via docker-bridge→LAN.
- 8/8 metrics-steered requests → slurm-1; envoy upstream_host=172.28.0.3:8000.
- SSE streaming DIRECT-L3: 13 chunks, ttfb=0.0s, spread 1.8s — perfect.

## NEW BLOCKER (gateway-side, NOT interLink): ext_proc full-duplex body wipe
- Any request through tier2-gateway arrives at the backend with ZERO body bytes
  (fake's /admin/last captured {} = empty; in-cluster replicas equally affected).
  Fakes tolerate it; real vLLM would 400. Silent: HTTP 200 everywhere.
- Chain evidence: envoy debug log shows full 282-byte body delivered to EPP;
  EPP echoes protocol-correct chunked StreamedResponse+EOS (llm-d-router
  main = HEAD today); backend gets 0 bytes. Envoy 1.40.2 (EG v1.10).
- Envoy drains the original body in FULL_DUPLEX_STREAMED ("just drain the
  data") — upstream body comes ONLY from the ext_proc echo. Echo lost = wiped.
- Related upstream: envoy #43983/#41654 (full-duplex truncation, two filters —
  ours had aieg extproc too until removed; persists with EPP-only!), #45470.
- aieg (Agent Router) injects its ext_proc into EVERY listener while it is the
  extensionManager xdsTranslator hook; removing hook = InferencePool
  resolution dies (EG v1.10 has NO native InferencePool support). Removing the
  gateway's aigateway.envoyproxy.io/uuid claim removed aieg's *filter* but
  resolution survived (cluster endpointpicker_* already built).
- EnvoyPatchPolicy: Accepted=True but changes never reach Envoy (likely aieg
  post-translation hook rebuilds listener after patch; "successfully applied"
  for jsonPaths that visibly do nothing). Treat as unreliable on this stack.
- Repro: kubectl pod POST /mix/v1/chat/completions then GET backend /admin/last.

## 8. ROOT CAUSE of the request-body wipe (2026-12-06)

**Verdict: upstream Envoy defect in ext_proc FULL_DUPLEX_STREAMED body
re-injection. Reproduced with vanilla upstream Envoy, hand-written
bootstrap, and a 90-line trivial echo processor. NOT interLink, NOT EPP,
NOT aieg/EG config, NOT the test harness.**

### Evidence chain
1. Bisection pass 2 (authoritative, bisect-results2.jsonl): in-cluster
   gateway WIPES the body on distroless-v1.35.13, v1.36.13, v1.37.11,
   v1.38.9, v1.39.6, v1.40.2. NACK count 0. Not a regression window.
2. Minimal echo ext_proc (~/tier2-spike/echo-extproc/main.go): replies
   empty CommonResponse to headers, echoes every RequestBody chunk with
   matching end_of_stream (and empty-chunk variant). Attached via plain
   EnvoyExtensionPolicy on rewrite-free route /echo: FullDuplexStreamed
   -> WIPED; Streamed -> WIPED; Buffered -> 500 (echo uses
   StreamedResponse shape, rejected: expected).
3. Raw-Envoy repro on host (~/tier2-spike/raw-envoy/): bootstrap with a
   single ext_proc filter -> EPP-less echo -> fake backend.
   - bootstrap.yaml (request-direction FULL_DUPLEX): WIPED.
   - bootstrap-bidi.yaml (llm-d discovery.md parity: bidi FULL_DUPLEX,
     message_timeout 600s): WIPED; variants plain-BodyMutation echo and
     500ms-delayed echo also WIPED.
   - bootstrap-noext.yaml control (no ext_proc filter): body SURVIVES.
4. Debug trace (v1.40.2): "Sending a body chunk of 303 bytes" then
   router "Executing cleanup()" <1ms later; upstream request reset;
   stream hangs to downstream timeout. Filter stats: stream_msgs
   sent=received, zero mutation/error counters.

### Why it matters
llm-d EPP requires FULL_DUPLEX_STREAMED (llm-d-router README.md:55,
docs/discovery.md:618). Every real chat-completion through this stack
reaches the backend with an EMPTY body (our fake tolerates it; real
vLLM would 400). Response-side streaming also wipes (chunks=0).
Adjacent upstream context: envoyproxy/envoy#43983 (two-filter race,
1.36/1.37 reports), fix #43175 insufficient; our repro has ONE filter
and still wipes on 1.40.2 -> stronger report than #43983.

### Artifacts
- ~/tier2-spike/echo-extproc/{main.go,Dockerfile} (ECHO_MODE=plain,
  ECHO_DELAY_MS knobs)
- ~/tier2-spike/raw-envoy/{bootstrap.yaml,bootstrap-bidi.yaml,
  bootstrap-noext.yaml,run.sh,variants.sh}
- bisect2.sh + bisect-results2.jsonl (cluster matrix)

### Next options
(a) file minimal envoy issue with the two-file repro;
(b) ask llm-d #epp channel whether their CI hits it (their quickstart
    uses the same raw config);
(c) probe a BUFFERED-body EPP mode as mitigation;
(d) Istio data plane as alternative (likely same core, config differs).

### Follow-ups (later, same day)
- BUFFERED mitigation: raw Envoy + plain-BodyMutation echo = body
  SURVIVES. But real llm-d EPP + BUFFERED = EPP resets the gRPC stream
  before Process() logs anything (both via port-forward and in-cluster
  raw-envoy pod, with/without authority override). EPP is full-duplex-
  only in practice (README:55). Mitigation dead.
- Single-filter raw repro version sweep (bidi config, echo processor):
  v1.34.9 WIPED, v1.35.13 WIPED, envoy-dev:latest (main) WIPED.
  Not fixed in main; version pinning is not a workaround.
- USER DIRECTIVE 12-06: do NOT file upstream.

## 8b. Follow-up 12-06 (setup-hunt per user challenge)
- EG's live EPP cluster uses TLS transport socket (parity gap noted) but wipe reproduces on raw stack WITHOUT any of it.
- echo-eppstyle (EPP-faithful ordering: defer header reply to EOS, single whole-body resp): still WIPED.
- llm-d E2E infra pins docker.io/envoyproxy/envoy:distroless-v1.33.2 (shared-envoy-resources.yaml) with FULL_DUPLEX both directions + message_timeout 1000s -> raw stack on v1.33.2: STILL WIPED (200 OK returned, backend {}). Not a version regression.
- Trace-level (-l trace, one-way config): 'Injecting 91 bytes ... end_of_stream is true' + 'Continuing processing' logged; grep 'encoding data via codec (size=91' == 0 -> injected data dies between injectDataToFilterChain and router codec. Ordering: Injecting occurs BEFORE 'router decoding headers'.
- Runtime-feature disables (ext_proc_inject_data_with_state_update, ext_proc_return_stop_iteration) + chunked TE: no change.
- Verdict unchanged: Envoy core full-duplex re-injection path. llm-d E2E presumably green because fake servers don't assert body bytes (their conformance targets their own processor).
## 8c. Real CPU vLLM as SLURM pool member
- vllm/vllm-openai-cpu:v0.34.0 + Qwen2.5-0.5B-Instruct via interLink: crash loop -> HF cache filled container tmpfs (tmpfs=/mem limit); fix: hostPath /home/hermes/hf-cache -> /hf (interLink supports hostPath bind mounts), HF_HUB_DISABLE_XET=1.

## 8d. CORRECTION 2026-12-06 — §8 VERDICT RETRACTED (user was right: local setup)
- ROOT CAUSE of the "body wipe": fake-vllm.py read bodies via Content-Length only.
  Envoy's full-duplex/streamed ext_proc re-injection re-encodes the body as
  Transfer-Encoding: chunked (Content-Length removed). The stub parsed chunked
  as empty -> recorded {} -> misread as an Envoy defect. Direct chunked POST to
  the stub (no Envoy) reproduced the "{}" exactly.
- Fixed stub (chunked-aware) + confirmation probes, same three classes:
  1) in-cluster EPP /mix full-duplex -> fake LAST = full JSON + canary;
     real CPU vLLM in same pool returned 4/4 real completions (uvicorn handles chunked)
  2) EnvoyExtensionPolicy request.body=FullDuplexStreamed + echo -> 500-byte payload intact
  3) raw vanilla Envoy v1.40.2 bootstrap-bidi (both directions FULL_DUPLEX) -> survived=YES
- 'encoding data via codec (size=91)' grep==0 explained: chunked framing logs different sizes.
- Still true: llm-d EPP refuses BUFFERED mode (gRPC abort); Option-A podIP via
  interlink.eu/pod-ip annotation verified (172.28.0.3, 1/1 Ready, EPP dials it).
- The Tier-2 stack is NOT blocked. Nothing to file upstream (never did).
