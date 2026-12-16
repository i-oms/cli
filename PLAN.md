# CLI Toolbox — Project Plan

Project-wide work plan. Tool plans stay inside their module
(`tools/<name>/PLAN.md`). Follow [AGENTS.md](AGENTS.md) strictly.

## Working rule (read first)

This file is the project blueprint. Per [AGENTS.md](AGENTS.md) invariant 1,
it changes only with the user's explicit permission for that specific change:
show the exact edit, then wait.

1. **Propose first** — before work, read this file and propose the task (goal,
   scope, steps) plus the exact edit that adds it. Work starts only after the
   user approves that edit.
2. **Do the work** — follow the approved task and stay in scope. Report
   progress in the conversation; tick the plan's steps only when the user
   permits that edit.
3. **Close it** — record the verification results, limitations and decisions in
   the durable doc they belong to (`CHANGELOG.md`, code comments,
   `AGENTS.md`/`DESIGN.md`), then propose the exact edit that removes the task
   from this file (invariant 13) and wait. Completed tasks do not stay in the
   plan.

No task is too small for an entry. If a session ends before an approved edit
lands, state the current state and the exact next step in the response so the
next agent can ask for it.

## Goal

One entry point for a growing set of terminal tools, with every tool (and the
dispatcher itself) sharing the TUI language in [DESIGN.md](DESIGN.md).

## Status

| #   | Task                                                                  | Status                                                                    |
| --- | --------------------------------------------------------------------- | ------------------------------------------------------------------------- |
| R1  | `check.sh` + CI on Linux, macOS, Windows                              | blocked — step 8 waits for the owner's first push, then the three CI logs |
| C1  | CI triggers: PRs to main + direct main pushes, skip post-merge re-run | active                                                                    |
| C2  | CI speed: quick checks, frames on Linux only, 15-min job timeout      | active                                                                    |
| U2  | Every page in the TUI: dialogs, inputs, viewer, output, forms         | active                                                                    |
| V2  | Browse everything: paged viewer for rows, logs and long lists         | active                                                                    |

### C1 — CI triggers (2026-12-13)

Goal: CI runs on pull requests targeting `main` and on direct pushes to
`main` only; a push to `main` produced by merging a PR whose CI passed is
skipped (no second run of the same code).

1. [ ] `.github/workflows/ci.yml`: triggers restricted to `main`; a `gate`
       job sets `run=false` for merge-commit (`Merge pull request #N`) and
       squash (`... (#N)`) subjects on push events; the check matrix needs it.
       Limitation: rebase merges carry no marker and still re-run.
2. [ ] Docs: CONTRIBUTING.md CI paragraph, CHANGELOG `[Unreleased]`.
3. [ ] Verify: YAML parses; gate logic tested on sample commit messages;
       first real proof is the next PR + merge on GitHub.

### C2 — CI speed (2026-12-14)

Goal: a CI run finishes in minutes. Measured on Windows: `check.sh --quick
--no-frames` 53 s, `check-frames.sh --quick all` > 10 min, `disk --list`

> 45 min (unbounded `du` over every cache folder).

1. [x] `.github/workflows/ci.yml`: ubuntu runs `check.sh --quick`; macOS and
       Windows (and macOS `/bin/bash`) run `check.sh --quick --no-frames`;
       `timeout-minutes: 15` on the check job.
2. [x] Docs: CONTRIBUTING.md CI paragraph, CHANGELOG `[Unreleased]`.
3. [ ] Verify: YAML parses; `bash check.sh --quick --no-frames` passes here;
       first real proof is the next PR run on GitHub.
       Follow-up (not in C2): bound each cache `du` in `disk --list` with `ut_tmo`.

### U2 — Every page in the TUI (2026-12-15)

Goal: no action drops to a plain shell screen. Same theme (DESIGN.md), bash
3.2-safe, no new dependencies. Exceptions: interactive shells, the user's
editor and sudo's password prompt, opened and closed through a themed screen.

