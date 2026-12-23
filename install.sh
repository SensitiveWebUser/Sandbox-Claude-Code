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

mkdir -p "$SCC_DIR" "$BIN_DIR"

# Copy beside the old directory, then swap, so a failed copy breaks nothing.
for d in lib image; do
    rm -rf "${SCC_DIR:?}/$d.new"
    cp -R "$SRC_DIR/$d" "$SCC_DIR/$d.new"
done
for d in lib image; do
    rm -rf "${SCC_DIR:?}/$d"
    mv "$SCC_DIR/$d.new" "$SCC_DIR/$d"
done
install -m 0644 "$SRC_DIR/VERSION" "$SCC_DIR/VERSION"
# Replaced by rename, because a running `scc update` is still reading the old one.
install -m 0755 "$SRC_DIR/scc" "$BIN_DIR/scc.new"
mv -f "$BIN_DIR/scc.new" "$BIN_DIR/scc"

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
