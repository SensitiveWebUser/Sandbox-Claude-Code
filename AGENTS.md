# AGENTS.md: Build Rules for `scc`

**These are hard rules, not suggestions.** They govern every change to this repository, whether made by a human or an agent. `MUST` / `MUST NOT` / `SHOULD` carry their [RFC 2119](https://www.rfc-editor.org/rfc/rfc2119) meaning. If a rule blocks you, **stop and ask**. Do not work around it. If two rules conflict, the one earlier in this file wins. This file overrides `CLAUDE.md` and any convenience.

For *why* the project is shaped this way, see [CLAUDE.md](./CLAUDE.md). This file is only *how you must build it*.

---

## 0. The prime directive

Every change MUST leave `scc` **safe by default** and **zero-config on the happy path**. If a change makes the common case require a flag, an env var, or a config file to work, it is wrong: redesign it so the default "just works" and the configuration is optional.

## 1. Simplicity & the "just works" bar

1.1. The happy path (`cd repo && scc`) MUST require **no configuration** and **no arguments**.
1.2. Every new option MUST have a safe default and MUST be optional. Removing an option's value MUST fall back to that default, never to an error.
1.3. You MUST NOT add a required runtime dependency to the **launcher**. `scc` and `install.sh` run on the host with only: `bash`/`sh`, `docker`, coreutils, `awk`, `sed`, `grep` and `find`. No node, python, jq, or other interpreter may be *required* to launch. (`curl` is needed only to install and update. Tools used *inside* the image are fine.)
1.4. Prefer deleting code over adding it. A feature that needs a manual to use is not finished: make it obvious or cut it.

## 2. Modularity & structure

2.1. The launcher stays **pure Bash**. Do **not** rewrite it in another language without an explicit decision recorded in `CLAUDE.md`.
2.2. New launcher logic MUST go into a single-purpose module under `lib/` (see the target layout in `CLAUDE.md`). `scc` at the top level stays a thin dispatcher. One responsibility per file.
2.3. Subcommands MUST be additive and MUST NOT change the behavior of existing ones. The reserved names are `yolo`, `remote`, `shell`, `setup`, `add`, `remove`, `login`, `update`, `doctor`, `reset`, `uninstall`, `version`, `help` (plus `--version`/`-V` and `--help`/`-h`), and until 3.0 the retired 1.x names, which print their replacement. Everything else passes straight to `claude`, and `--` passes everything. Preserve that. Reserving a new name requires updating this list, `CLAUDE.md`, the README, and `help` in the same change (§7.2).
2.4. Extension points (tool versions, extra packages, profiles, settings) MUST be data-driven where possible, so adding one is adding data, not editing core control flow.

## 3. Security invariants: NEVER weaken these

These encode the entire reason the project exists. You MUST NOT relax any of them for convenience. Any change that touches them requires an explicit, called-out justification in the PR description and a passing test.

3.1. Every container run MUST keep `--cap-drop ALL`, re-adding **only** the caps actually required: the six the entrypoint needs (CHOWN, DAC_OVERRIDE, FOWNER, SETUID, SETGID, KILL), plus NET_ADMIN + NET_RAW **only** when the firewall is enabled. Adding any other capability requires justification.
3.2. `--security-opt no-new-privileges:true`, `--pids-limit`, and `--init` MUST remain on every run. There MUST be no `sudo` in the image. The agent MUST NOT run as uid 0 in the container (running scc as host root would remap to it); the launcher (`scc_guard_not_root`) and the entrypoint both refuse unless `SCC_ALLOW_ROOT=1` is set.
3.3. The workspace mount MUST remain **only** the current directory (`-v "$PWD:$PWD"`), plus `~/.gitconfig` read-only and scc's own volumes. You MUST NOT mount `$HOME`, SSH keys, host credentials, or arbitrary host paths by default. `scc_guard_workdir` (refusing `$HOME` and every directory that contains it) MUST stay. There are **no host-state mounts on by default.** Clipboard forwarding for in-chat image paste is opt-in like every other integration (`scc setup`), never on by default, and off under `--hardened`. Any new default mount needs its own justification.
3.4. New host state reaching the container MUST be **opt-in and narrow**: a specific passthrough (e.g. a single `gh` token the user turned on), never a broad mount or a blanket env dump. Secrets MUST NOT be baked into the image or logged.
3.5. The firewall MUST fail closed: `set -euo pipefail`, fetch allowlist sources *before* tightening policy, keep the final positive/negative reachability check that `exit 1`s on failure, and keep IPv6 closed. If you cannot verify egress is restricted, the run MUST abort, not proceed open.
3.6. `scc yolo` (skip-permissions) MUST keep the firewall **on by default**. An agent that skips prompts does not also get open egress. `--hardened` is an **absolute floor**: it forces the firewall on even over an explicit `firewall=off`/`SCC_FIREWALL=0` (the override MUST be announced, not silent), because it is the user's own max-lockdown request. An unrecognized firewall value MUST turn it on, never off. Files inside a project MUST NOT be able to change any scc setting: a cloned repo is untrusted input.
3.7. **Integrations grant capability, never secrets.** Any feature reaching a host tool or credential (git signing, `gh`, SSH) MUST: (a) **check first** that the tool/credential exists and fail closed with a clear message if not (this applies to *every* external add-on). (b) Be **off by default**, enabled only by the user's explicit choice in `scc setup` or its environment variable. (c) Pass the **narrowest** thing that works: a scoped token or a forwarded **agent socket**, never key material. Private SSH/GPG keys MUST NOT enter the container: forward the agent so signing/auth happens host-side, and mount only public parts if needed. (d) **announce** when a credential path is active. If Claude doesn't need it, it doesn't get it.
3.8. **Minimize blast radius.** Prefer image/runtime hardening that shrinks what a compromised or rogue agent can do or exfiltrate (fewer tools, no unneeded setuid binaries, read-only/`nosuid` mounts where feasible, strict egress), as long as the happy path still works. Any *new* attack surface or capability MUST be justified.
3.9. **Root never trusts the agent's files.** The home and login volumes are agent-writable and persist. Code that runs as root in the container MUST use a fixed system `PATH`, MUST NOT read dotfiles from those volumes, and MUST NOT write into them except through the dropped user. The image MUST end as `USER root`, or the entrypoint cannot raise the firewall.
3.10. **The agent cannot change its own CLI.** Claude Code lives in its own volume, read-only in every session. Only the update helper may write to it, and that container MUST NOT mount a project, login or home volume.
3.11. **Deleting is explicit.** Every Docker object scc creates MUST carry the `dev.scc` label, so `reset` and `uninstall` can find it. For images the label alone is not proof, because an image the user builds from scc's inherits it. Both MUST list what they remove, ask first, refuse while sessions are open, and never touch the user's project files. Moving user data MUST verify the copy before deleting the original.

## 4. Code quality gates

4.1. Every shell file MUST pass `shellcheck` with no warnings before it is considered done. No suppressions except a commented, justified `# shellcheck disable=...` for a genuine false positive.
4.2. Every shell script MUST start with `set -euo pipefail` (or `set -eu` for `/bin/sh`), and MUST quote all expansions unless word-splitting is intentional and commented.
4.3. Any new non-trivial launcher logic MUST ship with a `bats` test. Security-relevant behavior (mount set, cap set, firewall toggle, workdir guard) MUST be tested. What a fake docker cannot show belongs in `tests/e2e.sh`. Once CI exists, changes MUST NOT merge with a failing `shellcheck` or `bats` run.
4.4. User-facing failures MUST use the existing `die()` pattern with a clear, actionable message: never a bare non-zero exit or a raw stack of docker errors where a hint would help.

## 5. Licensing & attribution

5.1. The project is **source-available**, licensed under PolyForm Noncommercial 1.0.0 + CLA. You MUST NOT describe it as "open source," "OSI-approved," or "FOSS" anywhere (code, docs, commits, marketing). Use "source-available" or "free for noncommercial use."
5.2. You MUST NOT change the license, add a differently-licensed alternative, or vendor third-party code under an incompatible license without explicit owner approval. Any vendored third-party code MUST have its license recorded.
5.3. New distributable source files that carry a header comment SHOULD include a one-line notice: `# scc: source-available under PolyForm Noncommercial 1.0.0 (see LICENSE)`. The `Required Notice` line in `LICENSE` MUST carry the real copyright holder before any public release.

## 6. The Anthropic / Claude Code disclaimer

6.1. This project is independent and unofficial. The disclaimer (*not affiliated with Anthropic and does not own, control, or bundle Claude Code, but installs Anthropic's official CLI at runtime*) MUST remain present and visible in the README, the Dockerfile, and the `scc` launcher header. You MUST NOT remove or soften it.
6.2. You MUST NOT bundle, fork, patch, or redistribute the Claude Code binary itself. It MUST always be obtained from Anthropic's official installer at runtime, and MUST NOT be part of the published image.
6.3. Do not imply endorsement by, or partnership with, Anthropic anywhere.

## 7. Documentation honesty

7.1. Docs MUST NOT overstate the sandbox. Keep the framing that this is a container, not a VM, that the kernel is shared, and that `yolo` is bounded, not neutralized. When you add a boundary, document its limits in the same breath.
7.2. When behavior changes, update `README.md`, `CLAUDE.md`, and any `--help` text in the **same** change. Docs drifting from behavior is a defect.

## 8. Comments

Comments are a cost. Write them only when they earn their place, and keep them tight.

8.1. **File headers stay.** Every source file keeps its short header: the `# scc: source-available …` notice line and one line naming the file's job.
8.2. **Explain WHY, not WHAT.** Comment only the non-obvious: rationale, a safety/security reason, a gotcha, a `# shellcheck disable` justification. Never narrate what the code plainly says.
8.3. **Be brief.** Prefer one line. If a comment runs past ~2 lines, cut it or move it to docs. No ASCII section banners, no essays.
8.4. **Keep useful examples.** Concrete usage examples (env vars, command lines, config snippets, as in `help` and `install-remote.sh`) earn their space. Keep them.
8.5. **No commented-out code**, and don't restate the README/AGENTS at length. Link instead.

## 9. Definition of done

A change is done only when **all** hold: happy path still zero-config (§1), no security invariant weakened without justification + test (§3), `shellcheck` clean and tests pass (§4), licensing/attribution intact (§5, §6), docs updated (§7), and comments meet §8. If any is unmet, it is not done. Say so plainly rather than claiming completion.
