# AGENTS.md: the `health` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5t). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5t. The `health` tool

Entry: `tools/health/run.sh` (`./cli.sh health`, or directly). Drawing number
`HLT-020`. Flags: `--list`/`-l` (plain table of every finding, worst first;
read-only, records nothing; exit 0), `--check [NAME…]` (one line per finding
and a summary; exit 0 ok / 1 warning / 2 critical / 3 usage or cut short;
`--quiet` prints only warnings and criticals; a full run appends
`state/history`, rewrites `state/last` and feeds the notify hook; a run for
named checks records nothing), `--report [--md | --html | --prom]` (the last recorded run: plain, Markdown,
one static page, Prometheus text), `--trust` (confirm `custom.conf` from a terminal),
`--conf FILE` / `--custom FILE` / `--state DIR`, `--help`/`-h` (header lines
5–20). No TTY → `--list`. Env: `HEALTH_CONF`, `HEALTH_CUSTOM`,
`HEALTH_STATE`, `HEALTH_TMO` (seconds per probe, default 12; 60 on Windows),
`HEALTH_TAG` (the schedule's tag, tests), `HEALTH_BACKUP_STATE`,
`CERTBOT_DIR`, `ACME_HOME`, and for tests `HEALTH_OS` +
`HEALTH_FIXTURES=DIR` (replay captured command output), `HEALTH_NOW`,
`HEALTH_EUID`.

**Lib-free core.** Everything above the "The TUI" banner needs no library
(`hl_*` functions), so `--list`, `--check`, `--report` and the scheduler work
from a lone copy of the folder. `lib/util.sh`, `lib/dates.sh`, `lib/docker.sh`
have one-line `[[`-guarded stand-ins (`ut_tmo` without a watchdog, `dk`,
`dt_civil`, `dt_to_iso`); without `lib/ports.sh` the risky-ports check is
skipped with a note; without `lib/sched.sh` the SCHEDULE sheet explains.

**Sheets** (`1`–`5`): overview (one row per finding, worst first: critical,
warning, unknown, ok, muted; `p` adds rows that are off, hidden or not
applicable), checks (the catalog with its thresholds, and under each check
its overrides `>` and mutes `x`; bad lines of `checks.conf` at the end),
custom (your checks and the notify hook; bad lines), history (state changes,
newest first), schedule (ten fixed rows: scheduled check, interval, notify
hook, last recorded run, run now, last report, message rules, digest,
heartbeat, Prometheus file; then the maintenance windows, row index from
`IX_WIN`). On every sheet `M` starts a window; on 01 / 02 `B` links a runbook
and `O` opens the owner tool. Actions: `verbs=` in `tool.conf` (`cli_verb`).

**Data path.** `hl_collect [ids] [custom names]` is the one collector: the
start phase launches every probe at once through `hl_cap NAME cmd…` (output
in a temp file, status in `NAME.rc`, each under `ut_tmo`), and pure-bash
parsers print `M|id|instance|value|text|note|floor` lines between
`B|epoch|os|ids|names` and `Z|done` (plus `X` trust, `Y` OS name and kernel,
`S` schedule state and the `HN`/`HS`/`HE` history digest, one `awk` over
`state/history`). The TUI runs it with `bg_start` (`JOB=scan`), `--list` and
`--check` in the foreground. While a TUI scan runs, the footer shows
determinate progress (`BUSY_PCT`, DESIGN.md §5): the collector rewrites a
prog file (`HL_PROG`, inherited path, capture prefix + probes started) once
per probe, and the busy tick (`sheet_busy_tick` → `hl_prog_update`) counts
the finished `.rc` captures with builtins only — monotonic, capped at 99 %
until the job ends; the foreground paths never write the file. Results
stream: `hl_out` waits only for its own capture's pid (`hl_cap_pid` /
`hl_cap_wait`, recorded in `hl_cap` and in every custom branch) instead of
one global wait — the one remaining `wait` runs after all parsers, only so
probes no parser read finish before the capture folder is deleted — and on
Windows the fast parsers (`hl_p_misc_windows`) run before `hl_p_windows`.
The TUI's busy tick (`hl_scan_progress`, an fd 9 reader on `$BG_OUT.part`
with the disk tool's `progress()` pattern: persistent position, a
half-written last line carried over) applies each complete collector line
through `hl_apply_line` as it appears and re-evaluates for display;
history (`tui_record`) is still written once, from the final result.
`hl_apply` reads it (a partial run replaces only
its checks; without `Z|done` the run counts as cut short), `hl_eval` applies
thresholds, overrides and mutes fork-free — so `e`, `m`, `t` re-evaluate at
once without a rescan. `floor` forces a state where a number cannot say it
(`w`, `c`, `u` unknown, `n` not applicable). `R` re-runs one check, `r` all;
`IDLE_EVERY=1` + `sheet_idle` rescan every `auto` seconds (`A`: off / 30 /
60 / 300) — never the network checks. Linux: `/proc` files read in bash, one
`cat /proc/[0-9]*/stat` twice a second apart (zombies, top memory, CPU now),
`df -kP`, `df -iP`, `systemctl list-units --state=failed` or `rc-status`,
`timedatectl`/`chronyc`, the package manager's cached lists (`apt-get -s`,
`dnf -C`, `apk version`, `pacman -Qu` — never a refresh), `/etc/shadow`,
the auth log or sshd's journal. macOS: `sysctl`, `vm_stat`, `df`, `ps`,
`launchctl list`, `brew outdated`, `socketfilterfw`. Windows: **one**
`powershell.exe` run with the script on stdin (memory, page file, disks,
failed auto-start services, top process, reboot flags, local accounts), plus
`w32tm`, `netsh advfirewall`, `schtasks /Query /FO CSV /V`. Everywhere:
`pt_collect` + `pt_risk` (`lib/ports.sh`), `docker ps -a` through `dk`,
certbot `live/*/cert.pem` and acme.sh certificates through two `openssl`
starts for all of them, `sshd_config`, and the backup tool's
`state/*.last`.

