#!/usr/bin/env bats
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# scc setup, the settings files, and the host features they turn on.
load helpers
setup() { scc_sandbox; scc_used; }

@test "nothing from the host is shared by default" {
  make_socket "$BATS_TEST_TMPDIR/s"; mkdir -p "$HOME/Pictures"
  SSH_AUTH_SOCK="$BATS_TEST_TMPDIR/s" WAYLAND_DISPLAY="$BATS_TEST_TMPDIR/s" DISPLAY=:0 run scc
  not_ran "$BATS_TEST_TMPDIR/s"; not_ran Pictures; not_ran X11; not_ran GH_TOKEN
  ran GIT_CONFIG_KEY_0=commit.gpgsign; ran GIT_CONFIG_VALUE_0=false
}

@test "a setting belongs to this project only, unless --all" {
  mkdir -p "$HOME/Pictures" "$HOME/other"
  run scc setup screenshots=on; [ "$status" -eq 0 ]
  run scc; ran "$HOME/Pictures:$HOME/Pictures:ro"
  cd "$HOME/other"; run scc; not_ran Pictures
  run scc setup --all screenshots=on
  run scc; ran "$HOME/Pictures:$HOME/Pictures:ro"
}

@test "a project can turn off what is on for all projects" {
  mkdir -p "$HOME/Pictures"
  run scc setup --all screenshots=on
  run scc setup screenshots=off
  run scc; not_ran Pictures
}

@test "setup keeps other lines in the file, and replaces its own" {
  mkdir -p "$CONFIG"; printf '# mine\npids_limit = 99\nfirewall=off\n' > "$CONFIG/config"
  run scc setup --all firewall=on
  [ "$(<"$CONFIG/config")" = "# mine
pids_limit = 99
firewall = on" ]
}

@test "a blank value means the default, never off" {
  run scc setup firewall=off; run scc setup firewall=
  [ "$status" -eq 0 ]; [[ "$output" == *"yolo)    auto"* ]]
  run scc yolo; ran SCC_FIREWALL=1
}

@test "ssh: a project cannot choose which host file is mounted" {
  make_socket "$BATS_TEST_TMPDIR/agent"
  echo "sk-ant-secret" > "$HOME/apikey"; echo "ssh-ed25519 AAAA x" > "$HOME/other.pub"
  git init -q .; git config gpg.format ssh; git config user.signingkey "$HOME/other.pub"
  SCC_SSH_AGENT=on SSH_AUTH_SOCK="$BATS_TEST_TMPDIR/agent" run scc; not_ran scc-signing-key
  printf '[gpg]\nformat = ssh\n[user]\nsigningkey = %s/apikey\n' "$HOME" > "$HOME/.gitconfig"
  SCC_SSH_AGENT=on SSH_AUTH_SOCK="$BATS_TEST_TMPDIR/agent" run scc; not_ran scc-signing-key
}

@test "setup writes through a symlinked settings file" {
  mkdir -p "$CONFIG" "$HOME/dotfiles"; echo 'pids_limit = 9' > "$HOME/dotfiles/scc"
  ln -s "$HOME/dotfiles/scc" "$CONFIG/config"
  run scc setup --all github=on
  [ -L "$CONFIG/config" ]; grep -q 'github = on' "$HOME/dotfiles/scc"; grep -q 'pids_limit = 9' "$HOME/dotfiles/scc"
}

@test "setup keeps a private settings file private" {
  mkdir -p "$CONFIG"; echo 'docker_args = -e TOKEN=x' > "$CONFIG/config"; chmod 600 "$CONFIG/config"
  run scc setup --all firewall=on
  [ "$(stat -c %a "$CONFIG/config")" = 600 ]; grep -q TOKEN "$CONFIG/config"; grep -q 'firewall = on' "$CONFIG/config"
}

@test "clipboard = auto from 1.x still means on" {
  SCC_CLIPBOARD=auto run scc
  [[ "$output" == *"no Wayland session"* && "$output" != *unknown* ]]
}

@test "setup rejects unknown settings and values, and writes nothing" {
  for bad in nope=on firewall=maybe clipboard=all 'screenshots=relative/path' 'ssh_agent=on # x'; do
    run scc setup "$bad"; [ "$status" -ne 0 ]
  done
  [ ! -e "$CONFIG" ]
}

@test "setup from the home directory means all projects" {
  cd "$HOME"; run scc setup firewall=on
  [[ "$output" == *"all projects"* ]]
  grep -qx 'firewall = on' "$CONFIG/config"
}

@test "a settings file can never run code or set unknown keys" {
  mkdir -p "$CONFIG"; printf 'pids_limit = $(touch %s/pwned)\nPATH = /evil\n' "$HOME" > "$CONFIG/config"
  run scc
  [ ! -e "$HOME/pwned" ]
  [[ "$output" == *"unknown setting 'PATH'"* ]]
}

@test "ssh: forwards the agent, never a private key" {
  make_socket "$BATS_TEST_TMPDIR/agent"
  mkdir -p "$HOME/.ssh"
  echo "-----BEGIN OPENSSH PRIVATE KEY-----" > "$HOME/.ssh/id"
  echo "ssh-ed25519 AAAA me" > "$HOME/.ssh/id.pub"
  printf '[gpg]\nformat = ssh\n[user]\nsigningkey = ~/.ssh/id\n' > "$HOME/.gitconfig"
  SCC_SSH_AGENT=on SSH_AUTH_SOCK="$BATS_TEST_TMPDIR/agent" run scc
  [ "$status" -eq 0 ]
  ran "$BATS_TEST_TMPDIR/agent:/run/scc-ssh-agent"
  ran "$HOME/.ssh/id.pub:/run/scc-signing-key.pub:ro"
  not_ran "$HOME/.ssh/id:"
  ran GIT_CONFIG_KEY_0=user.signingkey; not_ran commit.gpgsign
}

@test "ssh: with only a private key file, mounts no key at all" {
  make_socket "$BATS_TEST_TMPDIR/agent"
  mkdir -p "$HOME/.ssh"; echo "-----BEGIN OPENSSH PRIVATE KEY-----" > "$HOME/.ssh/id"
  printf '[gpg]\nformat = ssh\n[user]\nsigningkey = %s/.ssh/id\n' "$HOME" > "$HOME/.gitconfig"
  SCC_SSH_AGENT=on SSH_AUTH_SOCK="$BATS_TEST_TMPDIR/agent" run scc
  not_ran "$HOME/.ssh"
}

@test "ssh: fails clearly without an agent" {
  SCC_SSH_AGENT=on run scc
  [ "$status" -ne 0 ]; [[ "$output" == *"scc setup ssh_agent=off"* ]]
}

@test "github: passes the token by name only, and wires up git" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\necho tok-secret\n' > "$BATS_TEST_TMPDIR/bin/gh"; chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" SCC_GITHUB=on run scc
  [ "$status" -eq 0 ]; [[ "$output" == *"github: your gh token is available"* ]]
  ran GH_TOKEN; not_ran tok-secret
  ran GIT_CONFIG_COUNT=4; ran GIT_CONFIG_VALUE_2=; ran 'GIT_CONFIG_VALUE_3=!gh auth git-credential'
}

