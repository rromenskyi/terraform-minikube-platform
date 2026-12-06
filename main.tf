# `terraform { required_version }` and provider pins live in `_versions.tf`;
# the backend block lives in `_backend.tf`. This file is composition only.

# =============================================================================
# Three-layer stack
# =============================================================================
#
# Layer 1 — the cluster (its own stack, `cluster/`)
#   `terraform-minikube-k8s` or `terraform-k3s-k8s`; writes the admin
#   kubeconfig that this stack reads (`kubeconfig_path`).
#
# Layer 2 — module "addons"  (platform services)
#   `terraform-k8s-addons` — Traefik, cert-manager + Let's Encrypt,
#   kube-prometheus-stack (Grafana), PodSecurity-labeled namespaces with
#   default ResourceQuota/LimitRange, optional ops StatefulSet. Consumes
#   the Layer-1 kubeconfig_path via `config_path`.
#
# Layer 3 — module "mysql", module "project"  (tenant workloads)
#   Shared MySQL plus the per-domain project modules. They need
#   namespaces/ingress/cert issuers from Layer 2, so they depend_on
#   module.addons.

# -----------------------------------------------------------------------------
# Layer 1: the cluster itself lives in its own stack, `cluster/`
# (`./tf cluster apply`). This stack only needs its admin kubeconfig, so it
# also runs where SSH to the hosts is not available (CI).
# -----------------------------------------------------------------------------

locals {
  # The cluster stack's k3s module writes the kubeconfig here; minikube (or a
  # CI runner) passes its own through TF_VAR_kubeconfig_path.
  kubeconfig_path = var.kubeconfig_path != "" ? var.kubeconfig_path : "${path.root}/cluster/.terraform/k3s-${var.cluster_name}.kubeconfig"
  kube_context    = var.kube_context != "" ? var.kube_context : null
}

# The cluster used to be `module.k8s` in this stack. Forget it here without
# destroying it: destroying the k3s install would run the uninstaller on the
# host. Its state moves to the cluster stack (README, "Two stacks").
removed {
  from = module.k8s

  lifecycle {
    destroy = false
  }
}

removed {
  from = terraform_data.k3s_checks

  lifecycle {
    destroy = false
  }
}

resource "terraform_data" "kubeconfig_checks" {
  lifecycle {
    precondition {
      condition     = fileexists(local.kubeconfig_path)
      error_message = "No kubeconfig at ${local.kubeconfig_path}. Bring the cluster up first (`./tf cluster apply`), or set TF_VAR_kubeconfig_path."
    }
  }
}

# -----------------------------------------------------------------------------
# Layer 2: Platform add-ons (Traefik, cert-manager, monitoring, namespaces).
# -----------------------------------------------------------------------------
module "addons" {
  source = "git::https://github.com/rromenskyi/terraform-k8s-addons.git?ref=v2.18.0"

  kubeconfig_path      = local.kubeconfig_path
  cluster_name         = var.cluster_name
  cluster_distribution = var.cluster_distribution

  letsencrypt_email = var.letsencrypt_email

  enable_traefik      = true
  enable_cert_manager = true
  enable_monitoring   = true
  enable_ops_workload = true

  # Cloudflare DNS-01 ACME solver. Required for hosts whose Certificate
  # cannot satisfy HTTP-01 — direct LB endpoints with no port-80 listener
  # (UDP/raw-TCP services bound to a MetalLB VIP, e.g. SIP-over-WSS at
  # `sip.example.com`). HTTP-01 stays the default for every host
  # outside the listed zones (every web route behind Traefik on port 80
  # resolves HTTP-01 cleanly). Engine-emitted Secret carries the same CF API token the
  # provider already uses for tunnel records.
  # Secret name is a literal string (not a TF reference) on purpose — avoids
  # a `module.addons` ↔ `kubernetes_secret_v1.cloudflare_acme_token` cycle
  # (addons creates the cert-manager namespace; the Secret depends_on the
  # module for that). The Secret resource in `cert_manager.tf` uses the same
  # hardcoded name. cert-manager only reads the Secret at ACME challenge
  # time, not at ClusterIssuer apply time, so the rendering-before-Secret
  # ordering is fine.
  dns01_cloudflare_api_token_secret_name = local.platform.services.dns01_cloudflare.enabled ? "cloudflare-acme-token" : ""
  dns01_cloudflare_dns_zones             = local.platform.services.dns01_cloudflare.enabled ? local.platform.services.dns01_cloudflare.dns_zones : []

