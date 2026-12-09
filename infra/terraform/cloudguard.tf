locals {
  cloud_guard = var.tenancy_admin && var.enable_cloud_guard
}

data "oci_cloud_guard_detector_recipes" "oracle" {
  count          = local.cloud_guard ? 1 : 0
  compartment_id = var.tenancy_ocid
}

resource "oci_identity_policy" "cloud_guard" {
  count          = local.cloud_guard ? 1 : 0
  provider       = oci.home
  compartment_id = var.tenancy_ocid
  name           = "${local.name}-cloudguard-policy"
  description    = "Acces en lecture du service Cloud Guard"
  statements = [
    "Allow service cloudguard to read all-resources in tenancy",
    "Allow service cloudguard to use network-security-groups in tenancy",
  ]
}

resource "oci_cloud_guard_cloud_guard_configuration" "this" {
  count            = local.cloud_guard ? 1 : 0
  provider         = oci.home
  compartment_id   = var.tenancy_ocid
  reporting_region = local.home_region
  status           = "ENABLED"
  depends_on       = [oci_identity_policy.cloud_guard]
}

resource "oci_cloud_guard_target" "bdcc" {
  count                = local.cloud_guard ? 1 : 0
  provider             = oci.home
  compartment_id       = oci_identity_compartment.root.id
  display_name         = "${local.name}-target"
  target_resource_id   = oci_identity_compartment.root.id
  target_resource_type = "COMPARTMENT"

  dynamic "target_detector_recipes" {
    for_each = [
      for r in data.oci_cloud_guard_detector_recipes.oracle[0].detector_recipe_collection[0].items : r.id
      if r.owner == "ORACLE" && contains(["CONFIGURATION", "ACTIVITY"], r.detector)
    ]
    content {
      detector_recipe_id = target_detector_recipes.value
    }
  }

  depends_on = [oci_cloud_guard_cloud_guard_configuration.this]
}
