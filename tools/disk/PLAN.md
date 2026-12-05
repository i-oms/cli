# Disk Manager — Work Plan

For the `disk` tool (`tools/disk/`), drawing number `DSK-009`. Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in the root
[PLAN.md](../../PLAN.md) Task 1.

**Files:** `run.sh`, `tool.conf` (name=Disk, desc=Disk space, big folders,
caches and safe cleanup), `settings.conf`, `PLAN.md`.

---

## Status at a glance

| # | Task | Status |
| --- | --- | --- |
| — | No outstanding tasks | — |

## Goal

Show where space went and reclaim it safely: volumes, a drill-down folder
explorer sorted by size, known caches of developer tools with their own
clean commands, large/old files, and duplicate finding — never deleting
anything outside an allow-list without listing it first, and preferring each
tool's own clean command over `rm`.

## Sheets

| # | Sheet | Rows | Detail |
| --- | --- | --- | --- |
| 01 | VOLUMES | `df -kP` (Windows: also drive letters via `df` in Git Bash) | size/used/free bar (ASCII-safe width, block glyphs only outside padded fields), mount, fs type, inode use (`df -i` where supported) |
| 02 | EXPLORE | children of the current folder by size (`du -sk` per child, background, progressive: rows show `…` until measured) | size, % of parent, item count, newest/oldest mtime; `Enter` drills in, `Enter` on the `..` row (or `u`) goes up — `b`/`h`/`←` keep their shared meanings |
| 03 | CACHES | known caches present on this host: npm (`npm cache verify` size), yarn, pnpm store, pip, uv, poetry, cargo registry, go build/mod cache, gradle, maven `~/.m2`, composer, nuget, docker (`docker system df`), Homebrew (`brew cleanup -n`), apt (`/var/cache/apt`), journal (`journalctl --disk-usage`), Trash/Recycle Bin, browser caches, `%TEMP%`/`/tmp` old files, Xcode DerivedData, Android SDK system images | size, path, the clean command it will run, regenerable yes/no |
| 04 | LARGE | top N files over a threshold under a chosen root (`find -size +100M`, background) | size, age, type |
| 05 | DUPES | duplicate files under a root (size grouping first, then `cksum`/`shasum` only on same-size groups) | group, paths, wasted bytes |

## Keys

`Enter` drill / open, `c` clean the selected cache with its own command
(confirmed, shows the freed size after), `d` delete a file/folder (confirm
lists it; macOS/Linux moves to trash when `gio trash`/`trash` exist, Windows
uses `rm` with a typed `yes` for folders > 1 GB), `o` change root / open a
path (now `J`, see Decisions), `S` set the size threshold, `R` re-measure, `v` view a file / folder
listing, `x` exclude a path (saved), `r`, `/`.

## Advanced

