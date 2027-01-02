# AGENTS.md: the `firewall` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5k). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5k. The `firewall` tool

Entry: `tools/firewall/run.sh` (`./cli.sh firewall`, or directly). Drawing
number `FWL-011`. Flags: `--export` (the rules as the backend's own script), `--list`/`-l` (status, rules, exposure, sets, forwards, presets;
works from a lone folder, the exposure table needs `lib/ports.sh` and is
skipped there), `--help`/`-h` (header lines 5–20). No TTY → `--list`. Env:
`FW_BACKEND` (force one), `FW_ROLLBACK` (undo-timer seconds, 10–900,
default 60), `FW_PRESETS`, `FW_BACKUPS`, `FW_STATE` (files next to the
script by default), `FW_ALF` (the macOS socketfilterfw path, for tests),
`FW_SSHD_CONFIG`, `FW_SYSTEMD_DIR`, `FW_SYSCTL_DIR`, `FW_SET_MAX` (100000 entries),
`FW_SET_BYTES` (4 MiB).

**Actions without the TUI** (`cli_verb`, docs/dev/dispatcher.md): `allow` /
`deny` / `delete PORT[/PROTO] [FROM]` (`allow … [FOR]`), `limit PORT [PER-MINUTE]`, `preset NAME` (or
rule text, checked like a preset file), `set-add` / `set-remove` / `set-load`, `keep`. Incoming rules only, tcp by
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
program/service rules), and the lockout guard evaluates the pending
change through overrides: `EVO_ON` (on/off), `EVO_POL` (policy), `EVO_SKIP`
(a deleted rule; `EVO_SKIP2` others that go with it: the IPv6 twin, or on Windows
every rule of that name, `same_name`), `EVO_EN` (Windows rules being turned on), `EVO_ADD` + `EVO_ACT` + `EVO_POS`
(a rule being added, what it does and the position where it will land; ufw replaces a
rule that differs only in its action, so there it is that rule's place), `EVO_OPOL`
(outgoing policy), `EVO_ZONE`, `EVO_RELOAD`, `EVO_SA` / `EVO_SB` (two rules that change
places). `as_now CMD` runs without them.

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
each rule's place `U_POS`), the exposure verdicts (`TE_*`) and the packet
counters (`U_CNT`, shown as `U_HIT`). The status pane's firewall row adds the action
`det_stack`, rules per chain / zone as `det_bars` (when there are two or
more) and the exposure check as a stack; a rule adds an "evaluation"
section (its order in the chain — not for netsh / firewalld, which are
unordered — the policy that applies after it and, with a counter, its hits plus
the hits of every counting rule in the chain as bars, the rule accented);
an exposure row repeats the exposure stack; a preset shows an "applied"
meter. `det_wrapf` was a copy of the library's `det_long` and is gone.

**Docker's published ports.** They are rewritten (DNAT) and forwarded, so no INPUT
rule, ufw rule or zone sees them. `scan_docker` reads the nat table (or Docker's nftables
tables `docker-bridges`) and walks a new packet through `DOCKER-USER` and the forward
chains (`dk_walk`); `docker` is asked only for names, at the local socket. `O|` is the
state (`DK_ST`: on, none, stopped, unknown, vm = Docker Desktop), `D|` a published port
with what happens to it (`D_VERD`: local, open, closed, maybe; `D_SRC` who gets in).
`build_expo` shows them instead of the `docker-proxy` listener: verdict `bypass` (open
although the rules block it), else open / exposed / unfiltered, `blocked` (DOCKER-USER
or the forward policy, firewalld's `StrictForwardPorts`), `unknown`. A container
without IPv6 is reached over IPv6 through Docker's own proxy: that is a normal listener, so
there the INPUT rules count and DOCKER-USER does not. A Docker that cannot be asked is
`unknown`, never "nothing bypasses".
Rows of DOCKER-USER have the direction `docker`. After the DNAT a packet has the
container's port, so rules ask conntrack for the published one:
`-m conntrack --ctstate DNAT --ctorigdstport P --ctdir ORIGINAL` (without `--ctstate
DNAT` a deny of 443 would also stop what the containers open); a plain `--dport` is shown as
`container:P`. An accept is `RETURN`, never `ACCEPT`: Docker's own rules stay in force. "Only from X"
is one `! -s X` DROP. The snapshot is the chain alone (`BK=dkuser`, `.dkr`, `.dkr.v6`): Docker
changes the other chains whenever a container starts. The chain is gone after a restart. The
nftables backend of Docker 29 has no such chain: reading only.

**IPv6 parity** (`other_ip` → `U_PAR`, `GAP6`): only with a global IPv6 address
(`IP6_ON`), only iptables, nft and ufw, only a rule for everybody that decides about its port
itself, and only when `fw_eval` surely says something else for the other version. `GAP6` 1: the
policies differ; 2: ip6tables cannot be read.

**Counters** (`U_CNT`, empty = no counter, which is not "never matched"): `iptables -v -S`
(ufw too, matched to its rules through the tuples in `user.rules` / `user6.rules`), nft
only with a `counter` statement, pf; none from firewalld and Windows. A reload starts them again and
nothing says when that was: the pane gives the uptime as the longest they can have counted.
Every nft filter rule written here has a `counter` in front of its verdict (on a limit
behind the set, so it counts the excess). Rules are compared by their fields or handle, never
by text, so one with and one without are the same rule; an old one gets a counter when `e`
writes it again. Files for boot and exports start at 0 (`NFT_CNT`); a snapshot or a backup
brings the numbers of its time back, and a moved nft rule keeps its own. The NAT rules of
a forward have none: only the first packet of a connection passes them.

**Order** (`build_flags`: `U_SHD`, the earlier rule that `covers` this one). Claimed only
when the earlier rule is terminal and every part of both is understood. `K` / `J` swap a rule
with its neighbour in the same chain (and IP version). iptables and DOCKER-USER: one
`iptables-restore --noflush` with the insert and the delete; nft: one `nft` call; both change
nothing when they fail. ufw refuses a rule it already has, so one of the two is deleted and
inserted again: never the one that lets this session in (`in_without`), and
`mv_ufw_try` computes what `ufw insert N` will do to both lists and refuses
when that is not the wanted order. `AP_PRE` (the rules are still the listed ones) and `AP_POST`
(ufw put it where it should be) run inside `apply_change`; `AP_HINT` is the command that puts
the rule back when the undo fails too. Every move has the undo timer.

**What a rule can ask for besides its fields** goes into `plan_add` through `PA_TILL`, `PA_RATE`,
`PA_FRONT` and `PA_SFAM`. Scripts of `cli.sh @host` copy only `run.sh`, so all of this stays in it.

- **Timed rules** (`U_TILL`, comment mark `timed-EPOCH`): nft `meta time <`, iptables `-m time
  --datestop` (UTC), ufw the same rule put live into `ufw(6)-user-*` (ids `t:F SPEC`; ufw does not know it),
  firewalld a runtime rule with `--timeout`. The end is in the rule: no helper process, and it can only
  come early. Windows and macOS are refused. The guard counts such an allow as "perhaps". Saving for boot leaves
  them out (`netfilter-persistent` saves them, and they still end). They are not edited or moved.
- **Limits** (`U_UNK` 3): one dropping rule per IP version in front of the first allow (`front_of`), nft with a dynamic
  set `cli_rate4_PROTO_PORT` (hidden from the sheet; stays after the rule is deleted), iptables with
  `hashlimit`; the two are deleted together (`DEL_TWIN`). firewalld only has `accept limit`, for all addresses
  together, and it replaces the plain allow of that port.
- **Sets** (`SE_*`, `Y|` lines; `U_UNK` 4 = the rule only adds a set as its source, `@name`): one IP version
  each. nft sets have to be in the table of the input chain and use `auto-merge`, so the count can be lower than the
  list and an entry inside a range cannot be taken out (said, not tried). `set_read` is the one parser of outside lists: one
  bad line refuses the list, `/0` is left out. Loading is one `nft -f`, `ipset swap`, or `--permanent` files and one
  reload. `set_use` finds the rules of a set (`SU_*`), `set_guard` refuses what puts the session's address into a
  blocked set and asks the guard (all rules of the set skipped) when a letting set may lose it; a use it cannot
  judge wants the port typed. The iptables snapshot holds the sets too (`SETS_BACK`), and rules with a set are not saved for
  boot unless a netfilter-persistent ipset plugin is there: otherwise no rule would load.
- **Forwards** (`NA_*`, `F|` lines): nft in our own table `inet cli_nat`; the parts of one forward share the comment
  `fwd-PROTO-PORT` and are deleted together. `NA_OWN` 0 (chains of Docker & co., nft rules made by iptables) is read only.
  ufw: read only. Windows: `portproxy`, with a snapshot of its own (`BK=portproxy`, `.pp`), since the firewall export does not
  hold it. `ip_forward` changes only when asked, with a file in `/etc/sysctl.d`; `AP_REST` puts both back with the undo.
- **Outgoing deny** (`do_out`): loopback, answers and ICMP first, then the named ports, the policy last. firewalld:
  the policy `toolbox-out` (HOST to ANY). Package mirrors are allowed by port, since their addresses change.
- **Compare and export**: `diff` of the native text (`rules_norm` drops counters and times left); ufw and firewalld by file.
  A Windows backup cannot be read. Export is text of the backend, for the same backend.

A preset on another machine is `cli.sh @host firewall preset NAME`: the guard, the timer and `keep` run there. One
machine at a time, by design of the remote mode.

`--check` also warns about a forward whose IP forwarding is off and an empty set that a rule uses, about `bypass` ports, an IPv6 gap and a deny that an
earlier allow covers, and says "unknown" when Docker cannot be asked. Redundant rules, a missing
IPv6 allow and "never matched" are only shown.

Verified (2027-01-02), in containers with their own network namespace: Docker 20.10 and 29.10
(iptables) and 29 (nftables), firewalld 2.3 with Docker 29.9, each with a second container as the client:
a flagged port was open, a DOCKER-USER deny closed it, "only from" let one address in, the
IPv6 proxy path, `StrictForwardPorts`, `--iptables=false`, no userland proxy, Docker not answering.
The undo timer, unanswered and with the session killed. Moves on ufw, iptables-nft,
iptables-legacy and nft, with a failing second half (ufw, nft, iptables, `DOCKER-USER`), rules changed behind the
list, and a refusal over (simulated) SSH. Bash 3.2 for ufw, iptables and nft. Only by stand-ins: macOS pf, Docker rootless not at all.

Verified (2027-01-02, sets, limits, timed rules, forwards, outgoing): in containers on Debian 12 (nft 1.0.6, iptables 1.8.9,
ipset 7.17, ufw 0.36) and Fedora 43 (firewalld), nft also with bash 3.2. With a second container as the client: a forward arrived, the 4th
connection of a limit of 3 was dropped, a timed port shut after its minute, outgoing 853 and 8000 were shut and DNS and web open.
Undo by the timer for a set, IP forwarding, the firewalld policy and its file. Downloads against a local
https server (redirect to http, too large with and without a length, no length). A preset over real SSH with `keep`. Windows
`portproxy` and outgoing rules against the recording stub only. Not verified: `ipset-persistent`, firewalld `hash:ip` sets, IPv6 forwards with
traffic.

Verified (2027-01-02, counters on nft rules): nft 1.1.7 with bash 3.2 and nft 1.0.6, old rules without one
and new ones in the same chain: add, limit, timed, delete, move, edit, backup, compare, restore, save for
boot, export, a forward with traffic, outgoing deny, the undo timer, and the guard over (simulated) SSH.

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

Limitations: Docker rules cannot be added in its nftables backend; backups hold the
DOCKER-USER chain only with the iptables backend; Windows filters also have user/package scopes netsh does not
show (those rules are treated as scoped); firewalld evaluation approximates
rich-rule priorities; nft/iptables editing targets the input/output chains
only (forward and custom chains are read-only, `v` shows them); macOS pf is
read-only; the Windows undo timer is a detached Git Bash process (closing
the console may end it — the in-process prompt still undoes on "n" or no
answer).

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. A rule's direction, protocol, ports and
source; service, pid, address and deciding rule of an exposed port.
