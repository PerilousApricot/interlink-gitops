#!/bin/bash
# Bisection pass 2 (fixed harness): envoy images 1.38 -> 1.35
export KUBECONFIG=~/.kube/tier2.yaml
OUT=~/tier2-spike/bisect-results2.jsonl
: > $OUT
for TAG in distroless-v1.38.9 distroless-v1.37.11 distroless-v1.36.13 distroless-v1.35.13; do
  echo "=== $TAG"
  kubectl -n default patch envoyproxy tier2-envoy --type merge \
    -p "{\"spec\":{\"provider\":{\"type\":\"Kubernetes\",\"kubernetes\":{\"envoyDeployment\":{\"container\":{\"image\":\"docker.io/envoyproxy/envoy:$TAG\"}}}}}}" || { echo "$TAG PATCH-FAIL"; echo "{\"tag\":\"$TAG\",\"verdict\":\"PATCH-FAIL\"}" >> $OUT; continue; }
  DEP=$(kubectl -n default get deploy -l gateway.envoyproxy.io/owning-gateway-name=tier2-gateway -o jsonpath='{.items[0].metadata.name}')
  if ! kubectl -n default rollout status deploy/$DEP --timeout=300s >/dev/null; then
    echo "{\"tag\":\"$TAG\",\"verdict\":\"ROLLOUT-FAIL\"}" >> $OUT; echo "$TAG ROLLOUT-FAIL"; continue
  fi
  RUN=$(kubectl -n default get deploy $DEP -o jsonpath='{.spec.template.spec.containers[0].image}')
  echo "$TAG running=$RUN"
  sleep 15
  NACK=$(kubectl -n envoy-gateway-system logs deploy/envoy-gateway --since=90s 2>/dev/null | grep -ci NACK || true)
  IP1=$(kubectl -n default get pod -l app=tier2-mix,variant!=b -o jsonpath='{.items[0].status.podIP}' 2>/dev/null)
  IP2=$(kubectl -n default get pod -l app=tier2-mix,variant=b -o jsonpath='{.items[0].status.podIP}' 2>/dev/null)
  kubectl -n default delete pod bisect-probe --wait=true --ignore-not-found >/dev/null 2>&1
  kubectl -n default apply -f - <<EOF >/dev/null
apiVersion: v1
kind: Pod
metadata: {name: bisect-probe, namespace: default}
spec:
  restartPolicy: Never
  containers:
  - name: p
    image: python:3.12-slim
    command: ["python3","-c"]
    args:
    - |
      import json,urllib.request,time,uuid
      cid=uuid.uuid4().hex[:8]
      req=urllib.request.Request("http://tier2-gateway.default.svc:8080/mix/v1/chat/completions",
        data=json.dumps({"model":"tier2/mix-model","messages":[{"role":"user","content":"x"}],"canary":cid}).encode(),
        headers={"Content-Type":"application/json"})
      try: status=urllib.request.urlopen(req,timeout=25).status
      except Exception as e: status=f"ERR {e}"
      time.sleep(1)
      hit=None
      for ip in ["$IP1","$IP2","172.28.0.3"]:
          if not ip: continue
          try:
              last=urllib.request.urlopen(f"http://{ip}:8000/admin/last",timeout=5).read().decode()
              if cid in last: hit=ip
          except Exception: pass
      print(f"PROBE status={status} canary={cid} body_survived={hit or 'NO'}")
EOF
  if kubectl -n default wait --for=jsonpath='{.status.phase}'=Succeeded pod/bisect-probe --timeout=150s >/dev/null 2>&1; then
    RES=$(kubectl -n default logs bisect-probe 2>/dev/null | grep PROBE)
  else
    RES="PROBE TIMEOUT status=PENDING body_survived=?"
  fi
  if echo "$RES" | grep -q "body_survived=NO"; then V=WIPED; elif echo "$RES" | grep -q "body_survived=172\|body_survived=10\."; then V=OK; elif [ "${NACK:-0}" -gt 0 ]; then V=NACK; else V=UNKNOWN; fi
  echo "{\"tag\":\"$TAG\",\"verdict\":\"$V\",\"nack\":${NACK:-0},\"probe\":\"$RES\"}" >> $OUT
  echo "$TAG -> $V | $RES"
done
echo "ALL DONE"