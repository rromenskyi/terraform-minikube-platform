# Mail stack — Stalwart 0.16 in the `mail` namespace, SQLite + blob
# storage on hostPath. WebUI (admin + webmail) routes through the
# Cloudflare Tunnel as a kind:external component (config/components/
# mail.yaml) and gets SSO via the Zitadel OIDC directory wired in by
# the module's plan.ndjson. SMTP inbound arrives on host port 25 via
# a tiny socat forwarder (also in `mail`) bound to the WireGuard
# address — Cloudflare Tunnel does not forward TCP/25, the public
# relay forwards there. SMTP outbound is wired to the same relay
# through Stalwart's MtaRoute Relay variant; smarthost values come
# from `local.mail.smarthost.*` (sourced from the domain yaml that
# carries `mail.primary: true`). An empty `smarthost.address` falls
# back to direct MX, which residential ISPs silently swallow.
#
# Tenant-specific values (smarthost target, WG bind IP, public IP for
# SPF, DKIM selector, DMARC policy) live under `mail:` in the primary
# domain's yaml — those files are gitignored. Only the SMTP-AUTH
# password (when used) stays out of yaml: pass via TF_VAR_smarthost_password
# in `.env`. The mail stack is created iff exactly one domain yaml
# sets `mail.primary: true`.

resource "kubernetes_namespace_v1" "mail" {
  for_each = local.mail == null ? toset([]) : toset(["enabled"])

  metadata {
    name = "mail"
    labels = {
      "app.kubernetes.io/managed-by" = "terraform"
      "app.kubernetes.io/part-of"    = "platform"
    }
  }
}

# Mail namespace resource budget. Sized to fit Stalwart + Roundcube +
# the SMTP relay forwarder + applier sidecar with a small headroom
# for future webmail accounts.
#
# Stalwart's main container is 500m/768Mi limits, applier 200m/128Mi,
# Roundcube 200m/256Mi, smtp-relay 100m/32Mi — a hair under 1.1Gi
# memory limits with all four pods running, plus the operator's
# expected mailbox count is one digit.
#
# The quota counts a pod at the larger of its containers' sum and its
# biggest init container, so Stalwart's 1 CPU / 1Gi init step counts in
# full. The volume backups (one Job per volume, 500m/512Mi each, at the
# same time) also run here: at 2 CPU / 2Gi their pods were refused and
# no backup ran; the limits leave room for two of them on top.
resource "kubernetes_resource_quota_v1" "mail" {
  for_each = local.mail == null ? toset([]) : toset(["enabled"])

  metadata {
    name      = "mail-budget"
    namespace = kubernetes_namespace_v1.mail["enabled"].metadata[0].name
    labels = {
      "app.kubernetes.io/managed-by" = "terraform"
    }
  }

  spec {
    hard = {
      "requests.cpu"    = "1"
      "requests.memory" = "1Gi"
      "limits.cpu"      = "3"
      "limits.memory"   = "3Gi"
      "pods"            = "8"
    }
  }
}

