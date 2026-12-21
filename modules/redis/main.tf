terraform {
  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.0"
    }
  }
}


locals {
  instances          = var.enabled ? toset(["enabled"]) : toset([])
  single_instances   = (var.enabled && !var.sentinel.enabled) ? toset(["enabled"]) : toset([])
  sentinel_instances = (var.enabled && var.sentinel.enabled) ? toset(["enabled"]) : toset([])

  # Sentinel mode: Valkey's `maxmemory` is 60% of the pod's memory limit.
  # The other 40% covers allocator overhead, replication buffers and the
  # copy-on-write growth of the fork a full resync starts. Derived, not a
  # separate input, so the two can't drift apart. null = limit not in Mi/Gi
  # (rejected by the precondition on the sentinel release).
  memory_limit_mib = try(
    tonumber(regex("^([0-9]+)Mi$", var.memory_limit)[0]),
    tonumber(regex("^([0-9]+)Gi$", var.memory_limit)[0]) * 1024,
    null
  )
  maxmemory = local.memory_limit_mib == null ? "" : "${floor(local.memory_limit_mib * 0.6)}mb"

  # Shorthand for the propagated null-label tag set.
  tags = module.label.tags
}

# Module-tier label, chained off `var.context` (root passes
# `module.platform_label.context` from `_label.tf`).
module "label" {
  source = "git::https://github.com/rromenskyi/terraform-null-label.git?ref=v0.1.0"

  context   = var.context
  namespace = var.namespace
  name      = "redis"
  tags = {
    "app.kubernetes.io/component" = "redis"
  }
}

# ── Default (root) password ───────────────────────────────────────────────────

resource "random_password" "default" {
  for_each = local.instances

  length  = 32
  special = false
}

# `requirepass` targets the built-in `default` user on Redis 6+. Per-tenant
# ACL users are provisioned in the consuming project module (one user per
# namespace with its own key prefix); the secret below is platform-root
# credentials only — tenants don't see it.
resource "kubernetes_secret_v1" "default" {
  for_each = local.instances

  metadata {
    name      = "redis-default"
    namespace = var.namespace
    labels    = local.tags
  }

  data = {
    REDIS_PASSWORD = random_password.default["enabled"].result
  }
}

# ── Persistent storage (AOF + RDB) ────────────────────────────────────────────
#
# Dynamic-provisioned PVC. The chosen StorageClass is operator-supplied
# via `var.storage_class`:
#   - Empty (default) → no `storageClassName` is set, cluster default
#     SC is used (typically `local-path` on k3s — hostPath-backed and
#     node-pinned, no HA but zero extra dependencies).
#   - Non-empty → the named SC handles provisioning. A common opt-in
#     is to point this at a `longhorn-<pool>` SC emitted by
#     `services.longhorn.tag_pools` (operator-defined topology pools)
#     — Longhorn replicates blocks across the pool's tagged nodes, so
#     node-loss events re-attach the logical PV to a surviving node
#     and Valkey resumes from the last AOF/RDB sync. The redis module
#     itself stays storage-implementation-agnostic — it does not
#     reference Longhorn (or any other CSI driver) directly.

resource "kubernetes_persistent_volume_claim_v1" "redis" {
  for_each = local.single_instances

  metadata {
    name      = "redis-data"
    namespace = var.namespace
    labels    = local.tags
  }

  spec {
    access_modes       = ["ReadWriteOnce"]
    storage_class_name = var.storage_class != "" ? var.storage_class : null

    resources {
      requests = {
        storage = "5Gi"
      }
    }
  }
}

# ── StatefulSet ───────────────────────────────────────────────────────────────