1. [x] DESIGN.md first: action screen, dialog, input, picker, viewer, output
       panel, form; replaces "destructive keys always confirm outside the TUI".
2. [x] `lib/tui.sh`: `term_open` / `term_close` stay on the alternate screen;
       `confirm_yes`, `ask`, a new masked `ask_secret` and `pick_file` become
       themed. Plain prompts remain when no TUI is open.
3. [x] `lib/tui.sh`: `page` becomes a scrollable viewer; `run_shown` shows its
       output in a scrollable panel; followed logs stop on Ctrl-C.
4. [x] Move direct prompts, `less` calls and `restore_term` exits (agents,
       cli.sh, db, docker, firewall, health, logs, runners, ssl) to these.
5. [x] Shared form page; convert multi-question wizards one tool at a time,
       starting with ssh, cron, docker.
6. [ ] Verify: `check.sh`, frame fixtures for every new screen, key tests;
       owner's live-terminal run. Update AGENTS.md, README.md, CHANGELOG.md.

### V2 — Browse everything, a block at a time (2026-12-16)

Goal: no view ends at a fixed limit without a way to go on, and none loads
everything at once. Bash 3.2-safe, no new dependencies.

1. [x] DESIGN.md, then `lib/tui.sh`: the viewer takes a block source. It loads
       the next / previous block at an edge, keeps a bounded window, `g` / `G`
       go to the real start / end, `/` can search on past the loaded part
       (Esc stops). The footer shows the position and whether more follows.
       Plain `page` goes past 20,000 lines from its temp file.
2. [x] db rows: scrolling crosses pages; filter, order, expand and count are
       viewer keys. Default order = primary key, else a notice that the
       order is not fixed. "rows 101-200 of ~N"; exact total only on `c`.
3. [x] db lists: tables, objects and Redis keys say when they are capped and
       a key loads more.
4. [x] logs: files by byte block, journal by cursor, event log by record ID,
       docker and macOS by time; rotated copies stay separate. Search
       results are paged too.
5. [x] docker, nginx, services, runners, cron, users, firewall: log history
       opens in the same viewer; live follow stays.
6. [x] disk: whole-file view; load more for large files and duplicates.
       Audit the remaining fixed limits (git, proc, backup, `det_list`).
7. [ ] Verify: `check.sh`, frames, key tests; a >200 MB log, a table with
       1M+ rows on throwaway containers, bash 3.2. Update the tool
       AGENTS.md files, README.md and CHANGELOG.md.

## Roadmap (written 2026-12-11, nothing started)

Tasks in the order to take them: R1 and R2 make every later task cheaper to
verify, R3–R6 are small and independent, R7–R8 are larger, R9–R12 are new
tools, S1–S5 are small additions. One task at a time: ask permission to move
its row into the Status table as `active`, ask before ticking its steps, then
clear it (working rule above). Every step is sized to be one sitting.

**Done means, for every task:** the fast checks and the portability audit of
AGENTS.md §6 pass (`check.sh` once R1 exists); frames swept for any UI
change, 0 failures; `AGENTS.md`, `README.md`, `DESIGN.md` and `CHANGELOG.md`
updated in the same change; what could not be run (macOS, a real TTY) is
said plainly; the task is removed from this file.

| #     | Task                                             | Size   | Needs |
| ----- | ------------------------------------------------ | ------ | ----- |
| R3    | Shared action log                                | S      | —     |
| R4    | `host_tool` in the library + jumps between tools | S      | —     |
| R6    | Shell completions                                | S      | —     |
| R7    | `--json` for the plain tables                    | L      | R1    |
| R8    | Remote mode (`toolbox @host <tool>`)             | L      | R4    |
| R9    | New tool `updates`                               | L      | R2    |
| R10   | New tool `k8s`                                   | L      | R2    |
| R11   | New tool `vpn`                                   | M      | R2    |
| S1–S5 | Small additions to existing tools                | S each | —     |

