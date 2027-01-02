# Design System — the CLI Toolbox TUI theme

This is the single visual and interaction language for **every** tool in this
repository, current and future. Its one implementation is
[`lib/tui.sh`](lib/tui.sh): the palette function `detect_colors` and the accent
function `apply_accent` there define the exact values below. Tools **source**
that file and set `TUI_TITLE`; they never keep their own copy of a theme
helper, and `./check-theme.sh` fails if one reappears.

Rule of thumb: a new tool should look like it was built by the same person on
the same day as the agents tool. Same calm chrome, same accent, same glyphs,
same keys, same overlays.

**Theme: blueprint.** Since 2026-11 the system follows the engineering-drawing
style of [repad.dev](https://repad.dev/): ice-white ink and pale-blue
construction lines on navy surfaces, one orange "redline" accent, and a screen
that reads like a drawing sheet. The header carries a drawing number
(`DWG AGT-001`), tabs are numbered sheets (`01 ALL 24`), the detail pane is
captioned `DETAIL A — <name>`, the pane divider joins the rules above and below
it (`┬` … `┴`), and the footer ends in a title-block field (`SHEET 01/04`). The
palette values come from repad.dev's dark-theme CSS custom properties.

---

## 1. Principles

- **The terminal is the canvas.** Never paint a full-page background; the user's
  theme shows through. Background color only for surfaces: selection row, active
  tab, overlay box.
- **Color is semantic.** Mint = ready/installed, amber = needs action, coral =
  failure, sky = free tier, lavender = paid tier, dim = secondary. Token names
  keep their historical letters (`GR` is mint, `YE` amber, `RE` coral, `CY`
  sky, `A2` lavender) so code reads the same across themes.
- **Nothing jumps.** Persistent header, content and footer; no layout shifts
  between states.
- **Keyboard and mouse are equal.** Core keys are always visible; every mouse
  action has a key equivalent.
- **Degrade, don't break.** Truecolor → 256 → 16 colors; full → compact →
  "terminal too small" notice. Never overflow the viewport.
- **One accent.** A single user-selectable accent hue drives wordmark, active
  elements, markers and highlights. Never mix two accent hues in one screen.
- **Quiet chrome.** Rules and dim labels separate regions; no heavy borders, no
  gradients except the wordmark, no emoji, no animation.
- **Drafting, not decoration.** Blueprint touches (drawing number, sheet
  numbers, detail caption, rule joints) must carry real information or real
  structure, and every one of them is shed before content when space runs out.

---

## 2. Color tokens

Palette names used throughout the code: `A` accent, `A2` secondary accent,
`CY` cyan, `GR` green, `YE` yellow, `RE` red, `DI` dim, `TX` body text,
`MU` muted, `RU` rules, `SB` selection/overlay surface, `TABBG`/`TABFG` active
tab, plus `R` reset, `B` bold, `D` dim attribute.

### Base palette (accent = orange)

| Token   | Meaning                            | Truecolor          | 256        | 16         | repad.dev source             |
| ------- | ---------------------------------- | ------------------ | ---------- | ---------- | ---------------------------- |
| `A`     | accent, active, focus (redline)    | `38;2;255;122;89`  | `38;5;209` | `91`       | `--accent #ff7a59`           |
| `A2`    | secondary accent (paid), lavender  | `38;2;185;168;255` | `38;5;147` | `35`       | —                            |
| `CY`    | free tier / info, sky              | `38;2;143;211;255` | `38;5;117` | `36`       | `--highlight #8fd3ff`        |
| `GR`    | installed / success, mint          | `38;2;95;224;168`  | `38;5;79`  | `32`       | `--ok #5fe0a8`               |
| `YE`    | warning / action needed, amber     | `38;2;255;210;122` | `38;5;222` | `33`       | —                            |
| `RE`    | error, coral                       | `38;2;255;147;136` | `38;5;210` | `31`       | `--error #ff9388`            |
| `DI`    | secondary text, hints              | `38;2;120;146;186` | `38;5;67`  | `90`       | near `--foreground-dim`      |
| `TX`    | body text, ice                     | `38;2;222;233;250` | `38;5;189` | `37`       | near `--foreground #eaf2ff`  |
| `MU`    | muted text (values)                | `38;2;185;204;232` | `38;5;153` | `37`       | `--foreground-muted #b9cce8` |
| `RU`    | rules, divider (construction line) | `38;2;52;79;115`   | `38;5;60`  | `34`       | `--border` over navy         |
| `SB`    | selection / overlay surface        | `48;2;20;54;95`    | `48;5;17`  | `44`       | `--surface-raised #14365f`   |
| `TABBG` | active tab background              | = accent           | = accent   | per accent | `--accent`                   |
| `TABFG` | active tab foreground, navy ink    | `38;2;10;35;66`    | `38;5;17`  | `30`       | `--background #0a2342`       |

### Accent variants

Only `A`, `A2` and `TABBG` change with the accent; `SB` is the same navy sheet
for every accent. `CY/GR/YE/RE/DI/TX/MU/RU/SB/TABFG` stay fixed.

| Accent           | `A` = `TABBG` hue (TC / 256 / 16 fg / 16 bg) | `A2` (TC / 256)   | Gradient `g1 → g2`        |
| ---------------- | -------------------------------------------- | ----------------- | ------------------------- |
| orange (default) | 255,122,89 / 209 / 91 / 41                   | 185,168,255 / 147 | 255,122,89 → 255,176,120  |
| blue             | 122,170,255 / 111 / 34 / 44                  | 185,168,255 / 147 | 122,170,255 → 143,211,255 |
| violet           | 185,168,255 / 147 / 35 / 45                  | 122,170,255 / 111 | 185,168,255 → 122,170,255 |
| cyan             | 143,211,255 / 117 / 36 / 46                  | 185,168,255 / 147 | 143,211,255 → 95,224,168  |
| green            | 95,224,168 / 79 / 32 / 42                    | 143,211,255 / 117 | 95,224,168 → 143,211,255  |

In 16-color mode `A2` is `35` (magenta), or `34` when the accent itself is
violet. In 256/16 modes the wordmark is bold accent, no gradient. All of this
lives in `apply_accent`'s one `case` table; add a variant there, nowhere else.

### Color-depth rules

- Default `colors=auto`: truecolor if `COLORTERM` contains `truecolor` or
  `24bit`; else `tput colors` ≥ 256 → 256; else 16.
- Forced modes exist for testing and hostile terminals: `truecolor`, `256`, `16`.
- Forced 16 must emit **no** `38;2`/`48;2`/`38;5`/`48;5` sequences.
- Never use pure black or pure white; the palette is deliberately soft so both
  dark and light terminal themes stay readable.
- Never rely on color alone: pair the dot with a word (`installed` / `install`,
  `free` / `paid`) or an accessible label.

---

## 3. Typography and glyphs

- Font is the terminal's; do not hardcode fonts. Bold (`B`) for key names,
  titles, the selected row's name and the wordmark. Dim (`DI`) for secondary
  text, labels and hints.
- **Wordmark:** uppercase product name, bold, horizontal RGB gradient; one space
  after, then dim `v<version>`.
- **Rules:** `─` (U+2500) repeated to the region width. No `=` or `-` rules.
- **Overlay box:** rounded corners `╭ ╮ ╰ ╯`, edges `─ │`, accent border, `SB`
  fill behind content, title as `" HELP "` / `" SETTINGS "` bold, padded with
  spaces.
- **Markers:** `▌` selection bar (accent), `●` tier/status dot, `○` not
  installed, `✔` success, `✖` failure, `◀ ▶` setting cyclers, `·` inline
  separator, `▏` search cursor, `│` pane divider, `┬`/`┴` divider joints in
  the rules above and below the panes, `—` caption dash, `✔` (accent, in the
  list's marker column) marked for a bulk action, `…` truncation or a value
  still being computed, `⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏` busy spinner (§5).
- **No emoji, no Nerd Font icons, no ASCII art** beyond the wordmark.
- Labels: tabs UPPERCASE, settings rows Title case, statuses lowercase,
  key names as they appear on a keyboard (`↑↓`, `Enter` or `⏎`, `PgUp`).
- Do not use double-width or combining characters inside padded fields: Bash
  pads by bytes, so columns drift. Box-drawing glyphs are only safe where they
  are not passed through `printf '%-*s'`. Cell counting (`${#s}`, slicing) is
  byte-wise under a C/POSIX locale on bash 3.2, so `lib/tui.sh` verifies a
  multibyte test char at load and switches `LC_CTYPE` to a UTF-8 locale
  (`C.UTF-8`, else `en_US.UTF-8`) when needed, restoring the originals when
  no candidate verifies.

---

## 4. Layout metrics

Global: 2-cell left margin (`"  "`), 1-cell right margin, content width
`cols - 2` where possible. Rules span the full width. Minimum supported size:
**40×8** (compact) and **64×16** (full).

### Full layout (≥ 64×16, or `layout=comfortable`)

| Row          | Content                                                       |
| ------------ | ------------------------------------------------------------- |
| 1            | wordmark + version left; `DWG <no> · OS · shell` right        |
| 2            | subtitle left; node · npm right                               |
| 3            | rule                                                          |
| 4            | sheet-numbered tabs, or the search prompt while searching     |
| 5            | rule with `┬` on the divider column and the column headings   |
| 6 … `rows-3` | two panes: list left, details right                           |
| `rows-2`     | rule with `┴` on the divider column                           |
| `rows-1`     | key legend                                                    |
| `rows`       | status legend left, `counters │ SHEET nn/nn` right (or toast) |

- Left pane width `lw = clamp(floor(cols * 0.46), 36, cols - 26)`; divider on
  column `lw+1` as `│`; right pane `rw = cols - lw - 1`; detail width
  `DET_W = rw - 1`; name column `NAMEW = max(10, lw - 15)`.
- In sheet tools the status and value columns are fitted and extra columns
  may follow (§5 "List columns"); the row still fills the pane exactly. The
  fixed form, used below 46 pane cells and in the compact layout: every list
  row is exactly `NAMEW + 15` cells:
  `▌ ● name(NAMEW) status(10)` selected (with `SB` across the row), or
  `  ● name(NAMEW) status(10)` unselected. Status is right-aligned to 10.
  A name longer than `NAMEW` ends in `…`; in sheet tools `<`/`>` (also
  `Shift-←`/`Shift-→` and the sideways wheel) scroll the name column by 8
  cells (`HOFF`, `hscroll`): each long name shifts until its end shows and
  then starts with `…`, names that fit stay put, headings, status and aux do
  not move. The limit is the longest name on screen; a sheet switch or a new
  search resets it.
- Two-line rows: a sheet may give every row a dim second line (the runner of
  a job): `add_row`'s seventh argument. It starts under the name, runs to the
  end of the row and shares the selection surface and `▌`; a click on either
  line hits the row. Both layouts draw it; a list area under 6 lines falls
  back to one line per row, and an odd last line stays blank.
- Details: bold accent name, accent-tinted rule, wrapped description, then
  label/value rows with a 9-cell dim label column, blank line before the
  ready/install call to action.
- Footer keys use the long form at `cols ≥ 108`, the short form below; the mouse
  legend appears at `cols ≥ 106`; right-hand counters are dropped when the gap
  would be under 4 cells. A tool whose keys depend on the active sheet may
  fit the legend instead: list key pairs by priority and drop from the end until
  the line fits; the leave keys (`host_keys`) always stay.

### Compact layout (< 64×16, or `layout=compact`)

| Row          | Content                           |
| ------------ | --------------------------------- |
| 1            | wordmark + version left, OS right |
| 2            | rule                              |
| 3            | tabs, or search prompt            |
| 4            | rule                              |
| 5 … `rows-2` | list rows (one line, or two)      |
| `rows-1`     | rule                              |
| `rows`       | keys left, "N shown" right        |

- `namew = max(8, cols - 21)`; each row is `namew + 20` cells:
  marker, dot, name, tier, right-aligned 10-cell status. A tool with no tier
  column uses `namew = cols - 16` (`namew + 15` cells), plus an optional
  7-cell right-aligned value column (`cols - 24`) from 76 columns.
- Keys shorten below 72 columns; the "N shown" counter only appears if at least
  26 cells remain after the key legend.
- Below 40×8: one yellow "Terminal too small — compact mode needs 40×8"
  line, padded with blanks to the viewport height. Same idea for the full
  layout below 64×16.

### Overlays

- Centered, at least 2 cells from every edge, `SB` surface, accent border,
  bold title, content clipped with `…` rather than overflowing.
- Help: drop blank separator lines when the terminal is short, then truncate
  with a final `…` row, so the box never crosses the last row.
- Settings: 3 rows (Accent, Colors, Layout) plus a dim hint row; active row gets
  a `▌` marker and bold label; values shown as `◀ value ▶`; width
  `max(30, longest line + 4)` clamped to `cols - 4`. A script may add rows below
  them (`SET_XLAB` / `SET_XVAL`): no `◀ ▶`, `Enter` opens an action screen and
  the hint row says so. Only the dispatcher does (`Notify`, the alert channels).
- Update available: the same centered box naming the current and new version
  and the update command. Drawn below Help/Settings and hidden while
  searching; where the caller shows it, it is modal (the first key dismisses
  it and does not also act). Only the dispatcher sets it today.

### Rules for width math

- Build colored and plain twins for anything measured, and keep them the exact
  same display width; `spread_to` relies on it.
- Clamp/scroll before formatting a range label.
- Never let a line exceed `cols`, and never address a row past `rows`.
- Pad rows with blanks up to `rows` before drawing.

---

## 5. Components

**Header** — wordmark gradient + dim version, then (when a newer release is
cached) the update badge `↑ vX.Y.Z` in the accent, built by `hdr_ver` and
dropped first when the line is too narrow; right-aligned context, led by the
tool's drawing number (`DWG AGT-001`, from `TUI_DWG` via `dwg_tag`: dim `DWG`,
accent number), then OS and shell. Second line (full layout only) is the tool's
one-line purpose and toolchain versions. Compact layout shows OS only. Each tool
picks a unique `XXX-nnn` drawing number: agents `AGT-001`, docker `DKR-002`, nginx
`NGX-003`, ssl `SSL-004`, ssh `SSH-005`, services `SVC-006`, ports
`PRT-007`, hosts `HST-008`, disk `DSK-009`, cron `CRN-010`, firewall
`FWL-011`, proc `PRC-012`, net `NET-013`, env `ENV-014`, git `GIT-015`,
backup `BAK-016`, db `DBS-017`, users `USR-018`, toolbox `TBX-000`.

**Tabs** — numbered like drawing sheets: `01 ALL n`, `02 FREE n`,
`03 PAID n`, `04 INSTALLED n`; 2-cell start margin, 1-space gaps; active uses
`TABBG`/`TABFG` bold, inactive shows the sheet number in accent and the label
dim. Counts are part of the label. Degrade in this order: full labels with
counts → abbreviated labels with counts (`INSTALLED` → `INST`) → numbered
labels alone → bare labels → (tools with more than four sheets) the active
tab keeps `NN LABEL` and the others show only their number (`01`, or one digit where even that is too
wide), so the row
never overflows. Clicking a tab switches the filter. A tool may also bind the
digit keys `1`…`n` to its sheets.

A tool whose list has no filter categories may show one always-active section
tab (for example `01 TOOLS n`) instead of filter tabs; it keeps the tab row, the
search takeover and the same pill styling.

**Rules and joints** — in the full layout the rule under the tabs carries `┬`
and the rule above the footer carries `┴` on the divider column, so the pane
divider reads as one continuous drawing line (`joint_rule_to`).

**List row** — tier dot (cyan free / violet paid), name, 10-cell status word.
Selected row: accent `▌`, `SB` surface, bold name. Status word is green when
installed, dim when not. Never truncate the status word; truncate names with
`…`.

**List columns** (sheet tools) — a sheet names its columns with the
`sheet_columns` hook: `COLH=(NAME STATE AUX [LABEL:MAX[:r|:n]]…)`. The first
three head the name, status and value columns; the rest are extra columns in
priority order, each at most `MAX` cells, left-aligned unless `:r`
(`:n` = shown but not sortable, for text such as a date in the system's own
format), and
`row_cols IDX` fills `ROWC` with their values (`ROWA` replaces the value
column's text). Rules:

- Headings are dim capitals inside the rule above the list (row 5), so they
  cost no row: `─── NAME ───── STATE ─── CPU  IMAGE ──┬──`. An empty list and
  the compact layout show none.
- With a value column on screen (pane ≥ 46 cells), status and value grow from
  10 and 7 cells to what the visible rows need, at most 16 each. Names keep
  their longest visible width, up to two fifths of the pane.
- Extra columns use the room that is left, two cells apart. The last one may
  be cut to no less than 10 cells; a column with no value in any row is
  skipped. Narrower panes and the compact layout keep the fixed columns.
- Widths only grow until the sheet or the pane width changes, so scrolling
  does not make columns jump.
- `row_cols` runs for the visible rows on every frame: format what the scan
  already holds, never fork, never start a scan.

**Sorting** (sheet tools with columns) — `=` sorts the list by the next
column, after the last one the tool's own order returns; `,` reverses; a click
on a heading does the same (first click sorts, second reverses, third
restores). The sorted heading carries `▲` / `▼` in accent. Rules:

- Rows stay under their group heading, ties keep the tool's order, empty
  values come last in both directions. The selection follows its
  item, also through a rescan (`list_sort` finds it by name).
- Values compare by what they mean: sizes, percentages, durations, counts and
  addresses as numbers, versions part by part, names and other text naturally
  and without case. The status column sorts by dot color first (red, yellow,
  blue, accent, green, dim), then by its text.
- `list_sort` runs in `build_list`, after the rows are complete and never in
  `render`; it may fork. Lists over 2,000 rows (`SORT_MAX`) keep their order.
- Optional hooks: `sort_child IDX` (true: the row stays below its parent),
  `sort_key COLUMN IDX` (sets `SKEY` where the cell's text does not order).
  `SORT_KEEP=" 1 "` names sheets whose order has a meaning, such as a tree.
- A tool's own `S` sort clears the column sort. The choice lasts for the
  session, per sheet.

**Detail panel** (full layout only) — caption `DETAIL A — <name>` (dim
`DETAIL A`, rule-colored dash, bold accent name) and a rule, both from
`det_head`; then description, `category`, `auth`,
`package`, `binary`, `state`, then a ready/install call to action using
`● ready · Enter to launch` or `○ install · Enter to get + open`. When the
details are taller than the pane, the rows between the caption and the call
to action **scroll** (sheet tools; `det_trim`): the caption and the call to
action (with its key hints) always stay visible, the caption's rule becomes
`──── ] scroll ▲ 4-12/31 ▼` (the arrow toward hidden rows muted, the other
dim; `] scroll` dropped when the pane is narrow or focused), and the divider
column shows a thumb `┃` (muted, accent while focused) beside the visible
window. A new selection or sheet starts at the top. Long lists (`det_list`)
show up to 40 items before `(+n more)`, since they can scroll. `dl_wrap
color text [max]` wraps to at most `max` lines when given (default
unlimited); words past the cap are counted and shown as `(+n more)` on the
last kept line, which bounds a pane whose height would otherwise jump
between selections. Group the
fields of a tall pane with `det_sub title` (dim title + rule) section lines.
The agents tool and the dispatcher keep the older rule: drop fields from the
middle.

**Detail focus** — the list owns the moving keys until the details are
focused: `]` or a click on a scrollable pane focuses them (`DETAIL A` turns
accent, the key legend becomes `↑↓ scroll details · PgUp PgDn page · g G top
/ end · Esc [ back to the list`); `↑`/`↓`, `j`/`k`, `PgUp`/`PgDn` (a window
less one row), `g`/`G`, `Home`/`End` then scroll the pane; `Esc`, `[`, `]` or
a click on the list return to the list. `Shift-↑`/`Shift-↓` scroll the
details whichever side has the focus, and the wheel scrolls the pane under
the pointer. A pane that fits never takes the focus (`]` says so in a toast);
one that stops scrolling (resize, rescan) hands it back on the next key. The
help overlay lists these keys under the moving keys of every sheet tool.

**Footer** — rule, key legend (`bold key` + dim action), then a status line:
left = legend or transient toast, right = the title block
`N shown · M installed │ SHEET 01/04` (`sheet_tag`: the active tab's number
over the tab count; a single-section tool is `SHEET 01/01`). Use dim for both,
accent for the sheet number. Shed the sheet tag first, then the counters,
rather than crowding the left.

**Toast** — transient single-line status in the footer, colored by severity
(green success, yellow progress/attention, red failure, muted neutral). It
replaces the legend and never overlaps counters; it stays until the next status
message replaces it, so it must always state something still true.

**Busy indicator** — slow work (anything that spawns `npm`, walks the disk with
`du`, or touches the network) never freezes the screen. It runs as a
background job (`bg_start`/`bg_poll`/`bg_stop` in `lib/tui.sh`) while the UI
stays live, and the footer status line shows a yellow spinner frame followed
by what is happening: `⠋ measuring disk usage…`. The frames are the braille
set `⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏`, one cell each, advanced by `spin_next` on each
input tick (`EV_TICK` seconds; whole seconds on bash 3.2). If a toast is set
while the job runs, the spinner prefixes the toast text instead of replacing
it. A job that knows how far along it is publishes `BUSY_PCT` instead of only
spinning: the tool sets it on each busy tick (0–100; `-1`, the default, means
unknown) with builtins only — counting finished captures is a file test and a
glob, never a fork — and the footer shows the bar after the label, with its
number: `⠋ running the checks… ████░░░░░░ 42 %`. The bar is accent-filled,
never level-colored (completion is not a level, however full it gets), always
next to the number, and capped below 100 % while the job still runs.
`sheet_loop` calls the optional `sheet_busy_tick` hook on each busy tick
before advancing the spinner, and the bar ships with an ASCII plain twin of
the same cell count (`####------`) because `spread_to` measures width on the
plain string. A tool that cannot count keeps the plain spinner. In compact layout the indicator takes the key legend's place on the last
row. A value that is still being computed shows `…`, right-aligned in its
field, never a stale number or `-`. Keys keep working while the job runs; an
action that needs the pending data says so in a yellow toast instead of
blocking. A tick while the job runs rewrites only that status line (one
cursor-addressed write, `sheet_spin_draw` in `lib/tui.sh`, `agents_spin_draw`
in the agents tool) and skips the full frame, so the frame above it does not
redraw while the job runs.

**Cancelling a job** — a job runs in its own process group, so `bg_stop` ends
everything it started, not only the wrapper. `Esc` on the bare list (nothing
marked, no kept search, no overlay) calls `job_cancel`: a scan stops at once; a quick action
(`JOB=act`) may be half done, so the first `Esc` says so and a second one
within 5 s stops it. The cancelled job reaches `job_collect` as died
(`bg_poll` 2), so the tool resets its state there as for any failure; a
collect branch must therefore not start the same job again. Nor may it leave
old rows under a new name: when the selection changed before the job, clear the
rows (`git`) or go back to what is loaded (`db`), since actions run against the
selection. Once a job has run
for 10 s the status line adds ` · 12s · Esc cancels` when it fits. There is no
automatic time limit: a slow pull or build is legitimate.

**Keys faster than frames** — after an event that only moves, scrolls or types
a query (`ev_moves`), the frame is skipped while more input waits, for at most
0.1 s (`draw_due`), and a finished job waits to be applied. Any other event
first gets the skipped frame (`ev_settle`), because clicks and actions rely on
the geometry `render` computes. Bash 3.2 draws every frame.

**Determinate progress (prog protocol)** — a job whose units can be counted
exposes them through a progress file in `$TMPDIR`: the parent calls
`prog_begin [TOTAL]` before `bg_start` (an empty total defers; the job
sets the real total with `prog_total N`), workers call `prog_step` as
each unit finishes (append a `.` line to the file; builtin only, no fork),
and the busy tick calls `prog_poll`, which turns the file into a
monotonic `BUSY_PCT` (capped at 99 while the job runs). `prog_total N`
sets/adjusts the total (last `T N` line wins). `prog_end` drops the
file; the parent calls it at the top of `job_collect` (after
capturing `j=$JOB`), and a foreground `start_scan` path calls it
after `$(scan_job)`. A job that cannot count never calls these and
keeps the plain spinner.

**Live refresh** — a sheet whose data changes on its own (sockets,
processes) may refresh itself: the tool sets `IDLE_EVERY=1` and an
optional `sheet_idle` hook, and `sheet_loop` calls it about once a second
while idle. The rescan is the same background job with the short label
`live` (`⠋ live` in the status line), the selection stays on the same item
(by identity, not by row number), and the header says how often
(`auto 5s`, or `off`). The interval is cycled with `A` (off / 2 / 5 /
10 s). Live refresh never contacts another host on its own: network probes
run only when the user asks. Tools without it leave `IDLE_EVERY=0` and keep
the plain idle read. The footer's mouse hint is only appended when it fits
next to the legend.

**Group headings** — a sheet whose rows are of several kinds (the db
tool's OBJECTS: indexes, functions, procedures, …) groups them under one
heading row per kind, in a fixed order: `  INDEXES 3 ────────`, the label
in bold accent, the count dim, a rule to the pane edge. `build_list` calls
`add_head LABEL`, adds the group's rows, then `add_head_end`, which writes
the count or drops the heading when the search left the group empty. A
heading has code `h` and index -1: it is never selected (`sel_skip` steps
over it, a click on it does nothing, `sel_gi` refuses it), the first row of
a group scrolls its heading into view (`sel_view`), and counters count
items, not headings (`NHEAD`: "10 shown", the `1-3 / 10` range). A filter
that shows one kind shows no heading. Tools without groups are unchanged.

**Meter** — a usage bar for "how full" values (a disk, a quota):
`meter_to var width pct [code]` in `lib/tui.sh` draws `width` cells of `█`
for the used part and `░` for the rest, colored by level: mint below 75 %,
amber from 75 %, coral from 90 %, the rest dim. A fourth argument (`g`, `y`,
`r`, `d`) overrides that level with an explicit state color, for a caller
whose own thresholds decide what is green (the health tool's checks). The
glyphs are single-cell but
multi-byte, so a meter is never passed through a `printf` field width; it is
built cell by cell and placed after a padded label (`det_field`-style rows
add it as the value). It always comes with the number next to it
(`████░░░░ 52 %`); color alone never carries the value.

**Sparkline** — a short history of one number (CPU %, latency):
`spark_to var width "v1 v2 …" [max] [code]` in `lib/tui.sh` draws the newest
`width` values (integers, oldest first) as `▁▂▃▄▅▆▇█`, scaled to `max` (or,
without it, to the largest value shown; all-zero draws `▁`). Missing history
on the left is dim `·`, and so is a `-` among the values: nothing was measured
then, which is not the same as 0. With a `max` (a percentage) the line takes the level
color of its newest value like the Meter (mint, amber from 75 %, coral from
90 %); without one it is mint. Same width rule as the Meter: single-cell but
multi-byte glyphs, built cell by cell, never through a `printf` field width,
and always next to the current number (`▂▃▅▇ 71 %`).

**Threshold ruler** — where a value sits between two limits (failed services,
days left on a certificate, hours since a backup):
`ruler_to var width value warn crit max [code]` in `lib/tui.sh` draws
`width` cells of a dim `─` baseline, an amber `┼` at the warn limit, a coral
`┼` at the crit limit, and the current value as a `●` in its state color
(`g` mint, `y` amber, `r` coral, `d` dim). A limit of `-` is left out, an
empty `value` draws the limits alone (a static scale), and a value outside
the scale is clamped to an end; the exact number always sits beside the line
(`──┼──●── 82 %`). Same width rules as the Meter: single-cell but multi-byte
glyphs, built cell by cell, never through a `printf` field width, capped at
24 cells and falling back to a plain `det_field` row below 4 cells.

Detail rows for the three: `det_meter_row label pct text [code]`,
`det_ruler_row label value warn crit max text [code]` and `det_spark_row
label histvar value max [code]` (`lib/tui.sh`) put the bar, ruler or line after the
padded label and the number after it, capped at 20 / 24 / 24 cells and falling
back to a plain `det_field` row when the pane is too narrow (< 4 cells
for the graphic). `det_long label text [rows]` wraps a long value (a
command line) over up to `rows` rows (default 3), the last row clipped.

**Bar chart** — several values on one scale (the largest folders, images or
caches; CPU per process): `det_bars max "name|value|text[|code]"…` in
`lib/tui.sh`, one row per item: the name in muted (clipped to a third of the
pane, at most 18 cells), the bar (`█` plus an eighth glyph `▏▎▍▌▋▊▉`, at
most 24 cells, padded so the texts align), then the text in ice. `max` 0
scales to the largest value; a value above 0 always shows a sliver. Bars are
sky; a code (below) overrides one bar — the selected item is accent, so the
chart shows where it stands among the others. A tool ranking a long list
caches the ranking per data set (disk's `top_n`), never per frame.

**Proportion bar** — the parts of one whole (used/free, container states,
docker disk usage): `det_stack label "name|value|code[|text]"…` draws one
row of `█` cells (at most 32) split by share, each part in its code's color,
then a legend `● name text` wrapped under it (text defaults to the share in
%); a part of 0 has no cell and no legend entry, and an all-zero whole is a
plain `-` row.

**History strip** — pass/fail over time (backup runs, checks, jobs):
`det_strip label codes [text] [nopad]` draws one colored `▌` per run, oldest first
(the newest that fit, at most 30), missing history as dim `·`.

Codes for the three (`code_color` → `CC`): `g` mint, `y` amber, `r` coral,
`c` sky, `a` accent, `d` dim, anything else muted. Same width rules as the
Meter: single-cell multi-byte glyphs built cell by cell, never through a
`printf` field width, and a number next to every bar. A bar chart or strip
too narrow for 4 cells falls back to plain `det_field` rows.

**Search** — activated with `/`; while active the prompt owns the whole tab
row: `  / query▏`. Typing filters live; `Enter` keeps the filter, `Esc` clears
it, also later on the bare list (`search_drop`). If the query is too long, keep its tail and prefix `…`; the cursor is
always visible. Zero results: empty state with the quoted query and an
instruction to press `Esc`.

**Sheet tools** — a tool with several numbered sheets, a list and a detail
pane (docker, nginx, ssl, ssh, services) does not draw its own frame: the sheet layer in
`lib/tui.sh` (`sheet_render`, `sheet_render_compact`, `sheet_tabs`,
`sheet_row`, `sheet_keys_fit`, `sheet_status`, `sheet_mouse`, `sheet_ev`,
`sheet_loop`) draws everything in this section from the tool's data and a
few hooks (`build_list` via `add_row`, `build_details`, `prim_label`,
`sheet_keys`, `sheet_legend`, `sheet_counts`, `header_right2`, `empty_msg`,
`draw_help`, `activate`, `handle_ev`, `job_collect`, `on_return`). Detail
panes are built with `det_head`, `det_field`, `det_state`, `det_list`,
`dl_wrap` (`det_sub` section lines and the graphs above), then `cta_mark`,
`dl_cta`, `dl_keys` and finally `det_trim`, which turns the middle into the
scroll window so the caption and action hints always show. An
action that asks, prints or runs something opens an **action screen** (below),
quick state changes through `quick` (spinner, then a `✔`/`✖` toast). The hook
contract is documented at the top of that section of `lib/tui.sh`; a new
multi-sheet tool starts from it, not from a copy of another tool.

**Inspect sub-view** — a tool may open a full-screen, scrollable read-only
view of one object's complete record (the docker tool's `I` screen: state,
config, environment with values, labels, mounts, networks, limits). It
reuses the sheet frame (header, tabs, rules, footer) and replaces the
list/pane content with section lines under its own scroll offset
(`↑`/`↓` and `j`/`k` move one line, `PgUp`/`PgDn` a page, `g`/`G` first/last,
the wheel scrolls); `Esc`/`q`/`b` return to the list, `Q`/`Ctrl-C` quit
everything (hosted semantics), and a tool key may leave to the raw form
(plain output, e.g. `docker inspect` JSON). Compact layout shows the same
lines single-column; the too-small notice is inherited. Lines are outside
text (values can be secrets or hostile), so each one passes `ctl_clean`
before it is drawn, and a secret value appears only in this view (and in
the raw form), never in the detail pane or a plain table — a count stands
in there.

**Action screen** — `term_open TITLE` … `term_close [toast] [color]`. No action
ever drops to the shell's screen. Row 1 is `<title>  › <action>`, row 2 a rule;
the body below is a terminal scroll region where the tool's text (`printf`) and
its commands' output scroll; the last four rows are the **dock**: a rule, a
bold label, the input or result, and a dim key line. Inside it:

- **Input** — `ask VAR PROMPT [default]`: `› text▏` in the dock. The default is
  a dim placeholder (`Enter` keeps it, `Tab` edits it); `Esc` clears, and leaves
  an empty field empty. A prompt ending in `[y/N]` or `[Y/n]` becomes a dialog.
  `Esc` there means No, so word the question so that No is the safe answer.
  `ask_secret` shows `•` only and never prints the value.
- **Dialog** — `confirm_yes PROMPT`: `› Yes    No`, No selected. `←`/`→`, `Tab`,
  `y`/`n` or a click choose; only `Enter` (or a second click) confirms; `Esc` is
  No. The full question also stands in the body, where it can wrap.
- **Form** — `form_new`, `form_add VAR LABEL KIND [default] [hint] [choices]`
  (`text`, `secret`, `yn`, `pick`), `form_run BUTTON [check] [live]`: three or
  more questions belong on one page, not in a row of prompts. The live hook
  hides fields that do not apply (`form_off`) and fills `FORM_NOTES` (a
  preview; `form_note TEXT` adds a wrapped line). The form draws over the page,
  so explain with notes, not with text printed before it; the check names the field to fix (`form_bad`). `Esc` cancels.
- **File picker** — `pick_file VAR [dir] [glob]`: never a bare path prompt.
- **Output** — `run_shown CMD…` prints the command, then its output live. What
  it captured can be scrolled from the result (`↑`). Programs that ask on the
  terminal themselves keep it as their output (`act_direct` in `lib/tui.sh`).
- **Viewer** — `page CMD…`: long text, scrolled both ways, `/` `n` `N` search,
  `q` back; a short answer is just printed. `PAGE_END=1` opens at the end.
  The search term stands out; a tool that shows logs sets `VW_SEV=1` once, and
  lines with an error are coral, with a warning amber. Control sequences other than colors are made harmless. No `less`.
- **Nothing is cut off, nothing is loaded whole** — a log, a table or a file
  opens through `page_file FILE [end]`, `page_journal journalctl …` or
  `page_blocks FN [end]`: the viewer reads a block at a time when the view
  reaches an edge and drops blocks far from it. `g` / `G` go to the real start
  and end, `/` searches on past the loaded part (`Esc` stops it). The footer says
  where the view is and `more below` or `end`. Logs open at the newest line and
  set `PB_FOLLOW`, so `f` follows live and `Ctrl-C` comes back. A source can add
  keys (`PB_KEYFN`, named in the dock by `PB_HINT`).
- **Lists with a row cap** say `+ more` in the footer, and `+` reads further.
- **List before a question** — pipe it through `act_list`: one that does not
  fit opens in the viewer first, so nothing is confirmed unseen.
- **Whole-terminal programs** — shells, editors, `docker exec -it`: `run_tty
CMD…`, the only exception. It shows the hand-off header, holds the screen when
  the program failed (its message must be readable), then restores the page.

**Help overlay** — `?`; the complete key map plus mouse hints; one action per
line with aligned descriptions; closes with `?` or `Esc`.

**Settings overlay** — `s`; same box language; see §6.

---

## 6. Interaction conventions

| Key                                 | Action                                                                                                                             |
| ----------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------- |
| `↑`/`↓`, `j`/`k`                    | move                                                                                                                               |
| `PgUp`/`PgDn`                       | move one page (8 rows)                                                                                                             |
| `Home`/`g`, `End`/`G`               | first / last                                                                                                                       |
| `←`/`→`, `Tab`/`Shift-Tab`, `h`/`l` | cycle filters                                                                                                                      |
| `<`/`>`, `Shift-←`/`Shift-→`        | sheet tools: scroll long names in the list sideways                                                                                |
| `]` / `[`, `Shift-↑`/`Shift-↓`      | sheet tools: focus the detail pane (then `↑`/`↓`, `PgUp`/`PgDn`, `g`/`G` scroll it) / back to the list; scroll it from either side |
| `Enter`, `o`                        | activate (open; install first if needed)                                                                                           |
| `i`                                 | install                                                                                                                            |
| `u`                                 | uninstall (confirmed) — the dispatcher uses it for its own launcher command                                                        |
| `L`                                 | dispatcher: the action log (the last commands it and the tools ran)                                                                |
| `R`                                 | dispatcher: runbooks (lists of steps, walked one by one)                                                                           |
| `f`                                 | dispatcher: find a text in the lists of every tool; `Enter` opens the tool with that search                                        |
| `c`                                 | clear cache (confirmed)                                                                                                            |
| `r`                                 | refresh state                                                                                                                      |
| `=` / `,`                           | sheet tools: sort by the next column / reverse (or click a heading; §5 "Sorting")                                                  |
| `/`                                 | search                                                                                                                             |
| `s`                                 | settings                                                                                                                           |
| `?`                                 | help                                                                                                                               |
| `Ctrl-T`                            | select text mode: the mouse belongs to the terminal until `Esc` (below)                                                            |
| `q`, `Q`, `Ctrl-C`                  | quit and restore the terminal (standalone)                                                                                         |
| `q`, `b`                            | hosted by the toolbox: back to the toolbox's tool list                                                                             |
| `Q`, `Ctrl-C`                       | hosted by the toolbox: quit the tool and the toolbox                                                                               |

- **One key per task.** The same kind of task has the same key in every tool:

  | Key          | Task                                                            |
  | ------------ | --------------------------------------------------------------- |
  | `i` / `d`    | new, add / remove, delete, uninstall (agents also keeps `u`)    |
  | `e` / `E`    | edit the item / the whole file (docker, db: `e` is the shell)   |
  | `n` / `C`    | rename / duplicate (git: `C` commit)                            |
  | `t`          | on/off, start/stop, pause                                       |
  | `v` / `L`    | view / logs, follow (git: the log graph)                        |
  | `R`          | run, restart, or do it for all                                  |
  | `T`          | test                                                            |
  | `c`          | clean, prune, clear                                             |
  | `U`          | restore a backup                                                |
  | `y`          | copy to the clipboard (disk: `y` copies the file, `Y` its path) |
  | `K`          | kill, end                                                       |
  | `F`          | flush the DNS cache                                             |
  | `P`          | set a password or passphrase                                    |
  | `A`          | automatic on/off (renew, refresh, start at boot)                |
  | `I`          | import, adopt                                                   |
  | `S`          | rescan as root, or switch the scope                             |
  | `p`          | show the hidden kind of rows                                    |
  | `O`          | open the related record or tool                                 |
  | `Space`, `a` | mark, mark all                                                  |

  A new tool starts from this table. A letter whose task a tool does not have
  may carry a tool-specific one there (git's `F` fetch, wsl's `K` shut down).
  A tool never binds a key of the shared table above, `b` included: `sheet_ev`
  takes it first and the tool never sees it. `./check-keys.sh` fails on that
  and on a key bound twice.

- **Tool-specific keys** extend the table without reusing its letters for
  something else. The docker tool keeps `i` = new (run / pull / create),
  `u` unused, `c` = prune (its "clear cache"), `r` = refresh, and adds `t`
  start/stop, `R` restart, `p` pause/resume (compose: pull), `K` kill, `d`
  remove (compose: down), `e` shell, `L` logs, `x` clear logs, `v` inspect,
  `H` image history, `S` live stats, `X` switch context, `y` copy files in or
  out, `E` limits and restart policy (not "the whole file"), `n` rename or tag, `C`
  commit, `w` shell as another user, `m` networks of a container (compose and
  swarm: one service), `W` events, `P` push, `B` back up or save, `U` restore,
  load or roll back, `T` scan an image, `f` browse a volume or the compose
  files and `e` on compose edit them, `1`–`6` sheets (`7` in a swarm).
  The nginx tool keeps `t` = on/off (site enable/disable, service
  start/stop), `e` edit, `v` view, `L` follow logs, `x` empty a log, `i` new
  site, `d` remove a site, and adds `I` import an existing config file (the
  capital of `i`, like `R`/`T`), `C` copy a site (`c` stays "clear"), `n`
  rename, `R` test + reload and `T` config test (capital: `t` and `r` are
  taken), `A` attach a certificate (HTTPS), `P` ask (probe) a site, `D`
  differences to the last backup, `U` restore a backup, `S` settings, `M`
  maintenance, `V` requests, `c` empty a cache, `t` on an upstream server takes
  it out, `1`–`5` sheets. An
  enabled site with a finding has the amber dot, one whose certificate is
  missing or runs out the coral one. A site row whose symlinked file is gone uses the
  coral dot (`broken`), the same token as a failed state.
  The ssl tool keeps `i` new, `d` remove (delete a certificate / forget an
  API key), and adds `R` renew, `E` change domains (capital: `e` is per-tool),
  `I` install + reload hook, `A` auto-renew on/off, `T` dry run / test the
  API key, `X` revoke, `L` renewal history, `v` inspect the row and `V`
  inspect any file or server, `C` a request (CSR) and `F` another file format,
  `1`–`5` sheets. On its inventory `i` adds a folder to search, `d` takes one
  off and `I` installs a signed certificate. On the ca sheet `i` new, `X`
  revoke and `R` write the revocation list.
  The ssh tool keeps `i` new (host / key / host key / tunnel), `e` edit (a
  host block; a key's comment), `d` remove, `v` view, `c` clear (the agent),
  `n` rename and `C` duplicate (as in nginx), and adds `T` test a login, `R`
  test every host, `K` copy a key to the host, `P` passphrase, `x` fix
  permissions, `a` start the agent / add all keys, `A` agent autostart,
  `H` hash `known_hosts`, `y` copy to the clipboard ("yank"), `Space`/`a` marks (hosts), `X`
  run a command, `F` facts, `f` files, `t` tags, `V` audit, `S` sign and `R`
  replace (keys) and `A` start by itself (tunnels), `1`–`5` sheets.
  The services tool keeps `t` = start/stop (as docker and nginx), `R`
  restart, `L` follow logs, `v` view the unit, `e` edit (an override, never
  the vendor file), `i` new from a template, `d` remove (own units only),
  `c` clear (the failed state), `D` dependencies and `T` test (verify the
  unit file), and adds `A` start at boot on/off (`b` is "back"), `M` mask, `E` edit the
  full unit and `S` system/user scope (`u` stays "uninstall"), `m` limits,
  `V` environment, `H` restart history, `X` hardening, `f` the log by boot, time
  or priority, `W` must run, `F` recovery actions (Windows), `1`–`5` sheets.
  Boot times use the state dots by threshold: mint under 5 s,
  amber under 30 s, coral slower.
  The ports tool keeps `K` kill (as docker), `t` stop (the owner, through
  its unit / container / service — the same "on/off" key), `v` view (the
  process), `i` add and `d` remove (a watched port), `R` the capital "do it
  for all" (probe every watched port), `S` scope-like switch (the scan as
  root, as services' system/user) and `A` auto (as ssl's auto-renew: here
  auto-refresh), and adds `f` find a free port, `p` hide loopback, `w` one row per
  remote address, `x` deny that address (opens firewall), `M` traffic, `C`
  capture, `B` save the baseline and `N` the scheduled check, `1`–`4` sheets. Listener dots: mint listening, amber `exposed` (a
  usually-local service on every interface), coral for services that must
  never be public (Docker API 2375, telnet, memcached); connections: amber
  for close-wait and half-open states.
  The hosts tool keeps `i` add, `e` edit (`E` the whole file, the capital
  "bigger" variant), `t` on/off (an entry or a whole group), `d` remove,
  `v` view (or the diff against a profile / backup), `U` restore a backup, `n` rename (a group),
  `p` save (a profile, as in "snapshot"), `I` import (as nginx's), `T`
  test (resolve the name), `F` flush (the DNS cache), `R` check all entries
  (on GROUPS: download the group's list again), `A` the scheduled refresh and
  `C` copy a group to other machines, and adds `m` move
  to a group, `x` split a line and `f` fold / unfold a big group, `1`–`4`
  sheets. `g`, `l` and `b` keep their shared meanings (first row,
  navigation, back to the toolbox), which is why "group" is `m`; `Enter`
  on a backup's row restores it too. Entry dots: mint on, dim off,
  amber duplicate or invalid name, coral conflict (the same name pointing
  at two addresses) and problem lines; a big group or a long same-address
  run folds into one `[+] name` row (ASCII, so it pads like any name).
  The disk tool keeps `d` delete (trash first; on DUPES "keep one copy"),
  `c` clean (a cache, with its own tool), `v` view, `x` exclude (`X` shows
  excluded rows), `p` show every filesystem, `S` the size threshold, `R`
  measure / search again, `O` open in the file manager (volumes: storage; HELD:
  services or proc), `f` filter large files, `I` folders with the most entries,
  `H` checksum, `W` owner, `D` compare two folders, `1`–`7` sheets. On RULES
  `i` `e` `d` as elsewhere, `c` clean now and `t` the schedule.
  Its FILES sheet (a file manager) keeps `i` new, `n` rename, `e` edit,
  `C` duplicate (as nginx and ssh) and `y` copy ("yank", as ssh), and adds `m`
  move (cut), `P` paste, `A` permissions, `z` / `Z` pack / unpack, `.`
  hidden entries, `Y` copy the path; `Space` / `a` / `Esc` mark. `B`
  bookmarks a folder. File dots: folders mint, files dim, executables amber;
  a cut entry shows `cut` in the narrow column until it is pasted.
  `o` stays the Enter alias and `u` "uninstall", so "go to a path" is `J`
  (jump) and "up one folder" is `Backspace` (or `Enter` on the `..` row).
  Dots: volumes mint / amber from 85 % / coral from 95 %; explore folders
  mint, files dim, amber when part of a folder could not be read; caches
  and files amber from 1 GB. Volumes and shares use the Meter (§5).
  The cron tool keeps `i` new, `e` edit (Enter on a crontab job), `t`
  pause/resume (a crontab job keeps its text behind a `#~ ` marker; a
  run-parts script its execute bit; a timer or task on/off), `d` remove,
  `v` view, `L` log, `C` duplicate, `p` show Windows system tasks, and adds
  `E` edit the whole crontab, `R` run now, `N` the next-run calculator and
  `U` restore a backup, `H` record a job's runs (a form: also one at a time, time
  limit, output, ping), `V` a setting line, `W` busy hours, `m` turn a job into a
  timer, `S` another user's crontab, `1`–`4` sheets. `c` stays "clean" (unused here) and
  `u` "uninstall", hence `U`. The list's status column is the next run in
  the shortest form that is still exact: `14:05` today, `Thu 03:17` this
  week, `31 Dec` later, else `paused` / `invalid` / `at boot`; the narrow
  column is the interval (`15m`, `1d`, `1w`, `1mo`, `boot`). Dots: mint
  active, amber "check" (a warning about the job), dim paused, coral broken
  (invalid line, missing program, failed timer); Task Scheduler amber when
  the last run failed.
  The firewall tool keeps `i` add (a rule; a preset on the presets sheet),
  `e` edit, `d` delete, `t` on/off (a rule on Windows, an app's allow/block
  on macOS, the firewall itself on the status sheet), `v` view, `L` follow
  the log, `p` show every rule, `S` rescan as root, `X` switch backend
  (as docker's context), `U` restore (as cron; `v` on a backup compares it),
  and adds `B` back up, `E` the rules as a script and `K` / `J`
  move a rule up / down (as env's PATH entries). `c`
  stays "clean" (unused here). Status rows put the value in the name column
  and a one-word state on the right (`on`, `deny`, `armed`, `saved`, …);
  rule rows show the port/protocol (and `← source`, `# comment`) with the
  action as the state and the direction as the narrow column. Dots: status
  mint ok / amber attention / coral risk (firewall off, incoming allow, SSH
  blocked); rules mint allow, coral deny/reject, dim off or non-terminal;
  exposure mint open by a rule, dim blocked or loopback-only, amber
  unfiltered or "idle" (allowed, nothing listens), coral exposed (a
  usually-local service reachable with no rule); presets mint applied,
  amber partly. The keep prompt of a risky change shows its countdown in
  the prompt itself (`Keep it? [y/N] (undo in 60s)`).
  The users tool keeps `i` new (user / group / key / sudo rule), `e` edit,
  `d` delete, `n` rename, `v` view, `t` on/off (lock/unlock a user, a key
  on/off), `L` follow (the auth log) and `S` rescan as root (as in ports and
  firewall), and adds `A` sudo/admin grant/revoke (`S` was taken), `K` add an
  SSH key to the selected user, `P` set the password, `W` must change it,
  `E` account expiry, `T` check sudoers, `p` system accounts, `c` clear failed
  logins, `X` offboard, `I` import, `M` measure the homes, `V` password policy,
  `H` sudo use, `w` whose address, and `K` end / `m` message on sessions,
  `1`–`7` sheets.
  The proc tool keeps `K` kill (as docker and ports: TERM, then KILL after a
  second yes), `t` on/off (pause / resume: STOP / CONT), `T` the capital
  "all of it" (kill the whole tree), `v` view, `S` sort cycle (`s` stays
  settings), `A` auto-refresh (as ports), `p` show the hidden kind (kernel
  threads), `Space`/`a`/`Esc` marks on top and apps, and adds `x` any
  signal, `N` nice / priority, `f` follow a subtree and `m` only mine,
  `C` CPUs, `I` I/O priority, `H` threads and `D` trace, `1`–`7` sheets. On the
  rules sheet `i`/`e`/`d`/`E` work as for net's checks and `t` is the schedule;
  on crashes `d` removes a dump and `c` the old ones. On the tree sheet `Space` folds a subtree (`[+n]` after
  the name) and `a` unfolds all. Tree lines are ASCII (`|- `, `` `- ``,
  `|  `) because they pass through the padded name field. Process dots:
  mint active, amber heavy (≥ 25 % of a core) or stopped, coral hot
  (≥ 80 %) or zombie, dim idle; the detail pane's CPU row is a Sparkline
  (max 100 = one core).
  The net tool keeps `i` new (lookup / check / trace), `e` edit (also an interface, Linux), `d`
  remove, `c` clear (lookups, a check's history), `t` on/off (pause a
  check, stop a trace), `v` raw output, `r` refresh, and adds `E` edit
  watch.conf, `R` run all checks / probe every hop, `m` compare resolvers,
  `A` auto-check interval, `p` ping, `T` trace, `w` whois, `W` watch the
  selection, `y` copy, `F` flush the DNS cache (as hosts), `P` public IP, on
  checks `m` mute and `S` schedule, `t` live rates, `C` capture, `M` path MTU,
  `x` port scan, `B` throughput, `1`–`6` sheets. Its check and hop histories use the Sparkline (§5); the Wi-Fi
  signal uses the Meter showing what is missing (100 − signal %), next to
  the number.
  The env tool keeps `i` install / add, `d` remove (uninstall a version,
  remove a PATH entry or variable), `e` edit, `v` view, `r` refresh, and adds
  `p` pin a version for a project, `K` / `J` move a PATH entry up / down
  (capitals: `k`/`j` are movement), `x` fix (dedupe PATH, the selected doctor
  issue), `E` edit the profile, `S` this account / whole system (as services), `P`
  proxy, `R` ask the registries for newer packages, `m` compare, `U` restore a
  backup, `1`–`6` sheets. Secret-looking variable
  values (KEY, TOKEN, SECRET, PASS, AUTH, CREDENTIAL, PRIVATE) are masked in
  the detail pane and `--list`; `v` shows them on request.
  The git tool (Repos) keeps `t` = on/off (stage/unstage a file; a
  stash: apply/pop), `d` remove (discard a file, delete a branch, drop a
  stash, delete a tag, delete a remote), `v` view (status + log, a diff, a branch log, a
  stash, a tag, a commit, remotes with credentials masked), `L` log
  (the whole graph), `e` edit (VS Code or `$EDITOR`; a file), `i` add (a
  folder, or clone a URL), `E` the "bigger" edit (`roots.conf`), `S` sort
  (as proc), `c` clean (untracked files, typed; on 03 prune gone branches),
  `n` rename (a branch on 03, a remote on 07), and adds `F` fetch (07: one remote),
  `P` pull, `p` push (the current branch, marks included; a tag on 05;
  on 07 to the selected remote), `T` push all
  tags, `i` new (a tag on 05, a branch on 03, a stash on 04, a remote on 07),
  `C` commit (staged files, on 02), `A` amend (typed `amend`, never
  a pushed HEAD), `H` file history / `B` blame (02), `f` search history
  (06), `D` delete remote ref (typed name), `w` switch branch (local or
  remote-tracking), `M` merge, `R` rebase (typed name; never a pushed
  branch), `y`/`Y` cherry-pick/revert,
  `X` abort operation, `W` worktrees menu, `m` update submodules,
  `K` housekeeping menu, `1`–`8` sheets; on 08 REPORT `Enter` measures the
  history or asks about the pull request. `Space`/`a` marks work on 01 only; `F`/`P` act on the
  marks. Repo dots: mint clean and in sync, amber attention (dirty,
  ahead/behind, detached, gone or missing upstream, no remote), coral
  blocked (conflict, rebase/merge in progress, unsafe owner, unreadable),
  dim not probed yet or empty. The narrow column is the sync with the
  upstream: `=`, `+2`, `-1`, `+2/-1`, `gone`. Changes: mint staged, amber
  changed/new, coral conflict; branches: mint current/synced, amber
  ahead/local/gone, dim merged/behind; the narrow column is the age.
  Tags: mint at HEAD, cyan annotated, dim lightweight. Remotes: mint
  origin, dim others; the narrow column is the tracking-branch count.
  The backup tool keeps `i` new job, `e` edit (`E` jobs.conf in the editor),
  `C` duplicate, `d` delete (job or snapshot), `t` schedule on/off, `v`
  view, `L` log, `r` refresh, and adds `R` run in the open terminal (Enter
  runs in the background), `V` verify, `U` restore (`u` stays "uninstall")
  and `c` apply retention (its "clean"), `W` copies per source (3-2-1), `H`
  point-in-time readiness, `1`–`3` sheets.
  Snapshot rows use the verify state for their dot: mint verified, coral
  damaged, dim unchecked; job rows: mint ok, amber running or warnings, coral
  failed or a bad line, dim never run.
  The db tool keeps `i` new (connection / database / user), `d` remove
  (connection / drop with the typed name / delete a key), `e` the engine
  shell (as docker's `e` shell), `v` view, `t` lock/unlock a user, `r`
  refresh, and adds `D` dump and `U` restore (cron's `U` = restore too), `x`
  maintenance (vacuum / analyze / optimize), `K` cancel a query (twice: end
  the session — docker's `K` kill), `P` set a password, `A` a session-only
  password, `T` test the servers, `X` explain a query, `a` advice and facts
  about what the sheet shows, `C` copy to another server, `E` rights (on USERS),
  a Redis setting or one value of a row, `A` on a saved query makes it a check,
  `1`–`7` sheets, `S` the schema filter
  (other tools' `S` is also a scope switch: sudo scan, user scope), `f` the
  object-kind filter (disk's `f` folds) and `c` an exact row count in the
  background (it cleans nothing here). `Enter` drills down servers →
  databases (schemas are indented rows under the current database) → tables
  → rows. Session rows: mint active, amber over 1 min (or waiting on a lock
  / idle in a transaction), coral over 10 min, dim idle. Object rows: mint,
  amber for an index never scanned, coral for an invalid one, dim disabled.
  The row browser is a loop in the open terminal that ends on its own `q`,
  so it sets `TERM_NOWAIT=1` and `term_close` skips the "Press Enter" step
  once; its pages go through `page` (§5 "Action screen").
  The health tool adds `M` a maintenance window, `B` the runbook of a check
  and `O` the tool that knows more.
  The agents tool has `R` look for newer versions (asks npm) and `U` update the
  marked or all outdated agents, with `Space`/`a` marks; the wsl tool `A` for the
  scheduled export of a distro.
  The runners tool keeps `i` new (a runner: download, register, service),
  `I` adopt an existing folder (nginx's `I` import), `t` start/stop, `R`
  restart, `L` follow logs, `v` view, `e` edit (the runner's `.env`), `c`
  clean (the work folder), `d` remove (unregister a runner; delete a
  registration on the github sheet), and adds `S` service install / remove
  (services' `S` is a scope switch; here it switches how the runner is
  started) `E` labels (ssl's `E`: change what is registered), `m` move to a
  runner group and `T` verify (gitlab), `Space`/`a` marks on github. `1`–`6`
  sheets. Runner dots: mint running, amber busy or not set up, dim stopped,
  coral failed or broken; registrations: mint online, amber busy, dim
  offline, coral for a scope that could not be read; jobs: mint succeeded,
  amber running / canceled, coral failed.
- **Marks (multi-select).** `Space` marks the selected row and moves down,
  `a` marks every shown row (or clears when all are marked), `Esc` on the
  bare list drops the marks. A marked row shows an accent `✔` in the cell
  between the selection bar and the dot (that cell is a space otherwise, so
  nothing shifts). The status line reads `✔ N marked · Space toggle  a
all/none  d remove all`; in compact layout the counter becomes
  `✔ N marked`. Bulk actions confirm once, list every item, and clear the
  marks. Capitals are used where the lowercase
  letter is taken (`r` refresh / `R` restart, `l` right / `L` logs, `s`
  settings / `S` stats, `k` up / `K` kill). Destructive keys always confirm
  with the dialog of an action screen (§5).
- **Hosted tools.** The toolbox TUI starts a tool with `TOOLBOX_HOST=1`
  (`HOSTED=1` in `lib/tui.sh`). The tool leaves through `host_exit back|quit`,
  which sets `EXIT_RC` to `HOST_RC_BACK` (200) or `HOST_RC_QUIT` (201); `main`
  ends with `exit "$EXIT_RC"` and skips its goodbye line when hosted. The
  toolbox returns straight to its list on 200 (no "Press Enter" step, toast
  `back from <tool>`) and quits on 201; any other code keeps the Enter step so
  the tool's output stays readable. The footer shows the leave keys from
  `host_keys` (`q back  Q quit` hosted, `q quit` standalone), and the help
  overlay lists them.
- **Jumps between tools.** `O` opens the tool that knows more about the selected
  row, as a hosted child: ports → docker (a container's port) or firewall, proc
  → docker (a process in a container), docker and services → logs, nginx → ssl
  (a site with a certificate), services → apps (pm2, supervisord), mail → dns,
  cloud → dns, ssh or firewall. The detail pane shows `O open <tool>` only when
  there is one; elsewhere the key says what it is for. `q` comes back with a
  rescan and the toast `back from <tool>`, `Q` quits everything. The target
  opens on the row when the tool names it (`JQ`: map, disk and docker do), with
  the text in the search bar so `Esc` shows everything; else on its default sheet. (The disk tool's `O` is the file manager, except on volumes, HELD and RULES.)
- **One screen, no shell in between.** Opening a tool from the toolbox never
  leaves the alternate screen: the toolbox calls `term_suspend` (raw mode and
  mouse off, screen kept) and `draw_handoff` (`<title>  › <tool>`, a rule, and
  a yellow `⠋ opening <tool>…` line), and the tool paints over it. A hosted
  tool exits through `leave_term`, which keeps the screen for the toolbox to
  repaint; standalone, `leave_term` is `restore_term`. Actions stay on it
  too (§5 "Action screen").

- Key decoding is shared (`read_ev` in `lib/tui.sh`) and must accept **both**
  Enter encodings: CR (`\r`, usual in raw mode) and LF (`\n`, Windows/ConPTY).
  `read -n1` consumes an LF as its delimiter and returns an _empty_ string with
  status 0, so an empty read is Enter — never an empty `KEY:` that gets dropped.
- **Live resize.** Every layout is computed from `COLS`/`ROWS` on each render,
  so resizing the window re-lays out the whole screen (full ↔ compact ↔ "too
  small" included) without a key press. `init_term` traps `SIGWINCH`
  (`on_winch` sets a flag). Bash does not interrupt a `read` for a trapped
  signal, so `read_ev` waits with short timed reads (`IDLE_TMO`: 0.25 s, 1 s on
  bash 3.2), and on each timeout `size_changed` measures the window only when
  the flag is set. It returns `RESIZE` only if the size really changed, so an
  idle screen never repaints. Terminals that never send `SIGWINCH` get an
  `stty size` poll until the first real signal arrives; the poll is a fork, so
  it backs off while the size stays put (about every 1 s, 2 s, then 4 s —
  `POLL_GAP`) and returns to every second right after a change.
  The first frame after a resize clears the screen (`FRAME_CLEAR`) to wipe
  text the terminal reflowed. Tools handle `RESIZE` with a plain re-render;
  the size is already updated.
- Mouse: SGR protocol (`?1000h`, `?1006h`), left button press only, motion
  ignored. Click a row to select, click the selected row again to activate;
  wheel scrolls 3 rows; tabs are live at their row and label span. In sheet
  tools the wheel scrolls the pane under the pointer (the details when they
  overflow), and a click on a scrollable detail pane focuses it instead of
  selecting the list row beside it.
- **Select text mode** — `Ctrl-T`, anywhere keys are read (`read_ev` in
  `lib/tui.sh` handles it; a tool does nothing). Mouse reporting goes off and
  the screen freezes, so a plain drag selects text and the terminal's own key
  copies it; background jobs run on and are applied afterwards. The last row
  reads `SELECT TEXT Esc back · …`. `Tab` swaps the frozen frame for the selected
  item's details alone: plain text from column 1 (no margin, so copies are
  clean), nothing cut with `…`, long values wrapped by the terminal, the moving
  keys scroll. An action screen has no `Tab` view. `Esc`, `Ctrl-T` or `q`
  returns, and so does a resize; `Ctrl-C` does nothing here, since it is "copy" to many users.
  Details that a tool shortens itself, not through `fit_to`, stay shortened.
- Settings: `↑↓` move between rows, `←→`/`Tab`/`Enter` cycle the value, `Esc`
  or `s` closes. Changes apply live and are persisted immediately. Mouse is
  ignored in settings.
- One overlay at a time; `?` closes settings, `s` closes help.
- Always restore the alternate screen, cursor, mouse reporting and `stty`
  state on exit and on `INT`/`TERM`/`HUP`.
- Every action (install, launch, edit) runs on an action screen, waits for
  Enter, then returns to the list and refreshes. It runs as a **child
  process**, never `exec`: the UI must outlive whatever it started, and the
  output has to stay readable until the user acknowledges it. The dock reports
  the exit status (`✔ done` / `✖ exited with code N`).

---

## 7. Settings contract

- The theme is one toolbox-wide choice: inside the toolbox (`lib/` beside
  `cli.sh`) every TUI, the dispatcher included, reads and writes the root
  `settings.conf` (`TOOLBOX_THEME_FILE`, resolved by `lib/tui.sh`), so an
  accent picked in one tool shows in all of them, and the dispatcher re-reads
  it when a tool it opened returns. Only a tool with no toolbox root uses the
  `settings.conf` next to its entry script. Never `$PWD`. An exported
  `TOOLBOX_THEME_FILE` overrides the path (`check-frames.sh` uses scratch).
- Format: one `key=value` per line; unknown keys and invalid values are ignored.
- Keys used by the agents tool (reuse these names for new tools where the
  concept exists):

  | Key        | Values                                  | Default  |
  | ---------- | --------------------------------------- | -------- |
  | `accent`   | `orange` `blue` `violet` `cyan` `green` | `orange` |
  | `colors`   | `auto` `truecolor` `256` `16`           | `auto`   |
  | `layout`   | `auto` `comfortable` `compact`          | `auto`   |
  | `prod`     | host name patterns, by hand only        | none     |
  | `readonly` | `1` refuses every change, by hand only  | off      |

- **Production host.** When `prod` matches (or `TOOLBOX_PROD=1`), `hdr_ver`
  adds a bold coral `PROD` after the version, in every header; without room it
  replaces the version and is never dropped. Every yes to a yes / no question
  (`confirm_yes`, `ask … [y/N]`) then also needs the host's short name typed
  (`prod_typed`). Always ask through these two functions.
- **Remote.** With `TOOLBOX_REMOTE` set (remote mode, docs/dev/dispatcher.md),
  `hdr_ver` puts an amber (`YE`) `@host` before the other flags, cut with `…` to
  the room there is.
- **Questions of an action started from a script** (`toolbox <tool> VERB`) are
  answered by flags, so the kind of question matters: `ask_name` for a typed
  name, `confirm_extra` for a follow-up that does more than was asked, `ask_opt`
  for a choice with a default (docs/dev/dispatcher.md "Scriptable actions").
- **Also open.** The first `init_term` of a tool writes `state/TOOL.PID.lock`
  (`pid|user|tty|address|since`) and a second one starts with the toast "also open: USER
  from ADDRESS since TIME" (`lock_open` in `lib/tui.sh`). A notice, never a lock: nothing
  waits for it. `bg_cleanup` removes the file, so every exit path must call it; a file
  whose process is gone is cleared by the next start. A tool that opened this one is not named.
- **Dry run and read-only.** `TOOLBOX_DRY=1` / `--dry-run` shows and logs a
  change without making it; `TOOLBOX_READONLY=1` / `--read-only` / `readonly=1`
  refuses it, and wins. `hdr_ver` adds an amber (`YE`) `dry` or `read-only`
  beside `PROD`, with the same never-dropped rule. The gate fails closed:
  - `run_shown`, `quick`, `run_tty`, `w_root`, `edit_file` and the writers of
    `lib/sched.sh` stop by themselves. In a dry run `run_shown` returns 0, so
    the commands after it are shown too; the others return 1.
  - A command that only reads runs through `run_read`, or gets the prefix
    `GATE_READ=1` (`quick`, `edit_file` on a scratch file, `confirm_yes` for a
    question that leads to no change).
  - Code that changes something directly asks first:
    `gate "what it would do" || return 1`. `./check-gate.sh` fails otherwise.
  - Follow-up work that needs the change to have happened looks at `$GATE`.
  - Own settings, caches, history and the action log are still written; what the
    user keeps in a tool (jobs, bookmarks, saved queries) is not.

- Write the file only when something actually changes; tolerate a read-only
  directory (silently skip persistence, keep the live change).
- Layout `auto` picks compact below 64×16; forced `comfortable` below that
  shows the "too small" notice instead of a broken frame.

---

## 8. Checklist for a new tool's UI

1. Source `lib/tui.sh` from the entry script (resolved from the script, never
   `$PWD`) and set `TUI_TITLE` and `TUI_DWG` before `detect_colors`. Do not
   copy its helpers; use `det_head`, `joint_rule_to`, `sheet_tag` and `dwg_tag`
   for the blueprint chrome; a multi-sheet tool uses the sheet layer (§5
   "Sheet tools"). The settings overlay (`draw_settings`), the help
   box fitting (`help_box`: put the lines in `BOX`), the action screen (§5),
   `on_windows` and `detect_os` are shared too.
2. Reuse the palette tokens and accent overrides from §2 — no new hex values.
3. 2-cell margins, header + rule, key legend, status line; 40×8 floor with a
   notice; compact variant if the content is a list.
4. Same glyph set, same dot semantics, same `…` truncation.
5. Full keyboard control + mouse select/activate/wheel; `?` help and `s`
   settings overlays in the shared box style (`draw_box`).
6. Settings through `load_settings` / `save_settings` (the shared theme file,
   §7); live apply; persistence.
7. Alternate screen, cursor hide, mouse enable; restore on every exit path.
8. Add a `frames.sh` next to the entry (contract: CONTRIBUTING.md "Frame
   check") and run `./check-frames.sh <name>`: every state at 40, 64, 80,
   120 and 200 columns × 8, 16, 24 and 50 rows in all three color depths,
   then the `frames_deep` states at every size from 40–200 × 8–50. Include a
   long name, a wide-character name and an empty list. Fix every failure; no
   line may exceed the width and no cursor may leave the viewport.
9. Run in a real terminal once for mouse/truecolor/restore before calling it
   done (this cannot be checked headlessly).

---

## 9. Don'ts

- No second theme, no per-tool color scheme, no emoji or icon fonts.
- No full-page background, no gradients outside the wordmark, no animation.
- No new dependencies (including `tput` beyond color detection).
- No repainting everything on every keypress if it can be a single buffered
  frame.
- No ad-hoc colors in a tool's output; map meaning to the tokens above.
- No local copy of a `lib/tui.sh` function inside a tool — source it instead
  (`./check-theme.sh` fails otherwise).
- No overlay wider than `cols - 4` or taller than the viewport.
- No key binding that conflicts with the table in §6 unless documented.
