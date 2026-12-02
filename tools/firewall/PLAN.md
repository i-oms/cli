# Firewall Manager — Work Plan

For the `firewall` tool (`tools/firewall/`), drawing number `FWL-011`.
Workflow per [../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in
the root [PLAN.md](../../PLAN.md) Task 1.

**Files:** `run.sh`, `tool.conf` (name=Firewall, desc=Firewall rules, open
ports, presets and lockout protection), `settings.conf`, `PLAN.md`.

---

## Status at a glance

| # | Task | Status |
| --- | --- | --- |
| 1 | Build the firewall tool | queued |

## Goal

One view and editor over whichever firewall the host uses — ufw,
firewalld, nftables, iptables (legacy, read + basic add/delete), macOS pf /
Application Firewall, Windows Defender Firewall — with presets, a
cross-check against listening ports, and **lockout protection** so a remote
admin never cuts off their own SSH session.

## Backends

| Backend | Status / list | Change |
| --- | --- | --- |
| ufw | `ufw status numbered verbose` | `ufw allow/deny/limit/delete N/enable/disable/default` |
| firewalld | `firewall-cmd --list-all-zones`, `--get-active-zones` | `--add-port/--add-service/--remove-*` + `--permanent` then `--reload` |
| nftables | `nft -a list ruleset` (read; rules shown by table/chain/handle) | `nft add rule … / delete rule … handle N` on an `inet filter input` chain only |
| iptables | `iptables -S`, `ip6tables -S` | `-A/-D INPUT` only |
| macOS | `/usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate --listapps`, `pfctl -sr` (read) | app allow/block, stealth mode |
| Windows | `netsh advfirewall show allprofiles`, `netsh advfirewall firewall show rule name=all dir=in` (parsed; large — background) | `add rule name=… dir=in action=allow protocol=TCP localport=…`, `delete rule`, `set rule … new enable=no` (needs elevation; detected) |

## Sheets

| # | Sheet | Rows | Detail |
| --- | --- | --- | --- |
| 01 | STATUS | backend, enabled, default policies (in/out), logging, profiles/zones | warnings: disabled, default allow incoming |
| 02 | RULES | normalized rules: action, direction, proto, port(s), source, comment | raw rule text, backend id (number/handle/name), enabled |
| 03 | EXPOSURE | listening ports (same parsers as the ports tool — shared helper) × rules: open+listening (mint), listening but blocked (dim), allowed but nothing listens (amber), listening on 0.0.0.0 with no rule and policy allow (coral) | the process |
| 04 | PRESETS | web (80, 443), ssh (22 or the detected sshd port), mail, databases (local only), docker-swarm, k8s node, custom sets saved in `presets.conf` | the rules it would add |

## Keys

`i` add rule (form: allow/deny/limit, port or range, proto, from CIDR,
comment), `d` delete, `t` enable/disable rule (where the backend supports
it) or the firewall itself on STATUS, `Enter` apply a preset (preview →
confirm), `e` edit (= delete + add, previewed as both commands), `v` raw
backend output, `L` firewall log (ufw `/var/log/ufw.log`, journal), `B`
backup rules (ufw files / `nft list ruleset > file` / `netsh advfirewall
export`), `U` restore a backup, `r`, `/`.

## Advanced — lockout protection

- Detect a remote session (`$SSH_CONNECTION`) and the sshd port; any change
  that would block it (enabling with default deny and no allow for that
  port, deleting that allow rule) is refused unless the user types the port
  number to confirm.
- "Safe apply" for risky changes (enable, default policy, nft rules):
  schedule an automatic rollback in N seconds (`(sleep 60; restore) &`
  detached with `nohup`), apply, then ask "still connected? keep it?"; no
  answer → rollback runs.

## Steps

- [ ] 1. Detection + read-only parse for ufw, firewalld, nft, iptables,
      Windows, macOS.
- [ ] 2. EXPOSURE using a shared listeners helper (extracted with `ports`).
- [ ] 3. Add/delete/toggle per backend + presets.
- [ ] 4. Lockout guard + timed rollback; backup/restore.
- [ ] 5. Verify + docs, clear task.

## How to verify

Fixture outputs per backend; live in containers with `NET_ADMIN`
(ufw on ubuntu, nft on alpine, firewalld on fedora where feasible): add,
delete, preset, rollback timer firing; Windows `netsh` read-only on this
host; frame sweep.

## Known limitations (expected)

nft/iptables editing is limited to the INPUT chain; macOS pf is read-only;
Windows needs an elevated shell for changes.

## Next step

Queued after `cron`.
