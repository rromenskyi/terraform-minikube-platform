# Platform backups → Backblaze B2 via restic.
#
# One restic repository on a dedicated B2 bucket carries every
# backup target (Postgres dumps, MySQL dumps, Redis snapshots,
# Vault raft snapshots, hostPath PV tarballs, operator-side
# config/.env). Encryption is built into restic (AES-256 + a
# single passphrase shared across targets). Retention is
# `restic forget --prune` on a weekly cron with daily/weekly/
# monthly slots.
#
# Restore scripts ship in this module's `scripts/` directory and
# are pushed into the restic repo as a `scripts` tag on every
# init Job run, so a complete cluster wipe + lost local repo
# still leaves the operator with `restic restore latest --tag
# scripts → run` as the disaster-recovery starting point.
#
# Three layers of secret storage make passphrase loss survivable:
#   - Generated once via `random_password.backup_passphrase`,
#     surfaced as a sensitive Terraform output. Operator pastes
#     into a personal password manager — that is the only
#     long-term source of truth.
#   - Mounted into in-cluster CronJobs via a k8s Secret in this
#     module's namespace.
#   - Operator's `.env` may carry it as `TF_VAR_backup_passphrase`
#     for the wrapper-side `./tf backup-config` invocation;
#     gitignored, never reaches the public repo.
#
# B2 credentials are sourced from the same `.env` shape the
# Terraform S3 backend already uses for tfstate
# (`AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`), but pointed at
# a dedicated `backups` bucket so a tfstate-key compromise can't
# delete or overwrite backups.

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
    kubectl = {
      source  = "gavinbunney/kubectl"
      version = "~> 1.14"
    }
  }
}


# Postgres target ----------------------------------------------------------


# MySQL target -------------------------------------------------------------


# Redis target -------------------------------------------------------------


# Vault target -------------------------------------------------------------


# PV target ----------------------------------------------------------------


# Schedule + retention -----------------------------------------------------


# ── Locals ────────────────────────────────────────────────────────────────

locals {
  instances = var.enabled ? toset(["enabled"]) : toset([])

  # Shorthand for the propagated null-label tag set used by every
  # backup-emitted k8s resource via `merge(local.tags, { … })`. The
  # per-resource block keeps its `app.kubernetes.io/component`
  # discriminator (`backup`, `backup-init`, `backup-postgres`,
  # `backup-mysql`, `backup-redis`, `backup-vault`, `backup-pv`,
  # `backup-prune`) — existing-wins on key collision so the
  # discriminator never gets overwritten.
  tags = module.label.tags

  passphrase = var.passphrase != "" ? var.passphrase : (
    var.enabled ? values(random_password.backup_passphrase)[0].result : ""
  )

  # restic repo URL = `s3:<endpoint>/<bucket>`. Same encoding the
  # tfstate backend uses for B2.
  repository_url = "s3:${var.b2_endpoint}/${var.b2_bucket}"

  postgres_set = var.enabled && var.postgres_enabled ? toset(["enabled"]) : toset([])
  mysql_set    = var.enabled && var.mysql_enabled ? toset(["enabled"]) : toset([])
  redis_set    = var.enabled && var.redis_enabled ? toset(["enabled"]) : toset([])
  vault_set    = var.enabled && var.vault_enabled ? toset(["enabled"]) : toset([])
  pv_set       = var.enabled && var.pv_enabled && length(var.pv_paths) > 0 ? toset(["enabled"]) : toset([])
  # hostPath entries: one CronJob per node, in this module's namespace
  # (hostPath data exists only on the node that holds it; entries without
  # `node` share the `default` job, placed by `pv_node_selector`).
  # PVC entries: one CronJob each, in the PVC's namespace (a pod can mount
  # only its own namespace's claims), on the node of the pod using it (a
  # ReadWriteOnce volume is attached to one node).
  pv_host_entries  = [for p in var.pv_paths : p if p.pvc == ""]
  pv_claim_entries = [for p in var.pv_paths : p if p.pvc != ""]
  pv_groups = length(local.pv_set) == 0 ? {} : merge(
    {
      for node in distinct([for p in local.pv_host_entries : p.node]) :
      (node == "" ? "default" : node) => {
        name         = node == "" ? "backup-pv" : "backup-pv-${node}"
        namespace    = ""
        node         = node
        pod_selector = {}
        restic_host  = node == "" ? "platform-pv" : "platform-pv-${node}"
        entries      = [for p in local.pv_host_entries : merge(p, { mount = p.path }) if p.node == node]
      }
    },
    {
      for p in local.pv_claim_entries :
      "${p.namespace}/${p.name}" => {
        name         = "backup-pv-${p.name}"
        namespace    = p.namespace
        node         = ""
        pod_selector = p.pod_selector
        restic_host  = "platform-pv-${p.namespace}-${p.name}"
        entries      = [merge(p, { mount = "/pv/${p.name}" })]
      }
    },
  )
  pv_claim_namespaces = toset([for p in local.pv_claim_entries : p.namespace])

  # Common shell preamble all CronJob containers share. `set -e`
  # so a failing restic backup propagates to the Pod status; jobs that
  # pipe a dump into gzip also need `pipefail`, otherwise the pipeline
  # reports gzip's success and an empty dump gets uploaded. Jobs that
  # need only restic run on `var.image_restic`; the dump jobs install the
  # per-target client next to restic.
  restic_env = "RESTIC_REPOSITORY=$RESTIC_REPOSITORY RESTIC_PASSWORD=$RESTIC_PASSWORD AWS_ACCESS_KEY_ID=$AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY=$AWS_SECRET_ACCESS_KEY"

  # Restore scripts read from `scripts/` directory and bundled
  # into a ConfigMap. The init Job uploads them to the restic
  # repo under the `scripts` tag so a disaster-recovery operator
  # with only the passphrase + B2 creds can pull them back.
  restore_scripts = {
    "restore-postgres.sh" = file("${path.module}/scripts/restore-postgres.sh")
    "restore-mysql.sh"    = file("${path.module}/scripts/restore-mysql.sh")
    "restore-redis.sh"    = file("${path.module}/scripts/restore-redis.sh")
    "restore-vault.sh"    = file("${path.module}/scripts/restore-vault.sh")
    "restore-pv.sh"       = file("${path.module}/scripts/restore-pv.sh")
    "restore-config.sh"   = file("${path.module}/scripts/restore-config.sh")
    "README.md"           = file("${path.module}/scripts/README.md")
  }
}

