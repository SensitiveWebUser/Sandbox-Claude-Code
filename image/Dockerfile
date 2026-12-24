# syntax=docker/dockerfile:1
#
# scc: sandboxed Claude Code
# Source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
#
# NOTICE: scc is an INDEPENDENT, UNOFFICIAL project. It is NOT affiliated with,
# endorsed by, or bundled with Anthropic or Claude Code. This image does not
# contain Claude Code. scc downloads Anthropic's official CLI on first run, from
# Anthropic's own installer, into a separate volume and runs it unmodified.
# "Claude"/"Claude Code" are Anthropic's. Use is governed by Anthropic's terms.
#
# Tool versions live in versions.env. Extra packages: `scc add <package>`.
FROM debian:trixie-slim

LABEL dev.scc=image

# Telemetry is off before anything is installed: the .NET SDK reports on install.
ENV DO_NOT_TRACK=1 \
    DISABLE_TELEMETRY=1 \
    DISABLE_ERROR_REPORTING=1 \
    DOTNET_CLI_TELEMETRY_OPTOUT=1 \
    DOTNET_NOLOGO=1 \
    DOTNET_GENERATE_ASPNET_CERTIFICATE=false \
    TESTINGPLATFORM_TELEMETRY_OPTOUT=1 \
    POWERSHELL_TELEMETRY_OPTOUT=1 \
    NEXT_TELEMETRY_DISABLED=1 \
    NUXT_TELEMETRY_DISABLED=1 \
    ASTRO_TELEMETRY_DISABLED=1 \
    GATSBY_TELEMETRY_DISABLED=1 \
    STORYBOOK_DISABLE_TELEMETRY=1 \
    TURBO_TELEMETRY_DISABLED=1 \
    NPM_CONFIG_UPDATE_NOTIFIER=false \
    NPM_CONFIG_FUND=false

COPY versions.env lib/install-tools.sh lib/github.json /usr/local/lib/scc/
RUN bash /usr/local/lib/scc/install-tools.sh system
RUN --mount=type=cache,target=/var/cache/scc \
    bash /usr/local/lib/scc/install-tools.sh languages
RUN bash /usr/local/lib/scc/install-tools.sh browser

# uid/gid 1000, remapped to the host user at start. The three directories become
# volume mount points, and a new volume inherits their ownership.
RUN groupadd --gid 1000 node \
    && useradd --uid 1000 --gid 1000 --create-home --shell /bin/bash node \
    && install -d -o node -g node /opt/claude /home/node/.claude

COPY --chmod=755 lib/ /usr/local/lib/scc/
COPY --chmod=755 bin/ /usr/local/bin/
# Created first: COPY would give a new directory the file's mode, and 644 locks the agent out.
RUN install -d -m 755 /etc/claude-code
COPY --chmod=644 CLAUDE.md /etc/claude-code/CLAUDE.md

# PATH and HOME are what root gets, also with `docker exec`: nothing the agent can write.
# The entrypoint gives the agent SCC_USER_PATH and SCC_USER_HOME. There /opt/claude comes first, so
# nothing in the home volume shadows the real CLI (a login shell can still put
# ~/.local/bin first, through the agent's own ~/.profile). npm -g goes to that volume,
# so it needs no root and persists. scc updates Claude itself: the install is
# mounted read-only in normal runs.
ENV HOME=/root \
    SCC_USER_HOME=/home/node \
    LANG=C.UTF-8 \
    CLAUDE_CONFIG_DIR=/home/node/.claude \
    DISABLE_UPDATES=1 \
    DISABLE_INSTALLATION_CHECKS=1 \
    IS_SANDBOX=1 \
    RUSTUP_HOME=/usr/local/rustup \
    DOTNET_ROOT=/usr/local/dotnet \
    NPM_CONFIG_PREFIX=/home/node/.npm-global \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/local/go/bin:/usr/local/cargo/bin:/usr/local/dotnet:/usr/sbin:/usr/bin:/sbin:/bin \
    SCC_USER_PATH=/opt/claude/.local/bin:/home/node/.local/bin:/home/node/.npm-global/bin:/home/node/.bun/bin:/home/node/.cargo/bin:/home/node/go/bin:/home/node/.dotnet/tools:/usr/local/sbin:/usr/local/bin:/usr/local/go/bin:/usr/local/cargo/bin:/usr/local/dotnet:/usr/sbin:/usr/bin:/sbin:/bin

# Login shells, such as every tmux window, start from Debian's own PATH.
RUN printf '[ "$(id -u)" = 0 ] || export PATH=%s\n' "$SCC_USER_PATH" > /etc/profile.d/scc.sh

# Must stay root: the entrypoint raises the firewall, then drops to node.
USER root
WORKDIR /home/node
ENTRYPOINT ["/usr/local/lib/scc/entrypoint.sh"]
CMD ["claude"]
