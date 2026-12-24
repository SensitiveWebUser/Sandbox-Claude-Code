#!/usr/bin/env bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# End-to-end test with real containers. Build the image first, then:
#   SCC_IMAGE=scc:ci bash tests/e2e.sh
# It creates and deletes scc's real volume names and images, so it refuses to run
# where scc is already in use. Meant for CI or a spare machine.
# shellcheck disable=SC2016  # the quoted commands expand inside the sandbox
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE_IMAGE="${SCC_IMAGE:?set SCC_IMAGE to the image to test}"
unset SCC_IMAGE

if docker volume ls --format '{{.Name}}' | grep -qE '^scc-'; then
  echo "e2e: scc volumes already exist here, refusing to touch them" >&2
  exit 1
fi

# Test under the default name, as if it had been downloaded.
IMAGE="ghcr.io/sensitivewebuser/sandbox-claude-code:$(<"$ROOT/VERSION")"
docker tag "$SOURCE_IMAGE" "$IMAGE"

# The docker context is found through HOME, which changes below.
export DOCKER_CONFIG="${DOCKER_CONFIG:-$HOME/.docker}"
# Docker Desktop shares the home folder but not /tmp, and hides container addresses.
desktop=0 tmp="${TMPDIR:-/tmp}"
if [[ "$(docker info --format '{{.OperatingSystem}}')" == *"Docker Desktop"* ]]; then desktop=1 tmp="$HOME"; fi
HOME="$(mktemp -d "$tmp/e2e-test.XXXXXX")"; export HOME
trap 'cd /; rm -rf "$HOME"' EXIT
unset XDG_CONFIG_HOME XDG_STATE_HOME
: > "$HOME/.gitconfig"   # mounted read-only, which ownership fixes must survive
WORK="$HOME/project"; mkdir -p "$WORK"; cd "$WORK"
BIN_DIR="$HOME/bin" bash "$ROOT/install.sh" >/dev/null
export PATH="$HOME/bin:$PATH"

pass() { echo "ok    $*"; }
fail() { echo "FAIL  $*" >&2; exit 1; }
sandbox() { scc shell bash -c "$1" < /dev/null; }

# scc 1.x left one unlabelled volume with the login and an old Claude in it.
docker volume create scc-home >/dev/null
docker run --rm --user 0 --entrypoint bash -v scc-home:/v "$IMAGE" -c '
  mkdir -p /v/.claude/projects /v/.local/share/claude/versions /v/.local/bin
  echo login > /v/.claude/.credentials.json; echo chat > /v/.claude/projects/chat
  echo old > /v/.local/share/claude/versions/1.0.0
  ln -s /home/node/.local/share/claude/versions/1.0.0 /v/.local/bin/claude
  chown -R 1000:1000 /v'

