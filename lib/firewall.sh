# shellcheck shell=bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# lib/firewall.sh: decide whether the egress firewall is on for a run.

# scc_firewall_mode <on|off>, the default for this command (on for yolo). Echoes
# "firewall" or "open". --hardened always wins, and says so if it overrides you.
scc_firewall_mode() {
  local v; v="$(scc_setting firewall)"
  case "$v" in
    on|off) ;;
    auto) v="$1" ;;
    # A typo must never be the reason the firewall is off.
    *) scc_warn "unknown firewall setting '$v', turning the firewall on"; v=on ;;
  esac
  if [[ "${SCC_HARDENED:-0}" == 1 && "$v" == off ]]; then
    [[ "$(scc_setting firewall)" == auto ]] || scc_warn "--hardened overrides firewall=off: the firewall is on"
    v=on
  fi
  if [[ "$v" == on ]]; then echo firewall; else echo open; fi
}
