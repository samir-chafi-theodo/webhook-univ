#!/usr/bin/env bash
# Suivi continu des SLO de ctf et de payments-legacy (Ctrl-C pour quitter).
set -uo pipefail
source "$(dirname "$0")/lib.sh"
need kubectl jq
while true; do
  S=$(validator_get /api/status 2>&1) || { printf '\r%s validator injoignable   ' "$(date +%T)"; sleep 2; continue; }
  clear
  jq -r --arg now "$(date +%T)" '
    def pct: (. * 1000 | round / 10 | tostring) + " %";
    "\($now)  score \(.total)/100" + (if .flag then "  FLAG DÉBLOQUÉ" else "" end),
    "",
    "  ctf  admission (fenêtre)       \(.components[0].value | pct)  sur \(.admission_samples) sondes",
    "  payments-legacy /health 1 min  \(.payments_availability_1m | pct)",
    "  payments-legacy /health 10 min \(.payments_availability_10m | pct)",
    "  incidents payments-legacy      \(.blast_radius_incidents_total)" + (if .quiet_seconds_remaining > 0 then "   (encore \(.quiet_seconds_remaining)s sans incident)" else "" end),
    "",
    (.components[] | "  \(.points)/\(.max)  \(.name)"),
    (if .last_admission_error then "\n  dernier refus : \(.last_admission_error)" else empty end)' <<<"$S"
  sleep 2
done
