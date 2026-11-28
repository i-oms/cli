# Agent Manager — Work Plan

For the agents tool inside this toolbox (`tools/agents/`). Toolbox layout and
how to add other tools: [../../README.md](../../README.md).

Carry this file into any new session. It is the single source of truth for
what is done, what is left, and how it was verified. Workflow, per
[../../AGENTS.md](../../AGENTS.md) invariant 1: update this file first, then do
the task, then mark it complete — no size threshold.

**Files** (all in this folder)

| File | Role |
| --- | --- |
| `run.sh` | The TUI (invoked as `./cli.sh agents`) |
| `tool.conf` | Module metadata: name, description, entry |
| `agents.conf` | Agent catalog (pipe-delimited; built-in list is the fallback) |
| `settings.conf` | UI preferences written by the settings screen (created on first change, git-ignored) |
| `PLAN.md` | This file |

Run from the project root: `./cli.sh agents`. Arguments pass through, so
`./cli.sh agents --list` and `./cli.sh agents --help` work. The tool locates
its `agents.conf` and `settings.conf` next to `run.sh`, independent of the
current directory.

---

## Status at a glance

| # | Task | Status |
| --- | --- | --- |
| 0 | Rewrite as mouse + keyboard TUI | done |
| 0b | Fix alignment defects found by testing | done |
| 1 | Externalize the agent catalog into `agents.conf` | done |
| 2 | Add a settings overlay (accent, color depth, layout) with persistence | done |
| 3 | Add compact single-line mode for short/narrow terminals | done |
| 4 | Package as a toolbox module with `tool.conf` | done |
| 5 | Codify the shared TUI design system (`DESIGN.md`) | done |
| 6 | macOS / Linux portability (bash 3.2 floor) | done |
| 7 | Share the TUI runtime with the dispatcher (`lib/tui.sh`) | done |
| 8 | Disk usage per agent: size column, uninstall (`u`), clear cache (`c`) | done |
| 9 | Refresh the free/paid catalog from 2026 online research | done |

---

## Task 9 — Refresh the free/paid catalog (done)

**Request** Do online research and update the free and paid CLI coding agents.
`free` = the tool ships a usable free AI agent (free tier / free to run), not
just "open source with a bring-your-own-key". `paid` = requires a paid plan.

**Scope** `agents.conf` (the source of truth) and the built-in `TOOLS` fallback
in `run.sh` kept identical. Seven fields per line, `free`/`paid` category. No
code/schema change. Verify with `--list`, `--help`, `bash -n`, `check-theme.sh`.

**Steps**
1. Research current (2026) CLI coding agents and their free/paid status.
2. Rewrite `agents.conf` (correct package/binary, category, description, auth).
3. Mirror the same lines into the `TOOLS` fallback in `run.sh`.
4. Verify the catalog loads (count, categories) and the fast checks pass.

**Result** `agents.conf` and the `TOOLS` fallback in `run.sh` were rewritten
from 2026 online research (vendor pages + npm registry, checked 2026-11-28) to
12 agents. `free` (5) = ships a usable free AI agent: OpenCode (`opencode-ai`,
free models, no account), GitHub Copilot CLI (`@github/copilot`, free plan),
Crush (`@charmland/crush`, free Hyper tier), Kilo Code CLI (`@kilocode/cli`,
free credits), Cline (`cline`, free billing). `paid` (7) = no free agent:
Claude Code, Codex CLI, Gemini CLI (free tier moved to Antigravity Jun 2026),
Qwen Code (free OAuth ended Apr 2026), Amp (`@ampcode/cli`), Factory Droid
(`droid`), Codebuff. Every npm package and binary was verified against the npm
registry; the old "Muse (Free/Pro)" mislabel, the wrong `@cursor-ai/cursor-agent`
/ `@factory-ai/factory` / `@charmbracelet/crush` packages, and the unverifiable
Amazon Q / Antigravity / Pi / FreeBuff entries were removed. AGENTS §6 count
updated 16 → 12.

