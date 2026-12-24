# shellcheck shell=bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# lib/commands/uninstall.sh: remove every trace of scc and its Claude Code.
# shellcheck disable=SC2154

scc_uninstall_usage() {
  cat <<'EOF'
scc uninstall: remove scc and everything it created

  Removes  the images, every volume (login, chats, tools, Claude Code), scc's
           settings, the .scc/ output folders in your projects, and scc itself
  Keeps    your projects, including their own .claude/ settings

  scc uninstall -y              No confirmation
  scc uninstall --skip-docker   Only remove files, when Docker is already gone

To keep your login and start fresh instead, use: scc reset
EOF
}

# Folders scc made in projects. Only ones carrying scc's marker, never a symlink.
scc_output_folders() {
  local project
  [[ -f "$SCC_STATE_DIR/projects" ]] || return 0
  while IFS= read -r project; do
    if [[ -f "$project/.scc/.made-by-scc" && ! -L "$project/.scc" ]]; then printf '%s\n' "$project/.scc"; fi
  done < "$SCC_STATE_DIR/projects"
}

# "<id> <name>", as scc_list_images prints it.
scc_uninstall_image() { docker image rm -f "${1#* }" >/dev/null; }

scc_uninstall_volume() { docker volume rm "$1" >/dev/null; }

cmd_uninstall() {
  local yes=0 use_docker=1 arg
  for arg in "$@"; do
    case "$arg" in
      -y|--yes)      yes=1 ;;
      --all)         ;;   # the 1.x spelling of what is now the default
      --skip-docker) use_docker=0 ;;
      -h|--help)     scc_uninstall_usage; return 0 ;;
      *) scc_die "uninstall: unknown option '$arg', see: scc uninstall --help" ;;
    esac
  done

  local volumes="" images="" folders launcher found built=0
  if [[ "$use_docker" == 1 ]]; then
    docker info >/dev/null 2>&1 \
      || scc_die "Docker is not reachable, so scc's data can't be removed. Start it and retry, or use --skip-docker to remove only the files."
    scc_require_no_sessions
    volumes="$(scc_list_volumes)"
    images="$(scc_list_images)"
    if scc_marked built-locally || [[ -e "$SCC_PACKAGES_FILE" ]]; then built=1; fi
  fi
  folders="$(scc_output_folders)"
  # Not whatever `scc` is in PATH: other programs have that name too.
  launcher="$SCC_SELF/scc"
  if [[ "$SCC_SELF" == "$SCC_ROOT_DIR" ]]; then   # a checkout, which stays
    launcher="${BIN_DIR:-$HOME/.local/bin}/scc"
    if [[ ! -e "$launcher" ]] && found="$(command -v scc)" && scc_is_ours "$found" \
      && [[ ! -d "$(dirname "$found")/image" ]]; then launcher="$found"; fi
  fi
  if [[ -e "$launcher" ]] && ! scc_is_ours "$launcher"; then
    scc_warn "leaving $launcher alone, it is another program"; launcher=""
  fi

  scc_heading "scc uninstall will remove:"
  scc_each_line "$volumes" scc_describe_volume '  volume:   %s\n'
  scc_each_line "$(cut -d' ' -f2- <<< "$images")" printf '  image:    %s\n'
  scc_each_line "$folders" printf '  output:   %s\n'
  [[ ! -d "$SCC_CONFIG_DIR" ]] || echo "  settings: $SCC_CONFIG_DIR"
  [[ ! -e "$SCC_CONFIG_FILE" || "$SCC_CONFIG_FILE" == "$SCC_CONFIG_DIR"/* ]] || echo "  settings: $SCC_CONFIG_FILE"
  [[ ! -d "$SCC_STATE_DIR" ]]  || echo "  state:    $SCC_STATE_DIR"
  if scc_dir_is_scc_install "$SCC_DIR"; then echo "  program:  $SCC_DIR"
  elif [[ -d "$SCC_DIR" ]]; then scc_warn "leaving $SCC_DIR alone, it does not look like an scc install"; fi
  [[ -z "$launcher" || ! -e "$launcher" ]] || echo "  program:  $launcher"
  scc_dim "This includes your Claude login and chats in scc. Your projects stay."
  [[ "$yes" == 1 ]] || scc_confirm "remove all of it?" || scc_die "cancelled, nothing was removed"

  # Docker first: if something fails, scc is still here to try again.
  local failed=0
  scc_each_line "$images" scc_uninstall_image || failed=1
  scc_each_line "$volumes" scc_uninstall_volume || failed=1
  [[ "$failed" == 0 ]] || scc_die "some Docker data could not be removed (see above). scc is still installed, so you can retry."

  scc_each_line "$folders" rm -rf -- || scc_warn "some .scc/ folders could not be removed, see above. Delete them yourself."
  rm -rf "${SCC_CONFIG_DIR:?}" "${SCC_STATE_DIR:?}"
  rm -f "$SCC_CONFIG_FILE"
  if scc_dir_is_scc_install "$SCC_DIR"; then rm -rf "${SCC_DIR:?}"; fi
  [[ -z "$launcher" ]] || rm -f "$launcher" "$launcher.new"

  [[ "$built" == 0 ]] \
    || scc_info "Docker may still cache image build steps. To clear that cache for all your projects: docker builder prune"
  scc_info "scc is gone. Thanks for trying it."
}
