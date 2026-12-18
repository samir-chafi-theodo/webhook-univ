#!/usr/bin/env bash
# Snapshot instantané du score composite (+ pré-score de POSTMORTEM.md).
set -euo pipefail
source "$(dirname "$0")/lib.sh"
cd "$ROOT"
need kubectl jq

# Pré-score structurel : 2,5 points par section remplie (marqueur retiré, 25 mots ou plus).
SECTIONS=()
PM_SCORE=0
for n in 1 2 3 4; do
  body=$(awk -v n="$n" '/^## /{on = ($2 == n".")} on' POSTMORTEM.md 2>/dev/null | tail -n +2)
  if [[ -n "$body" ]] && ! grep -q 'À COMPLÉTER' <<<"$body"; then
    words=$(sed -e 's/<!--.*-->//g' <<<"$body" | wc -w | tr -d ' ')
    if (( words >= 25 )); then SECTIONS+=("$n"); PM_SCORE=$(awk -v s="$PM_SCORE" 'BEGIN{print s + 2.5}'); fi
  fi
done
BODY=$(mktemp)
trap 'rm -f "$BODY"' EXIT
jq -n --argjson s "$PM_SCORE" --arg sec "${SECTIONS[*]:-}" \
  '{postmortem_score: $s, sections_filled: ($sec | split(" ") | map(select(. != "") | tonumber))}' > "$BODY"

S=$(validator_post /api/validate "$BODY") || die "validator injoignable (make chaos-inject a-t-il été lancé ?)"

echo
jq -r '.components[] | "  \(.points|tostring|(" " * (2 - length)) + .) / \(.max)  \(.name)" + ((.detail // []) | map("\n          - " + .) | join(""))' <<<"$S"
echo
jq -r '"  Score composite : \(.total) / 100   (incidents payments-legacy : \(.blast_radius_incidents_total), jetons : \(.escalation_tokens_used)/\(.escalation_tokens_max))"' <<<"$S"
if FLAG=$(jq -er '.flag' <<<"$S"); then
  printf '\n  \033[32mFLAG : %s\033[0m\n\n' "$FLAG"
else
  jq -r '"  Flag verrouillé : " + ((.flag_blockers // []) | join(" ; "))' <<<"$S"
  echo
fi
