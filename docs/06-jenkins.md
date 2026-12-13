# Partie 6 : CI/CD avec une instance Jenkins privée

Jenkins remplace GitHub Actions (le workflow `.github/workflows/ci.yml` est retiré). Raison technique : l'API Kubernetes d'OKE est **privée** (`oke_public_api = false`), un runner GitHub ne peut pas l'atteindre. Jenkins tourne **dans le VCN**, atteint l'API et OCIR, et n'expose aucun port à Internet.

> **Statut de vérification.** Les fichiers ont passé `terraform fmt`, un contrôle syntaxique des scripts shell et le chargement du schéma YAML. `terraform validate`, l'installation de la VM et le pipeline n'ont **pas** été exécutés (aucun tenancy OCI ici, et `terraform validate` échoue dans cet environnement sur le chargement des plugins). Premier `Plan` et premier démarrage : à contrôler avec les journaux ci-dessous.

## 1. Architecture

```
GitHub (dépôt public) <-- interrogé toutes les 5 min (pas de webhook, aucun port entrant)
        |
Jenkins (VM privée, sous-réseau app, NSG dédié)
   |-- OCI Vault   : jeton OCIR et mot de passe admin, par principal d'instance
   |-- OCIR        : docker push des 7 images, tag = SHA du commit
   |-- API OKE     : helm upgrade --reuse-values --atomic (après validation manuelle)
OCI Bastion --> port 8080 (interface) et 22 (SSH)
```

Aucune clé API, aucun mot de passe ni jeton n'est stocké dans Jenkins, dans Terraform ou dans le dépôt : l'instance s'authentifie par **principal d'instance** (dynamic group `<projet>-jenkins`, une règle `instance.id = ...`) et lit ses secrets dans OCI Vault. Droits accordés : `read secret-bundles` (compartiment data) et `use clusters` (compartiment app).

## 2. Activation

1. Créer d'abord les secrets (`scripts/create-secrets.sh`, qui accepte aussi un mot de passe admin Jenkins facultatif).
2. Dans la stack, mettre `jenkins_enabled = true` (cases de la section « Jenkins »), vérifier `jenkins_repo_url`, puis *Plan* et *Apply*.
   - `jenkins_shape` doit être égal à `node_shape` (les images sont construites sur place, même architecture que les nœuds ; une précondition l'impose).
   - Tenancy partagé (`tenancy_admin = false`) : l'administrateur crée un dynamic group avec la règle `instance.id = '<sortie jenkins_instance_id>'` et ses deux politiques ; son nom va dans `existing_jenkins_dynamic_group_name`, puis nouvel *Apply*.
3. Coût : environ 2 OCPU E5 et 12 Go, volume de 100 Go. **Ne fait pas partie d'Always Free** : détruire (`jenkins_enabled = false`) après la démonstration.

Le premier démarrage dure une dizaine de minutes (`/var/log/bdcc-jenkins-bootstrap.log`).

## 3. Accès à l'interface (OCI Bastion)

La sortie Terraform `jenkins_access` donne les commandes. Le principe : créer une session *port forwarding* vers `jenkins_private_ip:8080`, exécuter la commande SSH `-L 8080:...` affichée par OCI, puis ouvrir `http://localhost:8080` (utilisateur `admin`).

Mot de passe admin : celui du secret Vault `<projet>-jenkins-admin-password` s'il existait au premier démarrage, sinon un mot de passe aléatoire dans `/root/jenkins-admin-password` (lire via une session Bastion SSH, `sudo cat`). Le script réessaie 4 minutes (la politique IAM est créée après l'instance) avant de générer un mot de passe local.

## 4. Droits Kubernetes (une seule fois, depuis Cloud Shell)

IAM autorise Jenkins à obtenir un jeton pour le cluster ; **Kubernetes RBAC** décide de ce qu'il peut faire. Un premier build qui atteint l'étape de déploiement affiche l'identité vue par le cluster (`Identite Kubernetes de Jenkins : ...`) et la commande à exécuter :

```bash
kubectl create clusterrolebinding jenkins-deployer --clusterrole=cluster-admin --user='<identité affichée>'
```

`cluster-admin` simplifie la démonstration ; en production, limiter à `edit` sur le namespace `bdcc`. Le correspondance exacte identité → utilisateur Kubernetes pour un principal d'instance n'a pas pu être testée ici : c'est pourquoi le script l'affiche au lieu de la deviner.

## 5. Pipeline (`Jenkinsfile`)

| Étape | Branches | Contenu |
|---|---|---|
| Tests back-end | toutes | `./mvnw -B -ntp test`, rapports JUnit |
| Validation infra (en parallèle) | toutes | `terraform fmt -check`/`validate`, `helm lint`/`template` (avec et sans observabilité), `docker compose config` |
| Images (OCIR) | `main` | `scripts/ci/publish-images.sh` : connexion avec le jeton Vault, build et push de 7 images tag = SHA (jamais `latest`) |
| Déploiement sur OKE | `main`, paramètre `DEPLOY` coché | validation manuelle (`input`), puis `scripts/ci/deploy.sh` : `helm upgrade --reuse-values --set-string imageTag=<sha> --wait --atomic` |

