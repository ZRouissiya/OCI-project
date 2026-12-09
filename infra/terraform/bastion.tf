resource "oci_bastion_bastion" "admin" {
  compartment_id               = local.cmp.network
  name                         = "bdccbastion"
  bastion_type                 = "standard"
  target_subnet_id             = oci_core_subnet.app.id
  client_cidr_block_allow_list = [var.admin_cidr]
  max_session_ttl_in_seconds   = 10800
  freeform_tags                = local.tags
}