**Drift.** The check `drift` runs `cli.sh report --diff --json` (`hl_drift_run`, three
times `HL_TMO`) when `state/snapshots/accepted` names a baseline, else its row is "not
applicable". Something that could be read before and cannot now is unknown, not a change.
`Enter` shows the comparison; `a` takes a new snapshot, shows its difference and accepts
exactly that one.

**The tools' own checks.** For `backup`, `certs`, `docker` and `tasks` health
also runs `tools/<backup|ssl|docker|cron>/run.sh --check --json` (read-only) as
one more probe (`hl_tool_run`; `hl_tool` parses it). The tool decides the state,
passed on as the row's floor; the numbers, thresholds, overrides and mutes stay
health's, so ssl is asked with `SSL_WARN=0 SSL_CRIT=0` and only adds its renewal
findings. The scheduled health check itself (`HL_TAG`) is never counted as a
failed job: it exits 1 or 2 whenever it finds something. No toolbox around the
folder: health judges alone, as below, and backup falls back to 48 / 168 hours.
A tool that gives no answer in time: the same, the note says so, and a backup
that did not fail is `unknown`. Fixtures: a `tool_NAME` file.

**Detail panes.** Every sheet's inner pane pairs its numbers with one shared
graphic from `lib/tui.sh` (DESIGN.md §5 "Meter" / "Threshold ruler" /
"Sparkline"); the plain `--list` / `--check` / `--report` output stays text.
A finding whose check is measured in `%` gets a Meter (`det_meter_row usage
VALUE TEXT STATE`), colored by the finding's own state (the caller's
thresholds decide, not the bar's 75 / 90 levels); days, hours and counts get
a Threshold ruler (`det_ruler_row scale VALUE WARN CRIT MAX TEXT STATE`) with
the limits as ticks and the value as a dot, its right end carrying headroom
(`hl_ruler_max`: 125 % of the largest of value / warn / crit, +1); a flag
check has no number to place and keeps its state row. The CHECKS sheet draws
the same ruler as a pure scale (`"85 / 95"` beside it, or the live value
when the check has exactly one instance); an unknown id (a stale history
key) shows neither. CUSTOM findings add the `since` row and a 0/1 pass/fail
sparkline in the last result's color. A HISTORY event draws the ruler
against today's limits under a `today: warn …` line (the historic value can
sit anywhere on the scale), and plain `value` when the id is unknown or the
check has no numeric limit; the value text gains its unit suffix.
SCHEDULE rows 0 and 3 show elapsed time against `every` as a Meter only when
a run is recorded.

