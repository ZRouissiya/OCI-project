# Observabilité : journaux (ELK), métriques (Prometheus, Grafana) et traces

Cette partie complète le pilier « Efficacité opérationnelle » ([docs/04](04-well-architected.md)) : les journaux sont désormais structurés et corrélés par `traceId`, les métriques techniques et métier sont exposées à Prometheus, et deux piles optionnelles les rendent exploitables : **Elasticsearch + Kibana + Filebeat** et **Prometheus + Grafana**. OCI Monitoring, Notifications et OCI Logging restent en place (voir § 8).

## 1. Architecture

```mermaid
flowchart LR
    subgraph app["Namespace bdcc"]
        S["Services Java<br/>JSON ECS + /actuator/prometheus"]
        KC["Keycloak<br/>:9000/auth/metrics"]
    end
    FB["Filebeat<br/>DaemonSet"] -->|"index bdcc-logs-AAAA.MM.JJ"| ES[("Elasticsearch<br/>1 nœud, ILM 7 j")]
    S -. "stdout (JSON)" .-> FB
    ES --> KIB["Kibana"]
    P[("Prometheus<br/>TSDB 7 j")] -->|scrape 15 s| S
    P -->|scrape| KC
    P -->|cAdvisor via API server| N["Nœuds OKE"]
    P --> KSM["kube-state-metrics"]
    P --> G["Grafana"]
    ES --> G
    OCI["OCI Logging / Monitoring"] -. "inchangés" .- S
```

Aucune de ces interfaces n'est exposée par le Load Balancer : l'accès se fait par `kubectl port-forward` (§ 4).

## 2. Ce que fait le code

