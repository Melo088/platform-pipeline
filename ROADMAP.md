# Roadmap: from local demo to production grade

Ordered roughly by value-per-effort. Each item names what changes, why
it matters, and where to start.

## 1. Remote Terraform state

Local state means one laptop owns the infrastructure. Move to an S3
bucket with native state locking (`use_lockfile`, Terraform ≥1.10) or
Terraform Cloud. ~Ten lines in `terraform/versions.tf`, plus a
one-time `terraform init -migrate-state`. Do this before anything else
— everything later assumes shared state.

## 2. Real cluster + real registry

Replace `kind_cluster` with an EKS module (`terraform-aws-modules/eks`)
and the registry container with ECR. Kill the containerd `hosts.toml`
wiring and the `kind` docker network tricks — IAM handles registry
auth, and VPC networking replaces the shared docker network. The
`deploy/` manifests move unchanged; NodePort services become ClusterIP
behind an ALB ingress. Budget note: this is the step where the project
stops being free.

## 3. Secrets manager instead of env vars and .env files

Today: demo credentials in `ci/.env` (gitignored) and a Slack URL in an
env var. Production: External Secrets Operator pulling from AWS Secrets
Manager or Vault, so pods reference `ExternalSecret` CRs that live in
git while values live in the manager. Jenkins credentials move to the
same place via its credentials-provider plugins. The `.gitleaks.toml`
allowlist shrinks to nothing — which is the real success criterion.

## 4. Policy as code

Two layers:
- **Admission**: Kyverno or OPA Gatekeeper in-cluster — require
  resource limits, non-root containers, signed images; block `latest`
  tags. Policies live in git and deploy via ArgoCD like everything else.
- **Pipeline**: `terraform plan` gets a Checkov/OPA check in CI, so
  "someone opened the registry to 0.0.0.0/0" fails a build instead of
  being discovered in an audit.

## 5. Multi-environment promotion

One overlay per environment (`deploy/overlays/{dev,staging,prod}`
via kustomize) and one ArgoCD Application per environment. The pipeline
auto-bumps dev; promotion to staging/prod is a pull request that copies
the image tag between overlays — humans review a one-line diff, git
history *is* the promotion log. Add ApplicationSets when environments
multiply.

## 6. Progressive delivery (replaces the timeout health gate)

Swap Deployments for Argo Rollouts with a canary strategy and an
`AnalysisTemplate` that queries Prometheus (error rate, p95) during
rollout. Today's verify stage waits and smoke-tests; Rollouts shifts
traffic 10% → 50% → 100% and aborts on live metrics automatically.
The `git revert` fallback stays as the outer safety net.

## 7. Supply-chain hardening

Sign images with cosign in the push stage; attach the Syft SBOM as an
attestation instead of a Jenkins artifact; verify signatures at
admission (ties into #4). Pin all base images and GitHub-hosted actions
by digest.

## 8. CI plane hygiene

SonarQube to PostgreSQL (the embedded H2 store is evaluation-only and
loses history on upgrade); Jenkins agents as ephemeral pods (Kubernetes
plugin) instead of socket-mounted DooD — removing root-equivalent
docker-socket access from the controller is the single biggest security
win available; HTTPS everywhere via a real ingress + cert-manager.

## 9. Observability depth

Ship logs (Loki) and traces (Tempo + OpenTelemetry SDK in the services)
next to metrics; add SLO burn-rate alerts (multiwindow, multi-burn-rate
per the SRE workbook) so paging is symptom-based instead of
cause-based; wire Alertmanager to PagerDuty with Slack as the
low-urgency channel.
