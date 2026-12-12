# CLI Toolbox — Project Plan

Project-wide work plan. Tool plans stay inside their module
(`tools/<name>/PLAN.md`). Follow [AGENTS.md](AGENTS.md) strictly.

## Working rule (read first)

This file is the primary working rule, [AGENTS.md](AGENTS.md) invariant 1:

1. **Plan first** — read this file, add the task (goal, scope, steps) and mark
   it `active` before touching any other file.
2. **Do the work** — mark each step `done` as it lands, not at the end.
3. **Mark it complete — then clear it** — record the verification results,
   limitations and decisions in the durable doc they belong to
   (`CHANGELOG.md`, code comments, `AGENTS.md`/`DESIGN.md`), then remove the
   task from this file. Completed tasks do not stay in the plan (invariant 13).

No task is too small for an entry. When a session ends for any reason, this
file must be accurate enough for a new agent to continue unaided.

## Goal

One entry point for a growing set of terminal tools, with every tool (and the
dispatcher itself) sharing the TUI language in [DESIGN.md](DESIGN.md).

## Status

| # | Task | Status |
| --- | --- | --- |
| P1 | Determinate progress bar for every background activity, all tools | active |

### P1 — Progress bar everywhere (started 2026-12-12)

Goal: every background job in every tool shows the determinate footer bar
(`BUSY_PCT`, DESIGN.md §5) whenever its steps can be counted, so the user
sees what is happening and how much is left; jobs with no countable steps
keep the spinner + `BUSY_MSG` (unchanged). Foreground terminal actions
(`run_shown`, `term_open`) already print the live command — out of scope.

Decisions:

- One generic mechanism in `lib/tui.sh`, not per-tool IPC (invariant 3).
  The health tool's file counter (`hl_prog_add`/`hl_prog_update`) and the
  disk tool's streamed records are the two patterns being generalized.
