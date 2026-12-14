# Health — Work Plan

For the `health` tool inside this toolbox (`tools/health/`). Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1: add a task here before
touching the tool, mark steps as they land, and clear finished tasks
(invariant 13). The text for the root docs (AGENTS.md section, README,
CHANGELOG, `.gitignore`, directory map, §6 lines) waits in
[AGENTS.md §5t](../../AGENTS.md); the frame comes from
the sheet layer in `lib/tui.sh` (DESIGN.md §5 "Sheet tools").

**Files** (all in this folder)

| File            | Role                                                                              |
| --------------- | --------------------------------------------------------------------------------- |
| `run.sh`        | The TUI (`./cli.sh health`), `--list`, `--check`, `--report`, `--trust`, `--help` |
| `tool.conf`     | Module metadata: name, description, entry                                         |
| `checks.conf`   | Settings, thresholds, overrides, mutes; created on first change, git-ignored      |
| `custom.conf`   | Your own checks and the notify hook; created on first save, git-ignored           |
| `state/`        | `history`, `last`, `custom.trust`, `sched-check.sh`; git-ignored                  |
| `settings.conf` | UI preferences (created on first change, git-ignored)                             |
| `PLAN.md`       | This file                                                                         |

---

## Status at a glance

| #   | Task                                                                                                                             | Status                      |
| --- | -------------------------------------------------------------------------------------------------------------------------------- | --------------------------- |
| 1   | Live run in a real terminal on each OS (mouse, `Enter` into an owner tool and back, the editor, a real crontab / Task Scheduler) | blocked — needs those hosts |

## Decisions

- **One collector, lib-free.** Everything above the "The TUI" banner in
  `run.sh` needs no library: `hl_collect` starts every probe at once
  (`hl_cap NAME cmd…` → a temp file + `.rc`), and pure-bash parsers print
  `M|id|instance|value|text|note|floor` lines as each capture lands (see the
  streaming decision below). The TUI runs it through
  `bg_start`; `--list` / `--check` call it in the foreground. So the scheduler
  and a lone copy of the folder use the same code as the UI.
- **Evaluation is separate from collection** (`hl_eval`, fork-free): a
  threshold, override or mute edit re-evaluates the stored values at once,
  with no rescan. `floor` lets a parser force a state (`w`, `c`, `u` unknown,
  `n` not applicable) when a number alone cannot say it.
- **Determinate scan progress.** The TUI's footer shows finished probes /
  probes started (`BUSY_PCT`, DESIGN.md §5): the collector child rewrites a
  small prog file (capture prefix + count, `hl_prog_add`, one builtin per
  probe) and the busy tick counts the `.rc` files beside the captures
  (`hl_prog_update`, builtins only). Monotonic within a scan, capped at 99
  until the job finishes; skipped under fixtures and on the foreground
  `--list` / `--check` paths, where the prog file is never written.
- **Scan results stream in (the stuck-at-99% fix).** Measured on this host:
  the busy tick is cheap (~1.7 ms/tick idle: prog-file read 0.31 ms, `.rc`
  glob count 1.4 ms) and 7 of 8 Windows probes finish within ~1.3 s, but
  `hl_collect` used to `wait` for **every** probe before printing anything,
  so one slow `win_ps` (15–40 s on a busy host) made the whole scan look
  frozen at 99%. Now `hl_out` waits only for its own capture's pid
  (`hl_cap_pid`/`hl_cap_wait`, recorded in `hl_cap` and in every custom
  branch; the one remaining global `wait` runs after all parsers, only so
  unread probes finish before the capture folder is deleted), the Windows
  fast parsers run before `hl_p_windows`, and the TUI applies complete
  collector lines as they appear: `hl_scan_progress` keeps an fd 9 reader
  on `$BG_OUT.part` (the disk tool's `progress()` pattern — persistent
  position, half-written last line carried in `HL_SCAN_PART`), feeds lines
  through `hl_apply_line` (split out of `hl_apply`), and re-evaluates for
  display only. History is still written once, from the final result in
  `job_collect` (`tui_record`). Verified 2026-12-12 on this host: collector
  output now starts with the fast checks (`timesync`, `firewall`, `tasks`)
  while `win_ps` is still running; feed unit test (partial line held, then
  applied; drain on finish); `--list` and `--check --quiet` unchanged
  (5 warnings, rc 1).
- **Fixtures.** `HEALTH_OS` + `HEALTH_FIXTURES=DIR` replay captured output:
  `hl_cap` becomes a no-op, `hl_out NAME` reads `DIR/NAME` (+ `NAME.rc`),
  `hl_path NAME` maps `/proc`, `/etc` files to `DIR/NAME`, `hl_have` asks
  whether the capture exists. `HEALTH_NOW` pins the clock, `HEALTH_EUID` the
  user id, `HEALTH_BACKUP_STATE` the backup tool's state folder.
