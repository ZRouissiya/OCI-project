resource "oci_objectstorage_bucket" "artifacts" {
  compartment_id = local.cmp.data
  namespace      = local.namespace
  name           = "${local.name}-artifacts"
  access_type    = "NoPublicAccess"
  storage_tier   = "Standard"
  versioning     = "Enabled"
  freeform_tags  = local.tags
  depends_on     = [time_sleep.iam_propagation]
}

locals {
  repo_root = "${path.module}/../.."
  artifacts = {
    "deploy/docker-compose.oci.yml"     = "${local.repo_root}/docker-compose.oci.yml"
    "deploy/keycloak/realm-export.json" = "${local.repo_root}/keycloak/realm-export.json"
  }
}

resource "oci_objectstorage_object" "artifact" {
  for_each     = local.artifacts
  namespace    = local.namespace
  bucket       = oci_objectstorage_bucket.artifacts.name
  object       = each.key
  content      = file(each.value)
  content_type = endswith(each.key, ".json") ? "application/json" : "application/yaml"
}

resource "oci_objectstorage_object_lifecycle_policy" "artifacts" {
  namespace = local.namespace
  bucket    = oci_objectstorage_bucket.artifacts.name

  rules {
    name        = "purge-backups-30j"
    action      = "DELETE"
    is_enabled  = true
    target      = "objects"
    time_amount = 30
    time_unit   = "DAYS"
    object_name_filter {
      inclusion_prefixes = ["backups/"]
    }
  }
  rules {
    name        = "purge-anciennes-versions-30j"
    action      = "DELETE"
    is_enabled  = true
    target      = "previous-object-versions"
    time_amount = 30
    time_unit   = "DAYS"
  }

  depends_on = [oci_identity_policy.services, time_sleep.iam_propagation]
}

resource "oci_core_volume_backup_policy" "weekly" {
  compartment_id = local.cmp.app
  display_name   = "${local.name}-weekly-4w"
  schedules {
    backup_type       = "INCREMENTAL"
    period            = "ONE_WEEK"
    day_of_week       = "SUNDAY"
    hour_of_day       = 1
    retention_seconds = 2419200
    time_zone         = "REGIONAL_DATA_CENTER_TIME"
  }
  freeform_tags = local.tags
}

resource "oci_core_volume_backup_policy_assignment" "kafka_boot" {
  count     = local.vm_compute ? 1 : 0
  asset_id  = oci_core_instance.kafka[0].boot_volume_id
  policy_id = oci_core_volume_backup_policy.weekly.id
}
