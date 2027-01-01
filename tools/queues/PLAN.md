# Queues tool: plan

Goal and design: "N10 `queues`" in the root `PLAN.md`. The contract, the decisions and the limits
are in [AGENTS.md](AGENTS.md).

## Status

| Open                                                                                  | State   |
| ------------------------------------------------------------------------------------- | ------- |
| Redis connections saved in the db tool (needs a shared reader in `lib/`, owner decides) | blocked |
| A cluster: Kafka with three brokers and one stopped, RabbitMQ quorum with a node down   | active  |
| Kafka with SASL and a login file, Kafka 3, RabbitMQ 3                                  | active  |
| A run on macOS and in a real terminal (mouse)                                         | active  |

Next step: three `apache/kafka` containers, stop one, and compare the sheet with
`kafka-topics.sh --describe --under-replicated-partitions`.

## Verification

- `./check-frames.sh --quick queues`, `./check-theme.sh`, `./check-keys.sh`, `./check-gate.sh`
- Live, never without the limits, so that no other broker is asked:
  `QUEUES_CONTAINERS='tb-queues-*' QUEUES_HOST=0 ./cli.sh queues --list`, with `rabbitmq:4-management`,
  `apache/kafka`, `nats -js`, `natsio/nats-box` and `redis:7.4-alpine` under such names.
