#!/usr/bin/env bats
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# The scripts that run inside the image, tested without a container.
load helpers

setup() {
  LIB="$SCC_ROOT/image/lib"
  T="$BATS_TEST_TMPDIR"; mkdir -p "$T/bin"
}

fake() { printf '#!/bin/bash\n%s\n' "$2" > "$T/bin/$1"; chmod +x "$T/bin/$1"; }

@test "the image starts as root, or the entrypoint could not raise the firewall" {
  [ "$(grep -E '^USER ' "$SCC_ROOT/image/Dockerfile" | tail -n1)" = "USER root" ]
}

@test "entrypoint refuses to run without the firewall it was asked for" {
  [ "$(id -u)" != 0 ] || skip "needs a normal user"
  SCC_FIREWALL=1 run sh "$LIB/entrypoint.sh" echo ran
  [ "$status" -ne 0 ]; [[ "$output" != *ran* ]]
  run sh "$LIB/entrypoint.sh" echo ran
  [ "$status" -eq 0 ]; [ "$output" = ran ]
}

@test "entrypoint never uses the agent-writable PATH or HOME as root" {
  # Both must be replaced before the first external command, which is `id`.
  local line_path line_home line_id
  line_path="$(grep -n '^export PATH=/usr/local/sbin' "$LIB/entrypoint.sh" | cut -d: -f1)"
  line_home="$(grep -n '^export HOME=/root' "$LIB/entrypoint.sh" | cut -d: -f1)"
  line_id="$(grep -n 'id -u' "$LIB/entrypoint.sh" | head -n1 | cut -d: -f1)"
  [ "$line_path" -lt "$line_id" ]; [ "$line_home" -lt "$line_id" ]
}

@test "the image PATH, which docker exec gives to root, has no agent-writable folder" {
  local path; path="$(grep -oE '^ +PATH=[^ ]+' "$SCC_ROOT/image/Dockerfile")"
  [ -n "$path" ]; [[ "$path" != */home/* && "$path" != */opt/claude* ]]
}

@test "the agent still gets its own folders in PATH" {
  [ "$(id -u)" != 0 ] || skip "needs a normal user"
  SCC_USER_PATH="/opt/claude/.local/bin:$PATH" run sh "$LIB/entrypoint.sh" sh -c 'echo "$PATH"'
  [[ "$output" == /opt/claude/.local/bin:* ]]
}

claude_root() {  # a volume with the given versions, the last one current
  R="$T/claude"; mkdir -p "$R/.local/share/claude/versions" "$R/.local/bin"
  local v
  for v in "$@"; do
    printf '#!/bin/bash\nif [[ "$1" == install ]]; then cp "$0" "%s/.local/share/claude/versions/9.0.0"; ln -sf "%s/.local/share/claude/versions/9.0.0" "%s/.local/bin/claude"; fi\n' "$R" "$R" "$R" \
      > "$R/.local/share/claude/versions/$v"
    chmod +x "$R/.local/share/claude/versions/$v"
    ln -sf "$R/.local/share/claude/versions/$v" "$R/.local/bin/claude"
  done
}

@test "updating Claude keeps the new version and one before it" {
  claude_root 2.1.8 2.1.9 2.1.10
  fake curl 'echo 9.0.0'
  SCC_PRUNE=1 PATH="$T/bin:$PATH" SCC_CLAUDE_ROOT="$R" run bash "$LIB/update-claude.sh"
  [ "$status" -eq 0 ]; [ "${lines[-1]}" = "2.1.10 9.0.0" ]
  [ "$(ls "$R/.local/share/claude/versions" | tr '\n' ' ')" = "2.1.10 9.0.0 " ]
}

@test "updating Claude deletes nothing unless told no session is open" {
  claude_root 2.1.8 2.1.9 2.1.10
  fake curl 'echo 9.0.0'
  PATH="$T/bin:$PATH" SCC_CLAUDE_ROOT="$R" run bash "$LIB/update-claude.sh"
  [ "$(ls "$R/.local/share/claude/versions" | wc -l)" = 4 ]
}

