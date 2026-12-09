resource "oci_identity_compartment" "root" {
  provider       = oci.home
  compartment_id = var.parent_compartment_ocid
  name           = local.name
  description    = "Compartiment prive du projet BDCC Bank (application bancaire migree sur OCI)"
  enable_delete  = true
  freeform_tags  = local.tags
}

resource "oci_identity_compartment" "child" {
  for_each = var.create_sub_compartments ? {
    network = "Reseau : VCN, sous-reseaux, passerelles, Load Balancer, Bastion"
    app     = "Calcul : instances, instance pool, autoscaling, depots OCIR"
    data    = "Donnees et secrets : MySQL HeatWave, Vault, Object Storage"
  } : {}
  provider       = oci.home
  compartment_id = oci_identity_compartment.root.id
  name           = each.key
  description    = each.value
  enable_delete  = true
  freeform_tags  = local.tags
}

resource "time_sleep" "iam_propagation" {
  depends_on      = [oci_identity_compartment.child, oci_identity_policy.instances, oci_identity_policy.services]
  create_duration = "60s"
}

locals {
  cmp = {
    root    = oci_identity_compartment.root.id
    network = var.create_sub_compartments ? oci_identity_compartment.child["network"].id : oci_identity_compartment.root.id
    app     = var.create_sub_compartments ? oci_identity_compartment.child["app"].id : oci_identity_compartment.root.id
    data    = var.create_sub_compartments ? oci_identity_compartment.child["data"].id : oci_identity_compartment.root.id
  }
  cmp_path = "compartment ${oci_identity_compartment.root.name}"
  cmp_app  = var.create_sub_compartments ? "${local.cmp_path}:app" : local.cmp_path
  cmp_net  = var.create_sub_compartments ? "${local.cmp_path}:network" : local.cmp_path

  dynamic_group_name = var.tenancy_admin ? oci_identity_dynamic_group.instances[0].name : var.existing_dynamic_group_name
  instance_principal = local.dynamic_group_name != ""
}

resource "oci_identity_tag_namespace" "project" {
  provider       = oci.home
  compartment_id = oci_identity_compartment.root.id
  name           = local.name
  description    = "Tags du projet BDCC Bank"
}

resource "oci_identity_tag" "env" {
  provider         = oci.home
  tag_namespace_id = oci_identity_tag_namespace.project.id
  name             = "Environnement"
  description      = "Environnement (prod, staging...)"
  is_cost_tracking = true
}

resource "oci_identity_tag" "owner" {
  provider         = oci.home
  tag_namespace_id = oci_identity_tag_namespace.project.id
  name             = "Responsable"
  description      = "Equipe responsable de la ressource"
  is_cost_tracking = true
}

resource "oci_identity_group" "admins" {
  count          = var.tenancy_admin ? 1 : 0
  provider       = oci.home
  compartment_id = var.tenancy_ocid
  name           = "${local.name}-admins"
  description    = "Administrateurs du projet BDCC Bank"
}

resource "oci_identity_group" "operators" {
  count          = var.tenancy_admin ? 1 : 0
  provider       = oci.home
  compartment_id = var.tenancy_ocid
  name           = "${local.name}-operators"
  description    = "Exploitation : lecture, redemarrage d'instances, sessions Bastion"
}

resource "oci_identity_policy" "groups" {
  count          = var.tenancy_admin ? 1 : 0
  provider       = oci.home
  compartment_id = var.parent_compartment_ocid
  name           = "${local.name}-groups-policy"
  description    = "Droits des groupes du projet BDCC Bank"
  depends_on     = [time_sleep.iam_propagation]
  statements = [
    "Allow group ${oci_identity_group.admins[0].name} to manage all-resources in ${local.cmp_path}",
    "Allow group ${oci_identity_group.operators[0].name} to read all-resources in ${local.cmp_path}",
    "Allow group ${oci_identity_group.operators[0].name} to use instance-family in ${local.cmp_app}",
    "Allow group ${oci_identity_group.operators[0].name} to use instance-pools in ${local.cmp_app}",
    "Allow group ${oci_identity_group.operators[0].name} to manage bastion-session in ${local.cmp_net}",
    "Allow group ${oci_identity_group.operators[0].name} to read metrics in ${local.cmp_path}",
    "Allow group ${oci_identity_group.operators[0].name} to read log-content in ${local.cmp_path}",
  ]
}

resource "oci_identity_dynamic_group" "instances" {
  count          = var.tenancy_admin ? 1 : 0
  provider       = oci.home
  compartment_id = var.tenancy_ocid
  name           = "${local.name}-instances"
  description    = "Instances Compute du projet BDCC Bank"
  matching_rule  = "ALL {instance.compartment.id = '${local.cmp.app}'}"
}

resource "oci_identity_policy" "instances" {
  count          = local.instance_principal && !local.oke ? 1 : 0
  provider       = oci.home
  compartment_id = oci_identity_compartment.root.id
  name           = "${local.name}-instances-policy"
  description    = "Ce que les instances BDCC Bank peuvent lire (secrets, artefacts) et ecrire (journaux)"
  statements = [
    "Allow dynamic-group ${local.dynamic_group_name} to read secret-bundles in compartment id ${local.cmp.data}",
    "Allow dynamic-group ${local.dynamic_group_name} to read objects in compartment id ${local.cmp.data} where target.bucket.name = '${local.name}-artifacts'",
    "Allow dynamic-group ${local.dynamic_group_name} to use metrics in compartment id ${local.cmp.app}",
    "Allow dynamic-group ${local.dynamic_group_name} to use log-content in compartment id ${local.cmp.root}",
  ]
}

resource "oci_identity_policy" "services" {
  provider       = oci.home
  compartment_id = oci_identity_compartment.root.id
  name           = "${local.name}-services-policy"
  description    = "Regle de cycle de vie Object Storage du projet BDCC Bank"
  statements = [
    "Allow service objectstorage-${var.region} to manage object-family in compartment id ${local.cmp.data}",
  ]
}
