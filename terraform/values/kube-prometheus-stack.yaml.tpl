# Trimmed for a local kind cluster: short retention, no persistence, no
# control-plane component scraping (kind hides those endpoints anyway).
fullnameOverride: kps

kubeEtcd:
  enabled: false
kubeScheduler:
  enabled: false
kubeControllerManager:
  enabled: false
kubeProxy:
  enabled: false

defaultRules:
  disabled:
    # Noisy on single-node kind; the Watchdog + our own rules are what matter.
    CPUThrottlingHigh: true

prometheus:
  service:
    type: NodePort
    nodePort: 30090
  prometheusSpec:
    retention: 12h
    # Empty selectors = pick up every ServiceMonitor/PrometheusRule in the
    # cluster, including the app's GitOps-managed ones in the demo namespace.
    serviceMonitorSelectorNilUsesHelmValues: false
    podMonitorSelectorNilUsesHelmValues: false
    ruleSelectorNilUsesHelmValues: false
    resources:
      requests:
        cpu: 100m
        memory: 400Mi
      limits:
        memory: 1Gi

alertmanager:
  service:
    type: NodePort
    nodePort: 30093
  config:
    global:
      resolve_timeout: 5m
    route:
      receiver: ${slack_configured ? "slack" : "blackhole"}
      group_by: ["alertname", "namespace"]
      group_wait: 15s
      group_interval: 2m
      repeat_interval: 6h
      routes:
        - receiver: blackhole
          matchers:
            - alertname = "Watchdog"
    receivers:
%{ if slack_configured ~}
      - name: slack
        slack_configs:
          - api_url: "${slack_webhook_url}"
            channel: "#alerts"
            send_resolved: true
            title: '{{ .Status | toUpper }} {{ .CommonLabels.alertname }}'
            text: '{{ range .Alerts }}{{ .Annotations.summary }}{{ "\n" }}{{ end }}'
%{ endif ~}
      - name: blackhole

grafana:
  adminPassword: admin
  service:
    type: NodePort
    nodePort: 30030
  sidecar:
    dashboards:
      enabled: true
      searchNamespace: ALL
  resources:
    requests:
      cpu: 50m
      memory: 128Mi
    limits:
      memory: 300Mi
