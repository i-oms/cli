# AGENTS.md: the `cron` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5j). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5j. The `cron` tool

Entry: `tools/cron/run.sh` (`./cli.sh cron`, or directly). Drawing number
`CRN-010`. Flags: `--list`/`-l` (crontab, system jobs, timers, Task
Scheduler; works from a lone folder: without `lib/sched.sh` the tables
show schedules as written, with no next runs and no expression
validation — `CE_OK=0`), `--help`/`-h` (header lines 5–20). No TTY → `--list`. Env:
`CRON_ETC` (default `/etc`, for the system sheet), `CRON_TOOL_STATE` (backups
and job logs, default `~/.local/state/cli-toolbox-cron`). On Windows the TUI
opens on sheet 04.

**Actions without the TUI** (`cli_verb`, docs/dev/dispatcher.md): `run` /
`pause` / `resume JOB`, with the names of `--check` (tag, `line N`, timer unit,
Windows task); a name that fits two jobs is refused. Not for system crontab
files. `run` uses the cron-like environment and exits with the job's code.

**Sheets** (`1`–`4`): crontab (`crontab -l` of the user; states `ok`,
`none`, `denied`, `win`), system (`$CRON_ETC/crontab`, `cron.d/*` with the
user field, `cron.{hourly,daily,weekly,monthly}` scripts whose schedule
comes from the run-parts line in `/etc/crontab`), timers (systemd system +
user: `list-timers --all` **plus** `list-unit-files --type=timer`, because a
disabled timer is unloaded and drops out of `list-timers`; one batched
`systemctl show` for calendar, monotonic triggers, state, result, the unit
it starts, `UnitFileState`; launchd agents with `StartCalendarInterval` /
`StartInterval` on macOS), windows (`schtasks /Query /FO CSV /V /NH`, one
row per task with its trigger types merged; `\Microsoft\` tasks hidden until
`p`). Scan lines use `\x1f` as the field separator, because commands
contain `|`.

**Cron expressions (pure bash).** `ce_parse` builds 0/1 strings per field
(lists, ranges, steps, `a/n` = `a-max/n`, month and weekday names, `7` =
Sunday, `@yearly`…`@hourly`, `@reboot`); `ce_next` walks day by day (month
jumps, incremental weekday) with Vixie's rule that day-of-month and weekday
are OR-ed when both are restricted (neither starts with `*`); `ce_words`
says it in words; `ce_freq` derives the "every" column from the first two
runs. Local time, no DST handling. `cl_parse` classifies crontab lines:
`blank`, `comment`, `env`, `job`, `disabled` (the tool's `#~ ` marker),
`commented` (a valid job behind a plain `#`), `bad`; a trailing ` # tag` is
the job's name and the comment line just above it its note. `cl_warn`
flags an unescaped `%`, a program missing from cron's `/usr/bin:/bin` (when
the crontab has no `PATH=`), missing/non-executable scripts, relative
paths, DOM+DOW both set; system files also get "dot in a cron.d name" and
"no final newline".

**Writes.** Crontab: `ct_new_from` makes the new text from the scanned lines
(`set`/`del`/`after`/`top`/`end`), `ct_commit` refuses when `crontab -l`
changed since the scan, backs up the old text (newest 10, identical
consecutive backups collapsed), then installs with `crontab FILE` (never
`crontab -r`); crontab's own validation errors (Debian cron refuses bad
lines, busybox accepts them) are shown. macOS "Operation not permitted" →
Full Disk Access hint. System files: re-read, the line is checked to still
be the scanned job, backup, `w_root cp` (keeps the file's owner and mode).
`R` runs a crontab job either cron-like (`env -i HOME LOGNAME USER PATH
SHELL` + the crontab's env lines above the job, `cd ~`, the first unescaped
`%` starts stdin and later `%` are newlines) or in the user's shell.
Timers: `tm_ctl` (user scope without sudo; system with `as_root`); a timer
without `[Install]` (`static`, …) is started/stopped instead of
enabled/disabled; only units under `/etc/systemd/system` or
`~/.config/systemd/user` can be removed; `i` writes a `.service` +
`.timer` pair (OnCalendar checked with `systemd-analyze calendar`,
non-trivial commands wrapped in `/bin/sh -c`). Task Scheduler: `wt` =
`schtasks` with path conversion off; `/Run`, `/Change /ENABLE|/DISABLE` run
in the background (`quick`); `/Change /TR /ST` asks for the account
password, except "Interactive only" tasks, which get `/IT` and an empty
answer; `\Microsoft\` tasks are never deleted.

**Scheduler helpers (`lib/sched.sh`).** The tagged crontab-line /
Task-Scheduler-task logic moved out of the ssl tool: `sc_state`,
`sc_daily`, `sc_cron_put`, `sc_win_put`, `sc_remove`, `sc_where`, `sc_cmd`
(a `bash 'script' 'args'` line for cron and the `/TR` string with Git's
`bash.exe` and `cygpath -m` paths). A tag matches only at the end of a line
(` # TAG`), so `x-1` never matches `x-10`. It is a data library (no UI, no
`lib/tui.sh`). The ssl tool used it for its self-signed auto-renew job;
since that was removed it only uses `sc_state`/`sc_remove` to find and
remove the old job. The backup tool reuses it (§5p).

