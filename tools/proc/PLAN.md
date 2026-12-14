# Process Manager — Work Plan

For the `proc` tool (`tools/proc/`), drawing number `PRC-012`. Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in the root
[PLAN.md](../../PLAN.md) Task 1. The tool's contract (data path, guards,
keys) is AGENTS.md §5l once `HANDOFF.md` is merged.

**Files** (all in this folder)

| File            | Role                                                                          |
| --------------- | ----------------------------------------------------------------------------- |
| `run.sh`        | The TUI (`./cli.sh proc`), `--list`, `--help`                                 |
| `tool.conf`     | name=Processes, desc=Processes, CPU and memory, trees, signals and priorities |
| `settings.conf` | UI preferences (created on first change, git-ignored)                         |
| `PLAN.md`       | This file                                                                     |

---

## Status at a glance

| #   | Task                 | Status |
| --- | -------------------- | ------ |
| —   | No outstanding tasks | —      |

## Decisions (2026-12-03)

- **CPU % like top, not ps.** Linux and Windows CPU is the CPU-time delta
  between two scans (per core; can pass 100 %), kept in a per-run snapshot
  file (`${TMPDIR:-/tmp}/cli-toolbox-proc.<pid>/prev`, removed on exit). A
  pid seen for the first time shows its lifetime average, so the first scan
  is followed by a quick one after 1 s. macOS uses `ps %cpu` (already a
  decaying average).
- **The parent never sorts.** Stage 2 emits fixed-width keys for every
  order (top: cpu, memory, pid, name, cpu time; apps: cpu, memory, name,
  count) and one `LC_ALL=C sort` in the job orders them; `S` only switches
  which order string `build_list` walks.
- **Windows = one PowerShell call** (`Win32_Process` is the only built-in
  source of parent pids and CPU times). It costs about a second of CPU, so
  the default refresh there is 10 s. Without PowerShell, `winlite` reads
  `tasklist` (no parent, no CPU).
- **Guards from the table, not from names alone.** The toolbox's own tree
  (`$$` / `/proc/$$/winpid` and its children) is refused; its ancestors
  (shell, terminal, SSH session) and the `CRITICAL` names need the pid typed
  back (the count for several). Live-test processes are therefore detached
  (reparented to init): children of the harness count as "this toolbox".
- **Sparkline** (DESIGN.md §5, `spark_to` in `lib/tui.sh`, added by the
  coordinator before this build) for per-process, per-app and system CPU
  and memory history, 30 samples.
- **Tree loops.** Windows reuses pids, so a stale parent link can form a
  cycle no root reaches: the walk keeps a visited set and leftover rows
  become roots.
- Keys follow DESIGN.md §6: `S` sorts because `s` is settings; `m` (mine)
  because `u` is uninstall; `x` any signal; `N` nice.

## Next step

One live run in a real terminal (cannot be done headlessly): Windows
Terminal and mintty (PowerShell scan time, the `taskkill` flows, the
priority class), a Linux host with systemd (unit names in the detail,
`sudo kill` on a root process, the session-ancestor guard over SSH) and
macOS `/bin/bash` 3.2 (BSD `ps`, `sysctl`, `vm_stat`, renice). Check mouse
and tab clicks, `Space` marks and a bulk `K` answered `n`, folding on the
tree, `f`, the sparkline glyphs in the terminal font, `less` from `v`, and
resize between full and compact.

---

## How to verify (repeatable)

1. Fast checks and the portability audit from AGENTS.md §6, plus
   `./cli.sh proc --help` (16 lines) and `./cli.sh proc --list` (also from
   a lone copy of the folder: works, without ports).
2. Frame sweep: source `run.sh`, override `pr_raw_linux` (or `pr_raw_win`,
   `pr_raw_bsd`) to print a fixture, run `scan_apply < <(scan_job quick)` a
   few times (histories), set `TUI_TITLE`/`TUI_DWG`/`COLOR_MODE`, then per
   state × sheet × size `pr_follow_set; pr_tree; build_list; render`, and
   replay the escape stream. States: plain, help, settings, search,
   no-results, toast, busy, last row, marks, folded tree, follow, mine,
   plus the pending / no-table screens. Give each parallel sweep its own
   `STATE_DIR`.
