#!/usr/bin/env bash
set -euo pipefail

: "${OCIR_PREFIX:?Definir OCIR_PREFIX, ex: cdg.ocir.io/axabc123/bdcc-rouissiya-group}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TAG="${1:-$(git -C "$ROOT" rev-parse --short=12 HEAD)}"
PLATFORM="${PLATFORM:-linux/arm64}"

if [ "$TAG" = "latest" ]; then
  echo "Tag 'latest' refuse : utiliser un tag immuable (sha git par defaut)." >&2
  exit 1
fi
if [ -z "${ALLOW_DIRTY:-}" ] && [ -n "$(git -C "$ROOT" status --porcelain)" ]; then
  echo "Arbre git modifie : commiter d'abord (ou ALLOW_DIRTY=1) pour que le tag $TAG decrive exactement l'image." >&2
  exit 1
fi

echo "Plateforme cible : $PLATFORM (noeuds E5 = linux/amd64, A1 = linux/arm64)"

services=(discovery-service config-service gateway-service account-service transaction-service notification-service)

docker buildx inspect bdcc-builder >/dev/null 2>&1 || docker buildx create --name bdcc-builder --use
docker buildx use bdcc-builder

for svc in "${services[@]}"; do
  echo "==> ${svc}:${TAG}"
  docker buildx build --platform "$PLATFORM" \
    -f "$ROOT/$svc/Dockerfile" \
    -t "$OCIR_PREFIX/$svc:$TAG" \
    --push "$ROOT"
done

echo "==> frontend:${TAG}"
docker buildx build --platform "$PLATFORM" \
  -t "$OCIR_PREFIX/frontend:$TAG" \
  --push "$ROOT/frontend"

mirror() {
  echo "==> miroir $1 -> $OCIR_PREFIX/$2"
  docker buildx imagetools create -t "$OCIR_PREFIX/$2" "$1"
}
mirror quay.io/keycloak/keycloak:26.2 keycloak:26.2
mirror apache/kafka:3.9.0            kafka:3.9.0
mirror mysql:8.4                     mysql:8.4

# Observabilite (deploy-k8s.sh avec OBSERVABILITY=true). Versions alignees sur deploy/helm/bdcc-bank/values.yaml.
if [ "${OBSERVABILITY:-false}" = "true" ]; then
  mirror docker.elastic.co/elasticsearch/elasticsearch:8.17.0        elasticsearch:8.17.0
  mirror docker.elastic.co/kibana/kibana:8.17.0                      kibana:8.17.0
  mirror docker.elastic.co/beats/filebeat:8.17.0                     filebeat:8.17.0
  mirror quay.io/prometheus/prometheus:v3.1.0                        prometheus:v3.1.0
  mirror grafana/grafana:11.4.0                                      grafana:11.4.0
  mirror registry.k8s.io/kube-state-metrics/kube-state-metrics:v2.14.0 kube-state-metrics:v2.14.0
fi

echo
echo "Images publiees sous $OCIR_PREFIX avec le tag immuable : $TAG"
echo "Mode oke : bash scripts/deploy-k8s.sh $TAG (Cloud Shell). Mode vm : image_tag = \"$TAG\" dans la stack."
