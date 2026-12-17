# Firewall Manager — Work Plan

For the `firewall` tool (`tools/firewall/`), drawing number `FWL-011`.
Workflow per [../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in
the root [PLAN.md](../../PLAN.md) Task 1. The tool's contract (backends,
evaluator, plans, guard, undo timer) is AGENTS.md §5k; keys and list
conventions are in DESIGN.md §6.

**Files** (all in this folder)

| File            | Role                                                                           |
| --------------- | ------------------------------------------------------------------------------ |
| `run.sh`        | The TUI (`./cli.sh firewall`), `--list`, `--help`                              |
| `tool.conf`     | name=Firewall, desc=Firewall rules, open ports, presets and lockout protection |
| `presets.conf`  | Your presets, `name                                                            | description | rules`(created by`i` on the presets sheet; git-ignored) |
| `backups/`      | Rule backups, `<backend>-<stamp>.<ext>` (git-ignored)                          |
| `state/`        | Undo-timer snapshots, scripts, tokens and `rollback.log` (git-ignored)         |
| `settings.conf` | UI preferences (created on first change, git-ignored)                          |
| `PLAN.md`       | This file                                                                      |

---

## Status at a glance

| #   | Task                 | Status |
| --- | -------------------- | ------ |
| —   | No outstanding tasks | —      |

## Decisions

- **Backend order** (Linux): firewalld when running, ufw when installed,
  nft, iptables, firewalld when stopped; `X` cycles the ones present,
  `FW_BACKEND` forces one. Rules are read as root: root, `sudo -n` when it
  needs no password, else `S` (sudo once, then `sudo -n`), as in ports.
