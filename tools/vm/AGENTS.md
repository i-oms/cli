## 5zj. The vm tool (`tools/vm/`)

Guests of libvirt, Proxmox VE, LXD, Incus, Podman, Multipass and Hyper-V in one list. A sheet
tool (GUESTS, SNAPSHOTS, STORAGE, NETWORKS, HOST). WSL distros belong to `wsl`, Docker containers
to `docker`; the guest `DockerDesktopVM` is shown and never changed.

**One backend = two functions.** `scan_KIND` prints lines (`B` itself, `G` guests, `D` disks, `S`
snapshots, `P` storage, `N` networks; the format is above `AWK_LIB`), `cmd_KIND OP GUEST [ARG]` puts
a command in `CMD` (several are split by `&&`) or the reason in `WHY`. Nothing else knows a backend,
except the questions, which say what it does differently. `lx` serves LXD and Incus.

**Scan.** Every backend runs in a process of its own with time limits. It always ends in a `B` line:
`up`, `partial` (a second question failed; the note says which), `denied`, `down`, `none`. One that
fails never hides the others, and `--check` reports it as unknown. `scan_clean` is the only way
out: no control characters, numbers that are numbers (`G_*`, `P_*` go into arithmetic). Without the
last line `Z|` nothing is taken: a full temporary folder must not look like "no guests".
The answers can hold cloud-init data and passwords: they live in a mode 700 folder that a trap
removes, and only named keys are kept.

- libvirt: `LIBVIRT_DEFAULT_URI`, else `qemu:///system`. Two `virsh` processes for everything, many
  commands in one argument, with a random marker between them. Only UUIDs go into that argument.
- `lxc` may be a script of Ubuntu that installs LXD when it is called: it is looked at, not run.
- Hyper-V: one PowerShell process; `$` and `'` of `HV_PS` are PowerShell's, no `"` reaches it.
  Arguments travel in the environment (`VMT_*`), never in the text. `Restart-VM` pulls the plug, so a
  reboot is `Stop-VM` and `Start-VM`. Without the rights `Get-VM` is silently empty: the group is
  checked first.
- A running guest without an address gets the one the neighbour table has for its card.

**Actions.** `guest_ok` refuses, `need_cmd` asks whether the backend can, the screen opens, the
question is asked, `same_now` reads the backend again and stops when state, addresses, disks or
snapshots differ, then `run_cmds`. `settle` polls until the guest is where it should be: a shut down
that a guest ignores is not reported as done (`VM_WAIT`, 60 seconds).

- `ours`: a guest whose address is the client or the server end of this SSH session is named, and
  its name has to be typed. An unknown address is said to be unknown.
- Force off, revert and delete want the typed name, deleting a snapshot the snapshot's name.
- **A guest and its disks are two questions**, and `--yes` never answers the second; the word `disks`
  after the guest does. libvirt and Podman (anonymous volumes) can keep them. Proxmox, LXD, Incus and
  Multipass cannot: a no there deletes nothing. Hyper-V leaves the files, the tool lists them.
- libvirt deletes named targets only (`--storage vda,vdb`, never `--remove-all-storage`): not what
  is read-only, shared, used by another guest, a base of another volume, or outside of every pool. When
  a base cannot be looked up, no disk is deleted. NVRAM and TPM state stay when the disks stay.
- Resize is checked against the host and says when it takes effect.
- Edit (`e`): libvirt, LXD / Incus, Proxmox. The diff hides secrets, name and uuid may not change, the
  definition is read again before it is saved, the old one goes to `backups/` (mode 600, it holds the
  secrets). Proxmox writes its file through `wf_put`.
- `hide` cuts passwords, `user.*`, `environment.*`, `cloud-init.*`, Podman's environment, commands and
  labels out of everything that is shown.

`HOST` compares what running guests may use with what there is. Guests without a limit are counted,
not guessed. A backend on another machine (remote URI, remote Podman or LXD) gets its own group.

**Tests without a hypervisor:** `VM_FIXTURES=DIR` reads recorded answers (`lv1`, `lv2`, `incus.list`,
`qm`, `pve/qemu-server/*.conf`…; `has.PROGRAM` says what is installed).

**What was checked against the real thing (2027-01-01):** libvirt 9.0 with QEMU and its test
driver (every action except resume; the guest had no system, so a shut down that succeeds was not
seen), Podman 6.2.1 (limits and restart policy of a running container could not be
applied there: no cgroups), Incus 6.0.4 (containers that are off: none could start in the test
container). The parsers gave the same result with bash 3.2 and 5, gawk, mawk, busybox awk and the
BSD awk.
**Only against stand-ins written from the documentation:** Proxmox, Multipass, the commands of LXD
(its JSON was that of Incus), Hyper-V (the real PowerShell with functions in place of the cmdlets),
`--keep-tpm`, the guest agents, the guard of the SSH session.
**Not run at all:** saving an edit on Proxmox (`/etc/pve` is a file system of its own; `wf_put` was only
tested on ordinary ones), edit on LXD, resuming a paused guest, deleting a Podman container together with its volumes.

**Limits:** no new guests from an ISO or an image. No clone and no disk removal on Hyper-V. Multipass
tells no size of a guest that is off. A change that waits for a restart is marked for Proxmox only. LXD
and Incus show the volumes of the default project. Backing files are found among the volumes of the
pools as libvirt last read them. Podman shows the containers of this user.