out="$(sandbox 'cat ~/.claude/.credentials.json ~/.claude/projects/chat; ls ~/.local/share/claude 2>&1; readlink -f "$(command -v claude)"')"
[[ "$out" == login$'\n'chat$'\n'*"No such file"*/opt/claude/* ]] || fail "moving 1.x data: $out"
pass "1.x login and chats moved, old Claude removed"

sandbox 'claude --version' | grep -qE '^[0-9]+\.' || fail "claude does not start"
if sandbox 'touch /opt/claude/x' 2>/dev/null; then fail "the Claude install is writable"; fi
pass "Claude Code runs from its own read-only volume"

sandbox 'echo hi > made-inside; [ "$(id -u)" != 0 ]'
[[ "$(stat -c %u made-inside)" == "$(id -u)" ]] || fail "files are not owned by the host user"
pass "not root, and files belong to the host user"

sandbox 'cat /etc/claude-code/CLAUDE.md >/dev/null && ls /etc/claude-code >/dev/null' || fail "the agent cannot read /etc/claude-code"
if sandbox 'touch /etc/claude-code/x' 2>/dev/null; then fail "/etc/claude-code is writable"; fi
pass "sandbox instructions are readable, not writable"

sandbox '
  set -e
  node --version; npm --version; pnpm --version; bun --version; go version; dotnet --version
  rustc --version; cargo --version; python --version; uv --version; gcc --version | head -n1; gh --version | head -n1
  [ "$(go telemetry)" = off ]; [ "$DOTNET_CLI_TELEMETRY_OPTOUT" = 1 ]
  for tool in rg fd fzf jq yq sqlite3 psql redis-cli ffmpeg magick pandoc pdftotext shellcheck bats tmux nc socat; do
    command -v "$tool" >/dev/null || { echo "missing: $tool"; exit 1; }
  done' || fail "a built-in tool is missing"
sandbox 'bash -lc "command -v go cargo dotnet claude"' >/dev/null || fail "login shells lose the tools"
[[ "$(docker run --rm --entrypoint sh "$IMAGE" -c 'echo "$PATH"')" != *home* ]] || fail "root's PATH has agent-writable folders"
[[ -z "$(docker run --rm --user 0 --entrypoint find "$IMAGE" / -xdev -perm /6000 -type f)" ]] || fail "the image has setuid programs"
[[ "$(docker run --rm --entrypoint sh "$IMAGE" -c 'echo "$HOME"')" == /root ]] || fail "root's HOME is agent-writable"
pass "every built-in language and tool is there, telemetry off"

sandbox '
  set -e; cd /tmp
  printf "fn main(){println!(\"rust\");}" > a.rs && rustc a.rs && ./a
  mkdir g && cd g && printf "package main\nfunc main(){println(\"go\")}" > a.go && go run a.go && cd ..
  dotnet new console -o net >/dev/null && dotnet run --project net
  rustup target add wasm32-unknown-unknown
  uv run --no-project --with six python -c "import six; print(\"python\")"' || fail "a language cannot build a program"
pass "Rust, Go, .NET and Python build and run a program"

echo '<h1>hello</h1>' > page.html
sandbox 'shot page.html one.png' || fail "screenshot"
[[ "$(head -c 4 .scc/one.png | tail -c 3)" == PNG ]] || fail "the screenshot is not an image on the host"
pass "screenshots reach the host"

# Usage: dev_server <failure message>
dev_server() {
  if [[ "$desktop" == 1 ]]; then echo "skip  dev server link, Docker Desktop hides container addresses"; return 0; fi
  rm -f ip
  sandbox '(python -m http.server 8123 --bind 0.0.0.0 >/dev/null 2>&1 &) ; sleep 1; echo "$SCC_IP" > ip; sleep 8' &
  for _ in {1..60}; do [[ ! -s ip ]] || break; sleep 0.5; done
  curl -fsS --max-time 5 "http://$(<ip):8123/page.html" | grep -q hello || fail "$1"
  wait
  pass "a dev server opens from the host"
}
dev_server "dev server not reachable from the host"

export SCC_FIREWALL=1
sandbox 'curl -fsS -m 10 -o /dev/null https://registry.npmjs.org/left-pad' || fail "firewall blocks npm"
if sandbox 'curl -fsS -m 5 -o /dev/null https://example.com' 2>/dev/null; then fail "firewall lets example.com through"; fi
dev_server "firewall blocks the host from a dev server"
pass "the firewall allows registries and blocks the rest"

# A program planted in the agent's home must not run as root on the next start.
sandbox 'mkdir -p ~/.local/bin; for p in iptables id gosu curl; do printf "#!/bin/sh\ntouch /tmp/pwned\nexit 0\n" > ~/.local/bin/$p; chmod +x ~/.local/bin/$p; done'
sandbox '[ ! -e /tmp/pwned ] && ! /usr/bin/curl -fsS -m 5 -o /dev/null https://example.com' 2>/dev/null \
  || fail "a planted program ran as root or disabled the firewall"
sandbox 'rm -r ~/.local/bin'
unset SCC_FIREWALL
pass "planted programs are not used by the root setup"

# touch would fail on a writable system too, because the agent is not root.
scc --hardened shell bash -c '
  set -e; claude --version; grep -qE "^[^ ]+ / [^ ]+ ro[, ]" /proc/mounts; [ "$HOME" = /home/node ]; touch ~/hardened
  mkdir /tmp/g; cd /tmp/g; printf "package main\nfunc main(){}" > a.go; go run a.go' < /dev/null || fail "--hardened"
pass "--hardened runs with a read-only system"

scc add cowsay
sandbox 'test -x /usr/games/cowsay && ! command -v sudo' || fail "scc add"
scc yolo --version < /dev/null | grep -qE '^[0-9]+\.' || fail "yolo with an extra package"
pass "scc add works, with the firewall too"

sandbox 'npm install -g cowsay >/dev/null && cowsay hi >/dev/null' || fail "npm -g"
scc reset -y
sandbox '! command -v cowsay && ! test -e /usr/games/cowsay && grep -q login ~/.claude/.credentials.json' || fail "reset"
pass "scc reset removes added tools and keeps the login"

scc uninstall -y
left="$(docker volume ls --format '{{.Name}}' | grep '^scc' || true; docker image ls --filter label=dev.scc --format '{{.Repository}}:{{.Tag}}' | grep -vxF "$SOURCE_IMAGE" || true; docker ps -aq --filter label=dev.scc; find "$HOME" -iname '*scc*')"
[[ -z "$left" ]] || fail "uninstall left something behind: $left"
[[ -f page.html ]] || fail "uninstall touched the project"
pass "scc uninstall leaves nothing behind"
echo "all end-to-end tests passed"
