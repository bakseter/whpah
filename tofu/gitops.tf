resource "helm_release" "argocd" {
  count = var.deploy_addons ? 1 : 0

  name             = "argocd"
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = "10.20.13"
  namespace        = "argocd"
  create_namespace = true
  atomic           = true
  timeout          = 600

  values = [
    templatefile("${path.module}/values/argocd.yaml", {
      git_repository_url = var.git_repository_url
      argocd_host        = var.argocd_host
    }),
    templatefile("${path.module}/values/argocd-resources.yaml", {
      argocd_host       = var.argocd_host
      letsencrypt_email = var.letsencrypt_email
    }),
  ]

  depends_on = [
    helm_release.cert_manager[0],
    helm_release.sealed_secrets[0],
    terraform_data.envoy_gateway_ready[0],
    kubectl_manifest.envoy_gateway,
  ]
}

resource "kubectl_manifest" "argocd_route" {
  count = var.deploy_addons ? 1 : 0

  yaml_body = templatefile("${path.module}/manifests/argocd-route.yaml", {
    argocd_host = var.argocd_host
  })

  wait_for_rollout = false

  depends_on = [helm_release.argocd[0]]
}

resource "kubectl_manifest" "root" {
  count = var.deploy_addons ? 1 : 0

  yaml_body = templatefile("${path.module}/manifests/root.yaml", {
    git_repository_url = var.git_repository_url
    git_revision       = var.git_revision
  })

  wait_for_rollout = false
  apply_only       = true

  depends_on = [
    helm_release.argocd[0],
    kubectl_manifest.argocd_route[0],
  ]
}
