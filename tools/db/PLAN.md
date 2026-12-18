# Database Manager — Work Plan

For the `db` tool (`tools/db/`), drawing number `DBS-017`. Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in the root
[PLAN.md](../../PLAN.md) Task 1. The tool's contract is AGENTS.md §5q (text in
`HANDOFF.md` until the coordinator merges it).

**Files** (all in this folder)

| File               | Role                                                          |
| ------------------ | ------------------------------------------------------------- |
| `run.sh`           | The TUI (`./cli.sh db`), `--list`, `--help`                   |
| `search.sh`        | The search engines over HTTP (sourced by `run.sh`)            |
| `tool.conf`        | name=Databases, desc=Postgres, MySQL, Redis, SQLite and search… |
| `connections.conf` | Saved connections, no passwords (created by `i`, git-ignored) |
| `settings.conf`    | UI preferences (created on first change, git-ignored)         |
| `HANDOFF.md`       | Doc text for the shared docs (deleted after the merge)        |
| `PLAN.md`          | This file                                                     |

---

## Status at a glance

| #   | Task                 | Status |
| --- | -------------------- | ------ |

No active tasks.

## Search engines (done 2026-12-18)

Contract: `tools/db/AGENTS.md` "Search engines"; user guide: docs/tools.md.

**Verification.** `./check.sh --quick`; `./check-frames.sh --quick db`;
`bash tools/db/run.sh --help` / `--list` (also from a lone copy); live
tests against throwaway `cli-db-*` containers (current stable
elasticsearch, opensearch, typesense, meilisearch images; `--network
cli-db-net`, `DB_DOCKER_FILTER='cli-db-*'`, scratch `DB_CONF`).
Latest results: S1 (2026-12-18, Windows 11 Git Bash, Docker Desktop): es 9.6.0 / os 3.10.1 / ts 30.2 / meili 1.60.2 probed through docker exec, the published port (ts) and saved TLS connections; auth / down / TLS / lone-copy paths correct; check.sh --quick 11/11; db frames 1,266 clean. S2: indexes / data streams / aliases / fields on es, os, ts, meili; document pages first / next / last / expanded, filters and orders, server errors and the 10,000 window shown; db frames 1,386 clean; check.sh --quick 11/11. S3: objects / tasks / users on es, os, ts, meili, built-in objects marked, keys masked, 403 shown, tasks auto-refresh; db frames 1,566 clean; check.sh --quick 11/11. S4: create / drop / maintenance / aliases / document edit and delete / delete-by-query / JSONL import and export on es, os, ts, meili; 2,500-doc chunked import and paged export round trip; db frames 1,566 clean; check.sh --quick 11/11. S5: object create / edit / delete, users / roles / API keys, password and on / off, task cancel, snapshot / restore (os), meili dump, typesense snapshot, cluster views on es, os, ts, meili; db frames 1,566 clean; check.sh --quick 11/11. S6: METHOD /path + body runner on es, ts, meili; read / write / typed-name / refused classes, read-only, history and secret filter, engine-family match; db frames 1,626 clean; check.sh --quick 11/11. S7: docs (§5q, root AGENTS.md §1/§3/§6, README, docs/tools.md, CHANGELOG, tool.conf, help overlay); full db sweep 17,932 frames clean; check.sh --quick 11/11 (the full check.sh across all tools was stopped on request).

**Known limitations (expected).** Not verifiable here: a real TTY, macOS
bash 3.2 (read only), multi-node clusters (single-node containers only).

## Next step

One live run in a real terminal (cannot be done headlessly): Windows Terminal
and mintty (Git Bash), a Linux host with local `psql`/`mysql`, and macOS with
`/bin/bash` 3.2. Check mouse and tab clicks, `e` into `psql`/`mariadb`/
`redis-cli` through `docker exec -it` (mintty → winpty) and back, `v` in
`less`, `A` hidden password entry, the SESSIONS sheet refreshing on its own,
`K` then `K` again within 10 s, and resize between full and compact. Since
2026-12-08 also: `Enter` on a table (the row browser in `less -RSFX`: a wide
table scrolling sideways, a short page staying on screen, `q` returning to
the TUI without a second Enter), `S` / `f` on TABLES and OBJECTS, and `c`
with the spinner. Since 2026-12-18 also the search engines against the
`cli-db-*` containers: the document viewer (`w` / `o` / `x` / `c`), an
index definition and an object opening in the editor, `D` / `U` with the
file picker, the clipboard after a new API key, and `R` with a body.