# Additional submission-only mail domains. Any domain yaml that sets
# `mail.submission_only: true` lands here as a separate Stalwart
# Domain + DkimSignature pair. Outgoing mail with `From:` matching one
# of these domains gets DKIM-signed with that domain's per-domain key;
# no inbound mailboxes or per-domain user provisioning. Mail stack
# must be enabled (primary domain set) for additional domains to take
# effect — without a primary, the whole Stalwart module is off.
locals {
  _additional_mail_domains = local.mail == null ? {} : {
    for name, cfg in local._domain_configs :
    cfg.slug => {
      name          = cfg.name
      dkim_selector = try(cfg.mail.dkim_selector, "stalwart")
      dmarc_policy  = try(cfg.mail.dmarc_policy, "none")
      dmarc_rua     = try(cfg.mail.dmarc_rua, "")
      zone_id       = try(cfg.cloudflare_zone_id, "")
      # Optional per-domain SPF override. When a submission-only domain
      # exits a different relay than the primary (e.g. example.com +
      # example.org go out relay.example.org), it authorises its own sender
      # IP(s) here instead of inheriting the primary's — so the primary's SPF
      # is never widened. Empty ⇒ inherit the shared `mail.spf_authorized_ip`.
      spf_authorized_ip = try(cfg.mail.spf_authorized_ip, "")
    }
    if try(cfg.mail.submission_only, false)
  }

  # Inbound-forwarding aliases declared by domain yamls (`mail.aliases`).
  # Only meaningful on a domain Stalwart hosts: the primary
  # (`mail.primary: true`) or an additional one (`mail.submission_only:
  # true`, see `_additional_mail_domains` above); aliases declared on any
  # other domain yaml produce no entries, same fail-safe shape as
  # `_mail_ingest_forwards_raw` below. Keyed by `<domain-slug>-<alias-name>`
  # for a stable for_each.
  _mail_aliases = local.mail == null ? {} : merge([
    for name, cfg in local._domain_configs : {
      for a in try(cfg.mail.aliases, []) :
      "${cfg.slug}-${a.name}" => {
        name        = a.name
        domain      = cfg.name
        recipients  = a.recipients
        description = try(a.description, "")
      }
      if try(cfg.mail.primary, false) || try(cfg.mail.submission_only, false)
    }
  ]...)

  # SMTP-push ingest forwards declared by domain yamls
  # (`mail.ingest_forward`). Machine intake of a mailbox's inbound
  # traffic (campaign bounce/DSN ingest) without minting mailbox
  # credentials — see `modules/stalwart` `ingest_forwards`.
  _mail_ingest_forwards_raw = local.mail == null ? {} : {
    for name, cfg in local._domain_configs :
    cfg.slug => {
      addresses        = cfg.mail.ingest_forward.addresses
      synthetic_domain = cfg.mail.ingest_forward.synthetic_domain
      smtp_host        = cfg.mail.ingest_forward.smtp_host
      smtp_port        = try(cfg.mail.ingest_forward.smtp_port, 25)
    }
    if length(try(cfg.mail.ingest_forward.addresses, [])) > 0
  }

  # Stalwart 0.16.11's validating resolver classifies answers from the
  # UNSIGNED cluster.local zone as DNSSEC-Bogus (no toggle exists), so a
  # `*.svc.cluster.local` relay target loops in queue retries forever
  # (2026-07-09 campaign-ingest outage). Resolve such hostnames to the
  # Service ClusterIP at plan time instead — the yaml stays semantic, the
  # rendered route carries a literal IP (same shape as the smarthost route),
  # and a Service recreation self-heals on the next apply.
  _mail_ingest_cluster_svcs = {
    for slug, f in local._mail_ingest_forwards_raw :
    slug => {
      # <svc>.<namespace>.svc.cluster.local → { name, namespace }
      name      = split(".", f.smtp_host)[0]
      namespace = split(".", f.smtp_host)[1]
    }
    if endswith(f.smtp_host, ".svc.cluster.local")
  }

  _mail_ingest_forwards = {
    for slug, f in local._mail_ingest_forwards_raw :
    slug => merge(f, {
      smtp_host = contains(keys(local._mail_ingest_cluster_svcs), slug) ? data.kubernetes_service_v1.mail_ingest_target[slug].spec[0].cluster_ip : f.smtp_host
    })
  }
}

data "kubernetes_service_v1" "mail_ingest_target" {
  for_each = local._mail_ingest_cluster_svcs

  metadata {
    name      = each.value.name
    namespace = each.value.namespace
  }
}

module "stalwart" {
  source     = "./modules/stalwart"
  depends_on = [module.addons, module.zitadel, kubernetes_resource_quota_v1.mail]

  context          = module.platform_label.context
  enabled          = local.mail != null
  namespace        = local.mail == null ? "" : kubernetes_namespace_v1.mail["enabled"].metadata[0].name
  volume_base_path = var.host_volume_path

