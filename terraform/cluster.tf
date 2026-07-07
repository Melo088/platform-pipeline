# The kind cluster — the local stand-in for EKS/GKE/AKS.
resource "kind_cluster" "this" {
  name            = var.cluster_name
  node_image      = var.kind_node_image
  wait_for_ready  = true
  kubeconfig_path = pathexpand("~/.kube/config-${var.cluster_name}")

  kind_config {
    kind        = "Cluster"
    api_version = "kind.x-k8s.io/v1alpha4"

    # containerd 2.x on modern kind nodes uses the config_path/hosts.toml
    # registry model; the per-node hosts.toml is written by the null_resource
    # below (this is the pattern from the kind "Local Registry" docs).
    containerd_config_patches = [
      <<-TOML
        [plugins."io.containerd.grpc.v1.cri".registry]
          config_path = "/etc/containerd/certs.d"
      TOML
    ]

    node {
      role = "control-plane"

      # NodePorts published to the host so everything has a stable local URL.
      dynamic "extra_port_mappings" {
        for_each = {
          30080 = "gateway (app)"
          30030 = "grafana"
          30090 = "prometheus"
          30093 = "alertmanager"
          30800 = "argocd"
        }
        content {
          container_port = extra_port_mappings.key
          host_port      = extra_port_mappings.key
          listen_address = "127.0.0.1"
        }
      }
    }
  }

  depends_on = [docker_network.kind]
}

# Wire every node's containerd to resolve localhost:<port> to the registry
# container, so manifests can reference images exactly as Jenkins pushed them.
resource "null_resource" "registry_wiring" {
  triggers = {
    cluster_id = kind_cluster.this.id
    port       = var.registry_host_port
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail
      for node in $(kind get nodes --name ${var.cluster_name}); do
        docker exec "$node" mkdir -p "/etc/containerd/certs.d/localhost:${var.registry_host_port}"
        printf '[host."http://kind-registry:5000"]\n' \
          | docker exec -i "$node" sh -c 'cat > "/etc/containerd/certs.d/localhost:${var.registry_host_port}/hosts.toml"'
      done
    EOT

    interpreter = ["bash", "-c"]
  }

  depends_on = [docker_container.registry]
}

# Advertise the registry to cluster tooling (also part of the standard kind
# local-registry pattern, per KEP-1755).
resource "kubernetes_config_map" "local_registry_hosting" {
  metadata {
    name      = "local-registry-hosting"
    namespace = "kube-public"
  }

  data = {
    "localRegistryHosting.v1" = <<-YAML
      host: "localhost:${var.registry_host_port}"
      help: "https://kind.sigs.k8s.io/docs/user/local-registry/"
    YAML
  }
}
