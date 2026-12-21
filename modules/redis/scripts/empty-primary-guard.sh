# Sentinel mode: appended to the chart's start-node.sh through
# `replica.preExecCmds`, right before `exec valkey-server "${ARGS[@]}"`.
#
# The data volume is an emptyDir with AOF and RDB off, so a Valkey that just
# started holds nothing. If Sentinel still lists this node as the primary
# (the container crashed, or the chart's preStop failover ran out of time),
# the chart starts it as the primary and the replicas full-sync from an empty
# dataset; a rolling update wiped the whole cache that way. Instead, ask
# Sentinel to promote a replica and start as its replica.
#
# The lookup and the FAILOVER go to one peer Sentinel (by its pod name, not
# the Service), so both act on the same view of who the primary is.
# - No peer Sentinel answers, or it has nothing to promote (NOGOODSLAVE):
#   start as the primary, as the chart would.
# - Any other unclear outcome (no answer to the lookup or the FAILOVER, no
#   other primary 60 s after it): exit, so the container restarts into a
#   fresh decision instead of serving an empty primary.
# Known gap: Sentinel may promote a replica whose initial sync has not
# finished (it doesn't check), which only matters if the primary fails within
# seconds of a replica restart. Plain-text Sentinel only: the module doesn't
# enable TLS.
if [[ "$VALKEY_REPLICATION_MODE" == "primary" && "$valkeyRetVal" -eq 0 ]]; then
  guard_self="$(get_full_hostname "$HOSTNAME")"
  guard_host=""
  for guard_i in $(seq 0 15); do
    guard_peer="$(get_full_hostname "${HOSTNAME%-*}-$guard_i")"
    [[ "$guard_peer" == "$guard_self" ]] && continue
    getent hosts "$guard_peer" >/dev/null || continue
    guard_port="$(get_port "${HOSTNAME%-*}-$guard_i" "SENTINEL")"
    if [[ "$(REDISCLI_AUTH="$VALKEY_PASSWORD" timeout 3 valkey-cli -h "$guard_peer" -p "$guard_port" ping 2>/dev/null)" == PONG ]]; then
      guard_host="$guard_peer"
      break
    fi
  done
  # valkey-cli exits 0 on error replies too, hence the shape check.
  guard_sentinel() { REDISCLI_AUTH="$VALKEY_PASSWORD" timeout 5 valkey-cli -h "$guard_host" -p "$guard_port" sentinel "$@" 2>/dev/null; }
  guard_lookup() {
    guard_now=($(guard_sentinel get-primary-addr-by-name myprimary))
    [[ ${#guard_now[@]} -eq 2 && "${guard_now[1]}" =~ ^[0-9]+$ ]]
  }
  if [[ -z "$guard_host" ]]; then
    info "empty-primary guard: no peer Sentinel answers, starting as primary"
  elif ! guard_lookup; then
    error "empty-primary guard: Sentinel $guard_host gave no primary address; restarting"
    exit 1
  elif [[ "${guard_now[0]}" != "$guard_self" ]]; then
    info "empty-primary guard: Sentinel $guard_host names ${guard_now[0]} as primary, starting as its replica"
    ARGS+=("--replicaof" "${guard_now[0]}" "${guard_now[1]}")
  else
    guard_reply="$(guard_sentinel failover myprimary)"
    info "empty-primary guard: Sentinel $guard_host still lists this node as primary; SENTINEL FAILOVER -> ${guard_reply:-no answer}"
    if [[ "$guard_reply" == *NOGOODSLAVE* ]]; then
      info "empty-primary guard: nothing to promote, starting as primary"
    elif [[ "$guard_reply" == OK || "$guard_reply" == *INPROG* ]]; then
      guard_deadline=$((SECONDS + 60))
      while ((SECONDS < guard_deadline)); do
        if guard_lookup && [[ "${guard_now[0]}" != "$guard_self" ]]; then
          info "empty-primary guard: new primary ${guard_now[0]}:${guard_now[1]}, starting as its replica"
          ARGS+=("--replicaof" "${guard_now[0]}" "${guard_now[1]}")
          break
        fi
        sleep 1
      done
      if [[ " ${ARGS[*]} " != *" --replicaof "* ]]; then
        error "empty-primary guard: no other primary 60 s after the failover; restarting"
        exit 1
      fi
    else
      error "empty-primary guard: unexpected FAILOVER reply; restarting"
      exit 1
    fi
  fi
fi