---

## Decisions (2026-12-03)

- **One client path.** `db_client idx db q|s|i|x` is the only way to talk to
  a server; SQL / Redis commands always travel on stdin (never argv).
  Containers go through `docker exec -i` with fixed `sh -c` bodies that read
  the container's own `POSTGRES_USER`, `MYSQL_ROOT_PASSWORD`/
  `MARIADB_ROOT_PASSWORD` (+ `_FILE`), `REDIS_PASSWORD`.
- **Cut-short answers.** Docker Desktop on Windows, under heavy load, can
  hand `docker exec -i` an empty stdin: the client then answers nothing with
  exit 0. Every batch query ends with a marker row (`db_qz`, retried once
  when it is missing) and every statement script with an end marker
  (`db_sql`: `\echo`, `SELECT`, `.print`; Redis `ECHO`), so a lost script is
  reported ("no complete answer — the statements may not have run") and
  never shown as ✔.
- **Watchdog.** `db_tmo` (macOS has no `timeout`): its sleeper holds no
  stdout/stderr, or every `$(…)` around a query waits the full timeout
  (found in testing). Default `DB_TMO` 20 s because one `docker exec` took
  ~13 s on the loaded dev host.
- **Drill-down.** Sheets 2–5 belong to `CURN`/`CURDB` (header right). After
  the first full scan the first reachable server becomes current and its
  details load (`det` scan). Scan modes: `full` (connections, discovery,
  parallel probes, details), `det` (details only), `sess` (sessions only, the
  idle tick every `DB_AUTO` s on SESSIONS).
- **Passwords** are never stored or put in argv: `A` keeps one in memory;
  `PGPASSWORD`/`REDISCLI_AUTH` are exported in a subshell; MySQL gets a 0600
  `--defaults-extra-file` deleted at once. Display labels (`DB_SHOW`) mask
  them as `***`; `cmd_label` never prints a raw Redis command (`ACL SETUSER
… >pw`) — a leak the tests caught.
- **Postgres drop table** refused because of dependents offers `CASCADE`
  only after an explicit yes (default no).
- `C` duplicate / `n` rename were left out on purpose: renaming databases
  is engine-specific and rarely safe; the plan did not ask for them.

## Decisions (2026-12-08: schemas, objects, rows)

- **OBJECTS is sheet 04** (sessions 05, users 06): one list for indexes,
  functions, procedures, aggregates, triggers, sequences and events, with
  `f` as the kind filter, instead of a sheet per kind (the tab row has no
  room at 64 columns). Since 2026-12-09 the list is grouped by kind under
  heading rows (lib `add_head`), because one mixed column was hard to read;
  verified with 175 + 440 frames (0 failures; SERVERS/TABLES frames
  byte-identical to before) and 21 event checks (arrows, Home/End, PgUp,
  heading click ignored, `f`, search, schema filter, counters).
- **Schemas are rows, not a sheet.** Postgres schemas sit indented under the
  current database (list index `SCH_BASE + n`); `sel_db` / `sel_schema`
  keep database actions and schema actions apart. `S` cycles the filter.
- **Filter locally, ask the server only when needed.** `build_list` applies
  `CURSCH`; `sch_reload` rescans only when a list was capped or was read for
  another schema. A filter on a schema that is gone is dropped, and lists
  read for it are read again (`job_collect`).
- **Enter on a table browses rows**; the old Enter (DDL) is `v`, which now
  shows structure first. `WHERE` / `ORDER BY` are the user's own SQL on
  their own database (as in `e`), limited to one statement (no `;`).
- **Postgres routines are dropped by oid** through `regprocedure`; index
  drops refuse primary keys and leave constraint-backed unique indexes to
  the server's own error.
- **Two lib additions** (`lib/tui.sh`): `TERM_NOWAIT` (skip `term_close`'s
  Enter step once) and `PAGE_FLAGS` (less flags for one `page` call). No
  rendering code changed.

## How to verify (repeatable)

1. `bash -n tools/db/run.sh`, `./check-theme.sh`, portability + CRLF greps
   (AGENTS.md §6), `bash tools/db/run.sh --help` (16 lines), `--list`
   (`DB_NO_DOCKER=1` and from a lone copy of the folder: rc 0).
2. Frames: `scratchpad/db/frames.sh <repo> <out>` sources the tool, feeds
   fixture lines (`C|`/`P|`/`K|`/`D|`/`T|`/`X|`/`U|` in `scan_job`'s field
   order) to `scan_apply full` and `scan_apply det`, then renders every
   sheet × state × size; check with `check_frames.py`.
