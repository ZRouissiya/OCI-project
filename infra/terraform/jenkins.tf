# Jenkins prive : instance dans le sous-reseau app (aucune IP publique), administree par OCI Bastion.
# Elle voit l'API Kubernetes privee, lit ses secrets dans OCI Vault par principal d'instance (aucune cle API,
# aucun secret dans l'etat Terraform) et pousse les images dans OCIR avec le jeton deja stocke dans Vault.

locals {
  jenkins            = var.jenkins_enabled && local.oke
  jenkins_arch       = var.jenkins_shape == "VM.Standard.A1.Flex" ? "arm64" : "amd64"
  jenkins_kube_minor = local.jenkins ? try(regex("^v[0-9]+\\.[0-9]+", local.k8s_version), "v1.32") : ""
  jenkins_dg_name    = !local.jenkins ? "" : var.tenancy_admin ? oci_identity_dynamic_group.jenkins[0].name : var.existing_jenkins_dynamic_group_name

  jenkins_casc = !local.jenkins ? "" : templatefile("${path.module}/templates/jenkins-casc.yaml.tftpl", {
    project        = local.name
    region         = var.region
    vault_id       = oci_kms_vault.vault.id
    ocir_host      = local.ocir_host
    ocir_prefix    = local.ocir_prefix
    namespace      = local.namespace
    cluster_id     = oci_containerengine_cluster.oke[0].id
    image_platform = "linux/${local.jenkins_arch}"
    repo_url       = var.jenkins_repo_url
  })
}

data "oci_core_images" "ol9_jenkins" {
  count                    = local.jenkins ? 1 : 0
  compartment_id           = var.parent_compartment_ocid
  operating_system         = "Oracle Linux"
  operating_system_version = "9"
  shape                    = var.jenkins_shape
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"
}

resource "oci_core_network_security_group" "jenkins" {
  count          = local.jenkins ? 1 : 0
  compartment_id = local.cmp.network
  vcn_id         = oci_core_vcn.vcn.id
  display_name   = "${local.name}-nsg-jenkins"
  freeform_tags  = local.tags
}

# SSH et interface web uniquement depuis le sous-reseau app, ou vit l'endpoint prive d'OCI Bastion.
resource "oci_core_network_security_group_security_rule" "jenkins_in" {
  for_each                  = local.jenkins ? { ssh = 22, ui = 8080 } : {}
  network_security_group_id = oci_core_network_security_group.jenkins[0].id
  direction                 = "INGRESS"
  protocol                  = "6"
  source                    = local.cidr.app
  source_type               = "CIDR_BLOCK"
  description               = each.key == "ssh" ? "SSH via OCI Bastion" : "Interface Jenkins via OCI Bastion (port forwarding)"
  stateless                 = false

  tcp_options {
    destination_port_range {
      min = each.value
      max = each.value
    }
  }
}

resource "oci_core_network_security_group_security_rule" "jenkins_out" {
  count                     = local.jenkins ? 1 : 0
  network_security_group_id = oci_core_network_security_group.jenkins[0].id
  direction                 = "EGRESS"
  protocol                  = "all"
  destination               = "0.0.0.0/0"
  destination_type          = "CIDR_BLOCK"
  description               = "Sortie (NAT : paquets, Maven, GitHub ; Service Gateway : OCIR, Vault)"
  stateless                 = false
}

resource "oci_core_instance" "jenkins" {
  count               = local.jenkins ? 1 : 0
  compartment_id      = local.cmp.app
  availability_domain = local.ad
  fault_domain        = local.fault_domains[0]
  display_name        = "jenkins-01"
  shape               = var.jenkins_shape

  shape_config {
    ocpus         = var.jenkins_ocpus
    memory_in_gbs = var.jenkins_memory_gb
  }

  create_vnic_details {
    subnet_id        = oci_core_subnet.app.id
    hostname_label   = "jenkins-01"
    assign_public_ip = false
    nsg_ids          = [oci_core_network_security_group.jenkins[0].id]
  }

  source_details {
    source_type             = "image"
    source_id               = data.oci_core_images.ol9_jenkins[0].images[0].id
    boot_volume_size_in_gbs = var.jenkins_boot_volume_gb
  }

  agent_config {
    plugins_config {
      name          = "Bastion"
      desired_state = "ENABLED"
    }
    plugins_config {
      name          = "Compute Instance Monitoring"
      desired_state = "ENABLED"
    }
  }

  metadata = {
    ssh_authorized_keys = var.ssh_public_key
    user_data = base64gzip(templatefile("${path.module}/templates/jenkins-bootstrap.sh.tftpl", {
      project      = local.name
      vault_id     = oci_kms_vault.vault.id
      arch         = local.jenkins_arch
      kube_minor   = local.jenkins_kube_minor
      helm_version = "3.17.0"
      jpm_version  = "2.13.2"
      heap_mb      = floor(var.jenkins_memory_gb * 256)
      casc_b64     = base64encode(local.jenkins_casc)
    }))
  }

  freeform_tags = merge(local.tags, { Role = "jenkins" })

  lifecycle {
    precondition {
      condition     = var.jenkins_shape == var.node_shape
      error_message = "jenkins_shape doit etre egal a node_shape : Jenkins construit les images pour l'architecture des noeuds."
    }
  }

  depends_on = [time_sleep.iam_propagation]
}

resource "oci_identity_dynamic_group" "jenkins" {
  count          = local.jenkins && var.tenancy_admin ? 1 : 0
  provider       = oci.home
  compartment_id = var.tenancy_ocid
  name           = "${local.name}-jenkins"
  description    = "Instance Jenkins du projet BDCC Bank"
  matching_rule  = "ALL {instance.id = '${oci_core_instance.jenkins[0].id}'}"
}

resource "oci_identity_policy" "jenkins" {
  count          = local.jenkins && local.jenkins_dg_name != "" ? 1 : 0
  provider       = oci.home
  compartment_id = oci_identity_compartment.root.id
  name           = "${local.name}-jenkins-policy"
  description    = "Jenkins : lire les secrets (OCIR, mot de passe admin) et obtenir un jeton pour le cluster OKE"
  statements = [
    "Allow dynamic-group ${local.jenkins_dg_name} to read secret-bundles in compartment id ${local.cmp.data}",
    "Allow dynamic-group ${local.jenkins_dg_name} to use clusters in compartment id ${local.cmp.app}",
  ]
}
