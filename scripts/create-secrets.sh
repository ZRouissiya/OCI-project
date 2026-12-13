#!/usr/bin/env bash
# Cree les secrets de l'application dans OCI Vault (saisie masquee, rien n'est ecrit sur disque).
set -euo pipefail
source "${1:-$(dirname "$0")/../k8s.env}"
: "${VAULT_ID:?}" "${KEY_ID:?}" "${DATA_COMPARTMENT_ID:?}" "${PROJECT:?}"

ask() {
  local value=""
  while [ -z "$value" ]; do read -r -s -p "$1 : " value; echo >&2; done
  printf '%s' "$value"
}

put() {
  local name="$PROJECT-$1" content id
  content="$(printf '%s' "$2" | base64 | tr -d '\n')"
  id="$(oci vault secret list --compartment-id "$DATA_COMPARTMENT_ID" --name "$name" --query 'data[0].id' --raw-output 2>/dev/null || true)"
  if [ -n "$id" ] && [ "$id" != "null" ]; then
    # --force : sans lui la CLI demande une confirmation invisible (stdout redirige) et semble bloquee.
    oci vault secret update-base64 --force --secret-id "$id" --secret-content-content "$content" >/dev/null
    echo "mis a jour : $name"
  else
    oci vault secret create-base64 --compartment-id "$DATA_COMPARTMENT_ID" --vault-id "$VAULT_ID" \
      --key-id "$KEY_ID" --secret-name "$name" --secret-content-content "$content" >/dev/null
    echo "cree : $name"
  fi
}

put db-admin-password       "$(ask 'Mot de passe admin MySQL (le meme que dans la stack)')"
put db-app-password         "$(ask 'Mot de passe applicatif MySQL (utilisateur bdcc)')"
put keycloak-admin-password "$(ask 'Mot de passe admin Keycloak')"
put demo-users-password     "$(ask 'Mot de passe des comptes de demo (10+ car., maj, min, chiffre)')"
read -r -p "Identifiant OCIR sans namespace (ex: Default/prenom@mail.com ou prenom@mail.com) : " OCIR_USER
put ocir-username           "$OCIR_NAMESPACE/${OCIR_USER#"$OCIR_NAMESPACE"/}"
put ocir-auth-token         "$(ask 'Auth token OCIR')"
put tx-service-client-secret "$(openssl rand -hex 24)"

# Facultatif : mot de passe admin de Jenkins (lu au premier demarrage de l'instance, a creer avant l'Apply).
read -r -s -p "Mot de passe admin Jenkins (vide = genere sur l'instance) : " JENKINS_PASSWORD
echo >&2
if [ -n "$JENKINS_PASSWORD" ]; then put jenkins-admin-password "$JENKINS_PASSWORD"; fi
