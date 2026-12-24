# shellcheck shell=bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# lib/commands/login.sh: sign in to Claude. Kept in the login volume.

cmd_login() {
  scc_prepare
  local mode; mode="$(scc_firewall_mode off)"
  scc_login "$mode" "$@"
}
