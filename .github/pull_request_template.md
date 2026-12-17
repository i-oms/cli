## What and why

<!-- One or two sentences. Link the issue or PLAN.md task. -->

## Checklist

- [ ] `./check.sh` passes (or `./check.sh --quick` and the reason)
- [ ] Bash 3.2 safe: no `${var,,}`, `declare -A`, `mapfile`, fractional `read -t`
- [ ] No new dependencies; UI changes reuse `lib/tui.sh` and follow DESIGN.md
- [ ] `./check-frames.sh <tool>` passes for layout changes
- [ ] Docs updated: `CHANGELOG.md` `[Unreleased]`, and README / `docs/` / the tool's `AGENTS.md` when behavior changes

## Tested on

- [ ] Linux
- [ ] macOS (stock `/bin/bash`)
- [ ] Windows + Git Bash