# ── Passphrase generation ─────────────────────────────────────────────────

resource "random_password" "backup_passphrase" {
  # `nonsensitive()` is needed because `var.passphrase` is sensitive
  # — the `==` check derives from it, and TF refuses to use derived-
  # sensitive values as for_each keys (would leak the sensitivity to
  # the resource instance key). The resulting bool ("is the passphrase
  # empty") is safe to expose; only the value itself is secret.
  for_each = var.enabled && nonsensitive(var.passphrase) == "" ? toset(["enabled"]) : toset([])

  length  = 32
  special = false

  # Pin to the bucket name so a bucket rename (= a fresh restic
  # repo) regenerates a fresh passphrase. Same-bucket re-applies
  # keep the existing passphrase — losing it isn't a recoverable
  # event.
  keepers = {
    bucket = var.b2_bucket
  }
}

# Module-tier label, chained off `var.context` (root passes
# `module.platform_label.context` from `_label.tf`). Output `tags`
# is exposed via `local.tags` (above) for every resource in the
# module.
module "label" {
  source = "git::https://github.com/rromenskyi/terraform-null-label.git?ref=v0.1.0"

  context   = var.context
  namespace = var.namespace
  name      = "backup"
  tags = {
    "app.kubernetes.io/component" = "backup"
  }
}

# ── Namespace + Secret ────────────────────────────────────────────────────

resource "kubernetes_namespace_v1" "backup" {
  for_each = local.instances

  metadata {
    name = var.namespace
    labels = merge(local.tags, {
      "app.kubernetes.io/managed-by" = "terraform"
      "app.kubernetes.io/component"  = "backup"
    })
  }
}

# All CronJobs read this Secret via `envFrom`. Holds restic repo
# URL + passphrase + B2 creds + (optionally) per-target client
# credentials. Per-target credentials are also written here as
# additional keys so each Job's env is one Secret pull.
resource "kubernetes_secret_v1" "backup_creds" {
  for_each = local.instances

  metadata {
    name      = "backup-creds"
    namespace = kubernetes_namespace_v1.backup["enabled"].metadata[0].name
    labels    = local.tags
  }

  data = {
    RESTIC_REPOSITORY     = local.repository_url
    RESTIC_PASSWORD       = local.passphrase
    AWS_ACCESS_KEY_ID     = var.b2_access_key_id
    AWS_SECRET_ACCESS_KEY = var.b2_secret_access_key
  }

  type = "Opaque"
}

