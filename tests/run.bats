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
