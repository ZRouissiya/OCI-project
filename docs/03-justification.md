# Justification des choix techniques

## 1. Modèle : IaaS pour le calcul, PaaS pour les données et les services transverses

| Critère | IaaS (Compute + pool) | PaaS (OKE, Container Instances, Streaming) | Choix |
|---|---|---|---|
| **Performance** | Accès complet à la VM. La JVM et les heaps sont dimensionnés précisément pour 1 OCPU / 6 Go ARM. | Équivalent, mais une couche d'orchestration en plus | IaaS |
| **Flexibilité** | Les conteneurs et le docker-compose existants sont réutilisés sans réécriture. Forme et nombre de nœuds modifiables. | OKE impose manifests ou Helm, ingress et stockage CSI. Container Instances : pas d'autoscaling natif. | IaaS |
| **Coût** | **0 €** : 4 OCPU / 24 Go A1 Always Free | OKE : nœuds A1 gratuits mais cluster *Enhanced* payant. Streaming et Container Instances payants. | IaaS |
| **Administration** | OS à maintenir, mais l'automatisation (Terraform, cloud-init, systemd) rend les nœuds jetables et reproductibles. | Moins d'OS à gérer | mixte |
| **Base de données** | MySQL sur VM : sauvegardes, patchs et supervision à notre charge | **HeatWave** : sauvegardes automatiques, patchs, métriques, point-in-time recovery | **PaaS** |
| **Secrets / LB / accès admin** | à construire soi-même (HAProxy, bastion VM…) | **Vault, LB flexible, Bastion** gérés et gratuits | **PaaS** |

Le compromis retenu applique le principe du cours : **déléguer au fournisseur ce qui n'apporte pas de valeur différenciante** (base de données, équilibrage, secrets, accès d'administration). Le calcul reste en IaaS pour garder la maîtrise de l'exécution et le coût nul.

## 2. Calcul
- **Ampere A1 (ARM) plutôt que E2.1.Micro** : la pile Java demande environ 3 Go par nœud, alors que la Micro n'a que 1 Go. Les images (Temurin, Keycloak, Kafka, nginx, MySQL) sont multi-arch.
- **Instance configuration + instance pool** plutôt que des instances isolées : tous les nœuds sont identiques, le pool recrée une instance en panne, il est rattaché au LB (enregistrement automatique des backends) et il porte l'**autoscaling**.
- **Fault domains** : la plupart des régions n'ont qu'un AD. Répartir le pool sur FD-1, FD-2 et FD-3 protège contre la panne d'un hôte physique ou d'un rack.
- **Nœuds sans état** : JWT côté client, Keycloak et données dans HeatWave, configuration dans l'image. Un nœud peut donc être détruit à tout moment.
- **Kafka sur un nœud dédié** : un broker unique ne peut pas être dupliqué dans un pool identique. C'est une limite assumée (voir § 7).

## 3. Réseau
- **Trois sous-réseaux régionaux** (public LB / privé app / privé DB) : séparation en couches (*defense in depth*). Seul le LB a une IP publique.
- **Internet Gateway** uniquement sur le sous-réseau public. **NAT Gateway** pour la sortie des nœuds privés (paquets système uniquement : toutes les images, y compris Keycloak, Kafka et MySQL, sont recopiées dans OCIR). **Service Gateway** pour OCIR, Object Storage et Vault : ce trafic ne transite pas par Internet et n'est pas facturé en sortie.
- **NSG plutôt que security lists** : les règles s'appliquent aux VNIC et peuvent référencer un autre NSG (« 3306 depuis nsg-app »). L'autoscaling ajoute des instances sans modifier aucune règle par IP. Les security lists ne gardent qu'un socle commun.
- **DNS du VCN** : Kafka et MySQL sont joints par nom (`kafka-01.app.bdccvcn.oraclevcn.com`), indépendamment des IP.
- **Point d'entrée unique (nginx, même origine)** : SPA, API et Keycloak partagent l'origine `PUBLIC_URL`. Pas de CORS, un seul listener sur le LB, et l'émetteur JWT correspond exactement à l'URL publique.

