# Verification

Moved unchanged from `AGENTS.md` §6; "§" numbers still refer to
`AGENTS.md` and its tool files. Read this before changing what it covers.

This environment has **no real TTY**, so the interactive UI cannot be exercised
directly. Verify what you can, and say plainly what you could not.

**Fast checks (always run):**

```sh
./check.sh                  # --quick skips the slow --list runs (disk, logs, health)
```

It covers, in sections: `bash -n` over every script; the two portability
greps below; `check-theme.sh`; `check-keys.sh`; `check-gate.sh`; `cli.sh list`, `help` and `version`;
`does-not-exist` exiting 2; an unknown word or option exiting 2 in every tool; the files remote mode copies; every tool's `--help` (exit 0, at least 5 lines)
and `--list` with the exit codes §5 documents as acceptable (docker, nginx,
services, ports, hosts, logs, wsl: 0 or 1; `logs --check`: 0 or 2; the rest 0);
every tool's `--check` (exit 0-3); every tool's `--list --json` (valid JSON, no key twice; parsed by node or
python3, skipped without either); `needs=` in every `tool.conf` against
`docs/tools.md`; and `git ls-files -s` recording `100755` for every script. It points the
tools' watch / saved-search / threshold / roots overrides at a scratch folder,
so a run never contacts a watched host, reads the developer's saved searches
or writes state into the checkout. The commands it runs:

```sh
bash -n cli.sh
bash -n lib/tui.sh
bash -n lib/ports.sh
bash -n lib/procs.sh
bash -n lib/net.sh
bash -n lib/sshkeys.sh
bash -n lib/dates.sh
bash -n lib/dnskeys.sh
bash -n lib/docker.sh
bash -n lib/util.sh
bash -n tools/agents/run.sh
bash -n tools/docker/run.sh
bash -n tools/nginx/run.sh
bash -n tools/ssl/run.sh
bash -n tools/ssh/run.sh
bash -n tools/services/run.sh
bash -n tools/ports/run.sh
bash -n tools/hosts/run.sh
bash -n tools/disk/run.sh
bash -n lib/sched.sh
bash -n tools/cron/run.sh
bash -n tools/firewall/run.sh
bash -n tools/users/run.sh
bash -n tools/proc/run.sh
bash -n tools/net/run.sh
bash -n tools/env/run.sh
bash -n tools/git/run.sh
bash -n tools/backup/run.sh
bash -n tools/backup/types.sh
bash -n tools/db/run.sh
bash -n tools/db/search.sh
bash -n tools/db/insight.sh
bash -n tools/db/mongo.sh
bash -n tools/db/mssql.sh
bash -n tools/db/pooler.sh
bash -n tools/logs/run.sh
bash -n tools/health/run.sh
bash -n tools/runners/run.sh
bash -n tools/runners/upgrade.sh
bash -n tools/wsl/run.sh
bash -n tools/vpn/run.sh
bash -n tools/fleet/run.sh
bash -n tools/updates/run.sh
bash -n tools/system/run.sh
bash -n tools/storage/run.sh
bash -n tools/security/run.sh
bash -n tools/metrics/run.sh
bash -n tools/map/run.sh
bash -n tools/proxy/run.sh
bash -n tools/apps/run.sh
bash -n tools/dns/run.sh
for f in tools/cloud/run.sh tools/cloud/providers/*.sh; do bash -n "$f"; done
bash -n tools/queues/run.sh
bash -n tools/mail/run.sh
bash -n tools/vm/run.sh
bash -n tools/k8s/run.sh
bash -n tools/secrets/run.sh
./check-theme.sh            # no entry redefines a shared theme function
./check-keys.sh             # no key bound twice or hidden by a shared one
./check-gate.sh             # no direct change without asking the dry-run gate
./cli.sh list
./cli.sh agents --list      # 24 rows from agents.conf
./cli.sh agents --help
./cli.sh docker --help
./cli.sh docker --list      # read-only; exit 1 when the engine is down
./cli.sh nginx --help
./cli.sh nginx --list       # read-only; exit 1 when nginx is not found
./cli.sh ssl --help
./cli.sh ssl --list         # read-only; Let's Encrypt certs (certbot, acme.sh), DNS keys
./cli.sh ssh --help
./cli.sh ssh --list         # read-only; reads ~/.ssh (no network)
./cli.sh services --help
./cli.sh services --list    # read-only; exit 1 when no service manager answers
./cli.sh ports --help
./cli.sh ports --list       # read-only; probes watched remote host:ports
./cli.sh hosts --help
./cli.sh hosts --list       # read-only; reads the system hosts file
./cli.sh disk --help
./cli.sh disk --list        # read-only; measures caches (minutes on a big temp dir)
./cli.sh cron --help
./cli.sh cron --list        # read-only; crontab, system cron, timers, Task Scheduler
./cli.sh firewall --help
./cli.sh firewall --list    # read-only; rules need root on Linux (sudo -n when allowed)
./cli.sh users --help
./cli.sh users --list       # read-only; full detail needs root
./cli.sh proc --help
./cli.sh proc --list        # read-only; two samples 1 s apart
./cli.sh net --help
./cli.sh net --list         # reads interfaces; runs the watched checks (none by default)
./cli.sh env --help
./cli.sh env --list         # read-only; asks every runtime on PATH for its version
./cli.sh git --help
./cli.sh git --list         # read-only; scans the folders in tools/git/roots.conf
./cli.sh backup --help
./cli.sh backup --list      # read-only; jobs and snapshots (exit 0 with no jobs)
./cli.sh db --help
./cli.sh db --list          # read-only; probes the servers it can see
./cli.sh logs --help
./cli.sh logs --list        # read-only; lists sources and counts errors (10-60 s on Windows)
./cli.sh logs --check       # read-only; exit 2 with no saved searches
./cli.sh health --help
./cli.sh health --list      # read-only; runs every check once (about a minute on Windows)
./cli.sh health --check     # exit 0 ok / 1 warning / 2 critical; records tools/health/state/
./cli.sh runners --help
./cli.sh runners --list     # read-only, local only; runner folders and their recent jobs
./cli.sh wsl --help
./cli.sh wsl --list         # read-only; exit 0 off Windows, 1 when wsl.exe is missing
./cli.sh vpn --help
./cli.sh vpn --list         # read-only; wg needs root for peers (sudo -n when cached)
./cli.sh does-not-exist     # exits 2, prints the tool table
```