**Checks** (id: warn / crit, owner tool): `load` 100 / 200 % of the cores
(Windows: CPU busy now, 95 / -; proc), `memory` 85 / 95 %, `swap` 60 / 90 % (proc),
`disk`, `inodes` 85 / 95 % per volume (disk), `mounts` (fstab says
read-write but it is read-only, or not mounted; storage), `services` 1 / 5
failed (services), `zombies` 5 / 50, `hog_mem` 50 / 80 % of RAM, `hog_cpu`
90 % of a core (proc), `timesync`, `updates` 50, `updates_sec` 1 / 20,
`reboot`, `uptime` 180 days, `certs` 21 / 7 days left per certificate (ssl),
`firewall` off (firewall), `sshd` weak settings (security), `ports` risky
listeners on every interface (ports), `docker` restarting / unhealthy /
exited with an error 1 / 5 (docker), `backup` the backup tool's
verdict per job, no age limit of its own (backup), `tasks` failed jobs / timers / tasks
(cron), `logins` 20 / 200 failed logins (users), `accounts` 14 / 3 days to
a password or account expiry (users), `files` and `conntrack` 80 / 95 % of
the kernel's limit (`/proc`, read in bash), `smart`, `raid` (storage), `temp`
(system), `eol` 90 / 0 days (updates), `trend` 14 / 3 days (metrics), `authkeys` 1 / - weak keys, DSA or
RSA < 2048 = critical (users), `sudoers` 1 / - rules (users), `nopass` 1 / 1
accounts with an empty password (users), `sshperms` 1 / - loose modes (ssh),
`fail2ban` installed but not running (security), and — only with network checks on —
`dns` and `outbound` (net). Pseudo filesystems (tmpfs, overlay, squashfs,
macOS system volumes) are left out. `Enter` on a finding opens its owner
tool as a hosted child (`TOOLBOX_HOST=1 bash cli.sh <tool>`, the
dispatcher's hand-off: 200 = back to Health, 201 = quit everything).

**Security checks.** Unreadable is `unknown`, never ok; when a problem was
found anyway it is reported and the note says what could not be read. No
check calls `sudo`. `authkeys` (`hl_authkeys_scan`, needs `lib/sshkeys.sh`)
reads every account's files, honours `AuthorizedKeysFile`, and asks
`ssh-keygen` only for RSA sizes; a key has no date, so "old" means an obsolete
type or size. It lists accounts through `getent passwd` (Windows: every
`C:/Users/*` profile and `administrators_authorized_keys`), expands `%h`,
`%u`, `%U` and `%%` in `AuthorizedKeysFile`, takes `Match all` values as
overrides, and is `unknown` when an `AuthorizedKeysCommand` or another
`Match` block decides where keys come from. The `sshd` check reads `Match
all` the same way and counts a narrower `Match` block that turns on root or
password logins as weak.
`sudoers` follows sudoers(5) closely enough to match `sudo -l` on the
verifier's 36 cases (2026-12-17): comments (`#` not followed by a digit,
outside quotes; a backslash inside a comment continues nothing), `:` host
specs, runas and tags carried from item to item, command options (`CWD=`,
`TIMEOUT=`, …), digests, negation, `(#0)` and `(:group)`, root-running
`User_Alias` / `Runas_Alias` / `Host_Alias` / `Cmnd_Alias` (nested, in
file order), `Defaults` (and `Defaults@host`) `!authenticate` (odd `!` count) and
`exempt_group`, `include` / `includedir` (comment, quotes, `\ `, `%h`; a
missing folder is skipped as sudo does, an unreadable one or depth > 32 is
`unknown`), `/usr/etc/sudoers` when `/etc` has none. It flags NOPASSWD and
full sudo except for root and `%sudo` / `%wheel` / `%admin`. Host lists are
matched against `$HOSTNAME` (case-insensitive, wildcards, `!`, the last
match wins); an IP range, a netgroup, or a domain name when the full name
is unknown cannot be told and counts. Rules from LDAP / sssd (`sudoers:` in
`nsswitch.conf`) cannot be read: the check says so and is `unknown` unless
something else was found. Decided (2026-12-17), not a gap: no LDAP query.
It would need the bind password from a root-only file and a network
connection, against this tool's offline, credential-free design, and the
`ldapsearch` route covers the legacy sudo-ldap path only. Debian supports
sudo-ldap for the last time in 13 and points to sssd (`libsss-sudo`), whose
rules only sssd itself can answer for. A command with free arguments (none given, or a
`*`) that hands out root anyway counts as full sudo, named "via …"
(`hl_su_esc`): shells and runners (`su`, `env`, `xargs`, interpreters, …),
programs that can rewrite any file (`tee`, `cp`, `dd`, `chmod`,
`systemctl`, …), and editors, pagers and other shell escapes unless the
rule carries `NOEXEC`. The list is in the function; it is a well-known
subset (GTFOBins), not every program with an escape.
`sshperms` covers the running account's `~/.ssh` and one level of
subfolders, dotfiles included: mode (`ls -ln`) and owner (the account or
root). Not on Windows, which has ACLs. `nopass` and `fail2ban` are Linux
only (a starting fail2ban is `unknown`). Names and notes pass `hl_m`, which
turns control characters into `?`. `f` on sheet 01 (`SEC_ONLY`, `sec_id`)
keeps only the security checks, these five plus updates_sec, certs,
firewall, sshd, ports, logins, accounts and eol; a new security check must be
added to `sec_id`.