- Contract: the parent calls `prog_begin [TOTAL]` before `bg_start`
  (writes the total into `$BUSY_PFILE`, exports it; no total = the job
  sets it later with `prog_total`); workers inside the
  job — sequential loop or parallel subshells alike — call `prog_step`
  when one unit finishes (`printf` append, builtin only, no fork).
  `prog_total N` lets a job set/adjust the total from inside when the
  count is only known there (last `T` line wins). The lib's busy tick
  (`sheet_loop` TICK branch, before the tool's `sheet_busy_tick` hook)
  calls `prog_poll`: builtins only, monotonic, capped at 99 while the
  job runs, `-1` (spinner) when no total/`PROG_FILE` is known.
  `prog_set DONE TOTAL` covers tools whose tick/apply already runs in
  the parent and can count directly. `prog_end` removes the file;
  `bg_start`/`quick` reset.
- Name-clash check first: `check-theme.sh` fails if a tool defines a
  `lib/*.sh` function. Grep for the new names across all entry scripts
  before adding them (disk already owns `progress`/`prog_reset`/
  `prog_close` — different names, no change needed there).
- Rollout order by background-job count (survey 2026-12-12): disk (6),
  net (6), runners (6), cron, db, git, logs, then the rest. Agents has
  its own loop (no sheet layer): its `EV_TICK`/`scan_collect` calls
  `prog_poll` directly. `cli.sh`'s only job (`stamp_release`) has no
  countable steps — no change.
- Health keeps its `.rc`-counting tick (finished-file count ≈ `prog_step`
  per probe); migrating it to the generic file is optional, only if the
  generic poll proves cheaper. Do not touch it otherwise.

Steps:

1. [x] Grep new names for clashes (only disk's `PROG_FILE` variable — the
   lib file is `BUSY_PFILE`); implement `prog_begin` / `prog_step`
   / `prog_total` / `prog_poll` / `prog_set` / `prog_end` in
   `lib/tui.sh`; wire `prog_poll` into the `sheet_loop` TICK branch and
   resets into `bg_start`/`quick`. `bash -n` + `./check-theme.sh` pass
   (193 shared functions); smoke test (parallel workers, mid-job total
   change, monotonic + 99 cap, `prog_end`, bad args) passes.
2. [x] disk: caches (one step per path, `prog_total` counts the
   `CACHE_ONLY` filter in `cache_job`), explore (one per child folder:
   excluded and memoised folders step inline, `du` subshells step on
   finish), dupes (the cksum stage: total = candidate count, one step per
   confirmed line). `large` is one `find`+`sort` — spinner. `run_job`
   calls `prog_begin` for caches/explore/dupes; `job_finish` and the
   `job_collect` error branch call `prog_end`. `prog_step`/`prog_total`
   get `[[`-guarded no-op stand-ins after the library source, because
   `cache_job` also runs under `--list` from a lone folder. Verified:
   `bash -n`, `./check-theme.sh`, and a harness sourcing `run.sh`
   (scratch catalog of 3 paths + a 3-folder explore): lib mode
   `pct=99 n=3 t=3` for both jobs, `prog_end` clears the file; lone mode
   (folder copied alone) runs both jobs with no stderr. Full
   `./cli.sh disk --list` not re-run (it measures every real cache).
3. [x] net: `check_job` (one per target), dns compare (one per server),
   trace (one per hop, total grows via `prog_total`).
4. [x] runners: scan (one per runner folder), remote (one per scope),
   sizes (one per `du`).
5. [x] cron, db, git: one step per item in each `*_job` loop.
6. [ ] logs: progress in `scan_job`/`errs_job` (one per source).
7. [ ] agents: progress in size measurement (one per path).
8. [ ] backup: progress in `scan_job` (one per job).
9. [ ] docker: progress in `scan_job`/`extra_job`.
10. [ ] env: progress in runtime probing.
11. [ ] firewall: progress in `scan_job`.
12. [ ] hosts: progress in scan.
13. [ ] ports: progress in `scan_job`.
14. [ ] proc: progress in `scan_job`.
15. [ ] services: progress in `scan_job`.
16. [ ] ssh: progress in `scan_job`.
17. [ ] ssl: progress in `scan_job`.
18. [ ] users: progress in `scan_job`.
19. [ ] nginx: progress in `scan_job`.
   where a job is a single command.
7. [ ] Verify: `bash -n` all, `./check-theme.sh`, §6 portability greps,
   a `--list`/smoke run per touched tool, tick cost measured (must stay
   fork-free, ≪ frame cost). macOS 3.2 by reading only.
8. [ ] Docs: AGENTS.md (sheet-layer paragraph + §8 pitfall), DESIGN.md §5
   if the contract text changes, CHANGELOG `[Unreleased]`; clear P1.

Limitations: a single long command (one `docker ps`, one `git fetch`)
has no countable steps and stays a spinner — the command's own output
is the progress when it streams. Next step: step 3 (net).

## Roadmap (written 2026-12-11, nothing started)

Tasks in the order to take them: R1 and R2 make every later task cheaper to
verify, R3–R6 are small and independent, R7–R8 are larger, R9–R12 are new
tools, S1–S5 are small additions. One task at a time: move its row into the
Status table as `active`, tick its steps here as they land, then clear it
(working rule above). Every step is sized to be one sitting.

**Done means, for every task:** the fast checks and the portability audit of
AGENTS.md §6 pass (`check.sh` once R1 exists); frames swept for any UI
change, 0 failures; `AGENTS.md`, `README.md`, `DESIGN.md` and `CHANGELOG.md`
updated in the same change; what could not be run (macOS, a real TTY) is
said plainly; the task is removed from this file.

| # | Task | Size | Needs |
| --- | --- | --- | --- |
| R1 | `check.sh` + CI on Linux, macOS, Windows | S | — |
| R2 | `check-frames.sh`, a committed frame harness | M | R1 |
| R3 | Shared action log | S | — |
| R4 | `host_tool` in the library + jumps between tools | S | — |
| R5 | Dispatcher: groups, favourites, recents | M | R2 |
| R6 | Shell completions | S | — |
| R7 | `--json` for the plain tables | L | R1 |
| R8 | Remote mode (`toolbox @host <tool>`) | L | R4 |
| R9 | New tool `updates` | L | R2 |
| R10 | New tool `k8s` | L | R2 |
| R11 | New tool `vpn` | M | R2 |
| R12 | New tool `wsl` | M | R2 |
| S1–S5 | Small additions to existing tools | S each | — |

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

### R2 — `check-frames.sh`, a committed frame harness

Goal: the frame sweep of §6 stops being rebuilt and deleted each time.

1. [ ] Write the replay checker as one POSIX `awk` program inside
   `check-frames.sh`: input a captured `render` stream, `COLS`, `ROWS`;
   split on `ESC[<row>;<col>H`, strip SGR, measure cells (count UTF-8 lead
   bytes, not bytes), fail on a row longer than `COLS`, a cursor row above
   `ROWS`, or a leftover unknown escape. Test it on three hand-made streams
   (good, too wide, too tall).
2. [ ] Define the per-target contract: an optional `tools/<name>/frames.sh`
   (and `frames.sh` at the root for the dispatcher) that the harness sources
   **after** the entry script. It defines `frames_seed` (fill the tool's
   arrays with fixture data — no command runs) and `frames_states` (print
   one state name per line) and `frames_apply STATE`. Document it in
   CONTRIBUTING.md and DESIGN.md §8.
3. [ ] Write the driver: for each width × height × color depth × state, set
   `SETTINGS_FILE` to a scratch path, `detect_colors`, `make_blanks`,
   `frames_apply`, `render > file`, check. Grids: `--quick` (widths 40 64 80
   120 200, heights 8 16 24 50, 3 depths) for CI; default the full sweep of
   §6 (40–200 × 8–50). Scratch under `${TMPDIR:-/tmp}`, removed on exit.
   One `awk` per frame is ~1 s on Windows: batch a whole width × height row
   into one `awk` run (frames separated by a marker line).
4. [ ] `frames.sh` for the dispatcher and for `agents` (states: list, help,
   settings, search, toast, busy, compact, too small).
5. [ ] `frames.sh` for `nginx` (the smallest sheet tool); confirm the
   contract fits the sheet layer, adjust once here rather than 19 times.
6. [ ] The other sheet tools, one step each, in this order (most-changed
   first): docker, health, logs, runners, disk, db, then the rest. Each
   step: seed fixtures (include a long name, a wide-character name, an
   empty list), list its states, run the full sweep.
7. [ ] Wire `check-frames.sh --quick all` into `check.sh` (skippable with
   `--no-frames`) and so into CI.
8. [ ] Docs: AGENTS.md §3 and §6 "Frame rendering" (points at the script;
   the manual recipe stays as the explanation), CHANGELOG.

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

### R5 — Dispatcher: groups, favourites, recents

Goal: 21 tools stop being one flat list.

Decisions: a new optional `tool.conf` key `group=` (schema change:
invariant 10 — docs, `conf_read`, this plan together). Fixed set `system`,
`network`, `dev`, `data`; missing or unknown → `other`. Proposed: system =
services proc disk cron users logs health; network = net ports hosts
firewall ssh ssl nginx; dev = agents env git docker runners; data = db
backup. Favourites and recents are state, not settings: `favorites.conf`
and `recent.conf` at the root, git-ignored, one tool name per line, parsed
and validated, never sourced.

1. [ ] `conf_read` reads `group` (`CF_GROUP`); `load_tools` fills
   `T_GROUPS`. Add `group=` to the 21 `tool.conf` files. `cli.sh list`
   gains a GROUP column (ASCII, padded — invariant 9).
2. [ ] Tabs: `ALL n`, then one per non-empty group; `build_list` filters by
   the active tab; `←/→`, `Tab`, `h/l`, tab clicks as in the agents tool
   (reuse its `build_tabs` degrade steps: full label → short → no count).
   Search still spans all groups.
3. [ ] Favourites: a key toggles the selected tool; a `★`-free marker (use
   an existing glyph from DESIGN.md §3) in the row; a `FAV n` tab shown
   only when there is at least one.
4. [ ] Recents: `launch_selected` moves the tool to the top of
   `recent.conf` (newest 5); on `ALL` the list order is recents first, then
   alphabetical — behind a setting only if it turns out to be confusing.
5. [ ] Mouse hit tests (`TAB_Y`), compact layout, the too-small notice,
   help overlay, footer keys. Frames: full sweep via R2 with 0, 1 and 21
   tools, each tab, search inside a tab.
6. [ ] Docs: AGENTS.md §4 (metadata format, TUI paragraph), CONTRIBUTING.md
   (add-a-tool), README, DESIGN.md if a glyph or tab rule is new, CHANGELOG.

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

**R12 `wsl`** (`WSL-025`) — Windows only; elsewhere `--list` says so and
exits 0, and the TUI shows one explained sheet. `wsl.exe` prints UTF-16:
decode with `tr -d '\0'` (or set `WSL_UTF8=1`), through `nt_nopc`.
Sheets: distros (state, version, default), disks (the `ext4.vhdx` of each,
size on the host → jump to disk), config (`.wslconfig`, per-distro
`wsl.conf`). Keys: `Enter` open a shell, `t` start / terminate, `D` set
default, `E` export (`.tar`, to `*.part` then renamed), `I` import, `c`
compact the disk (shutdown first, confirmed), `K` `wsl --shutdown` (names
what is running), `d` unregister (name typed; says the disk is deleted).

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
- `bootstrap.sh` has no `main` wrapper (a cut-off `curl | bash` can run a
  partial script); CI syntax-checks 3 of 27 scripts, on tags only.

Not verified for the fixes: macOS and Linux runs (the `/proc` and `ps`
branches of `pk_keep_same` / `pk_stamp` beyond Git Bash's `/proc`), an
interrupted backup actually removing its `.part`, a frame sweep after the
`ctl_clean` change (helpers tested directly, no sweep run), and a real TTY.

## Next step

Add the next task above (goal, scope, steps, `active`) before starting it.
Completed tasks are cleared per the working rule, so this table stays short.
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
