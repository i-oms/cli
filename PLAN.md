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
| 5 | macOS / Linux portability pass (bash 3.2 floor, LF, exec bits) | done |
| 6 | Shared TUI runtime in `lib/tui.sh` + `check-theme.sh` guard | done |
| 7 | Toolbox launch returns to the UI instead of `exec`-ing the tool | done |
| 8 | Reuse promoted to strict invariant 2 in `AGENTS.md` | done |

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

## Task 5 — macOS / Linux portability (done)

**Symptom** `./cli.sh` failed on macOS. Found defects:

| Defect | Effect on macOS | Fix |
| --- | --- | --- |
| `${QUERY,,}` / `${hay,,}` in both `build_list`s | runtime `bad substitution`; toolbox and agents TUI abort on the first search and on startup | `shopt -s nocasematch` around the match, restored immediately |
| `read -rsn1 -t 0.04` in both `read_ev`s | `invalid timeout specification` on bash 3.2, so every Esc quit the UI | `READ_TMO` = `0.04` on bash 4+, `1` on bash 3.2 |
| all tracked files mode `100644` | `./cli.sh` → permission denied on a fresh mac/Linux clone | scripts `chmod +x`; docs point at `bash cli.sh` as fallback |
| no `.gitattributes`, `core.autocrlf=true` on Windows | CRLF checkout → `bad interpreter` and shifted `--help` lines | new `.gitattributes` with `eol=lf` |

**Constraints** Stay dependency-free; the fork-free render path is untouched
(the fixes are in `build_list` and `read_ev`, neither of which draws).

**Verification** syntax checks, portability grep audit (no bash-4 construct,
no CRLF), `./cli.sh list|agents --list|--help|does-not-exist`, and a frame
sweep at 40/64/80/120 × 8/16/24/40 to prove rendering is unchanged.

**Known limitation** Stock macOS bash 3.2 is not available here; its two code
paths (`READ_TMO=1`, nocasematch search) were reviewed by reading only.

## Task 6 — Shared TUI runtime (done)

**Problem** `cli.sh` and `tools/agents/run.sh` each carried a private copy of
the design system: 22 functions (palette, accent overrides, text helpers,
settings contract, key decoder, frame and terminal lifecycle) were identical or
differed only in comments — about 265 duplicated lines. The copies had already
drifted: the agents "Terminal too small" notice was never clipped (63 cells in
a 40-column terminal), `cli.sh` scrolled one row per wheel notch where
`DESIGN.md` §6 says three, and `search_bar` had a clip guard in one copy only.

**Decision** One library at the repo root, sourced by every entry script, plus
a guard that catches a reappearing copy. Rejected: vendoring generated copies
(adds a build step the repo promises not to have) and keeping the duplication
with only an audit (leaves the fix double-applied forever).

| Piece | Role |
| --- | --- |
| `lib/tui.sh` | 26 shared functions: palette/accent/gradient, `make_blanks`, `spaces_to`, `rule_to`, `fit_to`, `clip_to`, `strip_to`, `spread_to`, settings load/save/cycle/apply, `refresh_size`, `get_size`, `toast`, `move_sel`, `det_field`, `search_bar`, `small_notice`, `draw_box`, `draw_frame`, `init_term`, `restore_term`, `read_ev` |
| `cli.sh`, `tools/agents/run.sh` | resolve `lib/tui.sh` from their own location, source it, keep only app logic |
| `check-theme.sh` | fails if an entry script does not source the library or redefines one of its functions |

**Constraints** Definitions only in the library (no traps, drawing, input or
file writes at source time); bash 3.2 floor unchanged; the render path stays
fork-free (sourcing happens once at startup, never inside `render`);
`run.sh` header lines 5–20 stay put because `--help` reads them; `settings.conf`
still resolves next to each entry script.

**Size** `cli.sh` 973 → 625 lines, `tools/agents/run.sh` 1134 → 785,
`lib/tui.sh` 451, `check-theme.sh` 64.

**Trade-off accepted** A tool folder is no longer fully standalone: its TUI
needs `lib/tui.sh` two levels up. `--list`, `--help` and non-TTY output still
work from a copied-out folder, and the TUI prints an explicit error if the
library is unreachable. `AGENTS.md` invariants 5 and 6 were amended to state
this instead of pretending otherwise, and reuse became strict invariant 2
(see Task 8).

**Verification** see the log below.

## Task 7 — Launch returns to the toolbox (done)

