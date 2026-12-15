# Hosts File Manager — Work Plan

For the `hosts` tool (`tools/hosts/`), drawing number `HST-008`. Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in the root
[PLAN.md](../../PLAN.md) Task 1. The tool's contract (lossless model,
writes, big files, `lib/net.sh`) is AGENTS.md §5h; keys and dots are in
DESIGN.md §6.

**Files** (all in this folder)

| File            | Role                                                                      |
| --------------- | ------------------------------------------------------------------------- |
| `run.sh`        | The TUI (`./cli.sh hosts`), `--list`, `--help`                            |
| `tool.conf`     | Module metadata: name, description, entry                                 |
| `backups/`      | Copies of the hosts file taken before each write (newest 10, git-ignored) |
| `profiles/`     | Saved copies + `index.conf` (`name                                        | epoch | names | when | note`, git-ignored) |
| `settings.conf` | UI preferences (created on first change, git-ignored)                     |
| `PLAN.md`       | This file                                                                 |

---

## Status at a glance

| #   | Task                 | Status |
| --- | -------------------- | ------ |
| —   | No outstanding tasks | —      |

## Next step

One live run in a real terminal (cannot be done headlessly): Windows
Terminal and mintty — once normal (every write must say "needs an elevated
shell" before any form) and once from an elevated Git Bash (add, `t`, `E`,
`F` = `ipconfig /flushdns`, a backup restore) —, a Linux host with
systemd-resolved (`sudo` prompt for the copy, `F` = `resolvectl
flush-caches`), and macOS with `/bin/bash` 3.2 (`dscacheutil`,
`killall -HUP mDNSResponder`, `T` through `dscacheutil`). Check mouse and
tab clicks, `Enter` on a folded block list, search across an expanded 50k
group, and resize between full and compact.

## Decisions

- Scan = one `LC_ALL=C awk` pass in the background job; writes = bash line
  edits by number, printed back byte for byte. A write is refused when the
  file's `cksum` changed since the scan.
- Backups live in the tool's `backups/`, not next to `/etc/hosts` (no root,
  `/etc` stays clean). The write is `cp tmp → hosts` (owner, mode, ACL and
  Docker's bind mount survive).
- Keys: `g`/`l`/`b` keep their shared meanings, so "group" is `m`, a quick
  local entry is `i` with `127.0.0.1` as the default address, and restoring
  a backup is `Enter` on its SYSTEM row. `T` resolves; `t` on GROUPS
  switches a group.
- Big groups (> 300 names) and long same-address runs of ungrouped lines
  fold into one row; the scanner never sends their members to bash until
  expanded. Arrays travel as one `\037`-separated line per array, via files
  slurped with `$(<file)` (AGENTS.md §8 pitfall).
- `lib/net.sh` (data library) holds the DNS-flush plan, the resolver check
  and Windows elevation for this tool and the coming `net` tool. `--list`
  works from a lone folder without it.

## How to verify (repeatable)

1. Fast checks and the portability audit from AGENTS.md §6, plus
   `./cli.sh hosts --help` and `./cli.sh hosts --list` (also from a lone
   copy of the folder: exit 0, "unknown (lib/net.sh missing)").
2. **Always** `HOSTS_FILE=<scratch file>` (plus `HOSTS_BACKUPS`,
   `HOSTS_PROFILES`) — never this machine's real hosts file.
3. Round trip: source `run.sh`, `HF=<sample>`, `hf_load`, `hf_emit out`,
   `cmp` — samples: Windows default (CRLF), macOS default, BOM + no final
   newline + bad lines + groups, mixed endings, empty, 50k lines.
4. Actions: source `run.sh`, stub `init_term`/`restore_term`, make
   `start_scan` and `on_return` synchronous (`scan_job > f; scan_apply < f;
build_list`), stub `nt_flush_plan`/`nt_resolve`, `unset VISUAL`, feed
   answers with `< <(printf -- …)` (a leading `-` in a printf format is an
   option otherwise), then assert file contents and toasts.
5. Frames: a fixture file (mixed sample + a long-named group + a 1,200-name
   group + a 400-line run + IPv6), two backups, two profiles; widths 40–200
   × heights 8/12/16/24/40 × 4 sheets × truecolor/256/16 × plain / help /
   settings / search / no-results / toast / busy / last / mid, every
   ENTRIES row kind, and pending / missing; replay with `check_frames.py`.
6. Live: `alpine:3` with the repo mounted read-only, `bash sudo coreutils`,
   users `dev` (NOPASSWD sudo) and `plain` (no rights), run the test as
   root, dev and plain on the container's real `/etc/hosts`; `dnsmasq` for
   the flush. Remove the container afterwards.

**Latest results (2026-12-02, Windows 11 Git Bash bash 5.3; `alpine:3` bash
5.2 busybox):** syntax, `check-theme` (lib/net.sh guarded), portability and
CRLF greps clean; `--help` 16 lines; `--list` rc 0 on the real Windows file
(read-only) and from a lone copy. Round trips: 8/8 byte-identical. Actions:
64/64. Frames: 5,978, 0 failures. Live: root 11/11, dev 7/7, plain 6/6,
dnsmasq detected and flushed. Windows real file: every write and the flush
refused up front without elevation, file unchanged. Timing (50k lines,
Windows): folded scan ~4 s in the background, apply ~10 ms; expanded scan
~5 s + apply 1.5 s; search ~0.7 s per keystroke over 50k expanded rows.

## Known limitations

- Not verified: macOS flush/resolve, systemd-resolved and nscd flushes, an
  elevated Git Bash writing the Windows file, a real TTY.
- Long IPv4 addresses (more than 10 characters) are cut with `…` in the
  list's status column (shared width); the detail pane shows them in full.
- Search covers expanded rows only: a folded group or run matches by its
  name until `Enter` expands it. Expanded runs are keyed by their start
  line, so an edit that moves the lines folds them again.
- Hosts files have no wildcards; `*` names are refused (and flagged as
  "bad name" when found in the file).
- NUL bytes are not preserved (bash strings); hosts files never contain them.
- Windows Defender may flag or revert some hosts-file changes on its own.
