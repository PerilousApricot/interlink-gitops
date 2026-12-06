#!/bin/bash
cd /home/hermes/tier2-spike
REPLICA_ID=rawfake PORT=8901 python3 fake-vllm.py >/tmp/fake-v33.log 2>&1 &
F=$!
./echo-extproc/echo-eppstyle >/tmp/echo-v33.log 2>&1 &
E=$!
sleep 2
TAG=${1:-docker.io/envoyproxy/envoy:v1.33.2}
BOOT=${2:-bootstrap.yaml}
docker rm -f raw-envoy >/dev/null 2>&1
docker run --rm --network host --name raw-envoy \
  -v /home/hermes/tier2-spike/raw-envoy:/cfg:ro \
  "$TAG" -c /cfg/$BOOT > /tmp/raw-v33.log 2>&1 &
D=$!
trap 'kill $F $E 2>/dev/null; docker stop raw-envoy >/dev/null 2>&1' EXIT
echo STACK-V33-UP
wait -n