# The same credentials in each namespace with a PVC entry in `pv_paths`: its
# CronJob runs there (a pod mounts only its own namespace's claims).
resource "kubernetes_secret_v1" "backup_creds_pv_claims" {
  for_each = length(local.pv_set) > 0 ? local.pv_claim_namespaces : toset([])

  metadata {
    name      = "backup-creds"
    namespace = each.key
    labels    = local.tags
  }

  data = kubernetes_secret_v1.backup_creds["enabled"].data

  type = "Opaque"
}

# Restore-scripts ConfigMap. Mounted into the init Job so it can
# `restic backup` them into the repo with tag `scripts`.
resource "kubernetes_config_map_v1" "restore_scripts" {
  for_each = local.instances

  metadata {
    name      = "backup-restore-scripts"
    namespace = kubernetes_namespace_v1.backup["enabled"].metadata[0].name
    labels    = local.tags
  }

  data = local.restore_scripts
}

# ── Repo init Job ─────────────────────────────────────────────────────────
#
# Idempotent. `restic init` returns a non-zero exit code when the
# repo already exists; the script ignores that specific error and
# proceeds to upload the restore scripts under tag `scripts`.
# Running again is harmless — restic dedup makes the script
# upload a no-op on identical content.

resource "kubernetes_job_v1" "restic_init" {
  for_each = local.instances

  metadata {
    # The scripts reach the pod through a ConfigMap, which the Job spec
    # doesn't see. Their hash in the name makes a script edit replace this
    # Job, so the copy in the repo (tag `scripts`, the one disaster recovery
    # pulls) never goes stale.
    name      = "backup-restic-init-${substr(sha256(jsonencode(local.restore_scripts)), 0, 8)}"
    namespace = kubernetes_namespace_v1.backup["enabled"].metadata[0].name
    labels = merge(local.tags, {
      "app.kubernetes.io/component" = "backup-init"
    })
  }

  spec {
    backoff_limit = 4
    # No ttl_seconds_after_finished: this Job is Terraform-managed with a
    # static name, so a TTL self-deletes the completed Job out from under state
    # and makes every apply re-plan a `create` (churn — and re-runs the init).
    # The other setup Jobs in this repo carry no TTL for the same reason; the
    # completed Job lingers harmlessly and `restic init` is idempotent on re-run.

    template {
      metadata {
        labels = merge(local.tags, { "app.kubernetes.io/component" = "backup-init" })
      }

      spec {
        restart_policy = "OnFailure"

        container {
          name  = "init"
          image = var.image_restic

          env_from {
            secret_ref {
              name = kubernetes_secret_v1.backup_creds["enabled"].metadata[0].name
            }
          }

          command = ["sh", "-c"]
          args = [<<-EOT
            set -e
            echo "[init] checking repository at $RESTIC_REPOSITORY"
            if restic snapshots --no-lock >/dev/null 2>&1; then
              echo "[init] repository already initialised — skipping init"
            else
              echo "[init] initialising fresh repository"
              restic init
            fi
            echo "[init] uploading restore scripts as tag=scripts"
            restic backup --tag scripts /scripts
            echo "[init] done"
          EOT
          ]

          volume_mount {
            name       = "scripts"
            mount_path = "/scripts"
            read_only  = true
          }

          resources {
            requests = { cpu = "10m", memory = "64Mi" }
            limits   = { cpu = "200m", memory = "256Mi" }
          }
        }

        volume {
          name = "scripts"
          config_map {
            name = kubernetes_config_map_v1.restore_scripts["enabled"].metadata[0].name
          }
        }
      }
    }
  }

  wait_for_completion = true
  timeouts {
    create = "5m"
    update = "5m"
  }
}

# ── Postgres dump CronJob ─────────────────────────────────────────────────

