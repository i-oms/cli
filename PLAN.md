# CLI Toolbox — Project Plan

Project-wide work plan. Tool plans stay inside their module
(`tools/<name>/PLAN.md`). Follow [AGENTS.md](AGENTS.md) strictly.

## Working rule (read first)

This file is the project blueprint. Per [AGENTS.md](AGENTS.md) invariant 1,
it changes only with the user's explicit permission for that specific change:
show the exact edit, then wait.

1. **Propose first** — before work, read this file and propose the task (goal,
   scope, steps) plus the exact edit that adds it. Work starts only after the
   user approves that edit.
2. **Do the work** — follow the approved task and stay in scope. Report
   progress in the conversation; tick the plan's steps only when the user
   permits that edit.
3. **Close it** — record the verification results, limitations and decisions in
   the durable doc they belong to (`CHANGELOG.md`, code comments,
   `AGENTS.md`/`DESIGN.md`), then propose the exact edit that removes the task
   from this file (invariant 13) and wait. Completed tasks do not stay in the
   plan.

No task is too small for an entry. If a session ends before an approved edit
lands, state the current state and the exact next step in the response so the
next agent can ask for it.

## Goal

One entry point for a growing set of terminal tools, with every tool (and the
dispatcher itself) sharing the TUI language in [DESIGN.md](DESIGN.md).

## Status

| #   | Task                                                                  | Status                                                                    |
| --- | --------------------------------------------------------------------- | ------------------------------------------------------------------------- |
| R1  | `check.sh` + CI on Linux, macOS, Windows                              | blocked — step 8 waits for the owner's first push, then the three CI logs |
| C1  | CI triggers: PRs to main + direct main pushes, skip post-merge re-run | active                                                                    |
| C2  | CI speed: quick checks, frames on Linux only, 15-min job timeout      | active                                                                    |
| C3  | CI: parallel frame checks, live per-tool output, 25-min timeout       | active                                                                    |
| N2  | New tool `storage` (tools/storage/)                                   | active                                                                    |

### C1 — CI triggers (2026-12-13)

Goal: CI runs on pull requests targeting `main` and on direct pushes to
`main` only; a push to `main` produced by merging a PR whose CI passed is
skipped (no second run of the same code).

1. [x] `.github/workflows/ci.yml`: triggers restricted to `main`; a `gate`
       job sets `run=false` for merge-commit (`Merge pull request #N`) and
       squash (`... (#N)`) subjects on push events; the check matrix needs it.
       Limitation: rebase merges carry no marker and still re-run.
2. [x] Docs: CONTRIBUTING.md CI paragraph, CHANGELOG `[Unreleased]`.
3. [ ] Verify: YAML parses; gate logic tested on sample commit messages;
       first real proof is the next PR + merge on GitHub.

### C2 — CI speed (2026-12-14)

Goal: a CI run finishes in minutes. Measured on Windows: `check.sh --quick
--no-frames` 53 s, `check-frames.sh --quick all` > 10 min, `disk --list`

> 45 min (unbounded `du` over every cache folder).

1. [x] `.github/workflows/ci.yml`: ubuntu runs `check.sh --quick`; macOS and
       Windows (and macOS `/bin/bash`) run `check.sh --quick --no-frames`;
       `timeout-minutes: 15` on the check job.
2. [x] Docs: CONTRIBUTING.md CI paragraph, CHANGELOG `[Unreleased]`.
3. [ ] Verify: YAML parses; `bash check.sh --quick --no-frames` passes here;
       first real proof is the next PR run on GitHub.
       Follow-up (not in C2): bound each cache `du` in `disk --list` with `ut_tmo`.

## Roadmap (written 2026-12-11, nothing started)

Tasks in the order of the table (owner, 2026-12-16).
R10 is a new tool, S1–S5 are small additions.
One task at a time: ask permission to move
its row into the Status table as `active`, ask before ticking its steps, then
clear it (working rule above). Every step is sized to be one sitting.

**Done means, for every task:** the fast checks and the portability audit of
AGENTS.md §6 pass (`check.sh`); frames swept for any UI
change, 0 failures; `AGENTS.md`, `README.md`, `DESIGN.md` and `CHANGELOG.md`
updated in the same change; what could not be run (macOS, a real TTY) is
said plainly; the task is removed from this file.