@test "no Claude download when it is already current" {
  claude_root 2.1.10
  fake curl 'echo 2.1.10'
  PATH="$T/bin:$PATH" SCC_CLAUDE_ROOT="$R" run bash "$LIB/update-claude.sh"
  [ "$output" = "2.1.10 2.1.10" ]
}

@test "an offline Claude update fails and keeps the installed version" {
  claude_root 2.1.10
  fake curl 'exit 6'
  PATH="$T/bin:$PATH" SCC_CLAUDE_ROOT="$R" run bash "$LIB/update-claude.sh"
  [ "$status" -ne 0 ]; [ -x "$R/.local/bin/claude" ]
}

old_home() {
  O="$T/old" N="$T/new"
  mkdir -p "$O/.claude/projects" "$O/.local/share/claude/versions" "$O/.local/bin" "$O/.config" "$N"
  echo secret > "$O/.claude/.credentials.json"; echo chat > "$O/.claude/projects/c"
  : > "$O/.local/share/claude/versions/1"; : > "$O/.local/bin/claude"; : > "$O/.config/keep"
}

@test "the 1.x move copies the login, then removes the originals and old Claude" {
  command -v rsync >/dev/null || skip "rsync is not installed"
  old_home
  run bash "$LIB/migrate-v1.sh" "$O" "$N"
  [ "$status" -eq 0 ]
  [ "$(<"$N/.credentials.json")" = secret ]; [ "$(<"$N/projects/c")" = chat ]
  [ -z "$(ls -A "$O/.claude")" ]; [ ! -e "$O/.local/share/claude" ]; [ ! -e "$O/.local/bin/claude" ]
  [ -e "$O/.config/keep" ]
  echo newer > "$N/projects/c"
  run bash "$LIB/migrate-v1.sh" "$O" "$N"
  [ "$status" -eq 0 ]; [ "$(<"$N/projects/c")" = newer ]
}

@test "the 1.x move removes nothing when the copy is incomplete or fails" {
  old_home
  fake rsync 'case "$*" in *-aunc*) echo projects/c ;; esac'
  PATH="$T/bin:$PATH" run bash "$LIB/migrate-v1.sh" "$O" "$N"
  [ "$status" -ne 0 ]; [ -e "$O/.claude/.credentials.json" ]; [ -e "$O/.local/bin/claude" ]
  fake rsync 'case "$*" in *-aunc*) exit 23 ;; esac'
  PATH="$T/bin:$PATH" run bash "$LIB/migrate-v1.sh" "$O" "$N"
  [ "$status" -ne 0 ]; [ -e "$O/.claude/.credentials.json" ]
}

@test "a repeated 1.x move adds new chats and keeps newer files" {
  command -v rsync >/dev/null || skip "rsync is not installed"
  old_home; echo old > "$O/.claude/settings.json"; touch -d '1 day ago' "$O/.claude/settings.json"
  echo newer > "$N/settings.json"
  run bash "$LIB/migrate-v1.sh" "$O" "$N"
  [ "$status" -eq 0 ]; [ "$(<"$N/settings.json")" = newer ]; [ -e "$N/projects/c" ]
}

@test "clearing chats works when the state file is damaged" {
  mkdir -p "$T/l/projects"; echo '{"oauth' > "$T/l/.claude.json"; echo x > "$T/l/.credentials.json"
  run bash "$LIB/clear-login.sh" "$T/l"
  [ "$status" -eq 0 ]; [ ! -e "$T/l/projects" ]; [ -e "$T/l/.credentials.json" ]
  jq -e .hasCompletedOnboarding "$T/l/.claude.json"
}

@test "a damaged Claude install is replaced" {
  claude_root 2.1.10
  printf '#!/bin/sh\nexit 1\n' > "$R/.local/share/claude/versions/2.1.10"
  fake curl 'case "$*" in
    *install.sh*) for out; do :; done
      echo "[ ! -e $R/.local/share/claude/versions/2.1.10 ] || exit 9
        printf \"#!/bin/sh\n\" > $R/.local/share/claude/versions/2.1.10; chmod +x $R/.local/share/claude/versions/2.1.10
        ln -s $R/.local/share/claude/versions/2.1.10 $R/.local/bin/claude" > "$out" ;;
    *) echo 2.1.10 ;; esac'
  export R; PATH="$T/bin:$PATH" SCC_CLAUDE_ROOT="$R" run bash "$LIB/update-claude.sh"
  [ "$status" -eq 0 ]; "$R/.local/bin/claude" --version
}

