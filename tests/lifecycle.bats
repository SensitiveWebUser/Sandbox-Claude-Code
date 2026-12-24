#!/usr/bin/env bats
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# update, reset, uninstall and doctor.
load helpers

setup() {
  scc_sandbox
  # An installed copy, since these commands act on the installation itself.
  mkdir -p "$HOME/bin"
  SCC_DIR="$HOME/.scc" BIN_DIR="$HOME/bin" bash "$SCC_ROOT/install.sh" >/dev/null
  PATH="$HOME/bin:$PATH"
  scc_used
}
scc() { bash "$HOME/bin/scc" "$@" < "${STDIN:-/dev/null}"; }

# A curl that answers the release check with the given tag, and fails otherwise.
fake_release() {
  printf '#!/bin/sh\ncase "$*" in *releases/latest*) echo "https://github.com/x/y/releases/tag/%s" ;; *) exit 22 ;; esac\n' "$1" > "$HOME/bin/curl"
  chmod +x "$HOME/bin/curl"
}

@test "update refreshes the image and Claude, and removes old images" {
  fake_release "v$(<"$SCC_ROOT/VERSION")"
  echo "ghcr.io/sensitivewebuser/sandbox-claude-code:1.0.0 - id-old" >> "$SCC_STUB/images"
  run scc update
  [ "$status" -eq 0 ]
  logged "^pull $IMAGE_NAME"; logged update-claude
  [[ "$output" == *"claude: 2.1.1 -> 2.1.2"* && "$output" == *"is the latest"* ]]
  ! grep -q id-old "$SCC_STUB/images" || false; grep -q id-current "$SCC_STUB/images"
}

@test "update keeps the base image under your extra packages" {
  fake_release v1.0.0
  run scc add htop; run scc update
  grep -q id-current "$SCC_STUB/images"; grep -q scc-extra "$SCC_STUB/images"
}

@test "add refuses a trailing minus, which apt reads as remove" {
  run scc add gosu-
  [ "$status" -ne 0 ]; [[ "$output" == *"not a Debian package name"* ]]; not_logged '^build'
  run scc add g++; [ "$status" -eq 0 ]
}

@test "uninstall tries everything, and stays installed if something fails" {
  echo 'volume rm scc-claude' > "$SCC_STUB/fail"
  run scc uninstall -y
  [ "$status" -ne 0 ]; [[ "$output" == *"still installed"* ]]
  [ "$(ls "$SCC_STUB/volumes")" = scc-claude ]; [ -d "$STATE" ]
}

@test "update, reset and uninstall leave images the user built on scc's" {
  fake_release v1.0.0
  echo "mycustom:1 image id-mine" >> "$SCC_STUB/images"
  run scc update; run scc reset -y; run scc uninstall -y
  [ "$status" -eq 0 ]; [ "$(<"$SCC_STUB/images")" = "mycustom:1 image id-mine" ]
}

@test "uninstall removes an image scc built under another name" {
  fake_release v1.0.0
  SCC_IMAGE=mine:1 run scc update --build
  grep -q mine:1 "$SCC_STUB/images"
  run scc uninstall -y
  [ "$status" -eq 0 ]; [ ! -s "$SCC_STUB/images" ]
}

@test "doctor sees a stopped Docker, also when docker info exits 0" {
  : > "$SCC_STUB/stopped"
  run scc doctor
  [ "$status" -ne 0 ]; [[ "$output" == *"Docker is not running"* && "$output" != *"ok    Docker"* ]]
}

@test "a final release is newer than its release candidates" {
  newer() { bash -c '. "$1/lib/commands/update.sh"; scc_is_newer "$2" "$3"' _ "$SCC_ROOT" "$1" "$2"; }
  newer 2.0.0 2.0.0-rc1; newer 2.0.0-rc2 2.0.0-rc1; newer 2.0.10 2.0.9; newer 2.1.0-rc1 2.0.0
  ! newer 2.0.0-rc1 2.0.0 || false; ! newer 2.0.0 2.0.0 || false; ! newer 1.9.0 2.0.0-rc1 || false
}

@test "update --check changes nothing and never offers a downgrade" {
  fake_release v99.0.0
  run scc update --check; [[ "$output" == *"99.0.0 available"* ]]
  fake_release v1.0.0
  run scc update --check; [[ "$output" == *"is the latest"* ]]
  not_logged 'pull|run'
}

