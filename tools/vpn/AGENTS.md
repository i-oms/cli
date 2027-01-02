# AGENTS.md: the `vpn` tool

The root [AGENTS.md](../../AGENTS.md) (working agreement, invariants,
verification, pitfalls) applies here.

## 5w. The `vpn` tool

Entry: `tools/vpn/run.sh` (`./cli.sh vpn`, or directly). Drawing number
`VPN-024`, `group=network`. Manages **WireGuard** (`wg`, `wg-quick`;
WireGuard for Windows' `wg.exe` / `wireguard.exe`) and **Tailscale**
(`tailscale`) on Linux, macOS and Windows: tunnels, peers, configs and the
system around them. **OpenVPN** servers and **strongSwan** (`swanctl`) are read, not
run: the services tool starts and stops them, and the one change here is revoking an
OpenVPN client. Flags: `--list`/`-l` (plain tables of the four sheets;
exit 0, also with nothing installed), `--help`/`-h` (header lines 5–20). No
TTY → `--list`. Both work from a lone copy of the folder: `--list` calls
no `lib/tui.sh` function, and the libraries it can use are guarded by `[[`-guarded one-liners for
`nt_nopc` and `nt_ssh_session` (no SSH detection in a lone copy; when only `NT_SSH_IN` is set, nobody
can tell the tunnel, so the guards ask); Tailscale
needs `UT_FLAT_AWK` from `lib/util.sh` and says "needs lib/util.sh"
without it. Env: `VPN_WG_DIR` (config folder; default `/etc/wireguard`, on
macOS the first of `/opt/homebrew/etc/wireguard`, `/usr/local/etc/wireguard`
that exists), `VPN_STALE` (15 minutes without a handshake), `VPN_EXPIRE_WARN`
(7 days), `VPN_EASYRSA` (the easy-rsa folder, when it is not found by itself),
`VPN_IP_URL` (who answers the leak test with the public address; default
`https://api.ipify.org`), `VPN_FIXTURES=DIR` (replay recorded output; turns every
change off).

**Actions without the TUI** (`cli_verb`, docs/dev/dispatcher.md): `up` / `down
TUNNEL`, `peer-on` / `peer-off PEER`, `expire PEER DATE`, `expire-run`, `auto-on` /
`auto-off`, `lookup [PEER]`, `revoke CLIENT`, `leak-test` (exit 1 on a leak). A peer is
named by its name, its key or `TUNNEL/NAME`. A Tailscale login needs a terminal.

**Secrets (the rule this tool is built around).** A server's private key
and every preshared key are never shown, logged, passed as an argument or
held in a bash variable. `VP_DUMP_AWK` drops field 2 of a `wg show all
dump` interface line and field 3 of a peer line inside awk; `VP_CONF_AWK`
never prints `PrivateKey` / `PresharedKey` lines (it only notes that a
`PrivateKey` exists); a config's public key comes from its `PrivateKey`
line piped straight into `wg pubkey` inside the root `sh`. `v` shows a
config through `VP_MASK_AWK` (`= (hidden)`, case-insensitive,
commented-out key lines too). Actions make
key material under `umask 077` in a `mktemp -d` folder (`VP_TD`, removed
at the end of the action and in the EXIT trap) and hand it to `wg set` and
the config writers by file path. The one exception: `i` prints the new
peer's own client config once on the action screen (not through `page`,
whose viewer keeps a copy until the tool exits), since it has to be handed over;
saving it (0600, never over an existing file) or copying it is optional. The QR code
(`vp_qr`, asked first with the warning that whoever photographs it has the key) gets
the config through qrencode's stdin, is drawn by `run_tty` outside the frame, and the
screen and its scrollback are cleared after Enter; nothing is stored.

**Sources** (`scan_job`, one background job, one batch and one `wait`).
Root-only data is read as root, through `sudo -n` when sudo is cached
(`vp_via`: `root` / `sudo` / `admin` / `none`, one `sudo -n true` probe), so
the scan never prompts. In parallel: `wg show all dump` (`X|wg|ok` /
`denied` with the error, `missing`); Linux `ip -o link show type wireguard`