**Problem** `launch_selected` restored the terminal and `exec`ed the tool, so
the toolbox vanished for good: the tool's output landed on top of whatever the
shell left behind, and quitting a tool dropped the user at the prompt. That
contradicts `DESIGN.md` §6, which already required "restore, run, wait for
Enter, re-enter the TUI and refresh".

**Change** The TUI path now runs the tool as a child, leaves the alternate
screen first, prints a clean `name returned` / `name exited with code N`
footer, waits for Enter, then re-inits the terminal, re-measures, rebuilds the
list and shows the result as a toast. `./cli.sh <tool>` keeps `exec` and the
status passthrough, so scripting behavior is untouched.

**Verification** in-process harness with a stub tool that exits 3: the tool
ran (`HELLO FROM TOOL`), its exit code surfaced, `RETURNED-FROM-LAUNCH` printed
(proving no `exec`), `TOAST` = `hello failed (code 3)` and the re-rendered
frame at 100×30 stayed in bounds. `( run_tool hello )` still exits 3 and an
unknown tool still exits 2. Live feel (alt-screen flicker between tool and
toolbox) still needs a real terminal.

## Task 8 — Reuse is a strict rule (done)

`AGENTS.md` gained invariant 2: every TUI sources `lib/tui.sh`, shared behavior
is added there first, a shared defect is fixed once, `./check-theme.sh` must
pass, and any exception is recorded in the plan before the duplicate is
written. Invariants 2–11 were renumbered to 3–12 and the cross-references
updated (README rule 1 pointer unchanged, invariant 5/6 references fixed).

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

## Verification log (portability)

- `bash -n cli.sh` and `bash -n tools/agents/run.sh`: clean.
- Portability grep: no `${var,,}`/`${var^^}`, `declare -A`, `mapfile`,
  `local -n`, `[[ -v` or fractional `read -t` left; no CRLF in scripts.
- `./cli.sh list`, `./cli.sh agents --list` (16 rows), `./cli.sh agents
  --help`, `./cli.sh does-not-exist` (exit 2) unchanged.
- Frame sweep after the change: full and compact layouts at 40/64/80/120 ×
  8/16/24/40, help/settings/search/toast states; all rows inside `COLS`, all
  cursor addresses inside `ROWS`, one divider column.

## Verification log (launch UX)

- Stub tool exits 3 → output shown, `exited with code 3`, Enter prompt, control
  returned to the loop (no `exec`), toast set and drawn, frame in bounds.
- `( run_tool hello )` → 3; `( run_tool nope )` → 2: the command path still
  `exec`s and still passes status through.
- `bash -n cli.sh`, `./check-theme.sh` clean, `./cli.sh list` and
  `./cli.sh agents --list` unchanged.

## Verification log (shared runtime)

- `bash -n` clean for `cli.sh`, `lib/tui.sh`, `tools/agents/run.sh`,
  `check-theme.sh`; portability grep (AGENTS.md §6) prints nothing including
  the new files; no CRLF.
- `./check-theme.sh` → `ok — 26 shared functions, 2 entry script(s)`; adding a
  `fit_to` copy to a scratch `cli.sh` makes it fail with the offending file.
- **Byte-for-byte frame comparison against the HEAD versions** through one
  harness (plain/search/help/settings/toast/compact at 40×8, 64×16, 80×24,
  120×40, 200×50, plus forced-comfortable 40×8 and forced-compact 30×7):
  `cli.sh` frames are **identical**; agents frames differ only in the seven
  "Terminal too small" states, where the old build emitted 63 cells into a
  40-column terminal and 58 into a 30-column one. Both are now clipped.
- 64 new frames replayed: every row ≤ `COLS`, every cursor row ≤ `ROWS`, exactly
  `ROWS` lines drawn, in full, compact, search, help, settings and toast states.
- Event drive on both: `/` + typing filters, `Esc` clears the query and restores
  `nocasematch`, `End`/`PgUp`/`PgDn` move, `s` cycles settings and persists to
  the overridden `settings.conf`, `?` toggles, a mouse row click selects, tabs
  cycle (agents), `q` returns 1.
- `./cli.sh list`, `./cli.sh agents --list` (identical to the previous output,
  including the rule glyph), `./cli.sh agents --help`, unknown tool → exit 2.
- A copied-out `tools/agents/` folder (no `lib/`) still prints its `--list`
  table; the TUI path reports the missing library instead of crashing.

## Next step

Run `./cli.sh` in Windows Terminal or Git Bash: confirm mouse select/run,
wheel, gradient, alt-screen restore, and that launching a tool then exiting it
returns cleanly to the shell. Then run `/bin/bash cli.sh` on a stock Mac to
exercise the bash 3.2 path (search, Esc, arrow keys).
