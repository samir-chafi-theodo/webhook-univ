#!/usr/bin/env bash
# Cluster kind local du TP : 1 control plane, 2 workers, NetworkPolicy,
# metrics-server, Gatekeeper et images du CTF.
set -euo pipefail
source "$(dirname "$0")/lib.sh"
cd "$ROOT"

need docker kind kubectl helm go openssl jq
docker info >/dev/null 2>&1 || die "Docker ne répond pas (docker info)"
KIND_MINOR=$(kind version | sed -E 's/^kind v0\.([0-9]+).*/\1/')
[[ $KIND_MINOR =~ ^[0-9]+$ && $KIND_MINOR -ge 33 ]] || die "kind ≥ 0.33 requis pour les nœuds Kubernetes 1.36 ($(kind version)) : lancez mise install"

if kind get clusters 2>/dev/null | grep -qx "$CLUSTER_NAME"; then
  info "cluster kind $CLUSTER_NAME déjà présent"
  kubectl config use-context "kind-$CLUSTER_NAME" >/dev/null
else
  info "création du cluster kind $CLUSTER_NAME (quelques minutes)"
  kind create cluster --name "$CLUSTER_NAME" --config scripts/kind-config.yaml
fi
kubectl wait --for=condition=Ready nodes --all --timeout=180s

info "pré-chargement des images et des modules Go"
# Images tirées une fois par le poste puis chargées dans les nœuds : moins de
# pulls sur la connexion partagée de la salle.
kind_load mirror.gcr.io/library/busybox:1.37 \
  registry.k8s.io/networking/kube-network-policies:v1.1.3 \
  registry.k8s.io/metrics-server/metrics-server:v0.9.1 \
  mirror.gcr.io/openpolicyagent/gatekeeper:v3.24.0 \
  mirror.gcr.io/openpolicyagent/gatekeeper-crds:v3.24.0
(cd webhook-src >/dev/null && go mod download)

info "NetworkPolicy : kube-network-policies"
kubectl apply -f scripts/addons/kube-network-policies.yaml >/dev/null
if ! kubectl -n kube-system rollout status ds/kube-network-policies --timeout=90s; then
  die "kube-network-policies ne démarre pas (module noyau nfnetlink_queue absent ?) : kubectl -n kube-system logs ds/kube-network-policies"
fi

info "metrics-server"
kubectl apply -f scripts/addons/metrics-server.yaml >/dev/null

info "OPA Gatekeeper 3.24.0"
helm upgrade --install gatekeeper gatekeeper \
  --repo https://open-policy-agent.github.io/gatekeeper/charts --version 3.24.0 \
  --namespace gatekeeper-system --create-namespace --wait --timeout 5m \
  --set replicas=1 --set auditInterval=15 \
  --set image.repository=mirror.gcr.io/openpolicyagent/gatekeeper \
  --set image.crdRepository=mirror.gcr.io/openpolicyagent/gatekeeper-crds \
  --set postInstall.labelNamespace.image.repository=mirror.gcr.io/openpolicyagent/gatekeeper-crds \
  --set postInstall.probeWebhook.enabled=false \
  --set 'controllerManager.exemptNamespaces={kube-system,gatekeeper-system,webhook-system,build-lab,ingress-system,ctf-observer,ctf-legacy,ctf-webhook,payments-legacy}' >/dev/null
kubectl apply -f scripts/addons/gatekeeper-template.yaml >/dev/null
for _ in $(seq 60); do
  kubectl get crd k8srequiredlabels.constraints.gatekeeper.sh >/dev/null 2>&1 && break
  sleep 2
done

info "image ctf-engine:local"
docker build -q --target engine -t ctf-engine:local .ctf >/dev/null
kind_load ctf-engine:local

kubectl create namespace build-lab --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl create namespace webhook-system --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl -n kube-system rollout status deploy/metrics-server --timeout=120s >/dev/null || true

kubectl get nodes -o wide
info "cluster prêt. Partie 1 : ouvrez webhook-src/main.go (voir README.md)."