@test "clipboard: Wayland when on, X11 only when asked for, never when hardened" {
  make_socket "$BATS_TEST_TMPDIR/wl"
  export WAYLAND_DISPLAY="$BATS_TEST_TMPDIR/wl" DISPLAY=:0
  SCC_CLIPBOARD=on run scc; ran "$BATS_TEST_TMPDIR/wl:/run/scc-wayland.sock"; not_ran X11
  SCC_CLIPBOARD=on run scc --hardened; not_ran wayland
  if [ -d /tmp/.X11-unix ]; then SCC_CLIPBOARD=x11 run scc; ran /tmp/.X11-unix:/tmp/.X11-unix:ro; fi
}

@test "a project keeps its settings when entered through a symlink" {
  ln -s "$PROJECT" "$HOME/link"
  run scc setup firewall=on
  cd "$HOME/link"; run scc; ran SCC_FIREWALL=1
  run scc setup firewall=off
  cd "$PROJECT"; run scc; not_ran SCC_FIREWALL=1
}

@test "settings 2.0.1 stored for a symlinked path still count, and stay there" {
  mkdir -p "$CONFIG"
  project_file "$HOME/link" 'firewall = on\n'
  ln -s "$PROJECT" "$HOME/link"; cd "$HOME/link"
  run scc; ran SCC_FIREWALL=1
  run scc setup github=off
  run scc; ran SCC_FIREWALL=1
  cd "$PROJECT"; run scc; ran SCC_FIREWALL=1; cd "$HOME/link"
  # The link may point to another folder tomorrow.
  mkdir "$HOME/next"; ln -sfn "$HOME/next" "$HOME/link"; cd "$HOME"; cd "$HOME/link"
  run scc; ran SCC_FIREWALL=1
}

@test "the screenshots folder itself is mounted once, as the project" {
  mkdir -p "$HOME/Pictures"; cd "$HOME/Pictures"
  SCC_SCREENSHOTS=on run scc
  [ "$status" -eq 0 ]; ran "$HOME/Pictures:$HOME/Pictures"; not_ran "$HOME/Pictures:ro"
  SCC_SCREENSHOTS="$HOME/Pictures/" run scc; not_ran "Pictures/:"
}

# Writes $2 to the settings file of folder $1, and sets FILE to it.
project_file() {
  local sum; sum="$(printf '%s' "$1" | cksum)"
  FILE="$CONFIG/projects/$(basename "$1")-${sum%% *}.conf"
  mkdir -p "$CONFIG/projects"; printf "$2" > "$FILE"
}

# Two files for one project, as 2.0.1 could make: $1 for the link, $2 for the real path.
two_project_files() {
  project_file "$HOME/link" "$1"; LINKED="$FILE"
  project_file "$PROJECT" "$2"; REAL="$FILE"
  ln -s "$PROJECT" "$HOME/link"; cd "$HOME/link"
}