  storage_class     = try(local.mail.storage_class, "")
  storage_seed_node = try(local.mail.storage_seed_node, "")
  volume_node_label = lookup(module.piraeus.volume_node_labels, try(local.mail.storage_class, ""), "")

  # Primary domain + matching Cloudflare zone come from the domain
  # yaml that opts in via `mail.primary: true`. Hostname defaults to
  # `mail.<domain>` but can be overridden in yaml.
  primary_domain     = try(local.mail.primary_domain, "")
  hostname           = try(local.mail.hostname, "")
  cloudflare_zone_id = try(local.mail.cloudflare_zone_id, "")

  # Cluster-internal ranges (services 100.64.0.0/13 + pods 100.72.0.0/13 =
  # 100.64.0.0/12) exempt from Stalwart's fail2ban — kube probes and SNAT'd
  # client traffic otherwise get banned as "port scanners", which locks every
  # IMAP/SMTP client out at once (2026-07-09 outage).
  allowed_networks = ["100.64.0.0/12"]

  # Additional submission-only domains. Module emits one Stalwart
  # Domain + DkimSignature per entry into the apply plan; DNS records
  # for each (MX/SPF/DKIM/DMARC) are emitted from this file using the
  # module's `additional_domain_dkim_dns` output.
  additional_domains = {
    for slug, cfg in local._additional_mail_domains :
    slug => {
      name          = cfg.name
      dkim_selector = cfg.dkim_selector
      dmarc_policy  = cfg.dmarc_policy
    }
  }

  # Inbound-forwarding aliases (plain forward, no dedicated account).
  mail_aliases = local._mail_aliases

  # SMTP-push ingest forwards (machine intake of mailbox traffic).
  ingest_forwards = local._mail_ingest_forwards

  # DNS / DKIM knobs from yaml.
  dkim_selector     = try(local.mail.dkim_selector, "stalwart")
  spf_authorized_ip = try(local.mail.spf_authorized_ip, "")
  dmarc_policy      = try(local.mail.dmarc_policy, "quarantine")

  # remote_ip regex patterns whose inbound :25 traffic skips the spam
  # filter (in-cluster senders like Alertmanager fail public SPF from a
  # pod IP). From the primary domain's `mail.trusted_ip_patterns` yaml;
  # empty = stock filter.
  internal_trusted_ip_patterns = try(local.mail.trusted_ip_patterns, [])

  # EHLO names of in-cluster senders (Alertmanager, alert-llm-enricher)
  # that skip the spam filter. Preferred over trusted_ip_patterns here:
  # public inbound mail reaches Stalwart through the smtp-relay forwarder
  # SNATed from a pod-range address, so an IP trust would disable filtering
  # for ALL inbound mail. From the primary domain's
  # `mail.trusted_helo_domains` yaml; empty = no exclusion.
  internal_trusted_helo_domains = try(local.mail.trusted_helo_domains, [])

  # SMTP inbound forwarder bind IP — typically the WireGuard interface
  # address on the home node so the public relay's outbound tunnel can
  # reach it without exposing :25 on the LAN.
  smtp_relay_listen_ip = try(local.mail.smtp_relay_listen_ip, "")

  # Host IP to publish native-client IMAPS(993)/submission(465) on (typically
  # the node's public IP). Empty = no client listeners.
  client_listen_ip = try(local.mail.client_listen_ip, "")

  # SAN hostnames for the public cert the client proxy presents on 993/465.
  # Non-empty ⇒ cert-manager issues a trusted cert and the proxy TLS-terminates
  # with it (so strict OAuth proxies validate cleanly). Empty ⇒ passthrough.
  client_cert_dns_names = try(local.mail.client_cert_dns_names, [])

  # Dedicated LAN-only admin WebUI host + the private IP to bind it on. Empty ⇒
  # keep the public prefix-obscured IngressRoute (which 404s on this Stalwart —
  # see modules/stalwart admin_hostname docs).
  admin_hostname  = try(local.mail.admin_hostname, "")
  admin_listen_ip = try(local.mail.admin_listen_ip, "")