| Sujet | Mise en œuvre |
|---|---|
| **Journaux JSON** | Format ECS natif de Spring Boot 3.5 (`LOGGING_STRUCTURED_FORMAT_CONSOLE=ecs`), sans dépendance supplémentaire. Activé par la valeur Helm `logFormat` (défaut `ecs`) et par `docker-compose.observability.yml`. Les services restent en texte hors de ces deux cas. |
| **Corrélation** | `micrometer-tracing-bridge-brave` : `traceId` et `spanId` dans chaque ligne. Propagation passerelle → services (HTTP), transaction → account (intercepteur Feign, `TracePropagationConfig`) et Kafka (`observation-enabled`). |
| **Clés métier dans les journaux** | `transactionId`, `paymentReference` et `idempotencyKey` (MDC). Ils relient aussi ce que la trace ne relie pas : l'outbox publie plus tard, dans un autre thread, donc sous un autre `traceId` ; `transactionId` retrouve le paiement jusqu'à la notification. |
| **Métriques techniques** | `micrometer-registry-prometheus` dans les six services, étiquette `application`, histogrammes HTTP pour les percentiles agrégés entre réplicas. |
| **Métriques métier** | `bank_payments_total{status}` (completed, failed, compensated, reconciled_*), `bank_payments_pending`, `bank_payments_pending_oldest_age_seconds`, `bank_outbox_unsent`, `bank_outbox_oldest_age_seconds`, `bank_notifications_total{result}`. Les jauges lisent des valeurs rafraîchies toutes les 15 s en arrière-plan : un scrape ne fait jamais de requête SQL. |
| **Résilience** | `resilience4j_circuitbreaker_*` (déjà présent via `resilience4j-micrometer`) devient visible. |
| **Exposition** | `/actuator/prometheus` est ouvert comme `/actuator/health` (le gateway et nginx ne routent pas `/actuator`, donc rien n'est joignable depuis Internet). Le serveur Eureka n'expose plus `*` mais `health,info,prometheus`. |

## 3. Déploiement

### En local (docker compose)
```bash
docker compose -f docker-compose.yml -f docker-compose.observability.yml up -d --build
```
Kibana `http://localhost:5601`, Grafana `http://localhost:3000` (admin / `GRAFANA_ADMIN_PASSWORD`, `admin` par défaut), Prometheus `http://localhost:9090`, tous liés à `127.0.0.1` (ports modifiables : `KIBANA_PORT`, `GRAFANA_PORT`, `PROMETHEUS_PORT`). La sécurité Elasticsearch est désactivée en local. Dans Kibana, créer la vue de données `bdcc-logs-*` (champ temps `@timestamp`).

### Sur OKE
```bash
OBSERVABILITY=true OCIR_PREFIX=<ocir_prefix> PLATFORM=linux/amd64 ./scripts/build-push.sh <tag>   # copie aussi les 6 images tierces dans OCIR
OBSERVABILITY=true bash scripts/deploy-k8s.sh <tag>                                                 # Cloud Shell
```
Le script génère le secret `observability-secrets` (jamais affiché), déploie le chart avec `monitoring.enabled=true` et `logging.enabled=true`, attend les rollouts et crée la vue de données Kibana. **Garder `OBSERVABILITY=true` à chaque déploiement** : sans elle, `helm upgrade` revient aux valeurs par défaut et retire les deux piles (les volumes restent).

Le chart seul reste inchangé par défaut : `monitoring.enabled` et `logging.enabled` valent `false`.

### Dimensionnement (requests)

| Composant | CPU | Mémoire | Stockage |
|---|---|---|---|
| Elasticsearch (1 nœud, tas 1 Go) | 300 m | 2 Gi | 50 Gi (`oci-bv`) |
| Kibana | 200 m | 1 Gi | |
| Filebeat ×3 (DaemonSet) | 3 × 50 m | 3 × 192 Mi | |
| Prometheus | 100 m | 768 Mi | 50 Gi (`oci-bv`) |
| Grafana | 50 m | 256 Mi | |
| kube-state-metrics | 20 m | 64 Mi | |
| **Total ajouté** | **~820 m** | **~4,6 Gi** | **2 volumes de 50 Gi** |

La pile applicative demande déjà ~1,75 vCPU et ~6,5 Gi au repos (~2,65 vCPU en plus au maximum des HPA). Avec les nœuds par défaut (3 × E5, 1 OCPU = 2 vCPU), l'ensemble tient : environ 2,6 vCPU au repos, 3,5 au maximum des HPA, sur ~5,5 allouables. **Avec des nœuds A1 (1 vCPU par OCPU), il ne tient plus au maximum des HPA** : passer `node_ocpus` à 2. Les volumes de 50 Go sont facturés (hors Always Free). Le coût mensuel est à vérifier dans *Cost Analysis*.

## 4. Accès

```bash
kubectl -n bdcc port-forward svc/grafana 3000:3000        # utilisateur admin
kubectl -n bdcc port-forward svc/kibana 5601:5601         # utilisateur elastic
kubectl -n bdcc port-forward svc/prometheus 9090:9090
kubectl -n bdcc get secret observability-secrets -o jsonpath='{.data.grafana-admin-password}' | base64 -d
kubectl -n bdcc get secret observability-secrets -o jsonpath='{.data.elastic-password}' | base64 -d
```

## 5. Tableaux de bord et alertes

Dossier Grafana **BDCC Bank**, provisionné depuis `deploy/helm/bdcc-bank/dashboards/` (modifiables uniquement dans git) :

| Tableau de bord | Contenu |
|---|---|
| Services (HTTP et JVM) | requêtes/s, 4xx/5xx, latence p95/p99, tas, CPU, GC, pool HikariCP, retard Kafka |
| Paiements, saga et résilience | paiements par statut, PENDING et son âge, backlog de l'outbox, notifications, circuit breakers, événements Keycloak, refus 401/403/429 |
| Kubernetes | CPU/mémoire des nœuds et pods, réplicas des HPA (à superposer au test de charge), redémarrages, pods non prêts |
| Journaux (Elasticsearch) | volume par niveau et par service, erreurs récentes, recherche Lucene libre |

Les règles `files/alerts.yml` (service injoignable, 5xx > 5 %, paiement PENDING > 5 min, outbox bloquée, circuit breaker ouvert, retard Kafka, tas > 90 %, redémarrages, nœud saturé, HPA au maximum) sont évaluées par Prometheus et visibles dans son interface. **Il n'y a pas d'Alertmanager** : l'escalade (email) reste portée par OCI Monitoring → Notifications, pour ne pas avoir deux chaînes d'alerte.

## 6. Suivre un paiement de bout en bout

Dans Grafana → *Journaux* (champ « Recherche ») ou Kibana → Discover :

1. `idempotencyKey:"<clé>"` (visible dans les en-têtes de la requête du navigateur) donne la requête, son `traceId` et son `transactionId`.
2. `traceId:<id>` : passerelle, transaction-service et account-service pour cette requête.
3. `transactionId:<uuid>` : suit le paiement hors requête (réconciliation, publication de l'outbox, notification).
4. `paymentReference:<ref>` : opérations côté account-service (appliquée, rejouée, annulée).

## 7. Sécurité

- Elasticsearch : authentification activée, HTTP en clair **à l'intérieur du cluster** (pas de TLS). Quatre comptes : `elastic` (super-utilisateur, accès humain), `kibana_system`, `filebeat_writer` (écriture sur `bdcc-logs-*` seulement), `grafana_reader` (lecture seule). Mots de passe aléatoires de 40 caractères, dans un Secret Kubernetes.
- Ni Kibana, ni Grafana, ni Prometheus ne sont exposés : pas de `LoadBalancer`, pas de règle ajoutée au NSG.
- `/actuator/prometheus` est lisible sans jeton à l'intérieur du cluster, comme `/actuator/health`. Il ne contient aucune donnée de compte (compteurs et jauges). Sans NetworkPolicy, tout pod du cluster peut le lire.
- **Données dans les journaux** : la ligne « Événement reçu » de `notification-service` contient `accountId` et le montant. Les nouveaux journaux n'ajoutent que des identifiants (UUID, références). Pour la production, retirer le montant de cette ligne ou masquer les champs à l'ingestion, et limiter l'accès à Kibana.
- Filebeat tourne en root (lecture de `/var/log/pods`), en lecture seule et sans capacité Linux.

## 8. Choix et limites

- **ELK ou OCI Logging Analytics ?** Ce dépôt a retenu des services gérés partout où c'était possible ([docs/03](03-justification.md)). Un Elasticsearch à un nœud, géré par nos soins, va à l'inverse de cette logique : pas de haute disponibilité, mises à jour et rétention à notre charge. Il est livré ici comme pile portable et démontrable. En production sur OCI, **Logging Analytics** (même agent, mêmes journaux) est le choix cohérent. OCI Logging reste actif en parallèle ; il reçoit les mêmes lignes JSON, consultables en texte mais sans extraction de champs.
- **Prometheus** : déploiement simple (trois fichiers lisibles) plutôt que `kube-prometheus-stack`. En production : Prometheus Operator, Alertmanager, stockage distant.
- Elasticsearch : un nœud, zéro réplica, rétention 7 jours (`logging.retentionDays`), tas de 1 Go. Un volume bloc OCI est lié à un domaine de disponibilité : le pod ne peut pas migrer vers un autre AD (même limite que Kafka).
- Kafka n'expose pas de métriques de broker (il faudrait un exportateur JMX dans l'image). Le retard de consommation est visible côté client (`kafka_consumer_fetch_manager_records_lag_max`).
- Échantillonnage des traces à 100 % (`TRACING_SAMPLING`). Les traces ne sont pas exportées vers un collecteur (Tempo, OCI APM) : elles servent à la corrélation des journaux.
- Chaque réplique de `transaction-service` calcule les mêmes jauges (PENDING, outbox) : les tableaux de bord utilisent `max`, jamais `sum`.

## 9. État de validation

Vérifié : compilation et tests Maven des six services (dont `PaymentMetricsTest`) ; sortie JSON ECS (champs `traceId`, `spanId`, `transactionId`, `paymentReference`) ; noms des métriques sur `/actuator/prometheus` ; validité YAML/JSON de tous les fichiers ; `docker compose config` de la superposition.

**Non vérifié (aucun cluster ni daemon Docker disponibles lors du développement)** : rendu `helm template`/`helm lint` (exécutés par la CI), démarrage des pods, scrape réel, requêtes PromQL et Elasticsearch des tableaux de bord, propagation du `traceId` à travers Feign et Kafka, chemin de métriques Keycloak `/auth/metrics`. À contrôler au premier déploiement (*Status → Targets* dans Prometheus).