- `ip -o addr show`, macOS `ifconfig` (interfaces up without root, and
  their addresses); the config folder through `VP_CONF_SH` (`ls -ln` modes,
  `VP_CONF_AWK`, public keys, macOS `/var/run/wireguard/*.name` utun names;
  Windows: `*.conf.dpapi` names only); autostart (`systemctl list-unit-files
'wg-quick@*'`; Windows `sc.exe query` for `WireGuardTunnel$NAME`, running =
  up); `tailscale status --json` flattened by `UT_FLAT_AWK` and reduced by
  `VP_TS_AWK`; system rows (`wg --version`, wg-quick, the kernel module /
  wireguard-go, IPv4/IPv6 forwarding from `/proc` or `sysctl`). Record
  lines: `O R Z X I P L A C F K N M U S Q Y` (see the comment above
  `scan_job`). `scan_apply` reads them all, then derives in a fixed order:
  live interfaces (named through the macOS map), interfaces seen only by
  `ip`, running Windows services, configs (a down tunnel when none is up;
  the folder is read as root when any `*.conf` in it is unreadable and sudo
  is cached, otherwise an unreadable file is listed by name with a note and
  the others still parse; empty files are listed),
  modes / keys / autostart, live addresses, live peers (named from the
  config's `# Name = …`, `# name: …`, `# Client: …` or `friendly_name`
  comment: one before a block's first key line or between its key lines
  names that block, one after its last key line names the next `[Peer]`;
  values lose an inline `# …` as wg-quick does, key lines match in any
  case), config-only peers of down tunnels,
  the tailnet and its nodes, then the SYSTEM rows.

More of the scan: `V/W/J` OpenVPN (`VP_OVPN_SH`: server configs, status file v1–v3,
the easy-rsa `index.txt`, days left of the revocation list), `D/H` strongSwan
(`swanctl --list-sas` / `--list-conns`), `w` what `tailscale serve` / funnel publish,
`E` the expiry schedule, `T` traffic. `scan_traffic` keeps
`state/traffic` (`key|first|last|rx|tx|day:bytes …`, 0600, under `ut_lock`): the growth
of the counters since the last scan goes to the UTC day, a counter that went back counts
from zero, 30 days are kept and a peer not seen for 90 is dropped. It only knows what a
scan saw: between two scans the bytes go to the day of the second.

**Comments the tool keeps in a config**, with the position rule of `# Name`:
`# Expires = YYYY-MM-DD` (works until the end of that local day) and `# Since = DATE`
(when the key was made; written by `i`, `N` and `K`). A peer that is **off** is its
`[Peer]` block, header to last key line, behind `#~ `; the name above it stays. The edits
(`VP_PEER_AWK`, run by `VP_EDIT_SH`) find the block in the file as it is now by public key
and expected state, and change nothing when it is not there as it was read. A config with
`SaveConfig = true` is refused, since wg-quick would write over it.

**The expiry rule** (`VP_DUE_AWK`). A peer whose last day is over is switched off, with
two exceptions: one that carries an SSH session at that moment stays until a later run,
and the last peer that is on in a tunnel is never switched off (when all have expired,
the one with the latest date stays). Neither is silent: each run says it in
`.toolbox-expire.log` next to the configs and in syslog, and `--check` is critical while
an expired peer is on. The schedule (`A`) is a root-owned `sh` script in the config
folder, so it does not depend on this checkout, and one hourly line
(`# cli-toolbox-vpn-expire`) in root's crontab; it is refused when somebody other than
root can change the folder or the way to it. `expire-run` runs the same code once.

**Sheets** (`1`–`4`): tunnels (dot green up, dim down, yellow for a
tailnet that needs a login; aux `wireguard` / `tailscale`), peers (WireGuard:
green handshake within 180 s, yellow older, dim never or tunnel down, the
status is the handshake age; Tailscale: online / offline / `exit node`),
configs (up / down, yellow when the file is readable by group or others,
aux `:port`), system (access, `wg show` when denied, config folder,
Tailscale state, health and login URL, one `port NAME` row per configured
`ListenPort` that names the firewall).

