# Backup Manager — Work Plan

For the `backup` tool (`tools/backup/`), drawing number `BAK-016`. Workflow
per [../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in the root
[PLAN.md](../../PLAN.md) Task 1.

**Files:** `run.sh`, `tool.conf` (name=Backup, desc=Backup jobs for folders
and databases: run, schedule, verify, restore), `jobs.conf` (job
definitions, git-ignored), `settings.conf`, `PLAN.md`.

---

## Status at a glance

| # | Task | Status |
| --- | --- | --- |
| 1 | Build the backup tool | queued |

## Goal

Define backup jobs (folders, or databases through their dump tools), run
them now or on a schedule (shared scheduler helpers from the cron task),
keep a retention policy, verify archives, and restore a whole snapshot or a
single file — with plain, standard formats (`tar.gz`, `.sql.gz`) so backups
are usable without this tool.

## Job schema (`jobs.conf`, one per line, `|`-separated, documented)

`id | type(folder|postgres|mysql|sqlite|redis) | source | destination dir |
schedule (cron expr or "manual") | keep (count) | excludes (;-separated) |
options (compress level, rsync mode, pre/post hook)`

## Sheets

| # | Sheet | Rows | Detail |
| --- | --- | --- | --- |
| 01 | JOBS | jobs | source, destination (free space there), schedule in words + next run, last run result/size/duration, retention, scheduler installed? |
| 02 | SNAPSHOTS | archives of the selected job (`<id>-YYYYmmdd-HHMMSS.tar.gz`), newest first | size, age, file count (from the manifest written at backup time), verified? |
| 03 | LOG | `backup.log` lines (state dir) | |

## Keys

`i` new job (wizard: type, source with existence check, destination,
excludes presets — node_modules, .git, caches —, schedule preset, keep N),
`e` edit, `d` delete job (snapshots kept unless also confirmed), `Enter`
run now (background with spinner via `quick`; big ones in the open
terminal with progress), `t` schedule on/off (installs/removes the
cron/Task Scheduler line), `V` verify (`tar -tzf` / `gzip -t`, manifest
compare), `U` restore (whole snapshot to a chosen dir — never over the
source without typing its path; single file by path filter), `x` apply
retention now (lists what goes), `v` list archive contents in a pager, `L`
log, `r`, `/`.

## Advanced

- Runner is a non-interactive flag `run.sh --run <id>` (like ssl
  `--renew-due`) that works without the library, writes
  `<archive>.manifest` (paths + sizes) and appends to the log; exit code
  reflects failure; optional `post` hook (e.g. upload with rclone).
- Folder mode `rsync` (when present) for incremental mirror backups with
  `--link-dest` hard-link snapshots; `tar` otherwise.
- Databases: `pg_dump -Fc`, `mysqldump --single-transaction`, `sqlite3
  .backup`, `redis-cli --rdb`; credentials from the tools' own files
  (`~/.pgpass`, `~/.my.cnf`), never stored in `jobs.conf`.
- Free-space precheck at the destination; lock file per job so scheduled
  and manual runs never overlap.

## Steps

- [ ] 1. jobs.conf schema + parser + JOBS sheet.
- [ ] 2. `--run` runner (tar + manifest + retention + lock + log).
- [ ] 3. Scheduling via the shared helpers; SNAPSHOTS + verify + restore.
- [ ] 4. Database job types; rsync link-dest mode.
- [ ] 5. Verify + docs, clear task.

## How to verify

Scratch source/destination trees: run, verify, corrupt-detect, retention,
restore whole and single file (byte compare), lock overlap; database dumps
in postgres/mysql containers; schedule install/remove with a TEST id;
frame sweep.

## Known limitations (expected)

No encryption built in (pipe through `gpg` via the post hook);
Windows `rsync` usually absent (tar mode).

## Next step

Queued after `git`.
