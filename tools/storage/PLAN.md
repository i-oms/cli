# Storage Manager — Work Plan

For the `storage` tool (`tools/storage/`), drawing number `STO-027`. Workflow
per [../../AGENTS.md](../../AGENTS.md) invariant 1; the task is N2 in the root
[PLAN.md](../../PLAN.md).

**Files** (all in this folder)

| File        | Role                                                        |
| ----------- | ----------------------------------------------------------- |
| `run.sh`    | The TUI (`./cli.sh storage`), `--list`, `--check`, `--help` |
| `tool.conf` | Module metadata, `group=system`                             |
| `frames.sh` | Frame fixtures for `check-frames.sh`                        |
| `AGENTS.md` | The tool's contract (§5za)                                  |
| `PLAN.md`   | This file                                                   |

---

## Status at a glance

| #   | Task                       | Status |
| --- | -------------------------- | ------ |
| N2  | Build the `storage` tool   | active |

Steps: the seven steps for every new tool in the root `PLAN.md` (section R10).

1. [ ] This file
2. [ ] `tool.conf`, `run.sh` skeleton
3. [ ] Parsers, tested on recorded output
4. [ ] Scan, lists, detail panes, frames
5. [ ] Read-only actions, then changes with their guards
6. [ ] Live tests, event driving, full frame sweep
7. [ ] Wire in: docs, health's owners, `disk`'s `O`

---

## Design

Backends, each optional: `lsblk` / `diskutil` / `Get-Disk`, `smartctl`,
`mdadm` + `/proc/mdstat`, LVM (`pvs`, `vgs`, `lvs`), `zpool` / `zfs`,
`btrfs`, `/etc/fstab`, `findmnt`, `exportfs` / `showmount`, `iostat` or
`/proc/diskstats`, `quota`, Windows Storage Spaces read-only.

Sheets: **devices** (tree: disk → partition → RAID / LV → filesystem → mount;
model, serial, size, SMART verdict, temperature, power-on hours, wear),
**smart** (attributes that matter: reallocated, pending, CRC, NVMe spare and
wear; self-test log), **raid** (md arrays and ZFS / btrfs pools: state,
members, sync progress, last scrub), **lvm** (VGs with free extents, LVs,
snapshots), **mounts** (`fstab` lines against what is mounted: missing,
not-in-fstab, by-name instead of UUID, options), **io** (per device: read /
write rate, utilisation, await; refreshed), **shares** (NFS exports and
mounts, SMB mounts: state, stale handles).

Keys: `T` SMART self-test (short / long) · `mount -a` dry test (`findmnt
--verify`), `R` start a scrub / RAID check, `i` new: fstab line (form: UUID
picked from a list, options presets), LV, LV snapshot, swap file, NFS mount,
`e` edit a fstab line, `t` mount / unmount, `x` extend: LV + filesystem
(`lvextend -r`), grow a partition (`growpart`), `c` fstrim, `d` remove what
the form can make (fstab line, snapshot), `v` raw, `U` restore fstab backup.

Guards: no partitioning, no `mkfs`, no `pvremove` / `vgremove`, no removing a
RAID member: those stay in the shell and the tool says so. fstab: backup
first, `findmnt --verify` (or a parse check) before install, and a line for
`/`, `/boot` or the toolbox's own filesystem wants the mount point typed.
Unmount is refused for `/`, the session's working folder and anything a
running container or service uses (named). Extending wants the new size
typed and shows free extents; shrinking is not offered.

`--check`: SMART failing or pre-fail attributes rising, a degraded array or
pool, a scrub older than N days, an fstab entry not mounted, a stale NFS
handle, a VG without free space when a thin pool is over N %.
disk: its volumes sheet gains `O` → storage on that device.
