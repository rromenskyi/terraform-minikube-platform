locals {
  # Platform-service config. `config/platform.yaml` is gitignored; the
  # repo ships `.example` with every service off. Schema is
  # `services.<name>` → object; every field is optional and falls back
  # to the default below. Missing file = full defaults.
  _platform_defaults = {
    services = {
      # Pod-placement defaults — each shared service accepts
      # `node_selector` (map<string,string>) and `tolerations`
      # (list<toleration>) as optional yaml keys. Both empty by
      # default so the scheduler keeps current behaviour. See README
      # "Pod placement" for the shape; consumed by every service's
      # *.tf wiring file via `local.platform.services.X.<key>`.
      mysql = {
        enabled           = false
        node_selector     = {}
        tolerations       = []
        resources         = null # null = module default
        storage_class     = ""   # "" = hostPath under host_volume_path
        storage_seed_node = ""   # node with the old hostPath datadir (one-time copy)
      }
      postgres = {
        enabled       = false
        node_selector = {}
        tolerations   = []
        # single = one server (modules/postgres); cnpg = the CloudNativePG
        # cluster (`services.cnpg`), see postgres.tf.
        engine = "single"
        # Service clients connect to; the superuser Secret is
        # `<service_name>-superuser`. Same for either engine.
        service_name = "postgres"
      }
      # CloudNativePG: a highly available Postgres cluster (modules/cnpg);
      # clients use it with `postgres.engine = cnpg`.
      cnpg = {
        enabled      = false
        name         = "pg"
        instances    = 2
        nodes        = [] # hostnames the instances may use; empty = any node
        synchronous  = true
        storage_size = "20Gi"
        # Requests/limits of each Postgres container (both clusters); empty
        # keeps the module defaults (requests 100m/256Mi, limits 1/1Gi).
        # Give each map whole: `limits: {memory: 2Gi}` alone drops the CPU
        # limit. A change rolls both clusters (replicas, then the primary).
        # A backend that outgrows the limit is OOM-killed with the whole
        # instance, which on the primary means a failover.
        resources = {}
        # Extra postgresql.conf parameters (shared_buffers, work_mem, ...).
        parameters = {}
        # Seconds the primary waits for clients to leave before a fast
        # shutdown on a restart/roll (operator default 180 = 3 min of
        # write downtime per roll).
        smart_shutdown_timeout = 180
        # Seconds barman-cloud waits on a read from the backup store before
        # retrying (barman default 60); see modules/cnpg.
        backup_read_timeout = 60
        # A second cluster copying this one, e.g. on another site's nodes:
        # { name, instances, nodes, tolerations, storage_size, resources,
        #   parameters }; null = none.
        replica_cluster = null
        # Which cluster takes writes (`name` or `replica_cluster.name`);
        # empty = `name`. Changing it is a failover (modules/cnpg README).
        primary_cluster = ""
        # Under the `services.backup` bucket; empty bucket = no backups.
        backup_prefix    = "cnpg"
        backup_retention = "30d"
        backup_schedule  = "0 0 2 * * *" # six fields, seconds first
        # One-off copy of every database and role from the single server
        # (modules/cnpg `sync`, only with `postgres.engine = single`): a Job
        # per `sync_run` id; empty = none.
        # `sync_mode`: rehearsal | cutover (freezes the source first) | thaw.
        sync_run  = ""
        sync_mode = "rehearsal"
        # Declarative roles on the primary (CNPG `spec.managed.roles`), each
        # optionally delivering its connection URL as a Secret to a namespace
        # for the consumer that creates databases. Items:
        # { name, createdb, createrole, login, connection_limit,
        #   url_secret: { namespace, name, key, database } | null }.
        managed_roles = []
        # Further, independent clusters (cnpg.tf), keyed by cluster name, e.g.
        # on other nodes or storage. A project uses one with
        # `shared_services.postgres.cluster: <name>` in its domain yaml. Items:
        # { instances, nodes, synchronous, storage_class, storage_size,
        #   resources, parameters, backup_prefix,
        #   sync: { run, mode, databases, timeout } }; `sync` copies databases
        # from the platform's Postgres (modules/cnpg `sync`).
        extra_clusters = {}
      }
      redis = {
        enabled       = false
        storage_class = ""
        node_selector = {}
        tolerations   = []
        affinity      = {}
        sentinel      = {}
      }
      ollama = {
        enabled        = false
        models         = []
        memory_request = "4Gi"
        memory_limit   = "16Gi"
        cpu_request    = "200m"
        cpu_limit      = "10"
        context_length = null # null = module default
        # Optional GPU offload. Default null = CPU-only StatefulSet.
        # Override in config/platform.yaml with the full object shape
        # (image, device_path, supplemental_groups, env) — see
        # platform.yaml.example for the expected keys and a worked
        # Intel Arc + Vulkan example.
        gpu           = null
        node_selector = {}
        tolerations   = []
        affinity      = {}
      }
      vault = {
        enabled                             = false
        hostname                            = ""
        storage_class                       = ""
        vault_config_operator_chart_version = "v1.0.7"
      }
      argocd = {
        enabled       = false
        hostname      = ""
        namespace     = "argocd"
        node_selector = {}
        tolerations   = []
        # Chart-shaped `controller.resources`; {} = chart default.
        controller_resources = {}
        built_from_apps      = []
        # KV-v2 path with the Slack webhook (key `slack-webhook`); "" = no
        # Slack deploy notifications.
        slack_notifications_vault_path = ""
      }
      # Maintenance window defaults = the addons module's (reboot any time,
      # any day, UTC). Operators narrow it in config/platform.yaml —
      # `time_zone` makes the window wall-clock regardless of each node's
      # own OS timezone.
      kured = {
        enabled     = false
        time_zone   = "UTC"
        start_time  = "00:00"
        end_time    = "23:59"
        reboot_days = ["su", "mo", "tu", "we", "th", "fr", "sa"]
        # Alert names that hold reboots while firing (see main.tf). Empty = no
        # check. Pick alerts that mean "not recovered yet" (storage resync,
        # database replica down, node NotReady), not ones that fire for days.
        blocking_alerts = []
      }
      # Cluster log aggregation — VictoriaLogs store + Vector collector +
      # Grafana datasource (see modules/logging). Time-retained, searchable
      # logs in the existing Grafana, replacing node-local kubelet rotation.
      logging = {
        enabled          = false
        namespace        = "monitoring"
        retention_period = "30d"
        storage_class    = "longhorn"
        storage_size     = "50Gi"
        node_selector    = {}
        # Empty = store + collector only (no alerting). Set to a LOCAL mailbox
        # (e.g. an @example.com address Stalwart delivers without auth) to
        # wire vmalert LogsQL alerts → Alertmanager → email.
        alert_email = ""
        # From address and EHLO FQDN for alert mail; both required with
        # alert_email (Stalwart rejects a non-FQDN EHLO).
        smtp_from  = ""
        smtp_hello = ""
        # Operator-defined alert rules, MERGED on top of the generic default
        # set (`local._default_alert_rules`) by logging.tf — so the yaml only
        # lists ADDITIONS (e.g. app-specific substrings), not the defaults.
        alert_rules = {}
      }
      # Optional Cloudflare DNS-01 ACME solver — adds a second solver to
      # the Let's Encrypt ClusterIssuers gated by `dns_zones`. HTTP-01
      # stays the default for hosts outside those zones. Required for
      # Certificates whose hosts can't satisfy HTTP-01 (direct LB
      # endpoints with no port-80 listener — UDP/raw-TCP services bound
      # to a MetalLB VIP). Reuses the operator's existing
      # `TF_VAR_cloudflare_api_token` (no separate scoped token to
      # provision); the engine emits a Secret in `cert-manager` namespace
      # that addons references.
      dns01_cloudflare = {
        enabled   = false
        dns_zones = []
      }
      longhorn = {
        enabled       = false
        replica_count = 3
        # Longhorn's cluster-autoscaler mode (modules/longhorn
        # cluster_autoscaler_enabled): set when an autoscaled node pool
        # runs Longhorn components.
        cluster_autoscaler_enabled = false
        backup_b2_region           = ""
        tolerations                = []
        tag_pools                  = {}
      }
      # cluster-autoscaler + plugpool for node pools with `autoscaling` and
      # `power` (cluster_autoscaler.tf). node_selector must keep the pod off
      # those pools, on a node that reaches the plugs.
      cluster_autoscaler = {
        enabled       = false
        namespace     = "cluster-autoscaler"
        node_selector = {}
        tolerations   = []
      }
      keda = {
        enabled       = false
        namespace     = "keda"
        version_pin   = "2.21.2"
        node_selector = {}
        tolerations   = []
      }
      samba = {
        enabled          = false
        namespace        = "nas"
        image            = "ghcr.io/servercontainers/samba:a3.24.4-s4.23.8-r0"
        storage_class    = ""
        size             = "100Gi"
        node_hostnames   = []
        load_balancer_ip = ""
        address_pool     = ""
        allowed_networks = []
        users            = {}
        vault_path       = "platform/samba/accounts"
        shares           = []
        seed             = null
        seed_image       = "instrumentisto/rsync-ssh:alpine3.23-r3"
        failover_seconds = 30
        # Inline writes by default (modules/samba `async_writes`).
        async_writes = false
        # An override replaces the whole object (shallow merge): give both
        # maps, each in full (a cpu entry left out is dropped, not kept).
        resources = {
          requests = { cpu = "100m", memory = "256Mi" }
          limits   = { cpu = "2", memory = "2Gi" }
        }
      }
      # Cameras recorded by Frigate (modules/nvr). `frigate_config` is
      # Frigate's config.yml as an object; credentials are {FRIGATE_*}
      # placeholders filled from `vault_path`.
      nvr = {
        enabled         = false
        namespace       = "nvr"
        image           = "ghcr.io/blakeblackshear/frigate:0.18.4@sha256:8fb6d291e58e6ace8bf597a88090b54a4227f01f52573f3c7aec421e3de9821b"
        storage_class   = ""
        recordings_size = "500Gi"
        config_size     = "5Gi"
        shm_size        = "256Mi"
        cache_size      = "1Gi"
        resources = {
          requests = { cpu = "1", memory = "1Gi" }
          limits   = { cpu = "8", memory = "4Gi" }
        }
        quota          = { cpu = "10", memory = "6Gi" }
        node_selector  = {}
        tolerations    = []
        vault_path     = "platform/cameras"
        frigate_config = {}
        # Who may reach Frigate's pod: the ingress controller and Prometheus.
        ingress_from_namespaces = ["ingress-controller", "monitoring"]
        volume_full_threshold   = 0.85
      }
      metallb = {
        enabled                  = false
        controller_node_selector = {}
        controller_tolerations   = []
        speaker_node_selector    = {}
        speaker_tolerations      = []
        pools                    = {}
        shared_ip_annotations    = {}
      }
      minio = {
        enabled       = false
        storage_class = ""
        storage_size  = "50Gi"
        node_selector = {}
        tolerations   = []
        distributed   = {}
        buckets       = {}
      }
      github_runners = {
        enabled                  = false
        chart_version            = "0.15.1" # controller and scale sets must match
        controller_node_selector = {}
        controller_tolerations   = []
        scale_sets               = {}
      }
      coredns = {
        host_overrides  = {}
        zone_forwarders = {}
        replicas        = 0 # 0 = k3s default (1); see coredns_replicas.tf
      }
      # Kubernetes access for an external CI (ci_access.tf): a ServiceAccount
      # with cluster-admin; `api_servers` = API URLs the CI reaches.
      ci_access = {
        enabled     = false
        name        = "platform-ci"
        api_servers = []
      }
      # DNS cache on every node in front of CoreDNS (node_local_dns.tf).
      node_local_dns = {
        enabled       = false
        serve_stale   = "1h"
        node_selector = {} # empty = every node
      }
      traefik_public = {
        enabled = false
        pools   = {}
      }
      cluster_oidc = {
        enabled           = false
        external_hostname = ""
        node_selector     = {}
        tolerations       = []
      }
      # Cluster-wide constants for GCP Workload Identity Federation.
      # `pool_provider_audience` must equal the full WIF pool provider
      # path the operator configured GCP-side (the same string GCP STS
      # validates against incoming projected SA token `aud` claims).
      # One audience per cluster — per-binding parameterisation is not
      # needed; the only per-component value is the impersonated GCP
      # SA email, which lives on each component yaml under `gcp_wif:`.
      # Disabled (empty audience) is the default; component-level
      # opt-in fails a plan-time check when the audience is empty.
      gcp_wif = {
        pool_provider_audience = ""
      }
      gpu_dra = {
        enabled         = false
        namespace       = "gpu-dra"
        image           = "ghcr.io/ipsupport-llc/dra-driver-dri:0.4.0@sha256:47dd80a7c49c6690175849923c8f128d720b5bc59905e093879605cc5d8766c5"
        driver_name     = ""
        node_selector   = { gpu = "dri" }
        vram_reserve    = "256Mi"
        device_shares   = 0
        rescan_interval = "30s"
      }
      # Piraeus Datastore: LINSTOR/DRBD block storage with CSI.
      piraeus = {
        enabled                     = false
        namespace                   = "piraeus-datastore"
        operator_chart_version      = "2.12.1"
        node_selector               = {}
        node_hostnames              = []
        csi_controller_replicas     = 1
        satellite_properties        = {}
        nfs_server_node_hostnames   = []
        nfs_server_node_pools       = []
        node_hostname_pools         = []
        controller_properties       = {}
        control_plane_node_selector = {}
        host_network                = true
        drbd_loader_mode            = "deps_only"
        storage_pools               = []
        storage_classes             = []
        monitoring                  = false
      }
      seafile = {
        enabled            = false
        namespace          = "seafile"
        image_tag          = "14.0.13"
        external_hostname  = ""
        admin_email        = ""
        storage_class      = "longhorn"
        storage_layout     = "root" # "data": layout per modules/volume-seed
        storage_seed_class = ""     # class of the old seafile-data PVC to copy from
        storage_size       = "100Gi"
        timezone           = "Etc/UTC"
        cpu_request        = "200m"
        cpu_limit          = "2"
        memory_request     = "512Mi"
        memory_limit       = "2Gi"
        node_selector      = {}
        tolerations        = []
      }
      security_scan = {
        enabled                      = false
        trivy_operator_chart_version = "0.38.1"
        node_selector                = {}
        extra_target_namespaces      = []
        service_monitor_enabled      = false
        alerts_enabled               = false
        alert_severities             = ["Critical"]
      }
      disk_health = {
        enabled  = false
        affinity = {}
      }
      node_health = {
        enabled = false
        dry_run = true
      }
      backup = {
        enabled            = false
        postgres_databases = []
        mysql_databases    = []
        pv_paths           = []
        pv_node_selector   = {}
        pv_tolerations     = []
        schedule_postgres  = "0 3 * * *"
        schedule_mysql     = "15 3 * * *"
        schedule_redis     = "30 3 * * *"
        schedule_vault     = "45 3 * * *"
        schedule_pv        = "0 4 * * 0"
        schedule_prune     = "0 5 * * 0"
        # backup-verify: extra snapshot tags and their max age in hours,
        # e.g. { operator-config = 26 } for `./tf backup-config` pushes.
        freshness_max_age_hours = {}
        retention_keep_daily    = 7
        retention_keep_weekly   = 4
        retention_keep_monthly  = 6
      }
      zitadel = {
        enabled              = false
        external_domain      = ""
        first_admin_email    = ""
        first_admin_username = "zitadel-admin"
        login_policy = {
          allow_register          = false
          allow_external_idp      = true
          allow_username_password = true
        }
        # Instance-wide OIDC token lifetimes. Defaults match
        # Zitadel's bundled defaults (12h access/id, 30d refresh,
        # 7d idle) so a clean install lands the same shape upstream
        # ships. Override to shorten — e.g. 5m access keeps OIDC
        # consumers re-fetching `/userinfo` close to the IdP's
        # current state, so role-grant changes (Zitadel UI / TF /
        # API) propagate to consumers (Stalwart, chat, ArgoCD)
        # within the access-token lifetime instead of being stuck
        # on stale tokens until LRU eviction or pod restart.
        oidc_settings = {
          access_token_lifetime         = "12h"
          id_token_lifetime             = "12h"
          refresh_token_expiration      = "720h"
          refresh_token_idle_expiration = "168h"
        }
        # Provider transport — how the Zitadel TF provider (gRPC)
        # reaches the Zitadel API. Default = `public`: provider hits
        # the real ExternalDomain over HTTPS, which works on any
        # reasonable ingress chain that forwards HTTP/2 trailers.
        # Override to `port_forward` only on infra where the proxy
        # strips gRPC trailers (Cloudflare pure-proxy mode is the
        # known offender) — `./tf` wrapper detects the mode and runs
        # `kubectl port-forward svc/zitadel 8080:8080` for the apply
        # window. Both modes send `x-zitadel-instance-host:
        # external_domain` so Zitadel multi-tenant routing matches.
        provider = {
          mode     = "public"
          host     = "" # empty = use external_domain
          port     = 443
          insecure = false
        }
        node_selector = {}
        tolerations   = []
      }
      # Defaults for the planned `services.platform_dash` block. Not
      # consumed yet — the dashboard currently lives as a tenant
      # component under `config/domains/<domain>.yaml`. Scaffolding
      # for a future refactor that promotes the dashboard to
      # first-class platform infra (its own ns + module).
      platform_dash = {
        enabled  = false
        image    = ""
        replicas = 1
        hostname = ""
        resources = {
          requests = { cpu = "100m", memory = "128Mi" }
          limits   = { cpu = "500m", memory = "512Mi" }
        }
        node_selector = {}
        tolerations   = []
        # Extra container env (name → value); not for secrets.
        env = {}
      }
      addons = {
        # Pod-placement + workload-kind override for the bundled
        # `terraform-k8s-addons` Traefik release. All three are
        # opt-in — leaving defaults preserves the chart's stock
        # `Deployment` with no toleration / nodeSelector.
        traefik_deployment_kind = null
        traefik_tolerations     = []
        traefik_node_selector   = {}
      }
      buildkitd = {
        # Cluster-internal BuildKit daemon for self-hosted runner
        # image builds. Disabled by default — opt in only when ARC
        # runners need a remote buildx driver.
        #
        # Trust model: CERN userns pattern. Container runs
        # `privileged: true` BUT under `hostUsers: false`, so the
        # privileged uid 0 inside the container is remapped to an
        # unprivileged uid on the host (kernel userns isolation).
        # See `buildkitd.tf` header for the full rationale.
        #
        # `host_path` is the cluster-node directory the cache slabs
        # land in (hostPath volume — survives Pod restarts but not
        # node moves; buildkitd is a single-replica daemon so node
        # affinity via `node_selector` keeps the cache pinned).
        # `mount_path` is the in-container path; defaults to the
        # rootful buildkit data dir.
        #
        # Readiness-probe knobs are exposed because the default
        # `period_seconds = 10` + `timeout_seconds = 1` killed the
        # Pod mid-build on busy clusters (`buildctl debug workers`
        # contends with the active build for the OCI worker lock).
        # Defaults below are the values that survived a real ARC
        # build cycle on this cluster.
        enabled   = false
        image_tag = "v0.35.2"
        host_path = "/data/vol/buildkit-cache"
        # Non-empty = the cache on a PVC of this class (`storage_size`)
        # instead of `host_path`, so it follows the Pod across nodes.
        storage_class                   = ""
        storage_size                    = "100Gi"
        mount_path                      = "/var/lib/buildkit"
        cpu_request                     = "200m"
        cpu_limit                       = "4"
        memory_request                  = "512Mi"
        memory_limit                    = "8Gi"
        readiness_initial_delay_seconds = 5
        readiness_period_seconds        = 60
        readiness_timeout_seconds       = 15
        readiness_failure_threshold     = 5
        node_selector                   = {}
        tolerations                     = []
        # Namespaces allowed to reach the daemon on top of the GitHub
        # runner scale sets' namespaces (e.g. an in-cluster build
        # controller that is not an ARC runner).
        extra_client_namespaces = []
      }

      # Cloudflare tunnel ingress (cloudflare.tf). `fallback_service` is
      # the catch-all rule for hostnames no other rule matches; the
      # default answers 404 at the edge. Point it at Traefik (e.g.
      # `http://traefik.ingress-controller.svc.cluster.local:80`) when a
      # wildcard DNS record sends a whole domain into the tunnel and
      # Traefik's own routes decide.
      cloudflare_tunnel = {
        fallback_service = "http_status:404"
      }

      # AirLLM — LLM gateway deployed from its public Helm chart (airllm.tf).
      # Environment specifics (hostname, zone, VIP) come from the gitignored
      # config/platform.yaml; these defaults keep the service off until then.
      airllm = {
        enabled            = false
        namespace          = "airllm"
        hostname           = ""
        cloudflare_zone_id = ""
        public_ip          = ""
        # "main" (default) = continuous: Argo CD tracks the app repo's main
        # and reads deploy/argocd/values-main.yaml, the image digests that
        # repo's CI commits after every green build — a merge there is the
        # rollout, no TF touch. A tag (vX.Y.Z) pins that release instead:
        # values-main.yaml is left out and an empty image_tag follows the
        # tag's appVersion.
        chart_revision = "main"
        image_tag      = ""
        # Upstream chart repository (public). Override to run a fork.
        repo_url = "https://github.com/ipsupport-llc/ipsupport-airllm.git"
        # Node selector for the gateway pods (both replicas). Empty lets them
        # land on any node; set it to keep the voice path off nodes far from
        # its datastores and model servers.
        node_selector = {}
        # GCP Workload Identity Federation: the SA the pod impersonates so the
        # gateway's `vertex` provider mints OAuth2 tokens as its own cloud
        # identity, with no service-account key stored anywhere. Empty (default)
        # leaves the chart's block off. The pool coordinates are NOT repeated
        # here — airllm.tf derives them from `services.gcp_wif`.
        google_service_account = ""
        # Gateway replicas (see modules/airllm `replicas`).
        replicas = 2
      }

      # A second AirLLM instance for development (airllm.tf), next to the one
      # above: own namespace, hostname, database and Redis index; by default
      # it tracks main while the instance above pins a release tag.
      airllm_dev = {
        enabled            = false
        namespace          = "airllm-dev"
        hostname           = ""
        cloudflare_zone_id = ""
        public_ip          = ""
        chart_revision     = "main"
        image_tag          = ""
        node_selector      = {}
        replicas           = 1
        # Redis database index; the app's keys always start with `air:`, so
        # it must differ from the other instance's (0).
        redis_db = 1
        # Copy the other instance's database once, while this one is still
        # empty. It then also shares that instance's master key, because the
        # copied provider credentials are encrypted with it.
        seed_from_airllm = false
        # Log in through Zitadel (needs services.zitadel and a hostname)
        # instead of local accounts. Zitadel roles `airllm_dev_admin` /
        # `airllm_dev_user`, granted in the `airllm-dev` project, map to
        # the app's roles.
        oidc                   = false
        google_service_account = ""
      }

      # Speaches — self-hosted OpenAI-compatible STT/TTS server
      # (github.com/speaches-ai/speaches). CPU-only: upstream only ships
      # CPU/CUDA variants, no Intel GPU/Vulkan backend, so this doesn't
      # compete with Ollama for the GPU. Internal-only by default (no
      # hostname) — reached in-cluster as an OpenAI-compatible audio
      # provider target, e.g. by AirLLM.
      speaches = {
        enabled = false
        # NOT a k8s Namespace — the actual k8s namespace is hardcoded to
        # the shared `platform` one (speaches.tf uses
        # kubernetes_namespace_v1.platform directly, same as ollama/
        # airllm's postgres-setup Job). This only names the hostPath
        # subdirectory under host_volume_path for the model-cache PV.
        namespace     = "speaches"
        image         = "ghcr.io/speaches-ai/speaches:0.8.3-cpu@sha256:21e3df06d842fb7802ab470dd77c25f0e8c0d22950e8d8c6ae886e851af53ef8"
        storage_size  = "20Gi"
        node_selector = { "workload-tier" = "general" }
        cpu_request   = "200m"
        cpu_limit     = "2"
        # 4Gi OOMKilled (exit 137) loading faster-whisper-large-v3 for real
        # inference on CPU (confirmed live, 2026-08-30) — the ~3GB model
        # plus CTranslate2/ONNX runtime overhead needs real headroom beyond
        # just the on-disk model size.
        memory_request = "1Gi"
        memory_limit   = "8Gi"
        # Piper voices to download into the model cache on apply and smoke-
        # test with one synthesis each, by Piper voice name
        # (`<lang>_<REGION>-<name>-<quality>`, e.g. `en_US-amy-medium`).
        # Speaches loads a voice on first request either way; preloading
        # keeps the download off a caller's first turn and fails the apply
        # on a voice the registry does not carry.
        piper_voices = []
        # Seconds an idle model (Whisper, Piper, Kokoro alike — Speaches has
        # one setting for all) stays loaded; -1 never unloads. Loading a
        # Piper voice takes seconds, so a voice serving live calls wants -1,
        # at the cost of keeping every model it has used in memory.
        model_ttl_seconds = 300
        # Intra- and inter-op threads for ONNX sessions that do not pick
        # their own (Piper, Kokoro). 0 follows cpu_limit, rounded up. ONNX
        # Runtime otherwise starts one thread per node core, and under a
        # 2-CPU limit on a many-core node a 0.1 s Piper sentence took 2 s of
        # CFS throttling (scripts/speaches/sitecustomize.py).
        onnx_threads = 0
      }

      # whisper.cpp server on a Vulkan GPU (whisper.tf) — an OpenAI-shaped
      # transcription route for a Whisper model that should not run on the
      # CPU. Runs the operator-built image from images/whisper-server-vulkan.
      whisper = {
        enabled = false
        # hostPath subdirectory under host_volume_path for the model PV —
        # the k8s namespace is the shared `platform` one (same as speaches).
        namespace = "whisper"
        # Required when enabled: the image built from
        # images/whisper-server-vulkan (see its runbook).
        image = ""
        # GGML model fetched once into the model volume and verified by
        # sha256 on every pod start; the file is named after the URL's last
        # segment. large-v3-turbo q5_0: ~550 MB on disk, multilingual, near
        # large-v3 accuracy at a fraction of its decode cost. Override both
        # together — a URL without its checksum fails the init container.
        model_url    = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin"
        model_sha256 = "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2"
        storage_size = "2Gi"
        # CPU threads for the non-GPU parts of a decode (audio decoding,
        # mel spectrogram, sampling).
        threads = 4
        # Appended to the server's arguments. Language probabilities are off
        # by default: computing them costs an extra encoder pass per request,
        # and the detected language is still returned in `language`.
        extra_args = ["--no-language-probabilities"]
        # Required when enabled. Same device-access shape as
        # services.ollama.gpu — device_path, device_type (default
        # "CharDevice"), privileged (default true), supplemental_groups,
        # env — plus vulkan_device_id, the PCI `vendor:device` the
        # entrypoint pins Vulkan to (required while privileged).
        gpu = null
        # Required when enabled: the node that owns gpu.device_path.
        node_selector = {}
        cpu_request   = "500m"
        cpu_limit     = "4"
        # Model weights live in VRAM; host memory holds the HTTP buffers,
        # the decoded audio and Vulkan's staging copies.
        memory_request = "512Mi"
        memory_limit   = "2Gi"
      }

      # AI alert enrichment (alert_llm_enricher.tf) — adds an LLM-generated
      # diagnosis + action plan email alongside (never instead of) the
      # existing plain-text log-alert email. No-op unless
      # services.logging.alert_email is also set (nothing to attach a
      # webhook to otherwise). A tiny stdlib-only Python script, not a
      # built image — see scripts/alert-llm-enricher.py.
      alert_llm_enrichment = {
        enabled = false
        # LLM backend: "ollama" (Ollama /api/generate) or "openai" (an
        # OpenAI-compatible /chat/completions without an API key that
        # accepts chat_template_kwargs, e.g. llama.cpp or vLLM).
        api = "ollama"
        # Base URL; empty = the shared in-cluster Ollama. For "openai"
        # include the /v1 prefix.
        url = ""
        # Required when enabled. With the shared Ollama use the chat default
        # model: with OLLAMA_MAX_LOADED_MODELS=1 a different model evicts it
        # from VRAM on every alert.
        model = ""
        # Older name of `model`; used only when `model` is empty.
        ollama_model = ""
        # Language the diagnosis is written in (the email itself is English).
        language = "English"
        # Longest answer, in tokens.
        max_tokens = 900
        # The prompt is cut to this many characters, oldest log lines first.
        # Keep it well inside the model's context window, which also holds
        # the answer (~3 characters per token for log text): the default fits
        # an 8K-token Ollama context.
        prompt_char_budget = 16000
        # Operator runbook (Markdown) appended to the system prompt: the
        # cluster's layout, conventions, known noise. Path relative to the
        # repository root, e.g. "config/alert-runbook.md"; empty = none. It
        # lands in a ConfigMap and in Terraform state: no credentials in it.
        runbook_file = ""
        # Also send the diagnosis as an ntfy push to `monitoring.alert_push_url`
        # (when that is set).
        push = true
        # Alertmanager whose active alerts give the "what else is firing" picture.
        alertmanager_url = "http://kube-prometheus-stack-alertmanager.monitoring.svc.cluster.local:9093"
        cpu_request      = "50m"
        cpu_limit        = "500m"
        memory_request   = "64Mi"
        memory_limit     = "256Mi"
        # From address and EHLO FQDN for the enriched alert mail.
        smtp_from  = ""
        smtp_hello = ""
        # Security digest (needs services.security_scan): every this many
        # hours, read trivy-operator's VulnerabilityReports and the registries'
        # tags; when a finding or a newer tag appeared since the last digest,
        # mail LLM advice with the inventory of every running image (.xlsx)
        # and push the advice. Replaces the per-image ImageVulnerabilities
        # alert. 0 = off.
        security_digest_interval_hours = 0
        # Remind of images that could be updated but weren't after this many
        # days without a digest.
        security_digest_reminder_days = 7
      }
    }
  }
  _platform_file = "${path.module}/config/platform.yaml"
  # Decode the YAML string (file content, or "{}" when absent) — conditioning on
  # the string keeps the ternary's branch types consistent regardless of which
  # top-level keys the config declares, while still surfacing invalid-YAML errors.
  _platform_raw      = yamldecode(fileexists(local._platform_file) ? file(local._platform_file) : "{}")
  _platform_services = try(local._platform_raw.services, {})
  platform = {
    services = {
      mysql                = merge(local._platform_defaults.services.mysql, try(local._platform_services.mysql, {}))
      postgres             = merge(local._platform_defaults.services.postgres, try(local._platform_services.postgres, {}))
      cnpg                 = merge(local._platform_defaults.services.cnpg, try(local._platform_services.cnpg, {}))
      redis                = merge(local._platform_defaults.services.redis, try(local._platform_services.redis, {}))
      ollama               = merge(local._platform_defaults.services.ollama, try(local._platform_services.ollama, {}))
      zitadel              = merge(local._platform_defaults.services.zitadel, try(local._platform_services.zitadel, {}))
      vault                = merge(local._platform_defaults.services.vault, try(local._platform_services.vault, {}))
      argocd               = merge(local._platform_defaults.services.argocd, try(local._platform_services.argocd, {}))
      kured                = merge(local._platform_defaults.services.kured, try(local._platform_services.kured, {}))
      logging              = merge(local._platform_defaults.services.logging, try(local._platform_services.logging, {}))
      dns01_cloudflare     = merge(local._platform_defaults.services.dns01_cloudflare, try(local._platform_services.dns01_cloudflare, {}))
      longhorn             = merge(local._platform_defaults.services.longhorn, try(local._platform_services.longhorn, {}))
      keda                 = merge(local._platform_defaults.services.keda, try(local._platform_services.keda, {}))
      cluster_autoscaler   = merge(local._platform_defaults.services.cluster_autoscaler, try(local._platform_services.cluster_autoscaler, {}))
      samba                = merge(local._platform_defaults.services.samba, try(local._platform_services.samba, {}))
      nvr                  = merge(local._platform_defaults.services.nvr, try(local._platform_services.nvr, {}))
      metallb              = merge(local._platform_defaults.services.metallb, try(local._platform_services.metallb, {}))
      minio                = merge(local._platform_defaults.services.minio, try(local._platform_services.minio, {}))
      github_runners       = merge(local._platform_defaults.services.github_runners, try(local._platform_services.github_runners, {}))
      backup               = merge(local._platform_defaults.services.backup, try(local._platform_services.backup, {}))
      platform_dash        = merge(local._platform_defaults.services.platform_dash, try(local._platform_services.platform_dash, {}))
      addons               = merge(local._platform_defaults.services.addons, try(local._platform_services.addons, {}))
      buildkitd            = merge(local._platform_defaults.services.buildkitd, try(local._platform_services.buildkitd, {}))
      cloudflare_tunnel    = merge(local._platform_defaults.services.cloudflare_tunnel, try(local._platform_services.cloudflare_tunnel, {}))
      coredns              = merge(local._platform_defaults.services.coredns, try(local._platform_services.coredns, {}))
      node_local_dns       = merge(local._platform_defaults.services.node_local_dns, try(local._platform_services.node_local_dns, {}))
      ci_access            = merge(local._platform_defaults.services.ci_access, try(local._platform_services.ci_access, {}))
      cluster_oidc         = merge(local._platform_defaults.services.cluster_oidc, try(local._platform_services.cluster_oidc, {}))
      gcp_wif              = merge(local._platform_defaults.services.gcp_wif, try(local._platform_services.gcp_wif, {}))
      gpu_dra              = merge(local._platform_defaults.services.gpu_dra, try(local._platform_services.gpu_dra, {}))
      piraeus              = merge(local._platform_defaults.services.piraeus, try(local._platform_services.piraeus, {}))
      seafile              = merge(local._platform_defaults.services.seafile, try(local._platform_services.seafile, {}))
      security_scan        = merge(local._platform_defaults.services.security_scan, try(local._platform_services.security_scan, {}))
      disk_health          = merge(local._platform_defaults.services.disk_health, try(local._platform_services.disk_health, {}))
      node_health          = merge(local._platform_defaults.services.node_health, try(local._platform_services.node_health, {}))
      traefik_public       = merge(local._platform_defaults.services.traefik_public, try(local._platform_services.traefik_public, {}))
      airllm               = merge(local._platform_defaults.services.airllm, try(local._platform_services.airllm, {}))
      airllm_dev           = merge(local._platform_defaults.services.airllm_dev, try(local._platform_services.airllm_dev, {}))
      speaches             = merge(local._platform_defaults.services.speaches, try(local._platform_services.speaches, {}))
      whisper              = merge(local._platform_defaults.services.whisper, try(local._platform_services.whisper, {}))
      alert_llm_enrichment = merge(local._platform_defaults.services.alert_llm_enrichment, try(local._platform_services.alert_llm_enrichment, {}))
    }
    # Operator-supplied monitoring extras (gitignored config). Generic engine
    # in prometheus_rules.tf renders whatever is under `monitoring.prometheus_rules`
    # into a PrometheusRule — app/tenant-specific exprs stay out of tracked TF.
    monitoring = try(local._platform_raw.monitoring, {})
    # Operator gate allowlist (`forward_auth.allowed_emails` / `allowed_domains`).
    forward_auth = try(local._platform_raw.forward_auth, {})
    # NetworkPolicy preset targets only the operator knows (network_policies.tf):
    # `mail_relay_cidrs`, extra `internet_except` ranges.
    network_policies = try(local._platform_raw.network_policies, {})
    # Node pools (node_pools.tf): pool name => { nodes }.
    node_pools      = try(local._platform_raw.node_pools, {})
    node_pool_label = try(local._platform_raw.node_pool_label, "node-pool")
  }

  # Load raw domain configs from YAML files
  _domain_configs = {
    for f in fileset("${path.module}/config/domains", "*.yaml") :
    trimsuffix(basename(f), ".yaml") => yamldecode(file("${path.module}/config/domains/${f}"))
  }

  # Expand domain × env → one entry per project/env combination.
  # Key / namespace: "{prefix}{slug}-{env}"  (e.g. "phost-example-com-prod")
  # Hostname per route: "{host_prefix}.{domain}" literally, host_prefix ""
  # collapses to the apex domain. Env does NOT leak into the hostname; if
  # two envs of the same domain need distinct hostnames, the operator
  # picks the prefixes explicitly.
  #
  # YAML shape:
  #   envs is a MAP keyed by env name; each value carries `routes` —
  #   another map whose keys are host prefixes (e.g. "", "www", "api")
  #   and whose values are component names drawn from
  #   `config/components/`. One IngressRoute is emitted per component,
  #   grouping every route that points at that component into a single
  #   Host(...) || Host(...) match. Components are DECOUPLED from
  #   hostnames: the same component can serve multiple prefixes, and
  #   different prefixes can serve different components.
  projects = {
    for entry in flatten([
      for _, cfg in local._domain_configs : [
        for env_name, env_spec in try(cfg.envs, {}) : {
          key                = "${cfg.slug}-${env_name}"
          name               = cfg.name # domain, e.g. "example.com"
          slug               = cfg.slug # e.g. "example-com"
          env                = env_name # "prod" | "dev" | ...
          namespace          = "${var.namespace_prefix}${cfg.slug}-${env_name}"
          cloudflare_zone_id = try(cfg.cloudflare_zone_id, null)
          routes             = try(env_spec.routes, {})
          # Argo CD-managed hostnames declared per-env. Keyed by host
          # prefix (resolves to `<prefix>.<domain>`); each entry sets
          # `cf_tunnel: bool` (default true) and optional `node_ip:` for
          # the no-tunnel A-record path. TF only plumbs DNS + tunnel
          # rule — IngressRoute / Service live in the operator's deploy
          # repo, applied by Argo CD.
          argocd_hostnames = try(env_spec.argocd_hostnames, {})
          # Pod Security level enforced on the namespace (`baseline`,
          # `restricted`); "" = report only (warn/audit, see modules/project).
          pod_security_enforce = try(env_spec.pod_security_enforce, "")
          # Argo CD bootstrap App-of-Apps roots for this env, keyed by
          # short name. Each entry → one root Application
          # (`<ns>-<key>-bootstrap`) + sub-apps recursing under it.
          # AppProject sourceRepos is the union across entries, so
          # multi-repo sub-Applications cross-referencing peer repos
          # pass the allowlist (e.g. a backend chart and a frontend
          # chart living in separate repos but sharing one project
          # namespace). Empty map = no Argo CD bootstrap (project
          # has no Argo footprint unless `argocd_hostnames` is set).
          argocd_bootstraps = try(env_spec.argocd_bootstraps, {})
          # Helm chart repositories in OCI registries that this env's
          # Applications pull charts from (multi-source Applications:
          # chart from the registry, values from the bootstrap repo).
          # Each entry → AppProject sourceRepos + an Argo CD repository
          # Secret with `enableOCI`. `pull_secret` names an
          # `image_pull_secrets` entry whose Vault credential is reused.
          argocd_helm_repos = try(env_spec.argocd_helm_repos, {})
          # Per-env shared-service provisioning flags. Same shape as
          # the per-component `postgres: true` / `redis: true` /
          # `ollama: true` knobs but applied at the project layer —
          # engine emits per-namespace ACL credentials (Postgres role
          # + DB, Redis ACL user, Ollama Service URL Secret) WITHOUT
          # requiring a `kind: deployment/app` component to opt in.
          # Use for Argo CD-managed workloads whose pods aren't
          # TF-emitted but still need platform shared-service
          # credentials in their namespace.
          shared_services = try(env_spec.shared_services, {})
          # Generic operator-defined Secrets — engine emits a
          # `kubernetes_secret_v1` per entry in the project namespace.
          # Use for app-specific shared-secrets (e.g. an apikey a
          # chart's `existingSecret` references). Each entry's `keys`
          # list defines data keys; a single random_password per
          # entry seeds the value across every key. Sharing one
          # value across keys lets an operator point a chart's
          # multi-env-var Secret consumer at one Secret without
          # rotating multiple downstream registrations.
          secrets = try(env_spec.secrets, {})
          # Per-env git-sync deploy keys. Each entry → engine emits a
          # `kubernetes.io/ssh-auth` Secret named `git-deploy-key-<id>`
          # in the project namespace, populated from Vault path
          # `secret/data/tenants/<slug>/git-deploy-keys/<id>` (single
          # data key `sshPrivateKey`). Tenant uploads the key into
          # Vault themselves via Zitadel SSO with the `tenant_<slug>`
          # role grant — operator out of the loop. `host` picks the
          # `known_hosts` line; default `github.com`.
          git_deploy_keys          = try(env_spec.git_deploy_keys, {})
          image_pull_secrets       = try(env_spec.image_pull_secrets, {})
          gcp_wif_service_accounts = try(env_spec.gcp_wif_service_accounts, {})
          # Claims for chart-managed workloads (modules/project volume_claims).
          volume_claims = try(env_spec.volume_claims, {})
          # NetworkPolicy presets (modules/project network_policies.tf).
          network_policies = try(env_spec.network_policies, {})
          # Engine-managed Zitadel OIDC clients for chart-deployed
          # apps. Engine creates a Zitadel Project + OIDC Application
          # per entry and emits a Secret in the project namespace
          # with the four standard keys (issuer / client_id /
          # client_secret / random session secret). Lets a chart's
          # `envFrom: secretRef:` pick up the credentials without
          # any click-ops in the Zitadel console.
          chart_oidc_apps = try(env_spec.chart_oidc_apps, {})
          limits          = try(env_spec.limits, cfg.limits, null)
          # Optional LimitRange defaults for containers that set no
          # resources of their own (`default:` limits, `default_request:`
          # requests). The ResourceQuota above rejects such containers
          # otherwise. Null = no LimitRange.
          limit_range = try(env_spec.limit_range, cfg.limit_range, null)
          # Optional per-project component overrides. Top-level keys here
          # win over the matching keys in `config/components/<name>.yaml`
          # via shallow merge — provide a full replacement value for any
          # nested structure (lists like `storage:` are replaced wholesale,
          # not deep-merged). Lets a generic component template (e.g.
          # `web.yaml` = `nginx:alpine`+port+replicas) be reused across
          # projects with per-tenant tweaks (storage block, replica count,
          # resource caps, …) without spawning a per-project component yaml.
          components = try(env_spec.components, {})
        }
      ]
    ]) :
    entry.key => entry
  }

  # Reusable component definitions from config/components/*.yaml
  components = {
    for f in fileset("${path.module}/config/components", "*.yaml") :
    trimsuffix(basename(f), ".yaml") => yamldecode(file("${path.module}/config/components/${f}"))
  }

  # Manual DNS records from `config/domains/<domain>.yaml#dns:`. Domain-
  # scoped (not env-scoped) — DNS records are facts about the zone, not
  # about an env. Auto-generated CNAMEs for `envs.*.routes:` are emitted
  # separately by cloudflare.tf via `local.all_hostnames`.
  #
  # for_each key = "{domain_key}|{type}|{name}|{md5(content|data)}". The
  # content is part of the key because a zone can hold several records of
  # one type and name (TXT at `@`, multiple MX). Re-ordering the YAML list
  # does not churn the plan; editing a record's content replaces that one
  # record (delete + create) instead of updating it in place.
  manual_dns_records = {
    for entry in flatten([
      for domain_key, cfg in local._domain_configs : [
        for rec in try(cfg.dns, []) : {
          domain_key = domain_key
          zone_id    = cfg.cloudflare_zone_id
          # `name` keeps the YAML form (`@`, `_dmarc`, `mail`) so the
          # for_each key stays stable. The FQDN form lives in `fqdn`
          # below — Cloudflare provider v5 requires FQDN at the
          # resource level, but routing the FQDN into for_each would
          # destroy+recreate every record on the v4→v5 transition.
          name = rec.name
          fqdn = (
            rec.name == "@" ? cfg.name :
            (rec.name == cfg.name || endswith(rec.name, ".${cfg.name}")) ? rec.name :
            "${rec.name}.${cfg.name}"
          )
          type     = rec.type
          content  = try(rec.content, null)
          data     = try(rec.data, null)
          ttl      = try(rec.ttl, 1)
          proxied  = try(rec.proxied, false)
          priority = try(rec.priority, null)
          comment  = try(rec.comment, null)
        }
      ]
    ]) : "${entry.domain_key}|${entry.type}|${entry.name}|${md5(coalesce(entry.content, jsonencode(entry.data)))}" => entry
  }

  # Resource-quota settings per namespace. `config/limits/<namespace>.yaml`
  # overrides `config/limits/default.yaml` — e.g. `config/limits/platform.yaml`
  # bumps the root platform namespace above the tenant-default tier
  # because Ollama alone can burn 10 CPU during inference.
  namespace_limits = {
    for f in fileset("${path.module}/config/limits", "*.yaml") :
    trimsuffix(basename(f), ".yaml") => yamldecode(file("${path.module}/config/limits/${f}"))
  }
  default_limits = local.namespace_limits.default

  # Mail-stack settings. Sourced from the domain yaml carrying
  # `mail.primary: true` — exactly one tenant domain owns the
  # platform's mail stack at a time, the others are routed elsewhere.
  # `null` when no domain opts in (mail stack stays uncreated).
  _mail_domain_keys = [
    for k, cfg in local._domain_configs : k if try(cfg.mail.primary, false)
  ]
  _mail_domain_key = length(local._mail_domain_keys) > 0 ? local._mail_domain_keys[0] : null
  _mail_raw        = local._mail_domain_key == null ? null : local._domain_configs[local._mail_domain_key]
  mail = local._mail_domain_key == null ? null : merge(
    {
      hostname             = "mail.${local._mail_raw.name}"
      smtp_relay_listen_ip = ""
      spf_authorized_ip    = ""
      dkim_selector        = "stalwart"
      dmarc_policy         = "quarantine"
      smarthost = {
        address             = ""
        port                = 25
        implicit_tls        = false
        allow_invalid_certs = false
        username            = ""
      }
    },
    try(local._mail_raw.mail, {}),
    {
      primary_domain     = local._mail_raw.name
      cloudflare_zone_id = try(local._mail_raw.cloudflare_zone_id, "")
      smarthost = merge(
        {
          address             = ""
          port                = 25
          implicit_tls        = false
          allow_invalid_certs = false
          username            = ""
        },
        try(local._mail_raw.mail.smarthost, {}),
      )
    },
  )
}
