# AGENTS.md: the `docker` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5b). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5b. The `docker` tool

Entry: `tools/docker/run.sh` (`./cli.sh docker`, or directly). Drawing number
`DKR-002`. Flags: `--list`/`-l` (plain tables of all six sheets; exit 1 when
the engine is down or docker is missing), `--help`/`-h` (header lines 5–20,
same rule as the agents tool). No TTY → `--list`.

**Actions without the TUI** (`cli_verb`, docs/dev/dispatcher.md): `start` /
`stop` / `restart` / `kill` / `remove CONTAINER` (name or short id; not images,
volumes, networks or compose). `start` resumes a paused container. The
anonymous-volumes question is `confirm_extra`: `--yes` never deletes data.

**Sheets** (tabs `01`–`06`, also keys `1`–`6`): containers, images, volumes,
networks, compose, system. Compose projects are **derived from container
labels** (`com.docker.compose.project`, `.working_dir`, `.config_files`,
`.service`), so listing needs no compose plugin. Usage counts (image → its
containers, volume/network → members) are computed in `derive`, fork-free.
Each sheet remembers its own selection (`SEL_MEM`).

**Data path — never call docker in front of the UI.** Every docker launch
costs 1–6 s from Git Bash on Windows (≈0.5 s from PowerShell; `docker info`
7 s), and in parallel they finish 2–3× sooner than in a row. So:

- `scan_job` (background, `bg_start`) runs `ps -a`, `images`, `volume ls`,
  `network ls` in parallel. `ps` doubles as the reachability check (its
  exit code and first stderr line become `ENGINE=down` + `ENGINE_ERR`).
  `docker version` and the compose probe only run on a **full** scan:
  the first one, after the engine was down, or after a context switch
  (`ENGINE_VER="…"` forces one). Do not add calls to this job casually —
  each one is seconds on Windows.
- `extra_job` follows: `system df` + `stats --no-stream`, filling the
  system sheet, the CPU column and the memory/net/disk details (`…` until
  then, `EXTRA_PENDING`).
- `inspect_job` follows the selection: one `docker inspect --size
--format <F_X>` call for the shown container (state, config, env, labels,
  mounts, networks, published ports, HostConfig limits), started by
  `sheet_idle` (`IDLE_EVERY=1`) only when no scan/extra/act job runs, and
  chained from `job_collect` when the selection moved meanwhile — so
  fast arrowing never queues a call per keypress. Results land in the
  `X_*` cache (parallel to `C_*`, cleared by every scan); a failed fetch
  marks the id attempted so the idle tick does not retry it every second.
- `docker info` / `docker context show` are never on the refresh path; the
  context is read from `DOCKER_CONTEXT`, `DOCKER_HOST`, or
  `~/.docker/config.json` (`docker_context`).
- Output is `|`-separated Go templates (`F_C`, `F_I`, …) with the free-form
  command last, parsed by `IFS='|' read`.
- `dk` wraps docker with `MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*'`, so Git
  Bash never rewrites `/bin/sh` or container paths. Always call `dk`, never a
  bare `docker`. `dk_tty` adds `winpty` for `-it` under mintty. Both live
  in `lib/docker.sh` (shared with the db tool); a lone copy of the folder
  gets a one-line `dk` fallback for `--list`.

**Actions.** `JOB` is `scan`, `extra`, `act` or `inspect`; only one
background job runs, and `inspect` is the lowest priority (it starts only
when the other three are idle).
Quick state changes (`t`, `R`, `p`, `Enter` on a stopped container, compose
up/stop/restart) go through `quick` → `act_job` with the spinner and a
`✔`/`✖` toast, then a rescan; while one runs, other actions and `r` are
refused with a toast. Everything interactive or destructive (`e` shell, `L`
logs, `v` raw inspect, `S` stats, `i` run/pull/create, `d` remove/down, `K` kill,
`c` prune, `X` context) opens an action screen (`term_open`/`term_close`,
DESIGN.md §5): the exact command printed by `run_shown`, `confirm_yes` before
anything destructive (named volumes and "all unused images" are separate
questions), Enter to return. `term_open` traps INT to a no-op, so Ctrl-C ends
`logs -f`/`stats`, not the tool. Compose commands run through `compose_in`,
which `cd`s into the project's working dir and passes its existing config
files, so a compose file in the caller's directory is never used. Built-in
networks (`bridge`, `host`, `none`) cannot be removed.