### R1 — `check.sh` and CI on three systems

Goal: one command runs every fast check, and GitHub runs it on Linux, macOS
(`/bin/bash` 3.2) and Windows Git Bash on every push. Closes the backlog
line "CI syntax-checks 3 of 27 scripts, on tags only" and most "not
verified: macOS" notes for the non-interactive paths.

1. [ ] Write `check.sh` (repo root, LF, `100755`, bash 3.2-safe, no
       dependencies). It runs children with `"$BASH"`, so `/bin/bash check.sh`
       tests 3.2 all the way down. Sections, each printing `ok` / `FAIL` and
       counted: `bash -n` over `cli.sh bootstrap.sh check-theme.sh check.sh
lib/*.sh tools/*/run.sh` (globbed, so a new tool is covered with no
       edit); the two portability greps of §6 (must print nothing);
       `check-theme.sh`; `cli.sh list`, `help`, `version`; `cli.sh
does-not-exist` must exit 2; `<tool> --help` for every tool must exit 0
       and print at least 5 lines.
2. [ ] Add the `--list` section: every tool, output discarded, with the
       exit codes §5 documents as acceptable (docker, nginx, services, ports,
       hosts, logs: 0 or 1; `logs --check`: 0 or 2; the rest 0). `--quick`
       skips the slow ones (disk, logs, health). Tests that write state get
       scratch paths through the tools' env overrides (`HEALTH_STATE`, …) —
       never the checkout.
3. [ ] Add the mode check: when in a git checkout, `git ls-files -s` must
       show `100755` for `cli.sh`, `bootstrap.sh`, `check*.sh` and every
       `tools/*/run.sh` (read-only git; skipped outside a checkout).
4. [ ] Run it here with `bash check.sh` and `./check.sh`; fix what it finds.
5. [ ] Add `.github/workflows/ci.yml`: on `push` (branches) and
       `pull_request`, `permissions: contents: read`, matrix `ubuntu-latest`,
       `macos-latest`, `windows-latest` (`shell: bash` is Git Bash there). Steps:
       checkout, `bash check.sh`; on macOS also `/bin/bash check.sh` and print
       `/bin/bash --version` so the log proves 3.2.
