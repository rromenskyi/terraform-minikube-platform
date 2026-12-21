# Sentinel mode: appended to the chart's start-node.sh through
# `replica.preExecCmds`, right before `exec valkey-server "${ARGS[@]}"`.
#
# The data volume is an emptyDir with AOF and RDB off, so a Valkey that just
# started holds nothing. If Sentinel still lists this node as the primary
# (the container crashed, or the chart's preStop failover ran out of time),
# the chart starts it as the primary and the replicas full-sync from an empty
# dataset; a rolling update wiped the whole cache that way. Instead, ask
# Sentinel to promote a replica and start as its replica. NOGOODREPLICA (no
# replica to promote, e.g. the replicas are down too) keeps the chart's
# behaviour. Plain-text Sentinel only: the module doesn't enable TLS.
if [[ "$VALKEY_REPLICATION_MODE" == "primary" && "$valkeyRetVal" -eq 0 ]]; then
  guard_sentinel() { REDISCLI_AUTH="$VALKEY_PASSWORD" timeout 10 valkey-cli -h "$VALKEY_SERVICE" -p "$SENTINEL_SERVICE_PORT" sentinel "$@"; }
  guard_reply="$(guard_sentinel failover myprimary 2>&1)"
  info "empty-primary guard: Sentinel still lists this node as primary; SENTINEL FAILOVER -> $guard_reply"
  if [[ "$guard_reply" != *NOGOODREPLICA* ]]; then
    for _ in $(seq 1 60); do
      guard_primary=($(guard_sentinel get-primary-addr-by-name myprimary 2>/dev/null))
      if [[ -n "${guard_primary[0]}" && "${guard_primary[0]}" != "$(get_full_hostname "$HOSTNAME")" ]]; then
        info "empty-primary guard: new primary ${guard_primary[0]}:${guard_primary[1]}, starting as its replica"
        ARGS+=("--replicaof" "${guard_primary[0]}" "${guard_primary[1]}")
        break
      fi
      sleep 1
    done
  fi
fi