**Keys.** `Enter` tunnel → its peers (sheet 2 filtered by the tunnel
name) / peer → ping / config → view (`up / down` on Windows) / system row →
the tool it names · `t` up / down: `wg-quick up|down PATH` as root, or
`systemctl start|stop wg-quick@NAME` when that unit is enabled and the
folder is `/etc/wireguard`; a live interface without a config is deleted
with `ip link delete` (Linux); Windows `wireguard.exe
/installtunnelservice PATH` / `/uninstalltunnelservice NAME` (elevated
only); Tailscale `tailscale up` / `down` (root on Linux). Down is confirmed
· on a peer `t` switches it on or off: in the config, and live with `wg set … remove` /
`wg addconf` · `X` end date (a date, a number of days or `never`) · `A` the hourly expiry
check, on or off · `N` new tunnel (`do_new_tunnel`): name, address range (the next free
one is offered; one that overlaps an existing route, address or config is refused), port,
NAT or not; the config, NAT and forwarding lines are shown before the write (0600, never
over an existing file), then the firewall tool opens the port and the tunnel can be
started, over SSH with the `lib/undo.sh` timer · `R` looks the host name of an endpoint up
again and sets the new address after asking (wg resolves only once) · `T` leak test:
routes, IPv6 and DNS are read here; the public address is asked only after a question that
names the service · `d` on an OpenVPN client revokes it: name typed, `easyrsa revoke` and
`gen-crl`, and the server's copy of the list replaced
· `x` Tailscale exit node: a numbered list of the nodes that offer one, `0`
clears; on the peers sheet it picks the selected node; `tailscale set
--exit-node=IP` · `i` new peer (configs with a `ListenPort`, not Windows):
name (`[A-Za-z0-9._ -]`, unique in the config), address (the next free
IPv4 in the first IPv4 `Address` subnet, /8–/30; refused outside it, when
taken or the server's own), the server's public host (default: the SSH
session's local address; an IPv6 one is written `[addr]:port`, brackets
typed or not), split (the tunnel subnet) or full tunnel, DNS;
backup, `[Peer]` with `# Name =` appended, `wg set … preshared-key FILE
allowed-ips IP/32` when up, the client config shown once · `e` backup,
`edit_file` (sudo -e when not writable), then `wg syncconf IF <(wg-quick
strip PATH)` when up and confirmed (peers and keys only; Address, DNS,
MTU need `t`) · `v` masked view (sudo -v first when the file needs root) ·
`K` rotate the private key (the name typed, always): backup, the first
`PrivateKey` line replaced from the key file by `VP_SETKEY_AWK` (temp file,
`chmod 600`, `mv`), `wg set IF private-key FILE` when up, the new public key
shown and offered for the clipboard (a key file that cannot be read or
is not base64 leaves the config untouched, exit 3) · `d` remove a WireGuard peer: from the
config by `VP_PEER_AWK` (the block and the name comments right above
it; other comments and blank lines stay)
only when the config lists it, and live with `wg set IF peer KEY remove` ·
`p` ping (`tailscale ping -c 3`, or `ping -c 3` / `-n 3` the peer's first
/32 or /128; asks when there is none) · `y` copy a public key / tailnet IP
(`ut_clip`) · `S` `sudo -v`, then rescan (the scan uses the cached
credentials) · `O` firewall (configs, system ports) / net (tunnels,
peers). Config writes are `vp_*` functions run through `run_shown`, which
`cmd_label` prints in words (`append [Peer] “tablet” (AbCdEfGh…) to
/etc/wireguard/wg0.conf`); every write goes through `w_root`.

**Backups.** Before `i`, `e`, `K`, `t`, `X` and `d`: `cp -p` to
`.NAME.conf.bak-YYYYmmdd-HHMMSS` next to the config, the newest 5 kept
(sorted by name: `cp -p` keeps the original's mtime, so `ls -t` cannot
order them). Key material never leaves the config folder.

**Guards.** `nt_ssh_session` (`lib/net.sh`) gives the session's client and
local address. The session is on a tunnel (`ssh_on_tun`) when the local address is
one of the tunnel's, the route back to the client leads into it (`vp_route`, read
with the scan), or a peer's AllowedIPs (tailscale: the tailnet ranges) hold the
client; `0.0.0.0/0` and `::/0` count only when the route is not known. Then `t`
down wants the tunnel's name typed and `K` says the session drops. `t` up wants it
when the AllowedIPs (these two included) or the Address of the config hold the
client, when the config cannot be read, and for tailscale always over SSH
(`up_cuts`): there is no undo timer here. `e` wants it before `syncconf` when the
[Peer] blocks that hold the client changed, or the tunnel's keys or port while the
session is on it (`own_part`). `d` wants the peer's name typed when its AllowedIPs hold
the client; a full-tunnel peer when the session is on the tunnel and no other peer
is more exact. Switching a peer off has the guard of `d`. Any exit-node change over SSH
wants `tailscale` typed (routing can cut the session). Every change is off
while `VPN_FIXTURES` is set.

