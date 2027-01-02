# AGENTS.md: the `ports` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5g). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5g. The `ports` tool

Entry: `tools/ports/run.sh` (`./cli.sh ports`, or directly). Drawing number
`PRT-007`. Flags: `--list`/`-l` (plain tables of listeners, connections,
watched ports and the baseline; probes the watched remote `host:port`s; exit 1 when no socket
table can be read), `--check [NAME] [--notify CHANNEL]`, `--help`/`-h` (the header up to its closing line). No TTY → `--list`.
Env: `PORTS_BACKEND` (`ss`, `netstat`, `lsof`, `win`) forces a collector,
`PORTS_REFRESH` (`0`, `2`, `5`, `10`; default 5) the auto-refresh interval,
`PORTS_WATCH`, `PORTS_BASELINE`, `PORTS_STATE` the three data files (tests).
Actions without the TUI: `baseline`, `capture PORT[/PROTO] FILE SECONDS`,
`schedule MINUTES [CHANNEL]`, `unschedule`.

**Shared parser: `lib/ports.sh`.** The socket table is data, not UI, and the
`firewall` (EXPOSURE) and `proc` (ports of a process) tools will need it, so
it lives in its own library next to `lib/tui.sh`: `pt_*` functions only,
inert when sourced, no dependency on `lib/tui.sh`. One collector call per
refresh — `ss -Htuanp` (Linux), `netstat -tuanp` (busybox/old Linux; `-tuan`
when `-p` is refused), `lsof -nP -iTCP -iUDP -F pcLftPnT` (macOS; the `-F`
field format, because command names contain spaces), `netstat -ano` +
`tasklist /SVC /FO CSV /NH` in parallel (Windows; pid → image and hosted
services kept as one `PTW_<pid>`/`PTS_<pid>` variable each, bash 3.2 has
no associative arrays) — and a parser per format that reads **stdin**, so
fixtures test it directly. Output: `L|proto|fam|addr|port|pid|name|user|services`
and `N|proto|fam|laddr|lport|raddr|rport|state|pid|name|user`; states
normalized (`ESTABLISHED`, `CLOSE_WAIT`, `FIN_WAIT`, …), `TIME_WAIT` dropped,
`|` in values becomes `!`. Also `pt_scope` (loopback / lan / public / any),
`pt_wellknown`, `pt_risk` (2 = never public: 2375, telnet, memcached;
1 = usually local-only: databases, Redis, Elasticsearch, RDP, SMB, …) and
`pt_tcp_probe` (bash `/dev/tcp` under a time-based watchdog; no `nc`).
`check-theme.sh` now collects function names from every `lib/*.sh`, so a
tool cannot redefine a `pt_*` function either. **Decision (invariants 3 vs
6):** `--list` needs `lib/ports.sh`; a lone copy of `tools/ports` prints
"needs lib/ports.sh from the toolbox" and exits 1 instead of carrying a
second parser. `--help` still works alone.

**Sheets** (`1`–`4`): listening, connections, check, baseline. `scan_job [full|quick]`
(background) prints `B|backend|admin|mode|sudo|note`, the `L|`/`N|` lines,
`O|pid|user|etime|unit|cmd` from **one** `ps -eo pid=,user=,etime=,args=`
(busybox: `ps -o …` with a header) plus the systemd unit read from
`/proc/<pid>/cgroup` (no fork), and on full scans `K|proto|hostport|name|cport`
from `docker ps` (8 s watchdog; port ranges expanded up to 200). `scan_apply`
aggregates listeners per proto + port + pid (addresses merged, broadest
scope wins, family `46` when both) and connections per pid + remote
address (established / close-wait / other counts), counts clients per
listener, and sorts (insertion sort, no forks). Lookups use indirect
variables (`_PL_*`, `_PC_*`, `_PO_<pid>`, `_PK_<proto>_<port>`, `_PP_*`)
listed in `VARS` and unset on the next apply. The selection is kept by
identity across rescans (`sel_key`/`restore_sel`).

**Auto-refresh** uses a lib addition: `IDLE_EVERY` (0 = off, the default —
docker, nginx, ssl, ssh and services are unchanged) makes `sheet_loop` read
with a 1 s tick while idle and call the optional `sheet_idle` hook; four
instant ticks in a row are treated as EOF (a closed stdin no longer looks
like a key-less wait). The ports tool rescans quietly ("live") every
`AUTO` seconds on LISTENING and CONNECTIONS only; CHECK never probes on its
own (no outside traffic unless asked).

