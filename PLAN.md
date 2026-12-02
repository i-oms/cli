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

## Next step

Add the next task above (goal, scope, steps, `active`) before starting it.
Completed tasks are cleared per the working rule, so this table stays short.
The blueprint redesign (CHANGELOG "Changed") still needs one live look in a
real terminal: truecolor, 256, and a light terminal theme. Live resize
(CHANGELOG "Fixed") needs one drag-resize test in Windows Terminal, Git Bash
(mintty) and macOS Terminal with `/bin/bash`. The `docker`, `nginx` and `ssl`
tools need the same live run; their checklists are in each
`tools/<name>/PLAN.md` ("Next step").
