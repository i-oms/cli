# AGENTS.md: the `firewall` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5k). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5k. The `firewall` tool

Entry: `tools/firewall/run.sh` (`./cli.sh firewall`, or directly). Drawing
number `FWL-011`. Flags: `--list`/`-l` (status, rules, exposure, presets;
works from a lone folder, the exposure table needs `lib/ports.sh` and is
skipped there), `--help`/`-h` (header lines 5–20). No TTY → `--list`. Env:
`FW_BACKEND` (force one), `FW_ROLLBACK` (undo-timer seconds, 10–900,
default 60), `FW_PRESETS`, `FW_BACKUPS`, `FW_STATE` (files next to the
script by default), `FW_ALF` (the macOS socketfilterfw path, for tests),
`FW_SSHD_CONFIG`, `FW_SYSTEMD_DIR`.

**Actions without the TUI** (`cli_verb`, docs/dev/dispatcher.md): `allow` /
`deny` / `delete PORT[/PROTO] [FROM]`, `keep`. Incoming rules only, tcp by
default, no macOS. `delete` needs exactly one match and takes the IPv6 twin
along in the same plan (`DEL_TWIN`), so one undo restores both. Without a
terminal `un_keep` (lib/undo.sh) leaves the timer armed and `keep` stops it (every
session's timer).

**Backends** (`scan_job`, one batch in the background): Linux picks
firewalld when it is running, else ufw when installed, else nft, else
iptables (`X` cycles through every one present). macOS: the application
firewall (`socketfilterfw`: global state, stealth, block-all, logging,
per-app allow/block) and pf read-only. Windows: `netsh advfirewall` (all
profiles + the active one, `show rule name=all verbose` — one call, ~1 s for
650 rules). The MSYS-off wrapper is `lib/net.sh`'s `nt_nopc` (was the
tool-local `wcmd`); a lone copy defines the same one-liner `[[`-guarded so
`--list` still reads `netsh` on Windows. Rules are read as root: root, `sudo -n` when it works without a
password, else `S` (`sudo -v` in the open terminal, then `sudo -n`);
without it the scan reports "needs root" (`NEED_ROOT`) and edits are
refused. ufw rules come from `ufw show added` (works while inactive, keeps
the user's order, one spec for v4 and v6) and are deleted by that spec,
never by number. nft: `nft -a list ruleset`, every base chain with its hook
and policy (`H|` lines), handles as ids, a catch-all drop/reject detected
(new rules are `insert … position <handle>` above it); new input rules go to
the first input chain (inet preferred), and the first rule on an empty
ruleset creates `inet filter input`. iptables: `-S` for v4 and v6, rules
numbered per chain (`-D CHAIN N`), adds go to both families when the source
is "any", above a catch-all (`-I`). firewalld: `--list-all` per active and
default zone; services map to ports through a small table; changes are
`--permanent` + `--reload`, a source or a deny becomes a rich rule; zone
targets are the policy. Windows rules carry their program and service; a
rule with no program, protocol or port is an app-package (or per-user)
rule whose scope netsh does not show, so it never counts for a listener;
rules outside the active profile do not count either.

**One evaluator** (`fw_eval proto port src`, fork-free) answers "would a new
connection get in": first match then policy (ufw, iptables), every input and
prerouting filter base chain of a matching family must accept (nft; nat chains and
`flags dormant` tables do not count), block wins (Windows, firewalld rich rules
approximated), block-all (macOS). `ev_walk` goes through a chain and into the chains it
jumps to (`U_JMP`: a chain, `=chain` for goto, `<` return, `?` a verdict nobody can
tell: a vmap, a queue, an unknown target). `rule_hits` answers no, surely, or perhaps
(`RH_MAY`): perhaps = a match word the parser does not know (`U_UNK` 1; a mark, a set, a
destination, "not", a concatenation, a Windows range or LocalSubnet; 2 = only a source
port), or an interface. A connection state without "new" (`U_IF` `ct`) and `lo` never
match a new packet from outside, one with "new" (`ct new`) and `! -i lo` surely do. `U_UNK` 3 = a
rate limit: its allow lets in, its deny stops only the excess. Such a rule decides
nothing: it leaves its index in `EVA` (it may let in) or `EVD` (it may stop, with the
`EVA` rules in front of it: `9:3,7,`; `x:` is what surely stops), and a listener or
session that hangs on it is "unknown". For the sheets a deny counts only when it is
about the port, an interface or a source (`EVX`), and bridges and tunnels (`docker0`,
`wg0`, …) are not "outside"; the guard looks at both. **A parser that learns a new match
word must either model it or keep the flag.** A rule with `U_UNK` or `U_IF` cannot be
edited in the form (it would lose them). Without root every exposure is "unknown". The exposure
sheet evaluates each listener (`lib/ports.sh`) as its own program (Windows
program/service rules), shadowed rules are flagged ("never reached: an
earlier rule decides first"), and the lockout guard evaluates the pending
change through overrides: `EVO_ON` (on/off), `EVO_POL` (policy), `EVO_SKIP`
(a deleted rule; `EVO_SKIP2` others that go with it: the IPv6 twin, or on Windows
every rule of that name, `same_name`), `EVO_EN` (Windows rules being turned on), `EVO_ADD` + `EVO_ACT` + `EVO_POS`
(a rule being added, what it does and the position where it will land; ufw replaces a
rule that differs only in its action, so there it is that rule's place), `EVO_OPOL`
(outgoing policy), `EVO_ZONE`, `EVO_RELOAD`. `as_now CMD` runs without them.

**Changes are plans.** Each action fills `PLAN` (one argv per command,
`\x1f`-joined, mode `R` as root / `W` a Windows program / `U` the user),
previews it with `cmd_label` (sudo shown when it applies), confirms, then
runs it with `run_shown`. No `eval`. "any" protocol with ports becomes a TCP
and a UDP rule. `e` refuses a rule that is not tcp, udp or any, in or out
(ICMP, forward, log): the form would widen it. Windows edits use `set rule … new …`; elsewhere an edit is
delete + add, previewed together. With iptables it changes only the family of its rule,
and the number of the catch-all counts from after the delete (`EDITED`).

**Lockout guard and timed rollback.** `guard` compares "SSH reachable now"
with "after the change" for the session in `SSH_CONNECTION` (Windows: as
`sshd.exe`); a change that would cut it needs the port typed back. Turning
the firewall on offers to add an allow for the SSH port first; the guard still looks
after that. ufw with `IPV6=no` drops all IPv6 (`POL_IN6=closed`), so an IPv6 session
is not allowed whatever the rules say. Windows: turning on the active profile goes
through the guard (`PROF_OFF=1`: it does not filter now). A preset's
deny rules go through `guard` too, each against today's rules (so a preset
that allows SSH first may still ask; one typed port covers the whole preset).
A restore cannot be modelled, so over SSH it always wants the port (`ssh_ack`).
`NT_SSH_IN=1` with `NT_SSH=0` (SSH, but the port is not known): closing any port of
`SSHD_PORTS` (its config: `Port`, `ListenAddress`; and every port an `sshd` listens on) wants it typed. nft and iptables have no off switch: `fw_eval` judges a
pending deny or policy there also when nothing exists yet.
Over SSH "cannot tell" means ask (`change_cuts`): `ev_weaker` compares `EVD` now and after
the change, and asks when a rule may newly stop the session or has lost a rule in front
of it that may have let it in. When the rules do not explain the session at all, every
change that could be what lets it in asks too (`rule_may`); an unrelated port or source
does not. An address nobody knows is judged as an IPv4 and an IPv6 one.
iptables has its own IPv6 policy (`POL_IN6`). Answers count on nft and iptables: an
outgoing policy or deny that would drop them asks (`out_pass`). Starting the nftables
service always asks over SSH: its rules are in its own file. firewalld: only the zone
of the session counts (`SES_ZONE`: its address, else the interface that leads back to
it; not known = the zone that changes), the zone target goes through the guard, and
what exists only at runtime (`RT_IDX`) is gone with the `--reload` of any change.
A console session is only warned.
Risky changes
— on/off, policies, profile/zone targets, deny/reject adds, deletes of
allow rules, edits, restores, and every change made over SSH — arm a
rollback first: a backend-native snapshot (`tar` of `/etc/ufw` or
`/etc/firewalld`, `nft list ruleset` with `flush ruleset`, `iptables-save`
v4+v6, `netsh advfirewall export`, ALF global state), checked to be
non-empty and to load again (`nft -c -f`, `iptables-restore --test`; nft lists some rules
made by iptables that it cannot load: then there is no timer, no backup and no save for boot,
and the message names the iptables backend), then `nohup sh state/rollback-<stamp>.sh` started as root; it
sleeps `FW_ROLLBACK`+5 s and restores unless its own
`rollback-<stamp>.token` is gone (one script and token per change, so an
older timer never runs a newer script). Removing the token is the claim: the
timer and the answer both use `rm` without `-f`, and only one succeeds. The
keep prompt waits for what is left of `FW_ROLLBACK` since the timer started
(`ARM_AT`); with nothing left the change is undone without asking, and a "y"
that comes after the timer fired is reported as undone and the snapshot is
restored once more. `un_now` removes the token only after the restore
worked, so a failed or interrupted undo is said in red and left to the timer.
A pending deny of an IPv6 network is assumed to hold an IPv6 session (no
prefix arithmetic). The keep prompt is `read -t`; "y"
removes the token, "n" / no answer / EOF restores at once, and a killed
session leaves the timer to do it. The status sheet shows an armed timer
(Enter keeps, `U` undoes now). nft and iptables can save the live rules for
boot (`/etc/nftables.conf` with a `.bak`; `netfilter-persistent save` or
`/etc/iptables/rules.v4`/`.v6`). Service on/off needs a running systemd
(`/run/systemd/system`), else it is refused with a reason.

**Scan hand-over.** The TUI's job is `scan_full`: `scan_job`, `scan_apply`
and `derive` (exposure check, presets, tallies; seconds on Windows) all run in
the background, and the finished variables come back as `V|name|value` /
`A|name|v<US>v<US>` lines that `full_apply` loads. A new variable set by
`scan_apply` or `derive` must be added to `FW_VALS` or `FW_ARRS` (keep `U_HIT`
last: it marks a complete result). `--list` and the frames use `scan_apply`
and `rebuild` directly.

**Detail pane (U1).** `fw_tally` runs once per `derive` (never per
frame) and counts the rules by action (`TA_*`), by chain / zone (`TG_*`,
each rule's place `U_POS`), the exposure verdicts (`TE_*`) and, for nft,
the packet counters already in each rule's text (`counter packets N`,
`U_HIT`; no new command). The status pane's firewall row adds the action
`det_stack`, rules per chain / zone as `det_bars` (when there are two or
more) and the exposure check as a stack; a rule adds an "evaluation"
section (its order in the chain — not for netsh / firewalld, which are
unordered — the policy that applies after it and, for nft, its hits plus
the hits of every counting rule in the chain as bars, the rule accented);
an exposure row repeats the exposure stack; a preset shows an "applied"
meter. `det_wrapf` was a copy of the library's `det_long` and is gone.
iptables counters need `-v` (not read) and netsh has none.

Verified (2026-12-02): frames 11,808 (ufw full sweep, a 608-rule Windows
fixture, nft, iptables, firewalld, macOS, small Windows, SSH-session
variants, pending/none), 0 failures. Live in throwaway containers with
`NET_ADMIN`: ufw 0.36 on Debian 12 38/38 (add allow / deny range with the
undo kept / declined, enable refused over SSH without an allow, enable with
"allow 22 first", delete-22 refused, **timer fired after the session was
killed and restored the policy**, backup/restore, preset, exposure
blocked → allowed, edit, logging, custom presets, disable, delete while
inactive, `--list` as root and "needs root" as a plain user); nftables
1.1.6 + iptables 1.8 (nf_tables) on Alpine 36/36 (first rule creates the
table, sets and sources, insert above the catch-all, policy drop over SSH,
delete-22 refused / allowed with the port typed then undone, harmless deny
below the 22 accept passes, timer restore, delete by handle,
backup/restore, save for boot, edit, exposure, preset; iptables v4+v6,
multiport above DROP, guard on a deny with policy accept, `-D` by number,
policies, save/restore, persist, no-off-switch); firewalld (Fedora, dbus +
firewalld by hand) 21/21 (ports, rich rules with a source and a drop,
remove service / rich rule, zone target, guard, log-denied, timer restore,
backup/restore, preset, exposure blocked/idle, no-systemd refusal); a
NOPASSWD sudo user 9/9 (rules read through `sudo -n`, commands shown with
`sudo`, the root timer started through sudo restored the policy, the user
deletes a root-made backup). Windows (Git Bash): the real firewall read only
and not elevated (653 rules, changes refused with a toast) and every change
command against a recording `netsh.exe` stub. Not verified: a real macOS
(ALF and pf by fixtures only), an elevated Windows shell changing the real
firewall (never done here by design), firewalld under systemd (`systemctl`
on/off), and a real TTY.

Limitations: Windows filters also have user/package scopes netsh does not
show (those rules are treated as scoped); firewalld evaluation approximates
rich-rule priorities; nft/iptables editing targets the input/output chains
only (forward and custom chains are read-only, `v` shows them); macOS pf is
read-only; the Windows undo timer is a detached Git Bash process (closing
the console may end it — the in-process prompt still undoes on "n" or no
answer).

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. A rule's direction, protocol, ports and
source; service, pid, address and deciding rule of an exposed port.
