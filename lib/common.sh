# shellcheck shell=bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# lib/common.sh: small shared helpers and safety guards.

scc_die() { scc_err "$*"; exit 1; }

scc_trim() {
  local s="$1"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  printf '%s' "$s"
}

# Strip one layer of matching quotes.
scc_strip_quotes() {
  local s="$1"
  if [[ ${#s} -ge 2 && ( "$s" == \"*\" || "$s" == \'*\' ) ]]; then
    s="${s:1:${#s}-2}"
  fi
  printf '%s' "$s"
}

# scc_in_list <needle> <item>...
scc_in_list() {
  local needle="$1" item; shift
  for item in "$@"; do [[ "$item" == "$needle" ]] && return 0; done
  return 1
}

# Split like the shell does, into SCC_WORDS, but never expand * or ?: the current
# directory is an untrusted project, and its file names must not become arguments.
# shellcheck disable=SC2034  # read by the callers
scc_split() { IFS=$' \t\n' read -r -d '' -a SCC_WORDS <<< "$1" || true; }

# Follow links by hand, because macOS had no `readlink -f` for a long time.
scc_link_target() {
  local file="$1" to n=0
  while [[ -L "$file" && $n -lt 40 ]]; do
    to="$(readlink "$file")"
    case "$to" in /*) file="$to" ;; *) file="$(dirname "$file")/$to" ;; esac
    n=$((n + 1))
  done
  printf '%s' "$file"
}

# The real path, also of something that does not exist yet.
scc_real_path() {
  local path rest="" dir; path="$(scc_link_target "$1")"
  while [[ ! -d "$path" ]]; do rest="/$(basename "$path")$rest"; path="$(dirname "$path")"; done
  dir="$(cd "$path" 2>/dev/null && pwd -P)" || dir="$path"
  printf '%s%s' "${dir%/}" "$rest"
}

# scc_inside <path> <folder>: is it that folder, or somewhere in it?
scc_inside() { [[ "$1/" == "${2%/}"/* ]]; }

# scc_each_line <lines> <command...>: run the command once per non-empty line,
# with the line as last argument. Goes on after a failure, and then fails.
scc_each_line() {
  local lines="$1" line rc=0; shift
  while IFS= read -r line <&3; do
    [[ -z "$line" ]] || "$@" "$line" || rc=1
  done 3<<< "$lines"
  return "$rc"
}

# Normalize the usual spellings to on/off. Other values pass through lowercased.
scc_switch() {
  local v; v="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  case "$v" in
    1|on|true|yes)     printf on ;;
    0|off|false|no|"") printf off ;;
    *)                 printf '%s' "$v" ;;
  esac
}

scc_require_docker() {
  scc_has docker \
    || scc_die "docker not found. Install Docker Engine first: https://docs.docker.com/engine/install/"
}

# Linux is supported, macOS is allowed but untested, native Windows is refused.
scc_guard_os() {
  [[ "${SCC_SKIP_OS_CHECK:-0}" == "1" ]] && return 0
  case "$(uname -s)" in
    Linux) ;;
    Darwin)
      scc_warn "macOS is not officially supported or tested, file ownership may be wrong."
      scc_warn "Silence this with SCC_SKIP_OS_CHECK=1." ;;
    MINGW*|MSYS*|CYGWIN*|Windows_NT)
      scc_die "Windows is not supported. Install WSL2, then run scc inside a Linux distro." ;;
    *) scc_warn "unrecognized OS '$(uname -s)', proceeding unsupported." ;;
  esac
}

# Peel scc's own flags off the front of the arguments and leave the rest in
# SCC_ARGV. `--` ends them (SCC_FLAGS_ENDED=1), so claude can get any flag.
# shellcheck disable=SC2034  # consumed by the dispatcher and commands
scc_take_flags() {
  SCC_ARGV=()
  SCC_FLAGS_ENDED=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --hardened)  SCC_HARDENED=1; shift ;;
      --profile)   [[ $# -gt 1 ]] || scc_die "--profile needs a name"; SCC_PROFILE="$2"; shift 2 ;;
      --profile=*) SCC_PROFILE="${1#*=}"; shift ;;
      --with|--with=*)
        scc_die "--with is gone: Node, Bun, .NET, Go, Rust, Python and gh are built in. For anything else: scc add <package>" ;;
      --ssh-agent|--clipboard|--no-clipboard|--screenshots|--screenshots=*)
        scc_die "${1%%=*} is now a remembered setting, choose it once with: scc setup" ;;
      --) shift; SCC_FLAGS_ENDED=1; break ;;
      *)  break ;;
    esac
  done
  SCC_ARGV=("$@")
}

# Host root would become uid 0 inside the container, with capabilities.
scc_guard_not_root() {
  [[ "${SCC_ALLOW_ROOT:-0}" == "1" || "$(id -u)" != "0" ]] \
    || scc_die "refusing to run as root: the agent would be root in the container. Use a normal user (override: SCC_ALLOW_ROOT=1)."
}

# Is this the home directory, or one that contains it? Compares real paths, since
# either may be reached through a symlink.
scc_holds_home() { scc_inside "$(scc_real_path "$HOME")" "$(scc_real_path "$1")"; }
scc_in_home_or_above() { scc_holds_home "$PWD"; }

# Would the sandbox get to write scc's own settings or program? Then it could give
# the next session any mount it likes.
scc_shares_own_files() {
  local here path; here="$(pwd -P)"
  while IFS= read -r path; do
    ! scc_inside "$(scc_real_path "$path")" "$here" || return 0
  done < <(scc_own_paths)
  for path in "$SCC_CONFIG_DIR" "$SCC_STATE_DIR" "$SCC_DIR"; do
    ! scc_inside "$here" "$(scc_real_path "$path")" || return 0
  done
  return 1
}

scc_guard_workdir() {
  [[ "${SCC_ALLOW_ANY_DIR:-0}" == "1" ]] && return 0
  ! scc_in_home_or_above \
    || scc_die "refusing to share $PWD with the sandbox, it holds your home directory: cd into a project first (override: SCC_ALLOW_ANY_DIR=1)"
  ! scc_shares_own_files \
    || scc_die "refusing to share $PWD with the sandbox, it holds scc's own settings or program, which Claude could then change (override: SCC_ALLOW_ANY_DIR=1)"
  [[ "$PWD" != *:* ]] || scc_die "Docker cannot mount a path that contains ':', please rename $PWD"
  # A cloned repo can contain a link to anywhere.
  [[ "$PWD" == "$(pwd -P)" ]] || scc_warn "$PWD is a link, so the sandbox gets this folder: $(pwd -P)"
}

# The checks above are worth nothing if another session swapped the folder since:
# Docker looks the path up again.
scc_guard_workdir_unchanged() {
  [[ "$PWD" -ef . ]] || scc_die "$PWD was replaced while scc was starting, so nothing was shared. Go back into the folder and try again."
}

# Is this scc's launcher or Dockerfile, of any version? The first ones had a dash.
scc_is_ours() { head -n 5 "$1" 2>/dev/null | grep -qE '^# scc(:| —) sandboxed Claude Code$'; }

# Is this directory safe for uninstall to delete? It must look like an scc
# install, so a stray SCC_DIR=$HOME can never wipe the home directory.
scc_dir_is_scc_install() {
  case "$1" in ""|/|"$HOME"|"$HOME"/) return 1 ;; esac
  [[ -f "$1/lib/common.sh" && ( -f "$1/image/Dockerfile" || -f "$1/Dockerfile" ) ]]
}
