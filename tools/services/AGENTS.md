# AGENTS.md: the `services` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5f). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5f. The `services` tool

Entry: `tools/services/run.sh` (`./cli.sh services`, or directly). Drawing
number `SVC-006`. Flags: `--list`/`-l` (plain tables of services, failed,
timers and boot time; exit 1 when no service manager answers),
`--help`/`-h` (header lines 5–20). No TTY → `--list`. Env:
`SERVICES_BACKEND` (`systemd`, `openrc`, `launchd`, `windows`, `sysv`)
forces a backend, `SERVICES_SCOPE=user` starts in the user scope,
`RUNLEVEL` (default `default`) is where OpenRC `A`/`i` add a service,
`SERVICES_INITD` (default `/etc/init.d`, else `/etc/rc.d/init.d`) is the
SysV script folder.

**Actions without the TUI** (`cli_verb`, docs/dev/dispatcher.md): `start` /
`stop` / `restart` / `reload` / `enable` / `disable NAME`. A template and, on
Windows, `enable` / `disable` are refused.

**Sheets** (`1`–`4`): services, failed, timers, boot. One row model for
every backend (`V|` lines, 18 fields: unit, name, kind `svc`/`tpl`,
active, sub, boot, description, pid, memory KB, CPU ns, since, restarts,
unit path, drop-ins, restart policy, vendor 0/1, extra, result). Order:
failed, running, the rest. FAILED = `active=failed` or more than 3
restarts (`looping`), with up to 6 journal lines each (`G|`).

**Backends** (detected in `scan_job`: Windows → systemd when
`/run/systemd/system` exists → OpenRC → launchd → `service`):

- systemd: unit files + loaded units, then **one** `systemctl show -p …`
  for all of them (aliases deduplicated by `Id`, `not-found` dropped);
  templates (`foo@.service`) are one `tpl` row listing their instances;
  timers by one more `show`; boot from `systemd-analyze time`/`blame`
  (empty in containers). `S` switches to `systemctl --user` (no user
  manager → a note, no rows).
- OpenRC: `rc-service --list`, `rc-status -a -C` (state, supervise-daemon
  uptime and respawns), `rc-update show -v` (runlevels); vendor = the
  script is in Alpine's apk database (`/lib/apk/db/installed`). Overrides
  go to `/etc/conf.d/<name>`; `A` off is `rc-update -a del`; `c` is `zap`.
- launchd: `launchctl list` (user) or the `services` block of `launchctl
print system`, plists in the LaunchAgents/LaunchDaemons folders
  (unloaded ones too), `print-disabled`; interval plists are timers.
  `com.apple.*` and plists outside `$HOME` are vendor. Verified by reading
  and with a stub `launchctl` only.
- Windows: `sc.exe queryex` + three `reg query …\Services /s /v` calls
  (Start, DelayedAutostart, ImagePath) in parallel; the registry values are
  indexed as one variable per service read with `${!var}` (bash 3.2-safe
  O(1) lookups; regex over the 75 KB string took seconds). An automatic
  service stopped with an exit code other than 0/1077 is `failed`.
  Elevation = `net session` succeeds; without it every change is refused
  with the "Run as administrator" hint. `wcmd` turns off MSYS path
  conversion (`/s`, `/v`, `/q:` would become paths).
- SysV: status per name from `service --status-all` (`+`/`-`), `chkconfig
--list` for boot, else the `rcN.d` `S`/`K` symlinks (`-L` too, so a
  broken link still reads as enabled); one row per script in
  `$SERVICES_INITD`. Only a script carrying the tool's marker (`CLI Toolbox
