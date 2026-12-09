resource "oci_identity_policy" "mysql_network" {
  provider       = oci.home
  compartment_id = oci_identity_compartment.root.id
  name           = "${local.name}-mysql-policy"
  description    = "MySQL HeatWave rattache son interface reseau au NSG de la base"
  statements = [
    "Allow any-user to {NETWORK_SECURITY_GROUP_UPDATE_MEMBERS, VNIC_CREATE, VNIC_UPDATE, VNIC_ASSOCIATE_NETWORK_SECURITY_GROUP, VNIC_DISASSOCIATE_NETWORK_SECURITY_GROUP} in compartment id ${local.cmp.root} where all {request.principal.type = 'mysqldbsystem', request.principal.compartment.id = '${local.cmp.data}'}",
  ]
  depends_on = [time_sleep.iam_propagation]
}

resource "time_sleep" "mysql_policy" {
  depends_on      = [oci_identity_policy.mysql_network]
  create_duration = "90s"
}

resource "oci_mysql_mysql_db_system" "db" {
  compartment_id          = local.cmp.data
  display_name            = "${local.name}-mysql"
  description             = "Bases account_db, transaction_db et keycloak"
  availability_domain     = local.ad
  shape_name              = var.mysql_shape
  subnet_id               = oci_core_subnet.db.id
  nsg_ids                 = [oci_core_network_security_group.db.id]
  hostname_label          = "mysql"
  admin_username          = "admin"
  admin_password          = var.db_admin_password
  data_storage_size_in_gb = 50
  is_highly_available     = false

  dynamic "backup_policy" {
    for_each = var.mysql_shape == "MySQL.Free" ? [] : [1]
    content {
      is_enabled        = true
      retention_in_days = 7
      window_start_time = "02:00"
    }
  }

  maintenance {
    window_start_time = "SUN 03:00"
  }

  deletion_policy {
    automatic_backup_retention = "DELETE"
    final_backup               = "SKIP_FINAL_BACKUP"
    is_delete_protected        = false
  }

  freeform_tags = local.tags

  depends_on = [time_sleep.mysql_policy]
}
