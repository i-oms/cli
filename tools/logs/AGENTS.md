# AGENTS.md: the `logs` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5s). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5s. The `logs` tool

Entry: `tools/logs/run.sh` (`./cli.sh logs`, or directly). Drawing number
`LOG-019`. Flags: `--list`/`-l` (plain tables: every source with size,
rotated copies, last write and error counts, the most repeated error and
warning messages, logrotate stanzas, journald limits, saved searches; exit 1
when no source is found), `--check [NAME…] [--quiet] [--json] [--notify
CHANNEL]` (flags read by `ck_begin`; counts the named or all saved searches
without a terminal, one line each `NAME: N matches in WINDOW (threshold T)
ok|OVER`; exit 1 when a count is over its threshold, else 2 for an unknown
name or a bad line, 3 when a search had no usable source, 0), `--help`/`-h`
(header lines 5–21). No TTY → `--list`. All three work from a lone copy of
the folder: everything above the "The TUI" banner in `run.sh` is
library-free (`lg_*`), with `[[`-guarded one-line stand-ins for `dt_civil`,
`dk`, `ut_tmo` (no watchdog) and `nt_nopc`. Env: `LOGS_DIRS` (`:`-separated
folders to scan instead of the defaults; `C:/x` and `C:\x` accepted on
Windows), `LOGS_WATCH`, `LOGS_SEARCHES`, `LOGS_INCIDENTS` (the conf files),
`LOGS_STATE` (positions of "new" searches, default `state/`),
`LOGS_TAIL` (events a block of the event log, 500), `LOGS_SCAN_MB` (how much of the end of
each file the error scan reads, 16), `LOGS_DEPTH` (folder depth, 3),
`LOGS_BIG_MB` (amber size and the typed-word threshold, 100),
`LOGS_EXPORT_DIR` (default `~/log-exports`), `LOGS_CHANNELS` (Windows
channels, default `Application,System,Security,Setup`), `LOGS_JOURNAL_MAX` /
`LOGS_EVENT_MAX` (entries read per error scan, 20000 / 5000),
`LOGS_NO_DOCKER`, `LOGS_NO_JOURNAL`, `LOGS_BACKEND` (`linux`|`macos`|
`windows`), `LOGS_ROTATE_CONF` / `LOGS_ROTATE_D` / `LOGS_JOURNALD_CONF`
(config paths), and for tests `LOGS_FIXTURES` (a folder of recorded command
output, `has-<cmd>` files say which commands "exist"), `LOGS_NOW`
(`YYYY-MM-DD HH:MM:SS`) and `LOGS_TZ` (`+0530`).

**Sources** (one row model, `S_*` arrays; `S_KEY` = `kind:id` is also the
key saved searches store): `file:/path` — every file below the roots
(`/var/log`; macOS also `/Library/Logs`, `~/Library/Logs`; Windows
`%SYSTEMROOT%\Logs`) and the `watch.conf` entries (`path|label`, a file or a
folder; a watched file is listed even before it exists), rotated copies
folded into their live file (`name.N`, `name-YYYYMMDD[-N]`,
`name.YYYY-MM-DD`, `.old`/`.prev`/`.bak`, each optionally `.gz .bz2 .xz .zst
.Z`; a live file may be missing while its rotated copies remain); binary
names (`wtmp`, `*.journal`, `*.evtx`, `*.etl`, `*.db`, `*.xml`, …) and
`journal/` folders are skipped. `journal:` (all units) and `journal:UNIT`
(from `journalctl -F _SYSTEMD_UNIT`, at most 400; the journal counts as
present when it reports its disk usage, since entries written without a unit
name none). `docker:NAME` (from one `docker ps -a` + one `docker inspect`
for log driver, `max-size`/`max-file` and the log path). `event:CHANNEL`
(`wevtutil gl`/`gli`; a channel that answers "Access is denied" is listed as
`no access`). `kernel:` (Linux: the journal's
`_TRANSPORT=kernel`, else `dmesg -r` with the start time from `/proc/uptime`).
`oslog:` (macOS `log show` / `log stream`).

