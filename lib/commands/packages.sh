# shellcheck shell=bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# lib/commands/packages.sh: `scc add` and `scc remove` extra Debian packages.
# SCC_PACKAGES_FILE comes from lib/image.sh.
# shellcheck disable=SC2154

# Build the image with a new package list, and keep the list only if that works.
scc_packages_save() {
  local list="$1" base="$IMAGE" tag
  scc_ensure_image
  scc_apply_packages "$list" || return 1
  mkdir -p "$(dirname "$SCC_PACKAGES_FILE")"
  if [[ -n "$list" ]]; then printf '%s\n' "$list" > "$SCC_PACKAGES_FILE"; else rm -f "$SCC_PACKAGES_FILE"; fi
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
  scc_packages_save "$({ scc_packages; printf '%s\n' "$@"; } | sort -u)" \
    || scc_die "that did not install, so nothing changed. Check the name at https://packages.debian.org (Debian 13, trixie)"
  scc_info "added: $*. Available in new sessions, in every project."
}

cmd_remove() {
  [[ $# -gt 0 ]] || scc_die "which package? See the list with: scc add"
  scc_packages_check "$@"
  local p list
  list="$(scc_packages)"
  for p in "$@"; do
    grep -qxF -- "$p" <<< "$list" || scc_die "'$p' is not one of your extra packages. See the list with: scc add"
    list="$(grep -vxF -- "$p" <<< "$list" || true)"
  done
  scc_packages_save "$list" || scc_die "could not rebuild without: $*"
  scc_info "removed: $*"
}
