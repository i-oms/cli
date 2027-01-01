# Secrets tool: plan

Goal and design: "N8 `secrets`" in the root `PLAN.md`. The contract, the decisions and the limits
are in [AGENTS.md](AGENTS.md).

## Status

| Open                                                                          | State  |
| ----------------------------------------------------------------------------- | ------ |
| A run on macOS (`stat -f`, `/bin/bash` 3.2, BSD `xargs`, pbcopy)               | active |
| A run in a real terminal: hidden prompt, paste, clipboard, reveal in scrollback | active |

Next step: on a Mac, `SECRETS_ROOTS` and `SECRETS_HISTORY` pointed at planted fakes, then
`--list`, one `edit` from stdin and one in the screen.

## Verification

- `./check-frames.sh --quick secrets`, `./check-theme.sh`, `./check-keys.sh`, `./check-gate.sh`
- Containers with planted fakes only; what ran where is in AGENTS.md ("Verified").
