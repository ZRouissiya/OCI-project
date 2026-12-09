#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/infra/bdcc-bank-stack.zip"
cd "$ROOT"
PY="$(command -v python3 || command -v python)"
"$PY" - "$OUT" <<'PY'
import os, sys, zipfile
out = sys.argv[1]
excluded_dirs = {".terraform"}
excluded_files = {"terraform.tfvars", ".terraform.lock.hcl"}
paths = ["docker-compose.oci.yml", "keycloak/realm-export.json"]
for base, dirs, files in os.walk("infra/terraform"):
    dirs[:] = [d for d in dirs if d not in excluded_dirs]
    for f in files:
        if f in excluded_files or ".tfstate" in f:
            continue
        paths.append(os.path.join(base, f).replace(os.sep, "/"))
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for p in sorted(paths):
        z.write(p, p)
print("Stack :", out)
for p in sorted(paths):
    print("  ", p)
PY
