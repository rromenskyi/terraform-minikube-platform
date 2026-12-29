# Changelog

All notable changes to this module are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/);
the project itself follows [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Security
- **Stalwart v1.3.2** (was v1.0.3), WebUI v2.3.1 (was v2.0.5): OAuth device-flow
  account takeover, memory exhaustion through message headers and Sieve
  variables, app passwords exceeding their creator's permissions. The first
  start migrates the settings in the store ("Configuration migrated from
  version 0 to 1"). `STALWART_UPDATE_ROLE_PERMISSIONS=true` adds the
  permissions of the new features to the default roles. stalwart-cli stays at
  v1.0.14: the applier parses its table output, which 2.x changed.
  Not v1.4.0 yet: it replaces `MtaRoute.authSecret` with `auth`, so the plan's
  smart host and ingest routes would fail to be created after the applier
  removed the old ones.

### Changed
- **Stalwart v1.0.3** (from 0.16.27), stalwart-cli v1.0.14, WebUI v2.0.5.
  v1 cannot open a 0.16 store, so the first v1 start copies it: the new
  `migrate-v1` init container (`migrate_image`, stalwart-migrate 1.0.6)
  runs `stalwart-migrate run --final` from `data/db.sqlite3` into the new
  store at `data/v1/db.sqlite3`, accepting the tool's recommended answer
  to every question, then marks the volume `.v1-ready` and does nothing
  on later starts. Account, mailbox and thread ids, IMAP UIDs and
  UIDVALIDITY are kept. The 0.16 file and the state directory
  (`migrate-v1/`, with `final-report.txt`) stay on the volume: until v1
  has taken mail, rolling back is reverting the module. To migrate again
  after a rollback, remove `.v1-ready`, `data/v1/` and `migrate-v1/` from
  the volume (the pod refuses to start until then). Fresh volumes start
  on v1 directly.
- Upgrade impact: OAuth tokens are not migrated, so OAuth clients (WebUI,
  Roundcube, native clients) sign in again; CalDAV/CardDAV clients fetch
  their data once more; the search index is rebuilt in the background
  after the first start.
- Plan converted to the v1 schema: `Application.enable`,
  `MtaRoute.host`, `Http.clientIpSource = xForwardedFor` with
  `forwardedHops = 1` (Traefik appends the peer it saw), and the OIDC
  directory uses `acceptedAudiences` (the project id),
  `unscopedTokens = interoperable` (Zitadel access tokens carry no
  Stalwart scopes) and `opaqueTokenValidation = userInfo`;
  `requireScopes` no longer exists.
- The WebUI bundle is served as downloaded: the Zitadel client id reaches
  it through `Application.oauthClientId` instead of a `sed` over the
  bundle's JavaScript. The WebUI uses that static id for every sign-in,
  including the recovery admin's against Stalwart's own authorization
  server, which in v1 rejects unknown client ids; the plan therefore also
  creates a matching public `OAuthClient` (scope `full`, the WebUI
  callback URLs; the applier replaces it on each start) and the
  Application requests `urn:stalwart:oauth:scope:full`.
- `migrate-v1` fails closed instead of starting v1 on a wrong store: it
  stops the pod when `.v1-ready` is set but `data/v1/db.sqlite3` is
  missing, or when the 0.16 store was written after the migration (the
  module was rolled back and 0.16 took mail). A final run that completed
  before the marker was written (pod killed in between) is detected with
  `stalwart-migrate status` and only marks the volume, unless the 0.16
  store changed after that run. The final report
  is printed to the init container's log.

### Added
- `storage_class` / `storage_seed_node`: data volume on a StorageClass (PVC
  `data-stalwart`), with a one-time copy of the old hostPath directory on the
  first start (modules/volume-seed).

### Fixed
- **Outgoing mail carried no valid DKIM signature.** The module's
  `DkimSignature` creates never applied (`privateKey` used a variant that
  does not exist and `headers` was a list, not a set), and Stalwart signed
  with keys it generated itself under rotation selectors
  (`v1-rsa-<date>`, `v1-ed25519-<date>`) that nothing publishes in DNS,
  so receivers could not verify them. Module domains now use manual DKIM
  management and the module's key under `dkim_selector`, the one in DNS.
  On existing domains the applier switches DKIM management to manual,
  creates the module's signature once (skipped on later starts) and,
  once it exists, **deletes the domain's signatures under any other
  selector**. If the create fails, the old signatures stay.
- Bootstrap no longer wipes `data/` and `etc/` when the 0.16 sentinel is
  missing. A non-empty volume without the sentinel (pre-0.16 state, or a
  restore that lost the marker) now stops the pod with instructions; an
  empty volume still initialises as a fresh install.

### Fixed
- **Mail-alias idempotency pass broke the whole boot-time plan apply.** The
  rendered plan has no trailing newline (`join("\n")`), so the `update
  MailingList` line the applier appends for an already-existing alias was
  glued onto the plan's last line and `stalwart-cli apply` rejected the entire
  file (`invalid plan NDJSON ... trailing characters`) on every pod start once
  any alias existed. Config survived in the database, so it went unnoticed
  until a later plan change failed to land. The applier now adds the missing
  newline before appending.

### Added
- **`internal_trusted_helo_domains` — trust in-cluster senders by EHLO name.**
  New list variable (default `[]`). Each entry ANDs a `helo_domain != '<name>'`
  exclusion into the DATA-stage `enableSpamFilter` expression, alongside any
  `internal_trusted_ip_patterns`. Use this instead of an IP trust whenever
  public inbound mail reaches Stalwart through an in-cluster hop (the
  smtp-relay forwarder): that traffic arrives SNATed from a pod-range address,
  so trusting the pod range silently disabled spam filtering for ALL inbound
  mail. Public mail always carries the relay's own EHLO, so an external sender
  can't claim a trusted name.
- **`mail_aliases` — inbound-forwarding aliases without a dedicated account.**
  New map variable (default `{}`). Each entry declares `<name>@<domain>` —
  `domain` being `primary_domain` or an `additional_domains` entry's name, any
  other domain fails at plan time — and forwards it to one or more
  `recipients` (local or external addresses), modelled as a Stalwart
  `MailingList` with real recipients but no subscribers — Stalwart's own
  idiom for a plain alias, so it needs no Sieve script or DATA-stage reload.
  Requires the target domain to already have an MX record pointed at this
  Stalwart's relay (via the generic per-domain `dns:` list — `additional_domains`
  alone only creates the Domain + DKIM key, not inbound routing). The applier's
  idempotency pass converts a `create` whose target address already exists into
  an `update` instead of skipping it, so `recipients` changes on a later apply
  actually take effect.
- **`internal_trusted_ip_patterns` — skip the spam filter for trusted
  in-cluster senders.** New list variable (default `[]`, a no-op). When
  set, the DATA-stage `enableSpamFilter` expression keeps Stalwart's
  stock default (`is_empty(authenticated_as)`) and ANDs in a
  `!matches(<regex>, remote_ip)` exclusion per pattern. Internal mail
  delivered straight to `:25` (e.g. Alertmanager → mail) comes from a
  pod IP, fails public SPF/DMARC, and was being spam-scored to Junk;
  trusting the cluster IP range lets it land in the inbox. Regex (not
  CIDR) because Stalwart 0.16.x has no CIDR expression function. Emitted
  as a separate `MtaStageData` PATCH so it coexists with the
  ingest-forward `script` binding.
- **`wait-zitadel` init container — survive node reboots without a
  manual restart.** When OIDC is enabled, an init container now blocks
  the main Stalwart container until the configured `zitadel_issuer_url`
  discovery endpoint (`/.well-known/openid-configuration`) is reachable.
  On a node reboot Stalwart otherwise comes up before Zitadel
  (`id.<domain>`) is back, fails to fetch OIDC keys, then rejects every
  token and serves no TLS until someone restarts it. The wait is bounded
  (~5m, 100 × 3s) and then starts anyway, so a genuinely-down Zitadel
  never blocks SMTP mail delivery — it only falls back to the prior
  start-anyway behaviour. Gated on `local.oidc_enabled` (no-op when OIDC
  is off).
- **`ingest_forwards` entries take a LIST of `addresses`.** One forward
  now fans several tagged mailbox addresses into the SAME listener via a
  single Sieve `anyof(envelope :is "to" ...)` rule — e.g. `mail@` (bounce
  VERP `mail+<token>@`) + `reply@` (reply-conversion `reply+<id>@`) both
  push to the campaign-ingest listener; the consumer branches on the
  tagged local-part it reads from `X-Original-To`. Each address must
  resolve to a deliverable mailbox/alias (the `:copy` keeps the original
  locally). Replaces the former single `address` field.
- **VERP attribution on ingest forwards — `X-Original-To` header.** Each
  forward's Sieve rule now stamps `X-Original-To` on the forked copy,
  recovered from the relay's `Received: ... for <addr>` clause. Stalwart
  strips subaddressing (`mail+<token>@`) *before* the DATA-stage Sieve
  runs — `:detail`/`:all` return the bare address, so the VERP token is
  not recoverable from the envelope (verified). The relay (Postfix)
  records the true envelope recipient in its `Received` `for` clause
  *before* Stalwart, so the script extracts it there into
  `X-Original-To` for the consumer (works even when `To:` is the
  original sender, as in real DSNs). No-ops cleanly when no `for` clause
  exists. Adds the `editheader` + `variables` Sieve requires.
- **`ingest_forwards` — SMTP-push machine intake for mailbox traffic.**
  Map of slug → { address, synthetic_domain, smtp_host, smtp_port }.
  Each entry adds a `redirect :copy` rule (every message whose SMTP
  envelope recipient is `address` → `ingest@<synthetic_domain>`) into
  ONE combined DATA-stage Sieve script (`ingest-forwards`), plus its
  own MtaRoute Relay pinning the synthetic domain to a plain-SMTP
  in-cluster listener. The script is bound via `MtaStageData.script`
  (an Expression object — `{match, else}`, the `else` names the
  script) and **coexists with the spam filter** (left enabled; both
  run at the DATA stage — verified e2e). The Sieve matches the SMTP
  envelope recipient (`envelope :is "to"`), not the `To:` header, so
  bounces/DSNs (whose header carries the original sender) are caught.
  Built for campaign bounce/DSN ingest by a backend service: realtime
  push at delivery, zero mailbox credentials (the auth directory is
  external/OIDC — internal account passwords aren't even possible),
  original kept in the mailbox, SMTP queue+retry when the listener is
  down. **Critical applier change:** the running server caches
  `MtaStageData` at startup, so the applier now triggers a
  `ReloadSettings` action after the apply when forwards exist — without
  it the DATA-stage binding stays inert (same start-time-cache class
  the OIDC Directory idempotency works around; cost us a full debug
  cycle). The applier's stale-object pre-step is generalised from the
  single `smarthost` route to every `ingest-*` MtaRoute + the
  `ingest-forwards` script. The single combined `MtaOutboundStrategy`
  update now composes the per-domain ingest branches ahead of the
  smarthost/mx fallback (and is emitted even with no smart host).

### Fixed
- **Applier no longer fails 3 ops on every Stalwart start (clean convergence).**
  The Domain idempotency now covers *every* domain in the plan (primary +
  each `additional_domains` entry), not just the primary — re-applies no
  longer `primaryKeyViolation` on `dom-add-<slug>`. Added DkimSignature
  idempotency: Stalwart auto-generates a DKIM signature per Domain (rotation
  selectors `v1-rsa-<date>`), so the explicit `create DkimSignature` failed
  (`invalidPatch` / duplicate) on any domain that already had one; the applier
  now drops any DkimSignature create whose target Domain already has a
  signature, keeping creates only for brand-new domains. Apply now reports
  `0 failed` instead of 3.
- **OIDC login no longer breaks after a Stalwart pod restart / node reboot.**
  The applier used to `destroy` + recreate the OIDC `Directory` on every run,
  minting a new internal id and re-pointing `Authentication` at it; the running
  server had cached the *old* id at startup, so after the applier's mutation
  every OIDC login resolved a dangling directory until a manual restart. The
  plan no longer destroys the Directory, and the applier now rewrites the plan
  to skip `create Directory dir-zitadel` + resolve `#dir-zitadel` to the
  existing id when one is present (the same idempotency already used for
  `Domain`). The Directory id is now stable across applies, so the start-time
  cache stays valid and the `Authentication.directoryId=null` detach pre-step
  (only needed because of the destroy) is removed.

### Added
- **`additional_domains` variable for multi-domain submission-only mail.** Map of
  slug → { name, dkim_selector?, dmarc_policy? }. Engine generates one
  RSA-2048 DKIM keypair per entry and adds a Stalwart `Domain` +
  `DkimSignature` pair to the apply plan. Outgoing mail with `From:`
  matching an additional domain is signed with that domain's key. No
  accounts / mailboxes auto-created — additional domains are
  submission-only (outbound), no inbound mailboxes or per-domain user
  provisioning. New output `additional_domain_dkim_dns` (map slug → {
  name, value }) consumed by root `mail.tf` to publish DKIM TXT records
  on each additional zone. SPF / DMARC / MX records for additional
  domains are also emitted from root using the same iteration.

### Changed
- Stalwart v0.16.27; helper containers on alpine 3.24. Since 0.16.26 the default (glibc) image needs an x86-64-v2 CPU and refuses to start on older CPUs or VMs with a generic CPU model; set `image` to the `-alpine` tag for such nodes.
- File layout split into `main.tf` / `variables.tf` / `outputs.tf` per AGENT.md
  module conventions. Pure file reorganisation — no resource, input, output, or
  default value changed; `terraform plan` is identical before and after.
- Initial `README.md` and `CHANGELOG.md` added per AGENT.md module conventions.
- Pod spec now sets `service_account_name = "default"` explicitly on the
  Deployment. The kubernetes Terraform provider doesn't reliably clear a
  previously-set string field by omission, so leaving the field implicit
  leaves the live Deployment pinned to whatever SA was last assigned. With
  the explicit value, a future Pod-side SA change (or removal) actually
  propagates through `terraform apply`. Defensive only — current Deployment
  was already pointing at `default`; this just makes the intent
  declarative.
