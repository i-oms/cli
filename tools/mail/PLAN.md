# Mail tool: plan

Goal and design: "N11 `mail`" in the root `PLAN.md`. The contract, the decisions and the limits
are in [AGENTS.md](AGENTS.md).

## Status

| Open                                                                                  | State  |
| ------------------------------------------------------------------------------------- | ------ |
| A run on macOS and in a real terminal (mouse, Ctrl-C while following a test mail)      | active |
| A server with systemd: the journal as the mail log, not a stand-in                     | active |
| A server on the internet: PTR, `opendkim-testkey` and the real blacklists              | active |
| Exim 4.97 or later (new id form)                                                       | active |

Next step: `toolbox mail --list` on a mail server, then compare with `postqueue -p` and `postconf -n`.

## Verification

- `./check-frames.sh --quick mail`, `./check-theme.sh`, `./check-keys.sh`, `./check-gate.sh`
- Live: containers on `docker network create --internal`, with a toy SMTP server as `relayhost`, so
  that no mail can leave. Never test with a server that reaches the internet.
