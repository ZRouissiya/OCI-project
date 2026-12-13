output "application_url" {
  description = "URL publique de l'application (Load Balancer)."
  value       = local.public_url
}

output "swagger_url" {
  value = "${local.public_url}/swagger-ui.html"
}

output "keycloak_admin_console" {
  value = "${local.public_url}/auth/admin/"
}

output "load_balancer_ip" {
  value = local.lb_ip
}

output "mysql_private_ip" {
  value = oci_mysql_mysql_db_system.db.ip_address
}

output "kafka_private_fqdn" {
  value = local.kafka_host
}

output "bastion_id" {
  value = oci_bastion_bastion.admin.id
}

output "instance_pool_id" {
  value = local.vm_compute ? oci_core_instance_pool.app[0].id : "aucun"
}

output "deployment_phase" {
  value = local.oke ? "OKE : cluster et noeuds crees. Suite : scripts/create-secrets.sh puis scripts/deploy-k8s.sh" : var.deploy_compute ? "Phase 2 : instances deployees" : "Phase 1 : infrastructure prete. Poussez les images (scripts/build-push.sh avec ocir_prefix), puis relancez Apply avec deploy_compute = true."
}

output "secrets_mode" {
  value = local.oke ? "Secrets crees dans OCI Vault par scripts/create-secrets.sh (hors etat Terraform, sauf le mot de passe admin MySQL)" : local.instance_principal ? "Principal d'instance (dynamic group ${local.dynamic_group_name}) : secrets lus dans OCI Vault" : "Sans dynamic group : secrets injectes par cloud-init (metadonnees de l'instance, visibles des seuls utilisateurs du compartiment)"
}

output "ocir_prefix" {
  description = "Prefixe des images a pousser entre la phase 1 et la phase 2 (OCIR_PREFIX de scripts/build-push.sh)."
  value       = local.ocir_prefix
}

output "compartments" {
  value = local.cmp
}

output "cluster_id" {
  value = local.oke ? oci_containerengine_cluster.oke[0].id : "mode vm"
}

output "kubeconfig_command" {
  value = local.oke ? "oci ce cluster create-kubeconfig --cluster-id ${oci_containerengine_cluster.oke[0].id} --file $HOME/.kube/config --region ${var.region} --token-version 2.0.0 --kube-endpoint ${var.oke_public_api ? "PUBLIC_ENDPOINT" : "PRIVATE_ENDPOINT"}" : "mode vm"
}

output "k8s_env" {
  description = "Variables a enregistrer dans k8s.env pour create-secrets.sh et deploy-k8s.sh (aucun secret)."
  value = local.oke ? join("\n", [
    "export REGION=${var.region}",
    "export CLUSTER_ID=${oci_containerengine_cluster.oke[0].id}",
    "export PROJECT=${local.name}",
    "export DATA_COMPARTMENT_ID=${local.cmp.data}",
    "export VAULT_ID=${oci_kms_vault.vault.id}",
    "export KEY_ID=${oci_kms_key.master.id}",
    "export OCIR_HOST=${local.ocir_host}",
    "export OCIR_NAMESPACE=${local.namespace}",
    "export OCIR_PREFIX=${local.ocir_prefix}",
    "export DB_HOST=${local.mysql_host}",
    "export PUBLIC_IP=${local.lb_ip}",
    "export PUBLIC_URL=${local.public_url}",
    "export LB_SUBNET_ID=${oci_core_subnet.lb.id}",
    "export LB_NSG_ID=${oci_core_network_security_group.lb.id}",
  ]) : "mode vm"
}

output "jenkins_instance_id" {
  description = "OCID de l'instance Jenkins (cible de la session Bastion ; regle du dynamic group en tenancy partage)."
  value       = local.jenkins ? oci_core_instance.jenkins[0].id : "Jenkins desactive (jenkins_enabled = false)"
}

output "jenkins_private_ip" {
  value = local.jenkins ? oci_core_instance.jenkins[0].private_ip : "Jenkins desactive (jenkins_enabled = false)"
}

output "jenkins_access" {
  description = "Ouvrir l'interface Jenkins par OCI Bastion (aucun port public)."
  value = local.jenkins ? join("\n", [
    "1. oci bastion session create-port-forwarding --bastion-id ${oci_bastion_bastion.admin.id} --target-private-ip ${oci_core_instance.jenkins[0].private_ip} --target-port 8080 --ssh-public-key-file <cle publique> --session-ttl 10800",
    "2. Executer la commande SSH (tunnel -L 8080:${oci_core_instance.jenkins[0].private_ip}:8080) affichee dans les details de la session",
    "3. Ouvrir http://localhost:8080 (utilisateur admin). Mot de passe : voir docs/06-jenkins.md",
  ]) : "Jenkins desactive (jenkins_enabled = false)"
}
