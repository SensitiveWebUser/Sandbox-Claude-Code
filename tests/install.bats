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
  mkdir -p "$HOME/.scc/docker/toolchains"; printf '# syntax\n#\n# scc — sandboxed Claude Code\n' > "$HOME/.scc/Dockerfile"; : > "$HOME/.scc/entrypoint.sh"
  run bash "$SCC_ROOT/install.sh"
  [ "$status" -eq 0 ]
  [ "$(ls "$HOME/.scc" | tr '\n' ' ')" = "VERSION image lib " ]
}

@test "refuses an unconfigured placeholder repo" {
  SCC_REPO=OWNER/REPO SCC_VERSION=v1.2.3 run bash "$SCC_ROOT/install-remote.sh"
  [ "$status" -ne 0 ]; [[ "$output" == *"no repo configured"* ]]
}

@test "an install that cannot write the launcher changes nothing" {
  [ "$(id -u)" != 0 ] || skip "needs a normal user"
  run bash "$SCC_ROOT/install.sh"
  echo old > "$HOME/.scc/VERSION"; : > "$HOME/.scc/lib/old-module"
  chmod a-w "$HOME/.local/bin"
  run bash "$SCC_ROOT/install.sh"
  chmod u+w "$HOME/.local/bin"
  [ "$status" -ne 0 ]; [ "$(<"$HOME/.scc/VERSION")" = old ]; [ -e "$HOME/.scc/lib/old-module" ]
}

@test "never replaces files or a program that are not scc's" {
  mkdir -p "$HOME/tools/lib"; : > "$HOME/tools/lib/mine"
  SCC_DIR="$HOME/tools" run bash "$SCC_ROOT/install.sh"
  [ "$status" -ne 0 ]; [ -e "$HOME/tools/lib/mine" ]; [ ! -e "$HOME/.local/bin/scc" ]
  mkdir -p "$HOME/b1/scc" "$HOME/b2"; echo counter > "$HOME/b2/scc"
  for dir in b1 b2; do BIN_DIR="$HOME/$dir" run bash "$SCC_ROOT/install.sh"; [ "$status" -ne 0 ]; done
  [ "$(<"$HOME/b2/scc")" = counter ]
}

@test "an install killed at any point is repaired by the next one" {
  run bash "$SCC_ROOT/install.sh"; [ "$status" -eq 0 ]
  local d="$HOME/.scc" b="$HOME/.local/bin"
  # In the middle of the swap: lib moved away, the launcher not replaced yet.
  mv "$d/lib" "$d/lib.old"; cp -R "$d/image" "$d/image.new"; cp "$b/scc" "$b/scc.new"
  run bash "$SCC_ROOT/install.sh"; [ "$status" -eq 0 ]
  # While deleting the old copies: half of one is left, and must not come back.
  mkdir "$d/lib.old"; : > "$d/lib.old/ui.sh"
  run bash "$SCC_ROOT/install.sh"; [ "$status" -eq 0 ]
  [ "$(ls "$d" | tr '\n' ' ')" = "VERSION image lib " ]; [ "$(ls "$b")" = scc ]
  run "$b/scc" version; [ "$status" -eq 0 ]
}

@test "a swap that fails halfway puts the old version back" {
  run bash "$SCC_ROOT/install.sh"; : > "$HOME/.scc/lib/old-module"; echo old > "$HOME/.scc/VERSION"
  mkdir "$HOME/fake"; printf '#!/bin/bash\n[[ "$*" != *"image.new"* ]] || exit 1\nexec /usr/bin/mv "$@"\n' > "$HOME/fake/mv"; chmod +x "$HOME/fake/mv"
  PATH="$HOME/fake:$PATH" run bash "$SCC_ROOT/install.sh"
  [ "$status" -ne 0 ]; [ -e "$HOME/.scc/lib/old-module" ]; [ -d "$HOME/.scc/image" ]; [ "$(<"$HOME/.scc/VERSION")" = old ]
  [ ! -e "$HOME/.local/bin/scc.new" ]
}

@test "the latest release is found through GitHub's redirect" {
  mkdir "$HOME/fake"
  printf '#!/bin/bash\necho "$*" >> "%s/calls"\ncase "$*" in *releases/latest*) echo https://github.com/o/r/releases/tag/v9.8.7 ;; *) exit 22 ;; esac\n' "$HOME" > "$HOME/fake/curl"; chmod +x "$HOME/fake/curl"
  PATH="$HOME/fake:$PATH" run bash "$SCC_ROOT/install-remote.sh"
  [ "$status" -ne 0 ]; grep -q 'tags/v9.8.7.tar.gz' "$HOME/calls"
}

@test "a first install killed halfway can be repeated" {
  run bash "$SCC_ROOT/install.sh"
  local d="$HOME/.scc" b="$HOME/.local/bin"
  mv "$d/image" "$d/image.new"; mv "$d/VERSION" "$d/VERSION.new"; mv "$b/scc" "$b/scc.new"
  run bash "$SCC_ROOT/install.sh"; [ "$status" -eq 0 ]
  [ "$(ls "$d" | tr '\n' ' ')" = "VERSION image lib " ]; [ "$(ls "$b")" = scc ]
}

@test "a first install that fails leaves nothing behind" {
  mkdir "$HOME/fake"; printf '#!/bin/bash\n[[ "$*" != *"image.new"* ]] || exit 1\nexec /usr/bin/mv "$@"\n' > "$HOME/fake/mv"; chmod +x "$HOME/fake/mv"
  PATH="$HOME/fake:$PATH" run bash "$SCC_ROOT/install.sh"
  [ "$status" -ne 0 ]; [ -z "$(ls "$HOME/.scc")" ]; [ -z "$(ls "$HOME/.local/bin")" ]
}

@test "a download that is run next never follows a redirect to plain http" {
  local file lines
  for file in install-remote.sh lib/commands/update.sh image/lib/update-claude.sh; do
    lines="$(grep -E '^[^#]*curl -[a-zA-Z]*L' "$SCC_ROOT/$file")"
    [ -n "$lines" ]
    [ -z "$(grep -vF -- "--proto-redir '=https'" <<< "$lines")" ]
  done
}

@test "the workflows pin every action to a commit and leave no token on disk" {
  local dir="$SCC_ROOT/.github/workflows"
  [ -z "$(grep -hE '^ *(- )?uses:' "$dir"/*.yml | grep -vE '@[0-9a-f]{40}( |$)')" ]
  [ "$(cat "$dir"/*.yml | grep -c 'uses: actions/checkout@')" = "$(cat "$dir"/*.yml | grep -c 'persist-credentials: false')" ]
}
