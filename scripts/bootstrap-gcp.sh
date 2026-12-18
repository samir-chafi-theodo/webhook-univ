#!/usr/bin/env bash
# Repli GKE (Autopilot) : utilise le contexte kubectl courant.
set -euo pipefail
source "$(dirname "$0")/lib.sh"
cd "$ROOT"

need docker kubectl helm go openssl jq
CTX=$(kubectl config current-context 2>/dev/null || true)
[[ -n "$CTX" ]] || die "aucun contexte kubectl : gcloud container clusters get-credentials <cluster> --region <région>"
if [[ "$CTX" != gke_* ]]; then
  read -r -p "Le contexte courant ($CTX) n'est pas un cluster GKE. Continuer ? [y/N] " a
  [[ "$a" == [yYoO]* ]] || exit 1
fi
[[ -n "${GCP_IMAGE_REPO:-}" ]] || die "exportez GCP_IMAGE_REPO (ex. europe-west1-docker.pkg.dev/<projet>/<dépôt>) et lancez gcloud auth configure-docker"

info "OPA Gatekeeper 3.24.0"
helm upgrade --install gatekeeper gatekeeper \
  --repo https://open-policy-agent.github.io/gatekeeper/charts --version 3.24.0 \
  --namespace gatekeeper-system --create-namespace --wait --timeout 8m \
  --set replicas=1 --set auditInterval=15 \
  --set image.repository=mirror.gcr.io/openpolicyagent/gatekeeper \
  --set image.crdRepository=mirror.gcr.io/openpolicyagent/gatekeeper-crds \
  --set postInstall.labelNamespace.image.repository=mirror.gcr.io/openpolicyagent/gatekeeper-crds \
  --set postInstall.probeWebhook.enabled=false \
  --set 'controllerManager.exemptNamespaces={kube-system,gatekeeper-system,webhook-system,build-lab,ingress-system,ctf-observer,ctf-legacy,ctf-webhook,payments-legacy}' >/dev/null
kubectl apply -f scripts/addons/gatekeeper-template.yaml >/dev/null

info "image ctf-engine vers $GCP_IMAGE_REPO"
docker build -q --platform linux/amd64 --target engine -t ctf-engine:local .ctf >/dev/null
publish_image ctf-engine:local >/dev/null

kubectl create namespace build-lab --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl create namespace webhook-system --dry-run=client -o yaml | kubectl apply -f - >/dev/null
info "cluster prêt. Utilisez make build / deploy-build avec GCP_IMAGE_REPO exporté."
