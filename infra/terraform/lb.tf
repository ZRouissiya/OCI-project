resource "oci_load_balancer_load_balancer" "lb" {
  count                      = local.oke ? 0 : 1
  compartment_id             = local.cmp.network
  display_name               = "${local.name}-lb"
  shape                      = "flexible"
  subnet_ids                 = [oci_core_subnet.lb.id]
  is_private                 = false
  network_security_group_ids = [oci_core_network_security_group.lb.id]

  shape_details {
    minimum_bandwidth_in_mbps = 10
    maximum_bandwidth_in_mbps = 10
  }

  freeform_tags = local.tags
}

locals {
  use_own_cert = var.tls_certificate_pem != "" && var.tls_private_key_pem != ""
}

resource "tls_private_key" "lb" {
  count     = local.oke || local.use_own_cert ? 0 : 1
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_self_signed_cert" "lb" {
  count                 = local.oke || local.use_own_cert ? 0 : 1
  private_key_pem       = tls_private_key.lb[0].private_key_pem
  validity_period_hours = 24 * 365
  ip_addresses          = [local.lb_ip]
  dns_names             = var.domain_name != "" ? [var.domain_name] : []
  allowed_uses          = ["key_encipherment", "digital_signature", "server_auth"]

  subject {
    common_name  = var.domain_name != "" ? var.domain_name : local.lb_ip
    organization = "BDCC Bank"
  }
}

resource "oci_load_balancer_certificate" "lb" {
  count              = local.oke ? 0 : 1
  load_balancer_id   = oci_load_balancer_load_balancer.lb[0].id
  certificate_name   = "${local.name}-tls-${substr(sha1(local.use_own_cert ? var.tls_certificate_pem : tls_self_signed_cert.lb[0].cert_pem), 0, 8)}"
  public_certificate = local.use_own_cert ? var.tls_certificate_pem : tls_self_signed_cert.lb[0].cert_pem
  private_key        = local.use_own_cert ? var.tls_private_key_pem : tls_private_key.lb[0].private_key_pem
  ca_certificate     = var.tls_ca_certificate_pem != "" ? var.tls_ca_certificate_pem : null

  lifecycle {
    create_before_destroy = true
  }
}

resource "oci_load_balancer_backend_set" "app" {
  count            = local.oke ? 0 : 1
  load_balancer_id = oci_load_balancer_load_balancer.lb[0].id
  name             = "app-backends"
  policy           = "ROUND_ROBIN"

  health_checker {
    protocol          = "HTTP"
    port              = 80
    url_path          = "/healthz"
    return_code       = 200
    interval_ms       = 10000
    timeout_in_millis = 5000
    retries           = 3
  }

}

resource "oci_load_balancer_listener" "https" {
  count                    = local.oke ? 0 : 1
  load_balancer_id         = oci_load_balancer_load_balancer.lb[0].id
  name                     = "https"
  default_backend_set_name = oci_load_balancer_backend_set.app[0].name
  port                     = 443
  protocol                 = "HTTP"

  ssl_configuration {
    certificate_name        = oci_load_balancer_certificate.lb[0].certificate_name
    verify_peer_certificate = false
    protocols               = ["TLSv1.2", "TLSv1.3"]
    server_order_preference = "ENABLED"
  }

  connection_configuration {
    idle_timeout_in_seconds = 120
  }
}

resource "oci_load_balancer_rule_set" "https_redirect" {
  count            = local.oke ? 0 : 1
  load_balancer_id = oci_load_balancer_load_balancer.lb[0].id
  name             = "https_redirect"

  items {
    action = "REDIRECT"
    conditions {
      attribute_name  = "PATH"
      attribute_value = "/"
      operator        = "FORCE_LONGEST_PREFIX_MATCH"
    }
    redirect_uri {
      protocol = "HTTPS"
      host     = "{host}"
      port     = 443
      path     = "{path}"
      query    = "{query}"
    }
    response_code = 301
  }
}

resource "oci_load_balancer_listener" "http" {
  count                    = local.oke ? 0 : 1
  load_balancer_id         = oci_load_balancer_load_balancer.lb[0].id
  name                     = "http"
  default_backend_set_name = oci_load_balancer_backend_set.app[0].name
  port                     = 80
  protocol                 = "HTTP"
  rule_set_names           = [oci_load_balancer_rule_set.https_redirect[0].name]

  connection_configuration {
    idle_timeout_in_seconds = 120
  }
}
