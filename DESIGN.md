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

---

## 1. Principles

- **The terminal is the canvas.** Never paint a full-page background; the user's
  theme shows through. Background color only for surfaces: selection row, active
  tab, overlay box.
- **Color is semantic.** Green = ready/installed, yellow = needs action, red =
  failure, cyan = free tier, violet = paid tier, dim = secondary.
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

---

## 2. Color tokens

Palette names used throughout the code: `A` accent, `A2` secondary accent,
`CY` cyan, `GR` green, `YE` yellow, `RE` red, `DI` dim, `TX` body text,
`MU` muted, `RU` rules, `SB` selection/overlay surface, `TABBG`/`TABFG` active
tab, plus `R` reset, `B` bold, `D` dim attribute.

### Base palette (accent = blue)

| Token | Meaning | Truecolor | 256 | 16 |
| --- | --- | --- | --- | --- |
| `A` | accent, active, focus | `38;2;122;162;247` | `38;5;111` | `36` |
| `A2` | secondary accent (paid) | `38;2;187;154;247` | `38;5;141` | `35` |
| `CY` | free tier / info | `38;2;125;207;255` | `38;5;117` | `36` |
| `GR` | installed / success | `38;2;158;206;106` | `38;5;149` | `32` |
| `YE` | warning / action needed | `38;2;224;175;104` | `38;5;179` | `33` |
| `RE` | error | `38;2;247;118;142` | `38;5;204` | `31` |
| `DI` | secondary text, hints | `38;2;110;119;158` | `38;5;243` | `90` |
| `TX` | body text | `38;2;200;208;240` | `38;5;189` | `37` |
| `MU` | muted text (values) | `38;2;154;165;206` | `38;5;103` | `37` |
| `RU` | rules, divider | `38;2;60;68;100` | `38;5;238` | `90` |
| `SB` | selection / overlay surface | `48;2;39;44;66` | `48;5;237` | `44` |
| `TABBG` | active tab background | `48;2;122;162;247` | `48;5;111` | `46` |
| `TABFG` | active tab foreground | `38;2;23;25;38` | `38;5;16` | `30` |

### Accent variants

Only `A`, `A2`, `TABBG` and (in truecolor) `SB` change with the accent.
`CY/GR/YE/RE/DI/TX/MU/RU` stay fixed. The 256-color and 16-color modes keep the
default `SB`.

| Accent | `A` (TC / 256 / 16) | `A2` (TC / 256 / 16) | `SB` (TC only) | `TABBG` (TC / 256 / 16) |
| --- | --- | --- | --- | --- |
| blue (default) | 122,162,247 / 111 / 36 | 187,154,247 / 141 / 35 | 39,44,66 | 122,162,247 / 111 / 46 |
| violet | 187,154,247 / 141 / 35 | 122,162,247 / 111 / 36 | 44,39,66 | 187,154,247 / 141 / 45 |
| cyan | 125,207,255 / 117 / 36 | 122,162,247 / 111 / 35 | 30,43,61 | 125,207,255 / 117 / 46 |
| green | 158,206,106 / 149 / 32 | 125,207,255 / 117 / 36 | 33,45,35 | 158,206,106 / 149 / 42 |

The wordmark gradient interpolates between the accent's two RGB stops
(`g1`, `g2`): blue 122,162,247 → 187,154,247; violet reversed; cyan
125,207,255 → 122,162,247; green 158,206,106 → 125,207,255. In 256/16 modes the
wordmark is bold accent, no gradient.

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
  separator, `▏` search cursor, `│` pane divider, `…` truncation or a value
  still being computed, `⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏` busy spinner (§5).
- **No emoji, no Nerd Font icons, no ASCII art** beyond the wordmark.
- Labels: tabs UPPERCASE, settings rows Title case, statuses lowercase,
  key names as they appear on a keyboard (`↑↓`, `Enter` or `⏎`, `PgUp`).
- Do not use double-width or combining characters inside padded fields: Bash
  pads by bytes, so columns drift. Box-drawing glyphs are only safe where they
  are not passed through `printf '%-*s'`.

---

## 4. Layout metrics

Global: 2-cell left margin (`"  "`), 1-cell right margin, content width
`cols - 2` where possible. Rules span the full width. Minimum supported size:
**40×8** (compact) and **64×16** (full).

### Full layout (≥ 64×16, or `layout=comfortable`)

| Row | Content |
| --- | --- |
| 1 | wordmark + version left; OS · shell right |
| 2 | subtitle left; node · npm right |
| 3 | rule |
| 4 | filter tabs, or the search prompt while searching |
| 5 | rule |
| 6 … `rows-3` | two panes: list left, details right |
| `rows-2` | rule |
| `rows-1` | key legend |
| `rows` | status legend left, counters right (or toast) |