**Data path — two background jobs, chained.** `scan_job` lists everything
(lines with `\037` as the field separator, documented above `lg_channels`):
one `find … -exec ls -lnLd {} +` per root through one awk (`LG_LS_AWK`:
size and mtime from `ls` — no `stat`, whose flags differ per OS — rotated
siblings grouped, a `sort` for the order), the journal/docker/wevtutil
probes side by side, the logrotate config (`logrotate.conf` + its
`include`s: per-stanza frequency, `rotate`, `compress`, `size`, `maxage`,
`dateext`, with the file's defaults inherited), journald's
`SystemMaxUse`/`SystemKeepFree`/`MaxRetentionSec`/`Storage` (conf + drop-ins)
and the size order of the SPACE sheet (`o|` line: the UI never sorts). Then
`errs_job` counts errors and warnings of the last hour and 24 h for every
source in **one awk** (`LG_AWK`, `op=scan`): the last `LOGS_SCAN_MB` of each
file (small readable files through one `awk` reader for all of them —
`LG_CAT_AWK`, a fork per file was ~1 s each on the busy Windows host; big
ones `tail -c`; plus a sibling rotated within the day), `journalctl -p
warning --since "24 hours ago" -o json` once for all units (`LG_MAP` maps a
unit to its row), `docker logs --since 24h --tail 20000` per running
container (at most 16) and one `wevtutil qe … /f:RenderedXml` per readable
channel, all in parallel. Sources are separated in the stream by marker
lines carrying a per-run random nonce (`lg_mark`), so a log line can never
switch the source. The awk reads syslog, ISO, nginx/apache access and error,
bracketed-epoch, JSON lines (`time`/`ts`/`@timestamp`, `level`/`severity`,
`msg`/`message`), journald JSON, wevtutil XML and macOS compact lines; a
line without a time stamp inherits the previous line's, else counts as
"undated" (kept in searches, counted as 24 h, flag `u`). Severity comes from
the format's own field, else from keywords; access-log 5xx = error, 4xx =
warning. Messages are normalised (numbers, hex, uuids, addresses → `N`,
`<hex>`, `<id>`, `<ip>`) and grouped; output `C|` (counts per source) and
`T|` (count, source, level, first/last seen, the message and two examples),
sorted by `sort` so the most repeated message comes first. POSIX awk only
(verified on gawk, mawk and busybox awk). Render reads arrays only.

**Untrusted text.** Log lines are other programs' input. The awk's `clean()`
turns every control character into `?` before a line reaches a job result,
and everything printed in the open terminal goes through `lg_clean` (`tr`),
so an escape sequence in a log cannot move the cursor, set the title or fake
a prompt. `watch.conf` and `searches.conf` are parsed and validated,
never executed; a bad line stays listed with its reason and is never run.

**Sheets** (`1`–`6`): sources (grouped: WATCHED, FILES, JOURNAL, DOCKER,
EVENT LOG, UNIFIED LOG; status = size or state, aux = errors / warnings of
the last hour, `…` while counting), errors (BY SOURCE, then TOP MESSAGES —
`Enter` on a source pages its warnings and errors of the last 24 h, on a
message shows count, first/last seen and two examples), space (every source
by size including rotated copies; amber over `LOGS_BIG_MB` or a `json-file`
container without `max-size`, coral over 1 GiB), searches (saved searches
with their last count, then INCIDENTS, index 100000+), access and shipping
(below). ERRORS has a HARDWARE group first: kernel lines that `hwerr()` knows
(MCE, EDAC, I/O and ATA/NVMe errors, link down, PCIe), `H|` instead of `T|`
from the scan. Marks (`Space`, `a`, `Esc`) on sources only, by
`S_KEY`.

**Detail pane graphs.** The scan awk also returns, per source, the lines
of the last 24 h and the errors and warnings per hour of it (`C|` fields
9–11 → `S_L24`, `S_HE`, `S_HW`: 24 counts, oldest first, empty when the
day had none; same pass, no extra fork). The errors block (`det_sub`)
draws `errors/h` and `warn/h` sparklines and, when the source sends more
than problems, a `by level` stack (error / warning / other). A file shows
its live file and rotated copies as bars on one scale (accent = live,
"gz" when compressed; from `S_ROT`, at most 12 rows); the SPACE sheet
shows the six largest sources (live + rotated) with the selection in
accent. A top message shows its share of the source's errors (or
warnings) of the day, the message, and the first and newest examples. A
saved search puts its last count on a ruler against its threshold.

**Reading.** `Enter` opens the whole log in the viewer at its newest line and
reads older blocks as you scroll: files by byte offset (`page_file`), the journal
by cursor (`page_journal`), docker by time stamp (`dk_log_blocks`), the event log
by record number (`lg_event_blocks`, `LOGS_TAIL` events a block), macOS by time
window (`lg_os_blocks`; backwards only, `g` is refused). `f` in the viewer follows
live. `v` lists the rotated copies and opens one (compressed ones are unpacked
for the view, at most 256 MB). `f`/`L`
follow (`tail -F`, `journalctl -f`,
`docker logs -f`, `log stream`; the event log has no follow, so
`follow_events` asks every 2 s for records after the last `EventRecordID`),
`F` search and `D` export over the marked sources or the selected one: text
or regex (awk ERE, checked with bash `=~` first), case, a time window
(`30m 1h 2d 1w`, `today`, `yesterday`, a date, `2026-12-10 10:00..11:00` —
an end without seconds includes that minute — or `all`), a severity floor
(`any info notice warn err crit`). One `lg_find_run` feeds every source
(rotated copies too, unpacked by suffix; a copy last written more than a day
before the window is skipped; journald and docker get `--since`/`--until`,
the event log an XPath time and level filter) through the same awk; with
several sources each line is prefixed `name: `. The result is paged
(the viewer, `page`) and can be saved; an export is written to `<file>.part` and
renamed, never over an existing file. `F` then offers to keep the search.