- **Never run what the tool did not write.** `custom.conf` is trusted by
  `cksum` (`state/custom.trust`); the tool's own saves refresh it, any other
  change turns every custom check and the notify hook off until `T` /
  `--trust` shows the commands and gets a yes. `--trust` needs a terminal.
- **Offline by default.** `dns`, `outbound`, custom `http`/`tcp`/`tls` and
  the macOS `sntp` offset only run after `N` (a confirmation that lists what
  will be contacted). The quiet auto-refresh never runs them.
- **Read-mostly.** The tool writes its own files and its own cron line /
  task, nothing else. `Enter` on a finding opens the owning tool as a hosted
  child (`TOOLBOX_HOST=1 bash cli.sh <tool>`, the dispatcher's hand-off);
  the tool never calls another tool's `run.sh` to change anything, and the
  backup check only reads `tools/backup/state/*.last`.
- **Scheduling through `lib/sched.sh`** (`sc_cron_put`, `sc_win_put`,
  `sc_win_tr`, `sc_remove`), tag `cli-toolbox-health-check`
  (`HEALTH_TAG` overrides it for tests). Intervals: 1-59 minutes, or 1, 2,
  3, 4, 6, 8, 12, 24 hours (even steps in cron and `schtasks`). Without the
  library the sheet explains; `--check` still works from cron by hand.
- **Names.** Every lib-free function is `hl_*`; result globals avoid the
  libraries' names (`THW`/`THC`, not `TW`/`TC`: `TC` is the theme's
  truecolor flag; `CRT_*`, not `CE_*`).
- **Detail-pane graphics are shared, not tool-local.** The findings use the
  Meter (`%`) or the new Threshold ruler (`n` / `d` / `h`); the catalog shows
  the ruler with the live value when the check has one instance; custom
  checks show their pass/fail history sparkline (no numeric scale); history
  events show the ruler against today's limits, labelled; the schedule shows
  an elapsed-vs-interval Meter. `ruler_to` / `det_ruler_row` live in
  `lib/tui.sh` (DESIGN.md §5: dim `─` baseline, amber/coral `┼` ticks,
  state-colored `●` value, number always beside it), fork-free, and the
  non-interactive output stays text-only.

## Verification (latest results in AGENTS.md §5t)

```sh
bash -n tools/health/run.sh
./check-theme.sh
./cli.sh health --help
./cli.sh health --list            # read-only; about a minute on Windows
./cli.sh health --check; echo $?  # 0 ok, 1 warning, 2 critical; records state/
./cli.sh health --report --md
```

The scratch harness (fixtures for systemd / OpenRC / macOS / Windows, the
container scenario suite, the event suite and the frame sweep) is described
in AGENTS.md §5t "Verified"; it is not kept in the repository.

## Known limitations

- Not verified: macOS on a real Mac (fixtures in the recorded formats only),
  `/bin/bash` 3.2 (by reading), a real TTY (mouse, the hand-off to another
  tool and back, `E` in an editor), a host with a running systemd (fixtures
  only: failed units, timers, `timedatectl`), a real certbot / acme.sh tree
  (self-made `live/` certificates only).
- Windows: one PowerShell start reads memory, disks, services, accounts and
  the reboot flags; it takes 15-40 s on a busy host, so a scan takes about a
  minute and the per-probe timeout defaults to 60 s there. Without
  `powershell.exe` those checks are `unknown`. CPU load is "busy now", not a
  load average. `schtasks` and `w32tm` output is parsed in English.
- "Failed logins" counts the matching lines in the last 5,000 lines of the
  auth log (or sshd's journal of the last hour); with a log file it is a
  volume, not a rate.
- Pending updates read the package manager's cached lists only (no
  `apt update`, no network), so they are as fresh as the last refresh.
- `tmpfs`, overlay, squashfs, network pseudo-mounts and macOS system
  volumes are left out of the disk checks on purpose.
- A minute interval that does not divide 60 (`*/7`) is uneven across the
  hour boundary in cron.

## Next step

One live run in a real terminal on each OS
(Windows Terminal / mintty, a Linux host with systemd, macOS with
`/bin/bash` 3.2): mouse, `Enter` on a finding opening its tool and `q` coming
back, `m` / `e` / `i` prompts, `E` with an editor, `T` after a hand edit of
`custom.conf`, `t` on SCHEDULE with a real crontab and with Task Scheduler,
and the auto-refresh while idle.