Since Task 2 the library also holds the **cron expression evaluator**
(`ce_parse`, `ce_next`, `ce_runs`, `ce_words`, `ce_freq`, `ce_rel`,
`ce_days`, `ce_num` … — moved verbatim from this tool, still fork-free and
`date`-free), **`sc_win_sched EXPR`** (→ `SC_WARGS`, the `schtasks /SC`
arguments for every-N-minutes / hourly / daily / weekly-on-days /
monthly-on-a-day, else `SC_WERR`), **`sc_win_tr FILE NOTE SCRIPT ARGS…`**
(→ `SC_WIN`; a `/TR` over 255 characters becomes a launcher script
`FILE` that runs `exec bash 'SCRIPT' 'ARG'…`, `SC_LAUNCHER` set) and
**`sc_unwin PATH`** (→ `SC_UW`, `C:\x`/`C:/x` as `/c/x` on Windows,
fork-free). The cron and backup tools share this one implementation; the
cron tool sources the library and checks `declare -F ce_parse` (`CE_OK`)
for its lone-copy fallback. The tool's own Task Scheduler wizard keeps its
preset menu (it never took cron expressions), so it does not use
`sc_win_sched`.

**Detail pane (U1).** The next runs of a crontab / system job are a
`det_bars` timeline under a `det_sub` "next runs": one bar per run, the
time from now to it on the scale of the last one (so weekend or month-end
gaps show as jumps), weekday + date as the name, the soonest accented. The
scan now computes 5 runs per job (`cl_sched_info`, was 3; pure bash, in
the background scan, no new fork). Every sheet ends with a `det_stack` of
its items by state (jobs active / warning / problem / off, timers active /
failed / inactive, tasks ready / last fail / disabled), counted once in
`build_list` (`cn_count` → `CN_G/Y/R/D`), never per frame. No run
history exists for cron jobs (cron keeps none), so there is no strip.

Verified (2026-12-02): evaluator 47/47 against an independent brute-force
reference (36 expressions × 5 runs, 11 invalid ones rejected); Debian 12
(cron) 40/40 and Alpine (busybox crond) 33/33 live action checks (new with
presets / `%` escape / PATH line / invalid-then-valid expression, edit,
pause/resume, a plainly commented job resumed, duplicate, stale-crontab
refusal, remove with its comment, `E` discard / save (Debian's crontab
refused the bad line and the tool showed it), restore, cron-like run with
the crontab's PATH and `%` stdin, `cron.d` create/pause/resume/remove with
mode 0644, run-parts exec bit, cron.d problems), and the real daemons fired
an every-minute job the tool wrote; systemd 252 (`jrei/systemd-debian:12`)
14/14 (vendor timer with a monotonic trigger, new timer, run, disable →
still listed → enable, static timer start/stop, vendor remove refused, own
remove); Windows Task Scheduler 15/15 with a `\cli-toolbox-cron-TEST` task
only (create a Git-bash task, run, disable/enable, change the start time
without a password, system-task delete refused, delete); ssl after the
move: 1,764 frames, `job_*` through `lib/sched.sh` in Alpine (install
twice = one line, user line kept, the job's own command renewed a 5-day
cert, remove; lone copy `na` + `--renew-due` rc 0) and a TEST task on
Windows. Frames: 5,377, 0 failures. Not verified: launchd (macOS), systemd
user timers (no user manager in the container), elevated Windows changes of
other accounts' tasks, and a real TTY.

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. The schedule in words, last run and result.
`sort_key` orders NEXT by the full date, because the cell shows `Mon 02:30`.
Task Scheduler dates are in the system's locale and marked `:n`.

**Recorded runs (`H`).** `rec_prefix` puts one fixed prefix between schedule
and command: it writes `run START` to `$STATE_DIR/runs/ID`, and an EXIT trap
writes `CODE START END` and keeps the exit code. Only the last run is kept.
`rec_split` accepts nothing but the exact prefix, so `J_CMD` is always the bare
command and editing, copying and running a job never see it (a copy is not
recorded). Refused: a command with its own `exec` or `trap`, a `SHELL=` that is
not sh-like, a line over 900 characters (vixie-cron stops at 1000). A job
killed with its shell leaves "no end recorded". Verified with real cron on
Debian 12 and in sh (busybox, dash), bash 3.2 / 5, zsh and ksh (2026-12-24).

**Daemon state** comes from systemd, `ps` or `/proc/*/comm`; when none can tell,
it stays empty instead of `stopped`.