resource "kubernetes_stateful_set_v1" "redis" {
  for_each = local.single_instances

  metadata {
    name      = "redis"
    namespace = var.namespace
    labels    = merge(local.tags, { app = "redis" })
  }

  spec {
    replicas     = 1
    service_name = "redis"

    selector {
      match_labels = { app = "redis" }
    }

    template {
      metadata {
        labels = merge(local.tags, { app = "redis" })
      }

      spec {
        # Pod placement primitives — empty defaults preserve prior
        # scheduler behaviour.
        node_selector = length(var.node_selector) > 0 ? var.node_selector : null

        dynamic "toleration" {
          for_each = var.tolerations
          content {
            key                = toleration.value.key
            operator           = toleration.value.operator
            value              = toleration.value.value
            effect             = toleration.value.effect
            toleration_seconds = toleration.value.toleration_seconds
          }
        }

        # hostPath under /data/vol/<ns>/redis is root-owned. Redis runs as
        # UID 999 in the official image — without this init, the server
        # crashes on start with "Can't chdir to '/data': Permission denied".
        init_container {
          name  = "chown-data"
          image = "busybox:stable-musl"

          security_context {
            run_as_user = 0
          }

          resources {
            requests = { cpu = "10m", memory = "16Mi" }
            limits   = { cpu = "50m", memory = "32Mi" }
          }

          command = ["sh", "-c", "find /data \\( ! -user 999 -o ! -group 999 \\) -exec chown 999:999 {} +"]

          volume_mount {
            name       = "data"
            mount_path = "/data"
          }
        }

        # Seed /data/users.acl on first boot with the built-in `default`
        # user. We swap `--requirepass` for `--aclfile` below so ACL
        # entries created by tenant setup Jobs (via `ACL SAVE`) survive
        # pod restarts — without a file, ACLs live only in memory and
        # every bounce wipes every tenant's Redis login, which is the
        # exact regression we're fixing here. `-s` means "only seed if
        # the file is missing or empty", so a restart with an already-
        # populated users.acl never touches it.
        init_container {
          name  = "seed-users-acl"
          image = "valkey/valkey:9-alpine"

          # Root because chown-data re-owns /data to 999 *after* this
          # container would run if order were swapped; running as root
          # sidesteps any fs_group race on the first boot.
          security_context {
            run_as_user = 0
          }

          resources {
            requests = { cpu = "10m", memory = "16Mi" }
            limits   = { cpu = "50m", memory = "32Mi" }
          }

          env_from {
            secret_ref {
              name = kubernetes_secret_v1.default["enabled"].metadata[0].name
            }
          }

          # `>password` is ACL-syntax (add this plaintext password,
          # Redis hashes it on load). `~*` = all keys, `&*` = all pub/sub
          # channels, `+@all` = all commands — the full "superuser"
          # profile `default` had under `--requirepass`.
          command = ["sh", "-c", "test -s /data/users.acl || printf 'user default on >%s ~* &* +@all\\n' \"$REDIS_PASSWORD\" > /data/users.acl && chown 999:999 /data/users.acl"]

          volume_mount {
            name       = "data"
            mount_path = "/data"
          }
        }

        security_context {
          run_as_user = 999
          fs_group    = 999
        }

        container {
          name  = "redis"
          image = "valkey/valkey:9-alpine"

          port {
            container_port = 6379
          }

          env_from {
            secret_ref {
              name = kubernetes_secret_v1.default["enabled"].metadata[0].name
            }
          }

          # `--aclfile` lets Redis persist every `ACL SETUSER ... ; ACL
          # SAVE` pair to disk, so tenant users survive pod restarts.
          # `requirepass` and `aclfile` are mutually exclusive (Redis
          # refuses to start with both set) — the `default` user's
          # password instead comes from users.acl, which the
          # seed-users-acl initContainer populates on first boot from
          # the same $REDIS_PASSWORD env. `appendonly yes` is orthogonal
          # (AOF persists keyspace writes); `appendfsync everysec` is
          # the usual good-enough durability/throughput compromise.
          args = [
            "--aclfile", "/data/users.acl",
            "--appendonly", "yes",
            "--appendfsync", "everysec",
            "--dir", "/data",
          ]

          resources {
            requests = {
              cpu    = "50m"
              memory = var.memory_request
            }
            limits = {
              cpu    = "500m"
              memory = var.memory_limit
            }
          }

          volume_mount {
            name       = "data"
            mount_path = "/data"
          }

          startup_probe {
            exec {
              command = ["sh", "-c", "redis-cli -a \"$REDIS_PASSWORD\" ping | grep -q PONG"]
            }
            period_seconds    = 5
            failure_threshold = 30
            timeout_seconds   = 3
          }

          liveness_probe {
            exec {
              command = ["sh", "-c", "redis-cli -a \"$REDIS_PASSWORD\" ping | grep -q PONG"]
            }
            period_seconds    = 10
            failure_threshold = 3
            timeout_seconds   = 3
          }

          readiness_probe {
            exec {
              command = ["sh", "-c", "redis-cli -a \"$REDIS_PASSWORD\" ping | grep -q PONG"]
            }
            period_seconds    = 5
            failure_threshold = 3
            timeout_seconds   = 3
          }
        }

        volume {
          name = "data"
          persistent_volume_claim {
            claim_name = kubernetes_persistent_volume_claim_v1.redis["enabled"].metadata[0].name
          }
        }
      }
    }
  }
}

