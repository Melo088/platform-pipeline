SHELL := /bin/bash
# -e: recipes are multi-line scripts (.ONESHELL); any failing line must fail
# the target instead of silently continuing.
.SHELLFLAGS := -ec
.ONESHELL:

COMPOSE      := docker compose -f ci/docker-compose.yml
CLUSTER      := platform-pipeline
KUBECONFIG_F := $(HOME)/.kube/config-$(CLUSTER)
export KUBECONFIG := $(KUBECONFIG_F)

.PHONY: up down clean prereqs env cache-volumes tf-apply kubeconfig ci-up deploy trigger demo status urls

## up: one command to bring the whole platform up from a clean machine
up: prereqs env tf-apply kubeconfig cache-volumes ci-up images deploy urls

prereqs:
	./scripts/prereqs.sh

## env: generate ci/.env (docker GID, demo creds, optional Slack webhook passthrough)
env:
	touch ci/.env
	grep -q '^DOCKER_GID=' ci/.env || echo "DOCKER_GID=$$(getent group docker | cut -d: -f3)" >> ci/.env
	grep -q '^GITEA_USER=' ci/.env || echo "GITEA_USER=platform" >> ci/.env
	grep -q '^GITEA_PASSWORD=' ci/.env || echo "GITEA_PASSWORD=platform-demo-1" >> ci/.env
	grep -q '^JENKINS_ADMIN_PASSWORD=' ci/.env || echo "JENKINS_ADMIN_PASSWORD=admin" >> ci/.env
	grep -q '^SONAR_ADMIN_PASSWORD=' ci/.env || echo "SONAR_ADMIN_PASSWORD=SonarDemo-2026" >> ci/.env
	if [ -n "$$SLACK_WEBHOOK_URL" ]; then \
		grep -v '^SLACK_WEBHOOK_URL=' ci/.env > ci/.env.tmp; mv ci/.env.tmp ci/.env; \
		echo "SLACK_WEBHOOK_URL=$$SLACK_WEBHOOK_URL" >> ci/.env; \
	fi

tf-apply:
	cd terraform
	terraform init -input=false
	$(if $(SLACK_WEBHOOK_URL),TF_VAR_slack_webhook_url=$(SLACK_WEBHOOK_URL)) terraform apply -input=false -auto-approve

## kubeconfig: internal kubeconfig for Jenkins (API server addressed via the kind docker network)
kubeconfig:
	mkdir -p ci/.kube
	kind get kubeconfig --internal --name $(CLUSTER) > ci/.kube/config

## cache-volumes: pre-create tool caches owned by uid 1000 (tool containers run non-root)
cache-volumes:
	for v in go_mod_cache go_build_cache trivy_cache; do docker volume create $$v >/dev/null; done
	docker run --rm -v go_mod_cache:/a -v go_build_cache:/b alpine:3 chown 1000:1000 /a /b

ci-up:
	$(COMPOSE) up -d --build gitea sonarqube
	set -a; source ci/.env; set +a; ./scripts/bootstrap-gitea.sh
	set -a; source ci/.env; set +a; ./scripts/bootstrap-sonar.sh
	$(COMPOSE) up -d --build jenkins
	@echo "Jenkins is starting at http://localhost:8080 (admin/admin unless changed in ci/.env)"

## images: bootstrap :dev images so the very first deploy has something to pull;
## every later deploy uses pipeline-built, sha-tagged images
images:
	docker build --build-arg SERVICE=gateway --build-arg VERSION=dev -t localhost:5001/platform/gateway:dev app/
	docker build --build-arg SERVICE=quotes  --build-arg VERSION=dev -t localhost:5001/platform/quotes:dev app/
	docker push localhost:5001/platform/gateway:dev
	docker push localhost:5001/platform/quotes:dev

## deploy: initial deploy of the app manifests (M2+: ArgoCD owns this; still safe, it's the same source)
deploy:
	kubectl apply -k deploy/

## trigger: poke Jenkins to poll Gitea right now instead of waiting for the webhook/poll
trigger:
	curl -fsS "http://localhost:8080/git/notifyCommit?url=http://gitea:3000/platform/platform-pipeline.git" || true
	@echo ""

## demo: drive traffic at the app so the Grafana panels light up
demo:
	@echo "Sending traffic to http://localhost:30080 for 60s — watch http://localhost:30030"
	for i in $$(seq 1 300); do \
		curl -fsS http://localhost:30080/api/quote >/dev/null || true; \
		curl -fsS http://localhost:30080/ >/dev/null || true; \
		sleep 0.2; \
	done

## break: commit a change that makes /healthz fail — CI passes, the deploy
## health gate trips, and the pipeline auto-reverts the release (rollback demo)
break:
	git pull -q --rebase http://platform:platform-demo-1@localhost:3000/platform/platform-pipeline.git main
	sed -i 's/^const healthy = true$$/const healthy = false/' app/cmd/gateway/main.go
	git add app/cmd/gateway/main.go
	git commit -m "demo: break gateway health check (expect auto-rollback)"
	git push http://platform:platform-demo-1@localhost:3000/platform/platform-pipeline.git HEAD:main
	$(MAKE) trigger

## fix: undo `make break`
fix:
	git pull -q --rebase http://platform:platform-demo-1@localhost:3000/platform/platform-pipeline.git main
	sed -i 's/^const healthy = false$$/const healthy = true/' app/cmd/gateway/main.go
	git add app/cmd/gateway/main.go
	git commit -m "demo: restore gateway health check"
	git push http://platform:platform-demo-1@localhost:3000/platform/platform-pipeline.git HEAD:main
	$(MAKE) trigger

## chaos: kill a pod, prove zero-downtime recovery
chaos:
	./scripts/chaos-test.sh

status:
	$(COMPOSE) ps
	kubectl get pods -A

urls:
	cd terraform && terraform output urls

down:
	$(COMPOSE) down
	cd terraform && terraform destroy -auto-approve

## clean: down + remove named volumes (full reset)
clean: down
	$(COMPOSE) down -v
	docker volume rm -f go_mod_cache go_build_cache trivy_cache 2>/dev/null || true
