## 5za. The storage tool (`tools/storage/`)

Everything between a disk and a folder: disks and their health, arrays, volumes,
mounts, live I/O and network shares. A sheet tool (DEVICES, SMART, RAID, LVM,
MOUNTS, IO, SHARES). Folder sizes and cleaning belong to disk, swap to system.

**Rows.** `lib/rows.sh`, as in system: `Y|sheet|kind|key|argument|value|code|extra|note`.
Kinds with actions: `disk part smart md zfs btr lv pool snap fst mnt net`; `io` rows
are refreshed in place. `C|level|name|text` lines are the findings: the scan judges
once (`bad`), and the header and `--check` use the same lines.

**Reading.** Linux: `lsblk -P`, `df -Pkl` (a dead NFS server blocks a plain `df`),
`/proc/mounts`, `/etc/fstab`, `/sys/block/md*`, `zpool`, `btrfs`, `vgs/lvs/pvs`,
`smartctl`. Commands run at once with a time limit (`ut_cap`). Root is used through
`sudo -n` only: a scan never asks for a password, the rows say "needs root". A
sleeping disk is not woken (`-n standby`). macOS: `diskutil info -all`, `mount`, `df`.
Windows: one PowerShell start. `STO_FIXTURES=DIR` replays saved output: `os`, the
command files, `io1`/`io2`, and `root/` in front of `/proc`, `/sys`, `/etc`; it
refuses changes. `STO_STATE` and `STO_BACKUPS` move the two data folders.

**SMART.** The disk's own verdict misses many failures, so the error counters
(attributes 5, 187, 196-199; NVMe media errors) are kept in `state/smart` as
`serial|name|value|when it rose|from`. One that rose within `STO_RISE_DAYS` warns; a
steady one is only yellow. Unreadable sectors (197, 198) always warn.

**What it writes.** `/etc/fstab` only, through `lib/files.sh` (backup, whole content
read back, replace). `put_fstab` tests the new file first (`findmnt --verify` and its
own form check): more errors than the old file has means nothing is written. A new
line that does not mount is taken out again.

**Mount options** (`opt_*`): the three fstab forms have one choice of usual sets and "type them".
A new line starts from `opt_base` (`nofail`; `_netdev` for NFS and SMB; the account's uid and a
umask for FAT, exFAT and NTFS, which keep no owners), an edit from the line as it is. `opt_add`
puts the set on top and drops what contradicts it (`rw` / `ro`, `relatime` / `noatime`, the same
key), so an edit never loses `credentials=` or a uid. `fstab-add` takes options as typed.

**Guards.**
- Never offered: partitioning, `mkfs`, shrinking, `lvremove` of a volume, `vgremove`,
  `pvremove`, removing an array member.
- The fstab line of `/`, `/usr`, `/etc`, `/var`, `/boot`, `/home` or of the toolbox's
  own volume needs the mount point typed. No new line may go over a system folder
  (`mp_free`: `/usr`, `/etc`, `/bin`, `/dev`, `/root` and the like), links followed.
- When two devices have one UUID (a snapshot, a `dd` copy) the line names the
  `/dev/mapper` path, or is refused; after mounting, the source is compared.
- Unmount is refused for those, for the folder the session is in, with something
  mounted below, and while anything uses it: `USERS_SH` looks through `/proc` as root
  for open files, and through each other mount namespace for the same folder of the same
  file system (umount would work, and the container would keep it), except mounts that
  follow ours.
- `x` only grows; a partition (`growpart`, dry run shown first) needs its name typed.
- Stopping a check never stops a rebuild. A snapshot is removed after its name is
  typed; the attributes of `lvs` tell what is a snapshot, asked again right before.
  An `origin` alone does not: cached volumes have one too.

**Verbs:** see `tool.conf`. **`--check`:** `smart raid scrub lvm mounts shares`; what a
machine does not have is `na`, a missing smartctl or root too. A scrub is late after
`STO_SCRUB_DAYS`; md keeps no date of its last check, so it is never late. Health
names this tool as owner of its mounts row.

**Limits.** Changes on Linux only. Tested on real loop devices with LVM, ext4 and
partitions; SMART, md, ZFS, btrfs, NFS and macOS on saved output only. Disks behind a
hardware RAID controller need `smartctl -d` by hand. No quotas.
