# AGENTS.md: the `db` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5q). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5q. The `db` tool

Entry: `tools/db/run.sh` (`./cli.sh db`, or directly). Drawing number
`DBS-017`. Flags: `--list`/`-l` (plain servers table; probes every server
read-only; rc 0), `--help`/`-h` (header lines 5–23). No TTY → `--list`.
Env: `DB_CONF` (connections file), `DB_TMO` (per-query watchdog, default
20 s), `DB_DUMP_DIR` (default `~/db-dumps`), `DB_DOCKER_FILTER` (container
name glob, default `*`), `DB_NO_DOCKER=1`, `DB_AUTO` (sessions refresh,
default 5 s), `DB_QUERIES` (queries file), `DB_QTMO` (a query's time limit,
default 0 = none), `DB_READONLY=1` (start in read-only mode), `DB_CHECKS`
(query checks file), `DB_STATE` (default `state/`), `DB_XTMO` (a measured
plan, default 30 s), `DB_SAMPLE` (Redis keys looked at, default 2000).

**Actions without the TUI** (`cli_verb`, docs/dev/dispatcher.md): `dump SERVER
[DATABASE]` with the names of `--list`; format and folder are the defaults
(`DB_DUMP_DIR`). No single tables, no search engines. When the folder may be too
small (below) the dump is a question: `--yes` goes on, no terminal and no `--yes`
is refused with exit code 2.

**Sheets** (`1`–`7`): servers, databases, tables, objects, sessions, users,
queries. Sheets 2–6 belong to the current server/database (`CURN`/`CURDB`, plus the
schema filter `CURSCH`, all shown in the header): `Enter` on a server opens
its databases, `Enter` on a database its tables, `Enter` on a table its rows.
Each sheet keeps its selection (`SEL_MEM`). `DB_ROWS` (default 100) is the
row browser's page size.

