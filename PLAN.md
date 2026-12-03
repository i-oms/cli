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
| 2 | Extract helpers the parallel build kept tool-local | queued |

### Task 2 — shared-helper extraction (follow-up to the tool-suite expansion)

The tool-suite expansion (14 tools, CHANGELOG "Added"; AGENTS.md §5e–§5r)
is complete. The last seven tools (proc, net, env, git, backup, db, users)
were built by parallel agents that were not allowed to touch `lib/`, so
each kept share-worthy helpers tool-local under its own prefix. Invariant 3
says a helper needed by two tools belongs beside the library. Candidates
(move one at a time; after each move run the affected tools' frame sweeps
and action tests, and keep every `--list` / scheduler path working without
`lib/tui.sh`):

- **SSH key lines and fingerprints** — `us_ktype`/`us_ksplit`/`us_kweak`
  and batch `ssh-keygen -l` (users) vs the ssh tool's own parsing →
  `lib/sshkeys.sh`.
- **Civil dates** — `us_civil`/`us_days_txt` (users), ssl's `civil()`.
- **Windows command wrappers** — `us_net` (net.exe), firewall's netsh
  wrapper, `net.exe` table/label parsers → `lib/net.sh`.
- **Process kill / wait / guard** — proc and ports both implement TERM →
  wait → KILL with guards → `lib/procs.sh`; also `det_long` (ports, proc)
  and the detail rows `det_spark`/`det_meter` (proc) → `lib/tui.sh`.
- **Docker exec wrappers** — `db_dk`/`db_dk_tty` duplicate docker's
  `dk`/`dk_tty`.
- **Timeout watchdog** — `db_tmo`, ssl's host watchdog, net's check runner.
- **Cron expression evaluator and cron → schtasks mapping** — cron's
  evaluator and backup's `bk_` copy, backup's long-`/TR` launcher and
  Windows path normalizer → `lib/sched.sh`.
- **Small formatters** — `db_human`/`db_dur`, `gt_age`, `gt_mask`
  (credential masking), net's clipboard helper vs ssh's, net's DNS client
  and ping parser (for hosts/ssl reuse), `gt_par_run` (parallel runner).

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
`tools/<name>/PLAN.md` ("Next step"). Then Task 2, one helper at a time.
