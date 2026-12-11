CLUSTER := mini-nortelog

.DEFAULT_GOAL := help
.PHONY: help cluster stop start destroy

help: ## Muestra los objetivos disponibles
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  make %-8s %s\n", $$1, $$2}'

cluster: ## Crea el clúster desde k3d/cluster.yaml
	k3d cluster create --config k3d/cluster.yaml

stop: ## Para el clúster sin borrarlo (libera memoria en WSL)
	k3d cluster stop $(CLUSTER)

start: ## Arranca el clúster parado
	k3d cluster start $(CLUSTER)

destroy: ## Borra el clúster
	k3d cluster delete $(CLUSTER)
