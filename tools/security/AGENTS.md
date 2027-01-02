## 5zb. The security tool (`tools/security/`)

How open this machine is, and closing it one step at a time. A sheet tool (SCORE,
BANS, SSHD, MAC, FILES, AUDIT). Firewall rules, accounts, updates and kernel values
belong to their tools: those rows name the owner and `O` opens it (`x` on a kernel
value runs `system sysctl`, with that tool's question and undo).

**Rows.** `lib/rows.sh`, as in system and storage. Kinds with actions: `sshd mysshd
sysctl mode ww suid jail ban csban allow selinux aap owner`. `sc WEIGHT p|f|u|n …`
writes a score row: passes, fails, nobody could look, not scored. The score is what
passes of what could be looked at; when a third is unknown `--check score` says
`unknown` instead of a number that looks good.

**Reading.** Linux: `sshd -T`, and per `Match` block with the first user, address or
host it names (`SSHD_M_SH`); fail2ban over its client (`F2B_SH`); `cscli decisions
list -o json` (the raw form has no time and quotes reasons with a comma); `/etc/shadow` through an awk that prints account names only, never a
hash; `ls -ldn` for modes; `/proc/sys`; the kernel or audit log for denials
(`DENY_SH`). Root through `sudo -n` only, a scan never asks. macOS: `spctl`, `csrutil`,
`fdesetup`, the firewall's state. Windows: one PowerShell start. `SEC_FIXTURES=DIR`
replays saved output (`os`, the command files, `files`, `scans`, `suid.base`, and
`root/` in front of `/proc`, `/sys`, `/etc`) and refuses changes; `SEC_STATE` and
`SEC_BACKUPS` move the data folders.

**The sshd baseline** is the table `SSHD_BASE`, kernel values are `KERN_BASE`: one
line each with rule, good value, weight and why. A value is only set when it is in
the first table; `port`, `allowusers`, `allowgroups`, `usepam` are shown, never set.

**What it writes.** Two files, through `lib/files.sh`:
- `/etc/ssh/sshd_config.d/00-toolbox.conf`. **00, because sshd keeps the first value
  it reads**: a later name loses to files such as `50-cloud-init.conf`. After writing,
  `sshd -T` must show our value, else the change is undone and the reason said.
- `/etc/fail2ban/jail.d/90-toolbox.local`. 90, because fail2ban keeps the last value.
  Before the question fail2ban tests the new file in a copy of `/etc/fail2ban`
  (`TRY_SH`: `fail2ban-client -c COPY -t -vv`, copy removed after): a jail without a log
  is named with the place that was looked at, and nothing is asked or written. Then
  `fail2ban-client -t`, then reload, then the jail must run; else the old file is back.
  A log elsewhere (nginx in Docker) goes into the form's field "log" or `jail-on NAME
  LOGPATH`: one full path or glob (`log_ok`), written as `logpath` with `backend = auto`.

And `SELINUX=` in `/etc/selinux/config` (enforcing or permissive, never disabled; going to
enforcing runs under the undo timer, and the file is only asked about after "keep"),
modes with one shown `chmod`, and its own `state/`: the last file scan, results of the
other scanners, the accepted SUID list (`suid.base`).

**Guards.**
- Files and folders are looked for as root (`wf_there`): `/etc/ssh/sshd_config.d` is
  closed to others on RHEL, and "not seen" must never be taken for "not there".
- `rooted` comes before every change of a ban, a jail or the allow-list: these are
  read again as root, and nothing is written when they cannot be read (`F_f2b`).
- The address of the session also survives `sudo` (`nt_ssh_session` reads the parent
  processes). When an sshd is above us and the address stays unknown, bans are refused.
- `do_chmod` works from inside the folder it scanned, and not through links.
- `way_in` answers "can the account of this session log in again?" from the
  effective settings for that user and address: key files with the modes `StrictModes`
  wants, `from=`, `command=`, expiry, Allow / Deny lists, root login,
  `AuthenticationMethods`, a password that is set. It is asked with the new value
  (`sshd -T -o`) before the question, and again after writing, before the reload.
  Keys from `AuthorizedKeysCommand` cannot be checked and do not count. Over SSH from
  an address nobody can tell it answers 2: a login value is then neither set nor taken
  back, and no backup is put back. That is not "there was no way in before".
- Every sshd change runs under the undo timer (`lib/undo.sh`, `SEC_ROLLBACK`). An
  open session survives a reload, so the prompt says to log in from a second terminal.
- Never banned: the address of this session, this machine, the allow-list, and ranges
  larger than /8 (IPv6 /19). Compared as networks (`nt_in_net`), also IPv6.
- One finding, one question. Nothing is fixed in bulk.
- A program with SUID that a package owns is never offered for `chmod`.

**File scan** (`R`, `scan-files`): `FILES_SH`, one `find -xdev` per local file system,
without container layers. `ls -b` keeps a line end in a name from faking a row. The
first scan accepts what packages brought; everything else stays "new" until `A`.
It does not notice a package's file that was replaced in place: that is AIDE's work.

**Verbs:** see `tool.conf`; a value that starts with `-` needs `--` before it
(`sshd-set --yes -- macs '-hmac-md5*'`). **`--check`:** `score sshd jails suid aide mac`.
Health names this tool as owner of its sshd and fail2ban rows; sudo rules stay with
users and `~/.ssh` modes with ssh, which hold the fix. In users, `i` on LOGINS runs
`security ban ADDRESS`.

**Verified** (2026-12-29): Debian 12 with a real fail2ban and sshd (53 checks), the
screen through tmux (32), AIDE, rkhunter and chkrootkit for real, CrowdSec and SELinux
with stub commands, saved output on bash 3.2 and 5, list and file scan on Alpine,
Rocky, openSUSE and Arch, Windows 11. Not run for real: SELinux, AppArmor, auditd,
macOS, a systemd host. After a review: 35 checks on Debian 12 (over a real
ssh and sudo) and 12 on Rocky 9 with an ordinary sudo account. Reading the decisions of a real
CrowdSec 1.8.3 (2027-01-02); banning through it only with a stub.

**Limits.** A machine that restarts while an undo timer runs keeps the change. A `Match`
block is judged with one login that fits it; what cannot be tried is `unknown`.
