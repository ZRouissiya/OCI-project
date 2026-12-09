#!/usr/bin/env bash
# Genere de la charge dans le cluster pour observer le HPA. Arret : load-test.sh stop
set -euo pipefail
NS="${NAMESPACE:-bdcc}"
if [ "${1:-start}" = "stop" ]; then
  kubectl -n "$NS" delete deployment charge --ignore-not-found
  exit 0
fi
kubectl -n "$NS" create deployment charge --image=busybox:1.36 --replicas="${REPLICAS:-4}" -- \
  /bin/sh -c 'while true; do for i in $(seq 1 20); do wget -q -O /dev/null http://gateway-service:8888/actuator/health & wget -q -O /dev/null http://frontend/ & done; wait; done'
echo "Observer : kubectl -n $NS get hpa -w"
