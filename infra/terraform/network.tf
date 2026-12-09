resource "oci_core_vcn" "vcn" {
  compartment_id = local.cmp.network
  display_name   = "${local.name}-vcn"
  cidr_blocks    = [local.cidr.vcn]
  dns_label      = local.dns.vcn
  freeform_tags  = local.tags
  depends_on     = [time_sleep.iam_propagation]
}

data "oci_core_services" "all" {
  filter {
    name   = "name"
    values = ["All .* Services In Oracle Services Network"]
    regex  = true
  }
}

resource "oci_core_internet_gateway" "igw" {
  compartment_id = local.cmp.network
  vcn_id         = oci_core_vcn.vcn.id
  display_name   = "${local.name}-igw"
  enabled        = true
  freeform_tags  = local.tags
}

resource "oci_core_nat_gateway" "nat" {
  compartment_id = local.cmp.network
  vcn_id         = oci_core_vcn.vcn.id
  display_name   = "${local.name}-nat"
  freeform_tags  = local.tags
}

resource "oci_core_service_gateway" "sgw" {
  compartment_id = local.cmp.network
  vcn_id         = oci_core_vcn.vcn.id
  display_name   = "${local.name}-sgw"
  services {
    service_id = local.all_services.id
  }
  freeform_tags = local.tags
}

resource "oci_core_route_table" "public" {
  compartment_id = local.cmp.network
  vcn_id         = oci_core_vcn.vcn.id
  display_name   = "${local.name}-rt-public"
  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_internet_gateway.igw.id
    description       = "Internet (Load Balancer public)"
  }
  freeform_tags = local.tags
}

resource "oci_core_route_table" "app" {
  compartment_id = local.cmp.network
  vcn_id         = oci_core_vcn.vcn.id
  display_name   = "${local.name}-rt-app"
  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_nat_gateway.nat.id
    description       = "Sortie Internet sans IP publique (paquets, images publiques)"
  }
  route_rules {
    destination       = local.all_services.cidr_block
    destination_type  = "SERVICE_CIDR_BLOCK"
    network_entity_id = oci_core_service_gateway.sgw.id
    description       = "OCIR, Object Storage, Vault via l'Oracle Services Network"
  }
  freeform_tags = local.tags
}

resource "oci_core_route_table" "db" {
  compartment_id = local.cmp.network
  vcn_id         = oci_core_vcn.vcn.id
  display_name   = "${local.name}-rt-db"
  route_rules {
    destination       = local.all_services.cidr_block
    destination_type  = "SERVICE_CIDR_BLOCK"
    network_entity_id = oci_core_service_gateway.sgw.id
    description       = "Services Oracle uniquement (aucun acces Internet)"
  }
  freeform_tags = local.tags
}

resource "oci_core_security_list" "base" {
  compartment_id = local.cmp.network
  vcn_id         = oci_core_vcn.vcn.id
  display_name   = "${local.name}-sl-base"

  egress_security_rules {
    destination = "0.0.0.0/0"
    protocol    = "all"
    description = "Sortie autorisee"
  }
  ingress_security_rules {
    source   = "0.0.0.0/0"
    protocol = "1"
    icmp_options {
      type = 3
      code = 4
    }
    description = "Path MTU Discovery"
  }
  ingress_security_rules {
    source   = local.cidr.vcn
    protocol = "1"
    icmp_options {
      type = 3
    }
    description = "ICMP destination unreachable interne"
  }
  freeform_tags = local.tags
}

resource "oci_core_subnet" "lb" {
  compartment_id             = local.cmp.network
  vcn_id                     = oci_core_vcn.vcn.id
  display_name               = "${local.name}-lb-public"
  cidr_block                 = local.cidr.lb
  dns_label                  = local.dns.lb
  route_table_id             = oci_core_route_table.public.id
  security_list_ids          = [oci_core_security_list.base.id]
  prohibit_public_ip_on_vnic = false
  freeform_tags              = local.tags
}

resource "oci_core_subnet" "app" {
  compartment_id             = local.cmp.network
  vcn_id                     = oci_core_vcn.vcn.id
  display_name               = "${local.name}-app-private"
  cidr_block                 = local.cidr.app
  dns_label                  = local.dns.app
  route_table_id             = oci_core_route_table.app.id
  security_list_ids          = [oci_core_security_list.base.id]
  prohibit_public_ip_on_vnic = true
  freeform_tags              = local.tags
}

resource "oci_core_subnet" "db" {
  compartment_id             = local.cmp.network
  vcn_id                     = oci_core_vcn.vcn.id
  display_name               = "${local.name}-db-private"
  cidr_block                 = local.cidr.db
  dns_label                  = local.dns.db
  route_table_id             = oci_core_route_table.db.id
  security_list_ids          = [oci_core_security_list.base.id]
  prohibit_public_ip_on_vnic = true
  freeform_tags              = local.tags
}

