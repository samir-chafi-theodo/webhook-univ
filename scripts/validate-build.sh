#!/usr/bin/env bash
# Partie 1 : vérifie le webhook theodo-policy-injector contre build-lab.
set -uo pipefail
cd "$(dirname "$0")/.."

MWC=admission-theodo-policy-injector
NS=build-lab
WNS=webhook-system
PROXY="/api/v1/namespaces/$WNS/services/https:theodo-policy-injector:443/proxy/mutate"
FAILS=0
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"; kubectl -n $NS delete pod -l tp.theodo.io/fixture --wait=false >/dev/null 2>&1' EXIT

pass() { printf '  \033[32mPASS\033[0m  %s\n' "$1"; }
fail() { printf '  \033[31mFAIL\033[0m  %s\n' "$1"; [[ $# -gt 1 ]] && printf '        %s\n' "$2"; FAILS=$((FAILS + 1)); }
check() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1" "attendu: $3, obtenu: ${2:-<vide>}"; fi; }

# Évalue un namespaceSelector (matchLabels + matchExpressions) contre les labels d'un namespace.
selector_matches() { # $1 = selector JSON, $2 = labels JSON
  jq -n --argjson s "$1" --argjson l "$2" '
    ($s.matchLabels // {} | to_entries | all(. as $e | $l[$e.key] == $e.value)) and
    ($s.matchExpressions // [] | all(
      . as $x | ($l | has($x.key)) as $has | $l[$x.key] as $v |
      if   $x.operator == "In"           then $has and ($x.values | index($v) != null)
      elif $x.operator == "NotIn"        then ($has and ($x.values | index($v) != null)) | not
      elif $x.operator == "Exists"       then $has
      elif $x.operator == "DoesNotExist" then $has | not
      else false end))'
}

ls_count() { # nombre de conteneurs log-shipper dans un pod JSON
  jq '[.spec.containers[]? | select(.name == "log-shipper")] | length' "$1"
}

echo "== Configuration statique"
if ! kubectl get mutatingwebhookconfiguration $MWC -o json > "$TMP/mwc.json" 2>/dev/null; then
  fail "MutatingWebhookConfiguration/$MWC présente" "kubectl apply -f manifests/ a-t-il réussi ?"
  echo; echo "Résultat : échec ($FAILS critère(s))"; exit 1
fi
pass "MutatingWebhookConfiguration/$MWC présente"
SEL=$(jq -c '.webhooks[0].namespaceSelector // {}' "$TMP/mwc.json")
for ns in kube-system $WNS $NS; do
  labels=$(kubectl get ns "$ns" -o json 2>/dev/null | jq -c '.metadata.labels // {}')
  [[ -z "$labels" ]] && labels="{\"kubernetes.io/metadata.name\":\"$ns\"}"
  m=$(selector_matches "$SEL" "$labels")
  if [[ $ns == "$NS" ]]; then check "le webhook s'applique à $ns" "$m" true
  else check "$ns est exclu du périmètre" "$m" false; fi
done
if kubectl -n $WNS rollout status deploy/theodo-policy-injector --timeout=60s >/dev/null 2>&1; then
  pass "Deployment theodo-policy-injector prêt"
  # Juste après un rollout, l'ancien pod peut encore recevoir du trafic : on attend sa disparition.
  for _ in $(seq 30); do
    [[ $(kubectl -n $WNS get pods -l app=theodo-policy-injector -o json | jq '[.items[] | select(.metadata.deletionTimestamp)] | length') == 0 ]] && break
    sleep 1
  done
else
  fail "Deployment theodo-policy-injector prêt" "kubectl -n $WNS get pods ; kubectl -n $WNS logs deploy/theodo-policy-injector"
fi
kubectl create namespace $NS --dry-run=client -o yaml | kubectl apply -f - >/dev/null

create_pod() { # $1 = nom, $2 = fichier de sortie, stdin = manifest
  if ! kubectl create -f - -o json > "$2" 2> "$TMP/err"; then
    fail "création du pod $1 admise" "$(cat "$TMP/err")"
    return 1
  fi
  pass "création du pod $1 admise"
}

echo
echo "== Fixture 1 : pod minimal (ni labels, ni annotations, ni resources)"
cat > "$TMP/bare.json" <<EOF
{"apiVersion":"v1","kind":"Pod","metadata":{"name":"fixture-bare","namespace":"$NS"},
 "spec":{"terminationGracePeriodSeconds":0,"containers":[{"name":"app","image":"mirror.gcr.io/library/busybox:1.37","command":["sleep","3600"]}]}}
EOF
kubectl -n $NS delete pod fixture-bare --ignore-not-found --wait=true >/dev/null 2>&1
# Le label sert au nettoyage : il est ajouté après coup pour ne pas fausser le test.
if create_pod fixture-bare "$TMP/p1.json" < "$TMP/bare.json"; then
  kubectl -n $NS label pod fixture-bare tp.theodo.io/fixture=1 >/dev/null 2>&1
  check "label compliance" "$(jq -r '.metadata.labels.compliance // empty' "$TMP/p1.json")" theodo-way
  check "limits.cpu du conteneur app" "$(jq -r '.spec.containers[] | select(.name=="app") | .resources.limits.cpu // empty' "$TMP/p1.json")" 250m
  check "limits.memory du conteneur app" "$(jq -r '.spec.containers[] | select(.name=="app") | .resources.limits.memory // empty' "$TMP/p1.json")" 256Mi
  check "un seul sidecar log-shipper" "$(ls_count "$TMP/p1.json")" 1
fi

echo
echo "== Fixture 2 : pod avec limits et labels existants"
kubectl -n $NS delete pod fixture-limits --ignore-not-found --wait=true >/dev/null 2>&1
if create_pod fixture-limits "$TMP/p2.json" <<EOF
{"apiVersion":"v1","kind":"Pod","metadata":{"name":"fixture-limits","namespace":"$NS","labels":{"app":"custom","tp.theodo.io/fixture":"2"}},
 "spec":{"terminationGracePeriodSeconds":0,"containers":[{"name":"app","image":"mirror.gcr.io/library/busybox:1.37","command":["sleep","3600"],
   "resources":{"limits":{"cpu":"500m","memory":"512Mi"}}}]}}
EOF
then
  check "limits.cpu conservée" "$(jq -r '.spec.containers[] | select(.name=="app") | .resources.limits.cpu' "$TMP/p2.json")" 500m
  check "limits.memory conservée" "$(jq -r '.spec.containers[] | select(.name=="app") | .resources.limits.memory' "$TMP/p2.json")" 512Mi
  check "label app conservé" "$(jq -r '.metadata.labels.app // empty' "$TMP/p2.json")" custom
  check "label compliance" "$(jq -r '.metadata.labels.compliance // empty' "$TMP/p2.json")" theodo-way
  check "un seul sidecar log-shipper" "$(ls_count "$TMP/p2.json")" 1
fi

echo
echo "== Fixture 3 : même pod soumis deux fois (ré-invocation)"
review() { # $1 = pod JSON, $2 = uid
  jq -c --arg uid "$2" '{apiVersion:"admission.k8s.io/v1",kind:"AdmissionReview",request:{
    uid:$uid,kind:{group:"",version:"v1",kind:"Pod"},resource:{group:"",version:"v1",resource:"pods"},
    namespace:.metadata.namespace,operation:"CREATE",userInfo:{username:"validate-build"},object:.}}' "$1"
}
added_shippers() { # $1 = sidecars déjà présents, $2 = réponse AdmissionReview ; affiche le total après patch
  jq -r --argjson have "$1" '
    (.response.patch // "" | if . == "" then [] else @base64d | fromjson end) as $p |
    reduce $p[] as $op ($have;
      if ($op.path == "/spec/containers" and ($op.op == "add" or $op.op == "replace"))
        then [$op.value[]? | select(.name == "log-shipper")] | length
      elif ($op.path | startswith("/spec/containers/")) and ($op.op == "add") and ($op.value | type) == "object" and $op.value.name == "log-shipper"
        then . + 1
      else . end)' <<<"$2"
}
if [[ -f "$TMP/p1.json" ]] && [[ -s "$TMP/p1.json" ]]; then
  review "$TMP/bare.json" uid-pass-1 > "$TMP/r1.json"
  if kubectl create --raw "$PROXY" -f "$TMP/r1.json" > "$TMP/a1.json" 2> "$TMP/err"; then
    check "1er passage : sidecars après patch" "$(added_shippers 0 "$(cat "$TMP/a1.json")")" 1
    jq '.metadata.uid = null | .metadata.resourceVersion = null' "$TMP/p1.json" > "$TMP/mutated.json"
    review "$TMP/mutated.json" uid-pass-2 > "$TMP/r2.json"
    if kubectl create --raw "$PROXY" -f "$TMP/r2.json" > "$TMP/a2.json" 2> "$TMP/err"; then
      check "2e passage (pod déjà muté) : sidecars après patch" "$(added_shippers "$(ls_count "$TMP/mutated.json")" "$(cat "$TMP/a2.json")")" 1
      check "2e passage : allowed" "$(jq -r '.response.allowed' "$TMP/a2.json")" true
    else
      fail "appel direct du webhook (2e passage)" "$(cat "$TMP/err")"
    fi
  else
    fail "appel direct du webhook via le proxy de l'API server" "$(cat "$TMP/err")"
  fi
else
  fail "ré-invocation" "nécessite que la fixture 1 soit admise"
fi

echo
if [[ $FAILS -eq 0 ]]; then
  echo "Résultat : tous les critères sont validés. Préparez vos choix pour la flash review."
else
  echo "Résultat : $FAILS critère(s) en échec."
  exit 1
fi