6. [ ] Make `release.yml`'s "Sanity checks" step call `bash check.sh
--quick` instead of its six lines.
7. [ ] Docs: AGENTS.md §3 (map), §6 (the long list becomes "run
       `./check.sh`", the list stays as its description), CONTRIBUTING.md,
       CHANGELOG. Remove the CI clause from the audit backlog below.
8. [ ] After the first push by the owner: read the three job logs, fix
       macOS / Linux failures as their own plan entries (expect some: BSD `ls`,
       `find`, `stat`-free paths have only been read, never run).

### R3 — Shared action log

Goal: one record of every command the toolbox ran for the user, across all
tools. Possible cheaply because every change passes `run_shown` or `quick`.

Decisions: one file, `actions.log` at the toolbox root (resolved from the
library's own location, git-ignored), since the log belongs to the toolbox
like `lib/` does (invariant 5's stated exception; record it there). A lone
tool copy or an unwritable root logs nothing, silently. Only the **shown**
text is logged (`SHOWN`, already masked by each tool's `cmd_label` —
`VAR=***`, "(token in the environment)"), never `"$@"`.
`TOOLBOX_NO_LOG=1` turns it off.

1. [ ] `lib/tui.sh`: `act_log RC TEXT` — appends
       `YYYY-MM-DD HH:MM:SS|tool|rc|text` (`ctl_clean`ed, `|` in the text kept:
       it is the last field). Time without a fork: `printf '%(…)T'` on bash
       ≥ 4.2, one `date` on 3.2 (never on the render path). Grep every
       `tools/*/run.sh` for the name first (`check-theme.sh` rule).
2. [ ] Call it at the end of `run_shown`. For `quick`: compute the label
       when the action starts (`ACT_SHOWN`), log in `act_apply` with the job's
       exit code.
3. [ ] Audit for leaks: grep every `run_shown` / `quick` call whose argv can
       carry a secret and confirm its tool's `cmd_label` masks it (ssl, db,
       runners, users `chpasswd`, backup). Fix any gap in the tool's
       `cmd_label`, not in the log.
4. [ ] Trim: when the file passes 2,200 lines keep the newest 2,000 (temp
       file + `mv`), checked once per TUI start in a background job.
5. [ ] `cli.sh log [N]`: print the newest N (default 30) as a plain table.
       New reserved name — AGENTS.md §4 commands table and reserved list.
6. [ ] Dispatcher TUI: a key (pick a free one against DESIGN.md §6's key
       map) pages the log through the shared `page`; add it to help and footer.
7. [ ] `.gitignore`, uninstall leaves nothing special (the folder goes as a
       whole). Tests: a stub tool run through `run_shown` rc 0 / rc 3, a `quick`
       action, a masked secret, unwritable root, `TOOLBOX_NO_LOG`, the trim at
       2,201 lines. Frames for the dispatcher (footer change).
8. [ ] Docs: AGENTS.md §3/§4/§8 ("log `SHOWN`, never argv"), DESIGN.md §6,
       README, CHANGELOG.

### R4 — `host_tool` in the library, and jumps between tools

Goal: `tools/health/run.sh:3750` (`open_tool`) and `cli.sh:1128`
(`launch_selected`) stop being twins; any tool can open another.

1. [ ] `lib/tui.sh`: `host_tool NAME CMD…` — `term_suspend`,
       `draw_handoff NAME`, run `TOOLBOX_HOST=1 CMD…`, and for a code other
       than 200/201 print the "returned / exited with code" line and the Enter
       step; then `init_term`, clear, `refresh_size`. Result in `HOST_TOOL_RC`;
       the caller decides what 200 / 201 / other mean. The return label ("the
       toolbox" vs `$TUI_NAME`) is a parameter or `TUI_NAME`.
2. [ ] `cli.sh` `launch_selected` uses it (keeps its own `QUIT_ALL`,
       `build_list`, toasts). Stub tools exiting 0, 3, 200, 201 → same
       behaviour as before; dispatcher frames unchanged.
3. [ ] Sheet layer: `sheet_open_tool NAME` on top of it — refuses with a
       toast when `cli.sh` or `tools/NAME/tool.conf` is not beside the tool,
       stops the background job, maps 201 to `host_exit quit`, calls
       `on_return`. Health's `open_tool` becomes a call to it. Re-run health's
       event suite.
4. [ ] Jumps, one step each, each a key shown in the detail pane's hints
       and help (pick keys free in that tool): ports listener → `firewall`;
       ports / proc row owned by a container → `docker`; docker container →
       `logs`; nginx site with a certificate → `ssl`; services unit → `logs`.
       The target opens on its default sheet (passing a selection is a later
       task — it needs an argument contract).
5. [ ] Docs: AGENTS.md §4, §5t (drop the "twin" limitation), §8 pitfalls
       list of library-owned names, DESIGN.md §6, CHANGELOG.

### R6 — Shell completions

Goal: `toolbox <Tab>` completes commands, tool names and the common flags.

Decision: a static script sourced from the PATH block — no `eval "$(…)"`
at shell start (a fork is ~1 s on Windows). Tool names are globbed from
`tools/*/tool.conf` when Tab is pressed, so a new tool needs no reinstall.

1. [ ] `completions/toolbox.bash`: a function completing word 1 from the
       reserved commands + the tools glob, word 2+ from `--list --help` plus
       the dispatcher's own flags (`install --name --bin`, `update --check
