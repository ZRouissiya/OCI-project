data "oci_identity_tenancy" "this" {
  tenancy_id = var.tenancy_ocid
}

data "oci_identity_regions" "all" {}

data "oci_identity_availability_domains" "ads" {
  compartment_id = var.tenancy_ocid
}

data "oci_objectstorage_namespace" "ns" {}

locals {
  name = var.project_name

  home_region = one([
    for r in data.oci_identity_regions.all.regions : r.name
    if r.key == data.oci_identity_tenancy.this.home_region_key
  ])
  region_key = lower(one([
    for r in data.oci_identity_regions.all.regions : r.key if r.name == var.region
  ]))

  oke           = var.deploy_mode == "oke"
  vm_compute    = var.deploy_mode == "vm" && var.deploy_compute
  ad            = data.oci_identity_availability_domains.ads.availability_domains[var.availability_domain_number - 1].name
  fault_domains = ["FAULT-DOMAIN-1", "FAULT-DOMAIN-2", "FAULT-DOMAIN-3"]

  namespace    = data.oci_objectstorage_namespace.ns.namespace
  ocir_host    = "${local.region_key}.ocir.io"
  ocir_prefix  = "${local.ocir_host}/${local.namespace}/${local.name}"
  lb_ip        = local.oke ? oci_core_public_ip.oke[0].ip_address : oci_load_balancer_load_balancer.lb[0].ip_address_details[0].ip_address
  public_host  = var.domain_name != "" ? var.domain_name : local.lb_ip
  public_url   = "https://${local.public_host}"
  kafka_ip     = cidrhost(local.cidr.app, 10)
  kafka_host   = "kafka-01.${local.dns.app}.${local.dns.vcn}.oraclevcn.com"
  mysql_host   = oci_mysql_mysql_db_system.db.ip_address
  all_services = one(data.oci_core_services.all.services)

  cidr = {
    vcn = "10.0.0.0/16"
    lb  = "10.0.1.0/24"
    app = "10.0.2.0/24"
    db  = "10.0.3.0/24"
  }
  dns = {
    vcn = "bdccvcn"
    lb  = "lb"
    app = "app"
    db  = "db"
  }

  tags = {
    Projet = "bdcc-bank"
    Env    = "prod"
    Gere   = "terraform"
  }
}