Prérequis du déploiement : un premier déploiement complet a été fait avec `scripts/deploy-k8s.sh` (secrets, TLS, release `bdcc`). Jenkins ne fait ensuite que **mettre à jour les images**, avec retour arrière automatique en cas d'échec (`--atomic`).

Le job multibranch `bdcc-bank` est créé par JCasC (`infra/terraform/templates/jenkins-casc.yaml.tftpl`) et interroge le dépôt toutes les 5 minutes. Le dépôt étant public, le clonage ne demande aucun identifiant.

## 6. Sécurité : points d'attention

- Le compte `jenkins` est dans le groupe `docker`, donc équivalent root sur cette VM dédiée. La VM n'a pas d'IP publique et ne contient aucun secret durable.
- Le pipeline exécute le code des branches du dépôt : **ne pas** activer la construction de pull requests de forks, qui permettrait à un tiers d'exécuter du code sur Jenkins (le job n'utilise qu'une source Git simple, sans PR).
- Interface en HTTP sur `localhost` via le tunnel Bastion : le trafic reste chiffré par SSH.
- Les versions de Jenkins, plugins et paquets sont celles des dépôts officiels au moment du démarrage ; Helm est vérifié par somme SHA-256. Les plugins ne sont pas épinglés : épingler pour un usage prolongé.

## 7. Dépannage

| Symptôme | Cause probable | Action |
|---|---|---|
| `Plan` refuse `jenkins_shape` | différent de `node_shape` | aligner les deux |
| Jenkins ne répond pas sur 8080 | installation en cours ou en échec | `sudo tail -f /var/log/bdcc-jenkins-bootstrap.log`, `systemctl status jenkins` |
| Job `bdcc-bank` absent | plugins `job-dsl`/`configuration-as-code` non installés | `journalctl -u jenkins`, relancer `systemctl restart jenkins` |
| `oci secrets ... NotAuthorizedOrNotFound` | dynamic group ou politique absents, secret non créé | vérifier `jenkins_dg_name`, lancer `scripts/create-secrets.sh` |
| `docker login` refusé | jeton ou nom d'utilisateur OCIR erroné | recréer `ocir-auth-token` et `ocir-username` dans Vault |
| `Droits Kubernetes insuffisants` | RBAC non créé | commande du §4 |
| `exec format error` dans les pods | architecture différente entre Jenkins et nœuds | aligner `jenkins_shape` et `node_shape` |

## 8. Retour d'expérience : déploiement réel sur OKE

Six builds de `main` ont été nécessaires pour aller du premier essai au déploiement. Chaque échec a eu une cause identifiée et corrigée.

![Vue des étapes du pipeline sur six builds](screenshots/15-jenkins-stage-view.png)

| Build | Résultat | Cause et correction |
|---|---|---|
| #1 | échec à l'étape Docker Compose | `docker-compose.oci.yml` : un message d'erreur non guillemeté contenait `ex: ` et cassait l'analyse YAML. Message reformulé. |
| #2 | succès (sans déploiement) | tests, validations et publication des 7 images dans OCIR, tag = sha du commit |
| #3 | échec au déploiement | « Droits Kubernetes insuffisants » : Jenkins est authentifié par IAM, mais Kubernetes RBAC ne lui accordait rien. Création d'un `rolebinding` (rôle `admin`, namespace `bdcc`) avec l'identité affichée par le script. |
| #4 | échec au déploiement (délai de 15 min, retour arrière échoué) | `Insufficient cpu` : le pool de nœuds avait été ramené à **1 nœud** par un *Apply* dont la variable `node_count` valait 1. Pool rétabli à 3 nœuds. |
| #5 | **succès, déploiement** | `helm upgrade --atomic` : révision 9, tous les pods `Running` |
| #6 | succès (sans déploiement) | build déclenché par le commit suivant |

![Journal du déploiement : révision Helm 9 et pods Running](screenshots/16-jenkins-deploiement-helm.png)

![Trois nœuds Ready après la remise à l'échelle du pool](screenshots/17-oke-noeuds-ready-apres-remise-a-echelle.png)

**Enseignements**
- Le contrôle d'accès Kubernetes est distinct d'IAM : prévoir le *rolebinding* dès l'activation.
- Une variable de stack oubliée (`node_count`) peut réduire silencieusement le cluster : relire le *Plan* ligne par ligne avant chaque *Apply*.
- Le fournisseur OCI renvoie `bastion_type` en majuscules ; l'écrire en minuscules force un remplacement du Bastion à chaque *Apply* (corrigé dans `bastion.tf`).
- Le mot de passe administrateur généré au premier démarrage était tracé dans le journal de démarrage : la trace est désormais désactivée autour des secrets et le journal est lisible par root seulement.
- La liste d'adresses du Bastion doit suivre l'adresse publique de l'opérateur (`admin_cidr`) : une adresse qui change ferme la connexion juste après l'authentification.

Schémas : le HLD, le LLD 1 (réseau), le LLD 2 (Kubernetes) et le LLD 6 (chaîne CI/CD) montrent l'instance Jenkins ([docs/hld.drawio](hld.drawio), [docs/lld.drawio](lld.drawio) ; exports dans [diagrams/](diagrams/)).

