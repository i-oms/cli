# Logs Manager — Work Plan

For the `logs` tool (`tools/logs/`), drawing number `LOG-019`. Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1. The tool's behaviour is
described in [AGENTS.md §5s](../../AGENTS.md) and the README.

**Goal and scope.** One place to read, follow, search and clean logs — log
files with their rotated copies, journald units, docker containers, Windows
event log channels, the macOS unified log — as a sheet tool on
`lib/tui.sh`, plus `--list` and a `--check` runner that work without a
terminal and from a lone copy of the folder.

**Files:** `run.sh`, `tool.conf`, `PLAN.md`. Runtime state, git-ignored:
`watch.conf`, `searches.conf` (`settings.conf` already is).

---

## Status at a glance

| #   | Task                                                           | Status                      |
| --- | -------------------------------------------------------------- | --------------------------- |
| 1   | Live run in a real terminal, on a Mac and under a real systemd | blocked — needs those hosts |

No build work is open.

## Decisions

- **One awk for every format** (`LG_AWK`, ops `scan` / `find` / `count`):
  sources are fed as one stream, separated by marker lines that carry a
  per-run random nonce, so a log line cannot switch the source. POSIX awk
  only (gawk, mawk, busybox awk).
- **Sizes and dates from `ls -ln`**, never `stat` (flags differ per OS);
  times are local wall-clock seconds from `dt_civil`, never `date -d`.
- **Small files through one reader** (`LG_CAT_AWK`) instead of a `tail` per
  file: a process start costs about a second on a busy Windows host.
- **Library-free core.** Everything `--list` and `--check` need sits above
  the "The TUI" banner with `[[`-guarded one-line stand-ins for `dt_civil`,
  `dk`, `ut_tmo`, `nt_nopc`.
- **Saved searches keep relative windows only** (`1h`, `today`, `all`): a
  fixed date range makes no sense for a monitoring check.
- **Docker container logs are not emptied here**; the docker tool's `x`
  owns that (it runs inside the engine's VM). SPACE only flags a
  `json-file` container without `max-size`.
- **Changes only inside scanned roots or watched paths**, on regular files
  (no symlinks), with the folder resolved by `cd -P` (`lg_guard`).
- **Untrusted text**: control characters become `?` in the awk and through
  `lg_clean` before anything is printed in the open terminal.
- No lib change was needed. Observations for a later lib pass: `sheet_legend`
  is not clipped (legends here stay under 55 cells); `HOME` sets `SEL=0`,
  a heading row in a grouped list until the next render; the lib assumes a
  UTF-8 locale (frame sweeps need `LC_ALL=C.UTF-8` in a bare container).

## Verification

Test scripts are not part of the repository (session scratchpad): a fixture
tree builder, a harness that sources `run.sh` (guarded `main`), and suites
for the core, the actions, event driving, a sudo user, a real journald, the
Windows event log and the macOS backend, plus a frame sweep with a replay
checker. Every test sets `LOGS_DIRS`, `LOGS_WATCH`, `LOGS_SEARCHES` and
`LOGS_EXPORT_DIR` to scratch paths; fixture runs also `LOGS_FIXTURES`,
`LOGS_NOW`, `LOGS_TZ`.

```sh
bash -n tools/logs/run.sh
./check-theme.sh
./cli.sh logs --help
./cli.sh logs --list            # read-only; 10-60 s on Windows
bash tools/logs/run.sh --list
./cli.sh logs --check           # exit 2 with no saved searches
# containers (repo mounted read-only), final code:
docker run --rm -v <repo>:/d/personal/cli:ro -v <tests>:/t:ro alpine:latest   sh /t/ct_inner.sh
docker run --rm -v <repo>:/d/personal/cli:ro -v <tests>:/t:ro debian:12-slim  sh /t/ct_inner.sh
```

Latest results (2026-12-11, final code unless noted):

| Check                                                                                           | Where                                                  | Result                                                                      |
| ----------------------------------------------------------------------------------------------- | ------------------------------------------------------ | --------------------------------------------------------------------------- |
| core: parsers, scan, search, windows, conf files, `--check` codes                               | Debian 12 (mawk, bash 5.2), Alpine (busybox, bash 5.3) | 156/156 each                                                                |
| actions on scratch files                                                                        | same                                                   | 121/121 each                                                                |
| event driving (real background job chain)                                                       | same                                                   | 80/80 each                                                                  |
| lone folder `--help`, `--list`, `--check`                                                       | same                                                   | ok (rc 1 with no source, rc 0 with fixtures)                                |
| sudo user + real `logrotate -f`                                                                 | Debian 12                                              | 28/28                                                                       |
| real journald (started by hand), real vacuum                                                    | Debian 12                                              | 18/18                                                                       |
| macOS backend, recorded-format fixtures                                                         | Debian 12                                              | 15/15                                                                       |
| real event log read-only + scratch files                                                        | Windows 11 Git Bash                                    | 34/34 (before the last three small patches)                                 |
| frames, 40–200 × 8–50, 4 sheets, states, 3 depths                                               | Debian 12, `LC_ALL=C.UTF-8`                            | 15,280, 0 failures (before the last patches, which do not touch drawing)    |
| `bash -n`, portability greps (empty), `check-theme` (ok), `--help`, `--list` (62 sources, rc 0) | Windows 11 Git Bash                                    | ok                                                                          |
| core / events / actions                                                                         | Windows 11 Git Bash (gawk)                             | 156/156, 80/80, 117/117 (4 symlink checks skipped: Git Bash `ln -s` copies) |

## Known limitations

- Error counts read the end of each file (`LOGS_SCAN_MB`, 16 MB) and the
  newest 20000 journal / 5000 event entries: a lower bound on a very busy
  source.
- Syslog lines have no year or zone (current year, local time).
- Severity of free-form lines is a keyword guess.
- A windowed file search still reads the whole live file.
- The first scan takes 10–40 s on a loaded Windows host (background).
- Docker log sizes only where the engine's file is readable from the host.
- The event-log follow is a 2 s poll, not a stream.
- Not verified: a real Mac, a real systemd journal with units, an elevated
  Windows shell, a non-English Windows, a real TTY.

## Next step

A live run in a real terminal (row 1).