# ── Service ───────────────────────────────────────────────────────────────────

resource "kubernetes_service_v1" "redis" {
  for_each = local.instances

  metadata {
    name      = "redis"
    namespace = var.namespace
    labels    = merge(local.tags, { app = "redis" })
  }

  spec {
    selector = { app = "redis" }

    port {
      name        = "redis"
      port        = 6379
      target_port = 6379
    }
  }
}

# ── Sentinel mode (opt-in via var.sentinel.enabled) ──────────────────────────
#
# Bitnami `valkey` Helm chart in `architecture: replication` +
# `sentinel.enabled: true` mode deploys a single StatefulSet of N
# valkey pods (1 elected primary + N-1 replicas via Sentinel
# orchestration). Each pod runs a Sentinel sidecar; quorum is set
# by `var.sentinel.quorum` (default 2 for a 3-node deployment).
#
# Bitnami's chart explicitly does NOT include an HAProxy proxy in
# sentinel mode — clients are expected to be Sentinel-aware. To
# preserve transparent client compatibility (consumers keep talking
# to the flat `redis.<ns>.svc:6379` Service), we run our own HAProxy
# Deployment in front. HAProxy uses TCP-check + `tcp-check expect
# string role:master` to filter — only pods replying with
# `role:master` to the `INFO replication` query pass health checks,
# so HAProxy routes traffic exclusively to whichever pod is the
# current primary. On Sentinel-driven failover the new primary
# starts replying `role:master`, the old one drops out of the
# health-check pool, traffic flips within HAProxy's check interval
# (1s default).
#
# The chart's auth.password is wired to the same `redis-default`
# Secret single mode uses, so consumers see one password across
# both modes. ACL changes (per-tenant SETUSER from project module
# Jobs) propagate from primary → replicas via Redis 6+ replication
# automatically.

