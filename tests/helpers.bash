# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# Shared bats helpers.

SCC_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"

# A private home, a project and the fake docker. Nothing touches the real ones.
scc_sandbox() {
  export HOME="$BATS_TEST_TMPDIR/home" SCC_STUB="$BATS_TEST_TMPDIR/stub"
  export PATH="$BATS_TEST_DIRNAME/stubs:/usr/bin:/bin"
  unset XDG_CONFIG_HOME XDG_STATE_HOME XDG_RUNTIME_DIR WAYLAND_DISPLAY DISPLAY SSH_AUTH_SOCK \
    CLAUDE_CODE_OAUTH_TOKEN GH_TOKEN HERDR_PANE_ID BIN_DIR FIREWALL_EXTRA_DOMAINS \
    "${!SCC_CONFIG@}" "${!SCC_ALLOW@}" SCC_DIR SCC_IMAGE SCC_VOLUME SCC_PROFILE SCC_FIREWALL \
    SCC_SSH_AGENT SCC_GITHUB SCC_CLIPBOARD SCC_SCREENSHOTS SCC_DOCKER_ARGS SCC_PIDS_LIMIT SCC_VERSION SCC_REPO
  export GIT_CONFIG_NOSYSTEM=1
  CONFIG="$HOME/.config/scc" STATE="$HOME/.local/state/scc" PROJECT="$HOME/proj"
  mkdir -p "$PROJECT" "$SCC_STUB/volumes"
  cd "$PROJECT"
  IMAGE_NAME="ghcr.io/sensitivewebuser/sandbox-claude-code:$(<"$SCC_ROOT/VERSION")"
}

# An scc that has been used before: image, volumes and a fresh update check.
scc_used() {
  echo "$IMAGE_NAME image id-current" > "$SCC_STUB/images"
  echo claude > "$SCC_STUB/volumes/scc-claude"
  echo login > "$SCC_STUB/volumes/scc-login"
  echo home > "$SCC_STUB/volumes/scc-home"
  mkdir -p "$STATE"; : > "$STATE/claude-checked"
}

scc() { bash "$SCC_ROOT/scc" "$@" < "${STDIN:-/dev/null}"; }

# Assertions on the last `docker run`, one argument per line.
ran()     { grep -qxF -- "$1" "$SCC_STUB/run"; }
not_ran() { [ -f "$SCC_STUB/run" ] && ! grep -qF -- "$1" "$SCC_STUB/run"; }
logged()  { grep -qE -- "$1" "$SCC_STUB/log"; }
not_logged() { [ ! -f "$SCC_STUB/log" ] || ! grep -qE -- "$1" "$SCC_STUB/log"; }

make_socket() {
  perl -MIO::Socket::UNIX -e 'IO::Socket::UNIX->new(Local=>$ARGV[0],Listen=>1) or die $!' "$1"
}
