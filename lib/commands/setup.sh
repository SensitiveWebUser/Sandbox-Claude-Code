# shellcheck shell=bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# lib/commands/setup.sh: choose settings once, from a menu or as key=value.

scc_setup_usage() {
  cat <<'EOF'
scc setup: choose what the sandbox may use. Remembered, so you do this once.

  scc setup                    Menu for this project
  scc setup --all              Menu for all projects
  scc setup github=on          Set without the menu (also with --all)
  scc setup github=            Forget it, back to the default

  ssh_agent    on | off            Git signing and push (keys stay on your machine)
  github       on | off            Your gh login, for gh and git over https
  clipboard    on | off | x11      Paste images (on = Wayland)
  screenshots  on | off | /folder  Read-only access to your screenshots
  firewall     auto | on | off     auto = on for yolo, off otherwise
EOF
}

scc_setup_label() {
  case "$1" in
    ssh_agent)   printf 'Git signing and push with your SSH keys' ;;
    github)      printf 'GitHub login (gh and git over https)' ;;
    clipboard)   printf 'Paste images from the clipboard' ;;
    screenshots) printf 'Read your screenshots folder' ;;
    firewall)    printf 'Network firewall (auto = only for yolo)' ;;
  esac
}

# The next value when a menu entry is picked.
scc_setup_next() {
  case "$1:$2" in
    clipboard:on)  printf x11 ;;
    clipboard:x11) printf off ;;
    firewall:auto) printf on ;;
    firewall:on)   printf off ;;
    firewall:off)  printf auto ;;
    *:off)         printf on ;;
    *)             printf off ;;
  esac
}

# The stored value, ignoring environment overrides, which are for one run only.
scc_setup_stored() {
  local proj="SCC_PROJ_$1" cfg="SCC_CFG_$1" val
  val="${!cfg:-}"
  [[ "$2" == all ]] || val="${!proj:-$val}"
  [[ -n "$val" ]] || val="$(scc_setting_default "$1")"
  scc_setting_check "$1" "$val" || printf '%s' "$val"
}

scc_setup_show() {  # $1=all|project
  local key n=0
  for key in "${SCC_SETTINGS[@]}"; do
    n=$((n + 1))
    printf '  %d  %-42s %s\n' "$n" "$(scc_setup_label "$key")" "$(scc_setup_stored "$key" "$1")"
  done
}

scc_setup_set() {  # $1=project|all $2=key $3=value
  if [[ "$1" == project ]]; then
    scc_project_write "$2" "$3"
    printf -v "SCC_PROJ_$2" '%s' "$3"
  else
    scc_config_write "$SCC_CONFIG_FILE" "$2" "$3"
    printf -v "SCC_CFG_$2" '%s' "$3"
  fi
}

scc_setup_menu() {  # $1=project|all $2=title
  local choice key now next folder=""
  while true; do
    echo; scc_heading "$2"; scc_setup_show "$1"; echo
    printf 'Number to change, Enter when done: '
    read -r choice || choice=""
    case "$choice" in
      ""|q) break ;;
      [1-9])
        key="${SCC_SETTINGS[$((choice - 1))]:-}"
        [[ -n "$key" ]] || continue
        now="$(scc_setup_stored "$key" "$1")" next="$(scc_setup_next "$key" "$now")"
        # Turning screenshots off and on again keeps the chosen folder.
        [[ "$key:$now" != screenshots:*/* ]] || folder="$now"
        [[ "$key:$next" != screenshots:on || -z "$folder" ]] || next="$folder"
        scc_setup_set "$1" "$key" "$next" ;;
    esac
  done
  scc_info "saved. It applies the next time you run scc."
}

cmd_setup() {
  local scope=project title arg key val pairs=()
  for arg in "$@"; do
    case "$arg" in
      --all)     scope=all ;;
      -h|--help) scc_setup_usage; return 0 ;;
      *=*)
        key="${arg%%=*}"
        scc_in_list "$key" "${SCC_SETTINGS[@]}" || scc_die "unknown setting '$key' (choose from: ${SCC_SETTINGS[*]})"
        val="$(scc_setting_check "$key" "${arg#*=}")" || scc_die "'${arg#*=}' is not valid for $key, see: scc setup --help"
        pairs+=("$key=$val") ;;
      *) scc_die "setup: unknown option '$arg', see: scc setup --help" ;;
    esac
  done

  # There is no project to configure in the home directory.
  ! scc_in_home_or_above || scope=all
  if [[ "$scope" == all ]]; then title="Settings for all projects"
  else title="Settings for $(pwd -P)"; fi

  if [[ ${#pairs[@]} -eq 0 && -t 0 ]]; then scc_setup_menu "$scope" "$title"; return 0; fi
  for arg in ${pairs[@]+"${pairs[@]}"}; do scc_setup_set "$scope" "${arg%%=*}" "${arg#*=}"; done
  scc_heading "$title"; scc_setup_show "$scope"
}
