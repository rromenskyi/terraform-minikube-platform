# Changelog

All notable changes to this module are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/);
the project itself follows [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Changed
- argo-cd chart 10.20.12 (was 10.17.0), Argo CD v3.6.6 (was v3.6.1). Since chart 10.20.0 the Redis pod, and the repo server unless repo server RBAC is configured, no longer get a service account token mounted.
- argo-cd chart 10.17.0 (Argo CD v3.6.1). Applications with `ServerSideApply=true` now also use server-side diff.

### Security
- argo-cd chart 10.20.14 (Argo CD v3.6.7, was v3.6.6): two critical ways for a repository to run commands on the repo-server, stored XSS in the status badge.
- Chart 10.11.7 (Argo CD v3.5.7).
- Chart 10.11.6 (Argo CD v3.5.6). Fixes CVE-2026-77459: PreDelete/PostDelete hooks bypassing AppProject restrictions.

### Added
- `preferred_node_affinity` (label => values): soft node preference (`preferredDuringScheduling`, weight 100).

### Security
- OIDC client secret moved from `argocd-cm` (ConfigMap) to `argocd-secret`;
  the config references `$oidc.clientSecret`.

### Changed
- `default` AppProject is emptied (it allowed everything to any Application
  naming it); platform-owned apps use the new `platform` project
  (`platform_apps`). The configured namespace is now passed in.

### Changed
- File layout split into `main.tf` / `variables.tf` / `outputs.tf` per AGENT.md
  module conventions. Pure file reorganisation — no resource, input, output, or
  default value changed; `terraform plan` is identical before and after.
- Initial `README.md` and `CHANGELOG.md` added per AGENT.md module conventions.