  # Zitadel wiring — when zitadel is on at platform root, the module
  # creates an OIDC app + role + the bootstrap plan attaches Zitadel
  # as the authentication directory. When off, Stalwart still comes
  # up with internal directory + recovery admin only.
  zitadel_org_id                 = local.platform.services.zitadel.enabled ? data.zitadel_orgs.platform_org["enabled"].ids[0] : ""
  zitadel_issuer_url             = local.platform.services.zitadel.enabled ? "https://${local.platform.services.zitadel.external_domain}" : ""
  zitadel_provider_authenticated = var.zitadel_pat != ""

  # Outbound smart-host. yaml provides target/port/TLS shape. The home
  # cluster's relay accepts mail by source-IP / WG peer-ACL, so SMTP
  # AUTH is unused — `smarthost_username` stays empty and the module's
  # `smarthost_password` defaults to empty too. Operators relaying
  # through an AUTH-required SaaS (Mailgun, SendGrid, etc.) would need
  # to add a `var.smarthost_password` (sensitive, .env-only) and pipe
  # it through here.
  smarthost_address             = try(local.mail.smarthost.address, "")
  smarthost_port                = try(local.mail.smarthost.port, 25)
  smarthost_implicit_tls        = try(local.mail.smarthost.implicit_tls, false)
  smarthost_allow_invalid_certs = try(local.mail.smarthost.allow_invalid_certs, false)
  smarthost_username            = try(local.mail.smarthost.username, "")

  # Pin both Stalwart pods (main + smtp-relay) to the data-bearing
  # node. Main pod owns a hostPath PV that only lives on one node;
  # smtp-relay sidecar binds `smtp_relay_listen_ip` literally and
  # that address only exists on one node either. Empty on a
  # single-node cluster; multi-node operators set this in
  # `mail.node_selector` of their domain yaml.
  node_selector = try(local.mail.node_selector, {})
  tolerations   = try(local.mail.tolerations, [])
}

# Roundcube webmail — fronts the actual mailbox UI at the root of
# mail.<domain>, OIDC-only auth via Zitadel + XOAUTH2 to Stalwart's
# IMAP/SMTP. Stalwart's bundled webui covers admin/account but has
# no inbox view, so a separate webmail component is required for any
# browser-based mail reading.
module "roundcube" {
  source     = "./modules/roundcube"
  depends_on = [module.stalwart]

  context          = module.platform_label.context
  enabled          = local.mail != null && local.platform.services.zitadel.enabled
  namespace        = local.mail == null ? "" : kubernetes_namespace_v1.mail["enabled"].metadata[0].name
  hostname         = try(local.mail.hostname, "")
  volume_base_path = var.host_volume_path

  # `mail.storage_class` / `mail.storage_seed_node` move the mail stack's
  # data (Stalwart + Roundcube) to a StorageClass; see the module variables.
  storage_class     = try(local.mail.storage_class, "")
  storage_seed_node = try(local.mail.storage_seed_node, "")
  volume_node_label = lookup(module.piraeus.volume_node_labels, try(local.mail.storage_class, ""), "")
  # Prefer the nodes holding the volume's copies.
  volume_preferred_node_selectors = lookup(module.piraeus.volume_preferred_node_selectors, try(local.mail.storage_class, ""), [])

  zitadel_org_id                 = local.platform.services.zitadel.enabled ? data.zitadel_orgs.platform_org["enabled"].ids[0] : ""
  zitadel_issuer_url             = local.platform.services.zitadel.enabled ? "https://${local.platform.services.zitadel.external_domain}" : ""
  zitadel_provider_authenticated = var.zitadel_pat != ""
  zitadel_project_id             = local.platform.services.zitadel.enabled ? module.stalwart.zitadel_project_id : ""
}

