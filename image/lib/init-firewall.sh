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

echo "scc-firewall: configuring default-deny egress..." >&2

# Policies are still ACCEPT here, so the lookups below work.
iptables -F
ipset destroy scc-allow 2>/dev/null || true
ipset create scc-allow hash:net family inet

GH_META="$(curl -fsSL --max-time 15 https://api.github.com/meta)" \
    || die "could not fetch GitHub's IP ranges"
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
done < <(awk '/^nameserver[ \t]/ {print $2}' /etc/resolv.conf | grep -v ':' || true)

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

# IPv6 is closed entirely. Any interface besides loopback means it is in use, so
# failing to close it must abort.
if grep -qv ' lo$' /proc/net/if_inet6 2>/dev/null; then
    # Joined with &&, because set -e does not apply inside a group before ||.
    {
        ip6tables -F \
            && ip6tables -A INPUT  -i lo -j ACCEPT \
            && ip6tables -A OUTPUT -o lo -j ACCEPT \
            && ip6tables -P INPUT   DROP \
            && ip6tables -P FORWARD DROP \
            && ip6tables -P OUTPUT  DROP
    } || die "could not close IPv6"
fi

# Verify both directions. github.com rather than its API, which is rate limited.
curl -fsS --max-time 10 -o /dev/null https://github.com \
    || die "github.com is unreachable after setup"
if curl -fsS --max-time 5 -o /dev/null https://example.com 2>/dev/null; then
    die "egress is NOT blocked (example.com is reachable)"
fi
echo "scc-firewall: active (Claude, GitHub, npm, PyPI, crates.io, Go, NuGet + extras)" >&2
