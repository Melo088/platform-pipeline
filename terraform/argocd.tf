# ArgoCD — the GitOps CD engine (Milestone 2, gated on var.enable_argocd).
# The Application CR rides along via the chart's extraObjects, so one apply
# yields a cluster that continuously reconciles the deploy/ folder in Gitea.
resource "helm_release" "argocd" {
  count = var.enable_argocd ? 1 : 0

  name       = "argocd"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argo-cd"
  version    = var.argocd_chart_version != "" ? var.argocd_chart_version : null
  namespace  = kubernetes_namespace.argocd[0].metadata[0].name
  timeout    = 600

  values = [file("${path.module}/values/argocd.yaml.tpl")]

  depends_on = [helm_release.kube_prometheus_stack]
}

# The Application CR can't ride in the chart's extraObjects: Helm validates it
# against the API server before the chart's own CRDs are registered. Applying
# it after the release avoids the ordering problem without a second provider.
locals {
  argocd_application = <<-YAML
    apiVersion: argoproj.io/v1alpha1
    kind: Application
    metadata:
      name: platform-app
      namespace: argocd
    spec:
      project: default
      source:
        repoURL: ${local.gitea_repo_url}
        targetRevision: main
        path: deploy
      destination:
        server: https://kubernetes.default.svc
        namespace: demo
      syncPolicy:
        automated:
          prune: true
          selfHeal: true
        retry:
          limit: 5
          backoff:
            duration: 10s
            factor: 2
            maxDuration: 2m
  YAML
}

resource "local_file" "argocd_application" {
  count = var.enable_argocd ? 1 : 0

  content         = local.argocd_application
  filename        = "${path.module}/.generated/argocd-application.yaml"
  file_permission = "0644"
}

resource "null_resource" "argocd_application" {
  count = var.enable_argocd ? 1 : 0

  triggers = {
    manifest = sha1(local.argocd_application)
    release  = helm_release.argocd[0].id
  }

  provisioner "local-exec" {
    command = "kubectl --kubeconfig '${kind_cluster.this.kubeconfig_path}' apply -f '${local_file.argocd_application[0].filename}'"
  }
}
