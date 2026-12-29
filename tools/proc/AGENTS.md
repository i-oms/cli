# AGENTS.md: the `proc` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5l). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5l. The `proc` tool

Entry: `tools/proc/run.sh` (`./cli.sh proc`, or directly). Drawing number
`PRC-012`. Flags: `--list`/`-l` (system summary, top 25 by CPU, top 10 apps
by memory; two samples 1 s apart so CPU is current; exit 1 when no process
table can be read), `--help`/`-h` (header lines 5–20). No TTY → `--list`.
Env: `PROC_BACKEND` (`linux`, `bsd`, `win`, `winlite`) forces a backend,
`PROC_REFRESH` (`0`, `2`, `5`, `10`; default 5, 10 on Windows).

**Sheets** (`1`–`4`): top, tree, apps, system. Marks (`Space`, `a`, `Esc`)
on top and apps; on the tree `Space` folds and `a` unfolds all.

**Data path.** One background `scan_job` per refresh, in two awk stages and
one `sort`:

- _Stage 1 (per backend)_ prints raw `R|pid|ppid|user|cputime_cs|pct10|rss|
elapsed|state|nice|threads|kernel|name|args` records plus `Y|…` (cores,
  memory, swap, load, uptime, `/proc/stat` CPU counters) and `N|now` (a
  centisecond clock). Linux: `ps -ww -eo pid,user:32,args` (busybox: `ps -o
pid,user,args`) for user and args, everything else from one
  `cat /proc/[0-9]*/stat` (comm is everything between the first `(` and the
  last `)`); `CLK_TCK`/`PAGESIZE` cached in the state dir. macOS: `ps -axo
…,ucomm=` + `ps -axww -o pid=,args=`, `sysctl` and `vm_stat`; `%cpu` is
  used as is (`pct10 ≥ 0`). Windows: one `powershell.exe -Command -` with
  the script on stdin (`Win32_Process`: parent, kernel+user time, working
  set, session, threads, base priority, creation; `Win32_OperatingSystem`);
  the user is `$USERNAME` for the PowerShell's own session, `SYSTEM` for
  session 0. `winlite` (no PowerShell): `tasklist /FO CSV` only (no parent,
  no CPU).
- _Stage 2 (`PR_AWK_MAIN`)_ turns CPU time into CPU % against the previous
  snapshot (`$STATE_DIR/prev`: `pid cputime`, the clock and the
  `/proc/stat` totals; first sight of a pid = its lifetime average), groups
  apps by name and emits fixed-width sort keys `K|c|m|p|n|t|ac|am|an|ak`,
  so one `LC_ALL=C sort` orders every view; the parent never sorts. A last
  `awk` joins each order into one `K|key|i i i ` line.
- _Extras on a full scan_ (the first, `r`, and every 30 s): ports per pid
  via `lib/ports.sh` (`pt_collect`; skipped from a lone copy), Linux
  systemd unit / container id from one `grep -H '' /proc/[0-9]*/cgroup`
  (container names from `docker ps` with a 5 s watchdog), Windows services
  from `tasklist /SVC`.

`scan_apply TEXT` (the job's output as an argument, split with `IFS`, no
`read` per line) is fork-free: arrays `X_*` (per index), `A_*` (apps), the order
strings, `_PX_<pid>` (pid → index), `_PC_<pid>` (children, pid order),
`_H_<pid>`/`_HN_<pid>` sparkline history (30 samples; dead pids are
unset), and the tree (`T_ORD`/`T_PFX`/`T_NF`, recursive walk with a visited
set — Windows reuses pids, so a stale parent link can form a loop; leftover
rows become roots). The first scan is followed by a quick one after 1 s
(real CPU numbers); then `sheet_idle` rescans every `AUTO` seconds.

**Actions.** Every target list goes through `pr_guard`: refused — pid 0/1
(2 on Linux, 4 on Windows), kernel threads, this toolbox and its children
(from the table: `$$`, Windows: `/proc/$$/winpid`); typed pid (or count) —
ancestors of the toolbox (shell, terminal, SSH session) and the `CRITICAL`
names. `pr_send` groups pids into one `kill -s SIG` for the user's own and
one `sudo kill` for other users' (no sudo → printed, not sent); Windows
uses one `taskkill` (`/F`, `/T`). `K`: TERM, wait 3 s (`/proc` reads, no
fork; one `tasklist` per round on Windows), KILL the survivors only after a
second yes. `T`: the subtree children first. `t` is a background `quick`
action when nothing needs root or a typed pid. `N`: `renice V -p …`, the
absolute form that means the same on util-linux, busybox and BSD; lowering
it, or another user's process, goes through sudo. Windows `N` sets the
priority class through PowerShell (`Idle` … `High`, never `RealTime`).

Verified (2026-12-03): live in `alpine` (busybox, `--init --cap-add
SYS_NICE`) 36/36 and `debian:12-slim` + procps 37/37 as root (parser, CPU
delta of a busy loop, K with TERM, TERM ignored → KILL, signal menu
STOP/CONT, `t` quick pause/resume, renice up/down/out of range, tree kill,
follow, fold, marks bulk kill, apps kill, guards: pid 1, the toolbox, a
session ancestor needing the pid, a process named `sshd` needing the pid,
mine filter, sort cycle), a non-root user with NOPASSWD sudo 5/5 (own nice
without sudo, lowering via `sudo renice`, root's process via `sudo kill`);
Windows 11 Git Bash 10/10 on processes the test started (`taskkill` then
`/F`, `taskkill /T` tree, priority class, guard, `t` refused); macOS parser
on a recorded-format fixture; event driving 37/37; frames 5,820 (4,644
synthetic Linux + 588 on a captured Windows table + 588 on the macOS
fixture), 0 failures. Not verified: a real Mac, a real TTY (mouse, `less`,
the sparkline glyphs in a real font).

Ending a process goes through `lib/procs.sh`, shared with ports — see
§5g "Ending a process" (`pk_escalate`, guards, `PK_WIN_FN` = `pr_wbk`,
sender `pr_send_pids`). The TUI refuses to start without `lib/procs.sh`;
`--list` does not use it. The detail rows are the sheet layer's
`det_long`, `det_meter_row` and `det_spark_row` (`lib/tui.sh`,
DESIGN.md §5), plus `det_sub` sections (resources / process / tree), the
full child list (`det_list`, 40 max), CPU per process of an app and the
SYSTEM top-CPU / top-memory rows as `det_bars`, and the process states as a
`det_stack`. Memory has a meter per process but no per-process history
(it would double the per-sample work for every pid); system memory keeps
its sparkline.
**Jump** (`O`, `jump_to`, AGENTS.md §8 `host_tool`): docker for a process in a container (cgroup), sheets 1 and 2.

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. User, uptime and threads. `S` (`do_sort`)
clears the column sort; `SORT_KEEP=" 1 "` leaves the tree in tree order.

`w` asks for a time and shows `metrics --top` for it: the metrics tool keeps the
busiest programs of every sample. Without that tool the key says so.