**Schemas and objects.** Postgres schemas arrive as
`N|db|name|owner|tables|size` rows — one query per connectable database,
run in parallel inside the background `det` scan — and are listed as
indented rows under their own database on DATABASES (`N_DB` names it);
their list index is `SCH_BASE + n`, so every DATABASES action goes through
`sel_db` (a database row, else a toast) or `sel_schema` (→ `NI`). Moving
the selection on DATABASES to another database (or one of its schema rows)
switches `CURDB` there and queues a background `det` reload (`job_collect`
re-runs `det` when `DET_FOR` no longer matches `CURDB`, so arrowing never
queues a scan per keystroke); schema actions (view, drop, dump) use the
schema's own database, and a stale `CURSCH` is judged only against
`CURDB`'s schemas. The same selection switch applies to MySQL/MariaDB
databases and Redis keyspaces; SQLite stays on its `main` database.
`S` cycles `CURSCH` on TABLES / OBJECTS; `build_list` applies it, and
`sch_reload` asks the server
again only when a list hit its cap (`LIST_CAPPED`; `LIST_CAP` rows, 500, which
`+` doubles) or was read for another
schema (`LOADED_SCH`, the scan's `M|sch|` row) — the queries then carry the
filter, so the cap applies inside that schema. OBJECTS rows are
`O|kind|schema|name|table|size|info|info2|flags|id` (kinds `i f p a t s e`,
field meanings in the comment above `scan_job`); the list is grouped by
kind under heading rows (`add_head`/`add_head_end`, DESIGN.md §5 "Group
headings"; order `i f p a t s e`, the aux column shows the table of an
index or trigger) and `f` cycles `OKIND` over the kinds present (one kind,
no heading). Postgres leaves out functions an extension owns; the routine
kind is read as `to_jsonb(p)->>'prokind'` with `proisagg` as the fallback,
because naming a column the server lacks is an error (`prokind` is 11+);
sequences come from `pg_sequences` (10+). MariaDB sequences are
`information_schema.TABLES` rows of type `SEQUENCE` (kept out of TABLES).
Index sizes that the index query cannot give arrive as `I|schema|table|
index|bytes` rows after the `O` rows — MySQL/MariaDB from
`mysql.innodb_index_stats` (an account without `SELECT` on `mysql.*` only
loses the sizes: `db_emit` drops that one error), SQLite from `dbstat` —
and `scan_apply` matches them with a cursor, since both lists share an
order. Functions, procedures and aggregates are
dropped by oid (`DO … EXECUTE 'DROP FUNCTION ' || <oid>::regprocedure`), so
no argument list is pasted into SQL; the shown command is the readable form.
MySQL has no schema level (a schema is a database) and SQLite's automatic
`sqlite_autoindex_*` are skipped.

**Rows.** `do_data` opens the viewer on the block source `dr_rows` (root
AGENTS.md §8 "Never show the last N lines"): `SELECT * … ORDER BY … LIMIT
DB_ROWS OFFSET n` through `db_rows_out` (psql aligned / `-x`, mysql `--table` =
client mode `t` / `\G`, sqlite `-column` / `.mode line`). Scrolling past a page
reads the next one. Every page is ordered by the primary key (`dr_order`; sqlite
falls back to `rowid`), also after the user's own `ORDER BY`, because without a
total order rows repeat or go missing between pages; a table without a key says
so on its first page. `dr_key` adds `w` (`WHERE`), `o` (`ORDER BY`), `x` (one
field per line) and `c` (exact count); a `;` is refused. `G` needs the exact
count to find the last page. Each page query is followed by a marker row
`__PAGE__ n` (the page's row count, from `SELECT 1 … LIMIT … OFFSET …` without
the `ORDER BY`); `db_page_filter` removes it. No marker means the statement
failed or the answer was cut short. Limitation: a page deep in a very large
table costs the server the rows before it (`OFFSET`), so `w` is the fast way. `c` on TABLES is its own
background job (`JOB=count`, `db_count_job`), not `quick`, because the
answer is the toast. CSV export (`D` on a table) is `COPY … TO STDOUT`
(postgres), `mysql -B` (tab-separated, `.tsv`) or sqlite `.mode csv`;
mysql prints no header for an empty table, so `db_tsv_head` writes the
column names then.

**Connections.** `connections.conf` (git-ignored), `name | engine | host |
port | user | database | options`; engine `postgres|mysql|mariadb|redis|
sqlite|elastic|opensearch|typesense|meili` (sqlite: host = the file;
`elasticsearch`, `es` and `meilisearch` are read as aliases); options
`sslmode=…`, `ssl=1`, `socket=…`, `container=NAME`, and for the search
engines `tls=1`, `cacert=FILE`, `apikey=1` (Elasticsearch / OpenSearch: an
API key instead of a password) and `hostport=N` (a container reached on its
published port). Discovered rows (`docker:<name>` from
`docker ps` by image, `local:<engine>` when the client exists and the
default port answers on 127.0.0.1) are never saved. Passwords are never
stored: `~/.pgpass`/`~/.my.cnf`/`REDISCLI_AUTH`, or `A` (memory only;
`PGPASSWORD`/`REDISCLI_AUTH` exported in a subshell, MySQL through a 0600
`--defaults-extra-file`, removed by an `EXIT` trap that HUP and TERM reach
too; only SIGKILL leaves it). Its path is the global `DB_TF`, not a local: bash
3.2 drops locals before it runs the trap. `~/.my.cnf` is read after that file and its
password would win, so the file includes it first and the client gets another `HOME`
(`db_tmp_trap`; `db_my_args` is shared by `db_client` and `db_tool`).

**Clients.** `db_client idx db mode` is the one way to talk to a server:
The MySQL clients always get `--default-character-set=utf8mb4`: from a C locale (the
`mysql` image) they would send text as latin1 and store it wrong.
`q` = batch rows (`psql -At -F'|' -w`, `mysql -N -B --force` converted from
tabs, `redis-cli`, `sqlite3 -batch -separator '|'`), `s` = statements shown
to the user (stops at the first error), `i` = the interactive shell. SQL and
Redis commands always travel on **stdin**, never in argv. Containers go
through `docker exec -i` with `MSYS_NO_PATHCONV=1` (`dk`/`dk_tty` from
`lib/docker.sh`, shared with the docker tool; a lone copy gets a one-line
`dk` fallback) and fixed `sh -c` bodies that read the container's own
`POSTGRES_USER`, `MYSQL_ROOT_PASSWORD`/`MARIADB_ROOT_PASSWORD` (+ `_FILE`),
`REDIS_PASSWORD` — credentials stay inside the container. `db_tool` runs
`pg_dump`/`pg_restore`/`pg_dumpall`/`mysqldump`/`mysql` the same way.
`ut_tmo` (`lib/util.sh`, shared with net) is a watchdog (macOS has no
`timeout`) whose sleeper holds no output fd — a `$(…)` around it would otherwise always wait the full
timeout.

**Data path.** `scan_job full` (background): connections + discovery, then
every server probed in parallel (version, uptime, sessions/max, size, role,
current db/user; errors classified `auth|down|noclient|denied|error`), then
the current server's details. `det` re-reads only the details (after
`Enter`, actions), `sess` only the sessions (the idle tick on SESSIONS every
`DB_AUTO` s). Catalog queries are fixed (`SQL_PG_*`, `SQL_MY_*`,
`db_sql_pg_obj`, `db_sql_my_tbl`): Postgres runs one schema query per
database in parallel plus one run for the current database's tables and
objects, MySQL/MariaDB one run for its databases plus the current one's
tables and objects; tables and each object kind are
capped at `LIST_CAP` (500), Redis keys at the first `LIST_CAP` of `--scan` (type, TTL and
`MEMORY USAGE` in one pipeline). Render reads arrays only. No server read
runs on the TUI thread: scans, counts and quick actions are background
jobs, interactive steps run in the open terminal, and `start_scan`'s
synchronous fallback runs only when no temp dir can be made for a job.
The USERS detail pane shows a scan-fed grants summary (`G` rows:
MySQL/MariaDB user- and schema-level privileges with a table-level
count, Postgres connectable databases plus per-schema grants in the
current database, Redis/Valkey ACL keys/commands/channels with
password hashes dropped), capped per schema/database by construction;
`v` remains the full grants view.
Graphs in the detail pane (no new data, render reads arrays only): the
server pane draws sessions as a meter against `max_connections` (amber
from 80 %, coral from 95 %), the full version string when the engine row
shortens it, and — for the open server — its largest databases as bars;
databases, schemas (of the same database), tables and Redis keys show the
largest six of their list as bars with the selection in accent (it takes
the last bar when it is not among them; `db_size_bars`, the ranking cached
in `DBV`/`DBR_ORD` while `DBR_KEY` — the list and its sizes — is
unchanged). A table splits data vs indexes as a `det_stack` and, on
Postgres, puts its dead tuples on a ruler against live rows (amber from the
20 % "needs vacuum" mark). A session shows its query (first 2000 chars) and
every session of the server by state (active / > 1 min / > 10 min / idle).