- **ufw rules come from `ufw show added`** (works while inactive, keeps
  the user's order, one spec for v4+v6) and are deleted by that spec,
  never by number (numbers shift).
- **One evaluator** (`fw_eval`, fork-free) for exposure, presets, the
  shadowed-rule hint and the lockout guard; the guard models the pending
  change with `EVO_ON` / `EVO_POL` / `EVO_SKIP` / `EVO_DENY` + `EVO_POS`.
- **Changes are plans** (argv per command, `\x1f`-joined, mode R/W/U),
  previewed with `cmd_label`, run with `run_shown`; no `eval`.
- **Undo timer:** one script and token per change
  (`state/rollback-<stamp>.{sh,token,at}`), the snapshot must be non-empty,
  the timer runs as root through `nohup`, the keep prompt is `read -t`.
  Found during testing: a shared script/token let a second change rewrite a
  sleeping timer's script — hence one per change.
- **Windows:** `show rule name=all verbose` (program and service per rule);
  rules without program, protocol and port are app-package / per-user
  rules (netsh hides the scope) and never count for a listener; rules
  outside the active profile do not count; SSH is evaluated as `sshd.exe`.
- `--list` needs neither library; the exposure table needs `lib/ports.sh`
  and is skipped (with a note) from a lone copy.

## Next step

One live run in a real terminal (cannot be done headlessly): Windows
Terminal and mintty (an elevated Git Bash for the change paths — on a test
machine, not a production one), a Linux host with ufw or firewalld under
systemd (`t` on/off through `systemctl`), and macOS with the application
firewall under `/bin/bash` 3.2. Check mouse and tab clicks, the keep prompt
countdown, `L` follow then Ctrl-C back to the TUI, `less` for `v`, an SSH
session from another machine (guard prompt, "allow 22 first", a dropped
connection undone by the timer), and resize between full and compact.

---

## How to verify (repeatable)

1. Fast checks and the portability audit from AGENTS.md §6, plus
   `./cli.sh firewall --help` and `./cli.sh firewall --list` (also from a
   lone copy of the folder: rc 0, exposure skipped).
2. Fixtures: stub `ufw`, `nft`, `iptables`, `ip6tables`, `firewall-cmd`,
   `socketfilterfw` (`FW_ALF`), `pfctl` and `netsh.exe` print synthetic
   outputs (a 608-rule Windows list too); source `run.sh`, override
   `root_pre` and `pt_collect`, set `OSTYPE`/`PICK` and run `scan_job` per
   backend. (Keep the fixture dir out of a variable named `FX` — `findx`
   sets it — and use `/c/...` paths in `PATH`.)
3. Render harness: source `run.sh`, scratch `SETTINGS_FILE`, `BACKUP_DIR`,
   `STATE_DIR`; `scan_apply` a fixture, `rebuild`, then per sheet
   `build_list` + `render`; replay with the frame checker. An armed timer
   is a `state/rollback-<stamp>.token` (+ `.at`) file.
4. Live (throwaway containers only, `--cap-add NET_ADMIN`, repo mounted
   read-only): source `run.sh` with `init_term`/`restore_term` stubbed,
   `on_return` = a synchronous rescan, answers on `< <(printf …)`;
   `SSH_CONNECTION` + `nt_ssh_session` (`lib/net.sh`) simulates a remote session; the timer
   test runs the action in a background subshell, kills it at the keep
   prompt (the process first, its stdin after) and checks the restore.
   firewalld without systemd: `dbus-daemon --system --fork` then
   `firewalld --nofork --nopid &` (Fedora).
5. Windows: the real firewall read only (never elevated, never changed); a
   recording `netsh.exe` stub first on `PATH` and `nt_is_admin` overridden
   for the change commands.

**Latest results (2026-12-02, Windows 11 Git Bash bash 5.3; containers on
Docker Desktop):** syntax, `check-theme` (127 shared functions, 12
entries), portability and CRLF greps clean; `--help` 16 lines; `--list`
rc 0 on Windows (~16 s: netsh + tasklist), from a lone copy, and in every
container. Frames: 11,808 (full sweep) + 2,384 on the final code (armed
timer, SSH session, 608-rule list), 0 failures. Live: ufw 0.36 (Debian 12)
38/38, nftables 1.1.6 + iptables 1.8 nf_tables (Alpine) 36/36, firewalld
(Fedora, by hand) 21/21, NOPASSWD sudo user 9/9, Windows 19/19 (5 on the
real firewall read only, 14 recorded change commands). Details: AGENTS.md
§5k.

**Shared-helper extraction (2026-12-03, root PLAN Task 2, group A).** The
MSYS-off wrapper `wcmd` is now `lib/net.sh`'s `nt_nopc` (every call and the
`cmd_label` case renamed). A lone copy keeps reading the Windows firewall:
`run.sh` defines the same one-liner `[[`-guarded when `lib/net.sh` is
missing. Verified: frames 4,440 (reduced sizes) byte-identical before and
after; `--list` rc 0 in the repo and from a lone copy; the Windows recording
suite (`lt_win.sh`) 19/19 before and after, with the same recorded `netsh`
commands (only the timestamped backup file names differ).

## Known limitations

- Not verified: a real macOS (application firewall and pf by fixtures
  only), an elevated Windows shell changing the real firewall, firewalld
  and nftables on/off through a running systemd, and a real TTY.
- Windows filters also have user / app-package scopes that netsh does not
  show; such rules are treated as scoped. Exposure there is by port and
  program, approximate for everything else.
- firewalld evaluation approximates rich-rule priorities (deny wins);
  firewalld zones filter incoming traffic only (no out rules).
- nft / iptables editing targets the input and output chains; forward,
  nat and custom chains are listed (`p`) and read-only. ufw `limit` maps to
  allow elsewhere.
- macOS pf is read-only; the application firewall works per app, not per
  port.
- The Windows undo timer is a detached Git Bash process; closing the
  console may end it (the in-process prompt still undoes on "n" or no
  answer).
- `stamp` has one-second resolution: two risky changes in the same second
  would share snapshot names (not reachable through the prompts).
