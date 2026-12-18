#!/usr/bin/env bash
# Partie 2 : redéploie le webhook (le vôtre, ou la référence avec --reference)
# dans le cluster partagé ctf, puis bascule à vendredi 16 h 59.
set -euo pipefail
source "$(dirname "$0")/lib.sh"
cd "$ROOT"

REFERENCE=${REF:-0}
for a in "$@"; do
  case "$a" in
    --reference) REFERENCE=1 ;;
    *) die "option inconnue : $a (seule --reference est acceptée)" ;;
  esac
done
need docker kubectl openssl jq
kubectl get ns >/dev/null || die "cluster injoignable (make bootstrap ?)"

engine() { docker run --rm ctf-engine:local "$@"; }

info "image ctf-engine"
docker build -q --target engine -t ctf-engine:local .ctf >/dev/null
ENGINE=$(publish_image ctf-engine:local)
PULL=$(pull_policy)

if [[ $REFERENCE == 1 ]]; then
  info "webhook : référence des formateurs"
  docker build -q --target reference -t theodo-policy-injector:reference .ctf >/dev/null
  IMAGE=$(publish_image theodo-policy-injector:reference)
  FP=Ignore RP=IfNeeded TIMEOUT=5
else
  info "webhook : le vôtre (theodo-policy-injector:dev, choix de la Partie 1)"
  docker image inspect theodo-policy-injector:dev >/dev/null 2>&1 \
    || die "image theodo-policy-injector:dev introuvable : make build, ou make chaos-inject REF=1"
  MWC=$(kubectl get mutatingwebhookconfiguration admission-theodo-policy-injector -o json 2>/dev/null) \
    || die "MutatingWebhookConfiguration de la Partie 1 absente : make deploy-build, ou make chaos-inject REF=1"
  FP=$(jq -r '.webhooks[0].failurePolicy // "Fail"' <<<"$MWC")
  RP=$(jq -r '.webhooks[0].reinvocationPolicy // "Never"' <<<"$MWC")
  TIMEOUT=$(jq -r '.webhooks[0].timeoutSeconds // 10' <<<"$MWC")
  IMAGE=$(publish_image theodo-policy-injector:dev)
fi
echo "    failurePolicy=$FP reinvocationPolicy=$RP timeoutSeconds=$TIMEOUT image=$IMAGE"

info "certificats du webhook dans ctf-webhook"
./scripts/gen-certs.sh --namespace ctf-webhook --out certs/ctf --no-manifest >/dev/null
CA_B64=$(base64 < certs/ctf/ca.crt | tr -d '\n')

COMMON=(Engine="$ENGINE" EnginePullPolicy="$PULL" Image="$IMAGE" PullPolicy="$PULL"
  FailurePolicy="$FP" ReinvocationPolicy="$RP" TimeoutSeconds="$TIMEOUT" CABundle="$CA_B64")

info "admission : le webhook sert désormais le namespace ctf"
engine render webhook "${COMMON[@]}" | kubectl apply -f - >/dev/null

info "cluster partagé : ctf, payments-legacy, shared-ingress"
engine render base "${COMMON[@]}" | kubectl apply -f - >/dev/null
for d in ctf-webhook/theodo-policy-injector ctf-webhook/theodo-policy-injector-ha \
         payments-legacy/payments-legacy ingress-system/shared-ingress ctf-legacy/legacy-security-webhook; do
  kubectl -n "${d%/*}" rollout status "deploy/${d#*/}" --timeout=120s >/dev/null \
    || echo "    attention : deploy/${d#*/} n'est pas prêt dans ${d%/*}"
done

info "vendredi, 16 h 47..."
engine render chaos "${COMMON[@]}" | kubectl apply -f - >/dev/null
kubectl -n ctf-observer rollout status deploy/ctf-validator --timeout=120s >/dev/null

if git rev-parse --git-dir >/dev/null 2>&1; then
  engine git-history | git fast-import --force --quiet
  echo "    historique d'infra disponible : git log prod-infra -p"
fi

cat <<'EOF'

────────────────────────────────────────────────────────────────────
[P1] 🔥 16:59 — canal #incidents

AlertManager: DeploymentAdmissionFailureRate > 80% sur namespace ctf depuis 12 min
AlertManager: PodDisruptionBudget "payments-legacy" en dessous du minAvailable

Contexte : le cluster ctf est partagé avec l'équipe Payments (namespace
payments-legacy, en gel de déploiement ce jour, SLA 99.9% sur leur
endpoint /health). Le lead SRE qui maintenait theodo-policy-injector
(mutating + validating webhooks de compliance) est en congé. Vous reprenez
l'astreinte. Vous avez accès au cluster, à son historique Git
(git log fourni), et à 3 jetons d'escalade (make escalate) si vous
êtes vraiment bloqués.

Objectif : rétablir les déploiements dans ctf sans dégrader
payments-legacy, en respectant les policies de compliance normalement
appliquées par les webhooks.
────────────────────────────────────────────────────────────────────
  Point de départ : kubectl -n ctf get deploy
  make dashboard   make watch-slo   make validate   make escalate
EOF
