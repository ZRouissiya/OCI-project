resource "oci_ons_notification_topic" "alerts" {
  compartment_id = local.cmp.root
  name           = "${local.name}-alerts"
  description    = "Alarmes de l'application BDCC Bank"
  freeform_tags  = local.tags
  depends_on     = [time_sleep.iam_propagation]
}

resource "oci_ons_subscription" "email" {
  compartment_id = local.cmp.root
  topic_id       = oci_ons_notification_topic.alerts.id
  protocol       = "EMAIL"
  endpoint       = var.alert_email
}

resource "oci_monitoring_alarm" "pool_cpu" {
  count                        = local.vm_compute ? 1 : 0
  compartment_id               = local.cmp.app
  metric_compartment_id        = local.cmp.app
  display_name                 = "${local.name}-cpu-eleve"
  namespace                    = "oci_computeagent"
  query                        = "CpuUtilization[5m]{instancePoolId = \"${oci_core_instance_pool.app[0].id}\"}.mean() > 80"
  severity                     = "WARNING"
  body                         = "CPU moyen de l'instance pool BDCC Bank > 80 % depuis 5 min (l'autoscaling doit ajouter un noeud)."
  destinations                 = [oci_ons_notification_topic.alerts.id]
  is_enabled                   = true
  pending_duration             = "PT5M"
  repeat_notification_duration = "PT1H"
  freeform_tags                = local.tags
}

resource "oci_monitoring_alarm" "oke_node_cpu" {
  count                 = local.oke ? 1 : 0
  compartment_id        = local.cmp.app
  metric_compartment_id = local.cmp.app
  display_name          = "${local.name}-noeuds-cpu"
  namespace             = "oci_computeagent"
  query                 = "CpuUtilization[5m].mean() > 80"
  severity              = "WARNING"
  body                  = "CPU d'un noeud OKE BDCC Bank > 80 %."
  destinations          = [oci_ons_notification_topic.alerts.id]
  is_enabled            = true
  pending_duration      = "PT5M"
  freeform_tags         = local.tags
}

resource "oci_monitoring_alarm" "lb_unhealthy" {
  compartment_id        = local.cmp.network
  metric_compartment_id = local.oke ? local.cmp.app : local.cmp.network
  display_name          = "${local.name}-backend-ko"
  namespace             = "oci_lbaas"
  query                 = local.oke ? "UnHealthyBackendServers[1m].max() > 0" : "UnHealthyBackendServers[1m]{resourceId = \"${oci_load_balancer_load_balancer.lb[0].id}\"}.max() > 0"
  severity              = "CRITICAL"
  body                  = "Au moins un backend du Load Balancer BDCC Bank est en echec de health check."
  destinations          = [oci_ons_notification_topic.alerts.id]
  is_enabled            = true
  pending_duration      = "PT2M"
  freeform_tags         = local.tags
}

resource "oci_monitoring_alarm" "mysql_cpu" {
  compartment_id        = local.cmp.data
  metric_compartment_id = local.cmp.data
  display_name          = "${local.name}-mysql-cpu"
  namespace             = "oci_mysql_database"
  query                 = "CPUUtilization[5m]{resourceId = \"${oci_mysql_mysql_db_system.db.id}\"}.mean() > 80"
  severity              = "WARNING"
  body                  = "CPU MySQL HeatWave > 80 %."
  destinations          = [oci_ons_notification_topic.alerts.id]
  is_enabled            = true
  pending_duration      = "PT5M"
  freeform_tags         = local.tags
}

resource "oci_logging_log_group" "main" {
  compartment_id = local.cmp.root
  display_name   = "${local.name}-logs"
  description    = "Journaux de service BDCC Bank"
  freeform_tags  = local.tags
  depends_on     = [time_sleep.iam_propagation]
}

resource "oci_logging_log" "lb_access" {
  count              = local.oke ? 0 : 1
  log_group_id       = oci_logging_log_group.main.id
  display_name       = "lb-access"
  log_type           = "SERVICE"
  is_enabled         = true
  retention_duration = 30
  configuration {
    source {
      category    = "access"
      resource    = oci_load_balancer_load_balancer.lb[0].id
      service     = "loadbalancer"
      source_type = "OCISERVICE"
    }
  }
}

resource "oci_logging_log" "lb_error" {
  count              = local.oke ? 0 : 1
  log_group_id       = oci_logging_log_group.main.id
  display_name       = "lb-error"
  log_type           = "SERVICE"
  is_enabled         = true
  retention_duration = 30
  configuration {
    source {
      category    = "error"
      resource    = oci_load_balancer_load_balancer.lb[0].id
      service     = "loadbalancer"
      source_type = "OCISERVICE"
    }
  }
}

resource "oci_logging_log" "flow_app" {
  log_group_id       = oci_logging_log_group.main.id
  display_name       = "vcn-flow-app-subnet"
  log_type           = "SERVICE"
  is_enabled         = true
  retention_duration = 30
  configuration {
    source {
      category    = "all"
      resource    = oci_core_subnet.app.id
      service     = "flowlogs"
      source_type = "OCISERVICE"
    }
  }
}

resource "oci_logging_log" "containers" {
  log_group_id       = oci_logging_log_group.main.id
  display_name       = "containers"
  log_type           = "CUSTOM"
  is_enabled         = true
  retention_duration = 30
}

resource "oci_logging_unified_agent_configuration" "containers" {
  count          = var.tenancy_admin ? 1 : 0
  compartment_id = local.cmp.app
  display_name   = "${local.name}-containers"
  description    = "Journaux des conteneurs Docker des instances BDCC Bank"
  is_enabled     = true

  service_configuration {
    configuration_type = "LOGGING"

    destination {
      log_object_id = oci_logging_log.containers.id
    }

    sources {
      name        = "docker-containers"
      source_type = "LOG_TAIL"
      paths       = [local.oke ? "/var/log/containers/*.log" : "/var/lib/docker/containers/*/*-json.log"]

      parser {
        parser_type = local.oke ? "NONE" : "JSON"
      }
    }
  }

  group_association {
    group_list = [oci_identity_dynamic_group.instances[0].id]
  }

  freeform_tags = local.tags
}

resource "oci_budget_budget" "monthly" {
  count          = var.tenancy_admin ? 1 : 0
  provider       = oci.home
  compartment_id = var.tenancy_ocid
  display_name   = "${local.name}-budget"
  description    = "Budget mensuel du compartiment bdcc-bank"
  amount         = var.monthly_budget
  reset_period   = "MONTHLY"
  target_type    = "COMPARTMENT"
  targets        = [oci_identity_compartment.root.id]
  freeform_tags  = local.tags
}

resource "oci_budget_alert_rule" "half" {
  count          = var.tenancy_admin ? 1 : 0
  provider       = oci.home
  budget_id      = oci_budget_budget.monthly[0].id
  display_name   = "depense-50-pourcent"
  type           = "ACTUAL"
  threshold      = 50
  threshold_type = "PERCENTAGE"
  recipients     = var.alert_email
  message        = "BDCC Bank : 50 % du budget mensuel consomme."
}

resource "oci_budget_alert_rule" "forecast" {
  count          = var.tenancy_admin ? 1 : 0
  provider       = oci.home
  budget_id      = oci_budget_budget.monthly[0].id
  display_name   = "prevision-100-pourcent"
  type           = "FORECAST"
  threshold      = 100
  threshold_type = "PERCENTAGE"
  recipients     = var.alert_email
  message        = "BDCC Bank : la depense prevue depasse le budget mensuel."
}
