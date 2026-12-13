# Évaluation selon l'OCI Well-Architected Framework

Le cadre *Well-Architected* d'Oracle évalue une architecture selon quatre piliers :
1. sécurité et conformité ;
2. fiabilité et résilience ;
3. performance et optimisation des coûts ;
4. efficacité opérationnelle.

Ce document confronte l'architecture BDCC Bank à chacun d'eux. Il distingue trois cas :
- **✅** : appliqué ;
- **⚠️** : appliqué partiellement, à cause d'une contrainte Always Free assumée ;
- **🔧** : corrigé après la revue de l'architecture.

La revue a révélé un défaut bloquant : l'accès public était en **HTTP**, alors que keycloak-js (PKCE) exige un *contexte sécurisé* du navigateur. La connexion aurait échoué sur OCI. Ce point est corrigé (§ 1).

---

## 1. Sécurité et conformité

| Bonne pratique | Mise en œuvre | État |
|---|---|---|
| Isoler les ressources et appliquer le moindre privilège (IAM) | Compartiments `network` / `app` / `data`. Groupes admins (gestion) et operators (lecture, redémarrage, sessions Bastion). Policies limitées au compartiment `bdcc-bank` | ✅ |
| Pas d'identifiants statiques sur les machines | **Dynamic group + principal d'instance** pour Vault, Object Storage et Logging. Seul un auth token OCIR est lu dans Vault au démarrage | ✅ |
| Protéger les secrets | **OCI Vault** (clé AES-256) : mots de passe DB, admin Keycloak, comptes de démo, token OCIR. Fichier `.env` en `600`, rien dans l'image ni dans cloud-init | ✅ |
| Chiffrer les données en transit | **HTTPS terminé sur le LB** (TLS 1.2/1.3), port 80 redirigé en 301. Keycloak en `sslRequired=external`. Trafic LB → instances en HTTP dans un sous-réseau privé | 🔧 |
| Chiffrer les données au repos | Volumes, Object Storage et HeatWave chiffrés par défaut (clés gérées par Oracle) | ✅ |
| Réduire la surface d'exposition réseau | Seul le LB est public. Instances et base dans des **sous-réseaux privés**. **NSG** au moindre privilège (référence NSG à NSG). firewalld en plus | ✅ |
| Contrôler l'accès d'administration | **OCI Bastion**, sessions limitées à 3 h. **Accès restreint à `admin_cidr`** (variable obligatoire, `0.0.0.0/0` refusé) | 🔧 |
| Ne pas déployer de mots de passe par défaut | Mots de passe des comptes de démo du realm injectés depuis Vault (`DEMO_PASSWORD`). `Admin12345` / `Customer123` n'existent qu'en local | 🔧 |
| Détecter les mauvaises configurations et activités suspectes | **Cloud Guard activé par défaut** (recettes Oracle configuration + activité, policy de service). VCN Flow Logs. OCI Audit (natif) | 🔧 |
| Sécurité applicative | OIDC + **PKCE S256**. JWT RS256 vérifiés (émetteur, audience, signature). Rôles avec `@PreAuthorize`. Redirections Keycloak relatives. En-têtes de sécurité nginx | ✅ |
| Pare-feu applicatif (WAF) | Non déployé, pour rester dans le budget | ⚠️ recommandation : OCI WAF sur le LB |

## 2. Fiabilité et résilience

| Bonne pratique | Mise en œuvre | État |
|---|---|---|
| Éliminer les points de défaillance uniques du calcul | Instance pool de 2 à 3 nœuds sans état répartis sur **3 fault domains**. Le LB écarte un nœud en échec du health check `/healthz` | ✅ |
| Remplacement automatique | Le pool recrée une instance terminée et la configuration d'instance la reconstruit à l'identique | ✅ |
| Tolérance aux pannes applicatives | Circuit breaker Resilience4J (transaction → account). Événements Kafka publiés après le commit | ✅ |
| Persistance des données | HeatWave : sauvegarde quotidienne (7 j). **Kafka : journaux persistés sur le volume de démarrage** (sauvegarde hebdomadaire), testé par une recréation du conteneur | 🔧 |
| Réduire les dépendances externes au démarrage | **Toutes les images (y compris Keycloak, Kafka, MySQL) sont recopiées dans OCIR** et tirées via le Service Gateway. Un incident Docker Hub ou quay.io n'empêche plus un nœud de démarrer | 🔧 |
| Base de données hautement disponible | HeatWave Free est mono-instance | ⚠️ forme payante HA (3 instances) en production |
| Broker de messages redondant | Un seul broker Kafka | ⚠️ OCI Streaming ou 3 brokers en production |
| Reprise après sinistre multi-région | Une seule région | ⚠️ réplication des sauvegardes et de l'Object Storage, stack Terraform redéployable |

## 3. Performance et optimisation des coûts

