# Pitfalls (learned the hard way)

Moved unchanged from `AGENTS.md` §8; "§" numbers still refer to
`AGENTS.md` and its tool files. Read this before changing what it covers.

- **`check.sh` is not scanned by its own portability grep.** Its source
  contains the forbidden forms as the search pattern, so the grep would match
  itself; the script skips that one file and the mode check still covers it.
  `/bin/bash check.sh` on the stock macOS floor is the real test.
- **A progress job's `prog_end` belongs at the top of `job_collect`,
  after `j=$JOB; JOB=""`, not in the per-branch `case` arms — a branch
  may start a new job (`prog_begin` for it instead). And `prog_step`
  may only count once a total line exists: set `prog_total N` at
  the top of the job's `scan_job` when the count is only known there.
- **Colored/plain twin strings must have identical display width.** The footer
  and rows are built by pairing a colored string with a plain one for length
  math (`spread_to`). If they diverge, lines overflow silently at narrow widths.
- **`printf '%-*s'` pads by bytes**, and wide/box-drawing characters are
  multi-byte. Never use Unicode in a padded field; the separator rows in
  `cli.sh` use ASCII `----` for exactly this reason.
- **Bash 3.2 keeps the handle of every `< <(…)` open** until the outermost
  function returns, and crashes near number 257. `read_ev` closes them
  (`fd_sweep`, numbers 63 down to 24), so a screen is safe; a long loop that
  never reads a key has to call `fd_sweep` itself. Use numbers below 10 for a
  handle of your own.
- **CRLF:** files edited on Windows may carry `\r`; strip it when parsing config
  (`v=${v%$'\r'}`, `${line%$'\r'}`).
- **Enter can arrive as CR or LF.** A plain `read -rsn1` returns `\r` for CR
  but an **empty string with status 0** for LF (it swallows the newline as its
  delimiter), so Windows terminals would silently lose the key. `read_ev`
  reads with `-d ""`: both arrive as characters and map to `ENTER`, and an
  empty read is a NUL (Ctrl-Space), which must stay `NONE`.
  Test the decoder with bytes, not just `handle_ev "ENTER"`: the wiring was fine
  while the byte path was not.
- **Don't execute config files.** `tool.conf` and `settings.conf` are parsed,
  not sourced. Keep them non-executable and validate values.
- **`HELP`, `SEARCHING`, `TOAST` and friends reset on source.** Any test
  harness must apply its overrides after sourcing.
- **Editing the header can break `--help`.** `usage()` reads lines 5–20 of the
  script itself; keep the key map and config line inside that window.
- **Mouse coordinates depend on layout.** A change to rows above the list must
  update `TAB_Y`, `LIST_TOP`/`LIST_BOTTOM`, or clicks land on the wrong row.
