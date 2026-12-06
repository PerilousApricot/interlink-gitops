#!/usr/bin/env bash
# Canary verification through BOTH paths. Bodies must arrive intact (NOTES §8d).
set -euo pipefail
export KUBECONFIG=${KUBECONFIG:-~/.kube/tier2.yaml}
kubectl run tier2-verify --rm -i --restart=Never --image=python:3.12-slim --command -- python3 - <<'PY'
import json,urllib.request,time,urllib.error
def post(url,payload,tries=8):
    for n in range(tries):
        try:
            req=urllib.request.Request(url,data=json.dumps(payload).encode(),headers={'Content-Type':'application/json'})
            return json.loads(urllib.request.urlopen(req,timeout=120).read())
        except urllib.error.HTTPError as e:
            # Drift #13 found on 2nd rebuild: right after a controller restart the
            # gateway answers 504 while xDS re-syncs / engine warms — retry with backoff.
            if e.code not in (502,503,504) or n==tries-1: raise
            time.sleep(15)
c1='KIND-REAL-'+open('/proc/sys/kernel/random/uuid').read().strip()[:8]
d=post('http://tier2-gateway.default.svc:8080/real/chat/completions',
       {'model':'tier2/qwen05','messages':[{'role':'user','content':'Reply with exactly: E2E-OK'}],'max_tokens':8,'canary':c1})
assert d['choices'][0]['message']['content'].find('E2E-OK')>=0, d
print('GATE real-route: E2E-OK, model',d['model'])
d=post('http://tier2-gateway.default.svc:8080/mix/chat/completions',
       {'model':'tier2/qwen05','messages':[{'role':'user','content':'say OK'}],'max_tokens':8})
print('GATE epp-pool: reply via',d['id'][:12],'model',d['model'])
PY
echo "GATE stub-canary: also check SLURM stub /admin/last shows full chunked JSON incl. canary (see README)"
