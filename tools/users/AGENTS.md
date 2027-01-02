# AGENTS.md: the `users` tool

Moved from the root [AGENTS.md](../../AGENTS.md) (section 5r). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5r. The `users` tool

Entry: `tools/users/run.sh` (`./cli.sh users`, or directly). Drawing number
`USR-018`. Flags: `--list`/`-l` (plain tables: users, groups with members,
sessions, keys, sudo rules, top failed-login sources, the review; works from a lone folder),
`--help`/`-h` (header lines 5–20). No TTY → `--list`. Env: `USERS_BACKEND`
(`linux`|`macos`|`windows`, for tests), `USERS_AUTHLOG` (auth log file),
`USERS_IDLE_DAYS` (unused after so many days, default 90).

**Actions without the TUI** (`cli_verb`, docs/dev/dispatcher.md): `lock` /
`unlock USER`. `lock` asks once first (`cli_ok`) and answers "leave its SSH keys
working?" with no, so the account is expired too. Refused when the shadow file
cannot be read. `clear-fails USER`, `end-session TERMINAL|ID`, `import FILE`
run the same functions as `c`, `K` and `I`. `--check` warns for empty
passwords, a locked-out account, an unused or never used administrator and a
second uid 0; shared keys and risky rules stay in the review only, since they
are often intended and would keep a monitor red.

**Backends** (`TOOLSET`): `shadow` (`useradd`/`usermod`/`groupadd`/
`gpasswd`/`chage`), `busybox` (`adduser`/`addgroup`/`delgroup`/`deluser`/
`passwd -l|-u`, `chpasswd -e`; no usermod: shell/comment edits, rename,
must-change and expiry are refused with a toast), `dscl` (macOS:
`dscacheutil -q user|group` to read, plus one `dscl . -readall /Users
RecordName AuthenticationAuthority` for disabled accounts (`;DisabledUser;`,
set by `pwpolicy -disableuser`: state `disabled`, not counted as an admin,
`t` enables it); `sysadminctl`, `dseditgroup`,
`pwpolicy`, `dscl . -passwd`, `chsh` to change), `net` (Windows: the scan is **one** `powershell.exe` run — `Get-LocalUser`,
`Get-LocalGroup`, `Get-LocalGroupMember`, the script `US_PS` on stdin,
dates written in net's format — because every process start is slow there
and the `net` way needs two per account and per group. A group whose
members PowerShell cannot read, a missing or failing PowerShell, and
`USERS_WIN_SCAN=net` (tests with a stub `net`) fall back to `net user`,
`net user NAME` and `net localgroup NAME` in parallel, parsed by the
English 29-cell label column. Changes always go through `net`; they need
an elevated shell, `nt_is_admin` from `lib/net.sh`).

**Shared helpers.** `authorized_keys` lines are parsed with
`lib/sshkeys.sh` (`sk_ksplit`, `sk_ktype`, `sk_kshort`, `sk_kweak`, and
`sk_fp_batch`: one `ssh-keygen -l` for all keys, per key only on a count
mismatch); dates with `lib/dates.sh` (`dt_from_iso`, `dt_to_iso`); Windows
`net.exe` with `lib/net.sh` (`nt_net` — MSYS conversion off so `/add`
survives — and the parsers `nt_win_cols`, `nt_win_val`). A lone copy of
the folder has none of them: `run.sh` then defines `[[`-guarded one-line
stand-ins and `--list` degrades instead of failing — no fingerprints or
key sizes, no weak-RSA flag, expiry as raw epoch days (`epoch+Nd`) —
with one note on stderr, exit 0 (the `nt_win_cols` stand-in is an `awk`
one-liner with the library's rule, so member names keep their spaces).
`nt_win_cols` tells `net user`'s 25-cell columns (every full cell ends in
padding; names are at most 20 characters) from `net localgroup`'s one
member per line, so `NT AUTHORITY\Authenticated Users` stays one name.
The TUI still needs the toolbox's `lib/`.

