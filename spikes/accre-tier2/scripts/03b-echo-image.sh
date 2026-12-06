#!/usr/bin/env bash
# Drift #6 found on rebuild 12-06: echo-backend runs the locally-built echo-extproc
# image; it must exist in kind before the exported stack applies.
set -euo pipefail
cd "$(dirname "$0")/../echo-extproc"
export PATH=/home/hermes/opt/go/bin:$PATH
[ -x echo-extproc ] || CGO_ENABLED=0 go build -buildvcs=false -o echo-extproc .
docker build -q -t echo-extproc:dev . | tail -1
kind load docker-image echo-extproc:dev --name ${KIND_NAME:-tier2}
echo GATE echo-image-loaded
