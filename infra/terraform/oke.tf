locals {
  oke_api_cidr = "10.0.0.0/28"
}

resource "oci_core_public_ip" "oke" {
  count          = local.oke ? 1 : 0
  compartment_id = local.cmp.app
  display_name   = "${local.name}-ip-publique"
  lifetime       = "RESERVED"
  freeform_tags  = local.tags
  depends_on     = [time_sleep.iam_propagation]

  lifecycle {
    ignore_changes = [private_ip_id]
  }
}

resource "oci_core_subnet" "api" {
  count                      = local.oke ? 1 : 0
  compartment_id             = local.cmp.network
  vcn_id                     = oci_core_vcn.vcn.id
  display_name               = "${local.name}-k8s-api"
  cidr_block                 = local.oke_api_cidr
  dns_label                  = "k8sapi"
  route_table_id             = var.oke_public_api ? oci_core_route_table.public.id : oci_core_route_table.app.id
  security_list_ids          = [oci_core_security_list.base.id]
  prohibit_public_ip_on_vnic = !var.oke_public_api
  freeform_tags              = local.tags
}

resource "oci_core_network_security_group" "api" {
  count          = local.oke ? 1 : 0
  compartment_id = local.cmp.network
  vcn_id         = oci_core_vcn.vcn.id
  display_name   = "${local.name}-nsg-k8s-api"
  freeform_tags  = local.tags
}

locals {
  oke_ingress = local.oke ? merge(
    {
      api_from_nodes     = { nsg = "api", source = local.cidr.app, protocol = "6", min = 6443, max = 6443, desc = "API Kubernetes : noeuds et Cloud Shell prive" }
      api_proxy_nodes    = { nsg = "api", source = local.cidr.app, protocol = "6", min = 12250, max = 12250, desc = "Canal noeuds vers plan de controle" }
      nodes_between      = { nsg = "app", source = local.cidr.app, protocol = "all", min = 0, max = 0, desc = "Trafic entre noeuds et pods" }
      nodes_from_api     = { nsg = "app", source = local.oke_api_cidr, protocol = "6", min = 0, max = 0, desc = "Plan de controle vers noeuds" }
      nodes_lb_nodeports = { nsg = "app", source = local.cidr.lb, protocol = "6", min = 30000, max = 32767, desc = "Load Balancer vers NodePorts" }
      nodes_lb_health    = { nsg = "app", source = local.cidr.lb, protocol = "6", min = 10256, max = 10256, desc = "Health check kube-proxy" }
    },
    var.oke_public_api ? {
      api_from_admin = { nsg = "api", source = var.admin_cidr, protocol = "6", min = 6443, max = 6443, desc = "kubectl depuis le poste d'administration" }
    } : {}
  ) : {}

  oke_egress = local.oke ? {
    api_out         = { nsg = "api", destination = "0.0.0.0/0", min = 0, max = 0, desc = "Plan de controle vers noeuds et services OCI" }
    lb_to_nodeports = { nsg = "lb", destination = local.cidr.app, min = 30000, max = 32767, desc = "Vers les NodePorts" }
    lb_to_health    = { nsg = "lb", destination = local.cidr.app, min = 10256, max = 10256, desc = "Vers le health check kube-proxy" }
  } : {}
}

resource "oci_core_network_security_group_security_rule" "oke_ingress" {
  for_each                  = local.oke_ingress
  network_security_group_id = each.value.nsg == "api" ? oci_core_network_security_group.api[0].id : local.nsg_ids[each.value.nsg]
  direction                 = "INGRESS"
  protocol                  = each.value.protocol
  source                    = each.value.source
  source_type               = "CIDR_BLOCK"
  description               = each.value.desc
  stateless                 = false

  dynamic "tcp_options" {
    for_each = each.value.min == 0 ? [] : [each.value]
    content {
      destination_port_range {
        min = tcp_options.value.min
        max = tcp_options.value.max
      }
    }
  }
}

resource "oci_core_network_security_group_security_rule" "oke_egress" {
  for_each                  = local.oke_egress
  network_security_group_id = each.value.nsg == "api" ? oci_core_network_security_group.api[0].id : local.nsg_ids[each.value.nsg]
  direction                 = "EGRESS"
  protocol                  = each.value.min == 0 ? "all" : "6"
  destination               = each.value.destination
  destination_type          = "CIDR_BLOCK"
  description               = each.value.desc
  stateless                 = false

  dynamic "tcp_options" {
    for_each = each.value.min == 0 ? [] : [each.value]
    content {
      destination_port_range {
        min = tcp_options.value.min
        max = tcp_options.value.max
      }
    }
  }
}