@test "a failed scc update keeps the working version" {
  fake_release v99.0.0
  run scc update
  [ "$status" -ne 0 ]; [[ "$output" == *"still works"* ]]
  run scc version; [ "$status" -eq 0 ]
}

@test "update still updates Claude when GitHub is unreachable" {
  printf '#!/bin/sh\nexit 6\n' > "$HOME/bin/curl"; chmod +x "$HOME/bin/curl"
  run scc update
  [ "$status" -eq 0 ]; logged update-claude
}

@test "update --build ignores cached layers" {
  fake_release v1.0.0
  run scc update --build
  logged '^build --pull --no-cache'
}

@test "reset removes tools, packages and settings, and keeps the rest" {
  run scc add htop; run scc setup firewall=on; run scc setup --all github=off
  run scc reset -y
  [ "$status" -eq 0 ]
  [ ! -e "$SCC_STUB/volumes/scc-home" ]
  [ -e "$SCC_STUB/volumes/scc-login" ]; [ -e "$SCC_STUB/volumes/scc-claude" ]
  [ ! -e "$CONFIG/packages" ]; [ ! -e "$CONFIG/config" ]; [ ! -e "$CONFIG/projects" ]
  ! grep -q scc-extra "$SCC_STUB/images" || false; grep -q id-current "$SCC_STUB/images"
  not_logged clear-login
}

@test "reset clears chats only when asked" {
  run scc reset -y --chats
  [ "$status" -eq 0 ]; logged 'scc-login:/mnt/login --entrypoint /usr/local/lib/scc/clear-login.sh'
}

@test "reset without a yes removes nothing" {
  run scc reset
  [ "$status" -ne 0 ]; [ -e "$SCC_STUB/volumes/scc-home" ]
}

@test "reset keeps the choice of profile, so you stay signed in" {
  mkdir -p "$CONFIG"; printf 'profile = work\npids_limit = 9\n' > "$CONFIG/config"
  run scc reset -y; run scc
  ran scc-login-work:/home/node/.claude; ran 2048   # pids_limit is back to its default
}

@test "reset moves a 1.x login to safety before deleting its volume" {
  echo > "$SCC_STUB/volumes/scc-home-work"; : > "$STATE/migrated-scc-home-work"
  run scc reset -y
  [ "$status" -eq 0 ]; logged 'scc-home-work:/mnt/home -v scc-login-work:/mnt/login .*migrate-v1'
  [ ! -e "$SCC_STUB/volumes/scc-home-work" ]; [ -e "$SCC_STUB/volumes/scc-login-work" ]
}

@test "reset deletes nothing when a 1.x login cannot be moved" {
  echo > "$SCC_STUB/volumes/scc-home-work"; echo migrate-v1 > "$SCC_STUB/fail"
  run scc reset -y
  [ "$status" -ne 0 ]; not_logged 'volume rm'
}

@test "update continues with the same profile in the new version" {
  fake_release v99.0.0
  sed -i 's/exit 22/for o; do :; done; echo ":" > "$o"/' "$HOME/bin/curl"
  sed -i 's/^    exec env -u SCC_VERSION/    exec echo/' "$HOME/.scc/lib/commands/update.sh"
  run scc --profile work update
  [[ "${lines[-1]}" == *"/scc --profile work update --skip-scc" ]]
}

@test "uninstall lists a settings file kept elsewhere" {
  echo 'pids_limit = 9' > "$HOME/my.conf"
  SCC_CONFIG="$HOME/my.conf" run scc uninstall
  [[ "$output" == *"settings: $HOME/my.conf"* ]]; [ -e "$HOME/my.conf" ]
}

@test "a container the user runs from their own image is not a session" {
  run scc uninstall -y
  logged '^ps -q --filter label=dev.scc=run'; not_logged 'label=dev.scc( |$).*ps|^ps .*label=dev.scc$'
}

@test "reset and uninstall refuse while a session is open" {
  : > "$SCC_STUB/sessions"
  run scc reset -y;     [ "$status" -ne 0 ]
  run scc uninstall -y; [ "$status" -ne 0 ]
  [ -e "$SCC_STUB/volumes/scc-home" ]; [ -x "$HOME/bin/scc" ]
}