**Saved searches** (`searches.conf`, git-ignored):
`name|sources|mode|window|severity|threshold|pattern` — pattern last, so it
may hold `|`; sources `;`-separated keys; mode `text|text-cs|regex|
regex-cs|json|json-cs` (json: conditions `k=v != ~ >= <= < >`, all must hold);
window relative only (`N[mhdw]`, `today`, `all`) or `new`; the threshold may
carry `,notify=CHANNEL,quiet=MINUTES`. `Enter` runs
and pages, `T` counts in the background (`JOB=count`), `i`/`e`/`d` write
through `conf_put` (a temp file + `mv`; an edit or delete is refused when
the line changed since it was read). Counts survive a reload by name.

**"New since the last check"** (window `new`, `lg_new_*`). `state/NAME.pos`
(0600, temp + `mv`, under `ut_lock`) holds a position per source and is written
only after the count is done: a run that is stopped repeats, it never loses.
A file is known by inode plus the sums of its first and last 256 bytes before
the offset; after a rename, compression or copytruncate the unread rest is
looked for in the siblings, then later siblings and the live file are read
whole. No match = "unread lines may be lost" is said. A file that changes
while it is read is read again (3 times). An unfinished last line waits.
Journal: cursor; docker: last time stamp + how many lines had it; dmesg: the
same + boot id; event log: record number; macOS: the time. The first check
counts nothing. `T` and `Enter` look without moving the position; a dry run
and read-only mode neither move it nor send.

**Alerts and schedule.** `lg_alert` sends through `lib/notify.sh`: count,
sources and how to look, never a log line. Matches held back (quiet time here
or in the channel, a failed send) go into the next alert. `A` puts
`--check --quiet NAME` under the tag `cli-toolbox-logs-NAME` (`lib/sched.sh`);
deleting a search removes schedule and position, renaming a scheduled one is
refused.

**Rate.** `C|` fields 12–15: lines and errors per minute of the last hour (20
steps), a spike (≥ 5 errors or ≥ 20 lines, and ≥ 4 × (median + 1)), the field
names of a JSON log. `m` charts 1 h to 30 days in 60 steps (`op=rate`).

**Following several sources** (`lg_follow_many`): one `op=key` awk per source
writes `time|name|line` into a FIFO, a tick per second lets the merger sort
what came in. Live pipes use `lg_live` (mawk needs `-W interactive`) and flush:
`tr` would hold lines back. The helpers are killed with their children at the end.

**Access logs** (sheet 05): sources whose lines are mostly access lines (flag
`a`) or whose name holds "access"; the last 24 h through `lib/access.sh`
(contract at its top), read when the sheet opens. Query strings are cut.
**Shipping** (sheet 06, read only): rsyslog, syslog-ng, promtail, alloy, vector,
fluent-bit, filebeat — targets from their configs (`LG_SHIP_AWK`; passwords and
query strings never leave that awk), process state, last error of the week.
**Incidents** (`incidents.conf`, `name|from|to|sources|note`): `B` makes one,
`Enter` shows all sources in time order, `D` writes one 0600 `.tar.gz`.

**Limits** (`e` on SPACE, Linux). A log file: a rule in
`/etc/logrotate.d/cli-toolbox-PATH` from a form; one that was written by others
opens as a copy in the editor. Both are tested with `logrotate -d` first; a
folder that is not root's alone gets `su OWNER GROUP`. The journal: a drop-in
`journald.conf.d/50-cli-toolbox.conf`. Docker: `daemon.json` through
`LG_DJ_AWK` (strict JSON check, other members kept as written) and `dockerd
--validate`. `sys_put` shows the difference, asks, refuses when the file changed
meanwhile and writes with a copy in `backups/`; a restart is always a question
of its own.

**Changes are guarded.** Every one runs in the open terminal through
`run_shown` (the exact command, `sudo` shown when `w_root` will add it) after
a confirmation. `lg_guard` allows a path only when it is a regular file (not
a symlink — container images link logs to `/dev/stdout`) whose folder,
resolved physically with `cd -P`, lies inside a scanned root or a watched
folder, or is a watched file or one of its rotated copies (case-insensitive
on Windows and macOS). `x` empties a live file in place (`sh -c ': > "$1"'`,
so the writer keeps its handle and owner/mode stay; the word `empty` over
`LOGS_BIG_MB`). `d` on SPACE deletes rotated copies last written more than N
days ago (a fresh listing, never the live file; the word `delete` for 1 GiB
or more than 20 files). `z` gzips one rotated copy (warns when it was
written within the hour). `R` runs `logrotate -f` on the config file whose
stanza covers the file. `c` is `journalctl --vacuum-time=` (`12h 7d 2w`) or
`--vacuum-size=` (`500M 2G`): anything that does not parse cancels, and the
word `vacuum` is always required. Docker container logs are not emptied
here (the docker tool's `x` does that inside the engine's VM); the sheet
flags the missing limits instead. `S` (`sudo -v` in the open terminal, then
`sudo -n` for listings and reads, as in ports) shows root-only folders and
every unit's journal; `S` again goes back. On Windows the Security channel
needs an elevated shell.

