#!/bin/bash
# Raw-envoy isolation stack: fake backend :8901, echo-extproc :9000, envoy :10000
cd ~/tier2-spike
REPLICA_ID=rawfake PORT=8901 python3 fake-vllm.py &
FAKE=$!
~/tier2-spike/echo-extproc/echo-extproc &
ECHO=$!
sleep 1
docker run --rm --network host --name raw-envoy \
  -v /home/hermes/tier2-spike/raw-envoy:/cfg:ro \
  docker.io/envoyproxy/envoy:v1.40.2 -c /cfg/bootstrap-bidi.yaml -l debug 2>&1 | tee /tmp/raw-envoy.log &
ENV=$!
trap 'kill $FAKE $ECHO 2>/dev/null; docker stop raw-envoy >/dev/null 2>&1' EXIT
echo "RAWSTACK-UP"
wait -n
