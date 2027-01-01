# DNS tool: plan

Goal and design: "N7 `dns`" in the root `PLAN.md`. The contract, the decisions and the limits
are in [AGENTS.md](AGENTS.md).

## Status

| Open                                                                               | State  |
| ---------------------------------------------------------------------------------- | ------ |
| A run against each real provider with the owner's keys (reading first)             | active |
| Namecheap changes (setHosts replaces all hosts: read all, change one, compare)     | active |
| SRV changes at GoDaddy and Linode, CAA at GoDaddy (separate fields, only shown)    | active |

Next step: `toolbox dns --list ZONES`, then `--list ZONE`, on a machine with keys, and compare
the records with the provider's own page. Then one add / edit / undo in a zone that is not used.

## Verification

- `./check-frames.sh --quick dns`, `./check-theme.sh`, `./check-keys.sh`, `./check-gate.sh`
- The providers were played by a small server on `127.0.0.1` (`DNS_TEST_API`), with the key file
  in a scratch `ACME_HOME`; Route 53 by a stand-in `aws`; the resolvers were the real programs.