@test "uninstall leaves no trace, including 1.x leftovers and other profiles" {
  : > "$SCC_STUB/volumes/scc-home-old"; echo login > "$SCC_STUB/volumes/scc-login-work"
  echo "scc:tc-python - id-tc" >> "$SCC_STUB/images"
  : > "$SCC_STUB/volumes/someone-elses"; echo "other:1 - id-other" >> "$SCC_STUB/images"
  run scc add htop; run scc setup firewall=on; run scc
  mkdir -p "$PROJECT/.scc" "$PROJECT/.claude"; : > "$PROJECT/.scc/.made-by-scc"
  run scc uninstall -y
  [ "$status" -eq 0 ]
  [ "$(ls "$SCC_STUB/volumes")" = someone-elses ]
  [ "$(<"$SCC_STUB/images")" = "other:1 - id-other" ]
  [ -z "$(find "$HOME" -iname '*scc*')" ]
  [ -d "$PROJECT/.claude" ]
}

@test "uninstall removes a 1.x volume with a custom name" {
  echo > "$SCC_STUB/volumes/myvol"
  SCC_VOLUME=myvol run scc
  run scc uninstall -y
  [ "$status" -eq 0 ]; [ -z "$(ls "$SCC_STUB/volumes")" ]
}

@test "uninstall leaves .scc folders it did not make, and never follows links" {
  mkdir -p "$PROJECT/.scc" "$HOME/linked" "$HOME/precious"
  : > "$PROJECT/.scc/mine"; : > "$HOME/precious/.made-by-scc"
  ln -s "$HOME/precious" "$HOME/linked/.scc"
  run scc; cd "$HOME/linked"; run scc
  run scc uninstall -y
  [ -e "$PROJECT/.scc/mine" ]; [ -e "$HOME/precious/.made-by-scc" ]
}

@test "uninstall keeps scc when Docker data could not be removed" {
  echo '^volume rm' > "$SCC_STUB/fail"
  run scc uninstall -y
  [ "$status" -ne 0 ]; [ -x "$HOME/bin/scc" ]; [ -d "$HOME/.scc" ]
}

@test "uninstall without a yes, or with Docker down, removes nothing" {
  run scc uninstall; [ "$status" -ne 0 ]
  echo '^info' > "$SCC_STUB/fail"
  run scc uninstall -y; [ "$status" -ne 0 ]; [ -x "$HOME/bin/scc" ]
  run scc uninstall -y --skip-docker; [ "$status" -eq 0 ]; [ ! -e "$HOME/bin/scc" ]
}

@test "uninstall never deletes an SCC_DIR that is not an scc install" {
  mkdir -p "$HOME/stuff"; : > "$HOME/stuff/keep"
  cp -R "$HOME/.scc/lib" "$HOME/.scc/image" "$HOME/bin/"   # run as a checkout
  SCC_DIR="$HOME/stuff" run scc uninstall -y
  [ -e "$HOME/stuff/keep" ]
}

@test "doctor passes on a healthy setup and names the fix otherwise" {
  run scc doctor
  [ "$status" -eq 0 ]; [[ "$output" == *"the firewall blocks unknown hosts"* ]]
  echo 'SCC_FIREWALL=1' > "$SCC_STUB/fail"
  run scc doctor
  [ "$status" -ne 0 ]; [[ "$output" == *"FIX"*"firewall"* ]]
}

@test "update leaves an image the user built and selected" {
  fake_release v1.0.0; echo "mine:1 image id-mine" >> "$SCC_STUB/images"
  SCC_IMAGE=mine:1 run scc update
  [ "$status" -eq 0 ]; not_logged '^build'; [[ "$output" == *"your own build"* ]]
}

@test "update rebuilds a local image that scc built" {
  fake_release v1.0.0
  SCC_IMAGE=mine:1 run scc update --build; : > "$SCC_STUB/log"
  SCC_IMAGE=mine:1 run scc update
  [ "$status" -eq 0 ]; logged '^build .*-t mine:1'
}

@test "reset without a yes does not move 1.x data either" {
  echo > "$SCC_STUB/volumes/scc-home-work"
  run scc reset
  [ "$status" -ne 0 ]; not_logged migrate-v1
}

@test "an empty line in the list of own builds matches no one's image" {
  fake_release v1.0.0; echo > "$STATE/built-locally"; echo "my/tools:1 image id-mine" >> "$SCC_STUB/images"
  run scc update; run scc uninstall -y
  [ "$status" -eq 0 ]; [ "$(<"$SCC_STUB/images")" = "my/tools:1 image id-mine" ]
}

