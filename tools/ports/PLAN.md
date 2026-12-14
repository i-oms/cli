# Ports Manager — Work Plan

For the `ports` tool (`tools/ports/`), drawing number `PRT-007`. Workflow
per [../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in the root
[PLAN.md](../../PLAN.md) Task 1.

**Files:** `run.sh`, `tool.conf` (name=Ports, desc=What is listening, who
owns it, and live connections), `settings.conf`, `PLAN.md`.

---

## Status at a glance

| #   | Task                 | Status |
| --- | -------------------- | ------ |
| —   | No outstanding tasks | —      |

## Goal

Answer "what is on port N, and can I free it?" on every OS, plus a live view
of established connections, with process details and safe kill/stop
(offering the owning service/container instead of a raw kill when there is
one).

## Backends

| OS      | Listeners + owner                                                                                                           | Connections                        |
| ------- | --------------------------------------------------------------------------------------------------------------------------- | ---------------------------------- |
| Linux   | `ss -Htulpn` (fallback `netstat -tulpn`); owner names need root for other users' sockets → "?" + hint `sudo` rescan (`S`)   | `ss -Htnp state established`       |
| macOS   | `lsof -nP -iTCP -sTCP:LISTEN` + `lsof -nP -iUDP`                                                                            | `lsof -nP -iTCP -sTCP:ESTABLISHED` |
| Windows | `netstat -ano -p TCP` / `-p UDP` + `tasklist /FO CSV /NH` (pid → image), `Get-NetTCPConnection`-free (no PowerShell needed) | `netstat -ano` ESTABLISHED         |

## Sheets

| #   | Sheet       | Rows                                                                   | Detail                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| --- | ----------- | ---------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 01  | LISTEN      | `proto port  process` sorted by port; IPv4/IPv6 merged when same owner | bind addresses (0.0.0.0 / 127.0.0.1 / ::), exposure (public vs loopback, amber when public), pid, user, command line (`ps -o args=` / `wmic`-free: `tasklist /V`), start time, owning service (systemd `ps -o unit=` / `systemctl status <pid>`), docker container (`docker ps --format` port map match), well-known name (built-in table: 22 ssh, 80 http, 443 https, 3306 mysql, 5432 postgres, 6379 redis, 27017 mongo, 9200 elastic, …) |
| 02  | CONNECTIONS | established connections grouped by process                             | remote host (reverse DNS on demand `v`), state, counts per remote                                                                                                                                                                                                                                                                                                                                                                           |
| 03  | CHECK       | a free-port checker + watched ports from `watch.conf` (git-ignored)    | is it free? who holds it? local TCP connect test; remote `host:port` reachability (bash `/dev/tcp` with watchdog; Windows fallback `powershell Test-NetConnection` not used — `/dev/tcp` works in Git Bash)                                                                                                                                                                                                                                 |

## Keys

`Enter` details/actions menu, `K` kill (TERM, then offer KILL after 3 s;
Windows `taskkill /PID` then `/F`), `t` stop the owner the proper way
(systemd unit → `systemctl stop`, docker container → `docker stop`, brew
service, Windows service → `sc stop`), `i` add a watched port / `host:port`,
`d` remove a watched entry, `f` find a free port (from a start number,
counts up), `S` rescan with sudo (Linux/macOS, to see every owner), `p`
toggle loopback-only rows, `v` full command line + open files count
(`lsof -p`), `r` refresh (auto-refresh every 5 s on CONNECTIONS, setting
`refresh=off|2|5|10`).

## Advanced

- Exposure audit: amber for services bound to 0.0.0.0/:: that are usually
  local-only (databases, redis, docker API 2375).
- Port → container mapping through `docker ps` when docker is present
  (published ports appear as `docker-proxy`/`com.docker.backend`).
- Kill guard: pid 1, the tool's own shell, sshd of the current session
  (`$SSH_CONNECTION` port) are refused.

## Decisions (2026-12-02)

- **Shared parser in `lib/ports.sh`** (not `lib/tui.sh`): it is data, not UI,
  and the `firewall` (EXPOSURE) and `proc` (ports of a process) tools will
  source it too. It defines `pt_*` functions only, has no UI dependency and
  is inert when sourced. One collector call per OS (`ss -Htuanp`, `netstat
-tuanp`, `lsof -nP -F`, `netstat -ano` + `tasklist /SVC`) → normalized
  `L|` (listener) and `N|` (connection) lines. Parsers read stdin, so
  fixtures test them directly. `check-theme.sh` learns to guard every
  `lib/*.sh` file, not only `tui.sh`.
- **Lone folder:** `--list` needs `lib/ports.sh`; a lone copy of the folder
  prints a clear "needs lib/ports.sh from the toolbox" line and exits 1
  instead of carrying a second parser (invariant 3 wins over invariant 6
  here; recorded in AGENTS.md §5g).
- **Auto-refresh** needs idle ticks, which the sheet loop did not have:
  `lib/tui.sh` gains `IDLE_EVERY` (seconds; 0 = off, the default, so the
  other tools are unchanged) and an optional `sheet_idle` hook called on
  idle ticks; a run of instant ticks is treated as EOF. Interval cycled with
  `a` (off / 2 / 5 / 10 s, default 5, env `PORTS_REFRESH`); it rescans only
  on LISTEN and CONNECTIONS and never runs remote probes.
- Remote `host:port` probes (bash `/dev/tcp` under a watchdog) run only on
  `Enter`/`R` on the CHECK sheet: no outside traffic on its own.
- `watch.conf` (git-ignored): `target|label` per line, `target` = `port` or
  `host:port`.

## How to verify (repeatable)

1. Fast checks + portability audit (AGENTS.md §6), `./cli.sh ports --help`,
   `./cli.sh ports --list`, and `--list` from a lone copy of the folder
   (must print the "needs lib/ports.sh" line and exit 1).
2. Parsers: feed captured outputs to `pt_parse_ss`, `pt_parse_netstat`,
   `pt_parse_lsof`, and `pt_winmap_load` + `pt_parse_win` (they read stdin).
3. Frame sweep: source `run.sh`, set `SETTINGS_FILE`/`WATCH_FILE` to scratch
   paths, `TUI_TITLE`/`TUI_DWG`/`COLOR_MODE`, `detect_colors`, `make_blanks`,
   feed `B|`/`L|`/`N|`/`O|`/`D|`/`K|` lines to `scan_apply` (a synthetic set
   plus every parser's real capture), `load_watch` + `R_*` results, then per
   sheet `build_list` + `render`; replay with the frame checker.
4. Live, Linux: `docker run -d --init --cap-add SYS_PTRACE alpine:3` (without
   `SYS_PTRACE` even root sees no socket owners; without `--init` killed
   processes stay zombies), `apk add bash iproute2 lsof python3 sudo procps`,
   a sudo user `tester` and a second user `bob`, Python listeners (one
   ignoring TERM, one closing every connection for close-wait), a held
   client, a stub `docker` on PATH; source `run.sh` with `init_term`/
   `restore_term`/`render`/`page` stubbed and `bg_start(){ return 1; }` so
   every job runs synchronously; answers on stdin through `< <(printf …)`.
5. Live, Windows: start `python -m http.server <port> --bind 127.0.0.1`
   from the test and act only on that pid.

**Latest results (2026-12-02, Windows 11 Git Bash bash 5.3 for frames and
Windows checks; alpine 3 + bash 5.3 + iproute2 + busybox + lsof for Linux):**
`bash -n`, `check-theme` (110 shared functions, 8 entries), portability and
CRLF greps clean; `--help` 16 lines; `--list` rc 0 on Windows (~18 s on
this host: forks cost ~1 s each under load) and with `ss`, `netstat` and
`lsof` in the container; lone copy rc 1 with the message. Frames: 10,424
(synthetic + Windows capture: widths 40, 52, 63, 64, 72, 80, 100, 106, 108,
120, 160, 200 × heights 8/16/24/40 × 3 sheets × truecolor/256/16 ×
plain/help/settings/search/no-results/toast/busy/last/hide-loopback; ss,
busybox netstat and lsof captures: plain/last; plus pending/none and an
empty watch list): 0 failures — the first run found the footer's mouse hint
overflowing next to a long legend at 106 columns, fixed in `lib/tui.sh`
(`sheet_status` adds the hint only when it fits; no other tool's legend is
long enough to change). Linux live: 48/48 (see AGENTS.md §5g). Windows
live: 13/13.

**Task 2 — shared helpers (2026-12-03, root PLAN.md Task 2, group B).**
Moved out of this tool: the process-ending helpers to `lib/procs.sh`
(shared with the proc tool: `pk_alive_many`, `pk_wait_gone`, `pk_signal_argv`,
`pk_sys_pid`, `pk_critical` with one `PK_CRITICAL` list, `pk_typed`, and
the TERM → 3 s → offer KILL → 3 s escalation `pk_escalate`; the tool sets
`PK_WIN_FN=pt_on_win` and keeps its own guard order, messages, sudo choice and
toasts); `det_long` moved to `lib/tui.sh`; `proc_alive`, `wait_gone` and `kill_cmd` are gone (`pt_kill_argv` builds the command, with `as_root` for another user's process). Verified: `bash -n`, `check-theme`, portability/CRLF greps
clean; `--help` 16 lines; `--list` rc 0 (a lone copy still exits 1 with "needs lib/ports.sh"; the TUI now also needs `lib/procs.sh`); frames before vs after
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

- Not verified: macOS itself (the `lsof -F` parser ran on Linux `lsof`
  output, which has the same field format), `brew services stop`, a real
  systemd unit stop (the unit owner was injected), an elevated Windows
  `sc stop`, a real TTY (mouse, `less`, the `live` spinner over time).
- Without root, Linux `ss` shows every listener but only your own owners;
  macOS `lsof` shows only your own sockets (the free-port finder adds a
  local connect there). `S` fixes both through sudo.
- Windows: no per-process user or uptime (no `wmic`); the command line comes
  from PowerShell on `v` only (about a second). A `svchost` lists every
  service it hosts, not which one owns the socket.
- Remote probes are TCP connects only (no UDP, no TLS); a DNS failure reads
  as `closed`.
- Docker: published ports are mapped from `docker ps` on full scans only
  (not on the 5 s live refresh), so a container started meanwhile shows on
  the next `r`.

## Next step

One live run in a real terminal: Windows Terminal and mintty, a Linux host
with systemd and Docker, and macOS with `/bin/bash` 3.2. Check the `live`
spinner and selection staying put while the list refreshes, `A`, `K` on a
process you started, `t` on a published container port and on a systemd
unit (sudo prompt), `S` with a sudo password, `v` through `less`, mouse
clicks, and resize between full and compact.
