#!/usr/bin/env bats
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# Image, volumes, Claude Code install, extra packages and the 1.x move.
load helpers
setup() { scc_sandbox; }

@test "first run downloads the image, creates labelled volumes, installs Claude" {
  run scc
  [ "$status" -eq 0 ]
  logged "^pull $IMAGE_NAME"
  [ "$(cat "$SCC_STUB"/volumes/{scc-claude,scc-home,scc-login} | tr '\n' ' ')" = "claude home login " ]
  logged '^run .*--user node -e SCC_PRUNE=1 -v scc-claude:/opt/claude --entrypoint /usr/local/lib/scc/update-claude.sh'
}

@test "the Claude installer container gets no project, login, home or capability" {
  run scc
  local line; line="$(grep update-claude.sh "$SCC_STUB/log")"
  [[ "$line" == *"--cap-drop ALL"* && "$line" != *cap-add* ]]
  [[ "$line" != *scc-home* && "$line" != *scc-login* && "$line" != *"$PROJECT"* ]]
}

@test "a failed Claude install leaves nothing half-installed" {
  echo 'update-claude' > "$SCC_STUB/fail"
  run scc
  [ "$status" -ne 0 ]
  [ ! -e "$SCC_STUB/volumes/scc-claude" ]
}

@test "Claude is checked in the background once a day" {
  scc_used
  run scc; not_logged update-claude
  touch -d '2 days ago' "$STATE/claude-checked"
  run scc; logged '^run .*--detach.*'
  : > "$SCC_STUB/log"
  run scc; not_logged update-claude
}

@test "an interrupted first install is finished, not skipped" {
  scc_used; rm "$STATE/claude-checked"
  run scc
  [ "$status" -eq 0 ]; logged update-claude; not_logged 'detach.*update-claude'
  [ -e "$STATE/claude-checked" ]
}

@test "old Claude versions are pruned only while no session is open" {
  scc_used; rm "$STATE/claude-checked"; run scc; logged 'SCC_PRUNE=1'
  : > "$SCC_STUB/log"; : > "$SCC_STUB/sessions"; rm "$STATE/claude-checked"
  run scc; logged 'SCC_PRUNE=0'
}

@test "being offline for the daily check does not stop a run" {
  scc_used; touch -d '2 days ago' "$STATE/claude-checked"; echo 'update-claude' > "$SCC_STUB/fail"
  run scc
  [ "$status" -eq 0 ]; ran claude
}

@test "a failed download falls back to a local build" {
  echo '^pull' > "$SCC_STUB/fail"
  run scc
  [ "$status" -eq 0 ]; logged "^build .*-t $IMAGE_NAME"
}

@test "a failed build stops with a message" {
  echo '^(pull|build)' > "$SCC_STUB/fail"
  run scc
  [ "$status" -ne 0 ]; [[ "$output" == *"could not be built"* ]]; not_logged '^run'
}

@test "an scc 1.x image is refused" {
  echo "old/scc:latest - id-old" > "$SCC_STUB/images"
  SCC_IMAGE=old/scc:latest run scc
  [ "$status" -ne 0 ]; [[ "$output" == *"not an scc 2 image"* ]]
}

@test "1.x data is moved once, and the old volume is kept" {
  scc_used; rm "$SCC_STUB/volumes/scc-login"; echo > "$SCC_STUB/volumes/scc-home"
  run scc
  [ "$status" -eq 0 ]
  logged 'scc-home:/mnt/home -v scc-login:/mnt/login .*migrate-v1'
  [ -e "$SCC_STUB/volumes/scc-home" ]
  : > "$SCC_STUB/log"
  run scc; not_logged migrate-v1
}

@test "a failed move stops the run and is tried again" {
  scc_used; echo > "$SCC_STUB/volumes/scc-home"; echo migrate-v1 > "$SCC_STUB/fail"
  run scc
  [ "$status" -ne 0 ]; [[ "$output" == *"nothing was lost"* ]]
  rm "$SCC_STUB/fail"; : > "$SCC_STUB/log"
  run scc; [ "$status" -eq 0 ]; logged migrate-v1
}

@test "1.x data is not moved while a session is open" {
  scc_used; echo > "$SCC_STUB/volumes/scc-home"; : > "$SCC_STUB/sessions"
  run scc
  [ "$status" -ne 0 ]; not_logged migrate-v1
}

@test "add builds a layer and later runs use it" {
  scc_used
  run scc add htop libpq-dev
  [ "$status" -eq 0 ]
  grep -qx "FROM $IMAGE_NAME" "$SCC_STUB/dockerfile"
  grep -q 'packages htop libpq-dev$' "$SCC_STUB/dockerfile"
  : > "$SCC_STUB/log"
  run scc
  grep -q '^scc-extra:' "$SCC_STUB/run"; not_logged '^build'
}

@test "the layer is rebuilt when the base image changes" {
  scc_used; run scc add htop
  sed -i 's/id-current/id-newer/' "$SCC_STUB/images"; : > "$SCC_STUB/log"
  run scc; logged '^build'
}

@test "a package that does not install changes nothing" {
  scc_used; run scc add htop
  echo '^build' > "$SCC_STUB/fail"
  run scc add nosuchthing
  [ "$status" -ne 0 ]
  [ "$(<"$CONFIG/packages")" = htop ]
}

