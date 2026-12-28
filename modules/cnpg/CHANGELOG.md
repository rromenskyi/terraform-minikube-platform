# cnpg Changelog

All notable changes to this module will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this module adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- `install_operator` (default true): false for a further cluster whose operator and backup plugin another instance of the module installs.
- `sync.mode = "drop"`: deletes the listed databases on the source after a cutover, only if each is frozen there with no sessions and every table is in this cluster with at least as many rows.
- `sync.databases`: copy (and freeze, thaw) only the listed databases; `sync.timeout`: how long Terraform waits for the copy Job (default 30m, as before).
- `backup_read_timeout`: barman-cloud `--read-timeout` for WAL archive and restore (default 60, barman's own).
- `smart_shutdown_timeout` (`spec.smartShutdownTimeout`, default 180 as the operator's).
- `replica_cluster.resources` and `replica_cluster.parameters`: the second cluster's own requests/limits and parameters merged over `parameters` (e.g. a smaller `shared_buffers` on smaller nodes).

### Changed
- CloudNativePG operator 1.31.0 (chart 0.30.0, was 1.30.1). **Restarts every Postgres instance once**: the Pod definition changes. Instance pods no longer mount a service account token by default; new databases revoke `CONNECT` from `PUBLIC`, existing ones keep it.
- PostgreSQL 18.7 (`ghcr.io/cloudnative-pg/postgresql:18.7-standard-trixie`, was 18.6). **Rolls every cluster:** CNPG recreates the replicas and then restarts or switches over the primary (a short write outage per cluster).
- plugin-barman-cloud chart 0.9.0 (v0.16.0): zstd base backups, S3 addressing style and SSE-C, multiple plugin replicas; its sidecar image fixes GHSA-6q48-6c7w-9gw2 (certifi). CNPG rolls every cluster with backups on to the new sidecar right after the upgrade (replicas recreated, primary restarted or switched over per `primaryUpdateMethod`); the plugin Deployment itself is `Recreate`, so a backup started in that minute retries.

### Added
- `managed_roles`: declarative roles on the primary (CNPG
  `spec.managed.roles`), each with its password in a module-written Secret
  (`<name>-role-<role>`). For a provisioner role (`createdb`/`createrole`,
  no superuser) an application can create its own databases without a
  superuser. CNPG reconciles only the listed roles; roles those create at
  runtime are left alone.
- `replica_cluster` / `primary_cluster`: a second Cluster in the same
  namespace (e.g. on another site's nodes, with `nodes` and `tolerations`)
  that follows the main one as a CloudNativePG distributed topology. It is
  bootstrapped with `pg_basebackup`, streams over TLS with the main
  cluster's WAL archive as fallback, and archives and backs up under its own
  name. `primary_cluster` names the cluster that takes writes; the
  `service_name` Service, `host` and `ro_host` follow it. Changing it is a
  failover; the README has the runbook. Per-cluster alerts, plus
  `CNPGReplicaClusterNotStreaming`. Outputs `replica_cluster_name` and
  `primary_cluster`.

### Changed
- The cluster's alerts carry `namespace` and `cnpg_cluster` labels, so two
  clusters' alerts stay distinct in Alertmanager.
- `service_name`: an extra Service under a caller-chosen name that selects
  the current primary; `host` points at it when set.
- `superuser_secret_name` (default `<name>-superuser`); `namespace` output.

### Changed
- The superuser Secret is `Opaque` (the operator reads only the
  `username` / `password` keys), so a former server's Secret can be taken
  over in place.

### Added
- `sync`: a Job that copies every database and role from another Postgres
  server (`pg_dumpall --roles-only` + `pg_dump --create --clean` per database)
  and verifies role lists and per-table row counts. Modes: `rehearsal`
  (source keeps running), `cutover` (source frozen first with
  `CONNECTION LIMIT 0`, any difference fails), `thaw` (lifts the freeze).

### Fixed
- CPU limit on the Postgres containers (default `1`) and requests/limits on
  the Barman Cloud sidecar (`backup_sidecar_resources`): a namespace
  ResourceQuota that requires limits rejected the instance pods.

### Added
- Initial module: CloudNativePG operator (chart 0.29.1, operator 1.30.1) and
  Barman Cloud plugin (chart 0.8.1), a Postgres 18 cluster with required
  anti-affinity, optional node list, synchronous replication with
  `dataDurability: preferred`, data checksums and an enabled `postgres`
  superuser; WAL archiving and scheduled base backups to S3-compatible
  storage; PodMonitor and PrometheusRule (missing instances, replication
  lag, WAL archiving failures).
