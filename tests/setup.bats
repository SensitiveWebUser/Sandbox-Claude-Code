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
  [ "$status" -eq 0 ]
  ran GH_TOKEN; not_ran tok-secret
  ran GIT_CONFIG_COUNT=3; ran 'GIT_CONFIG_VALUE_2=!gh auth git-credential'
}

@test "clipboard: Wayland when on, X11 only when asked for, never when hardened" {
  make_socket "$BATS_TEST_TMPDIR/wl"
  export WAYLAND_DISPLAY="$BATS_TEST_TMPDIR/wl" DISPLAY=:0
  SCC_CLIPBOARD=on run scc; ran "$BATS_TEST_TMPDIR/wl:/run/scc-wayland.sock"; not_ran X11
  SCC_CLIPBOARD=on run scc --hardened; not_ran wayland
  if [ -d /tmp/.X11-unix ]; then SCC_CLIPBOARD=x11 run scc; ran /tmp/.X11-unix:/tmp/.X11-unix:ro; fi
}
