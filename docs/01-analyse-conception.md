# Partie 1 – Analyse et conception

> Projet Cloud Computing – Conception et déploiement de BDCC Bank sur Oracle Cloud Infrastructure.
> Démarche et vocabulaire alignés sur le cursus **OCI Architect Associate (1Z0-1072-26)**.

## 1. L'application à migrer

**BDCC Bank** est une plateforme bancaire en microservices. Un client consulte ses comptes, effectue des paiements et des virements. Un administrateur ouvre des comptes et les bloque ou débloque. Chaque paiement publie un événement que le service de notification consomme.

| Couche | Composant | Technologie | Rôle |
|---|---|---|---|
| Front-end | `frontend` | React 18 + Vite + TypeScript, servi par nginx | SPA (comptes, paiement, virement, administration). nginx est aussi le **point d'entrée unique** : `/`, `/api`, `/auth`. |
| Passerelle | `gateway-service` :8888 | Spring Cloud Gateway (WebFlux) | Routage `lb://` via Eureka, validation des JWT, agrégation Swagger. |
| Métier | `account-service` :8082 | Spring Boot 3.5, JPA, REST + GraphQL | Comptes, soldes, statut, virements (contrôle d'appartenance par `@PreAuthorize`). |
| Métier | `transaction-service` :8081 | Spring Boot, JPA, OpenFeign + Resilience4J, Kafka producer | Paiements : vérifie le compte via Feign (circuit breaker), débite, publie `bank.transactions.created`. |
| Métier | `notification-service` :8084 | Spring Kafka consumer | Consomme et journalise les événements de transaction. |
| Infrastructure | `discovery-service` :8761 | Netflix Eureka | Registre de services. |
| Infrastructure | `config-service` :9999 | Spring Cloud Config (natif) | Configuration centralisée (`config-repo/`). |
| Identité | Keycloak 26 | OpenID Connect / OAuth2 | Realm `bdcc-bank`, rôles `ADMIN`/`CUSTOMER`, client public `bank-app` (PKCE). |
| Données | MySQL 8.4 | — | Bases `account_db`, `transaction_db`, `keycloak`. |
| Messagerie | Apache Kafka 3.9 (KRaft) | — | Topic `bank.transactions.created`. |

Changements apportés pour la migration :
- suppression du `chat-service` (LLM Ollama local, incompatible avec les ressources Always Free) ;
- ajout du front-end ;
- **URLs Keycloak/JWT paramétrées** (`PUBLIC_URL`) au lieu de `localhost:8180` ;
- Keycloak stocké dans MySQL, ce qui rend les nœuds applicatifs sans état ;
- images ARM64 publiées dans OCIR.

### Flux d'une requête
```
Navigateur ──HTTP──▶ Load Balancer OCI ──▶ nginx (frontend) ──/api──▶ gateway ──lb://──▶ account / transaction
                                                     │                                   │            │
                                                     └──/auth──▶ Keycloak (JWT)          └─ MySQL ◀───┘
                                                                                     transaction ──▶ Kafka ──▶ notification
```

## 2. Dépendances nécessaires à l'exécution

| Service | Runtime | Bibliothèques clés | Dépendances externes |
|---|---|---|---|
| frontend | nginx 1.27 (build Node 22) | react, react-router-dom, keycloak-js | gateway, Keycloak |
| gateway-service | JRE 21 (Temurin) | spring-cloud-gateway, oauth2-resource-server, springdoc-webflux | Eureka, Config, Keycloak (JWKS) |
| account-service | JRE 21 | spring-data-jpa, mysql-connector-j, graphql, springdoc, mapstruct, spring-ai-mcp-server | MySQL, Eureka, Config, Keycloak |
| transaction-service | JRE 21 | jpa, openfeign, resilience4j, spring-kafka, graphql | MySQL, Kafka, account-service, Eureka, Config, Keycloak |
| notification-service | JRE 21 | spring-kafka | Kafka, Config |
| discovery / config | JRE 21 | eureka-server / config-server | — |
| Keycloak | JRE 21 (image Quarkus) | — | MySQL |
| Kafka | JRE 21 (image apache/kafka) | — | — |

Toutes les images utilisées existent en **linux/arm64**, ce qui est indispensable pour la forme Ampere A1. Build : Maven 3 (wrapper) et JDK 21 pour le back-end, Node 22 pour le front-end. Docker et Docker Compose sur les nœuds.

## 3. Évaluation des ressources

Mesures relevées sur la pile locale (`docker compose up -d --build`, Docker Desktop, 27/11/2026) après un scénario de démo : connexion OIDC, consultation des comptes, création de comptes, paiements et virement. Commande utilisée :
```bash
docker stats --no-stream --format "table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}"
```

| Conteneur | Heap max (local) | RAM mesurée | CPU mesuré (après le scénario) | Image |
|---|---|---|---|---|
| gateway-service | 384 Mo | 324 Mio | 0,2 % | 572 Mo |
| account-service | 384 Mo | 426 Mio | 0,2 % | 652 Mo |
| transaction-service | 384 Mo | 465 Mio | 0,7 % | 694 Mo |
| notification-service | 384 Mo | 275 Mio | 0,4 % | 590 Mo |
| discovery-service | 256 Mo | 352 Mio | 4,8 % (heartbeats Eureka) | 567 Mo |
| config-service | 256 Mo | 228 Mio | 0,2 % | 561 Mo |
| Keycloak | défaut | 563 Mio | 3,0 % | 691 Mo |
| nginx (frontend) | — | 19 Mio | 0 % | 74 Mo |
| **Total d'un nœud applicatif** | | **≈ 2,6 Gio** | < 0,1 OCPU au repos, environ 1 OCPU pendant le démarrage des JVM | ≈ 4,4 Go |
| Kafka | défaut | 382 Mio | 1,9 % | 627 Mo |
| MySQL (local) | — | 558 Mio, 232 Mo de données | 0,7 % | 1,1 Go |

Sur OCI, `docker-compose.oci.yml` réduit les heaps de discovery et config à 192 Mo et utilise le SerialGC, adapté à 1 OCPU. La mesure confirme la marge prévue : environ 2,6 Gio utilisés sur les 6 Go d'un nœud.

Stockage : environ 4,4 Go d'images par nœud, 50 Go de volume de démarrage (minimum OCI), moins de 1 Go de données.

**Dimensionnement retenu (quota Always Free Ampere A1 : 4 OCPU / 24 Go au total) :**

| Rôle | Forme | Nombre | Total |
|---|---|---|---|
| Nœud applicatif (instance pool) | VM.Standard.A1.Flex 1 OCPU / 6 Go | 2, jusqu'à 3 (autoscaling) | 3 OCPU / 18 Go |
| Nœud Kafka | VM.Standard.A1.Flex 1 OCPU / 6 Go | 1 | 1 OCPU / 6 Go |
| Base | MySQL HeatWave `MySQL.Free` | 1 | 50 Go |

6 Go laissent environ 2 Go de marge par nœud. La forme E2.1.Micro (1 Go de RAM) a été écartée car elle ne peut pas exécuter la pile Java.

## 4. Exigences non fonctionnelles → réponses OCI

| Exigence | Réponse dans l'architecture |
|---|---|
| **Haute disponibilité** | 2 nœuds minimum répartis sur **3 fault domains**. Le **Load Balancer** sort automatiquement un nœud qui échoue son health check `/healthz`. L'**instance pool** recrée une instance terminée. HeatWave est géré, avec sauvegardes automatiques. |
| **Scalabilité** | **Autoscaling** du pool sur le CPU (70 % → +1 nœud, 30 % → −1). Nœuds sans état : sessions dans les JWT, Keycloak et les données dans HeatWave. Load Balancer flexible. |
| **Sécurité** | Instances et base en **sous-réseaux privés**, sans IP publique. **NSG** au moindre privilège. **OCI Bastion** pour l'administration. Secrets dans **OCI Vault**, lus par **principal d'instance**. **IAM** par compartiments et groupes. **HTTPS** terminé sur le LB (TLS 1.2/1.3, redirection 80→443). OAuth2/PKCE + JWT signés RS256 côté application. **Cloud Guard** activé. |
| **Coûts** | Uniquement des services **Always Free** : A1, LB 10 Mbps, HeatWave Free, Vault, Bastion, Object Storage, Monitoring, Logging. **Budget** avec alertes et **tags de suivi des coûts**. |
| **Conformité au Well-Architected Framework** | Évaluation pilier par pilier dans [04-well-architected.md](04-well-architected.md). |
| **Automatisation (DevOps)** | **Terraform** exécuté par **OCI Resource Manager**. cloud-init + systemd sur les nœuds. Pipeline CI/CD **Jenkins** (VM privée) : tests, validation Terraform et Helm, images vers **OCIR**, déploiement Helm sur OKE après validation manuelle. |
| **Observabilité** | **Monitoring** (alarmes CPU du pool, backend LB en échec, CPU MySQL) envoyées à **Notifications** (email). **Logging** : journaux des conteneurs (agent unifié), logs d'accès et d'erreur du LB, **VCN Flow Logs**. |

## 5. Architecture cible sur OCI

![Architecture OCI](architecture-oci.png)

> Source éditable : [architecture-oci.drawio](architecture-oci.drawio). L'ouvrir dans draw.io (app.diagrams.net ou draw.io Desktop), puis *Fichier → Exporter en PNG* vers `docs/architecture-oci.png` pour le rapport.

```mermaid
flowchart LR
  U((Internet)) -->|HTTPS 443| LB
  subgraph Region["Région OCI (1 AD, 3 fault domains)"]
    subgraph VCN["VCN bdccvcn 10.0.0.0/16"]
      IGW[Internet Gateway]
      NAT[NAT Gateway]
      SGW[Service Gateway]
      subgraph PUB["lb-public 10.0.1.0/24 · nsg-lb"]
        LB[Load Balancer flexible 10 Mbps]
      end
      subgraph APP["app-private 10.0.2.0/24 · nsg-app"]
        direction TB
        subgraph POOL["Instance pool + autoscaling (2→3) · FD1/FD2/FD3"]
          A1[app-1<br/>nginx · gateway · account · transaction<br/>notification · eureka · config · Keycloak]
          A2[app-2<br/>idem]
        end
        K[kafka-01 10.0.2.10]
        BAS[OCI Bastion endpoint]
      end
      subgraph DB["db-private 10.0.3.0/24 · nsg-db"]
        H[(MySQL HeatWave<br/>account_db · transaction_db · keycloak)]
      end
    end
    OCIR[(OCIR<br/>images ARM64)]
    OS[(Object Storage<br/>bdcc-bank-artifacts)]
    V[[OCI Vault<br/>secrets]]
    MON[Monitoring · Alarms · Notifications · Logging · Budget]
  end
  LB --> A1 & A2
  A1 & A2 -->|9092| K
  A1 & A2 -->|3306| H
  A1 & A2 -.->|Service GW| OCIR & OS & V
  K -->|init SQL| H
  BAS -.SSH / port-forward.-> A1 & H
```

### Organisation IAM (compartiments, groupes, policies)
```
tenancy
└── bdcc-bank            (budget, tags bdcc.*, topic, log group)
    ├── network           VCN, passerelles, NSG, Load Balancer, Bastion
    ├── app               kafka-01, instance configuration, instance pool, autoscaling
    └── data              MySQL HeatWave, Vault + clé AES, bucket Object Storage
```

| Principal | Policy (extrait) |
|---|---|
| groupe `bdcc-bank-admins` | `manage all-resources in compartment bdcc-bank` |
| groupe `bdcc-bank-operators` | `read all-resources …`, `use instance-family … :app`, `manage bastion-session … :network` |
| dynamic group `bdcc-bank-instances` (`instance.compartment.id = app`) | `read secret-bundles in … :data`, `read objects … where target.bucket.name = 'bdcc-bank-artifacts'` |
| service `objectstorage-<région>` | `manage object-family in … :data` (règles de cycle de vie) |

### Conception réseau
| Sous-réseau | CIDR | Type | Table de routage | NSG |
|---|---|---|---|---|
| lb-public | 10.0.1.0/24 | public, régional | 0.0.0.0/0 → **Internet Gateway** | `nsg-lb` : 80/443 depuis Internet, sortie 80 vers `nsg-app` |
| app-private | 10.0.2.0/24 | privé (`prohibit_public_ip`) | 0.0.0.0/0 → **NAT Gateway**, services OSN → **Service Gateway** | `nsg-app` : 80 depuis `nsg-lb`, 9092 depuis `nsg-app`, 22 depuis l'endpoint Bastion |
| db-private | 10.0.3.0/24 | privé | services OSN → Service Gateway uniquement | `nsg-db` : 3306/33060 depuis `nsg-app` |

La résolution DNS interne du VCN donne `kafka-01.app.bdccvcn.oraclevcn.com` et `mysql.db.bdccvcn.oraclevcn.com`. Les security lists se limitent à un socle commun (sortie + ICMP Path MTU). Tout le filtrage applicatif se fait par les **NSG**, rattachés aux VNIC. Une règle peut ainsi désigner un autre NSG plutôt qu'un CIDR.

## 6. Choix du modèle de service

Le modèle retenu est **hybride : IaaS pour le calcul, PaaS pour les données et les services transverses**. La justification détaillée est dans [03-justification.md](03-justification.md).

| Option | Verdict |
|---|---|
| **IaaS – Compute + instance pool** | ✅ Exécute tels quels les conteneurs existants. Contrôle complet (JVM, ARM). Gratuit sur A1. Permet de démontrer pool, autoscaling, fault domains et LB. |
| **PaaS – MySQL HeatWave, Vault, LB, Bastion** | ✅ Sauvegardes, patching et HA du service gérés par Oracle. Aucun serveur de base de données à administrer. |
| PaaS – OKE (Kubernetes) | ❌ Pour 7 conteneurs, le coût d'exploitation (control plane, nœuds) dépasse le besoin. Gardé en perspective. |
| PaaS – OCI Streaming (Kafka compatible) | ❌ Non inclus dans Always Free. Remplaçant naturel du nœud Kafka en production. |
| SaaS | ❌ Une application bancaire sur mesure n'a pas d'équivalent SaaS. |
