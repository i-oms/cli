# Database Manager — Work Plan

For the `db` tool (`tools/db/`), drawing number `DBS-017`. Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in the root
[PLAN.md](../../PLAN.md) Task 1.

**Files:** `run.sh`, `tool.conf` (name=Databases, desc=Postgres, MySQL,
Redis and SQLite: databases, sizes, sessions, dumps), `connections.conf`
(saved connections without passwords, git-ignored), `settings.conf`,
`PLAN.md`.

---

## Status at a glance

| # | Task | Status |
| --- | --- | --- |
| 1 | Build the db tool | queued |

## Goal

Operate local and remote database servers through their own CLIs (`psql`,
`mysql`/`mariadb`, `redis-cli`, `sqlite3`): connections, databases with
sizes, tables with row estimates and sizes, active sessions and long
queries, users/roles, dump and restore, and an interactive shell — without
storing passwords (`~/.pgpass`, `~/.my.cnf`, `REDISCLI_AUTH` or a prompt).

## Connection schema (`connections.conf`)

`name | engine | host | port | user | database | options (sslmode, socket)`
— auto-discovered entries too: local servers on default ports / sockets,
and database containers from `docker ps` (image postgres/mysql/mariadb/
redis), connected through `docker exec` so no client install is needed.

## Sheets

| # | Sheet | Rows | Detail |
| --- | --- | --- | --- |
| 01 | SERVERS | saved + discovered connections | engine, version, reachable, uptime, connections used/max, size total, replication role |
| 02 | DATABASES | databases of the selected server (Redis: keyspaces db0…) | size, owner, encoding/collation, table count; Redis: keys, expires, memory |
| 03 | TABLES | tables of the selected database, by size | rows (estimate), data/index size, last vacuum/analyze (pg), engine (mysql) |
| 04 | SESSIONS | `pg_stat_activity` / `SHOW FULL PROCESSLIST` / `CLIENT LIST` | user, client, state, query (truncated, full in `v`), duration (amber > 1 min, coral > 10 min), waiting/locks |
| 05 | USERS | roles/users and their grants | |

## Keys

`Enter` drill down (server → databases → tables), `e` open the engine shell
on the selection (outside the TUI), `i` new connection / database / user
(forms), `d` drop database / user (typed-name confirmation, refuses
system DBs: postgres, template0/1, mysql, sys, information_schema), `K` on
SESSIONS cancel query (`pg_cancel_backend`) / `KILL QUERY`, second `K` =
terminate, `D` dump (to the backup tool's format: `.sql.gz` / `-Fc` /
`.rdb`), `U` restore a dump into a new or existing DB (confirmed), `v` view
DDL (`pg_dump -s -t`, `SHOW CREATE TABLE`) / full query, `x` vacuum/analyze
/ optimize table, `r`, `/`.

## Advanced

- All queries are fixed, read-only catalog queries with machine-friendly
  output (`psql -AtF'|'`, `mysql -N -B`), run in the background with a
  timeout; never string-interpolate user input into SQL without quoting
  identifiers (`quote_ident` equivalent in bash for names, refuse others).
- Secrets: never in argv where avoidable (`PGPASSWORD` env for a one-off
  prompt, `MYSQL_PWD` avoided in favour of `--defaults-extra-file` temp
  file 0600 deleted immediately).
- Docker-exec mode reuses the docker tool's `dk` wrapper rules
  (MSYS path conversion off).

## Steps

- [ ] 1. Connections (saved + discovered incl. docker) + SERVERS sheet.
- [ ] 2. Postgres: databases, tables, sessions, users, dump/restore.
- [ ] 3. MySQL/MariaDB parity; Redis; SQLite (file-based).
- [ ] 4. Actions with guards.
- [ ] 5. Verify + docs, clear task.

## How to verify

Throwaway postgres, mysql and redis containers with seed data: every sheet,
cancel/terminate a `pg_sleep`, dump/restore round trip, drop guards; SQLite
scratch files; frame sweep.

## Known limitations (expected)

MongoDB out of scope for v1; remote servers need the client installed
locally (or docker-exec for local containers).

## Next step

Queued after `backup`.
