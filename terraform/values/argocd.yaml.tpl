fullnameOverride: argocd

configs:
  cm:
    # Local demo: poll Gitea every 30s instead of the default 3m so the
    # pipeline's health gate isn't waiting on a slow reconcile loop.
    timeout.reconciliation: 30s
  params:
    # TLS is terminated nowhere in this local setup; serve plain HTTP on the
    # NodePort so the UI is reachable at http://localhost:30800.
    server.insecure: true

dex:
  enabled: false
notifications:
  enabled: false

server:
  service:
    type: NodePort
    nodePortHttp: 30800

repoServer:
  resources:
    requests:
      cpu: 50m
      memory: 128Mi

controller:
  resources:
    requests:
      cpu: 100m
      memory: 256Mi
