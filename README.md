# WHPAH

**W**e **H**ave **P**latform **A**t **H**ome — a small, cost-conscious Kubernetes platform on Hetzner Cloud, using Talos Linux, OpenTofu, Cilium, and Argo CD.

## Architecture

The default deployment is deliberately not highly available:

- One ARM64 control plane and two ARM64 workers (`cax21` by default).
- Talos Linux with Kubernetes, immutable nodes, and no SSH or Packer image pipeline.
- A private Hetzner network for cluster traffic and native Cilium routing.
- Cilium with kube-proxy replacement; Hubble, transparent encryption, LB IPAM, and L2 announcements are disabled to save resources. Hetzner Cloud Networks are routed layer 3 and do not support the shared-L2/private-VIP behavior required by Cilium L2 announcements. Use direct worker IPs, a Hetzner Load Balancer, or an externally routed/BGP design instead.
- Hetzner Cloud Controller Manager for node initialization and pod routes.
- Envoy Gateway with a host-network Envoy DaemonSet on labeled workers, listening directly on ports 80 and 443.
- Gateway API `Gateway`/`HTTPRoute` resources and cert-manager Gateway HTTP-01 for Let's Encrypt.
- Argo CD for application GitOps and Sealed Secrets for application secrets.
- No managed load balancer, Longhorn, Ceph, monitoring stack, VPA, Keel, or OAuth proxy.

OpenTofu owns the cluster and core add-ons. Argo CD owns directories under `manifests/applications/` and `manifests/cluster-addons/`; the core add-on charts live under `tofu/values/` to prevent split ownership.

Hetzner currently charges for primary IPv4 addresses. The default configuration therefore has a real recurring IP cost in addition to the servers. IPv6-only/private-only operation is possible but requires private connectivity for OpenTofu and a different public ingress design; it is not the default.

## Requirements

- OpenTofu 1.11 or newer.
- Hetzner Cloud project and a read/write API token.
- `kubectl` and `talosctl` for operating the cluster; `talosctl` should match the Talos version.
- Helm for the optional render check.
- A public Git repository that Argo CD can read.
- DNS control for the Argo CD hostname and any application hostnames.

## Configure

Copy the example and fill in the token and your public IP:

```bash
umask 077
cp tofu/terraform.tfvars.example tofu/terraform.tfvars
$EDITOR tofu/terraform.tfvars
chmod 600 tofu/terraform.tfvars
```

`admin_source_cidrs` must contain your current public IP in CIDR form, such as `203.0.113.10/32`. It restricts access to Kubernetes API port 6443 and Talos API port 50000. Update it if your public IP changes.

Alternatively, run `umask 077; ./scripts/clean.sh` to generate the tfvars interactively with restrictive permissions. Review the generated files before applying; the script also replaces the example repository, hostname, and email throughout the configuration.

Choose and protect a state encryption passphrase:

```bash
printf 'TF_VAR_state_encryption_passphrase=%q\n' 'your-long-random-passphrase' > tofu/state.env
chmod 600 tofu/state.env
source tofu/state.env
```

The local state and plan are encrypted with OpenTofu's PBKDF2/AES-GCM support. The state still contains Talos machine secrets, cluster credentials, and the Hetzner token. Protect `tofu/terraform.tfvars`, `tofu/state.env`, and `tofu/terraform.tfstate` accordingly, and configure an encrypted remote backend before using this for anything important. Losing the passphrase or state makes recovery substantially harder.

## Deploy

```bash
tofu -chdir=tofu init
source tofu/state.env
tofu -chdir=tofu plan
tofu -chdir=tofu apply
```

Deployment has two stages. With the default `deploy_addons = false`, the first apply imports the pinned ARM64 Talos image using a temporary rescue server, creates the network/firewall/servers, bootstraps Talos, and installs only Cilium and Hetzner CCM. Review that plan and the resulting cluster before continuing.

Push the reviewed configuration to Git and pin `git_revision` to that commit or tag. Then set `deploy_addons = true` and apply again. During the second apply, `kubectl rollout status` verifies Cilium and CCM after any module changes and before installing Envoy Gateway, cert-manager, Sealed Secrets, optional CSI, Argo CD, and the root ApplicationSet. A second rollout gate waits for both the Envoy Gateway controller and its data-plane DaemonSet. Readiness is checked at apply time, not during planning, and is checked again when the worker count, cluster version, Cilium version/values, or CCM version changes. `git_revision = "HEAD"` is rejected in this stage to prevent accidentally deploying an unreviewed revision.

The image importer is alpha-quality upstream. Check the Hetzner project after apply and remove any temporary importer resources if an import fails. The resulting snapshot has `prevent_destroy` enabled; remove that protection deliberately before destroying it.

Save cluster credentials outside the repository:

