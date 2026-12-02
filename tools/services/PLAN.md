# Services Manager — Work Plan

For the `services` tool (`tools/services/`), drawing number `SVC-006`.
Workflow per [../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in
the root [PLAN.md](../../PLAN.md) Task 1. The tool's contract (backends,
row model, actions, guards) is AGENTS.md §5f; keys are in DESIGN.md §6.

**Files** (all in this folder)

| File | Role |
| --- | --- |
| `run.sh` | The TUI (`./cli.sh services`), `--list`, `--help` |
| `tool.conf` | Module metadata: name, description, entry |
| `settings.conf` | UI preferences (created on first change, git-ignored) |
| `PLAN.md` | This file |

---

## Status at a glance

| # | Task | Status |
| --- | --- | --- |
| — | No outstanding tasks | — |

## Next step

One live run in a real terminal (cannot be done headlessly): Windows
Terminal / mintty in an **elevated** Git Bash (start/stop/start type of a
harmless service such as `Fax` or `wisvc`, events pager), a Linux host with
systemd and sudo (a password prompt on `t`, `L` follow then Ctrl-C back,
`e` override in a real editor, `S` user scope with a login session, the
boot sheet's critical chain), and macOS `/bin/bash` 3.2 with launchd (user
agents list, `t`, `b`, `e` own plist + reload, `i` new agent, `L` log
stream). Check mouse, resize between full and compact.

## Decisions (as built)

- Keys differ from the first draft: reset-failed is `c` (the shared "clear"
  key) instead of `X`, and the scope switch is `S` because `u` is the
  shared "uninstall" key (DESIGN.md §6). Enter opens a status screen with
  an actions menu (s/x/r/l/b/g/v) rather than a bare start/stop.
- FAILED shows journal lines captured by the scan (≤ 10 units × 6 lines)
  instead of a per-selection background fetch: the render path stays
  fork-free and the lines are there the moment the sheet opens.
- After a change the whole scan reruns (one `systemctl show` for all
  units, ~1 s) instead of a per-unit fast path; simpler and consistent.
- Windows registry values are looked up through one variable per service
  (`${!var}`), not regex over the whole `reg query` text: the scan went
  from ~10 s to ~5 s (the rest is the Windows commands themselves).
- `edit_file` moved from nginx into `lib/tui.sh` (second user).

## How to verify (repeatable)

1. Fast checks + portability audit (AGENTS.md §6), `./cli.sh services
   --help` (16 lines), `--list` (also from a lone copy of the folder).
2. Fixtures: `scan_job` output captured per backend (systemd in a
   container, OpenRC in alpine, Windows on this host, launchd and sysv
   with stub `launchctl`/`sw_vers`/`service` scripts on `PATH`, user scope
   with and without a user manager). Render harness: source `run.sh`, set
   `SETTINGS_FILE`, `TUI_TITLE`, `TUI_DWG`, `COLOR_MODE`, `detect_colors`,
   `make_blanks`, `scan_apply < fixture`, `LOADED=1`, per sheet
   `build_list` + `render`; replay with the frame checker.
3. Live systemd: `docker run -d --privileged --cgroupns=host -v
   /sys/fs/cgroup:/sys/fs/cgroup:rw -v <repo>:/toolbox:ro
   jrei/systemd-debian:12`; source `run.sh` with `init_term`/`restore_term`
   stubbed, `on_return` = synchronous rescan, `quick` run synchronously,
   `page` writing to a file, answers on stdin. Run the script under
   `script -qec` because `systemctl edit` needs a tty.
4. Live OpenRC: `docker run -d --init alpine sleep 3600` (`--init` reaps
   supervise-daemon's children; without it `rc-service stop` hangs on a
   zombie), `apk add bash openrc busybox-openrc`, `mkdir -p /run/openrc;
   touch /run/openrc/softlevel; openrc default`.
5. Windows: read-only only (`--list`, event driving with `ADMIN=0`); never
   change a service on the dev host.

**Latest results (2026-12-02, Windows 11 Git Bash bash 5.3 for frames and
the Windows scan; systemd 252 and OpenRC 0.63.2 in containers):** syntax,
`check-theme` (93 shared functions, 7 entries), portability and CRLF greps
clean; `--help` 16 lines; `--list` rc 0 here and from a lone copy.
Frames: 11,520 (systemd fixture: widths 40, 52, 63, 64, 72, 80, 100, 106,
120, 160, 200 × heights 8/16/24/40 × 4 sheets × truecolor/256/16 ×
plain/help/settings/search/no-results/toast/busy/last/mid; windows,
openrc, launchd user + system, sysv, systemd user with rows and without a
user manager: 6 widths × 4 heights × 4 sheets × 256/16 × 5 states; plus
pending and none), 0 failures. Live systemd 43/43, OpenRC 19/19 (listed in
AGENTS.md §5f). Windows scan: 306 services, start types incl. delayed,
image paths, one failed (`MapsBroker`, exit 50), ~5 s in the background.
Event driving on the Windows fixture: 13/13 (changes refused without
elevation, `d` never deletes a Windows service, `S`/`M`/`E` refused with
the reason, an elevated `t` goes to the background job, sheet keys,
search, `q` quits).

## Known limitations

- launchd verified with a stub `launchctl` and by reading only; the system
  domain is listed from `launchctl print system` (no root needed to list,
  root needed to change).
- Windows changes need an elevated Git Bash; `i` uses `sc create`, which
  only works for real service binaries (plain programs fail with 1053 —
  the form says so). Windows services are never deleted by the tool.
- systemd `S` (user scope) needs a user manager (a login session or
  lingering); without one the sheet shows a note.
- SysV `service` is read-only. OpenRC logs: the service's own log file or
  `/var/log/messages` lines that mention it (no journal).
- Timers in containers show no next run (no monotonic base); real hosts
  report `NextElapseUSecRealtime`.
- Not verified: sudo password prompts, a real TTY (mouse, alt screen,
  `less`, editors), macOS `/bin/bash` 3.2 itself.
