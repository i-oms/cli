# AGENTS.md: the `disk` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5i). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5i. The `disk` tool

Entry: `tools/disk/run.sh` (`./cli.sh disk`, or directly). Drawing number
`DSK-009`. Flags: `--list`/`-l` (volumes and the size of every known cache;
works from a lone folder — the catalog, parsers and size helpers are all
tool-local), `--check`, `--run-rule NAME` (for the scheduler), `clean RULE` (scriptable action),
`--help`/`-h` (the header). No TTY → `--list`. Env:
`DISK_ROOT` (EXPLORE's first folder, default `~`), `DISK_LARGE` (100M),
`DISK_DUPE_MIN` (1M), `DISK_JOBS` (parallel `du` runs, 4), `DISK_EXCLUDES`,
`DISK_BOOKMARKS`, `DISK_TMO` (`--list` only: seconds per cache `du`, default
20, `0` = no limit; `cache_job` runs the `du` under `watch_run` when
`CACHE_TMO` > 0 and prints `P|i|-2`, which `--list` shows as `not measured` — a
cache with several paths still adds the ones that finished to the total).
`DISK_RULES`, `DISK_STATE` (where the rules and the state live; no rule can be scheduled while one is
set), `DISK_CMP_MAX` (200000 entries per side), `DISK_HELD_WARN` (1G), `DISK_FORECAST` (tests).
`VIEW` is the sheet, or 7 while LARGE shows ENTRIES (`LG_ENT`): views are switched on `VIEW`.
The TUI measures without a limit (its sheet fills in live).

**Sheets** (`1`–`7`): volumes (`df -kP` + `mount` for type/options, `df
-iP` inodes on Linux; pseudo filesystems, size-0 mounts, macOS system
volumes, Docker's bind-mounted files and Git Bash's second `C:` row are
hidden until `p`; Windows rows show `C: /c` and explore `/c`), explore,
caches, large (or entries), dupes, held, rules. Detail graphs (DESIGN.md §5): a volume shows used / free
as a stack and every volume's use as bars; explore, caches and large show
the six largest entries as bars with the selection in accent (it takes the
last bar when it is not among them); dupes show kept vs wasted. `top_n`
ranks once per data set (cached on the joined values), never per frame. Each list row is name / status (size, `…`, `≥`
partial, `excluded`) / aux (share of the folder, cache kind, extension,
`xN` copies).

**One job at a time, queued.** `bg_start` cancels the running job, so jobs
go through `want_job`: a folder the user opens (`explore`) pre-empts
anything, the job the visible sheet needs pre-empts a hidden one, and the
interrupted job is queued (`JOBQ`) to start over; `lazy_job` starts CACHES,
LARGE and DUPES the first time their sheet is shown. `term_open` also stops
the job, so the tool leaves the TUI through `t_open`, which re-queues it.
Job output is read incrementally: `progress` keeps a persistent read
position on fd 9 (`read -u 9`) and carries a half-written last line
(`PROG_PART`) to the next tick, so each tick costs only the new bytes and a
partial record is never parsed (the old reader re-read the whole file from
byte 0, O(n²), and counted a partial line). `prog_reset` starts a job's
reader over, `prog_close` closes it; `job_finish` reopens the file and skips
the `PROG_N` complete lines already applied. EXPLORE streams: `explore_job`
prints the `ls -lniA` listing (`E|` lines), then runs `du -skx` for every
child folder, `PAR` at a time, each printing `Z|idx|kb|partial` when it
ends, so sizes fill in live. The order by size is `sort`ed inside the job
(`O|` line), never sorted in bash on the UI thread. Measured folder sizes
are memoised per path (`DM_<path>` variables holding `kb|partial|path`,
checked on read), so going back up — or into a folder measured as a child —
is instant; `R` drops the memo below and above the folder, a delete drops it
above. `x_total` keeps a `du` value over the children's sum (blocks vs
bytes).