@test "clearing chats keeps the sign-in and nothing else" {
  L="$T/login"; mkdir -p "$L/projects/a" "$L/plugins"
  echo secret > "$L/.credentials.json"; echo x > "$L/projects/a/chat"
  echo '{"oauthAccount":{"id":1},"userID":"u","projects":{"p":1},"mcpServers":{}}' > "$L/.claude.json"
  run bash "$LIB/clear-login.sh" "$L"
  [ "$status" -eq 0 ]
  [ "$(ls -A "$L" | tr '\n' ' ')" = ".claude.json .credentials.json " ]
  [ "$(jq -cS . "$L/.claude.json")" = '{"hasCompletedOnboarding":true,"oauthAccount":{"id":1},"userID":"u"}' ]
}

@test "seeding adds defaults, and never overwrites" {
  HOME="$T/h" CLAUDE_CONFIG_DIR="$T/h/.claude" run sh "$LIB/seed-home.sh"
  [ "$status" -eq 0 ]; [ "$(<"$T/h/.config/go/telemetry/mode")" = off ]
  echo mine > "$T/h/.claude/.claude.json"
  HOME="$T/h" CLAUDE_CONFIG_DIR="$T/h/.claude" run sh "$LIB/seed-home.sh"
  [ "$(<"$T/h/.claude/.claude.json")" = mine ]
}

@test "the output folder ignores itself in git" {
  cd "$T"; git init -q repo; cd repo
  SCC_PROJECT="$PWD" run sh "$SCC_ROOT/image/bin/scc-outdir"
  [ "$output" = "$PWD/.scc" ]
  [ -z "$(git status --porcelain)" ]
}

@test "a .scc folder the project already had is never marked as scc's" {
  mkdir -p "$T/own/.scc"; echo mine > "$T/own/.scc/notes"
  SCC_PROJECT="$T/own" run sh "$SCC_ROOT/image/bin/scc-outdir"
  [ "$output" = "$T/own/.scc" ]; [ "$(ls -A "$T/own/.scc")" = notes ]
}

# Runs the build's fetch with a curl that adds one byte per call, up to $1 bytes,
# and succeeds once 30 are there. $2 is the expected checksum.
run_fetch() {
  { echo 'set -euo pipefail; sleep() { :; }'; sed -n '/^fetch() {/,/^}/p' "$LIB/install-tools.sh"
    echo 'curl() { local f="${*: -1}"; [ "$(cat "$f" 2>/dev/null | wc -c)" -ge "$MAX" ] || printf x >> "$f"; [ "$(wc -c < "$f")" -ge 30 ]; }'
    echo 'fetch http://x sha256 "$SUM" out'; } > "$T/fetch.sh"
  mkdir -p "$T/partial" "$T/out"
  MAX="$1" SUM="$2" PARTIAL="$T/partial" TMP="$T/out" run bash "$T/fetch.sh"
}

@test "a build download resumes while it grows, and stops when it does not" {
  local sum; sum="$(printf 'x%.0s' {1..30} | sha256sum | cut -d' ' -f1)"
  run_fetch 30 "$sum"; [ "$status" -eq 0 ]; [ "$(wc -c < "$T/out/out")" = 30 ]
  run_fetch 7 "$sum";  [ "$status" -ne 0 ]; [[ "$output" == *"could not download"* ]]
  run_fetch 30 "${sum/[0-9a-f]/z}"; [ "$status" -ne 0 ]; [[ "$output" == *"checksum mismatch"* ]]
  [ -z "$(ls "$T/partial")" ]
}

@test "every pinned download has a checksum for both CPU types" {
  local name
  for name in NODE BUN GO UV RUSTUP GH; do
    [ "$(grep -cE "^${name}_SHA256_(amd64|arm64)=[0-9a-f]{64}$" "$SCC_ROOT/image/versions.env")" = 2 ]
  done
  [ "$(grep -cE '^DOTNET_SHA512_(amd64|arm64)=[0-9a-f]{128}$' "$SCC_ROOT/image/versions.env")" = 2 ]
}