3. Live, throwaway containers only (`cli-db-*` on network `cli-db-net`;
   `DB_DOCKER_FILTER='cli-db-*'` so no other container is touched; scratch
   `DB_CONF`/`DB_DUMP_DIR`): source `run.sh` with `init_term`/`restore_term`
   stubbed, `page` running directly, `on_return`/`start_scan`/`quick`
   synchronous, answers fed with `< <(printf …)`.
4. Client mode: a `debian:12-slim` container with `postgresql-client`,
   `mariadb-client`, `redis-tools`, `sqlite3` on the same network, repo
   mounted read-only, `DB_NO_DOCKER=1`, saved connections over TCP.

**Latest results (2026-12-03, Windows 11 Git Bash bash 5.3, Docker Desktop;
postgres 18.6, mariadb 11.8, mysql 8.4, redis 7.4; client container psql 15,
mariadb 10.11, redis-cli 7.0, sqlite3 3.40):** syntax, `check-theme`,
portability and CRLF greps clean; `--help` 16 lines; `--list` rc 0 with the
four containers, with nothing, without a TTY and from a lone copy.
Frames: 8,036 with fixtures for postgres (truecolor/256/16), redis and
sqlite (truecolor), widths 40–200 × heights 8/16/24/40 × 5 sheets ×
plain/help/settings/search/no-results/toast/busy/last, plus 72 empty /
probing frames and 1,200 more after the last detail change: 0 layout
failures. Live docker-exec: postgres 38/39 (the one: drop of a table a view
depends on — now handled by the CASCADE offer, re-checked below), mysql +
mariadb 51/52 (the one: the test's marker comment is stripped by the
mariadb client — re-checked below), redis 18/19 (the one: a test key had
expired — re-checked below); mini re-check 8/8: no CASCADE without consent, CASCADE after it, MariaDB `KILL QUERY` and `K K` end session, Redis TTL. Client mode
(native clients over TCP): 25/25 — `auth` state without a password, `A`
fixes it, no password on disk, no leftover defaults file, pg create/drop,
mariadb tables and `mariadb-dump` with the session password, redis keys and
`--rdb`, new/duplicate/bad connection, sqlite probe, exact rows, DDL,
integrity check, `.backup`, drop table, remove connection (comments kept).

**Shared-helper extraction (2026-12-03, root PLAN Task 2, group C).**
`db_dk` / `db_dk_tty` / `db_needs_winpty` / `db_on_win` are gone: the tool
uses `dk` / `dk_tty` from `lib/docker.sh` (shared with docker), and
`db_tmo` became `ut_tmo` in `lib/util.sh` (shared with net). A lone copy
gets one-line fallbacks: `dk` as in the library, and `ut_tmo` without a
watchdog. Not moved: `db_human`, `db_dur`, `db_count` — no second tool
uses those formats today (net's `nk_bytes` prints "1.4 GB", lib's
`kb_human` takes KB), so moving them would only add lone-copy fallbacks.
Results: frames byte-identical (1,200, `frames_small.sh`); live through
`docker exec` against throwaway `cli-t2c-*` postgres 16 / redis 7: 15/15
(scan finds both, probe, databases, tables, create/drop typed, session
cancel, plain dump, redis keyspace, RDB dump through the raw pipe,
`ut_tmo` cuts a 30 s query at `DB_TMO=4` with 124 and returns at once on
a fast one) + 3/3 `dk_tty`/`dk` checks with a fake docker/winpty;
`--help` 16 lines; `--list` rc 0 here and from a lone copy.

**Schemas, objects, rows (2026-12-08, Windows 11 Git Bash bash 5.3, Docker
Desktop; throwaway `cli-db-*` containers with `--network none`: postgres
16.16, mariadb 11.8, mysql 8.4, redis 7.4; sqlite 3.53 + bash 5 in an
`alpine:3` container with the repo mounted read-only).** Harness: source
`run.sh`, stub `init_term`/`restore_term`/`render`/`page`, `bg_start`
returning 1 for synchronous scans, answers fed with `< <(printf …)`; a
second harness keeps the real `bg_start` and loops `job_collect`.

