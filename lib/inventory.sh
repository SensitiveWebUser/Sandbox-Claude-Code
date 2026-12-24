# shellcheck shell=bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# lib/inventory.sh: find what scc created, for reset, update and uninstall.
# scc 2 labels everything it creates. Names are only for finding 1.x leftovers.
# SCC_DEFAULT_REPO_LC and VOLUME come from the dispatcher.
# shellcheck disable=SC2154

# scc_list_volumes [claude|login|home]. Fails if Docker does, because an empty list
# would look like there is nothing left. 1.x volumes, and ones the user restored,
# have no label. Those count by the names scc itself would use, no others.
scc_list_volumes() {
  local kind="${1:-}" all homes home marker
  all="$(docker volume ls --format '{{.Name}}')" || return 1
  homes="$(docker volume ls --filter label=dev.scc=home --format '{{.Name}}')" || return 1
  # shellcheck disable=SC2153  # VOLUME is set by scc_resolve
  homes+=$'\n'"$(grep -E '^scc-home(-[A-Za-z0-9_-]+)?$' <<< "$all" || true)"$'\n'"$VOLUME"
  for marker in "$SCC_STATE_DIR"/migrated-*; do homes+=$'\n'"${marker##*/migrated-}"; done
  {
    docker volume ls --filter "label=dev.scc${kind:+=$kind}" --format '{{.Name}}' || return 1
    {
      case "$kind" in ""|home) printf '%s\n' "$homes" ;; esac
      case "$kind" in ""|claude) echo "$SCC_CLAUDE_VOLUME" ;; esac
      case "$kind" in ""|login)
        echo scc-login
        while IFS= read -r home <&3; do
          if [[ -n "$home" ]]; then scc_login_volume "$home"; echo; fi
        done 3<<< "$homes" ;;
      esac
    } | grep . | { grep -xF -- "$all" || true; }
  } | sort -u
}

# For the lists that are shown before deleting.
scc_describe_volume() {  # $1=printf format $2=name
  local note=""
  [[ -n "$(scc_volume_kind "$2" || true)" ]] || note="  (no scc label, recognised by its name)"
  # shellcheck disable=SC2059  # the format is ours
  printf "$1" "$2$note"
}

# "<id> <name>" per image. Untagged ones are named by their id. The label is not
# proof here: an image the user builds FROM scc's inherits it. So only our own
# names (scc:tc-* is from 1.x) and the ids recorded by scc_build count.
scc_list_images() {
  local format='{{.ID}} {{.Repository}}:{{.Tag}}' ref built labelled
  built="$(grep . "$SCC_STATE_DIR/built-locally" 2>/dev/null || true)"   # no empty lines
  {
    for ref in "ghcr.io/$SCC_DEFAULT_REPO_LC" scc-extra 'scc:tc-*'; do
      docker image ls --no-trunc --filter "reference=$ref" --format "$format" || return 1
    done
    if [[ -n "$built" ]]; then
      labelled="$(docker image ls --no-trunc --filter label=dev.scc --format "$format")" || return 1
      grep -F -- "$built" <<< "$labelled" || true
    fi
  } | sort -u | awk '{ print $1, ($2 ~ /<none>/ ? $1 : $2) }'
}

# Stop our own update helper, then refuse to continue while sessions are open.
scc_require_no_sessions() {
  local helpers volumes volume ids=""
  helpers="$(docker ps -q --filter label=dev.scc=helper)"
  # shellcheck disable=SC2086  # one id per word
  [[ -z "$helpers" ]] || docker stop $helpers >/dev/null 2>&1 || true   # it may just have finished
  ids="$(docker ps -q --filter label=dev.scc=run)"
  volumes="$(scc_list_volumes "")"
  while IFS= read -r volume <&3; do
    [[ -z "$volume" ]] || ids+="$(docker ps -q --filter "volume=$volume")"
  done 3<<< "$volumes"
  [[ -z "$ids" ]] || scc_die "scc sessions are still open. Close them first (see them with: docker ps)"
}