**`checks.conf`** (git-ignored, parsed never sourced; `|`-separated, `#`
comments; the tool writes a commented header):
`set|KEY|VALUE` (`network on|off`, `auto 0|10|30|60|300`, `history
100-20000` lines, `every MINUTES`, `dns_name HOST`, `outbound HOST:PORT`),
also `hold 1-20`, `recover on|off`, `remind 0-720`, `digest daily|mon…sun
HH:MM`, `prom /FILE.prom`, written only when they differ from the built-in
value), `window|WHAT|FROM|UNTIL|NOTE` (epoch seconds, at most 31 days; WHAT is
`*` or a comma list of check ids and `security`), `runbook|ID|INSTANCE or
*|NAME`, `check|ID|on/off|WARN|CRIT` (empty = built-in, `-` = never),
`over|ID|INSTANCE|WARN|CRIT` (one volume / certificate / job; WARN `off`
hides it), `mute|ID|INSTANCE or *|YYYY-MM-DD or forever|NOTE`. Durations
take `14d`, `2w`, `36h`. A line that does not parse is kept, listed (sheet
02, `--list`) and never applied. Writes go through a temp file + `mv` and are
refused when the file changed since it was read. A muted finding stays
visible, dimmed, and counts neither for the worst state, the exit code nor
the notify hook; an expired mute is shown as `expired`.

**`custom.conf`** (git-ignored): `NAME | KIND | EXPECT | TIMEOUT | SEVERITY |
TARGET` — the target is last, so a command may hold `|`. Kinds: `cmd`
(`exit=N`, `out=TEXT`, `re=REGEX`), `http` (`status=ok` = 2xx/3xx,
`status=N`, `out=TEXT`; curl), `tcp` (`open`/`closed`; bash `/dev/tcp`),
`tls` (`days=N`; openssl), `notify` (the hook). `#~ ` in front = off.
Commands run as `ut_tmo TIMEOUT bash -c TARGET`. **Trust:** the file's
`cksum` is kept in `state/custom.trust` (`ut_trust_ok` / `ut_trust_save` in
`lib/util.sh`, shared with the runbooks); the tool's own saves refresh it,
and any other change turns every custom check and the hook off (rows say
`not run`) until `T` on sheet 03 or `--trust` shows every command and gets a
yes. A new or edited check is shown in full before it is saved. `http`,
`tcp` and `tls` kinds only run while network checks are on.