**Scan** (`scan_job`, background): `getent passwd/group` (fallback the
files), `/etc/shadow` read directly (password field, last change, max,
expire; glibc and BusyBox alike, no `chage`/`passwd -S`), the sudoers file
and `/etc/sudoers.d/*` (continuation lines joined; `Defaults`, aliases and
includes kept as rows; drop-ins with a dot or `~` skipped like sudo does),
sshd's `PermitRootLogin`, `PasswordAuthentication`, `Allow/Deny Users/Groups`
and `AuthorizedKeysFile` (first value wins, `%h`/`%u` expanded), every human
account's `authorized_keys` (one `ssh-keygen -l` for all keys; per key only
when the counts differ), `last` and the auth log (`/var/log/auth.log`,
`/var/log/secure`, else sshd's journal, and on macOS the unified log —
`log show --last 1d --predicate 'process BEGINSWITH "sshd"'`, only after
`S`, since it is slow; `AUTHSRC=unified`, and `L` points to LOGINS; last 20,000 lines through one awk:
accepted logins with method and key fingerprint, failures per source). What
is not readable as the user is read through `sudo -n` after `S` (`sudo -v`
in the open terminal sets `SUDO_SCAN`). The current SSH session's key is
the `Accepted publickey … from <ip> port <port>` line matching
`$SSH_CONNECTION`.

**Sessions.** `who -u` and logind (Linux), `who` (macOS), `quser` (Windows; Home
editions lack it) as `Y` lines; without utmp the terminals of the processes.
`us_mine` decides what is ours: the parents of `$$`, every attached client of a
tmux/screen/… among them and the parents of that client, the logind session, and
after a login from this very machine (or one of unknown origin) every `ssh` on a
terminal. 1 = ours, 2 = may be: both refused. `session_end` scans again right
before it acts, and before KILL. A logind session goes through `loginctl
terminate-session`, others get HUP to the processes on the terminal.
Not seen: a tmux whose client came by ssh from this same machine; ending that
outer terminal detaches the tmux, the tool goes on.

**Lockouts, second factor, directory.** `us_pam` reads `/etc/pam.d` and
`faillock.conf`; `faillock` / `pam_tally2` need root (`F` lines). The second
factor is `~/.google_authenticator` against the PAM lines of sshd (`T`, `Q`).
An account that `getent` has and `/etc/passwd` has not is a directory's (`D`):
state `directory`, never an admin for the last-admin guard, all edits refused
(`us_edit_user`, `us_local_group`). Accounts a directory does not enumerate
appear only when logged in or in the logs.

**Review** (`us_review`, after every scan; `us_report` is the text). "Never in"
needs `lastlog`; without it "no login since the records begin". `us_cmd_risk`
names commands that lead to a shell; it is a list of known programs, not a proof.

**Offboarding** (`user_offboard`, Linux). Crontab and keys are kept unless the
archive was verified: `gzip -t`, the number of entries against `find`, and with
GNU tar a comparison of contents. The target folder and all its parents must
belong to root and be writable by nobody else. Programs are not touched when
another account shares the uid, or when one of them carries this tool.

**Import** (`us_import_read`): no passwords, no key options, unknown groups and
existing names leave the line out; a refused line's fields are not shown, as one
may be a password.

**State words** (from the shadow fields): `expired` (account), `locked`
(`!hash` or `!*`), `empty pw` (coral), `no login` (nologin/false shell),
`must chg` (last change 0), `pw expired`, `keys only` / `no passwd` (`*`,
`!`, `!!` with / without active keys), else `active`. Human = root, uid ≥
`UID_MIN` (login.defs) except 65534; macOS uid ≥ 500 without `_`; every
Windows account.

