# Scheduler (cron) — Work Plan

For the `cron` tool (`tools/cron/`), drawing number `CRN-010`. Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in the root
[PLAN.md](../../PLAN.md) Task 1.

**Files:** `run.sh`, `tool.conf` (name=Cron, desc=Scheduled jobs: crontab,
timers, launchd and Task Scheduler), `settings.conf`, `PLAN.md`.

---

## Status at a glance

| # | Task | Status |
| --- | --- | --- |
| 1 | Shared scheduler helpers out of `tools/ssl/run.sh` into `lib/` | active |
| 2 | Build the cron tool | active |

## Goal

List, create, edit, pause, run now and inspect every scheduled job the user
owns (and system ones read-only, or with sudo), across crontab (user +
`/etc/crontab` + `/etc/cron.d`), systemd timers, launchd agents and Windows
Task Scheduler, with human-readable schedules and next-run times.

## Sheets

| # | Sheet | Rows | Detail |
| --- | --- | --- | --- |
| 01 | CRONTAB | user crontab lines (jobs, `@reboot`, env lines shown in the detail) | schedule in words ("every day at 03:17"), next 3 runs (pure-bash cron expression evaluator: minute/hour/dom/month/dow, ranges, steps, lists, names, `@daily` etc.), command, enabled (commented with the tool marker `#~ `), tag/comment, last output if logged |
| 02 | SYSTEM | `/etc/crontab`, `/etc/cron.d/*`, `/etc/cron.{hourly,daily,weekly,monthly}` | owner user, file, read-only unless `S` (sudo edit) |
| 03 | TIMERS | systemd timers (`list-timers --all`), launchd jobs with `StartCalendarInterval`/`StartInterval` in user dirs | next/last, unit, result |
| 04 | WINDOWS | Task Scheduler (`schtasks /Query /FO CSV /V`), user tasks first, `\Microsoft\` hidden by default (`p` shows) | trigger, next run, last result code + meaning, action |

## Keys

`i` new job (wizard: preset — every N minutes / hourly / daily at / weekly
on / monthly / on reboot / custom expression — then command, working dir,
log-to-file option `>> ~/.local/state/cron-toolbox/<id>.log 2>&1`, tag),
`e` edit (form, or raw line in `$EDITOR`, validated), `t` pause/resume,
`d` remove, `x` run now (in the open terminal with the job's env: `SHELL`,
`PATH` from crontab, `cd`), `L` view the job's log, `C` duplicate, `v`
view raw, `S` sudo mode for SYSTEM, `r`, `/`.

## Advanced

- Expression validator + preview of the next 5 run times before saving;
  warnings: `%` unescaped in crontab, relative paths, missing executable,
  no `PATH` line (cron's PATH is minimal), DOM+DOW both set (OR semantics).
- Crontab writes: read with `crontab -l`, edit lines, write through
  `crontab <tempfile>`, backup copy in the tool's state dir, never `crontab
  -r`.
- Windows: create with `schtasks /Create` (same quoting as ssl's job, Git
  bash wrapper via `bash.exe -lc`), enable/disable `/Change /ENABLE|/DISABLE`,
  run `/Run`, delete `/Delete /F`.
- macOS: crontab may need Full Disk Access — detect the "Operation not
  permitted" error and explain; offer a launchd agent instead.

## Steps

- [x] 1. Extract ssl's crontab/schtasks install/remove into shared helpers
      (`lib/sched.sh`, sourced only on paths that need it; ssl `--renew-due`
      must keep working without the library — keep its minimal copy if
      needed and record why, per invariant 3).
- [x] 2. Cron expression parser + next-run evaluator (pure bash, tested
      against a table of expressions).
- [ ] 3. CRONTAB sheet + wizard + edits.
- [ ] 4. SYSTEM, TIMERS, WINDOWS sheets.
- [ ] 5. Verify + docs, clear task.

## How to verify

Evaluator table test (30+ expressions vs precomputed times); crontab
round-trip in an alpine container (busybox crond); schtasks create/run/
disable/delete with a `cli-toolbox-cron-TEST` task on this host (deleted
after); frame sweep.

## Known limitations (expected)

Next-run times are computed in local time without DST edge handling;
launchd jobs verified by reading.

## Next step

Start with step 1 (`disk` is done; root PLAN.md Task 1 order).
