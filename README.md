# BDCC Bank – déploiement sur Oracle Cloud Infrastructure

Application bancaire en microservices (Spring Boot 3.5 / Java 21, React, Keycloak, MySQL, Kafka), migrée vers **OCI** dans le cadre du projet *Ingénierie des Infrastructures Big Data et Cloud* (II BDCC, ENSET).

| Document | Contenu |
|---|---|
| [docs/01-analyse-conception.md](docs/01-analyse-conception.md) | Partie 1 : dépendances, ressources, exigences, architecture OCI, IAM, réseau |
| [docs/02-implementation-oci.md](docs/02-implementation-oci.md) | Partie 2 : déploiement pas à pas (Resource Manager), vérifications, tests HA et autoscaling, captures |
| [docs/03-justification.md](docs/03-justification.md) | Justification IaaS/PaaS, réseau, sécurité, coûts, limites et recommandations |
| [docs/04-well-architected.md](docs/04-well-architected.md) | Évaluation selon les 4 piliers de l'OCI Well-Architected Framework |
| [docs/05-observabilite.md](docs/05-observabilite.md) | Journaux JSON corrélés, ELK, Prometheus, Grafana : architecture, déploiement, tableaux de bord, limites |
| [docs/06-jenkins.md](docs/06-jenkins.md) | CI/CD avec une instance Jenkins privée : activation, accès par Bastion, droits OKE, pipeline, dépannage |
| [docs/hld.drawio](docs/hld.drawio) · [docs/lld.drawio](docs/lld.drawio) | HLD (architecture logique) et LLD en 6 pages : réseau et sécurité, Kubernetes, services et données, saga de paiement, observabilité, chaîne CI/CD Jenkins (draw.io ; exports PNG dans [docs/diagrams/](docs/diagrams/)) |
| [docs/architecture-oci.drawio](docs/architecture-oci.drawio) | Diagramme d'architecture (draw.io, export [PNG](docs/architecture-oci.png)) |
| [docs/screenshots/](docs/screenshots/) | Captures du déploiement réel sur OCI (voir ci-dessous) |

## Structure
```
frontend/               SPA React + nginx (point d'entrée unique : /, /api, /auth)
gateway-service/        Spring Cloud Gateway (JWT, routage)
account-service/        comptes, soldes, virements (REST + GraphQL)
transaction-service/    paiements (Feign + Resilience4J, producteur Kafka)
notification-service/   consommateur Kafka
discovery-service/      Eureka
config-service/         Spring Cloud Config (config-repo/ embarqué dans l'image)
keycloak/               realm bdcc-bank (rôles ADMIN / CUSTOMER, client bank-app PKCE)
docker-compose.yml      pile locale complète
docker-compose.oci.yml  pile OCI (images OCIR, MySQL HeatWave, profils app / kafka)
docker-compose.observability.yml  superposition locale : Elasticsearch, Kibana, Filebeat, Prometheus, Grafana
observability/          configurations Prometheus et Filebeat pour docker compose
infra/terraform/        infrastructure OCI (Resource Manager), dont l'instance Jenkins facultative (jenkins.tf)
Jenkinsfile             pipeline CI/CD : tests, validation, images OCIR, déploiement Helm (voir docs/06-jenkins.md)
deploy/helm/bdcc-bank/  chart Helm du mode OKE
scripts/                build-push.sh (images → OCIR), package-stack.sh / package-k8s.sh, deploy-k8s.sh, ci/ (scripts exécutés par Jenkins)
```