services (sysv)`) is removable; a package/admin script is `vendor` and may
  only be edited (with a warning) or disabled. Full lifecycle: `t`, `R`,
  `A`, `e`, `L`, `v`, `D`, `T`, `i`, `d` all work.

**Actions.** `svc_cmd verb unit` builds the command per backend (`SC`,
`NR`=1 for system scope → `as_root`). Changes that cannot prompt run in the
background through `quick`; anything with sudo, a guard or a confirmation
runs in the open (`term_open`, `run_shown`, `term_close`). Guards
(`needs_guard`): stop/restart/mask/disable of the units in `CRITICAL` ask
first; an sshd restart runs `sshd -t` first when sshd is found (refused when
it fails), and stop/mask/disable of sshd need the unit name typed.
`e` never edits a vendor file: `systemctl edit` (drop-in, `SYSTEMD_EDITOR`
passed through `env` because sudo drops the environment), `/etc/conf.d/<name>`
through the shared `edit_file`, or the user's own plist (then `plutil -lint`
and a reload). `E` = `systemctl edit --full`, confirmed. `i` writes a unit /
OpenRC script (supervise-daemon, respawn) / plist / SysV init script
(marker, `/run/<name>.pid` plus the process's start time in
`/run/<name>.start`, checked before every signal so a stale pid file never
hits a stranger; a background start and a TERM→KILL stop) from a
form (absolute command required, KEY=VALUE environment validated, preview,
confirm), then verify + optional enable --now. `d` removes only non-vendor
units (stop, disable, file, drop-in dir, daemon-reload, reset-failed); on
SysV it also clears the `rcN.d` links. **SysV boot** goes through
`sv_boot_argv` → `SVB_ARGV`, a list of external commands (`update-rc.d` →
`chkconfig` → an `sh -c` `rcN.d` symlink fallback with `exit 0`), because
`as_root` runs `sudo "$@"` and cannot call a function. **Windows**: `d`
saves the SCM record (`sc qc`/`qdescription`/`qfailure` to
`backups/win-<name>-<ts>.txt`, newest 10, git-ignored) after the typed name,
then `sc stop` + `sc delete` (the binary stays); `e` edits display name,
binary path, dependencies and description with `sc config`; `i` is
`sc create`; `T` checks the SCM record and that the image path exists.

**Jump** (`O`, `jump_to`, AGENTS.md §8 `host_tool`): logs, from a service (not a template);
apps, when the unit is pm2's boot hook or supervisord (by name or description).

**Detail pane** (U1). A service groups its rows with `det_sub` (process /
memory / files / recent log): restarts are a `det_ruler_row` against the
looping rule (warn 3, crit 10), memory is a `det_bars` of the six services
using the most with the selection in the accent, and the failed units'
journal lines wrap in full. The FAILED sheet adds the whole host as one
state stack (running / failed / other / stopped). A timer shows the
service it runs (`foo.timer` → `foo.service`) with its state and last
result. A BOOT row has a meter for its share of the boot total, the boot
phases (kernel / initrd / userspace, parsed from the `systemd-analyze
time` line the scan already read; the `Z|` record now carries it as a
second field) as a stack and the eight slowest units as bars. The counts
and both rankings are made once per scan in `svc_summary` (~35 ms for 303
Windows services), never per frame; no new forks.

Verified (2026-12-02): systemd 252 in a `jrei/systemd-debian:12` container
(`--privileged --cgroupns=host`): 43/43 (new from template incl.
refusals, t stop/start, R restart with a new pid, b off/on, M refused on
`n`, mask/unmask, b refused on masked, `e` drop-in through
`systemctl edit` on a pty + restart applies it, failed sheet with result
and journal lines, `c` reset-failed, `T` verify, `v`, `D`, Enter menu
stop/start, template instance start + enable, timer run now, vendor
remove refused, own remove incl. drop-in, guards, sudo label, user scope
without a user manager). OpenRC 0.63 in `alpine` (`--init`, so
supervise-daemon children are reaped): 19/19. Windows 11 (read-only):
306 services, start types, delayed autostart, image paths, one failed
service, ~5 s background scan. SysV on this host's Git Bash with fixture
init scripts
(`SERVICES_INITD`): scan (marked = removable, plain = vendor), the
`update-rc.d`/`chkconfig`/symlink `sv_boot_argv` paths, `sysv_text` written
and `sh -n`-clean, a real start/status/restart/stop cycle, and remove.
Windows changes against a recording `sc.exe` stub (`win_edit`, `win_backup`,
`win_new`, delete). Frame sweep: see `tools/services/PLAN.md`.
Not verified: launchd on a real Mac, real Windows changes (needs an elevated
shell; no service on this host is ever changed by a test), a real SysVinit
host (fixtures only), sudo prompts, a real TTY.

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. Boot state, memory, pid, since and restarts;
next and last run of a timer. Timer lines in `frames.sh` keep the shape
`tm_line` prints (no weekday, the name without `.timer`).
