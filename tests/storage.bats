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
  logged 'migrate-v1.sh|scc-home:/mnt/home'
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