**Portability audit (`check.sh` runs both; each must print nothing):**

```sh
# bash 4+ constructs that break stock macOS /bin/bash 3.2
grep -nE '\$\{[A-Za-z_][A-Za-z0-9_]*(,,|\^\^)\}|declare -A|mapfile|readarray|local -n|\[\[ -v |-t [0-9]+\.[0-9]' \
  cli.sh bootstrap.sh check*.sh lib/*.sh tools/*/run.sh
# CRLF must never reach a committed script
grep -l $'\r' cli.sh bootstrap.sh check*.sh lib/*.sh tools/*/run.sh .gitattributes .github/workflows/*.yml
```

`check.sh` scans the same files minus itself: its own source carries the
patterns as text and would match. It runs with `$BASH` for every child, so
`/bin/bash check.sh` (stock macOS 3.2) is the real test; CI does exactly that.

Then run the scripts with `bash cli.sh` as well as `./cli.sh`: a missing
executable bit is a macOS/Linux failure that Git Bash hides.

**Frame rendering** (the usual way to check layout changes): the committed harness
`./check-frames.sh [--quick|--full] [target]` does this sweep for every tool —
`frames.sh` next to each entry (and at the root for the dispatcher) seeds fixture
states, the driver renders them at the boundary grid in all three color depths,
and `--full` adds the 40–200 × 8–50 geometry sweep for the states its `frames_deep`
hook names. `check.sh` runs `--quick all` (skip with `--no-frames`). The contract
is in CONTRIBUTING.md ("Frame check"); the manual recipe below is what the harness
automates, and still the way to inspect one frame by hand:

1. Export `TOOLBOX_THEME_FILE` to a scratch path **before** sourcing: the
   library fixes the theme file when it is sourced, and without it a test
   reads and writes the user's root `settings.conf`. Then source
   `tools/agents/run.sh` (or `cli.sh`) — safe because `main` is guarded
   by `[[ "${BASH_SOURCE[0]}" == "$0" ]]`. Note: sourcing runs `load_catalog`
   / `load_tools` and sources `lib/tui.sh`.
2. Set `SETTINGS_FILE` to scratch too, **after** sourcing (the entry script
   sets it). Set `TUI_TITLE`, `TUI_DWG` and
   `COLOR_MODE` yourself: the library has no way to know which tool is
   rendering (both are set in `main`/`run_tui`, which sourcing skips).
3. Call `detect_colors`, then `make_blanks`.
4. Set `COLS`, `ROWS`, `OS_NAME`, `SHELL_NAME`, `NODE_VER`, `NPM_VER`, seed
   `INSTALLED`, then `build_list`.
5. Set state (`DENSITY`, `MODE`, `SEL`, `QUERY`, `SEARCHING`, `HELP`,
   `SETTINGS`, `TOAST`) and call `render` with output redirected to a file.
   These state names are reset by sourcing, so apply overrides after it; use
   `FORCE_*` variables in a harness if you need to distinguish source-time
   values from injected ones.
6. Replay the escape stream with a small script: split on `ESC[<row>;<col>H`,
   strip SGR sequences, and assert every row length ≤ `COLS` and every cursor
   address ≤ `ROWS`. The divider must sit on the same column in every row of a
   frame (`lw = floor(cols*46/100)` clamped to `[36, cols-26]`).
7. Sweep: widths 40–200, heights 8–50. Re-check after every state change
   (help, settings, search, compact toggle, toast, long names, busy).
8. Busy state: set `SIZES_PENDING=1` and `BUSY_MSG` (and a non-zero `BG_PID`
   if you want `bg_busy` true) to render the spinner and `…` sizes without a
   job. For the real path, call `start_scan`, then loop `scan_collect` until
   `bg_busy` fails, and `bg_cleanup` at the end. Time with `$EPOCHREALTIME`
   (bash 5, harness only), not `$(date)`: a fork costs ~250 ms on this host
   and swamps the measurement.

**Event driving:** call `handle_ev` directly with `UP`, `DOWN`, `TAB`, `END`,
`KEY:/`, `KEY:s`, `KEY:q`, `MOUSE:0;80;9M`, etc., then re-render and re-check
alignment. `handle_ev` returns 1 to mean "quit". The dispatcher is source-safe
the same way (`load_tools` runs at source time), so `source cli.sh`, set
`COLS`/`ROWS`, then call `render` to check the toolbox TUI with the same replay
script.

**Not verifiable here:** real mouse events, truecolor rendering, alternate
screen and cursor restore, key repeat — and stock macOS bash 3.2 itself. State
that explicitly in your report and ask the user to run `./cli.sh agents` in
Windows Terminal or Git Bash, and `./cli.sh` on a Mac with the system bash
(`/bin/bash cli.sh` also proves the 3.2 path). Keep the 3.2-only paths
(`READ_TMO=1`, `nocasematch` search) reviewed by reading, since they cannot be
exercised in this environment.

Test artifacts (frame dumps, `.tui-test/`, `settings.conf`) are git-ignored;
delete them after use.