**Verification**
- `bash -n tools/agents/run.sh` clean; `./check-theme.sh` ok (26 functions, 2
  entries); `./cli.sh agents --list` prints 12 rows (5 free, 7 paid) with
  correct PACKAGE column and real installed-state detection (opencode, copilot,
  kilo detected installed).
- Each `npm install -g <pkg>` name and `<binary>` was confirmed via
  `registry.npmjs.org/<pkg>/latest` `bin` field (opencode-ai→opencode,
  @github/copilot→copilot, @charmland/crush→crush, @kilocode/cli→kilo,
  cline→cline, @anthropic-ai/claude-code→claude, @openai/codex→codex,
  @google/gemini-cli→gemini, @qwen-code/qwen-code→qwen, @ampcode/cli→amp,
  droid→droid, codebuff→codebuff).
- `agents.conf` and the `TOOLS` fallback hold identical lines; the catalog loads
  from the file (delete it to use the fallback).

**Known limitations**
- Free/paid reflects the vendor's free-agent availability as of 2026-11-28; tiers
  change often (Gemini/Qwen free tiers already closed in 2026).
- `aider` (pip, not npm) was dropped because the launcher's install path is
  `npm install -g`; re-add only with a pip-aware install action.
- Live `i`/`u`/`c` actions and the TUI were not run (no TTY here).

**Correction (same task)** FreeBuff was re-added to the `free` group after
verifying `freebuff` on the npm registry (bin `freebuff`, MIT, "the 100% free,
ad-supported coding agent", built on Codebuff). It is genuinely free (no card,
no key), so dropping it was wrong. Catalog is now 13 agents (6 free, 7 paid);
`agents.conf` and the `TOOLS` fallback updated, AGENTS §6 count 12 → 13.

---

## Task 8 — Disk usage, uninstall, clear cache (done)

**Request** Today the tool only installs and launches. The user wants uninstall,
a clear-cache action, and cache/size numbers visible in the agent listing.

**Decisions**
- **"Cache" is defined narrowly and safely**: only regenerable subdirectories —
  `~/.<bin>/{cache,Cache,tmp,log,logs,statsig}`, `~/.cache/<bin>`,
  `~/.cache/<pkg>`, `~/.local/share/<bin>/cache|log`. Never credentials,
  settings, session history or project data (so `~/.claude` itself is never a
  target, only e.g. `~/.claude/statsig`). Nothing is hard-coded in the catalog,
  so **no config-schema change** — the list is derived from the agent's binary
  and package, and only existing directories count.
- **Size** = installed package directory (`npm root -g`/<pkg>, or the pipx venv
  for aider) **plus** those cache dirs, measured with `du -sk` once per refresh
  and cached in arrays (`SIZE_KB`, `CACHE_KB`, `CACHE_DIRS`). Rendering stays
  fork-free: the frame only reads the arrays.
- **Listing** gains a 7-cell right-aligned human size (`1.2M`, `512K`, `-`),
  only when the pane is wide enough (full layout `lw >= 46`, compact
  `cols >= 76`); below that the name column keeps its width and the number moves
  to the details pane only. Details show the breakdown and the cache paths.
- **Destructive actions confirm outside the TUI**: `u` and `c` restore the
  terminal, print exactly what will be removed, and require `y`.
- `u` runs `npm uninstall -g <pkg>` (or `pipx uninstall aider-chat`), then
  re-detects and re-measures. `c` deletes only the measured cache dirs, guarding
  each with: non-empty, exists, a directory, under `$HOME/`, not `$HOME` and not
  a shared root (`~/.cache`, `~/.config`, `~/.local/share`, `~/.npm`).

**Plan**
1. Measure helpers + arrays in `run.sh` (`measure_sizes`, `human_kb`,
   `agent_cache_dirs`, `pkg_dir`).
