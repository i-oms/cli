# Process Manager — Work Plan

For the `proc` tool (`tools/proc/`), drawing number `PRC-012`. Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in the root
[PLAN.md](../../PLAN.md) Task 1.

**Files:** `run.sh`, `tool.conf` (name=Processes, desc=Processes, CPU and
memory, trees, signals and priorities), `settings.conf`, `PLAN.md`.

---

## Status at a glance

| # | Task | Status |
| --- | --- | --- |
| 1 | Build the proc tool | queued |

## Goal

A portable `top`/task manager in the toolbox style: live CPU/memory,
process tree, per-user and per-app grouping, signals, priority, and "what
is this process" detail (command line, cwd, open ports, parent chain,
service/container owner).

## Data

| OS | Source |
| --- | --- |
| Linux | `ps -eo pid,ppid,user,pcpu,pmem,rss,etimes,stat,comm,args --no-headers` (+ `/proc/<pid>/{cwd,status,io}` for the detail) |
| macOS | `ps -axo pid,ppid,user,%cpu,%mem,rss,etime,state,comm,args` (BSD fields; `etime` parsed) |
| Windows | `tasklist /FO CSV /NH /V` (+ Git Bash `ps -W` for ppid where available); CPU% by sampling `typeperf`-free: two `wmic`-free snapshots of CPU time from `tasklist /V` 1 s apart |

Refresh on a timer (setting `refresh=2|5|off`) through the background job;
render reads arrays only.

## Sheets

| # | Sheet | Rows | Detail |
| --- | --- | --- | --- |
| 01 | TOP | all processes; `S` cycles the sort: cpu / mem / pid / name / time (`s` stays settings) | pid, ppid chain, user, cpu, mem (rss), uptime, state, full args, cwd, listening ports (via the ports helper), service/container |
| 02 | TREE | indented tree (ASCII `|-` only inside padded fields; box glyphs outside) with collapse/expand (`Space`) | same |
| 03 | APPS | grouped by command name: count, total CPU, total RSS | members |
| 04 | SYSTEM | load average / CPU count, memory + swap totals (`free -k`, `vm_stat`, `systeminfo`-free Windows via `wmic`-free `/proc/meminfo` in Git Bash), uptime, top consumers summary | |

## Keys

`K` kill (TERM; second `K` within the toast window → KILL; Windows
`taskkill` then `/F`), `x` signal menu (HUP, INT, TERM, KILL, STOP, CONT,
USR1, USR2), `t` pause/resume (STOP/CONT; Windows: not available toast),
`N` renice (+/- with root for negative; Windows `wmic`-free: not available),
`T` kill tree, `f` follow children of the selection, `v` details in a pager
(`/proc/<pid>/status`, `lsof -p`), `/` filter, `u` only my processes, `r`.

## Advanced

- Guards: refuse pid 1, the toolbox's own pid tree, and the session's
  shell/sshd unless confirmed by typing the pid.
- Marks (`Space` in TOP/APPS, like docker) for bulk kill with one confirm.
- Per-process history sparkline of CPU over the last N refreshes (stored in
  arrays; drawn with ASCII-safe block glyphs outside padded fields — a
  DESIGN.md addition: "sparkline" component, mint/amber/coral by level).

## Steps

- [ ] 1. Parsers (Linux/macOS/Windows) → `P|` rows; timed refresh.
- [ ] 2. TOP + sort + marks + kill/signal/renice with guards.
- [ ] 3. TREE with collapse; APPS grouping; SYSTEM summary.
- [ ] 4. Sparkline component (DESIGN.md first, then lib if generic).
- [ ] 5. Verify + docs, clear task.

## How to verify

Fixture ps outputs from all three OSes; live in a container (spawn
`sleep` trees, signal/kill/renice them); Windows read-only + kill of a
`sleep` started by the test; frame sweep including the tree glyphs.

## Known limitations (expected)

Windows CPU% is approximate (sampled); renice/STOP not available there.

## Next step

Queued after `firewall`.