**Actions.** `K` kill: `pid_guard` refuses pid 0/1/4 and the toolbox
itself, and wants the pid typed back for `CRITICAL` names (sshd, systemd,
dockerd, svchost, lsass, …) and for the port of `$SSH_CONNECTION`; TERM
(`kill -s TERM`, through `as_root` for another user's process;
`taskkill /PID` on Windows, which refuses console programs at once), a
time-based 3 s wait (`proc_alive` treats a zombie as gone), then KILL /
`taskkill /F` only after a second yes. `t` stops the owner through its
manager (`owner_kind`: docker published port → `docker stop`, systemd
unit → `systemctl stop`, Homebrew Cellar path → `brew services stop`,
Windows services from `tasklist /SVC` → `sc stop`, picking one when a
`svchost` hosts several; refused without an elevated shell and for the
ssh unit carrying the session). `Enter` on a listener opens the same
screen with a one-key menu that runs these bodies in place (`kill_body`,
`stop_body`, `watch_body`). `v` = `view_proc` (ps/`/proc` status/`lsof -p`,
or `tasklist /V` + the PowerShell CIM command line); on connections it adds
reverse DNS. `i`/`d` edit `watch.conf` (`target|label`, target = `port`
or `host:port`, `[v6]:port`; `localhost:N` is stored as `N`; git-ignored),
`Enter`/`R` probe in parallel (`probe_job`, 3 s each, waits only for its
own children). `f` lists the next five free TCP ports (the table; plus a
local connect on lsof without root, where the table is incomplete) and
offers to watch the first. `S` runs `sudo -v` in the open terminal, then
scans with `sudo -n` (S again goes back; an expired sudo falls back with a
note). `p` hides loopback-only rows, `A` cycles off/2/5/10 s.

**Baseline** (`B`, sheet 4). `baseline.conf` (git-ignored): one line per
listener with proto, port, scope and program. `base_eval` compares after every
scan: `new`, `wider` (a broader scope than saved), `owner` (another program),
`gone`, `same`. Warn; crit when `pt_risk` is 2 and the port is reachable from
outside. TCP ports of the dynamic range are matched by program, UDP ones are left
out: their numbers are random. Owners that the scan cannot see are not compared,
and `BASE_LOST` says so when the baseline was saved with more rights (`lsof`).
`Enter` accepts one row, `B` all. Nothing is compared, here or in `--check`,
until a baseline was saved. `--check` names them `tcp/8080`.

**Told once** (`N`, `--check --notify`; the design of `net`). `state.conf`
(git-ignored, 0600, `ut_lock`): `H|` the last runs of a watched port, `N|` what a
channel was told, `S|` the schedule. A change is told once, a message that failed
or was held back by `quiet=` is due again at the next run, and the return to
normal is told too. The job is the tag `cli-toolbox-ports-check`
(`lib/sched.sh`, the user's own crontab or Task Scheduler). It is refused while
a `PORTS_` variable is set, which a scheduled run would not see.

**Remote addresses** (`w`, `x`). `w` groups the connections by remote address
(`RM_*`, built in `scan_apply`). `x` opens `firewall deny any/any ADDR` through
`sheet_host`: no rule is written here. `deny_ok` refuses the address of the SSH
session (`nt_ssh_session`), any address while that one is unknown, loopback and
this machine's own. `firewall` allows or denies new connections; open ones may
go on.

**Traffic** (`M`). Two readings one second apart: `ss -Htinp`
(`bytes_sent` / `bytes_received`), `nettop` per process on macOS. TCP only; a
port's number is the sum of its connections, so a connection that began and ended
between the readings is missed. Windows and `netstat` have no counters: it says so.

**Capture** (`C`): `nt_cap_plan` / `nt_cap_run` of `lib/net.sh`, as in `net`.

**Jump** (`O`, `jump_to`, AGENTS.md §8 `host_tool`): docker for a port published by a container, else firewall; listeners only.

**Detail pane** (U1). Sections `owner` / `socket` / `clients`. A
listener's clients are a state stack (established / close-wait / other;
one state stays a plain row — `TIME_WAIT` is dropped by the parser) and
its six busiest remote addresses as bars; the owner block lists the other
ports the same pid listens on. A connection row shows its states the same
way and the six busiest remotes of that pid, the selection in the
accent. `scan_apply` counts the per-listener states and remotes
(`P_EST`/`P_CW`/`P_OTH`, `RR_*` through `_PRR_*` lookups) and ranks the
top remotes per listener (`P_TOPR`) and per pid (`_PQT_<pid>`) once per
scan; no new forks or scan work.

