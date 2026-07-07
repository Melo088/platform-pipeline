# platform-pipeline

A complete, locally-runnable DevOps platform wrapped around a deliberately
trivial two-service Go app. The app is the excuse; the platform is the point:

- **CI** — Jenkins (fully configured as code: plugins.txt + JCasC + Job DSL)
  running build → unit tests → SonarQube quality gate → Gitleaks secret scan →
  image build → Syft SBOM → Trivy vulnerability gate → push
- **Registry** — a local `registry:2` container wired into the cluster via the
  standard kind local-registry pattern
- **IaC** — Terraform (local state) owns the docker network, registry, kind
  cluster, namespaces, and the ArgoCD + monitoring Helm releases
- **CD** — ArgoCD reconciling a `deploy/` kustomize folder from a local Gitea;
  Jenkins releases by committing an image-tag bump, and a post-deploy health
  gate **auto-reverts the release commit** if the new version never gets healthy
- **Observability** — kube-prometheus-stack with a provisioned "Deployment
  Health" Grafana dashboard, app ServiceMonitors, PrometheusRule alerts, and
  Alertmanager→Slack via an optional env var

**Zero cloud accounts or credentials required.** Everything runs on one
machine. See [ARCHITECTURE.md](ARCHITECTURE.md) for how it fits together and
what each piece maps to in a real cloud, and [ROADMAP.md](ROADMAP.md) for the
path to production grade.

## Prerequisites

docker (daemon running, socket accessible), docker compose v2, terraform,
kind, kubectl, helm, git, curl, jq. `make prereqs` checks all of them and
tells you what's missing. ~6 GB of free RAM is comfortable; SonarQube is the
hungriest tenant.

```bash
# Fedora one-time host prep
sudo systemctl enable --now docker
sudo usermod -aG docker $USER    # log out/in, or: sudo setfacl -m u:$USER:rw /var/run/docker.sock
```

## Quick start

```bash
# optional: export SLACK_WEBHOOK_URL=https://hooks.slack.com/services/... first
make up
```

That single target: checks prerequisites → generates `ci/.env` → `terraform
apply` (network, registry, kind cluster, monitoring, ArgoCD) → starts Gitea +
SonarQube → bootstraps both (users, repo, webhooks, analysis token) → starts
Jenkins → pushes bootstrap images → deploys the app. First run takes ~10
minutes, mostly image pulls.

| What | Where | Credentials |
|---|---|---|
| App (gateway) | http://localhost:30080 | — |
| Jenkins | http://localhost:8080 | admin / admin |
| Gitea | http://localhost:3000 | platform / platform-demo-1 |
| SonarQube | http://localhost:9000 | admin / SonarDemo-2026 |
| Grafana | http://localhost:30030 | admin / admin |
| Prometheus | http://localhost:30090 | — |
| Alertmanager | http://localhost:30093 | — |
| ArgoCD | http://localhost:30800 | admin / `kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' \| base64 -d` |

All demo credentials are intentional local fixtures (allowlisted in
`.gitleaks.toml`); ROADMAP item 3 replaces them with a real secrets manager.

## The demos

```bash
make demo    # drive traffic for 60s, watch the Grafana dashboard react
make chaos   # kill a quotes pod; prove zero-downtime recovery
make break   # ship a commit whose image fails health checks:
             #   CI passes → deploy → health gate trips → automatic git revert
make fix     # restore health, ship a normal release
make status  # compose ps + all cluster pods
make urls    # print the table above
```

The CI/CD loop itself: push any commit to `main` in Gitea (the repo is
`http://localhost:3000/platform/platform-pipeline`) and watch Jenkins take it
through every gate, push a sha-tagged image, commit the tag bump to `deploy/`,
and wait for ArgoCD to make it real — then verify it stayed healthy.

## Repository layout

```
app/            two Go services + shared middleware, one parameterized Dockerfile
ci/             docker compose for Jenkins/SonarQube/Gitea; Jenkins image, plugins, JCasC
terraform/      network, registry, kind cluster, namespaces, ArgoCD, kube-prometheus-stack
deploy/         GitOps source of truth: kustomize manifests, ServiceMonitors, alerts
observability/  Grafana dashboard JSON (provisioned via ConfigMap)
scripts/        prereqs, bootstrap (gitea/sonar), smoke test, chaos test
Jenkinsfile     the pipeline
Makefile        up / down / demo / chaos / break / fix / status / urls
```

## Teardown

```bash
make down    # compose down + terraform destroy (cluster, registry, network)
make clean   # down + delete named volumes (jenkins home, sonar data, caches)
```
