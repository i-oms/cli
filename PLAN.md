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
| — | No outstanding tasks | — |

### Possible next tools (suggested 2026-12-11, not started, not decided)

`updates` (pending OS / security updates per package manager, apply, hold,
reboot needed) and `deploy` (release folders with a `current` link, hooks,
health check, one-key rollback). Smaller: run one command on several ssh
hosts; a shared `host_tool NAME` in `lib/tui.sh` so health's `open_tool` and
`cli.sh`'s `launch_selected` stop being twins; a clip for `sheet_legend`.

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
