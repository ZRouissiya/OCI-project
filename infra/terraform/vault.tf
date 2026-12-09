resource "oci_kms_vault" "vault" {
  compartment_id = local.cmp.data
  display_name   = "${local.name}-vault"
  vault_type     = "DEFAULT"
  freeform_tags  = local.tags
  depends_on     = [time_sleep.iam_propagation]
}

resource "oci_kms_key" "master" {
  compartment_id      = local.cmp.data
  display_name        = "${local.name}-master-key"
  management_endpoint = oci_kms_vault.vault.management_endpoint
  protection_mode     = "SOFTWARE"
  key_shape {
    algorithm = "AES"
    length    = 32
  }
  freeform_tags = local.tags
}

resource "random_password" "tx_service_client" {
  count   = local.oke ? 0 : 1
  length  = 32
  special = false
}

locals {
  secrets = {
    tx-service-client-secret = local.oke ? "" : random_password.tx_service_client[0].result
    db-admin-password        = var.db_admin_password
    db-app-password          = var.db_app_password
    keycloak-admin-password  = var.keycloak_admin_password
    demo-users-password      = var.demo_users_password
    ocir-username            = startswith(var.ocir_username, "${local.namespace}/") ? var.ocir_username : "${local.namespace}/${var.ocir_username}"
    ocir-auth-token          = var.ocir_auth_token
  }
}

resource "oci_vault_secret" "s" {
  for_each       = toset(local.oke ? [] : ["db-admin-password", "db-app-password", "keycloak-admin-password", "demo-users-password", "ocir-username", "ocir-auth-token", "tx-service-client-secret"])
  compartment_id = local.cmp.data
  vault_id       = oci_kms_vault.vault.id
  key_id         = oci_kms_key.master.id
  secret_name    = "${local.name}-${each.key}"
  description    = "BDCC Bank - ${each.key}"
  secret_content {
    content_type = "BASE64"
    content      = base64encode(local.secrets[each.key])
  }
  freeform_tags = local.tags
}