  # kured: drains and reboots a node when it observes
  # `/var/run/reboot-required` (the sentinel Ubuntu's
  # unattended-upgrades drops when a kernel/glibc/systemd update
  # needs a reboot). Default OFF — operators flip on via
  # `services.kured.enabled: true` in their gitignored
  # `config/platform.yaml`.
  enable_kured      = local.platform.services.kured.enabled
  kured_time_zone   = local.platform.services.kured.time_zone
  kured_start_time  = local.platform.services.kured.start_time
  kured_end_time    = local.platform.services.kured.end_time
  kured_reboot_days = local.platform.services.kured.reboot_days
  # A reboot daemon has to run on every node: a taint kured doesn't
  # tolerate (e.g. a custom `node-role.kubernetes.io/edge`) exempts that
  # node from drain + lock coordinated reboots entirely.
  kured_tolerations = [{ operator = "Exists" }]
  # Reboots wait while one of `services.kured.blocking_alerts` fires (kured
  # asks the in-cluster Prometheus), so the next node is not rebooted
  # before the cluster has recovered from the previous one. Empty list = off.
  kured_prometheus_url  = length(local.platform.services.kured.blocking_alerts) > 0 ? "http://kube-prometheus-stack-prometheus.monitoring.svc.cluster.local:9090" : ""
  kured_blocking_alerts = local.platform.services.kured.blocking_alerts

  # Traefik's chart-side dashboard IngressRoute at `traefik.<base_domain>`
  # stays off — this platform owns dashboard routing through the tenant
  # YAML layer (see `config/components/traefik.yaml`), so leaving the
  # chart-side one on would create two IRs serving the dashboard at
  # different hostnames with different auth.
  enable_traefik_dashboard = false

  # Traefik runs as ClusterIP, not LoadBalancer. The cluster's only
  # public ingress for HTTPS is the Cloudflare Tunnel (`cloudflared`
  # in the `ops` namespace), which resolves Traefik through the
  # cluster DNS name `traefik.ingress-controller.svc.cluster.local`
  # and reaches it via the in-cluster ClusterIP — no external IP
  # needed on the Traefik Service.
  traefik_service_type = "ClusterIP"

  # Traefik workload kind + placement come from the operator config
  # (`services.addons.traefik_*` in `config/platform.yaml`). Engine
  # stays generic — every tenant-specific taint key, label, or
  # workload-kind decision lives in the gitignored operator file,
  # not here.
  traefik_deployment_kind = local.platform.services.addons.traefik_deployment_kind
  traefik_tolerations     = local.platform.services.addons.traefik_tolerations
  traefik_node_selector   = local.platform.services.addons.traefik_node_selector

  # Install the VictoriaLogs Grafana plugin when the logging stack is on,
  # so the datasource the `logging` module emits (sidecar-discovered) renders
  # with full LogsQL + the Explore field/time UI. Gated so a disabled logging
  # stack adds nothing to the Grafana pod. The plugin downloads at pod start.
  monitoring_grafana_extra_values = merge(
    local.platform.services.logging.enabled ? { plugins = ["victoriametrics-logs-datasource"] } : {},
    # `monitoring.placement.grafana` wins over the shared node_selector.
    # (jsondecode/jsonencode: the two branches are objects of different shapes)
    jsondecode(local._mon_placed["grafana"] ? jsonencode(local._mon_placement_values["grafana"]) : (
      length(local.monitoring_node_selector) > 0 ? jsonencode({ nodeSelector = local.monitoring_node_selector }) : "{}"
    )),
    length(local.grafana_resources) > 0 ? { resources = local.grafana_resources } : {},
    local.grafana_oidc_values, # Zitadel SSO, see grafana_oidc.tf
  )

