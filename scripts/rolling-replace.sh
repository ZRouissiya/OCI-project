#!/usr/bin/env bash
set -euo pipefail

: "${POOL_ID:?Definir POOL_ID (sortie instance_pool_id de la stack)}"
: "${COMPARTMENT_ID:?Definir COMPARTMENT_ID (compartiment app)}"
: "${LB_ID:?Definir LB_ID (OCID du Load Balancer)}"
BACKEND_SET="${BACKEND_SET:-app-backends}"
TIMEOUT="${TIMEOUT:-1200}"

healthy_backends() {
  oci lb backend-health list --load-balancer-id "$LB_ID" --backend-set-name "$BACKEND_SET" \
    --query "length(data[?status=='OK'])" --raw-output 2>/dev/null || echo 0
}

pool_size() {
  oci compute-management instance-pool get --instance-pool-id "$POOL_ID" --query 'data.size' --raw-output
}

instances=$(oci compute-management instance-pool list-instances \
  --instance-pool-id "$POOL_ID" --compartment-id "$COMPARTMENT_ID" \
  --query 'data[].id' --raw-output | tr -d '[]",' | xargs)

size=$(pool_size)
echo "Remplacement progressif de ${size} instance(s) par la configuration d'instance courante"

for id in $instances; do
  echo "==> detachement de $id (le pool cree une remplacante)"
  oci compute-management instance-pool-instance detach \
    --instance-pool-id "$POOL_ID" --instance-id "$id" \
    --is-auto-terminate true --is-decrement-size false \
    --wait-for-state SUCCEEDED --max-wait-seconds "$TIMEOUT" >/dev/null

  echo "    attente de ${size} backend(s) sains derriere le Load Balancer"
  deadline=$(( $(date +%s) + TIMEOUT ))
  until [ "$(healthy_backends)" -ge "$size" ]; do
    if [ "$(date +%s)" -gt "$deadline" ]; then
      echo "Echec : la nouvelle instance n'est pas saine apres ${TIMEOUT}s, arret du deploiement." >&2
      exit 1
    fi
    sleep 20
  done
  echo "    OK"
done

echo "Toutes les instances executent la nouvelle version."