resource "kubernetes_cron_job_v1" "postgres" {
  for_each = local.postgres_set

  metadata {
    name      = "backup-postgres"
    namespace = kubernetes_namespace_v1.backup["enabled"].metadata[0].name
  }

  spec {
    schedule                      = var.schedule_postgres
    concurrency_policy            = "Forbid"
    successful_jobs_history_limit = 1
    failed_jobs_history_limit     = 3
    starting_deadline_seconds     = 300

    job_template {
      metadata {
        labels = merge(local.tags, { "app.kubernetes.io/component" = "backup-postgres" })
      }
      spec {
        backoff_limit              = 2
        ttl_seconds_after_finished = 86400 # 1 day

        template {
          metadata {
            labels = merge(local.tags, { "app.kubernetes.io/component" = "backup-postgres" })
          }
          spec {
            restart_policy = "OnFailure"

            container {
              name  = "dump"
              image = var.image_alpine

              env_from {
                secret_ref {
                  name = kubernetes_secret_v1.backup_creds["enabled"].metadata[0].name
                }
              }

              env {
                name  = "PGHOST"
                value = var.postgres_host
              }
              env {
                name  = "PGUSER"
                value = "postgres"
              }
              env {
                name = "PGPASSWORD"
                value_from {
                  secret_key_ref {
                    name = var.postgres_superuser_secret
                    key  = "POSTGRES_PASSWORD"
                  }
                }
              }
              env {
                name  = "DATABASES"
                value = join(" ", var.postgres_databases)
              }

              command = ["sh", "-c"]
              args = [<<-EOT
                # pipefail: without it `pg_dump | gzip` takes gzip's exit
                # status, and a failed dump uploads as a valid empty archive.
                set -eo pipefail
                apk add --no-cache restic postgresql18-client >/dev/null

                STAGE=$(mktemp -d)
                trap 'rm -rf "$STAGE"' EXIT

                # gzip -6, not -9: -9 is several times slower for a few
                # percent, and on a multi-GiB database the dump outgrew the
                # night (and the verify window) at -9.
                if [ -z "$DATABASES" ]; then
                  echo "[postgres] DATABASES empty — pg_dumpall"
                  pg_dumpall --clean --if-exists | gzip -6 >"$STAGE/all.sql.gz"
                else
                  for db in $DATABASES; do
                    echo "[postgres] pg_dump $db"
                    pg_dump --clean --if-exists -d "$db" | gzip -6 >"$STAGE/$db.sql.gz"
                  done
                fi

                echo "[postgres] restic backup"
                restic backup --host platform-postgres --tag postgres "$STAGE"
                echo "[postgres] done"
              EOT
              ]

              # pg_dump alone reached ~460Mi RSS on a 13 GiB database and
              # the job was OOM-killed at 512Mi; the page cache of the staged
              # dump is charged here too. Two CPUs: pg_dump and gzip run side
              # by side, and at 500m both were throttled all night.
              resources {
                requests = { cpu = "50m", memory = "512Mi" }
                limits   = { cpu = "2", memory = "2Gi" }
              }
            }
          }
        }
      }
    }
  }

  depends_on = [kubernetes_job_v1.restic_init]
}

# ── MySQL dump CronJob ────────────────────────────────────────────────────

resource "kubernetes_cron_job_v1" "mysql" {
  for_each = local.mysql_set

  metadata {
    name      = "backup-mysql"
    namespace = kubernetes_namespace_v1.backup["enabled"].metadata[0].name
  }

  spec {
    schedule                      = var.schedule_mysql
    concurrency_policy            = "Forbid"
    successful_jobs_history_limit = 1
    failed_jobs_history_limit     = 3
    starting_deadline_seconds     = 300

    job_template {
      metadata {
        labels = merge(local.tags, { "app.kubernetes.io/component" = "backup-mysql" })
      }
      spec {
        backoff_limit              = 2
        ttl_seconds_after_finished = 86400

        template {
          metadata {
            labels = merge(local.tags, { "app.kubernetes.io/component" = "backup-mysql" })
          }
          spec {
            restart_policy = "OnFailure"

            container {
              name = "dump"
              # MariaDB 11 client speaks `caching_sha2_password` as
              # of 10.6 — the plugin lives in
              # /usr/lib/mysql/plugin/ in the official mariadb
              # image and mariadb-dump auto-discovers it.
              # Alpine's standalone mariadb-client package strips
              # plugins, so the full mariadb:11 image is what we
              # want. Debian-based, apt-get installs restic.
              image = "mariadb:11.8.10"

              env_from {
                secret_ref {
                  name = kubernetes_secret_v1.backup_creds["enabled"].metadata[0].name
                }
              }

              env {
                name  = "MYSQL_HOST"
                value = var.mysql_host
              }
              env {
                name = "MYSQL_PWD"
                value_from {
                  secret_key_ref {
                    name = var.mysql_root_secret
                    key  = "MYSQL_ROOT_PASSWORD"
                  }
                }
              }
              env {
                name  = "DATABASES"
                value = join(" ", var.mysql_databases)
              }

              command = ["bash", "-c"]
              args = [<<-EOT
                set -eo pipefail
                apt-get update -qq
                apt-get install -y --no-install-recommends restic >/dev/null

                STAGE=$(mktemp -d)
                trap 'rm -rf "$STAGE"' EXIT

                # `mariadb-dump` (not `mysqldump`) — MariaDB 11
                # dropped the `mysqldump` symlink. Same flags,
                # same semantics. `--ssl=0` because in-cluster
                # MySQL ships a self-signed cert and the client
                # rejects untrusted chains by default; traffic
                # stays in the pod network so plain is fine.
                if [ -z "$DATABASES" ]; then
                  echo "[mysql] DATABASES empty — dump --all-databases"
                  mariadb-dump --ssl=0 -h "$MYSQL_HOST" -u root --single-transaction \
                    --quick --all-databases | gzip -9 >"$STAGE/all.sql.gz"
                else
                  for db in $DATABASES; do
                    echo "[mysql] mariadb-dump $db"
                    mariadb-dump --ssl=0 -h "$MYSQL_HOST" -u root --single-transaction \
                      --quick "$db" | gzip -9 >"$STAGE/$db.sql.gz"
                  done
                fi

                echo "[mysql] restic backup"
                restic backup --host platform-mysql --tag mysql "$STAGE"
                echo "[mysql] done"
              EOT
              ]

              resources {
                requests = { cpu = "50m", memory = "128Mi" }
                limits   = { cpu = "500m", memory = "512Mi" }
              }
            }
          }
        }
      }
    }
  }

  depends_on = [kubernetes_job_v1.restic_init]
}