  # Pin Alertmanager's externalUrl (from the gitignored monitoring config)
  # so notification links — the email "View in Alertmanager" button and
  # generator URLs — resolve to the browser-reachable host instead of the
  # in-cluster Service name. Requires the matching `alertmanager` route +
  # `config/components/alertmanager.yaml`. Empty config => {} => chart
  # default (unchanged), so this is a no-op until an operator opts in.
  #
  # Plus, with `monitoring.route_builtin_alerts`, the root route that delivers
  # the built-in alerts and the push Secret it mounts
  # (alertmanager_default_route.tf).
  monitoring_alertmanager_extra_values = merge(
    local.alertmanager_builtin_route_values,
    length(local.alertmanager_spec_values) > 0 ? { alertmanagerSpec = local.alertmanager_spec_values } : {},
  )

  # Same treatment for Prometheus — pins prometheusSpec.externalUrl so a
  # metric alert's "Source" link resolves to the browser-reachable host
  # instead of the in-cluster Service. Needs the `prometheus` route +
  # component. Empty config => {} => chart default (unchanged).
  monitoring_prometheus_memory_request = local.prometheus_memory_request

  # `monitoring.head_series_budget`: PrometheusHeadSeriesOverBudget fires
  # above it (0 = no alert). On k3s the module also stores the control
  # plane's metrics once instead of twice and guards that.
  monitoring_head_series_budget = try(local.platform.monitoring.head_series_budget, 0)
  # Apiserver histograms no rule or dashboard reads (`monitoring.apiserver_drop_metrics`).
  monitoring_apiserver_drop_metrics = try(local.platform.monitoring.apiserver_drop_metrics, [])
  # Built-in chart rules switched off (`monitoring.disabled_builtin_rules`):
  # not evaluated at all, unlike `muted_builtin_alerts`, which still fire.
  monitoring_disabled_default_rules = try(local.platform.monitoring.disabled_builtin_rules, [])
  # Host directory node-exporter's textfile collector reads
  # (`monitoring.node_exporter_textfile_dir`), for metrics published by
  # host-side scripts. Empty = collector off.
  monitoring_node_exporter_textfile_dir = try(local.platform.monitoring.node_exporter_textfile_dir, "")

  monitoring_prometheus_extra_values = merge(
    length(local.prometheus_spec) > 0 ? { prometheusSpec = local.prometheus_spec } : {},
    # Several replicas behind one Service: keep a client (Grafana) on one
    # replica, so a dashboard does not jump between slightly different data.
    local._mon_replicas["prometheus"] > 1 ? { service = { sessionAffinity = "ClientIP" } } : {},
  )
}

locals {
  alertmanager_spec_values = merge(
    try(local.platform.monitoring.alertmanager_external_url, "") != "" ? { externalUrl = local.platform.monitoring.alertmanager_external_url } : {},
    local.alertmanager_builtin_spec,
    jsondecode(local._mon_placed["alertmanager"] ? jsonencode(local._mon_placement_values["alertmanager"]) : "{}"),
  )

  # Optional placement per component (`monitoring.placement.<component>`):
  #   nodes:       [node names]  -> required node affinity on the hostname
  #   tolerations: [...]          -> e.g. to land on tainted (edge) nodes
  #   replicas:    N              -> Prometheus / Alertmanager only; with
  #                                  N > 1 each replica on its own node
  # Prometheus replicas are independent (each scrapes everything, own
  # storage); the operator drops the replica label from alerts, so
  # Alertmanager, itself clustered, sends each alert once.
  _mon_placement = try(local.platform.monitoring.placement, {})
  _mon_placed    = { for c in ["prometheus", "alertmanager", "grafana"] : c => length(try(local._mon_placement[c], {})) > 0 }
  _mon_replicas  = { for c in ["prometheus", "alertmanager"] : c => tonumber(try(local._mon_placement[c].replicas, 1)) }
  _mon_placement_values = {
    for c in ["prometheus", "alertmanager", "grafana"] : c => merge(
      length(try(local._mon_placement[c].nodes, [])) > 0 ? {
        affinity = {
          nodeAffinity = {
            requiredDuringSchedulingIgnoredDuringExecution = {
              nodeSelectorTerms = [{
                matchExpressions = [{ key = "kubernetes.io/hostname", operator = "In", values = local._mon_placement[c].nodes }]
              }]
            }
          }
        }
      } : {},
      length(try(local._mon_placement[c].tolerations, [])) > 0 ? { tolerations = local._mon_placement[c].tolerations } : {},
      c != "grafana" && try(local._mon_placement[c].replicas, null) != null ? { replicas = tonumber(local._mon_placement[c].replicas) } : {},
      c != "grafana" && try(tonumber(local._mon_placement[c].replicas), 1) > 1 ? { podAntiAffinity = "hard" } : {},
    )
  }

  # Optional placement for Prometheus + Grafana (`monitoring.node_selector`),
  # and a PVC for Prometheus (`monitoring.prometheus_storage_size`). Without
  # the PVC the TSDB lives in an emptyDir and every Prometheus restart drops
  # the whole retention window. The PVC uses the cluster default
  # StorageClass; with a node-local class, keep `node_selector` set so the
  # pod and its volume stay on the same node.
  monitoring_node_selector = try(local.platform.monitoring.node_selector, {})
  prometheus_storage_size  = try(local.platform.monitoring.prometheus_storage_size, "")
  # `monitoring.prometheus_memory_request` (default = the addons module's)
  # and `monitoring.grafana_resources` (chart `grafana.resources` shape).
  prometheus_memory_request = try(local.platform.monitoring.prometheus_memory_request, "512Mi")
  grafana_resources         = try(local.platform.monitoring.grafana_resources, {})
  prometheus_spec = merge(
    try(local.platform.monitoring.prometheus_external_url, "") != "" ? { externalUrl = local.platform.monitoring.prometheus_external_url } : {},
    # `monitoring.placement.prometheus` wins over the shared node_selector.
    jsondecode(local._mon_placed["prometheus"] ? jsonencode(local._mon_placement_values["prometheus"]) : (
      length(local.monitoring_node_selector) > 0 ? jsonencode({ nodeSelector = local.monitoring_node_selector }) : "{}"
    )),
    local.prometheus_storage_size != "" ? {
      storageSpec = {
        volumeClaimTemplate = {
          spec = {
            accessModes = ["ReadWriteOnce"]
            resources   = { requests = { storage = local.prometheus_storage_size } }
          }
        }
      }
    } : {},
  )
}