**Queries** (sheet 7, `R` anywhere; Q1, 2026-12-17). `R` asks for one
line (`act_edit`) and an empty line opens the editor on a scratch file
(`q_editor`, `edit_file`); `q_target` picks the server and database the way
`e` does (`C_DB` on SERVERS, the selected database on DATABASES, else
`CURDB`; redis `db0` → `-n 0`). `q_run` guards, runs and records.
`q_split` cuts SQL into statements in one left-to-right scan under
`LC_ALL=C`, a line at a time (a long line in `Q_PIECE` = 256-byte pieces cut
after a blank), ordinary text taken in chunks, and the statement kept as
one string per piece in an array joined once. A 2,000-line query and a
200 KB one-line `INSERT` each take ~2-3 s on bash 5 and 3.2; indexing by
character, one growing string, an append per chunk (bash 3.2 walks the
array) and `${s##*<newline>}` on a long line each made it minutes. It knows strings
(`'…'`, `"…"`, MySQL backticks and backslash escapes, Postgres `E'…'`
escapes and `$tag$…$tag$`) and comments (`--`, MySQL `#`, `/* */`, nested
on Postgres as the server nests them), so a
`;` or `--` inside a string is text; a backslash command anywhere on a line
(psql `\gexec`, `\!`, `\g |cmd`), cut again at the next backslash as psql
does, and a SQLite dot command at a statement's start are statements of
their own (`\g`, `\gx` alone and MySQL `\G` are terminators). `q_fix` and
`q_class` share one scan (`QS_KEY`). `q_fix` adds `;` when the last statement has none — on a
line of its own after a comment (psql would otherwise run the statement
after the end marker and its output would be lost). `q_class` judges each
statement (`q_stmt`, `q_meta`): read (runs at once), write
(`confirm_yes`) or danger (`db_typed`): `DROP`, `TRUNCATE`, `ALTER … DROP`,
`DELETE`/`UPDATE` without `WHERE` (also inside a `WITH`), `EXPLAIN ANALYZE`
judged by the statement it runs, MySQL `system`, psql `\!`, `\gexec` and
any backslash command writing to `|command`,
SQLite `.shell`/`.system`, Redis `FLUSHALL`/`FLUSHDB`/`SHUTDOWN`/`DEBUG`/
`SWAPDB`/`REPLICAOF` and any line (an `EVAL` script) that names a flush.
`SELECT … INTO`, `RESET`, `DISCARD`, `\c`/`\connect` (a new session
drops the guard), unknown backslash commands, `SET GLOBAL`/`ROLE`, and the
functions in `Q_SIDE` (`setval`, `pg_terminate_backend`, `pg_drop_*`,
`dblink`, `lo_*`, `set_config`, `writefile`, `load_extension`, anything
naming `read write`/`read_only`/`query_only` …) count as writes. The
classifier is a heuristic, so **every read runs under the server's guard**
(`q_exec`'s guard argument): psql
`SET default_transaction_read_only = on` (under `\set QUIET`), MySQL
`SET SESSION TRANSACTION READ ONLY` (blocks DDL too), SQLite
`PRAGMA query_only = ON` plus `-safe` (3.37+, probed once by
`q_sqlite_safe`; it stops `writefile()`, `load_extension()`, `ATTACH`,
`.shell`). A function with side effects the classifier does not know is
refused there; `q_ro_refused` (per engine: "not authorized" counts only on
SQLite) spots the error and `q_run` asks "Run it without the guard?
[y/N]" — or the typed name when the error names `DROP`/`TRUNCATE` — then
runs it again as a write. Redis needs no
guard: its read list is an allow-list. **Read-only mode** (`W`,
`DB_READONLY`; the toolbox-wide one, DESIGN.md §6, turns it on and `W` cannot
turn it off) refuses everything `q_class` does not call read and never
offers that retry. `RESET`/`DISCARD`
and the `read write` names being writes is what keeps a query from turning
the server guard off. The CSV export (`q_csv_out`) always runs under the
server guard. `q_exec` runs the text through
`db_client` (psql `s` with `null=(null)`, mysql `t -vv` for the statement
echo and `rows affected`, sqlite `s` plus a final `rows changed: N`,
redis-cli `--no-raw`), under `ut_tmo` only when `DB_QTMO` > 0 (Ctrl-C
cancels: the action screen traps INT, the client gets it). An end marker
with a per-run token (`__DBQ_END_<random>__` through `\echo`, `SELECT`,
`.print`, `ECHO`, so a value `__END__` in the data cuts nothing) proves the
whole script arrived; one `awk` pass streams the output to a file without the marker
(and mysql's echo of it, its `Bye`, and the read-only `SET` block) and
writes the summary: the last row count / command tag, the first error.
The result opens with `page` (inline when short). `queries.conf` (format
in the comment above `q_enc`; written by `q_write` through a tmp file under
`umask 077`, so 0600 where the filesystem has modes) holds saved queries,
then the last `Q_HIST` (100) runs, newest first; the same query on the
same server and database moves to the top. `q_secret` keeps a query that
names a password, `IDENTIFIED`, `requirepass`, `masterauth`,
`ACL SETUSER`, `secret`, `AUTH x` / `AUTH2`, `aes_`/`des_encrypt`,
`crypt(` or a `scheme://user:pw@` URI out of the file (and refuses `w`).
`q_load` takes the query as everything after the ninth `|`, so one ending
in `|` survives a reload.
QUERIES rows: SAVED then RECENT groups; a query of the other family
(redis vs SQL) is dimmed and `Enter` refuses it. `E` edits in the editor,
`w` saves (name `[A-Za-z0-9 ._-]{1,40}`, same name replaces), `v` the
whole text, `D` one SELECT's rows as CSV/TSV (`q_csv_out`, `*.part` then
rename), `d` deletes (a saved one after a yes). The tab abbreviation of
SESSIONS is `SES`: with seven tabs the narrowest tab style must fit 40
columns.

**Safety.** Names typed for new objects must match `db_ok_name`
(`[A-Za-z_][A-Za-z0-9_]{0,62}`); catalog names are quoted (`db_qi`: `"…"`
or backticks with doubling; `db_ql`: `'…'`, plus backslashes for MySQL;
`db_qr` for redis-cli). Drops need the typed name (`db_typed`); system
databases (`postgres`, `template0/1`, `mysql`, `sys`, `information_schema`,
`performance_schema`), built-in accounts (`postgres`, `root@*`,
`mysql.*`/`mariadb.sys`, Redis `default`), the account in use and the
database the tool connects to are refused. Postgres drop with open sessions
offers `WITH (FORCE)` (13+); drop role offers `REASSIGN OWNED`/`DROP OWNED`
first; a table drop refused because of dependents offers `CASCADE` (default
no). Every batch query ends with a marker row (`db_qz`, retried once when
missing) and every statement script with an end marker (`db_sql`), because
`docker exec -i` on a loaded Windows host can lose piped stdin and answer
nothing with exit 0 — a lost script is reported, never shown as done. `K` cancels (`pg_cancel_backend`, `KILL QUERY`), a second `K` within
10 s terminates; server threads are refused. On Postgres the statement names the
process **and** its start time, so a process number that was given to another
session ends nobody; an idle transaction has no query to cancel, so the first `K`
only says that the second ends the session. Passwords are shown as `***`
(`DB_SHOW` → `cmd_label`). Dumps are written to `*.part` and renamed only on
success; a restore into an existing database needs its typed name.

**Room for a dump** (`db_room`). Before a dump its size is guessed (what the
database, schema, table or server uses; half of it when the dump is compressed) and compared
with the free space of the folder (`ut_free`, lib/util.sh). It is a rough guess (indexes
and free pages are in it, a dump holds neither), so too little room is a question and never a
refusal; what is not known is said and asks nothing. Without `ut_free` the free space is "not
known".

**Search engines** (`tools/db/search.sh`, sourced by `run.sh`; S1–S6,
2026-12-18). Elasticsearch, OpenSearch, Typesense and Meilisearch, through
`curl` only. SERVERS groups rows under RELATIONAL · KEY-VALUE · SEARCH
headings (`db_fam`), `--list` has a TYPE column. For a search server the
tabs read INDEXES · FIELDS · OBJECTS · TASKS · USERS (`sr_tabs`, shown
through `SHEET_FULL`), and every sheet hook (`build_list`, `build_details`,
`activate`, `sheet_keys`, `sheet_legend`, `sheet_counts`, `empty_msg`,
`handle_ev`) asks `sr_cur` first and hands over to an `sr_*` function.

- _Transport._ One POSIX sh body, `DB_SH_HTTP`, runs inside the container
  (`docker exec -i`, the credentials from the container's own environment:
  `ELASTIC_PASSWORD`, `OPENSEARCH_INITIAL_ADMIN_PASSWORD`,
  `TYPESENSE_API_KEY`, `MEILI_MASTER_KEY`) or on the host (`DBH_URL` /
  `DBH_CA` / `DBH_HDR` from `sr_target`). The auth header sits in a 0600
  file read with `curl -H @file`, never in argv; a request body arrives on
  stdin. Each answer ends with `__DBH__ <http code>`, the run with
  `__DBH_END__`: a run without the end marker is reported, never shown as
  done. curl 35 on https without a CA retries as http; curl 60 with
  "revocation" (Windows Schannel and a private CA) retries with
  `--ssl-revoke-best-effort`, the chain still verified; never `-k`. The
  Typesense image has no curl: it is reached on its published port
  (`hostport=`, set by discovery) with the key read from `docker inspect`.
  Git Bash's `MSYS_NO_PATHCONV=1` is only for docker: on the host it breaks
  `curl -H @/tmp/file`.
- _JSON._ `sr_flat` runs `UT_FLAT_AWK` (lib/util.sh) over all answers as one
  array (paths `N.…`; empty objects and arrays print nothing). Bulk data and
  definitions go through `SR_JX_AWK` instead (raw values: array elements,
  Elasticsearch bulk pairs, one path, an object without some keys) and
  `SR_PRETTY_AWK` (indentation for the editor and the query viewer).
- _Scan tags._ `H` (health), `J` (index), `F` (field), `Y` (object), `W`
  (task), `V` (user / role / key), `M|unote` (why USERS is empty). Dot-named
  indices are hidden; dot-named templates and `_meta.managed` objects are
  built-in (dimmed, never changed). `f` on OBJECTS cycles `SR_OKIND` over
  the kinds present (bound to the server in `SR_OKIND_FOR`; one kind, no
  heading). OpenSearch lists snapshots one
  repository at a time (`_cat/snapshots/<repo>`); Elasticsearch's persistent
  `[c]` tasks and the tool's own `tasks/lists` request are not news.
- _Documents._ `Enter` on INDEXES is `page_blocks` over `sr_doc_page`:
  offset pages (`from`/`size`, Typesense `offset`/`limit`, Meilisearch
  `documents/fetch`), `w` filter in the engine's own syntax, `o` order,
  `x` expand, `c` count. Elasticsearch / OpenSearch stop at
  `index.max_result_window` (10,000): `w` narrows. Export (`D`) is a scroll
  (Elasticsearch, written as bulk lines), `documents/export` (Typesense) or
  offset pages (Meilisearch) into `*.jsonl.part`, renamed when complete;
  import (`U`) sends 2,000 documents a request and counts the failures.
- _Guards._ `sr_rw` refuses every change in read-only mode (`W`). A drop,
  delete-by-query, repository / snapshot delete, user / role delete and a
  snapshot restore need the typed name; `sr_target_ok` refuses `.`-names,
  patterns and `_all` for destructive calls, the QUERIES classifier
  (`sr_q_class`) the same in a request. Built-in users, roles and objects,
  and the account the tool signs in as, are refused. Passwords are typed
  twice, hidden, and go in a request body (`SR_SECRET=1` keeps it off the
  screen). A new API key goes to the clipboard (`ut_clip`) and is shown only
  when the user asks. Key values, hashes, passwords and tokens are `***` in
  every view. Meilisearch writes (and Elasticsearch reindex /
  delete-by-query) are tasks: the close message names the task.
- _Queries._ `q_run` calls `sr_q_fix` / `sr_q_class` / `sr_q_exec` for a
  search server: `METHOD /path` then a body; reads (`GET`, `HEAD`, search /
  count `POST`s) run, writes ask, `DELETE` / delete-by-query / restore need
  the index typed. History and saved queries are shared with SQL;
  `sr_qfam` matches a saved query to a server (Elasticsearch = OpenSearch).
- _Limits._ No OpenSearch API keys, no Solr / ClickHouse, no
  Typesense analytics rule form beyond its JSON, webhooks are not edited
  (deleted and made again), a filesystem snapshot repository needs the
  server's `path.repo`. Verified live on elasticsearch 9.6.0,
  opensearch 3.10.1, typesense 30.2 and meilisearch v1.60.2 (Windows 11
  Git Bash, Docker Desktop): see `tools/db/PLAN.md` "Latest results".

Verified (2026-12-03, Windows 11 Git Bash + Docker Desktop, containers
postgres 18, mariadb 11.8, mysql 8.4, redis 7.4, and a Debian 12 client
container with psql 15, mariadb 10.11, redis-cli 7.0, sqlite3 3.40): see
`tools/db/PLAN.md` "Latest results". Schemas, objects, rows and structure
(2026-12-08, throwaway postgres 16, mariadb 11.8, mysql 8.4, redis 7.4
through `docker exec`, sqlite 3.53 in Alpine): scan rows of every kind,
definitions, structure, row browser, CSV/TSV, exact count, schema
create/drop (CASCADE only after a yes), object drops, primary-key refusal,
concurrent reindex, schema dump; 14,436 frames, 0 failures; then postgres
10.23 (routines without `prokind`), MariaDB sequences, InnoDB and SQLite
index sizes, the last-page marker on every engine and the header-only TSV,
8,064 more frames — details in the same file. All-database schemas,
selection switch and live users (2026-12-13, Windows 11 Git Bash,
throwaway containers postgres:16-alpine 16.16, mysql 8.4.13, mariadb
11.8.10, redis:7-alpine 7.4.12 through `docker exec`, seeded sqlite
file): live harness 73/73 — both Postgres databases' schemas listed
(template0 skipped as no-connect), tables/objects/users per engine,
live selection switch to the second database/keyspace, Enter on
analytics.marts showing only its table, pg_sleep matched in the
session text and a populated MySQL sessions sheet while a SLEEP(30)
ran, and user create/drop driven through the tool's own TUI forms
(`do_new_user`/`do_drop_user` with fed answers, terminal stubbed) on
all four server engines plus the postgres-superuser guard; a second
harness (12 assertions) for the real background path: switch during a
running det, coalesced rerun. `--list` rc 0 with all five servers ok. The
host has no sqlite3 binary, so the SQLite client was a Python-sqlite3
shim on the harness PATH (same engine; a real sqlite3 binary is
untested). Full-feature live pass (2026-12-13, same host; throwaway
`cli-db-d4-*` containers postgres:16-alpine, mysql:8.4.13, mariadb
11.8.10, redis:7-alpine, valkey:8-alpine (shown as redis 7.2.4) and a
seeded sqlite file; the user's own postgres container filtered out
and untouched): rich seeds per engine — PG shopdb+analytics with
schemas public/app/sales and public/marts/reports, populated tables
(120/80/45 and 200/90/30 rows) with index, view, sequence, function
and procedure per schema and roles app_rw/analyst_ro/d3seed; MySQL
shop/analytics/logs with FUNCTION+PROCEDURE+EVENT per database and
users app_rw/analyst/d3; MariaDB the same plus SEQUENCEs; Redis
db0/db1/db2 string/hash/list/set/zset keys and ACL users
app_rw/ro_user/d3seed, Valkey db0/db1 keys + vuser. Live harness
115/116 (the one failure was the harness's own bare `docker exec`
path conversion in the pg_restore -l check, re-verified passing with
conversion off; the dump restore itself passed): scans, objects by
kind, seeded users, exact-count primitive (120), CSV/TSV exports with
seeded values, structure and function/procedure/sequence definitions,
the analytics dump validated by pg_restore -l and restored into a
fresh database (tables verified, then dropped), the MySQL dump
gzip-valid with orders DDL, the Redis RDB dump (REDIS magic), the
SQLite .backup dump (50 orders verified in the copy), the PG role
NOLOGIN flip visible in USERS, a pg_sleep session cancelled via
db_kill_job, user create/drop through the TUI forms on
pg/mysql/mariadb/redis/valkey, selection switches to second/third
databases and keyspaces, Enter on the reports schema. Real-background
harness (12 assertions): full/det collects, live do_count (T_EXACT,
120), switch-during-det coalescing. `--list` rc 0, six servers ok.
Not verified: macOS, a real TTY, a real `sqlite3` client
binary, `pg_dump` against a newer server from an older local client
(pg_dump refuses; use the container path), remote TLS servers.

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. Engine facts per sheet; search servers have
their own set in `search.sh` (`sr_columns` / `sr_row_cols`). `sort_child` keeps
schemas below their database.

**Replication and lock waits (`--check` only).** `db_waits` runs one more query
per answering server. Postgres: a replica with nothing left to replay is 0 s
behind (the age of the last transaction grows while the primary is idle), no
row in `pg_stat_wal_receiver` means stopped; waits come from `pg_locks`, which
every user may read. MySQL / MariaDB: `SHOW REPLICA STATUS`, `SHOW SLAVE STATUS`
or `SHOW ALL SLAVES STATUS`, read by column name, every channel (`MY_REPL_AWK`); a stopped
one names the error number only, because the text can hold data; waits from `INNODB_TRX` and the process list.
Redis: `INFO replication`. Verified 2026-12-24 against healthy pairs of
Postgres 18, MariaDB 11.8 and Redis 7.4; lag, stopped links, waits and missing
privileges only with made-up server answers.

**Transactions, wraparound and slots (`--check`).** `db_waits` also prints `T` rows
(`SQL_PG_CHK`, `SQL_MY_CHK`), judged by `zv_check`. A line appears only when a limit is
passed; 0 as `…_WARN` switches one off.

| Variable (`_WARN` / `_CRIT`) | Default | What |
| --- | --- | --- |
| `DB_XACT_` | 3600 / 86400 s | the longest open transaction |
| `DB_IDLETX_` | 600 / 14400 s | the longest idle in transaction |
| `DB_PREP_` | 900 / 86400 s | the oldest prepared (XA) transaction |
| `DB_WRAP_` | 200 / 75 % | transaction ids: warn in % of the server's own `autovacuum_freeze_max_age` (multixacts: theirs), critical in % of the hard limit 2^31 |
| `DB_SLOT_` | 1024 / 20480 MB | WAL held by an inactive slot; `lost` / `unreserved` warns at any size |

Sessions hidden from the login are an `ok` line that says so, not an unknown: a monitoring
login must not turn a healthy server red. The same limits color the views.

**Views** (`tools/db/insight.sh`, sourced by `run.sh`; prefix `zv_`, SQL builders `zq_`). `f` on
SESSIONS goes through locks (`l`), open transactions (`t`), replication (`r`) and slowest
queries (`q`; Redis: `r`, `q`; other engines have none); `a` on OBJECTS shows index advice (`i`;
Postgres, MySQL, MariaDB). `zv_cur` says which one is on screen; every sheet hook asks it. Nothing is
read before its view is open: `sheet_idle` starts a `sess` scan with `SCAN_ZV`, `l` `t` `r`
refresh every `DB_AUTO` s, `q` and `i` only on `r`. The job prints `M|view|kind|server|database`
and `Z` rows (format at the top of the file); `ZFOR` ties them to a server and a database, so rows of
another one are never shown. In a view `zv_key` lets only its own keys through: the others would use the row as a
session or an object.

- _Cost on the server._ `zq_pg` runs each statement in a read-only transaction with
  `SET LOCAL statement_timeout` / `lock_timeout` (safe behind a pooler), `zq_my` sets `max_execution_time` /
  `max_statement_time` and `lock_wait_timeout`. Only catalogs and statistics are read, never a table;
  each list has a `LIMIT`. What cannot be read is a NOT READABLE row with the server's message.
- _Locks._ One tree from `pg_blocking_pids`, `data_lock_waits` + `metadata_locks` (MySQL 8) or
  `INNODB_LOCK_WAITS` (MariaDB, MySQL 5.7: no holder of a metadata lock, shown as "not visible"). Each waiting
  session stands once; its other blockers are in the details; a circle is opened at one member. A
  prepared transaction (pid 0) is found through its own transaction-id lock. `K` in this view also
  asks, in the same statement (MySQL: just before), whether the session still blocks somebody.
- _Replication._ No time is shown as lag while a replica is idle; a MySQL channel whose source
  is away is "not connected" although the server says 0 s. Dropping a slot is not offered.
- _Redis Cluster and Sentinel_ (`zv_cluster`, `zv_sentinel`, in the replication view). `CLUSTER INFO` + `CLUSTER NODES`: masters by
  their first slot with their replicas under them, slots, moving slots, link; the view is that of the one node asked. Sentinel:
  masters with the quorum (`SENTINEL CKQUORUM`), replicas and the other sentinels. In a container the port comes from the process
  title (`DB_SH_RDP`), since sentinels and many cluster nodes do not listen on 6379. Nothing is changed (no failover).
- _Slowest queries._ `pg_stat_statements` (column names asked first: 1.8 renamed them),
  the digests of `performance_schema`, `SLOWLOG`. Texts as the server normalises them, through `q_secret`; Redis
  shows the command and its key only; the MySQL slow log is never read (full values). `c` resets (asked). `i` on Postgres
  creates the extension, or writes `shared_preload_libraries`: entries from `pg_file_settings` (a value that waits for a restart
  counts) are kept, each quoted alone, read again before and after the write; refused on a replica, without superuser, without the library
  files, or when the command line sets it. The tool never restarts a server.
- _Index advice._ No action, only text. Unused = 0 scans, not unique / primary / exclusion / replica identity / constraint, 64K or
  more, partitioned indexes summed over their parts; under seven days of statistics it is "too early to tell". Duplicate =
  same table, columns, order, operator class, collation, method, expression and condition; a leading
  part of a longer btree is a weaker class of its own. Foreign keys without an index are Postgres only (InnoDB makes them).

Verified live (2027-01-01, Linux client container, psql 17, mariadb client 11.8, redis-cli 8):
Postgres 12 and 18 with a streaming replica, inactive physical and logical slots, a chain three deep, a prepared
blocker and a circle; MySQL 8.4 and MariaDB 11.8 with a broken applier and an unreachable channel;
MariaDB 10.6 with `performance_schema`; Redis 7.4 with a replica; Valkey 8; logins without rights. Only with made-up
rows: wraparound near its limit, lost slots.

**Advice views** (`tools/db/advice.sh`, prefix `ad_`; the same frame, `a` opens them): DATABASES `c` (Postgres)
or `m` (Redis), TABLES `g`, OBJECTS `i` then `b`. They are text only; `E` on a Redis setting is the one change.

- _Settings (`c`)._ Values different from the default, those that wait for a restart, extensions against
  the files on the server, and advice that names its numbers. The memory comes from the server's own
  `/proc/meminfo` and cgroup limit (`pg_read_file`, the right asked first); a login without it gets no size
  advice. Connection strings and values that look like a secret are `***`.
- _Redis (`m`)._ `INFO`, `CONFIG GET *`, `CLUSTER INFO`, then `SCAN` (never `KEYS`) up to `DB_SAMPLE` keys with
  `TYPE` / `MEMORY USAGE` / `TTL`: largest keys and prefixes, marked as a sample when they are one. Passwords
  are "***" or "not set". `E` takes only the names in `RD_CAN` (no `dir`, `dbfilename`, passwords, network):
  `CONFIG SET`, then `CONFIG REWRITE` as its own question, refused without a config file.
- _Growth (`g`)._ `ad_sample_job` adds one sample per database and day to `state/sizes.conf` (0600, `ut_lock`) from
  the rows of a `det` scan that ran anyway; not with a schema filter, in a dry run or in read-only mode of the toolbox.
  Limits: 300 tables, 60 samples a database, 400 in all. The view compares the last with the oldest
  one inside 30 days.
- _Reclaimable space (`b`)._ Postgres: pages needed for the rows by `pg_stats` widths against `relpages`, tables and
  btree indexes from 1M; not judged (never analyzed, hidden, expression index) is counted in the notes;
  TOAST is left out. MySQL / MariaDB: `DATA_FREE`.

**Actions of `tools/db/change.sh`**

- _`X` explain (`xp_`)._ The plan alone first. Measuring runs the query, so it is offered only when the whole
  statement is a read (`cs_read_one`: one statement, `SELECT` / `WITH` / `VALUES` / `TABLE`, `q_class` = read), in a
  read-only transaction that is rolled back, with a statement timeout (MySQL ends `EXPLAIN ANALYZE` there with a
  partial plan and only warning 1317, which is asked for). Left: functions that act outside the
  transaction (`dblink`, ending a session), and the load. SQLite only plans; MySQL measures from 8.0.18.
- _`A` on QUERIES: a saved query as a check (`kc_`)._ `checks.conf` (0600, git-ignored); it runs only while its
  checksum is the one in `state/checks.trust` (`ut_trust_*`), else `query:NAME` is unknown until `A` shows the
  checks and asks. Judged a read at save and at every run, and the server enforces it (read-only transaction,
  timeout; SQLite `query_only` + `-safe`). `rows` counts on the server, `value` takes one number of one row.
  Schedules through `lib/sched.sh` (`cli-toolbox-db-NAME` runs `--check --quiet [--notify CH] query:NAME`); refused
  when `DB_CONF` or `DB_CHECKS` point elsewhere.
- _`C` copy (`cp_`)._ Same engine family, through a pipe on this machine. The same database is found by identity
  (start time + oids, system identifier; MySQL variables), not by name; a replica, a system database and a
  database with the same tables are refused; the target is typed. One table that exists there needs its name typed
  too. Postgres: `pg_restore --single-transaction`. MySQL has no such thing: a half copy is named table by table.
  The `mysqldump` of MariaDB writes the values of generated columns, which MySQL refuses: that copy is
  refused, that dump asked about (`db_gen_bad`). Nothing is dropped after a failure. Both exit codes and the dump's last line are checked; then objects or rows are compared.
- _`E` on USERS: rights (`gr_`)._ Privileges come from a fixed list for each level. PUBLIC, superusers and the tool's own
  login are called out; taking from the last, a role it is in, or PUBLIC needs the name typed. MySQL
  database names get `\_` / `\%`, except with `partial_revokes`; a revoke uses the spelling of the stored grant, or both.
  A role of MariaDB has no host. With `partial_revokes` a revoke also binds a superuser.
- _`E` in the rows viewer: one value (`re_`)._ Full primary key, no views, InnoDB only on MySQL. Values travel as hex and
  are decoded and cast by the server. The `WHERE` has the key and a digest of the whole row as it was read; the
  transaction commits only when exactly one row was hit. The action log gets the statement without values. Binary,
  generated and key columns, several lines and more than 2000 characters are refused.

`cs_edit` is `act_edit` for a prompt between printed lines: without it the cursor stays in the dock and the output that
follows is lost.

Verified live (2027-01-02, throwaway Linux containers): Postgres 18 (two clusters, superuser and plain login), MariaDB 11.8
(two servers), Redis 7.4 and 8.8 (with and without a config file), SQLite 3.49 and 3.54; each action done, refused, in a dry run
and in read-only mode; SQLite and Redis parts and the frames under bash 3.2. MySQL 8.4.13 (2027-01-02, two servers, GTID off and on, `partial_revokes` off and on; bash 5.1 with
MySQL's client, bash 5.2 with MariaDB's 10.11, and 11.8 for the cross checks; dump also through `docker exec` from
Git Bash): scan, `--check`, views, kills, explain, query checks, copy, dump and restore compared by checksum, rights
with roles, row editing of every type in the list above. MariaDB 11.8 again after the shared code changed. Not run: MySQL
with `ANSI_QUOTES` / `NO_BACKSLASH_ESCAPES`, how a dump by a login without the rights to triggers ends
(`mysqldump` says nothing about routines it may not see), a real crontab or Task Scheduler, copies through
`docker exec`.

**Engines with a file of their own** (`mongo.sh` `mg_`, `mssql.sh` `ms_`, `pooler.sh` `pl_`). They print the same tagged rows as
the SQL engines, so lists, details and `--check` are shared. `eng_act` in `handle_ev` gives every key to `EH_act` first: 0 = done
or meaningless there (a toast), 1 = the tool's own action fits. `eng_keys` holds their key hints, `DB_FAMS` the order of the
groups on SERVERS. A pattern like `m*` for MySQL would catch `mongodb` and `mssql` too: write the names.

- _MongoDB._ Only `mongosh` (the old `mongo` shell: `noclient`), `mongodump`, `mongorestore`. A script travels on stdin into a 0600
  file. `connect(uri, user, password)` is in a second one, loaded first (`--file` twice): a syntax error prints the lines around it, and
  they must not hold the login. Nothing secret is in argv. Names and values are JSON strings (`sr_jstr`).
  Rows are printed by `L()` and end with `Z` (`mg_q`, as `db_qz`). Never call the server inside `map` / `forEach`: mongosh cannot
  wait there; nor `return` a call straight out of a `try`, its error passes the `catch` by. A name that `C()` would change is counted, not listed
  (`FINE`): the changed one could be another collection. `__json` keeps 64-bit numbers that `EJSON.stringify` alone would round. `$collStats` / `$indexStats` are asked per
  collection, for half of `DB_TMO`; the rest is listed without figures and a note says so.
  Sessions: `$currentOp` with idle connections; the id is the operation, `cN` a connection, `t…` a session with an open transaction.
  A driver's waiting `hello` counts as idle. `K` is `killOp`, checked against the connection; a second `K`
  `killAllSessionsByPattern` for that one session. `connect` uses `directConnection`: the member asked is the one shown.
  Dump: `mg_there` asks first if the name is there, since mongodump ends with 0 when not. `--archive --gzip` (`.archive.gz`), views and indexes included. Restore lists the archive first (`--dryRun`), never `--drop`; one database can
  go to a new name (`--nsFrom/--nsTo`), an existing target is typed; documents refused count as an error although the program ends with 0.
  Queries: `MG_Q_AWK` allows only known read calls; anything assigned, defined, computed, `$out` or `$merge` asks as a write, and so does a function named without
  a call (`bare()`, over tokens): `[{}].find(db.x.drop)` and `find(eval)` call it. A member that is not called must lead on to another or end the
  query. This is
  a check in the tool: the server has no read-only session. `--check` adds the delay of replica set members (`mg_waits`).
  A password comes from the screen or the container only, so `--check` and `dump` cannot log in elsewhere. Not here: `mongodb+srv`, sharding details, changing roles, locking a user, plans (`.explain()` in `R`), CSV, copy, query checks.
- _PgBouncer / ProxySQL._ Servers of the group POOLERS; DATABASES is the view `p` (`pl_pools`: pools, waiting clients, servers, hostgroups), SESSIONS
  the clients, the other sheets stay empty. PgBouncer answers only `SHOW`, so the marks are psql's `\echo` (`pl_ask`), and
  columns are read by name. In a container: the Unix socket as `pgbouncer` (same system user as the process), ProxySQL with the first pair of
  `admin_credentials`. An image without `psql` (`pgbouncer/pgbouncer`) is `noclient`: add a connection with a user of `admin_users` instead.
  `t` pauses / resumes, always asked. A `PAUSE` that is not done after `DB_QTMO` (60 s when 0) stops being waited for and
  stays in force. ProxySQL does not report whether it is paused.
- _SQL Server._ `sqlcmd`, in the container first (`SQLCMDPASSWORD`, `sa`, `-C` only there, over loopback). Read-mostly: lists from
  catalog views, definitions, rows by primary key (the page's count is `@@ROWCOUNT` in the same batch, never counted lines), counts, `R`, `K` (`KILL`, second press, checked by login time). Each list is a batch of its own, so a missing right
  takes only its own away. `-X` is not used: it makes sqlcmd ignore `SQLCMDPASSWORD`. So a query with a line for sqlcmd itself (`:r`, `:out`, `!!`) is
  refused, `GO` makes it a write, and names from the server arrive without line breaks. A read (`MS_Q_AWK`: starts with `SELECT` / `WITH`, no
  word that changes) runs in a transaction that is rolled back. On Windows the script's path is given with `\`: sqlcmd takes `/` for an option.
  No dump, restore, create, drop or rights.

Verified live (2027-01-02, throwaway Linux containers from Git Bash): Redis 7.4 cluster of six (healthy, failover, moving slot, lost slots) and
three sentinels (with and without quorum), a Redis 6.2 node without slots; MongoDB 8 with a login (every action above, a password with `"`, `\` and `$`) and as a
one-member replica set with a dead second member, also through a local `mongosh` on Linux; PgBouncer 1.25 and ProxySQL 3.1 in a container and over the
network (waiting clients, pause, resume, refused logins). After the review of 2027-01-02: a MongoDB login with few rights, 59 queries for the read check,
a syntax error beside the login, PgBouncer 1.18 with a database named `a/b`. Under bash 3.2: parsing, `--list`, `--check`, the query checks, frames.
**SQL Server has never run against a real server**: only its client's arguments (sqlcmd 15 on Windows) and made-up answers.
Not run: MongoDB with TLS, sharding, MongoDB before 8, PgBouncer before 1.25. A MariaDB client from 11.4 on refuses ProxySQL's
self-made certificate; the tool does not turn that check off.
