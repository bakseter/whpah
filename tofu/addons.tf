resource "helm_release" "envoy_gateway" {
  count = var.deploy_addons ? 1 : 0

  name             = "envoy-gateway"
  chart            = "oci://docker.io/envoyproxy/gateway-helm"
  version          = var.envoy_gateway_version
  namespace        = "envoy-gateway-system"
  create_namespace = true
  atomic           = true
  timeout          = 600

  values = [file("${path.module}/values/envoy-gateway.yaml")]

  depends_on = [terraform_data.cluster_ready[0]]
}

data "kubectl_file_documents" "envoy_gateway" {
  count = var.deploy_addons ? 1 : 0

  content = templatefile("${path.module}/manifests/envoy-gateway.yaml", {
    argocd_host = var.argocd_host
  })
}

resource "kubectl_manifest" "envoy_gateway" {
  for_each = var.deploy_addons ? data.kubectl_file_documents.envoy_gateway[0].manifests : {}

  yaml_body = each.value

  wait_for_rollout = false

  depends_on = [helm_release.envoy_gateway[0]]
}

resource "helm_release" "cert_manager" {
  count = var.deploy_addons ? 1 : 0

  name             = "cert-manager"
  repository       = "https://charts.jetstack.io"
  chart            = "cert-manager"
  version          = "v1.22.0"
  namespace        = "cert-manager"
  create_namespace = true
  atomic           = true
  timeout          = 600

  values = [file("${path.module}/values/cert-manager.yaml")]

  depends_on = [
    terraform_data.cluster_ready[0],
    terraform_data.envoy_gateway_ready[0],
    kubectl_manifest.envoy_gateway,
  ]
}

resource "helm_release" "sealed_secrets" {
  count = var.deploy_addons ? 1 : 0

  name             = "sealed-secrets"
  repository       = "https://bitnami.github.io/sealed-secrets"
  chart            = "sealed-secrets"
  version          = "2.22.0"
  namespace        = "kube-system"
  create_namespace = true
  atomic           = true
  timeout          = 600

  values = [file("${path.module}/values/sealed-secrets.yaml")]

  depends_on = [terraform_data.cluster_ready[0]]
}

resource "kubectl_manifest" "local_path_namespace" {
  count = var.deploy_addons && var.enable_local_path_provisioner ? 1 : 0

  yaml_body = file("${path.module}/manifests/local-path-namespace.yaml")

  wait_for_rollout = false

  depends_on = [terraform_data.cluster_ready[0]]
}

resource "helm_release" "local_path_provisioner" {
  count = var.deploy_addons && var.enable_local_path_provisioner ? 1 : 0

  name             = "local-path-provisioner"
  chart            = "oci://ghcr.io/rancher/local-path-provisioner/charts/local-path-provisioner"
  version          = var.local_path_provisioner_version
  namespace        = "local-path-storage"
  create_namespace = false
  atomic           = true
  timeout          = 600

  values = [templatefile("${path.module}/values/local-path-provisioner.yaml", {
    image_tag        = var.local_path_provisioner_image_tag
    helper_image_tag = var.local_path_helper_image_tag
  })]

  depends_on = [kubectl_manifest.local_path_namespace[0]]
}

resource "kubectl_manifest" "local_path_storageclass" {
  count = var.deploy_addons && var.enable_local_path_provisioner ? 1 : 0

  yaml_body = file("${path.module}/manifests/local-path-storageclass.yaml")

  wait_for_rollout = false

  depends_on = [helm_release.local_path_provisioner[0]]
}

resource "helm_release" "hcloud_csi" {
  depends_on = [terraform_data.cluster_ready[0]]

  count = var.deploy_addons && var.enable_hcloud_csi ? 1 : 0

  name       = "hcloud-csi"
  repository = "https://charts.hetzner.cloud"
  chart      = "hcloud-csi"
  version    = "2.25.0"
  namespace  = "kube-system"
  atomic     = true
  timeout    = 600

  values = [templatefile("${path.module}/values/hcloud-csi.yaml", {
    location = var.location
  })]
}
