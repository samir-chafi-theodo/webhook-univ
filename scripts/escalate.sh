#!/usr/bin/env bash
# Jetons d'escalade : un indice ciblé par jeton, 3 au plus par équipe.
set -euo pipefail
source "$(dirname "$0")/lib.sh"
need kubectl jq
S=$(validator_get /api/escalate) || die "validator injoignable (make chaos-inject a-t-il été lancé ?)"
USED=$(jq -r .tokens_used <<<"$S")
if [[ $(jq '.hints | length' <<<"$S") -gt 0 ]]; then
  echo "Indices déjà débloqués :"
  jq -r '.hints | to_entries[] | "  \(.key + 1). \(.value)"' <<<"$S"
  echo
fi
if (( USED >= 3 )); then echo "Les 3 jetons sont consommés."; exit 0; fi
read -r -p "Consommer un jeton ($USED/3 utilisés) ? Cela pèse sur l'évaluation. [y/N] " a
[[ "$a" == [yYoO]* ]] || { echo "Aucun jeton consommé."; exit 0; }
BODY=$(mktemp); trap 'rm -f "$BODY"' EXIT; echo '{}' > "$BODY"
R=$(validator_post /api/escalate "$BODY")
if [[ -n $(jq -r '.hint // empty' <<<"$R") ]]; then
  printf '\nIndice (%s/3) :\n  %s\n' "$(jq -r .tokens_used <<<"$R")" "$(jq -r .hint <<<"$R")"
else
  jq -r '.message // .error' <<<"$R"
fi
