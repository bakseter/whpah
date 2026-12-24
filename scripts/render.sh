#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work_dir=$(mktemp -d)
cleanup() {
  status=$?
  if [ "$status" -eq 0 ]; then
    rm -rf "$work_dir"
  else
    printf 'Render artifacts preserved in %s\n' "$work_dir" >&2
  fi
  exit "$status"
}
trap cleanup EXIT

helm repo add whpah-cilium https://helm.cilium.io --force-update >/dev/null
helm repo add whpah-cert-manager https://charts.jetstack.io --force-update >/dev/null
helm repo add whpah-argocd https://argoproj.github.io/argo-helm --force-update >/dev/null
helm repo add whpah-sealed-secrets https://bitnami.github.io/sealed-secrets --force-update >/dev/null
helm repo add whpah-hetzner https://charts.hetzner.cloud --force-update >/dev/null
helm repo update >/dev/null

python3 - "$repo_root" "$work_dir" <<'PY'
from pathlib import Path
import sys

root = Path(sys.argv[1])
out = Path(sys.argv[2])
replacements = {
    "${git_repository_url}": "https://github.com/bakseter/whpah.git",
    "${git_revision}": "HEAD",
    "${argocd_host}": "argocd.bakseter.net",
    "${letsencrypt_email}": "andreas_tkd@hotmail.com",
    "${location}": "hel1",
    "${image_tag}": "v0.0.39",
    "${helper_image_tag}": "1.37.0",
    "${ephemeral_max_size}": "50%",
    "${local_path_min_size}": "10GiB",
    "${local_path_max_size}": "50%",
}
for source in (root / "tofu" / "manifests").glob("local-path-storageclass.yaml"):
    (out / source.name).write_text(source.read_text())
for source in (root / "tofu" / "values").glob("*.yaml"):
    text = source.read_text()
    for old, new in replacements.items():
        text = text.replace(old, new)
    (out / source.name).write_text(text)
for source in (root / "tofu" / "manifests").glob("*.yaml"):
    text = source.read_text()
    for old, new in replacements.items():
        text = text.replace(old, new)
    (out / source.name).write_text(text)
PY

helm template envoy-gateway oci://docker.io/envoyproxy/gateway-helm --version 1.10.1 --namespace envoy-gateway-system \
  --values "$work_dir/envoy-gateway.yaml" > "$work_dir/envoy-gateway-rendered.yaml"
helm template local-path oci://ghcr.io/rancher/local-path-provisioner/charts/local-path-provisioner --version 0.0.39 --namespace local-path-storage \
  --values "$work_dir/local-path-provisioner.yaml" > "$work_dir/local-path-provisioner-rendered.yaml"
helm template cert-manager whpah-cert-manager/cert-manager --version v1.22.0 --namespace cert-manager \
  --values "$work_dir/cert-manager.yaml" > "$work_dir/cert-manager-rendered.yaml"
helm template sealed-secrets whpah-sealed-secrets/sealed-secrets --version 2.22.0 --namespace kube-system \
  --values "$work_dir/sealed-secrets.yaml" > "$work_dir/sealed-secrets-rendered.yaml"
helm template argocd whpah-argocd/argo-cd --version 10.20.13 --namespace argocd \
  --values "$work_dir/argocd.yaml" --values "$work_dir/argocd-resources.yaml" > "$work_dir/argocd-rendered.yaml"
helm template hcloud-csi whpah-hetzner/hcloud-csi --version 2.25.0 --namespace kube-system \
  --values "$work_dir/hcloud-csi.yaml" > "$work_dir/hcloud-csi-rendered.yaml"
helm template cilium whpah-cilium/cilium --version 1.20.3 --namespace kube-system \
  --values "$work_dir/cilium.yaml" > "$work_dir/cilium-rendered.yaml"
helm template hcloud-ccm whpah-hetzner/hcloud-cloud-controller-manager --version 1.39.3 --namespace kube-system \
  --set networking.enabled=true --set networking.clusterCIDR=10.0.16.0/20 > "$work_dir/hcloud-ccm-rendered.yaml"

python3 - "$work_dir/local-path-provisioner-rendered.yaml" "$work_dir/local-path-storageclass.yaml" <<'PY'
from pathlib import Path
import sys

chart = Path(sys.argv[1]).read_text()
override = Path(sys.argv[2]).read_text()
if "kind: StorageClass" in chart:
    raise SystemExit("Helm must not create the local-path StorageClass")
for setting in ["allowVolumeExpansion: false", "kind: StorageClass", "matchLabelExpressions"]:
    if setting not in override:
        raise SystemExit(f"Local-path StorageClass override is missing {setting}")
PY

python3 - "$work_dir" <<'PY'
from pathlib import Path
import sys

work_dir = Path(sys.argv[1])
manifest = (work_dir / "envoy-gateway.yaml").read_text()
if "\n---\n" not in manifest:
    raise SystemExit("Envoy Gateway manifest must contain multiple documents")
required = [
    "kind: EnvoyProxy",
    "envoyDaemonSet:",
    "useListenerPortAsContainerPort: true",
    "hostNetwork: true",
    "host: 127.0.0.1",
    "- NET_BIND_SERVICE",
    "kind: GatewayClass",
    "kind: Gateway",
    "kind: HTTPRoute",
    "gatewayHTTPRoute:",
]
combined = manifest + (work_dir / "argocd-resources.yaml").read_text()
missing = [item for item in required if item not in combined]
if missing:
    raise SystemExit(f"Missing required Envoy configuration: {missing}")
cilium = (work_dir / "cilium-rendered.yaml").read_text()
if 'enable-lb-ipam: "false"' not in cilium:
    raise SystemExit("Cilium LB IPAM is not disabled")
if "enable-l2-announcements" in cilium:
    raise SystemExit("Cilium L2 announcements should be omitted when disabled")
local_path = (work_dir / "local-path-storageclass.yaml").read_text()
for setting in [
    "parameters:\n  defaultVolumeType: local",
    "volumeBindingMode: WaitForFirstConsumer",
    "reclaimPolicy: Retain",
    "allowVolumeExpansion: false",
    'storageclass.kubernetes.io/is-default-class: "false"',
    "matchLabelExpressions",
]:
    if setting not in local_path:
        raise SystemExit(f"Local-path StorageClass is missing {setting}")
provisioner = (work_dir / "local-path-provisioner-rendered.yaml").read_text()
if "/var/mnt/local-path-provisioner" not in provisioner:
    raise SystemExit("Local-path provisioner is missing the Talos mount path")
print("Rendered Envoy Gateway, Cilium, Hetzner CCM/CSI, local-path-provisioner, cert-manager, Sealed Secrets, and Argo CD successfully.")
PY
