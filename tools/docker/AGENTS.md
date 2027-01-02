# AGENTS.md: the `docker` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5b). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5b. The `docker` tool

Entry: `tools/docker/run.sh` (`./cli.sh docker`, or directly). Drawing number
`DKR-002`. Flags: `--list`/`-l` (plain tables of every sheet; exit 1 when
the engine is down or docker is missing), `--help`/`-h` (header lines 5–20,
same rule as the agents tool). No TTY → `--list`.

**Actions without the TUI** (`cli_verb`, docs/dev/dispatcher.md): `start` /
`stop` / `restart` / `kill` / `remove CONTAINER` (name or short id; not images,
volumes, networks or compose). `start` resumes a paused container. The
anonymous-volumes question is `confirm_extra`: `--yes` never deletes data.
On a production machine `stop` and `restart` ask too (`cli_prod`), so they need `--yes --confirm HOST`;
the keys `t` and `R` on the screen do not ask.

**Sheets** (tabs `01`–`06`, also keys `1`–`6`): containers, images, volumes,
networks, compose, system; `07` swarm exists only while the scan sees a network
of scope `swarm` (`derive` sets `SWARM` and `SHEETS`). Compose projects are **derived from container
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
  then, `EXTRA_PENDING`); also `ev_count` (events), `reg_list` (a file read)
  and, in a swarm only, `swarm_scan`.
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
Quick state changes (`t`, `R`, `p`, `Enter` on a stopped container) go through `quick` → `act_job` with the spinner and a
`✔`/`✖` toast, then a rescan; while one runs, other actions and `r` are
refused with a toast. Everything interactive or destructive (`e` shell, `L`
logs, `v` raw inspect, `S` stats, `i` run/pull/create, `d` remove/down, `K` kill,
`c` prune, `y` copy, `E` limits, `X` context) opens an action screen (`term_open`/`term_close`,
DESIGN.md §5): the exact command printed by `run_shown`, `confirm_yes` before
anything destructive (named volumes and "all unused images" are separate
questions), Enter to return. `term_open` traps INT to a no-op, so Ctrl-C ends
`logs -f`/`stats`, not the tool. Built-in
networks (`bridge`, `host`, `none`) cannot be removed.

**Marks (multi-select).** `Space` marks, `a` marks all shown / none, `Esc`
drops them; switching sheets drops them too. Marks are stored by identity in
`MARKS` (`" key key "`, from `item_key`: full container id, image `repo:tag`
or id, volume name, network id), so they survive a rescan and a search, and
`NMARK` counts hidden marked rows too. With marks, `d` (all sheets 0–3), `t`,
`R`, `K` and `x` (containers) act on every marked item with **one**
confirmation and **one** docker command; built-in networks are skipped.
Every bulk action ends with `clear_marks` (resets and recounts at once).

**Prune preview.** Every prune (`c`, the system rows, system prune) goes
through `prune_go`: list what goes (`pv_read KIND` → `PV_KEY` / `PV_ROW` /
`PV_NOTE`), ask, read again, and show the list again when something new joined
it; only then prune. A read that fails stops the prune with the engine's error,
it is never "nothing to remove". The rules are the engine's own (moby's
`prune.go` per kind), not guesses; change them only with the matrix below:

- containers: everything not running, `until` against the creation time;
- networks: no *running* container (a stopped one that needs it is named in the
  row), none of the built-in, swarm-ingress or config-only ones;
- volumes: local driver, no driver options, no container at all. From API 1.42
  only anonymous ones (label `com.docker.volume.anonymous`) unless `-a`; before
  that every unused one, named too, and the screen says so. `system prune
  --volumes` never takes named ones on 1.42+, `-a` or not;
- images: the containerd store drops names one by one and keeps the last name
  of an image that a container uses by id; the graph store judges whole images.
  `pv_images` has both (`docker info` tells the store). `-a` listings are needed:
  since docker 29 the plain one leaves dangling images out;
- build cache: `docker builder du` for a build prune (that is the builder which
  `docker builder prune` cleans), `system df -v` for a system prune. It can only
  be an upper bound, so it says "at most"; entries shared with images are their
  own group in a system prune, they go only together with the image.

**Age filter.** Container, image, network and build-cache prunes, and system
prune without `--volumes`, ask for a minimum age: `12h`, `30m`, `7d`. It becomes
one moment at once (`PV_CUT`, shown in UTC) and goes to Docker as a time stamp,
so preview and prune mean the same; build prune and engines before API 1.43 take
only durations there and get the seconds counted just before the call. An
answer that does not parse **cancels** the prune, so a typo can never widen it
to any age. Volume prune has no `until` in Docker and never asks.

