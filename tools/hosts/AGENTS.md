# AGENTS.md: the `hosts` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5h). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5h. The `hosts` tool

Entry: `tools/hosts/run.sh` (`./cli.sh hosts`, or directly). Drawing number
`HST-008`. Flags: `--list`/`-l` (plain tables: entries, groups and runs,
problems, missing defaults; exit 1 when the file is missing or unreadable),
`--help`/`-h` (header lines 5–20). No TTY → `--list`. Env: `HOSTS_FILE`
(the file to manage; default `/etc/hosts`, Windows
`$SYSTEMROOT/System32/drivers/etc/hosts` as a `/c/...` path),
`HOSTS_BACKUPS`, `HOSTS_PROFILES`. **Tests must always set `HOSTS_FILE` to a
scratch file** — never write this machine's real hosts file.

**Actions without the TUI** (`cli_verb`, docs/dev/dispatcher.md): `add ADDRESS
NAME`, `remove` / `on` / `off NAME [ADDRESS]`, `profile NAME`, `flush`. `on` /
`off` fall back to a group of that name. The flush offer after a write is
`confirm_extra` (no).

**Sheets** (`1`–`4`): entries (one row per host name; folded rows; problem
lines), groups (marked blocks `# >>> group NAME` … `# <<< group NAME`,
the toolbox's marked-block style), profiles (`profiles/<name>.hosts` +
`profiles/index.conf` = `name|epoch|names|when|note`; "matches the hosts
file" via one `cksum` of all profiles), system (file, DNS cache, default
entries, one row per backup in `backups/hosts-YYYYmmdd-HHMMSS`).

**Lossless model.** A disabled entry is the line with the tool's marker
`#~ ` in front (only that marker counts; ordinary `#` lines stay comments).
The scan is one `LC_ALL=C awk` pass (byte semantics, so the UTF-8 BOM test
works; POSIX awk only, `[ \t]` instead of character classes for old mawk).
Writes never go through awk: `hf_load` reads the lines in bash (a CR stays
inside its line, `HL_NL` remembers a missing final newline, `HL_EOL` is the
file's style for new lines), edits change lines by number
(`line_toggle` only adds/removes the marker; rewritten lines keep their
leading space, BOM and CR), and `hf_emit` prints the array back. Verified
byte-identical round trips: the real Windows file, the Windows and macOS
defaults, CRLF, mixed endings, BOM, no final newline, empty, 50k lines.

**Writes.** `commit_open` (in the open terminal) / `commit_quick` (in the
TUI when no root is needed): refuse when the file's `cksum` differs from the
scan's, back up into `backups/` (newest `BACKUP_KEEP`=10; no root needed, so
`/etc` stays clean), then `cp tmp → hosts` through `w_root` — `cp`, not `mv`,
keeps owner, mode and Windows ACLs and works on Docker's bind-mounted
`/etc/hosts` — and offer a DNS flush. Windows: writing the system file needs
an elevated shell (`nt_is_admin` = `net session`); `write_gate` refuses
before any form with that hint (Git Bash's `-w` is not trustworthy there).
Raw edits (`E`) edit a copy, compare the problem count before/after and ask
keep / edit again / discard. Group ops refuse an unclosed group.

**Import** (`I`) takes a file or an `https://` address. `http://` is refused,
and curl also refuses a redirect to it; the wget fallback has no portable
option for that.

**Big files.** The scanner sends whole arrays, not records: one
`A|NAME|v1<US>v2…` line per array (US = `\037`), and in the background job
each array goes to a file under `SCAN_DIR` that `scan_apply` slurps with
`$(<file)` and word-splits (`us_split`, `IFS=$'\037'`, `set -f`). Measured
on this host for 50k entries: `read` of a 1.4 MB line ~2 s (it works per
character), `read -a` on it ~1.4 s, `$(<file)` 17 ms, word splitting
56 ms. The ENTRIES rows are built by awk too (`R_*` arrays, file order), so
`build_list` copies them in bulk and search is an inline loop (~0.7 s per
keystroke at 50k rows, no `add_row` call per row). Groups over `FOLD_AT`
(300) names and long same-address runs of ungrouped lines (kind `run`, a
pasted block list) fold into one row that the scan does not expand at all;
`Enter` expands (`EXPANDED`, runs keyed `@<start line>`), `f` folds a group
again. 50k-line file: folded scan ~4 s in the background (mostly forks:
`net session`, `cksum`, `date`, awk), apply ~10 ms; expanded ~5 s + 1.5 s.

**Shared library `lib/net.sh`** (data only, guarded by `check-theme`):
`nt_flush_plan` (Windows `ipconfig /flushdns`; macOS `dscacheutil` +
`killall -HUP mDNSResponder`; Linux systemd-resolved, nscd or dnsmasq, else
"none"), `nt_resolve` (`getent ahosts`, `dscacheutil`, Windows `ping -n 1`
— it resolves through the DNS Client and so honours the hosts file), and
`nt_is_admin`. The tool runs the planned commands itself (`run_shown`,
`as_root`, `wcmd` so MSYS does not turn `/flushdns` into a path). **Lone
folder:** `--list` works without `lib/` (it only says the flush method is
unknown); the TUI needs `lib/tui.sh`, `T` and `F` need `lib/net.sh`.

**Detail pane** (U1). On / off names are a stack (all one way: a plain
row) for a group, a folded group or run, and the whole file on SYSTEM. A
group lists its entries (`ip name`, `(off)` marked, 40 max) found by a
binary search on `E_LN` from the block's first line, so it costs the
same at 50k lines; folded groups are not expanded. The largest groups
(`G_TOP`, ranked once per scan in `hs_rank_groups`) are bars on a group
(selection in the accent) and on the hosts-file row; a profile shows the
names per saved profile. No new data or forks.

Verified (2026-12-02): round trips above; 64/64 action checks on scratch
files (toggle with the rest byte-identical, BOM and missing final newline
kept, add / conflict add disabling the old line / add into a group and a new
group, invalid input refused, edit, fix a problem line, remove a name and a
line, move in and out of a group, split, group on/off/rename/remove keep and
delete, import 400 names → folded group, replace, append, invalid names
counted, profiles save/apply/delete, backups capped at 10 and restored, a
file changed behind the tool's back is not overwritten, raw edit unchanged /
kept / discarded, default entries inserted after the header, flush, resolve
job, CRLF add, run fold/toggle/remove, expand); live in `alpine:3` on its
real `/etc/hosts` 24/24 (root direct, a NOPASSWD sudo user — owner and mode
kept —, a user whose sudo needs a password: refused, file unchanged; and
without sudo: refused with the reason; `getent` sees each change; dnsmasq
detected and flushed); Windows: the real file read-only (`--list`), every
write and the flush refused up front without elevation, file unchanged.
Frames: 5,978, 0 failures. Not verified: macOS (`dscacheutil`,
`mDNSResponder`), systemd-resolved and nscd flushes, an elevated Git Bash
writing the Windows file, a real TTY.

**List columns:** the scanner's row holds name, address, dot code and group;
`row_cols` (DESIGN.md §5 "List columns") adds the state word, comment and
line for the visible rows only, so a 50k-entry file costs nothing extra. The
fixture rows (`fr_r_add`) must keep the scanner's shape: the address, not the
state word, is the second column.
