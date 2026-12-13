# Partie 2 – Implémentation sur OCI

Ce guide déploie l'architecture de la [partie 1](01-analyse-conception.md) avec **Terraform exécuté par OCI Resource Manager**. Les marqueurs `📸` indiquent les captures d'écran à insérer dans le rapport. Chaque étape Terraform est accompagnée de son chemin équivalent dans la console OCI, ce qui permet de faire les captures.

Durée estimée : 1 h 30, dont environ 25 min de création de ressources (HeatWave ≈ 15 min).

---

## 0. Prérequis

| Élément | Où / comment |
|---|---|
| Accès à un **compartiment** du tenancy de l'école | Droit `manage all-resources` sur ce compartiment (cas habituel d'un compte étudiant) |
| Région avec **Ampere A1** et **MySQL HeatWave** | La région du tenancy (choisie en haut à droite de la console) |
| Docker Desktop (buildx) | Pour construire les images ARM64 |
| Git Bash, ou WSL | Pour `scripts/*.sh` |
| Paire de clés SSH | `~/.ssh/id_rsa.pub` existe déjà sur le poste |

Tout le projet est créé dans un **compartiment privé `bdcc-rouissiya-group`**, à l'intérieur du compartiment fourni par l'école, avec trois sous-compartiments `network`, `app` et `data`. Le préfixe `bdcc-rouissiya-group` rend uniques les noms partagés à l'échelle du tenancy (bucket, dépôts OCIR, espace de tags), ce qui évite les conflits avec les autres étudiants.

> ⚠️ Ampere A1 renvoie parfois « Out of host capacity » dans les régions chargées. Relancer l'*Apply* plus tard suffit, car aucune ressource n'est perdue.

### Ce qui change dans un tenancy partagé
Un étudiant n'est pas administrateur du tenancy. Les objets de niveau tenancy ne sont donc **pas créés** (`tenancy_admin = false`) : groupes, dynamic group, configuration Cloud Guard et budget. Deux options pour les secrets :