Verified (2026-12-11): fixture suite (syslog, nginx access/error, JSON
lines, CRLF, escape sequences, undated lines, rotated `.1`/`.gz`/dated
copies, journald JSON, docker, logrotate, a forged marker line) 156/156 on
Debian 12 (mawk, bash 5.2) and Alpine (busybox, bash 5.3) and on Windows Git
Bash (gawk); actions on scratch files 121/121 on both Linux images (empty,
typed-word thresholds, delete rotated by age, compress, export `.part` →
rename and no overwrite, searches over marks, saved-search add / edit /
delete / stale-file refusal, `--check` exit codes 0/1/2/3, watch add /
unwatch, the guard: symlink, outside folder, `..`, a look-alike name,
vacuum and logrotate command lines through recording stubs, view / follow /
details output free of escape sequences); events 80/80 (real background
scan → error scan → count chain, sheets, headings never selected, search,
marks, refusals, mouse); a real journald in a Debian container 18/18
(`-o json` counts, `--since @epoch`, `-p`, `--check`, a real
`--vacuum-size` and `--vacuum-time`); a NOPASSWD sudo user 28/28 (root-only
file listed unread → `S` → counted, searched and viewed through `sudo -n`,
emptied with owner and mode kept, a real `logrotate -f`, compress, delete);
Windows 11 Git Bash 34/34 (the real event log read-only: 4 channels,
Security `no access`, newest events, level and time filters, the follow
step; scratch files: `C:\` paths, case-insensitive guard, empty, delete,
export); macOS backend on recorded-format fixtures 15/15. Frames: 15,280
(86 widths 40–200 × 13 heights 8–50 × 4 sheets × states × 3 color depths),
0 failures. Not verified: a real Mac (`log show`, BSD `ls`/`find`/`tail`,
`/bin/bash` 3.2), a journal under a real systemd (units, the user-only
"limited" view, `sudo` for other units), `docker logs` time filters against
a Linux engine with the json-file path readable, an elevated Windows shell
(Security channel), `wevtutil` in a non-English Windows (the XML is
language-neutral, the rendered message is not parsed), a real TTY (`less`,
`tail -F` with Ctrl-C, the 2 s event follow loop).

Verified (2027-01-02), throwaway Debian 12 and `bash:3.2` containers and Git Bash:
"new" on files 33/33 on each (append, half line, rename, copytruncate, gzip,
three rotations, emptied, no live file, same text, NUL, 70 KB line, dry run,
read-only), a real journald, recorded docker and dmesg lines, the real Windows
Application log (read only); the schedule through a real crontab and its line run
as cron would; alerts held and sent; the merged follow with Ctrl-C and no process
left; rules made, edited and refused with the real logrotate; `daemon.json` 19/19
and `dockerd --validate`; shipper configs; the TUI driven through tmux. Not
verified: journald's and docker's real restart (a stand-in `systemctl`), a
schedule in Task Scheduler, `log show` positions on a Mac, `dmesg` of a real host;
in the limits forms: a broken rule refused by `logrotate -d`, the "changed
meanwhile" refusal, and declining, dry run and read-only for the journal and
`daemon.json` (they share `sys_put` with the rule form, where those three ran);
deleting a search that still has a schedule.

Limitations: "new" cannot see lines that were written and removed between two
checks; `dmesg -w` is needed to follow the ring buffer (busybox has none); a bare
number at the end of an Apache line (`%D`, `%T`) is not read as a time. The error
scan reads the end of each file (`LOGS_SCAN_MB`) and
the newest 20000 journal / 5000 event entries, so counts on a very busy
source are a lower bound for 24 h; syslog lines carry no year and no zone
(the current year, local time; a date in the future is taken as last
year); severity of free-form lines is a keyword guess; a file search with a
window still reads the whole live file (only rotated copies are skipped by
age); the first scan takes 10–40 s on a loaded Windows host (about 25
process starts, in the background); docker sizes are known only where the
engine's log file is readable from the host (not on Docker Desktop);
`logrotate -f` on one included file does not apply `logrotate.conf`'s
defaults (said on screen).

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. Errors and warnings per window, age, rotated
files and size limit.
