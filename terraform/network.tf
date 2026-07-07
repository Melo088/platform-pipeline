# The docker network kind clusters attach to. kind reuses an existing network
# named "kind" instead of creating one, which lets us pin the subnet so the CI
# containers (Gitea, Jenkins) and the registry can share L3 with the cluster
# nodes — that is the backbone of the whole local platform.
resource "docker_network" "kind" {
  name = "kind"

  ipam_config {
    subnet  = "172.30.0.0/16"
    gateway = "172.30.0.1"
  }
}
