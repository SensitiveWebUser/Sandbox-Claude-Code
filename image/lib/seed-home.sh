#!/bin/sh
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# First-run defaults for the home volumes. Never overwrites, never fails a run.
set -u

seed() {  # $1=file $2=content
    [ -e "$1" ] && return 0
    mkdir -p "$(dirname "$1")" 2>/dev/null && printf '%s\n' "$2" > "$1" 2>/dev/null
    return 0
}

seed "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.claude.json" '{"hasCompletedOnboarding": true}'
# Go has no environment switch for telemetry, only this file.
seed "$HOME/.config/go/telemetry/mode" off
