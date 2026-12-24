#!/usr/bin/env bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# Installer: scc's files go to ~/.scc and the launcher to ~/.local/bin/scc.
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCC_DIR="${SCC_DIR:-$HOME/.scc}"
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"

for f in scc VERSION lib/ui.sh lib/common.sh lib/commands/help.sh image/Dockerfile; do
    [[ -f "$SRC_DIR/$f" ]] || { echo "install.sh: '$f' is missing next to install.sh" >&2; exit 1; }
done

# shellcheck source=lib/ui.sh
. "$SRC_DIR/lib/ui.sh"
# shellcheck source=lib/common.sh
. "$SRC_DIR/lib/common.sh"
scc_guard_os

# Never replace what is not ours. An interrupted install is, and may have only a
# copy of lib/.
if ! scc_dir_is_scc_install "$SCC_DIR" && ! scc_is_ours "$SCC_DIR/Dockerfile" \
    && ! grep -qs '^# scc: source-available' "$SCC_DIR"/{lib,lib.new,lib.old}/common.sh; then
    for f in lib image docker VERSION Dockerfile entrypoint.sh init-firewall.sh; do
        [[ ! -e "$SCC_DIR/$f" ]] \
            || scc_die "$SCC_DIR has a '$f' that is not from scc. Choose another folder with SCC_DIR."
    done
fi
if [[ -d "$BIN_DIR/scc" ]] || { [[ -e "$BIN_DIR/scc" ]] && ! scc_is_ours "$BIN_DIR/scc"; }; then
    scc_die "$BIN_DIR/scc is something else. Move it, or choose another folder with BIN_DIR."
fi

mkdir -p "$SCC_DIR" "$BIN_DIR"

PARTS=(lib image VERSION)
restore() {   # put back what an unfinished swap moved away
    local f
    for f in "${PARTS[@]}"; do
        # The launcher is swapped last. Once it is, the .old copies are only leftovers.
        if [[ -e "$BIN_DIR/scc.new" ]]; then
            if [[ -e "$SCC_DIR/$f.old" ]]; then rm -rf "${SCC_DIR:?}/$f"; mv "$SCC_DIR/$f.old" "$SCC_DIR/$f"
            elif [[ ! -e "$SCC_DIR/$f.new" ]]; then rm -rf "${SCC_DIR:?}/$f"; fi   # there was none before
        fi
        rm -rf "${SCC_DIR:?}/$f.new" "${SCC_DIR:?}/$f.old"
    done
    rm -f "$BIN_DIR/scc.new"
}
restore   # from an earlier run that was killed
trap restore EXIT

# Copy everything beside the old files, then swap, so a failure breaks nothing.
for f in "${PARTS[@]}"; do cp -R "$SRC_DIR/$f" "$SCC_DIR/$f.new"; done
install -m 0755 "$SRC_DIR/scc" "$BIN_DIR/scc.new"
for f in "${PARTS[@]}"; do
    [[ ! -e "$SCC_DIR/$f" ]] || mv "$SCC_DIR/$f" "$SCC_DIR/$f.old"
    mv "$SCC_DIR/$f.new" "$SCC_DIR/$f"
done
# Replaced by rename, because a running `scc update` is still reading the old one.
mv -f "$BIN_DIR/scc.new" "$BIN_DIR/scc"
trap - EXIT
rm -rf "$SCC_DIR/lib.old" "$SCC_DIR/image.old" "$SCC_DIR/VERSION.old" \
    || echo "install.sh: could not delete the old files in $SCC_DIR/*.old" >&2

# Files that only scc 1.x used.
rm -f "$SCC_DIR/Dockerfile" "$SCC_DIR/entrypoint.sh" "$SCC_DIR/init-firewall.sh"
rm -rf "${SCC_DIR:?}/docker"

echo "Installed scc $(<"$SCC_DIR/VERSION") to $BIN_DIR/scc"
case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *)
        echo
        echo "$BIN_DIR is not in your PATH yet. Add this to your shell's startup file:"
        echo "  export PATH=\"$BIN_DIR:\$PATH\"" ;;
esac
echo
echo "Next: cd into a project and run  scc"
echo "The first run downloads the tools (several GB) and signs you in."
