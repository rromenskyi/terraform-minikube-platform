# Changelog

All notable changes to this module are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/);
the project itself follows [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Changed
- PAT broker (`pat_broker_image`) `bitnami/kubectl` digest of 2026-12-09 (kubectl 1.37.4); `postgres:18.7-alpine` (was 18.6) for the helper containers (`pg_isready` / `psql`).
- PAT broker (`pat_broker_image`) `bitnami/kubectl` digest of 2026-11-08 (kubectl 1.37.2, rebuilt image).

### Security
- Zitadel and the login UI default to v4.23.2 (was v4.22.1): account takeover through emailed links and identity provider intents (GHSA-96c5-qgp8-vc5r, GHSA-p245-g2qx-8h8p), organization domain claims renaming other users (GHSA-g7q4-vwjg-vxcq) and four medium ones. Existing instances keep their settings for domain verification and public organization registration; check both in the Console. Links in e-mails (password reset, verification, invite) now return the user to the application only when opened within an hour in the browser that asked for the e-mail; otherwise the step completes and the user goes to the default redirect URI, or to the signed-in page when none is set.
- Zitadel and the login UI default to v4.22.1 (was v4.20.1). Fixes the critical GHSA-qx3g-qf45-rmvq (escalation to instance/system admin via project creation) and GHSA-5gr8-8wfj-3rhc (taking over another organization's project), the high GHSA-6hq4-74jm-4hj4 and GHSA-8cr2-7rvm-hxq5 (account takeover: password reset code, host header in the Login V2 IdP flow), GHSA-qqv8-37gw-ww2q (MFA bypass on authenticator enrollment) and GHSA-g8gm-547r-665m (unauthenticated SAML attribute disclosure), and two medium Login V2 issues. No breaking changes between the releases; the new pod runs the schema setup (`start-from-init`) while the old one keeps serving.
- Zitadel and the login UI default to v4.20.1. The login image moves to Next.js 16.4.3, fixing GHSA-673q-mjm6-r5xr and GHSA-2464-fhr4-w9xw (the latter was already mitigated by the `/_next/image` block).
- Zitadel and the login UI default to v4.19.5 (Next.js 16.3.6 in the login image), fixing several unauthenticated remote code execution bugs in Next.js 16.2.
- The login route refuses `/ui/v2/login/_next/image` (403). The login UI does not use Next.js's image optimizer, which had unauthenticated RCE bugs still open in Next.js 16.3 (GHSA-2464-fhr4-w9xw).

### Added
- `preferred_node_affinity` (label => values): soft node preference (`preferredDuringScheduling`, weight 100).

### Security
- Postgres setup Job reads the password from a Secret instead of the command.

### Fixed
- Login UI probes use `/ui/v2/login/ready` (startup, readiness) and `/ui/v2/login/healthy` (liveness), as the upstream chart does. Probing the login page made Zitadel log `unable to set instance ... Instance.NotFound` for the pod IP several times per probe.

### Changed
- Zitadel and its login UI v4.20.0; `bitnami/kubectl` digest of 2026-10-31 (kubectl 1.37.2). v4.20 is built with Go 1.26.10: outbound TLS (SMTP, IdPs, webhooks) rejects chains through the compromised eMudhra intermediate CAs, so endpoints behind them need new certificates; URLs with invalid colons in the host are rejected; post-quantum hybrid key exchange is on by default (`GODEBUG=urlstrictcolons=0` / `tlssecpmlkem=0` restore the old behavior). Users in the middle of a device authorization must re-enter the code.
- File layout split into `main.tf` / `variables.tf` / `outputs.tf` per AGENT.md
  module conventions. Pure file reorganisation — no resource, input, output, or
  default value changed; `terraform plan` is identical before and after.
- Initial `README.md` and `CHANGELOG.md` added per AGENT.md module conventions.