2. Size column in `list_row` (width math) and compact row; details breakdown.
3. `do_uninstall` / `do_clear_cache` with confirmation.
4. Keys `u` / `c` in `handle_ev`, help overlay, footer hint in details.
5. Plain `--list` gains the same SIZE column.
6. Docs: `AGENTS.md` §5 (keys, cache definition), `DESIGN.md` key map.
7. Sweep frames 40–200 cols, verify no overflow and no fork in render.

**Result** `run.sh` gained `measure_sizes`/`pkg_dir`/`agent_cache_dirs`/`dir_kb`/
`human_kb`/`footprint_kb`, `safe_cache_dir`, `confirm_yes`, `do_uninstall` and
`do_clear_cache`. The list gains a 7-cell size column (with the name column
shrunk by 8, only when the pane can afford it), the details pane gains `size`
and `cache` rows plus a `u uninstall · c clear cache` hint, keys `u`/`c` are
wired, help lists them, and `--list` prints a `SIZE` column. No catalog or
settings schema change: cache dirs are derived, not configured.

**Verification**
- Frames replayed at 40×8, 60×20, 72×24, 76×24, 80×24, 90×26, 100×30, 120×40,
  160×45, 200×50: every row ≤ cols, divider on one column, no overflow (checked
  with a code-point-accurate reader, not bytes).
- Size column appears exactly where intended: full layout from `lw >= 46`
  (100 cols), compact from 76 cols; below that the name keeps its width.
- `do_clear_cache` with a real `$HOME/.cache/tui-test-demo` (296K): dir deleted,
  `/tmp/outside-cache` skipped, toast `296K freed`.
- `safe_cache_dir` unit checks: allows `~/.cache/<name>`, denies `$HOME`,
  `~/.cache`, `~/.config`, `/tmp/x`, empty.
- `do_uninstall` answered `n`: prints `cancelled — nothing removed`, toast
  `uninstall cancelled`, no npm call.
- `./cli.sh agents --list` shows real sizes (416.9M for opencode); `bash -n`,
  `./check-theme.sh`, `./cli.sh list` and `agents --help` still clean.
- Limitations: an actual uninstall (`y`) and the live TUI feel were not run —
  no real TTY and no package was removed here. `safe_cache_dir` compares against
  `$HOME` literally, so a path that mixes Windows (`C:/...`) and POSIX (`/c/...`)
  forms is rejected rather than normalized — derived dirs never do.

## Task 0b — Alignment defects (done)

All fixed in `run.sh`, verified by rendering frames off-screen:

1. Unselected list rows were one cell narrower than the selected row (missing
   `▌` cell), so the divider and every column jittered. All rows are now
   exactly the left-pane width.
2. Footer legend plain-text twin was shorter than the colored string, so the
   gap math overflowed the line (126 chars on a 100-col terminal). Twins must
   always have identical display width — this is the cardinal rule of the
   `spread_to` helper.
3. A long toast left only one space before the right-hand counters. Counters
   are now dropped when the gap would be under 4 cells.
4. The help box is 19 rows tall and was clipped at the 16-row minimum. It now
   drops the blank separator lines when the terminal is too short.
5. Help's `mouse` rows put their descriptions in a different column than the
   key rows; aligned.
6. The scroll range label was computed before the viewport clamp, so End showed
   "1-8 / 16" while the list started at item 9. Clamp moved earlier.

---

## Task 1 — External agent catalog (done)

**Goal** Keep the script portable but let users add/remove agents without
editing bash.

**Design**
- `agents.conf` next to the script holds the catalog, one agent per line:
  `id|display|category|npm_package|binary|description|auth_note`
  (`category` is `free` or `paid`; `#` starts a comment; blank lines ignored).
- The built-in `TOOLS` array stays as the fallback, so a lone script still works.
- Load order: `agents.conf` if readable and non-empty, else built-in list.
- No new flags; documented in the header comment and `--help`.

