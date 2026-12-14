# Docker Manager — Work Plan

For the `docker` tool inside this toolbox (`tools/docker/`). Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1: add a task here before
touching the tool, mark steps as they land, and clear finished tasks
(invariant 13). The tool's contract — data path, job model, actions, keys —
is in AGENTS.md §5b; the visual rules it follows are in DESIGN.md.

**Files** (all in this folder)

| File            | Role                                                                                  |
| --------------- | ------------------------------------------------------------------------------------- |
| `run.sh`        | The TUI (`./cli.sh docker`), `--list`, `--help`                                       |
| `tool.conf`     | Module metadata: name, description, entry                                             |
| `settings.conf` | UI preferences written by the settings overlay (created on first change, git-ignored) |
| `PLAN.md`       | This file                                                                             |

---

## Status at a glance

| #   | Task                 | Status |
| --- | -------------------- | ------ |
| —   | No outstanding tasks | —      |

## Next step

One live run in a real terminal (cannot be done headlessly): Windows Terminal
and mintty (Git Bash), plus macOS `/bin/bash` 3.2. Check mouse select/tab
clicks, a container shell (`e`; mintty should go through winpty), `L` logs
then Ctrl-C back to the TUI (the tool must survive it), one confirm prompt
(`d` answered `n`), the spinner during a `t` stop, `Space` marks and a bulk
`d` answered `n`, and resize between full and compact.

---

## How to verify (repeatable)

1. Fast checks and the portability audit from AGENTS.md §6, plus
   `./cli.sh docker --list` (read-only; needs a running engine).
2. Render harness: source `run.sh`, set `SETTINGS_FILE` to a scratch path,
   `TUI_TITLE`/`TUI_DWG`/`COLOR_MODE`, `detect_colors`, `make_blanks`,
   `OS_NAME`/`SHELL_NAME`/`CTX`. Feed fixture lines to `scan_apply`
   (`K|ok`, `F|`, `I|…`, `P|…`, then `C|`/`M|`/`V|`/`N|` lines in the
   `F_C`/`F_I`/`F_V`/`F_N` field order) and `extra_apply` (`D|`, `S|`), set
   `LOADED=1`, then `SHEET`, `build_list` and `render` per case.
3. Replay the escape stream (split on `ESC[row;colH`, strip SGR) and assert
   no write past `COLS`, no cursor past `ROWS`, and `│`/`┬`/`┴` on column
   `lw+1` in the full layout.
4. Event driving: stub `dk`, `dk_tty`, `dkc` and `bg_start` to record their
   arguments (so nothing reaches the engine), then call `handle_ev` and the
   `do_*` actions with scripted stdin answers and assert the recorded
   docker command.
5. Live pipeline (optional, on a throwaway container only): `start_scan`,
   loop `job_collect` until `JOB` is empty, run `toggle`, loop again, check
   the toast and the new state; remove the container afterwards.

**Latest results (2026-12-01, Windows 11, Git Bash, bash 5, Docker 29.9.2,
compose 5.6.1):** syntax, `check-theme`, portability audit clean; widths
40–200 × heights 8/16/24/40 × 6 sheets in truecolor, 256 and 16 colors
(11,592 frames) plus 1,274 state frames (help, settings, long search,
no results, long error toast, busy, busy+toast, last row, engine down /
pending / missing, forced compact / comfortable): 0 failures; forced 16
colors emits no 256/truecolor sequences; 46/46 event and action assertions;
live round trip (scan → stats → quick stop → rescan) correct.
Cleanup extras (same day): sweep re-run with marked rows on alternate sheets,
11,592 frames + 1,274 state frames (incl. marked, logs row): 0 failures;
46/46 assertions covering marks, every bulk action, the age filter (bad input
cancels, `7d` → `until=168h`, volumes never ask) and log clearing; live:
`x` on a throwaway container measured 30.8M, cleared it, and `docker logs`
kept working; `docker history` format and prune `until` checked on 29.9.

**Shared-helper extraction (2026-12-03, root PLAN Task 2, group C).**
`dk` / `dk_tty` (and the winpty check) moved to `lib/docker.sh`, shared
with the db tool; `dkc` stays here. A lone copy of the folder gets a
one-line `dk` fallback (the line starts with `[[`, so check-theme passes);
`dk_tty` is TUI-only. Results: frames byte-identical before/after (597,
`dk_frames.sh`), event suite byte-identical (`dk_events.sh`), `--help` 16
lines, `--list` rc 0 here and from a lone copy, `dk_tty` with a fake
docker/winpty: winpty under mintty, plain otherwise.

## Known limitations

- **Slow docker launches on Windows.** Each `docker.exe` start from Git Bash
  measured 1–6 s here (≈0.5 s from PowerShell), so the first scan took ~20 s
  and the stats/disk phase ~12 s. All of it runs in the background; the UI
  stays live. On Linux/macOS a docker call is tens of milliseconds.
- Stats are a snapshot taken at refresh time (`stats --no-stream`); `S`
  opens the live view.
- Search covers the active sheet only.
- Log cleanup needs a Linux engine and the helper image (`alpine`, pulled on
  first use, so the first run needs network). Windows-container engines and
  log drivers without files (none, syslog, journald, …) are reported, not
  cleared. Sizes are measured on demand, not shown in the list.
- Marks hold for one sheet; switching sheets drops them.
- `i` → run splits ports/env/options/command on spaces; quoted arguments with
  spaces are not supported in the prompt (use `docker run` directly).
- Compose projects whose config files have moved can still be stopped,
  restarted, taken down and logged (by project name), but `up`, `pull` and
  `config` need the files.
- Not verified headlessly: mouse, truecolor, alt-screen restore, winpty under
  mintty, Ctrl-C inside `logs -f`, and stock macOS bash 3.2 (reviewed by
  reading only).
