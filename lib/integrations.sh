# shellcheck shell=bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# lib/integrations.sh: host features the user turned on with `scc setup`. Each is
# off by default, checked first, announced, and passes the narrowest thing that
# works. Private keys never enter the container. All of them append to ARGS.

# Collected here and passed as one GIT_CONFIG_* block, which git numbers.
SCC_GIT_CONFIG=()

scc_git_config_args() {
  local i=0 pair
  ARGS+=(-e "GIT_CONFIG_COUNT=${#SCC_GIT_CONFIG[@]}")
  for pair in ${SCC_GIT_CONFIG[@]+"${SCC_GIT_CONFIG[@]}"}; do
    ARGS+=(-e "GIT_CONFIG_KEY_$i=${pair%%=*}" -e "GIT_CONFIG_VALUE_$i=${pair#*=}")
    i=$((i + 1))
  done
}

# Find the public half of an SSH signing key. user.signingkey may name the
# private key file, and that one must never be mounted.
scc_public_key_file() {
  local f="${1/#\~/$HOME}" candidate
  [[ -n "$f" ]] || return 1
  for candidate in "$f" "$f.pub"; do
    if [[ -f "$candidate" ]] && head -n1 "$candidate" | grep -qE '^(ssh-(ed25519|rsa|dss)|ecdsa-sha2-[a-z0-9]+|sk-(ssh|ecdsa)-[a-z0-9@.-]+) '; then
      printf '%s' "$candidate"; return 0
    fi
  done
  return 1
}

scc_ssh_agent_args() {
  if ! scc_enabled ssh_agent; then
    # Nothing to sign with, so signed-by-default commits must not fail.
    SCC_GIT_CONFIG+=(commit.gpgsign=false tag.gpgsign=false)
    return 0
  fi
  [[ -n "${SSH_AUTH_SOCK:-}" && -S "$SSH_AUTH_SOCK" ]] \
    || scc_die "Git signing and push is on, but no SSH agent is running. Start one and 'ssh-add' your key, or turn it off with: scc setup ssh_agent=off"
  scc_info "ssh: your SSH agent is available for signing and push (keys stay on this machine)"
  ARGS+=(-v "$SSH_AUTH_SOCK:/run/scc-ssh-agent" -e SSH_AUTH_SOCK=/run/scc-ssh-agent)

  # Only the user's own git config: the agent can write the project's, and must
  # not be able to choose which host file gets mounted.
  local key pub
  key="$(git config --global --includes --get user.signingkey 2>/dev/null || true)"
  if [[ "$(git config --global --includes --get gpg.format 2>/dev/null || true)" != ssh ]]; then
    SCC_GIT_CONFIG+=(commit.gpgsign=false tag.gpgsign=false)
  elif [[ "$key" == ssh-* || "$key" == key::* ]]; then
    :   # The public key is written directly in the git config.
  elif pub="$(scc_public_key_file "$key")"; then
    ARGS+=(-v "$pub:/run/scc-signing-key.pub:ro")
    SCC_GIT_CONFIG+=(user.signingkey=/run/scc-signing-key.pub)
  else
    scc_warn "no public key found for user.signingkey '$key', commit signing may fail"
  fi
}

scc_github_args() {
  scc_enabled github || return 0
  scc_has gh || scc_die "GitHub login is on, but 'gh' is not installed here. Install it, or turn this off with: scc setup github=off"
  local token; token="$(gh auth token 2>/dev/null || true)"
  [[ -n "$token" ]] || scc_die "GitHub login is on, but gh is not signed in. Run 'gh auth login', or turn this off with: scc setup github=off"
  export GH_TOKEN="$token"
  ARGS+=(-e GH_TOKEN)   # by name, so the token never shows in a process list
  # $token is not expanded here: git runs gh, which reads GH_TOKEN.
  # The empty one first drops the helpers from ~/.gitconfig. `store` would write
  # the token into the home volume, where every later session can read it.
  SCC_GIT_CONFIG+=('credential.https://github.com.helper=' 'credential.https://github.com.helper=!gh auth git-credential')
  scc_info "github: your gh token is available in the sandbox"
}

scc_clipboard_args() {
  local mode; mode="$(scc_setting clipboard)"
  [[ "$mode" != off ]] || return 0
  if [[ "${SCC_HARDENED:-0}" == 1 ]]; then scc_info "clipboard: off because of --hardened"; return 0; fi
  case "$mode" in
    on)
      local sock="${WAYLAND_DISPLAY:-}"
      [[ -z "$sock" || "$sock" == /* ]] || sock="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/$sock"
      if [[ -n "$sock" && -S "$sock" ]]; then
        ARGS+=(-v "$sock:/run/scc-wayland.sock" -e WAYLAND_DISPLAY=/run/scc-wayland.sock)
        scc_info "clipboard: Wayland clipboard shared for image paste"
      else
        scc_warn "clipboard: no Wayland session found. On X11 use: scc setup clipboard=x11"
      fi ;;
    x11)
      if [[ -n "${DISPLAY:-}" && -d /tmp/.X11-unix ]]; then
        ARGS+=(-v /tmp/.X11-unix:/tmp/.X11-unix:ro -e DISPLAY)
        scc_warn "clipboard: X11 shared. X11 has no isolation, so the sandbox can watch your screen and keys"
      else
        scc_warn "clipboard: no X11 display found"
      fi ;;
    *) scc_warn "unknown clipboard setting '$mode', leaving it off" ;;
  esac
}

scc_screenshots_args() {
  local dir; dir="$(scc_setting screenshots)"
  case "$dir" in
    off) return 0 ;;
    on)  if [[ "$(uname -s)" == Darwin ]]; then dir="$HOME/Desktop"; else dir="$HOME/Pictures"; fi ;;
  esac
  dir="${dir/#\~/$HOME}"
  if scc_holds_home "$dir"; then
    scc_warn "screenshots: not sharing '$dir', it holds your home directory. Choose a folder with: scc setup"
    return 0
  fi
  # Already shared as the project, and Docker refuses to mount a path twice.
  [[ "$(cd "$dir" 2>/dev/null && pwd)" != "$PWD" ]] || return 0
  if [[ -d "$dir" ]]; then
    ARGS+=(-v "$dir:$dir:ro")
    scc_info "screenshots: $dir is readable in the sandbox"
  else
    scc_warn "screenshots: '$dir' does not exist, not sharing it"
  fi
}
