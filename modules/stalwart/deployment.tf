# ── Stalwart Deployment ───────────────────────────────────────────────────────

resource "kubernetes_deployment_v1" "stalwart" {
  for_each = local.instances

  metadata {
    name      = "stalwart"
    namespace = var.namespace
    labels    = merge(local.tags, { app = "stalwart" })

    annotations = {
      # Force Pod restart when seed changes — without this, a
      # config.json or plan.ndjson edit only takes effect on the
      # next unrelated rollout.
      "platform.local/seed-hash" = sha256(nonsensitive("${local.config_json}|${local.plan_ndjson}"))
    }
  }

  spec {
    # Recreate over RollingUpdate — SQLite is single-writer; surge
    # would have two pods racing on the same DB file.
    strategy {
      type = "Recreate"
    }

    replicas = 1

    selector {
      match_labels = { app = "stalwart" }
    }

    template {
      metadata {
        labels = merge(local.tags, { app = "stalwart" })

        annotations = {
          "platform.local/seed-hash" = sha256(nonsensitive("${local.config_json}|${local.plan_ndjson}"))
        }
      }

      spec {
        # Pin to the data-bearing node — the hostPath PV under
        # `var.volume_base_path` only lives on the original
        # bootstrap node; an unpinned pod can land elsewhere and
        # come up against an empty data dir.
        # While seeding, also pinned to the node with the old hostPath data.
        node_selector = local.seed || length(var.node_selector) > 0 ? merge(
          var.node_selector,
          local.seed ? { "kubernetes.io/hostname" = var.storage_seed_node } : {},
        ) : null

        # Only on nodes where the volume can attach (volume_node_label).
        dynamic "affinity" {
          for_each = local.csi_storage && var.volume_node_label != "" ? [var.volume_node_label] : []
          content {
            node_affinity {
              required_during_scheduling_ignored_during_execution {
                node_selector_term {
                  match_expressions {
                    key      = affinity.value
                    operator = "Exists"
                  }
                }
              }
            }
          }
        }

        # First start on a new volume: copy the old hostPath data in, so
        # Stalwart never starts on an empty volume (modules/volume-seed).
        dynamic "init_container" {
          for_each = local.seed ? [1] : []
          content {
            name    = "seed-data"
            image   = "busybox:stable-musl"
            command = ["sh", "-c", module.volume_seed.script]

            volume_mount {
              name       = "data"
              mount_path = "/new"
            }
            volume_mount {
              name       = "old-data"
              mount_path = "/old"
              read_only  = true
            }

            security_context {
              run_as_user = 0
            }

            resources {
              requests = module.volume_seed.resources.requests
              limits   = module.volume_seed.resources.limits
            }
          }
        }

        # Explicit "default" — the kubernetes TF provider doesn't
        # reliably clear a previously-set string field by omission,
        # so removing this line silently leaves the live Deployment
        # pinned to whatever SA was last assigned.
        service_account_name = "default"

        dynamic "toleration" {
          for_each = var.tolerations
          content {
            key                = toleration.value.key
            operator           = toleration.value.operator
            value              = toleration.value.value
            effect             = toleration.value.effect
            toleration_seconds = toleration.value.toleration_seconds
          }
        }

        # ── Init containers ─────────────────────────────────────
        #
        # 1) bootstrap: writes config.json into the data PV (idempotent
        #    overwrite — small file, only datastore stanza), downloads
        #    the WebUI bundle and stalwart-cli onto /shared.
        # 2) migrate-v1: one-time copy of a 0.16 store into the v1 store
        #    (no-op once the volume carries `.v1-ready`).
        # 3) wait-zitadel (OIDC only): block the main container until the
        #    configured issuer is reachable, so a node reboot can't start
        #    Stalwart before Zitadel is back and leave it rejecting every
        #    OIDC token + serving no TLS until manually restarted. Bounded
        #    wait then starts anyway, so a down Zitadel never blocks SMTP.
        init_container {
          name  = "bootstrap"
          image = "alpine:3.24"

          security_context {
            run_as_user = 0
          }

          # Explicit resources — bootstrap downloads stalwart-cli
          # (~10MB tarball) and the WebUI bundle (~1MB). The namespace's
          # LimitRange default of 32Mi OOM-kills the apk + xz unpack
          # midway, so this overrides with enough headroom.
          resources {
            requests = { cpu = "10m", memory = "64Mi" }
            limits   = { cpu = "500m", memory = "256Mi" }
          }

          env {
            name  = "WEBUI_URL"
            value = var.webui_url
          }
          env {
            name  = "CLI_URL"
            value = var.cli_url
          }

          command = ["sh", "-eu", "-c", <<-EOT
            apk add --no-cache curl xz >/dev/null

            # ── Volume layout guard ────────────────────────────────
            # `.v1-ready` marks a volume whose v1 store is in use (fresh
            # v1 install, or `migrate-v1` finished). `.v016-bootstrapped`
            # marks a 0.16 volume, which `migrate-v1` copies into v1 on
            # this start. Without either, an empty volume is a fresh
            # install; a non-empty one is pre-0.16 state or a restore
            # that lost its marker — both need an operator decision,
            # never an automatic wipe, so the pod refuses to start.
            V1=/opt/stalwart-mail/.v1-ready
            V016=/opt/stalwart-mail/.v016-bootstrapped
            if [ ! -f "$V1" ] && [ ! -f "$V016" ]; then
              if [ -n "$(find /opt/stalwart-mail/data /opt/stalwart-mail/etc -type f 2>/dev/null | head -n 1)" ]; then
                echo "[bootstrap] FATAL: data/etc present but neither $V1 nor $V016." >&2
                echo "[bootstrap] Restored v1 volume: touch $V1 on the volume and restart." >&2
                echo "[bootstrap] Restored 0.16 volume: touch $V016 on the volume and restart (it is migrated to v1)." >&2
                echo "[bootstrap] Pre-0.16 state: back it up, remove data/ and etc/ by hand, restart." >&2
                exit 1
              fi
              touch "$V1"
            fi

            # ── Datastore config (idempotent overwrite) ────────────
            mkdir -p /opt/stalwart-mail/etc /opt/stalwart-mail/data/v1
            cp /seed/config.json /opt/stalwart-mail/etc/config.json
            # Only files with the wrong owner (chown -R rewrote every ctime).
            find /opt/stalwart-mail \( ! -user 1000 -o ! -group 1000 \) -exec chown 1000:1000 {} +

            # ── stalwart-cli binary ────────────────────────────────
            mkdir -p /shared/bin
            curl -sSLf "$CLI_URL" | tar -xJ -C /shared/bin --strip-components=0
            # Tarball usually unpacks to a dir with binary inside; handle both layouts.
            if [ ! -x /shared/bin/stalwart-cli ]; then
              mv /shared/bin/*/stalwart-cli /shared/bin/stalwart-cli
              rm -rf /shared/bin/*/
            fi
            chmod +x /shared/bin/stalwart-cli

            # ── WebUI bundle ───────────────────────────────────────
            curl -sSLfo /shared/webui.zip "$WEBUI_URL"
            ls -la /shared/ /shared/bin/
          EOT
          ]

          volume_mount {
            name       = "data"
            mount_path = "/opt/stalwart-mail"
            sub_path   = local.data_sub_path
          }
          volume_mount {
            name       = "shared"
            mount_path = "/shared"
          }
          volume_mount {
            name       = "seed"
            mount_path = "/seed"
          }
        }

        # One-time 0.16 -> v1 store copy. v1 cannot open a 0.16 store;
        # stalwart-migrate copies it into the new v1 file (ids, UIDs and
        # UIDVALIDITY preserved) and leaves the 0.16 file untouched. The
        # Deployment is Recreate, so the 0.16 pod is gone before this runs
        # (the tool also watches the source for 30s first). A failed run
        # exits non-zero and the pod retries; the copy resumes from the
        # state directory. Every question takes the tool's recommended
        # answer: `prepare --non-interactive` writes each unanswered one
        # as a commented table ("uncomment the table to accept the
        # recommended values") and the awk uncomments exactly those. The
        # settings this module manages are applied again by the applier
        # on the v1 schema after start.
        init_container {
          name  = "migrate-v1"
          image = var.migrate_image

          command = ["sh", "-eu", "-c", <<-EOT
            umask 077
            ROOT=/opt/stalwart-mail
            READY="$ROOT/.v1-ready"
            STATE="$ROOT/migrate-v1"
            OLD_DB="$ROOT/data/db.sqlite3"
            NEW_DB="$ROOT/data/v1/db.sqlite3"
            REDO="to migrate again, remove $READY, $ROOT/data/v1/ and $STATE/ and restart"
            if [ -f "$READY" ]; then
              # Fail closed instead of starting v1 on an empty or stale
              # store: v1 store gone, or the 0.16 store written after the
              # migration (the module was rolled back and 0.16 took mail).
              if [ -f "$OLD_DB" ] && [ ! -f "$NEW_DB" ]; then
                echo "[migrate-v1] FATAL: $READY is set but $NEW_DB is missing; $REDO" >&2
                exit 1
              fi
              if [ -f "$OLD_DB" ] && [ "$OLD_DB" -nt "$READY" ]; then
                echo "[migrate-v1] FATAL: the 0.16 store changed after the migration; $REDO" >&2
                exit 1
              fi
              echo "[migrate-v1] v1 store in use, nothing to do"
              exit 0
            fi
            if [ ! -f "$OLD_DB" ]; then
              echo "[migrate-v1] FATAL: $ROOT/.v016-bootstrapped is set but $OLD_DB is missing" >&2
              exit 1
            fi
            mkdir -p "$STATE" "$ROOT/data/v1"
            printf '{"@type":"Sqlite","path":"%s"}' "$OLD_DB" > "$STATE/source.json"

            # A final run that completed before the marker was written
            # (pod killed in between) refuses to run again; v1 has not
            # started yet, since it only starts after this container.
            if [ -f "$STATE/state.sqlite" ] && stalwart-migrate status --state "$STATE" 2>/dev/null | grep -Eq '^final_done +[0-9]'; then
              if [ ! -f "$STATE/final-report.txt" ] || [ "$OLD_DB" -nt "$STATE/final-report.txt" ]; then
                echo "[migrate-v1] FATAL: the final run completed but the 0.16 store changed after it; $REDO" >&2
                exit 1
              fi
              echo "[migrate-v1] final run already completed"
            else
              stalwart-migrate prepare --non-interactive --source "$STATE/source.json" --state "$STATE" || true
              awk '
                /^# Not answered yet:/ { open = 1; print; next }
                open && /^# / { sub(/^# /, ""); print; next }
                { open = 0; print }
              ' "$STATE/answers.toml" > "$STATE/answers.toml.new"
              mv "$STATE/answers.toml.new" "$STATE/answers.toml"
              stalwart-migrate prepare --non-interactive --source "$STATE/source.json" --state "$STATE"

              stalwart-migrate run --final --yes \
                --source "$STATE/source.json" --target /seed/config.json --state "$STATE"
            fi

            cat "$STATE/final-report.txt" || true
            touch "$READY"
            echo "[migrate-v1] done; report in $STATE/final-report.txt"
          EOT
          ]

          resources {
            requests = { cpu = "100m", memory = "128Mi" }
            limits   = { cpu = "1", memory = "1Gi" }
          }

          volume_mount {
            name       = "data"
            mount_path = "/opt/stalwart-mail"
            sub_path   = local.data_sub_path
          }
          volume_mount {
            name       = "seed"
            mount_path = "/seed"
            read_only  = true
          }
        }

        # Gated on OIDC: only meaningful when Stalwart validates Zitadel
        # tokens. alpine image matches the bootstrap init above (already
        # pulled); `apk add curl` brings ca-certificates for the HTTPS
        # issuer probe. Bounded ~5m (100 × 3s) then exits 0 regardless.
        dynamic "init_container" {
          for_each = local.oidc_set
          content {
            name  = "wait-zitadel"
            image = "alpine:3.24"

            security_context {
              run_as_user = 0
            }

            resources {
              requests = { cpu = "10m", memory = "16Mi" }
              limits   = { cpu = "100m", memory = "64Mi" }
            }

            env {
              name  = "ZITADEL_ISSUER"
              value = var.zitadel_issuer_url
            }

            command = ["sh", "-eu", "-c", <<-EOT
              apk add --no-cache curl >/dev/null
              URL="$ZITADEL_ISSUER/.well-known/openid-configuration"
              echo "[wait-zitadel] waiting up to ~5m for $URL"
              for i in $(seq 1 100); do
                if curl -sf -m 5 -o /dev/null "$URL"; then
                  echo "[wait-zitadel] Zitadel OIDC reachable — starting Stalwart"
                  exit 0
                fi
                sleep 3
              done
              echo "[wait-zitadel] still unreachable after ~5m — starting Stalwart anyway"
            EOT
            ]
          }
        }

        security_context {
          run_as_user = 1000
          fs_group    = 1000
        }

        # ── Sidecar: applier ────────────────────────────────────
        # Regular container (not init-as-sidecar — k8s 1.29 feature
        # the kubernetes TF provider's `~> 2.0` constraint here
        # doesn't expose). Runs concurrently with main; waits for
        # stalwart's :8080 to be ready, then runs `stalwart-cli
        # apply` with the pinned recovery-admin creds. The plan is
        # idempotent (destroy + create at the head, then upserts),
        # so re-running every pod restart is fine. Sleeps forever
        # afterwards to keep the container up — without that the
        # Pod's RestartPolicy=Always would treat the exit as a
        # crash loop.
        container {
          name  = "applier"
          image = var.image

          # CLI takes credentials via env: STALWART_URL +
          # STALWART_USER + STALWART_PASSWORD (or STALWART_TOKEN).
          # Recovery admin user/password lives in two keys of the
          # mounted secret — read directly here.
          #
          # HOME points at /tmp because stalwart-cli's schema cache
          # uses `dirs::cache_dir()` (= $HOME/.cache on Linux) and
          # the container has no $HOME for uid 1000 — without this
          # the CLI tries to mkdir `/.cache/stalwart-cli/...` and
          # dies with `Permission denied (os error 13)` before any
          # JMAP call goes out.
          env {
            name  = "HOME"
            value = "/tmp"
          }
          env {
            name  = "STALWART_URL"
            value = "http://127.0.0.1:8080"
          }
          env {
            name = "STALWART_USER"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.recovery_admin["enabled"].metadata[0].name
                key  = "username"
              }
            }
          }
          env {
            name = "STALWART_PASSWORD"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.recovery_admin["enabled"].metadata[0].name
                key  = "password"
              }
            }
          }
          env {
            name  = "PRIMARY_DOMAIN"
            value = var.primary_domain
          }
          env {
            name  = "WEBUI_CLIENT_ID"
            value = local.oidc_enabled ? local.webui_client_id : ""
          }
          env {
            name  = "INGEST_ROUTE_NAMES"
            value = join(" ", [for k, _ in var.ingest_forwards : "ingest-${k}"])
          }
          env {
            name  = "INGEST_RELOAD"
            value = length(var.ingest_forwards) > 0 ? "1" : ""
          }
          env {
            # One `<friendly-id>|<target email>|<base64 update-line>`
            # entry per mail alias, space-joined — the applier looks up
            # each target email's live MailingList id and, if found,
            # drops the matching `create` and appends the decoded
            # update line with the id spliced in. Base64 avoids any
            # need to escape the JSON payload for shell/space-splitting.
            name = "MAIL_ALIAS_ENTRIES"
            value = join(" ", [
              for slug, a in var.mail_aliases :
              "list-${slug}|${a.name}@${a.domain}|${base64encode(local.mail_alias_update_lines[slug])}"
            ])
          }

          command = ["bash", "-eu", "-c", <<-EOT
            for i in $(seq 1 180); do
              if curl -sf -o /dev/null http://127.0.0.1:8080/.well-known/openid-configuration; then
                break
              fi
              sleep 2
            done

            # Delete stale create-only objects before the plan tries to
            # recreate them (no destroy-by-filter in `apply` ndjson, so a
            # re-apply with an existing object would primary-key-violate)
            # — handled here by name → id lookup. Covers the `smarthost`
            # MtaRoute, every `ingest-*` ingest-forward MtaRoute (names in
            # INGEST_ROUTE_NAMES), and the combined `ingest-forwards`
            # DATA-stage Sieve script.
            for rname in smarthost $${INGEST_ROUTE_NAMES:-}; do
              RID=$(/shared/bin/stalwart-cli query MtaRoute 2>/dev/null \
                | awk -v n="$rname" '$2==n {print $1; exit}') || true
              if [ -n "$${RID:-}" ]; then
                echo "[applier] removing stale MtaRoute '$rname' (id $RID)"
                /shared/bin/stalwart-cli delete MtaRoute --ids "$RID" \
                  || echo "[applier] $rname delete returned non-zero — proceeding anyway (RECONCILE-ERROR)"
              fi
            done
            # The WebUI's OAuthClient, matched by client id (WEBUI_CLIENT_ID).
            if [ -n "$${WEBUI_CLIENT_ID:-}" ]; then
              OID=$(/shared/bin/stalwart-cli query OAuthClient 2>/dev/null \
                | awk -v n="$WEBUI_CLIENT_ID" '$2==n {print $1; exit}') || true
              if [ -n "$${OID:-}" ]; then
                echo "[applier] replacing OAuthClient '$WEBUI_CLIENT_ID' (id $OID)"
                /shared/bin/stalwart-cli delete OAuthClient --ids "$OID" \
                  || echo "[applier] OAuthClient delete returned non-zero — proceeding anyway (RECONCILE-ERROR)"
              fi
            fi
            SID=$(/shared/bin/stalwart-cli query SieveSystemScript 2>/dev/null \
              | awk '$2=="ingest-forwards" {print $1; exit}') || true
            if [ -n "$${SID:-}" ]; then
              echo "[applier] removing stale SieveSystemScript 'ingest-forwards' (id $SID)"
              /shared/bin/stalwart-cli delete SieveSystemScript --ids "$SID" \
                || echo "[applier] ingest-forwards delete returned non-zero — proceeding anyway (RECONCILE-ERROR)"
            fi

            # Domain idempotency. The plan declares
            # `create Domain dom-primary` with name=$PRIMARY_DOMAIN, but
            # Stalwart enforces uniqueness on Domain.name. On every
            # re-apply after the very first one, the create returns
            # `primaryKeyViolation` and the friendly id `dom-primary`
            # never resolves — which then cascades onto every plan
            # entry that references `#dom-primary`
            # (DkimSignature.dom-primary, SystemSettings.defaultDomainId).
            # Three ops fail loudly on every Stalwart pod start.
            #
            # Pre-step: query the existing Domain by name. If found,
            # rewrite the plan ndjson on the fly:
            #   - drop the `create Domain dom-primary` line entirely
            #   - replace every `#dom-primary` reference with the
            #     existing internal id
            # The remaining creates and updates resolve cleanly,
            # converging without the noisy 3-op failure.
            #
            # Plan file is mounted from a Secret (read-only); copy to
            # tmpfs first so sed -i can rewrite it.
            cp /seed/plan.ndjson /tmp/plan.ndjson

            # Domain idempotency (primary + every additional domain). Stalwart
            # enforces uniqueness on Domain.name, so on every re-apply after the
            # first, `create Domain` returns primaryKeyViolation and the friendly
            # id never resolves — cascading onto everything that references it
            # (DkimSignature.domainId, SystemSettings.defaultDomainId). For each
            # `create Domain` line, if a Domain with that name already exists,
            # drop the create and resolve its `#<friendly-id>` ref to the live id.
            /shared/bin/stalwart-cli query Domain 2>/dev/null \
              | awk 'NR>1 {print $1"\t"$2}' > /tmp/domains.tsv || true
            grep '"object":"Domain","value":' /tmp/plan.ndjson | while IFS= read -r line; do
              fid=$(printf '%s' "$line" | sed 's/.*"object":"Domain","value":{"\([^"]*\)":.*/\1/')
              name=$(printf '%s' "$line" | sed 's/.*"name":"\([^"]*\)".*/\1/')
              did=$(awk -F'\t' -v n="$name" '$2==n {print $1; exit}' /tmp/domains.tsv)
              if [ -n "$did" ]; then
                echo "[applier] Domain '$name' already exists as id '$did' — skip create '$fid' + resolve refs"
                sed -i "/\"object\":\"Domain\",\"value\":{\"$fid\"/d" /tmp/plan.ndjson
                sed -i "s/#$fid/$did/g" /tmp/plan.ndjson
              fi
            done

            # DKIM. Each module domain is signed with the module's key under
            # the module's selector, the one published in DNS. A domain
            # created with automatic DKIM management (the server default,
            # or created before the module set Manual) carries server-made
            # keys under rotation selectors (`v1-rsa-<date>` etc.) that
            # nothing publishes, so receivers fail those signatures. For
            # every planned DkimSignature on an existing domain: drop the
            # create when the module's selector is already there (the
            # server accepts duplicate selectors, and the key never
            # changes), then switch the domain to manual management. The
            # signatures under other selectors are deleted after the plan
            # apply, and only once the module's one exists, so a failed
            # create never leaves a domain unsigned. Brand-new domains (ref
            # still `#...`) are created with manual management and keep
            # their create.
            : > /tmp/dkim-cleanup
            if ! /shared/bin/stalwart-cli query DkimSignature --json --fields id,domainId,selector \
              > /tmp/dkim.ndjson 2>/dev/null; then
              echo "[applier] DkimSignature query failed — leaving existing domains' DKIM untouched this start (RECONCILE-ERROR)"
              sed -i '/"object":"DkimSignature","value":.*"domainId":"[^#]/d' /tmp/plan.ndjson
            fi
            grep '"object":"DkimSignature","value":' /tmp/plan.ndjson | while IFS= read -r line; do
              fid=$(printf '%s' "$line" | sed 's/.*"object":"DkimSignature","value":{"\([^"]*\)":.*/\1/')
              did=$(printf '%s' "$line" | sed 's/.*"domainId":"\([^"]*\)".*/\1/')
              sel=$(printf '%s' "$line" | sed 's/.*"selector":"\([^"]*\)".*/\1/')
              case "$did" in "#"*) continue ;; esac
              if grep -F "\"domainId\":\"$did\"" /tmp/dkim.ndjson | grep -qF "\"selector\":\"$sel\""; then
                echo "[applier] Domain id '$did' already has DKIM selector '$sel' — skip create '$fid'"
                sed -i "/\"object\":\"DkimSignature\",\"value\":{\"$fid\"/d" /tmp/plan.ndjson
              fi
              if printf '{"@type":"update","object":"Domain","id":"%s","value":{"dkimManagement":{"@type":"Manual"}}}' "$did" \
                | /shared/bin/stalwart-cli apply --stdin --quiet; then
                printf '%s %s\n' "$did" "$sel" >> /tmp/dkim-cleanup
              else
                echo "[applier] Domain id '$did': manual DKIM switch failed — keeping its other signatures (RECONCILE-ERROR)"
              fi
            done

            # AllowedIp idempotency: the address is the primary key, so a
            # re-apply's create would fail with primaryKeyViolation. Drop
            # creates for addresses that already exist.
            ALLOWED=$(/shared/bin/stalwart-cli query AllowedIp 2>/dev/null \
              | awk 'NR>1 {print $2}')
            grep '"object":"AllowedIp","value":' /tmp/plan.ndjson | while IFS= read -r line; do
              fid=$(printf '%s' "$line" | sed 's/.*"object":"AllowedIp","value":{"\([^"]*\)":.*/\1/')
              addr=$(printf '%s' "$line" | sed 's/.*"address":"\([^"]*\)".*/\1/')
              if printf '%s\n' "$ALLOWED" | grep -qxF "$addr"; then
                echo "[applier] AllowedIp '$addr' already exists — skip create '$fid'"
                sed -i "/\"object\":\"AllowedIp\",\"value\":{\"$fid\"/d" /tmp/plan.ndjson
              fi
            done

            # Directory idempotency — same rewrite as Domain. The plan no
            # longer destroys the OIDC Directory (so its id stays stable and
            # the running server's directory cache never dangles), so on
            # every re-apply `create Directory dir-zitadel` would
            # primaryKeyViolate and `#dir-zitadel` would never resolve,
            # cascading onto `update Authentication directoryId=#dir-zitadel`
            # and leaving auth pointed at nothing. Query the existing Oidc
            # Directory; if present, drop its create line and resolve every
            # `#dir-zitadel` ref to the live id so Authentication keeps
            # pointing at the same directory across restarts.
            echo "[applier] checking for existing Oidc Directory"
            DIR_ID=$(/shared/bin/stalwart-cli query Directory 2>/dev/null \
              | awk '$2=="Oidc" {print $1; exit}') || true
            if [ -n "$${DIR_ID:-}" ]; then
              echo "[applier] Oidc Directory already exists as id '$DIR_ID' — rewriting plan to skip its create + resolve refs"
              sed -i '/"@type":"create","object":"Directory","value":{"dir-zitadel"/d' /tmp/plan.ndjson
              sed -i "s/#dir-zitadel/$DIR_ID/g" /tmp/plan.ndjson
            fi

            # MailingList idempotency. Unlike Domain (static name/
            # description, safe to skip-and-resolve forever), an
            # alias's `recipients` is expected to change on a later
            # apply — so instead of just skipping the stale create,
            # drop it and append the pre-rendered update line (see
            # `mail_alias_update_lines`) with the live id spliced in,
            # so recipient changes actually converge.
            for entry in $${MAIL_ALIAS_ENTRIES:-}; do
              fid="$${entry%%|*}"
              rest="$${entry#*|}"
              email="$${rest%%|*}"
              b64="$${rest#*|}"
              lid=$(/shared/bin/stalwart-cli query MailingList 2>/dev/null \
                | awk -v e="$email" '$2==e {print $1; exit}') || true
              if [ -n "$${lid:-}" ]; then
                echo "[applier] MailingList '$email' already exists as id '$lid' — replacing create '$fid' with an update"
                sed -i "/\"object\":\"MailingList\",\"value\":{\"$fid\"/d" /tmp/plan.ndjson
                # The rendered plan has no trailing newline (join("\n")) —
                # without this the appended line glues onto the last one and
                # the whole plan fails to parse ("trailing characters").
                [ -n "$(tail -c 1 /tmp/plan.ndjson)" ] && printf '\n' >> /tmp/plan.ndjson
                printf '%s' "$b64" | base64 -d | sed "s/__MAIL_ALIAS_ID__/$lid/" >> /tmp/plan.ndjson
              fi
            done

            # `--continue-on-error` so a JMAP filter rejection on
            # one destroy doesn't block the rest of the plan.
            # Updates are idempotent; creates may fail with
            # `alreadyExists` on a re-apply with no preceding destroy
            # — that's fine, the converged state is still right.
            if /shared/bin/stalwart-cli apply --file /tmp/plan.ndjson --continue-on-error; then
              echo "[applier] plan applied OK"
            else
              echo "[applier] RECONCILE-ERROR apply finished with errors — see above; main server stays up"
            fi

            # DKIM cleanup (see the DKIM pre-step): on each domain switched
            # to manual management, delete the signatures under other
            # selectors once the module's selector exists.
            if [ -s /tmp/dkim-cleanup ] && ! /shared/bin/stalwart-cli query DkimSignature --json \
              --fields id,domainId,selector > /tmp/dkim.ndjson 2>/dev/null; then
              echo "[applier] DkimSignature query failed — keeping signatures under other selectors this start (RECONCILE-ERROR)"
            elif [ -s /tmp/dkim-cleanup ]; then
              while read -r did sel; do
                grep -F "\"domainId\":\"$did\"" /tmp/dkim.ndjson > /tmp/dkim-domain.ndjson || true
                if ! grep -qF "\"selector\":\"$sel\"" /tmp/dkim-domain.ndjson; then
                  echo "[applier] Domain id '$did' has no DKIM selector '$sel' — keeping its other signatures (RECONCILE-ERROR)"
                  continue
                fi
                grep -vF "\"selector\":\"$sel\"" /tmp/dkim-domain.ndjson | while IFS= read -r sig; do
                  sid=$(printf '%s' "$sig" | sed 's/.*"id":"\([^"]*\)".*/\1/')
                  ssel=$(printf '%s' "$sig" | sed 's/.*"selector":"\([^"]*\)".*/\1/')
                  echo "[applier] Domain id '$did': removing DKIM signature under unpublished selector '$ssel' (id $sid)"
                  /shared/bin/stalwart-cli delete DkimSignature --ids "$sid" \
                    || echo "[applier] DkimSignature $sid delete returned non-zero (RECONCILE-ERROR)"
                done
              done < /tmp/dkim-cleanup
            fi

            # The webadmin (Application) is (re)created by the plan AFTER the
            # HTTP listener has already booted, so the listener never mounts it
            # on its own and every /admin + /account request 404s until an
            # explicit re-mount. `ReloadSettings` does NOT cover applications;
            # `UpdateApps` does. Trigger it after each apply so the WebUI is
            # always served at its urlPrefix.
            echo "[applier] mounting web applications on the live HTTP listener (UpdateApps)"
            /shared/bin/stalwart-cli create Action --json '{"@type":"UpdateApps"}' \
              || echo "[applier] UpdateApps returned non-zero — proceeding anyway (RECONCILE-ERROR)"

            # Settings-class objects (MtaStageData.script) are cached by
            # the running server at startup; the applier mutates them in
            # the DB AFTER the server is up, so the DATA-stage ingest
            # script binding stays inert until a reload. Trigger one when
            # ingest forwards are configured (same start-time-cache class
            # the OIDC Directory idempotency works around). Data objects
            # (Domains, MtaRoutes, accounts) take effect without it, so
            # the reload is skipped when there are no forwards.
            if [ -n "$${INGEST_RELOAD:-}" ]; then
              echo "[applier] reloading settings (ingest DATA-stage script binding)"
              /shared/bin/stalwart-cli create Action --json '{"@type":"ReloadSettings"}' \
                || echo "[applier] ReloadSettings returned non-zero — proceeding anyway (RECONCILE-ERROR)"
            fi

            sleep infinity
          EOT
          ]

          resources {
            requests = { cpu = "10m", memory = "32Mi" }
            limits   = { cpu = "200m", memory = "128Mi" }
          }

          volume_mount {
            name       = "shared"
            mount_path = "/shared"
            read_only  = true
          }
          volume_mount {
            name       = "seed"
            mount_path = "/seed"
            read_only  = true
          }
          volume_mount {
            name       = "recovery-admin"
            mount_path = "/etc/recovery"
            read_only  = true
          }
        }

        # ── Main container ──────────────────────────────────────
        container {
          name  = "stalwart"
          image = var.image

          # Pod-level securityContext sets uid 1000; the auto-bootstrapped
          # listeners include :25 / :465 / :993 / :995 / :443 (all under
          # 1024) which can't be bound by uid 1000 without a capability.
          # Granting NET_BIND_SERVICE keeps the rest of the security
          # posture (non-root user, no privilege escalation) while
          # letting the listeners come up.
          security_context {
            allow_privilege_escalation = false
            capabilities {
              add  = ["NET_BIND_SERVICE"]
              drop = ["ALL"]
            }
          }

          env {
            name  = "CONFIG_PATH"
            value = "/opt/stalwart-mail/etc/config.json"
          }

          # Adds the permissions that new versions introduce to the default
          # roles at start; roles created by an older version lack them.
          # Upstream suggests one restart with it; it stays on so the next
          # upgrade is covered too. The cost: a permission removed from a
          # default role comes back on restart. To take one away for good,
          # list it in the role's `disabledPermissions`.
          env {
            name  = "STALWART_UPDATE_ROLE_PERMISSIONS"
            value = "true"
          }

          # Recovery admin: pinned via env so the bootstrap-mode
          # one-time random password is replaced with our known one.
          # Same env keeps working in normal mode → fallback admin.
          env {
            name = "STALWART_RECOVERY_ADMIN"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.recovery_admin["enabled"].metadata[0].name
                key  = "recovery_admin_env"
              }
            }
          }

          resources {
            requests = {
              cpu    = var.cpu_request
              memory = var.memory_request
            }
            limits = {
              cpu    = var.cpu_limit
              memory = var.memory_limit
            }
          }

          volume_mount {
            name       = "data"
            mount_path = "/opt/stalwart-mail"
            sub_path   = local.data_sub_path
          }
          volume_mount {
            name       = "shared"
            mount_path = "/shared"
            read_only  = true
          }

          startup_probe {
            tcp_socket {
              port = local.http_target
            }
            period_seconds    = 5
            failure_threshold = 60
          }

          liveness_probe {
            tcp_socket {
              port = local.http_target
            }
            period_seconds    = 30
            failure_threshold = 3
          }

          readiness_probe {
            tcp_socket {
              port = local.http_target
            }
            period_seconds    = 10
            failure_threshold = 3
          }
        }

        volume {
          name = "data"
          persistent_volume_claim {
            claim_name = local.csi_storage ? kubernetes_persistent_volume_claim_v1.stalwart_data["enabled"].metadata[0].name : kubernetes_persistent_volume_claim_v1.stalwart["enabled"].metadata[0].name
          }
        }

        dynamic "volume" {
          for_each = local.seed ? [1] : []
          # The old volume (kept while seeding), through its claim: Pod
          # Security `baseline` forbids hostPath volumes in a pod spec.
          content {
            name = "old-data"
            persistent_volume_claim {
              claim_name = kubernetes_persistent_volume_claim_v1.stalwart["enabled"].metadata[0].name
              read_only  = true
            }
          }
        }

        volume {
          name = "shared"
          empty_dir {}
        }

        volume {
          name = "seed"
          secret {
            secret_name = kubernetes_secret_v1.stalwart_seed["enabled"].metadata[0].name
          }
        }

        volume {
          name = "recovery-admin"
          secret {
            secret_name = kubernetes_secret_v1.recovery_admin["enabled"].metadata[0].name
          }
        }
      }
    }
  }
}
