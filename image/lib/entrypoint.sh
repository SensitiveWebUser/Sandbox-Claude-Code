#!/bin/sh
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# Runs as root only to map 'node' to the host user, fix volume ownership and
# raise the firewall. Then drops to that user and runs the command.
set -eu

# The user's PATH and HOME point into volumes the agent can write. Root must never
# run a program, or read a dotfile, that an earlier session planted there.
USER_PATH="${SCC_USER_PATH:-$PATH}"
USER_HOME="${SCC_USER_HOME:-$HOME}"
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
[ "$TARGET_UID" != 0 ] || [ "${SCC_FIREWALL:-0}" != 1 ] \
    || die "the firewall cannot hold back an agent that runs as root"
case "$TARGET_UID$TARGET_GID" in *[!0-9]*) die "HOST_UID and HOST_GID must be numbers" ;; esac

# A read-only rootfs (--hardened) can't edit /etc/passwd, so use numeric ids.
if touch /etc/.scc-rwtest 2>/dev/null; then
    rm -f /etc/.scc-rwtest
    # Not usermod: it also walks the whole home volume on every start, and fails
    # when a file of another session disappears meanwhile.
    sed -i "s/^node:x:[0-9]*:/node:x:$TARGET_GID:/" /etc/group
    sed -i "s/^node:x:[0-9]*:[0-9]*:/node:x:$TARGET_UID:$TARGET_GID:/" /etc/passwd
    run_as=node
else
    run_as="$TARGET_UID:$TARGET_GID"
fi

# One volume at a time (-xdev), inner one first. -h never follows the agent's
# symlinks. The top folder comes last, so an interrupted run is repeated. A file
# that cannot be changed, such as a read-only mount, must not stop every start.
for dir in /home/node/.claude /home/node; do
    if [ -d "$dir" ] && [ "$(stat -c %u:%g "$dir")" != "$TARGET_UID:$TARGET_GID" ]; then
        find "$dir" -xdev -mindepth 1 -depth ! -path /home/node/.gitconfig \
            -exec chown -h "$TARGET_UID:$TARGET_GID" {} + \
            || echo "scc: some files in $dir keep their old owner, see above" >&2
        chown -h "$TARGET_UID:$TARGET_GID" "$dir"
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
# gosu sets HOME from /etc/passwd, which does not know the uid when --hardened
# kept that file read-only.
exec /usr/sbin/gosu "$run_as" /usr/bin/env HOME="$USER_HOME" "$@"