--force`, `uninstall --yes`). bash 3.2-safe (`COMPREPLY`, `compgen -W`).
       The toolbox root is baked in by `install` (one line at the top).
2. [ ] `cli.sh completion bash|zsh`: prints the script (new reserved name).
       zsh: `autoload bashcompinit && bashcompinit` then the same function.
3. [ ] `install`: write the script into the install folder with the
       command name filled in, and add the `source` line inside the existing
       marked PATH block (`ensure_on_path`), so `remove_path_block` already
       removes it. fish: a printed hint, as today.
4. [ ] Tests in a scratch HOME: install → block has one source line →
       re-install does not duplicate → `complete -p toolbox` in a new bash →
       `COMP_WORDS` driven by hand gives the tool names → uninstall leaves the
       profile byte-identical. `--name tb` completes `tb`.
5. [ ] Later, optional: per-tool flags from an optional `flags=` key in
       `tool.conf` (schema change; only if step 1 proves too thin).
6. [ ] Docs: AGENTS.md §3/§4, README (install section), CHANGELOG.

### R7 — `--json` for the plain tables

Goal: every `--list` (and `health --check`, `logs --check`) can print JSON
for scripts and for health's notify hook. No `jq` on our side.

Decisions: `--json` is a modifier of `--list` / `--check`; output is one
object `{"tool":…,"version":1,"<table>":[{…}]}` per run, keys lower
snake case, numbers as numbers, unknown as `null`. Escaping lives in
`lib/util.sh` as `ut_json STR → UT_JS` (fork-free: `\` `"` and control
characters; invalid UTF-8 passes through). A lone copy without the
library prints "`--json` needs lib/util.sh from the toolbox", exit 1 (the
ports precedent, §5g) — a one-line stand-in cannot escape correctly.

1. [ ] `ut_json` + a test table (quotes, backslashes, tabs, newlines, a
       2 MB string for speed, bash 3.2 by reading). Name-clash grep first.
2. [ ] `health --list --json` and `--check --json` (same fields as the `M|`
       lines plus state and thresholds). Validate with `node -e
'JSON.parse(…)'` or `python -m json.tool` in the harness only.
3. [ ] Add a JSON-validity pass to `check.sh` for every tool that has the
       flag (skipped when neither node nor python exists).
4. [ ] Roll out, one tool per step, each with its usage header (lines
       5–20!), §5 paragraph and README line: ports, docker, disk, backup,
       services, proc, net, ssl, cron, firewall, users, logs, db, git, env,
       hosts, ssh, nginx, runners, agents; then `cli.sh list --json`.
5. [ ] Docs: one "JSON output" section in README with the shape rule and a
       `jq`-free example; CHANGELOG.

### R8 — Remote mode (`toolbox @host <tool>`)

Goal: run any tool on a machine you can ssh to, with nothing installed
there beforehand. Also covers the older idea "one command on several
hosts".

Decisions: no tool folder starts with `@` (add it to the reserved-name
rule), so `@host` as the first argument is unambiguous. The remote
needs bash and tar only. The copy lives in
`~/.cache/cli-toolbox/<version>/` on the remote and is reused while the
version matches. **Never shipped:** anything git-ignored (settings, state,
`connections.conf`, `tunnels.conf`, caches, backups, `actions.log`) — the
pack list is built from an allow-list (`cli.sh`, `lib/*.sh`,
`tools/*/tool.conf`, `tools/*/run.sh`, the committed `*.conf` catalogs),
not from "everything minus ignores".

1. [ ] `cli.sh`: parse `@host[,host2…] <tool> [args]`; refuse without
       `ssh`, with an empty host, or a host starting with `-`. `rt_pack` builds
       the tar stream from the allow-list (`tar -czf -`, portable flags only).
2. [ ] `rt_ensure HOST`: one ssh round trip that checks for
       `~/.cache/cli-toolbox/<ver>/cli.sh` and unpacks stdin when it is
       missing (`sh -c` body fixed, the version passed as an argument, never
       interpolated). A `dev` / `+dev` version always re-sends.
