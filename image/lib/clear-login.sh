#!/bin/bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# Clear chats, settings and plugins from the login volume but stay signed in.
set -euo pipefail

DIR="${1:-/mnt/login}"
STATE="$DIR/.claude.json"

kept=""
if [[ -f "$STATE" && ! -L "$STATE" ]]; then
    kept="$(jq '{hasCompletedOnboarding: true}
        + with_entries(select(.key | IN("oauthAccount", "userID", "primaryApiKey", "customApiKeyResponses")))' "$STATE")" \
        || kept='{"hasCompletedOnboarding": true}'   # damaged, so start over
    owner="$(stat -c %u:%g "$STATE")"
fi
find "$DIR" -mindepth 1 ! -path "$DIR/.credentials.json" -delete
if [[ -n "$kept" ]]; then
    printf '%s\n' "$kept" > "$STATE"
    chown "$owner" "$STATE"
    chmod 600 "$STATE"
fi
