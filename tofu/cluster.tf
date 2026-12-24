locals {
  local_path_layout = var.enable_local_path_provisioner ? {
    ephemeral_max_size  = var.ephemeral_max_size
    local_path_min_size = var.local_path_min_size
    local_path_max_size = var.local_path_max_size
  } : null
  local_path_layout_fingerprint = sha256(templatefile("${path.module}/manifests/local-path-talos.yaml", local.local_path_layout))
}

resource "terraform_data" "local_path_layout_guard" {
  count = var.enable_local_path_provisioner ? 1 : 0

  lifecycle {
    precondition {
      condition     = var.local_path_layout_id == local.local_path_layout_fingerprint
      error_message = "Local-path storage and its disk layout must be enabled before the first cluster apply. Set local_path_layout_id to ${local.local_path_layout_fingerprint}. Existing workers cannot be repartitioned by this module; rebuild them from backup or use Hetzner CSI."
    }
  }
}

module "talos" {
  source  = "hcloud-talos/talos/hcloud"
  version = "4.3.2"

  hcloud_token = var.hcloud_token

  cluster_name       = var.cluster_name
  cluster_prefix     = true
  location_name      = var.location
  talos_version      = var.talos_version
  kubernetes_version = var.kubernetes_version

  talos_image_arm = {
    id = imager_image.talos_arm64.id
  }
  disable_x86 = true

  control_plane_nodes = [
    {
      id   = 1
      type = var.control_plane_server_type
    },
  ]

  worker_nodes = [
    for id in range(1, var.worker_count + 1) : {
      id   = id
      type = var.worker_server_type
      labels = {
        "node.kubernetes.io/arch"    = "arm64"
        "whpah.bakseter.net/ingress" = "true"
        "whpah.bakseter.net/storage" = tostring(var.enable_local_path_provisioner)
      }
    }
  ]

  enable_floating_ip = false
  enable_alias_ip    = true
  enable_ipv6        = false

  firewall_kube_api_source  = var.admin_source_cidrs
  firewall_talos_api_source = var.admin_source_cidrs

  extra_firewall_rules = [
    {
      description = "Public HTTP ingress"
      direction   = "in"
      protocol    = "tcp"
      port        = "80"
      source_ips  = ["0.0.0.0/0", "::/0"]
    },
    {
      description = "Public HTTPS ingress"
      direction   = "in"
      protocol    = "tcp"
      port        = "443"
      source_ips  = ["0.0.0.0/0", "::/0"]
    },
  ]

  cilium_version     = var.cilium_version
  cilium_values      = [file("${path.module}/values/cilium.yaml")]
  deploy_cilium      = true
  hcloud_ccm_version = var.hcloud_ccm_version
  deploy_hcloud_ccm  = true

  talos_worker_extra_config_patches = var.enable_local_path_provisioner ? [
    templatefile("${path.module}/manifests/local-path-talos.yaml", local.local_path_layout),
  ] : []
}

data "hcloud_server" "workers" {
  for_each = toset([for id in range(1, var.worker_count + 1) : "${var.cluster_name}-worker-${id}"])

  name       = each.value
  depends_on = [module.talos]
}