- Scan (all pass): postgres N rows (3 schemas incl. a quoted `"Odd Name"`),
  T rows with a view, O rows — 5 indexes (partial, unique, primary), 2
  functions, 1 procedure, 1 aggregate, 1 trigger, 3 sequences; mysql and
  mariadb — 4 indexes, function, procedure with IN/OUT, trigger, event;
  sqlite — index and trigger.
- Views: structure (`\d+` + `pg_dump -s`; `SHOW FULL COLUMNS` / `SHOW
INDEX` / foreign keys / `SHOW CREATE`; sqlite pragmas + DDL), definitions
  of every kind on each engine, schema info, rows plain and expanded with
  NULLs and a `|` in a value, CSV / TSV, exact count.
- Actions on postgres: `S` and `f` cycles, Enter on a schema row, schema
  create (bad name refused), `public` refused, drop empty schema, drop of a
  schema in use refused without the CASCADE yes, drops of function /
  trigger / index / sequence / aggregate / procedure, primary key refused,
  wrong typed name cancels, constraint-backed index left to the server's
  error, `REINDEX INDEX CONCURRENTLY`, `x` on a function refused, schema
  dump (`pg_dump -n`, 14 `sales.` lines, none of `public`), table CSV.
  MySQL + MariaDB: drops of function / procedure / trigger / event, an index
  a foreign key needs refused by the server, PRIMARY refused, `S` toast,
  TSV. SQLite: drop index, CSV. Key dispatch `1`–`6`, `S`, `f`, `c`, `K`,
  `t` on the right sheets only. Real background jobs: full + det scan,
  exact count (1200, list updated), stale schema filter dropped and reread.
- Frames: 14,436 (postgres truecolor / 256 / 16, mysql, redis; widths
  40–200 × heights 8/16/24/40 × 6 sheets × plain / schema filter / kind
  filter × every selection, help, settings, search, no results, toast):
  0 layout failures. `--help` 16 lines; `--list` rc 0 here and from a lone
  copy; `check-theme` and both portability greps clean.

**Gaps closed the same day** (throwaway postgres 16.16 and 10.23, mariadb
11.8, mysql 8.4; sqlite 3.53 in Alpine): postgres 10 lists index /
aggregate / functions / trigger / sequence with no error and shows a
function's source (16 unchanged, procedure included); MariaDB sequence
listed (not among the tables), definition shown, dropped; index sizes on
MariaDB, MySQL and SQLite; a MySQL account without `mysql.*` still gets
tables and indexes, minus sizes; empty MySQL/MariaDB table → `id<TAB>label`
header-only `.tsv`; row browser on all four engines — "last page" on a
short page, "no rows after N" after an exactly full one, next refused
there, expanded view keeps the count, an empty table and an empty filter
say so, a failing `WHERE` shows the server's error. Frames: 8,064 more
(postgres, mariadb truecolor + 16), 0 failures.

## Known limitations

- Not verified for the 2026-12-08 work: a real TTY (the row browser in
  `less`, `TERM_NOWAIT`), macOS / bash 3.2 (read only), Postgres 9.x
  (sequences need `pg_sequences`, 10+: OBJECTS then shows that one error
  and lists the rest).
- OBJECTS is capped at 500 rows per kind (indexes: largest first; 1000 on
  MySQL); with a schema filter the cap applies inside that schema.
- Index sizes: InnoDB only on MySQL/MariaDB and only with `SELECT` on
  `mysql.innodb_index_stats`; SQLite needs `dbstat` compiled in. Without
  them the list shows the index kind. "Never used" is a Postgres flag and
  only as old as its statistics. MariaDB sequences show no last value in
  the list (`v` does).
- The row browser runs the page's count as a second statement (at most one
  page of rows, without the sort).

- Not verified: macOS (BSD userland, bash 3.2 read only), a real TTY (mouse,
  `less`, `docker exec -it`, hidden password entry), remote TLS servers,
  Windows-native client binaries (none on the dev host).
- A local `pg_dump` older than the server refuses to dump it (Postgres
  rule); container servers use the container's own `pg_dump`.
- Redis restore is refused with the reason (needs the server stopped and
  `dump.rdb` replaced); SQLite restore is left to `e` (`.read`).
- `docker exec` is slow on Windows (seconds per call, much more under load):
  the scan probes servers in parallel, but each sheet change still waits for
  one exec.
- Table lists are capped at 500 (largest first), Redis keys at the first 300
  of `--scan`; the sessions sheet shows client backends only (postgres).
- MySQL user lock state is not read (columns differ between MySQL and
  MariaDB): `t` asks lock or unlock.
- MongoDB is out of scope.
