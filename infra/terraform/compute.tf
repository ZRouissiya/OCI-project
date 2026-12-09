data "oci_core_images" "ol9_arm" {
  compartment_id           = var.parent_compartment_ocid
  operating_system         = "Oracle Linux"
  operating_system_version = "9"
  shape                    = "VM.Standard.A1.Flex"
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"
}

locals {
  image_id = data.oci_core_images.ol9_arm.images[0].id

  bootstrap_vars = {
    instance_principal = local.instance_principal
    namespace          = local.namespace
    bucket             = oci_objectstorage_bucket.artifacts.name
    secret_refs = local.instance_principal ? { for k, s in oci_vault_secret.s : k => s.id } : {
      for k, v in local.secrets : k => base64encode(v)
    }
    compose_b64 = local.instance_principal ? "" : base64gzip(file(local.artifacts["deploy/docker-compose.oci.yml"]))
    realm_b64   = local.instance_principal ? "" : base64gzip(file(local.artifacts["deploy/keycloak/realm-export.json"]))
    public_url  = local.public_url
    ocir_host   = local.ocir_host
    ocir_prefix = local.ocir_prefix
    image_tag   = var.image_tag
    kafka_uid   = 1000
    db_host     = local.mysql_host
    kafka_host  = local.kafka_host
  }
}

resource "oci_core_instance" "kafka" {
  count               = local.vm_compute ? 1 : 0
  compartment_id      = local.cmp.app
  availability_domain = local.ad
  fault_domain        = local.fault_domains[0]
  display_name        = "kafka-01"
  shape               = "VM.Standard.A1.Flex"

  shape_config {
    ocpus         = var.kafka_ocpus
    memory_in_gbs = var.kafka_memory_gb
  }

  create_vnic_details {
    subnet_id        = oci_core_subnet.app.id
    private_ip       = local.kafka_ip
    hostname_label   = "kafka-01"
    assign_public_ip = false
    nsg_ids          = [oci_core_network_security_group.app.id]
  }

  source_details {
    source_type             = "image"
    source_id               = local.image_id
    boot_volume_size_in_gbs = 50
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
    plugins_config {
      name          = "Custom Logs Monitoring"
      desired_state = "ENABLED"
    }
  }

  metadata = {
    ssh_authorized_keys = var.ssh_public_key
    user_data           = base64gzip(templatefile("${path.module}/templates/bootstrap.sh.tftpl", merge(local.bootstrap_vars, { role = "kafka" })))
  }

  freeform_tags = merge(local.tags, { Role = "kafka" })

  depends_on = [oci_objectstorage_object.artifact, time_sleep.iam_propagation, oci_artifacts_container_repository.repo]
}

resource "oci_core_instance_configuration" "app" {
  count          = local.vm_compute ? 1 : 0
  compartment_id = local.cmp.app
  display_name   = "${local.name}-app-config"

  instance_details {
    instance_type = "compute"

    launch_details {
      compartment_id = local.cmp.app
      shape          = "VM.Standard.A1.Flex"

      shape_config {
        ocpus         = var.app_ocpus
        memory_in_gbs = var.app_memory_gb
      }

      create_vnic_details {
        subnet_id        = oci_core_subnet.app.id
        assign_public_ip = false
        nsg_ids          = [oci_core_network_security_group.app.id]
      }

      source_details {
        source_type             = "image"
        image_id                = local.image_id
        boot_volume_size_in_gbs = 50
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
        plugins_config {
          name          = "Custom Logs Monitoring"
          desired_state = "ENABLED"
        }
      }

      metadata = {
        ssh_authorized_keys = var.ssh_public_key
        user_data           = base64gzip(templatefile("${path.module}/templates/bootstrap.sh.tftpl", merge(local.bootstrap_vars, { role = "app" })))
      }

      freeform_tags = merge(local.tags, { Role = "app" })
    }
  }

  freeform_tags = local.tags

  lifecycle {
    create_before_destroy = true
  }
}

resource "oci_core_instance_pool" "app" {
  count                           = local.vm_compute ? 1 : 0
  compartment_id                  = local.cmp.app
  display_name                    = "${local.name}-app-pool"
  instance_configuration_id       = oci_core_instance_configuration.app[0].id
  size                            = var.pool_min_size
  instance_display_name_formatter = "app-$${launchCount}"
  instance_hostname_formatter     = "app-$${launchCount}"

  placement_configurations {
    availability_domain = local.ad
    fault_domains       = local.fault_domains
    primary_vnic_subnets {
      subnet_id = oci_core_subnet.app.id
    }
  }

  load_balancers {
    load_balancer_id = oci_load_balancer_load_balancer.lb[0].id
    backend_set_name = oci_load_balancer_backend_set.app[0].name
    port             = 80
    vnic_selection   = "PrimaryVnic"
  }

  freeform_tags = local.tags

  lifecycle {
    ignore_changes = [size]
  }

  depends_on = [oci_core_instance.kafka, oci_mysql_mysql_db_system.db]
}

resource "oci_autoscaling_auto_scaling_configuration" "app" {
  count                = local.vm_compute ? 1 : 0
  compartment_id       = local.cmp.app
  display_name         = "${local.name}-app-autoscaling"
  cool_down_in_seconds = 900
  is_enabled           = true

  auto_scaling_resources {
    id   = oci_core_instance_pool.app[0].id
    type = "instancePool"
  }

  policies {
    display_name = "cpu-threshold"
    policy_type  = "threshold"
    is_enabled   = true

    capacity {
      initial = var.pool_min_size
      min     = var.pool_min_size
      max     = var.pool_max_size
    }

    rules {
      display_name = "scale-out-cpu-70"
      action {
        type  = "CHANGE_COUNT_BY"
        value = 1
      }
      metric {
        metric_type = "CPU_UTILIZATION"
        threshold {
          operator = "GT"
          value    = 70
        }
      }
    }

    rules {
      display_name = "scale-in-cpu-30"
      action {
        type  = "CHANGE_COUNT_BY"
        value = -1
      }
      metric {
        metric_type = "CPU_UTILIZATION"
        threshold {
          operator = "LT"
          value    = 30
        }
      }
    }
  }

  freeform_tags = local.tags
}
