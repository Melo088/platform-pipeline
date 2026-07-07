# Local OCI registry — the stand-in for ECR/GAR/ACR. Published on
# localhost:<registry_host_port> for the host docker daemon (Jenkins pushes
# there), and reachable as kind-registry:5000 from the cluster nodes.
resource "docker_image" "registry" {
  name         = "registry:2"
  keep_locally = true
}

resource "docker_container" "registry" {
  name    = "kind-registry"
  image   = docker_image.registry.image_id
  restart = "unless-stopped"

  ports {
    internal = 5000
    external = var.registry_host_port
    ip       = "127.0.0.1"
  }

  networks_advanced {
    name = docker_network.kind.name
  }
}