| #     | Task                                             | Size   | Needs |
| ----- | ------------------------------------------------ | ------ | ----- |
| R10   | New tool `k8s`                                   | L      | —     |
| S1–S5 | Small additions to existing tools                | S each | —     |

### R1 — `check.sh` and CI on three systems

Goal: one command runs every fast check, and GitHub runs it on Linux, macOS
(`/bin/bash` 3.2) and Windows Git Bash on every push. Closes the backlog
line "CI syntax-checks 3 of 27 scripts, on tags only" and most "not
verified: macOS" notes for the non-interactive paths.

1. [x] Write `check.sh` (repo root, LF, `100755`, bash 3.2-safe, no
       dependencies). It runs children with `"$BASH"`, so `/bin/bash check.sh`
       tests 3.2 all the way down. Sections, each printing `ok` / `FAIL` and
       counted: `bash -n` over `cli.sh bootstrap.sh check-theme.sh check.sh
lib/*.sh tools/*/run.sh` (globbed, so a new tool is covered with no
       edit); the two portability greps of §6 (must print nothing);
       `check-theme.sh`; `cli.sh list`, `help`, `version`; `cli.sh
does-not-exist` must exit 2; `<tool> --help` for every tool must exit 0
       and print at least 5 lines.
2. [x] Add the `--list` section: every tool, output discarded, with the
       exit codes §5 documents as acceptable (docker, nginx, services, ports,
       hosts, logs: 0 or 1; `logs --check`: 0 or 2; the rest 0). `--quick`
       skips the slow ones (disk, logs, health). Tests that write state get
       scratch paths through the tools' env overrides (`HEALTH_STATE`, …) —
       never the checkout.
3. [x] Add the mode check: when in a git checkout, `git ls-files -s` must
       show `100755` for `cli.sh`, `bootstrap.sh`, `check*.sh` and every
       `tools/*/run.sh` (read-only git; skipped outside a checkout).
4. [x] Run it here with `bash check.sh` and `./check.sh`; fix what it finds.
5. [x] Add `.github/workflows/ci.yml`: on `push` (branches) and
       `pull_request`, `permissions: contents: read`, matrix `ubuntu-latest`,
       `macos-latest`, `windows-latest` (`shell: bash` is Git Bash there). Steps:
       checkout, `bash check.sh`; on macOS also `/bin/bash check.sh` and print
       `/bin/bash --version` so the log proves 3.2.