3. [ ] Run: with a TTY `ssh -t HOST 'TOOLBOX_REMOTE=<host> bash
~/.cache/…/cli.sh <tool> <args>'`, arguments quoted with `printf %q`;
       without a TTY plain `ssh` (so `@host ports --list` works in scripts).
       Exit status is the remote tool's.
4. [ ] `lib/tui.sh`: when `TOOLBOX_REMOTE` is set, the header shows
       `@host` (existing amber token). Frames for the header at 40 / 64 / 200.
5. [ ] Several hosts: non-interactive only (`--list`, `--check`); runs side
       by side, output per host under a `== host ==` line, exit = the worst.
       An interactive tool with several hosts is refused with the reason.
6. [ ] Dispatcher TUI: a key asks for a host (names from `~/.ssh/config`
       `Host` lines without wildcards — a small fork-free reader in
       `lib/sshkeys.sh`, shared with the ssh tool only if its parser can call
       it) and opens the remote toolbox through `host_tool` (R4).
7. [ ] `cli.sh @host --clean` removes `~/.cache/cli-toolbox` on the remote.
8. [ ] Tests against a throwaway sshd container (the ssh tool's fixture):
       first run ships, second does not, version change re-ships, nothing
       git-ignored arrives (plant a `settings.conf` and a fake secret file
       locally, list the remote tree), `--list` exit codes pass through, a
       host name with shell characters is refused, Ctrl-C / `Q` come back
       clean, busybox remote (Alpine), two hosts side by side.
9. [ ] Docs: AGENTS.md §4 (commands table, a "Remote" paragraph), README,
       CHANGELOG. Limitations to state: Windows remotes only with Git Bash as
       the ssh shell; sudo prompts work (there is a TTY); the action log (R3)
       is written on the remote.

### R9–R12 — New tools

Each follows the same steps; only the content differs. All are sheet tools
(smallest reference: `tools/nginx/run.sh`; checklist: DESIGN.md §8).

Steps for every new tool:

1. [ ] `tools/<name>/PLAN.md` with the design below filled out (sheets,
       row model, scan lines, keys, guards, env overrides, test plan).
2. [ ] `tool.conf` (+ `group=` after R5), `run.sh` skeleton: usage header
       in lines 5–20, lib sourcing with the lone-folder error, `--help`,
       `--list`, non-TTY → `--list`.
3. [ ] The library-free core: backend detection and parsers that read
       stdin, tested on recorded fixtures for every backend (replayed through
       a `<NAME>_FIXTURES` dir, as net / logs / health do).
4. [ ] `scan_job` in the background (count the forks; one batch, one
       `wait`), `scan_apply`, `build_list`, detail panes. Frames via R2.
5. [ ] Read-only actions (view, details), then changes: each through
       `run_shown` + a confirmation, guards first.
6. [ ] Live tests in throwaway containers / on this host read-only; event
       driving; the full frame sweep.
7. [ ] Wire in: AGENTS.md §1 (count and sentence), §3, a new §5 section,
       §6; README; CHANGELOG; `check.sh` picks it up by glob; health's owner
       mapping where it applies.

**R9 `updates`** (`UPD-022`) — pending updates per package manager.
Backends: apt, dnf, apk, pacman, zypper, brew, winget, scoop, choco.
Sheets: pending (name, installed → available, security flag where the
manager says so), held (pins / holds), history (the manager's own log),
system (refresh lists, reboot needed, unattended-upgrades / dnf-automatic
state, cache size → jump to disk). Keys: `Enter` details + changelog where
available, `u` upgrade selected / marked, `U` upgrade all, `S` security
only, `H` hold / unhold, `r` refresh the lists (the only network step —
asked, never on its own), `d` remove orphans (`autoremove`, listed first).
Guards: over `SSH_CONNECTION`, an upgrade that includes openssh, the
kernel, systemd or sudo names them and wants a yes; a held package is
never upgraded by `U`. Health's `updates`, `updates_sec` and `reboot`
findings get it as owner. The parsers for "pending" already exist in
health (`apt-get -s`, `dnf -C`, `apk version`, `pacman -Qu`, `brew
outdated`): move them to a data library `lib/pkgs.sh` in the same change
rather than copying (invariant 3).

**R10 `k8s`** (`K8S-023`) — through `kubectl` only. Sheets: contexts,
workloads (deployments, statefulsets, daemonsets), pods, services +
ingresses, nodes, events. One `kubectl get … -o
custom-columns=…`/`go-template` per kind, in parallel, `|`-separated like
docker's `F_*` templates; `--request-timeout` on every call. Keys: `n`
namespace cycle / pick, `L` logs (`-f`), `e` exec, `v` describe, `R`
rollout restart, `s` scale, `f` port-forward (a background child like the
ssh tool's tunnels), `d` delete (name typed; a namespace or a node drain
wants the name and shows what it holds), `X` context switch. Guards: a
context whose name matches `prod` (configurable list) colours the header
coral and turns every change into a typed-name confirmation. Tests: a
recording `kubectl` stub + fixtures; live against `kind` or Docker
Desktop's cluster if one is at hand (say so if not).

**R11 `vpn`** (`VPN-024`) — WireGuard (`wg`, `wg-quick`) and Tailscale
(`tailscale status --json` is the only JSON; reuse runners' `RN_FLAT_AWK`
by moving it to `lib/util.sh` — second user, so the move is due). Sheets:
tunnels (interfaces / tailnet state), peers (endpoint, last handshake,
transfer, allowed IPs), configs (`/etc/wireguard/*.conf`, private keys
never shown or logged), system (IP forwarding, the firewall's view → jump
to firewall). Keys: `t` up / down, `i` new peer (key pair generated,
config + a QR-less text block to copy), `e` edit through `edit_file`, `K`
rotate a key, `d` remove a peer. Guards: bringing down the interface the
SSH session arrives through wants the name typed (reuse the firewall
tool's `SSH_CONNECTION` test). Root via `as_root` / `S` as in ports.

### S1–S5 — Small additions (each its own short task)

- **S1 health: ready-made notify hooks.** `n` on SCHEDULE offers ntfy,
  a Slack / Discord webhook, or mail (`mail` / `sendmail`), asks for the
  URL or address, shows the generated command, and saves it as the
  existing `notify` line (so trust, masking and tests stay as they are).
  The URL is a secret: `0600` on `custom.conf`, masked in `cmd_label`.
- **S2 backup: encryption and remote destinations.** Options
  `encrypt=age:RECIPIENT` / `gpg:KEYID` (public-key only: no passphrase to
  store; verify and restore then need the private key and say so) and
  `remote=rsync:user@host:/path` / `rclone:remote:path` as a copy step
  after a successful local snapshot (retention applied remotely too).
  Schema change (invariant 10): `jobs.conf` header, §5p, the wizard.
- **S3 runners: manual upgrade and just-in-time runners** — both listed
  as out of scope in §5u; take them up only with a real registration test.
- **S4 agents: update all.** Check first whether an update action exists;
  if not: outdated detection in the background scan (`npm outdated -g
--json` is slow — one call, never on start-up; on demand with a key),
  `U` updates the marked / all outdated agents after one confirmation.
- **S5 deploy tool** (the older idea: release folders with a `current`
  link, hooks, health check, one-key rollback) — design it after R8, since
  remote mode decides whether it deploys locally or over ssh.
- Also from before: a clip for `sheet_legend`.

### Backlog — from the 2026-12-11 audit check (not started)

The confirmed defects of that audit are fixed (CHANGELOG "Security"). These
smaller, confirmed items were left; each is a task of its own when taken up:

- agents: a failed `npm install -g` retries under `sudo` without asking.
- docker: helper image `alpine` is unpinned and the size pass mounts
  read-write; compose up/stop/restart run from label-derived files without
  showing them; no prune lists what it will delete.
- nginx: no backup before edit, toggle, rename or remove.
- ssl: the revoke prompt shows only the name; delete is a plain y/N.
- ssh: a ProxyJump hop `user@host` whose user contains the old host name
  gets the user rewritten; hops in other Include files are not followed; an
  existing tunnel directory is not checked for owner and mode.
- services: restart of a `CRITICAL` unit other than ssh is not guarded;
  the list has Linux names only.
- firewall: presets and restores skip the lockout guard (the rollback timer
  covers them); without `SSH_CONNECTION` the guard only warns; the timer's
  sleep starts before the plan runs, so a plan slower than 5 s can be undone
  while the keep prompt is still open.
- env: the Windows user PATH is rebuilt from the scan (an entry added since
  is dropped), with no backup of the old value; `line_disable` comments out
  a line number without re-checking the line.
- backup: a Postgres restore into an existing database other than the
  job's own runs `--clean` without a typed name; the destination is created
  before the inside-the-source refusal.
- db: the MySQL defaults file is left behind when the client subshell is
  killed; no free-space check before a dump.
- users: admin detection over-counts (unreadable sudoers = "assumed", a
  command-limited rule counts as admin, `!user` is ignored); a NOPASSWD rule
  is installed without a final confirmation.
- hosts: bulk-copied rows bypass `ctl_clean`; `http://` imports allowed.
- Detail panes (U1 follow-ups, each needs data the scans do not gather
  yet): nginx HTTP status-code stack and requests per hour (read the access
  log in the scan); ssl renewal history (acme.sh `Le_CertCreateTime`); ssh
  key age (an ISO date from the scan); git commits per week (a `git log`
  per repo); firewall iptables hit counters (`iptables -v -S`); net
  interface throughput history; wsl `.wslconfig` limits vs host RAM / CPU;
  services: read a timer's `Unit=` instead of assuming `<name>.service`.
- Library (U1 follow-ups): an optional color code for `spark_to` /
  `det_spark_row` (errors coral, warnings amber; logs asks); a `det_strip`
  option without the left `·` padding (an hour / weekday map for cron).
- `bootstrap.sh` has no `main` wrapper (a cut-off `curl | bash` can run a
  partial script); CI syntax-checks 3 of 27 scripts, on tags only.

Not verified for the fixes: macOS and Linux runs (the `/proc` and `ps`
branches of `pk_keep_same` / `pk_stamp` beyond Git Bash's `/proc`), an
interrupted backup actually removing its `.part`, a frame sweep after the
`ctl_clean` change (helpers tested directly, no sweep run), and a real TTY.

## Next step

Propose the next task above (goal, scope, steps, `active`) and wait for
permission to add it before starting it. Completed tasks are cleared per the
working rule, so this table stays short.
The blueprint redesign (CHANGELOG "Changed") still needs one live look in a
real terminal: truecolor, 256, and a light terminal theme. Live resize
(CHANGELOG "Fixed") needs one drag-resize test in Windows Terminal, Git Bash
(mintty) and macOS Terminal with `/bin/bash` — including a terminal that
sends no `SIGWINCH`, where the size poll now backs off to every 4 s
(CHANGELOG "Faster start-up"). Every sheet tool (docker
through users) needs the same live run, plus a real Mac for the macOS
backends that were only tested with recorded output; each checklist is in
`tools/<name>/PLAN.md` ("Next step").

**Deferred by design** (move each the day a second tool needs the same
output — moving earlier removes no duplication and costs every lone
`--list` a fallback): net's DNS client and ping parser (hosts/ssl), the
formatters `db_human`, `db_dur`, `db_count`, `gt_age`, `gt_mask`,
`gt_par_run`, and ssh's scan fingerprint batch (a different shape from
`sk_fp_batch`).
