# shellcheck shell=bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# lib/commands/update.sh: update scc, its image and Claude Code in one go.
# Settings come from the dispatcher.
# shellcheck disable=SC2154

# Read from the redirect: no JSON parsing and no API rate limit.
scc_latest_tag() {
  local url
  url="$(curl -fsSI --max-time 20 -o /dev/null -w '%{redirect_url}' "https://github.com/$1/releases/latest")" || return 1
  [[ "$url" == */tag/v* ]] || return 1
  printf '%s' "${url##*/}"
}

# Is version $1 newer than $2?
scc_is_newer() {
  local a="${1%%-*}" b="${2%%-*}"
  if [[ "$a" == "$b" ]]; then
    # sort -V puts 2.0.0-rc1 after 2.0.0, but the final release is the newer one.
    [[ "$2" == *-* ]] || return 1
    [[ "$1" == *-* ]] || return 0
    a="$1" b="$2"
  fi
  [[ "$a" != "$b" && "$(printf '%s\n%s\n' "$a" "$b" | sort -V | tail -n1)" == "$a" ]]
}

# Fetch the installer from the exact release tag, never from a moving branch.
scc_install_release() {  # $1=repo $2=tag
  local tmp; tmp="$(mktemp -d)"
  if curl -fsSL --proto-redir '=https' "https://raw.githubusercontent.com/$1/$2/install-remote.sh" -o "$tmp/install.sh" \
    && [[ -s "$tmp/install.sh" ]] \
    && SCC_REPO="$1" SCC_VERSION="$2" SCC_DIR="$SCC_DIR" BIN_DIR="$SCC_SELF" bash "$tmp/install.sh" >&2
  then rm -rf "$tmp"; else rm -rf "$tmp"; return 1; fi
}

scc_update_usage() {
  cat <<'EOF'
scc update: update scc, its image and Claude Code

  scc update            Update everything
  scc update --check    Only show whether a new scc is available
  scc update --build    Build the image on this machine instead of downloading it

  SCC_VERSION=vX.Y.Z scc update    Install a specific scc release
EOF
}

# Echo the release tag to install, or nothing if scc itself needs no update.
scc_update_target() {  # $1=repo
  local tag
  if [[ "$SCC_ROOT_DIR" == "$SCC_SELF" ]]; then
    scc_info "scc:    $SCC_VERSION_STR, running from a source checkout (update it with git)"
  elif [[ -n "${SCC_VERSION:-}" && "$SCC_VERSION" != latest ]]; then
    [[ "$SCC_VERSION" =~ ^v[0-9][0-9A-Za-z.-]*$ ]] || scc_die "SCC_VERSION must look like v2.0.0"
    printf '%s' "$SCC_VERSION"
  elif ! tag="$(scc_latest_tag "$1")"; then
    scc_warn "could not check GitHub for a new scc, updating the rest"
  elif [[ "$SCC_VERSION_STR" == unknown ]] || scc_is_newer "${tag#v}" "$SCC_VERSION_STR"; then
    printf '%s' "$tag"
  else
    scc_info "scc:    $SCC_VERSION_STR is the latest"
  fi
}

scc_update_image() {  # $1=1 to build it here
  if [[ "$1" == 1 ]] || { [[ "$IMAGE" != */* ]] && scc_image_built_here; }; then
    if ! scc_build --no-cache; then
      ! scc_image_kind "$IMAGE" >/dev/null || scc_die "the image did not build, your current one still works"
      scc_die "the image did not build, see the errors above"
    fi
  elif [[ "$IMAGE" == */* ]]; then
    docker pull "$IMAGE" >&2 || scc_warn "could not download $IMAGE"
  elif scc_image_kind "$IMAGE" >/dev/null; then
    scc_info "image:  $IMAGE is your own build, so scc leaves it as it is"
  fi
  scc_prepare_image
  scc_remove_old_images
  scc_info "image:  ready"
}

scc_update_claude() {
  local result old new
  scc_ensure_volumes
  scc_ensure_volume "$SCC_CLAUDE_VOLUME" claude
  result="$(scc_claude_update)" || scc_die "Claude Code was not updated, check your connection and try again"
  scc_mark claude-checked
  old="${result% *}" new="${result#* }"
  if [[ "$old" == "$new" ]]; then scc_info "claude: $new is the latest"
  else scc_info "claude: $old -> $new"; fi
}

cmd_update() {
  local build=0 check=0 skip_scc=0 arg
  for arg in "$@"; do
    case "$arg" in
      --build)    build=1 ;;
      --check)    check=1 ;;
      --skip-scc) skip_scc=1 ;;   # set when the new version continues the update
      -h|--help)  scc_update_usage; return 0 ;;
      *) scc_die "update: unknown option '$arg', see: scc update --help" ;;
    esac
  done

  local repo="${SCC_REPO:-$SCC_DEFAULT_REPO}" tag=""
  [[ "$skip_scc" == 1 ]] || tag="$(scc_update_target "$repo")"
  if [[ "$check" == 1 ]]; then
    [[ -z "$tag" ]] || scc_info "scc:    $SCC_VERSION_STR -> ${tag#v} available, install it with: scc update"
    return 0
  fi
  if [[ -n "$tag" ]]; then
    scc_info "scc:    $SCC_VERSION_STR -> ${tag#v}"
    scc_install_release "$repo" "$tag" || scc_die "could not install scc $tag, your current version still works"
    # The new launcher knows which image it needs, so let it do the rest.
    local rest=(update --skip-scc)
    [[ "$build" == 0 ]] || rest+=(--build)
    [[ -z "$SCC_PROFILE" ]] || rest=(--profile "$SCC_PROFILE" "${rest[@]}")
    exec env -u SCC_VERSION "$SCC_SELF/scc" "${rest[@]}"
  fi
  scc_update_image "$build"
  scc_update_claude
}
