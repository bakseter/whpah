variable "hcloud_token" {
  type      = string
  sensitive = true
}

variable "cluster_name" {
  type    = string
  default = "whpah"
}

variable "location" {
  type    = string
  default = "hel1"
}

variable "talos_version" {
  type    = string
  default = "v1.14.9"
}

variable "kubernetes_version" {
  type    = string
  default = "1.35.0"
}

variable "control_plane_server_type" {
  type    = string
  default = "cax21"
}

variable "worker_server_type" {
  type    = string
  default = "cax21"
}

variable "worker_count" {
  type    = number
  default = 2

  validation {
    condition     = var.worker_count >= 1 && var.worker_count <= 10 && floor(var.worker_count) == var.worker_count
    error_message = "worker_count must be a whole number between 1 and 10 for the worker spread placement group."
  }
}

variable "admin_source_cidrs" {
  type = list(string)

  validation {
    condition     = length(var.admin_source_cidrs) > 0
    error_message = "Set admin_source_cidrs to the public IP addresses allowed to reach the Kubernetes and Talos APIs."
  }
}

variable "git_repository_url" {
  type    = string
  default = "https://github.com/bakseter/whpah.git"
}

variable "git_revision" {
  type     = string
  default  = "HEAD"
  nullable = false

  validation {
    condition     = var.deploy_addons ? var.git_revision != "HEAD" : true
    error_message = "Pin git_revision to a reviewed commit or tag before enabling deploy_addons."
  }
}

variable "argocd_host" {
  type    = string
  default = "argocd.bakseter.net"
}

variable "letsencrypt_email" {
  type    = string
  default = "andreas_tkd@hotmail.com"
}

variable "enable_hcloud_csi" {
  type    = bool
  default = false
}

variable "deploy_addons" {
  type    = bool
  default = false
}

variable "cilium_version" {
  type    = string
  default = "1.20.3"
}

variable "hcloud_ccm_version" {
  type    = string
  default = "1.39.3"
}

variable "envoy_gateway_version" {
  type    = string
  default = "1.10.1"
}

variable "enable_local_path_provisioner" {
  type    = bool
  default = false
}

variable "local_path_provisioner_version" {
  type    = string
  default = "0.0.39"
}

variable "local_path_provisioner_image_tag" {
  type    = string
  default = "v0.0.39"
}

variable "local_path_helper_image_tag" {
  type    = string
  default = "1.37.0"
}

variable "ephemeral_max_size" {
  type    = string
  default = "50%"
}

variable "local_path_min_size" {
  type    = string
  default = "10GiB"
}

variable "local_path_max_size" {
  type    = string
  default = "50%"
}

variable "local_path_layout_id" {
  type     = string
  nullable = false

  validation {
    condition     = !var.enable_local_path_provisioner || length(var.local_path_layout_id) == 64
    error_message = "Set local_path_layout_id to the 64-character fingerprint. Run tofu plan to see the expected value in the layout guard error, or compute it with tofu console."
  }
}
