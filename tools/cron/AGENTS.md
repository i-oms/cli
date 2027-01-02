# AGENTS.md: the `cron` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5j). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5j. The `cron` tool

Entry: `tools/cron/run.sh` (`./cli.sh cron`, or directly). Drawing number
`CRN-010`. Flags: `--list`/`-l` (crontab, system jobs, timers, Task
Scheduler; works from a lone folder: without `lib/sched.sh` the tables
show schedules as written, with no next runs and no expression
validation — `CE_OK=0`), `--help`/`-h` (header lines 5–20). No TTY → `--list`. Env:
`CRON_ETC` (default `/etc`, for the system sheet), `CRON_SPOOL` (anacron's
last-run dates), `CRON_TOOL_STATE` (backups, job logs, job records, default `~/.local/state/cli-toolbox-cron`). On Windows the TUI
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
`build_list` (`cn_count` → `CN_G/Y/R/D`), never per frame.
Recorded jobs add a strip of their last runs and the busy-hours map (below).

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

**The wrapper (`H`): record, lock, limit, output, ping.** One prefix between
schedule and command, so the command, its `%` text, quoting and tag stay as
they are and taking it out restores the line byte for byte (`rec_split` accepts
nothing but the exact prefix; `J_CMD` is always the bare command):

```sh
_cw='STATE/jobs-UID/run.sh' _cj='ID lock tmo=SECS log=KB ping'; [ -O "$_cw" ] && . "$_cw"; COMMAND
```

- `runner.sh` is copied to `jobs-UID/run.sh` (folder 700, files 600), so the
  toolbox folder is not needed at run time. The line loads it only when the
  user owns it, and it stops when the folder is not the user's: a missing or
  foreign runner means the bare command runs. Plain sh: no bashism in it.
- Files per job: `ID.hist` (lines `s` start, `e` end, `k` left out, `p` ping
  failed; trimmed by itself), `ID.since` (schedule, zone and on/off it was last
  seen with), `ID.log` + `.log.1`, `ID.ping`, `ID.lock`.
- Lock: a symlink `PID:START-TIME`, not `flock`, because a daemon the job starts
  would inherit the descriptor and hold the lock for ever. One left by a crash
  is taken over. A left-out run exits 0. A limit exits 124: TERM to the tree,
  KILL 10 s later. The log cap applies after a run, so one run may pass it.
- The ping address is a secret: cron hands the whole line to `sh -c`, so it
  would show in `ps`. It lives only in `ID.ping`, read by `curl -q -K`.
- Missed runs: due times since `ID.since` without a recorded start, 2 minutes'
  grace. `--check`: missed or never-ended = warning, late or failed = critical.
- Refused: the command uses `exec` / `trap`, a `SHELL=` that is not sh-like, a
  line over 900 characters, another user's crontab.
- The prefix of 1.5.0 (`runs/ID`, an EXIT trap, last run only) is still read and
  taken out; the next `H` replaces it.

**Setting lines** (`MAILTO`, `CRON_TZ`, `PATH`, `SHELL`, …) are rows after the
jobs, index `ENV0 + n`; every action branches on `env_sel` first. Values whose
name looks secret are masked. `CRON_TZ` counts only when the cron binary holds
that string (cronie does; Debian's cron and busybox do not, and the row says
so). The zone's offset is today's: runs beyond a clock change are an hour off.

**Another user's crontab (`S`).** `CT_USER`; reads use `sudo -n` (the scan has
no terminal), writes `crontab -u` with the same re-read guard, own backups
`crontab-u-USER@TIME.bak`. `R` runs as that user through `su`.

**`at` and anacron** are rows of sheet 03 (`T_SCOPE` `at` / `anacron`): view,
remove, run (anacron), new `at` job (`i`; the command goes in on stdin).

**Crontab job to timer (`m`).** `oc_from` turns the expression into
`OnCalendar` (day-of-month OR weekday = two lines; `@reboot` = `OnBootSec`).
Environment lines, limit and ping go along (the ping as a copy,
`timer-NAME.ping`); a unit holding a secret is mode 600. The old line is paused
only after systemd reports the timer active with the same next run as cron; a
mismatch, or a crontab changed meanwhile, takes the timer back. Refused: `%`
text on stdin. `sd_esc` / `sd_sh` quote unit files (`\`, `"`, `%`, `$`).

**Busy hours (`W`)**: runs per weekday and hour for 7 days, in the detail pane
too, and the minutes several jobs share.

Verified (2027-01-02): `runner.sh` 43/43 in dash, bash, zsh, mksh and busybox
sh; 42/43 in ksh93 (a child that ignores TERM: the shell exits 252, the record
says 124). Actions 61/61 (bash 5.2, Alpine, bash 3.2) and 24/24 (other user,
`at`, anacron), with dry run, read-only, refusal and stale crontab. Real runs by
Debian cron, busybox crond and cronie (with `CRON_TZ`). Timers on systemd 252:
28/28 as root and as a user. Frames 1,086 clean (`--quick`). Not verified:
macOS, a real TTY, real mail.

**Daemon state** comes from systemd, `ps` or `/proc/*/comm`; when none can tell,
it stays empty instead of `stopped`.
