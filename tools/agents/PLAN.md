# Agent Manager — Work Plan

For the agents tool inside this toolbox (`tools/agents/`). Toolbox layout and
how to add other tools: [../../README.md](../../README.md).

Carry this file into any new session. It is the single source of truth for
what is left and how it was verified. Workflow, per
[../../AGENTS.md](../../AGENTS.md) invariant 1: update this file first, then do
the task, then mark it complete — no size threshold. Completed tasks are
removed (invariant 13); only outstanding work is tracked here.

**Files** (all in this folder)

| File            | Role                                                                                 |
| --------------- | ------------------------------------------------------------------------------------ |
| `run.sh`        | The TUI (invoked as `./cli.sh agents`)                                               |
| `tool.conf`     | Module metadata: name, description, entry                                            |
| `agents.conf`   | Agent catalog (pipe-delimited; built-in list is the fallback)                        |
| `settings.conf` | UI preferences written by the settings screen (created on first change, git-ignored) |
| `PLAN.md`       | This file                                                                            |

Run from the project root: `./cli.sh agents`. Arguments pass through, so
`./cli.sh agents --list` and `./cli.sh agents --help` work. The tool locates
its `agents.conf` and `settings.conf` next to `run.sh`, independent of the
current directory.

---

## Status at a glance

| #   | Task                 | Status |
| --- | -------------------- | ------ |
| —   | No outstanding tasks | —      |

---

## How to verify (repeatable)

There is no TTY in this environment, so verification is done by rendering the
frame into a file and replaying the escape stream.

1. Syntax: `bash -n run.sh` (and `bash -n ../../cli.sh`).
2. Render harness (sources `./run.sh`, overrides `COLS`/`ROWS`, calls `render`):
   - The `SELF`-guard means sourcing is safe; `main` only runs when executed.
   - Set `OS_NAME`, `SHELL_NAME`, `NODE_VER`, `NPM_VER` before rendering.
   - Overrides for state: `MODE`, `SEL`, `QUERY`, `SEARCHING`, `HELP`,
     `SETTINGS`, `TOAST`, `DENSITY`.
3. Replay with a small JS terminal simulator: split the stream on
   `ESC[<row>;<col>H`, strip SGR, compare row lengths and divider columns.
4. Sweep widths 40–200 and heights 8–50; assert every row ≤ `COLS` and every
   cursor address ≤ `ROWS`, and that the divider sits on one column per frame.
5. Drive events directly through `handle_ev` (`DOWN`, `TAB`, `END`,
   `MOUSE:0;80;9M`, `KEY:/`, `KEY:s`, …) and re-check alignment per state.

**Known limitation:** mouse/truecolor/alt-screen behavior in a real terminal is
still unverified; it needs one manual run in Windows Terminal or Git Bash.

---

## Session notes

- The render path must stay fork-free: drawing helpers write into variables with
  `printf -v`; never call `$(...)` inside `render`.
- `BLANKS` must be initialised (`make_blanks`) before any render.
- Run from the project root: `./cli.sh agents`; for quick checks,
  `./cli.sh agents --list`.
- Update this file's status table when a task lands; clear it when done.