resource "helm_release" "valkey_sentinel" {
  for_each = local.sentinel_instances

  lifecycle {
    precondition {
      condition     = var.storage_class == ""
      error_message = "Sentinel mode runs Valkey as a cache: AOF and RDB are off (see commonConfiguration), so a PVC from storage_class would hold nothing. Leave storage_class empty, or add a durable mode before relying on persistence."
    }
    precondition {
      condition     = local.memory_limit_mib != null
      error_message = "Sentinel mode derives Valkey's maxmemory from memory_limit, so memory_limit must be a whole number of Mi or Gi (e.g. \"1Gi\", \"768Mi\")."
    }
  }

  name       = "redis"
  repository = "https://charts.bitnami.com/bitnami"
  chart      = "valkey"
  # Helm keeps one Secret per revision; each holds the full rendered
  # manifest, so unbounded history slowly fills etcd.
  max_history = 3
  version     = var.sentinel.chart_version
  namespace   = var.namespace
  timeout     = 900
  # Don't block apply on pod readiness. Sentinel cluster bring-up
  # converges on its own once pods schedule (StatefulSet, sidecar
  # quorum gossip); kubelet probes can flap on network-saturated
  # nodes and stall every other apply target waiting on a sentinel
  # sidecar to flip ready. Helm completes the manifest push and
  # moves on; failures surface via `helm status` / pod state, not
  # TF state drift.
  wait = false

  values = [yamlencode({
    architecture = "replication"

    # This is a cache, not a datastore — the data volume is an emptyDir
    # (no PVC) so nothing here is meant to survive a pod restart anyway.
    # The chart defaults to `appendonly yes`, which fsyncs the AOF to the
    # node's local disk every second; under disk contention on the host
    # that fsync stalls ("Asynchronous AOF fsync is taking too long — disk
    # is busy?"), briefly wedging the server and dropping in-flight client
    # connections (WordPress object-cache then logs `Error while reading
    # line from the server` and falls back to slow uncached page loads).
    # Disable both AOF and RDB: a cache has no durability requirement, and
    # removing the fsync removes the stalls. Overrides only the chart's
    # default `commonConfiguration` — the default `disableCommands:
    # [FLUSHDB, FLUSHALL]` (rendered into primary/replica.conf, a separate
    # field) is untouched.
    #
    # `maxmemory` (local.maxmemory, 60% of memory_limit) keeps the dataset
    # under the pod limit; `volatile-lru` evicts
    # only keys that carry a TTL, so cache entries go first and keys
    # without a TTL are never dropped (writes fail with OOM instead).
    # Without it the server grows until the kernel kills it, and since
    # replicas hold the same data, all pods die together.
    commonConfiguration = "appendonly no\nsave \"\"\nmaxmemory ${local.maxmemory}\nmaxmemory-policy volatile-lru"

    image = {
      registry   = "docker.io"
      repository = var.sentinel.image_repo
      tag        = var.sentinel.image_tag
      digest     = var.sentinel.image_digest
    }

    sentinel = {
      enabled = true
      quorum  = var.sentinel.quorum
      image = {
        registry   = "docker.io"
        repository = var.sentinel.sentinel_image_repo
        tag        = var.sentinel.sentinel_image_tag
        digest     = var.sentinel.sentinel_image_digest
      }
      # Bitnami chart's default sentinel resource preset is tight
      # (~150m CPU limit). Sentinel needs timer interrupts firing
      # 10/sec consistently — at 150m CFS throttling delays them
      # past the 2s threshold and Sentinel enters TILT mode (local
      # PING blocks 60s+, probes time out, daemon useless).
      # Lift to 500m so timer-driven discovery + election keep up.
      resourcesPreset = "none"
      resources = {
        requests = { cpu = "100m", memory = "64Mi" }
        limits   = { cpu = "500m", memory = "128Mi" }
      }
    }

    auth = {
      enabled                   = true
      existingSecret            = "redis-default"
      existingSecretPasswordKey = "REDIS_PASSWORD"
    }

    primary = {
      persistence = {
        enabled      = var.storage_class != ""
        storageClass = var.storage_class
        size         = "5Gi"
      }
      nodeSelector = var.node_selector
      tolerations  = var.tolerations
    }

    replica = {
      # Bitnami chart's `replica.replicaCount` in sentinel mode is
      # the TOTAL number of Valkey pods (each runs a Sentinel
      # sidecar). To survive a single pod loss while keeping
      # Sentinel quorum, you need replicaCount >= quorum + 1 (e.g.
      # 3 pods + quorum 2 → survives 1 loss; 5 pods + quorum 3 →
      # survives 2 losses). Operator's `replica_count` maps 1:1.
      replicaCount = var.sentinel.replica_count
      # Without this the chart applies its `nano` preset (192Mi limit),
      # silently ignoring memory_request / memory_limit.
      resourcesPreset = "none"
      resources = {
        requests = { cpu = "100m", memory = var.memory_request }
        limits   = { cpu = "500m", memory = var.memory_limit }
      }
      persistence = {
        enabled      = var.storage_class != ""
        storageClass = var.storage_class
        size         = "5Gi"
      }
      nodeSelector = var.node_selector
      tolerations  = var.tolerations
      # Empty-map default leaves the chart's bundled
      # podAntiAffinity in place; an operator-supplied affinity
      # block REPLACES it wholesale (the chart's render path
      # resolves a single `affinity:` field, no merge).
      affinity = var.affinity
      # `preExecCmds` runs inside start-node.sh right before
      # `exec valkey-server "${ARGS[@]}"`.
      # `no_primary_nodes`: the chart has no per-pod config, so the pod
      # learns its node from the downward API and, on a listed node, adds
      # `--replica-priority 0` to the server args.
      # The empty-primary guard (scripts/empty-primary-guard.sh) keeps a
      # restarted, empty node from coming back as the primary.
      extraEnvVars = length(var.sentinel.no_primary_nodes) == 0 ? [] : [{
        name      = "NODE_NAME"
        valueFrom = { fieldRef = { fieldPath = "spec.nodeName" } }
      }]
      preExecCmds = join("\n", compact([
        length(var.sentinel.no_primary_nodes) == 0 ? "" : "case \" ${join(" ", var.sentinel.no_primary_nodes)} \" in *\" $NODE_NAME \"*) ARGS+=(\"--replica-priority\" \"0\");; esac",
        file("${path.module}/scripts/empty-primary-guard.sh"),
      ]))
    }
  })]
}

