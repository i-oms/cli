# VPN Manager — Work Plan

For the `vpn` tool inside this toolbox (`tools/vpn/`). Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1: add a task here before
touching the tool, mark steps as they land, and clear finished tasks
(invariant 13). The project task is R11 in [../../PLAN.md](../../PLAN.md);
the frame comes from the sheet layer in `lib/tui.sh` (DESIGN.md §5 "Sheet
tools"), smallest reference `tools/nginx/run.sh`.

**Files** (all in this folder)

| File            | Role                                                       |
| --------------- | ---------------------------------------------------------- |
| `run.sh`        | The TUI (`./cli.sh vpn`), `--list`, `--help`               |
| `tool.conf`     | Module metadata: name, description, entry, `group=network` |
| `frames.sh`     | Frame fixtures for `check-frames.sh`                       |
| `AGENTS.md`     | The tool's contract (§5w), written in step 7               |
| `settings.conf` | UI preferences (created on first change, git-ignored)      |
| `PLAN.md`       | This file                                                  |

---

## Status at a glance

| #   | Task                 | Status |
| --- | -------------------- | ------ |
| —   | No outstanding tasks | —      |

## Next step

One live run in a real terminal (cannot be done headlessly): Linux with a
real WireGuard server (mouse and tab clicks, `e` through the real editor
and back, `i` / `K` / `d` / `t` with a sudo prompt, resize between full and
compact), a Mac with wireguard-tools from Homebrew (utun names, `wg-quick`
under `/bin/bash` 3.2 calling Homebrew bash), Windows with WireGuard for
Windows in an elevated Git Bash (`t` through the tunnel service), and a
logged-in tailnet (`x`, `p`, `t`). The verification log is in
[AGENTS.md](AGENTS.md) (§5w).

---

## Design

**Backends.** WireGuard through `wg` / `wg-quick` (Linux, macOS with
wireguard-tools; Windows `wg.exe` + `wireguard.exe`) and Tailscale through
`tailscale` (all three systems). Either may be missing; the tool shows what
it finds and says what is not installed on the system sheet.

**Sheets**

| #   | Sheet   | Rows                                                                                                                                  |
| --- | ------- | ------------------------------------------------------------------------------------------------------------------------------------- |
| 01  | tunnels | WireGuard interfaces (up, or down with a config) and the tailnet itself                                                               |
| 02  | peers   | WireGuard peers and Tailscale nodes: endpoint, handshake / last seen, rx/tx, allowed IPs, online                                      |
| 03  | configs | `*.conf` in the config dir: address, listen port, peer count, autostart (`wg-quick@` unit / launchd / tunnel service)                 |
| 04  | system  | versions, IP forwarding, kernel module / wireguard-go, Tailscale backend state and exit node, the firewall's view of each listen port |

**Scan lines** (`|`-separated, one batch):
`T|backend|name|state|addresses|listen port|public key|peers|rx|tx|config`,
`P|backend|iface|name|public key|endpoint|allowed IPs|handshake epoch|rx|tx|keepalive|online`,
`C|name|path|mode|owner|addresses|listen port|peers|autostart`,
`Y|key|value|state`.

**Keys**

| Key             | Action                                                                                                             |
| --------------- | ------------------------------------------------------------------------------------------------------------------ |
| `Enter`         | details (tunnel → its peers; config → view)                                                                        |
| `t`             | up / down (`wg-quick`, `wireguard.exe /installtunnelservice` / `/uninstalltunnelservice`, `tailscale up` / `down`) |
| `x`             | Tailscale exit node: pick from the nodes that offer one, or clear                                                  |
| `i`             | new peer on a server config (below)                                                                                |
| `e`             | edit the config through `edit_file`, then offer `syncconf` if it is up                                             |
| `K`             | rotate the interface's key                                                                                         |
| `d`             | remove a peer (live and from the config)                                                                           |
| `p`             | ping a peer (`tailscale ping` / ping its first allowed IP)                                                         |
| `c`             | copy the public key / tailnet IP (`ut_clip`)                                                                       |
| `S`             | rescan through sudo (as ports)                                                                                     |
| `O`             | jump to firewall (system sheet) or net (a tunnel)                                                                  |
| `r / ? s / q Q` | standard                                                                                                           |

**New peer (`i`).** Asks name, allowed IPs (full tunnel or split), endpoint
host (the listen port comes from the config), optional DNS. It picks the
next free address in the interface's subnet, generates the peer's key pair
and a preshared key, appends a `[Peer]` with a `# Name = …` comment to the
server config, applies it live with `wg set` (keys passed as files, never
argv), and shows the client config once in `page` with a copy key.

**Decisions**

- **Secrets.** The server's private key and every preshared key are never
  shown, logged or held in a variable: the dump and the config parsers drop
  `PrivateKey` / `PresharedKey` inside awk, before bash sees them. Key
  material is made under `umask 077` in a `mktemp -d` folder, passed to
  `wg` by file path and removed afterwards. The one exception is the new
  peer's own client config in `i`, shown once because you have to hand it
  over (no file is kept).
- **Backups.** Before any write, the config is copied next to itself as
  `.<name>.conf.bak-<stamp>` (0600, root, newest 5), not into the toolbox
  folder, so key material never leaves the config dir.
- **Applying.** Changes to an up interface use `wg syncconf IF <(wg-quick
strip IF)` through `as_root`, so the tunnel stays up.
- **Windows.** Tunnel configs are DPAPI-encrypted (`*.conf.dpapi`): the
  configs sheet lists names only, `e` / `i` / `K` are not offered there,
  and `t` installs a `.conf` you pick (`pick_file`).
- **SSH guard.** `nt_ssh_session` gives the server-side address of the
  session. If it lies on a tunnel (a WireGuard interface address or a
  Tailscale IP), then `t` down, `K`, removing the peer it came through and
  clearing the exit node all want the name typed.

**Env overrides.** `VPN_FIXTURES` (recorded outputs, no live commands),
`VPN_WG_DIR` (config dir; default `/etc/wireguard`, Homebrew's
`etc/wireguard` on macOS).

**Test plan.**

- Fixtures for every parser and backend.
- Live: two Debian containers with `--cap-add NET_ADMIN` on this host's
  6.6 WSL2 kernel (WireGuard built in). Cover up / down, a real handshake,
  `i` then a working ping from the new peer, `K` then re-handshake, `d`,
  `e` + syncconf, the backup rotation, a root and a sudo user, and bash 3.2
  copied from the `bash:3.2` image.
- The SSH guard through a faked `SSH_CONNECTION`.
- A grep of a test run's output, captures and temp dirs for the private
  key, which must find nothing.
- Tailscale: fixtures only (no tailnet account here).

## Known limitations (expected)

- Not verified: a real TTY, macOS, Windows `wireguard.exe`, a live tailnet.
- The macOS WireGuard App Store app (Network Extension) is invisible to `wg`.
- OpenVPN and IPsec are out of scope.
