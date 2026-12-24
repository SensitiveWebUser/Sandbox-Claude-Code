#!/usr/bin/env bats
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# What a session gets: capabilities, mounts, firewall, flags.
load helpers
setup() { scc_sandbox; scc_used; }

@test "a run drops all capabilities and adds back exactly six" {
  run scc -c
  [ "$status" -eq 0 ]
  ran --cap-drop; ran ALL
  [ "$(grep -A1 -x -- --cap-add "$SCC_STUB/run" | grep -v -- '^--' | sort | tr '\n' ' ')" = "CHOWN DAC_OVERRIDE FOWNER KILL SETGID SETUID " ]
  ran no-new-privileges:true; ran --pids-limit; ran 2048; ran --init; ran --rm
}

@test "only the project, gitconfig and scc's volumes are mounted" {
  : > "$HOME/.gitconfig"
  run scc
  [ "$(grep -A1 -x -- -v "$SCC_STUB/run" | grep -v -- '^-')" = "scc-home:/home/node
scc-login:/home/node/.claude
scc-claude:/opt/claude:ro
$PROJECT:$PROJECT
$HOME/.gitconfig:/home/node/.gitconfig:ro" ]
}

@test "arguments reach claude untouched" {
  run scc -p "two words" --model x
  [ "$(tail -n5 "$SCC_STUB/run")" = "claude
-p
two words
--model
x" ]
}

@test "plain runs are open, yolo has the firewall and skips permissions" {
  run scc; not_ran NET_ADMIN; not_ran SCC_FIREWALL
  run scc yolo -c
  ran NET_ADMIN; ran NET_RAW; ran SCC_FIREWALL=1; ran --dangerously-skip-permissions; ran -c
}

@test "--hardened works before or after the command and forces the firewall" {
  for args in "--hardened yolo" "yolo --hardened"; do
    # shellcheck disable=SC2086
    SCC_FIREWALL=0 run scc $args
    [ "$status" -eq 0 ]
    [[ "$output" == *"--hardened overrides firewall=off"* ]]
    ran --read-only; ran SCC_FIREWALL=1; ran /tmp:rw,nosuid,nodev,noexec
  done
}

@test "after -- everything goes to claude, even scc words and flags" {
  run scc -- yolo --hardened
  [ "$status" -eq 0 ]
  not_ran --read-only; not_ran NET_ADMIN; not_ran --dangerously
  ran yolo; ran --hardened
}

@test "SCC_FIREWALL overrides the settings" {
  mkdir -p "$CONFIG"; echo 'firewall = on' > "$CONFIG/config"
  run scc; ran SCC_FIREWALL=1
  SCC_FIREWALL=0 run scc; not_ran SCC_FIREWALL=1
}

@test "a misspelled firewall setting fails closed" {
  SCC_FIREWALL=onn run scc
  [[ "$output" == *"unknown firewall setting"* ]]
  ran SCC_FIREWALL=1
}

@test "host networking with the firewall is refused" {
  for args in "--network host" "--network  host" $'--net\thost' "--network=host" "--network name=host"; do
    SCC_DOCKER_ARGS="$args" run scc yolo
    [ "$status" -ne 0 ]
    [[ "$output" == *"host networking"* ]]
  done
  not_logged '^run '
}

@test "extra docker args are appended" {
  SCC_DOCKER_ARGS="--memory 8g" run scc
  ran --memory; ran 8g
}

@test "a profile gets its own login and home, and shares Claude Code" {
  run scc --profile work -c
  ran scc-home-work:/home/node; ran scc-login-work:/home/node/.claude; ran scc-claude:/opt/claude:ro
  [ "$(<"$SCC_STUB/volumes/scc-login-work")" = login ]
}

@test "bad profile names are rejected" {
  run scc --profile 'bad;name'; [ "$status" -ne 0 ]
  run scc --profile;            [ "$status" -ne 0 ]
}

@test "shell runs bash, or the given command" {
  run scc shell;            [ "$(tail -n1 "$SCC_STUB/run")" = bash ]
  run scc shell echo hello; [ "$(tail -n2 "$SCC_STUB/run" | tr '\n' ' ')" = "echo hello " ]
}

@test "remote needs a terminal" {
  run scc remote
  [ "$status" -ne 0 ]
  [[ "$output" == *"needs a terminal"* ]]
}

@test "docker is renamed to claude only inside a Herdr pane" {
  # The kernel shows a script's interpreter, so use a function to see `exec -a`.
  run bash -c 'exec() { echo "$@"; }; . "$1/lib/docker.sh"; HERDR_PANE_ID=1 scc_exec_docker img' _ "$SCC_ROOT"
  [[ "${lines[0]}" == "-a claude docker run img" ]]
  run bash -c 'exec() { echo "$@"; }; . "$1/lib/docker.sh"; scc_exec_docker img' _ "$SCC_ROOT"
  [[ "${lines[0]}" == "docker run img" ]]
}

@test "the project is remembered once, for uninstall" {
  run scc; run scc
  [ "$(<"$STATE/projects")" = "$PROJECT" ]
}

@test "refuses to share the home directory, / and paths with a colon" {
  cd "$HOME"; run scc; [ "$status" -ne 0 ]
  cd /;       run scc; [ "$status" -ne 0 ]
  cd "$HOME/.."; run scc; [ "$status" -ne 0 ]
  ln -s "$HOME" "$BATS_TEST_TMPDIR/link"
  cd "$BATS_TEST_TMPDIR/link"; run scc; [ "$status" -ne 0 ]
  cd "$HOME"; HOME="$BATS_TEST_TMPDIR/link" run scc; [ "$status" -ne 0 ]
  mkdir "$HOME/a:b"; cd "$HOME/a:b"; run scc; [ "$status" -ne 0 ]
  not_logged '^run '
}

@test "retired commands and flags name their replacement" {
  for word in rebuild self-update init trust profiles --with=python --ssh-agent --clipboard; do
    run scc "$word"
    [ "$status" -ne 0 ]
    [[ "$output" == *"scc update"* || "$output" == *"scc setup"* || "$output" == *"scc doctor"* || "$output" == *"scc add"* ]]
  done
  not_logged '^run '
}

@test "a repo's .scc.conf changes nothing" {
  printf 'firewall = on\nimage = evil\n' > .scc.conf
  run scc
  [[ "$output" == *"no longer used"* ]]
  not_ran SCC_FIREWALL=1; ran "$IMAGE_NAME"
}

@test "help and version work without docker" {
  PATH=/usr/bin:/bin run scc help
  [ "$status" -eq 0 ]; [[ "$output" == *"scc setup"* ]]
  PATH=/usr/bin:/bin run scc version
  [ "$output" = "scc $(<"$SCC_ROOT/VERSION")" ]
}

@test "every command says when a 1.x firewall setting is lost" {
  echo 'firewall = on' > .scc.conf
  for cmd in "" shell; do
    run scc $cmd
    [[ "$output" == *"scc setup firewall=on"* ]]
  done
  run scc yolo; [[ "$output" == *"no longer used"* && "$output" != *"no effect"* ]]
}

@test "--hardened alone has the firewall, read-only, and a folder to run builds in" {
  run scc --hardened
  ran SCC_FIREWALL=1; ran --read-only; ran TMPDIR=/var/tmp
  # Docker adds noexec by itself, and then nothing built there can run.
  ran "/var/tmp:rw,exec,nosuid,nodev"; ran "/tmp:rw,nosuid,nodev,noexec"
}

@test "docker_args cannot switch the firewall off" {
  SCC_DOCKER_ARGS="-e SCC_FIREWALL=0" run scc --hardened
  [ "$(grep '^SCC_FIREWALL=' "$SCC_STUB/run" | tail -n1)" = SCC_FIREWALL=1 ]
}

@test "file names in the project never become docker arguments" {
  : > 'NO_PROXY=x --privileged --pid=host'; : > --privileged
  for cmd in "" login shell; do
    # shellcheck disable=SC2086
    SCC_DOCKER_ARGS='-e NO_PROXY=* --label *' run scc $cmd
    [ "$status" -eq 0 ]; ran 'NO_PROXY=*'; ran '*'; not_ran --privileged
  done
  not_logged privileged
}

# As host root, which a fake id pretends.
as_root() {
  mkdir -p "$HOME/rootbin"; printf '#!/bin/sh\necho 0\n' > "$HOME/rootbin/id"; chmod +x "$HOME/rootbin/id"
  PATH="$HOME/rootbin:$PATH" run scc "$@"
}

@test "root is refused before anything is downloaded" {
  rm -r "$SCC_STUB/volumes" "$SCC_STUB/images"
  as_root; [ "$status" -ne 0 ]; [[ "$output" == *"refusing to run as root"* ]]
  not_logged '^(pull|run|build|volume create)'
}

@test "root needs the override, and never gets a firewall it could remove" {
  export SCC_ALLOW_ROOT=1
  as_root; [ "$status" -eq 0 ]; ran SCC_ALLOW_ROOT=1
  : > "$SCC_STUB/log"
  as_root yolo; [ "$status" -ne 0 ]; [[ "$output" == *"runs as root"* ]]; not_logged '^run '
}

@test "sessions carry scc's label, and the login token goes by name only" {
  CLAUDE_CODE_OAUTH_TOKEN=tok-secret run scc
  ran dev.scc=run; ran CLAUDE_CODE_OAUTH_TOKEN; not_ran tok-secret
}

@test "refuses to share scc's own settings, program or state" {
  mkdir -p "$CONFIG" "$HOME/.scc/lib" "$STATE" "$HOME/dotfiles"
  for dir in .config .config/scc .scc .scc/lib .local .local/state/scc; do
    cd "$HOME/$dir"; run scc
    [ "$status" -ne 0 ]; [[ "$output" == *"scc's own settings"* ]]
  done
  cd "$HOME/dotfiles"; run scc; [ "$status" -eq 0 ]
  : > scc.conf; ln -s "$HOME/dotfiles/scc.conf" "$CONFIG/config"
  run scc; [ "$status" -ne 0 ]
  SCC_ALLOW_ANY_DIR=1 run scc; [ "$status" -eq 0 ]
}

@test "refuses ~/.config even before scc has written anything there" {
  rm -rf "$CONFIG"; mkdir -p "$HOME/.config"; cd "$HOME/.config"
  run scc; [ "$status" -ne 0 ]
}

@test "a folder that is really a link says what is shared" {
  mkdir "$HOME/.ssh"; ln -s ../.ssh api; cd api
  run scc; [[ "$output" == *"gets this folder: $HOME/.ssh"* ]]
}

@test "a folder swapped while scc starts is not shared" {
  mkdir sub "$HOME/bin2"; cd sub
  printf '#!/bin/bash\nif [[ "$1 $2" == "image inspect" && ! -L "%s" ]]; then mv "%s" "%s.old"; ln -s "%s" "%s"; fi\nexec "%s" "$@"\n' \
    "$PROJECT/sub" "$PROJECT/sub" "$PROJECT/sub" "$HOME" "$PROJECT/sub" "$BATS_TEST_DIRNAME/stubs/docker" > "$HOME/bin2/docker"
  chmod +x "$HOME/bin2/docker"
  PATH="$HOME/bin2:$PATH" run scc
  [ "$status" -ne 0 ]; [[ "$output" == *"was replaced"* ]]; not_logged '^run '
}

@test "a volume of your own and --profile are not silently mixed" {
  mkdir -p "$CONFIG"; echo 'volume = mine' > "$CONFIG/config"
  run scc --profile work; [ "$status" -ne 0 ]; [[ "$output" == *"would not be used"* ]]
  run scc; ran mine:/home/node
}

@test "Ctrl-C stops scc, also when docker handles it" {
  mkdir "$HOME/bin2"; rm "$SCC_STUB/images"
  printf '#!/bin/bash\necho "$*" >> "%s/calls"\nif [[ "$1" == pull ]]; then trap "exit 130" INT; kill -INT 0; sleep 5; fi\nexec "%s" "$@"\n' \
    "$HOME" "$BATS_TEST_DIRNAME/stubs/docker" > "$HOME/bin2/docker"; chmod +x "$HOME/bin2/docker"
  # Its own process group with the default signal handling, like in a terminal.
  PATH="$HOME/bin2:$PATH" run script -qec "bash '$SCC_ROOT/scc'" /dev/null < /dev/null
  grep -q '^pull' "$HOME/calls"; ! grep -q '^build' "$HOME/calls" || false
}

@test "redirected help has no colour codes" {
  script -qec "bash '$SCC_ROOT/scc' help > '$HOME/out'" /dev/null < /dev/null
  grep -q 'scc setup' "$HOME/out"; ! grep -q $'\033' "$HOME/out" || false
}

@test "the launcher avoids syntax that Bash 3.2 on macOS cannot read" {
  # Extended patterns inside [[ ]] are a syntax error there, for every command.
  ! grep -nE '\[\[.*[@!?*+]\([a-z*|]+\)' "$SCC_ROOT/scc" "$SCC_ROOT"/lib/*.sh "$SCC_ROOT"/lib/commands/*.sh || false
}

@test "refuses a folder above a checkout, but not the checkout itself" {
  mkdir -p "$HOME/repos/scc"; cp -R "$SCC_ROOT"/{scc,VERSION,lib,image} "$HOME/repos/scc/"
  cd "$HOME/repos"; run bash scc/scc; [ "$status" -ne 0 ]; [[ "$output" == *"scc's own"* ]]
  cd scc; run bash ./scc; [ "$status" -eq 0 ]
  cd image; run bash ../scc; [ "$status" -eq 0 ]
}

@test "refuses the folder that an installed launcher links to" {
  bash "$SCC_ROOT/install.sh" >/dev/null; mkdir "$HOME/dotfiles"
  mv "$HOME/.local/bin/scc" "$HOME/dotfiles/scc"; ln -s "$HOME/dotfiles/scc" "$HOME/.local/bin/scc"
  cd "$HOME/dotfiles"; run "$HOME/.local/bin/scc"; [ "$status" -ne 0 ]; [[ "$output" == *"scc's own"* ]]
  cd "$PROJECT"; run "$HOME/.local/bin/scc"; [ "$status" -eq 0 ]
}
