#!/usr/bin/env bats
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# The scripts that run inside the image, tested without a container.
load helpers

setup() {
  unset "${!SCC_@}" HOST_UID HOST_GID; SCC_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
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

# Runs a copy of the entrypoint as if by root, with every system path below $T.
# chown and gosu only write down what they were asked, and gosu runs the command.
run_entrypoint() {
  mkdir -p "$T/etc" "$T/lib" "$T/node/.claude/a" "$T/node/b/c"
  echo 'node:x:1000:1000::/home/node:/bin/bash' > "$T/etc/passwd"; echo 'node:x:1000:' > "$T/etc/group"
  fake id 'echo 0'; fake ip ':'
  fake chown 'shift 2; for f; do echo "chown $f"; case "$f" in */stuck) exit 1 ;; esac; done >> "$LOG"'
  fake gosu 'echo "gosu $*" >> "$LOG"; shift; exec "$@"'
  printf '#!/bin/sh\necho "seed HOME=$HOME" >> "$LOG"\n' > "$T/lib/seed-home.sh"
  printf '#!/bin/sh\necho firewall >> "$LOG"\n' > "$T/lib/init-firewall.sh"; chmod +x "$T/lib/"*
  sed -e "s|^export PATH=/usr/local/sbin.*|export PATH=\"$T/bin:$PATH\"|" -e "s|/usr/local/lib/scc|$T/lib|g" \
    -e "s|/usr/sbin/gosu|gosu|g" -e "s|/home/node|$T/node|g" -e "s|/etc/|$T/etc/|g" "$LIB/entrypoint.sh" > "$T/entrypoint.sh"
  LOG="$T/log" SCC_USER_HOME="$T/node" SCC_USER_PATH="$T/bin:$PATH" run sh "$T/entrypoint.sh" "$@"
}

@test "the agent gets its own user, home and nothing as root" {
  HOST_UID=501 HOST_GID=20 run_entrypoint sh -c 'echo "HOME=$HOME"'
  [ "$status" -eq 0 ]; [ "$output" = "HOME=$T/node" ]
  grep -q '^node:x:501:20:' "$T/etc/passwd"; grep -q '^node:x:20:' "$T/etc/group"
  grep -q "^gosu node env HOME=$T/node $T/lib/seed-home.sh" "$T/log"
  grep -q "^gosu node /usr/bin/env HOME=$T/node sh" "$T/log"
}

@test "with a read-only system the agent still gets its home" {
  fake touch 'exit 1'
  HOST_UID=501 HOST_GID=20 run_entrypoint true
  [ "$status" -eq 0 ]; grep -q "^gosu 501:20 /usr/bin/env HOME=$T/node true" "$T/log"
}

@test "the entrypoint refuses root, and root with a firewall even when allowed" {
  HOST_UID=0 run_entrypoint echo ran; [ "$status" -ne 0 ]; [[ "$output" != *ran* ]]
  SCC_ALLOW_ROOT=1 HOST_UID=0 HOST_GID=0 run_entrypoint echo ran; [ "$status" -eq 0 ]
  rm "$T/log"
  SCC_FIREWALL=1 SCC_ALLOW_ROOT=1 HOST_UID=0 run_entrypoint echo ran; [ "$status" -ne 0 ]; [ ! -e "$T/log" ]
}

@test "the firewall is up before the agent starts" {
  SCC_FIREWALL=1 HOST_UID=501 run_entrypoint true
  [ "$(grep -n '^firewall' "$T/log" | cut -d: -f1)" -lt "$(grep -n '^gosu' "$T/log" | head -n1 | cut -d: -f1)" ]
}

@test "an interrupted ownership fix is repeated, because the top folder comes last" {
  HOST_UID=4242 run_entrypoint true
  grep -qx "chown $T/node/b/c" "$T/log"; [ "$(grep '^chown' "$T/log" | tail -n1)" = "chown $T/node" ]
}

@test "a file whose owner cannot be changed does not stop scc" {
  mkdir -p "$T/node"; : > "$T/node/stuck"
  HOST_UID=4242 run_entrypoint echo ran
  [ "$status" -eq 0 ]; [[ "$output" == *"keep their old owner"*ran* ]]
  [ "$(grep '^chown' "$T/log" | tail -n1)" = "chown $T/node" ]
}

# Runs the firewall script with fake tools, on a machine where IPv6 is ($1=0) or
# is not ($1=1) in use.
run_firewall() {
  local tool
  fake iptables 'echo "v4 $*" >> "$LOG"'
  for tool in dig ip; do fake "$tool" ':'; done
  fake ipset 'echo "ipset $*" >> "$LOG"'
  # OPEN=1: the rules do not work. DOWN=1: nothing is reachable any more.
  # LIMITED=1: GitHub's API refuses, as it does on a shared address.
  fake curl 'case "$*" in *example.com*) [ -n "$OPEN" ] || exit 7 ;; *//github.com*) [ -z "$DOWN" ] || exit 7 ;; *api.github.com*) [ -z "$LIMITED" ] || exit 22; echo "{\"git\":[\"192.0.2.0/24\"]}" ;; esac'
  fake grep "case \"\$*\" in *if_inet6*) exit $1 ;; esac; exec /usr/bin/grep \"\$@\""
  LOG="$T/log" PATH="$T/bin:$PATH" run bash "$LIB/init-firewall.sh"
}

@test "the firewall closes IPv6 also when it is not in use yet" {
  fake ip6tables 'echo "$*" >> "$LOG"'
  run_firewall 1
  [ "$status" -eq 0 ]; grep -qx -- '-P OUTPUT DROP' "$T/log"
}

@test "the firewall aborts if IPv6 is in use and cannot be closed" {
  fake ip6tables 'exit 3'
  run_firewall 0; [ "$status" -ne 0 ]; [[ "$output" == *"could not close IPv6"* ]]
  run_firewall 1; [ "$status" -eq 0 ]
}

@test "the firewall aborts when it does not block, or blocks too much" {
  fake ip6tables ':'
  run_firewall 1; [ "$status" -eq 0 ]
  OPEN=1 run_firewall 1; [ "$status" -ne 0 ]; [[ "$output" == *"NOT blocked"* ]]
  DOWN=1 run_firewall 1; [ "$status" -ne 0 ]; [[ "$output" == *"unreachable"* ]]
  FIREWALL_EXTRA_DOMAINS=a.b,example.com run_firewall 1; [ "$status" -ne 0 ]
}

@test "the firewall uses GitHub's saved addresses only when the current ones are refused" {
  fake ip6tables ':'
  local saved; saved="$(jq -r '.git[0]' "$LIB/github.json")"
  run_firewall 1; [ "$status" -eq 0 ]
  grep -qF 'ipset add scc-allow 192.0.2.0/24' "$T/log"
  [ "$(grep -cF "ipset add scc-allow $saved " "$T/log")" = 0 ]
  LIMITED=1 run_firewall 1; [ "$status" -eq 0 ]; [[ "$output" == *"saved in the image"* ]]
  grep -qF "ipset add scc-allow $saved " "$T/log"
  LIMITED=1 OPEN=1 run_firewall 1; [ "$status" -ne 0 ]
}

@test "the image has GitHub's SSH keys and addresses, and the build does not ask the API" {
  local f="$LIB/github.json"
  jq -r '.ssh_keys[] | "github.com " + .' "$f" > "$T/known"
  ssh-keygen -lf "$T/known" | grep -qF 'SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU'
  jq -e '[.git, .api, .web, .packages, .pages] | all(length > 0)
    and (flatten | all(test("^[0-9]+([.][0-9]+){3}/([89]|[12][0-9]|3[0-2])$")))' "$f"
  run grep -F api.github.com "$LIB/install-tools.sh"; [ "$status" -eq 1 ]
}

@test "DNS works on a network with Docker's own resolver, and only there" {
  fake ip6tables ':'
  printf 'nameserver 127.0.0.11\n# ExtServers: [host(127.0.0.53) 10.0.0.2 fd00::1]\n' > "$T/resolv"
  SCC_RESOLV_CONF="$T/resolv" run_firewall 1
  [ "$status" -eq 0 ]
  [ "$(grep -oE -- '-d [0-9.]+ -p udp' "$T/log" | tr '\n' ' ')" = "-d 10.0.0.2 -p udp -d 127.0.0.11 -p udp " ]
}

@test "updating Claude keeps the version that was current, not a withdrawn newer one" {
  claude_root 2.1.10 2.1.9
  fake curl 'echo 9.0.0'
  SCC_PRUNE=1 PATH="$T/bin:$PATH" SCC_CLAUDE_ROOT="$R" run bash "$LIB/update-claude.sh"
  [ "$(ls "$R/.local/share/claude/versions" | tr '\n' ' ')" = "2.1.9 9.0.0 " ]
}

@test "a Claude update that changes nothing is not a success" {
  claude_root 2.1.10; printf '#!/bin/sh\n' > "$R/.local/share/claude/versions/2.1.10"
  fake curl 'echo 2.1.11'
  PATH="$T/bin:$PATH" SCC_CLAUDE_ROOT="$R" run bash "$LIB/update-claude.sh"
  [ "$status" -ne 0 ]; [[ "$output" == *"left 2.1.10"* ]]
}

@test "clearing chats keeps a sign-in with an API key" {
  mkdir -p "$T/l"; echo '{"primaryApiKey":"sk","projects":{}}' > "$T/l/.claude.json"
  run bash "$LIB/clear-login.sh" "$T/l"; [ "$(jq -r .primaryApiKey "$T/l/.claude.json")" = sk ]
}

@test "a screenshot saved into .scc/ by path still gets a folder git ignores" {
  mkdir -p "$T/p" "$T/mods/playwright"; cd "$T/p"; git init -q .
  echo 'exports.devices = {}; const page = new Proxy({}, { get: (_, k) => k === "screenshot" ? async (o) => require("fs").writeFileSync(o.path, "x") : async () => undefined });
    exports.chromium = { launch: async () => ({ newPage: async () => ({ on() {}, goto: page.goto, waitForLoadState: page.x, screenshot: page.screenshot }), close: page.x }) };' > "$T/mods/playwright/index.js"
  SCC_PROJECT="$PWD" NODE_PATH="$T/mods" PATH="$SCC_ROOT/image/bin:$PATH" run node "$LIB/shot.js" about:blank .scc/home.png
  [ "$status" -eq 0 ]; [ -e .scc/home.png ]; [ -e .scc/.made-by-scc ]; [ -z "$(git status --porcelain)" ]
}

@test "docker exec as root reads nothing from the agent's home" {
  grep -qE '^ENV HOME=/root ' "$SCC_ROOT/image/Dockerfile"; grep -qE ' SCC_USER_HOME=/home/node ' "$SCC_ROOT/image/Dockerfile"
}

@test "third-party workflow actions are pinned to a commit" {
  ! grep -rhE '^ *- uses:' "$SCC_ROOT/.github/workflows" | grep -vE '@[0-9a-f]{40}( |$)' || false
}