# Zitadel org lookup — Stalwart's OIDC app + role need an org_id and
# the existing per-domain `forward-auth` project lives under it. One
# extra round-trip per plan when Zitadel is disabled is the price of
# keeping the data source unconditionally referenced; gating it on
# `enabled` would pull org_id resolution into the apply phase and
# every dependent resource would re-plan as "must replace".
data "zitadel_orgs" "platform_org" {
  for_each = local.platform.services.zitadel.enabled ? toset(["enabled"]) : toset([])

  name        = "ZITADEL"
  name_method = "TEXT_QUERY_METHOD_EQUALS"
}

# ── DNS records for additional submission-only mail domains ──────────────────
#
# Per-entry in `local._additional_mail_domains` emit three TXT records
# onto the additional domain's own Cloudflare zone. No MX here — additional
# domains are outbound-only by default, no inbound mailbox to deliver
# bounces to. Senders that need to bounce a noreply@ message simply
# get a delivery failure their side, which is correct semantics. A
# domain that DOES take inbound mail publishes its MX through the
# generic per-domain `dns:` record list instead (same as the primary),
# with the relay + Stalwart side provisioned by the operator.
#
#   - SPF → `v=spf1 ip4:<relay-public-ip> -all` — same authorised sender IP
#           as primary. Without SPF every receiver flags forged-sender risk.
#   - DKIM → per-domain `<selector>._domainkey` TXT carrying the public key
#           Stalwart signs with for this domain.
#   - DMARC → `_dmarc` TXT with policy from yaml. Default `none`. `rua`
#           is emitted only when the yaml sets `mail.dmarc_rua` (an
#           address that actually receives mail — see the `dns:` MX
#           note above); otherwise the field is omitted rather than
#           pointing at a non-existent mailbox.

resource "cloudflare_dns_record" "additional_mail_spf" {
  # Per-domain `mail.spf_authorized_ip` wins over the primary's shared value;
  # empty falls back to the primary. Skip only when neither is set.
  for_each = {
    for slug, cfg in local._additional_mail_domains : slug => cfg
    if(cfg.spf_authorized_ip != "" ? cfg.spf_authorized_ip : try(local.mail.spf_authorized_ip, "")) != ""
  }

  zone_id = each.value.zone_id
  name    = each.value.name
  type    = "TXT"
  content = "\"v=spf1 ip4:${each.value.spf_authorized_ip != "" ? each.value.spf_authorized_ip : try(local.mail.spf_authorized_ip, "")} -all\""
  ttl     = 300
  comment = "additional mail domain — SPF authorises the relay public IP(s)"
}

resource "cloudflare_dns_record" "additional_mail_dkim" {
  for_each = local._additional_mail_domains

  zone_id = each.value.zone_id
  name    = "${module.stalwart.additional_domain_dkim_dns[each.key].name}.${each.value.name}"
  type    = "TXT"
  # Chunk the DKIM value into <=255-char TXT character-strings. A single TXT
  # string holds at most 255 bytes, so Cloudflare stores the long RSA key as
  # multiple quoted strings; rendering it as one string made every plan show
  # drift (Cloudflare splits it back). Resolvers concatenate the chunks, so
  # DKIM verification is identical either way.
  content = join(" ", [
    for i in range(0, length(module.stalwart.additional_domain_dkim_dns[each.key].value), 255) :
    format("%q", substr(module.stalwart.additional_domain_dkim_dns[each.key].value, i, min(255, length(module.stalwart.additional_domain_dkim_dns[each.key].value) - i)))
  ])
  ttl     = 300
  comment = "additional mail domain — DKIM TXT (per-domain key, signed by Stalwart on outbound)"
}

resource "cloudflare_dns_record" "additional_mail_dmarc" {
  for_each = local._additional_mail_domains

  zone_id = each.value.zone_id
  name    = "_dmarc.${each.value.name}"
  type    = "TXT"
  content = "\"v=DMARC1; p=${each.value.dmarc_policy}${each.value.dmarc_rua != "" ? "; rua=mailto:${each.value.dmarc_rua}" : ""}\""
  ttl     = 300
  comment = "additional mail domain — DMARC policy (rua only when the yaml provides a receiving address)"
}
