# Shortcuts for the parts of this project that are not Jenkins.
# Run `make help` to list them.

SHELL := /usr/bin/env bash
.DEFAULT_GOAL := help

PYTHON ?= python3.12
IMAGE  ?= sanchari8/drydock
TAG    ?= local
PORT   ?= 5000

.PHONY: help test build run cluster-up cluster-down deploy destroy url logs clean

help: ## Show this help
	@grep -hE '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | sort | \
	  awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2}'

test: ## Run the test suite (same command the pipeline runs)
	docker run --rm -v "$(PWD)":/app -w /app python:3.12-slim \
	  sh -c "pip install --quiet -r requirements-dev.txt && python -m pytest -q"

build: ## Build the image locally
	docker build --build-arg APP_VERSION=$(TAG) -t $(IMAGE):$(TAG) .

run: build ## Build and run the container on $(PORT)
	docker run --rm -p $(PORT):5000 -e APP_VERSION=$(TAG) $(IMAGE):$(TAG)

cluster-up: ## Create the k3d cluster, mapping the app to localhost:8081
	k3d cluster create mycluster --api-port 127.0.0.1:6445 --port "8081:80@loadbalancer"
	kubectl get nodes

cluster-down: ## Delete the k3d cluster
	k3d cluster delete mycluster

deploy: ## Terraform the namespace, then Ansible the manifests
	cd terraform && terraform init -input=false && terraform apply -auto-approve
	ansible-playbook ansible/deploy.yml -e image_tag=$(TAG)

destroy: ## Remove the namespace Terraform created
	cd terraform && terraform destroy -auto-approve

url: ## Print the app URL and the pods behind it
	@echo "http://localhost:8081"
	kubectl get pods -n drydock -o wide

logs: ## Tail the app logs
	kubectl logs -n drydock -l app=drydock --tail=50 -f

clean: ## Remove local caches
	rm -rf .pytest_cache __pycache__ .coverage
	find . -name '__pycache__' -type d -prune -exec rm -rf {} +
