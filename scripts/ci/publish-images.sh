#!/usr/bin/env bash
# Construit et publie les 7 images dans OCIR (utilise par le Jenkinsfile, sur l'instance Jenkins).
# Le jeton OCIR est lu dans OCI Vault par principal d'instance : aucun secret dans Jenkins ni dans le depot.
# Variables (definies par JCasC) : OCIR_HOST, OCIR_PREFIX, VAULT_ID, PROJECT, IMAGE_PLATFORM ; IMAGE_TAG par le pipeline.
set -euo pipefail
cd "$(dirname "$0")/../.."

: "${OCIR_HOST:?}" "${OCIR_PREFIX:?}" "${VAULT_ID:?}" "${PROJECT:?}" "${IMAGE_TAG:?}"
PLATFORM="${IMAGE_PLATFORM:-linux/amd64}"
export OCI_CLI_AUTH="${OCI_CLI_AUTH:-instance_principal}"

if [ "$IMAGE_TAG" = "latest" ]; then
  echo "Tag 'latest' refuse : utiliser un tag immuable (SHA du commit)." >&2
  exit 1
fi

secret() {
  oci secrets secret-bundle get-secret-bundle-by-name --vault-id "$VAULT_ID" --secret-name "$PROJECT-$1" \
    --query 'data."secret-bundle-content".content' --raw-output | base64 -d
}

# Configuration Docker jetable : le jeton n'est jamais ecrit dans ~/.docker de l'utilisateur jenkins.
DOCKER_CONFIG="$(mktemp -d)"
export DOCKER_CONFIG
trap 'rm -rf "$DOCKER_CONFIG"' EXIT

secret ocir-auth-token | docker login "$OCIR_HOST" -u "$(secret ocir-username)" --password-stdin

services=(discovery-service config-service gateway-service account-service transaction-service notification-service)
for svc in "${services[@]}"; do
  echo "==> $svc:$IMAGE_TAG ($PLATFORM)"
  docker build --platform "$PLATFORM" -f "$svc/Dockerfile" -t "$OCIR_PREFIX/$svc:$IMAGE_TAG" .
  docker push "$OCIR_PREFIX/$svc:$IMAGE_TAG"
done

echo "==> frontend:$IMAGE_TAG ($PLATFORM)"
docker build --platform "$PLATFORM" -t "$OCIR_PREFIX/frontend:$IMAGE_TAG" frontend
docker push "$OCIR_PREFIX/frontend:$IMAGE_TAG"

echo "Images publiees sous $OCIR_PREFIX avec le tag $IMAGE_TAG"
