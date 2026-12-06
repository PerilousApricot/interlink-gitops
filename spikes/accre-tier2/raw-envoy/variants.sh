#!/bin/bash
# Discriminator variants for the raw-envoy full-duplex repro
cd /home/hermes/tier2-spike/raw-envoy
for V in "streamed:" "plain:ECHO_MODE=plain" "delay500:ECHO_DELAY_MS=500"; do
  NAME=${V%%:*}; ASSOC=${V#*:}
  docker rm -f raw-envoy >/dev/null 2>&1
  pkill -f '[e]cho-extproc/echo-extproc' 2>/dev/null
  pkill -f '[f]ake-vllm.py' 2>/dev/null
  sleep 2
  if [ -z "$ASSOC" ]; then
    nohup bash run.sh >/tmp/rawstack.log 2>&1 &
  else
    nohup env $ASSOC bash run.sh >/tmp/rawstack.log 2>&1 &
  fi
  sleep 9
  CID=$(head -c8 /dev/urandom | od -An -tx1 | tr -d ' \n')
  RESP=$(curl -s -m 12 -X POST localhost:10000/v1/chat/completions -H 'Content-Type: application/json' -d "{\"model\":\"raw/test\",\"messages\":[{\"role\":\"user\",\"content\":\"x\"}],\"canary\":\"$CID\"}" | head -c 40)
  sleep 1
  LAST=$(curl -s -m 5 localhost:8901/admin/last)
  case "$LAST" in *$CID*) SURV=YES;; *) SURV=NO;; esac
  echo "VARIANT=$NAME survived=$SURV resp='${RESP:0:30}'"
done
echo VARIANTS-DONE