# ── Redis snapshot CronJob ────────────────────────────────────────────────

resource "kubernetes_cron_job_v1" "redis" {
  for_each = local.redis_set

  metadata {
    name      = "backup-redis"
    namespace = kubernetes_namespace_v1.backup["enabled"].metadata[0].name
  }

  spec {
    schedule                      = var.schedule_redis
    concurrency_policy            = "Forbid"
    successful_jobs_history_limit = 1
    failed_jobs_history_limit     = 3
    starting_deadline_seconds     = 300

    job_template {
      metadata {
        labels = merge(local.tags, { "app.kubernetes.io/component" = "backup-redis" })
      }
      spec {
        backoff_limit              = 2
        ttl_seconds_after_finished = 86400

        template {
          metadata {
            labels = merge(local.tags, { "app.kubernetes.io/component" = "backup-redis" })
          }
          spec {
            restart_policy = "OnFailure"

            container {
              name  = "snapshot"
              image = var.image_alpine

              env_from {
                secret_ref {
                  name = kubernetes_secret_v1.backup_creds["enabled"].metadata[0].name
                }
              }

              env {
                name  = "REDIS_HOST"
                value = var.redis_host
              }
              env {
                name = "REDIS_PASSWORD"
                value_from {
                  secret_key_ref {
                    name = var.redis_default_secret
                    key  = "REDIS_PASSWORD"
                  }
                }
              }

              command = ["sh", "-c"]
              args = [<<-EOT
                set -e
                apk add --no-cache restic redis >/dev/null

                STAGE=$(mktemp -d)
                trap 'rm -rf "$STAGE"' EXIT

                echo "[redis] redis-cli --rdb"
                redis-cli -h "$REDIS_HOST" -a "$REDIS_PASSWORD" --no-auth-warning \
                  --rdb "$STAGE/dump.rdb"

                echo "[redis] restic backup"
                restic backup --host platform-redis --tag redis "$STAGE"
                echo "[redis] done"
              EOT
              ]

              resources {
                requests = { cpu = "50m", memory = "128Mi" }
                limits   = { cpu = "500m", memory = "512Mi" }
              }
            }
          }
        }
      }
    }
  }

  depends_on = [kubernetes_job_v1.restic_init]
}

# ── Vault raft snapshot CronJob ───────────────────────────────────────────

# Identity the Vault backup logs in with (kubernetes auth, see
# `vault_auth_role`).
resource "kubernetes_service_account_v1" "vault_backup" {
  for_each = length(local.vault_set) > 0 && var.vault_auth_role != "" ? toset(["enabled"]) : toset([])

  metadata {
    name      = "backup-vault"
    namespace = kubernetes_namespace_v1.backup["enabled"].metadata[0].name
    labels    = local.tags
  }
}