**History.** Each full `--check`, each manual `r` and each state change
seen by the TUI appends `epoch|source|worst|key=state:value;…` to
`state/history` (a quiet refresh with no change writes at most one line per
five minutes); the file is trimmed to `history` lines once it is 10 % over.
The digest gives each finding its "since", a 30-value sparkline
(`det_spark_row`) and the state-change events of sheet 04. The same awk
pass also emits a state strip per finding (`HS`'s sixth field, the last
`HL_SKEEP` = 60 runs as `g y r d` codes) and `HW|codes`, each run's worst
state; `tui_record` grows both by one cell per recorded line. They draw
as `det_strip` rows: `states` on a finding, a custom check (in place of
its 0/1 sparkline) and a HISTORY event, `worst` on SCHEDULE "Last
recorded run" (with `b/n not ok` beside it), which also gets the last
run's checks by state as a `det_stack`. A multi-instance check with a
scale (disk, inodes, certs, backup, …) lists every instance as
`det_bars` under `instances` on the finding (the selection in the accent,
the rest in their state's color) and on the CHECKS row.

**Schedule.** `t` installs / removes a cron line (Windows: a Task Scheduler
task) tagged `cli-toolbox-health-check` through `lib/sched.sh`
(`sc_cron_put`, `sc_win_put`, `sc_win_tr` for a `/TR` over 255 characters,
`sc_remove`): `bash run.sh --check --quiet [--conf … --custom … --state …]`
every 1–59 minutes or every 1, 2, 3, 4, 6, 8, 12 or 24 hours. The notify
hook (`custom.conf`, kind `notify`, trusted like the rest) gets the plain
report on stdin with `HEALTH_WORST`, `HEALTH_NEW`, `HEALTH_NEW_NAMES` and
`HEALTH_KIND` (`new`, `again`, `up`, `digest`) after a full `--check`, by the
rules of the next section.

**What is told** (`hl_tell`, `lib/told.sh`, `state/told`). Only a full `--check`
tells. A finding is told when it is worse than what was told last, once.
`hold`: after that many runs in a row; `recover`: also when it is fine again;
`remind`: again after N hours. With all three at their built-in value `unknown`
ends a problem; with any of them on it changes nothing. `skipped` never
changes anything. What a channel refused or `quiet=` held is due again at the
next run; a command hook counts as told whatever its exit code. In a window
nothing is told but every look counts, so what still holds at its end is told
then; the window is compared with the clock at each run, nothing has to end
it. States, counts, history and the exit code never change. What was held back
and why: `--list`, the `message` row of the finding, the header. No file yet:
the last run's problems count as told (`hl_told_seed`). Removing the hook
removes the file. A lone copy has no `told.sh` and compares with the last run
(`hl_new_problems`), without hold, windows, digest or heartbeat.

**Digest, heartbeat, Prometheus** run in `hl_cli_check`, never in a dry run.
Digest: `state/digest` holds `DAY|EPOCH` of the last one; the first run after
the due time sends it, a new setting or a clock that went back only sets the
mark, a `*` window holds it. Heartbeat: last step, only when `state/last` was
written; the address is a secret, kept as a curl config in `state/heartbeat`
(0600), https only, no redirects, shown as `https://host/***`. Prometheus:
`hl_prom` prints `toolbox_health_state` (0-3), `_muted`, `_value{unit}` and
`_last_run_timestamp_seconds`; the file is replaced with `mv` and is 0644.
`--html` hands `lib/report.sh`'s `rp_page` its own table (`HL_HTML_SPEC`).

**Dependency.** `hl_net_down`: `outbound` fails and no custom `http` / `tcp` /
`tls` check that leaves the network got any answer. Then failing `dns` and
failing outside checks are `unknown` with the text `skipped`; `outbound` is the
one problem left. Local and private targets (`hl_near`) are never skipped. Not
in a run of named checks without `outbound`, or with it switched off.

**Other tools' readings.** `smart`, `raid`, `temp` and the clock offset (in
`timesync`, Linux) are `storage --check smart raid` and `system --check
temperature offset`, run with a `sudo` that refuses, so no check calls sudo.
`eol`: `SUPPORT_END` of os-release, then `eol.conf` (dated, its source in the
header; update it there when a release appears), `BUILD_ID=rolling` never ends,
everything else is `unknown`, never a guess. `trend`: the metrics tool's
`state/forecast` younger than 3 hours, else a straight line through 14 days of
`state/history` (at least 72 h, 24 runs, r² 50 %, at most 90 days ahead). No
entropy check: current kernels report a constant 256.

