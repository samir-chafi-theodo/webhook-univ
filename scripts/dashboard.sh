#!/usr/bin/env bash
# Résumé terminal puis port-forward du dashboard sur http://localhost:8080.
set -euo pipefail
source "$(dirname "$0")/lib.sh"
need kubectl jq
PORT=${PORT:-8080}
validator_get /api/status | jq -r '"Score \(.total)/100 — " + ([.components[] | "\(.name) \(.points)/\(.max)"] | join(", "))' \
  || die "validator injoignable (make chaos-inject a-t-il été lancé ?)"
echo "Dashboard : http://localhost:$PORT  (Ctrl-C pour arrêter)"
exec kubectl -n ctf-observer port-forward svc/ctf-validator "$PORT:8080"
