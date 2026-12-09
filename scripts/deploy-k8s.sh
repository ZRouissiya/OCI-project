#!/usr/bin/env bash
# Deploie BDCC Bank sur OKE : secrets lus dans OCI Vault, puis chart Helm.
# Usage : bash scripts/deploy-k8s.sh <tag-image> [fichier-env]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TAG="${1:?Usage: deploy-k8s.sh <tag-image> [fichier-env]}"
[ "$TAG" != "latest" ] || { echo "Tag 'latest' refuse." >&2; exit 1; }
source "${2:-$ROOT/k8s.env}"
NS="${NAMESPACE:-bdcc}"
METRICS_SERVER_VERSION="${METRICS_SERVER_VERSION:-v0.8.0}"

secret() {
  oci secrets secret-bundle get-secret-bundle-by-name --vault-id "$VAULT_ID" --secret-name "$PROJECT-$1" \
    --query 'data."secret-bundle-content".content' --raw-output | base64 -d
}
apply() { kubectl -n "$NS" create "$@" --dry-run=client -o yaml | kubectl -n "$NS" apply -f -; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
umask 077

kubectl create namespace "$NS" --dry-run=client -o yaml | kubectl apply -f -

echo "==> secrets depuis OCI Vault"
for key in db-admin-password db-app-password keycloak-admin-password demo-users-password tx-service-client-secret; do
  secret "$key" > "$work/$key"
done
apply secret generic bdcc-secrets --from-file="$work"
auth="$(printf '%s:%s' "$(secret ocir-username)" "$(secret ocir-auth-token)" | base64 | tr -d '\n')"
printf '{"auths":{"%s":{"auth":"%s"}}}' "$OCIR_HOST" "$auth" > "$work/dockerconfig"
apply secret generic ocir-pull --type=kubernetes.io/dockerconfigjson --from-file=.dockerconfigjson="$work/dockerconfig"

if ! kubectl -n "$NS" get secret bdcc-tls >/dev/null 2>&1; then
  echo "==> certificat TLS auto-signe pour $PUBLIC_IP"
  openssl req -x509 -newkey rsa:2048 -nodes -days 365 -keyout "$work/tls.key" -out "$work/tls.crt" \
    -subj "/O=BDCC Bank/CN=$PUBLIC_IP" -addext "subjectAltName=IP:$PUBLIC_IP" 2>/dev/null
  apply secret tls bdcc-tls --cert="$work/tls.crt" --key="$work/tls.key"
fi

echo "==> configuration nginx et realm Keycloak"
dns="$(kubectl -n kube-system get svc kube-dns -o jsonpath='{.spec.clusterIP}')"
sed -e "s/resolver 127.0.0.11/resolver $dns/" \
    -e "s#http://gateway-service:8888#http://gateway-service.$NS.svc.cluster.local:8888#" \
    -e "s#http://keycloak:8080#http://keycloak.$NS.svc.cluster.local:8080#" \
    -e 's#^\(\s*\)client_max_body_size.*#&\n\1if ($http_x_forwarded_proto = "http") { return 301 https://$host$request_uri; }#' \
    "$ROOT/frontend/nginx.conf" > "$work/default.conf"
apply configmap frontend-nginx --from-file=default.conf="$work/default.conf"
apply configmap keycloak-realm --from-file=realm-export.json="$ROOT/keycloak/realm-export.json"

echo "==> bases MySQL HeatWave"
cat > "$work/init.sh" <<'SQLSH'
export MYSQL_PWD="$DB_ADMIN_PASSWORD"
mysql -h "$DB_HOST" -u admin <<SQL
CREATE DATABASE IF NOT EXISTS account_db;
CREATE DATABASE IF NOT EXISTS transaction_db;
CREATE DATABASE IF NOT EXISTS keycloak CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS 'bdcc'@'%' IDENTIFIED BY '$DB_APP_PASSWORD';
ALTER USER 'bdcc'@'%' IDENTIFIED BY '$DB_APP_PASSWORD';
GRANT ALL PRIVILEGES ON account_db.* TO 'bdcc'@'%';
GRANT ALL PRIVILEGES ON transaction_db.* TO 'bdcc'@'%';
GRANT ALL PRIVILEGES ON keycloak.* TO 'bdcc'@'%';
SQL
SQLSH
apply configmap mysql-init --from-file=init.sh="$work/init.sh"
kubectl -n "$NS" delete job mysql-init --ignore-not-found
cat <<YAML | kubectl -n "$NS" apply -f -
apiVersion: batch/v1
kind: Job
metadata: { name: mysql-init }
spec:
  backoffLimit: 6
  template:
    spec:
      restartPolicy: OnFailure
      imagePullSecrets: [{ name: ocir-pull }]
      containers:
        - name: mysql
          image: $OCIR_PREFIX/mysql:8.4
          command: ["bash", "/init/init.sh"]
          env:
            - { name: DB_HOST, value: "$DB_HOST" }
            - { name: DB_ADMIN_PASSWORD, valueFrom: { secretKeyRef: { name: bdcc-secrets, key: db-admin-password } } }
            - { name: DB_APP_PASSWORD, valueFrom: { secretKeyRef: { name: bdcc-secrets, key: db-app-password } } }
          volumeMounts: [{ name: init, mountPath: /init }]
      volumes: [{ name: init, configMap: { name: mysql-init } }]
YAML
kubectl -n "$NS" wait --for=condition=complete job/mysql-init --timeout=300s

echo "==> metrics-server (HPA)"
kubectl apply -f "https://github.com/kubernetes-sigs/metrics-server/releases/download/$METRICS_SERVER_VERSION/components.yaml"

echo "==> chart Helm"
sizing=()
nodes="$(kubectl get nodes --no-headers | grep -cw Ready)"
if [ "$nodes" -lt 2 ]; then
  echo "    $nodes noeud pret : dimensionnement reduit (values-single-node.yaml)"
  sizing=(-f "$ROOT/deploy/helm/bdcc-bank/values-single-node.yaml")
fi
helm upgrade --install bdcc "$ROOT/deploy/helm/bdcc-bank" -n "$NS" \
  --set-string imagePrefix="$OCIR_PREFIX" --set-string imageTag="$TAG" \
  --set-string publicUrl="$PUBLIC_URL" --set-string publicIp="$PUBLIC_IP" --set-string dbHost="$DB_HOST" \
  --set-string loadBalancer.subnetId="$LB_SUBNET_ID" --set-string loadBalancer.nsgId="$LB_NSG_ID"

for d in discovery-service config-service keycloak account-service transaction-service notification-service gateway-service frontend; do
  kubectl -n "$NS" rollout status "deployment/$d" --timeout=900s
done
kubectl -n "$NS" get pods -o wide
kubectl -n "$NS" get svc frontend
echo "Application : $PUBLIC_URL"
