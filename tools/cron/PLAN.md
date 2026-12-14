# Cron Manager — Work Plan

For the `cron` tool (`tools/cron/`), drawing number `CRN-010`. Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in the root
[PLAN.md](../../PLAN.md) Task 1. The tool's contract (sheets, evaluator,
writes, scheduler helpers) is AGENTS.md §5j; keys and list conventions are
in DESIGN.md §6.

**Files** (all in this folder)

| File            | Role                                                                                                                              |
| --------------- | --------------------------------------------------------------------------------------------------------------------------------- |
| `run.sh`        | The TUI (`./cli.sh cron`), `--list`, `--help`; the crontab/timer/Task Scheduler parsers (the cron evaluator is in `lib/sched.sh`) |
| `tool.conf`     | Module metadata: name, description, entry                                                                                         |
| `settings.conf` | UI preferences (created on first change, git-ignored)                                                                             |
| `PLAN.md`       | This file                                                                                                                         |

Backups and job logs live outside the repo, in `CRON_TOOL_STATE`
(default `~/.local/state/cli-toolbox-cron`).

---

## Status at a glance

| #   | Task                 | Status |
| --- | -------------------- | ------ |
| —   | No outstanding tasks | —      |

## Decisions

- The cron expression evaluator (`ce_*`) lives in `lib/sched.sh` since root
  PLAN Task 2 (2026-12-03), shared with the backup tool, beside the tagged
  crontab line / Task Scheduler helpers (extracted from the ssl tool). The
  tool sources it and sets `CE_OK`; a lone copy (no library) still runs
  `--list`, with schedules as written, no next runs and no expression
  validation. The Task Scheduler wizard keeps its own preset menu, so it
  does not use the library's `sc_win_sched` (cron expression → `/SC` args).
- Task 2 verification (2026-12-03): evaluator table 47/47 against the
  library copy (and the words table byte-identical to the old tool copy);
  5,377 frames before vs after byte-identical (0 failures; same lib/tui.sh
  snapshot for both); `--list` before/after differs only in version and
  live task times, lone copy rc 0 with the note line; Alpine busybox crond
  33/33 and Debian cron 40/40 live checks (incl. ssl's `sc_*` job via the
  library), both daemons fired an every-minute job the tool wrote;
  Windows Task Scheduler round trip with a `\cli-toolbox-t2d-TEST` task
  15/15 (created, ran, disabled/enabled, start time changed, deleted —
  none left); `--help` 16 lines.
- Pausing a crontab job prefixes `#~ ` (the line comes back byte for byte);
  a job behind a plain `#` is recognised as "commented" and can be resumed.
- Crontab writes start from the scanned lines and are refused when
  `crontab -l` changed since; every write is backed up (10 kept, identical
  consecutive backups collapsed); never `crontab -r`.
- Disabled systemd timers are unloaded, so the scan also reads
  `list-unit-files`; static timers are started/stopped, not enabled.
- Windows `/Change` asks for a password; "Interactive only" tasks get `/IT`
  and an empty answer (verified: logon mode stays interactive).
- Keys: `U` (restore) because `u` is "uninstall"; `x` run now; `N` next-run
  calculator; `E` the whole crontab.

## Next step

One live run in a real terminal (cannot be done headlessly): Windows
Terminal and mintty (Task Scheduler sheet: `i` with a password-protected
account task, `e`, `x`), a Linux host with systemd (user timers with a
real user manager, `L` journal follow and Ctrl-C back, `E` with the real
editor), and macOS (`/bin/bash` 3.2, crontab with and without Full Disk
Access, launchd agents load/unload/kickstart).

---

## How to verify (repeatable)

1. Fast checks and the portability audit from AGENTS.md §6, plus
   `./cli.sh cron --help` and `./cli.sh cron --list` (also from a lone
   copy of the folder: rc 0).
2. Evaluator: compare `ce_runs EXPR 5 "2026 12 02 14 37"` for 36
   expressions with an independent brute-force reference (a Python
   minute-stepper), and check 11 invalid expressions are refused.
3. Frames: source `run.sh`, set `SETTINGS_FILE`, `TUI_TITLE`/`TUI_DWG`/
   `COLOR_MODE`, `detect_colors`, `make_blanks`; build fixture lines with
   `jl` (N, K, D, E, X, V, J, S, T, W) and `cl_parse`/`cl_warn`/
   `cl_sched_info`, `scan_apply`, `LOADED=1`; per sheet `build_list` +
   `render`; widths 40–200 × heights 8/16/24/40 × 4 sheets × 3 color
   depths × plain/help/settings/search/no-results/toast/busy/last/mid/
   system tasks, plus the win/none/denied/empty/loading states; replay.
4. Live (throwaway containers only, never this machine's crontab): source
   `run.sh`, stub `init_term`/`restore_term`, `on_return` = synchronous
   scan, feed answers with `< <(printf …)`; Debian (`cron`), Alpine
   (`busybox crond`), `jrei/systemd-debian:12` (`--privileged
--cgroupns=host`) for timers. Windows: only a task named
   `\cli-toolbox-cron-TEST`, deleted at the end.

**Latest results (2026-12-02, Windows 11 Git Bash bash 5.3; Debian 12
cron 3.0; Alpine 3 busybox; systemd 252):** syntax, `check-theme` (127
shared functions, 11 entries), portability and CRLF greps clean; evaluator
47/47; frames 5,377, 0 failures; Debian 40/40, Alpine 33/33, both daemons
fired an every-minute job written by the tool; systemd 14/14; Windows Task
Scheduler 15/15; ssl after the `lib/sched.sh` move: 1,764 frames, 8/8 job
checks in Alpine (real openssl renewal by the job's own command), a TEST
task on Windows.

## Known limitations

- Next runs are local time; `CRON_TZ` and DST jumps are not modelled.
- launchd agents are only listed by reading the plists (`StartInterval` /
  `StartCalendarInterval`); never run on a Mac.
- systemd user timers were not exercised (no user manager in the test
  container); the code path is the same with `--user`.
- Windows: changing another account's task needs that account's password;
  system tasks are listed and can be run/disabled, never deleted.
- System cron files are edited as root through `sudo -e`; the tool checks
  them afterwards but does not stop an invalid save.