# HAProxy frontend so consumers keep using flat `redis:6379`.
# Health check filters to current primary via `role:master` reply.

resource "kubernetes_config_map_v1" "haproxy_config" {
  for_each = local.sentinel_instances

  metadata {
    name      = "redis-haproxy-config"
    namespace = var.namespace
    labels    = local.tags
  }

  data = {
    "haproxy.cfg" = <<-EOT
      global
        log stdout format raw local0 info
        maxconn 4096

      defaults
        log global
        mode tcp
        option tcplog
        timeout connect 5s
        timeout client  60s
        timeout server  60s

      resolvers k8s
        parse-resolv-conf
        accepted_payload_size 8192
        hold valid 10s

      frontend redis_front
        bind *:6379
        default_backend redis_back

      backend redis_back
        option tcp-check
        tcp-check connect
        # send-lf (log-format) expands %[env(VAR)] reliably; plain `send`
        # with $${VAR} is NOT substituted in tcp-check argument context
        # in haproxy 3.x, so the literal $${REDIS_PASSWORD} would hit
        # valkey and AUTH-fail with WRONGPASS, marking every backend
        # NOSRV. send-lf has no such caveat — it's the documented path
        # for env-derived secret material in health-check sequences.
        tcp-check send-lf AUTH\ %[env(REDIS_PASSWORD)]\r\n
        tcp-check expect string +OK
        tcp-check send PING\r\n
        tcp-check expect string +PONG
        tcp-check send info\ replication\r\n
        tcp-check expect string role:master
        tcp-check send QUIT\r\n
        tcp-check expect string +OK
        server-template valkey ${var.sentinel.replica_count} redis-valkey-headless.${var.namespace}.svc.cluster.local:6379 check inter 1s rise 1 fall 2 resolvers k8s init-addr none
    EOT
  }
}

