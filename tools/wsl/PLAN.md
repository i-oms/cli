# WSL Manager — Work Plan

For the `wsl` tool inside this toolbox (`tools/wsl/`). Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1: add a task here before
touching the tool, mark steps as they land, and clear finished tasks
(invariant 13). The project task is R12 in [../../PLAN.md](../../PLAN.md);
the frame comes from the sheet layer in `lib/tui.sh` (DESIGN.md §5 "Sheet
tools"), smallest reference `tools/nginx/run.sh`.

**Files** (all in this folder)

| File            | Role                                                      |
| --------------- | --------------------------------------------------------- |
| `run.sh`        | The TUI (`./cli.sh wsl`), `--list`, `--help`              |
| `tool.conf`     | Module metadata: name, description, entry, `group=system` |
| `frames.sh`     | Frame fixtures for `check-frames.sh`                      |
| `settings.conf` | UI preferences (created on first change, git-ignored)     |
| `PLAN.md`       | This file                                                 |

---

## Status at a glance

| #   | Task                 | Status |
| --- | -------------------- | ------ |
| —   | No outstanding tasks | —      |

## Next step

One live run in a real terminal (cannot be done headlessly): Windows
Terminal and Git Bash (mintty, with and without winpty). Check mouse and
tab clicks, `Enter` into a distro shell and `exit` back to the TUI, `e` on
`.wslconfig` and on a running distro's `wsl.conf`, `c` compact in an
elevated Git Bash on a throwaway distro, `Enter` on a disk (Explorer), and
resize between full and compact.

---

## Design

The tool's contract (sources, sheets, keys, guards, env overrides) and its
verification log are in [AGENTS.md](AGENTS.md) (§5v).

## Known limitations

- Not verified: a real TTY (mouse, truecolor, alt-screen restore).
- Inside a WSL distro the toolbox runs as Linux and says "Windows only",
  even though `wsl.exe` may be reachable through interop.