6. [x] Make `release.yml`'s "Sanity checks" step call `bash check.sh
--quick` instead of its six lines.
7. [x] Docs: AGENTS.md §3 (map), §6 (the long list becomes "run
       `./check.sh`", the list stays as its description), CONTRIBUTING.md,
       CHANGELOG. Remove the CI clause from the audit backlog below.
8. [ ] After the first push by the owner: read the three job logs, fix
       macOS / Linux failures as their own plan entries (expect some: BSD `ls`,
       `find`, `stat`-free paths have only been read, never run).

### R10 — New tools

Each follows the same steps; only the content differs. All are sheet tools
(smallest reference: `tools/nginx/run.sh`; checklist: DESIGN.md §8).

Steps for every new tool:

1. [ ] `tools/<name>/PLAN.md` with the design below filled out (sheets,
       row model, scan lines, keys, guards, env overrides, test plan).
2. [ ] `tool.conf` (+ `group=` after R5), `run.sh` skeleton: usage header
       in lines 5–20, lib sourcing with the lone-folder error, `--help`,
       `--list`, non-TTY → `--list`.
3. [ ] The library-free core: backend detection and parsers that read
       stdin, tested on recorded fixtures for every backend (replayed through
       a `<NAME>_FIXTURES` dir, as net / logs / health do).
4. [ ] `scan_job` in the background (count the forks; one batch, one
       `wait`), `scan_apply`, `build_list`, detail panes. Frames via R2.
5. [ ] Read-only actions (view, details), then changes: each through
       `run_shown` + a confirmation, guards first.
6. [ ] Live tests in throwaway containers / on this host read-only; event
       driving; the full frame sweep.
7. [ ] Wire in: AGENTS.md §1 (count and sentence), §3, a new §5 section,
       §6; README; CHANGELOG; `check.sh` picks it up by glob; health's owner
       mapping where it applies.

**R10 `k8s`** (`K8S-023`) — through `kubectl` only. Sheets: contexts,
workloads (deployments, statefulsets, daemonsets), pods, services +
ingresses, nodes, events. One `kubectl get … -o
custom-columns=…`/`go-template` per kind, in parallel, `|`-separated like
docker's `F_*` templates; `--request-timeout` on every call. Keys: `n`
namespace cycle / pick, `L` logs (`-f`), `e` exec, `v` describe, `R`
rollout restart, `s` scale, `f` port-forward (a background child like the
ssh tool's tunnels), `d` delete (name typed; a namespace or a node drain
wants the name and shows what it holds), `X` context switch. Guards: a
context whose name matches `prod` (configurable list) colours the header
coral and turns every change into a typed-name confirmation. Tests: a
recording `kubectl` stub + fixtures; live against `kind` or Docker
Desktop's cluster if one is at hand (say so if not).

**N2 `storage`** (`STO-027`, group system, size L) — active; same steps as above.

Backends, each optional: `lsblk` / `diskutil` / `Get-Disk`, `smartctl`,
`mdadm` + `/proc/mdstat`, LVM (`pvs`, `vgs`, `lvs`), `zpool` / `zfs`,
`btrfs`, `/etc/fstab`, `findmnt`, `exportfs` / `showmount`, `iostat` or
`/proc/diskstats`, `quota`, Windows Storage Spaces read-only.

Sheets: **devices** (tree: disk → partition → RAID / LV → filesystem → mount;
model, serial, size, SMART verdict, temperature, power-on hours, wear),
**smart** (attributes that matter: reallocated, pending, CRC, NVMe spare and
wear; self-test log), **raid** (md arrays and ZFS / btrfs pools: state,
members, sync progress, last scrub), **lvm** (VGs with free extents, LVs,
snapshots), **mounts** (`fstab` lines against what is mounted: missing,
not-in-fstab, by-name instead of UUID, options), **io** (per device: read /
write rate, utilisation, await; refreshed), **shares** (NFS exports and
mounts, SMB mounts: state, stale handles).

Keys: `T` SMART self-test (short / long) · `mount -a` dry test (`findmnt
--verify`), `R` start a scrub / RAID check, `i` new: fstab line (form: UUID
picked from a list, options presets), LV, LV snapshot, swap file, NFS mount,
`e` edit a fstab line, `t` mount / unmount, `x` extend: LV + filesystem
(`lvextend -r`), grow a partition (`growpart`), `c` fstrim, `d` remove what
the form can make (fstab line, snapshot), `v` raw, `U` restore fstab backup.

Guards: no partitioning, no `mkfs`, no `pvremove` / `vgremove`, no removing a
RAID member: those stay in the shell and the tool says so. fstab: backup
first, `findmnt --verify` (or a parse check) before install, and a line for
`/`, `/boot` or the toolbox's own filesystem wants the mount point typed.
Unmount is refused for `/`, the session's working folder and anything a
running container or service uses (named). Extending wants the new size
typed and shows free extents; shrinking is not offered.

`--check`: SMART failing or pre-fail attributes rising, a degraded array or
pool, a scrub older than N days, an fstab entry not mounted, a stale NFS
handle, a VG without free space when a thin pool is over N %.
disk: its volumes sheet gains `O` → storage on that device.

### S1–S5 — Small additions (each its own short task)

- **S1 health: ready-made notify hooks.** `n` on SCHEDULE offers ntfy,
  a Slack / Discord webhook, or mail (`mail` / `sendmail`), asks for the
  URL or address, shows the generated command, and saves it as the
  existing `notify` line (so trust, masking and tests stay as they are).
  The URL is a secret: `0600` on `custom.conf`, masked in `cmd_label`.
- **S2 backup: encryption and remote destinations.** Options
  `encrypt=age:RECIPIENT` / `gpg:KEYID` (public-key only: no passphrase to
  store; verify and restore then need the private key and say so) and
  `remote=rsync:user@host:/path` / `rclone:remote:path` as a copy step
  after a successful local snapshot (retention applied remotely too).
  Schema change (invariant 10): `jobs.conf` header, §5p, the wizard.
- **S3 runners: manual upgrade and just-in-time runners** — both listed
  as out of scope in §5u; take them up only with a real registration test.
- **S4 agents: update all.** Check first whether an update action exists;
  if not: outdated detection in the background scan (`npm outdated -g