@test "a build that Docker did not keep is an error, and is not recorded" {
  fake_release v1.0.0; echo 'image inspect --format {{.Id}} gone:1' > "$SCC_STUB/fail"
  SCC_IMAGE=gone:1 run scc update --build
  [ "$status" -ne 0 ]; [[ "$output" == *"did not keep"* ]]; [ ! -s "$STATE/built-locally" ]
}

@test "a failed first build does not claim a working image" {
  fake_release v1.0.0; echo '^build' > "$SCC_STUB/fail"; : > "$SCC_STUB/images"
  run scc update --build; [ "$status" -ne 0 ]; [[ "$output" != *"still works"* ]]
}

@test "uninstall removes its own launcher, never another program called scc" {
  mkdir "$HOME/go"; printf '#!/bin/sh\n' > "$HOME/go/scc"; chmod +x "$HOME/go/scc"; : > "$HOME/bin/scc.new"
  PATH="$HOME/go:$PATH" run scc uninstall -y
  [ "$status" -eq 0 ]; [ -e "$HOME/go/scc" ]; [ ! -e "$HOME/bin/scc" ]; [ ! -e "$HOME/bin/scc.new" ]
}

@test "reset and uninstall stop when Docker cannot list the volumes" {
  echo '^volume ls' > "$SCC_STUB/fail"
  run scc reset -y; [ "$status" -ne 0 ]
  run scc uninstall -y; [ "$status" -ne 0 ]
  [ -e "$SCC_STUB/volumes/scc-login" ]; [ -x "$HOME/bin/scc" ]
}

@test "a .scc folder that cannot be deleted does not block uninstall" {
  [ "$(id -u)" != 0 ] || skip "needs a normal user"
  run scc; mkdir "$PROJECT/.scc"; : > "$PROJECT/.scc/.made-by-scc"; chmod 555 "$PROJECT/.scc"
  run scc uninstall -y; chmod 755 "$PROJECT/.scc"
  [ "$status" -eq 0 ]; [[ "$output" == *"Delete them yourself"* ]]; [ ! -e "$HOME/bin/scc" ]
}

@test "volumes that only look like scc's are left alone" {
  echo > "$SCC_STUB/volumes/scc-login-backup"; echo > "$SCC_STUB/volumes/scc-claude-notes"
  run scc uninstall -y
  [ "$(ls "$SCC_STUB/volumes" | tr '\n' ' ')" = "scc-claude-notes scc-login-backup " ]
}

@test "volumes without a label are found by scc's own names, and marked in the list" {
  local v; for v in scc-login scc-claude scc-home-work scc-login-work mybox mybox-login; do echo > "$SCC_STUB/volumes/$v"; done
  : > "$STATE/migrated-mybox"
  run scc uninstall -y
  [ "$status" -eq 0 ]; [ -z "$(ls "$SCC_STUB/volumes")" ]
  [[ "$output" == *"mybox  (no scc label"* && "$output" != *"scc-home  (no"* ]]
}

@test "uninstall from a checkout finds a launcher installed elsewhere, and keeps the checkout" {
  mkdir -p "$HOME/src"; cp -R "$SCC_ROOT"/{scc,VERSION,lib,image} "$HOME/src/"
  run bash "$HOME/src/scc" uninstall -y
  [ "$status" -eq 0 ]; [ ! -e "$HOME/bin/scc" ]; [ -e "$HOME/src/scc" ]
}

@test "reset keeps the default image, and says when chats go too" {
  echo "team/scc:1 image id-team" >> "$SCC_STUB/images"; mkdir -p "$CONFIG"; echo 'image = team/scc:1' > "$CONFIG/config"
  run scc reset --chats
  [ "$status" -ne 0 ]; [[ "$output" == *"chats, settings and plugins"* ]]
  run scc reset -y; grep -q id-current "$SCC_STUB/images"
}

@test "a helper that finishes on its own does not stop reset" {
  mkdir "$HOME/bin2"
  printf '#!/bin/bash\ncase "$*" in "ps "*helper*) echo h1; exit ;; "stop "*) exit 1 ;; esac\nexec "%s" "$@"\n' \
    "$BATS_TEST_DIRNAME/stubs/docker" > "$HOME/bin2/docker"; chmod +x "$HOME/bin2/docker"
  PATH="$HOME/bin2:$PATH" run scc reset -y; [ "$status" -eq 0 ]
}