```bash
install -d -m 700 "$HOME/.talos" "$HOME/.kube"
tofu -chdir=tofu output -raw talosconfig > "$HOME/.talos/config"
tofu -chdir=tofu output -raw kubeconfig > "$HOME/.kube/whpah-config"
chmod 600 "$HOME/.talos/config" "$HOME/.kube/whpah-config"
export TALOSCONFIG="$HOME/.talos/config"
export KUBECONFIG="$HOME/.kube/whpah-config"

talosctl get members
kubectl get nodes -o wide
kubectl get pods -A
```

## DNS and ingress

Get the worker addresses:

```bash
tofu -chdir=tofu output worker_ipv4_addresses
```

Create an A record for `argocd.bakseter.net` (or your configured `argocd_host`) pointing to a worker running the Envoy data plane. For multiple workers, either use round-robin DNS or point each hostname at one worker. There is no automatic failover between worker IPs.

Applications use Gateway API `HTTPRoute` resources attached to the shared `public` Gateway in `envoy-gateway-system`. Attach routes to the `https` listener section for normal traffic. The Gateway currently has an HTTPS hostname only for `argocd_host`; add listeners and certificate references for additional hostnames, or use a wildcard hostname with DNS-01 if you need dynamic application certificates.

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: my-app
  namespace: my-app
spec:
  parentRefs:
    - name: public
      namespace: envoy-gateway-system
      sectionName: https
  hostnames:
    - app.example.com
  rules:
    - backendRefs:
        - name: my-app
          port: 80
```

The shared HTTP listener redirects to HTTPS. Cert-manager attaches its temporary HTTP-01 challenge routes to the more specific `/.well-known/acme-challenge/` path, which takes precedence over the catch-all redirect. Envoy listens directly on ports 80 and 443 with `useListenerPortAsContainerPort: true`; its non-root container receives only the additional `NET_BIND_SERVICE` capability required for those privileged ports. DNS must resolve publicly before Let's Encrypt HTTP-01 can succeed. cert-manager Gateway API support is enabled in `tofu/values/cert-manager.yaml`.

To run the Envoy data plane on different workers, change their `whpah.bakseter.net/ingress` node label. The DaemonSet runs at most one pod per selected worker. Do not run another host-network proxy on ports 80 or 443 on those workers.

## Argo CD

The initial admin user is enabled for bootstrap. Retrieve its password:

```bash
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d; printf '\n'
```

Open `https://<argocd_host>` after DNS and certificate issuance complete, or use a temporary port-forward:

```bash
kubectl -n argocd port-forward svc/argocd-server 8080:80
```

Configure OIDC and disable the local admin user after access is working. Do not expose the Argo CD dashboard without authentication.

Applications are discovered from:

- `manifests/applications/*`
- `manifests/cluster-addons/*`

Each immediate child directory becomes one Application, and nested manifests are included recursively. Use unique directory basenames because they determine Application and namespace names. The repository and revision are configured with `git_repository_url` and `git_revision` in `tofu/terraform.tfvars`.

The ApplicationSet uses `applicationsSync: create-update` with policy override enabled, so removing a directory does not make the controller delete its Application. `preserveResourcesOnDeletion: true` protects workload resources, not the Application objects themselves. The root manifest is apply-only in OpenTofu, so disabling add-ons or destroying the configuration leaves the ApplicationSet and generated Applications behind for deliberate manual cleanup. The ApplicationSet finalizer protects workload resources during that manual deletion. Automated pruning still applies to resources removed from an existing Application's Git path.

## Storage

Two storage options are available, both disabled until explicitly enabled. Neither is replicated or a backup.

### Local path provisioner

Enable the simple node-local option before the **first** cluster apply:

```hcl
enable_local_path_provisioner = true
local_path_layout_id = "<64-character fingerprint from the plan>"
deploy_addons = false # first apply; set true for the second apply
```

Run `tofu plan` once and copy the expected fingerprint from the layout guard error, then set `local_path_layout_id` to that exact value before applying. A failed plan does not display outputs, so use the error message rather than the output block. It is required whenever local-path is enabled, including the first apply, so late enablement cannot bypass the disk-layout check.

This adds a Talos `UserVolumeConfig` on every worker, mounted at `/var/mnt/local-path-provisioner`, and installs Rancher Local Path Provisioner. PVCs must explicitly request `storageClassName: local-path`. The class uses Kubernetes `local` volumes, `WaitForFirstConsumer`, node affinity, and `reclaimPolicy: Retain`; it is deliberately **not** the cluster default, so enabling Hetzner CSI later does not change existing claims implicitly.