## Lancer en local
Prérequis : Docker Desktop.
```bash
cp .env.example .env          # facultatif : valeurs par défaut adaptées à http://localhost
docker compose up -d --build  # premier démarrage : 5 à 10 min
```
Ensuite :
- **http://localhost** : application ;
- **/swagger-ui.html** : API ;
- **/auth/admin/** : console Keycloak (admin / admin).

| Utilisateur | Mot de passe | Rôle |
|---|---|---|
| admin | Admin12345 | ADMIN : création et blocage des comptes |
| customer1 | Customer123 | CUSTOMER |
| customer2 | Customer123 | CUSTOMER |

Ces mots de passe sont ceux du poste local (surchargeables dans `.env`). Ils respectent la politique du realm (10 caractères, majuscule, minuscule, chiffre). Sur OCI, ils sont remplacés par le secret Vault `demo-users-password`. Après 5 échecs de connexion, le compte est verrouillé temporairement (protection contre la force brute).

Pour accéder depuis une autre machine, définir `PUBLIC_URL=http://<ip>` dans `.env`, puis relancer `docker compose up -d`. L'émetteur des jetons JWT suit cette URL.

Dépannage :
- **503 sur `/api/...` juste après le démarrage** : la gateway rafraîchit le registre Eureka toutes les 30 s. Attendre environ 30 s.
- **Keycloak s'arrête avec `Access denied ... database 'keycloak'`** : le volume `bdcc-bank_mysql-data` vient d'une exécution précédente, donc `init.sql` n'a pas été rejoué. Pour l'appliquer sans perdre les données :
  ```bash
  docker compose exec -T mysql sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD"' < mysql/init.sql
  docker compose up -d
  ```

Avec journaux et métriques (Kibana, Grafana, Prometheus sur 127.0.0.1) :
```bash
docker compose -f docker-compose.yml -f docker-compose.observability.yml up -d --build
```
Détail : [docs/05-observabilite.md](docs/05-observabilite.md).

Développement du front-end avec rechargement à chaud (la pile docker doit tourner) :
```bash
cd frontend && npm install && npm run dev   # http://localhost:5173
```

## Déployer sur OCI
Résumé, détaillé dans [docs/02-implementation-oci.md](docs/02-implementation-oci.md) :
```bash
docker login <region>.ocir.io
OCIR_PREFIX=<region>.ocir.io/<namespace>/bdcc-bank ./scripts/build-push.sh v1
./scripts/package-stack.sh        # → infra/bdcc-bank-stack.zip, à importer dans Resource Manager
```
Dans Resource Manager : *Create stack* avec le zip et le working directory `infra/terraform`, puis *Plan* et *Apply*. L'URL publique figure dans les sorties de la stack.

### Mode OKE (Kubernetes), valeur par défaut de `deploy_mode`
`deploy_mode = "oke"` crée un cluster OKE Basic (nœuds `node_shape`, E5 x86 par défaut, A1 ARM64 en option) ; `"vm"` conserve l'instance pool et Docker Compose. Après l'Apply :
```bash
PLATFORM=linux/amd64 OCIR_PREFIX=<sortie ocir_prefix> ./scripts/build-push.sh   # linux/arm64 pour des nœuds A1
./scripts/package-k8s.sh                                  # archive à téléverser dans OCI Cloud Shell
bash scripts/create-secrets.sh                            # Cloud Shell : secrets saisis sans écho → Vault
bash scripts/deploy-k8s.sh <tag>                          # Secrets, TLS, bases, metrics-server, chart Helm
```
Le chart se trouve dans `deploy/helm/bdcc-bank`. Détail : [docs/02-implementation-oci.md](docs/02-implementation-oci.md), section 12.

## Captures du déploiement
Les captures de [docs/screenshots/](docs/screenshots/) suivent l'ordre du déploiement : compartiment, création de la stack Resource Manager, plan (75 ressources), cluster OKE et node pool, Apply réussi, MySQL HeatWave, sous-réseaux du VCN, nœuds `Ready` et autoscaling HPA.

Les données personnelles et identifiants du compte ont été masqués avant publication : adresses email, noms du compartiment et du tenancy, OCID, adresse IP publique autorisée sur le Bastion, identifiant OCIR et nom d'utilisateur Cloud Shell. Les secrets (mots de passe, auth token) n'apparaissent jamais en clair : ils sont saisis comme variables sensibles et stockés dans OCI Vault.
