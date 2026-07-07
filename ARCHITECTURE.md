# Architecture

This document explains how the platform fits together, why each tool is
there, and — for every component — what it would look like to swap the
local stand-in for its cloud equivalent. Read it top to bottom once and
you should be able to explain, defend, and extend every part of this
system without help.

## The big picture

```mermaid
flowchart LR
    dev([You: git push])

    subgraph compose["Docker Compose — CI plane"]
        gitea[Gitea<br/>git server]
        jenkins[Jenkins<br/>JCasC + Job DSL]
        sonar[SonarQube]
    end

    subgraph host["Host docker daemon"]
        registry[(kind-registry<br/>localhost:5001)]
        tools[Tool containers:<br/>golang · scanner · gitleaks · trivy · syft]
    end

    subgraph kind["kind cluster (Terraform-managed)"]
        argocd[ArgoCD]
        subgraph demo["namespace: demo"]
            gw[gateway ×2]
            qs[quotes ×2]
        end
        subgraph mon["namespace: monitoring"]
            prom[Prometheus]
            graf[Grafana]
            am[Alertmanager]
        end
    end

    slack{{Slack webhook<br/>optional env var}}

    dev -->|push| gitea
    gitea -->|webhook: notifyCommit| jenkins
    jenkins -->|runs stages in| tools
    jenkins -->|quality gate| sonar
    jenkins -->|docker push| registry
    jenkins -->|release commit: new image tag| gitea
    argocd -->|pulls deploy/ every 30s| gitea
    argocd -->|applies manifests| demo
    registry -->|image pull| demo
    prom -->|scrapes /metrics| demo
    prom --> am
    am -.->|if configured| slack
    jenkins -.->|build result| slack
    graf --> prom
```

Two control planes, deliberately separated:

- **Terraform owns the platform**: the docker network, the registry, the
  kind cluster, namespaces, and the ArgoCD + monitoring Helm releases.
  These change rarely and belong to infrastructure code.
- **ArgoCD owns the application**: everything under `deploy/` in git.
  It reconciles continuously; nothing deploys the app imperatively.

Jenkins is the bridge: it turns a code commit into an image plus a
*manifest commit*, and the manifest commit is what actually deploys.

## Life of a change

1. You push to `main` in Gitea. A webhook pokes Jenkins' `notifyCommit`
   endpoint, which schedules an immediate SCM poll (with a cron poll as
   fallback — belt and braces).
2. Jenkins runs the Jenkinsfile: build and unit tests (in a `golang`
   container), SonarQube analysis and its quality gate (the gate result
   arrives via a SonarQube→Jenkins webhook), a Gitleaks secret scan of
   the checkout, image builds, a Syft SBOM (archived as a build
   artifact), a Trivy scan that fails the build on HIGH/CRITICAL fixable
   CVEs, and finally a push to `localhost:5001` — the local registry.
3. The release stage rewrites the two `newTag:` lines in
   `deploy/kustomization.yaml` to the new git-sha tag and pushes that as
   a `[skip ci]` commit. Jenkins never touches the cluster to deploy.
4. ArgoCD (polling every 30s) sees the new commit, kustomize-renders
   `deploy/`, and applies it. Kubernetes performs a rolling update; with
   2 replicas and `maxUnavailable: 0` effective, old pods keep serving.
5. The verify stage gates: ArgoCD must report `Synced + Healthy` **at
   the release commit's SHA**, and the app must answer real requests
   through the cluster's NodePort. If the gate times out — e.g. the new
   pods never pass readiness — Jenkins `git revert`s the release commit
   and pushes. ArgoCD then converges back to the previous image.
   **Rollback is just another git commit.**

## Tool by tool: why, how, and the cloud swap

### Jenkins (CI)

**Why.** The pipeline needs an engine that runs untrusted-ish build
steps, integrates with everything, and can be configured as code.
Jenkins is the industry workhorse; running it *fully from code*
(`plugins.txt` + JCasC yaml + Job DSL) is the part worth showing off —
`docker compose up` produces a working, job-seeded controller with
credentials, with zero setup-wizard clicking.

