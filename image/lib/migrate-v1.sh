#!/bin/bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# One-time move from scc 1.x, which kept everything in one volume. Copies the
# login, settings and chats to their own volume, verifies the copy, and only then
# removes the originals and the old Claude Code install. Safe to run again.
set -euo pipefail

OLD="${1:-/mnt/home}" NEW="${2:-/mnt/login}"

if [[ -d "$OLD/.claude" ]]; then
    rsync -auc "$OLD/.claude/" "$NEW/"
    # A checksum dry run lists anything still missing or different in the copy,
    # except files that are newer there: those are from scc 2 and stay (-u).
    differences="$(rsync -aunc --out-format='%n' "$OLD/.claude/" "$NEW/")"
    if grep -qv '/$' <<< "${differences:-/}"; then
        echo "scc: the copied login data does not match, nothing was removed" >&2
        exit 1
    fi
    find "$OLD/.claude" -mindepth 1 -delete
fi
rm -rf "$OLD/.local/share/claude" "$OLD/.local/state/claude" "$OLD/.cache/claude"
rm -f "$OLD/.local/bin/claude"
