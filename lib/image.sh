# shellcheck shell=bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# lib/image.sh: get the scc image, and layer the user's extra packages on it.
# IMAGE and SCC_BUILD_DIR come from the dispatcher.
# shellcheck disable=SC2154,SC2034,SC2119,SC2120

SCC_PACKAGES_FILE="$SCC_CONFIG_DIR/packages"
SCC_BASE_IMAGE=""   # the image under the extra packages, when there are any

# The image's scc label, or failure if the image is not here.
scc_image_kind() {
  docker image inspect --format '{{index .Config.Labels "dev.scc"}}' "$1" 2>/dev/null
}

# scc_build [docker build flags...]
scc_build() {
  [[ -f "$SCC_BUILD_DIR/Dockerfile" ]] || scc_die "no Dockerfile in $SCC_BUILD_DIR, please reinstall scc"
  scc_info "building $IMAGE, this can take 10 minutes or more"
  docker build --pull "$@" -t "$IMAGE" "$SCC_BUILD_DIR" >&2 || return 1
  # Docker can print an empty line when it fails, and that would match any image.
  local id; id="$(docker image inspect --format '{{.Id}}' "$IMAGE")" || id=""
  if [[ -z "$id" ]]; then
    scc_err "the build finished, but Docker did not keep the image. If you use a custom buildx builder, unset BUILDX_BUILDER."
    return 1
  fi
  mkdir -p "$SCC_STATE_DIR"
  printf '%s\n' "$id" >> "$SCC_STATE_DIR/built-locally"
}

# Did scc_build make the current image? If not, a local name is the user's own.
scc_image_built_here() {
  local id; id="$(docker image inspect --format '{{.Id}}' "$IMAGE" 2>/dev/null)" || return 1
  grep -qxF -- "$id" "$SCC_STATE_DIR/built-locally" 2>/dev/null
}

# A name with a slash comes from a registry: pull it, or build it if that fails.
scc_fetch_image() {
  if [[ "$IMAGE" == */* ]]; then
    scc_info "downloading $IMAGE (several GB, only needed once per scc version)"
    ! docker pull "$IMAGE" >&2 || return 0
    scc_warn "download failed, building it here instead"
  fi
  scc_build || scc_die "the image could not be built, see the errors above"
}

scc_ensure_image() {
  local kind
  if ! kind="$(scc_image_kind "$IMAGE")"; then
    scc_fetch_image
    kind="$(scc_image_kind "$IMAGE" || true)"
  fi
  case "$kind" in
    image|extra) ;;
    *) scc_die "$IMAGE is not an scc 2 image. Remove 'image' from $SCC_CONFIG_FILE (or SCC_IMAGE) to use the default." ;;
  esac
}

scc_packages() { if [[ -f "$SCC_PACKAGES_FILE" ]]; then sort -u "$SCC_PACKAGES_FILE"; fi; }

# Point IMAGE at base + packages, building that layer if needed. The tag covers
# the base image's id, so a new base rebuilds the layer by itself.
scc_apply_packages() {
  local list="$1" id sum tag
  [[ -n "$list" ]] || return 0
  id="$(docker image inspect --format '{{.Id}}' "$IMAGE")"
  sum="$(printf '%s\n%s' "$id" "$list" | cksum)"
  tag="scc-extra:${sum%% *}"
  if ! scc_image_kind "$tag" >/dev/null; then
    scc_info "adding your packages to the image: ${list//$'\n'/ }"
    printf 'FROM %s\nLABEL dev.scc=extra\nUSER root\nRUN bash /usr/local/lib/scc/install-tools.sh packages %s\n' \
      "$IMAGE" "${list//$'\n'/ }" | docker build -t "$tag" - >&2 || return 1
  fi
  SCC_BASE_IMAGE="$IMAGE"
  IMAGE="$tag"
}

# Everything a run needs from images: IMAGE ends up ready to use.
scc_prepare_image() {
  scc_ensure_image
  scc_apply_packages "$(scc_packages)" \
    || scc_die "could not add your extra packages. See the list with 'scc add', drop one with 'scc remove <package>'"
}

# scc's images other than the current one and the base it is built on.
scc_old_images() {
  local current id name
  current="$(docker image inspect --format '{{.Id}}' "$IMAGE")"
  [[ -z "$SCC_BASE_IMAGE" ]] || current+=" $(docker image inspect --format '{{.Id}}' "$SCC_BASE_IMAGE")"
  while read -r id name; do
    [[ -z "$id" || "$current" == *"$id"* ]] || printf '%s\n' "$name"
  done < <(scc_list_images)
}

# Images in use are left alone.
scc_remove_image() { ! docker image rm "$1" >/dev/null 2>&1 || scc_info "removed old image $1"; }

scc_remove_old_images() { scc_each_line "$(scc_old_images)" scc_remove_image; }
