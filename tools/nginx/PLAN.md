# Nginx Manager — Work Plan

For the `nginx` tool inside this toolbox (`tools/nginx/`). Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1: add a task here before
touching the tool, mark steps as they land, and clear finished tasks
(invariant 13). The tool's contract — discovery, layouts, root handling, the
test-before-reload rule, keys — is in AGENTS.md §5c; the frame comes from the
sheet layer in `lib/tui.sh` (DESIGN.md §5 "Sheet tools").

**Files** (all in this folder)

| File            | Role                                                  |
| --------------- | ----------------------------------------------------- |
| `run.sh`        | The TUI (`./cli.sh nginx`), `--list`, `--help`        |
| `tool.conf`     | Module metadata: name, description, entry             |
| `settings.conf` | UI preferences (created on first change, git-ignored) |
| `PLAN.md`       | This file                                             |

---

## Status at a glance

| #   | Task                 | Status |
| --- | -------------------- | ------ |
| —   | No outstanding tasks | —      |

## Next step

One live run in a real terminal (cannot be done headlessly): Windows Terminal
and mintty, plus a Linux host with systemd and macOS with Homebrew nginx
under `/bin/bash` 3.2. Check mouse and tab clicks, `e` with `sudo -e` on a
system file, `L` follow then Ctrl-C back to the TUI, `t` on a site and on the
service (systemd: `sudo systemctl`), `R` with a sudo prompt, a failing `nginx
-t` after an edit (must not reload), and resize between full and compact.
Site management on a real host: `I` through the file picker (numbers,
`0` up, `/text`, a typed/pasted/dropped quoted path) in copy and link mode, `C` and `n` on a systemd/Debian layout with sudo, and
`I` on Windows (copy only; `C:\` paths through `cygpath`).

---

## How to verify (repeatable)

1. Fast checks and the portability audit from AGENTS.md §6, plus
   `./cli.sh nginx --help` and `./cli.sh nginx --list` (exit 1 when nginx is
   not installed, as on the Windows dev host).
2. Render harness: source `run.sh`, set `SETTINGS_FILE` to a scratch path,
   `TUI_TITLE`/`TUI_DWG`/`COLOR_MODE`, `detect_colors`, `make_blanks`,
   `OS_NAME`/`SHELL_NAME`, feed fixture lines (`B|…`, `S|…`, `T|…`, `F|…`,
   `C|…`, `G|…` in `scan_job`'s field order) to `scan_apply`, `LOADED=1`, then
   per sheet `build_list` + `render`. Replay the escape stream: no write past
   `COLS`, no row past `ROWS`, `│` on column `lw+1` and `┬`/`┴` in the rules
   (full layout), no 256/truecolor SGR in forced 16 colors.
3. Live, in a throwaway container (never on a real server):
   `docker run -d --name ngxtest -v "<repo>:/toolbox:ro" nginx:alpine`,
   `apk add bash`, add `sites-available`/`sites-enabled` and an
   `include /etc/nginx/sites-enabled/*;` line, then run `--list` and drive the
   actions by sourcing `run.sh` with `init_term` stubbed, `on_return` set to a
   synchronous rescan, and answers fed with `< <(printf …)` (a pipe would run
   the action in a subshell and lose its toast). Stopping nginx ends the
   container (nginx is PID 1 there).

**File picker for `I` (2026-12-09, Windows Git Bash, bash 5.3):**
`pick_file` (lib/tui.sh) driven on a scratch tree with `< <(printf …)`
answers: pick by number, into folders and back up, a relative typed path, a
quoted folder with spaces, `/text` filter, `.` hidden, out-of-range and
leading-zero numbers, paging, `~`, a missing absolute path (reported, not a
filter), EOF / empty = cancel; the caller's `$PWD` is unchanged. Syntax,
`check-theme` and portability greps clean. `do_import` after the picker is
unchanged and was not re-run live.

**Site management (2026-12-02, `nginx:alpine`, bash 5.3):** 41/41 live
checks (see AGENTS.md §5c "Site management"); frames re-run with a broken
and a linked site plus a `mid` selection state: 7,788 frames, 0 failures.

**Latest results (2026-12-01, Windows 11 Git Bash bash 5.3 for frames;
`nginx:alpine` 1.31.10, busybox userland, bash 5.3 for live):** syntax,
`check-theme`, portability and CRLF greps clean. Frames: 6,924 (widths 40,
52, 63, 64, 72, 80, 100, 106, 108, 120, 160, 200 × heights 8/12/16/24/40/50 ×
4 sheets × truecolor/256/16 × plain/help/settings/search/no-results/toast/
busy/last-row, plus pending/missing): 0 failures. Live: `--list` (sites from
`sites-available` and `conf.d`, one-line `server { … }` parsed, `/dev/stdout`
log links dropped); new proxy site written + linked + tested + reloaded; new
static site left disabled; existing name refused; bad port cancels; enable
with a failing test (missing key) refused to reload; disable; `conf.d`
rename toggle both ways; edit unchanged (no test) and changed (tested,
reloaded); empty a log; remove with link; background `R` toast "config ok —
nginx reloaded"; `T`; `not_here` toasts on the wrong sheets.

## Known limitations

- Not verified: the systemd, OpenRC, Homebrew and Windows service paths
  (only `direct` ran live), `sudo -e`, a sudo password prompt, and a real
  TTY (mouse, truecolor, alt-screen restore). macOS `/bin/bash` 3.2 reviewed
  by reading only.
- The parser is line/statement based: a directive split across lines keeps
  only its first line's values, and `#` inside quotes is taken as a comment.
  Values only inform the detail pane; nginx itself is the judge (`nginx -t`).
- The scan's config test runs without sudo; on a system install it usually
  reports `no access` (pid file, logs, keys) — `T` reruns it with sudo.
- Import keeps one file per site; a config that spans several files (its own
  `include`s) must be imported file by file or included by hand.
- `include` lines are not followed: sites are found by folder, so a site file
  in a folder nginx.conf does not include still shows as enabled.
- Windows: nginx.exe is started with `cmd /c start` from its folder; not
  tested (no nginx on the dev host).
