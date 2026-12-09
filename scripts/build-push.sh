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

echo
echo "Images publiees sous $OCIR_PREFIX avec le tag immuable : $TAG"
echo "Mode oke : bash scripts/deploy-k8s.sh $TAG (Cloud Shell). Mode vm : image_tag = \"$TAG\" dans la stack."
