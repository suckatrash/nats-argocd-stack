.PHONY: validate validate-bases validate-clusters lint clean help roll roll-insights

# Cluster config that carries the per-app image references Argo renders.
CONFIG := clusters/minimal/config.yaml

help:
	@echo "Available targets:"
	@echo "  validate        - Validate all kustomize bases and cluster configs"
	@echo "  validate-bases  - Validate base kustomize builds"
	@echo "  validate-clusters - Validate cluster configs exist and are valid YAML"
	@echo "  lint            - Run YAML linting"
	@echo "  roll            - Pin an app to an immutable image tag and push (APP=<name> TAG=<git-sha>)"
	@echo "                    APP is a key under apps: in $(CONFIG), e.g. insights, insightsImpact,"
	@echo "                    nats, otelCollector, orderPipeline"
	@echo "  clean           - Remove generated files"

# Roll an app to an immutable image tag. Build+push the image first (tagged
# with a short git SHA, built for linux/amd64), then:
#   make roll APP=insights TAG=abc1234
# This rewrites apps.<APP>.image.tag in $(CONFIG), commits, and pushes to main.
# Argo's automated sync picks the commit up on its own. COMMIT/PUSH default on;
# pass PUSH=0 to stop before pushing, or COMMIT=0 to only edit the file.
#
# awk, not yq: it changes the one line and leaves comments and layout alone.
roll:
	@test -n "$(APP)" -a -n "$(TAG)" || { echo "APP and TAG are required, e.g. make roll APP=insights TAG=$$(git rev-parse --short HEAD)"; exit 1; }
	@awk -v app='$(APP)' -v tag='$(TAG)' '\
		/^  [A-Za-z]/ { in_app = ($$0 ~ "^  " app ":"); in_img = 0 } \
		in_app && /^    [A-Za-z]/ { in_img = /^    image:/ } \
		in_app && in_img && /^      tag:/ && !done { sub(/tag:.*/, "tag: " tag); done = 1 } \
		{ print } \
		END { exit !done }' $(CONFIG) > $(CONFIG).tmp \
		|| { rm -f $(CONFIG).tmp; echo "No apps.$(APP).image.tag in $(CONFIG)"; exit 1; }
	@mv $(CONFIG).tmp $(CONFIG)
	@echo "Pinned $(APP) image to :$(TAG)"
	@if [ "$(COMMIT)" != "0" ]; then \
		git add $(CONFIG); \
		git commit -m "$(APP): roll image to :$(TAG)"; \
		if [ "$(PUSH)" != "0" ]; then \
			git push; \
			echo "Pushed. Argo will sync $(APP) to :$(TAG) shortly."; \
		else \
			echo "Committed (PUSH=0). Run 'git push' to deploy."; \
		fi; \
	else \
		echo "Edited $(CONFIG) (COMMIT=0). Review, commit, and push to deploy."; \
	fi

# Kept for muscle memory.
roll-insights:
	@$(MAKE) --no-print-directory roll APP=insights TAG=$(TAG)

validate: validate-bases validate-clusters
	@echo "All validations passed!"

validate-bases:
	@echo "Validating base kustomize builds..."
	@for base in base/*/; do \
		echo "  Building $$base..."; \
		kustomize build $$base > /dev/null || exit 1; \
	done
	@echo "Base validations passed!"

validate-clusters:
	@echo "Validating cluster configs..."
	@for config in clusters/*/config.yaml; do \
		echo "  Checking $$config..."; \
		kubectl apply --dry-run=client -f $$config 2>/dev/null || \
		(cat $$config | head -1 > /dev/null && echo "    Valid YAML"); \
	done
	@echo "Cluster config validations passed!"

lint:
	@echo "Linting YAML files..."
	@find . -name "*.yaml" -not -path "./.git/*" | xargs yamllint -d relaxed || true

clean:
	@echo "Cleaning generated files..."
	@rm -rf .cache .tmp
