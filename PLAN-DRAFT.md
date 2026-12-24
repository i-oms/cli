# PLAN-DRAFT — server-maintainer and architect feature set

**Status: a proposal, not a plan.** Nothing here is approved. `PLAN.md` and
every `tools/<name>/PLAN.md` are untouched (AGENTS.md invariant 1). On
approval, each part moves to the plan file named under "Where it lands", one
approved edit at a time, and this file is deleted.

Written 2026-12-24 from `docs/tools.md` and `PLAN.md`; no `run.sh` was read,
so step 1 of every task is "confirm the gap in the code".

## 0. Rules that apply to every task below

- **Done means** (as PLAN.md "Roadmap"): `check.sh` and the portability audit
  pass; frames swept for any UI change, 0 failures; `check-keys.sh` and
  `check-theme.sh` pass; `docs/tools.md`, the tool's `AGENTS.md`, `README.md`,
  `DESIGN.md` (when the system grows) and `CHANGELOG.md` updated in the same
  change; what could not be run (macOS, a real TTY, a real backend) is said
  plainly; the task is removed from its plan file with permission.
- **No new dependency** (invariant 7). A feature that needs a host program
  (`smartctl`, `trivy`, `qrencode`, `aws`) shows "not installed" with the
  install hint when it is missing and never fails the scan.
- **Bash 3.2, BSD userland, Git Bash** for every line (invariant 2). A
  Linux-only feature says "Linux only" on the other systems, as `wsl` does.
- **Render path fork-free** (invariant 8): every new column comes from the
  background scan, never from `render`.
- **Shared code goes to `lib/` first** (invariant 3); a name-clash grep over
  `tools/*/run.sh` before any new library function.
- **Every change** goes through `run_shown` or `quick`, is printed before it
  runs with secrets masked, and has a guard and a backup where a file is
  rewritten (newest N kept, write refused when the file changed since the scan).
- **Keys** are chosen in step 1 of each task against DESIGN.md §6's
  one-key-per-task table and `check-keys.sh`. Keys named below are proposals.
- **Fixtures first**: every parser reads stdin and is tested on recorded
  output per backend (`<NAME>_FIXTURES`), then live in a throwaway container.
- **Config schema changes** (invariant 10) update the docs, the fallback
  parser and the plan in the same change; each is flagged `[schema]` below.
- Sensitive changes (AGENTS.md §0) are flagged `[ask]`: they need the owner's
  yes again when the task starts.

## 1. Order and dependencies

Existing tasks keep their IDs (R1, C1–C3, U1, R3, R6–R10, S1–S5, Backlog).
New IDs: `X*` cross-cutting, `N*` new tools, `<DWG>-n` additions to a tool.

| Phase | Tasks                                                                                                                                     | Why here                                       |
| ----- | ----------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------- |
| 0     | R1, C1–C3, U1 (already active)                                                                                                            | finish what is open                            |
| 1     | R3 action log, R6 completions, R7 `--json`, X1 notify, X2 `--check`, X3 actions, X4 dry-run / read-only, X5 production banner, X13 doctor | contracts every later task builds on           |
| 2     | R8 remote mode, X9 fleet                                                                                                                  | multiplies every tool by the number of servers |
| 3     | R9 `updates`, N1 `system`, N2 `storage`, N3 `security`                                                                                    | the largest holes on a server                  |
| 4     | N12 `metrics`, X6 topology, X7 global search, X8 host report and drift, X10 export / import, X11 runbooks, X12 admin lock                 | architect views; reuse existing scans          |
| 5     | N4 `proxy`, N5 `apps`, N7 `dns`, N8 `secrets`, N6 `vm`, R10 `k8s`, S5 deploy, N10 `queues`, N11 `mail`, N9 `cloud`                        | one service family per tool                    |
| 6     | Additions to the 17 existing tools (§5), S2–S4, Backlog                                                                                   | independent; may interleave with any phase     |

Sizes: S = one sitting, M = two to four, L = more. One task active at a time
per plan file. Phase 6 tasks touch one tool folder each, so they are the ones
that can run in parallel (one agent per tool folder, shared docs merged one
tool at a time, every check re-run after each merge).

## 2. Where it lands (on approval)

| Part                  | File                                                                                                   |
| --------------------- | ------------------------------------------------------------------------------------------------------ |
| §1 table, §3 (X1–X13) | `PLAN.md` roadmap                                                                                      |
| §4 new tools (N1–N12) | `PLAN.md` roadmap as a design paragraph; each tool's own `tools/<name>/PLAN.md` is step 1 of that tool |
| §5 additions          | the tool's `tools/<name>/PLAN.md`                                                                      |

---

## 3. Cross-cutting tasks

### X1 — Notify library (absorbs S1) · M

Goal: one way for every tool to send a message (ntfy, Slack / Discord / Teams
webhook, generic webhook, `mail` / `sendmail`, a command).

Decisions: `lib/notify.sh`, prefix `nt_`, data library (no UI). Channels live
in `notify.conf` at the toolbox root (git-ignored, `0600`), one per line
`name|kind|target|options`; the target is a secret and is masked everywhere.
`curl` only; TLS always verified; a send has a 10 s limit (`ut_tmo`).

1. [ ] Confirm what health's `notify` hook does today; keep its line format
       working (it becomes kind `command`).
2. [ ] `nt_load`, `nt_send NAME TITLE BODY LEVEL`, `nt_test NAME`; body through
       stdin, never argv; JSON bodies escaped with `ut_json` (R7).
3. [ ] `cli.sh notify list|add|test|remove` (new reserved name) and a
       "notify" row in the dispatcher settings overlay.
4. [ ] health SCHEDULE: `n` picks a channel (S1's wizard: ntfy, Slack,
       Discord, mail), replaces nothing of the trust model.
5. [ ] Rate limit and dedupe: the same title is not sent twice within
       `NT_QUIET` (default 15 min); state in `notify.state`.
6. [ ] Tests: a local `nc`-free HTTP stub (a recording `curl` shim), a masked
       URL in `SHOWN` and in the action log, an unreachable target, a 0644
       `notify.conf` is refused, bash 3.2 by reading.
7. [ ] Docs: AGENTS.md §1/§3/§4, README, guide.md, CHANGELOG.

### X2 — `--check` in every tool · L (one tool per step)

Goal: `toolbox <tool> --check [NAME]` for monitoring: prints only problems,
exit 0 ok / 1 warning / 2 critical / 3 unknown (could not read). logs and
health already have a form of it: align them or record why they differ.

1. [ ] Write the contract in AGENTS.md §4 (exit codes, `--quiet`, `--json`
       with R7, `--notify CHANNEL` with X1, no TTY needed, no prompt ever).
2. [ ] `check.sh`: a pass that runs `--check --quiet` for every tool that has
       the flag and accepts 0–3 only.
3. [ ] ssl: a certificate under N days (`SSL_WARN`, `SSL_CRIT`), a failed
       renewal job, a renewal timer that is off.
4. [ ] backup: a job whose last run failed, is older than its schedule plus a
       margin, or whose newest snapshot is unverified / damaged.
5. [ ] docker: unhealthy, restarting or exited-nonzero containers, a compose
       project partly down, the engine down.
6. [ ] services: failed or crash-looping units; a named unit not running.
7. [ ] db: a server down, sessions over N % of max, replication lag over N s,
       a session waiting over N min.
8. [ ] disk: a volume or inode table over its threshold; cron: a job whose
       last run failed (needs CRN-2); net and ports: a watched check down;
       firewall: off, or a port in state `exposed`; users: an empty password,
       an expired admin; vpn: a tunnel down, a peer with no handshake in N min;
       runners: a runner offline; nginx: `nginx -t` fails, the service is down;
       git: nothing (state so).
