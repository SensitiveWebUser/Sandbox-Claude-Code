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
# choose its own settings.
scc_project_file() {
  local sum; sum="$(printf '%s' "$PWD" | cksum)"
  printf '%s/projects/%s-%s.conf' "$SCC_CONFIG_DIR" "$(basename "$PWD")" "${sum%% *}"
}

# scc_config_read <file> <variable-prefix> <allowed-key>...
scc_config_read() {
  local file="$1" prefix="$2" line key val; shift 2
  [[ -f "$file" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="$(scc_trim "${line%%#*}")"
    [[ -n "$line" ]] || continue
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
  scc_config_read "$(scc_project_file)" SCC_PROJ_ "${SCC_SETTINGS[@]}"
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

scc_enabled() { [[ "$(scc_setting "$1")" == on ]]; }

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
    screenshots:on|screenshots:off|screenshots:/*|screenshots:\~/*) ;;
    *) return 1 ;;
  esac
  printf '%s' "$val"
}

# Set one key in a settings file, or drop it if the value is blank. Keeps every
# other line.
scc_config_write() {
  local file="$1" key="$2" val="$3"
  # Keep a link, for example into a dotfiles repo, and change what it points to.
  [[ ! -L "$file" ]] || file="$(readlink -f "$file")"
  mkdir -p "$(dirname "$file")"
  [[ -f "$file" ]] || printf '# scc settings. Change with: scc setup\n' > "$file"
  cp -p "$file" "$file.tmp"   # keeps the file's permissions
  awk -v k="$key" '{ line = $0; sub(/^[ \t]*/, "", line); split(line, p, /[ \t]*=/) } p[1] != k' \
    "$file" > "$file.tmp"
  [[ -z "$val" ]] || printf '%s = %s\n' "$key" "$val" >> "$file.tmp"
  mv "$file.tmp" "$file"
}
