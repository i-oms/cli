# apps: plan

Goal: one screen for programs kept running by pm2 or supervisord, and for the
gunicorn, uwsgi and puma masters nobody watches (APP-030, group dev). The
contract and the verification log are in [AGENTS.md](AGENTS.md).

## Design

**Sheets.** apps, logs, config, startup (daemon, boot hook, pm2's saved list).

**Row model.** A manager is one pm2 daemon or one supervisord with its user. An
app belongs to one manager: a pm2 name, or a supervisor program (its `numprocs`
copies are one row). It has instances. An app server nobody manages is an app of the
manager `srv`; one below a managed process only labels that app ("gunicorn, 2 workers").

**Scan lines** (`scan_job` → `scan_apply`, separated by `|`; one in a value becomes `!`)

| Line | Fields |
| --- | --- |
| `X` | user, init system, note, managers whose `dump.pm2` everybody can read |
| `M` | kind (`pm2` `sup` `srv`), user, home or config, version, pid, state (`up` `down` `denied`), program, run as, note |
| `A` | manager, name, state, why, restarts, seconds up, cpu, KB, instances, up, mode, user, folder, ports, flags (`own` `module`), config, autostart, server, command (masked) |
| `I` | app, id, pid, state, seconds up, restarts, cpu, KB |
| `G` / `K` | app, manager, kind, path / path, KB |
| `C` | manager, kind (`main` `include` `ecosystem`), path, cksum, apps |
| `B` | manager, kind (`daemon` `hook` `saved`), name, state, color, text, unit |
| `H` | manager, ports of the daemon itself, seconds up |

**Keys.** `Enter` logs / open / edit / act · `t` start or stop · `R` restart or reload ·
`i` new · `d` delete · `x` scale · `c` empty logs · `L` logs · `v` view · `e` edit ·
`T` check · `U` restore · `A` start at boot · `S` as root · `O` jump.

**Guards.** No pm2 command without a live daemon; no value of an environment in any
output; each manager is asked as its own user; a stop asks, a delete wants the name, the app
this session runs in wants it too; a config is backed up, tested and put back.

**Overrides.** `PM2_HOME` `PM2_BIN` `SUPERVISORCTL_BIN` `SUPERVISOR_CONF` `APPS_RESTARTS`;
for tests `APPS_FIXTURES=DIR` (`ps`, `jlist.USER`, `sup.USER`, `ports`, `now`, `root/`),
`APPS_SELF=PID`, `APPS_BACKUPS=DIR`.

**Test plan.** Recorded output of the real programs under bash 3.2 and busybox; the
real programs in a container for every action, by verb and through tmux; planted
secrets searched for in every output and temporary file; a user without a daemon before and after a scan.

## Outstanding

| Task | State |
| --- | --- |
| A server with systemd running for real (the hook was tested with a stand-in for `systemctl`) | active |
| macOS (launchd, perl instead of `setsid`), a restart under OpenRC and a real Windows pm2 | active |
| A real terminal: mouse, truecolor, round trips | active |

Next step: run `./cli.sh apps` on a Debian server with pm2 and supervisor, switch the boot
hook on and off, restart the machine.
