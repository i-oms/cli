# Services Manager — Work Plan

For the `services` tool (`tools/services/`), drawing number `SVC-006`.
Workflow per [../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in
the root [PLAN.md](../../PLAN.md) Task 1. The tool's contract (backends,
row model, actions, guards) is AGENTS.md §5f; keys are in DESIGN.md §6.

**Files** (all in this folder)

| File            | Role                                                  |
| --------------- | ----------------------------------------------------- |
| `run.sh`        | The TUI (`./cli.sh services`), `--list`, `--help`     |
| `tool.conf`     | Module metadata: name, description, entry             |
| `settings.conf` | UI preferences (created on first change, git-ignored) |
| `PLAN.md`       | This file                                             |

---

## Status at a glance

| #   | Task | Status |
| --- | ---- | ------ |

## Task 1 — complete every operation on every backend — DONE

Goal: every backend the tool detects can at least start, stop, restart,
enable/disable at boot, edit and remove what it owns; Windows gains a
guarded delete and a config edit; SysV stops being read-only. No new
dependencies, bash 3.2 safe, `--list` still works from a lone folder.

Scope: `tools/services/run.sh`, `tools/services/PLAN.md`, `AGENTS.md` §5f,
`README.md` services section, `CHANGELOG.md` Unreleased, `.gitignore` for
the Windows service backup folder. No git commands.

All steps complete: SysV ownership/boot (`sv_scan`, `sv_boot_state`,
`sv_boot_argv`), `svc_cmd` for sysv, `writes_ok` for sysv/openrc, full SysV
lifecycle (new/edit/remove/start/stop/restart/reload/status/logs/deps/verify),
Windows guarded delete (`win_backup` + `win_stop_wait` + `sc delete`),
`win_edit` config form, `win_verify`, detail keys/footer/help, AGENTS/README/
CHANGELOG/`.gitignore`.

### Verification results (2026-12-05, Windows 11 Git Bash bash 5.3)

- `bash -n tools/services/run.sh` — OK
- `./check-theme.sh` — OK (174 shared functions, 19 entry scripts)
- `./cli.sh services --help` — 16 lines, exit 0
- `./cli.sh services --list` — exit 0, 283 Windows services (1 failed: MapsBroker exit 50)
- bash 4+ constructs / CRLF greps — clean
- `--list` from a lone copy of `tools/services/` — exit 0
- Fixture SysV harness (`SERVICES_BACKEND=sysv`, scratch `SERVICES_INITD`):
  - `sv_scan` lists scripts, marks tool-owned (vend=0) vs vendor (vend=1)
  - `sv_boot_state` / `sv_boot_argv` (update-rc.d → chkconfig → rcN.d symlink fallback)
  - `sysv_text` generates an LSB-tagged init script, `sh -n` clean
  - `svc_cmd`: start/stop/restart/reload/status → `as_root service …`;
    enable/disable → `as_root sh -c '…rcN.d symlink…'`; mask/unknown refused
  - `do_new`: creates owned script (chmod 755), enables boot, starts it, `✔ created`
  - `do_edit`: edits owned script, `sh -n` check, warns on vendor scripts
  - `do_verify`: `sh -n` + executable check
  - `do_remove` (owned): stop → disable boot → `rm` script → `rm` rcN.d links, `✔ removed`
  - `do_remove` (vendor): refused with toast
  - `do_view` / `do_logs` / `do_deps` — exit 0
- Live systemd 43/43, OpenRC 19/19 (listed in AGENTS.md §5f). Windows scan:
  306 services, start types incl. delayed, image paths, one failed, ~5 s
  background scan. Event driving on the Windows fixture: 13/13. Frames:
  11,520 across widths/heights/color-depths/sheets/states, 0 failures.

## Next step

No outstanding work for the services tool. One live run in a real terminal
(cannot be done headlessly) remains desirable: Windows Terminal / mintty in
an **elevated** Git Bash (start/stop/start type of a harmless service such
as `Fax` or `wisvc`, events pager), a Linux host with systemd and sudo, and
macOS `/bin/bash` 3.2 with launchd. Check mouse, resize between full and
compact.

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
- Restart of a `CRITICAL` unit is guarded like stop/mask/disable
  (2026-12-19): `needs_guard` no longer exempts `restart`, so the core-service
  warning runs first and an sshd restart runs `sshd -t` when sshd is found.
  Verified by the sourced `needs_guard` matrix, `bash check.sh --quick
  --no-frames` (frames skipped: no render change). Live TTY check still open
  (Next step).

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

## Known limitations

- launchd verified with a stub `launchctl` and by reading only; the system
  domain is listed from `launchctl print system` (no root needed to list,
  root needed to change).
- Windows changes need an elevated Git Bash; `i` uses `sc create`, which
  only works for real service binaries (plain programs fail with 1053 —
  the form says so). Windows services are never deleted by the tool.
- systemd `S` (user scope) needs a user manager (a login session or
  lingering); without one the sheet shows a note.
- SysV `service` is read-write for tool-owned scripts (start/stop/restart/
  reload/status, enable/disable at boot, edit, create, remove); vendor
  scripts can only be disabled at boot or edited with a warning. OpenRC logs:
  the service's own log file or
  `/var/log/messages` lines that mention it (no journal).
- Timers in containers show no next run (no monotonic base); real hosts
  report `NextElapseUSecRealtime`.
- Not verified: sudo password prompts, a real TTY (mouse, alt screen,
  `less`, editors), macOS `/bin/bash` 3.2 itself.
