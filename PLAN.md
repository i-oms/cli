# CLI Toolbox — Project Plan

Project-wide work plan. Tool plans stay inside their module
(`tools/<name>/PLAN.md`). Follow [AGENTS.md](AGENTS.md) strictly.

## Goal

One entry point for a growing set of terminal tools, with every tool (and the
dispatcher itself) sharing the TUI language in [DESIGN.md](DESIGN.md).

## Status

| # | Task | Status |
| --- | --- | --- |
| 1 | Dispatcher: discovery, list, run, args pass-through | done |
| 2 | Agents module packaged under `tools/agents/` | done |
| 3 | Shared design system (`DESIGN.md`) + binding rule | done |
| 4 | Interactive toolbox TUI in `cli.sh` per DESIGN.md | done |

## Task 4 — Toolbox TUI

**Scope** `./cli.sh` with no arguments on a TTY opens the themed picker:
header, single `TOOLS n` tab, tool list with details pane, footer, search,
help and settings overlays, mouse select/run, wheel scrolling, compact mode
below 64×16, notice below 40×8. Non-TTY, `list`, `help` and `<tool>` behavior
must not change.

**Constraints** Follow DESIGN.md tokens exactly: palette per color depth,
accent variants, glyphs, 2-cell margins, footer structure, overlays, settings
contract (`accent`, `colors`, `layout`), alternate screen + restore. No new
dependencies; render path fork-free.

**Settings** `settings.conf` at the repo root (next to the entry script), same
key schema as the agents tool.

## Verification

- `bash -n cli.sh` (and `tools/agents/run.sh` unchanged).
- `./cli.sh list`, `./cli.sh help`, `./cli.sh agents --list`,
  unknown-tool exit code 2.
- Frame replay: source `cli.sh` (main guarded), set `COLS`/`ROWS`, call
  `render`, assert row lengths ≤ `COLS`, cursor rows ≤ `ROWS`, exact row count,
  stable divider column; sweep 40/64/80/100/120/200 × 8/16/24/40.
- Event drive: `UP`, `DOWN`, `END`, `KEY:/`, typing, `KEY:s`, `KEY:q`,
  `MOUSE:0;...`; re-render and re-check.
- Force each color mode; 16-color must emit no truecolor/256 SGR.

**Known limitation** No TTY here: live mouse/truecolor/alt-screen restore must
still be checked once in Windows Terminal or Git Bash.

## Verification log (toolbox TUI)

- `bash -n cli.sh` clean; `list`, `help`, `agents --list`, unknown-tool exit 2
  unchanged; non-TTY no-arg path still prints usage + table.
- Frame sweep 40/50/63/64/80/100/120/200 × 8/10/15/16/24/40 (48 frames): all
  addresses in bounds, every row drawn, one divider column in full layout, no
  line wider than the terminal.
- States: help and settings at 30–100 cols, long search queries at 40/80, long
  toast at 80, forced comfortable at 50×10 (notice now clipped), forced compact
  at 120×40.
- Color modes: 16 (verified no truecolor/256 SGR), 256, truecolor.
- 13-tool catalog: End/scroll offset, mouse row select in full (64×16, 80×24)
  and compact (40×8), wheel, search filter, overlays — bounds re-checked after
  every state.
- Settings: cycling writes `accent`/`colors`/`layout` and reloads them.
- Defects found and fixed: the "too small" notice overflowed narrow widths,
  and `clip_to msg "$msg"` was needed because the helper shadows a local named
  `s`.

## Next step

Run `./cli.sh` in Windows Terminal or Git Bash: confirm mouse select/run,
wheel, gradient, alt-screen restore, and that launching a tool then exiting it
returns cleanly to the shell.
