# shellcheck shell=bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# lib/config.sh: settings files (key = value). Parsed against an allowlist and
# never sourced or eval'd, so a file can set known values but never run code.
# Later wins: defaults < all projects < this project < environment < flags.
# shellcheck disable=SC2034  # the paths are used by other modules

SCC_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/scc"
SCC_CONFIG_FILE="${SCC_CONFIG:-$SCC_CONFIG_DIR/config}"
SCC_STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/scc"

# What `scc setup` offers, per project or for all projects.
SCC_SETTINGS=(ssh_agent github clipboard screenshots firewall)
# The config file for all projects may also set these.
SCC_CFG_ALLOWED=("${SCC_SETTINGS[@]}" image volume pids_limit extra_domains docker_args profile)

# Remember that something was done, as an empty file in the state folder.
scc_mark()   { mkdir -p "$SCC_STATE_DIR" && : > "$SCC_STATE_DIR/$1"; }
scc_unmark() { rm -f "$SCC_STATE_DIR/$1"; }
scc_marked() { [[ -e "$SCC_STATE_DIR/$1" ]]; }

# Settings for this project. Stored outside the repo, so a cloned repo can never
# choose its own settings. Named after the real path, so a symlink to the project
# finds the same settings.
scc_project_file() {
  local dir="${1:-$(pwd -P)}" sum
  sum="$(printf '%s' "$dir" | cksum)"
  printf '%s/projects/%s-%s.conf' "$SCC_CONFIG_DIR" "$(basename "$dir")" "${sum%% *}"
}

# The checksum in the name can be forged by choosing a folder name, so the file
# also says whose it is. Files from before 2.0.2 do not.
scc_project_mark() { printf '# scc project: %s' "${1//$'\n'/?}"; }
scc_project_is_for() {  # $1=file $2=folder
  local line; line="$(grep -m1 '^# scc project: ' "$1" || true)"
  [[ -z "$line" || "$line" == "$(scc_project_mark "$2")" ]]
}

# The settings files that count here, one per line. Up to
# 2.0.1 they were named after the path as typed, and such a file still counts.
scc_project_files() {
  local dir file seen="" real; real="$(pwd -P)"
  for dir in "$real" "$PWD"; do
    file="$(scc_project_file "$dir")"
    [[ -f "$file" ]] || continue
    if [[ -n "$seen" && "$file" -ef "$seen" ]]; then continue; fi
    if scc_project_is_for "$file" "$dir"; then printf '%s\n' "$file"; seen="$file"
    else scc_warn "ignoring $file, it belongs to another folder"; fi
  done
}

# With two files, a key that one of them leaves out has its inherited value there.
# Where they disagree the safer value wins, and we say so.
scc_project_load() {
  local files first second key one two a b safe
  files="$(scc_project_files)"
  first="${files%%$'\n'*}" second="${files#"$first"}" second="${second#$'\n'}"
  [[ -n "$first" ]] || return 0
  scc_config_read "$first" SCC_PROJ_ "${SCC_SETTINGS[@]}"
  [[ -n "$second" ]] || return 0
  scc_config_read "$second" SCC_OLD_ "${SCC_SETTINGS[@]}"
  for key in "${SCC_SETTINGS[@]}"; do
    one="SCC_PROJ_$key" two="SCC_OLD_$key"
    [[ -n "${!one:-}${!two:-}" ]] || continue
    a="$(scc_setting_normalize "$key" "${!one:-$(scc_setting_inherited "$key")}")"
    b="$(scc_setting_normalize "$key" "${!two:-$(scc_setting_inherited "$key")}")"
    safe="$a"
    if [[ "$a" != "$b" ]]; then
      safe=off
      if [[ "$key" == firewall ]]; then
        case "$a:$b" in off:auto|auto:off) safe=auto ;; *) safe=on ;; esac
      fi
      scc_warn "this project has two different values for $key, using '$safe'. Choose one with: scc setup"
    fi
    printf -v "$one" '%s' "$safe"
  done
}

# Store a setting for this project: in the file for the real path, and in one for
# the path as typed if there is one, so the two agree.
scc_project_write() {  # $1=key $2=value
  local file key var files; file="$(scc_project_file)"
  if [[ ! -f "$file" ]]; then
    scc_config_create "$file" "$(scc_project_mark "$(pwd -P)")"
    for key in "${SCC_SETTINGS[@]}"; do
      var="SCC_PROJ_$key"
      [[ -z "${!var:-}" ]] || scc_config_write "$file" "$key" "${!var}"
    done
  elif ! scc_project_is_for "$file" "$(pwd -P)"; then
    scc_die "$file belongs to another folder. Rename this one, or delete that file."
  fi
  files="$(scc_project_files)"
  while IFS= read -r file <&3; do scc_config_write "$file" "$1" "$2"; done 3<<< "$files"
}

