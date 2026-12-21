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
# The guard asks every peer Sentinel by pod name (not one Service
# connection), so one stale or freshly restarted Sentinel can't decide alone:
# - any peer names another primary: start as its replica;
# - all name this node: FAILOVER through the first peer that accepts it, then
#   wait up to 60 s for another primary;
# - no peer Sentinel answers, or every peer answers NOGOODSLAVE (nothing to
#   promote): start as the primary, as the chart would;
# - anything else unclear: exit, so the container restarts into a fresh
#   decision instead of serving an empty primary.
# Known gap: Sentinel may promote a replica whose initial sync has not
# finished (it doesn't check), which only matters if the primary fails within
# seconds of a replica restart. Plain-text Sentinel only: the module doesn't
# enable TLS.
if [[ "$VALKEY_REPLICATION_MODE" == "primary" && "$valkeyRetVal" -eq 0 ]]; then
  guard_self="$(get_full_hostname "$HOSTNAME")"
  guard_sentinel() { REDISCLI_AUTH="$VALKEY_PASSWORD" timeout 5 valkey-cli -h "$1" -p "$2" sentinel "${@:3}" 2>/dev/null; }
  # Sets guard_other to "host port" when some peer names a primary other
  # than this node; returns 1 when no peer gives a well-formed address
  # (valkey-cli exits 0 on error replies, hence the shape check).
  # A named primary counts only if it answers `role` as master itself, so a
  # Sentinel still naming an earlier, now dead primary is skipped.
  guard_is_primary() { [[ "$(REDISCLI_AUTH="$VALKEY_PASSWORD" timeout 3 valkey-cli -h "$1" -p "$2" role 2>/dev/null | head -1)" == master ]]; }
  guard_ask_peers() {
    local peer addr seen=1 list=("$@")
    ((${#list[@]})) || list=("${guard_peers[@]}")
    guard_other=""
    for peer in "${list[@]}"; do
      addr=($(guard_sentinel ${peer} get-primary-addr-by-name myprimary))
      [[ ${#addr[@]} -eq 2 && "${addr[1]}" =~ ^[0-9]+$ ]] || continue
      seen=0
      if [[ "${addr[0]}" != "$guard_self" ]] && guard_is_primary "${addr[0]}" "${addr[1]}"; then
        guard_other="${addr[0]} ${addr[1]}"
        return 0
      fi
    done
    return $seen
  }
  guard_peers=()
  for guard_i in $(seq 0 15); do
    guard_name="${HOSTNAME%-*}-$guard_i"
    guard_host="$(get_full_hostname "$guard_name")"
    [[ "$guard_host" == "$guard_self" ]] && continue
    timeout 3 getent hosts "$guard_host" >/dev/null || continue
    guard_port="$(get_port "$guard_name" "SENTINEL")"
    [[ "$(REDISCLI_AUTH="$VALKEY_PASSWORD" timeout 3 valkey-cli -h "$guard_host" -p "$guard_port" ping 2>/dev/null)" == PONG ]] &&
      guard_peers+=("$guard_host $guard_port")
  done
  if [[ ${#guard_peers[@]} -eq 0 ]]; then
    info "empty-primary guard: no peer Sentinel answers, starting as primary"
  elif ! guard_ask_peers; then
    error "empty-primary guard: no peer Sentinel gave a primary address; restarting"
    exit 1
  elif [[ -n "$guard_other" ]]; then
    info "empty-primary guard: a peer Sentinel names ${guard_other% *} as primary, starting as its replica"
    ARGS+=("--replicaof" ${guard_other})
  else
    guard_accepted=1 guard_nogood=0
    for guard_peer in "${guard_peers[@]}"; do
      # Re-ask this peer right before: it may have learned of a new primary.
      if guard_ask_peers "$guard_peer" && [[ -n "$guard_other" ]]; then
        break
      fi
      guard_reply="$(guard_sentinel ${guard_peer} failover myprimary)"
      info "empty-primary guard: every peer Sentinel lists this node as primary; FAILOVER via ${guard_peer% *} -> ${guard_reply:-no answer}"
      if [[ "$guard_reply" == OK || "$guard_reply" == *INPROG* ]]; then
        guard_accepted=0
        break
      fi
      [[ "$guard_reply" == *NOGOODSLAVE* ]] && guard_nogood=$((guard_nogood + 1))
    done
    if [[ -n "$guard_other" ]]; then
      info "empty-primary guard: ${guard_peer% *} now names ${guard_other% *} as primary, starting as its replica"
      ARGS+=("--replicaof" ${guard_other})
    elif ((guard_accepted == 0)); then
      guard_deadline=$((SECONDS + 60))
      while ((SECONDS < guard_deadline)); do
        if guard_ask_peers && [[ -n "$guard_other" ]]; then
          info "empty-primary guard: new primary ${guard_other% *}, starting as its replica"
          ARGS+=("--replicaof" ${guard_other})
          break
        fi
        sleep 1
      done
      if [[ " ${ARGS[*]} " != *" --replicaof "* ]]; then
        error "empty-primary guard: no other primary 60 s after the failover; restarting"
        exit 1
      fi
    elif ((guard_nogood == ${#guard_peers[@]})); then
      info "empty-primary guard: no peer Sentinel has a replica to promote, starting as primary"
    else
      error "empty-primary guard: no peer Sentinel accepted the failover; restarting"
      exit 1
    fi
  fi
fi