| Bonne pratique | Mise en œuvre | État |
|---|---|---|
| Dimensionner à partir de mesures | `docker stats` : environ 2,6 Gio par nœud, d'où des nœuds A1 de 1 OCPU / 6 Go (voir partie 1 § 3) | ✅ |
| Adapter la capacité à la charge | Autoscaling CPU du pool (70 % → +1, 30 % → −1, cooldown de 5 min) | ✅ |
| Choisir des services gérés et des formes économiques | Ampere A1, LB flexible, HeatWave Free, Vault, Bastion, Logging, Monitoring : **0 € (Always Free)** | ✅ |
| Suivre et plafonner les dépenses | **Budget** avec alertes (réel 50 %, prévision 100 %). Tag namespace `bdcc` avec **cost tracking**. Tags libres sur chaque ressource | ✅ |
| Éviter les coûts de transfert | Service Gateway vers OCIR, Object Storage et Vault (pas de sortie Internet facturée) | ✅ |
| Délai d'ajout d'un nœud | Environ 10 min (installation de Docker et démarrage des JVM) | ⚠️ image personnalisée pré-construite (Packer), CDS/AppCDS des JVM |
| Bande passante | LB plafonné à 10 Mbps (Always Free) | ⚠️ augmenter `maximum_bandwidth_in_mbps` en production |

## 4. Efficacité opérationnelle

| Bonne pratique | Mise en œuvre | État |
|---|---|---|
| Infrastructure as Code | Terraform versionné, exécuté par **OCI Resource Manager**. Formulaire `schema.yaml`. `terraform validate` passe (Terraform 1.9, providers oci, tls, time) | ✅ |
| Déploiements automatisés et sans interruption | CI/CD **Jenkins** (VM privée) : tests, validation Terraform/Helm/Compose, images vers OCIR, `helm upgrade --atomic` après approbation. Déploiement validé sur OKE (voir [06](06-jenkins.md)) | ✅ |
| Configuration immuable des nœuds | cloud-init + service systemd `bdcc-bank` : chaque démarrage relit secrets, artefacts et images | ✅ |
| Supervision et alertes | Alarmes Monitoring (CPU du pool, backend LB en échec, CPU MySQL) envoyées à **Notifications** par email | ✅ |
| Centraliser les journaux | **Journaux des conteneurs envoyés à OCI Logging** (agent unifié, journal `containers`). Logs d'accès et d'erreur du LB. VCN Flow Logs. Rétention de 30 j | 🔧 |
| Pipeline de livraison sans secret stocké | Jenkins : principal d'instance, jeton OCIR lu dans Vault, rolebinding Kubernetes limité au namespace `bdcc`, aucun port entrant (accès par Bastion) | ✅ |
| Documentation d'exploitation | Guide de déploiement, de test HA, de mise à jour et de nettoyage (`02-implementation-oci.md`) | ✅ |
| Traçage distribué / APM | `traceId` et `spanId` dans chaque ligne de journal, propagés passerelle → services → Kafka (Micrometer Tracing). Pas de collecteur de traces | 🔧 corrélation des journaux faite ; export vers OCI APM ou Tempo en perspective |
| Métriques applicatives et métier | `/actuator/prometheus` sur les six services, métriques de paiement (statuts, PENDING, outbox, circuit breakers), Prometheus + Grafana optionnels ([05](05-observabilite.md)) | 🔧 optionnel, non validé sur cluster |
| Recherche et analyse des journaux | JSON ECS, Elasticsearch + Kibana optionnels ; OCI Logging Analytics recommandé en production | 🔧 optionnel, non validé sur cluster |

## 6. Deuxième revue : cohérence des données et exploitation

Une seconde revue, menée sur le code applicatif et non plus seulement sur l'infrastructure, a relevé 11 défauts critiques ou élevés. Tous ont été corrigés.

### Critiques (cohérence de l'argent et sécurité)