3. Event driving: stub `render`, `term_open`, `term_close` (toast only),
   `page`, `run_shown` and `bg_start` (record), then `handle_ev` keys and
   check sheets, sorts, filters, marks, folds, follow, guards and the
   recorded commands (sudo prefix via `cmd_label`).
4. Live, Linux: a throwaway container (`--init --cap-add SYS_NICE`, the
   repo mounted read-only; alpine + `bash`, debian + `procps sudo`), test
   processes detached with `( cmd & echo $! >file )`, answers fed on
   `< <(printf …)`; a second suite as a non-root user with NOPASSWD sudo.
5. Live, Windows: start `ping` and `cmd /c ping` with `cmd /c start /b`
   (detached), then `K`, `T`, `N` on those only.

**Latest results (2026-12-03, Windows 11 Git Bash, bash 5.3; the host was
heavily loaded by parallel builds — one PowerShell scan took ~40 s,
normally a few seconds):** `bash -n`, `check-theme` ok, portability and
CRLF greps clean; `--help` 16 lines; `--list` rc 0 on Windows, in alpine and
debian, and from a lone copy. Frames: 4,644 synthetic Linux frames (widths
40, 52, 63, 64, 80, 100, 120, 200 × heights 8/16/24/40 × 4 sheets ×
truecolor/256/16 × 12 states, plus pending / no-table): 0 failures (after
fixing a legend overflow at 64 columns); 588 frames on a captured Windows
process table (441 processes) and 588 on the macOS fixture (widths 40, 64,
120 × heights 8/24 × 16 colors and truecolor × 12 states): 0 failures. Events 37/37. Live: alpine
(busybox) 36/36, debian 37/37 as root, non-root + sudo 5/5, Windows 10/10
(only processes the test started; none left running). macOS: `PR_AWK_BSD`
on a recorded-format fixture (cores, memory, swap, load, uptime, states,
`ucomm` with spaces) — it found a greedy `kern.boottime` match, fixed.

**Task 2 — shared helpers (2026-12-03, root PLAN.md Task 2, group B).**
Moved out of this tool: the process-ending helpers to `lib/procs.sh`
(shared with the ports tool: `pk_alive_many`, `pk_wait_gone`, `pk_signal_argv`,
`pk_sys_pid`, `pk_critical` with one `PK_CRITICAL` list, `pk_typed`, and
the TERM → 3 s → offer KILL → 3 s escalation `pk_escalate`; the tool sets
`PK_WIN_FN=pr_wbk` and keeps its own guard order, messages, sudo choice and
toasts); the detail rows `pr_long`, `pr_spark_row`, `pr_meter_row` became `det_long`, `det_spark_row`, `det_meter_row` in `lib/tui.sh`. Verified: `bash -n`, `check-theme`, portability/CRLF greps
clean; `--help` 16 lines; `--list` rc 0 (also from a lone copy, no ports column); frames before vs after
on a snapshot copy byte-identical — docker 597, nginx 7,788, proc 4,620,
ports 10,424 (`lib/tui.sh` changed); live: ports 48/48 (alpine, as a sudo
user), proc 36/36 alpine and 36/36 debian+procps as root (containers need
`--cap-add SYS_NICE` for the negative renice checks), Windows proc 10/10 and
ports 13/13 (only processes the tests started). Intended differences: the
"Still running after 3 s" line now lists the pids in both tools; on Windows a
refused graceful `taskkill` skips the 3 s wait in proc too (ports already
did); ports' typed-pid list grew to the shared `PK_CRITICAL` (adds e.g.
`explorer.exe`, `dbus-daemon`, `kernel_task`), proc's gained
`com.docker.backend.exe`.

## Known limitations

- Windows: CPU needs PowerShell (one `Win32_Process` query per refresh,
  about a second of CPU); STOP/CONT and Unix signals do not exist there
  (`x` offers close and force only); the user column is your name, `SYSTEM`
  or `session N` (a per-process owner lookup is too slow).
- Other users' processes need sudo to signal or renice; a container
  without `CAP_SYS_NICE` refuses negative nice even for root (shown).
- macOS: verified only on a recorded-format fixture; `ucomm` is truncated
  by the system (16 characters), the full command is in the detail.
- Ports per process need `lib/ports.sh` and, for other users' sockets,
  root; the lone-copy `--list` has no ports.
- Kernel threads (Linux) and the idle process (Windows) are hidden until
  `p`; follow (`f`) ends with a toast when the followed process exits.
