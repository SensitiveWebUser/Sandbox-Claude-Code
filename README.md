# scc: sandboxed Claude Code

[![CI](https://github.com/SensitiveWebUser/Sandbox-Claude-Code/actions/workflows/ci.yml/badge.svg)](https://github.com/SensitiveWebUser/Sandbox-Claude-Code/actions/workflows/ci.yml)
![Platform: Linux + Docker](https://img.shields.io/badge/platform-Linux%20%2B%20Docker-informational)
![Launcher: pure Bash, no deps](https://img.shields.io/badge/launcher-pure%20Bash%2C%20no%20deps-89e051)
![License: PolyForm Noncommercial 1.0.0](https://img.shields.io/badge/license-PolyForm%20Noncommercial%201.0.0-blue)

Run Claude Code in a Docker sandbox, from any project, with one command. `cd` into a project, type `scc`, and the agent works on **that folder and nothing else on your machine**. Its tools are already inside: languages, a headless browser, database clients and more.

> ⚠️ **Independent project, not affiliated with Anthropic.** `scc` is an unofficial community wrapper. It does **not** own, control, bundle, or represent Claude Code or Anthropic. It installs Anthropic's official CLI at runtime and simply runs it in a container. "Claude" and "Claude Code" are Anthropic's. Your use of Claude Code is governed by Anthropic's terms. Provided as-is, no warranty (see [License](#license)).

## Quick start

You need Linux with [Docker Engine](https://docs.docker.com/engine/install/), and your user in the `docker` group. That group is root-equivalent on your machine, which is a property of Docker, not of scc.

```bash
curl -fsSL https://raw.githubusercontent.com/SensitiveWebUser/Sandbox-Claude-Code/main/install-remote.sh | bash
cd ~/some/project
scc
```

The first run downloads the image (several GB), installs Claude Code and signs you in. After that it starts right away. To read the installer first, download it with `-o install-remote.sh`, then run it with `bash`.

## Commands

Anything that is not one of these goes straight to `claude`, for example `scc -c` or `scc "fix the failing tests"`.

| Command | What it does |
|---|---|
| `scc` | Start Claude in this project |
| `scc yolo` | No permission prompts, with the network firewall on |
| `scc remote` | Continue from claude.ai/code or your phone, while the work stays in the sandbox |
| `scc shell [cmd]` | A shell in the sandbox, or run one command |
| `scc setup` | Choose what the sandbox may use. Remembered |
| `scc add <package>` / `scc remove <package>` | Extra Debian packages, kept for every project. `scc add` alone lists them |
| `scc login` | Sign in again, or switch account |
| `scc update` | Update scc, its tools and Claude Code |
| `scc doctor` | Find problems and how to fix them |
| `scc reset` | Like new, but still signed in |
| `scc uninstall` | Remove everything scc ever created |
| `scc help` / `scc version` | Also `-h`, `--help`, `-V` and `--version`. For Claude's own: `scc -- --help` |

Three flags go before the arguments for claude:

- `--hardened`: read-only system and firewall on. For code you do not trust, add a profile of its own: `scc --hardened --profile untrusted`.
- `--profile NAME`: a separate login, chats and tools, for example `scc --profile work`.
- `--`: pass everything after it to claude as it is.

## What is inside

- **Languages:** Node (with npm and pnpm), Bun, .NET, Go, Rust, Python (with `uv`), C and C++. Node and .NET are the newest LTS, the others the newest stable release. Exact versions are in [`versions.env`](./image/versions.env).
- **Browser:** headless Chromium with Playwright. `shot <url>` takes a screenshot, `scc-browser script.cjs` runs a Playwright script.
- **Tools:** `gh`, `git`, `rg`, `fd`, `fzf`, `jq`, `yq`, `tmux`, `cmake`, `shellcheck`, `bats`, ImageMagick, ffmpeg, pandoc, PDF tools, `sqlite3`, `psql`, `redis-cli` and more.
- **Telemetry is off** for Claude Code, .NET, Go and other tools that document a switch for it.

Claude is told about all of this, so you do not have to explain it. What Claude installs for itself (`npm -g`, `uv tool`, `cargo install`) is kept between sessions. It has no root, so for a system package it asks you to run `scc add <package>`.

### Seeing what Claude made

- **Files:** Claude puts screenshots and reports for you in a `.scc/` folder in the project. Git ignores it.
- **Websites:** Claude gives you a link to the sandbox's own address, such as `http://172.17.0.2:3000`, that opens in your browser. This works on Linux with Docker Engine, not with Docker Desktop. Other containers on Docker's default network can reach that address too.

## Settings

`scc setup` shows a menu for this project, `scc setup --all` for all projects. Everything is off until you turn it on:

| Setting | Values | What the sandbox gets |
|---|---|---|
| `ssh_agent` | `on`, `off` | Your SSH agent, for commit signing and push. Keys never enter the sandbox, but while it runs the agent can use them |
| `github` | `on`, `off` | Your `gh` token, for `gh` and git over https. It can do whatever that token can |
| `clipboard` | `on`, `off`, `x11` | Paste images with Ctrl+V. `on` is Wayland. `x11` also lets the sandbox watch your screen and keys |
| `screenshots` | `on`, `off`, a folder | Read-only access to `~/Pictures` or that folder |
| `firewall` | `auto`, `on`, `off` | `auto` means on for `yolo`, off otherwise |

To script it: `scc setup github=on`, or `scc setup github=` to go back to the default. Project settings are kept in `~/.config/scc/projects/`, not in the project, so a repo you clone can never change them.

A few rarely needed keys go in `~/.config/scc/config` by hand:

| Key | Default | Meaning |
|---|---|---|
| `extra_domains` | | Hosts the firewall also allows: `api.mycompany.com,cdn.mycompany.com` |
| `docker_args` | | Extra `docker run` arguments: `--memory 8g`. DNS, network and proxy ones also apply when Claude Code is downloaded. Can also undo any limit scc sets, for example with `--privileged` |
| `profile` | | Profile to use by default. Not together with `volume` |
| `pids_limit` | `2048` | Most processes the sandbox may start |
| `image`, `volume` | | Use another image or home volume. `scc update` leaves an image you built yourself alone if its name has no slash, unless you add `--build`. A name with a slash is downloaded |

Later wins: defaults, all projects, this project, environment, flags.

<details>
<summary>Environment variables</summary>

| Variable | Effect |
|---|---|
| `SCC_FIREWALL`, `SCC_SSH_AGENT`, `SCC_GITHUB`, `SCC_CLIPBOARD`, `SCC_SCREENSHOTS` | Override a setting for one run |
| `FIREWALL_EXTRA_DOMAINS`, `SCC_DOCKER_ARGS`, `SCC_PROFILE`, `SCC_PIDS_LIMIT`, `SCC_IMAGE`, `SCC_VOLUME` | Override a config key for one run |
| `CLAUDE_CODE_OAUTH_TOKEN` | Used instead of `scc login` when set |
| `SCC_ALLOW_ANY_DIR=1` | Allow running in your home directory or a folder that contains it (not advised) |
| `SCC_ALLOW_ROOT=1` | Allow running as root, which makes the agent root in the container (not advised) |
| `SCC_SKIP_OS_CHECK=1` | Skip the operating system check |
| `SCC_CONFIG`, `SCC_DIR` | Use another config file or install directory |
| `SCC_REPO`, `SCC_VERSION` | Repo and release for the installer and `scc update` |

</details>

## Using it from apps

- **Browser and phone:** `scc remote` uses Claude's [Remote Control](https://code.claude.com/docs/en/remote-control). Open claude.ai/code or the mobile app and keep the terminal open. It needs a normal `scc login` on a plan that includes it, and makes only outbound connections. If your account requires Trusted Devices, Claude refuses while telemetry is off. For that run only: `SCC_DOCKER_ARGS="-e DISABLE_TELEMETRY= -e DO_NOT_TRACK=" scc remote`.
- **[Herdr](https://herdr.dev):** run it on your machine with one `scc` per pane. scc presents itself as `claude` there, so Herdr can recognise it. Herdr's own hooks inside Claude do not reach out of the sandbox.
- **Claude desktop app:** not supported yet. It connects over SSH, which would need an SSH server in the sandbox.

## Updating, resetting, removing

Claude Code checks for a new version once a day in the background, and your next session uses it. `scc update` does it now, and also updates scc and its image. The built-in languages change when a new scc version is released.

`scc reset` removes everything Claude installed, your extra packages and scc's settings. It keeps your login and which profile you use, and asks before clearing chats.

`scc uninstall` lists what it found, asks once, and removes all of it: images, volumes, settings, `.scc/` folders and scc itself. Your projects and their `.claude/` settings stay. If you built images locally, Docker's shared build cache may remain, and it tells you how to clear that.

### Coming from 1.x

Run `scc self-update` once, then use `scc` as usual. The first run moves your login and chats to their own volume and removes the old Claude Code copy that used to linger there. `--with`, `--ssh-agent`, `--clipboard`, `--screenshots`, `scc init`, `scc trust` and `.scc.conf` are gone: languages are built in, and the rest is in `scc setup`.

## How the sandbox works

```mermaid
flowchart LR
    U["you run: scc"] --> L["launcher builds a<br/>hardened docker run"]
    L --> E["entrypoint as root:<br/>map to your user,<br/>raise the firewall"]
    E --> C["drop privileges:<br/>Claude Code,<br/>sees only your project"]
```

**Shared with the sandbox:** the current folder (read-write, at the same path), your `~/.gitconfig` (read-only), and what you turn on in `scc setup`. Not your SSH keys, the rest of your home, your environment or any credentials. scc refuses to run in your home directory, or in any folder that contains it.

**Limits on every run:** all Linux capabilities dropped except the six the startup needs, plus two network ones while the firewall is on (the startup uses them to set it up, the agent does not get them), `no-new-privileges`, a process limit, no `sudo`, no setuid programs, and the agent never runs as root.

**Three volumes keep state:**

| Volume | Holds | Removed by |
|---|---|---|
| `scc-claude` | Claude Code, from Anthropic's installer. Read-only for the agent | `scc uninstall` |
| `scc-login` | Login, settings and chats | `scc uninstall` |
| `scc-home` | What Claude installed, and caches | `scc reset` |

### The firewall

With it on, the sandbox reaches only Claude, GitHub, npm, PyPI, crates.io, Go modules, NuGet and your `extra_domains`. If it cannot start or cannot prove it works, the run stops. The list is in [`init-firewall.sh`](./image/lib/init-firewall.sh).

It lowers the risk of data leaving, it does not remove it. GitHub and the package registries accept uploads, several of them share servers with other sites, and DNS lookups stay possible. If GitHub does not give its current addresses, the list saved in the image is used, with a warning. Addresses are looked up once at start, so restart if an allowed host stops working in a long session.

### Honest limits

A container is not a virtual machine: the kernel is shared, so scc protects against a misbehaving agent, not against a kernel exploit. `yolo` is *bounded*, not harmless: the agent can still change your project and use whatever network and accounts you gave it, so review its work before you push. Chromium runs without its own sandbox, so the container is the only boundary around pages it opens.

Projects are not separated from each other: every session with the same profile shares one login, its chats and the installed tools. An agent in one project can read the chats of another, and can leave a tool or a Claude hook that runs in your next session, which may have no firewall or may have your GitHub token. Use `--profile` to keep them apart.

What the agent writes into your project can also run on your own machine later: git hooks and `.git/config`, `.envrc`, editor tasks, build scripts. With code you do not trust, look at those before you use git or open the project outside the sandbox.

With `--hardened` and a user ID other than 1000, `ssh` does not work in the sandbox, so use git over https there. Running scc as root (`SCC_ALLOW_ROOT=1`) works only without the firewall, because root could switch it off.

### Troubleshooting

Start with `scc doctor`. Beyond that:

- **The browser shows a code after you sign in:** paste it into the terminal. The sandbox has its own network, so the browser cannot reach it.
- **Sign-in still does not work:** run `claude setup-token` on a machine with a browser and set `CLAUDE_CODE_OAUTH_TOKEN`.
- **No DNS in containers:** put `{"dns": ["1.1.1.1", "9.9.9.9"]}` in `/etc/docker/daemon.json` and restart Docker.
- **Rust with a pinned toolchain or extra target:** with the firewall on, first allow `static.rust-lang.org` in `extra_domains`.
- **A project's own Playwright finds no browser:** run `npx playwright install chromium` in the sandbox. With the firewall on, first allow `cdn.playwright.dev` in `extra_domains`.

## Development

The launcher is plain Bash with no dependencies: `scc` loads `lib/`, with one file per group of commands in `lib/commands/`. Everything in the image is under `image/`. Running `./scc` from a checkout uses that checkout, so launcher changes apply immediately. After changing `image/`, run `./scc update --build`.

```bash
shellcheck -x scc install.sh install-remote.sh lib/*.sh lib/commands/*.sh \
  image/lib/*.sh image/bin/* scripts/*.sh tests/stubs/docker tests/e2e.sh
bats tests                                          # fast, with a fake docker
docker build -t scc:ci image && SCC_IMAGE=scc:ci bash tests/e2e.sh   # real containers
```

The end-to-end test creates and deletes scc's real volumes, so it refuses to run on a machine where scc is in use.

**Releasing:** run `scripts/bump-versions.sh` for new tool versions and GitHub's current keys and addresses, set `VERSION`, commit, and push a matching `vX.Y.Z` tag. The workflow builds and tests the image for amd64 and arm64, publishes it, and creates the release.

Contributions follow the [CLA](./CLA.md). Build rules are in [AGENTS.md](./AGENTS.md).

## License

`scc` is **source-available**, not "open source" in the OSI sense. It is licensed under the [PolyForm Noncommercial License 1.0.0](./LICENSE):

- ✅ **Free for any noncommercial use:** personal projects, study, research, hobby, nonprofits, education, government. Use it, modify it, share it.
- 💼 **Commercial use requires a separate license** from the copyright holder, who retains all commercial rights.
- 📝 It comes **as-is, with no warranty** (see the license text).

Contributions are welcome under the [Contributor License Agreement](./CLA.md), which keeps the project's commercial rights with the owner while you retain ownership of your own work.

## Not affiliated with Anthropic

`scc` is independent and unofficial. It is not endorsed by, sponsored by, or partnered with Anthropic, and it does not own or control Claude Code. It installs and runs Anthropic's official CLI without modification. Trademarks belong to their respective owners.