| Option | Comment | Sécurité |
|---|---|---|
| **A (recommandée)** | Demander à l'administrateur un dynamic group, par ex. `bdcc-rouissiya-group-instances`, avec la règle `ALL {instance.compartment.id = '<OCID du sous-compartiment app>'}`. Renseigner son nom dans `existing_dynamic_group_name`. La stack crée elle-même la policy dans votre compartiment. | Principal d'instance : secrets lus dans **OCI Vault**, aucun secret sur l'instance avant démarrage |
| B (sans administrateur) | Laisser `existing_dynamic_group_name` vide | Secrets injectés par cloud-init (métadonnées de l'instance, lisibles par les seuls utilisateurs du compartiment) ; Vault reste créé et documenté |

L'OCID du sous-compartiment `app` apparaît dans la sortie `compartments` après la phase 1. L'option A peut donc être demandée entre les deux phases.

## 1. Préparer les informations

1. **OCID de votre compartiment** : *Identity & Security → Compartments* → votre compartiment → *Copy OCID*. 📸
2. **Namespace Object Storage** : *Profil → Tenancy* → *Object storage namespace* (visible par tous les utilisateurs). 📸
3. **Auth token** (pour OCIR) : *Profil → My profile → Auth tokens → Generate token*. Le copier : il n'est affiché qu'une fois. 📸
4. **Nom d'utilisateur OCIR** : `<namespace>/<identifiant de connexion>`. Dans un tenancy avec domaine d'identité, `<namespace>/<email>` ; pour un utilisateur fédéré, `<namespace>/oracleidentitycloudservice/<email>`.
5. **Votre IP publique** (https://ifconfig.me) : elle servira de `admin_cidr` (ex. `196.12.34.56/32`), seule adresse autorisée à ouvrir des sessions Bastion.

## 2. Phase 1 : infrastructure (Resource Manager)

```bash
./scripts/package-stack.sh          # → infra/bdcc-bank-stack.zip
```
1. Se placer dans **votre compartiment** (sélecteur à gauche), puis *Developer Services → Resource Manager → Stacks → Create stack*.
2. *My configuration → .Zip file* : `infra/bdcc-bank-stack.zip`. **Working directory** : `infra/terraform`. Nom : `bdcc-rouissiya-group`. 📸
3. Formulaire (généré par `schema.yaml`) :
   - *Votre compartiment* : celui de l'école ;
   - nom du compartiment privé : `bdcc-rouissiya-group` ;
   - *Je suis administrateur du tenancy* : **décoché** ;
   - dynamic group : vide ou nom fourni (option A) ;
   - **Phase 2 : décoché** ;
   - clé SSH, IP Bastion, email des alarmes, mots de passe, utilisateur et token OCIR. 📸
4. **Plan** : vérifier la liste des ressources (≈ 60 en phase 1). 📸
5. **Apply**, environ 20 min dont 15 pour HeatWave. Sorties à relever : `ocir_prefix`, `compartments`, `load_balancer_ip`, `deployment_phase`. 📸

La phase 1 crée le compartiment privé, le réseau, le Load Balancer (avec certificat), Vault, HeatWave, Object Storage, Bastion, l'observabilité et les **10 dépôts OCIR privés dans le sous-compartiment `app`**. Ces dépôts sont créés avant le push : sinon `docker push` tenterait de les créer à la racine du tenancy, où un étudiant n'a pas de droits.

## 3. Pousser les images dans OCIR

```bash
# <region-key> : fra (Frankfurt), mrs (Marseille), jed (Jeddah), ams, lhr...
docker login <region-key>.ocir.io -u '<utilisateur OCIR>'          # mot de passe = auth token
OCIR_PREFIX=<sortie ocir_prefix> ./scripts/build-push.sh        # tag = sha git du commit courant
```
Le script construit les 7 images en `linux/arm64` (émulation QEMU de Docker Desktop) et les pousse avec un **tag immuable** : le sha git du commit (le tag `latest` est refusé). Le script affiche ce tag : c'est la valeur à saisir dans le champ `image_tag` de la stack. Il **recopie aussi dans OCIR** les images tierces Keycloak, Kafka et MySQL (`docker buildx imagetools create`, manifestes multi-architectures conservés). Au démarrage, les instances ne dépendent ainsi d'aucun registre public.

📸 *Developer Services → Container Registry*, compartiment `bdcc-rouissiya-group/app` : les 10 dépôts privés `bdcc-rouissiya-group/*` remplis.

## 3 bis. Phase 2 : instances

1. Stack → *Edit → Edit stack* → cocher **Phase 2 : déployer les instances** (`deploy_compute = true`). 📸
2. **Plan** puis **Apply** : création du nœud Kafka, de la configuration d'instance, de l'instance pool (2 nœuds) et de l'autoscaling. 📸
3. Patienter environ 10 min que les nœuds démarrent (§ 5), puis vérifier (§ 6).

Alternative en ligne de commande (même déroulé, `deploy_compute` dans `terraform.tfvars`) :
```bash
cd infra/terraform
cp terraform.tfvars.example terraform.tfvars   # compléter
terraform init && terraform plan -out tfplan && terraform apply tfplan
```

## 4. Ce que la stack a créé, et où le voir dans la console

| # | Concept du cours | Ressources | Console (📸) |
|---|---|---|---|
| 4.1 | **Compartiments / IAM** | Compartiment privé `bdcc-rouissiya-group` › `network`, `app`, `data`, dans votre compartiment. Policies dans le compartiment privé (instances, service Object Storage). Espace de tags `bdcc-rouissiya-group` (cost tracking). En mode administrateur seulement : groupes, dynamic group, Cloud Guard, budget | *Identity & Security → Compartments / Policies / Tag namespaces* |
| 4.1 bis | **OCIR** | 10 dépôts privés `bdcc-rouissiya-group/*` dans le sous-compartiment `app` | *Developer Services → Container Registry* |
| 4.2 | **VCN** | `bdcc-rouissiya-group-vcn` 10.0.0.0/16, DNS `bdccvcn` | *Networking → Virtual cloud networks* |
| 4.3 | **Passerelles** | Internet GW, NAT GW, Service GW (All Services in OSN) | onglet *Gateways* du VCN |
| 4.4 | **Routage** | `rt-public` (→IGW), `rt-app` (→NAT + SGW), `rt-db` (→SGW) | onglet *Route tables* |
| 4.5 | **Sous-réseaux** | `lb-public`, `app-private`, `db-private` (régionaux) | onglet *Subnets* |
| 4.6 | **Sécurité réseau** | `sl-base`, NSG `nsg-lb`, `nsg-app`, `nsg-db` et leurs règles | onglets *Security lists*, *Network security groups* |
| 4.7 | **Vault** | `bdcc-rouissiya-group-vault`, clé AES-256, 5 secrets | *Identity & Security → Vault* |
| 4.8 | **DBaaS** | MySQL HeatWave `bdcc-rouissiya-group-mysql` (MySQL.Free, 50 Go, sauvegarde quotidienne 7 j) | *Databases → HeatWave MySQL → DB systems* |
| 4.9 | **Object Storage** | bucket `bdcc-rouissiya-group-artifacts` (privé, versionné, cycle de vie 30 j) | *Storage → Buckets* |
| 4.10 | **Compute** | `kafka-01` (A1 1/6, IP 10.0.2.10, FD-1). Politique de sauvegarde hebdomadaire du boot volume | *Compute → Instances* / *Block Storage → Backup policies* |
| 4.11 | **Instance configuration / pool / autoscaling** | `bdcc-rouissiya-group-app-config`, pool `app-pool` (2 instances, FD-1..3), autoscaling CPU 70/30 % (min 2, max 3) | *Compute → Instance configurations / Instance pools / Autoscaling configurations* |
| 4.12 | **Load Balancer** | `bdcc-rouissiya-group-lb` flexible 10 Mbps, listener **HTTPS 443** (certificat), listener HTTP 80 redirigé en 301 vers HTTPS, backend set `app-backends` (health check `/healthz`, cookie `BDCC_LB`) | *Networking → Load balancers* |
| 4.13 | **Bastion** | `bdccbastion` (cible : app-private) | *Identity & Security → Bastion* |
| 4.14 | **Observabilité** | topic `bdcc-rouissiya-group-alerts` + abonnement email, 3 alarmes, log group, journal `containers` (agent unifié), logs LB access/error, VCN Flow Logs | *Observability & Management → Alarm definitions / Logging* |
| 4.15 | **Coûts** | budget `bdcc-rouissiya-group-budget` (alertes réelles à 50 %, prévision à 100 %) | *Billing & Cost Management → Budgets* |

👉 **Confirmer l'abonnement** dans l'email « OCI Notifications » reçu, sinon les alarmes ne sont pas envoyées.

## 5. Démarrage des nœuds (automatique)

Au premier démarrage, chaque instance exécute `templates/bootstrap.sh.tftpl` (cloud-init) :

1. installe Docker et la CLI OCI, puis ouvre le port local (80 ou 9092) dans firewalld ;
2. crée le service systemd **`bdcc-bank`**, qui à chaque démarrage :
   - lit les secrets dans **Vault** avec le **principal d'instance**, sans aucune clé API sur le disque ;
   - télécharge `docker-compose.oci.yml` et le realm Keycloak depuis **Object Storage** (via le Service Gateway) ;
   - **nœud Kafka** : initialise HeatWave (schémas `account_db`, `transaction_db`, `keycloak` et utilisateur `bdcc`) puis démarre le broker ;
   - **nœud applicatif** : `docker login` OCIR, `pull`, puis `up` du profil `app`.

Le démarrage complet prend 6 à 10 min après la création de l'instance. Pour le suivre, ouvrir une session Bastion (§ 7) puis :
```bash
sudo tail -f /var/log/bdcc-bootstrap.log
sudo docker compose -f /opt/bdcc/docker-compose.oci.yml --env-file /opt/bdcc/.env --profile app ps
```

## 6. Vérifier que l'application est accessible sur Internet

1. *Load balancers → bdcc-rouissiya-group-lb → Backend sets → app-backends* : les 2 backends passent à **OK**. 📸
2. Ouvrir `https://<IP du LB>` (sortie `application_url`). Avec le certificat auto-signé par défaut, le navigateur affiche un avertissement : *Paramètres avancés → Continuer*. La page reste servie en HTTPS, ce qu'exige keycloak-js pour PKCE. La page redirige ensuite vers la connexion Keycloak (`/auth/realms/bdcc-bank/...`). Pour un certificat reconnu, voir l'encadré ci-dessous. 📸
3. Se connecter en **admin** avec le mot de passe `demo_users_password` saisi dans la stack, créer un compte pour `customer1` (MAD, 5 000), puis un pour `customer2`. 📸
4. Se déconnecter, se connecter en **customer1** (même mot de passe) : *Mes comptes* → payer 120 MAD (Alimentation, MA), puis faire un virement vers le compte de customer2. 📸
5. API : `https://<IP du LB>/swagger-ui.html`. 📸
6. Preuve depuis l'extérieur, par exemple depuis un téléphone en 4G : 📸
   ```bash
   curl -sI http://<IP du LB>/                        # 301 -> https://<IP du LB>/
   curl -sk https://<IP du LB>/healthz               # {"status":"UP",...}  (-k : certificat auto-signé)
   curl -sk https://<IP du LB>/auth/realms/bdcc-bank | jq .realm
   ```
7. Vérifier l'émetteur du jeton : sur jwt.io, coller le jeton (DevTools → requête `/api/...` → en-tête Authorization). On doit lire `iss = https://<IP du LB>/auth/realms/bdcc-bank` et `aud` contenant `bank-api`. 📸

> Les comptes de démonstration n'utilisent jamais `Admin12345` / `Customer123` sur OCI : le realm lit leur mot de passe dans la variable `DEMO_PASSWORD`, alimentée par le secret Vault `demo-users-password`.

> **Certificat reconnu par les navigateurs (facultatif)** : faire pointer un nom de domaine (ex. sous-domaine gratuit DuckDNS) vers l'IP du LB, obtenir un certificat Let's Encrypt (`certbot certonly --manual --preferred-challenges dns -d <domaine>`), puis renseigner `domain_name`, `tls_certificate_pem` (fullchain) et `tls_private_key_pem` dans la stack et relancer *Apply*. Le certificat est remplacé sans interruption (`create_before_destroy`).

## 7. Administration via OCI Bastion

**Session SSH gérée vers un nœud** : *Bastion → bdccbastion → Create session → Managed SSH session*. Cible : `app-1` ; utilisateur `opc` ; clé publique. Copier ensuite la commande SSH proposée. 📸

**Port forwarding vers HeatWave** : *Create session → SSH port forwarding*. IP `10.0.3.x` (sortie `mysql_private_ip`), port 3306. Ensuite :
```bash
ssh -i ~/.ssh/bdcc -N -L 3306:<ip-mysql>:3306 -p 22 <session-ocid>@host.bastion.<region>.oci.oraclecloud.com
mysql -h 127.0.0.1 -u admin -p -e "SHOW DATABASES; SELECT COUNT(*) FROM transaction_db.transaction;"
```
📸

## 8. Tests de haute disponibilité et de scalabilité

### 8.1 Panne d'un nœud
1. *Instance pools → app-pool → Instances* : **Terminate** `app-1`. 📸
2. L'application reste disponible : le LB marque le backend `Critical` puis ne l'utilise plus. Lancer pendant la panne :
   ```bash
   while true; do curl -sk -o /dev/null -w "%{http_code}\n" https://<IP>/healthz; sleep 1; done
   ```
3. L'alarme `bdcc-rouissiya-group-backend-ko` envoie un email. 📸
4. Le pool recrée automatiquement une instance pour revenir à la taille 2, et le nouveau backend redevient OK au bout d'environ 10 min. 📸

### 8.2 Montée en charge (autoscaling)
```bash
# Option A - charge HTTP depuis un poste
hey -z 10m -c 50 https://<IP>/healthz
# Option B - charge CPU directe sur les nœuds (session Bastion)
sudo dnf -y install stress-ng && stress-ng --cpu 1 --timeout 600
```
*Instance pool → Metrics* : le CPU passe au-dessus de 70 %. Après la période de cooldown (5 min), l'autoscaling ajoute `app-3`. 📸 Quand la charge s'arrête, le pool redescend à 2 nœuds. 📸

### 8.3 Résilience applicative (circuit breaker)
`account-service` arrêté sur un nœud (`docker stop`) : `transaction-service` répond « Service momentanément indisponible » (fallback Resilience4J) au lieu de bloquer. L'état est visible sur `/internal/circuit-breakers`.

## 9. Observabilité, sécurité et coûts (captures)

| Élément | Où | 📸 |
|---|---|---|
| Métriques CPU / mémoire du pool | Instance pool → *Metrics* | ✔ |
| Requêtes et santé du LB | Load balancer → *Metrics* | ✔ |
| Journaux applicatifs des conteneurs (recherche par erreur, service…) | *Logging → Logs → containers* (Explore) | ✔ |
| Logs d'accès du LB | *Logging → Logs → lb-access* (Explore) | ✔ |
| VCN Flow Logs (trafic accepté/rejeté) | *Logging → Logs → vcn-flow-app-subnet* | ✔ |
| Email d'alarme | boîte mail | ✔ |
| Secrets (sans valeur visible) | *Vault → Secrets* | ✔ |
| Cloud Guard (activé par défaut) | *Cloud Guard → Problems* | ✔ |
| Budget et Cost Analysis filtrés par tag `bdcc.Environnement` | *Billing → Budgets / Cost analysis* | ✔ |

## 10. Mise à jour de l'application (DevOps)

1. `./scripts/build-push.sh v2` (ou, avec `jenkins_enabled = true`, un push sur `main` : le `Jenkinsfile` publie les images, voir [docs/06-jenkins.md](06-jenkins.md)).
2. Saisir le nouveau tag dans `image_tag` (*Edit stack*), lancer *Apply* (nouvelle configuration d'instance), puis `scripts/rolling-replace.sh` : chaque instance est détachée et remplacée par le pool, la suivante n'est traitée qu'une fois le Load Balancer revenu à pleine santé. La CI enchaîne ces étapes automatiquement.
3. Pour une nouvelle configuration d'infrastructure, modifier Terraform puis lancer *Plan / Apply* dans la stack. Une nouvelle instance configuration est créée (`create_before_destroy`).

## 11. Nettoyage

*Resource Manager → Stack → Destroy* (ou `terraform destroy`). Le vault passe en suppression planifiée, avec un délai minimum de 7 jours imposé par OCI. Supprimer les dépôts OCIR à la main.

## 12. Variante Kubernetes (OKE)

La variable `deploy_mode` (`oke` par défaut, `vm` pour l'instance pool) choisit le calcul. En mode `oke`, il n'y a pas de phase 2 : l'Apply crée le cluster Basic, le node pool réparti sur les 3 fault domains, un sous-réseau et un NSG pour l'API Kubernetes (privée), une IP publique réservée et les politiques du cluster.

1. **Stack** : archive `scripts/package-stack.sh`, variables `deploy_mode = oke`, `tenancy_admin = true`, `node_shape`, `node_count`. Plan puis Apply.
2. **Images** : `docker login <region-key>.ocir.io`, puis `PLATFORM=linux/amd64 OCIR_PREFIX=<sortie ocir_prefix> ./scripts/build-push.sh` (linux/arm64 pour des nœuds A1).
3. **Secrets** (Cloud Shell, réseau privé du VCN) : `bash scripts/create-secrets.sh` (saisie masquée, enregistrés dans Vault).
4. **Déploiement** : `bash scripts/deploy-k8s.sh <tag>` (Secrets Kubernetes, certificat TLS, bases MySQL, metrics-server, chart Helm `deploy/helm/bdcc-bank`).
5. **Vérification** : `kubectl -n bdcc get pods,hpa`, `curl -k https://<IP>/`, `curl -s http://<IP>/` (301).
6. **Tests** : suppression de pods (`kubectl delete pod -l app=gateway-service`), `bash scripts/load-test.sh` puis `kubectl -n bdcc get hpa -w`.
7. **Observabilité (optionnelle)** : `OBSERVABILITY=true` à l'étape 2 (copie des images tierces dans OCIR) et à l'étape 4 déploie Prometheus, Grafana, Elasticsearch, Kibana et Filebeat. Accès par `kubectl port-forward`, jamais par le Load Balancer. Pendant le test de charge, le tableau de bord Grafana *Kubernetes* montre les réplicas des HPA ; voir [05-observabilite.md](05-observabilite.md).

Exposition : le Service `frontend` (type LoadBalancer) crée un Load Balancer flexible 10 Mbps sur l'IP réservée ; HTTPS 443 avec un certificat auto-signé, backends en HTTP, redirection 80 → 301 par nginx (`X-Forwarded-Proto`). `PUBLIC_URL`, l'émetteur JWT et `KC_HOSTNAME` valent `https://<IP réservée>`.

Obstacles rencontrés (voir le rapport, chapitre 6) : politique de sauvegarde de `MySQL.Free`, propagation IAM, capacité A1 épuisée (nœuds E5), refus de création de machines (429), droits IAM de MySQL, IP réservée à placer dans le compartiment du Load Balancer.
