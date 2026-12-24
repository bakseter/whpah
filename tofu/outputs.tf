output "talosconfig" {
  value     = module.talos.talosconfig
  sensitive = true
}

output "kubeconfig" {
  value     = module.talos.kubeconfig
  sensitive = true
}

output "control_plane_ipv4" {
  value = try(module.talos.public_ipv4_list[0], null)
}

output "worker_ipv4_addresses" {
  value = [for name in sort(keys(data.hcloud_server.workers)) : data.hcloud_server.workers[name].ipv4_address]
}

output "local_path_layout_id" {
  value = var.enable_local_path_provisioner ? local.local_path_layout_fingerprint : ""
}

output "argocd_initial_admin_secret_command" {
  value = "kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d"
}