**Verification** `--list` reflects the file; removing a line removes the agent;
deleting the file restores the built-in catalog.

---

## Task 2 — Settings overlay (done)

**Goal** Let the user change presentation without editing the script.

**Design**
- Key `s` opens a small centered overlay (same visual language as help).
- Rows: `Accent` (Blue/Violet/Cyan/Green), `Colors` (Auto/Truecolor/256/16),
  `Layout` (Auto/Comfortable/Compact).
- `↑↓` moves, `←→`/`Enter` cycles the value, `Esc`/`s` closes.
- Every change is applied live (repaint) and written to `settings.conf` next to
  the script as `key=value` lines. Missing/corrupt file means defaults.
- `?` closes settings and `s` closes help, so only one overlay is open.
- Defaults: accent blue, colors auto, layout auto.

**Verification** Overlay borders/columns aligned at every size; values cycle in
both directions and persist across a reload; a forced low color depth renders
without truecolor sequences.

**Result** Cycles blue→violet→cyan→green and back, auto→truecolor→256→16,
auto→comfortable→compact; writes and reloads `settings.conf`; 16-color mode
emits no truecolor/256-color SGR.

---

## Task 3 — Compact mode (done)

**Goal** Keep the launcher usable on short/narrow terminals where the two-pane
layout does not fit, and give a dense option on large ones.

**Design**
- Compact layout: header, tabs, one line per agent (marker, dot, name, tier,
  status), key footer, status footer. No detail pane and no subtitle line.
- Auto-selected when the terminal is smaller than 64×16 (the full layout's
  minimum); still refuses below 40×8 with the "Terminal too small" notice.
- Can be forced on/off via Settings → Layout (Auto/Comfortable/Compact).
- While searching, the query prompt replaces the tab row so it is always
  visible, even at 40 columns.
- Mouse: tabs live on row 3 and list rows start at row 5 in compact mode; the
  hit-tests branch on the active layout.

**Verification** Frames at 40–63 columns and 8–15 rows: no line exceeds width,
no cursor past the last row, one row per agent, tab clicks switch filters,
row clicks select, and Enter opens the selected agent.

**Result** Widths 40–80 × heights 8–20 all within bounds. Tabs fall back from
`INSTALLED 16` to `INST 16` to bare `INST` when the row would overflow; the
footer keys shorten below 72 columns and the counter drops when it cannot fit.
Mouse hits use `TAB_Y`/`LIST_TOP`/`LIST_BOTTOM`, so tabs at row 3 and rows
from 5 work in compact mode. Switching Layout back to Auto restores the
full layout (tabs row 4, list from 6).

---

## Task 4 — Toolbox module (done)

**Goal** Let this tool live next to others and be launched from one entry point.

**Design**
- Moved to `tools/agents/` with `run.sh`, `agents.conf`, `PLAN.md`.
- `tool.conf` declares `name`, `desc`, `entry=run.sh`; `tools/../cli.sh`
  discovers it without a registry file.
- The tool resolves its own config relative to `run.sh`, so it works from any
  working directory and keeps its data with the module.
- Toolbox-level docs live in `../../README.md`.

**Verification** `./cli.sh list` shows the module; `./cli.sh agents --list`
prints the catalog; unknown tool names fail with the tool table.

---

## Task 5 — Shared design system (done)

**Goal** Keep every current and future tool visually identical to this one.

**Result** `DESIGN.md` at the repo root documents the palette tokens per color
depth, accent variants, glyph set, full/compact geometry, components, key map,
mouse rules, settings contract and a new-tool checklist, derived from this
script. `AGENTS.md` makes it strictly binding. No code changed.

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

## Verification log (2026-11-27)

- `bash -n run.sh` clean after every change.
- Full layout: 13 widths (64–200) × 6 heights (16–40) — every frame has the
  exact row count, no line wider than the terminal, one divider column.