- Left pane width `lw = clamp(floor(cols * 0.46), 36, cols - 26)`; divider on
  column `lw+1` as `│`; right pane `rw = cols - lw - 1`; detail width
  `DET_W = rw - 1`; name column `NAMEW = max(10, lw - 15)`.
- Every list row is exactly `NAMEW + 15` cells:
  `▌ ● name(NAMEW) status(10)` selected (with `SB` across the row), or
  `  ● name(NAMEW) status(10)` unselected. Status is right-aligned to 10.
- Details: bold accent name, accent-tinted rule, wrapped description, then
  label/value rows with a 9-cell dim label column, blank line before the
  ready/install call to action.
- Footer keys use the long form at `cols ≥ 108`, the short form below; the mouse
  legend appears at `cols ≥ 106`; right-hand counters are dropped when the gap
  would be under 4 cells.

### Compact layout (< 64×16, or `layout=compact`)

| Row | Content |
| --- | --- |
| 1 | wordmark + version left, OS right |
| 2 | rule |
| 3 | tabs, or search prompt |
| 4 | rule |
| 5 … `rows-2` | one line per item |
| `rows-1` | rule |
| `rows` | keys left, "N shown" right |

- `namew = max(8, cols - 21)`; each row is `namew + 20` cells:
  marker, dot, name, tier, right-aligned 10-cell status.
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
  `max(30, longest line + 4)` clamped to `cols - 4`.

### Rules for width math

- Build colored and plain twins for anything measured, and keep them the exact
  same display width; `spread_to` relies on it.
- Clamp/scroll before formatting a range label.
- Never let a line exceed `cols`, and never address a row past `rows`.
- Pad rows with blanks up to `rows` before drawing.

---

## 5. Components

**Header** — wordmark gradient + dim version; right-aligned context (OS, shell,
toolchain versions). Second line (full layout only) is the tool's one-line
purpose.

**Tabs** — `ALL n`, `FREE n`, `PAID n`, `INSTALLED n`; 2-cell start margin,
1-space gaps; active uses `TABBG`/`TABFG` bold, inactive is dim; counts are
part of the label. Degrade in this order: full labels with counts →
abbreviated labels with counts (`INSTALLED` → `INST`) → labels alone, so the
row never overflows. Clicking a tab switches the filter.

A tool whose list has no filter categories may show one always-active section
tab (for example `TOOLS n`) instead of filter tabs; it keeps the tab row, the
search takeover and the same pill styling.

**List row** — tier dot (cyan free / violet paid), name, 10-cell status word.
Selected row: accent `▌`, `SB` surface, bold name. Status word is green when
installed, dim when not. Never truncate the status word; truncate names with
`…`.

**Detail panel** (full layout only) — name, description, `category`, `auth`,
`package`, `binary`, `state`, then a ready/install call to action using
`● ready · Enter to launch` or `○ install · Enter to get + open`.

**Footer** — rule, key legend (`bold key` + dim action), then a status line:
left = legend or transient toast, right = `N shown · M installed`. Use dim for
both; drop the right side rather than crowding the left.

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
it. In compact layout the indicator takes the key legend's place on the last
row. A value that is still being computed shows `…`, right-aligned in its
field, never a stale number or `-`. Keys keep working while the job runs; an
action that needs the pending data says so in a yellow toast instead of
blocking.

**Search** — activated with `/`; while active the prompt owns the whole tab
row: `  / query▏`. Typing filters live; `Enter` keeps the filter, `Esc` clears
it. If the query is too long, keep its tail and prefix `…`; the cursor is
always visible. Zero results: empty state with the quoted query and an
instruction to press `Esc`.

**Help overlay** — `?`; the complete key map plus mouse hints; one action per
line with aligned descriptions; closes with `?` or `Esc`.

**Settings overlay** — `s`; same box language; see §6.

---

## 6. Interaction conventions

| Key | Action |
| --- | --- |
| `↑`/`↓`, `j`/`k` | move |
| `PgUp`/`PgDn` | move one page (8 rows) |
| `Home`/`g`, `End`/`G` | first / last |
| `←`/`→`, `Tab`/`Shift-Tab`, `h`/`l` | cycle filters |
| `Enter`, `o` | activate (open; install first if needed) |
| `i` | install |
| `u` | uninstall (confirmed) — the dispatcher uses it for its own launcher command |
| `c` | clear cache (confirmed) |
| `r` | refresh state |
| `/` | search |
| `s` | settings |
| `?` | help |
| `q`, `Q`, `Ctrl-C` | quit and restore the terminal (standalone) |
| `q`, `b` | hosted by the toolbox: back to the toolbox's tool list |
| `Q`, `Ctrl-C` | hosted by the toolbox: quit the tool and the toolbox |