# =============================================================================
# Layer 3: Projects — one entry per domain × env combination.
# =============================================================================
locals {
  # Further Postgres cluster per project ("" = the platform's Postgres).
  project_pg_cluster = { for k, p in local.projects : k => try(p.shared_services.postgres.cluster, "") }
}

module "project" {
  for_each = local.projects

  source     = "./modules/project"
  depends_on = [module.addons, kubernetes_namespace_v1.platform, module.mysql, module.postgres, module.redis, module.ollama]

  providers = {
    kubernetes = kubernetes
    kubectl    = kubectl
    random     = random
    zitadel    = zitadel
  }

  project_config = each.value

  # Components on a Piraeus class only go where its volumes can attach.
  volume_node_labels = module.piraeus.volume_node_labels
  # Components with volumes on a LINSTOR class prefer its storage nodes.
  volume_preferred_node_selectors = module.piraeus.volume_preferred_node_selectors

  pod_security_enforce = each.value.pod_security_enforce
  components           = local.components
  default_limits       = local.default_limits
  volume_base_path     = var.host_volume_path

  # Serialised parent context from `terraform-null-label` (see
  # `_label.tf`). The project module chains its own `project_label`
  # off this context, and per-feature labels inside the module
  # (chart_oidc, pg credentials, postgres extras, …) chain in turn
  # off the project label. Tags accumulate down the tree; ids stay
  # under per-module explicit control.
  context = module.platform_label.context

  # Argo CD wiring — the project module emits an AppProject + one
  # bootstrap Application per `argocd_bootstraps:` entry in the domain
  # yaml, plus DNS+tunnel records per `argocd_hostnames:` entry. All
  # three propagate from the per-env block in the domain yaml; empty
  # values short-circuit the resources. Multi-entry bootstraps let
  # multiple chart repos share one project namespace (e.g. a backend
  # chart + a frontend chart deployed via separate Applications into
  # the same `phost-…` namespace).
  argocd_namespace   = local.platform.services.argocd.enabled ? local.platform.services.argocd.namespace : ""
  argocd_hostnames   = try(each.value.argocd_hostnames, {})
  argocd_bootstraps  = try(each.value.argocd_bootstraps, {})
  argocd_helm_repos  = try(each.value.argocd_helm_repos, {})
  shared_services    = try(each.value.shared_services, {})
  secrets            = try(each.value.secrets, {})
  git_deploy_keys    = try(each.value.git_deploy_keys, {})
  image_pull_secrets = try(each.value.image_pull_secrets, {})
  chart_oidc_apps    = try(each.value.chart_oidc_apps, {})

