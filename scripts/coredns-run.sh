#!/bin/bash
set -euo pipefail

docker run -d \
  --name coredns-01 \
  --restart=unless-stopped \
  --log-driver json-file \
  --log-opt max-size=500m \
  --log-opt max-file=10 \
  --volume=/data/coredns/:/data/coredns/ \
  -p 53:53/udp \
  -p 53:53/tcp \
  coredns/coredns:latest \
  -conf /data/coredns/Corefile
