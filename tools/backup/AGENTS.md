# AGENTS.md: the `backup` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5p). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5p. The `backup` tool

Entry: `tools/backup/run.sh` (`./cli.sh backup`, or directly). Drawing number
`BAK-016`. Flags: `--list`/`-l`, `--run ID [-v]` (the runner the scheduler
calls), `--verify ID [FILE]`, `--drill ID` (below), `--jobs FILE` / `--state DIR` (also
`BACKUP_JOBS` / `BACKUP_STATE`), `--trust`, `--copy ID [NAME]`, `--fetch ID [NAME]`, `--ping ID`,
`--report [--json]`, `--pitr ID` (all below), `--run ID --now` (ignores `window=`),
`--help`/`-h` (header lines 5–27). No TTY →
`--list`. `--list`, `--run`, `--verify` and `--drill` need neither a TTY nor
`lib/tui.sh`: everything above the "The TUI" banner in `run.sh` is
library-free (`bk_*`), as are `store.sh` (the options after field 8: encryption, copies,
age classes, limits, telling) and `engine.sh` (restic / borg, volume and config jobs, the
3-2-1 report, the point-in-time check) and `types.sh` (jobs of a whole server, mongodb,
elastic, wsl), which `run.sh` sources; so a lone copy of the folder and the scheduler both
work. `BACKUP_MIN_FREE_MB` (default 10) is the default free-space margin,
`BACKUP_DRILL_MIN` (240) ends a drill that takes longer, `BACKUP_FULL_DAYS` (14) is when
`--check` warns of a full destination. `BACKUP_VERIFY_DAYS` (0 = off): below, "Never checked".

Free space and mount points come from `ut_free` (`lib/util.sh`): a lone copy of the folder does not know
them, so there the free-space check and the "not mounted" refusal are left out.

**Actions without the TUI** (`cli_verb`, docs/dev/dispatcher.md): `run JOB`,
`verify JOB [SNAPSHOT]`, `drill JOB`, `copy JOB [SNAPSHOT]`, `fetch JOB [SNAPSHOT]`: as the flags
of the same names, but a dry run exits 0. `--jobs` / `--state` go before the verb.

**jobs.conf** (one job per line, `|`-separated, blank lines and `#`
comments ignored, CR stripped; the tool writes a commented schema header
when it creates the file): `id | type | source | destination | schedule |
keep | excludes | options [| key=value]…`. `id` = `[A-Za-z0-9][A-Za-z0-9._-]*` (≤ 40,
unique); `type` = `folder|postgres|mysql|sqlite|redis|volume|config|mongodb|postgres-all|mysql-all|elastic|wsl`
(source forms: `ty_check`); `destination` absolute, for elastic `-` (Windows `C:\x` / `C:/x` are normalized fork-free to `/c/x`);
`schedule` = `manual`, 5 cron fields or `@hourly|@daily|@midnight|@weekly|
@monthly|@yearly` (`@reboot` refused); `keep` = count, 0 = all; `excludes`
`;`-separated tar/rsync patterns; `options` `;`-separated `mode=tar|rsync`,
`level=1-9`, `min_free=MB`, `user=NAME`, `pre=PATH`, `post=PATH` (hooks get
`id snapshot`), `drill=daily|weekly|monthly|DAYS`, `drill_query=SELECT …`,
`drill_space=unchecked`, `mount=PATH|no`. The last four are read by `bk_seg`
(spaces around a part are fine; `bk_opt` keeps its strict reading, so that no hook
starts to run that did not before) and judged by `bk_drill_conf`: a value or a
`drill*` / `mount*` key it does not know is the drill state "bad setting", never a bad
job line. A bad line is kept and listed with its reason (coral), never
dropped. Writes rewrite only the job's line, through a temp file + `mv`, and
are refused when that line changed since it was read. Before each write (and before `E`) the
file is copied to `state/jobs-<ts>.bak` (0600, newest 10); its mode stays. Nothing else
rewrites it, so an old file stays as it is until the user edits a job.

**Options after field 8** (`bk_xcheck`, `bk_x`, `store.sh`). One `key=value` per field, any
order. New options go here; the format itself needs no further change. Two readings:

- *Field 8 stays lenient*, as before: a key nobody knows is ignored, but `--check` (warn), the
  list and the detail pane name it (`bk_old_unknown`).
