# AGENTS.md: the `backup` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5p). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5p. The `backup` tool

Entry: `tools/backup/run.sh` (`./cli.sh backup`, or directly). Drawing number
`BAK-016`. Flags: `--list`/`-l`, `--run ID [-v]` (the runner the scheduler
calls), `--verify ID [FILE]`, `--jobs FILE` / `--state DIR` (also
`BACKUP_JOBS` / `BACKUP_STATE`), `--trust` (below), `--help`/`-h` (header lines 5–21). No TTY →
`--list`. `--list`, `--run` and `--verify` need neither a TTY nor
`lib/tui.sh`: everything above the "The TUI" banner in `run.sh` is
library-free (`bk_*`), so a lone copy of the folder and the scheduler both
work. `BACKUP_MIN_FREE_MB` (default 10) is the default free-space margin.

**Actions without the TUI** (`cli_verb`, docs/dev/dispatcher.md): `run JOB`,
`verify JOB [SNAPSHOT]`: `bk_run` / `bk_verify`, as `--run` / `--verify`, but a
dry run exits 0. `--jobs` / `--state` go before the verb.

**jobs.conf** (one job per line, `|`-separated, blank lines and `#`
comments ignored, CR stripped; the tool writes a commented schema header
when it creates the file): `id | type | source | destination | schedule |
keep | excludes | options`. `id` = `[A-Za-z0-9][A-Za-z0-9._-]*` (≤ 40,
unique); `type` = `folder|postgres|mysql|sqlite|redis`; `destination`
absolute (Windows `C:\x` / `C:/x` are normalized fork-free to `/c/x`);
`schedule` = `manual`, 5 cron fields or `@hourly|@daily|@midnight|@weekly|
@monthly|@yearly` (`@reboot` refused); `keep` = count, 0 = all; `excludes`
`;`-separated tar/rsync patterns; `options` `;`-separated `mode=tar|rsync`,
`level=1-9`, `min_free=MB`, `user=NAME`, `pre=PATH`, `post=PATH` (hooks get
`id snapshot`). A bad line is kept and listed with its reason (coral), never
dropped. Writes rewrite only the job's line, through a temp file + `mv`, and
are refused when that line changed since it was read.