--json` is slow — one call, never on start-up; on demand with a key),
  `U` updates the marked / all outdated agents after one confirmation.
- **S5 deploy tool** (the older idea: release folders with a `current`
  link, hooks, health check, one-key rollback) — design it after R8, since
  remote mode decides whether it deploys locally or over ssh.
- Also from before: a clip for `sheet_legend`.

### Backlog — from the 2026-12-11 audit check (not started)

The confirmed defects of that audit are fixed (CHANGELOG "Security"). These
smaller, confirmed items were left; each is a task of its own when taken up:

- docker: helper image `alpine` is unpinned and the size pass mounts
  read-write; compose up/stop/restart run from label-derived files without
  showing them; no prune lists what it will delete.
- nginx: no backup before edit, toggle, rename or remove.
- ssl: the revoke prompt shows only the name; delete is a plain y/N.
- ssh: a ProxyJump hop `user@host` whose user contains the old host name
  gets the user rewritten; hops in other Include files are not followed; an
  existing tunnel directory is not checked for owner and mode.
- services: the `CRITICAL` list has Linux names only; `win_edit`'s direct
  restart (after its own y/N) bypasses `needs_guard`/`guard_run`.
- env: the Windows user PATH is rebuilt from the scan (an entry added since
  is dropped), with no backup of the old value; `line_disable` comments out
  a line number without re-checking the line.
- backup: a Postgres restore into an existing database other than the
  job's own runs `--clean` without a typed name; the destination is created
  before the inside-the-source refusal.
- db: no free-space check before a dump.
- hosts: bulk-copied rows bypass `ctl_clean`.
- Detail panes (U1 follow-ups, each needs data the scans do not gather
  yet): nginx HTTP status-code stack and requests per hour (read the access
  log in the scan); ssl renewal history (acme.sh `Le_CertCreateTime`); ssh
  key age (an ISO date from the scan); git commits per week (a `git log`
  per repo); firewall iptables hit counters (`iptables -v -S`); net
  interface throughput history; wsl `.wslconfig` limits vs host RAM / CPU;
  services: read a timer's `Unit=` instead of assuming `<name>.service`.
- Library (U1 follow-ups): an optional color code for `spark_to` /
  `det_spark_row` (errors coral, warnings amber; logs asks); a `det_strip`
  option without the left `·` padding (an hour / weekday map for cron).

Not verified for the fixes: macOS and Linux runs (the `/proc` and `ps`
branches of `pk_keep_same` / `pk_stamp` beyond Git Bash's `/proc`), an
interrupted backup actually removing its `.part`, a frame sweep after the
`ctl_clean` change (helpers tested directly, no sweep run), and a real TTY.

## Next step

Propose the next task above (goal, scope, steps, `active`) and wait for
permission to add it before starting it. Completed tasks are cleared per the
working rule, so this table stays short.
The blueprint redesign (CHANGELOG "Changed") still needs one live look in a
real terminal: truecolor, 256, and a light terminal theme. Live resize
(CHANGELOG "Fixed") needs one drag-resize test in Windows Terminal, Git Bash
(mintty) and macOS Terminal with `/bin/bash` — including a terminal that
sends no `SIGWINCH`, where the size poll now backs off to every 4 s
(CHANGELOG "Faster start-up"). Every sheet tool (docker
through users) needs the same live run, plus a real Mac for the macOS
backends that were only tested with recorded output; each checklist is in
`tools/<name>/PLAN.md` ("Next step").
The action screens and the paged viewer passed the owner's Windows terminal
check (2026-12-16). Still untested: both on macOS, including the unified log
in `logs`.

**Deferred by design** (move each the day a second tool needs the same
output — moving earlier removes no duplication and costs every lone
`--list` a fallback): net's DNS client and ping parser (hosts/ssl), the
formatters `db_human`, `db_dur`, `db_count`, `gt_age`, `gt_mask`,
`gt_par_run`, and ssh's scan fingerprint batch (a different shape from
`sk_fp_batch`).
