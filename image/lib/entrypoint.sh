#!/bin/sh
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# Runs as root only to map 'node' to the host user, fix volume ownership and
# raise the firewall. Then drops to that user and runs the command.
set -eu

# The user's PATH and HOME point into volumes the agent can write. Root must never
# run a program, or read a dotfile, that an earlier session planted there.
USER_PATH="${SCC_USER_PATH:-$PATH}"
USER_HOME="$HOME"
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export HOME=/root

die() { echo "scc: $*" >&2; exit 1; }

TARGET_UID="${HOST_UID:-1000}"
TARGET_GID="${HOST_GID:-$TARGET_UID}"

if [ "$(id -u)" != 0 ]; then
    # Fail closed: only root can raise the firewall, so never run without it.
    [ "${SCC_FIREWALL:-0}" != 1 ] \
        || die "the firewall was requested but the container did not start as root"
    export PATH="$USER_PATH" HOME="$USER_HOME"
    exec "$@"
fi

# The launcher refuses this too. This copy covers running the image directly.
[ "$TARGET_UID" != 0 ] || [ "${SCC_ALLOW_ROOT:-0}" = 1 ] \
    || die "refusing to run as uid 0 in the container (override: SCC_ALLOW_ROOT=1)"

# A read-only rootfs (--hardened) can't edit /etc/passwd, so use numeric ids.
if touch /etc/.scc-rwtest 2>/dev/null; then
    rm -f /etc/.scc-rwtest
    [ "$(id -g node)" = "$TARGET_GID" ] || groupmod -o -g "$TARGET_GID" node
    [ "$(id -u node)" = "$TARGET_UID" ] || usermod -o -u "$TARGET_UID" node
    run_as=node
else
    run_as="$TARGET_UID:$TARGET_GID"
fi

# One volume at a time (-xdev), inner one first. -h never follows the agent's
# symlinks, and .gitconfig is a read-only mount from the host.
for dir in /home/node/.claude /home/node; do
    if [ -d "$dir" ] && [ "$(stat -c %u:%g "$dir")" != "$TARGET_UID:$TARGET_GID" ]; then
        find "$dir" -xdev ! -path /home/node/.gitconfig \
            -exec chown -h "$TARGET_UID:$TARGET_GID" {} +
    fi
done

if [ "${SCC_FIREWALL:-0}" = 1 ]; then
    /usr/local/lib/scc/init-firewall.sh
fi

# This container's address, so Claude can give the user a working link.
SCC_IP="$(ip -4 -o addr show scope global 2>/dev/null | awk '{split($4, a, "/"); print a[1]; exit}')"
export SCC_IP

# As the user, not root: these paths are agent-writable and could be symlinks.
gosu "$run_as" env HOME="$USER_HOME" /usr/local/lib/scc/seed-home.sh

if [ "${1:-}" = claude ] && [ ! -x /opt/claude/.local/bin/claude ]; then
    die "Claude Code is not installed yet, run: scc update"
fi

export PATH="$USER_PATH" HOME="$USER_HOME"
exec /usr/sbin/gosu "$run_as" "$@"