- *Fields 9 and up are strict*: unknown, doubled, empty or unusable makes a bad line, so the
  job does not run (exit 2, logged, `--check` crit). So does one of these names in field 8, and
  a field 8 name here. A backup without its encryption is not the backup that was asked for.

| Key | Value |
| --- | --- |
| `encrypt` | `age:FILE`, `age:age1…`, `gpg:FINGERPRINT` (40 / 64 hex), `gpg:FILE` (a public key), `pass:FILE` (0600) |
| `identity` | age private key file (0600), only to check and restore here |
| `copy`, `copy_keep`, `bwlimit` | `rsync:[user@]host:/folder` or `rclone:remote:folder`; count there; KB/s |
| `keep_daily` … `keep_yearly` | age classes beside `keep` (the newest N), which must be 1 or more |
| `engine`, `password` | `restic` or `borg`, folder jobs only; password file (0600) |
| `password`, `ca` | elastic: the password of `user=`, without `user=` an API key; the CA file. mongodb (not `docker:`) with `user=`: a `--config` file, `password: "…"` |
| `notify`, `notify_when`, `ping` | channel of `lib/notify.sh`; `problem` or `always`; `yes` |
| `timeout`, `window`, `outside` | minutes; `HH:MM-HH:MM`; `skip` or `wait` |
| `nice`, `ionice` | 0-19; `idle` or `low` |
| `image` | helper image of volume jobs |

`bk_xtail` carries these through every rewrite of a line (schedule, form, ping).

