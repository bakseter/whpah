resource "terraform_data" "cluster_ready" {
  count = var.deploy_addons ? 1 : 0

  triggers_replace = {
    kubeconfig    = module.talos.kubeconfig
    worker_count  = tostring(var.worker_count)
    talos_version = var.talos_version
    kubernetes    = var.kubernetes_version
    cilium        = var.cilium_version
    cilium_values = filesha256("${path.module}/values/cilium.yaml")
    hcloud_ccm    = var.hcloud_ccm_version
  }

  depends_on = [module.talos]

  provisioner "local-exec" {
    interpreter = ["/usr/bin/env", "bash", "-c"]

    environment = {
      KUBECONFIG_CONTENT = module.talos.kubeconfig
    }

    command = <<-EOT
      set -euo pipefail
      umask 077
      kubeconfig=$(mktemp)
      trap 'rm -f "$kubeconfig"' EXIT
      printf '%s' "$KUBECONFIG_CONTENT" > "$kubeconfig"
      export KUBECONFIG="$kubeconfig"
      kubectl -n kube-system rollout status daemonset/cilium --timeout=10m
      kubectl -n kube-system rollout status deployment/cilium-operator --timeout=10m
      kubectl -n kube-system rollout status deployment/hcloud-cloud-controller-manager --timeout=10m
    EOT
  }
}

resource "terraform_data" "envoy_gateway_ready" {
  count = var.deploy_addons ? 1 : 0

  triggers_replace = {
    version      = var.envoy_gateway_version
    values       = filesha256("${path.module}/values/envoy-gateway.yaml")
    config       = filesha256("${path.module}/manifests/envoy-gateway.yaml")
    worker_count = tostring(var.worker_count)
    gateway      = join(",", sort(keys(kubectl_manifest.envoy_gateway)))
  }

  depends_on = [kubectl_manifest.envoy_gateway]

  provisioner "local-exec" {
    interpreter = ["/usr/bin/env", "bash", "-c"]

    environment = {
      KUBECONFIG_CONTENT = module.talos.kubeconfig
    }

    command = <<-EOT
      set -euo pipefail
      umask 077
      kubeconfig=$(mktemp)
      trap 'rm -f "$kubeconfig"' EXIT
      printf '%s' "$KUBECONFIG_CONTENT" > "$kubeconfig"
      export KUBECONFIG="$kubeconfig"
      kubectl -n envoy-gateway-system rollout status deployment/envoy-gateway --timeout=10m
      kubectl -n envoy-gateway-system rollout status daemonset/public-envoy --timeout=10m
    EOT
  }
}