- Auto/compact: 10 widths (40–200) × 7 heights (8–40) — all within bounds.
- Help overlay: 6 widths × 4 heights (full) and 40×8 (compact) — box never
  leaves the screen; narrow text is clipped, short heights truncate with `…`.
- Settings overlay: 40×8 and full sizes — fits, values cycle, file persists.
- Event drive: arrows, End/Home, Tab, PgUp/PgDn, tab clicks, row clicks,
  wheel, search typing/Esc, help, settings navigation, compact toggle,
  refresh — alignment re-checked after every state.
- `--list` uses `agents.conf` (custom file limits the catalog; missing file
  falls back to built-ins), `--help` prints the updated key map and config line,
  non-TTY mode still prints the status table.
- Search: while typing, the prompt owns the tab row (tabs would otherwise
  squeeze the query out at 40 columns). Long queries keep their tail and
  cursor (`  / …tail▏`). Ends on Enter (tabs return) or Esc (query cleared).

## Task 6 — macOS / Linux portability (done)

- `build_list` used `${QUERY,,}` / `${hay,,}` — a bash 4-only expansion that
  aborts with `bad substitution` on stock macOS bash 3.2. Replaced with
  `shopt -s nocasematch` for the match, restored right after the loop.
- `read_ev` used `read -t 0.04`; bash 3.2 rejects fractional timeouts, so any
  Esc (and the arrow-key sequence start) failed. `READ_TMO` is now `0.04` on
  bash 4+ and `1` on bash 3.2. A 3.2 timeout returns status 1, which is why it
  is only used for the post-Esc continuation reads, never the blocking read.
- `run.sh` is committed executable (mode 100755) and `.gitattributes` pins
  `eol=lf`, so a mac/Linux clone can start it and the shebang survives.

Verification: `bash -n`, the portability grep in `AGENTS.md` §6, `--list`
(16 rows), `--help`, and a frame sweep at 40/64/80/120 × 8/16/24/40 in the
full, compact, search, help and settings states. Not exercised here: real
bash 3.2.

## Task 7 — Shared TUI runtime (done)

- The palette, accent overrides, gradient, text helpers, settings contract,
  `draw_box`, `draw_frame`, `read_ev`, `move_sel`, `det_field`, `search_bar`,
  `small_notice` and the terminal lifecycle now come from `../../lib/tui.sh`.
  `run.sh` sets `TUI_TITLE` and sources it from its own location; it keeps only
  agent logic (catalog, tabs, install/open, details pane).
- Benefits beyond less code: one place to fix palette or bash-3.2 issues, and
  two real defects disappeared. The "Terminal too small" notice was never
  clipped here (63 cells in a 40-column terminal) — it now uses the shared
  `small_notice`. The help/settings frames used to duplicate the border
  drawing; both now call `draw_box`.
- A copied-out `tools/agents/` folder keeps `--list`, `--help` and non-TTY
  output; the interactive path prints an explicit error when `lib/tui.sh` is
  not reachable.

Verification: `bash -n`, `./check-theme.sh`, `--list` byte-identical to the
previous output, `--help` unchanged (header lines 5–20 untouched), and a frame
comparison against the previous version — identical except the now-clipped
notice, with 32 frame states replayed in bounds.

## Next step

1. Run `./cli.sh agents` in Windows Terminal or Git Bash and confirm mouse
   clicks/wheel, the truecolor gradient, and alt-screen restore on exit.
2. Record anything the live run exposes here, fix it, and re-check alignment
   at the size that exposed it.

## Session notes

- The render path must stay fork-free: drawing helpers write into variables with
  `printf -v`; never call `$(...)` inside `render`.
- `BLANKS` must be initialised (`make_blanks`) before any render.
- Run from the project root: `./cli.sh agents`; for quick checks,
  `./cli.sh agents --list`.
- Update this file's status table when a task lands.