- **Hosted tools.** The toolbox TUI starts a tool with `TOOLBOX_HOST=1`
  (`HOSTED=1` in `lib/tui.sh`). The tool leaves through `host_exit back|quit`,
  which sets `EXIT_RC` to `HOST_RC_BACK` (200) or `HOST_RC_QUIT` (201); `main`
  ends with `exit "$EXIT_RC"` and skips its goodbye line when hosted. The
  toolbox returns straight to its list on 200 (no "Press Enter" step, toast
  `back from <tool>`) and quits on 201; any other code keeps the Enter step so
  the tool's output stays readable. The footer shows the leave keys from
  `host_keys` (`q back  Q quit` hosted, `q quit` standalone), and the help
  overlay lists them.
- **One screen, no shell in between.** Opening a tool from the toolbox never
  leaves the alternate screen: the toolbox calls `term_suspend` (raw mode and
  mouse off, screen kept) and `draw_handoff` (`<title>  › <tool>`, a rule, and
  a yellow `⠋ opening <tool>…` line), and the tool paints over it. A hosted
  tool exits through `leave_term`, which keeps the screen for the toolbox to
  repaint; standalone, `leave_term` is `restore_term`. Only actions that run
  another program in the terminal (install, uninstall, opening an agent) still
  leave the alternate screen, because that output belongs to the shell.

- Key decoding is shared (`read_ev` in `lib/tui.sh`) and must accept **both**
  Enter encodings: CR (`\r`, usual in raw mode) and LF (`\n`, Windows/ConPTY).
  `read -n1` consumes an LF as its delimiter and returns an *empty* string with
  status 0, so an empty read is Enter — never an empty `KEY:` that gets dropped.
- Mouse: SGR protocol (`?1000h`, `?1006h`), left button press only, motion
  ignored. Click a row to select, click the selected row again to activate;
  wheel scrolls 3 rows; tabs are live at their row and label span.
- Settings: `↑↓` move between rows, `←→`/`Tab`/`Enter` cycle the value, `Esc`
  or `s` closes. Changes apply live and are persisted immediately. Mouse is
  ignored in settings.
- One overlay at a time; `?` closes settings, `s` closes help.
- Always restore the alternate screen, cursor, mouse reporting and `stty`
  state on exit and on `INT`/`TERM`/`HUP`.
- Every action that leaves the TUI (install, launch) restores the terminal
  first, prints plain output, waits for Enter, then re-enters the TUI and
  refreshes. The action runs as a **child process**, never `exec`: the UI must
  outlive whatever it started, and the tool's output has to stay readable on
  the normal screen until the user acknowledges it. Report the child's exit
  status (`returned` / `exited with code N`) before the prompt.

---

## 7. Settings contract

- Each tool stores its own `settings.conf` next to its entry script; never in
  `$PWD` and never shared between tools.
- Format: one `key=value` per line; unknown keys and invalid values are ignored.
- Keys used by the agents tool (reuse these names for new tools where the
  concept exists):

  | Key | Values | Default |
  | --- | --- | --- |
  | `accent` | `blue` `violet` `cyan` `green` | `blue` |
  | `colors` | `auto` `truecolor` `256` `16` | `auto` |
  | `layout` | `auto` `comfortable` `compact` | `auto` |

- Write the file only when something actually changes; tolerate a read-only
  directory (silently skip persistence, keep the live change).
- Layout `auto` picks compact below 64×16; forced `comfortable` below that
  shows the "too small" notice instead of a broken frame.

---

## 8. Checklist for a new tool's UI

1. Source `lib/tui.sh` from the entry script (resolved from the script, never
   `$PWD`) and set `TUI_TITLE` before `detect_colors`. Do not copy its helpers.
2. Reuse the palette tokens and accent overrides from §2 — no new hex values.
3. 2-cell margins, header + rule, key legend, status line; 40×8 floor with a
   notice; compact variant if the content is a list.
4. Same glyph set, same dot semantics, same `…` truncation.
5. Full keyboard control + mouse select/activate/wheel; `?` help and `s`
   settings overlays in the shared box style (`draw_box`).
6. `settings.conf` next to the entry script; live apply; persistence.
7. Alternate screen, cursor hide, mouse enable; restore on every exit path.
8. Verify at 40, 64, 80, 100, 120 and 200 columns and 8, 16, 24, 40 rows; force
   `colors=16`, `256` and `truecolor`; confirm no line exceeds the width and no
   cursor leaves the viewport.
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
