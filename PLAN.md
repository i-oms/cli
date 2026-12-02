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
| 1 | Tool suite expansion: 14 new sheet tools, built one by one | active |

### Task 1 — tool suite expansion

**Goal.** Grow the toolbox from 4 to 18 tools that cover a server and a
local PC, each one an *advanced* manager rather than a viewer: it lists, explains,
changes, guards and verifies (every write previewed as the exact command,
confirmed, tested where a test exists, undoable where possible). Requested
by the user on 2026-12-02 ("advanced level options"; design-system changes
allowed when needed).

**Order** (one tool at a time; each tool's detailed plan is in its own
`tools/<name>/PLAN.md`, written before any code):

| # | Tool | DWG | Area | Plan | Status |
| --- | --- | --- | --- | --- | --- |
| 1g | `firewall` — ufw / firewalld / nft / pf / Windows firewall | FWL-011 | server | [plan](tools/firewall/PLAN.md) | active |
| 1h | `proc` — processes, resources, signals | PRC-012 | both | [plan](tools/proc/PLAN.md) | queued |
| 1i | `net` — interfaces, DNS, reachability, HTTP checks | NET-013 | both | [plan](tools/net/PLAN.md) | queued |
| 1j | `env` — runtimes, version managers, PATH | ENV-014 | local | [plan](tools/env/PLAN.md) | queued |
| 1k | `git` — every repo under a folder | GIT-015 | local | [plan](tools/git/PLAN.md) | queued |
| 1l | `backup` — snapshots, schedules, restore | BAK-016 | both | [plan](tools/backup/PLAN.md) | queued |
| 1m | `db` — Postgres / MySQL / Redis / SQLite | DBS-017 | both | [plan](tools/db/PLAN.md) | queued |
| 1n | `users` — users, groups, sudo, SSH keys | USR-018 | server | [plan](tools/users/PLAN.md) | queued |

A tool folder holding only `PLAN.md` (no `tool.conf`) is invisible to the
dispatcher, so queued plans never show up as broken tools.

**Rules every new tool follows** (so each plan only lists what is specific):

- Sheet tool on the `lib/tui.sh` sheet layer (AGENTS.md §7 "Build a UI"):
  globals + hooks, `sheet_ev` first in `handle_ev`, `sheet_loop` in `main`,
  `render(){ sheet_render; }`. Smallest reference: `tools/nginx/run.sh`.
- Header lines 5–20 are `--help`; `--list` / no TTY prints plain tables and
  works from a lone folder (tool-local helpers, never a lib name).
- Slow work only in `scan_job` (background, one fork batch, `|` lines →
  `scan_apply`); render path fork-free; ASCII in padded fields.
- Every write: `term_open`, the real command via `run_shown`/`cmd_label`
  (sudo shown when it applies), `confirm_yes` for anything destructive,
  then `term_close` with a toast and a rescan. Quick, non-interactive,
  no-root actions may run in the background through `quick`.
- Root through the shared privilege helpers (step 0); never `sudo` blindly.
- Windows (Git Bash), macOS (`/bin/bash` 3.2, BSD userland) and Linux each
  get a backend or a clear "not on this platform" state — never a crash.
- Keys respect DESIGN.md §6: `i` new/add, `d` remove, `e` edit, `v` view,
  `t` on/off, `L` logs/follow, `c` clear/clean, `r` refresh, capitals for
  variants (`R`, `T`, …). A new convention goes into DESIGN.md first.
- Done means: `bash -n`, `check-theme`, portability + CRLF greps, `--help`,
  `--list` (also from a lone copy), a frame sweep (widths 40–200 × heights
  8/16/24/40 × every sheet × 3 color depths × help/settings/search/toast/
  busy), event/action driving with stubs, a live run where a safe sandbox
  exists (docker container or scratch dirs), then README + AGENTS.md (§5x)
  + DESIGN.md (keys) + CHANGELOG + the tool's PLAN.md cleared, and
  `check-theme`'s tool count and the AGENTS directory map updated.

Done so far (details in CHANGELOG and AGENTS.md): step 0, the shared
privilege helpers and `pick_editor` in `lib/tui.sh`; 1a, the `ssh` tool
(§5e); 1b, the `services` tool (§5f; `edit_file` moved into the lib for
it); 1c, the `ports` tool (§5g; the socket parser is the shared data
library `lib/ports.sh` — the `firewall` EXPOSURE sheet and `proc` must
reuse it — and `sheet_loop` gained idle ticks for live refresh); 1d, the
`hosts` tool (§5h; the DNS-flush / resolver / elevation helpers are the
shared data library `lib/net.sh` — the `net` tool must reuse it); 1e, the
`disk` tool (§5i; the **Meter** usage bar, `meter_to`, joined `lib/tui.sh`
and DESIGN.md §5 — `proc` and `firewall` can reuse it); 1f, the `cron`
tool (§5j; the ssl auto-renew job's crontab / Task Scheduler code is now the
shared data library `lib/sched.sh` — the `backup` tool must reuse it for
its schedules). Next is 1g `firewall`: follow its plan, starting with step 1
(its EXPOSURE sheet reuses `lib/ports.sh`).

## Next step

Add the next task above (goal, scope, steps, `active`) before starting it.
Completed tasks are cleared per the working rule, so this table stays short.
The blueprint redesign (CHANGELOG "Changed") still needs one live look in a
real terminal: truecolor, 256, and a light terminal theme. Live resize
(CHANGELOG "Fixed") needs one drag-resize test in Windows Terminal, Git Bash
(mintty) and macOS Terminal with `/bin/bash`. The `docker`, `nginx` and `ssl`
tools need the same live run; their checklists are in each
`tools/<name>/PLAN.md` ("Next step").