Verified (2026-12-02): parsers on real captures (Windows 11 `netstat -ano`

- `tasklist /SVC`, alpine `ss`, busybox `netstat`, `lsof -F`); live in
  `alpine` (`--init --cap-add SYS_PTRACE`, user `tester` with sudo, `bob`
  owning a hidden socket, a stub `docker`): 48/48 — owners hidden then
  visible after `S`, exposure codes, docker map + range, unit owner, client
  counts, close-wait, `p`, kill through sudo, TERM-ignoring process killed
  after the second yes, cancel keeps it, guards (pid 1, typed pid for sshd
  and the session port), `t` → `docker stop`, menu `v`, watch add/dup/bad/
  localhost, probes open/timeout, unwatch, free-port finder, `A`, idle tick
  due/not due/not on CHECK, `sheet_loop` EOF in tick mode; `--list` with each
  backend. Windows 11 (Git Bash, only a listener the test started): 13/13 —
  Windows pids and names, svchost services as owner, stop refused without
  elevation, `taskkill` then `/F`, `v` with the command line, probe, free
  ports. Frame sweep: see `tools/ports/PLAN.md`. Not verified: macOS (`lsof`
  parser tested with Linux `lsof -F` output only), `brew services`, a real
  systemd unit stop, an elevated Windows `sc stop`, a real TTY.

**Ending a process: `lib/procs.sh`** (shared with proc, §5l).
`pk_escalate SENDFN "pids"` sends TERM, waits 3 s (`pk_wait_gone`), offers
KILL and waits again; on Windows a refused graceful `taskkill` skips the
first wait. `SENDFN` is the tool's own sender (proc: `pr_send_pids` →
`pr_send`, which splits mine / other users' pids and uses `as_root`; ports:
`pt_send` → `pt_kill_argv`), so sudo and the shown command stay the tool's.
`pk_sys_pid pid linux|bsd|win|any` and `pk_critical` (one `PK_CRITICAL`
list; Linux names are cut to 15 characters, so `systemd-journal` is listed
beside `systemd-journald`) feed the guards; `pk_typed` is the typed-pid
confirmation. **A pid is not an identity** — the table is as old as the last
scan and the system reuses pids — so no signal is sent on a bare pid:
`pk_keep_same pid name…` (→ `PK_OK` / `PK_GONE`; `/proc/<pid>/stat` comm,
`ps -o ucomm=`, one `tasklist` on Windows; a name cut short matches as a
prefix) runs right before the first signal (ports `kill_body`, proc
`pr_send` and `pr_fresh` for the background pause and renice), and
`pk_escalate` takes `pk_stamp` (start time from `/proc`, `ps -o lstart=`,
the image name on Windows) before the KILL question and drops every pid
whose stamp changed while it waited. Keep both when adding a new action
that signals. The tool
sets `PK_WIN_FN` (proc: `pr_wbk`, its backend; ports: `pt_on_win`) and
defines `wcmd`, which the Windows argv starts with. The TUI refuses to
start without `lib/procs.sh`; `--list` does not use it. The long-value
detail row is the sheet layer's `det_long` (`lib/tui.sh`).

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. Pid, address, clients and service.

Verified (2027-01-02) for baseline, schedule, traffic, deny and capture: unit
tests of the parsers and of `base_eval` on bash 5 and bash 3.2; live in `debian:12`
(baseline, new / wider / gone, each action once done, refused, with `--dry-run`
and `--read-only`; messages against a local webhook: once per change, tried again
after a 500, back to normal; a run by the real cron daemon; the deny as a ufw rule
through the firewall tool; a 0600 capture); the `ss`, `netstat` and `lsof`
collectors there; Windows 11: `baseline`, `--check`, `--list --json`. Frames:
16,492, 0 failures. Not verified: macOS (`nettop` is parsed from its documented
output only), a Task Scheduler run.
