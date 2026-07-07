output "urls" {
  description = "Where everything lives once `make up` finishes."
  value = {
    app_gateway  = "http://localhost:30080"
    grafana      = "http://localhost:30030 (admin/admin)"
    prometheus   = "http://localhost:30090"
    alertmanager = "http://localhost:30093"
    argocd       = var.enable_argocd ? "http://localhost:30800 (admin/<see make urls>)" : "disabled (enable_argocd=false)"
    jenkins      = "http://localhost:8080 (docker compose, not terraform)"
    gitea        = "http://localhost:3000 (docker compose, not terraform)"
    sonarqube    = "http://localhost:9000 (docker compose, not terraform)"
    registry     = "localhost:${var.registry_host_port} (push) / kind-registry:5000 (in-cluster)"
  }
}

output "gitea_repo_url_in_cluster" {
  description = "Repo URL ArgoCD uses (Gitea's static IP on the kind network)."
  value       = local.gitea_repo_url
}