**Marks (multi-select).** `Space` marks, `a` marks all shown / none, `Esc`
drops them; switching sheets drops them too. Marks are stored by identity in
`MARKS` (`" key key "`, from `item_key`: full container id, image `repo:tag`
or id, volume name, network id), so they survive a rescan and a search, and
`NMARK` counts hidden marked rows too. With marks, `d` (all sheets 0–3), `t`,
`R`, `K` and `x` (containers) act on every marked item with **one**
confirmation and **one** docker command; built-in networks are skipped.
Every bulk action ends with `clear_marks` (resets and recounts at once).

**Age filter.** Container, image, network and build-cache prunes, and system
prune without `--volumes`, ask for a minimum age: `12h`, `30m`, `7d` (days
become hours, since Docker's `until` takes Go durations). An answer that does
not parse **cancels** the prune, so a typo can never widen it to any age.
Volume prune has no `until` in Docker and never asks.

**Container logs (`x`, system row "Container logs").** On Docker Desktop the
log files live inside the engine's VM, unreachable from the host. `log_helper`
runs `alpine` (`DOCKER_TOOL_HELPER_IMAGE` overrides it) with
`--rm --network none --log-driver none -v <DockerRootDir>/containers:/c` and
the `LOG_SH` script: `size` sums `*-json.log*` (json-file driver) and
`local-logs/` (local driver, Docker Desktop's default); `clear` empties the
live file with `: >` and deletes rotated files. Verified on Docker 29 with
both drivers: the engine keeps appending and `docker logs` keeps working.
`DockerRootDir` comes from `docker info` once per session (`log_root`, slow,
only on this path).

**Jump** (`O`, `jump_to`, AGENTS.md §8 `host_tool`): logs, from a container.

**Details and the inspect screen.** The container pane draws CPU and memory
as Disk-style meters (`det_meter_row`, pct parsed from the scanned
`C_CPU`/`C_MEMP`; the System sheet's reclaimable likewise), then, once the
inspect fetch landed, health/restarts/exit/OOM, started time, IPs, image id,
writable size, memory/CPU limits (only when set), restart policy, network
mode, log driver, privileged, user, detailed mounts (`dest <- source
(type, rw · name)`, tmpfs included via `HostConfig.Tmpfs`) and an env
**count** (`N vars · I inspect`) — values
never appear in the pane or in `--list`. `I` opens the structured inspect
screen (`insp_render`, DESIGN.md §5 "Inspect sub-view"): scrollable sections
State / Config / Environment (full `KEY=value`) / Labels / Mounts /
Networks / Ports / Host / Size, every line `ctl_clean`ed; `v` there (and
`v` on the list) still pages the raw `docker inspect` JSON. The `F_X`
template guards every optional map key with `with (index …)` — a missing
key (`Health` without a healthcheck, `IPv6Address` with IPv6 off, a bind
mount's `Name`) is a template **error**, not an empty value — prints the
bool fields with `%v` (`%s` gives `%!s(bool=…)`), and puts the free-form
fields last (State error, workdir, entrypoint/cmd, env, labels).

**Footer keys** are fitted per sheet by `sheet_keys_fit` (lib; the tool lists
its pairs in the `sheet_keys` hook) (drops lowest-priority
pairs until the line fits; the leave keys always stay). In compact layout a
fresh toast (`TOAST != TOAST_ACK`) takes the key row until the next key.
The detail pane scrolls when too tall (`det_trim`, DESIGN.md §5 "Detail
focus"), so the caption and the action hints always show. Graphs: the
container pane is grouped (`det_sub` resources / config / attached) and adds
`cpu hist` / `mem hist` sparklines from `HS_ID`/`HS_CPU`/`HS_MEM` — one
sample per stats pass (each scan), kept across scans by full id, 24 values,
shown from the second sample; images show their share of all listed sizes
and the five largest as bars (sizes parsed by `dk_kb`, decimal units as
docker prints them; shared layers make the share approximate); compose
projects a state stack; the System sheet the `docker system df` sizes as a
stack and reclaimable space as bars. No extra docker calls.

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns")
add image, ports and status (containers), age and users (images), users and
project (volumes), users and scope (networks), folder (compose) and
active/total (system), all from the scan's own arrays.