**Runner** (`bk_run`): path fix for cron/Task Scheduler (`/usr/local/bin`,
`/opt/homebrew/bin`, `/usr/bin`, `/bin`, `/mingw64/bin` appended) → lock
(`state/locks/<id>.lock/active`, append-ordered pid log: the earliest live
pid owns the job, cleared on unlock; a live legacy `<id>.lock/pid` is still
honoured, stale = pid gone) → source checks (missing source, destination
inside source — `bk_inside`, on paths resolved by `bk_real`, case ignored on
Windows/macOS; the restore guard's `inside` uses it too) → free space (`df
-kP` of the nearest existing folder ≥ last snapshot × 1.25, or ½ the
source's `du -sk` the first time, + `min_free`) → `pre` hook → write
`.<id>-<ts><ext>.part` → rename → manifest → retention (oldest beyond
`keep`, only after success) → `post` hook → `state/<id>.last`
(`rc|epoch|when|secs|kb|path|msg`, rc 0 ok / 10 warnings / else failed) +
`state/backup.log` (`when|id|status|msg`). Exit 0 ok/warnings, 1 failed, 2
unknown id or bad line, 3 already running, 4 not enough space. Snapshot
names have one-second resolution; a clash waits for the next second.
Folder: `tar -C parent -cf - [--exclude…] base | gzip -N` (GNU, bsdtar and
busybox tar), tar rc 1 = warnings; then the archive is read back (`gzip -dc
| tar -tf -`) for the manifest. `mode=rsync`: `rsync -a --delete
--link-dest=<newest snapshot dir>`; rc 23/24 = warnings. Postgres `pg_dump
-Fc -w`; MySQL `mysqldump|mariadb-dump --single-transaction --routines
--triggers` (no `--databases`, so a restore can target any name); SQLite
`sqlite3 .backup` (never `cp` of a live file); Redis `redis-cli --rdb`.
`docker:CONTAINER/db` sources run the client inside the container through
`bk_dk` (MSYS path conversion off); MySQL reads the password from the
container's `MYSQL_ROOT_PASSWORD`/`MARIADB_*` env into `MYSQL_PWD`, never
argv.

**Imported hooks** (BAK-13). `toolbox import` (`ex_hooks`, `lib/export.sh`) writes
`state/hooks.unconfirmed` in this folder (wherever `--state` points) before it replaces a
`jobs.conf` with hooks. The file lists the hooks that were here **before**; while it exists
`bk_run` refuses a job with any other `pre=` / `post=` (exit 1, logged as failed; never run
without its hook), and `--check`, the list and the detail pane say so. A list of what may run, so that a
line the two parsers read differently is blocked, not run. `--trust` or `T` shows the jobs, asks and removes
it, unless the jobs or the marker changed meanwhile. Hooks written by hand need no
confirmation without an import.

**Manifest** (`<snapshot>.manifest`): `# cli-toolbox backup manifest v1`,
`id=`, `type=`, `mode=`, `source=`, `created=`, `cksum=<crc> <size>`
(archives), `files=N`, `--`, then one stored path per line. **Verify**
(`bk_verify_file`): cksum vs manifest first, then per kind (gzip -t + full
tar listing with the count compared; `pg_restore -l` locally or in the
container, else the `PGDMP` header; `-- Dump completed` tail; sqlite
`integrity_check`; `REDIS` magic; rsync = every manifest path exists).
Results append to `state/verify.list` (`name|ok|bad|epoch|msg`, last wins).

**Schedules.** `lib/sched.sh`'s cron evaluator (the cron tool's, Vixie
rules: a day-of-month or weekday field that starts with `*` — also `*/N` —
counts as unrestricted, so DOM and DOW are AND-ed; only two explicit
lists are OR-ed) gives the next run in the scan; `bk_cparse`/`bk_cnext`
are thin wrappers that keep this tool's outputs (`BC_EXPR`, `BC_NEXT`,
`BC_NMIN`) and messages ("bad minute \"61\"" …, mapped from `CE_ERR`).
`bk_cwords` stays here: it is this tool's short phrasing ("daily at
02:30", "weekdays at 02:30"), not an evaluator. Install goes through
`lib/sched.sh`: crontab `sc_cron_put cli-toolbox-backup-<id> "<expr>"
"<bash run.sh --run id …>"`; Windows `sc_win_sched` maps the expression to
`schtasks` args (anything else is refused with the reason) and
`sc_win_tr` swaps a `/TR` over 255 characters (long `--jobs`/`--state`
paths) for a launcher `state/sched-<id>.sh`. Paths in `jobs.conf` go
through `sc_unwin` (via `bk_unwin`). A lone copy (no `lib/sched.sh`)
still runs `--run`, `--verify` and `--list`: schedules are then only
checked for their shape (5 fields, `manual`, an `@` keyword), show no next
run, and Windows `C:\` paths stay as written. The scan reads `crontab -l`
once (and compares the installed schedule → `stale`) or `schtasks /Query
/FO CSV` once.

In a dry run or read-only mode (DESIGN.md §6) `--run` makes nothing, logs
`skipped` and exits 1, so a scheduled job shows as not done; `bk_gate` reads
both variables itself in a lone copy.

**TUI.** Sheets jobs / snapshots (of `SJ`, the job last selected on sheet 01) / log. `IDLE_EVERY=1` + `sheet_idle`: while any job's lock is held, a
rescan every 5 s shows its end. `Enter` runs through `quick` (background,
spinner); `R`, restores, deletes, retention and the job form run on an action screen.
Restore verifies first; folder restores default to
`<dest>/restore-<id>-<ts>`, pattern restores use the manifest + `tar -T`;
`guard_source` demands the source path typed when the target is the source,
inside it, or a parent of it. Database restores default to `<db>_restore`
(names `[A-Za-z0-9_]`), the live name needs typing.

**Detail pane** (scrolls, `det_trim`). Jobs: `det_sub` sections schedule /
runs / snapshots; `room` (free space at the destination ÷ the last
snapshot's size), a `det_strip` of the job's runs from `backup.log` (ok
mint, warn amber, failed coral, skipped dim; `J_STRIP`, built once in
`scan_apply` from the 300 log rows it already reads), retention as a meter
(snapshots / keep, amber when over), and a size sparkline over the
snapshots (`J_HIST`, oldest first). Snapshots: the change against the one
before and `det_bars` of up to seven of the job's snapshots around the
selected one (accent). Log: the job's run strip. No new reads or forks.

Verified (2026-12-03): Windows Git Bash — scratch runner suite 24/24
(run, manifest, excludes, verify, truncated + flipped-byte detection,
retention, lock refusal rc 3 + stale lock, free-space refusal rc 4 with no
partial left, destination-in-source refusal, unknown id, whole restore
byte-identical, `--list`), TUI action suite (wizard, guards, edit +
freshness refusal, pattern restore byte-identical, restore-over-source
guard, damaged snapshot caught before restore, delete, prune, duplicate,
job delete with typed id, bad line), a Task Scheduler task
`cli-toolbox-backup-TEST1` created → `/Run` → backup made → removed;
docker: sources against throwaway postgres 16 / mariadb 11 / redis 7
containers — dump, verify, damaged-dump detection, restore round trips (500
/ 300 rows, RDB file), live-db guard. Alpine (busybox tar/gzip/df/du, bash
5): 26/26 — rsync link-dest (same inode for unchanged files), rsync verify
catches a missing file, local pg/mariadb/redis/sqlite clients, sqlite
restore, crontab install keeps the user's line, a real `crond` fired the
job, stale-schedule detection + reinstall, lone-folder `--list`/`--run`.
Frames: 3,288 + 48, 0 failures. Not verified: macOS (bsdtar, BSD `df`,
launchd-less cron with Full Disk Access), a real TTY, `pg_dump` over TCP with
`~/.pgpass` from Windows, very large trees (timing).

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. JOBS: last and next run, snapshots kept /
limit, type. SNAPSHOTS: file count and name.
