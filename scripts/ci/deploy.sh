#!/usr/bin/env bash
# Met a jour les images du release Helm existant sur OKE (utilise par le Jenkinsfile, sur l'instance Jenkins).
# L'instance est dans le VCN : elle atteint l'API Kubernetes privee sans l'exposer. Authentification par
# principal d'instance (jeton genere par `oci ce cluster generate-token`).
# Pre-requis : premier deploiement fait avec scripts/deploy-k8s.sh (secrets, TLS, bases, release `bdcc`).
set -euo pipefail
cd "$(dirname "$0")/../.."

: "${CLUSTER_ID:?}" "${REGION:?}" "${IMAGE_TAG:?}"
NS="${NAMESPACE:-bdcc}"
export OCI_CLI_AUTH="${OCI_CLI_AUTH:-instance_principal}"

KUBECONFIG="$(mktemp)"
export KUBECONFIG
trap 'rm -f "$KUBECONFIG"' EXIT

oci ce cluster create-kubeconfig --cluster-id "$CLUSTER_ID" --region "$REGION" --file "$KUBECONFIG" \
  --token-version 2.0.0 --kube-endpoint PRIVATE_ENDPOINT --overwrite

who="$(kubectl auth whoami -o jsonpath='{.status.userInfo.username}' 2>/dev/null || true)"
echo "Identite Kubernetes de Jenkins : ${who:-inconnue}"

if ! kubectl -n "$NS" auth can-i create deployments >/dev/null; then
  echo "Droits Kubernetes insuffisants (a faire une seule fois, depuis Cloud Shell) :" >&2
  echo "  kubectl create clusterrolebinding jenkins-deployer --clusterrole=cluster-admin --user='${who:-<identite ci-dessus>}'" >&2
  exit 1
fi

helm upgrade bdcc deploy/helm/bdcc-bank -n "$NS" --reuse-values \
  --set-string imageTag="$IMAGE_TAG" --wait --atomic --timeout 15m

kubectl -n "$NS" get pods
