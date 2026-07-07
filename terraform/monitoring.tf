# kube-prometheus-stack: Prometheus Operator + Prometheus + Alertmanager +
# Grafana + node-exporter + kube-state-metrics, one chart.
resource "helm_release" "kube_prometheus_stack" {
  name       = "kps"
  repository = "https://prometheus-community.github.io/helm-charts"
  chart      = "kube-prometheus-stack"
  version    = var.kube_prometheus_stack_version != "" ? var.kube_prometheus_stack_version : null
  namespace  = kubernetes_namespace.monitoring.metadata[0].name
  timeout    = 900

  values = [
    templatefile("${path.module}/values/kube-prometheus-stack.yaml.tpl", {
      slack_configured  = local.slack_configured
      slack_webhook_url = var.slack_webhook_url
    })
  ]

  depends_on = [null_resource.registry_wiring]
}

# The "Deployment Health" dashboard, provisioned as code: the Grafana sidecar
# watches for ConfigMaps labelled grafana_dashboard=1 and imports them.
resource "kubernetes_config_map" "deployment_health_dashboard" {
  metadata {
    name      = "dashboard-deployment-health"
    namespace = kubernetes_namespace.monitoring.metadata[0].name
    labels = {
      grafana_dashboard = "1"
    }
  }

  data = {
    "deployment-health.json" = file("${path.module}/../observability/dashboards/deployment-health.json")
  }
}
