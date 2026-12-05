# Database Manager — Work Plan

For the `db` tool (`tools/db/`), drawing number `DBS-017`. Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in the root
[PLAN.md](../../PLAN.md) Task 1. The tool's contract is AGENTS.md §5q (text in
`HANDOFF.md` until the coordinator merges it).

**Files** (all in this folder)

| File | Role |
| --- | --- |
| `run.sh` | The TUI (`./cli.sh db`), `--list`, `--help` |
| `tool.conf` | name=Databases, desc=Postgres, MySQL, Redis and SQLite… |
| `connections.conf` | Saved connections, no passwords (created by `i`, git-ignored) |
| `settings.conf` | UI preferences (created on first change, git-ignored) |
| `HANDOFF.md` | Doc text for the shared docs (deleted after the merge) |
| `PLAN.md` | This file |

---

## Status at a glance

| # | Task | Status |
| --- | --- | --- |
| — | No outstanding tasks | — |

## Next step

One live run in a real terminal (cannot be done headlessly): Windows Terminal
and mintty (Git Bash), a Linux host with local `psql`/`mysql`, and macOS with
`/bin/bash` 3.2. Check mouse and tab clicks, `e` into `psql`/`mariadb`/
`redis-cli` through `docker exec -it` (mintty → winpty) and back, `v` in
`less`, `A` hidden password entry, the SESSIONS sheet refreshing on its own,
`K` then `K` again within 10 s, and resize between full and compact.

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

## Known limitations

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