**Admins and guards.** `U_SUDO` says how sudo is granted (uid 0, a direct
rule, `%group`, `User_Alias`, `ALL`; without readable sudoers, membership of
sudo/wheel/admin is "assumed"). `U_LIM` says how far: 0 = all commands, 1 =
some commands only, 2 = assumed. The last-admin guard rests on it, so
`us_cmds_full` says 1 only for a list clearly made of single commands; a shell,
`su`, a folder, a pattern or any syntax it does not know counts as full. The list
shows `sudo`, `limited`, `sudo?`, and `limited` is never counted as an
admin. User lists follow sudo: last match wins, so `ALL, !bob` leaves bob out
(`us_who_in`). Host lists follow sudoers(5) (`us_host_in`, per rule in
`R_HOST`: 0 this host, 1 others only, 2 cannot tell): `ALL`, a name without
a dot against the short `$HOSTNAME`, one with a dot against the full name,
case-insensitive with sudo's wildcards, `Host_Alias` (nested, `:`-joined
definitions), `!` with the last match winning. A rule for other hosts only
grants nothing here. An IP, a network or a `+netgroup` makes the list
"cannot tell": the user shows `sudo?` ("host unknown", `U_LIM` 3), is not
counted as an admin by the last-admin guard, and such a rule never counts as
"keeps sudo without this file" — while removing its own file is still
guarded. A command taken away by a `!` (`ALL, !/bin/su`, or a later rule)
still counts as full on purpose: sudoers(5) says such exclusions are easy to
get around. Not modelled: several host specs in one rule (`a=X : b=Y`; the
first decides). An admin "can log in" unless locked,
expired, disabled, empty-password, no-login, or `no passwd` without keys
(the operator always counts: they are logged in now; root only with a
password or a key). `us_guard user verb` refuses delete/lock/rename/
revoke/expire for root, the operator (`$SUDO_USER`, else `$USER`) and the
last admin who can log in, and every account this tool was reached through
(`US_VIA`: the uids of its parents, so `su` and `sudo su` too); group edits that drop a sudo-granting group, and
`d` on a sudoers drop-in, go through the same check (`us_sudo_without_file`).
Locking also offers to expire the account (`usermod -e 1`), since a locked
password does not stop key logins; BusyBox cannot expire, so it offers to
turn the account's keys off instead. Unlock clears both the `!` and the
expiry.

**Writes.** `authorized_keys`: root never reads or writes inside a folder that
the account controls. `us_ak_by` picks who does the work (`AK_BY`): `me`; `file`,
when only root can change the way to the file (`us_root_way`, the rule of
`lib/files.sh`; `/etc/ssh/keys/%u`, a home of root): `wf_put`, backup in
`backups/<folder>/`; `root` for uid 0; else `as`, the account itself. `US_AS_SH`
switches with `setpriv`, `su -s /bin/sh` (BusyBox) or `sudo -u` (macOS) — no
shell, password or expiry of the account matters — and gives the child no
terminal, no open file, no environment, 30 seconds, since the account's programs
may trace it. Its output is stripped of control characters. `US_AK_SH` follows
links with the account's rights, compares `cksum` and length (`AK_SUM`: `none` =
no file, `any` = do not compare), backs up (newest 5), and renames a `0600` temp
file over the old one; `.ssh` gets `0700`, `restorecon` runs when there is one.
What the account cannot read or write (a `.ssh` of root) is refused. Reading goes
the same way: root following a link would copy a secret into the account's file.
Windows keeps `cp` in place (`us_ak_win`), for the file's access list. Keys are
turned off with the marker `#~ ` (reversible). Deleting a home on BusyBox
(`us_rm_home`) waits for the account's programs to be gone.
`us_sudo_install` (asks before it installs a NOPASSWD rule and before it
replaces a file, and puts the old one back when the result fails) writes `/etc/sudoers.d/<name>` only after `visudo -cf`,
sets `0440 0:0`, runs `visudo -c` and removes the file on failure; names
with a dot or `~` are refused (sudo would ignore them).

**Password policy** (`V`). `us_pol_load` fills `POL_*` for `minlen`,
`PASS_MAX_DAYS`, `deny`, `unlock_time`: what the file says, what counts, from
where, and why the file has no effect (`POL_NOTE`). Order: a PAM argument, the
file, `pwquality.conf.d` (read before the main file, so the main file wins;
checked with `pwscore`), the default. `us_pol_edit` changes the last line with
the key, else adds one below the commented example. Limits in `policy_check`,
warnings in `us_pol_warn`. All files are compared with what was read before the
first is written. Copies are in `backups/`; undo lists them. PAM files are never
written. Without `diff` the change is shown as old -> new and undo is refused. A
file that does not exist is not made.

**Detail pane.** No new data; render reads the scan arrays only. A user is
grouped (`det_sub` access / password / logins / ssh keys): every group,
sudo and ssh policy; the password state plus a `pw age` ruler (days since
the last change against the shadow maximum, amber inside the warn days,
coral past it; Linux with a real maximum only); the last login, the
user's other recorded sessions (newest 8, the one already shown as "last"
skipped) and how many failing sources tried the name; one row per
authorized key (type/bits word, off, comment — never key material) with
the key-state dot. A group stacks its accounts (members and primary) by
the USERS state colors. A key lists the user's other keys. A failed-login
source shows the worst six sources as bars (selection in accent); a session
lists the user's other sessions.