## 4. Équilibrage de charge
- **LB flexible 10 Mbps** (Always Free), politique **round robin**.
- **HTTPS terminé sur le LB** (TLS 1.2/1.3) ; le port 80 répond par une redirection 301 vers HTTPS. Le certificat est soit fourni (domaine + Let's Encrypt), soit auto-signé et généré par Terraform pour l'IP du LB. HTTPS n'est pas optionnel : keycloak-js exige un *contexte sécurisé* (Web Crypto pour PKCE), que le navigateur n'accorde qu'en HTTPS ou sur `localhost`.
- Health check **`/healthz`** qui interroge la gateway via nginx : un nœud dont la pile Spring n'est pas prête ne reçoit pas de trafic.
- **Pas d'affinité de session** : Keycloak fonctionne en cluster (cache Infinispan distribué, membres découverts via MySQL avec `jdbc-ping`), donc n'importe quel nœud peut traiter n'importe quelle requête. Le health check `/healthz` vérifie la passerelle, les services métier et Keycloak.

## 5. Sécurité
| Couche | Mesure |
|---|---|
| Identité OCI | Compartiments par domaine. Groupes admins/operators au **moindre privilège**. **Dynamic group + principal d'instance**, donc aucune clé API sur les VM. |
| Secrets | **Vault** (clé AES-256) : mots de passe DB, admin Keycloak, token OCIR. Lus au démarrage, jamais présents dans le code, l'image ou l'état cloud-init. |
| Réseau | Aucune IP publique sur les instances et la base. NSG minimaux. **Bastion** géré au lieu d'un SSH exposé. firewalld local en plus. |
| Application | OAuth2 / OIDC avec **PKCE S256**. JWT RS256 vérifiés (émetteur, audience `bank-api`, signature JWKS). Rôles ADMIN/CUSTOMER avec `@PreAuthorize`. Redirections Keycloak relatives (au lieu de `*`). En-têtes de sécurité nginx. |
| Transport | **HTTPS** sur le LB, Keycloak `sslRequired=external`. |
| Détection | Journaux des conteneurs, VCN Flow Logs, logs du LB, **Cloud Guard** (activé par défaut). |

## 6. Données, coûts et automatisation
- **MySQL HeatWave Free** : 50 Go, sauvegarde quotidienne conservée 7 j, maintenance planifiée le dimanche, sous-réseau sans route Internet.
- **Object Storage** : artefacts de déploiement versionnés, purge automatique (cycle de vie) des anciennes versions et des sauvegardes de plus de 30 j.
- **Sauvegarde du boot volume Kafka** : politique hebdomadaire conservée 4 semaines, pour rester sous la limite de 5 sauvegardes Always Free.
- **Coûts** : budget de 1 avec alertes à 50 % (réel) et 100 % (prévision), tags `bdcc.*` de suivi des coûts.
- **Infrastructure as Code** : Terraform versionné, exécuté par **Resource Manager** (état géré par OCI, formulaire `schema.yaml`). Déploiement reproductible en un *Apply* et destruction en un *Destroy*.
- **CI/CD** : instance **Jenkins** privée (section 10) : tests, validation Terraform, Helm et Compose, images vers OCIR, déploiement Helm sur OKE avec retour arrière automatique.

## 7. Limites connues et recommandations

| Limite (contrainte Always Free) | Recommandation en production |
|---|---|
| Kafka : un seul broker. Les messages sont persistés sur le volume de démarrage (sauvegarde hebdomadaire), mais une panne du nœud interrompt les notifications le temps du redémarrage (les paiements restent possibles) | **OCI Streaming** (compatible Kafka, géré, multi-AD) ou cluster Kafka à 3 brokers |
| HeatWave Free mono-instance | Forme payante avec **haute disponibilité** (3 instances sur 3 AD/FD) et lecture en réplique |
| Certificat auto-signé si aucun domaine n'est fourni (avertissement navigateur) | Domaine + certificat reconnu (Let's Encrypt ou **OCI Certificates**) via `domain_name` / `tls_certificate_pem` |
| Broker Kafka unique, compensé par l'outbox (aucun événement perdu, publication différée) | OCI Streaming ou 3 brokers |
| Pas de WAF | **OCI WAF** sur le LB (OWASP, limitation de débit) |
| Une seule région | Reprise après sinistre : sauvegardes HeatWave et réplication Object Storage inter-région, stack Terraform redéployable dans une région secondaire |
| Docker Compose sur VM | Migration vers **OKE** quand le nombre de services ou d'équipes augmente |

## 8. Observabilité : ELK, Prometheus et Grafana

| Besoin | Choix | Alternative gérée OCI | Pourquoi |
|---|---|---|---|
| Recherche dans les journaux | Elasticsearch + Kibana + Filebeat | **Logging Analytics** | Pile portable, champs JSON exploitables (service, niveau, `traceId`), jointure avec les métriques dans Grafana |
| Métriques applicatives et métier | Prometheus + Grafana | **Monitoring** (métriques personnalisées) | Le code expose déjà Micrometer ; PromQL et les histogrammes agrégés entre réplicas ; tableaux de bord versionnés dans git |
| Alertes d'infrastructure | OCI Monitoring → Notifications (inchangé) | | Une seule chaîne d'escalade ; pas d'Alertmanager |

Le choix va à l'inverse de la logique « services gérés » du reste du dossier : un Elasticsearch à un nœud n'a ni haute disponibilité ni mises à jour automatiques. Il est donc **optionnel** (`monitoring.enabled` et `logging.enabled` à `false` par défaut) et présenté comme la variante démontrable ; **Logging Analytics est la recommandation de production**, comme OCI Streaming l'est pour Kafka (§ 7). Coût : ~4,6 Gi de mémoire et ~0,8 vCPU de requests sur les nœuds existants, plus deux volumes bloc de 50 Go (hors Always Free). Détail, dimensionnement et limites : [05-observabilite.md](05-observabilite.md).

