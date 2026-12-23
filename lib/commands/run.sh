# shellcheck shell=bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# lib/commands/run.sh: the commands that start a session in this project.

cmd_run() {
  [[ ! -f .scc.conf ]] || scc_warn ".scc.conf is no longer used and can be deleted. Settings are in: scc setup"
  scc_run_in_workspace off claude "$@"
}

cmd_yolo() { scc_run_in_workspace on claude --dangerously-skip-permissions "$@"; }

cmd_shell() {
  [[ $# -gt 0 ]] || set -- bash
  scc_run_in_workspace off "$@"
}

# Claude's Remote Control: work stays here, you drive it from claude.ai/code or
# the mobile app. It only makes outbound connections.
cmd_remote() {
  [[ -t 0 || "${1:-}" == --help ]] || scc_die "scc remote needs a terminal: Claude asks for confirmation the first time"
  if [[ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}" ]]; then
    scc_warn "remote control needs a real login, so CLAUDE_CODE_OAUTH_TOKEN is not used for this run"
    unset CLAUDE_CODE_OAUTH_TOKEN
  fi
  [[ $# -gt 0 ]] || set -- --name "$(basename "$PWD")"
  scc_info "open https://claude.ai/code or the Claude mobile app to continue. Keep this terminal open."
  scc_run_in_workspace off claude remote-control "$@"
}