@test "when two files for a project disagree, the safer value wins and is announced" {
  mkdir -p "$HOME/Pictures"
  two_project_files 'firewall = on\nscreenshots = off\n' 'firewall = off\nscreenshots = on\n'
  run scc
  ran SCC_FIREWALL=1; not_ran Pictures; [[ "$output" == *"two different values for firewall, using 'on'"* ]]
  run scc setup firewall=off
  run scc; not_ran SCC_FIREWALL=1; [[ "$output" != *"values for firewall"* ]]
}

@test "auto beats off, so yolo keeps its firewall" {
  two_project_files 'firewall = auto\n' 'firewall = off\n'
  run scc yolo; ran SCC_FIREWALL=1
}

@test "a value one of the two files inherits counts too" {
  mkdir -p "$CONFIG"; echo 'firewall = on' > "$CONFIG/config"
  two_project_files 'github = off\n' 'firewall = off\n'
  run scc; ran SCC_FIREWALL=1; [[ "$output" == *"values for firewall"* ]]
  printf 'firewall = off\n' > "$LINKED"; printf 'github = off\n' > "$REAL"
  run scc setup; cd "$PROJECT"; run scc; ran SCC_FIREWALL=1
}

@test "two project files that are links to one another lose nothing" {
  two_project_files 'firewall = on\nscreenshots = off' ''
  ln -sf "$LINKED" "$REAL"
  run scc setup github=off
  [ "$status" -eq 0 ]; [ -L "$REAL" ]
  [ "$(grep -v '^#' "$LINKED" | sort)" = "firewall = on
github = off
screenshots = off" ]
}

@test "a folder with a forged checksum does not get another project's settings" {
  run scc setup firewall=off
  local file; file="$(ls "$CONFIG"/projects/*)"
  grep -qxF "# scc project: $PROJECT" "$file"
  sed -i 's|^# scc project: .*|# scc project: /someone/else|' "$file"
  echo 'firewall = on' > "$CONFIG/config"
  run scc; ran SCC_FIREWALL=1; [[ "$output" == *"belongs to another folder"* ]]
  run scc setup firewall=off; [ "$status" -ne 0 ]
}

@test "screenshots never shares the home directory" {
  for dir in "$HOME" "$HOME/" '~/' / "$HOME/proj/.."; do
    run scc setup "screenshots=$dir"; [ "$status" -ne 0 ]
    SCC_SCREENSHOTS="$dir" run scc
    not_ran "$HOME:ro"; not_ran "$HOME/:ro"; [[ "$output" == *"holds your home"* ]]
  done
}

@test "only a # at the start of a word begins a comment" {
  mkdir -p "$CONFIG"; printf '  # note\ndocker_args = -e A=b#c --memory 8g # why\n' > "$CONFIG/config"
  run scc; ran A=b#c; ran 8g; not_ran why
}

@test "a misspelled integration stays off, and says so" {
  SCC_GITHUB=y run scc
  [[ "$output" == *"unknown github setting"* ]]; not_ran GH_TOKEN
}

@test "github: says what is missing" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"; printf '#!/bin/sh\nexit 1\n' > "$BATS_TEST_TMPDIR/bin/gh"; chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" SCC_GITHUB=on run scc
  [ "$status" -ne 0 ]; [[ "$output" == *"gh is not signed in"* ]]; not_logged '^run '
}

@test "github: the token is never stored by a helper from the user's git config" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"; printf '#!/bin/sh\necho tok\n' > "$BATS_TEST_TMPDIR/bin/gh"; chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  printf '[credential]\n\thelper = store\n' > "$HOME/.gitconfig"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" SCC_GITHUB=on run scc
  local line; while IFS= read -r line; do export "${line?}"; done < <(grep '^GIT_CONFIG_' "$SCC_STUB/run")
  printf 'protocol=https\nhost=github.com\nusername=x\npassword=tok\n\n' | PATH="$BATS_TEST_TMPDIR/bin:$PATH" git credential approve
  [ ! -e "$HOME/.git-credentials" ]
}

@test "a settings file that cannot be written is reported, and works again later" {
  [ "$(id -u)" != 0 ] || skip "needs a normal user"
  run scc setup --all github=off; chmod 444 "$CONFIG/config"
  run scc setup --all github=on
  [ "$status" -ne 0 ]; [[ "$output" == *"cannot write"* ]]
  chmod 644 "$CONFIG/config"; run scc setup --all github=on; [ "$status" -eq 0 ]
  [ "$(ls "$CONFIG")" = config ]
}

@test "the setup menu remembers a chosen screenshots folder" {
  mkdir "$HOME/shots"; run scc setup screenshots="$HOME/shots"
  printf '4\n4\n\n' > "$HOME/keys"
  script -qec "bash '$SCC_ROOT/scc' setup" /dev/null < "$HOME/keys" >/dev/null
  grep -qx "screenshots = $HOME/shots" "$CONFIG"/projects/*
}

@test "a setting made through a link with an old file also counts at the real path" {
  project_file "$HOME/link" 'github = off\n'
  ln -s "$PROJECT" "$HOME/link"; cd "$HOME/link"; run scc setup firewall=on
  cd "$PROJECT"; run scc; ran SCC_FIREWALL=1
}