resource "oci_core_network_security_group" "lb" {
  compartment_id = local.cmp.network
  vcn_id         = oci_core_vcn.vcn.id
  display_name   = "${local.name}-nsg-lb"
  freeform_tags  = local.tags
}

resource "oci_core_network_security_group" "app" {
  compartment_id = local.cmp.network
  vcn_id         = oci_core_vcn.vcn.id
  display_name   = "${local.name}-nsg-app"
  freeform_tags  = local.tags
}

resource "oci_core_network_security_group" "db" {
  compartment_id = local.cmp.network
  vcn_id         = oci_core_vcn.vcn.id
  display_name   = "${local.name}-nsg-db"
  freeform_tags  = local.tags
}

locals {
  nsg_rules = {
    lb_http_in     = { nsg = "lb", direction = "INGRESS", src = "0.0.0.0/0", src_type = "CIDR_BLOCK", port = 80, desc = "HTTP depuis Internet" }
    lb_https_in    = { nsg = "lb", direction = "INGRESS", src = "0.0.0.0/0", src_type = "CIDR_BLOCK", port = 443, desc = "HTTPS depuis Internet" }
    lb_to_app_out  = { nsg = "lb", direction = "EGRESS", src = "app", src_type = "NETWORK_SECURITY_GROUP", port = 80, desc = "Vers les backends (nginx)" }
    app_from_lb    = { nsg = "app", direction = "INGRESS", src = "lb", src_type = "NETWORK_SECURITY_GROUP", port = 80, desc = "Trafic du Load Balancer" }
    app_kafka      = { nsg = "app", direction = "INGRESS", src = "app", src_type = "NETWORK_SECURITY_GROUP", port = 9092, desc = "Kafka entre noeuds applicatifs" }
    app_jgroups    = { nsg = "app", direction = "INGRESS", src = "app", src_type = "NETWORK_SECURITY_GROUP", port = 7800, desc = "Cluster Keycloak (JGroups)" }
    app_jgroups_fd = { nsg = "app", direction = "INGRESS", src = "app", src_type = "NETWORK_SECURITY_GROUP", port = 57800, desc = "Cluster Keycloak (detection de pannes JGroups)" }
    app_ssh_bastio = { nsg = "app", direction = "INGRESS", src = local.cidr.app, src_type = "CIDR_BLOCK", port = 22, desc = "SSH via OCI Bastion (endpoint prive dans le sous-reseau)" }
    app_all_out    = { nsg = "app", direction = "EGRESS", src = "0.0.0.0/0", src_type = "CIDR_BLOCK", port = 0, desc = "Sortie (NAT / Service Gateway)" }
    db_from_app    = { nsg = "db", direction = "INGRESS", src = "app", src_type = "NETWORK_SECURITY_GROUP", port = 3306, desc = "MySQL depuis les instances" }
    db_x_from_app  = { nsg = "db", direction = "INGRESS", src = "app", src_type = "NETWORK_SECURITY_GROUP", port = 33060, desc = "MySQL X Protocol depuis les instances" }
    db_from_bastio = { nsg = "db", direction = "INGRESS", src = local.cidr.app, src_type = "CIDR_BLOCK", port = 3306, desc = "Port forwarding OCI Bastion (administration)" }
  }
  nsg_ids = {
    lb  = oci_core_network_security_group.lb.id
    app = oci_core_network_security_group.app.id
    db  = oci_core_network_security_group.db.id
  }
}

resource "oci_core_network_security_group_security_rule" "rules" {
  for_each                  = local.nsg_rules
  network_security_group_id = local.nsg_ids[each.value.nsg]
  direction                 = each.value.direction
  protocol                  = each.value.port == 0 ? "all" : "6"
  description               = each.value.desc
  stateless                 = false

  source      = each.value.direction == "INGRESS" ? (each.value.src_type == "NETWORK_SECURITY_GROUP" ? local.nsg_ids[each.value.src] : each.value.src) : null
  source_type = each.value.direction == "INGRESS" ? each.value.src_type : null

  destination      = each.value.direction == "EGRESS" ? (each.value.src_type == "NETWORK_SECURITY_GROUP" ? local.nsg_ids[each.value.src] : each.value.src) : null
  destination_type = each.value.direction == "EGRESS" ? each.value.src_type : null

  dynamic "tcp_options" {
    for_each = each.value.port == 0 ? [] : [each.value.port]
    content {
      destination_port_range {
        min = tcp_options.value
        max = tcp_options.value
      }
    }
  }
}