9. [ ] health: where a tool now has `--check`, health calls the tool's check
       code path, not a second copy (invariant 3).

### X3 — Scriptable actions · L `[ask: public interface]`

Goal: the guarded actions without the TUI: `toolbox nginx enable SITE`,
`toolbox docker restart NAME`, `toolbox services restart UNIT`, for runbooks,
cron and CI.

Decisions (to confirm, see the questions): positional verbs after the tool
name; the same guard code as the key handler; a destructive verb without a
TTY needs `--yes`, and a typed-name guard needs `--confirm NAME`; `--dry-run`
prints the command (`SHOWN`) and exits 0; exit code is the action's.

1. [ ] Contract in AGENTS.md §4 and `docs/dev/cookbook.md`: verb table per
       tool, the `--yes` / `--confirm` / `--dry-run` rules, exit codes.
2. [ ] `lib/tui.sh`: `act_cli` — runs one action function with prompts
       answered from flags, refusing instead of asking when a flag is missing.
3. [ ] Roll out, one tool per step, verbs = the tool's existing keys only:
       services, docker, nginx, ssl (`renew`), backup (has `--run`,
       `--verify`: keep them as aliases), cron (`run`, `pause`, `resume`),
       firewall (`allow`, `deny`, `delete`, undo timer still applies), hosts
       (`add`, `remove`, `on`, `off`, `profile`), users (`lock`, `unlock`),
       ssh (`test`), vpn (`up`, `down`), db (`dump`).
4. [ ] R6 completions learn the verbs from an optional `verbs=` key in
       `tool.conf` `[schema]`.
5. [ ] Tests per tool: every verb with `--dry-run`, a guard refusal without
       `--confirm`, non-TTY without `--yes`, exit codes.

### X4 — Global dry-run and read-only mode · M

1. [ ] `TOOLBOX_DRY=1` / `--dry-run`: `run_shown` and `quick` print and log
       the command, run nothing, report "dry run". Audit every place a tool
       changes something outside those two functions and route it through.
2. [ ] `TOOLBOX_READONLY=1` (and a line in root `settings.conf`): every
       change is refused with one message; db's `W` stays as the per-session
       switch and honours the global one.
3. [ ] Header shows `dry` / `read-only` in the amber token (DESIGN.md §5
       first). Frames at 40 / 64 / 200.
4. [ ] Tests: a stub tool; one real action per tool under both modes.

### X5 — Production banner · S

1. [ ] `prod=` patterns in root `settings.conf` (hostname globs; default
       none) `[schema]`; `TOOLBOX_PROD=1` forces it.
2. [ ] `lib/tui.sh`: on a match the header's host token turns coral with
       `PROD`, and `confirm` upgrades every y/N of a change to a typed word
       (the item's name). DESIGN.md §5/§6 first.
3. [ ] R10 `k8s` reuses the same switch for contexts (drop its own list).
4. [ ] Tests and frames; docs.

### X6 — Topology (`toolbox map`) · L

Goal: one view of how the machine is wired: domain → DNS / hosts entry →
proxy site → upstream address:port → listener → container / unit / process →
database or backing service; plus the certificate, firewall state and backup
job on each node.

Decisions: a new tool `map` (`MAP-038`, group `system`), read-only. It calls
no scanner of its own: each owning tool gains `--list --json` (R7) and `map`
joins those tables on port, name and container id. Needs R7.

1. [ ] `tools/map/PLAN.md` with the join rules and the row model.
2. [ ] Join keys: nginx / proxy `server_name` + `proxy_pass`; ports listener
       (port, pid, unit, container); docker published ports and networks;
       services unit → pid; db server → port; ssl cert → names; hosts entries;
       firewall exposure state; backup job source → db or folder.
3. [ ] Sheets: **sites** (one row per domain, the chain in the detail pane as
       an indented tree), **ports** (one row per listener: who reaches it,
       what it serves), **orphans** (a site whose upstream nobody listens on,
       a listener nothing fronts and the firewall exposes, a certificate no
       site uses, a database with no backup job, a domain that resolves
       elsewhere).
4. [ ] `O` opens the owning tool on that row (the existing `O` task key).
5. [ ] `--list` prints the tree as text; `--dot` prints Graphviz for the
       architect's diagram (text only; rendering is the user's).
6. [ ] `--check`: exit 1 when the orphans sheet is not empty.
7. [ ] Tests: a fixture set of the six JSON tables (two sites, one broken
       upstream, one exposed database); live on this host read-only.

### X7 — Global search (`toolbox find TEXT`) · M

1. [ ] `cli.sh find TEXT` (reserved name): greps every tool's `--list` output
       in parallel (`--quick`-safe tools first; slow ones under `ut_tmo`),
       prints `tool | sheet | row`.
2. [ ] Dispatcher TUI: a key opens the same search in an overlay; `Enter`
       opens the tool with its search bar pre-filled (`TOOLBOX_SEARCH`).
3. [ ] Tests: a port number, a domain, a user name; a tool that times out.

### X8 — Host report and drift (`toolbox report`) · M

1. [ ] `cli.sh report [--md|--html] [--out FILE]`: the as-built document:
       system facts, volumes, listeners, firewall rules, services enabled at
       boot, sites, certificates, scheduled jobs, users and sudo, containers,
       databases, backup jobs, VPN tunnels. Built from `--list --json` (R7).
       HTML is one static file, no script, the toolbox palette.
2. [ ] Secrets: the report runs every value through the tools' own masking;
       a test plants fake secrets and greps the output.
3. [ ] `cli.sh report --snapshot`: saves the JSON set under
       `state/snapshots/<time>/` (newest 30 kept).
4. [ ] `cli.sh report --diff [A] [B]`: what was added, removed or changed
       between two snapshots (new listener, new user, new sudo rule, changed
       firewall rule, new cron line). Exit 1 on a difference, for cron.
5. [ ] health: a `drift` check that runs the diff against the last accepted
       snapshot; `Enter` shows it, a key accepts the new state as baseline.
6. [ ] Tests and docs.

### X9 — Fleet (needs R8) · L

1. [ ] `hosts.conf` at the root (git-ignored): `alias|tags|note`, aliases are
       `~/.ssh/config` names only (no address, user or key is stored here).
