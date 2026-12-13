#!/bin/bash
# Prepare Elasticsearch : politique ILM, gabarit d'index, roles et utilisateurs. Idempotent (PUT).
# Execute par un initContainer de Kibana (Kubernetes) ou par le service es-setup (docker compose).
# Sans ELASTIC_PASSWORD, la securite est consideree comme desactivee (compose local) : pas d'utilisateurs.
set -euo pipefail

ES="${ES_URL:-http://elasticsearch:9200}"
RETENTION_DAYS="${RETENTION_DAYS:-7}"
AUTH=()
if [ -n "${ELASTIC_PASSWORD:-}" ]; then
  AUTH=(-u "elastic:${ELASTIC_PASSWORD}")
fi

call() {
  curl -fsS "${AUTH[@]}" -H 'Content-Type: application/json' -X "$1" "$ES$2" -d "$3" > /dev/null
  echo "ok $1 $2"
}

until curl -fs "${AUTH[@]}" "$ES/_cluster/health?wait_for_status=yellow&timeout=5s" > /dev/null; do
  echo "attente d'Elasticsearch..."
  sleep 5
done

call PUT /_ilm/policy/bdcc-logs "{\"policy\":{\"phases\":{\"hot\":{\"actions\":{}},\"delete\":{\"min_age\":\"${RETENTION_DAYS}d\",\"actions\":{\"delete\":{}}}}}}"

# Chaines en keyword (agregations Grafana), message et stack trace en texte.
call PUT /_index_template/bdcc-logs '{
  "index_patterns": ["bdcc-logs-*"],
  "priority": 200,
  "template": {
    "settings": {
      "number_of_shards": 1,
      "number_of_replicas": 0,
      "index.lifecycle.name": "bdcc-logs"
    },
    "mappings": {
      "dynamic_templates": [
        { "strings_as_keywords": { "match_mapping_type": "string", "mapping": { "type": "keyword", "ignore_above": 2048 } } }
      ],
      "properties": {
        "@timestamp": { "type": "date" },
        "message": { "type": "text" },
        "error": { "properties": { "stack_trace": { "type": "text" }, "message": { "type": "text" } } }
      }
    }
  }
}'

if [ -n "${ELASTIC_PASSWORD:-}" ]; then
  : "${KIBANA_PASSWORD:?}" "${FILEBEAT_PASSWORD:?}" "${GRAFANA_READER_PASSWORD:?}"
  call PUT /_security/role/bdcc_logs_writer '{"cluster":["monitor"],"indices":[{"names":["bdcc-logs-*"],"privileges":["auto_configure","create_index","create","index","write"]}]}'
  call PUT /_security/role/bdcc_logs_reader '{"indices":[{"names":["bdcc-logs-*"],"privileges":["read","view_index_metadata"]}]}'
  call PUT /_security/user/filebeat_writer "{\"password\":\"${FILEBEAT_PASSWORD}\",\"roles\":[\"bdcc_logs_writer\"]}"
  call PUT /_security/user/grafana_reader "{\"password\":\"${GRAFANA_READER_PASSWORD}\",\"roles\":[\"bdcc_logs_reader\"]}"
  call POST /_security/user/kibana_system/_password "{\"password\":\"${KIBANA_PASSWORD}\"}"
fi
echo "Elasticsearch pret."