## 9. Évolution : pourquoi OKE maintenant

Le premier choix (instance pool + Docker Compose) répondait à la contrainte Always Free. Deux faits ont changé la décision : le tenancy de l'école a atteint sa limite de VCN, et le projet a migré vers un compte personnel (Free Trial, 300 USD pendant 30 jours). Le plan de contrôle d'un cluster **Basic** est gratuit : seuls les nœuds sont facturés.

| Critère | Instance pool + Compose | OKE |
|---|---|---|
| Unité de déploiement | machine entière | pod par service |
| Mise à l'échelle | CPU des nœuds, refroidissement 900 s | HPA par service (CPU 70 %), quelques dizaines de secondes |
| Mise à jour | remplacement des instances (script) | rolling update, `helm upgrade --atomic` |
| Auto-réparation | le pool recrée une machine | redémarrage du conteneur, replanification, remplacement du nœud |
| Coût fixe | aucun (Always Free) | plan de contrôle Basic gratuit, nœuds facturés |
| Complexité | faible | plus élevée |

**Basic ou Enhanced.** Enhanced : 0,10 USD/h (plafonné à 74,40 USD/mois) pour un SLA, des nœuds virtuels, des add-ons et l'identité de charge de travail. Aucun de ces besoins n'existe ici : Basic.

| Composant | Choix en mode OKE | Justification |
|---|---|---|
| MySQL | HeatWave managé, conservé | service géré, hors cluster |
| Kafka | StatefulSet, 1 broker, volume bloc 50 Go | aucun changement de code ; OCI Streaming demanderait une autre configuration et un coût ; limite : 1 broker |
| Keycloak | 2 réplicas, `jdbc-ping` | déjà éprouvé en mode VM, sans droits Kubernetes |
| Eureka | conservé | le code utilise `lb://` ; mêmes images dans les deux modes |
| Entrée HTTP | Service LoadBalancer vers nginx | point d'entrée unique conservé, un seul Load Balancer |
| Secrets | Vault, synchronisés par script | pas d'opérateur ; ni Git ni état Terraform |

**Coût estimé** (tarifs publics indicatifs, à confirmer dans la facturation) : 3 nœuds E5 (1 OCPU, 12 Go) ≈ 0,16 USD/h, soit environ 3,9 USD/jour ; plan de contrôle Basic, MySQL.Free, Load Balancer 10 Mbps et 200 Go de volumes : 0 USD. Trois jours d'essais ≈ 12 USD sur 300 USD. `Destroy` de la stack après la démonstration.

**Pourquoi des nœuds x86.** La région af-casablanca-1 n'avait plus de capacité Ampere A1 (`OUT_OF_HOST_CAPACITY`) malgré une limite de 41 cœurs. La variable `node_shape` choisit `VM.Standard.E5.Flex` (x86) ou `VM.Standard.A1.Flex` (ARM64) ; `build-push.sh` produit les images dans l'architecture correspondante (`PLATFORM`).

## 10. CI/CD : pourquoi Jenkins sur une VM privée

L'API Kubernetes d'OKE est **privée** (`oke_public_api = false`) : un runner hébergé par GitHub ne peut pas l'atteindre. Deux voies : ouvrir l'API à Internet avec une liste d'adresses, ou placer l'outil de CI **dans le VCN**. Le projet retient la seconde, avec une instance **Jenkins** dans le sous-réseau applicatif.

| Critère | GitHub Actions (hébergé) | Jenkins sur VM privée (retenu) |
|---|---|---|
| Accès à l'API OKE privée | impossible sans exposer l'API | direct, dans le VCN |
| Secrets | secrets GitHub à créer et à tenir à jour | aucun : principal d'instance et lecture dans **OCI Vault** |
| Surface d'attaque | l'API devrait être joignable depuis Internet | aucun port entrant : interface par **OCI Bastion**, dépôt interrogé toutes les 5 min (pas de webhook) |
| Coût | gratuit | une VM E5 (2 OCPU, 12 Go) hors Always Free, détruite après la démonstration |
| Maintenance | aucune | mises à jour de Jenkins et des plugins à la charge de l'exploitant |

**Sécurité.** Jenkins s'authentifie par *principal d'instance* (dynamic group dédié) : il lit dans Vault le jeton OCIR au moment du build et obtient un jeton pour le cluster ; rien n'est stocké dans Jenkins. Côté Kubernetes, un *rolebinding* limite ses droits au namespace `bdcc`. Le compte Jenkins appartient au groupe `docker`, ce qui équivaut à root sur cette VM dédiée sans IP publique ; le pipeline n'exécute que le code du dépôt, sans construction de pull requests de forks.

**Compromis assumés.** La VM est payante et à entretenir ; l'accès à l'interface passe par une session Bastion de trois heures ; le déploiement exige une approbation manuelle (étape `input`) et un premier déploiement par `deploy-k8s.sh`. Le détail d'exploitation figure dans [06-jenkins.md](06-jenkins.md).

