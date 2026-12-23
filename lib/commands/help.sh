# shellcheck shell=bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# lib/commands/help.sh: usage and version.
# shellcheck disable=SC2154

cmd_version() { printf 'scc %s\n' "$SCC_VERSION_STR"; }

cmd_help() {
  scc_heading "scc $SCC_VERSION_STR: Claude Code in a sandbox that sees only this folder"
  cat <<'EOF'

Work
  scc                 Start Claude here. Anything extra goes to claude:
                        scc -c        scc "fix the failing tests"
  scc yolo            No permission prompts. The network firewall is on
  scc remote          Continue from claude.ai/code or your phone
  scc shell [cmd]     A shell in the sandbox, or run one command

Set up (once)
  scc setup           Signing, GitHub, clipboard, screenshots, firewall
  scc add <package>   Add a system package. No name lists yours
  scc remove <pkg>    Remove one again
  scc login           Sign in again, or switch account

Look after it
  scc update          Update scc, its tools and Claude Code
  scc doctor          Find problems and how to fix them
  scc reset           Like new, but still signed in
  scc uninstall       Remove everything scc ever created

Flags, before the arguments for claude
  --hardened          Read-only system and firewall on
  --profile NAME      Separate login, chats and tools
  --                  Pass everything after this to claude as it is

Built in: Node, Bun, .NET, Go, Rust, Python, C/C++, gh and a headless browser.
setup, update, reset and uninstall have more options: scc <command> --help.
More settings and environment variables are in the README.

scc is source-available under PolyForm Noncommercial 1.0.0 and is not
affiliated with Anthropic. It runs Anthropic's official Claude Code unmodified.
EOF
}
