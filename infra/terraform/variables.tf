variable "tenancy_ocid" {
  description = "OCID du tenancy (renseigne automatiquement par Resource Manager)."
  type        = string
}

variable "region" {
  description = "Region de deploiement, ex: eu-frankfurt-1, eu-marseille-1, me-jeddah-1."
  type        = string
}

variable "parent_compartment_ocid" {
  description = "Compartiment qui vous a ete attribue : le compartiment prive du projet est cree dedans."
  type        = string

  validation {
    condition     = startswith(var.parent_compartment_ocid, "ocid1.compartment.") || startswith(var.parent_compartment_ocid, "ocid1.tenancy.")
    error_message = "parent_compartment_ocid doit etre l'OCID d'un compartiment (ocid1.compartment...)."
  }
}

variable "project_name" {
  description = "Nom du compartiment prive et prefixe de toutes les ressources. Doit etre unique dans le tenancy partage (bucket, depots OCIR, tags)."
  type        = string
  default     = "bdcc-rouissiya-group"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,30}$", var.project_name))
    error_message = "project_name : 3 a 31 caracteres, minuscules, chiffres et tirets."
  }
}

variable "create_sub_compartments" {
  description = "Creer les sous-compartiments network, app et data dans le compartiment prive (sinon tout est place directement dans le compartiment prive)."
  type        = bool
  default     = true
}

variable "tenancy_admin" {
  description = "true uniquement si vous etes administrateur du tenancy : cree les groupes, le dynamic group, Cloud Guard et le budget (objets de niveau tenancy)."
  type        = bool
  default     = false
}

variable "existing_dynamic_group_name" {
  description = "Tenancy partage : nom d'un dynamic group cree par l'administrateur pour vos instances (regle : instance.compartment.id = <compartiment app>). Vide = secrets injectes par cloud-init."
  type        = string
  default     = ""
}

variable "deploy_mode" {
  description = "oke = cluster Kubernetes (OKE) ; vm = instance pool + Docker Compose."
  type        = string
  default     = "oke"

  validation {
    condition     = contains(["oke", "vm"], var.deploy_mode)
    error_message = "deploy_mode vaut 'oke' ou 'vm'."
  }
}

variable "availability_domain_number" {
  description = "Domaine de disponibilite (1 a 3). Changer de valeur en cas d'erreur 'Out of host capacity'."
  type        = number
  default     = 1
}

variable "kubernetes_version" {
  description = "Version Kubernetes (ex: v1.36.4). Vide = la plus recente proposee par OKE."
  type        = string
  default     = ""
}

variable "oke_cluster_type" {
  description = "BASIC_CLUSTER (plan de controle gratuit) ou ENHANCED_CLUSTER (0,10 USD/h)."
  type        = string
  default     = "BASIC_CLUSTER"
}

variable "oke_public_api" {
  description = "Exposer l'API Kubernetes (limitee a admin_cidr). false = acces prive via Cloud Shell."
  type        = bool
  default     = false
}

variable "node_shape" {
  description = "Forme des noeuds OKE. A1 = ARM64 ; E5 = x86 (repli si 'Out of host capacity'). Les images doivent avoir la meme architecture."
  type        = string
  default     = "VM.Standard.E5.Flex"

  validation {
    condition     = contains(["VM.Standard.A1.Flex", "VM.Standard.E5.Flex"], var.node_shape)
    error_message = "node_shape : VM.Standard.A1.Flex ou VM.Standard.E5.Flex."
  }
}

variable "node_count" {
  type    = number
  default = 3
}

variable "node_ocpus" {
  type    = number
  default = 1
}

variable "node_memory_gb" {
  type    = number
  default = 12
}

variable "deploy_compute" {
  description = "Phase 2 : creer le noeud Kafka, l'instance pool et l'autoscaling. Laisser false a la phase 1, pousser les images dans OCIR, puis passer a true."
  type        = bool
  default     = false
}

variable "ssh_public_key" {
  description = "Cle publique SSH injectee dans les instances (utilisee via OCI Bastion)."
  type        = string
}

variable "admin_cidr" {
  description = "Adresse(s) autorisee(s) a ouvrir des sessions OCI Bastion, ex: 196.12.34.56/32 (votre IP publique). 0.0.0.0/0 est refuse."
  type        = string

  validation {
    condition     = can(cidrhost(var.admin_cidr, 0)) && var.admin_cidr != "0.0.0.0/0"
    error_message = "admin_cidr doit etre un CIDR valide et restreint (pas 0.0.0.0/0), ex: <votre IP>/32."
  }
}

variable "enable_cloud_guard" {
  description = "Activer Cloud Guard sur le compartiment (pris en compte seulement si tenancy_admin = true)."
  type        = bool
  default     = true
}

variable "domain_name" {
  description = "Nom de domaine pointant vers l'IP du Load Balancer (facultatif). Vide = acces par l'IP publique."
  type        = string
  default     = ""
}

variable "tls_certificate_pem" {
  description = "Certificat TLS (PEM, chaine complete) pour domain_name. Vide = certificat auto-signe genere par Terraform."
  type        = string
  default     = ""
}

