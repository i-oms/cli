# vm tool: plan

Goal and design: "N6 `vm`" in the root `PLAN.md`. The contract, the decisions and the limits
are in [AGENTS.md](AGENTS.md).

## Status

| Open                                                                            | State  |
| ------------------------------------------------------------------------------- | ------ |
| A run on a real Proxmox host, reading first, then a guest that is not used      | active |
| Saving an edit (`e`) on Proxmox: `/etc/pve` was never written to                | active |
| A run on Windows with Hyper-V, with the rights and without                      | active |
| A run with Multipass and with LXD (snapshot, restore, delete, edit)             | active |
| libvirt with a guest that has a system: shut down, pause and resume             | active |
| Incus with a guest that runs: shut down, reboot, resize, console                | active |
| Podman on a host with cgroups: resize and start at boot of a running container  | active |

Next step: `toolbox vm --list` on such a machine and compare with the hypervisor's own list.

## Verification

- `./check-frames.sh --quick vm`, `./check-theme.sh`, `./check-keys.sh`, `./check-gate.sh tools/vm/run.sh`
- Live: libvirt with QEMU (`debian:12`), Podman (`quay.io/podman/stable`) and Incus (`debian:13`) in
  throwaway containers; the others with stand-in programs and `VM_FIXTURES`.
