# Metrics Manager — Work Plan

For the `metrics` tool (`tools/metrics/`), drawing number `MET-037`. Workflow
per [../../AGENTS.md](../../AGENTS.md) invariant 1; the task is N12 in the root
[PLAN.md](../../PLAN.md).

**Files** (all in this folder)

| File        | Role                                                                  |
| ----------- | --------------------------------------------------------------------- |
| `run.sh`    | The TUI (`./cli.sh metrics`), `--sample`, `--list`, `--check`, `--help` |
| `tool.conf` | Module metadata, `group=system`                                       |
| `frames.sh` | Frame fixtures for `check-frames.sh`                                  |
| `AGENTS.md` | The tool's contract                                                   |
| `PLAN.md`   | This file                                                             |

---

## Status at a glance

| #   | Task                      | Status |
| --- | ------------------------- | ------ |
| N12 | Build the `metrics` tool  | active |

Steps: the seven steps for every new tool in the root `PLAN.md` (section R10).

1. [ ] This file
2. [ ] `tool.conf`, `run.sh` skeleton
3. [ ] Parsers, tested on recorded output
4. [ ] Scan, lists, detail panes, frames
5. [ ] Read-only actions, then changes with their guards
6. [ ] Live tests, event driving, full frame sweep
7. [ ] Wire in: docs, health's trend and forecast, proc's stored top-N

---

## Design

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
