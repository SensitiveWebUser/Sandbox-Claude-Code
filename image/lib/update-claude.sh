#!/bin/bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# Install or update Claude Code in its own volume with Anthropic's installer.
# Runs in a short-lived container that has no project, login or home mounted.
# Prints "<old> <new>" on stdout; old is "none" on a first install.
set -euo pipefail

ROOT="${SCC_CLAUDE_ROOT:-/opt/claude}"
SCRATCH="$(mktemp -d)"
trap 'rm -rf "$SCRATCH"' EXIT
export HOME="$ROOT" CLAUDE_CONFIG_DIR="$SCRATCH/config"
unset DISABLE_UPDATES DISABLE_AUTOUPDATER

BIN="$ROOT/.local/bin/claude"
VERSIONS="$ROOT/.local/share/claude/versions"
LATEST_URL="https://downloads.claude.ai/claude-code-releases/latest"

die() { echo "scc: $*" >&2; exit 1; }
installed() {
    if [[ -x "$BIN" ]]; then basename "$(readlink -f "$BIN")"; else echo none; fi
}

exec 9> "$ROOT/.lock"
flock -w 600 9 || die "another Claude Code update is still running"

old="$(installed)"
latest="$(curl -fsSL --proto-redir '=https' --max-time 15 "$LATEST_URL")" || die "could not reach downloads.claude.ai"
[[ "$latest" =~ ^[0-9]+\.[0-9]+\.[0-9]+ ]] || die "unexpected answer from downloads.claude.ai"

# A damaged install cannot update itself, so it is replaced.
broken=0
if [[ "$old" != none ]] && ! "$BIN" --version >/dev/null 2>&1; then broken=1; fi

if [[ "$old" == none || "$broken" == 1 ]]; then
    curl -fsSL --proto-redir '=https' --max-time 60 https://claude.ai/install.sh -o "$SCRATCH/install.sh"
    [[ "$broken" == 0 ]] || rm -f "$BIN" "${VERSIONS:?}/$old"
    bash "$SCRATCH/install.sh" latest >&2
elif [[ "$old" != "$latest" ]]; then
    "$BIN" install latest --force >&2
    [[ "$(installed)" != "$old" ]] || die "Claude Code $latest is out, but the update left $old in place"
fi

"$BIN" --version >/dev/null || die "the installed Claude Code does not run"
new="$(installed)"

# Keep the current version and the one before it, which a session that is just
# starting may still use. The launcher asks for this only
# while no session is open, because a session breaks if its version disappears.
if [[ "${SCC_PRUNE:-0}" == 1 ]]; then
    skip=1   # without an update, the newest other one counts as the one before
    if [[ "$old" != "$new" && -e "$VERSIONS/$old" ]]; then skip=0; fi
    find "$VERSIONS" -mindepth 1 -maxdepth 1 -type f -printf '%f\n' \
        | { grep -vxF -e "$new" -e "$old" || true; } | sort -rV | tail -n "+$((skip + 1))" \
        | while IFS= read -r stale; do rm -f "${VERSIONS:?}/$stale"; done
fi
rm -rf "$ROOT/.claude" "$ROOT/.cache"

printf '%s %s\n' "$old" "$new"
