#!/usr/bin/env bash
set -euo pipefail

printf 'Packer is no longer used. Talos ARM64 snapshots are imported by OpenTofu.\n' >&2
printf 'Run: tofu -chdir=tofu init && source tofu/state.env && tofu -chdir=tofu apply\n' >&2
exit 1
