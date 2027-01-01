# Changelog

All notable changes to this module are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/);
the project itself follows [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Security
- Default image `seafileltd/seafile-mc:14.0.13` (was 14.0.9): 14.0.11 fixes a block overwrite through sync uploads (CVE-2026-144614) and HTTP response splitting in file downloads (CVE-2026-158300); 14.0.12 an unauthenticated upload-status endpoint. The `md_server_snapshots` table upstream asks for in 14.0.11 belongs to the separate metadata server, which this module does not run. Legacy wikis can no longer be created or opened (14.0.11); encrypted libraries reject API tokens (14.0.13).
- MySQL image pinned to the 2026-12-15 build of `mysql:8.4.13` (`@sha256:2eefa371…`): same MySQL, rebuilt with OS and bundled-tool fixes (libxml2, Go stdlib in gosu, mysqlsh's Python packages).


### Added
- `preferred_node_affinity` (label => values): soft node preference (`preferredDuringScheduling`, weight 100).
- `storage_layout = "data"` (PVC `data-seafile`, /shared = its `data/`) and
  `storage_seed_class`: one-time copy of the `root`-layout `seafile-data` PVC
  on the first start (modules/volume-seed).

### Changed
- Seafile database MySQL 8.4.13.
- Default image `seafileltd/seafile-mc:14.0.9` (was 13.0.21). The 13 → 14
  Docker upgrade steps need nothing from this module: cache is already Redis,
  and it sets none of the settings 14.0 removed (`DISABLE_ADFS_USER_PWD_LOGIN`,
  `ENABLE_CHANGE_PASSWORD`, `ENABLE_SSO_USER_CHANGE_PASSWORD`). WebDAV,
  metadata/thumbnail servers and Seafile AI are not deployed. Seahub migrates
  its database on the first 14.0 start.

### Added
- MySQL setup container gets resource requests/limits.
- With OIDC on, `CLIENT_SSO_VIA_LOCAL_BROWSER = True`: desktop clients log in
  through the system browser (passkeys work there, not in their web view).

### Security
- MySQL setup Job reads the password from a Secret instead of the script.

### Security
- The running pod no longer receives the MySQL root password: it was still
  in the env_from bootstrap Secret despite the comment saying otherwise;
  only the setup Job uses it.

### Fixed
- **First-boot bootstrap conflict — `seahub_settings.py` no longer
  mounted via ConfigMap subPath.** Seafile's first-boot installer
  WRITES `seahub_settings.py` to populate DB credentials + Django
  `SECRET_KEY` + other runtime values; mounting a ConfigMap over
  that path makes it read-only and bootstrap fails on
  `OSError: [Errno 30] Read-only file system`. ConfigMap +
  subPath volume_mount + `checksum/seahub-settings` pod annotation
  removed. OIDC + reverse-proxy URL config now lives outside the
  engine — operator configures via Seahub admin UI on first login
  (bootstrap super-user password remains available via
  `terraform output -raw <module>_admin_password`). Canonical fix
  is a postStart hook that APPENDS our config block after bootstrap
  settles; deferred as a follow-up — current shape is workable for
  single-operator deployments where one-time UI configuration is
  acceptable.
- **Readiness probe switched from HTTP GET to TCP socket.** Seahub's
  `/` returns 302 to `/accounts/login/`, kubelet follows the redirect,
  the login page render can take >15s on a constrained node, and the
  probe times out waiting for HTTP headers — pod never reaches Ready
  on slower hardware. TCP probe just confirms nginx is listening on
  :80, which is sufficient for ingress routing; deeper application
  health surfaces through real Seahub paths from external clients.
- **Liveness probe removed entirely.** Seafile's all-in-one bootstrap
  (MySQL schema population, Django migrations, ccnet init, nginx
  upstream warmup) is slow on first start. A liveness probe with a
  tight kill timer creates a restart-loop death spiral — kubelet
  kills the pod mid-bootstrap, the next pod re-runs bootstrap from
  the persistent volume's mid-state, never converges. Restarting an
  actually-deadlocked Seafile is the operator's call, not the
  kubelet's. Readiness probe `initial_delay_seconds` bumped to 5min
  so it doesn't ding the pod while bootstrap is still populating.

### Added
- **`var.redis_password` — sensitive Redis auth credential.** The
  shared platform Redis is password-protected; Seafile 13 doesn't
  get its own scoped ACL user at engine-level (no per-app provisioner
  Job for Seafile), so it uses the default user with full access.
  Caller wires from `module.redis.default_password`. Empty default
  preserves zero-config behaviour for cluster Redis with auth
  disabled.

### Changed
- IngressRoute renamed from `seafile` to `seafile-fileserver` and
  scoped to the `/seafhttp` path only. The catch-all `Host(...)` →
  Seahub :80 route is no longer engine-emitted — it lands via the
  standard operator-side `kind: external` component yaml +
  domain-yaml route entry (same pattern Roundcube/mail uses), so
  the hostname mapping lives in one place (the domain yaml) and
  doesn't compete with an engine-side catch-all on the same host.

### Added
- Initial release. Single-pod Deployment of upstream
  `seafileltd/seafile-mc:13.x` (Seahub + ccnet + fileserver bundled).
  Backed by the platform's shared MySQL (Seafile 13 CE is MySQL-only)
  and Redis (default cache backend since 13). Longhorn-backed PVC
  mounted at `/shared` for libraries, blobs, history, ccnet state.
- One-shot setup Job creates the three Seafile databases (`ccnet_db`,
  `seafile_db`, `seahub_db`) plus a scoped `seafile` MySQL user via
  the shared instance's root credential — root password stays out of
  the running pod's bootstrap Secret.
- OIDC integration via `seahub_settings.py` ConfigMap rendered from
  Zitadel client (caller wires `oidc_client_id` /
  `oidc_client_secret` from a `module "<x>_oidc"` callsite).
  Auto-provisions Seafile users on first SSO login.
- Traefik IngressRoute splits `/seafhttp/*` (fileserver, after
  `StripPrefix`) from everything-else (Seahub UI). Bundled Caddy is
  bypassed — Traefik does TLS termination at the cluster boundary.
- Recreate strategy on the Deployment so two pods never share the
  PVC (Seafile holds open file handles on `/shared/seafile-data`).
