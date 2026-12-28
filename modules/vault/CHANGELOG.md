# Changelog

All notable changes to this module are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/);
the project itself follows [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Changed
- Vault 2.2.3 (was 2.2.2).
- vault-config-operator chart v1.0.7 (go-jose and OpenTelemetry security updates).
- Vault 2.2.2 (was 2.2.1). Init Job (`init_image`) `bitnami/kubectl` digest of 2026-12-09 (kubectl 1.37.4).
- Vault 2.2.1. Init Job (`init_image`) `bitnami/kubectl` digest of 2026-11-08 (kubectl 1.37.2, rebuilt image).
- vault-config-operator chart v1.0.6.
- Vault init Job (`init_image`) `bitnami/kubectl` digest of 2026-10-31 (kubectl 1.37.2).
- Vault 2.1.2, vault-secrets-operator chart 1.6.2, kube-rbac-proxy v0.23.1.
- vault-config-operator chart v1.0.5; `enableMonitoring` set explicitly, since the chart's default became false.

### Added
- `vso_platform_readers`: narrow VSO identities (policy + kubernetes-auth role `vso-platform-<name>`) reading only listed `platform/...` secrets.

### Security
- `snapshot_backup`: kubernetes-auth role `backup-snapshot` with read on
  `sys/storage/raft/snapshot` only, for the backup Job.

### Added
- `vso_tenants`: per-tenant VSO policy (`tenants/<slug>/*`) and kubernetes-auth
  role `vso-tenant-<slug>` bound to the tenant's namespaces.
  `vso_shared_namespaces` limits the shared `vso` role (all tenants +
  platform) to the platform namespaces that need it. VSO caches Vault
  tokens (TTL 24h): restart it after narrowing so stale tokens go.

### Changed
- CRD manifests are `apply_only`: disabling the module or dropping a CRD no
  longer deletes it (and every object of that kind cluster-wide).

### Changed
- File layout split into `main.tf` / `variables.tf` / `outputs.tf` per AGENT.md
  module conventions. Pure file reorganisation — no resource, input, output, or
  default value changed; `terraform plan` is identical before and after.
- Initial `README.md` and `CHANGELOG.md` added per AGENT.md module conventions.