- **Two launch paths, different process models.** `./cli.sh <tool>` `exec`s
  (exit status is the tool's, nothing runs afterwards); the TUI runs the tool
  as a child so it can re-enter. Do not move cleanup code after `run_tool` and
  expect it to run, and do not `exec` from `launch_selected` — that would kill
  the toolbox again.
- **A tool folder without `tool.conf` is invisible**, and a reserved name is
  unreachable. Check both when a new module "does not show up".
- **`clip_to` and `fit_to` shadow locals named `s`/`w`.** Bash uses dynamic
  scope, so `clip_to s "$s" 40` writes the helper's own local and silently does
  nothing. Use a different target name (`msg`, `line`, `right`).
- **The theme is one root file.** Inside the toolbox every TUI reads and
  writes the root `settings.conf` (`TOOLBOX_THEME_FILE`, resolved by
  `lib/tui.sh` when it is sourced); only a tool with no toolbox root uses the
  one next to its entry script. Never resolve either from `$PWD`, and never
  write the theme anywhere but through `save_settings`.
- **The theme has exactly one home.** `lib/tui.sh` owns the palette, text
  helpers, settings contract, `draw_box`, `draw_settings`, `help_box`,
  `draw_frame`, `read_ev`, `confirm_yes`, `on_windows`, `detect_os`, the
  terminal lifecycle, `ctl_clean` (control characters in outside text drawn
  as `?`: `add_row`, `det_field` and `dl_wrap` apply it, so pass them plain
  text and the color code separately — an escape sequence inside a name or
  value is shown as `?[…`, never run) and the sheet layer (`sheet_*`, `add_row`, `det_*`,
  `dl_*`, `quick`), the action screens (`term_open`/`term_close`, `run_shown`,
  `run_tty`, `ask`, `ask_secret`, `form_*`, `pick_file`, `page`, `act_*`) and
  the privilege helpers (`pick_sudo`, `needs_sudo`, `as_root`, `writable`,
  `w_root`, `r_root`) plus `pick_editor` and `edit_file`. (The agents tool keeps an `on_windows` fallback that is
  only defined when the library is missing, so its `--list` still works from
  a lone folder; the line starts with `[[`, which `check-theme.sh` ignores on
  purpose.) A tool sources it and sets `TUI_TITLE`; copying a helper
  back into a script is the drift `./check-theme.sh` exists to catch.
- **`draw_box` takes its input through globals.** Bash 3.2 has no namerefs, so
  set `BOX` (an array of already-colored lines), `BOX_TITLE`, `BOX_PAD` and
  `BOX_MINW`, then call it. It prints the whole box in one write; do not
  reimplement the border in a tool.
- **Sourcing `lib/tui.sh` must stay inert.** It defines functions and defaults
  only. Top-level code there runs in every tool's process at startup — no
  drawing, no traps, no file writes, no input reads.
- **No ad-hoc colors or borders.** If a new tool needs a color, map the meaning
  to an existing token in `DESIGN.md`; if it truly needs a new token, add it to
  the design system first and use it everywhere.
- **Never "helpfully" stage or commit.** `git add -A` to make a tree look clean
  is a history change; report the state instead and let the user decide.
- **`--list` must not need the library.** It runs from a lone tool folder
  (invariant 6), so the helpers it calls (`cell`, `emit`, a scratch-dir
  helper) stay tool-local and must not share a name with a `lib/tui.sh`
  function (`check-theme.sh` would fail). Everything on the TUI path comes
  from the library.
- **Sheet-layer changes are checked against docker's frames.** Moving the
  sheet layer into the library was verified by rendering 597 docker frames
  before and after and comparing them byte for byte; do the same when
  changing `sheet_*` (it now draws four tools).
- **Open another tool only through `host_tool`** (`lib/tui.sh`; a sheet tool
  uses `sheet_open_tool NAME [TEXT]`, or `sheet_jump` with a `jump_to` hook on `O`
  that sets `JT`, the tool, and `JQ`, the text that finds the row there; empty =
  the tool's default sheet).
  The library unsets `TOOLBOX_HOST` when it is sourced, and `cli.sh <tool>`
  sources it, so `run_tool` exports the mark again before its `exec`; without
  that the inner tool runs as standalone and `q` / `Q` lose their meaning.
- **Leave a hosted tool through `host_exit`, never a bare `return 1`.** The
  exit code is the toolbox's only signal: 200 = back to the list, 201 = quit
  everything, anything else = "show the output, wait for Enter". A tool that
  exits 200/201 for other reasons is misread, so keep those codes reserved.
- **Nothing prompts or prints around the action screen.** No bare `read`,
  `less` or `restore_term` in a tool: `ask`, `ask_secret`, `form_run`, `page`,
  `run_shown` and `run_tty` (DESIGN.md §5). A program that asks on stdout must
  be in `act_direct`, or its prompt sits unseen in the capture file; one that
  needs the whole terminal goes through `run_tty`.
- **Never show "the last N lines" of something longer.** Open it with
  `page_file`, `page_journal` or `page_blocks` (`lib/tui.sh` "The viewer";
  `dk_log_blocks` in `lib/docker.sh`). A block source runs in the current shell
  and sets `PB_A` / `PB_Z` / `PB_H` / `PB_T`. Its cursor is a position that stays
  valid while the log grows (byte offset, journal cursor, time stamp, record
  number), never "line N from the end". A log that needs root is passed as
  `page_journal as_root journalctl …` or a plain `page_file`: both ask for the
  password before the viewer opens, so a tool does not check it itself. Walk a new source from both ends and
  `cmp` the result with the original. `awk` on Git Bash drops CRs unless it gets
  `-v BINMODE=3`, which breaks byte offsets; `docker logs --until T --tail N`
  answers nothing.
- **A timed-out `read` may still have read a key.** When a key lands as the
  time runs out, bash reports a timeout but leaves the character in the
  variable; ignoring it lost about 3% of steady typing. `read_ev` checks the
  variable and uses `-d ""` so that an LF is seen there too.
- **Select text mode lives inside `read_ev`.** `Ctrl-T` (`select_mode`,
  DESIGN.md §6) opens on the read after the key, so the caller first draws a
  frame it skipped; it blocks there and returns `NONE`, never `RESIZE`: an action
  screen answers `RESIZE` by wiping its output. `Tab` calls the tool's
  `build_details 0` with `SEL_FULL=1`, so cut detail text with `fit_to`,
  `det_field` or `dl_wrap`; a value shortened by hand stays short there.
- **A trapped signal does not interrupt `read`.** Bash restarts the read after
  running the trap, and a plain blocking `read` even defers the trap until a
  key arrives (measured on bash 5.3). That is why resize detection
  (DESIGN.md §6 "Live resize") uses short timed idle reads plus the `WINCHED`
  flag. Never switch the idle wait back to a blocking `read`, or resizes go
  unnoticed until the next key. On bash 3.2 a timeout and EOF both return 1;
  `read_ev` tells them apart by whether `$SECONDS` advanced, with no fork.
- **Bash 3.2 evaluates array subscripts eagerly in `(( ))`.**
  `((b < 0 || arr[b] == 0))` with `b=-1` prints "bad array subscript"
  to stderr even though `||` short-circuits the result (measured on
  3.2.57; bash 5 neither errors nor evaluates). In a TUI that stderr
  lands mid-frame, so guard a sentinel with `if ((b < 0))` first. The
  same floor makes `"${arr[*]}"` on an empty array fatal under
  `set -u`: write `"${arr[*]:-}"`. The env tool's `det_path_all` hit
  both; frames run under `set -u` but CI frames run on Linux bash 5,
  so only a macOS 3.2 frame sweep sees them.
- **Slow work never runs in front of the UI.** Anything that spawns npm,
  walks the disk or touches the network goes through `bg_start` with the busy
  spinner (DESIGN.md §5). Forks are expensive on Windows (~250 ms each here),
  so draw the frame first and fork after (`start_scan` renders before
  `bg_start`), and batch work into one fork (one `du` for all dirs).
- **`bg_start` draws the busy line itself, before it forks.** It marks the
  job busy (`BG_STARTING`) and calls `SPIN_DRAW` (`sheet_spin_draw`; the
  agents tool sets its own), so set `BUSY_MSG` first. Use `busy_note` for a
  short foreground step that must not cancel the running job (`quick` and
  `bg_start` stop it). Start a job's progress with `prog_begin` in the
  parent; inside the job use only `prog_total` / `prog_step`.
- **A busy tick must not redraw the frame.** While a background job runs,
  a tick advances only the spinner glyph: `sheet_spin_draw` (lib/tui.sh)
  / `agents_spin_draw` rewrite the footer status line with one
  cursor-addressed write; the frame above it did not change. Full
  renders stay byte-identical, so a frame dump may not differ between
  ticks.
- **One frame per key builds a backlog.** Key repeat is ~30/s and a frame
  costs 20-130 ms on Windows: holding `↓` for 2 s used to keep a list moving
  for 6 s. A main loop draws through `draw_due` and calls `ev_settle` before
  `handle_ev` (`sheet_loop`, the agents tool and `cli.sh` do); never call
  `render` once per event.
- **Killing a job's PID leaves its children running.** `bg_start` gives each
  job its own process group (`set -m`) and `bg_stop` signals the group; a
  wrapper killed alone left `du`, `find` and `docker` running and the whole
  machine slow. Windows-native grandchildren (a docker CLI plugin) are outside
  the group and end on their own.
- **Applying a result is foreground work too.** A job that only prints raw
  lines moves the cost to `job_collect`: the firewall's took 4-5 s there. Parse
  and derive in the job and hand over finished arrays (`scan_full` /
  `full_apply`, §5k), and split lines with `IFS` instead of a `read` each
  (439 ms against 43 ms for 2,900 lines).
- **Count forks on every path that runs per start, per job or per item.**
  A busy Windows host was measured at ~1.2 s per fork (and a `$(func)`
  subshell is a fork too), so: write results into variables (`printf -v`,
  a global like `CW`/`SELF_DIR`/`CF_*`) instead of `$(func)`; use `${p##*/}`
  and `${p%/*}` for basename/dirname, `$(<file)` for a file (no fork on bash
  5.2+), `${EPOCHSECONDS:-$(date +%s)}` for the clock, and redirect a
  function's output to a file rather than piping it into `tr`/`sed`. It is
  process creation that is slow, not bash: a native `cmd /c exit` was
  measured at ~0.65 s on the same host, so batching launches into one
  `cmd` buys nothing — ask one process for everything instead (the users
  tool's PowerShell scan, §5r). Find
  the script's folder with `cd` in the running shell (`SCRIPT_DIR`, cli.sh
  `self_dir`), never `$(cd "$(dirname …)" && pwd)`. `bg_start` jobs end with
  a `.ok` marker, not an `mv`; `bg_poll` then sets `BG_OUT` to the finished
  `.part` file, so read `$BG_OUT` only after a successful poll and
  `$BG_OUT.part` only while the job runs.
- **`cache` and `Cache` are the same directory on Windows and default macOS.**
  Compare paths with `[[ $a -ef $b ]]`, not by spelling, or a dir is measured
  and listed twice (this used to overstate Claude Code and Codex by ~1.4M
  each).
- **Stock macOS bash is 3.2 and it is the floor.** `${var,,}` / `${var^^}` are
  runtime `bad substitution` errors there (not syntax errors — `bash -n`
  passes), `declare -A`, `mapfile` and `local -n` are missing, `${var:1:-1}`
  and `${arr[-1]}` fail. Test the script mentally against 3.2 before shipping.
- **Fractional `read -t` is bash 4+.** `read -t 0.04` prints `invalid timeout
specification` and fails on 3.2, which aborts the input loop (a bare Esc
  ends the TUI). Use `$READ_TMO` / `$IDLE_TMO` and, on 3.2, remember a
  timeout returns status 1, the same as EOF. The idle wait in `read_ev` is
  a timed read only because it checks whether `$SECONDS` advanced, which a
  real whole-second timeout always does. Keep that guard, or a closed stdin
  spins forever.
- **The executable bit is part of the contract.** The index must record
  `100755` for `cli.sh` and each tool entry; git on Windows does not track
  mode changes, so a Windows-only commit can leave a Mac clone with
  `permission denied`. Keep `bash cli.sh` working as the fallback.
- **CRLF breaks more than parsing.** A `\r` on line 1 makes the kernel reject
  the shebang (`bad interpreter: /usr/bin/env bash^M`) and shifts the
  lines 5–20 usage window. `.gitattributes` pins `eol=lf`; do not
  remove it.
- **Data libraries live next to the theme.** `lib/ports.sh` and the other
  `lib/<name>.sh` files hold shared non-UI helpers; `check-theme.sh` reads
  the function names of every `lib/*.sh`, so a tool cannot paste a copy.
- **A lone tool folder has no `lib/` — fall back in one line, not a
  copy.** When a helper a non-interactive path needs (`--list`, backup's
  `--run`) moves into a data library, the tool
  sources the library if it is there and otherwise defines a stand-in
  behind `[[ -n ${_XX_LIB_LOADED:-} ]] || name() { …; }` — each library
  sets its own `_XX_LIB_LOADED` flag, and `check-theme.sh` ignores lines
  that start with `[[` (the agents tool's `on_windows` is the original).
  Keep the stand-in a one-liner; degraded output is fine (`ut_tmo` without
  a watchdog, users' keys without fingerprints, cron without next runs), a
  second full copy is not. Only when nothing sensible can be shown does
  `--list` stop with a clear "needs lib/…" message (ports, §5g). Do not
  move a helper that only one tool uses.
- **Shared helpers need tool-free names.** A lib function's name may not
  exist in any entry script (`check-theme.sh`). Before moving a helper,
  grep every `tools/*/run.sh` for the name: the proc detail rows became
  `det_meter_row` / `det_spark_row` because disk and net then had their
  own `det_meter` / `det_spark` (both now use the lib rows). When a lib
  file must ask the tool
  something (proc's backend vs the host OS), pass a function name
  (`PK_WIN_FN`) rather than a value that can go stale.
- **One cron evaluator, in `lib/sched.sh`.** The cron and backup tools
  both call `ce_*`; do not grow a second copy in a tool. The Vixie
  DOM/DOW rule is easy to get wrong: a field is "star" when it _starts_
  with `*` (so `*/2` is star too), and only then are DOM and DOW AND-ed —
  backup's old copy only treated `*` and `*/1` as star and OR-ed
  `0 0 */2 * 1`. Any change to the evaluator re-runs the 47-case table
  against the brute-force reference (cron PLAN.md) and both tools'
  frame sweeps.
- **`read` is slow on big input; `$(<file)` is not.** Bash's `read` works
  per character (~2 s for a 1.4 MB line on Git Bash, `read -a` ~1.4 s),
  while `$(<file)` slurps it in ~17 ms and word splitting with a one-char
  `IFS` (under `set -f`) splits 50k fields in ~56 ms. Move bulk data as one
  line per array in a file (the hosts tool, §5h), never as a record per
  item through a `read` loop.
- **Python on Windows writes CRLF in text mode.** A test script rewritten
  with `open(p, 'w')` gets `\r\n` and bash then fails with `$'\r'` errors;
  pass `newline=''` (or `sed -i 's/\r$//'` afterwards).
- **Socket owners in containers.** Docker drops `SYS_PTRACE`, so even root
  inside a container sees no socket owners (`ss -p`, `lsof`); test with
  `--cap-add SYS_PTRACE`, and with `--init` so killed test processes are
  reaped instead of staying zombies.
- **Log `SHOWN`, never argv.** The action log records the command as the user
  saw it. A caller that hides a secret puts the masked form in `SHOWN`; writing
  `"$*"` instead would store the real one.
