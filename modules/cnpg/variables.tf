variable "context" {
  description = "Serialised parent context from `terraform-null-label` (the root passes `module.platform_label.context`), so the labels on every object the module creates match the rest of the platform."
  type        = string
  default     = null
}

variable "enabled" {
  description = "Install the operator and the cluster. False collapses every resource to zero."
  type        = bool
  default     = false
}

# ── Operator ────────────────────────────────────────────────────────────────

variable "install_operator" {
  description = "Install the operator and the Barman Cloud plugin with this cluster. False for a further cluster in a cluster where another instance of this module installs them."
  type        = bool
  default     = true
}

variable "operator_namespace" {
  description = "Namespace for the CloudNativePG operator and the Barman Cloud plugin (the plugin must live next to the operator). The module creates it."
  type        = string
  default     = "cnpg-system"
}

variable "operator_chart_version" {
  description = "Version of the `cloudnative-pg` Helm chart (cloudnative-pg.github.io/charts)."
  type        = string
  default     = "0.30.0"
}

variable "barman_plugin_chart_version" {
  description = "Version of the `plugin-barman-cloud` Helm chart. It needs cert-manager in the cluster."
  type        = string
  default     = "0.9.0"
}

# ── Cluster ─────────────────────────────────────────────────────────────────

variable "namespace" {
  description = "Namespace the Postgres cluster runs in. Expected to exist already."
  type        = string
}

variable "name" {
  description = "Cluster name. CloudNativePG derives the Services from it: `<name>-rw` (primary), `<name>-ro` (replicas), `<name>-r` (any)."
  type        = string
  default     = "pg"

  validation {
    condition     = can(regex("^[a-z]([-a-z0-9]*[a-z0-9])?$", var.name))
    error_message = "name must be a DNS label starting with a letter."
  }
}

variable "image" {
  description = "Postgres image (CloudNativePG operand image). `standard` images carry the contrib extensions and all locales."
  type        = string
  default     = "ghcr.io/cloudnative-pg/postgresql:18.7-standard-trixie"
}

variable "instances" {
  description = "Postgres instances: one primary plus `instances - 1` streaming replicas, each on a different node."
  type        = number
  default     = 2

  validation {
    condition     = var.instances >= 1
    error_message = "instances must be at least 1."
  }
}

variable "nodes" {
  description = "Hostnames (`kubernetes.io/hostname`) the instances may run on. Empty = any node. Instances never share a node, so list at least `instances` nodes."
  type        = list(string)
  default     = []
}

variable "synchronous" {
  description = "Synchronous replication with `dataDurability: preferred`: a commit waits until one replica has it, but writes go on when no replica is healthy. False = asynchronous. Ignored with a single instance."
  type        = bool
  default     = true
}

variable "storage_class" {
  description = "StorageClass for the data volumes. A node-local class (`local-path`) suits Postgres: the replicas already copy the data, so the storage layer does not need to."
  type        = string
  default     = "local-path"
}

variable "storage_size" {
  description = "Data volume size per instance."
  type        = string
  default     = "20Gi"
}

variable "resources" {
  description = "Requests and limits of each Postgres container. The operator gives its init and join containers the same, so a namespace ResourceQuota that requires limits is satisfied only with both `cpu` and `memory` limits set."
  type = object({
    requests = optional(map(string), { cpu = "100m", memory = "256Mi" })
    limits   = optional(map(string), { cpu = "1", memory = "1Gi" })
  })
  default = {}
}

variable "parameters" {
  description = "Extra `postgresql.conf` parameters (`postgresql.parameters`). CloudNativePG manages replication and archiving settings itself."
  type        = map(string)
  default     = {}
}

variable "backup_read_timeout" {
  description = "Seconds barman-cloud waits for the object store to answer a read before boto retries (`--read-timeout` of the WAL archive/restore commands; barman's default is 60). On a shutdown or restart Postgres waits for the last WAL to be archived, so a stalled upload with long timeouts (several 60 s attempts) is minutes of downtime."
  type        = number
  default     = 60

  validation {
    condition     = floor(var.backup_read_timeout) == var.backup_read_timeout && var.backup_read_timeout >= 5 && var.backup_read_timeout <= 300
    error_message = "backup_read_timeout is whole seconds from 5 to 300."
  }
}

variable "smart_shutdown_timeout" {
  description = "Seconds a Postgres instance waits for clients to disconnect on its own (smart shutdown) before a fast shutdown, on a restart or rolling update (`spec.smartShutdownTimeout`, the operator's own default is 0 since 1.31). While it waits, the primary takes no new connections: a long wait is write downtime."
  type        = number
  default     = 180

  validation {
    condition     = floor(var.smart_shutdown_timeout) == var.smart_shutdown_timeout && var.smart_shutdown_timeout >= 1 && var.smart_shutdown_timeout < 1800
    error_message = "smart_shutdown_timeout is whole seconds from 1 to below 1800 (the operator's stopDelay, which must leave time for the fast shutdown that follows)."
  }
}