**How it's wired here.** The controller runs in compose with the host's
docker socket mounted ("Docker-outside-of-Docker"). Every heavy stage
runs in a tool container (`golang`, `sonar-scanner-cli`, `gitleaks`,
`trivy`, `syft`) started via that socket. Because the Jenkins workspace
lives in a named volume — a path that does not exist on the host — tool
containers join it with `--volumes-from $(hostname)` instead of a bind
mount. That one flag is the key to the whole pattern.

**Cloud swap.** GitHub Actions / GitLab CI / Jenkins-on-EKS with the
Kubernetes plugin (each stage becomes a pod instead of a socket-spawned
container — same idea, better isolation). The stage list transfers
almost verbatim; what disappears is the socket mount, which is also the
setup's biggest security liability (socket access ≈ root on the host).

### Gitea (git server)

**Why.** Purely a local stand-in: ArgoCD needs a *pullable git URL* and
Jenkins needs a *pushable remote*, and "a folder on disk" is neither.
Gitea provides real webhooks and a real API with zero external accounts.

**Cloud swap.** GitHub/GitLab/Bitbucket. Delete the compose service,
change two URLs (Jenkins job SCM, ArgoCD Application `repoURL`), swap
the webhook for a GitHub webhook or app, and use a deploy key or GitHub
App credential in ArgoCD instead of an anonymous public repo.

### Local registry (`registry:2` container)

**Why.** The pipeline must *push* somewhere and the cluster must *pull*
from somewhere; Docker Hub would need an account and rate-limit grace.
This is the documented kind local-registry pattern: the registry
container sits on the `kind` docker network; every node's containerd is
told (via `hosts.toml`) that `localhost:5001` resolves to
`kind-registry:5000`. So Jenkins pushes to `localhost:5001/...` and the
exact same image reference works inside cluster manifests.

**Cloud swap.** ECR/GAR/ACR: change the image prefix in the Jenkinsfile
and `deploy/kustomization.yaml`, add an auth step (`aws ecr
get-login-password | docker login`), and delete the registry container
and the containerd wiring from Terraform — cloud clusters authenticate
to their registry via IAM, which replaces the whole hosts.toml dance.

### Terraform (IaC, local state)

**Why.** Everything that is "platform" — network, registry container,
cluster, namespaces, Helm releases for ArgoCD and monitoring — is
declared, versioned, reviewable, and reproducible. One `terraform
apply` from an empty docker daemon to a monitored, GitOps-enabled
cluster is the demo.

**How it's wired here.** State is a local file (gitignored). Providers:
`kreuzwerker/docker` (network + registry), `tehcyx/kind` (cluster),
`hashicorp/kubernetes` + `helm` configured *from the cluster resource's
attributes*, so one apply can create the cluster and then install charts
into it. One honest wart: the ArgoCD `Application` CR is applied via a
`null_resource` + kubectl, because Helm validates `extraObjects` against
the API server before the chart's own CRDs register.

**Cloud swap.** Two independent moves. (1) *Remote state*: an S3 bucket
with native locking (or Terraform Cloud) — a five-line `backend`
block; suddenly two laptops can't corrupt each other's state. (2) *Real
cluster*: replace the `kind_cluster` resource with an EKS/GKE module;
the kubernetes/helm provider wiring, namespaces, and Helm releases
survive nearly unchanged. That's the payoff of keeping platform
resources in Terraform rather than shell scripts.

### kind (Kubernetes-in-Docker)

**Why.** A real, conformant Kubernetes — real API server, controllers,
CRDs, NodePorts — with sub-minute create/destroy and zero cost. Node
ports are published to `localhost` so every UI has a stable URL.

**Cloud swap.** EKS/GKE/AKS. What you gain: real load balancers
(`type: LoadBalancer` + an ingress controller instead of NodePorts),
real storage classes, IAM-integrated auth (kubeconfigs stop being
files you pass around), multiple real nodes. What you lose: free and
instant. The manifests in `deploy/` move as-is; the NodePort services
become ClusterIP behind an Ingress.

### ArgoCD (GitOps CD)

**Why.** The deployment model worth demonstrating: the cluster *pulls*
its desired state from git instead of CI *pushing* kubectl commands.
Consequences: the manifest repo is an audit log, drift self-heals
(`selfHeal: true` reverts manual kubectl edits), cluster credentials
never leave the cluster, and rollback = revert a commit.