The default layout caps `EPHEMERAL` at 50% of the available disk and caps the local user volume at 50% of the space remaining after that, with a 10 GiB minimum local volume. Percentages are evaluated against the space available to each volume, not as a guaranteed 50/50 split of the physical disk. Adjust `ephemeral_max_size`, `local_path_min_size`, and `local_path_max_size` for your server disk and workload before the first apply. **The `EPHEMERAL` size and backing layout are only applied during initial provisioning.** Keep `local_path_layout_id` unchanged during the second add-on apply and all later applies. The fingerprint covers the complete Talos patch, including disk selection, filesystem, volume name, and sizes. The configuration rejects enabling local-path with a missing or different fingerprint, because the pinned cluster module ignores later worker `user_data` changes and cannot repartition existing nodes. Size changes also require rebuilding workers from backup; do not enable the chart against an unprepared disk. Use Hetzner CSI if storage must be added to an existing cluster.

Local PVC data stays on the selected worker. If that worker or disk fails, the data is unavailable and can be lost. `Retain` preserves the PV/directory when a PVC is deleted, but does not replicate it or protect against node loss. Deleting a worker also destroys its local data. Use application-level backups and do not put critical single-copy databases here without a recovery plan. PVC requested capacity is not an enforced quota, and volume expansion is disabled because directory-backed local PVs cannot be enlarged by this provisioner. Provisioning is restricted to workers labeled `whpah.bakseter.net/storage=true`; other nodes are excluded by StorageClass topology.

### Hetzner CSI volumes

For independently billed, zonal block storage, enable:

```hcl
deploy_addons = true
enable_hcloud_csi = true
```

Then apply again after the initial cluster bootstrap. PVCs must explicitly request `storageClassName: hcloud-volumes`. Hetzner Volumes are zonal/RWO, not replicated storage, and are not a backup. This class also uses `reclaimPolicy: Retain` and is not the default class.

**CloudNativePG is not deployed.** No CNPG operator, `Cluster` resources, connection pooler, or PostgreSQL backups are installed. Applications needing PostgreSQL must currently provide and manage their own database and PVC. Adding CNPG later requires choosing local-path or Hetzner CSI explicitly and sizing its single-replica or HA database topology; it is not included in the slim default.

## Validate without deploying

```bash
tofu -chdir=tofu fmt -check -recursive
tofu -chdir=tofu init -backend=false
TF_VAR_hcloud_token=dummy \
TF_VAR_admin_source_cidrs='["203.0.113.10/32"]' \
TF_VAR_state_encryption_passphrase=dummy-passphrase-123 \
  tofu -chdir=tofu validate
./scripts/render.sh
```

The render script checks the pinned Helm charts, including Envoy Gateway, Cilium, Local Path Provisioner, and Hetzner CCM/CSI, without connecting to a cluster. CI runs formatting, OpenTofu validation, chart rendering, and Trivy IaC scanning. No CI workflow automatically applies infrastructure.

## Migrating from the old k3s project

This is a new cluster, not an in-place upgrade. The old MicroOS images, kube-hetzner module, k3s manifests, Terraform Cloud workspace, and application/add-on examples are not reused automatically.

Before destroying anything from the old cluster:

1. Back up application data and database dumps. Existing PVC `volumeName` bindings and Hetzner Volumes do not move themselves.
2. Export the Sealed Secrets private keys from the old cluster if you want to reuse existing `SealedSecret` resources. Otherwise decrypt/re-create and re-seal every secret with the new cluster key. Back up the new keys too.
3. Recreate application manifests without removed VPA, Keel, OAuth proxy, and monitoring dependencies. Verify every container image has an ARM64 variant.
4. Disable or remove the old cluster's root ApplicationSet before migrating ownership. Do not let old and new controllers prune the same Applications. Pin the new `git_revision` to the reviewed rebuild commit and inspect generated Applications before enabling synchronization.
5. Update DNS only after the new ingress and certificates are healthy.
6. Keep the old OpenTofu/Terraform state and backups until the migration is verified.

Single control plane, single-replica core services, direct worker-IP ingress, and node-local or zonal non-replicated volumes all have failure domains. Use three control planes and managed/redundant ingress and storage if the workload requires high availability.

## Upgrades and teardown

Changing `talos_version`, `kubernetes_version`, or the image does not perform an in-place upgrade of existing servers. Follow the Talos upgrade procedures and the pinned module's migration guide; test upgrades on a disposable cluster first.

Review the plan carefully before `tofu destroy`. Destroying the configuration can delete servers, network resources, primary IPs, and the Talos snapshot. Retained Hetzner Volumes and any remote state/backups must be handled separately. The root ApplicationSet is apply-only, so it and its generated Applications remain after destroy/disabling add-ons and require deliberate manual cleanup. Helm releases and their workloads can still be deleted; export or orphan anything you need before teardown.

## License

GPL-3.0; see [LICENSE](LICENSE).