| # | Défaut | Correction |
|---|---|---|
| 1 | Double écriture sans compensation : le paiement était enregistré dans `transaction_db` puis le compte débité par un appel HTTP. Un délai d'attente après le débit laissait de l'argent débité sans paiement. | **Saga** : paiement `PENDING`, puis débit **idempotent** portant une référence unique (registre `balance_operations` dans `account_db`), puis `COMPLETED`. En cas d'issue incertaine, compensation par un compte de service. Une annulation avant débit crée une **pierre tombale** qui refuse tout débit tardif. Une **réconciliation** périodique traite les paiements restés `PENDING` (arrêt brutal d'un nœud). |
| 2 | Montants en `double` (erreurs d'arrondi) | `BigDecimal` / `DECIMAL(19,2)` de bout en bout, migration du schéma existant |
| 3 | Événements Kafka perdus si le broker est indisponible | **Outbox transactionnelle** : l'événement est écrit dans la même transaction que le statut `COMPLETED`, puis publié par un job (`FOR UPDATE SKIP LOCKED`, sûr avec plusieurs nœuds). Livraison *at-least-once* : l'identifiant d'événement est stable et notification-service **ignore les doublons**. Les délais du producteur (livraison 8 s) sont inférieurs à l'attente de l'outbox (10 s), donc un échec signifie « non livré ». |
| 4 | Paiement et virement non idempotents (double débit sur un double clic ou une relance) | En-tête `Idempotency-Key` (contrainte d'unicité) ; le front-end génère une clé par saisie et ne la renouvelle qu'après un succès ou un refus définitif |
| 5 | Aucune protection de la connexion | Protection contre la force brute (5 échecs), politique de mot de passe (10 caractères, majuscule, minuscule, chiffre), jetons d'accès de 5 min |

### Élevés (disponibilité et exploitation)

| # | Défaut | Correction |
|---|---|---|
| 6 | Health check du LB limité à la passerelle | `/healthz` → `/internal/healthz` de la passerelle : vérifie account-service, transaction-service et Keycloak (503 si l'un est indisponible) |
| 7 | Keycloak à cache local sur plusieurs nœuds (cache périmé, sessions perdues) | **Cluster Keycloak** : cache Infinispan distribué, découverte des membres par `jdbc-ping` dans MySQL, ports JGroups 7800/57800 ouverts dans `nsg-app` |
| 8 | Affinité de session sur tout le LB (montée en charge inefficace) | Affinité supprimée : sessions partagées par le cluster, API sans état |
| 9 | Cooldown d'autoscaling (5 min) inférieur au démarrage d'un nœud (~10 min) | Cooldown porté à 15 min |
| 10 | `ddl-auto=update` sur plusieurs nœuds | **Flyway** : migrations versionnées (`V1` = schéma existant, `V2` = corrections), `ddl-auto=validate` |
| 11 | Tag `latest` mutable (versions mélangées) | Tag **immuable** = sha git (`latest` refusé par Terraform et le script), nouvelle configuration d'instance par version, remplacement progressif (`scripts/rolling-replace.sh`) contrôlé par la santé du LB |

## 7. Synthèse

| Pilier | Appliqué | Corrigé après la revue | Limites assumées (Always Free) |
|---|---|---|---|
| Sécurité et conformité | 7 | 4 (HTTPS, Bastion restreint, mots de passe de démo, Cloud Guard) | WAF |
| Fiabilité et résilience | 3 | 2 (persistance Kafka, images dans OCIR) | HA de la base, broker unique, DR |
| Performance et coûts | 5 | 0 | délai d'ajout d'un nœud, 10 Mbps |
| Efficacité opérationnelle | 5 | 1 (journaux des conteneurs) | APM |

### Vérifications réalisées après les corrections
- `terraform validate` : configuration valide.
- Installation à neuf (volumes vierges) derrière un terminateur TLS qui reproduit le listener HTTPS du LB, avec un certificat auto-signé pour l'IP :
  - SPA servie en HTTPS ;
  - formulaire Keycloak sur l'URL `https` ;
  - code d'autorisation + PKCE S256 échangé contre un jeton `iss=https://…/auth/realms/bdcc-bank`, `aud=bank-api` ;
  - appel `/api/accounts/me` accepté ;
  - réutilisation du code refusée (400).
- Kafka (profil OCI) : message produit, conteneur recréé, message relu depuis `kafka-data/`.
- `docker-compose.oci.yml` (profils app et kafka) et `docker-compose.yml` : configuration valide.
- Seconde revue, sur une pile locale neuve :
  - 18 contrôles de bout en bout réussis : montants décimaux exacts, paiement et virement rejoués débités une seule fois, `422` si une clé est réutilisée avec un autre montant, `409` sur solde insuffisant, compte de service `SYSTEM`, pierre tombale qui refuse un débit tardif, compensation qui rembourse ;
  - réconciliation : un paiement `PENDING` dont le débit a eu lieu passe `COMPLETED`, un paiement sans débit passe `FAILED` ;
  - Kafka arrêté : le paiement est accepté et l'événement reste dans l'outbox. Au redémarrage de Kafka, il est publié et consommé une fois ; un doublon injecté à la main est ignoré ;
  - `/healthz` renvoie `503` (`account-service: DOWN`) quand account-service est arrêté, puis `200` à son retour ;
  - 5 échecs de connexion verrouillent le compte, qui se déverrouille après 60 s ;
  - `mvn test` : 6 modules au vert.

## Troisième revue : variante OKE

| Pilier | Acquis | Limites assumées |
|---|---|---|
| Sécurité | API Kubernetes privée, politiques du cluster limitées à son identifiant, pods sans jeton de compte de service, registre privé, aucun secret dans Git ni dans l'état Terraform (sauf le mot de passe admin MySQL imposé par la ressource) | certificat auto-signé ; Kafka sans chiffrement dans le réseau privé |
| Fiabilité | ≥ 2 réplicas sans état, sondes de démarrage/disponibilité/vivacité, PodDisruptionBudget, répartition entre nœuds et fault domains, mises à jour sans indisponibilité | Kafka à 1 broker, MySQL Free sans HA, région à 1 AD |
| Performance et coûts | requêtes de ressources calées sur les mesures, HPA sur le CPU, plan de contrôle Basic gratuit, `Destroy` après la démonstration | nœuds E5 payants (≈ 4 USD/jour) |
| Efficacité opérationnelle | déploiement scripté, retour arrière automatique (`--atomic`), alarmes sur le CPU des nœuds et le budget | le déploiement continu depuis un runner exige `oke_public_api = true` |