**How it's wired here.** Installed by Terraform via Helm; one
`Application` watches `deploy/` on `main` in Gitea. Pods can't resolve
docker-network DNS names, so the repo URL uses Gitea's static IP on the
kind network (`172.30.200.10`) — the one place the local setup shows
its seams.

**Cloud swap.** Same ArgoCD, unchanged — that's the point of GitOps.
Only the repo URL and its credential change. At scale you'd add
ApplicationSets (many apps/clusters), the app-of-apps pattern, and Argo
Rollouts for canary analysis (see ROADMAP).

### SonarQube · Trivy · Gitleaks · Syft (the gates)

**Why each exists.** Four different questions about the same commit:
- *SonarQube*: is the code maintainable and bug-free enough? (quality
  gate on new-code metrics; the build waits for the webhook verdict)
- *Gitleaks*: did anyone commit a secret? (scans the checkout; the
  intentional demo credentials are allowlisted in `.gitleaks.toml` —
  read that file, it's a policy document)
- *Trivy*: does the built image ship known-exploitable CVEs? (fails on
  fixable HIGH/CRITICAL; the distroless base keeps this quiet)
- *Syft*: what exactly is in the artifact? (SPDX SBOM archived per
  build — provenance you can hand to a security team)

**Cloud swap.** SonarCloud (drop the container, add a token), Trivy is
identical everywhere (or ECR's built-in scanning), Gitleaks likewise,
SBOMs get pushed to a registry as attestations (cosign) instead of build
artifacts.

### kube-prometheus-stack (Prometheus, Grafana, Alertmanager)

**Why.** The operator pattern, as one Helm release: Prometheus finds
scrape targets through `ServiceMonitor` CRs and alert definitions
through `PrometheusRule` CRs — so the *app's* repo declares its own
monitoring and alerting in `deploy/`, and they deploy through GitOps
like everything else. The services expose Prometheus client metrics;
the "Deployment Health" dashboard is provisioned from a ConfigMap
(Grafana sidecar), never hand-built in the UI.

**How alerting degrades.** Alertmanager's route goes to a Slack
receiver only if `SLACK_WEBHOOK_URL` is set at `terraform apply` time;
otherwise everything routes to a blackhole receiver and the alerts are
still visible in the Alertmanager UI. Same pattern in the Jenkinsfile's
post-build notification. Nothing breaks when the secret is absent.

**Cloud swap.** Managed Prometheus (AMP) + managed Grafana, or
Datadog/New Relic. The `ServiceMonitor`/`PrometheusRule` CRs and the
dashboard JSON survive an AMP move mostly intact; a SaaS APM replaces
them with agents and vendor config. Alertmanager→Slack becomes
Alertmanager→PagerDuty/Opsgenie with a receiver swap.

## The three tricks that make "local" work

Worth internalizing — these answer most "how does X reach Y?" questions:

1. **One shared docker network.** Terraform creates the `kind` network
   (fixed subnet) before the cluster; kind reuses it. Registry, Gitea,
   and Jenkins attach to it. Result: cluster nodes pull from
   `kind-registry:5000`, Jenkins reaches the API server and NodePorts,
   ArgoCD reaches Gitea. No port-forward daisy chains.
2. **`--volumes-from` workspace sharing.** Jenkins-in-a-container can't
   bind-mount its workspace into tool containers (the path exists only
   inside its volume). Sharing the volume by container reference works
   with the host daemon; tool containers run as uid 1000 so the
   workspace stays writable by Jenkins.
3. **A static IP for Gitea.** Cluster pods use CoreDNS, which can't see
   docker's embedded DNS, so `http://gitea:3000` means nothing to
   ArgoCD's repo-server. Pinning Gitea to `172.30.200.10` on the kind
   network and using the IP in the Application's `repoURL` sidesteps a
   whole class of DNS bridging hacks.

## Why rollback is a git revert (and not `kubectl rollout undo`)

`rollout undo` mutates the cluster behind git's back: after it runs, git
says one thing and the cluster runs another, and ArgoCD's `selfHeal`
would immediately *re-deploy the broken image* to close the drift.
Reverting the release commit keeps git authoritative — the rollback has
an author, a timestamp, and a diff, and ArgoCD converges to it exactly
like any other deploy. The general rule: **in GitOps, every state change
must be a commit.** Argo Rollouts (ROADMAP) automates the same idea with
canary analysis instead of a timeout gate.
