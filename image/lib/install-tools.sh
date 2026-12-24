#!/bin/bash
# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE).
# Build-time installer for the image's tools. Usage: install-tools.sh <group>.
# Everything goes to system paths, since the home directory is a volume.
set -euo pipefail

# shellcheck source=image/versions.env
. "$(dirname "$0")/versions.env"
export DEBIAN_FRONTEND=noninteractive
ARCH="$(dpkg --print-architecture)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
PARTIAL="${SCC_PARTIAL:-/var/cache/scc}"
mkdir -p "$PARTIAL"

# The versions.env value for this CPU: pick GO_SHA256 -> $GO_SHA256_amd64.
pick() { local v="${1}_${ARCH}"; printf '%s' "${!v:?no $v in versions.env}"; }

# Usage: fetch <url> <sha256|sha512> <checksum> <name>  -> $TMP/<name>
# Some servers drop long downloads, so resume for as long as the file still grows.
# The partial file is kept in a build cache, so a failed build continues from it.
fetch() {
    local part="$PARTIAL/$3" stuck=0 before size
    size="$(stat -c %s "$part" 2>/dev/null || echo 0)"
    until printf '%s  %s\n' "$3" "$part" | "${2}sum" --status -c - 2>/dev/null; do
        before="$size"
        if curl -fsSL --connect-timeout 20 --speed-limit 1000 --speed-time 30 -C - "$1" -o "$part"; then
            printf '%s  %s\n' "$3" "$part" | "${2}sum" --status -c - && break
            rm -f "$part"
            echo "scc-build: checksum mismatch for $1" >&2; exit 1
        fi
        size="$(stat -c %s "$part" 2>/dev/null || echo 0)"
        if [[ "$size" -gt "$before" ]]; then stuck=0; else stuck=$((stuck + 1)); fi
        [[ "$stuck" -lt 5 ]] || { rm -f "$part"; echo "scc-build: could not download $1" >&2; exit 1; }
        echo "scc-build: connection dropped at $((size / 1000000)) MB, resuming: $4" >&2
        sleep 1
    done
    mv "$part" "$TMP/$4"
}

