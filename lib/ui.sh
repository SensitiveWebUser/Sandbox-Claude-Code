# shellcheck shell=bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
#
# lib/ui.sh: pure-Bash rich-CLI helpers (zero deps). Honors NO_COLOR/non-tty.

if [[ -t 2 && -z "${NO_COLOR:-}" ]]; then
  SCC_C_RED=$'\033[31m'
  SCC_C_YELLOW=$'\033[33m'
  SCC_C_DIM=$'\033[2m'
  SCC_C_BOLD=$'\033[1m'
  SCC_C_RESET=$'\033[0m'
else
  SCC_C_RED='' SCC_C_YELLOW='' SCC_C_DIM='' SCC_C_BOLD='' SCC_C_RESET=''
fi

scc_has() { command -v "$1" >/dev/null 2>&1; }

# All logging goes to stderr so stdout stays clean for piping.
scc_err()  { printf '%sscc:%s %s\n' "$SCC_C_RED"    "$SCC_C_RESET" "$*" >&2; }
scc_warn() { printf '%sscc:%s %s\n' "$SCC_C_YELLOW" "$SCC_C_RESET" "$*" >&2; }
scc_info() { printf 'scc: %s\n' "$*" >&2; }

# These print to stdout, which can be a file while stderr is a terminal.
scc_styled()  { if [[ -t 1 ]]; then printf '%s%s%s' "$1" "$2" "$SCC_C_RESET"; else printf '%s' "$2"; fi; }
scc_heading() { scc_styled "$SCC_C_BOLD" "$*"; echo; }
scc_dim()     { scc_styled "$SCC_C_DIM"  "$*"; echo; }

# Ask a yes/no question on the terminal. Anything but yes, or no input, is no.
scc_confirm() {
  local reply=""
  printf 'scc: %s [y/N] ' "$1" >&2
  read -r reply || true
  case "$reply" in y|Y|yes|YES) return 0 ;; *) return 1 ;; esac
}