resource "kubernetes_deployment_v1" "haproxy" {
  for_each = local.sentinel_instances

  depends_on = [helm_release.valkey_sentinel]

  metadata {
    name      = "redis-haproxy"
    namespace = var.namespace
    labels    = merge(local.tags, { app = "redis", component = "haproxy" })
  }

  spec {
    replicas = var.sentinel.haproxy_replicas

    selector {
      match_labels = { app = "redis", component = "haproxy" }
    }

    template {
      metadata {
        labels = merge(local.tags, { app = "redis", component = "haproxy" })
        annotations = {
          # Re-roll haproxy when the AUTH password rotates. envFrom is
          # read once at container start; without this, a Secret update
          # leaves running haproxy pods with the stale password and
          # AUTH-checks against valkey fail until manual restart.
          "checksum/redis-default" = sha256(jsonencode(kubernetes_secret_v1.default["enabled"].data))
          # Re-roll haproxy when the haproxy.cfg ConfigMap changes too
          # — ConfigMap volume mounts auto-refresh on disk, but haproxy
          # only reads the file once at process start; without a
          # rollout trigger a config edit (e.g. tcp-check syntax fix)
          # would silently sit in the ConfigMap with running pods on
          # the stale config until manual restart.
          "checksum/haproxy-config" = sha256(jsonencode(kubernetes_config_map_v1.haproxy_config["enabled"].data))
        }
      }

      spec {
        node_selector = length(var.node_selector) > 0 ? var.node_selector : null

        dynamic "toleration" {
          for_each = var.tolerations
          content {
            key                = toleration.value.key
            operator           = toleration.value.operator
            value              = toleration.value.value
            effect             = toleration.value.effect
            toleration_seconds = toleration.value.toleration_seconds
          }
        }

        affinity {
          dynamic "node_affinity" {
            for_each = length(var.sentinel.no_primary_nodes) > 0 ? ["enabled"] : []
            content {
              required_during_scheduling_ignored_during_execution {
                node_selector_term {
                  match_expressions {
                    key      = "kubernetes.io/hostname"
                    operator = "NotIn"
                    values   = var.sentinel.no_primary_nodes
                  }
                }
              }
            }
          }
          # Run next to a Valkey pod, so HAProxy sits wherever the operator's
          # placement put the data and never on an unrelated (possibly
          # WAN-distant) node; the node_affinity above then drops the
          # no-primary nodes from that set.
          pod_affinity {
            required_during_scheduling_ignored_during_execution {
              topology_key = "kubernetes.io/hostname"
              label_selector {
                match_labels = { "app.kubernetes.io/name" = "valkey", "app.kubernetes.io/component" = "node" }
              }
            }
          }
          pod_anti_affinity {
            preferred_during_scheduling_ignored_during_execution {
              weight = 100
              pod_affinity_term {
                topology_key = "kubernetes.io/hostname"
                label_selector {
                  match_labels = { app = "redis", component = "haproxy" }
                }
              }
            }
          }
        }

        container {
          name  = "haproxy"
          image = var.sentinel.haproxy_image

          env {
            name = "REDIS_PASSWORD"
            value_from {
              secret_key_ref {
                name = "redis-default"
                key  = "REDIS_PASSWORD"
              }
            }
          }

          port {
            name           = "redis"
            container_port = 6379
          }

          volume_mount {
            name       = "config"
            mount_path = "/usr/local/etc/haproxy"
          }

          # HAProxy expands $REDIS_PASSWORD via the env var at startup
          # (haproxy 2.4+ supports environment variable substitution
          # in its config — `${REDIS_PASSWORD}` literal sits in the
          # ConfigMap and HAProxy fills it from the env at parse time).
          args = ["-f", "/usr/local/etc/haproxy/haproxy.cfg"]

          resources {
            requests = { cpu = "50m", memory = "64Mi" }
            limits   = { cpu = "200m", memory = "128Mi" }
          }

          readiness_probe {
            tcp_socket { port = 6379 }
            initial_delay_seconds = 5
            period_seconds        = 5
          }

          liveness_probe {
            tcp_socket { port = 6379 }
            initial_delay_seconds = 30
            period_seconds        = 10
          }
        }

        volume {
          name = "config"
          config_map {
            name = kubernetes_config_map_v1.haproxy_config["enabled"].metadata[0].name
          }
        }
      }
    }
  }
}

