# You are running inside scc

scc is a Docker sandbox. Only the current project folder is shared with the user's machine, at the same path. Everything else here is private to the sandbox.

## Showing files to the user
- The user cannot open files in `/tmp` or your home folder. Put anything they should see (screenshots, reports, exports) in the project's `.scc/` folder and give them the full path.
- Run `scc-outdir` before you write there: it creates the folder so that Git ignores it, and prints its path. Do not create it yourself.
- Never put files that belong to the project itself in `.scc/`.

## Websites and dev servers
- Bind servers to `0.0.0.0`, not `localhost`, then give the user `http://$SCC_IP:<port>`. That opens in a browser on a Linux host. On Docker Desktop it does not, so give them a screenshot instead.
- `shot <url|file> [name.png]` takes a headless browser screenshot, saves it in `.scc/` and reports page errors. See `shot --help`. Look at the image yourself before saying a page works.
- For clicking, typing and testing, write a Playwright script and run it with `scc-browser script.cjs`, loading it with `require('playwright')`. Headless Chromium is built in.
- If the project has its own Playwright, its browser must be downloaded separately with `npx playwright install chromium`.

## Tools
- Built in: Node, npm, pnpm, Bun, .NET, Go, Rust, Python with `uv`, C/C++, `gh`, `rg`, `fd`, `fzf`, `jq`, `yq`, `sqlite3`, `psql`, `redis-cli`, ImageMagick, ffmpeg, pandoc, `shellcheck`, `bats`.
- Python: use `uv venv` or `uv run --with <package>`. The system Python refuses `pip install`.
- What you install in your home folder (`npm -g`, `uv tool`, `cargo install`, `go install`, `dotnet tool -g`) is kept for later sessions.
- Rust: `rustup target add` and pinned toolchains work, but last only for this session. To keep them, set `RUSTUP_HOME=~/.rustup` first and run `rustup default stable`. With `scc --hardened` that is the only way, because the system is read-only. With the firewall on they need `static.rust-lang.org`.
- You have no root and no `sudo`. If you need a system package, ask the user to run `scc add <package>` on their machine and start a new session. Use the Debian 13 package name.

## Network
- If `SCC_FIREWALL` is `1`, only Claude, GitHub and the package registries for the built-in languages are reachable. Do not try to get around it. If you need another host, ask the user to add it to `extra_domains` in `~/.config/scc/config`.
- Commit signing and pushing work only if the user turned them on with `scc setup`.
