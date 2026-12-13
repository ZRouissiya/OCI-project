#!/usr/bin/env bash
# Deploie BDCC Bank sur OKE : secrets lus dans OCI Vault, puis chart Helm.
# Usage : bash scripts/deploy-k8s.sh <tag-image> [fichier-env]
# OBSERVABILITY=true : deploie aussi Prometheus, Grafana, Elasticsearch, Kibana et Filebeat
# (images copiees dans OCIR par scripts/build-push.sh avec la meme variable ; docs/05-observabilite.md).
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

obs=()
if [ "${OBSERVABILITY:-false}" = "true" ]; then
  if ! kubectl -n "$NS" get secret observability-secrets >/dev/null 2>&1; then
    echo "==> secrets d'observabilite (generes ici, jamais affiches)"
    from=()
    for key in elastic-password kibana-password filebeat-password grafana-reader-password grafana-admin-password kibana-encryption-key; do
      openssl rand -hex 20 | tr -d "\n" > "$work/obs-$key"
      from+=("--from-file=$key=$work/obs-$key")
    done
    apply secret generic observability-secrets "${from[@]}"
  fi
  obs=(--set monitoring.enabled=true --set logging.enabled=true)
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
  --set-string loadBalancer.subnetId="$LB_SUBNET_ID" --set-string loadBalancer.nsgId="$LB_NSG_ID" \
  ${obs[@]+"${obs[@]}"}

for d in discovery-service config-service keycloak account-service transaction-service notification-service gateway-service frontend; do
  kubectl -n "$NS" rollout status "deployment/$d" --timeout=900s
done

if [ "${OBSERVABILITY:-false}" = "true" ]; then
  echo "==> observabilite"
  kubectl -n "$NS" rollout status statefulset/elasticsearch --timeout=900s
  kubectl -n "$NS" rollout status statefulset/prometheus --timeout=600s
  for d in kibana grafana kube-state-metrics; do
    kubectl -n "$NS" rollout status "deployment/$d" --timeout=900s
  done
  kubectl -n "$NS" rollout status daemonset/filebeat --timeout=600s
  echo "    vue de donnees Kibana bdcc-logs-*"
  created=false
  for _ in $(seq 1 30); do
    if kubectl -n "$NS" exec deploy/kibana -c kibana -- sh -c "curl -fsS -u \"elastic:\$ELASTIC_PASSWORD\" -H 'kbn-xsrf: true' -H 'Content-Type: application/json' -X POST http://localhost:5601/api/data_views/data_view -d '{\"data_view\":{\"id\":\"bdcc-logs\",\"title\":\"bdcc-logs-*\",\"name\":\"BDCC logs\",\"timeFieldName\":\"@timestamp\"},\"override\":true}'" >/dev/null 2>&1; then
      created=true
      break
    fi
    sleep 10
  done
  $created || echo "    Kibana pas encore pret : creer la vue de donnees bdcc-logs-* a la main (docs/05-observabilite.md)."
  echo "Interfaces (aucune n'est exposee publiquement) : kubectl -n $NS port-forward svc/grafana 3000:3000 | svc/kibana 5601:5601 | svc/prometheus 9090:9090"
  echo "Mots de passe : kubectl -n $NS get secret observability-secrets -o jsonpath='{.data.grafana-admin-password}' | base64 -d (grafana, utilisateur admin) ; elastic-password pour Kibana (utilisateur elastic)"
fi

kubectl -n "$NS" get pods -o wide
kubectl -n "$NS" get svc frontend
echo "Application : $PUBLIC_URL"