# ── Per-tenant ACL keeper ─────────────────────────────────────────────────────
#
# The Valkey deployment loses every per-tenant ACL user on a pod restart /
# node reboot: the Sentinel chart has no `aclfile` and no PVC, so users
# created at runtime live only in memory; single mode persists an aclfile
# on its PVC but a Sentinel-style failover would still land on a node that
# never loaded it. Either way the recurring symptom is `WRONGPASS` /
# `NOPERM` across every tenant after a reboot until someone re-applies the
# ACLs by hand.
#
# This keeper closes that gap declaratively. Each consuming project writes a
# `redis-acl-<ns>` Secret (labelled `platform.local/redis-acl=true`) into
# THIS namespace, carrying one `ACL SETUSER` argument line with the tenant
# password as a SHA-256 hash — never plaintext. The keeper lists those
# Secrets and re-applies every line to EACH Valkey node directly (not via
# the Service) on a short loop: Valkey does not replicate ACL changes, so
# every node must be primed independently or a failover re-breaks auth.
#
# Security scope: a namespace-local Role (list/get Secrets in this namespace
# only); the Secrets it reads carry hashes, and the only plaintext it
# touches is the shared default-user password it needs to authenticate the
# SETUSER calls (the same `redis-default` Secret the chart already uses).
# `runAsRoot` is required solely because the stock `redis:7-alpine` image
# has no HTTP client and the keeper `apk add`s `curl` at start — a follow-up
# could bake a purpose-built image to drop the root + network dependency.
locals {
  # Address every Valkey node directly. Sentinel mode → per-pod headless
  # DNS names; single mode → the one pod behind the flat Service.
  acl_keeper_nodes = var.sentinel.enabled ? [
    for i in range(var.sentinel.replica_count) :
    "redis-valkey-node-${i}.redis-valkey-headless.${var.namespace}.svc.cluster.local"
  ] : ["redis.${var.namespace}.svc.cluster.local"]
}

resource "kubernetes_service_account_v1" "acl_keeper" {
  for_each = local.instances

  metadata {
    name      = "redis-acl-keeper"
    namespace = var.namespace
    labels    = local.tags
  }
}

# ACL Secrets live in their own namespace so the keeper's read access
# covers nothing but them: a Role in the Redis namespace would also
# expose every other Secret there (database superusers, Vault bootstrap).
resource "kubernetes_namespace_v1" "acl" {
  for_each = local.instances

  metadata {
    name   = var.acl_namespace
    labels = merge(local.tags, { "app.kubernetes.io/component" = "redis-acl" })
  }
}

resource "kubernetes_role_v1" "acl_keeper_scoped" {
  for_each = local.instances

  metadata {
    name      = "redis-acl-keeper"
    namespace = kubernetes_namespace_v1.acl["enabled"].metadata[0].name
    labels    = local.tags
  }

  rule {
    api_groups = [""]
    resources  = ["secrets"]
    verbs      = ["get", "list"]
  }
}

resource "kubernetes_role_binding_v1" "acl_keeper_scoped" {
  for_each = local.instances

  metadata {
    name      = "redis-acl-keeper"
    namespace = kubernetes_namespace_v1.acl["enabled"].metadata[0].name
    labels    = local.tags
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "Role"
    name      = kubernetes_role_v1.acl_keeper_scoped["enabled"].metadata[0].name
  }

  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account_v1.acl_keeper["enabled"].metadata[0].name
    namespace = var.namespace
  }
}