# What a session could change to weaken the next one, for scc_shares_own_files.
scc_own_paths() {
  local file
  printf '%s\n' "$SCC_CONFIG_DIR" "$SCC_CONFIG_FILE" "$SCC_STATE_DIR" "$SCC_DIR"
  # A checkout is the project itself for whoever works on scc, but the folders
  # above it are not.
  if [[ "$SCC_ROOT_DIR" != "$SCC_SELF" ]] || ! scc_inside "$(pwd -P)" "$(scc_real_path "$SCC_SELF")"; then
    printf '%s\n' "$SCC_SELF"
  fi
  for file in "$SCC_CONFIG_DIR"/* "$SCC_CONFIG_DIR"/projects/* "$SCC_DIR"/* "$SCC_SELF/scc"; do
    [[ ! -L "$file" ]] || printf '%s\n' "$file"
  done
}

# scc_config_read <file> <variable-prefix> <allowed-key>...
scc_config_read() {
  local file="$1" prefix="$2" line key val; shift 2
  [[ -f "$file" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="$(scc_trim "$line")"
    [[ -n "$line" && "$line" != "#"* ]] || continue
    line="$(scc_trim "${line%%[[:space:]]#*}")"   # a # inside a word is not a comment
    key="$(scc_trim "${line%%=*}")"
    val="$(scc_strip_quotes "$(scc_trim "${line#*=}")")"
    if [[ "$line" != *"="* ]]; then
      scc_warn "$file: ignoring malformed line: $line"
    elif scc_in_list "$key" "$@"; then
      printf -v "$prefix$key" '%s' "$val"
    elif [[ "$key" == toolchains ]]; then
      scc_warn "$file: 'toolchains' does nothing now, the languages are built in. You can delete that line."
    else
      scc_warn "$file: ignoring unknown setting '$key'"
    fi
  done < "$file"
}

scc_config_load() {
  scc_config_read "$SCC_CONFIG_FILE" SCC_CFG_ "${SCC_CFG_ALLOWED[@]}"
  scc_project_load
}

# scc_resolve <key> <ENV_VAR> <default>. Empty counts as unset, so blanking a
# value restores the default.
scc_resolve() {
  local name
  for name in "$2" "SCC_PROJ_$1" "SCC_CFG_$1"; do
    if [[ -n "${!name:-}" ]]; then printf '%s' "${!name}"; return 0; fi
  done
  printf '%s' "$3"
}

scc_setting_inherited() { local v="SCC_CFG_$1"; printf '%s' "${!v:-$(scc_setting_default "$1")}"; }
scc_setting_default() { if [[ "$1" == firewall ]]; then printf auto; else printf off; fi; }

# A folder for screenshots stays as it is, everything else becomes on/off/...
scc_setting_normalize() {
  case "$1:$2" in
    screenshots:*/*) printf '%s' "$2" ;;
    clipboard:auto)  printf on ;;   # the 1.x spelling
    *)               scc_switch "$2" ;;
  esac
}

# The effective value of a `scc setup` setting: SCC_<KEY> is its env override.
scc_setting() {
  local env; env="SCC_$(printf '%s' "$1" | tr '[:lower:]' '[:upper:]')"
  scc_setting_normalize "$1" "$(scc_resolve "$1" "$env" "$(scc_setting_default "$1")")"
}

scc_enabled() {
  local v; v="$(scc_setting "$1")"
  [[ "$v" == on || "$v" == off ]] || scc_warn "unknown $1 setting '$v', leaving it off"
  [[ "$v" == on ]]
}

# Reject a value `scc setup` should not store. Echoes the normalized value.
scc_setting_check() {
  local key="$1" val="$2"
  [[ -n "$val" ]] || return 0   # blank means: back to the default
  val="$(scc_setting_normalize "$key" "$val")"
  case "$key:$val" in
    *$'\n'*|*'#'*)                return 1 ;;
    ssh_agent:on|ssh_agent:off|github:on|github:off) ;;
    clipboard:on|clipboard:off|clipboard:x11) ;;
    firewall:on|firewall:off|firewall:auto) ;;
    screenshots:on|screenshots:off) ;;
    screenshots:/*|screenshots:\~/*) ! scc_holds_home "${val/#\~/$HOME}" || return 1 ;;
    *) return 1 ;;
  esac
  printf '%s' "$val"
}

scc_config_create() {  # $1=file $2=extra comment line
  if ! { mkdir -p "$(dirname "$1")" \
    && printf '# scc settings. Change with: scc setup\n%s' "${2:+$2$'\n'}" > "$1"; }; then
    scc_die "cannot create $1, check the permissions and free space"
  fi
}

# Set one key in a settings file, or drop it if the value is blank. Keeps every
# other line, and a link, for example into a dotfiles repo, stays a link.
scc_config_write() {
  local file key="$2" val="$3" tmp; file="$(scc_link_target "$1")" tmp="$file.tmp.$$"
  [[ -f "$file" ]] || scc_config_create "$file"
  [[ -w "$file" ]] || scc_die "cannot write $file, check its permissions"
  {
    cp -p "$file" "$tmp" &&   # keeps the file's permissions
    awk -v k="$key" '{ line = $0; sub(/^[ \t]*/, "", line); split(line, p, /[ \t]*=/) } p[1] != k' \
      "$file" > "$tmp" &&
    { [[ -z "$val" ]] || printf '%s = %s\n' "$key" "$val" >> "$tmp"; } &&
    mv -f "$tmp" "$file"
  } || { rm -f "$tmp"; scc_die "cannot write $file, check the permissions and free space. It was not changed."; }
}