Verified (2026-12-03): Debian 12 (shadow, sudo, OpenSSH with PAM) as a
NOPASSWD sudo operator 81/81 and as root 8/8 — create key-only/password
users, sshd key logins, lock+expire blocks keys and unlock restores them,
key add/options/off/on/remove with backup/owner/changed-file detection,
`from=` honoured by sshd, session-key and unknown-session guards, failures
parsed, sudo via group and rule files, invalid rules never installed,
self/root/last-admin guards, edit shell/comment/groups/home, must change,
expiry, rename with home and group, group create/members/rename/delete
guards, password, delete with home; Alpine (BusyBox, sshd without PAM)
20/20 — `*` key-only login, `%wheel` absent warning, lock + keys off,
unlock, wheel revoke, delete; Windows and macOS command lines 28/28 with
recording stubs (nothing changed on the host); Windows read-only scan of
this host; 21,741 frames (Linux glibc/BusyBox/macOS/Windows fixtures),
0 failures.

Verified (2026-12-18, host lists and the macOS reads): 58/58 unit cases
(`us_host_in` on names, FQDN, wildcards, aliases, `!`, IP/network/netgroup;
derive on a Linux fixture — levels, admin counts, `us_rule_grants`,
`us_sudo_without_file`; `us_mac_disabled` on recorded `dscl` output with
wrapped values and multi-name records; macOS `us_logins` with and without
`S` on recorded `log show` lines); a Debian 12 container named
`web1.example.com`: `sudo -l -U` and the tool agree on 6/6 host-list rules;
users frames 1,086 (`check-frames.sh --quick users`), 0 failures.

Verified (2027-01-02, sessions, review, lockouts, offboarding, import, sudo
aliases): live in containers, each action done, refused, with `--dry-run` and
`--read-only`: Debian 12 (also with systemd/logind and the journal), Rocky 9
(faillock, sessions, clear-fails), Alpine 3.22 (import with a key login,
end-session, offboarding). Own session kept over ssh, sudo, `sudo -i`, `su`,
tmux, screen and an ssh loop; directory accounts with libnss-extrausers; archive
refused for a changing file, a folder others can write to and one inside the
home. Parsers on recorded output under bash 3.2: `who` (GNU, ISO, macOS,
BusyBox), `quser`, `pam_tally2`. Frames: `check-frames.sh --quick users` clean.

Verified (2027-01-02, key writes and policy): an account swapping `.ssh` and the
key file for links to files of root in a loop while keys were added (Debian
1,600 rounds, Rocky 300, Alpine 300, bash 3.2 on Alpine 100): no file of root
changed, no text of root read. The code before gave a root file away and read
its text in the same test. Also nologin, locked and expired accounts, no `.ssh`,
no home, `.ssh` / file / home of root, a link in the home, a central folder
(logins through sshd), a FIFO, a full disk (Alpine), a file changed meanwhile,
`--dry-run`, `--read-only`, as root and as a sudo operator. Policy in tmux on
Rocky 9 (faillock, `even_deny_root`, a PAM `minlen=`, a drop-in, undo, changed
meanwhile, both modes) and Debian 12.

Limitations: who can write in a home of somebody else (group, access list) can
still disturb `rm -rf` of it on BusyBox. SELinux labels (`restorecon`) and the
macOS way (`sudo -u`) are not tested live. The country of an address, `pwpolicy` and ending
a session on macOS and Windows are not tested live. Windows lockouts are not
read. The Windows `net` fallback expects English `net` output (the
PowerShell scan does not; a never-set password reads `Never` there, where
`net` prints the current time); macOS failed logins cover the last
day and only after `S`; the macOS paths (disabled state, unified log) are
checked with recorded output, not yet on a real Mac; `log_follow`
(`f` in the viewer) and the sudo password prompt need a real terminal; LDAP/AD
accounts appear through `getent` but their changes belong to the directory.

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. Uid, key count, last login, groups; who and
which file for keys and sudo rules. LAST LOGIN and WHEN are marked `:n`: `last`
prints no year.
