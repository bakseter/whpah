terraform {
  required_version = ">= 1.11.0"

  required_providers {
    hcloud = {
      source  = "hetznercloud/hcloud"
      version = "1.71.0"
    }

    imager = {
      source  = "hcloud-talos/imager"
      version = "1.0.27"
    }

    talos = {
      source  = "siderolabs/talos"
      version = "0.12.0"
    }

    helm = {
      source  = "hashicorp/helm"
      version = "3.3.0"
    }

    kubectl = {
      source  = "alekc/kubectl"
      version = "3.0.4"
    }
  }
}

provider "hcloud" {
  token = var.hcloud_token
}

provider "imager" {
  token = var.hcloud_token
}

provider "talos" {}

provider "kubectl" {
  host                   = module.talos.kubeconfig_data.host
  client_certificate     = module.talos.kubeconfig_data.client_certificate
  client_key             = module.talos.kubeconfig_data.client_key
  cluster_ca_certificate = module.talos.kubeconfig_data.cluster_ca_certificate
  load_config_file       = false
  lazy_load              = true
  apply_retry_count      = 3
}

provider "helm" {
  kubernetes = {
    host                   = module.talos.kubeconfig_data.host
    client_certificate     = module.talos.kubeconfig_data.client_certificate
    client_key             = module.talos.kubeconfig_data.client_key
    cluster_ca_certificate = module.talos.kubeconfig_data.cluster_ca_certificate
  }
}
