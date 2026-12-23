# shellcheck shell=bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# lib/inventory.sh: find what scc created, for reset, update and uninstall.
# scc 2 labels everything it creates. Names are only for finding 1.x leftovers.
# SCC_DEFAULT_REPO_LC and VOLUME come from the dispatcher.
# shellcheck disable=SC2154

# scc_list_volumes [claude|login|home]
scc_list_volumes() {
  local kind="${1:-}" names="claude|login|home" marker all
  all="$(docker volume ls --format '{{.Name}}')"
  [[ -z "$kind" ]] || names="$kind"
  {
    docker volume ls --filter "label=dev.scc${kind:+=$kind}" --format '{{.Name}}'
    grep -E "^scc-($names)(-[A-Za-z0-9_-]+)?\$" <<< "$all" || true
    # 1.x volumes with a custom name have no label: the configured and moved ones.
    if [[ -z "$kind" || "$kind" == home ]]; then
      # shellcheck disable=SC2153  # VOLUME is set by scc_resolve
      for marker in "migrated-$VOLUME" "$SCC_STATE_DIR"/migrated-*; do
        marker="${marker##*/}"
        grep -xF -- "${marker#migrated-}" <<< "$all" || true
      done
    fi
  } | sort -u
}

# "<id> <name>" per image. Untagged ones are named by their id. The label is not
# proof here: an image the user builds FROM scc's inherits it. So only our own
# names (scc:tc-* is from 1.x) and the ids recorded by scc_build count.
scc_list_images() {
  local format='{{.ID}} {{.Repository}}:{{.Tag}}' ref
  {
    for ref in "ghcr.io/$SCC_DEFAULT_REPO_LC" scc-extra 'scc:tc-*'; do
      docker image ls --no-trunc --filter "reference=$ref" --format "$format"
    done
    if scc_marked built-locally; then
      docker image ls --no-trunc --filter label=dev.scc --format "$format" \
        | grep -F -f "$SCC_STATE_DIR/built-locally" || true
    fi
  } | sort -u | awk '{ print $1, ($2 ~ /<none>/ ? $1 : $2) }'
}

# Stop our own update helper, then refuse to continue while sessions are open.
scc_require_no_sessions() {
  local helpers volume ids=""
  helpers="$(docker ps -q --filter label=dev.scc=helper)"
  # shellcheck disable=SC2086  # one id per word
  [[ -z "$helpers" ]] || docker stop $helpers >/dev/null
  ids="$(docker ps -q --filter label=dev.scc=run)"
  while IFS= read -r volume; do
    [[ -n "$volume" ]] && ids+="$(docker ps -q --filter "volume=$volume")"
  done < <(scc_list_volumes)
  [[ -z "$ids" ]] || scc_die "scc sessions are still open. Close them first (see them with: docker ps)"
}
