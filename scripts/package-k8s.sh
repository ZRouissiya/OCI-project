#!/usr/bin/env bash
# Archive a televerser dans OCI Cloud Shell (aucun secret).
set -euo pipefail
cd "$(cd "$(dirname "$0")/.." && pwd)"
git archive --format=zip -o infra/bdcc-k8s.zip HEAD deploy scripts keycloak/realm-export.json frontend/nginx.conf
echo "Archive : infra/bdcc-k8s.zip"
