# Local equivalents of every gate the pipeline runs, so a developer can fail
# fast before pushing. `make help` lists them.

SHELL := /usr/bin/env bash
.DEFAULT_GOAL := help

PYTHON ?= python3
IMAGE  ?= sanchari8/drydock
TAG    ?= local
PORT   ?= 5000

STAGING_NS    ?= drydock-staging
PRODUCTION_NS ?= drydock-prod
STAGING_HOST  ?= staging.drydock.local
PRODUCTION_HOST ?= drydock.local

.PHONY: help venv test lint validate audit scan sbom build run \
        cluster-up cluster-down hosts deploy deploy-prod destroy url logs clean

help: ## Show this help
	@grep -hE '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | sort | \
	  awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}'

venv: ## Create .venv and install the CI toolchain
	$(PYTHON) -m venv .venv
	. .venv/bin/activate && pip install --quiet -r requirements-dev.txt

## --------------------------------------------------------------- gates
test: venv ## Unit tests with the coverage gate
	. .venv/bin/activate && python -m pytest

lint: venv ## flake8 + yamllint + hadolint (whatever is installed locally)
	. .venv/bin/activate && flake8 app.py tests
	. .venv/bin/activate && yamllint -c .yamllint.yml k8s/ ansible/ .github/
	@command -v hadolint >/dev/null && hadolint Dockerfile jenkins/Dockerfile \
	  || echo "hadolint not installed; the pipeline runs it inside Jenkins"

validate: ## Validate the Kubernetes manifests against real API schemas
	@command -v kubeconform >/dev/null \
	  && kubeconform -strict -summary -ignore-missing-schemas k8s/ \
	  || echo "kubeconform not installed; the pipeline runs it inside Jenkins"

audit: venv ## Audit runtime dependencies for known vulnerabilities
	. .venv/bin/activate && pip-audit -r requirements.txt --progress-spinner off

## --------------------------------------------------------------- image
build: ## Build the image with this build's metadata
	docker build --build-arg APP_VERSION=$(TAG) -t $(IMAGE):$(TAG) .

scan: build ## Scan the image and write an SBOM
	trivy image --scanners vuln --severity HIGH,CRITICAL --ignore-unfixed $(IMAGE):$(TAG)
	mkdir -p build/reports
	trivy image --format cyclonedx --output build/reports/sbom.cdx.json $(IMAGE):$(TAG)

sbom: ## SBOM for the local image, written to build/reports/sbom.cdx.json
	mkdir -p build/reports
	trivy image --format cyclonedx --output build/reports/sbom.cdx.json $(IMAGE):$(TAG)

run: build ## Run the container on http://localhost:$(PORT)
	docker run --rm -p $(PORT):5000 -e APP_VERSION=$(TAG) -e ENVIRONMENT=local $(IMAGE):$(TAG)

## --------------------------------------------------------------- cluster
cluster-up: ## Create the k3d cluster and add the environment hosts
	k3d cluster create drydock --api-port 127.0.0.1:6445 --port "8081:80@loadbalancer"
	$(MAKE) hosts
	kubectl get nodes

cluster-down: ## Delete the k3d cluster
	k3d cluster delete drydock

hosts: ## Add the staging and production hostnames to /etc/hosts (needs sudo)
	@grep -q "$(STAGING_HOST)" /etc/hosts || \
	  echo "127.0.0.1 $(STAGING_HOST) $(PRODUCTION_HOST)" | sudo tee -a /etc/hosts
	@echo "http://$(STAGING_HOST):8081 and http://$(PRODUCTION_HOST):8081"

deploy: ## Terraform the staging namespace, then Ansible the manifests
	cd terraform && terraform init -input=false && \
	  terraform apply -auto-approve -var="namespace=$(STAGING_NS)"
	ansible-playbook ansible/deploy.yml -e image_tag=$(TAG) \
	  -e namespace=$(STAGING_NS) -e environment_name=staging -e ingress_host=$(STAGING_HOST)

deploy-prod: ## Same, into the production namespace
	cd terraform && terraform init -input=false && \
	  terraform apply -auto-approve -var="namespace=$(PRODUCTION_NS)"
	ansible-playbook ansible/deploy.yml -e image_tag=$(TAG) \
	  -e namespace=$(PRODUCTION_NS) -e environment_name=production -e ingress_host=$(PRODUCTION_HOST)

destroy: ## Remove both namespaces
	cd terraform && terraform destroy -auto-approve -var="namespace=$(STAGING_NS)"
	cd terraform && terraform destroy -auto-approve -var="namespace=$(PRODUCTION_NS)"

url: ## Print the environment URLs and the pods behind them
	@echo "staging    http://$(STAGING_HOST):8081"
	@echo "production http://$(PRODUCTION_HOST):8081"
	kubectl get pods -n $(STAGING_NS) -o wide

logs: ## Tail the staging app logs
	kubectl logs -n $(STAGING_NS) -l app=drydock --tail=50 -f

clean: ## Remove caches and build output
	rm -rf .pytest_cache __pycache__ .coverage build .venv
	find . -name '__pycache__' -type d -prune -exec rm -rf {} +
