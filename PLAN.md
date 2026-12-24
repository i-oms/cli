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
| C3  | CI: parallel frame checks, live per-tool output, 25-min timeout       | active                                                                    |
| U1  | Update-available popup in dispatcher TUI                              | active                                                                    |

### C1 — CI triggers (2026-12-13)

Goal: CI runs on pull requests targeting `main` and on direct pushes to
`main` only; a push to `main` produced by merging a PR whose CI passed is
skipped (no second run of the same code).

1. [x] `.github/workflows/ci.yml`: triggers restricted to `main`; a `gate`
       job sets `run=false` for merge-commit (`Merge pull request #N`) and
       squash (`... (#N)`) subjects on push events; the check matrix needs it.
       Limitation: rebase merges carry no marker and still re-run.
2. [x] Docs: CONTRIBUTING.md CI paragraph, CHANGELOG `[Unreleased]`.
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

### U1 — Update-available popup in the dispatcher TUI (2026-12-19)

Goal: when the git remote has a `vX.Y.Z` release newer than this checkout,
the toolbox TUI shows a popup instead of the user running
`cli.sh update --check` by hand.

Decisions (owner, 2026-12-19):

- The popup is dispatcher-TUI only; every TUI header shows the badge (DESIGN.md §5 Header).
  Non-interactive output (`list`, `version`, `<tool>`) is unchanged.
- Modal overlay box: current -> new version plus the `toolbox update`
  command. Any key or click dismisses it and consumes that press. It waits
  (does not draw or consume keys) while HELP, SETTINGS or search is open.
- Automatic check at most once a day, in the background after the first
  frame (sequenced after the existing stamp job): `git ls-remote --tags
origin`, newest `vX.Y.Z` picked with the existing `version_gt`. Result
  cached in `.update-check` next to `cli.sh` (git-ignored):
  `checked` epoch, `latest` tag, `dismissed` tag. Failed/offline attempts
  cache the try time too. Dismissing snoozes that exact version; a newer
  release than the dismissed one pops up again.
- `U` in the dispatcher TUI forces a fresh check (explicit press overrides
  the cache age and the snooze; result shown as popup or toast).
  `TOOLBOX_NO_UPDATE_CHECK=1` disables the automatic check only.
- Silent skip, no message: no git, no `.git`, no `origin`, `TOOLBOX_VERSION`
  is `dev` (no stamp to compare), or the newest remote tag is not newer
  than the base of `vX.Y.Z` / `vX.Y.Z+dev`. Tarball copies are skipped
  (`update` cannot run there anyway).

Steps:

1. [x] `cli.sh`: `upd_check_job` (remote-tag scan -> cache file),
       `upd_cache_read/write` helpers, popup state; sequence it in `run_tui`
       after the stamp job via the existing `bg_start`/`bg_poll`; `U` key in
       `handle_ev` + help line (+ footer at wide widths if frames allow).
2. [x] `lib/tui.sh`: `draw_frame` draws a generic update box (`draw_box`)
       below HELP/SETTINGS precedence when the caller sets it; documented in
       DESIGN.md §5.
3. [x] `frames.sh`: `update` fixture state (popup open).
4. [x] `.gitignore`: `.update-check`.
5. [ ] Docs: AGENTS.md §4, README (update section), DESIGN.md, CHANGELOG.
6. [ ] Verify: `bash -n`, `./check-theme.sh`, `./check.sh --quick`,
       `./check-frames.sh --quick` for the dispatcher, plus a stubbed-`git`
       harness (fake `ls-remote`): newer -> popup + cache, same -> silent,
       dismissed -> silent, newer-than-dismissed -> popup, cache younger
       than a day -> no job, offline failure -> try time cached, no-git /
       dev version -> silent skip. Not verifiable here: a real TTY, macOS
       bash 3.2 (say so in the closing message).

Known limitations: git checkouts with an `origin` remote only; the check
adds one background `ls-remote` per day (killed on exit, no watchdog).

## Roadmap (written 2026-12-11, nothing started)

Tasks in the order of the table (owner, 2026-12-16).
R7–R8 are larger, R9–R10 are new tools, S1–S5 are small additions.
One task at a time: ask permission to move
its row into the Status table as `active`, ask before ticking its steps, then
clear it (working rule above). Every step is sized to be one sitting.

**Done means, for every task:** the fast checks and the portability audit of
AGENTS.md §6 pass (`check.sh`); frames swept for any UI
change, 0 failures; `AGENTS.md`, `README.md`, `DESIGN.md` and `CHANGELOG.md`
updated in the same change; what could not be run (macOS, a real TTY) is
said plainly; the task is removed from this file.

