# AGENTS.md: the `proc` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5l). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5l. The `proc` tool

Entry: `tools/proc/run.sh` (`./cli.sh proc`, or directly). Drawing number
`PRC-012`. Flags: `--list`/`-l` (system summary, top 25 by CPU, top 10 apps
by memory; two samples 1 s apart so CPU is current; exit 1 when no process
table can be read), `--list --json`, `--check [rules] [NAME…]`
(`lib/check.sh`; names `files`, `oom`, `pressure` and `kind:process` per rule;
`rules` = the rules only), `--help`/`-h` (the header block). No TTY → `--list`.
Env: `PROC_BACKEND` (`linux`, `bsd`, `win`, `winlite`) forces a backend,
`PROC_REFRESH` (`0`, `2`, `5`, `10`; default 5, 10 on Windows), `PROC_RULES`
(another rules file), `PROC_OOM_HOURS` (24), `PROC_CGROUP` (tests: another
cgroup root).

**Sheets** (`1`–`7`): top, tree, apps, system, groups, crashes, rules. Marks
(`Space`, `a`, `Esc`) on top, apps and the dumps; on the tree `Space` folds and
`a` unfolds all.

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

**What a scan reads beyond that.** `scan_job MODE FLAGS`, flags from
`pr_flags`, so the expensive parts run only for the view that needs them:

- `x` (full scans, or every scan while the list is sorted by I/O, swap or
  files): swap, open files and their limit, I/O rates and CPUs, as
  `X|pid|…` → `_XT_<pid>`, `_XF_<pid>` (% of the limit, from 80). Other
  users' I/O and files are unknown without root, and shown as such.
- `g` (groups sheet only): memory, limit, peak, kills, CPU, quota and tasks per
  cgroup, v1 and v2, `G|…`. `s`: the schedule's state, `w|…`.
- `r`: the kernel log through `sudo -n`, once the user asked for it.
- The kernel log (journal, else `dmesg`) is parsed again only when `oom_kill` in
  `/proc/vmstat` moved (cache `$STATE_DIR/oom`). `PR_AWK_OOM` reads the
  cgroup v1, v2 and machine-wide forms. Pressure (`Z|…`) comes with every scan.

Cost with 355 processes (debian:12 container, 15 rounds, two runs, before →
after): `scan_job quick` 27/44 → 29/48 ms, `full` 40/41 → 48/45 ms, with `x`
67/73 ms, with `x` and `g` 73/73 ms; `scan_apply full` 47/61 → 59/54 ms, with
`x` 76/63 ms.

**Rules.** `watch.conf` (git-ignored), one `kind|process|limit|minutes` per line:
`run` (at least N), `cpu` (%), `mem` (MB); `~text` matches the command line, all
matches count together. Written through the gate with a checksum test; a
file with unreadable lines is not rewritten. `watch.state` holds since when a
limit is passed; only `--check` writes it, and a gap between checks starts the
count anew. `t` schedules `--check rules --quiet --notify CHANNEL` through
`lib/sched.sh` (tag `cli-toolbox-proc-watch`).

**Crashes.** Dumps come from the systemd, apport, abrt, Windows and macOS places
and from `core_pattern` when that names one folder. Deleting skips a file that changed
since the scan. A dump is never opened, only `file` / `coredumpctl info`.

**Inspecting and tuning.** `C` `taskset -a`, `I` `ionice` on every thread, `H`
threads on demand. `D` attaches for 1–60 s after a warning: `strace -c -f`
(counts only) or a gdb backtrace without values; nothing is saved, and anything
`pr_guard` refuses or wants typed is never attached to. `K` on a zombie names
the parent, offers CHLD, then ending the parent through the guarded path.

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

Verified (2027-01-02), in containers on processes the test started: debian:12
as root 36/36 (`C`, `I`, `D` with strace and gdb, `H`, zombies, dumps, groups;
done, refused, dry-run, read-only; pid 1 and an `sshd` never attached to),
rules and schedule 28/28 (a real crontab and a `command` channel), a user with
sudo 10/10; alpine with a real memory kill found in `dmesg`; bash 3.2 for
`--list`, `--json`, `--check`, a lone copy; 231 keys on all sheets without an
error line; recorded kernel logs and a made-up cgroup v1 tree; Windows `--list`,
`--json`, `--check` and the `C` command as a dry run. Frames 1,386, 0
failures. Not verified: the journal as source on a live host, the kernel log
through sudo, Windows CPU affinity for real, the Task Scheduler entry, the new
parts on a Mac.

Limits: no history of kills beyond what the kernel log keeps; `D` is Linux only
(`dtruss` could not be tested); files against a limit, pressure, cgroups and
kills are Linux only; a dump in the folder of its program is not searched for.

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
