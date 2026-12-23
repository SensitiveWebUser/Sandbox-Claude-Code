# shellcheck shell=bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# lib/docker.sh: assemble the hardened `docker run` and start it. Settings come
# from the dispatcher.
# shellcheck disable=SC2154,SC2034,SC2119,SC2120

# Common hardened args into ARGS. $1 = firewall|open.
scc_base_args() {
  scc_guard_not_root
  ARGS=(
    --rm --init
    --hostname scc
    --label dev.scc=run
    --security-opt no-new-privileges:true
    --cap-drop ALL
    --cap-add CHOWN --cap-add DAC_OVERRIDE --cap-add FOWNER
    --cap-add SETUID --cap-add SETGID --cap-add KILL
    --pids-limit "$PIDS_LIMIT"
    --shm-size 1g   # Chromium crashes with Docker's 64 MB default
    -e "HOST_UID=$(id -u)" -e "HOST_GID=$(id -g)"
    -e TERM -e COLORTERM
    -v "$VOLUME:/home/node"
    -v "$(scc_login_volume):/home/node/.claude"
    -v "$SCC_CLAUDE_VOLUME:/opt/claude:ro"
  )
  # A terminal only when both ends are one, so `scc -p ... > file` stays clean.
  if [[ -t 0 && -t 1 ]]; then ARGS+=(-it); else ARGS+=(-i); fi
  if [[ "$1" == firewall ]]; then
    ARGS+=(-e SCC_FIREWALL=1 -e "FIREWALL_EXTRA_DOMAINS=$EXTRA_DOMAINS"
           --cap-add NET_ADMIN --cap-add NET_RAW)
  fi
  if [[ "${SCC_HARDENED:-0}" == 1 ]]; then
    ARGS+=(--read-only
           --tmpfs "/tmp:rw,nosuid,nodev,noexec"
           --tmpfs "/var/tmp:rw,nosuid,nodev"
           --tmpfs "/run:rw,nosuid,nodev")
  fi
  if [[ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}" ]]; then ARGS+=(-e CLAUDE_CODE_OAUTH_TOKEN); fi
  if [[ "${SCC_ALLOW_ROOT:-0}" == 1 ]]; then ARGS+=(-e SCC_ALLOW_ROOT=1); fi
  scc_extra_docker_args "$1"
}

# The user's own docker_args. $1 = firewall|open.
scc_extra_docker_args() {
  [[ -n "$EXTRA_DOCKER_ARGS" ]] || return 0
  # shellcheck disable=SC2206  # word splitting is the point
  local extra=($EXTRA_DOCKER_ARGS)
  # With host networking the firewall script would rewrite the host's iptables.
  if [[ "$1" == firewall && " ${extra[*]} " =~ \ --net(work)?[=\ ](name=)?host[\ ,] ]]; then
    scc_die "docker_args uses host networking, and the firewall would change this machine's own rules. Remove it, or use firewall=off."
  fi
  ARGS+=(${extra[@]+"${extra[@]}"})
}

# Share only the current directory, at the same path as on the host.
scc_workspace_args() {
  ARGS+=(-v "$PWD:$PWD" -w "$PWD" -e "SCC_PROJECT=$PWD")
  if [[ -f "$HOME/.gitconfig" ]]; then
    ARGS+=(-v "$HOME/.gitconfig:/home/node/.gitconfig:ro")
  fi
  SCC_GIT_CONFIG=()
  scc_ssh_agent_args
  scc_github_args
  scc_git_config_args
  scc_clipboard_args
  scc_screenshots_args
}

# Remember where scc ran, so uninstall can find the .scc/ folders.
scc_remember_project() {
  local list="$SCC_STATE_DIR/projects"
  [[ "$PWD" != *$'\n'* ]] || return 0
  mkdir -p "$SCC_STATE_DIR"
  grep -qxF -- "$PWD" "$list" 2>/dev/null || printf '%s\n' "$PWD" >> "$list"
}

# Replace this process with `docker run`. Herdr recognises agents by process
# name, so inside one of its panes docker runs under the name "claude". Not for
# snap, whose launcher needs its real name.
scc_exec_docker() {
  if [[ -n "${HERDR_PANE_ID:-}" && "$(command -v docker)" != /snap/* ]]; then
    exec -a claude docker run "$@"
  fi
  exec docker run "$@"
}

# Everything that must exist before a container can start.
scc_prepare() {
  scc_prepare_image
  scc_ensure_volumes
  scc_ensure_claude
}

# scc_run_in_workspace <on|off firewall default> <command...>
scc_run_in_workspace() {
  local mode; mode="$(scc_firewall_mode "$1")"; shift
  scc_guard_workdir
  scc_prepare
  # Only when the user can see it, not with the output going to a file.
  if [[ "$1" == claude && -t 0 && -t 1 && -z "${CLAUDE_CODE_OAUTH_TOKEN:-}" ]] \
    && scc_marked "new-$(scc_login_volume)"; then
    scc_info "first run, so let's sign in"
    if ! scc_login; then
      scc_unmark "new-$(scc_login_volume)"
      scc_warn "sign-in did not finish, you can retry any time with: scc login"
    fi
  fi
  scc_base_args "$mode"
  scc_workspace_args
  scc_remember_project
  scc_exec_docker "${ARGS[@]}" "$IMAGE" "$@"
}

# Host networking lets the browser reach Claude's localhost sign-in callback.
scc_login() {
  scc_base_args open
  docker run "${ARGS[@]}" --network host "$IMAGE" claude auth login "$@" || return 1
  scc_unmark "new-$(scc_login_volume)"
}
