#!/bin/bash
cd /home/hermes/tier2-spike
REPLICA_ID=rawfake PORT=8901 python3 fake-vllm.py >/tmp/fake-d.log 2>&1 &
F=$!
./echo-extproc/echo-eppstyle >/tmp/echo-d.log 2>&1 &
E=$!
sleep 2
docker run --rm --network host --name raw-envoy \
  -v /home/hermes/tier2-spike/raw-envoy:/cfg:ro \
  docker.io/envoyproxy/envoy:v1.40.2 -c /cfg/bootstrap-quicksync-static.yaml -l debug > /tmp/raw-debug.log 2>&1 &
D=$!
trap 'kill $F $E 2>/dev/null; docker stop raw-envoy >/dev/null 2>&1' EXIT
echo DEBUGSTACK-UP
wait -n
