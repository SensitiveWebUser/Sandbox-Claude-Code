# shellcheck shell=bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# lib/volumes.sh: the three volumes and the Claude Code install.
#   scc-claude  the CLI itself, shared by all profiles, read-only in normal runs
#   scc-login   login, settings and chats (per profile)
#   scc-home    whatever the agent installs, plus caches (per profile)
# VOLUME (the home volume) and IMAGE come from the dispatcher.
# shellcheck disable=SC2154,SC2034

SCC_CLAUDE_VOLUME=scc-claude

# The login volume that belongs to a home volume, by default the current one.
scc_login_volume() {
  local home="${1:-$VOLUME}"
  case "$home" in
    scc-home|scc-home-*) printf 'scc-login%s' "${home#scc-home}" ;;
    *)                   printf '%s-login' "$home" ;;
  esac
}

# The volume's scc label (empty for scc 1.x volumes), or failure if it is missing.
scc_volume_kind() {
  docker volume inspect --format '{{index .Labels "dev.scc"}}' "$1" 2>/dev/null
}

# scc_ensure_volume <name> <kind>: create it, labelled, unless it is there.
scc_ensure_volume() {
  scc_volume_kind "$1" >/dev/null || docker volume create --label "dev.scc=$2" "$1" >/dev/null
}

# A maintenance container: no project, no network unless asked, not the agent.
# Usage: scc_helper_run <script> <docker args...>
scc_helper_run() {
  local script="$1"; shift
  docker run --rm --init --label dev.scc=helper --security-opt no-new-privileges:true \
    --cap-drop ALL --pids-limit "$PIDS_LIMIT" -w /tmp "$@" \
    --entrypoint "/usr/local/lib/scc/$script" "$IMAGE"
}

# Helper that must change files owned by the host user.
scc_helper_root() {
  local script="$1"; shift
  scc_helper_run "$script" --user 0 --network none \
    --cap-add CHOWN --cap-add DAC_OVERRIDE --cap-add FOWNER "$@"
}

# Move a 1.x login out of a home volume. Safe to repeat: newer files win.
scc_migrate_v1() {  # $1=home volume
  local login; login="$(scc_login_volume "$1")"
  [[ -z "$(docker ps -q --filter "volume=$1")" ]] \
    || scc_die "scc needs to move your 1.x data once. Close your other scc sessions, then try again."
  scc_info "moving any login and chats from scc 1.x out of $1"
  scc_ensure_volume "$login" login || scc_die "could not create the volume $login"
  scc_helper_root migrate-v1.sh -v "$1:/mnt/home" -v "$login:/mnt/login" \
    || scc_die "the move failed. Your data is still in the '$1' volume, nothing was lost."
  scc_mark "migrated-$1"
}

# A new, empty login volume is marked until someone was asked to sign in.
scc_ensure_volumes() {
  local login kind has_login=1
  login="$(scc_login_volume)"
  scc_volume_kind "$login" >/dev/null || has_login=0
  if ! kind="$(scc_volume_kind "$VOLUME")"; then
    scc_ensure_volume "$VOLUME" home
  # A marker without a login volume is from another Docker context.
  elif [[ "$kind" != home ]] && { [[ "$has_login" == 0 ]] || ! scc_marked "migrated-$VOLUME"; }; then
    scc_migrate_v1 "$VOLUME"
    has_login=1
  fi
  if [[ "$has_login" == 0 ]]; then
    scc_mark "new-$login"
    scc_ensure_volume "$login" login
  fi
}

# The part of docker_args a download may need, into NETWORK_ARGS. Only this part,
# because the update container must not get the user's mounts or secrets.
scc_network_args() {
  local i=0 word next
  scc_split "$EXTRA_DOCKER_ARGS"
  NETWORK_ARGS=()
  while [[ $i -lt ${#SCC_WORDS[@]} ]]; do
    word="${SCC_WORDS[$i]}" next="${SCC_WORDS[$((i + 1))]:-}"
    case "$word" in
      --dns=*|--dns-search=*|--dns-option=*|--network=*|--net=*|--add-host=*) NETWORK_ARGS+=("$word") ;;
      --dns|--dns-search|--dns-option|--network|--net|--add-host) NETWORK_ARGS+=("$word" "$next"); i=$((i + 1)) ;;
      --env=*) scc_is_proxy_var "${word#*=}" && NETWORK_ARGS+=("$word") ;;
      -e|--env) scc_is_proxy_var "$next" && NETWORK_ARGS+=(-e "$next"); i=$((i + 1)) ;;
    esac
    i=$((i + 1))
  done
}

scc_is_proxy_var() { [[ "${1%%=*}" =~ ^(https?|no|all|HTTPS?|NO|ALL)_(proxy|PROXY)$ ]]; }

# Runs as the image's own user with no capabilities. Echoes "<old> <new>".
scc_claude_update() {
  local prune=0
  [[ -n "$(docker ps -q --filter label=dev.scc=run)" ]] || prune=1
  scc_network_args
  scc_helper_run update-claude.sh --user node -e "SCC_PRUNE=$prune" "$@" \
    ${NETWORK_ARGS[@]+"${NETWORK_ARGS[@]}"} \
    -v "$SCC_CLAUDE_VOLUME:/opt/claude"
}

# Install Claude Code if that has not finished yet. Otherwise check for a new
# version once a day in the background, for the next session to use.
scc_ensure_claude() {
  local new=0
  scc_volume_kind "$SCC_CLAUDE_VOLUME" >/dev/null || new=1
  # The volume alone proves nothing: it exists from the moment the first download
  # starts. The marker is set when an install or check has finished.
  if [[ "$new" == 0 ]] && scc_marked claude-checked; then
    if [[ -z "$(find "$SCC_STATE_DIR/claude-checked" -mmin -1440)" ]]; then
      scc_mark claude-checked
      scc_claude_update --detach >/dev/null 2>&1 || true
    fi
    return 0
  fi

  # From another Docker, or from before the volume was deleted. Left in place it
  # would make an interrupted download look finished.
  scc_unmark claude-checked
  scc_info "installing Claude Code with Anthropic's installer (once, about 330 MB)"
  scc_ensure_volume "$SCC_CLAUDE_VOLUME" claude
  # If another scc is already installing, this waits for its lock.
  if scc_claude_update >/dev/null; then
    scc_mark claude-checked
  elif [[ "$new" == 0 ]]; then
    # Perhaps installed but offline. The entrypoint says so if it is missing.
    scc_warn "could not check Claude Code, trying the installed version"
  else
    docker volume rm "$SCC_CLAUDE_VOLUME" >/dev/null 2>&1 || true
    scc_die "could not install Claude Code. Check your connection and try again."
  fi
}
