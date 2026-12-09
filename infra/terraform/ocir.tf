locals {
  images = [
    "discovery-service", "config-service", "gateway-service", "account-service",
    "transaction-service", "notification-service", "frontend",
    "keycloak", "kafka", "mysql",
  ]
}

resource "oci_artifacts_container_repository" "repo" {
  for_each       = toset(local.images)
  compartment_id = local.cmp.app
  display_name   = "${local.name}/${each.key}"
  is_public      = false
  is_immutable   = false
  depends_on     = [time_sleep.iam_propagation]
}