- Safety allow-list (like the agents tool's `safe_cache_dir`): cache cleans
  only under known paths, never `~` or a mount root; `d` refuses `/`, `~`,
  system dirs (`/usr`, `/etc`, `C:/Windows`, `Program Files`), and the repo.
- Measurement in the background with a progressive scan (one `du` per child,
  results streamed through the job's output file, applied on ticks).
- `-x` / one-file-system on Linux/macOS so a drill into `/` does not walk
  network mounts; Windows skips junction loops.
- Totals: "reclaimable now" sum on CACHES.

## Decisions (2026-12-02)

- `o` stays the shared Enter alias and `u` stays "uninstall" (DESIGN.md §6),
  so "go to a path" is `J` (jump) and "up one folder" is `Backspace` or
  `Enter` on the `..` row. `O` opens the folder in the system file manager.
- One background job at a time (lib `bg_start`): jobs are queued
  (`want_job`); a job the visible sheet needs pre-empts a hidden one, which
  is re-queued. EXPLORE results stream through the job's `.part` file and are
  applied on ticks (`job_collect` reads only the new lines, fork-free);
  measured folder sizes are memoised per path, so going back up is instant.
- The order of a folder's children (by size) comes from `sort` inside the
  job, never from a bash sort on the UI thread.
- The cache catalog is a heredoc table in `run.sh` (`id|label|os|kind|paths|
  clean`); `caches.local.conf` (git-ignored) adds entries. `--list` needs no
  library, so it works from a lone folder.
- Delete defaults to the trash (`gio trash`, `trash-put`, macOS `trash` /
  Finder, Windows Recycle Bin through PowerShell); permanent delete of more
  than 1 GB needs `yes` typed. Duplicates are compared with `cmp` before one
  is removed.
- New shared component: `meter_to` (usage bar) in `lib/tui.sh`, DESIGN.md §5.

## How to verify (repeatable)

1. Fast checks and the portability audit (AGENTS.md §6), `./cli.sh disk
   --help`, `./cli.sh disk --list` (also from a lone copy of the folder).
2. Frame sweep: source `run.sh`, set `HOME` to a fake path, feed `scan_apply`
   with `V|`/`M|`/`I|`/`P|` fixture lines, set `K_*`/`CP_*` by hand, feed
   `x_line` with `E|`/`N|`/`Z|`/`O|` lines, fill `G_*` and `D_*`, then per
   sheet `build_list` + `render` at widths 40–200 × heights 8/16/24/40 × 3
   color depths × plain/help/settings/search/no-results/toast/busy/last/mid/
   progressive (`…`, running searches)/empty; replay with the scratchpad
   `check_frames.py`.
3. Scratch-tree suite (`HOME` and every path inside a scratch folder,
   `bg_start` stubbed to fail so jobs run in the foreground, `trash_cmd`
   stubbed to a scratch "trash", cache commands stubbed on `PATH`): sizes,
   progress lines, memo, drill/up, guards, delete (n / trash / typed yes),
   excludes, large, duplicates (hard link, a copy changed after the scan),
   cache clean (`cmd`, `rm`, `old:N`, refused `~/.cache`), jump, labels.
4. Linux: the same suite in throwaway Debian (GNU) and Alpine (busybox)
   containers with the repo mounted read-only, plus a real `apt-get clean`
   after `apt-get install --download-only` and a stub `journalctl`.

**Latest results (2026-12-02, Windows 11 Git Bash bash 5.3; Debian
stable-slim and Alpine for Linux):** syntax, `check-theme`, portability and
CRLF greps clean; `--help` 16 lines; `--list` rc 0 on Windows (2 volumes,
13 caches; ~3 min, almost all of it `du` of a large temp folder) and in both
containers; scratch suite 95/95 (Windows), 86/86 (Debian), 86/86 (Alpine);
live Debian 9/9 (apt 7.7M freed and reported, journal vacuum with the asked
span, bad span cancelled); frames 7,260 (and 440 more on the final code), 0 failures; render 33–62 ms per
frame at 120×40 (no forks).

**Task 3 (2026-12-03):** the volume "used" and folder "share" rows use
`det_meter_row` (`lib/tui.sh`, as proc does): the meter is at most 20 cells
(was 24) and the number is in the muted color (was the text color); the
local `det_meter` is gone. Frames (quick sweep): 440, 33 differ — only
those two rows — 0 layout failures.

## Known limitations

- `du` on Windows is slow on big trees (forks cost ~1 s there); `--list`
  measures every cache in the foreground, so it can take minutes.
- File sizes on EXPLORE are bytes; folder sizes are `du` blocks. A folder's
  total is the sum of its children, so it can differ a little from the
  parent's `du` of it (the parent keeps its own number).
- Leaving the TUI (any confirm, view or prompt) stops the running job; it is
  queued again, so a long LARGE or DUPES search starts over afterwards.
- Duplicates are grouped by size + CRC (`cksum`); the byte-by-byte `cmp`
  happens only right before a copy is removed.
- Browser caches are emptied even if the browser is open (it is told to
  close it first); files in use on Windows stay and the toast says so.
- Not verified: macOS (Finder trash, APFS system volumes, `@libc` caches),
  the real Windows Recycle Bin and Explorer, `gio trash`, `docker builder
  prune` against a real engine, and a real TTY (mouse, `less`, live fill-in).

## Next step

One live run in a real terminal: Windows Terminal / mintty and macOS
`/bin/bash` 3.2. Drill into a big folder and watch sizes fill in, go up
(the folder stays selected), `d` a scratch file to the Recycle Bin / Trash,
clean a small cache (npm or pip) and check the freed toast, `O` on a
folder, LARGE and DUPES on a small folder, resize between full and compact.