**Caches** are a heredoc table in `run.sh` (`id|label|os|kind|paths|clean`,
documented above it; `caches.local.conf`, git-ignored, adds lines). Path
tokens: `~`, `@cache` (XDG), `@libc` (macOS `~/Library/Caches`), `@lapp` /
`@app` / `@temp` (Windows env paths through `upath`, fork-free), and
`@docker` / `@journal` / `@recycle` measured by `docker system df` (12 s
watchdog), `journalctl --disk-usage`, or not at all. `scan_job` measures
only volumes: caches are their own job (`cache_job [id]`), started lazily
when CACHES is first shown and again on `R`/`r` there, after a clean, or
when a job was interrupted there. It runs one `du -sk` per path, `PAR` at a
time, and prints `P|cp-index|kb` as each finishes (`CACHES_STATE`, `K_KB`
`…` until then), so the sheet fills in live; `kb_add`/`cache_clear`/
`caches_apply` fold the sizes in, and `--list` runs the same job in the
foreground (a long wait on Windows, where `%TEMP%` alone is 30 s+).
Cleaning prefers the tool's own command
(`cmd:`, root for `sys`/`journal` kinds); a missing binary falls back to
emptying the folder (`rm`, via `sh -c 'rm -rf -- "$1"/* …'`, shown as
`rm -rf -- '<path>'/*`) except for docker/journal/trash/system kinds;
`old:N` removes top-level entries older than N days (the user's own, off
Windows). Folders are emptied only when `safe_clean_path` allows it: a real
directory (no symlink), at least two levels below home (never `~/.cache`,
`~/.local/share`, `~/Library/Caches`, `AppData/Local` themselves), a temp
dir, or `/var/cache/*`. After a clean `caches` runs with `CACHE_ONLY` set,
so only that entry is measured again (the toast appears as soon as it
finishes, not after every other cache) and the toast reports the freed size.
The journal asks for the time span to keep (`7d`, `2w`,
`12h`; anything else cancels).

**Deleting** (`d`, EXPLORE and LARGE): `guard_path` resolves the folder part
physically (`cd -P`), compares with `nocasematch` on Windows and macOS
(`cd -P` keeps the typed case, so `/c/windows` is `C:\Windows`; the same in
`safe_clean_path`), refuses a folder that holds a mount point, and refuses `/`, drive roots, mount points, the home
folder and its ancestors, the toolbox (and inside / above it), the main home
folders (Desktop … `.config`, `.local`, `.cache`), anything in `~/.ssh` or
`~/.gnupg`, system folders (`/usr`, `/etc`, `/var` except temp, `/System`,
`/Library`, `C:\Windows`, `Program Files`, `ProgramData`, …) and shared
tops (`/home`, `/Users`, `/tmp`, …). The trash comes first (`gio trash`,
`trash-put`, `trash`, macOS Finder via `osascript`, the Windows Recycle Bin
via PowerShell `Microsoft.VisualBasic.FileIO.FileSystem`); permanent
deletes of more than 1 GB or of an unmeasured folder need `yes` typed;
success is judged by the path being gone. **Duplicates**: same size, one
path per inode (hard links are not waste), then `cksum` in batches of 100,
grouped by size + CRC, top 300 (`DP_CAP`; `+` doubles it and searches again, as it does
`LG_CAP`, 500, for large files) by wasted space; "keep one" checks every
other copy with `cmp -s` against the kept one right before removing it.
**Excludes** (`x`): `excludes.conf` (git-ignored); excluded folders are not
measured, hidden on EXPLORE (`X` shows them) and pruned from LARGE/DUPES
`find` runs. Keys: `o` stays the Enter alias and `u` "uninstall", so jump is
`J` and up is `Backspace` (or `Enter` on `..`); `O` opens or views the selection.

**Growth.** `explore_job` hands the sizes it measured itself (never partial ones) to `sizes_job`, which
keeps `state/sizes.tsv` (time, KB, encoded path; 10 per folder, at least 6 h apart) and prints
`G|idx|KB|seconds` against the oldest kept size. "Full in N days" is not computed here: `scan_forecast`
reads `tools/metrics/state/forecast`, only when younger than 3 h and with a fit of 50 or more.
`scan_quota` asks `quota` only when a mount option says quotas are on.