variable "tls_private_key_pem" {
  description = "Cle privee (PEM) du certificat TLS."
  type        = string
  default     = ""
  sensitive   = true
}

variable "tls_ca_certificate_pem" {
  description = "Certificat de l'autorite (PEM), facultatif."
  type        = string
  default     = ""
}

variable "db_admin_password" {
  description = "Mot de passe de l'administrateur MySQL HeatWave (8-32 car., majuscule, minuscule, chiffre, caractere special)."
  type        = string
  sensitive   = true
}

variable "db_app_password" {
  description = "Mot de passe de l'utilisateur applicatif MySQL 'bdcc'."
  type        = string
  default     = ""
  sensitive   = true
}

variable "demo_users_password" {
  description = "Mot de passe des comptes de demonstration du realm (admin, customer1, customer2) sur OCI. Remplace admin123 / customer123."
  type        = string
  default     = ""
  sensitive   = true

  validation {
    condition     = var.demo_users_password == "" || length(var.demo_users_password) >= 10 && can(regex("[A-Z]", var.demo_users_password)) && can(regex("[a-z]", var.demo_users_password)) && can(regex("[0-9]", var.demo_users_password))
    error_message = "demo_users_password doit respecter la politique Keycloak : 10 caracteres minimum, dont une majuscule, une minuscule et un chiffre."
  }
}

variable "keycloak_admin_password" {
  description = "Mot de passe de l'administrateur Keycloak."
  type        = string
  default     = ""
  sensitive   = true
}

variable "ocir_username" {
  description = "Identifiant OCIR sans le namespace (ajoute automatiquement) : <domaine d'identite>/<email> (ex: Etudiants/prenom.nom@etu.univh2c.ma) ou <email> pour le domaine Default."
  type        = string
  default     = ""
}

variable "ocir_auth_token" {
  description = "Auth token de l'utilisateur OCI (Profil > Auth tokens)."
  type        = string
  default     = ""
  sensitive   = true
}

variable "image_tag" {
  description = "Tag immuable des images dans OCIR (sha git affiche par scripts/build-push.sh). 'latest' est refuse."
  type        = string
  default     = ""

  validation {
    condition     = var.image_tag == "" || (can(regex("^[A-Za-z0-9._-]{1,64}$", var.image_tag)) && var.image_tag != "latest")
    error_message = "image_tag doit etre un tag immuable (ex: sha git), pas 'latest'."
  }
}

variable "app_ocpus" {
  type    = number
  default = 1
}

variable "app_memory_gb" {
  type    = number
  default = 6
}

variable "pool_min_size" {
  type    = number
  default = 2
}

variable "pool_max_size" {
  type    = number
  default = 3
}

variable "kafka_ocpus" {
  type    = number
  default = 1
}

variable "kafka_memory_gb" {
  type    = number
  default = 6
}

variable "mysql_shape" {
  description = "Forme MySQL HeatWave. MySQL.Free = Always Free (50 Go, mono-instance)."
  type        = string
  default     = "MySQL.Free"
}

variable "alert_email" {
  description = "Adresse qui recoit les alarmes (confirmer l'abonnement recu par email)."
  type        = string
}

variable "monthly_budget" {
  description = "Budget mensuel en devise du compte (alerte a 50 %)."
  type        = number
  default     = 1
}

variable "jenkins_enabled" {
  description = "Creer une instance Jenkins privee (CI/CD) dans le sous-reseau app : tests, images OCIR et deploiement sur OKE. Mode oke uniquement."
  type        = bool
  default     = false
}

variable "jenkins_shape" {
  description = "Forme de l'instance Jenkins. Doit avoir la meme architecture que node_shape : les images sont construites sur place."
  type        = string
  default     = "VM.Standard.E5.Flex"

  validation {
    condition     = contains(["VM.Standard.A1.Flex", "VM.Standard.E5.Flex"], var.jenkins_shape)
    error_message = "jenkins_shape : VM.Standard.A1.Flex ou VM.Standard.E5.Flex."
  }
}

variable "jenkins_ocpus" {
  type    = number
  default = 2
}

variable "jenkins_memory_gb" {
  type    = number
  default = 12
}

variable "jenkins_boot_volume_gb" {
  description = "Volume de demarrage : espace de travail Maven, couches Docker."
  type        = number
  default     = 100

  validation {
    condition     = var.jenkins_boot_volume_gb >= 50
    error_message = "jenkins_boot_volume_gb : 50 Go minimum."
  }
}

variable "jenkins_repo_url" {
  description = "Depot Git public a construire (HTTPS, sans identifiants). Jenkins l'interroge toutes les 5 minutes : aucun port entrant n'est ouvert."
  type        = string
  default     = "https://github.com/ZRouissiya/OCI-project.git"
}

variable "existing_jenkins_dynamic_group_name" {
  description = "Tenancy partage (tenancy_admin = false) : dynamic group cree par l'administrateur, regle : instance.id = <OCID de jenkins_instance_id>. Vide = Jenkins ne peut lire ni secrets ni cluster."
  type        = string
  default     = ""
}