**Health (DKR-6).** The state comes from the `Status` text of `ps` (`health_of`),
so the HEALTH column costs no call; it is there only while a listed container
has a health check, and sorts unhealthy first. An unhealthy container has a red
dot. The number of failed probes and the output of the last one come with the
one inspect of the selected row (`F_X`, lines `J|exit|json`), shown in the pane
and under `I`. `probe_text` turns that untrusted JSON string into plain text.

**Copy (`y`, DKR-1).** One form, both ways; names go after `--`, paths are
absolute (`cp_norm`), the host side through `cp_host` (`C:/…` for docker.exe).
`cp_look` / `cp_resolve` read the tar header of `docker cp … -`, which works on
stopped containers, and follow links inside the container.

- Out: the folder is resolved first (links included) and shown. The copy goes
  into a new `.toolbox-copy.*` folder in it and is moved to its name only when
  it is complete; what has that name already is renamed to `NAME.old-DATE`
  after a question, never overwritten. Links that lead out of the copy are
  listed and left out unless kept by a second question; setuid / setgid bits
  are taken off. The size is `du` in a running container, else "not known".
- In: says what it replaces (the file's own tar line, or the files two folders
  share), or "not known". The target is looked at again after the question.
- On Windows docker.exe cannot create links without the privilege for it, nor
  names with `:`; docker's message is shown and nothing is kept.
- No folder picker exists in the library, so the folder is typed; the file to
  copy in can be chosen with `pick_file`.

**Limits (`E`, DKR-7).** `docker update` with only the changed fields, shown as
now → new. Refused before docker is asked: a memory limit below 6 MB or below
the present use (when the use of a running container cannot be read, any lower
limit). Changing memory keeps swap in step (`upd_plan`: unlimited stays so,
otherwise a new total is part of the list). A container with `--cpu-quota` gets
its quota changed, since `--cpus` would clash. `--rm` containers have no policy
field. Docker cannot take a limit away again: an empty field keeps it. The
container is read again after the question; a difference stops it.

**Port check (DKR-14).** Before `run` and compose `up` (`t` / `Enter`). Wanted
ports come from the `-p` / `--publish` flags or from `docker compose config`
(its output may hold secrets and stays in a variable); held ones from
`docker ps` and, only when the engine is on this machine (`engine_local`), from
`lib/ports.sh`. Address, family, protocol and ranges count; ports of the same
compose project are no conflict. A conflict asks, it does not forbid. What could
not be checked is said. Compose runs it in `cf_ports`, before the question.

**Compose files (DKR-12).** Where the files are comes from container labels, which
anybody who can start a container writes. So `compose_go` (`up` / `stop` /
`restart` / `down`) and `do_svc` (`m`) print the files first (`cf_show`), masked,
once per session and content (`CF_SEEN` holds a checksum; a change shows them
again). `compose_in` passes exactly the labelled files, `--project-directory` and
`--env-file`; when one of them is gone it works from `/` by project name alone,
which compose allows for everything but `up`. `CF_AWK` hides values under
`environment` / `args` / `content`, of capital keys and of secret-sounding keys,
in `x-` blocks and comments too; env files show names only. It hides too much
rather than too little, so a change of a secret alone is not listed in a diff.
`e` edits a copy (`wf_new`), `config -q` must accept it, `cf_put` refuses when
the file changed since it was read, backs up to `backups/<path, / as %>/` (0600
files, git-ignored: they hold secrets) and writes through `lib/files.sh`; `U`
goes the same way with a backup. `v` is the resolved config, masked.

**Volumes (DKR-9).** `f` browse, `B` back up, `U` restore, all through `vol_run`:
the pinned helper image, one volume, no network, read-only root, all capabilities
dropped but the few needed; the volume itself is mounted read-only except for
a restore. Browse prints `D` / `F` / `N` first and follows links only inside `/v`.
A backup is written 0600 under a temporary name in the target folder, read back
(`gzip -t`, entry count) and only then named `VOLUME-DATE.tar.gz`. A restore
refuses absolute and `..` names, goes to a new volume by default (removed again
when it fails); an existing one wants its name typed, is refused while a container
that is not stopped uses it, and keeps its content until the archive is unpacked
beside it. Limits: sockets are skipped, busybox tar keeps no extended attributes,
ACLs, owners of symbolic links or folder times, and a new volume is a plain local
one without compose labels or driver options.