variable "service_name" {
  description = "Extra Service clients connect to, selecting the current primary (e.g. the name clients of a server this cluster replaces already use). Empty = only the operator's `<name>-rw` / `-ro` / `-r` Services."
  type        = string
  default     = ""
}

variable "superuser_secret_name" {
  description = "Name of the Secret with the `postgres` superuser credentials. Empty = `<name>-superuser`."
  type        = string
  default     = ""
}

variable "superuser_password" {
  description = "Password of the `postgres` superuser. Pass the current server's password so that tools logging in as `postgres` keep working after a switch."
  type        = string
  sensitive   = true
}

# ── Second cluster (distributed topology) ──────────────────────────────────

variable "replica_cluster" {
  description = <<-EOT
    A second Cluster in `namespace` that continuously copies the main one, e.g. on nodes at another site so the data survives losing the first. Null = none.
    - `name`: its Cluster name (Services `<name>-rw` / `-ro` / `-r`); must differ from `name`.
    - `instances`, `nodes`: like the main cluster's.
    - `tolerations`: for nodes with taints (e.g. edge nodes), Kubernetes toleration objects.
    - `storage_size`: null = `storage_size`.
    - `resources`: null maps = the main cluster's `resources` maps.
    - `parameters`: merged over `parameters` (e.g. a smaller `shared_buffers`).
    It starts as a `pg_basebackup` copy of the main cluster and then streams from it (TLS client certificate of the operator's `streaming_replica` user), with the main cluster's WAL archive as fallback when backups are on. It uses the same superuser Secret, image and backup store (archived under its own name), and the main `parameters` unless `parameters` here overrides some. Asynchronous: a failover to it loses what it had not received yet.
    Keep backups on with it: the source keeps no replication slot for it, so without the WAL archive an outage longer than the source's WAL retention means re-cloning it.
  EOT
  type = object({
    name      = string
    instances = optional(number, 1)
    nodes     = optional(list(string), [])
    tolerations = optional(list(object({
      key      = optional(string)
      operator = optional(string)
      value    = optional(string)
      effect   = optional(string)
    })), [])
    storage_size = optional(string)
    # Its own requests/limits (each map replaces the main cluster's whole
    # map when set) and parameters merged over `parameters`, e.g. a
    # smaller `shared_buffers` on smaller nodes. Settings a standby must
    # match or exceed (max_connections, max_worker_processes, ...) stay
    # inherited; do not lower them here.
    resources = optional(object({
      requests = optional(map(string))
      limits   = optional(map(string))
    }), {})
    parameters = optional(map(string), {})
  })
  default = null

  validation {
    condition     = var.replica_cluster == null || can(regex("^[a-z]([-a-z0-9]*[a-z0-9])?$", var.replica_cluster.name))
    error_message = "replica_cluster.name must be a DNS label starting with a letter."
  }

  validation {
    condition     = var.replica_cluster == null || try(var.replica_cluster.instances >= 1, false)
    error_message = "replica_cluster.instances must be at least 1."
  }
}

variable "primary_cluster" {
  description = <<-EOT
    With `replica_cluster`: which of the two clusters takes writes, `name` or `replica_cluster.name`. Empty = `name`. Both clusters and `service_name` follow it.
    Changing it is a failover: the named cluster promotes at once, without waiting for the other; the other demotes when (or as soon as) the operator reaches it. A former primary that had diverged must be recreated afterwards (see the README).
  EOT
  type        = string
  default     = ""
  nullable    = false
}

# ── Backups (Barman Cloud plugin → S3-compatible storage) ─────────────────

variable "backup_bucket" {
  description = "Bucket for the WAL archive and base backups. Empty (with `backup_endpoint`) leaves backups off."
  type        = string
  default     = ""
}

variable "backup_endpoint" {
  description = "S3-compatible endpoint URL (e.g. `https://s3.us-east-005.backblazeb2.com`)."
  type        = string
  default     = ""
}

variable "backup_prefix" {
  description = "Path inside the bucket. Backups land under `s3://<bucket>/<prefix>/<cluster name>/`."
  type        = string
  default     = "cnpg"
}

variable "backup_access_key_id" {
  description = "Access key id for the bucket."
  type        = string
  default     = ""
  sensitive   = true
}

variable "backup_secret_access_key" {
  description = "Secret access key for the bucket."
  type        = string
  default     = ""
  sensitive   = true
}

variable "backup_sidecar_resources" {
  description = "Requests and limits of the Barman Cloud sidecar the plugin adds to every instance pod (it ships WAL and runs base backups)."
  type = object({
    requests = optional(map(string), { cpu = "50m", memory = "64Mi" })
    limits   = optional(map(string), { cpu = "500m", memory = "512Mi" })
  })
  default = {}
}

variable "backup_retention" {
  description = "How long base backups and the WAL they need are kept (Barman retention policy, e.g. `30d`)."
  type        = string
  default     = "30d"
}

variable "backup_schedule" {
  description = "Base backup schedule. Six-field cron with seconds first (`0 0 2 * * *` = 02:00 daily)."
  type        = string
  default     = "0 0 2 * * *"
}

# ── Monitoring ──────────────────────────────────────────────────────────────

variable "prometheus_selector_labels" {
  description = "Labels the cluster's Prometheus selects PodMonitors and PrometheusRules by (kube-prometheus-stack: `release = <its release name>`)."
  type        = map(string)
  default     = { release = "kube-prometheus-stack" }
}

# ── One-off copy from another Postgres server ───────────────────────────────

variable "sync" {
  description = <<-EOT
    Copy every database and role from another Postgres server into this cluster with a Job, e.g. to move off a single-instance server. Null = no Job.
    - `source_host` / `source_secret`: the server and a Secret in `namespace` with its superuser password under `POSTGRES_PASSWORD`.
    - `run`: any id; the Job runs once per value (change it to run again). Empty = no Job.
    - `mode`:
      - `rehearsal` copies while the source keeps running and taking writes; the copy is a throwaway, row-count differences are reported, not fatal.
      - `cutover` first freezes the source (`CONNECTION LIMIT 0` on its databases and ends non-superuser sessions; superusers still connect), so nothing is written after the dump starts; then copies and fails on any row-count or role difference.
      - `thaw` only lifts the freeze (`CONNECTION LIMIT -1`), to roll a cutover back.
      - `drop` deletes the listed databases on the source once they live here, after a cutover whose Job passed its verification. Checked first, for all of them: source and target are different servers; each database is frozen on the source (a cutover's `CONNECTION LIMIT 0`) with no sessions open, and every one of its tables is in this cluster with at least as many rows. A failed check drops nothing. Needs `databases`. Irreversible; roles stay.
    - `databases`: only these databases (e.g. to move one tenant to another cluster); empty = all. A listed database missing on the source fails the Job. `cutover` and `thaw` then freeze and thaw only these. Roles are copied all the same (a database's owner and grantees must exist).
    - `timeout`: how long Terraform waits for the Job (a Terraform duration); a large database takes longer than the default.
    Every copy recreates the target databases (`pg_dump --create --clean`), so nothing may use them yet. Roles keep their password hashes, so client credentials stay valid.
  EOT
  type = object({
    source_host   = string
    source_secret = string
    run           = optional(string, "")
    mode          = optional(string, "rehearsal")
    databases     = optional(list(string), [])
    timeout       = optional(string, "30m")
  })
  default = null

  validation {
    condition     = var.sync == null || contains(["rehearsal", "cutover", "thaw", "drop"], try(var.sync.mode, ""))
    error_message = "sync.mode must be `rehearsal`, `cutover`, `thaw` or `drop`."
  }

  validation {
    condition     = var.sync == null || try(var.sync.mode, "") != "drop" || length(try(var.sync.databases, [])) > 0
    error_message = "sync.mode drop needs a non-empty `databases` list."
  }

  validation {
    condition     = var.sync == null || length(distinct(try(var.sync.databases, []))) == length(try(var.sync.databases, []))
    error_message = "sync.databases lists a database twice."
  }

  validation {
    condition     = var.sync == null || can(regex("^([a-z0-9]([-a-z0-9]{0,30}[a-z0-9])?)?$", try(var.sync.run, "")))
    error_message = "sync.run must be empty or a short DNS label (it is part of the Job name)."
  }

  validation {
    condition     = var.sync == null || alltrue([for d in try(var.sync.databases, []) : can(regex("^[a-z_][a-z0-9_]*$", d))])
    error_message = "sync.databases: plain lowercase database names ([a-z_][a-z0-9_]*)."
  }
}

# ── Managed roles ──────────────────────────────────────────────────────────

variable "managed_roles" {
  description = <<-EOT
    Roles CNPG keeps declaratively on the primary (`spec.managed.roles`), e.g. a
    provisioner that an application uses to create its own databases. Each role's
    password comes from a Secret this module writes (`<name>-role-<role>`). CNPG
    reconciles only the roles listed here; roles created at runtime by these
    roles are left alone. Superuser/replication/bypassrls are never granted
    through this input. Attributes:
    - `name`: the Postgres role name.
    - `password`: its password (the caller generates and keeps it).
    - `login` (default true), `createdb` (false), `createrole` (false).
    - `connection_limit`: max concurrent connections; -1 = unlimited.
  EOT
  type = list(object({
    name             = string
    password         = string
    login            = optional(bool, true)
    createdb         = optional(bool, false)
    createrole       = optional(bool, false)
    connection_limit = optional(number, -1)
  }))
  default = []
}
