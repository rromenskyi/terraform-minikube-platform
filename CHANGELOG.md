# terraform-minikube-platform Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Security
- Open WebUI v0.14.3 (from v0.13.3) in `config/components/chat.yaml`; upstream asks to update as soon as possible for security fixes it has not listed yet. **One-way database migrations** in 0.13.5 (converts the chat history) and 0.14.0 to 0.14.2: back up the data volume first. Everyone signs in again (browser sessions move to HTTP-only cookies), memories saved in a shared folder become visible to everyone in it, and "Open WebUI Access" is off for machine connections without a saved preference.
- KEDA 2.21.2, Seafile 14.0.13 and the Redis ACL keeper image redis 8.10.5: see the module changelogs.
- Stalwart v1.3.2 with WebUI v2.3.1 (was v1.0.3), see the stalwart module changelog.
- WordPress component image `7.2-php8.3-apache` (was `7.1-php8.3-apache`): PHP 8.3.38 with the December 17 security fixes (critical mod_php flaws CVE-2026-151113, CVE-2026-150630), which the 7.1 tag has no build for. **Core moves from 7.1 to 7.2**: on each site open `/wp-admin/` once and press "Update WordPress Database"; until then the admin pages redirect to that prompt.
- terraform-k8s-addons v2.20.0: Traefik v3.8.3 (was v3.7.17) with the advisories fixed since v3.7.18, and Grafana 13.4.1 (seven CVEs, among them the critical CVE-2026-142621).
- Frigate 0.18.4, Zitadel and its login UI v4.23.2, Argo CD v3.6.7 (chart 10.20.14): each fixes published high or critical advisories, see the module changelogs.
- CloudNativePG 1.31.0 (**rolls every Postgres instance**), Vault 2.2.3, VictoriaLogs v1.57.0, vmalert v1.159.0, cloudflared 2026.12.2 (needs TLS 1.3 to the Cloudflare edge).
- MySQL `8.4.13` pinned to its 2026-12-15 rebuild (OS and bundled-tool fixes); nginx 1.31.11-alpine (fallback page, cluster OIDC proxy, static sites); curl 8.24.0 (Zitadel branding Job); vault-config-operator chart v1.0.7. **Restarts the shared MySQL** (a short outage for the WordPress sites); see the module changelogs.
- Valkey and Sentinel 9.2.2 (`latest` digests of 2026-12-09; OS package CVE fixes). Rolls the `redis-valkey-node` pods one by one; see Fixed for why that no longer empties the cache.
- terraform-k8s-addons v2.19.0: kube-prometheus-stack 96.7.0 (Grafana 13.4.0; Grafana chart 15 fixes GHSA-w924-56xw-8jfv, the dashboard sidecars sending the Grafana admin credentials with every request; Prometheus Operator v0.95.2) and cert-manager v1.21.4 (dependency CVE fixes). Alertmanager, the operator's admission webhook, Grafana and node-exporter restart once.
- Zitadel and its login UI v4.22.1 (was v4.20.1): two critical privilege-escalation fixes (GHSA-qx3g-qf45-rmvq, GHSA-5gr8-8wfj-3rhc), account takeover and MFA bypass fixes in Login V2. See the zitadel module changelog.
- Roundcube 1.7.7 (was 1.7.5; PHP 8.4.29): Roundcube's own 1.7.6 / 1.7.7 security fixes and the December 17 PHP security release (critical mod_php flaws CVE-2026-151113, CVE-2026-150630; OPcache CVE-2026-150691). See the roundcube module changelog.
- WordPress component image re-pinned to the current build of `7.1-php8.3-apache` (`sha256:5514072b…`, PHP 8.3.37; was 8.3.36): the November PHP security release (CVE-2026-129496, CVE-2026-126714, CVE-2026-115560 among others). PHP 8.3.38 with the December fixes is not in a build of the tag yet.

### Fixed
- Sentinel-mode Valkey: a restarted primary no longer comes back empty and gets the replicas to drop their data (the 2026-12-10 cache wipe on a rolling update) while a replica can take over: it asks Sentinel to fail over first and starts as a replica. Not covered: no promotable replica up, or no peer Sentinel answering. See the redis module changelog.