data "oci_containerengine_cluster_option" "all" {
  count             = local.oke ? 1 : 0
  cluster_option_id = "all"
  compartment_id    = var.parent_compartment_ocid
}

locals {
  k8s_version = !local.oke ? "" : var.kubernetes_version != "" ? var.kubernetes_version : reverse(sort(data.oci_containerengine_cluster_option.all[0].kubernetes_versions))[0]
}

resource "oci_containerengine_cluster" "oke" {
  count              = local.oke ? 1 : 0
  compartment_id     = local.cmp.app
  name               = "${local.name}-oke"
  vcn_id             = oci_core_vcn.vcn.id
  kubernetes_version = local.k8s_version
  type               = var.oke_cluster_type

  cluster_pod_network_options {
    cni_type = "FLANNEL_OVERLAY"
  }

  endpoint_config {
    subnet_id            = oci_core_subnet.api[0].id
    is_public_ip_enabled = var.oke_public_api
    nsg_ids              = [oci_core_network_security_group.api[0].id]
  }

  options {
    service_lb_subnet_ids = [oci_core_subnet.lb.id]

    kubernetes_network_config {
      pods_cidr     = "10.244.0.0/16"
      services_cidr = "10.96.0.0/16"
    }
  }

  freeform_tags = local.tags

  depends_on = [time_sleep.iam_propagation, oci_core_network_security_group_security_rule.oke_ingress, oci_core_network_security_group_security_rule.oke_egress]
}

data "oci_containerengine_node_pool_option" "all" {
  count               = local.oke ? 1 : 0
  node_pool_option_id = "all"
  compartment_id      = var.parent_compartment_ocid
}

locals {
  node_arm = var.node_shape == "VM.Standard.A1.Flex"
  node_images = local.oke ? [
    for s in data.oci_containerengine_node_pool_option.all[0].sources : s.image_id
    if can(regex("^Oracle-Linux-.*OKE-${trimprefix(local.k8s_version, "v")}-", s.source_name)) && can(regex("aarch64", s.source_name)) == local.node_arm && !can(regex("GPU", s.source_name))
  ] : []
}

resource "oci_containerengine_node_pool" "app" {
  count              = local.oke ? 1 : 0
  compartment_id     = local.cmp.app
  cluster_id         = oci_containerengine_cluster.oke[0].id
  name               = "${local.name}-pool"
  kubernetes_version = local.k8s_version
  node_shape         = var.node_shape
  ssh_public_key     = var.ssh_public_key

  node_shape_config {
    ocpus         = var.node_ocpus
    memory_in_gbs = var.node_memory_gb
  }

  node_source_details {
    source_type             = "IMAGE"
    image_id                = local.node_images[0]
    boot_volume_size_in_gbs = 50
  }

  node_config_details {
    size    = var.node_count
    nsg_ids = [oci_core_network_security_group.app.id]

    placement_configs {
      availability_domain = local.ad
      subnet_id           = oci_core_subnet.app.id
      fault_domains       = local.fault_domains
    }

    node_pool_pod_network_option_details {
      cni_type = "FLANNEL_OVERLAY"
    }

    freeform_tags = merge(local.tags, { Role = "oke-node" })
  }

  freeform_tags = local.tags
}

resource "oci_identity_policy" "oke_cluster" {
  count          = local.oke ? 1 : 0
  provider       = oci.home
  compartment_id = oci_identity_compartment.root.id
  name           = "${local.name}-oke-policy"
  description    = "Le cluster OKE utilise le reseau et l'IP publique reservee pour son Load Balancer"
  statements = concat(
    [
      for verb in ["use virtual-network-family", "manage public-ips", "manage private-ips"] :
      "Allow any-user to ${verb} in compartment id ${local.cmp.network} where all {request.principal.type = 'cluster', request.principal.id = '${oci_containerengine_cluster.oke[0].id}'}"
    ],
    ["Allow any-user to manage public-ips in compartment id ${local.cmp.app} where all {request.principal.type = 'cluster', request.principal.id = '${oci_containerengine_cluster.oke[0].id}'}"],
    ["Allow any-user to manage load-balancers in compartment id ${local.cmp.app} where all {request.principal.type = 'cluster', request.principal.id = '${oci_containerengine_cluster.oke[0].id}'}"]
  )
}