| #     | Task                                 | Size   | Needs |
| ----- | ------------------------------------ | ------ | ----- |
| R3    | Shared action log                    | S      | —     |
| R6    | Shell completions                    | S      | —     |
| R7    | `--json` for the plain tables        | L      | R1    |
| R8    | Remote mode (`toolbox @host <tool>`) | L      | —     |
| R9    | New tool `updates`                   | L      | —     |
| R10   | New tool `k8s`                       | L      | —     |
| S1–S5 | Small additions to existing tools    | S each | —     |

### R1 — `check.sh` and CI on three systems

Goal: one command runs every fast check, and GitHub runs it on Linux, macOS
(`/bin/bash` 3.2) and Windows Git Bash on every push. Closes the backlog
line "CI syntax-checks 3 of 27 scripts, on tags only" and most "not
verified: macOS" notes for the non-interactive paths.

1. [x] Write `check.sh` (repo root, LF, `100755`, bash 3.2-safe, no
       dependencies). It runs children with `"$BASH"`, so `/bin/bash check.sh`
       tests 3.2 all the way down. Sections, each printing `ok` / `FAIL` and
       counted: `bash -n` over `cli.sh bootstrap.sh check-theme.sh check.sh
lib/*.sh tools/*/run.sh` (globbed, so a new tool is covered with no
       edit); the two portability greps of §6 (must print nothing);
       `check-theme.sh`; `cli.sh list`, `help`, `version`; `cli.sh
does-not-exist` must exit 2; `<tool> --help` for every tool must exit 0
       and print at least 5 lines.
2. [x] Add the `--list` section: every tool, output discarded, with the
       exit codes §5 documents as acceptable (docker, nginx, services, ports,
       hosts, logs: 0 or 1; `logs --check`: 0 or 2; the rest 0). `--quick`
       skips the slow ones (disk, logs, health). Tests that write state get
       scratch paths through the tools' env overrides (`HEALTH_STATE`, …) —
       never the checkout.
3. [x] Add the mode check: when in a git checkout, `git ls-files -s` must
       show `100755` for `cli.sh`, `bootstrap.sh`, `check*.sh` and every
       `tools/*/run.sh` (read-only git; skipped outside a checkout).
4. [x] Run it here with `bash check.sh` and `./check.sh`; fix what it finds.
5. [x] Add `.github/workflows/ci.yml`: on `push` (branches) and
       `pull_request`, `permissions: contents: read`, matrix `ubuntu-latest`,
       `macos-latest`, `windows-latest` (`shell: bash` is Git Bash there). Steps:
       checkout, `bash check.sh`; on macOS also `/bin/bash check.sh` and print
       `/bin/bash --version` so the log proves 3.2.
6. [x] Make `release.yml`'s "Sanity checks" step call `bash check.sh
--quick` instead of its six lines.
7. [x] Docs: AGENTS.md §3 (map), §6 (the long list becomes "run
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

### R9–R10 — New tools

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

- docker: helper image `alpine` is unpinned and the size pass mounts
  read-write; compose up/stop/restart run from label-derived files without
  showing them; no prune lists what it will delete.
- nginx: no backup before edit, toggle, rename or remove.
- ssl: the revoke prompt shows only the name; delete is a plain y/N.
- ssh: a ProxyJump hop `user@host` whose user contains the old host name
  gets the user rewritten; hops in other Include files are not followed; an
  existing tunnel directory is not checked for owner and mode.
- services: the `CRITICAL` list has Linux names only; `win_edit`'s direct
  restart (after its own y/N) bypasses `needs_guard`/`guard_run`.
- env: the Windows user PATH is rebuilt from the scan (an entry added since
  is dropped), with no backup of the old value; `line_disable` comments out
  a line number without re-checking the line.
- backup: a Postgres restore into an existing database other than the
  job's own runs `--clean` without a typed name; the destination is created
  before the inside-the-source refusal.
- db: no free-space check before a dump.
- hosts: bulk-copied rows bypass `ctl_clean`.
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
The action screens and the paged viewer passed the owner's Windows terminal
check (2026-12-16). Still untested: both on macOS, including the unified log
in `logs`.

**Deferred by design** (move each the day a second tool needs the same
output — moving earlier removes no duplication and costs every lone
`--list` a fallback): net's DNS client and ping parser (hosts/ssl), the
formatters `db_human`, `db_dur`, `db_count`, `gt_age`, `gt_mask`,
`gt_par_run`, and ssh's scan fingerprint batch (a different shape from
`sk_fp_batch`).