**Held** (deleted files still open): `HELD_SH` reads `/proc/*/fd` on Linux, `lsof +L1` elsewhere; one row
per file, all its holders in `HO_BY`. `S` looks as root. `O` opens docker or services for a file held by a container or a unit,
else proc, on that row (`JQ`); on a volume storage, on its device, pool or drive letter. Nothing is ever truncated or killed here. Windows has no such files.

**Entries** (`I`): `find -xdev` counted per direct parent folder in awk, the top ones kept.

**Rules** (`rules.conf`, git-ignored: `name|days|pattern|files|size|folder`). The riskiest part; keep all of:
- `rule_ok` (absolute, no `|`, `.`, `..`, trailing `/`; 1 day or more) and `rule_guard`: the list of `d`, plus no
  link as the folder, no home folder or its main folders (`HOME_MAIN`), nothing that holds a mount point
  (`MNT_ALL`, since `df` hides a second mount of one device). Unreadable mounts = refused.
- `rule_find`: `-xdev`, regular files only, `.ssh .gnupg .git .svn .hg` and the excludes pruned, `-mmin` and
  `-cmin` (BusyBox: `-ctime`), so a freshly unpacked or replaced file is new whatever its date says.
- Over the file or size limit nothing at all is removed (exit 2).
- `rule_batch` enters each folder with `cd -P`, which must be the listed path, then tests inode, size, date
  and age again right before `rm`. What changed stays and is counted (exit 1).
- Without a writable `state/removed.log` nothing is removed.
- Unattended (`--run-rule`) only when `state/NAME.ok` holds the exact line that was previewed and
  confirmed (`t`); any edit asks again. One run at a time (`ut_lock`). Tag `cli-toolbox-disk-NAME`.

**Files.** `W` runs `chown -h`, and inside folders `chown -hRP`, after counting what is inside; hard links are
pointed out. `D` compares names, types, sizes, link targets, then contents with `cmp` if asked. `H` is the
SHA-256. `i` also makes a link.

**`--check`:** volumes and inodes, `deleted` (`na` unless root, when nothing large was seen), `rule:NAME` (warn:
last run failed, or scheduled but not confirmed as it is now).

Verified (2027-01-02, Debian 12 in tmux and Alpine with bash 3.2): held files against real open ones and the
`lsof` parser; growth, forecast and quota parsers on recorded text; each new action done, refused, with
dry run and read-only; rules with odd names, links swapped in, files written, replaced and removed
between list and removal, limits, excludes, a real crontab line run with cron's environment. Age by
`-cmin`: removal with the real `find` under `faketime +40d` (links, `.git` and other names stayed). Frames: 0 failures (`--quick`). `--list` on Windows: 1.5 min.
Not run: macOS, Task Scheduler, a file system with quotas on, a real TTY.

Limits: a rule cannot clean `/var/log` or anything else below `/var` except `/var/tmp`, since the list of `d`
refuses it (logrotate's job). `HELD` needs root to see other users' programs.

Verified (2026-12-02): `--list` on Windows (real volumes and 13 caches,
read-only; ~3 min, mostly `du` of a large temp folder) and in Debian/Alpine
containers; scratch-tree suite 95/95 on Windows Git Bash, 86/86 on Debian
(GNU) and 86/86 on Alpine (busybox) — sizes, progressive lines, memo, drill
and up, guards (`/`, `~`, the repo and its parent, `/usr`, `/etc`, `/tmp`,
`~/.ssh`, `~/Documents`, `C:\Windows`, `Program Files`, drive roots),
trash (stub) / permanent / typed yes, excludes, large search, duplicates
with a hard link and a copy changed after the scan, cache clean with stub
commands, `rm` and `old:7` modes, a refused `~/.cache`, jump, labels; live
Debian: real `apt-get clean` (7.7M freed and reported) and a stub
`journalctl` vacuum. Frames: 1086, 0 failures. Not verified: macOS
(APFS volumes), the real Windows Recycle Bin and Explorer
(never run on this machine's files), and a real TTY.

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. Free space, inodes and mount point of a
volume; share, date and folder of a file.
