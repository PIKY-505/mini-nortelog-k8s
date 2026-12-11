CLUSTER   := mini-nortelog
NAMESPACE := mini-nortelog
ENV_FILE  ?= .env
# Servicios publicados en el Ingress: http://<host>.nortelog.localhost:8080
HOSTS     := web envios adminer
PORT      := 8080
# Imágenes con versión fija, para importarlas al clúster con make images
IMAGES    := nginx:1.29.3-alpine traefik/whoami:v1.11.0 postgres:17.7-alpine adminer:5.4.1

.DEFAULT_GOAL := help
.PHONY: help cluster secret deploy test images stop start destroy

help: ## Muestra los objetivos disponibles
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  make %-8s %s\n", $$1, $$2}'

cluster: ## Crea el clúster desde k3d/cluster.yaml
	k3d cluster create --config k3d/cluster.yaml

secret: ## Crea el Secret de PostgreSQL a partir de .env
	@test -f $(ENV_FILE) || { echo "Falta $(ENV_FILE). Ejecuta: cp .env.example .env"; exit 1; }
	kubectl apply -f k8s/namespace.yaml
	kubectl -n $(NAMESPACE) create secret generic postgres-secret \
	  --from-env-file=$(ENV_FILE) --dry-run=client -o yaml \
	  | kubectl label --local -f - -o yaml app=postgres part-of=mini-nortelog \
	  | kubectl apply -f -

deploy: ## Despliega todo con kustomize y espera a que esté listo
	kubectl apply -k k8s
	@for d in $$(kubectl -n $(NAMESPACE) get deploy -o name); do \
	  kubectl -n $(NAMESPACE) rollout status $$d --timeout=180s || exit 1; \
	done

test: ## Comprueba que las URLs responden
	@test -n "$(HOSTS)" || echo "Todavía no hay servicios publicados."
	@for h in $(HOSTS); do \
	  url="http://$$h.nortelog.localhost:$(PORT)/"; \
	  code=$$(curl -sS -o /dev/null -w '%{http_code}' --retry 20 --retry-delay 3 \
	    --retry-all-errors --fail "$$url") || { echo "FALLA $$url"; exit 1; }; \
	  echo "OK    $$url ($$code)"; \
	done

images: ## Descarga las imágenes y las importa al clúster
	for i in $(IMAGES); do docker pull --quiet $$i || exit 1; done
	k3d image import --cluster $(CLUSTER) $(IMAGES)

stop: ## Para el clúster sin borrarlo (libera memoria en WSL)
	k3d cluster stop $(CLUSTER)

start: ## Arranca el clúster parado
	k3d cluster start $(CLUSTER)

destroy: ## Borra el clúster
	k3d cluster delete $(CLUSTER)
