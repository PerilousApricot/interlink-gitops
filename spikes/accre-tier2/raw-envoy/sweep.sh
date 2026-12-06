#!/bin/bash
# Raw-stack version sweep: does ANY envoy build re-inject full-duplex body?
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
  docker image inspect "$TAG" >/dev/null 2>&1 || docker pull -q "$TAG" >/dev/null 2>&1
  docker run -d --network host --name raw-envoy -v /home/hermes/tier2-spike/raw-envoy:/cfg:ro "$TAG" -c /cfg/bootstrap-bidi.yaml >/dev/null 2>&1
  sleep 5
  CID=$(head -c8 /dev/urandom | od -An -tx1 | tr -d ' \n')
  curl -s -m 12 -X POST localhost:10000/v1/chat/completions -H 'Content-Type: application/json' -d "{\"model\":\"raw/test\",\"messages\":[{\"role\":\"user\",\"content\":\"x\"}],\"canary\":\"$CID\"}" >/dev/null 2>&1
  sleep 1
  case "$(curl -s -m 5 localhost:8901/admin/last 2>/dev/null)" in
    *$CID*) R=SURVIVED;; ""*) R="NO-BACKEND-CONTACT";; *) R=WIPED;;
  esac
  echo "SWEEP $TAG -> $R"
done
stop
echo SWEEP-DONE
