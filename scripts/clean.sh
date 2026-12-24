#!/usr/bin/env bash
set -euo pipefail
umask 077

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

read -r -p "Hetzner read/write API token: " -s hcloud_token
printf '\n'
read -r -p "Public IP/CIDR allowed to administer the cluster (for example 203.0.113.10/32): " admin_cidr
read -r -p "Git repository URL [https://github.com/bakseter/whpah.git]: " git_repository_url
read -r -p "Argo CD hostname [argocd.bakseter.net]: " argocd_host
read -r -p "Let's Encrypt email [andreas_tkd@hotmail.com]: " letsencrypt_email
read -r -p "Reviewed Git commit or tag for GitOps: " git_revision
read -r -p "OpenTofu state encryption passphrase: " -s state_passphrase
printf '\n'

git_repository_url=${git_repository_url:-https://github.com/bakseter/whpah.git}
argocd_host=${argocd_host:-argocd.bakseter.net}
letsencrypt_email=${letsencrypt_email:-andreas_tkd@hotmail.com}

cat > "$repo_root/tofu/terraform.tfvars" <<EOF
hcloud_token = "$hcloud_token"
admin_source_cidrs = ["$admin_cidr"]
git_repository_url = "$git_repository_url"
argocd_host = "$argocd_host"
letsencrypt_email = "$letsencrypt_email"
git_revision = "$git_revision"
deploy_addons = false
EOF
chmod 600 "$repo_root/tofu/terraform.tfvars"

printf 'TF_VAR_state_encryption_passphrase=%q\n' "$state_passphrase" > "$repo_root/tofu/state.env"
chmod 600 "$repo_root/tofu/state.env"

python3 - "$repo_root" "$git_repository_url" "$argocd_host" "$letsencrypt_email" <<'PY'
from pathlib import Path
import sys

root = Path(sys.argv[1])
repo, host, email = sys.argv[2:]

paths = list((root / "tofu").rglob("*.tf"))
paths += list((root / "tofu").rglob("*.yaml"))
paths += list((root / "manifests").rglob("*.yaml"))
for path in paths:
    if any(part in {".terraform", "terraform.tfvars"} for part in path.parts):
        continue
    text = path.read_text()
    text = text.replace("https://github.com/bakseter/whpah.git", repo)
    text = text.replace("https://github.com/bakseter/whpah", repo.removesuffix(".git"))
    text = text.replace("argocd.bakseter.net", host)
    text = text.replace("andreas_tkd@hotmail.com", email)
    path.write_text(text)
PY

printf 'Created tofu/terraform.tfvars and tofu/state.env. Source state.env before running OpenTofu.\n'
printf 'First apply creates only the cluster. Review it, then set deploy_addons = true for the second apply.\n'