# The agent needs no setuid binaries, and each one is an escalation path. Runs in
# the layer that installs packages, so the bits never ship.
finish_apt() {
    apt-get clean
    rm -rf /var/lib/apt/lists/*
    find / -xdev -perm /6000 -type f -exec chmod -s {} +
}

install_system() {
    printf 'Acquire::Retries "5";\nAcquire::http::Pipeline-Depth "0";\n' \
        > /etc/apt/apt.conf.d/80-scc-robust
    apt-get update
    local packages=(
        # Needed by scc, Claude Code and Node: privilege drop, firewall, libraries.
        ca-certificates curl gosu iptables ipset iproute2 bind9-dnsutils jq
        libstdc++6 libgcc-s1 libatomic1 procps util-linux
        # Everyday command line.
        bc fd-find file fzf git git-lfs less lsof nano openssh-client patch
        ripgrep rsync strace tmux tree unzip vim-tiny xz-utils yq zip zstd
        # Building and checking code. libicu is required by .NET.
        bats build-essential cmake libicu76 libssl-dev ninja-build pkg-config
        shellcheck zlib1g-dev
        # Images, video, documents.
        ffmpeg ghostscript imagemagick pandoc poppler-utils qpdf
        fonts-liberation fonts-noto-color-emoji
        # Database and network clients.
        netcat-openbsd postgresql-client redis-tools socat sqlite3
        # Clipboard image paste.
        wl-clipboard xclip
    )
    apt-get install -y --no-install-recommends "${packages[@]}"
    ln -sf /usr/bin/fdfind /usr/local/bin/fd

    # Known GitHub host keys, so a push over SSH never stops at a prompt. From a file,
    # because GitHub's API refuses build machines that share a busy address.
    jq -er '.ssh_keys[] | "github.com " + .' "$(dirname "$0")/github.json" > /etc/ssh/ssh_known_hosts
    printf 'Host *\n    StrictHostKeyChecking accept-new\n' > /etc/ssh/ssh_config.d/scc.conf
    finish_apt
    gosu nobody true
}

install_languages() {
    local x64 gnu bun
    case "$ARCH" in
        amd64) x64=x64;   gnu=x86_64;  bun="x64-baseline" ;;
        arm64) x64=arm64; gnu=aarch64; bun=aarch64 ;;
        *) echo "scc-build: unsupported architecture $ARCH" >&2; exit 1 ;;
    esac

    fetch "https://nodejs.org/dist/v$NODE_VERSION/node-v$NODE_VERSION-linux-$x64.tar.xz" \
        sha256 "$(pick NODE_SHA256)" node.tar.xz
    tar -xJf "$TMP/node.tar.xz" -C /usr/local --strip-components=1 --no-same-owner \
        --exclude='*/CHANGELOG.md' --exclude='*/README.md'
    npm install -g --prefix /usr/local --allow-scripts=pnpm "pnpm@$PNPM_VERSION"

    # The baseline build also runs on CPUs without AVX2.
    fetch "https://github.com/oven-sh/bun/releases/download/bun-v$BUN_VERSION/bun-linux-$bun.zip" \
        sha256 "$(pick BUN_SHA256)" bun.zip
    unzip -qj "$TMP/bun.zip" '*/bun' -d /usr/local/bin
    chmod 755 /usr/local/bin/bun
    ln -sf bun /usr/local/bin/bunx

    fetch "https://go.dev/dl/go$GO_VERSION.linux-$ARCH.tar.gz" sha256 "$(pick GO_SHA256)" go.tgz
    tar -xzf "$TMP/go.tgz" -C /usr/local

    fetch "https://builds.dotnet.microsoft.com/dotnet/Sdk/$DOTNET_VERSION/dotnet-sdk-$DOTNET_VERSION-linux-$x64.tar.gz" \
        sha512 "$(pick DOTNET_SHA512)" dotnet.tgz
    install -d /usr/local/dotnet
    tar -xzf "$TMP/dotnet.tgz" -C /usr/local/dotnet --no-same-owner

    fetch "https://github.com/astral-sh/uv/releases/download/$UV_VERSION/uv-$gnu-unknown-linux-gnu.tar.gz" \
        sha256 "$(pick UV_SHA256)" uv.tgz
    tar -xzf "$TMP/uv.tgz" -C /usr/local/bin --strip-components=1 --no-same-owner
    UV_PYTHON_INSTALL_DIR=/opt/python UV_PYTHON_BIN_DIR=/usr/local/bin \
        uv python install --no-cache "$PYTHON_VERSION"
    ln -sf "python${PYTHON_VERSION%.*}" /usr/local/bin/python3
    ln -sf python3 /usr/local/bin/python

    fetch "https://static.rust-lang.org/rustup/archive/$RUSTUP_VERSION/$gnu-unknown-linux-gnu/rustup-init" \
        sha256 "$(pick RUSTUP_SHA256)" rustup-init
    chmod 755 "$TMP/rustup-init"
    RUSTUP_HOME=/usr/local/rustup CARGO_HOME=/usr/local/cargo "$TMP/rustup-init" -y \
        --no-modify-path --profile minimal -c clippy -c rustfmt --default-toolchain "$RUST_VERSION"
    # The agent adds targets, components and pinned toolchains here itself.
    chmod -R a+rwX /usr/local/rustup

    fetch "https://github.com/cli/cli/releases/download/v$GH_VERSION/gh_${GH_VERSION}_linux_$ARCH.tar.gz" \
        sha256 "$(pick GH_SHA256)" gh.tgz
    tar -xzf "$TMP/gh.tgz" -C /usr/local --strip-components=1 --no-same-owner --wildcards '*/bin/gh'

    rm -rf /root/.npm /root/.cache
}

install_browser() {
    npm install -g --prefix /usr/local "playwright@$PLAYWRIGHT_VERSION"
    # --only-shell: headless Chromium, without the much larger windowed build.
    PLAYWRIGHT_BROWSERS_PATH=/opt/playwright \
        playwright install --with-deps --only-shell chromium
    rm -rf /root/.npm /root/.cache
    finish_apt
}

# `scc add` runs this in a layer on top of the finished image.
install_packages() {
    apt-get update
    apt-get install -y --no-install-recommends "$@"
    finish_apt
}

group="${1:?usage: install-tools.sh system|languages|browser|packages <name>...}"
shift
"install_$group" "$@"