### Added
- `services.samba.async_writes` (default false): Samba's default async writes instead of inline ones; see the samba module changelog.
- `services.cnpg.extra_clusters`: further, independent CloudNativePG clusters in the `platform` namespace (e.g. on other nodes or storage), each with its own superuser and B2 backups under its own prefix (`cnpg-<name>` by default). A project puts its Postgres databases on one with `shared_services.postgres.cluster: <name>` in its domain yaml. An item's `sync` copies databases from the platform's Postgres (`databases` limits the copy, and a cutover's freeze, to those); `mode: drop` then deletes the moved databases on the platform's Postgres (the source). See the cnpg module changelog.
- `services.samba.resources`: the Samba container's requests and limits (the module already had the input; the root did not pass it). Defaults stay the module's (2Gi limit); an override replaces the whole object, so give both maps in full. Samba processes writes inline now (see the module changelog): a large write to a slowly flushing volume had got the server OOM-killed.
- dra-driver-dri 0.4.0: a GPU the kernel reports hung (`ring ... timeout` with `amdgpu.gpu_recovery=0`) gets a `NoExecute` device taint until the node reboots, so its pods move to healthy GPUs; the plugin DaemonSet is now privileged (to read `/dev/kmsg`). Alerts `DRIGPUHung`, `DRIKernelLogNotWatched`. See the gpu-dra module changelog.
- `services.node_health` (`node_health.tf`, `modules/node-health`): node-problem-detector marks a node whose kernel logs hung tasks (`KernelDeadlock`), node-readiness-controller keeps a `NoSchedule` taint on it until the condition clears (after a reboot), with alerts. Off by default; `dry_run` (default true) only reports what would be tainted. See the module README.
- `network_policies` presets per project env, with `network_policies.mail_relay_cidrs` / `internet_except` in platform.yaml for the operator-only targets. See the project module changelog.
- `forward_auth.extra_hosts`: Zitadel-gated hosts on another domain than the auth host's (redirect URIs for them). See the oauth2-proxy module changelog.
- `services.gpu_dra.device_shares` and dra-driver-dri 0.3.0. See the gpu-dra module changelog.
- `shared_services.postgres.extensions` in domain yaml: Postgres extensions (e.g. pgvector) created in the project's database. See the project module changelog.
- `host_rate_limit` in component yaml: a request rate limit on every route of a component. See the project module changelog.

### Changed
- Image and chart bumps: PostgreSQL 18.7 (CNPG clusters and the `postgres:18.7-alpine` helper containers), Longhorn chart 1.13.1, argo-cd chart 10.20.12 (Argo CD v3.6.6), Vault 2.2.2, buildkitd v0.35.2, and the 2026-12-09 `bitnami/kubectl` digest. **Rolls the Postgres clusters** (a short write outage per cluster); apply in a quiet moment. See the module changelogs.
- cluster-autoscaler no longer evicts DaemonSet Pods during a scale-down, so the CSI node plugin stays until the workload volumes are unmounted. See the module changelog.
- ARC listener Pods may be evicted by cluster-autoscaler (`safe-to-evict`), so they no longer keep a power-managed node on. See the module changelog.
- `platform` namespace quota 32 → 40 CPU and 64Gi → 80Gi memory limits (`config/limits/platform.yaml`), room for a second Postgres cluster (`services.cnpg.extra_clusters`): limits were at 30 CPU / 55.4Gi.
- `platform` namespace quota 48Gi → 64Gi memory (`config/limits/platform.yaml`): the shared Postgres gets larger limits; limits were already at 45.4Gi of 48Gi.
- trivy 0.76.2 for trivy-operator's scan Jobs and built-in server (fixes CVE-2026-111497 in the trivy image; the latest chart 0.38.1 still ships 0.76.1), and plugin-barman-cloud chart 0.9.0 (v0.16.0; its sidecar fixes GHSA-6q48-6c7w-9gw2). **Rolls the Postgres clusters:** CNPG sees the new sidecar image in each instance's pod spec, recreates the replicas and restarts the primary (with the default `unsupervised`/`restart` update settings: a short write outage per cluster). Apply in a quiet moment. See the module changelogs.
- Security digest: before the advice calls a newer tag a fix, the enricher scans it (a short trivy client Job against trivy-operator's built-in server) and tells the model which findings that tag really fixes, per vulnerability and package. Only verified, non-major fixes go under "Update now"; a major jump is shown as an upgrade to plan; a tag that fixes nothing waits for upstream. The weekly reminder needs a verified fix. Scans run every interval, at most 6 and 20 minutes per run; results are cached in the digest state for 7 days (failures for a day). The Jobs run in a new namespace `alert-llm-enricher-scans` (PSS restricted, small quota, no privileged service account); in the scanner namespace the enricher may only read trivy-operator's ConfigMap. The model may call a service internet-facing only when the runbook says so.
- nginx 1.31.9 (fixes the HTTP/2 CVE-2026-123633 and CVE-2026-123007) for the default component image, `config/components/web.yaml`, the Traefik fallback page and the cluster OIDC proxy. The tag is now exact: with `nginx:alpine` and `IfNotPresent`, nodes kept whatever build they had pulled first. None of these servers speak HTTP/2 here (Traefik proxies to them over HTTP/1.1), so this is hygiene, not an exposure fix. Seafile's own nginx comes with the Seafile image and is not covered.
- terraform-k8s-addons v2.18.0: Traefik chart 42.3.1 (Traefik v3.7.17), kube-prometheus-stack 93.1.0 (Prometheus Operator v0.95.1, Prometheus 3.16.0, Grafana 13.3.0).
- Argo CD chart 10.17.0 (v3.6.1), ARC 0.15.1 (scale sets are now replaced automatically on a controller chart version change), Roundcube 1.7.5 (one-way SQLite schema migration; logout also ends the Zitadel session). See the module changelogs.
- Image and chart bumps: Vault 2.2.1, Vector 0.61.0, git-sync v4.8.0, HAProxy 3.2 (Valkey Sentinel), piraeus chart 2.12.1, smartctl-exporter chart 0.19.1, actions-runner 2.338.2, samba a3.24.4, and fresh digests for the `latest`-only Bitnami images (Valkey, Sentinel, kubectl). See the module changelogs.
- Open WebUI v0.13.3 (from v0.11.4) in `config/components/chat.yaml`. Upstream ships one-way database migrations in 0.12.0, 0.12.1, 0.13.0 and 0.13.1 (back up the data volume first; the component already deploys with `Recreate`), the image moves to Python 3.12, and attached files are no longer preloaded into the conversation by default (models read them with their file tools; turn Preload files back on per model where needed).
- Stalwart v1.0.3 (from 0.16.27), stalwart-cli v1.0.14, WebUI v2.0.5. The first v1 start copies the 0.16 store into a new one with stalwart-migrate (init container `migrate-v1`) and leaves the 0.16 store in place for rollback. OAuth clients sign in again afterwards. See `modules/stalwart/CHANGELOG.md`.

### Fixed
- airllm: the public hostname no longer serves `/metrics` (403). It exposed alias, provider, model, token and cost counters to anyone; the in-cluster scrape is unaffected.
- forward-auth (`auth: zitadel`): logins are no longer all rejected as "Not authorized" when `forward_auth.allowed_emails`/`allowed_domains` is set. The Zitadel application now puts the e-mail into the ID token, which is the only place traefik-forward-auth reads it from. Users who hit the error clear the `_forward_auth` cookie (or log out at the auth host) once.
- gpu_dra: dra-driver-dri 0.2.3 reads DRM fdinfo only for processes of pods holding a GPU claim, and skips their pause process. It listed every process on the node, and AppArmor denied and logged each read of a host process, privileged pod or pause container (about 1100 kernel audit lines an hour per GPU node).
- git-sync v4.8.0 sidecars start again: they pass `--git-config=safe.directory:*`, which git-sync stopped setting itself (the git-sync-init container failed with `detected dubious ownership`).
- Stalwart signs outgoing mail with the module's DKIM key, the one published in DNS. Before, the module's key never reached Stalwart, which signed with self-generated keys that were not in DNS. Existing domains switch to manual DKIM management and lose their signatures under other selectors.

### Added
- `services.cnpg.backup_read_timeout` → barman-cloud `--read-timeout` for WAL archive/restore. On 2026-11-25 one WAL upload to B2 stalled for ~7 minutes and the primary could not finish its shutdown until it completed; uploads normally take ~3 s, with occasional stalls of 1.5–16 minutes on several days.
- `services.cnpg.parameters` (postgresql.conf), `services.cnpg.smart_shutdown_timeout` (seconds the primary waits for clients before a fast shutdown on a restart; operator default 180 meant 3 minutes of write downtime per roll), and per-cluster `replica_cluster.resources` / `replica_cluster.parameters` so the cloud copy on small VPS nodes keeps smaller memory settings than the home cluster.
- `services.cnpg.resources` sets the Postgres containers' requests and limits (both clusters); unset keeps the module defaults (limit 1Gi). On 2026-11-24 a single backend outgrew 1Gi and the OOM kill of the primary caused a failover.
- NVR: module `nvr` (services.nvr) runs Frigate 0.18.2 to record cameras and detect objects. Configuration is Frigate's config.yml as an object in `services.nvr.frigate_config`; camera credentials come from Vault (`services.nvr.vault_path`, default `platform/cameras`) through a narrow VSO role and are referenced as `{FRIGATE_*}` placeholders. Recordings and the database live on two volumes of `services.nvr.storage_class`. Port 5000 has no login of its own: route it only through `auth: zitadel`. See `modules/nvr/README.md`.
- `monitoring.node_exporter_textfile_dir`: node-exporter textfile collector for a host directory (terraform-k8s-addons v2.17.0), so host-side scripts can publish metrics. Empty (default) keeps it off.
- `monitoring.disabled_builtin_rules`: kube-prometheus-stack built-in alert rules to switch off entirely (terraform-k8s-addons v2.16.0), for rules that do not fit the cluster; `muted_builtin_alerts` only keeps them out of notifications.
- kured reboot gating: `services.kured.blocking_alerts` (alert names) holds node reboots while any of them is pending or firing in the in-cluster Prometheus, so the next node is not rebooted before the cluster has recovered from the previous one (terraform-k8s-addons v2.15.1). Empty (default) keeps the old behaviour.
- Security digest in the alert enricher (`services.alert_llm_enrichment.security_digest_interval_hours`, default 0 = off; needs `services.security_scan`). Every interval it reads trivy-operator's VulnerabilityReports (ReplicaSets that no longer own pods are skipped) and asks each affected image's registry for newer tags (v2 API, anonymous token; private repositories show as unknown). It sends only when something changed since the last digest: a vulnerability not reported before (keyed by repository, so a bump that keeps a finding is not new) or a newer tag for an affected image; findings that went away are listed as fixed in the next one, and images that could be updated but weren't are reminded of after `security_digest_reminder_days` (default 7). A digest is one LLM call (what to bump first, what waits for upstream; switching a service off only when the runbook marks it non-critical and exposed and the finding has no newer image), an HTML e-mail with a plain-text alternative, an `image-inventory.xlsx` attachment (every running image: status — up to date, patch or newer version available, floating tag, digest only, unknown — newer tags, fixable critical/high counts, digest pinning, workloads; plus one row per finding) and a push. What the last digest reported lives in the ConfigMap `alert-llm-enricher-security-state` (the enricher's new Role may get and patch only that ConfigMap); its ClusterRole gains `list` on `vulnerabilityreports`. With the digest on, the per-image `ImageVulnerabilities` alert is dropped (new security-scan input `image_alert_enabled`); `SecurityScanNoData` stays.

### Security
- Image and chart bumps after the trivy-operator report: Zitadel and its login UI v4.20.1 (Next.js 16.4.3), MetalLB 0.16.2 (gRPC 1.84, CVE-2026-33186), Argo CD chart 10.11.7 (v3.5.7), vault-config-operator chart v1.0.6, buildkitd v0.34.2.
- metrics-usage-report CronJob: current `python:3.14-slim` digest (the pinned one carried a critical certifi finding).
- Image and chart bumps that trivy shows lowering the findings: VictoriaLogs v1.53.0, cloudflared 2026.10.5, curl 8.23.0 (Zitadel branding Job), BuildKit v0.34.1, vault-config-operator chart v1.0.5 (its ServiceMonitor kept: the chart's `enableMonitoring` default became false), trivy-operator chart 0.37.0 (trivy 0.75, operator 0.35).
- Zitadel and its login UI v4.19.5. The login route also refuses Next.js's image optimizer path (`/ui/v2/login/_next/image`), which the login UI does not use and which had unauthenticated RCE bugs.
- Argo CD chart 10.11.6 (v3.5.6), fixing CVE-2026-77459 (AppProject restrictions bypassed by PreDelete/PostDelete hooks).

### Changed
- disk-health: smartctl-exporter CPU limit 500m (was 200m). Each collection is a short `smartctl` burst that the old limit throttled (CPUThrottlingHigh on a 4-disk node); the new limit leaves headroom for it.
- cluster-autoscaler v1.37.0: a pending pod whose DRA claim (a GPU) fits the devices in plugpool's node group templates (plugpool 0.2.0) can now power a machine on.
- Image and chart bumps (2026-10-31): MySQL 8.4.13 (shared, per-project, Seafile, platform-dash), cloudflared 2026.10.7, Zitadel and its login UI v4.20.0, Valkey chart 5.6.5, trivy-operator chart 0.38.1 (trivy 0.76.1), prometheus-smartctl-exporter chart 0.19.0, vmalert v1.155.0, samba a3.24.3, busybox 1.38.0 (cluster-autoscaler poweroff pod). Current digests for the same tags: Valkey/Sentinel and `bitnami/kubectl` `latest`, WordPress 7.1, Roundcube 1.6.20, python 3.14-slim (metrics-usage-report), busybox 1.38 (speaches). Zitadel v4.20 is built with Go 1.26.10: outbound TLS rejects chains through the compromised eMudhra intermediate CAs (endpoints behind them need new certificates), URLs with invalid colons in the host are rejected, and post-quantum hybrid key exchange is on by default.
- terraform-k8s-addons v2.14.1: Traefik chart 41.7.1 (Traefik v3.7.14), cert-manager v1.21.3.
- Patch bumps: Vault 2.1.2 (also the backup CronJob), vault-secrets-operator chart 1.6.2, kube-rbac-proxy v0.23.1, the Redis ACL keeper image redis 8.10.3, Stalwart v0.16.27, git-sync v4.4.3 (component default), Open WebUI v0.11.4. Minor bumps of helper images: busybox 1.38 (speaches init), nginx 1.31 (cluster OIDC proxy), alpine 3.24 (Stalwart helpers), python 3.14 (alert enricher). **Stalwart ≥ 0.16.26's glibc image needs an x86-64-v2 CPU** and refuses to start on older CPUs or VMs with a generic CPU model (use the `-alpine` image there).
- Alert enricher: the answer, headings included, is asked for in `language`, with commands, resource names and quoted log text kept as they are (the instruction is now also the last line of the prompt, kept even when the prompt is cut; models drifted back to English mid-answer); `apply`, `run`, `debug` and `cp` join the forbidden suggestions; temperature 0.2 for both backends.
- Alert enricher diagnoses a whole Alertmanager notification at once (one LLM call, one e-mail per group instead of one per alert). The model now also gets: the log lines around each match (VictoriaLogs `stream_context`, repeats folded with counts); the pod's owner, node state and warning events, and the owner's current pods when the alerting pod is gone; every other alert firing in the cluster (recent ones in full, long-standing ones counted); and each rule's new `description`. A fixed system prompt allows only read-only checks and asks for a set answer format. Secrets of recognised shapes (password/token/key fields and flags, Bearer, URL credentials, JWTs, private keys, known token prefixes, long random tokens, the push topic) are masked in the log text and in the answer before the e-mail and the push leave the cluster — best effort, not a guarantee. The e-mail hand-off is retried, and a failed e-mail no longer suppresses the push. New settings under `services.alert_llm_enrichment`: `runbook_file` (an operator runbook appended to the system prompt), `push` (when `monitoring.alert_push_url` is set, the diagnosis also goes there as an ntfy push; default on), `max_tokens`, `prompt_char_budget` and `alertmanager_url`. The enricher's ClusterRole gains `get` on nodes.
- cluster-autoscaler: plugpool 0.2.0, whose node group templates carry the DRA devices (ResourceSlices) of the powered-off machines (stored in the ConfigMap `plugpool-template-slices`); used by cluster-autoscaler 1.37+, ignored by 1.36.

### Fixed
- `./tf` state lock: releasing it retries a failed read or DELETE (the S3-compatible store returns an occasional 5xx) instead of silently leaving a finished run's lock behind, which blocked the next run until the lock went stale. If the lock still cannot be released, the wrapper says so and exits non-zero.
- Zitadel provider sends the instance domain as `x-zitadel-instance-host` instead of `Host`. Zitadel v4.20 (Go 1.26) resets gRPC streams whose `host` header differs from `:authority` (`RST_STREAM ... PROTOCOL_ERROR`), which broke every plan in `port_forward` mode.
- Zitadel login UI probes use its `/ui/v2/login/ready` and `/ui/v2/login/healthy` endpoints instead of the login page, which made Zitadel log `Instance.NotFound` for the pod IP on every probe.
- Alert enricher: a long non-English diagnosis no longer fails the ntfy push with 413. The JSON body is sent as UTF-8 instead of `\uXXXX` escapes (which tripled Cyrillic text), and the message is shortened until the whole body fits ntfy's JSON body limit (twice its 4 KiB message limit); the push title is capped at 200 bytes.
- gpu_dra: `DRIClaimVRAMOverClaim` and the "Per-pod VRAM" dashboard panel name the GPU-using pod instead of the dra-driver-dri plugin pod that exports the metric; the alert also names the node.
- gpu_dra: dra-driver-dri 0.2.1 counts each DRM client once; per-pod VRAM was doubled for processes with dup'ed DRM fds (RADV), raising a false DRIClaimVRAMOverClaim.

### Added
- Alert enricher: `services.alert_llm_enrichment.api` = `openai` sends the diagnosis request to an OpenAI-compatible server that needs no API key (`url`, including `/v1`; e.g. llama.cpp or vLLM) instead of the shared Ollama; thinking is turned off through `chat_template_kwargs`. `model` names the model for either backend; `ollama_model` still works as its older name when `model` is empty. When the model call fails or returns a malformed or empty answer, the e-mail still goes out with a "diagnosis unavailable" note.
- cluster-autoscaler for power-managed node pools (`modules/cluster-autoscaler`, `cluster_autoscaler.tf`): a pool in `node_pools` with `autoscaling` (min, max, machine template) and `power` (Vault path of the plugs' password, plug URL + switch per node) becomes a cluster-autoscaler node group served by the plugpool sidecar, which powers machines on and off through their ESPHome plugs. `services.cluster_autoscaler` turns it on; the plan fails on inconsistent pool declarations or when the autoscaler's `node_selector` selects an autoscaled pool. plugpool reads only the plug password (narrow Vault role `vso-platform-plugpool`).
- Volume locality: components and Roundcube with volumes on a LINSTOR StorageClass prefer the nodes holding the volume's copies (the storage pool's `node_selector`, new piraeus output `volume_preferred_node_selectors`), so their data is a local copy and they stay off nodes that hold none (e.g. a power-managed pool). Affected pods restart once.
- `services.longhorn.cluster_autoscaler_enabled`: Longhorn's cluster-autoscaler mode, so its instance-manager PodDisruptionBudgets stop blocking the scale-down of nodes that hold no attached volume and no last healthy replica.
- buildkitd: `services.buildkitd.storage_class` / `storage_size` put the build cache on a PVC instead of the hostPath (on a replicated class it follows the Pod), and `services.buildkitd.node_pool.preferred` gives a soft node-pool preference. Switching starts with a cold cache. Default unchanged.
- Node pools (`node_pools.tf`): `node_pools` (pool => nodes) and `node_pool_label` (default `node-pool`) in `config/platform.yaml`; the plan fails when a registered node's pool label disagrees with `node_pools` or a node is in no pool (nodes that are not registered, e.g. powered off, are fine). Services mysql, seafile, zitadel and argocd take `node_pool: { preferred: [...] }`, rendered as a soft node affinity on the pool label (`preferred_node_affinity` on the modules).
- Piraeus node lists from node pools: `services.piraeus.node_hostname_pools`, `nfs_server_node_pools` and `satellite_properties.<key>.node_pools` expand to the pools' members (merged with host names given directly, sorted).

### Changed
- `LinstorSatelliteNotOnline` fires only for nodes still registered in Kubernetes (or for all satellites while kube-state-metrics reports no nodes): a node removed on purpose (an autoscaled node powered off) stays offline in LINSTOR under deletionPolicy Retain without alerting.

### Fixed
- Samba: the account passwords sync from Vault again (they never did: `secret "samba-accounts" not found`, Vault login 403 — the default VSO role does not bind the `nas` namespace). Samba now authenticates through its own VaultAuth with role `vso-platform-samba`, which reads only `services.samba.vault_path`.

### Added
- Vault `vso_platform_readers`: narrow VSO identities (policy + kubernetes-auth role `vso-platform-<name>`) that read only listed `platform/...` secrets, for platform services that must not get the shared role.
- Samba `vault_auth_role`.

### Added
- Project `envs.<env>.volume_claims`: PersistentVolumeClaims the engine creates for chart-managed workloads (class, size, access modes), e.g. a shared ReadWriteMany volume an Argo CD chart mounts by name.
- Piraeus `storage_classes[].mount_options`.

### Added
- `volume_node_label` on `component`, `roundcube`, `stalwart`, `seafile` and `mysql` (and `volume_node_labels` on `project`): pods with data on a StorageClass require that node label (`Exists`). The root passes `piraeus.volume_node_labels` (Piraeus classes => `linbit.com/hostname`, set by the LINSTOR CSI node plugin), so pods with LINSTOR volumes are scheduled only where the volume can attach. Applying it restarts those workloads once.

### Fixed
- ESPHome power dashboard: the "Now" tiles show only plugs still reporting at the end of the time range; a renamed or removed plug no longer stays on as a stale tile.

### Security
- WordPress component image pinned to `7.1-php8.3-apache@sha256:f3e6835f…` (PHP 8.3.36) and Roundcube to `1.6.20-apache@sha256:60601760…` (Roundcube 1.6.20, PHP 8.4.27): fixes PHP CVE-2026-109618 / CVE-2026-109619 (unauthenticated RCE, Apache mod_php).

### Added
- `services.samba` (module `samba`, default off): LAN Samba file server on a StorageClass volume (2-copy LINSTOR for failover), fixed MetalLB L2 address with `externalTrafficPolicy: Local` and no NodePorts, passwords from Vault (VSO), optional rsync seed from an existing hostPath tree.
- Piraeus `storage_pools[].key` (optional): one storage pool name on several nodes (e.g. `k8s` on two storage nodes for 2 copies).

### Changed
- `config/limits/monitoring.yaml`: `pods: 40` (default was 30). Each node adds ~3 DaemonSet pods to `monitoring`; at 30 a new node's node-exporter was rejected by the quota.

### Added
- `services.keda` (module `keda`, default off): KEDA 2.21.0 operator and metrics API server for tenant `ScaledObject`s.
- Domain yaml `envs.<env>.argocd_helm_repos:` `{<id>: {url, pull_secret}}`: Helm charts in OCI registries for Argo CD. The registry path joins the tenant AppProject's `sourceRepos` and an Argo CD repository Secret (`type: helm`, `enableOCI: true`) is emitted; with `pull_secret` it is rendered from the tenant's `image-pull-secrets/<name>` Vault credential. Plan-time checks reject a URL with a scheme and a `pull_secret` that is not an `image_pull_secrets` entry of the same env.
- Domain yaml `envs.<env>.limit_range:` (`default`, `default_request`): LimitRange defaults for containers that set no resources.
- `services.platform_dash.env` (default `{}`): extra container env for the dashboard (e.g. `DASH_PLUGINS_JSON`, `DASH_GRAFANA_URL`); module input `extra_env`. Not for secrets.

### Added
- `services.cloudflare_tunnel.fallback_service` (default `http_status:404`): the tunnel's catch-all rule for hostnames no other rule matches. Set it to Traefik (e.g. `http://traefik.ingress-controller.svc.cluster.local:80`) to route a wildcard DNS record for a whole domain through Traefik's own routes.
- `services.buildkitd.extra_client_namespaces` (default `[]`): namespaces allowed to reach buildkitd on top of the GitHub runner scale sets' namespaces.
- Component `env_from_secrets: [<name>]`: mounts existing Secrets in the namespace (e.g. a Vault-synced `secrets:` entry) as env vars.
- Component `image_pull_secrets: [<name>]`: sets the pod's `imagePullSecrets`. A component with its own ServiceAccount (`cluster_role_rules`, GCP WIF) does not inherit the default ServiceAccount's pull secrets, so a private image needs this.

### Changed
- WordPress component: image `wordpress:6.9-php8.3-apache` → `wordpress:7.1-php8.3-apache` and `WP_AUTO_UPDATE_CORE` false. Only `wp-content` is persistent, so WordPress's own core updates lived in the container layer and a pod restart reverted the core to the image's version while the database stayed on the newer schema (found 2026-10-15: all three sites' databases at 7.1, one running the 6.9 core). Core now changes only with the image tag.

### Fixed
- `./tf backup-config` runs `terraform init` first. Run from cron, it failed with "Module source has changed" after a pull that moved a module tag (2026-10-15: the nightly operator-config snapshot was skipped and backup-verify alerted).

### Added
- `monitoring.openwrt_dashboard: <external_targets entry>`: Grafana dashboard "Router (OpenWrt)" for a router scraped with prometheus-node-exporter-lua (active uplink, traffic, drops and errors per interface, CPU by mode and softirq per core, conntrack, memory, temperature, hardware NAT table from an optional `router_*` collector).

### Added
- `monitoring.metrics_usage_report` (off by default): a weekly CronJob that lists the Prometheus metric families with at least `min_series` series that no loaded rule and no Grafana dashboard references, in its log and in one e-mail through the metric alerts' SMTP relay and address. The candidates for dropping at the scrape.
- `monitoring.head_series_budget` (0 = off): `PrometheusHeadSeriesOverBudget` when a Prometheus head block holds more series for 1 h.

### Changed
- terraform-k8s-addons v2.12.0 → v2.13.0: on k3s the kubelet job no longer stores the control plane's metrics a second time (the kubelet and apiserver endpoints of a k3s server serve the same registry; ~70,000 series per server), with a `KubeletMetricsIncludeControlPlane` guard alert.

### Added
- `services.cnpg.replica_cluster` / `primary_cluster`: a second CloudNativePG
  cluster following the main one (distributed topology), e.g. on another
  site's nodes; `primary_cluster` picks the one that takes writes and the
  `postgres` Service follows it. Off by default (see modules/cnpg README,
  "Second cluster at another site").

### Changed
- **BREAKING: the cluster is now its own stack, `cluster/`** (`./tf cluster <args>`).
  The root stack (the platform) reads the cluster's kubeconfig from
  `kubeconfig_path` / `kube_context`. It no longer needs SSH, and the
  kubeconfig path is configurable, so a CI runner with its own kubeconfig
  can plan and apply it. The k3s admin client key also leaves the platform
  state (the module's `local_sensitive_file` data source moved with it).
  - Requires Terraform >= 1.7 (`removed` blocks).
  - New root variables: `kubeconfig_path`, `kube_context`,
    `cluster_distribution` (default `k3s`).
  - `ssh_*`, `memory` and `kubernetes_version` moved to `cluster/variables.tf`.
  - `bootstrap-k3s` / `bootstrap-minikube` apply the cluster stack, then the
    platform.
  - The wrapper prints its diagnostics to stderr, so `./tf state pull` and
    `./tf output -json` give clean stdout. Its Zitadel port-forward uses
    `TF_VAR_kubeconfig_path` / `TF_VAR_kube_context` when set.
  - **Upgrade:** move `module.k8s` into the cluster stack's state before the
    first platform apply (README, "Moving an existing install to two
    stacks"). A `removed` block with `destroy = false` makes that apply
    forget the cluster instead of destroying it.

### Added
- `monitoring.placement.{prometheus,alertmanager,grafana}`: per-component
  placement for the monitoring stack, so it can live on other nodes than
  the data it watches (e.g. survive the loss of a site).
  - `nodes`: required node affinity on the hostname.
  - `tolerations`: to land on tainted nodes.
  - `replicas` (Prometheus, Alertmanager): with more than one, each replica
    runs on its own node. Prometheus replicas are independent, each with
    its own storage; the operator drops the replica label from alerts, so
    clustered Alertmanagers send each alert once. Grafana's Prometheus
    Service gets ClientIP session affinity.
  - It takes precedence over `monitoring.node_selector` for that
    component.
- `monitoring.external_targets` (external_scrape.tf): Prometheus scrapes
  devices outside the cluster through a ScrapeConfig per target group
  (static targets with per-target labels, metrics path, scheme, interval).
  Optional HTTP basic auth: the password comes from the sensitive variable
  `monitoring_scrape_passwords` (tfvars) into a Secret, never from config.
- `monitoring.esphome_power_dashboard`: a Grafana dashboard for ESPHome
  smart plugs (power, voltage, today's energy, relay and reachability), by
  the target label `plug`.
- `ci_access.tf`: `services.ci_access` gives Kubernetes access to an
  external CI that runs Terraform: a ServiceAccount with cluster-admin and a
  long-lived token, revocable on its own. The sensitive `ci_kubeconfig`
  output renders one context per address in `api_servers`, so a job can
  fall back between API servers. Off by default.
- `alertmanager_default_route.tf`: `monitoring.route_builtin_alerts` delivers
  the built-in kube-prometheus-stack alerts by e-mail plus the push channel.
  Until now the chart routed them to `null`.
  - Delivered: warning and critical alerts without `alert_source`
    metric/log, which already have their own routes.
  - Still on `null`: `info` and `Watchdog`.
  - The push URL is mounted from a Secret and read with `url_file`, so it is
    never in the chart values or a plan.
  - Off by default.
- `monitoring.deadman_url`: dead man's switch. The always-firing `Watchdog`
  alert is sent every minute to an external check-in URL (e.g.
  healthchecks.io) instead of `null`. When the cluster, Prometheus or
  Alertmanager dies, the pings stop and the external service alerts on its
  own. The URL is mounted from a Secret (`url_file`).

### Fixed
- Alert push webhooks send at most 3 alerts per message (`maxAlerts`). ntfy
  rejected a group of 7 vulnerability alerts as too large (400) after its
  template; the e-mail still carries the full list.

### Added
- `monitoring.alert_push_url`: a second notification channel next to e-mail
  for metric and log alerts, e.g. ntfy `https://ntfy.sh/<topic>?template=alertmanager`
  (push to a phone).
  - It is added as `webhookConfigs` on the existing e-mail receivers.
    Alertmanager fires every integration of a matched receiver, so e-mail
    always still goes out.
  - The URL is kept in a Secret per namespace (`urlSecret`), because a topic
    name works like a password.
  - Read it back with `./tf output -raw alert_push_url`.
  - `modules/logging`: new input `push_webhook_url`.
- Backup alerting (`modules/backup` `alerts.tf`):
  - **`backup-verify`**, a nightly CronJob. It opens the restic repository
    and fails when the newest snapshot of an expected tag is missing or
    older than its limit: 26 h for the daily tags, 192 h for `pv`, plus
    `services.backup.freshness_max_age_hours` (e.g. `operator-config`).
  - **`BackupJobFailing`**, a PrometheusRule that fires when the latest
    scheduled run of any CronJob in the backup namespace has not succeeded
    within 2 h. It carries `alert_source = metric`, so the metric-alert
    e-mail route delivers it.

### Fixed
- `./tf` state lock hardening:
  - an undetermined backend now fails closed instead of running unlocked;
  - `unlock` refuses on a read error, checks the DELETE result and verifies
    the lock is gone;
  - a lock taken over mid-run stops Terraform gracefully (SIGINT) instead of
    only warning;
  - `backup-config` keeps the wrapper's exit cleanup and writes the
    plaintext state snapshot with `umask 077`.
- `./tf` state lock for S3-compatible backends without native locking
  (Backblaze B2 answers conditional writes with 501, so `use_lockfile`
  cannot work). Before plan/apply/destroy/import/refresh/taint/untaint and
  `state mv|rm|push`, the wrapper writes `<key>.wrapper-lock` next to the
  state. It refuses while another holder renewed it within an hour, then
  writes, waits and reads it back, because there is no atomic
  create-if-absent. The lock is renewed every 5 minutes and removed on exit,
  including Ctrl-C. It works while the cluster is down.
  - New subcommands: `./tf lock-status`, `./tf unlock`.
  - `--no-lock` skips the lock.
  - `TF_WRAPPER_LOCK_HOLDER` names the holder (for CI).
  - Native-locking, plain-AWS and non-S3 backends are left to Terraform.
- `coredns_replicas.tf`: `services.coredns.replicas` pins the k3s CoreDNS
  Deployment's replica count with an HPA (min = max), removing the
  single-replica DNS outage when its node fails. 0 (default) keeps the k3s
  default.
- `node_local_dns.tf` / `modules/node-local-dns`: NodeLocal DNSCache,
  `services.node_local_dns` (off by default). A DNS cache on every node in
  front of CoreDNS. Pods keep the cluster DNS address, and outside names
  still go through CoreDNS, so `coredns-custom` overrides apply. It serves
  stale entries through short CoreDNS or network outages.
- `cnpg.tf` / `modules/cnpg`: a highly available Postgres cluster run by
  CloudNativePG, `services.cnpg` (off by default), next to the
  single-instance `postgres`. Instances on different nodes (`nodes` limits
  them), synchronous replication with `dataDurability: preferred`, data
  checksums, the current `postgres` superuser password, WAL archiving and
  daily base backups to the `services.backup` B2 bucket under `cnpg/`.
  Nothing connects to it yet; switching the consumers over is a separate
  step.
- `services.cnpg.sync_run` / `sync_mode`: a Job copies every database and
  role from the single Postgres server into the CloudNativePG cluster
  (`rehearsal`, `cutover` with the source frozen first, `thaw`).
- `services.postgres.engine` (`single` | `cnpg`) and `service_name`: the
  engine that serves clients owns the `service_name` Service and the
  `<service_name>-superuser` Secret, so clients keep their host and
  credentials across engines. Every client reads `local.postgres`; the
  superuser password moved to the root (`random_password.postgres_superuser`).
  Switching a running cluster's engine needs `terraform state mv` of the
  Service, the Secret and the password (postgres.tf).
- `airllm.tf` / `modules/airllm`: a second AirLLM instance for development,
  `services.airllm_dev`, next to the main one: own namespace, hostname,
  database and Redis index; tracks `main` by default. `seed_from_airllm`
  starts it from a one-time copy of the main instance's database (then it
  shares that instance's master key), and `oidc` logs it in through Zitadel
  (roles `airllm_dev_admin` / `airllm_dev_user`, granted in its own Zitadel
  project).
  The main instance moved into the module with `moved` blocks; its plan is
  a no-op. New `services.airllm.replicas` (default 2, unchanged behaviour).
- `disk_health.tf` / `modules/disk-health`: SMART data of the nodes'
  physical drives (smartctl_exporter DaemonSet + ServiceMonitor) and a
  "Disk health" Grafana dashboard: per-drive wear, estimated days left at
  the recent write rate, bytes written, spare, media errors, temperature,
  plus write rate, write latency and top writing namespaces per node.
  Enabled with `services.disk_health.enabled`; `affinity` limits it to
  bare-metal nodes.
- `speaches.tf`: ONNX sessions that leave their thread counts at 0 (speaches'
  Piper and Kokoro) run with as many intra- and inter-op threads as the
  container's CPU limit (`services.speaches.onnx_threads`, 0 = follow
  `cpu_limit`). ONNX Runtime sized its pool by the node's cores, so under a
  2-CPU limit a Piper sentence spent ~2 s throttled instead of ~0.1 s. The
  upstream image is unchanged: `scripts/speaches/sitecustomize.py` comes from
  a ConfigMap on `PYTHONPATH` and wraps `onnxruntime.InferenceSession`.
- `envs.<env>.pod_security_enforce` (domain yaml) → `modules/project`
  `pod_security_enforce`: enforce a Pod Security level on the project
  namespace, on top of the warn/audit labels.
- `modules/component`: optional `egress` (component yaml `egress:`) — a
  NetworkPolicy that limits the pods to cluster DNS, listed in-cluster
  targets and, with `internet`, addresses outside the private ranges. The
  `chat` template uses it: the model-driven `open-terminal` shell keeps
  internet access but no longer reaches cluster Services, nodes or the
  Kubernetes API (only Ollama).
- `grafana_oidc.tf`: Grafana single sign-on through Zitadel (`generic_oauth`,
  auto-login, PKCE), on when Zitadel is enabled and
  `monitoring.grafana_external_url` is set. Roles from the `groups` claim
  (roles granted in the `grafana` project): `grafana_admin` → Admin, `grafana_editor` → Editor,
  `grafana_viewer` → Viewer, anyone else refused. Local login stays at
  `/login?disableAutoLogin=true`.
- `config_guard.tf`: plan fails when `config/platform.yaml` or every
  `config/domains/*.yaml` is missing (the empty-default fallback planned to
  remove the whole platform). `allow_missing_config = true` opts out for a
  first install or an intentional teardown.
- `airllm.tf`: the gateway chart's `PrometheusRule` (tier quarantined too
  long) is on, labelled for the Prometheus rule selector and the metric-alert
  email route. Email delivery also needs the gateway's namespace under
  `monitoring.metric_alert_email.namespaces`.
- `whisper.tf` (`services.whisper`, off by default): whisper.cpp
  `whisper-server` on a Vulkan GPU next to Ollama, with an OpenAI-shaped
  `/v1/audio/transcriptions` route. The model is fetched into a hostPath
  volume and checked by sha256 on every start. `images/whisper-server-vulkan`
  holds the image, whose entrypoint pins Vulkan to a PCI `vendor:device` and
  will not start on a CPU-only device list. The build, the VRAM budget and the
  gateway concurrency cap are in `docs/runbooks/whisper-server-vulkan-image.md`.
- `services.speaches.piper_voices`: a Job on apply downloads each listed Piper
  voice and synthesises one clip with it. The apply fails on a voice that is
  not in the registry or produces no audio.
- `services.speaches.model_ttl_seconds` (default 300, the upstream default):
  how long an idle model stays loaded; `-1` keeps live-call voices resident.
  Adding the setting, and pinning the init container's busybox by digest,
  rolls the Speaches pod once on the next apply.

### Changed
- `services.airllm.node_selector` places the gateway pods; empty (default)
  keeps today's scheduling.
- AirLLM runs two gateway replicas behind a PodDisruptionBudget
  (`maxUnavailable: 1`). Argo CD follows the app repo's `main` and its CI-built
  image digests (`deploy/argocd/values-main.yaml`), so a merge there rolls out
  with no Terraform change; `services.airllm.chart_revision` set to a tag pins
  that release instead. Provider concurrency caps in the gateway are
  per replica, so a provider's `max_concurrency` now admits twice as many
  requests in total. Migration: halve any cap that mirrors a fixed upstream
  capacity, such as a local model server's parallel slots.
- `config/components/chat.yaml` no longer sets `DEFAULT_MODELS` — the chat
  models depend on what each install's Ollama serves. Migration: set
  `components.chat.env_static.DEFAULT_MODELS` in the domain yaml to keep a
  default model.
- Comments in tracked files no longer name the operator's hosts, tenants or
  hardware.
- `tools/check-scrub.sh` checks every changed file, not only
  `.tf`/`.md`/`.example`; `--all` audits the whole tracked tree.
- `prometheus_rules.tf` and `argocd_repos.tf` toggle with `for_each` instead
  of `count` (`moved` blocks carry the state over).
- `modules/vault`: `namespace`, `hostname` and `port` outputs are null when
  the module is disabled.
- `modules/component` objects carry `app.kubernetes.io/name`, `/instance`
  and `/managed-by` labels; selectors and pod templates keep `app` only.
- Images pinned by tag and digest: `whoami` (v1.12.0), `echo` (0.9.2),
  Speaches default (0.8.3-cpu). `modules/zitadel` gains `pat_broker_image`
  (default `bitnami/kubectl:latest` pinned by digest).
- Configuration `check` blocks are now `terraform_data` preconditions, so a
  wrong config fails the plan instead of printing a warning. The two Zitadel
  PAT checks stay warnings (the PAT only exists after Zitadel is up). An
  unknown component `kind` is rejected instead of rendering as a Deployment.
- **BREAKING** `services.alert_llm_enrichment.ollama_model` has no default and
  is required when the enricher is enabled. The enricher's email and prompt
  are English; the new `language` setting (default `English`) picks the
  language of the diagnosis. Migration: set `ollama_model` (and `language` if
  needed) under `services.alert_llm_enrichment` in `config/platform.yaml`.
- `modules/project`, `modules/stalwart` and `modules/vault` are split into
  one file per concern (databases, secrets, components, ingress, …;
  deployment, relay, listeners, dns, …; statefulset, bootstrap, oidc, vso, …).
  Resource addresses are unchanged (plan: no changes).
- **BREAKING** `modules/argocd`: Slack deploy notifications are opt-in via
  `slack_notifications_vault_path` (root: `services.argocd.slack_notifications_vault_path`).
  Migration: set it to the KV path holding `slack-webhook` (previously
  hardcoded `platform/slack/argocd-notifications`) to keep notifications.

### Removed
- `modules/seafile`: the `/seafhttp` IngressRoute and its StripPrefix
  Middleware. The route listened on `websecure` only and never got traffic;
  the image's nginx behind the project route already proxies `/seafhttp`.

### Fixed
- `modules/zitadel`: after a node reboot Zitadel could start before Postgres
  and exit, and the login container started next to it stayed broken until
  the pod was restarted (SSO down). A `wait-postgres` init container now
  holds the pod until the database answers, and the login container starts
  only once Zitadel's `/debug/ready` passes.
- `speaches.tf`: the Deployment uses the `Recreate` strategy. A rolling update
  needs room for a second `memory_limit`-sized pod in the `platform` quota,
  and without it the rollout stalls on `FailedCreate`.
- `modules/component` git-sync:
- `modules/vault`: VSO's kube-rbac-proxy v0.18.1 → v0.23.0
  (`vso_kube_rbac_proxy_image`), vault-init Job on `bitnami/kubectl`
  instead of `alpine/k8s` (`init_image`); both scan clean.
  `modules/github-runners`: default runner image 2.336.0 → 2.337.0.
- `modules/stalwart`: Stalwart v0.16.11 → v0.16.24 and the socat proxies
  1.8.0.0 → 1.8.1.3, pinned by digest (trivy: 3 → 0 and 2 → 0 critical).
- `modules/roundcube`: default image 1.6.16 → 1.6.19 (patch release, rebuilt
  base image), pinned by digest.
- `modules/security-scan`: trivy-operator writes one report per container,
  so the dashboard and the `ImageVulnerabilities` alert multiplied counts by
  the number of containers running an image (Argo CD: 6x). Both now count
  each image once. The dashboard has per-severity columns (Critical / High /
  Unknown), a container count and summary tiles.
  Reports of rolled-out ReplicaSets (0 replicas, kept as revision history)
  no longer count, so a replaced image leaves the dashboard and the alert.
- README "Remote state": put the backend in the gitignored
  `_local_backend_override.tf` instead of editing the tracked `_backend.tf`;
  `*_override.tf` is now in `.gitignore`.
- Redis ACL keeper and Stalwart applier log failed steps with the token
  `RECONCILE-ERROR`, and a default `reconciler-error` log alert fires on it.
  The keeper skips a round when the Secret list can't be read instead of
  treating it as empty. The applier no longer re-creates existing
  AllowedIp entries (it failed with primaryKeyViolation on every boot).
- Probes: vmalert (`/health`), WordPress (static core file, so a MySQL
  outage does not restart WordPress).
- `modules/metallb`: every pool gets an L2Advertisement; a pool without
  `l2_node_selectors` was assigned but never announced.
- `modules/minio`: the bucket Job is named by its input hash instead of
  `timestamp()` (no re-run on every apply); consumer keys include the
  namespace and Job env names are hashed, so distinct consumers no longer
  collide.
- `modules/seafile`: the generated Seahub settings (public URL, proxy
  headers, Zitadel OIDC) were never delivered. They now ship in a Secret
  that a postStart hook hooks into `seahub_settings.py` once.
- `modules/component` git-sync: the main container mounted the `current`
  symlink by subPath, which pins the worktree present at container start.
  After the next sync that worktree was deleted, the liveness probe failed
  and the container restarted to pick up the new content (a short outage
  per push). An exec hook now copies each new worktree into `serve/`, which
  the main container mounts; updates land without a restart, and the
  worktree's `.git` file is no longer served.
- `modules/component`: a change to `config_files` rolls the pod
  (`checksum/config-files` annotation); subPath-mounted files never refresh
  in place. README no longer offers a StorageClass for component storage.
- Docs: the chat `open-terminal` sidecar was described as egress-limited by a
  NetworkPolicy; no such policy exists for tenant namespaces. The component
  yaml now says so, and the sidecar image is pinned by digest. Argo CD docs
  no longer describe SSO via Dex (it is direct OIDC, Dex disabled);
  `docs/architecture.md` lists every module; the `oauth2-proxy` README and the
  re-bootstrap section describe what the code does.

### Added
- **`modules/logging` — cluster log aggregation (VictoriaLogs + Vector).**
  New `services.logging` toggle stands up VictoriaLogs (single-binary store +
  LogsQL query API, data on a Longhorn PV, time-based `retention_period`) and a
  Vector DaemonSet that tails every node's `/var/log/pods` and ships to it.
  Replaces node-local kubelet log rotation (~50 MiB/container, lost on pod
  delete) with time-retained, searchable logs in the existing Grafana — the
  module emits a sidecar-discovered Grafana datasource and the root installs
  the VictoriaLogs Grafana plugin (`monitoring_grafana_extra_values`, gated on
  the toggle) for full LogsQL + the Explore UI. Lands in `monitoring`.
- **`services.logging.alert_email` — log alerts to email.** Set a (local)
  mailbox to also deploy **vmalert** evaluating LogsQL alert rules against
  VictoriaLogs → the existing Alertmanager → an `AlertmanagerConfig` email
  receiver, delivering through the in-cluster Stalwart SMTP (local mailbox, no
  relay-trust change or credentials). Alert rules are config: the root wires a
  generic baseline (panic/fatal/OOM) merged with the operator's
  `services.logging.alert_rules` (each a LogsQL `stats count() | filter`
  query + threshold) — so the operator config lists only app-specific
  additions. Empty `alert_email` = no alerting (store + collector only).
  Verified e2e end to delivered email.
- **`redirect_hosts:` — per-host 301 redirects on a domain.** A domain
  yaml can now carry `redirect_hosts: { <prefix>: <target-fqdn> }`
  alongside (or instead of) the zone-wide `redirect_to:`. Each entry
  redirects exactly `<prefix>.<domain>` (path + query preserved) to its
  own target, winning over the zone redirect via an explicit high Traefik
  priority. Use for campaign link hosts that must stay on the link domain
  for alignment (e.g. `links.example.org`) but land on a different
  app (`app.example.com`) than the rest of the zone. Tunnel DNS +
  ingress are wired automatically. No project namespace is created (it's
  a pure redirect, not a routed component).
- **`mail.ingest_forward` takes a LIST of `addresses`.** One forward can
  now fan several tagged addresses (e.g. `mail@` for bounce VERP +
  `reply@` for reply-conversion) into the same in-cluster listener; the
  consumer branches on the tagged local-part from `X-Original-To`.
  Replaces the former single `address` field.
- **VERP attribution on `mail.ingest_forward` — `X-Original-To` header.**
  The ingest-forward Sieve now stamps `X-Original-To: <original
  recipient>` on the forked copy so a consumer can attribute a bounce to
  the exact campaign/recipient via a VERP `mail+<token>@` envelope.
  Recovered from the relay's `Received: ... for <addr>` clause because
  Stalwart strips subaddressing before the DATA-stage Sieve. See
  `modules/stalwart` CHANGELOG.
- **`mail.ingest_forward` — SMTP-push intake of a mailbox's inbound mail.**
  A domain yaml's `mail:` block can declare `ingest_forward: { address,
  synthetic_domain, smtp_host, smtp_port }`; the stalwart module forks
  every message whose SMTP envelope recipient is `address` (DATA-stage
  Sieve `redirect :copy`) onto the synthetic domain, which an MtaRoute
  pins to an in-cluster SMTP listener. Machine consumers (campaign
  bounce/DSN ingest) get realtime push with SMTP queue+retry and zero
  mailbox credentials; the mailbox keeps the original as archive; the
  spam filter stays on. See `modules/stalwart` CHANGELOG for the
  mechanism (and the start-time-cache `ReloadSettings` gotcha).
- **Optional `mail.dmarc_rua` knob for additional mail domains.** A domain yaml
  with `mail.submission_only: true` can now also set `mail.dmarc_rua: <address>`;
  the emitted `_dmarc` TXT then carries `rua=mailto:<address>` so aggregate
  DMARC reports flow somewhere that actually receives mail. Default (unset)
  keeps the previous report-less record — pointing `rua` at a non-existent
  mailbox would just bounce reports. Pairs with publishing an MX through the
  generic per-domain `dns:` record list when an additional domain takes
  inbound mail (relay + Stalwart provisioning stays an operator concern).
- **Vault Phase 1+2 — operator-managed secret store via `modules/vault`.** Server StatefulSet (raft single-node, auto-unseal via init Job + postStart hook on a `vault-bootstrap` Secret) was Phase 0 already; this round wires the in/out paths so the cluster actually uses it. New shape:
  - **Phase 1 — bootstrap Job + `vault-config-operator` (vco)**. A one-shot `vault-bootstrap` Job runs after init, mounts the bootstrap Secret to read the root token, enables the `kubernetes/` auth method, writes a `vault-config-operator-admin` policy, and binds vco's controller-manager SA to that policy. From there vco reconciles every other Vault-side concern via CRDs — operator never touches Vault config by hand again. vco helm release lives in its own `vault-config-operator` namespace; `enableCertManager: true` provisions its webhook + metrics serving certs through the existing platform cert-manager. A long-lived SA token Secret (`vault-token-reviewer`) backs `auth/kubernetes/config.token_reviewer_jwt` so Vault TokenReview calls use the platform's `vault` SA (carries `system:auth-delegator`) regardless of which consumer is logging in.
  - **Phase 2 — Zitadel OIDC self-serve + per-tenant policies + VSO**. New `module "vault_oidc"` callsite emits the Zitadel application via the existing `module.zitadel-app` pattern (operator + per-tenant project roles declared via the `roles` input, slug-hyphens normalised to underscores in role keys). vco then renders three CRD families: `JWTOIDCAuthEngineConfig` (against the platform's Zitadel issuer), `Policy operator` (full sudo for the operator) + per-tenant `Policy tenant-<slug>-rw` (RW on `secret/data/tenants/<slug>/*`), and the matching `JWTOIDCAuthEngineRole` CRs that bind each policy to the corresponding `urn:zitadel:iam:org:project:roles` claim value. Tenant list = `distinct(slug)` across `local.projects` — every project's slug automatically gets a Vault subtree + policy + OIDC role, dormant until the operator grants the matching Zitadel role to a real user. The `hashicorp/vault-secrets-operator` (VSO) Helm release lands alongside, with a cluster-default `VaultConnection` + `VaultAuth` so per-tenant `VaultStaticSecret` CRs can reference the default by name. VSO impersonates a `vault-secrets-operator-controller-manager` SA in the *consuming* namespace, so the engine emits that SA per project ns when at least one secret in that project is in vault mode. Vault's k8s-auth role (`vso`) accepts the SA across every namespace via a `targetNamespaceSelector` Exists matcher; blast radius stays contained because the bound policy (`vso-tenant-read`) is read-only on `secret/data/tenants/*`.
  - **`storage_class` knob on the vault module.** Default `""` keeps the static hostPath PV (node-local; survives pod restart, not node loss; pinned to whichever node first attached). Set to `"longhorn"` (or any dynamic-provisioning SC) to drop the hostPath PV and let the cluster provision a network-backed volume — Vault then survives node loss + reschedules cleanly. Switching is destructive (new PVC binds an empty volume; raft data on the old hostPath is no longer referenced); operator's responsibility to take a `vault operator raft snapshot save` before flipping. Note: shamir keys don't survive a cross-storage restore — a fresh init is required after switch, vco re-pushes every CRD-managed config + policy + role automatically afterwards, only operator-uploaded KV data needs re-paste.
- **Engine vault-mode for operator secrets — `vault: true` in per-project `secrets:` block.** Third mode for `modules/project`'s `secrets:` entries, alongside the existing random-shared and literal-mode (`var.operator_secret_values[<name>]`) shapes. When yaml has `vault: true`, engine emits a `VaultStaticSecret` CR pointing at the convention path `secret/data/tenants/<project_slug>/<name>` instead of a literal `kubernetes_secret_v1`. VSO syncs whatever's at that Vault path → k8s Secret with the same name in the project namespace; chart consumers' `envFrom` is unchanged. Tenant uploads values via Zitadel SSO with the `tenant_<slug>` role grant — operator out of the loop entirely after the initial role grant. Vault path is convention-only (no `.env` round-trip, no `TF_VAR_operator_secret_values` declaration needed for vault mode).
- **Engine vault-mode for argocd repo deploy keys — implicit when not in `var.argocd_repo_ssh_keys`.** `argocd_repos.tf` refactor: each `argocd_bootstraps:` entry's `repo_ssh_key_id` is resolved by checking the legacy `var.argocd_repo_ssh_keys` map first (literal fallback), and falls through to vault mode (`secret/data/tenants/<project_slug>/argocd-deploy-keys/<id>`) when not present. Engine emits a `VaultStaticSecret` with `destination.transformation.templates` to combine the operator-supplied `sshPrivateKey` from Vault with the engine-known static `type=git` + `url=<repo_url>` so the rendered Secret matches Argo CD's repository-Secret schema. `excludeRaw = true` drops VSO's default `_raw` JSON dump (otherwise breaks Argo CD's parse). Per-tenant: `<project_slug>` owns its repo subtree — same Zitadel `tenant_<slug>` role lets a tenant self-serve.
- **Engine vault-mode for git-sync deploy keys — `git_deploy_keys:` per-env yaml block.** Same per-tenant Vault path layout (`secret/data/tenants/<project_slug>/git-deploy-keys/<id>`) for the OTHER ssh-key flow in the engine: git-sync sidecars on `kind: deployment` components. yaml shape: `git_deploy_keys: { <id>: { host: github.com } }` (host optional). Engine emits `VaultStaticSecret` per entry; VSO syncs into a `kubernetes.io/ssh-auth` Secret named `git-deploy-key-<id>` in the project namespace, with templating that combines the operator-supplied `sshPrivateKey` from Vault with the engine-known `known_hosts` line for `<host>`. The legacy flat `var.git_deploy_keys` map (with private keys verbatim in `terraform.tfvars`) is removed; operators declare entries in domain yaml + upload keys to Vault.
- **Optional Cloudflare DNS-01 ACME solver on the platform's Let's Encrypt ClusterIssuers** (via the upstream `terraform-k8s-addons` v2.4.0 release). New operator-facing `services.dns01_cloudflare` block in `config/platform.yaml`: `enabled: true` + `dns_zones: [<zone>]` lights up a `dns01.cloudflare` solver alongside the existing `http01` on both ClusterIssuers, gated by cert-manager's `selector.dnsZones` so HTTP-01 stays the default for hosts outside the listed zones. Required for Certificates on hosts that can't satisfy HTTP-01 (direct LB endpoints with no port-80 listener — UDP/raw-TCP services bound to a MetalLB VIP). Reuses the existing `TF_VAR_cloudflare_api_token` value via a new sensitive `var.cloudflare_api_token` declaration (provider still picks the token from the env var directly; this declaration only feeds the engine-emitted `kubernetes_secret_v1.cloudflare_acme_token` in `cert-manager` namespace).
- **Per-tenant Vault path convention.** Every secret-like artefact the engine emits in vault mode lives under `secret/data/tenants/<project_slug>/<kind>/<id>` — `<kind>` ∈ `argocd-deploy-keys` / `git-deploy-keys` / arbitrary names from the project's `secrets:` block. Slug = the project's `slug` field (= the domain part of `<slug>-<env>`). Vault policies + Zitadel roles match this layout 1:1, so granting a Zitadel user the `tenant_<slug>` project role under the `vault` Zitadel project is the only operator action ever needed to delegate ownership of an entire tenant subtree.
- **Vault-mode for ARC GitHub PATs — `vault: true` on `services.github_runners.scale_sets` entries.** Third auth path alongside the legacy `.env`-bound `TF_VAR_github_runner_tokens` map and the externally-managed `github_secret_name` reference. Engine emits a `VaultStaticSecret` per vault-mode scale set pointing at `secret/data/platform/github-runner-tokens/<scale-set-key>` (one expected data key: `github_token`); VSO syncs into `<scale-set-key>-github-pat` Secret in the scale set's namespace. Same Secret name as in `.env`-mode — chart consumption is unchanged. Engine also emits the `vault-secrets-operator-controller-manager` ServiceAccount per scale-set namespace that contains at least one vault-mode entry (VSO impersonation prerequisite). Modes are mutually exclusive; plan-time precondition catches double-wired entries. Preferred path going forward — operator rotates PAT via Vault UI without TF re-apply, no `.env` exposure.
- **`modules/seafile` — file storage with library-based sync, OIDC SSO, behind Traefik.** Single-pod Deployment of upstream `seafileltd/seafile-mc:13.x` (all-in-one bundle: Seahub Django UI + ccnet + fileserver + memcached binary, Redis as canonical cache backend since 13). Backed by the platform's shared MySQL (Seafile 13 CE is MySQL-only, Postgres unsupported upstream) and Redis. One-shot setup Job pre-creates the three Seafile databases (`ccnet_db`, `seafile_db`, `seahub_db`) plus a scoped `seafile` MySQL user via the cluster's MySQL root credential — root password stays out of the running pod's bootstrap Secret. OIDC integration via `seahub_settings.py` ConfigMap rendered from a Zitadel client (separate `module "seafile_oidc"` callsite, same pattern as `module.argocd_oidc`). Auto-provisions Seafile users on first SSO login. Traefik IngressRoute splits `/seafhttp/*` (raw blob fileserver, `StripPrefix` middleware) from everything-else (Seahub UI). Bundled Caddy bypassed — Traefik does TLS termination at the cluster boundary. Operator drives toggle + tuning via `services.seafile` block in `config/platform.yaml`; bootstrap admin password surfaces via `terraform output -raw seafile_admin_password` for first login (rotation through Seahub UI thereafter).
- **CoreDNS host overrides — `services.coredns.host_overrides` map.** New root-level resource emits a `coredns-custom` ConfigMap in `kube-system` carrying a CoreDNS `hosts` block; k3s CoreDNS auto-imports `*.override` files from that ConfigMap so the new entries front the regular `forward` chain with `fallthrough` on unmatched names. Use case: in-cluster Pods resolving a public hostname to a private IP — for example, sending outbound mail through a relay whose TLS cert is issued for the public hostname but whose only reachable address from inside the cluster is a private mesh IP. Public DNS records untouched; only Pods inside this cluster see the override. Empty map (default) emits nothing.
- **`modules/security-scan` — continuous CVE scanning of platform-system images.** New module wires upstream `trivy-operator` (Aqua Security) Helm release as the scanner layer plus a weekly CronJob as the snapshot layer. Trivy-operator watches Pods cluster-wide, dispatches per-image scans, and emits `VulnerabilityReport` CRDs scoped to a static allowlist of platform-system namespaces (vault, zitadel, postgres, redis, ollama, etc.); tenant project namespaces are out of v0 scope. The CronJob runs weekly (default Sunday 04:00 UTC), collects every active VulnerabilityReport, formats HIGH + CRITICAL findings into `inventory/cve-report.md`, and force-pushes to a stable branch + opens a PR against the platform repo when the report changed since last snapshot (silent no-op otherwise). HostPath PV pinned to a stateful tier node persists trivy's ~700 MB vulnerability DB across operator pod restarts. GitHub PAT (scope `repo`) lives in Vault under `secret/data/platform/github-deploy-tokens/security-scan` — vault-mode pattern, no `.env` round-trip. Operator toggles via `services.security_scan.enabled` in `config/platform.yaml`.

### Changed
- **`modules/redis` `kubernetes_deployment_v1.haproxy` — checksum/secret + checksum/configmap pod-template annotations + `tcp-check send-lf` for AUTH.** Two latent bugs surfaced when an unrelated apply forced the haproxy Deployment to redeploy: (1) HAProxy 3.x `tcp-check send` does NOT expand `${VAR}` inside its argument, so the literal string `${REDIS_PASSWORD}` was being sent to valkey; valkey replied `WRONGPASS`, every backend marked DOWN, and frontends served `<NOSRV>` (`SC` flag). Fixed by switching to `tcp-check send-lf AUTH %[env(REDIS_PASSWORD)]\r\n` — log-format expansion reliably inlines `%[env(VAR)]` regardless of context. (2) `envFrom: secretRef` is read once at container start, ConfigMap volume mounts auto-refresh on disk but haproxy only reads its config at process start — without a checksum-driven rollout trigger, any password rotation or chart-config edit would sit unused on running pods until manual restart. Two `checksum/...` pod-template annotations now sha256-key off the Secret data and the ConfigMap data; TF re-rolls haproxy whenever either changes.
- **Engine null-label adoption across nine more modules** (`mysql`, `postgres`, `redis`, `ollama`, `vault`, `zitadel`, `stalwart`, `roundcube`, `longhorn`). Each module now accepts `var.context` (default `null`) and chains its own `module "label"` off the platform-wide context emitted by the root `module.platform_label`. Every k8s resource the modules own gets `labels = merge(local.tags, { existing })` — existing-wins on collisions preserves selector-bound `app = "<X>"` keys safely. Pure metadata.labels updates (in-place mutable on every resource type the modules emit), zero destroy / replace.

### Removed
- **Root `git_deploy_keys.tf` `var.git_deploy_keys` map + `kubernetes_secret_v1.git_deploy_key` for_each.** Replaced by per-project yaml-decl + Vault path (see "Engine vault-mode for git-sync deploy keys" under Added). File reduced to a sentinel-comment block; can be deleted entirely once no consumer doc references the old shape.

### Added
- `modules/redis` opt-in **Valkey Sentinel HA topology** via the new `var.sentinel` block (operator-side `services.redis.sentinel.enabled` in `config/platform.yaml`). Default `false` preserves the current single-StatefulSet path with zero behaviour change. When `true`, the module switches to a Bitnami `valkey` Helm release in `architecture: replication + sentinel.enabled` mode (1 primary + N-1 replicas with Sentinel orchestration), plus our own HAProxy Deployment in front. HAProxy uses sentinel-aware health checks (`tcp-check expect string role:master` filters to current primary) so the flat `redis.<ns>.svc:6379` Service routes traffic only to the elected primary — consumers keep their existing connection strings, no client-side Sentinel-aware library required. ACL changes (per-tenant `SETUSER` from project module Jobs) replicate primary → replicas via Redis 6+ replication. Tunable knobs: `replica_count` (default 3), `quorum` (default 2), `chart_version`, `image_repo` / `image_tag` (Bitnami legacy mirror friendly), `haproxy_image`, `haproxy_replicas`. **Switching `false → true` is a one-way data wipe** (single-instance PVC destroyed when its for_each collapses; tenant ACL Jobs need re-trigger to repopulate per-tenant users on the fresh chart deploy). Module remains backward-compatible — opt-in only.

### Changed
- **BREAKING** `modules/redis` storage backend choice is now operator-controlled via the new `var.storage_class` (default `""` → no `storageClassName` set on the PVC, cluster default SC takes over). Previously the PVC was hardcoded to `storageClassName = "longhorn"` — that coupled Redis to Longhorn (Redis broken when Longhorn disabled) and to one specific SC implementation. The module now stays storage-implementation-agnostic; operator opts in via `services.redis.storage_class` in `config/platform.yaml` (e.g. `longhorn-<pool>` from `services.longhorn.tag_pools`, or any other CSI-backed SC). **Migration:** operators previously relying on the implicit `longhorn` SC must now set `services.redis.storage_class: longhorn` (or equivalent) in their config to preserve current behaviour.
- **BREAKING** Engine `_platform_defaults` purged of provider/operator-specific literals: `services.longhorn.backup_b2_region` (was `"us-east-005"` — Backblaze + US East assumption), `services.platform_dash.image` (was `"ghcr.io/rromenskyi/platform-dash:latest"` — operator-private registry path), `services.ollama.models` (was `["deepseek-r1:1.5b"]` — model choice). All flipped to empty string / empty list. Module-side guards harden: `modules/longhorn` skips backup-target wiring when region empty (graceful, keeps Longhorn working without backup); `modules/ollama` skips the model-pull Job on empty list (existing behaviour); `platform_dash.tf` adds a check block requiring image set when enabled. **Migration:** operators must set explicit values for any of these keys they previously relied on as engine defaults — every key has a worked example in `platform.yaml.example`.

### Added
- `modules/longhorn` exposes new `var.tag_pools` (map of operator-defined topology pools). Each entry emits a sibling StorageClass `longhorn-<key>` whose volumes are constrained to nodes carrying the matching Longhorn node tag (and with a per-pool replica count, default 2). Engine stays generic — keys / tag names / replica counts are all operator-decided, no `home`/`edge`/etc literals in engine code. Operator-side one-time tag application via `kubectl -n longhorn-system patch node.longhorn.io <name> --type=merge -p '{"spec":{"tags":["<key>"]}}'`. Use case: a multi-DC cluster (home + VPS through WG) where latency-sensitive workloads need replicas constrained to one DC.

### Changed
- **BREAKING (data wipe)** `modules/redis` swaps `redis:7-alpine` → `valkey/valkey:9-alpine` and migrates persistent storage from a manual hostPath PV (`platform-redis-data`, 5Gi `standard` SC) to a Longhorn-backed PVC (`storageClassName: longhorn`, dynamic-provisioned by Longhorn CSI, 3 block replicas across nodes). **Migration path:** old hostPath data on disk is NOT migrated (Longhorn provisions empty volume). On apply: Redis StatefulSet pod restarts, Valkey starts with empty data + reseeds the `default` user via the existing `seed-users-acl` initContainer from `REDIS_PASSWORD`. **Per-tenant ACL users (set up by `modules/project` redis-tenant-setup Job) are NOT auto-replayed** — operator must `kubectl delete jobs -A -l app=redis-tenant-setup` then re-`./tf apply` to recreate them. Consumer state losses on apply: WordPress object cache (regenerates on demand), OAuth nonces (users re-login), in-flight sipmesh dialog rows (current calls drop, new OK). **Why Valkey 9 not 8:** Valkey 8.1.7 has a bug creating RDB v12 in its own AOF base file but rejecting it on reload (CrashLoop on every fresh boot with `--appendonly yes`); 9.0.4-alpine creates v11 and reads it fine. **Why Longhorn:** node failure no longer stranded the volume — Longhorn re-attaches the same logical PV to a surviving node; ~1-2 min downtime + zero data loss vs the previous hostPath-pinned model.

### Added
- `platform_dash` Zitadel application gains 12 new `namespace_phost-<slug>-<env>_admin` / `_sre` role keys (6 tenant `phost-*` namespaces × admin/sre). Mirrors the existing `cluster_<name>_admin/sre` family but scoped to a single tenant namespace. Consumed by the dashboard's namespace-scoped authorization (PR #52 in `platform-dash`). System namespaces (`platform`, `mail`, `ops`, `monitoring`, `ingress-controller`) are intentionally NOT delegable — they hold shared platform infra and stay cluster-admin only.

### Changed
- `./tf` wrapper's Zitadel port-forward readiness probe switched from HTTP `GET /.well-known/openid-configuration` (with curl) to a TCP listener probe via bash `/dev/tcp/127.0.0.1/8080`. The wrapper only needs to wait for kubectl's local listener to be open — Zitadel's own readiness behind the listener is the provider's concern (errors cleanly if not). Earlier curl probe false-warned on cold-start Zitadel pods. Loop now polls every 250ms × 60 attempts (was 500ms × 30) — same 15s overall budget but TCP connect typically completes in <1s on warm pods.

### Removed
- Untracked `.claude/` skill cache from version control (4 markdown files: `SKILL.md`, `architecture.md`, `operating.md`, `troubleshooting.md`). The directory was already covered by `.gitignore`, but the files were committed before the gitignore line landed and remained tracked. Active skill content lives in operator's home at `~/.claude/skills/platform/`.

### Added
- New per-env `chart_oidc_apps:` map under `envs.<env>:` — engine auto-provisions a Zitadel Project + OIDC Application per entry through the existing `modules/zitadel-app`, and writes the four standard keys (`AUTH_ZITADEL_ISSUER`, `AUTH_ZITADEL_ID`, `AUTH_ZITADEL_SECRET`, `AUTH_SECRET`) into a Secret of the matching name in the project namespace. Each entry takes `app_name`, `redirect_uris`, `post_logout_uris` (optional), `dev_mode` (optional), `roles` (optional). Counterpart of the per-component OIDC machinery (`kind: app` + `oidc.enabled: true`) but for chart-deployed apps the engine doesn't render itself — Argo CD-managed Helm charts in the project namespace pick up the Secret via `envFrom: secretRef:`. Closes the gap where chart-side OIDC required either a click-ops registration in the Zitadel console or a literal-mode `operator_secret_values` entry with values copied out of the console by hand.
- New root variable `operator_secret_values` (sensitive `map(map(string))`) carries operator-supplied literal data for entries declared under a project's `secrets:` map in the domain yaml. When a `secrets:<name>` entry's name appears as a key in `operator_secret_values`, the engine writes the supplied k:v straight into the resulting `kubernetes_secret_v1`. When the name is absent, the existing random-shared behavior continues unchanged. Plan-time check rejects partial coverage (every yaml-listed `secrets.<name>.keys` must be present in the inner map). Fits credentials the engine cannot synthesize — third-party storage credentials, OIDC client secrets, vendor API keys — without leaving them committed in plain text or kubectl-create'd outside Terraform.

### Changed
- `locals.tf:114` comment scrubbed of an operator-private domain literal — replaced with the generic `<domain>.yaml` placeholder. Comment-only change, no behavioural impact.
- **BREAKING** `modules/project` input renamed `argocd_bootstrap` (single object) → `argocd_bootstraps` (map of objects keyed by short name). Engine emits one root Application per entry as `<namespace>-<key>-bootstrap`; AppProject `sourceRepos` aggregates every entry's `repo_url` so sub-Applications cross-referencing peer repos pass the allowlist. Domain-yaml input renamed under `envs.<env>.argocd_bootstrap:` → `envs.<env>.argocd_bootstraps:`. **Migration:** wrap the old singular block as a map under any key — the key becomes the Application-name suffix, so the first apply destroys the legacy `<ns>-bootstrap` and re-creates `<ns>-<key>-bootstrap`. Apply requires operator OK because the bootstrap Application is destroy-replaced; sub-Applications themselves keep their own names and re-attach automatically once the new bootstrap App syncs.
  ```yaml
  # before
  argocd_bootstrap:
    repo_url: git@github.com:org/deploy.git
    path: deploy/argocd/apps
    target_revision: main
    repo_ssh_key_id: deploy

  # after
  argocd_bootstraps:
    deploy:                                # any key — becomes the Application name suffix
      repo_url: git@github.com:org/deploy.git
      path: deploy/argocd/apps
      target_revision: main
      repo_ssh_key_id: deploy
  ```

### Added
- Multiple `argocd_bootstraps:` entries per project/env are now supported — primary use case is a single project namespace served by independent chart repos (e.g. a backend chart at `git@github.com:org/backend.git` and a frontend chart at `git@github.com:org/frontend.git`, both deploying into the same `phost-…` namespace with their own `deploy/argocd/apps/application-<env>.yaml`). One AppProject still scopes the entire namespace; its `sourceRepos` list is the union of every entry's `repo_url`.

### Fixed
- `modules/redis` and `modules/project` switch Redis from `--requirepass` to `--aclfile /data/users.acl` so per-tenant ACL users survive `redis-0` restarts. Pre-fix every tenant lost its Redis login on the next pod bounce because `ACL SETUSER` only persisted in memory; now the tenant setup Job runs `ACL SAVE` after each `SETUSER`, and a `seed-users-acl` initContainer in the Redis StatefulSet writes the `default` user line on first boot from `$REDIS_PASSWORD` so the platform-root password keeps working too. `requirepass` and `aclfile` are mutually exclusive in Redis (server refuses to start with both); the migration is invisible from a fresh-volume bootstrap and self-heals on first restart for existing volumes (initContainer sees missing/empty `users.acl` and seeds it; tenant Jobs re-apply `SETUSER` + `SAVE`)

### Changed
- `config/components/chat.yaml` pins Open WebUI to `ghcr.io/open-webui/open-webui:v0.9.2` (was the moving `:main`) for reproducible tenant deploys, aligned with the upstream `0.9.2` release published 2026-04-24
- `config/components/chat.yaml` `MODEL_FILTER_LIST` swapped from the old `qwen2.5:7b/14b/coder + gemma4` lineup to the new `qwen3.5:0.8b,qwen3.5:2b,qwen3.5:4b,qwen3.5:9b,qwen3:14b,gemma4:e2b,gemma4:e4b` set. Tiny `qwen3.5:0.8b` (~600 MB) and `qwen3.5:2b` (~1.4 GB) ride along for snappy single-shot prompts where the bigger sibling round-trip latency feels heavy. `DEFAULT_MODELS` stays on `qwen3.5:9b`. Operators on the old `qwen2.5` family must re-pull on the shared Ollama (`config/platform.yaml` `services.ollama.models`); README sample updated to match.
- `config/components/chat.yaml` pins `mcp-weather` sidecar to `ghcr.io/rromenskyi/mcp-weather-simple:v1.1.0` (was `:latest`). v1.1.0 is the first upstream release where `MCP_ROUTER_MODE` defaults to `fat_tools_lean` (~79% smaller catalog, same hit rate); we don't override the env so the upstream default is what runs. Reproducible deploys + AGENT.md compliance ("no moving tags").

### Added
- `modules/component` learns a `sidecars:` map — additional containers that run in the same Pod as the component's main container. Keyed by container name; each entry takes `image`, optional `command` / `args` (ENTRYPOINT / CMD override), `env_static`, `env_random` (list of keys pulled from the shared component-level random-env Secret via `valueFrom.secretKeyRef`), `writable_paths` (per-sidecar emptyDir volumes for every listed mount path, defaulting to `["/tmp"]`), `resources`, and an optional `security` block (defaults: `run_as_user: 1000`, `read_only_root_filesystem: true`; `run_as_user: 0` is supported for images whose entrypoint needs root and flips `run_as_non_root` automatically). No Service port, no probes — sidecars are invisible outside the Pod and the main container's probes cover Pod liveness. Intended for helper servers the main container reaches over loopback (MCP tool servers, terminals, local caches, token refreshers)
- `config/components/chat.yaml` now ships `mcp-weather-simple` (https://github.com/rromenskyi/mcp-weather-simple) as a sidecar of Open WebUI on `127.0.0.1:8000` and pre-registers it via `TOOL_SERVER_CONNECTIONS` so the chat model can call `get_current_weather`, `get_forecast`, and `geocode_city` out of the box. The sidecar runs with `MCP_AUTH_TOKEN` intentionally unset — loopback inside a single Pod is the trust boundary, so the bearer-token middleware is skipped
- `config/components/chat.yaml` now also ships `open-terminal` (https://github.com/open-webui/open-terminal, `:alpine` variant, ~230 MB) as a second sidecar on `127.0.0.1:8001`, pre-registered via `TERMINAL_SERVER_CONNECTIONS` so the chat model can execute shell commands, manage files and run code through Open WebUI's dedicated Terminal integration. The image's hardened entrypoint (iptables egress firewall + `su-exec` privilege drop) is bypassed via a `command:` override since the Kubernetes NetworkPolicy layer already enforces egress; that lets the sidecar run cleanly as UID 1000 under the Pod's restricted securityContext. The bearer token is shared with Open WebUI's backend through one `env_random: [OPEN_TERMINAL_API_KEY]` entry and reaches `TERMINAL_SERVER_CONNECTIONS` via Kubernetes `$(VAR_NAME)` substitution. Session state lands on an emptyDir at `/home/user` — scratch-only, lost on Pod restart, which is the right lifetime for a chat-session terminal
- **Both integrations still need one manual "Verify + Save" click** per tenant in Admin → Settings → External Tools / Integrations on the first fresh data volume until upstream fixes open-webui/open-webui#18140; a `kubernetes_job_v1` that calls the admin API is a straightforward follow-up if the click starts to bite
- `modules/component` new input `image_pull_policy` — one of `Always`, `IfNotPresent`, `Never`, or unset to auto-derive from the image reference (the default). Auto-derivation mirrors Kubernetes' own native behavior: a moving tag (`:latest` or an empty/implicit tag) resolves to `Always`, a pinned tag (`:1.2.3`, `:main`, …) or digest pin (`@sha256:...`) resolves to `IfNotPresent`. `modules/project` forwards `try(each.value.image_pull_policy, null)` so a component YAML can set an explicit override under either the top-level `image_pull_policy:` field (main container) or `sidecars.<name>.image_pull_policy` (per sidecar). Unblocks rollouts of moving-tag images (`:latest` stopped refreshing after the first pull under the previous `IfNotPresent` default coming from the kubelet) without forcing every pinned workload to pay the per-Pod-start HEAD

### Changed
- `modules/component` now emits `env_random` values as explicit `env` entries with `valueFrom.secretKeyRef` instead of a single `env_from` block. Functionally equivalent for components that only read these vars — but it enables Kubernetes `$(VAR_NAME)` substitution in subsequent `env_static` values, which `envFrom`-sourced vars don't participate in. Consumers that want to reference a random-env key inside a static-env value (e.g. embedding a bearer token in a JSON connection blob) can now do so without Terraform-side glue. The `env_random_keys` input on `modules/component` is populated automatically by `modules/project` from each component's `env_random:` list
- Cloudflare Tunnel secret is now Terraform-generated via `random_password.cloudflare_tunnel_secret` (48 chars, no special) and fed into `cloudflare_zero_trust_tunnel_cloudflared.main.secret` via `base64encode`. One fewer knob in `.env`. **Migration impact on a running platform:** first `terraform apply` after merge sees the new `random_password` value and plans destroy-and-recreate of the tunnel → brief cloudflared reconnect (10-30 s Cloudflare-side blip while the new JWT propagates to the in-cluster `cloudflared` Deployment). DNS `CNAME` records update in place (target changes to the new tunnel UUID without record recreation)

### Removed
- `variable "cloudflare_zone_id"` — declared at the root but never read anywhere in `.tf` code. The tunnel resource is account-scoped; per-hostname `CNAME` records pull their zone ID from each domain's `config/domains/*.yaml` (`project_config.cloudflare_zone_id`). Operators running with `CLOUDFLARE_ZONE_ID` / `TF_VAR_cloudflare_zone_id` in `.env` can safely drop the line. Anyone passing it via `-var` or `*.tfvars` must remove the row or Terraform errors with "value for undeclared variable"
- `variable "cloudflare_tunnel_secret"` — superseded by the Terraform-owned random_password above. Drop `CLOUDFLARE_TUNNEL_SECRET` from `.env` after the first successful apply on the new code
- `variable "pod_cidr"` — declared at the root with default `10.244.0.0/16` but never read anywhere in `.tf` code and never passed down to `module "k8s"`. The actual Pod CIDR is whatever the active cluster module's own default is (`100.72.0.0/16` on `terraform-minikube-k8s` v4.0.0, `10.42.0.0/16` on k3s). Operators setting `TF_VAR_pod_cidr` in `.env` can drop it — the value never reached the cluster anyway. `-var` / `*.tfvars` users must remove the row. `BUGS.md #2` (which tracked this as known dead code) is also dropped in the same commit

### Docs
- New `## First-time Cloudflare setup` section in README — step-by-step for a zero-state Cloudflare account: create account, add site, point nameservers, locate Account ID + per-domain Zone IDs, scope a custom API Token with the three exact permissions the stack needs (`Cloudflare Tunnel: Edit`, `DNS: Edit`, `Zone: Read`), verify tunnel health after bootstrap
- Quick Start step 1 refreshed around the new `.env` layout — `CLOUDFLARE_ZONE_ID` and `CLOUDFLARE_TUNNEL_SECRET` both gone; SSH block uses the correct `TF_VAR_ssh_*` prefix (was missing — the bare `SSH_HOST`-style names the old example showed never reached Terraform)
- `.env.example`: dropped `CLOUDFLARE_ZONE_ID` and `CLOUDFLARE_TUNNEL_SECRET`; added a comment pointing at `config/domains/*.yaml` for per-domain Zone IDs
- Variables reference table in README: dropped the two removed variables
- `docs/architecture.md` Networking section: rewrote the Pod / Service CIDR claims to reflect actual module defaults on both distributions (`100.72.0.0/16` + `100.64.0.0/20` on minikube, `10.42.0.0/16` + `10.43.0.0/16` on k3s). Old "`pod_cidr` hardcoded on minikube" and "Service CIDR: `100.64.0.0/12`" were both wrong post-`terraform-minikube-k8s` v4.0.0

## [0.2.0] - 2026-04-19

Shared platform services expand beyond MySQL to cover Postgres, Redis, and Ollama, with a root-owned `platform` namespace and per-namespace ResourceQuota driven from YAML. Component model gains generic `env_random` / `env_static` / `security` patterns; routes are decoupled from components.

### Added
- Shared PostgreSQL 16 (`modules/postgres/`) — StatefulSet, `postgres-superuser` Secret, per-tenant database + role provisioned via an idempotent psql Job, credentials in each tenant's `postgres-credentials` Secret (`PG_HOST`, `PG_PORT`, `PG_DATABASE`, `PG_USER`, `PG_PASSWORD`, `DATABASE_URL`). Component opts in via `postgres: true`
- Shared Redis 7 (`modules/redis/`) — StatefulSet with AOF persistence + ACL enabled, `redis-default` Secret for the platform-root password. Per-tenant ACL user + `~<ns>:*` key prefix gives real cross-tenant isolation; credentials in each tenant's `redis-credentials` Secret (`REDIS_USER`, `REDIS_PASSWORD`, `REDIS_KEY_PREFIX`, `REDIS_HOST`, `REDIS_PORT`). Component opts in via `redis: true`
- Shared Ollama (`modules/ollama/`) — StatefulSet + model-pull Job (sha1-named over the models list so list changes rotate the Job), pod-level resources pulled straight from `config/platform.yaml`. Component opts in via `ollama: true`, which injects `OLLAMA_HOST` / `OLLAMA_BASE_URL` / `OLLAMA_API_BASE` through the per-tenant `ollama-endpoint` Secret. No in-cluster auth — expose publicly only through a `kind: external` component with BasicAuth
- `config/platform.yaml` toggles for each shared service (`services.{mysql,postgres,redis,ollama}.enabled`). Live file is gitignored per-operator; `.example` is tracked and ships everything off
- `config/components/chat.yaml` — Open WebUI component that proxies chat LLM calls and RAG embeddings to the shared Ollama (thin 1 Gi chat pod, heavy models held by the shared inference server)
- `config/components/ollama.yaml` — `kind: external` route so the Ollama HTTP endpoint can be exposed through Cloudflare when wanted (pair with `basic_auth: true`)
- Root-owned `platform` namespace (`platform.tf`) — shared by every service module, sized via `config/limits/platform.yaml` (12 CPU / 24 Gi on this workstation; Ollama alone can burn 10 CPU during inference)
- Per-namespace ResourceQuota via `config/limits/<ns>.yaml` — overrides `default.yaml` for the matching namespace only; keeps tenant budgets in YAML instead of TF code
- Generic component patterns in `modules/component/`:
  - `env_random: [KEY]` — Terraform generates a `random_password` per key, stores it in a per-component Secret, env_from'd into the container. Values persist in state across restarts; nothing is committed to YAML
  - `env_static: {KEY: value}` — literal env values in the component YAML
  - `security: {run_as_user, fs_group}` + auto `chown-volumes` init container for hostPath mounts (the kubelet doesn't chown hostPath for fsGroup, so the init container does it explicitly)
- `kind: external` components — route-only to a pre-existing cluster Service (Grafana in `monitoring`, Traefik dashboard via `api@internal`, shared Ollama in `platform`), no Deployment owned by the project module
- Per-component `basic_auth: true` — random password generated by Terraform, Secret + Traefik `Middleware` of kind BasicAuth, attached to the component's IngressRoute. Plaintext available via `terraform output basic_auth`
- Decoupled route model — `routes: {<host_prefix>: <component>}` in each domain YAML. Same component can back multiple hosts, different hosts can back different components; IngressRoute matches every host pointing at a given component with `Host(a) || Host(b) || …`

### Changed
- MySQL module no longer owns the `platform` namespace — it now accepts `var.namespace` and lives next to Postgres / Redis / Ollama in the root-owned namespace
- `module.mysql` adopts the `for_each = local.instances` pattern shared by the new sibling modules; disabling via `services.mysql.enabled=false` cleanly collapses every output to null and a tenant that asks for DB with MySQL off fails a precondition with a clear message
- `var.host_volume_path` is now used verbatim as the hostPath prefix by every downstream module — no regex translation, no auxiliary `local.minikube_volume_path`. The value has to match what the kubelet sees on the node, which differs by distribution (native k3s / macOS Docker-driver minikube / Linux Docker-driver minikube); the README and `docs/architecture.md` cover the three cases
- Default for `var.host_volume_path` is `/data/vol` (Linux-native scenario). macOS Docker-driver minikube operators now set `host_volume_path=/minikube-host/Shared/vol` explicitly via `.env`
- `.env.example` documents `HOST_VOLUME_PATH` with per-distribution guidance
- `terraform-k3s-k8s` module source bumped to `v0.3.1` — adds containerd registry mirrors (`mirror.gcr.io` as the docker.io default) to sidestep rate-limited image pulls, on top of the earlier v0.2.x node-registration / cert-manager fixes
- `terraform-minikube-k8s` reference in the commented Option A block bumped to `v3.0.0` — tracks the same Pod/Service CIDR and cert-manager fixes as the k3s sibling
- `./tf` wrapper reshaped into composable subcommands: `cloudflare-purge` is now a standalone verb, `bootstrap` was split by distribution into `bootstrap-minikube` (Option A, phased) and `bootstrap-k3s` (Option B, single-phase). A bare `./tf bootstrap` prints the two options and exits non-zero
- `./tf` wrapper no longer double-prefixes keys that already start with `TF_VAR_` (was a silent bug — pre-fixed keys like `TF_VAR_ssh_host` became `TF_VAR_tf_var_ssh_host` and never reached Terraform)
- `enable_traefik_dashboard=false` on the addons module — platform owns dashboard routing through the tenant YAML layer (`config/components/traefik.yaml`), the chart-side IngressRoute would otherwise create a second route on a different hostname with different auth

### Fixed
- Cloudflare tunnel teardown now force-deletes via the API (`DELETE /cfd_tunnel/<id>?force=true` with a 30 s curl timeout) on `destroy`, so the provider-level destroy doesn't block 3–5 minutes waiting for "active connections" to clear
- Cloudflare DNS cleanup in `./tf` is now scoped by the target tunnel's UUID (`endswith(<tunnel_id>.cfargotunnel.com)`) instead of the previous blanket `endswith(cfargotunnel.com)` filter. The old filter would delete CNAMEs for every tunnel on the account — including unrelated ones such as an operator's SSH-over-tunnel proxy — whenever bootstrap ran

### Removed
- `local.minikube_volume_path` and the `replace(..., "Users", "minikube-host")` heuristic

## [0.1.0] - 2026-04-18

Initial public release.

### Added
- Terraform root stack for a multi-tenant local Kubernetes hosting platform fronted by Cloudflare Zero Trust Tunnel
- Swappable cluster distribution: `module "k8s"` sources from GitHub-pinned releases
  - `terraform-minikube-k8s` `v2.1.0` — Option A (default, docker driver, Flannel, NodePort Traefik)
  - `terraform-k3s-k8s` `v0.2.0` — Option B (native k3s over SSH, `install_k3s=false` for adoption mode)
- Signature-compatible cluster modules: provider wiring is distribution-agnostic, switching the active block requires no changes to downstream code
- Root `kubernetes` / `helm` / `kubectl` providers consume `module.k8s.kubeconfig_path` via `config_path`, enabling single-phase `terraform apply` against a cold state
- Shared MySQL 8.0 StatefulSet with auto-provisioned per-tenant databases and users (`modules/mysql/`)
- Per-tenant `modules/project/` creates namespace, `ResourceQuota`, `LimitRange`, component Deployments + Services, Traefik IngressRoutes with Let's Encrypt certs, and MySQL credentials secret
- Reusable `modules/component/` (Deployment + Service + PV/PVC + ConfigMap) driven by `config/components/*.yaml`
- Tenant YAMLs under `config/domains/*.yaml` (gitignored; `.example` templates tracked)
- Cloudflare Zero Trust tunnel with hostnames dynamically aggregated from project modules, including infra services (`traefik.<infra-domain>`, `grafana.<infra-domain>`) — gracefully collapses to a catch-all rule when no tenant is configured yet
- Dedicated `cloudflared` Deployment in the `ops` namespace
- Host-volume path support for the Mac Docker-driver Minikube (`/Users/Shared/vol` mounted as `/minikube-host/Shared/vol`)
- `./tf` bootstrap wrapper with `bootstrap`, `plan`, `apply`, `destroy` subcommands
- MIT LICENSE
- Pre-commit hooks: `terraform_fmt`, `terraform_validate`, `terraform_trivy` (HIGH/CRITICAL gate), `gitleaks`, `detect-private-key`, `check-merge-conflict`
- Repository-level backend (`_backend.tf`, Backblaze B2 S3-compatible) and provider constraints (`_versions.tf`)

### Security
- `.gitignore` blocks real tenant YAMLs, `.env` files, `*.tfvars`, kubeconfigs, and local state
- `.env.example` ships only placeholders; operator credentials never enter the tree
- Git history was purged of operator-identifying strings via `git filter-repo --replace-text`