  gcp_wif_service_accounts = try(each.value.gcp_wif_service_accounts, {})
  volume_claims            = try(each.value.volume_claims, {})

  # NetworkPolicy presets (network_policies.tf at the root has the targets).
  network_policies = try(each.value.network_policies, {})
  # The `postgres` preset reaches the project's own cluster.
  network_policy_targets = local.project_pg_cluster[each.key] == "" ? local.network_policy_targets : merge(local.network_policy_targets, {
    postgres = { namespace = local.postgres.namespace, pod_labels = { "cnpg.io/cluster" = local.project_pg_cluster[each.key] } }
  })

  # Operator-supplied literal data for entries declared in this
  # project's `secrets:` map. When a `secrets:<name>` entry's name
  # appears as a top-level key in `var.operator_secret_values`, the
  # engine writes those literal values into the Secret instead of
  # generating a random shared value. Plumbed at root level (one
  # map shared across every project), filtered down per-project on
  # the module side.
  operator_secret_values = var.operator_secret_values

  # Shared-service endpoints. Each module's outputs collapse to null
  # when its own `enabled` flag is off, so the preconditions in
  # modules/project can reject any component that asks for a disabled
  # service with a clear error rather than a silent mis-deploy.
  mysql_namespace = module.mysql.namespace
  mysql_host      = module.mysql.host
  # `shared_services.postgres.cluster: <name>` puts the project's databases
  # on one of `services.cnpg.extra_clusters` (cnpg.tf) instead; an unknown
  # name fails the plan.
  postgres_namespace        = local.postgres.namespace
  postgres_host             = local.project_pg_cluster[each.key] == "" ? local.postgres.host : local.cnpg_extra_endpoints[local.project_pg_cluster[each.key]].host
  postgres_superuser_secret = local.project_pg_cluster[each.key] == "" ? local.postgres.superuser_secret_name : local.cnpg_extra_endpoints[local.project_pg_cluster[each.key]].superuser_secret_name
  redis_namespace           = module.redis.namespace
  redis_acl_namespace       = module.redis.acl_namespace
  redis_host                = module.redis.host
  ollama_url                = module.ollama.url

  # GCP Workload Identity Federation — cluster-wide audience the
  # operator's WIF pool provider expects. Empty string disables
  # component-level wiring (default).
  gcp_wif_pool_provider_audience = local.platform.services.gcp_wif.pool_provider_audience

  # Zitadel — issuer URL is null when `services.zitadel.enabled = false`,
  # which trips the project-level check on any `kind: app` component
  # that opted into oidc. `zitadel_org_id` flows from the root-owned
  # `data.zitadel_orgs.platform_org` so the per-app modules under
  # `module.project` don't have to query Zitadel themselves (which
  # would re-introduce the data-source-defer cascade described on
  # `resource "zitadel_default_login_policy"` in zitadel.tf).
  zitadel_org_id                 = local.platform.services.zitadel.enabled ? data.zitadel_orgs.platform_org["enabled"].ids[0] : ""
  zitadel_issuer_url             = local.platform.services.zitadel.enabled ? "https://${local.platform.services.zitadel.external_domain}" : null
  zitadel_provider_authenticated = var.zitadel_pat != ""

  # Cross-namespace ForwardAuth middleware ref. Null when Zitadel is
  # off — the project-level check rejects `auth: zitadel` on any
  # component before the IngressRoute generation is reached.
  oauth2_proxy_middlewares = module.oauth2_proxy.middleware_refs

  # Platform-wide `errors` middleware (root-owned) that swaps
  # Traefik's default `no available server` body for the branded
  # fallback page on 502/503/504. Appended to every tenant
  # IngressRoute's middleware chain.
  fallback_errors_middleware = {
    name      = "traefik-fallback-errors"
    namespace = "ingress-controller"
  }

  # Tenant-scoped Vault role created by module.vault (vso_tenants).
  vault_tenant_role = local.platform.services.vault.enabled ? "vso-tenant-${each.value.slug}" : ""
}
