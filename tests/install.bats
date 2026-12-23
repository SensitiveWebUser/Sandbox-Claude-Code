#!/usr/bin/env bats
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# install-remote.sh (from a local tarball) and install.sh.
load helpers
setup() { scc_sandbox; }

package() {  # $1=directory to fill
  cp -R "$SCC_ROOT"/{scc,install.sh,VERSION,lib,image} "$1/"
}

@test "installs from a GitHub-style tarball" {
  mkdir -p "$HOME/t/scc-9"; package "$HOME/t/scc-9"
  tar -C "$HOME/t" -czf "$HOME/t.tgz" scc-9
  SCC_TARBALL_URL="file://$HOME/t.tgz" run bash "$SCC_ROOT/install-remote.sh"
  [ "$status" -eq 0 ]
  [ -x "$HOME/.local/bin/scc" ]
  [ -f "$HOME/.scc/image/Dockerfile" ]; [ -x "$HOME/.scc/image/lib/entrypoint.sh" ]
  run "$HOME/.local/bin/scc" version
  [ "$output" = "scc $(<"$SCC_ROOT/VERSION")" ]
}

@test "installing over 1.x removes its leftover files" {
  mkdir -p "$HOME/.scc/docker/toolchains"; : > "$HOME/.scc/Dockerfile"; : > "$HOME/.scc/entrypoint.sh"
  run bash "$SCC_ROOT/install.sh"
  [ "$status" -eq 0 ]
  [ "$(ls "$HOME/.scc" | tr '\n' ' ')" = "VERSION image lib " ]
}

@test "refuses an unconfigured placeholder repo" {
  SCC_REPO=OWNER/REPO SCC_VERSION=v1.2.3 run bash "$SCC_ROOT/install-remote.sh"
  [ "$status" -ne 0 ]; [[ "$output" == *"no repo configured"* ]]
}
