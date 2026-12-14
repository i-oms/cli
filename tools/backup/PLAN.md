# Backup Manager — Work Plan

For the `backup` tool (`tools/backup/`), drawing number `BAK-016`. Workflow
per [../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in the root
[PLAN.md](../../PLAN.md) Task 1. The tool's contract (jobs.conf schema,
runner, manifest, verify, schedules, restore guards) is AGENTS.md §5p — until
the coordinator merges it, that text lives in `HANDOFF.md` in this folder.

**Files** (all in this folder)

| File            | Role                                                                                        |
| --------------- | ------------------------------------------------------------------------------------------- |
| `run.sh`        | The TUI (`./cli.sh backup`), `--list`, `--run ID`, `--verify ID [FILE]`, `--help`           |
| `tool.conf`     | Module metadata: name, description, entry                                                   |
| `jobs.conf`     | Backup jobs, one per line (created on first save, git-ignored)                              |
| `state/`        | `backup.log`, `<id>.last`, `locks/`, `verify.list`, `sched-<id>.sh` launchers (git-ignored) |
| `settings.conf` | UI preferences (created on first change, git-ignored)                                       |
| `HANDOFF.md`    | Doc text for the coordinator to merge (deleted after the merge)                             |
| `PLAN.md`       | This file                                                                                   |

---

## Status at a glance

| #   | Task                 | Status |
| --- | -------------------- | ------ |
| —   | No outstanding tasks | —      |

## Next step

One live run in a real terminal (cannot be done headlessly): Windows Terminal
and mintty, macOS with `/bin/bash` 3.2 (bsdtar, BSD `df`/`du`, cron with Full
Disk Access) and a Linux host. Check the wizard end to end, `Enter` (spinner,
toast) and `R` (progress, Enter back), `U` with a pattern, `t` installing a
real schedule and its first scheduled run, mouse and resize between full and
compact.

## Decisions

- Snapshots are plain standard files (`.tar.gz`, rsync folders, `.dump`,
  `.sql.gz`, `.sqlite.gz`, `.rdb.gz`) plus a text `.manifest`, so a backup is
  usable without this tool.
- The runner is a separate process (`bash run.sh --run ID`) for every path:
  the scheduler, `Enter` (through `quick`) and `R`. One code path, and its
  `EXIT` trap releases the lock.