@test "package names cannot carry options or shell code" {
  scc_used
  for bad in '--allow-untrusted' 'a;id' 'A' '$(id)'; do run scc add "$bad"; [ "$status" -ne 0 ]; done
  not_logged '^build'
}

@test "remove takes a package out, and the last one drops the layer" {
  scc_used; run scc add htop nmap
  run scc remove nmap; [ "$(<"$CONFIG/packages")" = htop ]
  run scc remove nmap; [ "$status" -ne 0 ]
  run scc remove htop; [ ! -e "$CONFIG/packages" ]
  run scc; ran "$IMAGE_NAME"
}

# Runs scc in a real terminal, unlike the scc helper.
scc_tty() { script -qec "bash '$SCC_ROOT/scc' $*" /dev/null < /dev/null; }

@test "sign-in is offered once, also after a first run that failed" {
  echo update-claude > "$SCC_STUB/fail"
  run scc_tty; [ "$status" -ne 0 ]; not_logged 'auth login'
  rm "$SCC_STUB/fail"
  run scc_tty; [ "$status" -eq 0 ]; logged 'auth login'
  : > "$SCC_STUB/log"; run scc_tty; not_logged 'auth login'
}

@test "with the output going to a file, nothing of scc's ends up in it" {
  script -qec "bash '$SCC_ROOT/scc' -p hi > '$HOME/out'" /dev/null < /dev/null
  logged '^pull'; not_logged 'auth login'
  [ ! -s "$HOME/out" ]
}

@test "1.x data on another Docker is moved, whatever happened on this one" {
  scc_used; echo > "$SCC_STUB/volumes/scc-home"; : > "$STATE/migrated-scc-home"
  run scc; not_logged migrate-v1
  rm "$SCC_STUB/volumes/scc-login"
  run scc; logged migrate-v1
}

@test "the Claude download gets the network part of docker_args and nothing else" {
  SCC_DOCKER_ARGS="--dns 10.0.0.2 -v /secret:/s -e HTTPS_PROXY=http://p:1 -e TOKEN=t --network=corp --memory 8g" run scc
  [ "$status" -eq 0 ]
  local line; line="$(grep update-claude.sh "$SCC_STUB/log")"
  [[ "$line" == *"--dns 10.0.0.2 -e HTTPS_PROXY=http://p:1 --network=corp -v scc-claude"* ]]
  [[ "$line" != *secret* && "$line" != *TOKEN* && "$line" != *memory* ]]
}

@test "sign-in never uses the host's network, and keeps the firewall when it is on" {
  scc_used
  run scc login; [ "$status" -eq 0 ]; ran login; not_ran --network; not_ran SCC_FIREWALL=1
  run scc --hardened login; ran SCC_FIREWALL=1; ran --read-only; not_ran --network
  run scc login --profile work; ran scc-login-work:/home/node/.claude
  SCC_DOCKER_ARGS="--network corp" run scc login; ran corp
}

@test "asking for sign-in help is not signing in" {
  scc_used; rm "$SCC_STUB/volumes/scc-login"
  run scc login --help; [ -e "$STATE/new-scc-login" ]
  run scc login; [ ! -e "$STATE/new-scc-login" ]
}

@test "helper containers get no privileges beyond what they need" {
  scc_used; rm "$SCC_STUB/volumes/scc-login"; echo > "$SCC_STUB/volumes/scc-home"; rm "$STATE/claude-checked"
  run scc
  local line n=0
  while IFS= read -r line; do
    n=$((n + 1))
    [[ "$line" == *"--security-opt no-new-privileges:true --cap-drop ALL --pids-limit"* && "$line" != *--privileged* ]]
    case "$line" in
      *migrate-v1*)    [ "$(grep -o -- '--cap-add [A-Z_]*' <<< "$line" | tr '\n' ' ')" = "--cap-add CHOWN --cap-add DAC_OVERRIDE --cap-add FOWNER " ]
                       [[ "$line" == *"--network none"* ]] ;;
      *update-claude*) [[ "$line" != *--cap-add* ]] ;;
    esac
  done < <(grep dev.scc=helper "$SCC_STUB/log")
  [ "$n" = 2 ]
}

@test "an interrupted reinstall is not mistaken for a finished one" {
  scc_used; rm "$SCC_STUB/volumes/scc-claude"; echo update-claude > "$SCC_STUB/fail"
  run scc; [ "$status" -ne 0 ]; [ ! -e "$STATE/claude-checked" ]
}

@test "add says so when the list cannot be saved, and keeps the old one" {
  [ "$(id -u)" != 0 ] || skip "needs a normal user"
  scc_used; run scc add htop; chmod 555 "$CONFIG"
  run scc add nmap; chmod 755 "$CONFIG"
  [ "$status" -ne 0 ]; [[ "$output" == *"could not save"* && "$output" != *"added"* ]]
  [ "$(<"$CONFIG/packages")" = htop ]
}

@test "two adds at once do not lose a package" {
  scc_used; mkdir -p "$HOME/bin2" "$CONFIG"
  printf '#!/bin/bash\n[[ "$1" != build ]] || echo htop > "%s/packages"\nexec "%s" "$@"\n' \
    "$CONFIG" "$BATS_TEST_DIRNAME/stubs/docker" > "$HOME/bin2/docker"; chmod +x "$HOME/bin2/docker"
  PATH="$HOME/bin2:$PATH" run scc add nmap
  [ "$status" -ne 0 ]; [[ "$output" == *"try again"* ]]; [ "$(<"$CONFIG/packages")" = htop ]
}