2. [ ] `cli.sh @tag:web <tool> --list|--check` resolves a tag to hosts (R8
       step 5's side-by-side run).
3. [ ] Dispatcher TUI: a **fleet** sheet: one row per host with the worst
       health state, the time of the last contact, tags, note; `Enter` opens
       the remote toolbox, `R` re-checks all in parallel (bounded, `ut_tmo`).
4. [ ] `cli.sh fleet --check`: one line per host, exit = the worst; `--json`.
5. [ ] X8's report and diff accept `@host`.
6. [ ] Tests against two throwaway sshd containers, one unreachable.

### X10 — Export and import of the toolbox's own data · S

1. [ ] `cli.sh export FILE.tar.gz`: every git-ignored conf (watch lists,
       jobs, presets, checks, searches, connections without passwords,
       tunnels, bookmarks, roots) from an allow-list; never state, logs,
       caches or backups. Lists the files first.
2. [ ] `cli.sh import FILE`: shows a diff per file, asks per file, backs up
       what it replaces; refuses a path outside the toolbox (`..`, absolute).
3. [ ] Tests: round trip into a scratch install; a crafted archive with a
       `../` member is refused.

### X11 — Runbooks · M

1. [ ] `runbooks/*.md` at the root (git-ignored by default; a committed
       `runbooks/examples/`): a title, a description, numbered steps; a step
       is text or one command line.
2. [ ] Dispatcher TUI: a **runbooks** sheet; `Enter` walks a runbook step by
       step: each command is shown, run only on `y`, its exit code and time
       recorded in the action log (R3); `i` new, `e` edit, `d` delete.
3. [ ] Trust: a runbook edited outside the tool does not run until confirmed
       (health's `custom.conf` rule, reused, not copied).
4. [ ] Tests and docs.

### X12 — Concurrent-admin lock · S

1. [ ] `lib/tui.sh`: a tool writes `state/<tool>.lock` (pid, user, tty, SSH
       source) on start and removes it on exit; a stale pid is cleared.
2. [ ] A second start shows "also open: USER from ADDRESS since TIME" as a
       toast; nothing is blocked.
3. [ ] Tests: two instances, a stale lock, an unwritable state folder.

### X13 — `toolbox doctor` · S

1. [ ] `cli.sh doctor`: per tool, which backends and helper programs it found
       and which are missing, with the install hint (the "What each tool
       needs" table of `docs/tools.md` becomes data: a `needs=` key in
       `tool.conf` `[schema]`).
2. [ ] Also: bash version, terminal size and colour depth, write access to
       the settings and state folders, the version stamp.
3. [ ] `check.sh` fails when a tool's `needs=` and its docs table disagree.

---

## 4. New tools

Each follows the seven steps under PLAN.md "R9–R10 — New tools". Drawing
numbers continue from `WSL-025` (`UPD-022` and `K8S-023` stay reserved).

### N1 `system` (`SYS-026`, group system) · L

Backends: Linux (`hostnamectl`, `timedatectl`, `chronyc` / `ntpq` /
`systemd-timesyncd`, `sysctl`, `/proc`, `lsmod`, `sensors`, `dmidecode` as
root), macOS (`scutil`, `systemsetup`, `sntp`, `sysctl`, `kextstat`,
`system_profiler`), Windows (`hostname`, `tzutil`, `w32tm`, `systeminfo`,
one PowerShell CIM call).

Sheets: **identity** (hostname, OS and version, kernel, machine id,
virtualization, uptime, last boots), **time** (zone, RTC, NTP source, offset,
servers, sync state), **kernel** (sysctl values that differ from the default
or from a tuning preset; loaded modules; old kernels that can go), **limits**
(ulimits, `limits.d`, systemd defaults, file-handle use), **swap** (devices
and files, use, swappiness), **hardware** (CPU, memory modules, disks,
network cards, temperatures, fans), **power** (pending reboot and why,
scheduled shutdown).

Keys: `e` edit the value (hostname, zone, a sysctl), `i` new (sysctl drop-in
in `/etc/sysctl.d/90-toolbox.conf`, a swap file, a limits drop-in), `d`
remove what the tool wrote, `t` NTP on / off · a swap device on / off, `T`
test (`sysctl --system` dry, an NTP query), `R` reboot / shut down (schedule
or now), `c` remove old kernels, `v` raw output, `U` restore a backup.

Guards: reboot and shutdown want the hostname typed, and over SSH say that
the session ends; a scheduled reboot can be cancelled (`shutdown -c`). A
sysctl is applied live first and written to the drop-in only on "keep?" (the
firewall's undo-timer pattern for `net.*` keys, since they can cut the
session). Removing a kernel never touches the running or the newest one.
Swap off is refused when free memory is below the swap in use. Hostname
change offers to fix `/etc/hosts` through the hosts tool's writer.

`--check`: NTP unsynced or offset over N ms, a pending reboot older than N
days, swap over N %, a temperature over its high mark, file handles over N %.
health: its time-sync, reboot and uptime findings get `system` as owner.

### N2 `storage` (`STO-027`, group system) · L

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

### N3 `security` (`SEC-028`, group system) · L

Backends, each optional: fail2ban (`fail2ban-client`), CrowdSec (`cscli`),
SELinux (`getenforce`, `ausearch`), AppArmor (`aa-status`), auditd
(`auditctl`), `sshd -T`, AIDE, `rkhunter` / `chkrootkit` (run only when
asked), macOS (`spctl`, `csrutil`, `fdesetup`), Windows (Defender status,
BitLocker, UAC, through one PowerShell call).

Sheets: **score** (a hardening checklist, each row pass / fail / unknown with
the evidence and the fix: sshd settings, password policy, umask, core dumps,
kernel network sysctls, unattended updates, disk encryption, MAC mode,
bootloader password, world-writable and SUID files, cron and `PATH` folder
modes, empty passwords, legacy services), **bans** (fail2ban jails and
CrowdSec decisions: jail, address, since, until, country when a local
database exists), **sshd** (the effective `sshd -T` settings against a
baseline, per `Match` block), **mac** (SELinux / AppArmor mode, recent
denials grouped by profile), **files** (SUID / SGID binaries against the
package manager's list, world-writable paths, AIDE result), **audit** (auditd
rules and the recent events of the watched kinds).

Keys: `x` fix the selected finding (one shown command or one drop-in), `i`
ban an address · new jail from a preset (sshd, nginx-auth, nginx-botsearch,
recidive) · an allow-list entry, `d` unban · remove a jail the tool wrote,
`t` jail on / off · enforcing / permissive (asks; never to `disabled`), `e`
edit `jail.local` / an `sshd_config.d` drop-in, `T` `sshd -t` · `fail2ban-client
-t`, `R` run the file scan / AIDE check / rootkit check in the background,
`L` the ban log / audit log, `U` restore.

Guards: the address of the current SSH session and the configured allow-list
are never banned. An sshd change goes to `sshd_config.d/90-toolbox.conf`,
passes `sshd -t`, and uses the firewall's undo timer: reload, "still in?
keep it?", otherwise the old file comes back. `PasswordAuthentication no` is
refused when the current account has no working key (users' own check).
Fixes are never applied in bulk: one finding, one confirmation.

`--check`: score below N, a jail down, a new SUID file since the baseline,
AIDE changes, MAC denials over N per hour. health: its sshd, fail2ban, sudo
and loose-mode findings get `security` as owner (checks moved, not copied).
users: the logins sheet gains "ban this address" → `security`.

### N4 `proxy` (`PRX-029`, group network) · L

One tool, four backends picked like firewall's `X`: Apache (`apachectl`,
`a2ensite`), Caddy (`caddy validate`, admin API on localhost), HAProxy
(`haproxy -c`, the stats socket), Traefik (file provider + API, read-mostly).
Sheets mirror nginx: **sites** (vhost / site block / frontend / router),
**backends** (HAProxy and Traefik: servers, health, sessions, weight),
**config**, **logs**, **server**, plus **fpm** (php-fpm pools: process
manager mode, children, slow log, status page when enabled).

Keys and guards as nginx: every change runs the backend's own config test
and reloads only when it passes; backup before every write (nginx's backlog
item, done once in a shared writer). HAProxy: `t` puts a server in drain /
maint / ready through the socket (the last ready server of a backend wants
the backend name typed). Templates: static, reverse proxy, redirect, PHP.

### N5 `apps` (`APP-030`, group dev) · M

Backends: pm2 (`pm2 jlist`), supervisord (`supervisorctl`), plus detection of
gunicorn / uwsgi / puma masters by process shape. Sheets: **apps** (state,
pid, restarts, uptime, CPU, memory, instances, user, script, the port it
listens on), **logs**, **config** (ecosystem file, `supervisord.conf` and
includes), **startup** (pm2 startup hook, `pm2 save` state out of date).
Keys: `t`, `R` (pm2: `reload` = zero-downtime where clustered, asked),
`L`, `e`, `i` new from a form, `d`, `x` scale instances, `A` start at boot,
`c` flush logs. Guards: an app carrying the toolbox's own session is named.
services: a unit that is a pm2 / supervisor wrapper gets `O` → apps.

### N6 `vm` (`VMS-031`, group system) · L

Backends: libvirt (`virsh`), Proxmox (`qm`, `pct`), LXD / Incus (`lxc`,
`incus`), Podman (containers and pods; reuses docker's row model through
`lib/docker.sh` only if `dk` can take the binary name), multipass, Hyper-V
(one PowerShell call). Sheets: **guests** (state, vCPU, memory, disks, IPs,
autostart), **snapshots**, **storage** (pools and volumes), **networks**,
**host** (capacity against what is allocated: overcommit).
Keys: `t` start / shut down (graceful first; `K` force off, name typed), `R`
reboot, `o` console (`virsh console`, `pct enter`, `lxc exec`), `i` snapshot
· clone, `U` revert to a snapshot (name typed; says what is lost), `d` delete
a snapshot · a guest (name typed, disks a separate question), `A` autostart,
`e` edit the definition, `x` resize CPU / memory, `v`. No guest creation from
an ISO in the first version (say so).

### N7 `dns` (`DNS-032`, group network) · L

Provider APIs with `curl` only: Cloudflare, DigitalOcean, Route 53 (needs
`aws`), GoDaddy, Linode, Vultr, Porkbun, Namecheap. The API keys are the ones
the ssl tool already stores: read through one shared reader (move it to
`lib/`, do not copy) `[ask: secrets]`. Local resolvers: bind (`rndc`,
`named-checkzone`), unbound, dnsmasq, Pi-hole (read-mostly).

Sheets: **zones** (provider, records count, nameservers at the registrar
against the zone's own, DNSSEC state), **records** (type, name, value, TTL,
proxied flag), **checks** (per name: the answer at each authoritative server
and at public resolvers = propagation; SPF, DKIM selector, DMARC, CAA, MX
reachability, PTR match), **local** (the resolver daemon, its zones and
forwarders), **history** (every change the tool made, with the old value).

Keys: `i` add a record (form with per-type validation; presets: Google /
Microsoft mail, a `www` pair, an ACME CAA), `e`, `d` (name typed for NS, MX
and apex records), `C` duplicate, `T` propagation check, `D` export a zone as
a BIND file, `I` import one (diff shown, applied record by record), `U` undo
the last change, `y` copy. Guards: every write reads the record back and
shows old → new first; a change to the record the current SSH target or the
toolbox's remote host resolves through wants the name typed; bulk deletes
are capped (N records) and listed. Nothing contacts a provider until a zone
sheet is opened.

### N8 `secrets` (`SCT-033`, group dev) · M `[ask: secrets]`

Read-mostly, and never prints a value unless asked, per value. Sheets:
**files** (`.env*`, `*.pem`, `*.key`, `id_*`, kubeconfigs, cloud credential
files, `.npmrc` / `.pypirc` / `.netrc` / docker `config.json` under the
configured roots: mode, owner, age, tracked by git or ignored, world-readable
flagged), **keys** (per env file: names only, value length, looks-like kind,
duplicated across files, differs between `.env` and `.env.example`),
**leaks** (patterns in tracked files and in shell history: AWS, GitHub,
Slack, Stripe, private-key headers; `gitleaks` / `trufflehog` when installed,
a small built-in pattern list otherwise), **age** (secrets older than N days
by file time or a `# rotated: DATE` comment), **stores** (age, sops, `pass`,
Vault CLI: present, unsealed, which files are encrypted).

Keys: `x` fix the mode (`600`), `i` add a key to an env file (typed without
echo) · add a root, `e` edit a value (hidden prompt; file backed up, mode
kept), `v` reveal one value after a confirmation (cleared on the next
render, never in the action log), `y` copy to the clipboard, `z` encrypt /
decrypt with age or sops (public-key recipients only), `d` remove a key,
`m` mark "rotated today". Guards: values never reach argv, the log, `--list`,
`--json` or a frame fixture; a test plants fakes and greps all of those.
Note for agents: this tool reads env files by design; the repository's own
`.env` deny rule for agents stays as it is.

### N9 `cloud` (`CLD-034`, group network) · L (one provider per task)

Through the provider's own CLI only (`aws`, `gcloud`, `az`, `doctl`,
`hcloud`); nothing contacts a provider until the sheet is opened; read-only
in the first version except start / stop / reboot of an instance. Sheets:
**instances** (state, type, zone, addresses, age, tags), **network**
(security groups / firewall rules: `0.0.0.0/0` on a database or admin port
flagged, joined with the host's own firewall view), **storage** (buckets:
public flag, versioning, encryption, size when cheap to read; volumes and
snapshots, unattached ones flagged), **dns** (hands over to `dns`), **cost**
(month to date and forecast where the CLI offers it), **identity** (who am I,
key age, MFA). Guards: the profile / project / subscription is always in the
header; a profile matching X5's production patterns turns it coral.
Providers (owner, 2026-12-24: all popular ones): AWS (`aws`), Google Cloud
(`gcloud`), Azure (`az`), DigitalOcean (`doctl`), Hetzner (`hcloud`), Oracle
(`oci`), Linode / Akamai (`linode-cli`), Vultr (`vultr-cli`), Scaleway (`scw`),
OVH and other OpenStack clouds (`openstack`), Alibaba (`aliyun`). One backend
file per provider behind the same hooks (instances, network, storage, cost,
identity); the tool shows the providers whose CLI is installed and signed in,
and a sheet a provider cannot fill says so.

### N10 `queues` (`QUE-035`, group data) · M

RabbitMQ (`rabbitmqctl` / the management API), Kafka (`kafka-topics`,
`kafka-consumer-groups`), NATS (`nats`), Redis streams (through db's
connection reader), each found in `docker ps` like db does. Sheets:
**brokers**, **queues / topics** (depth, rate in / out, consumers,
partitions, under-replicated), **consumers** (group, lag per partition,
state), **users / vhosts**. Keys: `v`, `i` new queue / topic, `d` (name
typed), `c` purge a queue (name typed, depth shown), `x` reset a consumer
group's offset (asked twice, group must be inactive), `D` peek N messages
(never acknowledged). `--check`: depth or lag over a threshold, no consumer.

### N11 `mail` (`MAL-036`, group network) · M

Postfix (`postqueue`, `postsuper`, `postconf -n`), Exim (`exim -bp`),
OpenDKIM. Sheets: **queue** (id, age, size, sender, recipient, reason,
grouped by reason and by domain), **config** (non-default settings, relay,
TLS, `mynetworks`: open-relay shape flagged), **auth** (SPF / DKIM / DMARC /
PTR for each sending domain; hands the DNS part to `dns`), **log** (sent,
deferred, bounced, rejected per hour; top senders). Keys: `R` flush the
queue / retry one, `t` hold / release, `d` delete (one, marked, or all of a
sender: count typed), `v` headers and body start, `T` send a test message
and follow its id, `x` request removal hints for a blacklist hit (links
only). `--check`: queue over N, deferred over N, a blacklist hit (network
check, off until switched on).

### N12 `metrics` (`MET-037`, group system) · M

A recorder with no daemon: `toolbox metrics --sample` run by cron / Task
Scheduler every minute (installed through `lib/sched.sh`), appends one line
per series to `state/YYYY-MM-DD.tsv`; old days are compacted to 5-minute and
hourly averages and kept N days (`MET_KEEP`). Series: CPU (user, system,
iowait, steal), load, memory, swap, per-volume use, per-device IO, per-
interface rate, TCP states, process count, plus top-N processes per sample.
Sheets: **now**, **day**, **week**, **month** (sparklines and min / avg / max
/ p95 per series), **forecast** (linear fit: "volume full in N days"),
**export**. `--prom` writes a node-exporter text file; `--csv SERIES RANGE`.
One sample must cost under 150 ms on Linux and is skipped, not queued, when
the previous one still runs. health: its trend and forecast come from here.
proc: "what was running at 03:12?" opens the stored top-N of that minute.

---

## 5. Additions to existing tools

One line each = one task of size S unless marked. Each lands in the tool's
own `PLAN.md` with the standard steps: (1) confirm the gap in `run.sh` and
pick the key, (2) scan / parser with a fixture, (3) the action with its
guard, (4) `frames.sh` state + frame check, (5) docs.

### docker (`DKR`)

- [ ] DKR-1 Copy files in and out (`docker cp`) through the file picker;
      refuses a destination outside the chosen folder; shows size first.
- [ ] DKR-2 Rename a container; commit a container to an image (name typed).
- [ ] DKR-3 Shell as a chosen user (`exec -u`), with the working folder.
- [ ] DKR-4 Images: tag, push (registry and repository shown, asked), save
      to a `.tar`, load one; a free-space check before save / load.
- [ ] DKR-5 Registry logins: list (`config.json`, credentials never read),
      log in (password on stdin, hidden), log out.
- [ ] DKR-6 Health column: healthy / unhealthy / starting, the last probe
      output in the detail pane; sort by it.
- [ ] DKR-7 `docker update`: restart policy, memory and CPU limits; shows
      current → new; a memory limit below current use is refused.
- [ ] DKR-8 Networks: connect / disconnect a container (the last network of
      a running container wants the name typed).
- [ ] DKR-9 Volumes: browse (a read-only helper container, pinned image —
      the backlog's pin), back up to a `.tar.gz`, restore into a new volume
      (an existing one wants the name typed).
- [ ] DKR-10 Events: a live `docker events` view with a filter; die / oom /
      health events counted per container in the detail pane.
- [ ] DKR-11 Image scan with `trivy` or `grype` when installed: critical /
      high counts as columns (on demand, never on start-up).
- [ ] DKR-12 Compose: show and edit the compose file (`config -q` before
      `up`), per-service scale, `up` for one service, the env file with
      values masked. (Covers the backlog's "runs without showing the file".)
- [ ] DKR-13 Swarm, when the node is in one: services, tasks, nodes
      read-only; scale and rollback of a service. (M)
- [ ] DKR-14 Port conflicts: a published port another listener already has
      is flagged before `run` / `up` (`lib/ports.sh`).
- [ ] DKR-15 Prune preview: every prune lists what goes (backlog item).

### nginx (`NGX`)

- [ ] NGX-1 Backup before edit, toggle, rename, remove; `U` restores
      (backlog item). (M)
- [ ] NGX-2 Snippets applied to a site through a marked block: security
      headers, gzip / brotli, rate limit, basic auth (htpasswd written
      `0640`, password hidden), allow / deny by address, client body size,
      cache for static files.
- [ ] NGX-3 Attach a certificate from the ssl tool: pick one, write the
      `listen 443` block and the HTTP → HTTPS redirect, test, reload; flags
      a site whose certificate file is missing or expires soon.
- [ ] NGX-4 Maintenance mode per site: a 503 page behind an allow-list of
      addresses; `t`-style toggle, reversible byte for byte.
- [ ] NGX-5 Upstreams sheet: servers per upstream, a TCP probe of each,
      mark one `down` (the last live one wants the name typed).
- [ ] NGX-6 `stub_status` live view (connections, requests per second) when
      the endpoint exists; a one-key add of a localhost-only endpoint.
- [ ] NGX-7 Access-log analytics (scan-time, bounded by `NGX_SCAN_MB`):
      status classes per hour, top addresses, paths, agents, slowest URLs
      when `$request_time` is logged, 4xx / 5xx sources (backlog item). (M)
- [ ] NGX-8 Per-site test: `curl` with `--resolve` to this server (status,
      TLS names, redirect chain, time), without touching DNS.
- [ ] NGX-9 Diff of a site against its last backup; history of changes.
- [ ] NGX-10 Cache: list `proxy_cache_path` zones with size; purge (asked).
- [ ] NGX-11 Lint beyond `nginx -t`: duplicate `server_name`, a site that
      never matches (shadowed), missing `default_server`, `server_tokens on`,
      weak TLS protocols, a `root` inside a `location` trap.
- [ ] NGX-12 Templates: PHP-FPM, SPA (`try_files`), load-balanced upstream,
      WebSocket-only, a stream (TCP) proxy.

### ssl (`SSL`)

- [ ] SSL-1 Inspect any certificate file or `host:port`: chain order, SANs,
      issuer, key type, signature, OCSP stapling, protocols offered, days
      left (`openssl` only). Remote hosts only when asked.
- [ ] SSL-2 **inventory** sheet: every certificate on disk that is not Let's
      Encrypt (`/etc/ssl`, nginx / proxy paths, user-added folders): expiry,
      who uses it, key present and matching. Read-only.
- [ ] SSL-3 Key / certificate / chain match check; a chain out of order
      offers the fixed file as a new copy.
- [ ] SSL-4 CSR generation for a commercial CA (key `0600`, SAN list), and
      installing the signed certificate back beside it.
- [ ] SSL-5 Convert PEM ↔ PFX / DER (password hidden, never argv).
- [ ] SSL-6 Renewal history and next-renewal date per certificate (backlog
      item); failed renewals with the reason from the engine's log.
- [ ] SSL-7 Revoke shows names, serial and expiry; delete wants the name
      typed (backlog item).
- [ ] SSL-8 Internal CA and client certificates (mTLS): a **ca** sheet —
      create a CA, issue / revoke server and client certs, CRL. Reverses the
      2026 removal of self-signed certificates: owner decision needed. (L)
- [ ] SSL-9 More DNS providers on the test key (`T`) than GoDaddy and
      Cloudflare; ZeroSSL / Buypass as a CA choice in acme.sh (decision).

### ssh (`SSH`)

- [ ] SSH-1 Run one command on the marked hosts in parallel (BatchMode, time
      limit): output per host, exit codes in a table; the command is shown
      and asked once; never with agent forwarding.
- [ ] SSH-2 Tags per host (a `# tags: web prod` comment above the block,
      kept losslessly); filter and mark by tag; X9 reads the same tags.
- [ ] SSH-3 File transfer: `scp` / `sftp` / `rsync` to or from a host
      through the file picker, with progress; an overwrite asks.
- [ ] SSH-4 Tunnels that survive a reboot: a user systemd unit / launchd
      agent / Task Scheduler task per saved tunnel (`autossh` when present,
      else `ServerAliveInterval` + restart policy).
- [ ] SSH-5 SSH certificates: sign a user or host key with a CA key (validity
      and principals asked), list a certificate's fields, flag expiry.
- [ ] SSH-6 Key age column and a rotation helper: new key → copied to every
      host that uses the old one → login tested → old line removed remotely
      only after the new one works. (M)
- [ ] SSH-7 Remote facts on demand: OS, uptime, load, disk for the selected
      or marked hosts (one command; cached with its time).
- [ ] SSH-8 Backlog: ProxyJump user rewrite, hops in other Include files,
      tunnel folder owner and mode.
- [ ] SSH-9 Audit: hosts with `StrictHostKeyChecking no`, `ForwardAgent yes`
      to a wildcard, a missing `IdentitiesOnly`, a key used by many hosts.

### services (`SVC`)

- [ ] SVC-1 Resource limits form: `MemoryMax`, `MemoryHigh`, `CPUQuota`,
      `TasksMax`, `LimitNOFILE` → a drop-in; current use shown beside it.
- [ ] SVC-2 Sockets and path units sheet (or rows): what each activates.
- [ ] SVC-3 Logs per boot (`-b -1`), since a time, by priority.
- [ ] SVC-4 Environment: effective environment with secrets masked; edit an
      `EnvironmentFile` (backup, mode kept).
- [ ] SVC-5 Hardening score per unit (`systemd-analyze security`), the top
      findings and a one-key drop-in for the safe ones.
- [ ] SVC-6 Restart history: when and why each of the last N restarts
      happened (exit code, signal, OOM) from the journal.
- [ ] SVC-7 Watch: mark units as "must run"; `--check` (X2) reports them.
- [ ] SVC-8 Backlog: Windows names in `CRITICAL`; `win_edit` restart guard;
      a timer's `Unit=`.
- [ ] SVC-9 macOS: `brew services` rows; Windows: recovery actions
      (`sc failure`) view and edit.

### ports (`PRT`)

- [ ] PRT-1 Bandwidth per listener / process where the system offers it
      (`ss -i` byte counters, `nettop` on macOS, `Get-NetTCPConnection` is
      not enough on Windows: say so).
- [ ] PRT-2 Baseline: save the current listeners; new, gone and changed
      (address widened to all interfaces) are flagged; `--check` uses it.
- [ ] PRT-3 Capture: `tcpdump` on the selected port to a `.pcap` for N
      seconds or N packets (root; size cap; path shown).
- [ ] PRT-4 Connections: per-remote counts, with a one-key "deny this
      address" → firewall.
- [ ] PRT-5 Watched ports get history (up / down times) and X1 notify.
- [ ] PRT-6 Well-known-port names and "what usually runs here" in details.

### hosts (`HST`)

- [ ] HST-1 Check every entry: resolves elsewhere in DNS, address does not
      answer (on demand, parallel, time limit).
- [ ] HST-2 Scheduled refresh of an imported block list (URL kept with the
      group; `lib/sched.sh`; size guard and diff count logged).
- [ ] HST-3 Sync a group to marked SSH hosts (needs R8; diff per host).
- [ ] HST-4 Backlog: bulk-copied rows through `ctl_clean`.

### disk (`DSK`)

- [ ] DSK-1 Growth: remember folder sizes per measure; show the change since
      last time and per day; "full in N days" per volume (or from N12).
- [ ] DSK-2 Deleted-but-open files holding space (`lsof +L1`, `/proc/*/fd`):
      size, process; `O` → proc / services to restart the owner.
- [ ] DSK-3 Compare two folders (names, sizes, optional checksums).
- [ ] DSK-4 FILES: owner and group change (`chown`, optionally inside);
      symlink create; checksum of a file (sha256) to the clipboard.
- [ ] DSK-5 Find by age and type: files older than N days / not accessed /
      by extension, as a LARGE-sheet filter.
- [ ] DSK-6 Old-files cleanup rules: `path|age|pattern` in a conf, previewed,
      run by hand or scheduled (`lib/sched.sh`); same safety list as `d`. (M)
- [ ] DSK-7 Inode view: the folders with the most entries on a volume.
- [ ] DSK-8 Volumes: `O` → storage (N2); quota use where quotas are on.

### cron (`CRN`)

- [ ] CRN-1 Other users' crontabs (root first) after `S`; edits through
      `crontab -u` with the same backup and re-read guard.
- [ ] CRN-2 (last run done as `H`; history and sparkline open) Run history: an optional wrapper on a job line (marked, lossless)
      that records start, duration and exit code in the state folder;
      columns "last run / result / duration", a sparkline of durations. (M)
- [ ] CRN-3 Missed runs: a job whose expected run has no record (host was
      down, cron stopped); `--check` reports it.
- [ ] CRN-4 Overlap guard: add / remove `flock -n` (Linux) or a lock-folder
      one-liner (portable) on a job; flags jobs that ran longer than their
      interval.
- [ ] CRN-5 `MAILTO`, `CRON_TZ`, `PATH`, `SHELL` lines as editable rows; the
      next-run maths honours `CRON_TZ`.
- [ ] CRN-6 `at` jobs and anacron as rows (list, view, remove; new `at`).
- [ ] CRN-7 Dead-man ping: add / remove a `curl` to a heartbeat URL after a
      successful run (URL masked, stored in the line only).
- [ ] CRN-8 Timeout per job (`ut_tmo`-style wrapper) and output capture to a
      rotated log with a size cap.
- [ ] CRN-9 Systemd timers: `Persistent=`, `RandomizedDelaySec=`, `OnFailure=`
      in the form; convert a crontab line into a timer (old line paused).
- [ ] CRN-10 Calendar view: an hour × weekday map of when jobs run, to see
      pile-ups (needs the library strip option from the backlog).

### firewall (`FWL`)

- [ ] FWL-1 Port forwarding / NAT / masquerade as rules (ufw `before.rules`
      is out of scope: nft, iptables, firewalld and Windows `portproxy`).(M)
- [ ] FWL-2 Rate limits: a connection-rate rule per port (ufw `limit` exists;
      nft / iptables / firewalld equivalents).
- [ ] FWL-3 Address sets: named lists (ipset / nft sets / firewalld ipsets)
      with add, remove, import from a file or URL (size guard), a timed
      entry; a rule can use a set as its source.
- [ ] FWL-4 Country block through a set, only from a file the user supplies
      (no download on its own).
- [ ] FWL-5 Docker: a warning row when published container ports bypass the
      host firewall, and rules in `DOCKER-USER` as first-class rows.
- [ ] FWL-6 IPv6 parity: a v4 allow or deny without its v6 twin is flagged.
- [ ] FWL-7 Hit counters per rule and "never matched" (backlog item).
- [ ] FWL-8 Rule order: move a rule up / down where order matters; a rule
      shadowed by an earlier one is flagged.
- [ ] FWL-9 Timed rule: allow for N minutes, removed by the root timer the
      undo uses.
- [ ] FWL-10 Diff of the live rules against a backup; export as the backend's
      own script; apply a preset to marked SSH hosts (needs R8).
- [ ] FWL-11 Outbound policy helper: default-deny out with presets (DNS,
      NTP, HTTP/S, the package mirrors).

### proc (`PRC`)

- [ ] PRC-1 OOM history: kills from the kernel log / journal with the victim,
      its size and the cgroup; a column "OOM-killed N times".
- [ ] PRC-2 Per-process IO (`/proc/<pid>/io`, root for others) and swap
      (`VmSwap`) as sortable columns.
- [ ] PRC-3 File descriptors: open count against the limit, amber over 80 %.
- [ ] PRC-4 CPU affinity (`taskset`) and IO priority (`ionice`); Windows
      affinity through PowerShell.
- [ ] PRC-5 Pressure (PSI: cpu, memory, io) on the system sheet (Linux 4.20+).
- [ ] PRC-6 Watch rules: a process name that must run / must stay under N %
      CPU or N MB for M minutes; `--check` and X1 notify.
- [ ] PRC-7 Core dumps: list (`coredumpctl` or the dump folder), size, the
      crashing binary, delete old ones.
- [ ] PRC-8 Attach: `strace -p` / `dtruss` / `gdb -p` summary for N seconds
      when installed (root, asked, shown).
- [ ] PRC-9 cgroup view: memory and CPU per cgroup / slice / container, with
      the limit and the peak.
- [ ] PRC-10 Zombies: name the parent that is not reaping and offer to
      signal it; threads per process as rows on demand.

### net (`NET`)

- [ ] NET-1 Throughput per interface live and its history (backlog item).
- [ ] NET-2 Change settings with the firewall's undo timer: static address /
      DHCP, DNS servers, MTU, through the system's own manager (netplan with
      `netplan try`, NetworkManager `nmcli`, `networksetup`, `netsh`);
      refused on the interface carrying the session unless the address is
      typed. `[ask]` (L)
- [ ] NET-3 Path MTU discovery to a target (don't-fragment pings).
- [ ] NET-4 Throughput test with `iperf3` when installed (client; server for
      N seconds); a download timing against a URL the user gives.
- [ ] NET-5 Bridges, bonds, VLANs, tunnels as a tree with member state.
- [ ] NET-6 Checks: X1 notify on a state change, a scheduled run without the
      TUI (`--check` + `lib/sched.sh`), response-time percentiles, a
      maintenance mute until a time.
- [ ] NET-7 Mail-DNS check (SPF, DKIM selector, DMARC) and DNSSEC validation
      in the DNS console (or hand over to `dns`, N7).
- [ ] NET-8 Port scan of one of your own hosts: a list or range of TCP ports
      with a time limit; the target is typed, never taken from a list.
- [ ] NET-9 Wake-on-LAN for a saved MAC; ARP / neighbour table with vendor
      names from a local file when present.
- [ ] NET-10 Proxy settings: view and set `http(s)_proxy` / `no_proxy`
      through the env tool's writer.
- [ ] NET-11 Capture (`tcpdump`) on an interface with a filter, shared with
      PRT-3 (one helper in `lib/net.sh`).

### env (`ENV`)

- [ ] ENV-1 Backlog: Windows user PATH rebuild and backup; `line_disable`
      re-check.
- [ ] ENV-2 System-wide scope: `/etc/environment`, `/etc/profile.d`, the
      Windows machine registry (elevated), as a second scope on `S`.
- [ ] ENV-3 End-of-life flag per runtime version from a committed table
      (dated; no network), amber when support has ended.
- [ ] ENV-4 Global packages per runtime (npm -g, pipx, cargo, go, gem):
      list, outdated on demand, update / remove.
- [ ] ENV-5 Compare this machine's runtimes with a saved profile or with a
      remote host (needs R8).

### git (`GIT`)

- [ ] GIT-1 Server-side view: bare repositories, hooks installed, deploy
      keys in use (`core.sshCommand`), `safe.directory` entries.
- [ ] GIT-2 Signing state (GPG / SSH signing configured, unsigned commits on
      the default branch) — read-only.
- [ ] GIT-3 Size: biggest objects in history, LFS use, a repository over N MB.
- [ ] GIT-4 Commits per week sparkline (backlog item).
- [ ] GIT-5 Pull-request / pipeline state of the current branch through `gh`
      / `glab` when installed (read-only, on demand).

### backup (`BAK`)

- [ ] BAK-1 S2 as planned: encryption (age / gpg) and remote copies (rsync,
      rclone). `[schema]` (L)
- [ ] BAK-2 Restore drills: a schedule that restores the newest snapshot
      into a scratch folder / scratch database, checks it (file count,
      `integrity_check`, a row-count query the job names) and removes it;
      the result is a column and a `--check` finding. (M)
- [ ] BAK-3 New job types: MongoDB (`mongodump --archive --gzip`), docker
      volume (helper container, pinned image), all databases of a server,
      a config set (`/etc` + package list + crontabs + the toolbox's own
      export from X10), an Elasticsearch / OpenSearch snapshot trigger. (M)
- [ ] BAK-4 Point-in-time: Postgres base backup + WAL archive check
      (`archive_command` set, last archived segment age); MySQL binlog
      retention check. Read-and-verify first; setup stays documented. (M)
- [ ] BAK-5 restic and borg as engines for folder jobs when installed
      (repository password from an env file `0600`, never stored by the
      tool): snapshots, check, prune, restore. `[schema]` (L)
- [ ] BAK-6 Per job: bandwidth limit, run timeout, allowed window (a run
      outside it waits or skips), `nice` / `ionice`.
- [ ] BAK-7 Retention by age classes (daily / weekly / monthly / yearly
      keep counts) beside keep-N. `[schema]`
- [ ] BAK-8 Size and duration trend per job; a snapshot far smaller than
      the last one is flagged (a silent partial backup).
- [ ] BAK-9 3-2-1 report: per source, how many copies, on how many
      destinations, whether one is off-site, age of the newest verified one.
- [ ] BAK-10 Notify on failure / on success through X1; dead-man ping.
- [ ] BAK-11 Backlog: `--clean` restore guard; destination created before
      the inside-the-source refusal.
- [ ] BAK-12 Destination health: free-space forecast from the growth trend;
      an unmounted destination is refused (not written into the mount point).

### db (`DBS`)

- [ ] DBS-1 MongoDB: servers, databases, collections, indexes, sessions
      (`currentOp`), users, a `mongosh` shell, dump / restore. (L)
- [ ] DBS-2 SQL Server through `sqlcmd` (container first): the same sheets
      read-mostly. (L)
- [ ] DBS-3 Slowest queries: `pg_stat_statements` (offer to enable: asked,
      needs a restart, says so), MySQL `performance_schema` digests / the
      slow log, Redis `SLOWLOG`; reset on a key (asked). (M)
- [ ] DBS-4 `EXPLAIN` (and `ANALYZE` only for reads, in a rolled-back
      transaction otherwise) for the query in the prompt or a saved one.
- [ ] DBS-5 Locks: the blocking tree (who blocks whom, for how long);
      `K` on the root blocker.
- [ ] DBS-6 Long and idle-in-transaction sessions flagged with thresholds;
      prepared transactions; Postgres wraparound age per database.
- [ ] DBS-7 Replication detail: slots (inactive slots holding WAL flagged),
      lag in bytes and seconds per replica, MySQL replica threads and error.
- [ ] DBS-8 Bloat estimate per table and index (catalog-only estimate, no
      extension needed), sorted by reclaimable size.
- [ ] DBS-9 Unused and duplicate indexes; missing-index hints from
      sequential-scan counts; foreign keys without an index.
- [ ] DBS-10 Extensions and available updates; Postgres settings that differ
      from default, with a memory-based advisor (shared_buffers,
      work_mem, max_connections against RAM) — advice only.
- [ ] DBS-11 Grants editor: per role, privileges per database / schema /
      table; grant and revoke from a form; default privileges.
- [ ] DBS-12 Redis: memory analysis (biggest keys by sample, by prefix),
      persistence state (RDB / AOF, last save, rewrite in progress), config
      get / set (asked; `CONFIG REWRITE` separate), Sentinel and Cluster
      topology, eviction policy and hit rate.
- [ ] DBS-13 PgBouncer / ProxySQL when found: pools, clients waiting,
      pause / resume (asked).
- [ ] DBS-14 Table growth: remember sizes per scan, show the change per day.
- [ ] DBS-15 Backlog: free-space check before a dump.
- [ ] DBS-16 Copy a database or table between two saved connections
      (dump | restore pipe; the target name typed). (M)
- [ ] DBS-17 Row editing in the rows view for tables with a primary key
      (one row, shown as the `UPDATE` it runs, asked). (M)
- [ ] DBS-18 Scheduled query: a saved read-only query run by cron whose
      result count feeds `--check` (threshold), like logs' saved searches.

### users (`USR`)

- [ ] USR-1 Sessions: who is logged in now (`who`, `loginctl`, `quser`):
      tty, source, idle; end one (`loginctl terminate-session` / `pkill -t`),
      never your own; message a tty.
- [ ] USR-2 Password policy: `login.defs`, `pwquality`, `faillock` /
      `pam_tally2`, Windows `net accounts`: view; edit the simple values
      (min length, max age, lockout count) with a backup. `[ask: auth]`
- [ ] USR-3 2FA state per account (`~/.google_authenticator`, PAM line
      present) — read-only.
- [ ] USR-4 Logins sheet: "ban this address" → security (N3) / firewall;
      country and reverse DNS on demand.
- [ ] USR-5 Bulk create from a file (`name|groups|key`), previewed, each
      account through the same guards; a result table.
- [ ] USR-6 Home folder size and last-modified per user; offboarding
      helper: lock, expire, kill sessions, archive the home, remove keys and
      crontab, list files owned elsewhere — each step asked. (M)
- [ ] USR-7 Directory awareness: SSSD / LDAP / AD accounts shown as such
      (read-only, from `getent`), not editable here.
- [ ] USR-8 Sudo: a per-command rule form (`Cmnd_Alias`), `sudo -l` as that
      user, sudo use from the auth log (who ran what, counts).
- [ ] USR-9 Account review report: admins, never logged in, no login in N
      days, password never expires, shared keys (one key on many accounts).
- [ ] USR-10 Unlock after a lockout (`faillock --reset`), with the counts.

### logs (`LOG`)

- [ ] LOG-1 logrotate rules: create and edit a rule for a file from a form
      (size or period, keep, compress, `copytruncate` or a postrotate
      command), tested with `logrotate -d`; files with no rule flagged. (M)
- [ ] LOG-2 Structured logs: detect JSON lines; filter `field=value`, pick
      the fields shown, pretty-print one entry.
- [ ] LOG-3 Context: N lines before / after a match in searches.
- [ ] LOG-4 Merged follow: several marked sources in one time-ordered view
      with a source prefix.
- [ ] LOG-5 Rate chart: lines and errors per minute for a source over the
      window, as a sparkline row; a spike is flagged.
- [ ] LOG-6 Access-log sheet (nginx / Apache / proxy formats): shares
      NGX-7's parser from `lib/`.
- [ ] LOG-7 Shipping state: rsyslog / syslog-ng forwarding rules, promtail /
      vector / fluent-bit / filebeat present, running, their targets and
      last error — read-only.
- [ ] LOG-8 journald settings form (`SystemMaxUse`, retention, forward to
      syslog) → a drop-in; docker default log options (`daemon.json`,
      shown as a diff, engine restart asked separately).
- [ ] LOG-9 Saved searches: X1 notify, a schedule installed from the tool
      (`lib/sched.sh`), "new since last check" mode (a byte offset per
      source), a quiet period.
- [ ] LOG-10 Bookmarks and notes on a time range ("incident 12-20 03:10"),
      export of a range from several sources into one bundle.
- [ ] LOG-11 Colour by severity in the viewer and highlight of the search
      term (needs the library colour option from the backlog).
- [ ] LOG-12 Kernel log (`dmesg` / `journalctl -k`) and audit log as
      sources; hardware errors (MCE, I/O errors, link flaps) as a top-
      messages group.

### health (`HLT`)

- [ ] HLT-1 Trend and forecast per numeric check (from N12 when present,
      its own history otherwise): "disk full in N days" as a finding.
- [ ] HLT-2 New checks: SMART, RAID / pool state, temperatures, NTP offset
      (owners N1 / N2); OS release end-of-life from a committed dated
      table; kernel older than the installed one (reboot needed, exists:
      confirm); open file handles; conntrack table fill; entropy is not
      added (obsolete on current kernels — record it).
- [ ] HLT-3 CVE exposure: the package manager's own security list (exists
      as `updates_sec`); add `debsecan` / `dnf updateinfo` / `arch-audit`
      detail when installed.
- [ ] HLT-4 Flap damping: a state must hold for N runs before it notifies;
      recovery notices; a repeat reminder after N hours.
- [ ] HLT-5 Maintenance window: mute everything (or a tag) from / until a
      time, with a note; shown in the header; ends on its own.
- [ ] HLT-6 Digest: a daily / weekly summary through X1 (worst states, what
      changed, uptime per check).
- [ ] HLT-7 `--report --html`: one static file (shares X8's writer).
- [ ] HLT-8 Heartbeat: ping an external monitor URL on every clean run, so a
      dead host is noticed from outside.
- [ ] HLT-9 Availability per check over 7 / 30 days (% of runs ok) on
      HISTORY.
- [ ] HLT-10 Check dependencies: when the network is down, the HTTP / DNS /
      TLS custom checks report "skipped", not N separate failures.
- [ ] HLT-11 Prometheus text-file output of every check state and value.
- [ ] HLT-12 Per-check runbook link: a finding can name an X11 runbook that
      `Enter` offers.

### runners (`RUN`)

- [ ] RUN-1 S3 as planned: manual upgrade, just-in-time runners.
- [ ] RUN-2 GitLab runners (`gitlab-runner list / verify / register`) as a
      second backend. (L)
- [ ] RUN-3 Disk guard: work folders and tool caches by size, a scheduled
      clean when the volume passes a threshold and the runner is idle.
- [ ] RUN-4 Queue view: jobs waiting for a label no online runner has.
- [ ] RUN-5 Runner groups and labels in bulk over marked runners.

### vpn (`VPN`)

- [ ] VPN-1 QR code for a new peer's client config (`qrencode -t ansiutf8`
      when installed; drawn outside the TUI frame; never stored).
- [ ] VPN-2 Peer on / off without removing it (commented block with the
      `#~` marker, removed from the live tunnel); the session's own peer
      wants the name typed.
- [ ] VPN-3 Peer expiry date (a `# Expires = DATE` comment): amber before,
      switched off by a scheduled check; key age column.
- [ ] VPN-4 Traffic per peer over time (remembered per scan) and a "no
      handshake in N minutes" flag; `--check`.
- [ ] VPN-5 New tunnel wizard: server config (address range, port, key
      pair `0600`, NAT rule shown, IP forwarding), firewall port through
      the firewall tool. (M)
- [ ] VPN-6 Endpoint with a dynamic name: re-resolve helper when the
      handshake is stale.
- [ ] VPN-7 OpenVPN (server status file, clients, revoke through easy-rsa
      when present) and strongSwan / IPsec (`swanctl --list-sas`)
      read-mostly. (L)
- [ ] VPN-8 Tailscale: `serve` / `funnel` state (funnel = public, coral),
      subnet routes and their approval, key expiry per node, SSH on / off.
- [ ] VPN-9 Leak test: with the tunnel up, the public address and the DNS
      server in use (network check, asked).

### agents (`AGT`) and wsl (`WSL`)

- [ ] AGT-1 S4 as planned: update all.
- [ ] WSL-1 `.wslconfig` limits against host RAM / CPU (backlog item).
- [ ] WSL-2 Per-distro memory and disk growth; scheduled export as a
      backup job type (hands over to backup).

---

## 6. Questions for the owner (answer before anything moves to a plan file)

1. **Order.** Keep PLAN.md's fixed order (R3, R6, R7, R8, R9, R10, S1–S5)
   and add the new tasks after it, or use the phases in §1? _Recommended:
   §1_ — it only moves R9 / R10 behind R8 and puts the contracts first, so
   later tools are built once.
2. **`storage`: new tool, or more sheets in `disk`?** _Recommended: new
   tool_ — disk already has six sheets and a different safety model.
3. **`proxy`: one tool with four backends, or one tool each?**
   _Recommended: one tool_ (firewall's backend switch), nginx stays as it is.
4. **SSL-8 internal CA** reverses the removal of self-signed certificates.
   Add it, as a separate `ca` sheet? _Recommended: yes, last in ssl's list._
5. **X3 command form.** `toolbox nginx enable SITE` (positional verbs), or
   `toolbox nginx --do enable SITE`? _Recommended: positional_ — reads like
   every other server CLI; no tool takes positional arguments today except
   through flags, to be confirmed in step 1.
6. **`cloud`: which provider first?** Answered 2026-12-24: all popular ones
   (see N9).
7. **Scale.** This is 13 new tools (N1–N12 and `map`), 13 shared tasks and 205
   additions. Approve it whole, or phase by phase (_recommended:_ approve
   §1's order now, then each phase's plan edits when it starts)?
