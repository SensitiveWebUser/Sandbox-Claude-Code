# shellcheck shell=bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# lib/commands/reset.sh: back to a fresh install, but still signed in.

scc_reset_usage() {
  cat <<'EOF'
scc reset: back to how scc was right after installing it

  Removes  everything Claude installed for itself, your extra packages, scc settings
  Keeps    your login, Claude Code, the image with its built-in tools, your projects
  Asks     whether to also clear Claude's chats, settings and plugins

  scc reset -y            No questions, and chats are kept
  scc reset -y --chats    No questions, and chats are cleared
EOF
}

# Whatever 1.x left in a home volume moves out before it is deleted. Not trusting
# the marker of an earlier move: 1.x may have been used again since.
scc_reset_save_login() {
  [[ "$(scc_volume_kind "$1" || true)" == home ]] || scc_migrate_v1 "$1"
}

scc_reset_volume() {
  docker volume rm "$1" >/dev/null || scc_die "could not remove $1"
  rm -f "$SCC_STATE_DIR/migrated-$1"
}

scc_reset_chats() {
  scc_helper_root clear-login.sh -v "$1:/mnt/login" || scc_die "could not clear the chats in $1"
}

scc_reset_settings() {
  local key name
  rm -f "$SCC_PACKAGES_FILE" "$SCC_CONFIG_FILE"
  rm -rf "${SCC_CONFIG_DIR:?}/projects"
  # These two decide which login is used, so dropping them would sign you out.
  for key in profile volume; do
    name="SCC_CFG_$key"
    [[ -z "${!name:-}" ]] || scc_config_write "$SCC_CONFIG_FILE" "$key" "${!name}"
  done
}

cmd_reset() {
  local yes=0 chats=ask arg
  for arg in "$@"; do
    case "$arg" in
      -y|--yes)  yes=1 ;;
      --chats)   chats=yes ;;
      -h|--help) scc_reset_usage; return 0 ;;
      *) scc_die "reset: unknown option '$arg', see: scc reset --help" ;;
    esac
  done
  scc_require_no_sessions
  scc_ensure_image

  local homes logins packages images
  homes="$(scc_list_volumes home)"
  packages="$(scc_packages)"
  # With an image of your own set, the default one looks old. But this forgets that
  # setting, so the next run needs it.
  images="$(scc_old_images)"
  images="$(grep -vxF -- "$SCC_DEFAULT_IMAGE" <<< "$images" || true)"

  scc_heading "scc reset will remove:"
  scc_each_line "$homes" scc_describe_volume '  tools and caches:  %s\n'
  [[ -z "$packages" ]] || echo "  extra packages:    ${packages//$'\n'/ }"
  scc_each_line "$images" printf '  old image:         %s\n'
  [[ ! -e "$SCC_CONFIG_FILE" ]] || echo "  settings:          $SCC_CONFIG_FILE"
  [[ ! -d "$SCC_CONFIG_DIR/projects" ]] || echo "  project settings:  $SCC_CONFIG_DIR/projects"
  [[ "$chats" != yes ]] || echo "  chats, settings and plugins of Claude, in every profile"
  scc_dim "Your login, Claude Code, the built-in tools and your projects stay."
  if [[ "$yes" == 0 ]]; then
    scc_confirm "reset scc?" || scc_die "cancelled, nothing was removed"
    if [[ "$chats" == ask ]] && scc_confirm "also clear Claude's chats, settings and plugins?"; then chats=yes; fi
  fi

  scc_each_line "$homes" scc_reset_save_login
  logins="$(scc_list_volumes login)"   # after the move, which can add some
  scc_each_line "$homes" scc_reset_volume
  [[ "$chats" != yes ]] || scc_each_line "$logins" scc_reset_chats
  scc_reset_settings
  scc_each_line "$images" scc_remove_image
  scc_info "done, scc is like new and you are still signed in"
}