resource "kubernetes_cron_job_v1" "vault" {
  for_each = local.vault_set

  metadata {
    name      = "backup-vault"
    namespace = kubernetes_namespace_v1.backup["enabled"].metadata[0].name
  }

  spec {
    schedule                      = var.schedule_vault
    concurrency_policy            = "Forbid"
    successful_jobs_history_limit = 1
    failed_jobs_history_limit     = 3
    starting_deadline_seconds     = 300

    job_template {
      metadata {
        labels = merge(local.tags, { "app.kubernetes.io/component" = "backup-vault" })
      }
      spec {
        backoff_limit              = 2
        ttl_seconds_after_finished = 86400

        template {
          metadata {
            labels = merge(local.tags, { "app.kubernetes.io/component" = "backup-vault" })
          }
          spec {
            restart_policy       = "OnFailure"
            service_account_name = var.vault_auth_role == "" ? null : kubernetes_service_account_v1.vault_backup["enabled"].metadata[0].name

            # The vault image runs unprivileged (2.x), so nothing can be
            # installed into it at runtime: the snapshot is taken by an
            # init container and uploaded by a restic container.
            init_container {
              name  = "snapshot"
              image = "hashicorp/vault:2.2.3"

              env {
                name  = "VAULT_ADDR"
                value = var.vault_addr
              }
              dynamic "env" {
                for_each = var.vault_auth_role == "" ? ["token"] : []
                content {
                  name = "VAULT_TOKEN"
                  value_from {
                    secret_key_ref {
                      name = var.vault_token_secret
                      key  = "root-token"
                    }
                  }
                }
              }

              # With `vault_auth_role` the Job logs in with its own
              # ServiceAccount (kubernetes auth) and gets a token that can
              # only take raft snapshots; otherwise the token Secret is used.
              command = var.vault_auth_role == "" ? ["vault", "operator", "raft", "snapshot", "save", "/stage/vault.snap"] : [
                "sh", "-ec",
                "VAULT_TOKEN=$(vault write -field=token auth/kubernetes/login role=${var.vault_auth_role} jwt=@/var/run/secrets/kubernetes.io/serviceaccount/token) vault operator raft snapshot save /stage/vault.snap",
              ]

              volume_mount {
                name       = "stage"
                mount_path = "/stage"
              }

              resources {
                requests = { cpu = "50m", memory = "128Mi" }
                limits   = { cpu = "500m", memory = "512Mi" }
              }
            }

            container {
              name  = "upload"
              image = var.image_restic

              env_from {
                secret_ref {
                  name = kubernetes_secret_v1.backup_creds["enabled"].metadata[0].name
                }
              }

              command = ["restic", "backup", "--host", "platform-vault", "--tag", "vault", "/stage"]

              volume_mount {
                name       = "stage"
                mount_path = "/stage"
              }

              resources {
                requests = { cpu = "50m", memory = "128Mi" }
                limits   = { cpu = "500m", memory = "512Mi" }
              }
            }

            volume {
              name = "stage"
              empty_dir {}
            }
          }
        }
      }
    }
  }

  depends_on = [kubernetes_job_v1.restic_init]
}

# ── PV tar CronJob ────────────────────────────────────────────────────────