**Runner** (`bk_run`): path fix for cron/Task Scheduler (`/usr/local/bin`,
`/opt/homebrew/bin`, `/usr/bin`, `/bin`, `/mingw64/bin` appended) → lock
(`state/locks/<id>.lock/active`, append-ordered pid log: the earliest live
pid owns the job, cleared on unlock; a live legacy `<id>.lock/pid` is still
honoured, stale = pid gone) → source checks (missing source, destination
inside source — `bk_inside`, on paths resolved by `bk_real`, case ignored on
Windows/macOS; the restore guard's `inside` uses it too) → free space (`df
-kP` of the nearest existing folder ≥ last snapshot × 1.25, or ½ the
source's `du -sk` the first time, + `min_free`; `bk_dest_ready`, which also makes
the destination, after the mount check below) → `pre` hook → write
`.<id>-<ts><ext>.part` → rename → manifest → copy → retention (oldest beyond
`keep`, only after success) → `post` hook → `state/<id>.last`
(`rc|epoch|when|secs|kb|path|msg`, rc 0 ok / 10 warnings / else failed) +
`state/backup.log` (`when|id|status|msg`). Exit 0 ok/warnings, 1 failed, 2
unknown id or bad line, 3 already running, 4 not enough space, 5 outside its window. The
manifest is renamed before the snapshot, so a snapshot never appears without one. A signal
or the time limit ends in `bk_stop`: an unfinished snapshot goes; one that is complete stays and
the run ends with warnings. `bk_sweep` clears what killed runs left (at the destination
after a day). Snapshot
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

**Encryption** (`bk_enc`, `bk_dec`). The stream is encrypted before it reaches the destination
(`.age` / `.gpg` after the usual suffix). Public keys are enough to write, so a scheduled run
holds no secret. `bk_enc_ready` tries it out first: no program, no key or a key file that
others can change means no run. A second `tar` reads the archive through a pipe on its way,
since it cannot be read back without the key. sqlite and redis need a plain copy for a moment:
it lies in `state/.work.<id>` (0700), never at the destination; after SIGKILL or a power cut it
stays there until the next run of the job. The manifest then has no source and no names.
Without a private key, `verify` compares the checksum only (`sum` in `verify.list`, "checksum ok")
and a drill is "not drilled". A drill and a test restore write plain files. Scheduled checks
take only age keys without a passphrase; the restore screen may ask (`CR_ASK`).

**Copies** (`co_*`). Order of a run: snapshot, check (age classes), copy, retention, `post`. Upload
as `.<name>.part`, compared there (`cksum` over ssh; rclone: a hash the storage keeps, else read
back), then renamed, manifest first. `state/<id>.remote` lists what arrived; retention there
touches only these names, and only for the same target. `state/<id>.up` names a broken upload, which
the next one removes. A name that is there with other content is left alone. A failed copy gives
warnings (rc 10) and no ping; nothing is removed there. `--fetch` brings one back and checks it. ssh runs
with `BatchMode`; host keys and rclone remotes are the user's to set up. No `:` starts an
rclone path and no `,` is in it (connection strings can name commands).

**Age classes** (`BK_KEEP_AWK`, `bk_plan_of`). Each class counts periods with a good snapshot, newest
first, and keeps the newest of each; `keep` counts the newest good ones. Good = the last check
was `ok` or `sum` and it is not in `state/<id>.small`. Unchecked, damaged, too small and
future-dated ones fill no slot, are never removed and are shown as such (`c` previews every
snapshot with its reason). Nothing goes unless a good one stays. Days are those in the
name. Without classes `keep` works as before, except: when every kept one was found damaged,
the newest good one stays too. borg counts classes after `keep`, so it may keep more.

**Engines** (`en_*`). A repository of restic or borg 1.x in the destination (local only), made
on the first run and only in an empty folder; a lost one is never made anew when
`state/<id>.snaps` is filled. Tag `toolbox-<id>` + host, or archives `<id>@<host>-<ts>`;
`forget` / `prune` look at these only, after `check`, and not after an
incomplete or far smaller run. Snapshots stand in the lists as `restic:/<id>-<ts>.<short id>`, which is no path.
Single ones cannot be deleted here. Verify reads all data; a drill counts files.

**volume / config** jobs. Volume: `tar` in a helper container (`--network none`, read-only,
image pinned by digest, pulled when missing; `image=` names another); restore only into a new
volume, or a folder. Containers that write meanwhile are not stopped. Config: the folder plus
`toolbox-config/` (packages, crontabs, enabled units, `toolbox export`); 0600; needs GNU tar or
bsdtar, busybox cannot join two folders and the run is refused.

**Whole servers** (`postgres-all`, `mysql-all`; `al_*`, `types.sh`). One `.tar.gz` (0600) with
`toolbox-databases/<db>.dump` or `.sql.gz` per database, made by the same `bk_dump_cmd` as the
single jobs, and `globals.sql` (`pg_dumpall --globals-only`) or `accounts.sql` (`SHOW CREATE USER`,
`SHOW GRANTS`). Accounts that the login may not read give a warning, a database that cannot be
dumped fails the run. One account the server cannot show (`''@'host'` of `mariadb-install-db`) is named in the
warning and the others are kept: a line of SQL per account, so the error's line number tells which. `databases.sql`
has the `CREATE DATABASE` of each (character set, used by the restore). `al_scope` reads `SHOW GRANTS`: without
SELECT on `*.*` a warning that only visible databases are in it; without EVENT, and for Postgres roles without
passwords, `info` in the run's message (no warning: on hosted servers that is every run). `--events` is given only
when the database has some (`my_events`), because it needs a right of its own. The single dumps lie beside the snapshot, or in the closed work folder when
the job encrypts, until the tar is done. `excludes` leaves databases out. The dumps are one after the other: each is
consistent in itself, not with the others. Restore: one database through `restore_db`, or the
files; the accounts file is never run by the tool. A drill restores each in turn (`dr_all`), without events
(`dr_my_text`): they would run on the live server.

**mongodb** (`mg_*`). `mongodump --archive --gzip`, in the container or locally. It ends well for a
database that is not there, so the run counts the collections it names; a whole server without `admin.*` in it is a warning (few rights).
A restore reads mongorestore's last line: nothing restored, or documents refused, is an error. No `--oplog`: not a point
in time of a replica set under writes. Verify: gzip and the archive's first bytes. Restore always
asks for the typed name, since existing collections are dropped and the tool cannot list them;
never into admin, config, local. Drill: `mongod` from the container's own image, without a
network; only for `docker:` sources.

**elastic** (`el_*`, `EN_KIND=elastic`: it runs through the `en_*` functions). The server writes `<id>-<ts>` into a repository
that is registered there; the tool never registers one. Names, states and ownership (metadata
`toolbox_backup=<id>@<host>`) come from the repository, kept in `state/<id>.snaps`; retention touches only those, and asks the repository again right
before it decides (`el_keep`): others delete snapshots too. A cut run asks the server to
DELETE its snapshot, which on a slow repository ends later than the run. The login goes to curl on stdin, over https only
(http for localhost, and never through a proxy). On Windows `ca=` adds `--ssl-revoke-best-effort`: a private CA has no
revocation address; the chain is still checked. Verify is the server's record plus `_verify` (`rec` in
`verify.list`, "record ok"): the data was not read, so age classes count by the state SUCCESS and the 3-2-1
report does not take it for a check. No answer, 401, 403, 429 or 502-504 is "not checked" (exit 2, not in `verify.list`). No drill, and `drill=` is a bad setting: it would fill the live cluster. Restore:
under a new beginning that no index has, never in place. Repository types s3, gcs, azure, oss and
cos count as off-site (an own MinIO is s3 too: not told apart), others as unknown (`state/<id>.repo`).

**wsl**. `wsl.exe --export <distro> -` through gzip, Windows only, elsewhere the run fails and says so.
A running distro is copied as it is. `docker-desktop*` is refused. Verify as any tar. Restore: a
new distro (never an existing name) or files. No drill: it would register a real distro.

**Never checked** (`tool_check`). The newest snapshot was never verified nor drilled:
- a warning for a job with age classes (they count checked ones only);
- a warning for every job when `BACKUP_VERIFY_DAYS=N` is set and the last good check or drill of
  any of its snapshots is older than N days, or there was none;
- else only words in the job's `ok` row (`--check --json`): no check was asked for, so an
  installation does not turn amber by itself. Jobs with `drill=` have the drill's finding.

**Limits and telling.** `timeout=` is a watchdog in the run (`bk_limit_on`, needs
`lib/util.sh`). `window=` outside: `skip` (exit 5) or `wait`. `nice` / `ionice` that the system cannot do (Git Bash: both;
macOS: ionice) are logged and the backup runs. `bk_tell` uses `nt_send`; the ping address is in
`state/<id>.ping`, a 0600 curl config file, and is called only after a run without a
serious warning. Both run in `( )` from a trap: bash 5.2 gives a bare `return` the
wrong status there.

**`--report` (`W`)**: per source the copies, places (mount points and targets), off-site, newest good
check. rclone aliases are "unknown". **`--pitr` (`H`)**, read only: Postgres `wal_level`, archiving and its
last result; MySQL binary log and its age against the last dump. Exit 0, 1 (problem), 5 (cannot ask).
`pit_base` looks for a Postgres base backup: one that runs now, else the newest `*.backup` history
file in `pg_wal` (`pg_ls_waldir`, role `pg_monitor`), else in the archive when `archive_command` is
a plain `cp` to a folder the server can list; then whether its first segment is in that archive.
That proves that one ended, not where it is. No trace = "unknown": a standby or a disk snapshot leaves none.

**Restore drills** (`bk_drill`, `dr_*`). The newest snapshot is restored into a scratch copy,
looked at and removed. Three results: `ok`; `bad` (it does not restore); `skip` = "not
drilled", with the reason, which is never a pass. Exit 0 / 1 / 5; 2 unknown job, 3 a drill
of this job runs already. A manifest whose checksum fits comes first. An empty snapshot is
"nothing to prove" (skip).

- *When*: by hand (`D`, `--drill`), or after a good run once `drill=` days have passed since
  the last pass (six hours early; 18 h after one that failed or was skipped). No timer of its
  own. It starts after the job's lock is gone, under the lock `<id>~drill` (`~` cannot be in an
  id), and does not change the run's exit code.
- *The scratch copy*: `toolbox_drill_` + 16 random hex digits; `state/<id>.scratch`
  (`kind|name|source|user`) is written before it is made and removed after it is gone.
  `dr_drop` removes only what that file names, and only names of that form. It runs at the
  end, on INT / TERM / HUP and the time limit, and at the start of the next drill for what a
  SIGKILL left. Until then `--check` says "left over".
- *folder, sqlite*: a hidden 0700 folder beside the snapshots. Folder: entries against the
  manifest (contents are covered by the archive's checksum; an rsync snapshot has none).
  sqlite: `integrity_check`, read-only, without `~/.sqliterc`.
- *postgres*: `CREATE DATABASE … TEMPLATE template0` with the live encoding and collation on
  the same server, `current_database()` and "it is empty" checked, then `pg_restore
  --exit-on-error` without owners, rights, comments, publications, subscriptions and
  tablespaces. Refused: dumps with `dblink`, `*_fdw`, `pg_cron`, untrusted languages,
  timescaledb, citus and the like (code that acts outside the database). The role needs
  `CREATEDB`; only a superuser sees the data folder, others need `drill_space=unchecked`.
- *mysql*: `BK_MY_AWK` reads the dump first and refuses statements that reach past the
  database: `USE`, `CREATE / DROP / ALTER DATABASE`, `SET GLOBAL`, `GTID_PURGED`, accounts,
  events, qualified names, engines that store elsewhere. mysqldump writes two of these
  itself: `GTID_PURGED` on a server with GTIDs (`set-gtid-purged=OFF` under `[mysqldump]`),
  and `ALTER DATABASE` around triggers after a change of the character set. A query that names
  the live database is refused too: it would count there.
- *redis*: a server of its own, never the live one: `docker run --network none` of the live
  container's image, or a local `redis-server` on a socket in the scratch folder, after
  `redis-check-rdb` and a look at free memory.
- *Space*: twice the live size on the database server, else the unpacked size, + `min_free`.
  What cannot be seen is "not drilled", unless `drill_space=unchecked`.
- `drill_query` must give a number above 0 and runs read-only in the scratch copy. It can call
  functions, so an imported one waits for `--trust` like a hook.
- *Left*: a dump's own functions run where an index or a materialized view calls them, with
  the rights of the job's role; such code could leave the scratch database and cannot be
  told from the dump. Error texts are matched in English: on a server with other messages a
  missing right shows as "failed", not "not drilled".

`state/<id>.drill`: `result|epoch|when|secs|snapshot|last pass epoch|last pass when|text`
(`started` while it runs). `bk_drill_state` turns it into dot, words and sentence: overdue
once the run that should have drilled is over, or after two rounds without a run. `--check`:
failed = crit; not drilled, overdue, interrupted, not yet (after a first run) = warn when
`drill=` is set; "bad setting" and "left over" always.

**Size trend** (`bk_shrunk`, `state/<id>.hist`: `epoch|settings|bytes|added KB|secs|files|
flag`, one line per good run, 200-400 kept). A run is "far smaller" below **half the median
of the last 9 like runs**, in bytes or, from 10 files on, in files: dumps drift by percents
and a clean-up seldom removes half, while a lost folder or mount takes most; the median
so that a second partial run does not look normal. "Like" = the same checksum of type,
source, excludes, mode and level, so changed excludes give "unknown", as does no history.
Under 32 KB (usual size) only the file count is judged. rsync compares the whole tree, not
what was added. Such a run ends with warnings (rc 10) and **skips retention**: it may not
push out the last whole snapshots.

**Destination not mounted** (`bk_mount_gone`, before anything is made there). Refused (exit
1, crit) only on evidence: `mount=PATH` is no mount point now, or the mount point `df` showed
after the last good run (`state/<id>.mount`: `dest|mount point`) is none now and the
destination fell back to the file system under it. A job that never ran, an ordinary folder
and a moved destination are never refused; `mount=no` switches it off. With a `pre` hook the
check waits until the hook has run.

**Full in N days** (`BK_TREND_AWK`, one awk per scan). Per mount point, all jobs on it: each
adds a snapshot per run until `keep`, then only what its size grows (Theil-Sen slope, rsync
with what a run added). Needs 5 like runs over 3 days; other things that fill the disk
are not in it. Full = a run would fail the free-space check.

**Imported hooks** (BAK-13). `toolbox import` (`ex_hooks`, `lib/export.sh`) writes
`state/hooks.unconfirmed` in this folder (wherever `--state` points) before it replaces a
`jobs.conf` with hooks. The file lists the hooks that were here **before**; while it exists
`bk_run` refuses a job with any other `pre=` / `post=` (exit 1, logged as failed; never run
without its hook), and `--check`, the list and the detail pane say so. A list of what may run, so that a
line the two parsers read differently is blocked, not run. `--trust` or `T` shows the jobs, asks and removes
it, unless the jobs or the marker changed meanwhile. Hooks written by hand need no
confirmation without an import. `copy=` and `encrypt=` count as hooks too (marker lines
`copy=…`, `encrypt=…`): they say where data goes and who can read it. So does the `password=` of
elastic and mongodb jobs (`login=SOURCE FILE`, then ` ca=FILE` when set): the file is sent to that server. `ty_login` asks this in
`el_ready` and `mg_cmd` too, so verify, contents, retention and restore do not send it either. A `drill_query` counts as one (`bk_blocked_sql`; its marker
line is `drill_query=…`), but it stops only the drill, not the backup.

**Manifest** (`<snapshot>.manifest`): `# cli-toolbox backup manifest v1`,
`id=`, `type=`, `mode=`, `source=`, `created=`, `cksum=<crc> <size>`
(archives), `files=N`, `--`, then one stored path per line. **Verify**
(`bk_verify_file`): cksum vs manifest first, then per kind (gzip -t + full
tar listing with the count compared; `pg_restore -l` locally or in the
container, else the `PGDMP` header; `-- Dump completed` tail; sqlite
`integrity_check`; `REDIS` magic; rsync = every manifest path exists).
Results append to `state/verify.list` (`name|ok, sum or bad|epoch|msg`, last wins).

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
(names `[A-Za-z0-9_]`). The live name needs typing, and so does any other database that
exists or may exist (`db_there`); a MySQL dump that names a database itself needs the live
name typed. A failed `createdb` ends the restore.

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

Verified (2027-01-01), drills, trend, mounts: live in containers (postgres 12, 15, 18; MySQL 8.4
with and without GTID; MariaDB; redis; Alpine busybox, Debian GNU tools with gawk and
mawk, `bash:3.2`): good and damaged snapshots of every type with the live databases
identical before and after; TERM and KILL in the middle of 1.5-4 million rows, then recovery; the time
limit (shortened); a role without rights; a server that stops; a proxy that sends every name to the live
database (refused); real `crond` with a due drill; tmpfs unmounted before, during
a drill and during a run; a hook that mounts. Git Bash: folder jobs and a missing drive. Not
verified: macOS, a real full disk, NFS / SMB, timescaledb or citus servers, and the
forecast against real weeks (synthetic history only).

Verified (2027-01-02), options after field 8, in containers (Alpine bash 5.2 and `bash:3.2`,
Debian, docker:29-dind): an old file gives the same output, names and jobs.conf as the version
before; mixed and new files; unknown, doubled, misplaced and unusable options refused. age, gpg, passphrase: run, verify,
drill, damage, encrypter that dies, Ctrl-C / TERM at many moments, KILL, no plain text left
at the destination. Copies: rsync to a second container over ssh, rclone local
backend: broken, changed and foreign files, retention. Age classes: 93,000 generated names
against a second implementation. restic 0.18 and borg 1.4: retention, wrong password, damage, lost repository,
foreign host. Volumes, config set, postgres 18, MariaDB 11.8. Git Bash: folder job with a
passphrase. Not verified: macOS, real cloud storage, ssh that drops for minutes, `ionice`
effect, multi-GB uploads, age on Windows.

Verified (2027-01-02), the types of `types.sh`, in throwaway containers: run, verify, drill and
restore of postgres 16 (also TERM and KILL in a run and a drill), MariaDB 11.8, MongoDB 8 (inside
the container, and with a password file over the network), Elasticsearch 8.15.1 (open; https with
its own CA, password, API key, wrong login, a slow repository cut short); with and without
encryption; from Git Bash, Debian bash 5 and `bash:3.2`. Old job lines run as before. wsl only
against a stub `wsl.exe`. After the review of 2027-01-02, again in containers: retention after two snapshots were
removed at the server, a server that is away, logins with few rights, an account without a name, events, a
latin1 database, an encrypted MongoDB restore of a wrong name, a login with `http_proxy` set. Not verified: a real WSL export or import, OpenSearch, MySQL itself for
`mysql-all`, `mongodb+srv`, replica sets and shards, repositories other than `fs`, macOS. A
`pg_dump` newer than the server writes settings the server does not know, and the drill says so.

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. JOBS: last and next run, snapshots kept /
limit, drill, type. SNAPSHOTS: file count and name.