- Everything above the "The TUI" banner in `run.sh` is library-free
  (`bk_*`), so `--run`/`--verify`/`--list` work from cron, Task Scheduler and a
  lone copy. Since root PLAN Task 2 (2026-12-03) the cron evaluator is the
  shared one in `lib/sched.sh` (`ce_*`, the cron tool's); `bk_cparse` /
  `bk_cnext` are thin wrappers keeping this tool's outputs and messages, and
  `bk_cwords` stays as this tool's short phrasing. A lone copy checks a
  schedule's shape only and shows no next run; Windows `C:\` paths then stay
  as written (`bk_unwin` → the library's `sc_unwin`).
- Windows: Task Scheduler can express every-N-minutes, hourly, daily,
  weekly-on-days and monthly-on-a-day (`sc_win_sched` in `lib/sched.sh`);
  other expressions are refused with the reason. A `/TR` over 255
  characters goes through `state/sched-<id>.sh` (`sc_win_tr`; the launcher
  now quotes every argument).
- Task 2 behaviour change: the old local evaluator treated only `*` and
  `*/1` as an unrestricted day field, so `0 0 */2 * 1` ran on odd days OR
  Mondays; the shared one follows Vixie cron (odd days AND Mondays), which
  the brute-force reference confirms. 83 of 85 cases (next runs, errors,
  Task Scheduler args, path conversion) are unchanged; those two changed.
- Task 2 verification (2026-12-03): 3,288 frames before vs after
  byte-identical (0 failures); runner suite 24/24 before and after; TUI
  suite 25/26 before and after (the one miss is the same timing check —
  the `cli-toolbox-t2d-TEST1` task did run the backup, logged ok, but
  after the 150 s wait on a heavily loaded host; the task was removed);
  Alpine with busybox tools, rsync, local postgres/mariadb/redis clients
  and a real crond 26/26 (scheduled backup fired, stale schedule
  detected, lone `--list` / `--run`); lone copy on Windows `--list` and
  `--run` rc 0.
- Database passwords are never stored; `docker:` sources read them from the
  container's environment inside the container.

## How to verify (repeatable)

1. Fast checks + portability audit (AGENTS.md §6), `./cli.sh backup --help`,
   `./cli.sh backup --list` (rc 0 with no jobs), and `--list` from a lone copy
   of the folder.
2. Frame sweep: source `run.sh`, feed `scan_apply` fixture lines (`N|`, `S|`,
   `J|line|id|type|src|dest|sched|keep|excl|opt|bad|raw` with `¦` for `|` in
   raw, `X|i|words|next`, `I|i|on|stale|off|na|sched`, `T|i|rc|when|ago|dur|
kb|path|msg`, `K|i|pid`, `D|i|freekb`, `P|i|path|kb|files|ver|msg`,
   `G|when|id|status|msg`), widths 40–200 × heights 8/16/24/40 × 3 sheets ×
   3 color depths × plain/help/settings/search/no-results/toast/busy/last/
   empty, replay with `check_frames.py`.
3. Runner suite on scratch trees with `--jobs`/`--state` (never real data):
   run, excludes, verify, truncated and flipped-byte archives, retention,
   lock (hold it with a long-lived pid; the host may be slow), free space
   (`min_free` huge), destination inside source, restore byte compare.
4. TUI actions: source `run.sh`, stub `init_term`/`restore_term`/`page`,
   `on_return` = synchronous scan, answers via `< <(printf …)`; answer `n`
   to every "Install the schedule now?" except for `TEST*` job ids.
5. Containers named `cli-backup-*` on a `cli-backup-net` network: postgres,
   mariadb, redis for `docker:` sources; an alpine runner (bash, rsync,
   sqlite, postgresql-client, mariadb-client, redis, busybox crond) for
   rsync link-dest, local clients and a real crontab run. Remove them after.

**Latest results (2026-12-03, Windows 11 Git Bash bash 5; alpine 3 busybox
bash 5; postgres 16, mariadb 11, redis 7 containers):** `bash -n`,
`check-theme` (ok, 128 shared functions), portability and CRLF greps clean;
`--help` 16 lines; `--list` rc 0 (no jobs, and from a lone copy). Frames
3,288 + 48: 0 failures. Runner suite 24/24 (after a test-only fix). TUI
suite 25/26, plus the one timing miss checked by hand: the Task Scheduler
task `cli-toolbox-backup-TEST1` did run the backup (rc 0, 47 s on the
loaded host — after the test's 60 s wait) and was removed with its
launcher; no `cli-toolbox-backup*` task remains. Database round trips: pg
dump/verify/restore 500 rows, mariadb 300 rows, redis RDB, damaged dump
detected, live-db guard, retention. Alpine 26/26: rsync link-dest (same
inode), rsync verify catches a missing file, local pg/mariadb/redis/sqlite
dumps + verify, sqlite restore, crontab install keeps the user's line,
crond fired a scheduled backup, stale schedule detected and fixed, lone
`--list`/`--run`. Bugs found and fixed while testing: jobs.conf edits always
failed (the write block ended in a false test), the in-container mysql
restore passed the user twice, `C:/` paths in jobs.conf were rejected, Task
Scheduler's 261-character `/TR` limit, same-second snapshot name clash.

## Known limitations

- No encryption built in: pipe the snapshot through `gpg` in a `post` hook.
- Windows: `rsync` is usually absent (tar mode); Task Scheduler cannot run
  arbitrary cron expressions (month limits, ranges of hours with steps).
- Reading root-owned folders (e.g. `/etc`) needs the job to run as root; the
  tool does not elevate a backup.
- Redis restore only writes the RDB file; loading it means stopping redis and
  replacing its `dump.rdb` (the tool prints the steps).
- Free-space check is an estimate (last size × 1.25, or half the source the
  first time) plus `min_free`.
- Next-run times are local time without DST edge handling.
- Not verified: macOS, a real TTY, `pg_dump` over TCP with `~/.pgpass` from
  Windows, very large trees (timing).