resource "kubernetes_cron_job_v1" "pv" {
  for_each = local.pv_groups

  metadata {
    name      = each.value.name
    namespace = each.value.namespace == "" ? kubernetes_namespace_v1.backup["enabled"].metadata[0].name : each.value.namespace
  }

  spec {
    schedule                      = var.schedule_pv
    concurrency_policy            = "Forbid"
    successful_jobs_history_limit = 1
    failed_jobs_history_limit     = 3
    starting_deadline_seconds     = 600

    job_template {
      metadata {
        labels = merge(local.tags, { "app.kubernetes.io/component" = "backup-pv" })
      }
      spec {
        backoff_limit              = 2
        ttl_seconds_after_finished = 86400

        template {
          metadata {
            labels = merge(local.tags, { "app.kubernetes.io/component" = "backup-pv" })
          }
          spec {
            restart_policy = "OnFailure"
            node_selector = (
              length(each.value.pod_selector) > 0 ? null :
              each.value.node == "" ? (length(var.pv_node_selector) > 0 ? var.pv_node_selector : null) :
              { "kubernetes.io/hostname" = each.value.node }
            )

            # PVC entries: on the node where the app pod has the volume.
            dynamic "affinity" {
              for_each = length(each.value.pod_selector) > 0 ? [each.value.pod_selector] : []
              content {
                pod_affinity {
                  required_during_scheduling_ignored_during_execution {
                    topology_key = "kubernetes.io/hostname"
                    label_selector {
                      match_labels = affinity.value
                    }
                  }
                }
              }
            }

            dynamic "toleration" {
              for_each = var.pv_tolerations
              content {
                key                = toleration.value.key
                operator           = toleration.value.operator
                value              = toleration.value.value
                effect             = toleration.value.effect
                toleration_seconds = toleration.value.toleration_seconds
              }
            }

            container {
              name  = "tar"
              image = var.image_alpine

              env_from {
                secret_ref {
                  name = each.value.namespace == "" ? kubernetes_secret_v1.backup_creds["enabled"].metadata[0].name : kubernetes_secret_v1.backup_creds_pv_claims[each.value.namespace].metadata[0].name
                }
              }

              # `<name>:<path>` pairs joined by comma. Iterated by
              # POSIX `sh` in the loop below (bash arrays aren't
              # available — alpine's /bin/sh is busybox).
              env {
                name  = "PV_PAIRS"
                value = join(",", [for p in each.value.entries : "${p.name}:${p.mount}"])
              }

              env {
                name  = "RESTIC_HOST"
                value = each.value.restic_host
              }

              # `<name>:<file>|<file>` per entry with SQLite databases.
              env {
                name  = "PV_SQLITE"
                value = join(",", [for p in each.value.entries : "${p.name}:${join("|", p.sqlite)}" if length(p.sqlite) > 0])
              }

              security_context {
                # Tar of host-mount paths needs root to read every
                # file regardless of UIDs the apps run as.
                run_as_user                = 0
                allow_privilege_escalation = false
                capabilities {
                  drop = ["ALL"]
                  # DAC_OVERRIDE + CHOWN only when a SQLite database is read:
                  # its -shm index belongs to the app's UID and must be
                  # writable, and files SQLite creates go back to that UID.
                  # PVC entries run in app namespaces, where Pod Security
                  # `baseline` forbids DAC_READ_SEARCH: DAC_OVERRIDE (allowed
                  # there) covers reading as well.
                  add = (
                    length(each.value.pod_selector) > 0
                    ? (length([for p in each.value.entries : p if length(p.sqlite) > 0]) > 0 ? ["DAC_OVERRIDE", "CHOWN"] : ["DAC_OVERRIDE"])
                    : (length([for p in each.value.entries : p if length(p.sqlite) > 0]) > 0 ? ["DAC_READ_SEARCH", "DAC_OVERRIDE", "CHOWN"] : ["DAC_READ_SEARCH"])
                  )
                }
              }

              command = ["sh", "-c"]
              args = [<<-EOT
                set -eo pipefail
                # GNU tar for `-r` (append the consistent SQLite copies).
                apk add --no-cache restic sqlite tar >/dev/null

                STAGE=$(mktemp -d)
                trap 'rm -rf "$STAGE"' EXIT

                # sqlite_of <name> → the `|`-separated SQLite files of that entry.
                sqlite_of() {
                  old="$IFS"; IFS=','
                  for e in $PV_SQLITE; do
                    if [ "$${e%%:*}" = "$1" ]; then IFS="$old"; echo "$${e#*:}"; return; fi
                  done
                  IFS="$old"
                }

                # POSIX iteration over comma-separated `name:path`
                # pairs. busybox sh doesn't have bash arrays.
                old_ifs="$IFS"
                IFS=','
                for entry in $PV_PAIRS; do
                  IFS="$old_ifs"
                  name="$${entry%%:*}"
                  path="$${entry#*:}"
                  dbs="$(sqlite_of "$name")"
                  excl=""
                  if [ -n "$dbs" ]; then
                    mkdir -p "$STAGE/sqlite/$name"
                    old="$IFS"; IFS='|'
                    for f in $dbs; do
                      IFS="$old"
                      echo "[pv] sqlite VACUUM INTO $name/$f"
                      copy="$STAGE/sqlite/$name/$f"
                      mkdir -p "$(dirname "$copy")"
                      # VACUUM INTO reads one consistent snapshot and, unlike
                      # the CLI's .backup, honours .timeout while the app
                      # holds a lock. Retried in case the lock outlives it.
                      n=0
                      until sqlite3 "$path/$f" ".timeout 30000" "VACUUM INTO '$copy'"; do
                        n=$((n + 1)); rm -f "$copy"
                        [ "$n" -lt 3 ] || { echo "[pv] $name/$f: copy failed $n times" >&2; exit 1; }
                        sleep 10
                      done
                      # Opening the database may create -wal/-shm as root (if the
                      # app is stopped); hand them to the database's owner so
                      # the app can still write them.
                      own="$(stat -c %u "$path/$f")"
                      for x in -wal -shm; do
                        if [ -e "$path/$f$x" ] && [ "$(stat -c %u "$path/$f$x")" != "$own" ]; then
                          chown "$own" "$path/$f$x"
                        fi
                      done
                      check="$(sqlite3 "$copy" 'PRAGMA quick_check')"
                      [ "$check" = "ok" ] || { echo "[pv] $name/$f: copy failed quick_check: $check" >&2; exit 1; }
                      excl="$excl --exclude=./$f --exclude=./$f-wal --exclude=./$f-shm --exclude=./$f-journal"
                      IFS='|'
                    done
                    IFS="$old"
                  fi
                  echo "[pv] tar $name from $path"
                  # GNU tar exits 1 when a file changed while it was read
                  # (a live app writes: a WordPress update, a cache file).
                  # That copy is still a usable backup; 2 and up are errors.
                  if [ -n "$dbs" ]; then
                    # Two steps: --exclude would also drop the copies if both
                    # roots went into one tar invocation.
                    # shellcheck disable=SC2086 # $excl is a list of flags
                    tar -cf "$STAGE/$name.tar" $excl -C "$path" . || [ $? -eq 1 ]
                    tar -rf "$STAGE/$name.tar" -C "$STAGE/sqlite/$name" .
                    gzip "$STAGE/$name.tar"
                  else
                    tar -czf "$STAGE/$name.tar.gz" -C "$path" . || [ $? -eq 1 ]
                  fi
                  IFS=','
                done
                IFS="$old_ifs"

                echo "[pv] restic backup"
                # One restic host per job, so retention (grouped by host and
                # tags) keeps every node's snapshots.
                restic backup --host "$RESTIC_HOST" --tag pv "$STAGE"
                echo "[pv] done"
              EOT
              ]

              dynamic "volume_mount" {
                for_each = each.value.entries
                content {
                  name       = "pv-${replace(volume_mount.value.name, "/", "-")}"
                  mount_path = volume_mount.value.mount
                  sub_path   = volume_mount.value.pvc != "" ? volume_mount.value.sub_path : null
                  read_only  = length(volume_mount.value.sqlite) == 0
                }
              }

              resources {
                requests = { cpu = "50m", memory = "128Mi" }
                limits   = { cpu = "500m", memory = "512Mi" }
              }
            }

            dynamic "volume" {
              for_each = each.value.entries
              content {
                name = "pv-${replace(volume.value.name, "/", "-")}"
                dynamic "host_path" {
                  for_each = volume.value.pvc == "" ? [volume.value.path] : []
                  content {
                    path = host_path.value
                    type = "Directory"
                  }
                }
                dynamic "persistent_volume_claim" {
                  for_each = volume.value.pvc != "" ? [volume.value.pvc] : []
                  content {
                    claim_name = persistent_volume_claim.value
                  }
                }
              }
            }
          }
        }
      }
    }
  }

  depends_on = [kubernetes_job_v1.restic_init]
}

