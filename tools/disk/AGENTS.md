# AGENTS.md: the `disk` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5i). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5i. The `disk` tool

Entry: `tools/disk/run.sh` (`./cli.sh disk`, or directly). Drawing number
`DSK-009`. Flags: `--list`/`-l` (volumes and the size of every known cache;
works from a lone folder — the catalog, parsers and size helpers are all
tool-local), `--help`/`-h` (header lines 5–20). No TTY → `--list`. Env:
`DISK_ROOT` (EXPLORE's first folder, default `~`), `DISK_LARGE` (100M),
`DISK_DUPE_MIN` (1M), `DISK_JOBS` (parallel `du` runs, 4), `DISK_EXCLUDES`,
`DISK_BOOKMARKS`.

**Sheets** (`1`–`6`): volumes (`df -kP` + `mount` for type/options, `df
-iP` inodes on Linux; pseudo filesystems, size-0 mounts, macOS system
volumes, Docker's bind-mounted files and Git Bash's second `C:` row are
hidden until `p`; Windows rows show `C: /c` and explore `/c`), explore,
caches, large, dupes, files (the file manager, below). Detail graphs (DESIGN.md §5): a volume shows used / free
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
`J` and up is `Backspace` (or `Enter` on `..`); `O` opens the file manager.

**FILES (sheet 06, the file manager).** Its own folder (`FM_DIR`, first
EXPLORE's) and its own job `files` (`files_job`: one `LC_ALL=C ls -lniA`,
`-t` for the date sort; `F|type|mode|uid|gid|bytes|date|link|hidden|name` lines and
an `O|` order made by `sort` inside the job — name / type `sort -f`, size
`-k1,1nr` — so the UI never sorts). `explore` and `files` both pre-empt
other jobs (`want_job`), and the one they interrupt is queued again. Folders
(and links to folders, `FM_ISDIR`) list first; dot entries, and on Windows
entries with the hidden or system attribute (`win_attrib`: one `attrib /d`
beside `ls`; its names come in the ANSI code page, so a non-ASCII name is
matched as a pattern), only with `.`. The job also prints `U|uid|name` /
`W|gid|name` for ids the UI has not cached (`_UN_*`/`_GN_*`; the user's
own, `getent` or `/etc/passwd`/`/etc/group`, `id -un`, Git Bash
`mkgroup -c`), so the owner shows as a name. **One `ls -l` reader**
(`ls_read` → `ls_entry` → a callback per job, shared by EXPLORE, FILES,
LARGE and DUPES): a line that does not match `LS_RE` continues the
previous name (GNU/BSD print a line break as is), and a name holding `?`
is matched back to the file on disk (`ls_real`: a byte glob, by inode when
several look alike), because busybox prints control characters and, under
`LC_ALL=C`, every non-ASCII byte as `?`. Names travel escaped on the
job's lines (`nm_enc` / `nm_dec`: `\\`, `\n`, `\r`) and are drawn with
control characters as `?` (`vis_name`); DUPES sums a path with a line
break on its own.
Marks (`Space`/`a`/`Esc`) are FILES only: `item_key` is the name with
spaces turned into `\x1f`; every action takes the marks, else the
selection (`fm_targets`). Changes run in the open terminal through
`run_shown` + `w_root` (`as_root` for a move whose source folder is not
writable, a chmod of a file the user does not own): `i` `mkdir`/`touch`,
`n` `mv` (a case-only rename of the same file is allowed), `e` the lib's
`edit_file`, `C` `cp -Rp` to `keep_both`'s free name (`name (copy).ext`,
`(copy 2)`, `.tar.gz` kept whole), `y`/`m` fill `CLIP` + `CLIP_MODE`, `P`
pastes (a file clash asks overwrite / keep both / skip, a folder clash
merge / keep both / skip, a capital for the rest; a file and a folder of
the same name always keep both; overwrite removes the old file first;
merge is `cp -Rp src/. dst`, and for a move the source goes only after a
complete copy; a folder is never pasted into itself; a move empties the
clipboard). Copies and moves (and `C`) go through `fm_xfer`: when no root
is needed the command runs in the background with a `du` of the target
each second (`X of Y (N%)`), Ctrl-C stops it and removes an unfinished new
copy; with root it runs as is. `d` `fm_delete` (one `choose_removal` for all, a folder
needs `yes` for a permanent delete), `A` `chmod` (octal or symbolic,
`-R` asked; refused on Windows), `z` `tar -czf|-cf OUT -C DIR ./name…` or
`zip -qr` in `DIR` (`ZIPC`), else bsdtar `-a -cf` (`bt_find`: `bsdtar`,
macOS `tar`, Windows `System32/tar.exe` with Windows paths); a failed pack
leaves no file, `Z` into a new folder (`tar -xzf|-xf`, `unzip -q -d` else
bsdtar `-xf`, `gzip -dc` for a lone `.gz`), `O` opens a file with its app, `Y` `ut_clip` (`lib/util.sh`).
Move, rename and delete sources pass `guard_path`; names pass `ok_fname`
(no `/`, `.`/`..`, line breaks; on Windows none of `\ : * ? " < > |` and no
trailing dot or space). `B` bookmarks the folder of EXPLORE or FILES
(`bookmarks.conf`, git-ignored), `J` lists them by number, `M` opens the same
folder on the other sheet. A change marks EXPLORE's listing of that folder
stale (`dir_changed`), so it is read again when shown.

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
`journalctl` vacuum. Frames: 7,260 (and 440 more on the final code), 0 failures. Not verified: macOS
(Finder trash, APFS volumes), the real Windows Recycle Bin and Explorer
(never run on this machine's files), `gio trash`, and a real TTY.

FILES verified (2026-12-09): the scratch-tree suite (every operation above,
guards, name clashes, odd names) 51/51 on Windows Git Bash and 53/53 in
Alpine (busybox) and Debian 12 (GNU) as a non-root user; 1,320 frames, 0
failures. Known limitations removed (2026-12-09): line-break, control and
non-ASCII names on all four listing sheets, owner names, Windows hidden
attributes, folder merge, copy progress with Ctrl-C, `.zip` via bsdtar —
suite 69/69 on Windows Git Bash (bsdtar zip, `attrib`), 71/71 in Alpine
without zip and 75/75 with zip/unzip, 79/79 in Debian 12 as a NOPASSWD
sudo user (zip, paste / rename / chmod / delete in a root folder) and
71/71 there with no zip tool; 1,680 frames, 0 failures. Not verified:
macOS (BSD `ls`, `cp`, `tar`/bsdtar), `O` on a file, and a real TTY.
