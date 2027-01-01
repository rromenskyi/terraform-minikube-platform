# Changelog

All notable changes to this module are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/);
the project itself follows [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Fixed
- Sentinel: a restarted Valkey no longer comes back as an empty primary
  while a replica can take over. Storage is an emptyDir with AOF/RDB off,
  so when the primary restarted before Sentinel failed over (a crash, or the
  chart's 20 s preStop failover running out), the chart started it as the
  primary again and the replicas full-synced from it: a rolling update wiped
  the whole cache this way. `scripts/empty-primary-guard.sh` (appended
  through `replica.preExecCmds`) now asks every peer Sentinel: if any names
  another primary that answers as one, the node joins it as a replica; otherwise it requests a
  failover and starts as a replica of the promoted node. If the outcome is
  unclear it exits so the container retries. It still starts as an empty
  primary when no peer Sentinel answers or every peer answers `NOGOODSLAVE`
  (e.g. the only promotable replica is down: `no_primary_nodes` replicas
  never qualify). Sentinel may also promote a replica still in its initial sync if
  the primary fails within seconds of that replica's restart.

### Security
- ACL keeper image redis 8.10.5-alpine (was 8.10.3), an upstream security release. The keeper only uses its client.
- Sentinel: Valkey and Sentinel `latest` digests of 2026-12-09 (Valkey 9.2.2,
  Sentinel 9.2.2; were 9.1.2 / 9.1.3). OS package fixes (curl, expat, krb5,
  glibc among others).

### Changed
- Sentinel: HAProxy 3.2 (LTS; was 3.0); Valkey and Sentinel digests of 2026-11-08 (same versions, 9.1.2 and 9.1.3, rebuilt images).

### Security
- **BREAKING (layout):** ACL Secrets move to their own namespace
  (`acl_namespace`, default `redis-acl`); the keeper's Role lives there,
  so it no longer can list every Secret in the Redis namespace. Producers
  write `redis-acl-*` into `module.redis.acl_namespace`.

### Security
- ACL keeper: `SETUSER <user> resetpass ...` so a rotated password replaces
  the old one instead of adding to it, and users no ACL Secret declares
  (offboarded projects) are deleted (`default` excepted).

### Changed
- Valkey chart 5.6.5; Valkey and Sentinel `latest` digests of 2026-10-31 (Valkey 9.1.2, Sentinel 9.1.3).
- ACL keeper image redis 8.10.3-alpine.
- Sentinel mode rejects `storage_class`: it runs as a cache with AOF/RDB
  off, so the PVC only suggested durability it doesn't have.

### Added
- `sentinel.no_primary_nodes`: replicas on listed nodes never get promoted
  (`replica-priority 0`); HAProxy runs only next to Valkey pods, off those nodes.
- `sentinel.image_digest` / `sentinel_image_digest`, defaulting to the
  2026-09-30 `latest` builds, so every node runs the same Valkey.

### Changed
- **Disable AOF/RDB persistence on the Sentinel cache** via `commonConfiguration`
  (`appendonly no`, `save ""`). The data volume is an emptyDir (no PVC), so the
  cache never survives a restart anyway, but the chart-default `appendonly yes`
  fsynced to the node's local disk every second — under host disk contention
  that fsync stalled ("Asynchronous AOF fsync is taking too long — disk is
  busy?"), briefly wedging the server and dropping in-flight client connections
  (WordPress object-cache logged `Error while reading line from the server` and
  fell back to slow uncached page loads → occasional origin timeouts). Removing
  the fsync removes the stalls. Only overrides the chart's default
  `commonConfiguration`; the default `disableCommands: [FLUSHDB, FLUSHALL]`
  (separate field) is untouched.

### Added
- **`redis-acl-keeper` — per-tenant ACL users that survive Valkey restarts.**
  The Sentinel chart is effectively ephemeral (no `aclfile`, no PVC), so ACL
  users created at runtime vanished on every Valkey pod restart / node reboot,
  `WRONGPASS`-ing every tenant until manual re-application. The keeper is a
  tiny Deployment (+ namespace-scoped `get,list secrets` Role) that lists the
  `redis-acl-<ns>` Secrets each consuming project now writes (one
  `ACL SETUSER` line, password as a SHA-256 hash — no plaintext) and re-applies
  every line to **each** Valkey node directly on a 10s loop. Direct-to-node
  (not via the Service) because Valkey does not replicate ACL changes — every
  node is primed so a Sentinel failover never re-breaks auth. Replaces the
  per-tenant one-shot `redis-setup` Jobs (removed from `modules/project`).

### Changed
- File layout split into `main.tf` / `variables.tf` / `outputs.tf` per AGENT.md
  module conventions. Pure file reorganisation — no resource, input, output, or
  default value changed; `terraform plan` is identical before and after.
- Initial `README.md` and `CHANGELOG.md` added per AGENT.md module conventions.
