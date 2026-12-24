# shellcheck shell=bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# lib/commands/doctor.sh: check the setup and say how to fix what is wrong.
# shellcheck disable=SC2154,SC2153

scc_ok()  { printf '  ok    %s\n' "$*"; }
scc_bad() { printf '  %s   %s\n' "$(scc_styled "$SCC_C_RED" FIX)" "$*"; SCC_DOCTOR_BAD=1; }

# A throwaway session container without the project. Usage: <mode> <command...>
scc_doctor_run() {
  local mode="$1"; shift
  scc_base_args "$mode"
  docker run "${ARGS[@]}" "$IMAGE" "$@" < /dev/null 2>&1
}

scc_doctor_docker() {
  local out
  if ! scc_has docker; then
    scc_bad "Docker is not installed: https://docs.docker.com/engine/install/"; return 1
  # Without --format, which exits 0 in older versions when Docker is stopped.
  elif ! out="$(docker info 2>&1)"; then
    case "$out" in
      *"permission denied"*) scc_bad "no permission to use Docker: sudo usermod -aG docker \$USER, then log out and in" ;;
      *) scc_bad "Docker is not running: sudo systemctl start docker" ;;
    esac
    return 1
  fi
  scc_ok "Docker $(docker info --format '{{.ServerVersion}}')"
}

scc_doctor_install() {
  local kind; kind="$(scc_image_kind "$IMAGE" || true)"
  if [[ "$kind" != image && "$kind" != extra ]] \
    || ! scc_volume_kind "$SCC_CLAUDE_VOLUME" >/dev/null; then
    scc_bad "the image or Claude Code is not installed yet: scc update"; return 1
  fi
  scc_ok "image $IMAGE"
  [[ -z "$(scc_packages)" ]] || scc_ok "extra packages: $(scc_packages | tr '\n' ' ')"
}

scc_doctor_sessions() {
  local out
  if out="$(scc_doctor_run open claude --version)"; then scc_ok "Claude Code ${out%% *}"
  else scc_bad "Claude Code does not start: scc update"; fi

  if [[ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}" ]]; then scc_ok "signed in with CLAUDE_CODE_OAUTH_TOKEN"
  elif scc_doctor_run open claude auth status >/dev/null; then scc_ok "signed in"
  else scc_bad "not signed in: scc login"; fi

  if out="$(scc_doctor_run firewall true)"; then scc_ok "the firewall blocks unknown hosts"
  else scc_bad "the firewall does not start, so 'scc yolo' will not run: $(tail -n1 <<< "$out")"; fi
}

scc_doctor_integrations() {
  if scc_enabled ssh_agent; then
    if ssh-add -l >/dev/null 2>&1; then scc_ok "SSH agent has keys"
    else scc_bad "git signing and push is on, but the SSH agent has no keys: ssh-add"; fi
  fi
  if scc_enabled github; then
    if gh auth token >/dev/null 2>&1; then scc_ok "gh is signed in"
    else scc_bad "GitHub login is on, but gh is not signed in: gh auth login"; fi
  fi
}

scc_doctor_profile() {  # $1=home volume
  local name="${1#scc-home}" mark=" "
  name="${name#-}"
  [[ "$1" != "$VOLUME" ]] || mark="*"
  echo "  $mark ${name:-default}"
}

cmd_doctor() {
  SCC_DOCTOR_BAD=0
  scc_heading "scc $SCC_VERSION_STR"
  scc_doctor_docker && scc_doctor_install || return 1
  scc_ensure_volumes
  scc_doctor_sessions
  scc_doctor_integrations
  echo; scc_heading "Profiles"; scc_each_line "$(scc_list_volumes home)" scc_doctor_profile
  echo; scc_heading "Settings here"; scc_setup_show project
  [[ "$SCC_DOCTOR_BAD" == 0 ]]
}