**Images (DKR-4, DKR-11).** `n` name, `P` push (registry, repository, tag and
login state first; a docker.io name without a user is refused), `B` save (marks
count; written in a temporary folder, read back, 0600), `U` load (names from
`manifest.json` first). `T` scans with trivy or grype when one is installed and
only after saying that it downloads its database; results live in `VS_*` for the
session, by image id. Tested with a stub, not with the real scanners.

**Containers (DKR-2, DKR-3, DKR-8).** `n` rename, `C` commit, `w` shell as
user / in folder, `m` networks (from a network: its members). Taking a running
container out of its last network wants its name typed.

**Events (DKR-10).** `W` streams `docker events` through `ev_show` (every field
`ctl_clean`ed, local time from `date +%z`). `ev_count` counts exits, out of memory
and "unhealthy" per container for the pane; the engine keeps its newest 256 events
only, so the time they cover is shown with them.

**Registry logins (DKR-5, system row).** `reg_list` prints the names in
`config.json` and where the password is kept; no value under `auths` leaves that
awk. Login goes through `--password-stdin`, user and registry in argv.

**Swarm (DKR-13).** Services and nodes as groups, tasks in the pane. `m` scales a
replicated service, `U` rolls back after showing now and before, `L` logs. A
worker shows the engine's message. `--check`: a service below its wanted number
is a warning, at 0 critical; a node that is not Ready critical.

**Verified 2027-01-02** in a `docker:29-dind` engine (29.10.2, compose 5.8.1,
one-node swarm, `registry:2` with a password) through tmux: each action of the
paragraphs above done once, the refusals they name seen; dry run and read-only left containers,
volumes, files and services unchanged; PROD asked for the host; list, `--check`,
compose restart, browse, backup and restore under bash 3.2. Not run: a real
trivy / grype, a swarm of several nodes, a real macOS, Docker Desktop.

**Verified 2027-01-01** in separate engines (`docker:dind` containers, never the
host's): every prune kind and variant, 19 cases each, predicted against what went,
on docker 29.10.2 with the containerd store and with the graph store, and on
20.10.24 (API 1.41); nothing unlisted went. Form, questions, grown list, failed
read, dry run, read-only and PROD through tmux with bash 3.2. Copies from Git
Bash against a Linux engine. Not run: engines 24–28, Windows containers, swarm
networks, a real macOS, podman's docker shim.

**Container logs (`x`, system row "Container logs").** On Docker Desktop the
log files live inside the engine's VM, unreachable from the host. `log_helper`
runs the helper image (`LOG_IMAGE`: alpine, pinned by digest;
`DOCKER_TOOL_HELPER_IMAGE` overrides it) with `--rm --network none --log-driver
none -v <DockerRootDir>/containers:/c` (read-only for `size`) and
the `LOG_SH` script: `size` sums `*-json.log*` (json-file driver) and
`local-logs/` (local driver, Docker Desktop's default); `clear` empties the
live file with `: >` and deletes rotated files. Verified on Docker 29 with
both drivers: the engine keeps appending and `docker logs` keeps working.
`DockerRootDir` comes from `docker info` once per session (`log_root`, slow,
only on this path).

**Jump** (`O`, `jump_to`, AGENTS.md §8 `host_tool`): logs, from a container, on that container (`JQ`).

**Compose projects in `--check`** (`check_projects`, finding `project NAME`): a project of which something
runs while another container of it is down is a warning that names the services. Docker does not say whether a
stopped container was meant to end, so `PJ_AWK` goes by signs. Down: never started; ended by a signal (130,
137, 143); another error although the restart policy is `always` or `unless-stopped` (without one, the
container's own warning says it already); exit 0 with such a policy, next to running copies of the service, when
another service needs it `service_healthy`, or when it publishes a port. Not down: `compose run` containers,
what others need `service_completed_successfully`, and exit 0 without any sign. **So a service without a
policy, port or dependent that ended with 0 is taken for a finished job.** A project that is down as a whole was
stopped on purpose: silent, critical only when it is named. Containers that were removed are not missed: the
compose file is not read.

**Verified 2027-01-02**: two throwaway projects (jobs of each kind, replicas, a stopped database, created but
never started, all down, named), the awk with mawk, gawk, busybox and `original-awk`.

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
add health, image, ports and status (containers), age and users (images), users and
project (volumes), users and scope (networks), folder (compose) and
active/total (system), all from the scan's own arrays.
