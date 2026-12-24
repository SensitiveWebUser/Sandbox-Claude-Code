#!/bin/bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# Default-deny egress with a small allowlist. Run as root by the entrypoint, with
# NET_ADMIN+NET_RAW. Any failure aborts the run.
# Limits: addresses are resolved once at start (restart if a CDN moves), and DNS
# to the configured resolvers stays open as a narrow channel.
set -euo pipefail

ALLOWED_DOMAINS=(
    # Claude: API, sign-in and token refresh.
    api.anthropic.com claude.ai claude.com platform.claude.com
    # Package registries for the built-in languages.
    registry.npmjs.org
    pypi.org files.pythonhosted.org
    index.crates.io static.crates.io crates.io
    proxy.golang.org sum.golang.org
    api.nuget.org
)
EXTRA="${FIREWALL_EXTRA_DOMAINS:-}"
read -ra EXTRA_DOMAINS <<< "${EXTRA//,/ }"

die() { echo "scc-firewall: ERROR: $*" >&2; exit 1; }

[[ " ${EXTRA_DOMAINS[*]-} " != *" example.com "* ]] \
    || die "example.com cannot be in extra_domains, it is used to test that the firewall blocks"

echo "scc-firewall: configuring default-deny egress..." >&2

# On a user-defined network Docker lists only its own resolver, which asks the real
# ones from in here. It names those in a comment: # ExtServers: [host(127.0.0.53) 10.0.0.2]
nameservers() {
    local conf="${SCC_RESOLV_CONF:-/etc/resolv.conf}"
    {
        awk '/^nameserver[ \t]/ {print $2}' "$conf"
        sed -n 's/^# ExtServers: \[\(.*\)\].*/\1/p' "$conf" | tr ' ' '\n'
    } | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | sort -u || true
}

# Policies are still ACCEPT here, so the lookups below work.
iptables -F
ipset destroy scc-allow 2>/dev/null || true
ipset create scc-allow hash:net family inet

# GitHub limits this call per address, which a shared network uses up quickly. The
# list from the image comes from the same place, it is only older.
if ! GH_META="$(curl -fsSL --max-time 15 https://api.github.com/meta)"; then
    echo "scc-firewall: warning: could not fetch GitHub's IP ranges, using the ones saved in the image" >&2
    GH_META="$(cat "$(dirname "$0")/github.json")" || die "could not read GitHub's saved IP ranges"
fi
printf '%s' "$GH_META" \
    | jq -r '.git[]?, .api[]?, .web[]?, .packages[]?, .pages[]?' \
    | grep -v ':' \
    | while read -r cidr; do ipset add scc-allow "$cidr" -exist; done

for domain in "${ALLOWED_DOMAINS[@]}" ${EXTRA_DOMAINS[@]+"${EXTRA_DOMAINS[@]}"}; do
    found=0
    for ip in $(dig +short A "$domain" || true); do
        if [[ "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
            ipset add scc-allow "$ip/32" -exist
            found=1
        fi
    done
    [[ "$found" == 1 ]] || echo "scc-firewall: warning: could not resolve $domain, it stays blocked" >&2
done

iptables -A INPUT  -i lo -j ACCEPT
iptables -A OUTPUT -o lo -j ACCEPT
iptables -A INPUT  -m state --state ESTABLISHED,RELATED -j ACCEPT
iptables -A OUTPUT -m state --state ESTABLISHED,RELATED -j ACCEPT
while read -r ns; do
    iptables -A OUTPUT -d "$ns" -p udp --dport 53 -j ACCEPT
    iptables -A OUTPUT -d "$ns" -p tcp --dport 53 -j ACCEPT
done < <(nameservers)

# The host's own address on the bridge, so the user can open a dev server.
GATEWAY="$(ip -4 route show default | awk '{print $3; exit}')"
if [[ "$GATEWAY" =~ ^[0-9.]+$ ]]; then
    iptables -A INPUT -s "$GATEWAY" -p tcp -j ACCEPT
fi

iptables -A OUTPUT -m set --match-set scc-allow dst -j ACCEPT
iptables -A OUTPUT -j REJECT --reject-with icmp-port-unreachable
iptables -P INPUT   DROP
iptables -P FORWARD DROP
iptables -P OUTPUT  DROP

# IPv6 is closed entirely, also when it is not in use yet: the container can be
# connected to an IPv6 network later. Any interface besides loopback means it is
# in use, so failing to close it must abort.
close_ipv6() {   # joined with &&, because set -e does not apply before ||
    ip6tables -F \
        && ip6tables -A INPUT  -i lo -j ACCEPT \
        && ip6tables -A OUTPUT -o lo -j ACCEPT \
        && ip6tables -P INPUT   DROP \
        && ip6tables -P FORWARD DROP \
        && ip6tables -P OUTPUT  DROP
}
if ! ERR="$(close_ipv6 2>&1)"; then
    if grep -qv ' lo$' /proc/net/if_inet6 2>/dev/null; then die "could not close IPv6: $ERR"; fi
    # Without this file the kernel has no IPv6 at all.
    [[ ! -e /proc/net/if_inet6 ]] \
        || echo "scc-firewall: warning: IPv6 is not in use and could not be closed. Do not connect this container to an IPv6 network" >&2
fi

# Verify both directions. github.com rather than its API, which is rate limited.
curl -fsS --max-time 10 -o /dev/null https://github.com \
    || die "github.com is unreachable after setup"
# Without -f: an HTTP error is also an answer.
if curl -sS --max-time 5 -o /dev/null https://example.com 2>/dev/null; then
    die "egress is NOT blocked (example.com is reachable)"
fi
echo "scc-firewall: active (Claude, GitHub, npm, PyPI, crates.io, Go, NuGet + extras)" >&2
