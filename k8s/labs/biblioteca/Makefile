# Biblioteca municipal de Villanorte: Kustomize con base y variantes.
# Uso: make deploy ENTORNO=produccion
ENTORNO ?= desarrollo

ifeq ($(ENTORNO),desarrollo)
NS := biblioteca-dev
else ifeq ($(ENTORNO),produccion)
NS := biblioteca-prod
else
$(error ENTORNO debe ser desarrollo o produccion)
endif

OVERLAY  := overlays/$(ENTORNO)
TIMEOUT  := 120s
TEST_IMG := curlimages/curl:8.11.1

.DEFAULT_GOAL := help
.PHONY: help ver validar deploy test estado borrar todo

help: ## Muestra esta ayuda
	@echo "Uso: make <objetivo> [ENTORNO=desarrollo|produccion]  (ahora: $(ENTORNO))"
	@grep -E '^[a-z]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  make %-8s %s\n", $$1, $$2}'

ver: ## Muestra el YAML final de la variante, sin aplicarlo
	@kubectl kustomize $(OVERLAY)

validar: ## Comprueba que las dos variantes se generan sin errores
	@for e in desarrollo produccion; do \
	  kubectl kustomize overlays/$$e > /dev/null || { echo "FALLO en overlays/$$e"; exit 1; }; \
	  echo "OK overlays/$$e"; \
	done

deploy: ## Aplica la variante y espera a que los Deployments estén listos
	kubectl apply -k $(OVERLAY)
	kubectl -n $(NS) rollout status deployment/web --timeout=$(TIMEOUT)
	kubectl -n $(NS) rollout status deployment/catalogo --timeout=$(TIMEOUT)

test: ## Desde un Pod temporal, comprueba web y catalogo por nombre de Service
	@kubectl -n $(NS) run test-$$$$ --rm -i --restart=Never --quiet --image=$(TEST_IMG) --command -- \
	  sh -c 'sleep 1; curl -fsS -o /dev/null http://web && echo "web: OK" && printf "catalogo: " && curl -fsS http://catalogo'

estado: ## Muestra Deployments y Services de la aplicación en todos los namespaces
	kubectl get deployments,services -A -l part-of=biblioteca

borrar: ## Borra la variante indicada (incluido su namespace)
	kubectl delete -k $(OVERLAY) --ignore-not-found

todo: validar deploy test ## Ejecuta validar, deploy y test
