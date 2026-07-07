variable "cluster_name" {
  description = "Name of the kind cluster (also prefixes the node container names)."
  type        = string
  default     = "platform-pipeline"
}

variable "kind_node_image" {
  description = "Pinned kindest/node image for reproducible clusters."
  type        = string
  default     = "kindest/node:v1.33.1"
}

variable "registry_host_port" {
  description = "Host port the local registry is published on (docker push localhost:<port>/...)."
  type        = number
  default     = 5001
}

variable "gitea_ip" {
  description = "Static IP for the Gitea container on the kind docker network. In-cluster consumers (ArgoCD) reach Gitea by this IP because docker's embedded DNS is not visible from pods."
  type        = string
  default     = "172.30.200.10"
}

variable "slack_webhook_url" {
  description = "Slack incoming-webhook URL for Alertmanager. Leave as the placeholder to disable Slack routing (alerts still visible in the Alertmanager UI)."
  type        = string
  default     = "https://hooks.slack.com/services/CHANGE/ME/PLACEHOLDER"
  sensitive   = true
}

variable "enable_argocd" {
  description = "Install ArgoCD and the GitOps Application (Milestone 2)."
  type        = bool
  default     = true
}

variable "kube_prometheus_stack_version" {
  description = "kube-prometheus-stack chart version; empty string = latest."
  type        = string
  default     = ""
}

variable "argocd_chart_version" {
  description = "argo-cd chart version; empty string = latest."
  type        = string
  default     = ""
}

locals {
  # The placeholder counts as "not configured": Alertmanager routes to a
  # blackhole receiver instead, so everything degrades gracefully.
  slack_configured = !strcontains(var.slack_webhook_url, "CHANGE/ME")
  gitea_repo_url   = "http://${var.gitea_ip}:3000/platform/platform-pipeline.git"
}