resource "kubernetes_deployment_v1" "acl_keeper" {
  for_each = local.instances

  # Nodes/Service must exist before the keeper starts probing them. Both
  # references are safe when the other mode's resource set is empty.
  depends_on = [helm_release.valkey_sentinel, kubernetes_stateful_set_v1.redis]

  metadata {
    name      = "redis-acl-keeper"
    namespace = var.namespace
    labels    = merge(local.tags, { app = "redis-acl-keeper" })
  }

  spec {
    replicas = 1

    selector {
      match_labels = { app = "redis-acl-keeper" }
    }

    template {
      metadata {
        labels = merge(local.tags, { app = "redis-acl-keeper" })
        annotations = {
          # Re-roll the keeper when the default password rotates so its
          # SETUSER auth keeps working without a manual restart.
          "checksum/redis-default" = sha256(jsonencode(kubernetes_secret_v1.default["enabled"].data))
        }
      }

      spec {
        service_account_name = kubernetes_service_account_v1.acl_keeper["enabled"].metadata[0].name

        dynamic "toleration" {
          for_each = var.tolerations
          content {
            key                = toleration.value.key
            operator           = toleration.value.operator
            value              = toleration.value.value
            effect             = toleration.value.effect
            toleration_seconds = toleration.value.toleration_seconds
          }
        }

        container {
          name  = "keeper"
          image = "redis:8.10.3-alpine"

          # Root only to `apk add curl` at start (see resource comment).
          security_context {
            run_as_user = 0
          }

          env {
            name = "REDIS_PASSWORD"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.default["enabled"].metadata[0].name
                key  = "REDIS_PASSWORD"
              }
            }
          }

          env {
            name  = "NS"
            value = kubernetes_namespace_v1.acl["enabled"].metadata[0].name
          }

          env {
            name  = "NODES"
            value = join(" ", local.acl_keeper_nodes)
          }

          # Loop: pull every `redis-acl-<ns>` Secret's `setuser` line from
          # the API (token re-read each pass — projected tokens rotate),
          # base64-decode it, and `ACL SETUSER` it against every node.
          # `set -f` stops the shell globbing the `~ns:*` / `&ns:*` ACL
          # patterns when the line is word-split into SETUSER args. Each
          # apply is best-effort (`|| true`) so one unreachable node mid-
          # failover never stalls the rest.
          command = ["sh", "-c", <<-EOT
            set -uf
            until apk add --no-cache curl >/dev/null 2>&1; do
              echo "[keeper] waiting for apk (network)"; sleep 5
            done
            API=https://kubernetes.default.svc
            CA=/var/run/secrets/kubernetes.io/serviceaccount/ca.crt
            echo "[keeper] managing nodes: $NODES"
            while true; do
              TOK="$(cat /var/run/secrets/kubernetes.io/serviceaccount/token)"
              # Failures log `RECONCILE-ERROR` (platform log alert). An
              # unreadable Secret list skips the round: deleting users on
              # an empty answer would lock every tenant out.
              if ! BODY="$(curl -sf --max-time 8 --cacert "$CA" -H "Authorization: Bearer $TOK" \
                "$API/api/v1/namespaces/$NS/secrets?labelSelector=platform.local%2Fredis-acl%3Dtrue" 2>&1)"; then
                echo "[keeper] RECONCILE-ERROR listing ACL Secrets failed: $BODY"
                sleep 10
                continue
              fi
              LINES="$(printf '%s' "$BODY" \
                | grep -o '"setuser": *"[^"]*"' \
                | sed 's/^"setuser": *"//; s/"$//' \
                | while IFS= read -r b; do echo "$b" | base64 -d; echo; done)"
              if [ -n "$LINES" ]; then
                WANT="$(printf '%s\n' "$LINES" | awk 'NF {print $1}')"
                for node in $NODES; do
                  # resetpass first: the Secret's hash replaces every older
                  # password (rotation actually revokes), atomically within
                  # one SETUSER.
                  printf '%s\n' "$LINES" | while IFS= read -r l; do
                    [ -z "$l" ] && continue
                    set -- $l
                    u="$1"; shift
                    out="$(timeout 5 redis-cli -h "$node" -p 6379 -a "$REDIS_PASSWORD" --no-auth-warning ACL SETUSER "$u" resetpass "$@" 2>&1)" \
                      && [ "$out" = OK ] \
                      || echo "[keeper] RECONCILE-ERROR $node: SETUSER $u failed: $out"
                  done
                  # Offboarding: users no Secret declares any more lose access.
                  # `default` (the operator/replication user) is never touched.
                  for u in $(timeout 5 redis-cli -h "$node" -p 6379 -a "$REDIS_PASSWORD" --no-auth-warning ACL USERS 2>/dev/null); do
                    [ "$u" = default ] && continue
                    printf '%s\n' "$WANT" | grep -qx "$u" && continue
                    echo "[keeper] $node: removing undeclared ACL user $u"
                    timeout 5 redis-cli -h "$node" -p 6379 -a "$REDIS_PASSWORD" --no-auth-warning ACL DELUSER "$u" >/dev/null 2>&1 \
                      || echo "[keeper] RECONCILE-ERROR $node: DELUSER $u failed"
                  done
                done
              fi
              sleep 10
            done
          EOT
          ]

          resources {
            requests = { cpu = "10m", memory = "32Mi" }
            limits   = { cpu = "100m", memory = "64Mi" }
          }
        }
      }
    }
  }
}

