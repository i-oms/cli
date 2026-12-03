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
| 3 | Deferred helper moves (follow-up to Task 2) | queued |

### Task 3 — deferred helper moves (queued)

Task 2 (shared-helper extraction into `lib/sshkeys.sh`, `lib/dates.sh`,
`lib/net.sh`, `lib/procs.sh`, `lib/tui.sh` detail rows, `lib/docker.sh`,
`lib/util.sh`, `lib/sched.sh`) is complete; see CHANGELOG "Changed" and
AGENTS.md §1/§8. These moves were deferred because they crossed the four
agents' file sets or had no second user yet. Move one at a time; after each
move run the affected tools' frame sweeps and action tests, and keep every
`--list` / scheduler path working from a lone folder (`[[`-guarded one-line
fallback, AGENTS.md §8).

- **Clipboard** — net's clipboard helper vs ssh's (`clip.exe`, `pbcopy`,
  `wl-copy`, `xclip`/`xsel`, OSC 52) → one shared helper.
- **DNS client and ping parser** — net's, for reuse by hosts and ssl.
- **Detail rows** — disk's tool-local `det_meter` and net's `det_spark`
  adopting `det_meter_row` / `det_spark_row` from `lib/tui.sh`.
- **Formatters with no second user yet** — `db_human`, `db_dur`,
  `db_count`, `gt_age`, `gt_mask`, `gt_par_run`: move each the day a second
  tool needs the same output (moving earlier removes no duplication and
  costs every lone `--list` a fallback).
- **ssh's scan fingerprint batch** — runs in the background beside the
  per-private-key `ssh-keygen -l` calls and falls back per `.pub` path; a
  different shape from `sk_fp_batch`, so it stayed in the tool.
- **`nt_win_cols` long names** (found while verifying users' lone
  `--list`): the 25-cell column split breaks a member name longer than the
  column (`NT AUTHORITY\Authenticated Users` shows as `…Authenticate d
  Users` in the users tool's group list). Fix once in `lib/net.sh`.

Also open from the expansion: each new `run.sh` was created on Windows and
must be committed as `100755` (`git update-index --chmod=+x
tools/<name>/run.sh` — the user's step, invariant 11).

## Next step

Add the next task above (goal, scope, steps, `active`) before starting it.
Completed tasks are cleared per the working rule, so this table stays short.
The blueprint redesign (CHANGELOG "Changed") still needs one live look in a
real terminal: truecolor, 256, and a light terminal theme. Live resize
(CHANGELOG "Fixed") needs one drag-resize test in Windows Terminal, Git Bash
(mintty) and macOS Terminal with `/bin/bash`. Every sheet tool (docker
through users) needs the same live run, plus a real Mac for the macOS
backends that were only tested with recorded output; each checklist is in
`tools/<name>/PLAN.md` ("Next step"). Then Task 3, one helper at a time.