# ── Retention CronJob ─────────────────────────────────────────────────────

resource "kubernetes_cron_job_v1" "prune" {
  for_each = local.instances

  metadata {
    name      = "backup-prune"
    namespace = kubernetes_namespace_v1.backup["enabled"].metadata[0].name
  }

  spec {
    schedule                      = var.schedule_prune
    concurrency_policy            = "Forbid"
    successful_jobs_history_limit = 1
    failed_jobs_history_limit     = 3
    starting_deadline_seconds     = 600

    job_template {
      metadata {
        labels = merge(local.tags, { "app.kubernetes.io/component" = "backup-prune" })
      }
      spec {
        backoff_limit              = 2
        ttl_seconds_after_finished = 86400

        template {
          metadata {
            labels = merge(local.tags, { "app.kubernetes.io/component" = "backup-prune" })
          }
          spec {
            restart_policy = "OnFailure"

            container {
              name  = "prune"
              image = var.image_restic

              env_from {
                secret_ref {
                  name = kubernetes_secret_v1.backup_creds["enabled"].metadata[0].name
                }
              }

              env {
                name  = "KEEP_DAILY"
                value = tostring(var.retention_keep_daily)
              }
              env {
                name  = "KEEP_WEEKLY"
                value = tostring(var.retention_keep_weekly)
              }
              env {
                name  = "KEEP_MONTHLY"
                value = tostring(var.retention_keep_monthly)
              }

              command = ["sh", "-c"]
              args = [<<-EOT
                set -e
                # A backup pod killed mid-run leaves its lock behind; prune
                # needs an exclusive lock and fails on it forever (stuck
                # from 2026-06-13 until this was added). `unlock` removes
                # only stale locks, never those of a running process.
                echo "[prune] unlock stale locks"
                restic unlock
                echo "[prune] forget --keep-daily=$KEEP_DAILY --keep-weekly=$KEEP_WEEKLY --keep-monthly=$KEEP_MONTHLY"
                restic forget --group-by host,tags --keep-daily "$KEEP_DAILY" \
                  --keep-weekly "$KEEP_WEEKLY" --keep-monthly "$KEEP_MONTHLY" --prune
                echo "[prune] done"
              EOT
              ]

              resources {
                requests = { cpu = "50m", memory = "128Mi" }
                limits   = { cpu = "500m", memory = "512Mi" }
              }
            }
          }
        }
      }
    }
  }

  depends_on = [kubernetes_job_v1.restic_init]
}

