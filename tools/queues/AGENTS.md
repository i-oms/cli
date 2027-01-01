## 5zk. The queues tool (`tools/queues/`)

RabbitMQ, Kafka, NATS JetStream and Redis streams, each through its own program. A sheet tool
(BROKERS, QUEUES, CONSUMERS, USERS) on `lib/rows.sh`; it writes no file of its own.

**Finding brokers** (`scan_find`). One `docker ps`, by the last part of the image's name, and the
usual ports of this machine (5672, 9092, 4222, 6379) that no container publishes. Limits:
`QUEUES_CONTAINERS` (name patterns, `none` = docker is not asked), `QUEUES_HOST=0` (not this
machine). Elsewhere: `QUEUES_KAFKA=host:port`, `NATS_URL` / `NATS_CONTEXT`. A broker's id is the
container's name or `local:KIND`. **Tests and `check.sh` must set both limits**, or they ask the
brokers of whoever runs them.

**Talking to them.** `bk_sh` runs a script for `sh` in the container (`docker exec`) or here, `bk` one
command, `bk_http` the management API of RabbitMQ (bash speaks HTTP over `/dev/tcp`: the image has no
curl). All are bounded by `ut_tmo`, and by `timeout` inside, since killing `docker exec` leaves the
program running there. The image of NATS has no shell: `nats` here through a published port, or a
`natsio/nats-box` container in scope.

**Logins** are variables of the programs (`RABBITMQADMIN_USERNAME` / `_PASSWORD`, `REDISCLI_AUTH`,
`NATS_USER` / `_PASSWORD` / `_TOKEN`), passed on by name (`docker exec -e NAME`) and only to brokers of
that kind; else what the container itself has (`REDIS_PASSWORD`, `RABBITMQ_DEFAULT_*`). Kafka:
`QUEUES_KAFKA_CONFIG`, a properties file (in a container: its path in there). None is an argument,
and every text of a broker goes through `act_mask`.

**Reading.** Scripts answer in lines that start with a random word (`$M S`, `R`, `I`, `Z`), so nothing a
broker prints passes as structure; without `Z` the answer is "cut short". What failed is an `err`
row, and the broker is `partial`. Values are data: names with control characters, `|`, `\`, a leading
`-` or bad UTF-8 are marked odd and never given back to a program, and bash does arithmetic only on
what matched a number. The kind of a consumer group is `cg` (`group` is a heading in `lib/rows.sh`).

**Rates** need two readings. The counters of the last scan are in `BG_DIR`; the screen reads once
more after the first scan, at least `RATE_GAP` seconds later. `--list` and `--json` have no rates.

**Peeking** (`D`, 1 to 100, 4000 characters each). Kafka: partition and offset, no group. NATS:
`STREAM.MSG.GET`. Redis: `XRANGE` / `XREVRANGE`. RabbitMQ can only take and requeue, which sets
"delivered before", may change the order and counts against a delivery limit: it says so, asks, and
goes through the gate. Its streams cannot be read that way and are refused.

**Changing** (`pick_row` → `fresh` → typed name → `fresh` → `run_shown`). The broker is read again before
the question and after the name; the change stops when the object is gone or its number of readers
differs, and a new depth is shown. `amq.*`, `__*` and odd names are refused.

- The option `--topic` of `kafka-topics` is a pattern (`a.b` also deletes `aXb`): dots are escaped.
- `kafka-consumer-groups` and `kafka-delete-records` end with 0 after an error: `kf_reset` and
  `kf_purge` read the output. `redis-cli -e` exists since 7 only: `rd_do` does the same.
- Reset: Kafka groups only, state Empty and no members, plan of `--dry-run`, question, typed name,
  read again, `--execute` (Kafka refuses an active group too).
- Refused: purge of a compacted topic and of a RabbitMQ stream (the brokers cannot).

**`--check`** critical: broker down or an alarm, a queue over `QUEUES_DEPTH_CRIT` or a group over
`QUEUES_LAG_CRIT` (100000), a partition without a leader, a queue without its majority. Warning: over
`_WARN` (10000), messages or lag and nobody reads, under-replicated. Unknown: login refused, no
program, what could not be read. Depth counts for RabbitMQ queues and for NATS streams that keep a
message until it is acknowledged; a log (Kafka, Redis, other NATS streams) counts by lag.

**Checked** 2027-01-01, live: RabbitMQ 4.4.2, Kafka 4.4.0, NATS 2.15.4 with CLI 0.5.1, Redis 7.4.12 and
6.2.24, each through `docker exec` from Git Bash and as a broker "of this machine" on Linux; every
verb; the screen in tmux; bash 3.2 (Redis); the parsers in gawk, mawk and busybox awk with the same
result; wrong and right logins of Redis, NATS and the management API; a Kafka that does not answer.
**Only fixtures or not at all:** clusters (under-replicated, leaderless, offline members), RabbitMQ
alarms, NATS through a published port with the host's `nats`, Kafka with a login file, Kafka before 4.2
(`--property`), Valkey, KeyDB, RabbitMQ 3, macOS, `sudo rabbitmqctl`, more than 256 streams.

**Limits.** A cluster in several containers shows its queues once per container; a Redis cluster only
the keys of that node; Redis over TLS or from before 6.0 is not read. At most 20 vhosts, 200 streams
with consumers and 300000 Redis keys (then it says so). On Windows RabbitMQ and Kafka only in containers.
Connections saved in the db tool are not used: its reader is in `tools/db/run.sh`.
