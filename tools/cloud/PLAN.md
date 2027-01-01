# Cloud tool: plan

Goal and design: "N9 `cloud`" in the root `PLAN.md`. The contract, the decisions and the limits
are in [AGENTS.md](AGENTS.md).

## Status

| Open                                                                                 | State  |
| ------------------------------------------------------------------------------------ | ------ |
| A run against each real provider with the owner's login (reading first)              | active |
| Who may read a bucket at Scaleway; OSS buckets; boot volumes at Oracle               | active |
| Stop and start of one unused instance per provider that is in use                    | active |

Next step: `toolbox cloud --list`, then `--list TARGET`, on a machine that is signed in, and compare
each sheet with the provider's own console. Then stop and start one instance that is not used.

## Verification

- `./check-frames.sh --quick cloud`, `./check-theme.sh`, `./check-keys.sh`,
  `./check-gate.sh tools/cloud/run.sh tools/cloud/providers/*.sh`
- AWS: the real `aws` against a moto server. The others: each real program against one small HTTP
  server that answers with the examples of the provider's API reference, in containers without a
  way out. The recorded answers were read again with bash 3.2 and busybox awk: the same lists.