**Runbook.** `Enter` on a finding with a link asks: walk it, read it or open the
tool. It starts `cli.sh runbook run NAME`; `lib/runbooks.sh` keeps its own
confirmation. **CVEs:** `v` on the update rows offers debsecan (Debian only),
arch-audit (both ask, naming the site) or dnf's cached advisories.

**Network.** Off by default. `N` lists what would be contacted (the
resolver for `dns_name`, a TCP connect to `outbound`, the custom network
kinds, macOS `sntp`) and asks; the header shows `net on` / `net off`.

Verified (2026-12-11, Windows 11 Git Bash + Docker Desktop): Windows
read-only CLI paths and a lone copy 26/26; Task Scheduler with a
`cli-toolbox-health-TEST` task only 6/6; parser fixtures (Linux systemd and
OpenRC, dnf, firewall variants, macOS formats, Windows, DNS/outbound) 83/83;
live `debian:12-slim` 79/79 and `alpine:3` (busybox) 78/78 — problems,
thresholds, overrides, mutes, bad lines, custom trust, history cap, report,
hook, a real crontab install/remove; event driving 157/157; frames 12,520
(the sheets) plus 7,290 with the detail-pane graphics (15 widths × 9
heights × 3 color depths, every finding / catalog / custom / history /
schedule pane and its narrow fallback), 0 failures. Not verified: a real
TTY (`open_tool` itself; the hand-off under it, `sheet_open_tool`, ran on a
real Linux terminal from ports on 2026-12-16), a real Mac and `/bin/bash` 3.2, a host
with a running systemd or OpenRC, real certbot/acme.sh trees, an elevated
Windows shell, custom `http`/`tls` checks against a real server.

The security checks (2026-12-17): `debian:12-slim` as root and as a normal
user (clean, every problem kind, unreadable files, `AuthorizedKeysFile`,
includes), the verifier's 36 sudoers cases and 33 alias / host cases against `visudo` and
`sudo -l`, `Match all` cases,
`bash:3.2`, a lone copy; fail2ban with a stub `rc-service` and systemd
fixtures only. Not verified: a Mac, a real fail2ban.

HLT-1 to 12 (2027-01-02): `debian:12` (mawk), `rockylinux:9` (gawk) and
`bash:3.2` (busybox): rules, windows, digest, seeding, channels that refuse, a
network that is down, a TLS stub for the heartbeat, `promtool check metrics`,
every new form done, refused, dry and read-only on a pty; debsecan as a stub,
`dnf -C updateinfo` real. SMART, RAID, temperature and offset: fixtures only.
Not run: a Mac, arch-audit, a real disk.

Limitations: smartctl needs root, so `smart` is unknown for another account;
the availability counts runs, not minutes; on bash 3.2 a shown time beyond a
change to or from summer time is an hour off (the window itself is not); the
Windows scan takes about a minute (one PowerShell start;
without `powershell.exe` those checks are `unknown`; `schtasks`/`w32tm`
output is parsed in English); failed logins from a log file count matches in
its last 5,000 lines (a volume, not a rate); pending updates come from the
cached package lists (never refreshed); tmpfs/overlay/squashfs are left out
of the disk checks; the rest is in `tools/health/PLAN.md`.

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. Value, limits, since and note. `sort_child`
keeps overrides and mutes below their check.

**Notify channels and JSON.** A notify hook written `@NAME` (sheet 05 `e` lists the channels) is a channel of
`./cli.sh notify` (`hl_channel`, `lib/notify.sh`) instead of a command; the
trust rule for `custom.conf` is unchanged. `--json` works with `--list`,
`--check` and `--report` (`hl_print_json`), same exit codes.

The disk rows end with "full in N days at this rate" when `tools/metrics/state/forecast`
is younger than 3 hours, N is at most 90 and the fit is good (`hl_fit`). It is a note
only; the alarm for it is `metrics --check disk`.
