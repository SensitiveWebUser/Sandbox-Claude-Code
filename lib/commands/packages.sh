# shellcheck shell=bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# lib/commands/packages.sh: `scc add` and `scc remove` extra Debian packages.
# SCC_PACKAGES_FILE comes from lib/image.sh.
# shellcheck disable=SC2154

# Build the image with a new package list, and keep the list only if that works.
scc_packages_save() {  # $1=new list $2=the list it was made from
  local list="$1" base="$IMAGE" tag tmp="$SCC_PACKAGES_FILE.tmp.$$"
  scc_ensure_image
  scc_apply_packages "$list" || return 1
  # The build can take minutes, long enough for another `scc add`.
  [[ "$(scc_packages)" == "$2" ]] \
    || scc_die "your package list was changed by another scc in the meantime. Nothing was changed here, please try again."
  # Explicit checks: set -e is off here, because the caller tests the result.
  if [[ -z "$list" ]]; then rm -f "$SCC_PACKAGES_FILE"
  else mkdir -p "$(dirname "$SCC_PACKAGES_FILE")" && printf '%s\n' "$list" > "$tmp" && mv -f "$tmp" "$SCC_PACKAGES_FILE"
  fi || { rm -f "$tmp"; scc_die "could not save $SCC_PACKAGES_FILE, so nothing changed. Check the permissions and free space."; }
  # Older layers are useless now. One still in use by a session stays for later.
  while IFS= read -r tag; do
    [[ -z "$tag" || "$tag" == "$IMAGE" ]] || docker image rm "$tag" >/dev/null 2>&1 || true
  done < <(docker image ls --filter reference=scc-extra --format '{{.Repository}}:{{.Tag}}')
  IMAGE="$base"
}

# Not ending in "-": apt reads "curl-" as a request to remove curl.
scc_packages_check() {
  local p
  for p in "$@"; do
    [[ "$p" =~ ^[a-z0-9][a-z0-9+.-]*[a-z0-9+.]$ ]] || scc_die "'$p' is not a Debian package name"
  done
}

cmd_add() {
  if [[ $# -eq 0 || "$1" == -h || "$1" == --help ]]; then
    if [[ -n "$(scc_packages)" ]]; then scc_heading "Your extra packages:"; scc_packages | sed 's/^/  /'
    else scc_info "no extra packages yet. Add one with: scc add <package>"; fi
    scc_dim "Search names at https://packages.debian.org (Debian 13, trixie)"
    return 0
  fi
  scc_packages_check "$@"
  local before; before="$(scc_packages)"
  scc_packages_save "$({ [[ -z "$before" ]] || printf '%s\n' "$before"; printf '%s\n' "$@"; } | sort -u)" "$before" \
    || scc_die "that did not install, so nothing changed. Check the name at https://packages.debian.org (Debian 13, trixie)"
  scc_info "added: $*. Available in new sessions, in every project."
}

cmd_remove() {
  [[ $# -gt 0 ]] || scc_die "which package? See the list with: scc add"
  scc_packages_check "$@"
  local p list before
  before="$(scc_packages)" list="$before"
  for p in "$@"; do
    grep -qxF -- "$p" <<< "$list" || scc_die "'$p' is not one of your extra packages. See the list with: scc add"
    list="$(grep -vxF -- "$p" <<< "$list" || true)"
  done
  scc_packages_save "$list" "$before" || scc_die "could not rebuild without: $*"
  scc_info "removed: $*"
}
