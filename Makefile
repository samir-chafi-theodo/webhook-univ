SHELL := /usr/bin/env bash
CLUSTER_NAME ?= webhook-tp
export CLUSTER_NAME

.PHONY: help bootstrap bootstrap-gcp certs build deploy-build validate-build chaos-inject \
        chaos-inject-reference validate watch-slo dashboard escalate clean

help: ## Liste des cibles
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  make %-24s %s\n", $$1, $$2}'

bootstrap: ## Cluster kind local (1 control plane, 2 workers) et outillage
	./scripts/bootstrap.sh

bootstrap-gcp: ## Repli GKE sur le contexte kubectl courant (GCP_IMAGE_REPO requis)
	./scripts/bootstrap-gcp.sh

certs: ## CA, certificat serveur, Secret TLS et caBundle
	./scripts/gen-certs.sh

build: ## Image theodo-policy-injector:dev chargée dans le cluster
	docker build $(DOCKER_BUILD_FLAGS) -t theodo-policy-injector:dev webhook-src
	@source scripts/lib.sh && publish_image theodo-policy-injector:dev >/dev/null

deploy-build: build ## Déploie le webhook dans webhook-system
	kubectl apply -f manifests/
	@source scripts/lib.sh && if ! is_kind; then \
	  kubectl -n webhook-system set image deploy/theodo-policy-injector webhook=$$GCP_IMAGE_REPO/theodo-policy-injector:dev; fi
	kubectl -n webhook-system rollout restart deploy/theodo-policy-injector
	kubectl -n webhook-system rollout status deploy/theodo-policy-injector --timeout=120s

validate-build: ## Vérifie les trois promesses dans build-lab
	./scripts/validate-build.sh

chaos-inject: ## Partie 2 (REF=1 pour déployer la référence)
	REF=$(REF) ./scripts/chaos-inject.sh

chaos-inject-reference: ## Partie 2 avec le webhook de référence
	./scripts/chaos-inject.sh --reference

validate: ## Score composite instantané
	./scripts/validate.sh

watch-slo: ## Suivi continu des SLO ctf et payments-legacy
	./scripts/watch-slo.sh

dashboard: ## Dashboard sur http://localhost:8080
	./scripts/dashboard.sh

escalate: ## Consomme un jeton d'escalade (3 au plus)
	./scripts/escalate.sh

clean: ## Supprime le cluster kind et les certificats
	kind delete cluster --name $(CLUSTER_NAME)
	rm -rf certs
