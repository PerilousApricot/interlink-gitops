#!/bin/bash
# Verbose per-version raw repro with diagnostics
cd /home/hermes/tier2-spike/raw-envoy
stop() {
  docker rm -f raw-envoy >/dev/null 2>&1
  local p
  p=$(ss -tlnp 2>/dev/null | grep -w 8901 | grep -oP 'pid=\K[0-9]+' | head -1); [ -n "$p" ] && kill "$p" 2>/dev/null
  p=$(ss -tlnp 2>/dev/null | grep -w 9000 | grep -oP 'pid=\K[0-9]+' | head -1); [ -n "$p" ] && kill "$p" 2>/dev/null
  sleep 1
}
for TAG in docker.io/envoyproxy/envoy:v1.34.9 docker.io/envoyproxy/envoy:v1.35.13 docker.io/envoyproxy/envoy-dev:latest; do
  stop
  (cd /home/hermes/tier2-spike && REPLICA_ID=rawfake PORT=8901 setsid python3 fake-vllm.py >/tmp/fake-sw.log 2>&1 < /dev/null &)
  (cd /home/hermes/tier2-spike/echo-extproc && setsid ./echo-extproc >/tmp/echo-sw.log 2>&1 < /dev/null &)
  sleep 2
  docker run -d --network host --name raw-envoy -v /home/hermes/tier2-spike/raw-envoy:/cfg:ro "$TAG" -c /cfg/bootstrap-bidi.yaml >/dev/null 2>&1
  sleep 6
  HEALTH=$(docker exec raw-envoy curl -s -m 3 localhost:9901/ready 2>/dev/null || echo NOTREADY)
  CODE=$(curl -s -o /tmp/resp-sw -w '%{http_code}' -m 12 -X POST localhost:10000/v1/chat/completions -H 'Content-Type: application/json' -d "{\"model\":\"raw/test\",\"messages\":[{\"role\":\"user\",\"content\":\"x\"}],\"canary\":\"SW$RANDOM\"}" 2>/dev/null)
  LAST=$(curl -s -m 5 localhost:8901/admin/last 2>/dev/null)
  SURV=NO; case "$LAST" in *SW*) SURV=YES;; esac
  ERRS=$(docker logs raw-envoy 2>&1 | grep -acaiE 'error' || true)
  NACK=$(docker logs raw-envoy 2>&1 | grep -aE 'error|does not|invalid' | head -1 | cut -c1-120)
  echo "TAG=$TAG ready=$HEALTH http=$CODE last='${LAST:0:60}' errs=$ERRS note='$NACK'"
done
stop
echo VERBOSE-DONE
