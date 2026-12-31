## 5z. The system tool (`tools/system/`)

The machine itself: hostname, clock, kernel values, limits, swap, hardware and
restarts. A sheet tool (IDENTITY, TIME, KERNEL, LIMITS, SWAP, HARDWARE, POWER).

**Rows.** Every sheet has the same row: `Y|sheet|kind|key|argument|value|code|extra|note`
from `scan_job` (`lib/rows.sh`, shared with storage and security); the kind decides what can be done with it (`host zone ntp sysctl
mysysctl oldkernel mylimit swapdev myswap sched modules raw none`; `group` is a
heading). `F|name|value` lines are the facts for `--check` and the header.

**Reading.** Linux: `/proc`, `/sys` and `/etc` directly, commands only for what is
not there (timedatectl, chronyc, ntpq, dmidecode through `sudo -n`, dpkg-query /
rpm, last, journalctl). macOS: one `sysctl` and a few commands. Windows: one
PowerShell start; its event-log query comes last because it is slow. Commands run at once
(`ut_cap`, lib/util.sh). `SYS_FIXTURES=DIR` replays saved output: `os`, the command
files, and `root/` in front of `/proc`, `/sys`, `/etc`; it refuses changes.
`PRESET` is the table of kernel values with a common server setting and the reason.

**What it writes.** Only `/etc/sysctl.d/90-toolbox.conf`,
`/etc/security/limits.d/90-toolbox.conf`, its own two lines in `/etc/fstab` (the
swap file under the `# cli-toolbox swap file` comment), and `/etc/hostname`,
`/etc/timezone`, `/etc/localtime` where there is no systemd. All through
`lib/files.sh`: `wf_new` holds the whole new content and reads it back (a full
`/tmp` must never replace a file with half of it), `wf_put` copies the old file to
`backups/` first (10 kept; no copy, no write), then replaces it. `U` restores one
(`wf_open`: also a copy that root made; an unreadable or empty one is refused, never guessed).
A file that gets a new line is read with `wf_get`, as root when needed; if that fails the action
stops, else a 0640 `/etc/fstab` would lose its other lines.
A restored sysctl file counts from the next start, so it cannot cut the session. `d` removes only what the tool wrote.

**Guards.**
- A kernel value is set live first; if the kernel refuses, nothing is written. A
  `net.*` value undoes itself (value and file) after `SYS_ROLLBACK` seconds unless
  kept, also when the session dies: `lib/undo.sh`, shared with the firewall. From a
  script over SSH it is refused, since nobody could keep it. The undo writes
  through `/proc/sys`, reads back, and puts every interface's own value back for
  `ip_forward` and the `conf.all` keys. While one waits, no other change of the
  file is accepted: its undo restores the whole file. `disable_ipv6` is refused in
  an IPv6 session: addresses and routes do not come back with the value.
- Login limits have lower and upper bounds (`f_limit`): `nofile` above
  `fs.nr_open` or `nproc 0` makes every login fail.
- Swap off is refused when the memory available is less than what is in it.
- Swap files are refused on btrfs, zfs, tmpfs, overlay and network file systems.
- Old kernels: only those surely older than the running one: rpm by install time
  (its versions do not sort as text), dpkg by version within the running flavour.
  The running one is read again right before the removal.
- Restart and shutdown need the hostname typed (`--confirm NAME`), and are refused
  when the machine has none; over SSH the
  question says that the session ends.
- A new hostname offers to add itself to `/etc/hosts` through the hosts tool.

**Verbs:** `hostname`, `timezone`, `ntp-on`, `ntp-off`, `sysctl KEY VALUE`,
`sysctl-remove KEY`, `swap-on`, `swap-off`, `reboot [WHEN]`, `shutdown [WHEN]`,
`cancel`. WHEN is `now`, `+10` (minutes) or `23:30`.

**`--check`:** `ntp`, `offset` (`SYS_NTP_MS`), `reboot` (from `SYS_REBOOT_DAYS` where
the system says since when, else at once), `swap` (`SYS_SWAP_WARN` / `_CRIT`),
`temperature` (the sensor's own limits), `files` (`SYS_FILES_WARN`). A question that failed is `unknown`; what a system can
never tell is `na`. Health names
this tool as owner of its time-sync, reboot and uptime rows.

**Limits.** Kernel values, limits, swap changes and old kernels: Linux only. NTP
without systemd is switched in the services tool. Windows does not tell about a
scheduled shutdown. macOS paths ran on saved output only. A value from the preset
table is a common server setting, not a fault: `--check` does not warn about it.