**Verification log (2027-01-02, VPN-1 to VPN-9).** Live in throwaway containers
(Debian 12 as server, Alpine as client and IPsec peer; kernel WireGuard), by verb and
through a scripted pty. Done, refused, `--dry-run` and `--read-only`: peer on / off, end
date, expiry run and schedule, endpoint lookup, revoke, leak test (a stub server), new
tunnel and new peer. Also: the name typed with a faked `SSH_CONNECTION`; the expiry rule
with a real SSH session through the tunnel, with all peers expired and with one left,
under dash and busybox ash; a tunnel started over SSH and undone by "no"; a config
changed between scan and action; a sudo user and a user without rights; traffic totals
across a tunnel restart. A search for the generated server and preshared keys found none
in the screen logs, the action log, the state or temp folders; the QR code's terminal log
holds the code but not the key as text. Fixtures under `bash:3.2`. `check-frames.sh
--quick vpn` 1,506 frames on bash 5 and 3.2, `check-theme`, `check-keys` clean.

**Verification log (2026-12-17, Windows 11 Git Bash bash 5.3 + Docker
29.10.1 on a 6.6 WSL2 kernel with WireGuard built in).** `bash -n`,
`check-theme`, portability greps clean; `--list` on this host (nothing
installed) 0.4 s, exit 0. Live in throwaway `debian:12` containers with
`NET_ADMIN` and wireguard-tools 1.0.20210914 (server `wg0` + a down `lab`
config with mode 644, client `home`, a real handshake): `--list` as root,
as a sudo user without and with cached sudo (under a pty), and as a user
without sudo; no server private or preshared key in any output. Helpers as
root: `next_free`, backup rotation, append + live `wg set`, `syncconf`
(the client still pings), remove (a missing key leaves the file
unchanged), rotate, masked view, both SSH-guard matches. Through the TUI
(`script` + scripted keys): `i` (the generated client config brought up
in a third container pings the server), `K` (both clients re-handshake
after taking the new public key), `S` with a sudo password, `t` up and
down as a sudo user, `t` down refused on a wrong typed name with a faked
`SSH_CONNECTION`, `d` on a live-only peer, `e` + `syncconf`, `Enter` ping;
no server secret in any TUI log. bash 3.2.57 (the `bash:3.2` image,
busybox userland, wireguard-tools 1.0.20260223): `--list` and every
config helper. A real logged-out `tailscaled` 1.104.7 (userspace,
in-memory state): `NeedsLogin`, version and health parsed. Fixtures:
Tailscale Running with an exit node and a `|` in a host name, macOS (utun
map, `friendly_name`), Windows (DPAPI names, a running tunnel service,
`wg show` denied); planted fake keys never reach the output. `handle_ev`
driving: sheet switches, `Enter` on a tunnel (a kept filter, `Esc`
clears it), `not_here` toasts, changes off under fixtures. Frames:
`check-frames.sh --full vpn` 22,575 frames, then `--quick vpn` 1,146 after
the label fix, 0 failures. `check.sh --quick --no-frames` passes.

**Independent review (2026-12-17, task V2).** A separate tester agent
found ten defects; all were fixed and re-tested in throwaway Debian 12 and
`bash:3.2` containers: one unreadable config hid the rest, the client
config stayed in the viewer's temp copy, a name comment named two peers
(and, after the first fix, the wrong one: the position rule above),
inline comments broke addresses and keys, commented keys showed in `v`,
`d` ate commented interface lines, `K` could write an empty key, IPv6
endpoints had no brackets, `in_cidr` failed on `08`, empty configs were
missing, and macOS without root showed every tunnel down (a utun with the
config's address now counts as up; untested on a Mac). `i` end to end
with an IPv6 host, `check-frames.sh --quick vpn` (1,146 frames) and
`check.sh --quick --no-frames` pass.

**Known limitations.** Not run: a real TTY (mouse, truecolor, alt-screen
restore, the editor round trip), macOS (wg-quick, utun names, Homebrew
paths) and Windows `wireguard.exe` beyond fixtures, a live tailnet (`x`,
`tailscale ping`, `up` / `down`), and the jumps to firewall and net.
`tailscale up` waits for a login URL to be used (Ctrl-C stops it).
IPv6-only tunnels get no next free address in `i` (IPv4 only). Windows
configs are encrypted by WireGuard for Windows: names only, no `i` / `e` /
`K`, and no addresses for the SSH guard there. The macOS App Store
WireGuard app (Network Extension) is invisible to `wg`. Tailscale's serve, funnel, routes
and key expiry were read from hand-made output in the documented shape, never from a live
tailnet. Nobody has scanned the QR code with a phone. `N`, `A` and peer on / off are not
offered on Windows, whose configs are encrypted. With NAT, `N` covers IPv4 only.

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. Address, peers, last handshake, endpoint and
traffic. Keys are never a column.
