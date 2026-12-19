# Data mesh on S3: demo scenario.
#   make demo                         everything, end to end, on LocalStack
#   make demo TARGET=aws AWS_PROFILE=<profile> AWS_ACCOUNT_ID=<id> AWS_REGION=<region>
#                                     the same on a real AWS account (see doc/07-aws.md)
#   make destroy [TARGET=aws ...]     tear everything down
#   make help                         list targets
#
# TARGET=localstack (default) or TARGET=aws
# PLATFORM_PROFILE=localstack (community: no access points, no Glue/Athena)
#                  localstack-pro | aws
# On AWS, Terraform asks before each apply/destroy; AUTO_APPROVE=1 skips that.

SHELL := /bin/bash
.ONESHELL:
.SHELLFLAGS := -eu -o pipefail -c

TARGET           ?= localstack
ENV              ?= dev
DOMAINS          ?= $(notdir $(wildcard domains/*))
TERRAFORM        ?= terraform
CONFTEST         ?= conftest
PYTHON           ?= $(if $(wildcard .venv/bin/python),.venv/bin/python,python3)
BUILD            := .build
AUTO_APPROVE     ?=

ifeq ($(TARGET),localstack)
  PLATFORM_PROFILE ?= localstack
  export AWS_ACCESS_KEY_ID     ?= test
  export AWS_SECRET_ACCESS_KEY ?= test
  export AWS_REGION            ?= us-east-1
  export AWS_ENDPOINT_URL      ?= http://localhost:4566
  export TF_VAR_aws_endpoint   := $(AWS_ENDPOINT_URL)
  STATE_BUCKET     := $(ENV)-platform-tfstate
  APPROVE          := -input=false -auto-approve
  ROLE              =
else ifeq ($(TARGET),aws)
  PLATFORM_PROFILE ?= aws
  export AWS_REGION            ?= $(AWS_DEFAULT_REGION)
  export AWS_ACCOUNT_ID
  export TF_VAR_aws_account_id := $(AWS_ACCOUNT_ID)
  # Account regional namespace: same suffix as the Terraform stacks.
  STATE_BUCKET     := $(ENV)-platform-tfstate-$(AWS_ACCOUNT_ID)-$(AWS_REGION)-an
  # Without AUTO_APPROVE, Terraform shows the plan and waits for "yes".
  APPROVE          := $(if $(AUTO_APPROVE),-input=false -auto-approve)
  # Jobs and queries run with the domain's IAM role, not the caller's.
  ROLE              = DATA_MESH_ROLE=$(1)
else
  $(error TARGET must be localstack or aws)
endif

export AWS_DEFAULT_REGION         := $(AWS_REGION)
export DATA_MESH_PLATFORM_PROFILE := $(PLATFORM_PROFILE)
export TF_VAR_environment         := $(ENV)
export TF_VAR_platform_profile    := $(PLATFORM_PROFILE)
export TF_VAR_aws_region          := $(AWS_REGION)
export TF_IN_AUTOMATION           := 1

BACKEND_CONFIG := $(CURDIR)/platform/bootstrap/backend.$(TARGET).hcl
TF_INIT        := init -input=false -reconfigure -backend-config=$(BACKEND_CONFIG) \
                  -backend-config=bucket=$(STATE_BUCKET) -backend-config=region=$(AWS_REGION)
# The bootstrap stack keeps a local state, one file per target.
BOOTSTRAP_INIT := init -input=false -reconfigure -backend-config=path=terraform.$(TARGET).tfstate
WITH_CATALOG   := $(filter-out localstack,$(PLATFORM_PROFILE))

.SILENT: deploy-domains plans demo-violation destroy

.PHONY: help install up check bootstrap catalog deploy-domains demo-data query query-net \
        govern contracts products plans policy-test module-test fmt demo-violation demo \
        destroy down clean docs-diagrams

help: ## List targets
	@grep -hE '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}'

install: ## Create .venv with the Python dependencies
	python3 -m venv .venv
	.venv/bin/pip install -q -r requirements.txt

# ── Target environment ────────────────────────────────────────────────────
up: ## Start LocalStack
	docker compose up -d --wait

check: ## Show the account and Region the targets will change (TARGET=aws: stops on a mismatch)
ifeq ($(TARGET),aws)
	$(PYTHON) platform/tools/check_aws.py
else
	@echo "TARGET=localstack: $(AWS_ENDPOINT_URL), Region $(AWS_REGION), profile $(PLATFORM_PROFILE)"
endif

# ── Platform team ─────────────────────────────────────────────────────────
bootstrap: check ## Platform: Terraform state bucket and base IAM roles
	$(TERRAFORM) -chdir=platform/bootstrap $(BOOTSTRAP_INIT)
	$(TERRAFORM) -chdir=platform/bootstrap apply $(APPROVE)

catalog: check ## Platform: Glue database and Athena workgroup (skipped on LocalStack community)
ifeq ($(WITH_CATALOG),)
	@echo "PLATFORM_PROFILE=localstack: no Glue/Athena, consumers use the local catalog (DuckDB)."
else
	$(TERRAFORM) -chdir=platform/catalog $(TF_INIT)
	$(TERRAFORM) -chdir=platform/catalog apply $(APPROVE)
endif

module-test: ## Platform: unit tests of the data-product-bucket module (mocked AWS)
	$(TERRAFORM) -chdir=platform/modules/data-product-bucket init -input=false -backend=false
	$(TERRAFORM) -chdir=platform/modules/data-product-bucket test

# ── Domain teams ──────────────────────────────────────────────────────────
deploy-domains: check ## Domains: apply every domain's Terraform
	for d in $(DOMAINS); do
	  echo "── domain $$d"
	  $(TERRAFORM) -chdir=domains/$$d/terraform $(TF_INIT)
	  $(TERRAFORM) -chdir=domains/$$d/terraform apply $(APPROVE)
	done

demo-data: check ## Domains: run producer jobs (sales, then logistics, then finance), each with its producer role on AWS
	$(call ROLE,sales-data-producer) $(PYTHON) domains/sales/jobs/publish_orders.py
	$(call ROLE,logistics-data-producer) $(PYTHON) domains/logistics/jobs/publish_shipments.py
	$(call ROLE,finance-data-producer) $(PYTHON) domains/finance/jobs/publish_revenue.py

# ── Consumers ─────────────────────────────────────────────────────────────
query: check ## Consumer: does free shipping raise the average basket?
ifeq ($(WITH_CATALOG),)
	cd consumers/cross-domain-analytics && $(abspath $(PYTHON)) run_local.py athena_queries/free_shipping_impact.sql
else
	cd consumers/cross-domain-analytics && $(call ROLE,cross-domain-analytics-analyst) $(abspath $(PYTHON)) run_athena.py athena_queries/free_shipping_impact.sql $(ENV)
endif

query-net: check ## Consumer: did the offer pay for itself? (confidential finance data)
ifeq ($(WITH_CATALOG),)
	cd consumers/cross-domain-analytics && $(abspath $(PYTHON)) run_local.py athena_queries/free_shipping_net_effect.sql
else
	cd consumers/cross-domain-analytics && $(call ROLE,cross-domain-analytics-analyst) $(abspath $(PYTHON)) run_athena.py athena_queries/free_shipping_net_effect.sql $(ENV)
endif

# ── Federated governance (also run in CI) ─────────────────────────────────
govern: contracts products plans ## Governance: every check CI runs on a pull request

contracts: ## Governance: check contracts against the contract schema
	$(PYTHON) governance/tools/validate_contracts.py

products: ## Governance: check descriptors, contracts and subscriptions together
	$(CONFTEST) test --combine --all-namespaces --policy governance/policies \
	  domains/*/data-product.yaml domains/*/contracts/*.yaml \
	  domains/*/subscriptions/*.yaml consumers/*/subscriptions/*.yaml

plans: check ## Governance: plan each domain and check the plan against the policies
	mkdir -p $(BUILD)
	for d in $(DOMAINS); do
	  echo "── domain $$d"
	  $(TERRAFORM) -chdir=domains/$$d/terraform $(TF_INIT) >/dev/null
	  $(TERRAFORM) -chdir=domains/$$d/terraform plan -input=false -out=tfplan >/dev/null
	  $(TERRAFORM) -chdir=domains/$$d/terraform show -json tfplan > $(BUILD)/plan-$$d.json
	  $(CONFTEST) test --all-namespaces --policy governance/policies $(BUILD)/plan-$$d.json
	done

policy-test: ## Governance: unit tests of the Rego policies
	$(CONFTEST) verify --policy governance/policies

fmt: ## Check Terraform formatting
	$(TERRAFORM) fmt -check -recursive

demo-violation: ## Governance: a non-compliant "marketing" PR that CI rejects
	mkdir -p $(BUILD)
	R=examples/rogue-domain
	echo "── 1/2 Terraform plan of the rogue domain"
	$(TERRAFORM) -chdir=$$R/terraform init -input=false >/dev/null
	$(TERRAFORM) -chdir=$$R/terraform plan -input=false -out=tfplan >/dev/null
	$(TERRAFORM) -chdir=$$R/terraform show -json tfplan > $(BUILD)/plan-rogue.json
	$(CONFTEST) test --all-namespaces --policy governance/policies $(BUILD)/plan-rogue.json || true
	echo "── 2/2 Descriptor and subscription of the rogue domain"
	$(CONFTEST) test --combine --all-namespaces --policy governance/policies \
	  $$R/data-product.yaml $$R/subscriptions/*.yaml domains/*/data-product.yaml domains/*/contracts/*.yaml || true
	echo
	echo "Every failure above would block the pull request in CI."

# ── Documentation ─────────────────────────────────────────────────────────
docs-diagrams: ## Regenerate doc/images/*.png (AWS icons; needs Graphviz)
	python3 -m venv .build/docs-venv
	.build/docs-venv/bin/pip install -q -r doc/diagrams/requirements.txt
	.build/docs-venv/bin/python doc/diagrams/generate.py

# ── Scenario ──────────────────────────────────────────────────────────────
demo: $(if $(filter localstack,$(TARGET)),up) bootstrap catalog govern deploy-domains demo-data query query-net ## Whole scenario (LocalStack, or AWS with TARGET=aws)

# Buckets are versioned and hold data: each stack is first re-applied with
# force_destroy=true, then destroyed. Order: domains, catalog, bootstrap
# (which holds the other stacks' state).
destroy: check ## Tear down every stack of this TARGET (asks for confirmation on AWS)
	for d in $(DOMAINS); do
	  echo "── domain $$d"
	  $(TERRAFORM) -chdir=domains/$$d/terraform $(TF_INIT) >/dev/null
	  $(TERRAFORM) -chdir=domains/$$d/terraform apply $(APPROVE) -var force_destroy=true
	  $(TERRAFORM) -chdir=domains/$$d/terraform destroy $(APPROVE)
	done
	if [ -n "$(WITH_CATALOG)" ]; then
	  echo "── platform/catalog"
	  $(TERRAFORM) -chdir=platform/catalog $(TF_INIT) >/dev/null
	  $(TERRAFORM) -chdir=platform/catalog destroy $(APPROVE)
	fi
	echo "── platform/bootstrap"
	$(TERRAFORM) -chdir=platform/bootstrap $(BOOTSTRAP_INIT) >/dev/null
	$(TERRAFORM) -chdir=platform/bootstrap apply $(APPROVE) -var force_destroy=true
	$(TERRAFORM) -chdir=platform/bootstrap destroy $(APPROVE)

down: ## Stop LocalStack
	docker compose down

# Never deletes terraform.aws.tfstate: that state describes real resources.
clean: down ## Stop LocalStack and delete local state (LocalStack only)
	rm -rf .localstack $(BUILD)
	find . -name .terraform -type d -prune -exec rm -rf {} +
	find . \( -name 'terraform.tfstate*' -o -name 'terraform.localstack.tfstate*' \
	  -o -name tfplan -o -name .terraform.lock.hcl \) -delete
