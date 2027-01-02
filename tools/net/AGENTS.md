# AGENTS.md: the `net` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5m). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5m. The `net` tool

Entry: `tools/net/run.sh` (`./cli.sh net`, or directly). Drawing number
`NET-013`. Flags: `--list`/`-l` (interfaces, routes, resolvers, Wi-Fi,
proxy, then every unpaused watched check — it runs them — and the last DNS
lookups; exit 1 when the interfaces cannot be read), `--help`/`-h` (header
lines 5–20). No TTY → `--list`. Env: `NET_WATCH`, `NET_CONF`, `NET_STATE`
(file overrides, used by every test), `NET_TIMEOUT` (default 5 s),
`NET_IP4_URL` / `NET_IP6_URL` (public-IP services, default ipify),
`NET_OS` + `NET_FIXTURES` (replay captured command output: tests only),
`NET_DNS_TOOL=nslookup` (skip dig), `NET_OUI` (a vendor list).
`--check [NAME...]` runs the unpaused checks and, on Linux, reads the bonds.
Verbs (`verbs=` in `tool.conf`, `cli_verb`): `mute`, `unmute`, `schedule`,
`unschedule`, `wake`, `keep`, `capture`. `NET_ROLLBACK` (default 120, 10–900 s) is the
undo time of a changed interface.

**Sheets** (`1`–`6`): interfaces, dns, checks, path, info (11 fixed rows), lan.

**Privacy.** Offline by default (AGENTS.md "private"): nothing contacts
another host until the user asks (a lookup, a check, a trace, `P`). `A`
(auto-checks every 30/60/300 s) and the public-IP "always" answer are the
only things that run on their own, with the background check of `S`; they are
in `net.conf` and show in the header (`auto 60s · cron 5m · public ip`, amber).
INFO row 10 turns the first two off, row 11 is the background check.

**Data path — one background job at a time** (`JOB` = scan | check | dns |
trace | hops | public | rate; others are refused with a toast, `rate` gives way). `scan_job` runs the
OS's commands in parallel into a private temp dir, then pure-bash parsers
print `|` lines: Windows `ipconfig /all` (blocks per adapter, dot-leader
keys, continuation lines for DNS/gateways/IPv6), `netsh interface ipv4 show
subinterfaces` (MTU, bytes in/out, loopback), `netstat -rn` (IPv4 and the
wrapped IPv6 table), `arp -a`, `netsh wlan show interfaces`, `netsh winhttp
show proxy`; Linux `ip addr`/`ip route`/`ip -6 route`/`ip neigh` (iproute2
and busybox) or `ifconfig -a` + `netstat -rn`/`route -n`, `/etc/resolv.conf`
(+ `resolvectl dns` behind the 127.0.0.53 stub), `nmcli`/`iw` for Wi-Fi,
`/sys/class/net` counters; macOS `ifconfig -a` (hex netmasks),
`netstat -rn -f inet|inet6`, `arp -an`, `scutil --dns`, `networksetup`
(Wi-Fi device and SSID). Every command goes through `nk_cap`, which replays
`$NET_FIXTURES/<name>` instead when set — that is how the parsers and the
frame sweep are tested for all three systems on one host.

**DNS.** `nk_dns name type server` uses `dig +noall +answer +comments
+stats` when present (status from the header, TTL, query time, server),
else `nslookup -type= -timeout= -retry=1` (retried without the flags for
old busybox), parsed for Windows, BIND and busybox formats; else `getent`
(A/AAAA). Answers are `TYPE data` joined by `^`. Status: ok, nodata, nx,
fail, timeout. An IPv4 PTR through nslookup asks the `in-addr.arpa` name
(busybox takes the address literally). A type the local nslookup does not
know (CAA on Windows) is a failure with that reason — Windows otherwise
falls back to an address lookup, which must never be shown as the answer.
For A/AAAA from the system resolver the job also calls `nt_resolve`
(`lib/net.sh`, hosts file included) and the row turns amber `override` when
it disagrees. `m` asks every resolver in `net.conf` plus the system one in
parallel (`Q_CMP`, `server#status#answers#ms` joined by `~`).

**Checks.** `watch.conf` schema in the comment above `load_watch` (and the
header written into a new file); invalid lines and a second line with the
same `kind:target` are skipped and counted (`WATCH_BAD`). `check_job` runs
every target at once; HTTP uses `curl -w` timings (cumulative times turned
into DNS/connect/TLS/TTFB), `-D` headers for the redirect chain and status
text, `grep -F` for `contains`, and `openssl s_client | x509 -enddate`
(under `ut_tmo 6`, `lib/util.sh`; a lone copy runs it without a watchdog)
plus the pure-bash days-from-civil for the certificate. Native
`curl.exe` cannot open `/tmp/...`, so the job `cd`s into its temp dir and
passes bare file names (same rule as the ssl tool's openssl). TCP uses
`pt_tcp_probe` (`lib/ports.sh`); ping parses Linux, busybox, macOS and
Windows summaries and counts only real replies (Windows counts
"unreachable" answers as received). Results: ok / warn (slow, loss,
certificate within `cert` days) / fail; history keeps `hist` (100) samples
(fail = -1) for the sparkline and min/avg/max/failure rate; a check that
goes down or comes back raises a toast even from an auto run.

**Secrets in an address.** Only `watch.conf` (0600, `watch_shut`) and the edit form
hold the real target and `header=`. Show a check through `w_names` (`WT`, `WN`) and
`w_opts` (`WO`), never `W_TGT` / `W_LBL` / `W_OPT`. `nk_url_mask` hides the login, every
query value, the fragment and chat-hook paths; it is safe to apply twice. `W_KEY` is
`kind:` + the masked target, with `~2`, `~3` in file order for checks that differ only in
hidden parts (so removing the first hands its history to the next), and is what
`state.conf` and job lines carry; `load_state` translates older files (`state_key`), and
the next write drops the old key. `watch_tgt` finds a check by its real target. `curl`
gets URL and header from `nk_curl_cfg` on stdin (`-q -K -`); `v` goes through
`nk_curl_mask`. `tool_check` hands lib/check.sh masked names only. Options are saved
with `conf_set`, which reads `net.conf` again first.

**Trace.** `trace_job` starts `tracert -d -w 1000 -h 30` (Windows),
`traceroute -n -q 1 -w 2 -m 30` or `tracepath -n -m 30` as a plain
background command (so `$!` is the tracer and `t` can kill it — through a
function it would survive in a subshell), writes its pid to a file, and
re-reads its output file every 0.5 s, printing `P|hop|ip|ms` as hops
arrive; `job_collect` reads `$BG_OUT.part` on every tick, so the PATH sheet
fills in live. `R` pings every answering hop 5 times in parallel (loss,
avg, a per-hop sparkline across runs). A 3-minute cap ends a stuck trace.

**Actions.** Interactive or root steps (`F` flush, `p` ping, `w` whois, `v`
raw output, forms) run on an action screen (`term_open`/`term_close`); the
flush uses `nt_flush_plan` (`lib/net.sh`), `as_root` on Unix and refuses on
Windows unless `nt_is_admin` (with the "Run as administrator" hint).
`y` copies with `ut_clip` (`lib/util.sh`, shared with ssh): `clip.exe`,
`pbcopy`, `wl-copy`, `xclip`/`xsel`, else OSC 52; "no clipboard tool found"
when nothing took it. The checks sheet's history row is `det_spark_row`
(`lib/tui.sh`).

**Detail pane (U1).** A watched check's history (the stored samples,
`R_HIST`) is a "history" section: the latency sparkline, min / avg / max
and a `det_strip` of results (mint answered, coral failed) with the
failure share. An HTTP check's curl timings (cumulative) become one
`det_stack` of dns / connect / tls / wait / transfer. A hop shows every
hop's trace time as `det_bars` (the hop accented); hop history keeps the
sparkline only, since a probe round counts as failed only when no reply
came back. An interface adds in + out traffic of every interface as bars
(already read by the scan). DNS lookups show all answers (40 max) and the
resolver comparison under `det_sub` sections; routes and neighbours list
40 rows instead of 8. Nothing new is gathered.

**Mute, tell, schedule.** `mute=` (local time) is an option in `watch.conf`: the
check runs and records, counts as ok in `--check`, raises no toast and is not
told. `tool_check` blanks `CK_CH` and tells by itself (`tell_plan`,
`tell_send`): `state.conf` keeps per channel and check what was told last
(`N|channel|key|up or down`), so a change is told once across runs. A send that
failed or was held back by `quiet=` is set back and due again; one below the
channel's `min=` counts as told. Never told = "up", so a check that is down on
its first run is told. URLs in a message are masked
(`w_names`). `state.conf` (0600) has two writers: change `R_*` or `TL_*`
only between `state_open` (lock, reread) and `save_state`. `save_watch` refuses
when `watch.conf` changed since it was read (`W_ERR`). `sched_put` owns the job
`cli-toolbox-net-checks` (`lib/sched.sh`).

**Links, rates, LAN.** `nk_parse_links` (`ip -d link show`) and
`nk_parse_links_bsd` (ifconfig) emit `L|name|parent|what|member state`; a master
wins over the `@parent`, `if_tree` orders and survives a loop. Windows has no
tree. Live rates (`t`, `live=` in `net.conf`): on Linux `rate_read` reads `/sys`
in the idle tick without a fork, elsewhere the job `rate` runs every 5 s; the
long history belongs to the metrics tool. LAN rows are neighbours (GI from 0) and
saved devices (GI from `IX_SAVED`, `wake=` lines in `net.conf`); vendors come
from the first list found on the machine (`nk_vendors`), nothing is downloaded.
The magic packet needs SO_BROADCAST: PowerShell on Windows, perl elsewhere,
`ether-wake` as a fallback.

**Interface settings (`e`, functions `ni_*`, Linux only).** Three rules; do not
loosen them. (1) One owner: `ni_owner` refuses when nobody or more than one
program claims the interface; `ni_read` refuses when the settings and the running
state differ (not applied, address or route added by hand), when cloud-init writes
the file, or when the file holds anything the two awk parsers do not know (an `X`
fact). (2) Until "keep" only the running state changes: the new text stands in
`/run/netplan/<same name>` (it shadows the file in `/etc`) or
`/run/systemd/network/0-cli-toolbox.network` (the first match wins), or
NetworkManager holds it in memory (`nmcli device modify`). Undo = remove that,
`networkctl reload` + `reconfigure IF` (after `netplan generate`; not `netplan
apply`, which touches every interface), or `nmcli device reapply`. A restart does
the same, so nothing has to run at boot. No manager sets an old MTU back: the undo
does it with `ip link`. (3) The timer is armed and checked (`ni_armed`: script
whole, process there) before the first command. `lib/undo.sh` calls the tool's own
`shq`; without one it writes a timer that does nothing and still reports success.
`/run/cli-toolbox-net/` (root's) holds `meta`, `old`, `new`, `undo` of the change that
waits, so `net keep` works from any session; `ni_keep` claims the token first, then
writes with `wf_put` (or `nmcli connection modify`, after `wf_save`). The undo text is
harmless after a keep: it only loads the files again. `ni_keep` is not `un_keep`,
because the file has to be written between the answer and the result line.
`ni_carries` also counts what lies under the interface of the session, and `ni_way`
asks for the address when a new gateway, DHCP or network could take the answers to
the session elsewhere. `netplan generate --root-dir` checks a new file: it must be
accepted, and change no other interface. Left out: ifupdown (no way to try a change
without taking the interface down), netplan with NetworkManager, Wi-Fi, bonds,
VLANs, IPv6 addresses; macOS and Windows store a setting at once, so a restart
inside the time would keep a bad one, and no command is built for them.

**Measuring.** `M` bisects with DF pings (`nk_df_ping`, two per size; busybox ping
cannot); sizes that vanish without an ICMP answer are called a black hole. `x` is
a TCP connect scan only (`pt_tcp_probe`, 1024 ports, 32 at a time, 180 s), of a
host typed each time; there is no verb for it on purpose. `B` never starts by
itself; the iperf3 server runs under `nt_for`, which ends it also when the tool is
killed. The download URL reaches curl on stdin. `C` uses `nt_cap_plan` /
`nt_cap_run` (contract in `lib/net.sh`): filter words as separate arguments, no
option accepted, a new 0600 file.

Verified (2027-01-02), interface settings, systemd containers, with a real SSH
session from a second container over the changed interface: netplan 1.1 + networkd
(Ubuntu 24.04), networkd 252 and NetworkManager 1.42 (Debian 12). Each: kept in the
session and from a second one, answered no, no answer, session lost, tool killed with
-9, restarted inside the time (old address) and after a keep (new address). Also on a
veth: static to DHCP and back, no DHCP server; refused values, address in use, every
refusal of `ni_owner`, no place for the undo, `KillUserProcesses`; dry run, read-only
and production changed nothing. The parsers agree on gawk, mawk and busybox awk. A netplan bridge too. Not
verified: real hardware, a real machine's boot, systemd-udevd running.

Verified (2027-01-02), masking: Debian 12 (a local server that records requests, a
`curl` wrapper that records argv, the TUI through a pty, a command channel), bash 3.2
and Windows with the native `curl.exe`: real values sent, none printed, stored or in argv.

Verified (2027-01-02), Debian 12 containers: bridge, bond with a dead member,
VLAN, macvlan, vxlan, gre, veth; told once across runs, retried after a failed
send, silent while muted; schedule through a real cron; verbs refused, dry,
read-only, done and done twice; the magic packet received on UDP 9 and 7; capture;
path MTU 1400 through a router namespace; scan, iperf3, download; the TUI through
a pty. bash 3.2 (Alpine): `--list`, `--check`, mute, wake, frames. Windows 11:
`--list`, `--check`, counters, DF ping, vendors, the PowerShell magic packet on
loopback. Not verified: Task Scheduler, a real device waking up, macOS,
`ether-wake`.

Verified (2026-12-03): Windows 11 Git Bash read-only (ipconfig, netsh,
nslookup incl. NXDOMAIN, MX/TXT/NS via 1.1.1.1, CAA refused correctly,
4-resolver compare, tracert + hop probe to 127.0.0.1, HTTP/TCP/ping checks
against a local `python -m http.server`: status, timings, body text, 404,
refused, expect=closed, history, state reload, down transition) 36/36;
Linux containers on a private docker network — alpine with dig, curl,
iproute2, iputils, traceroute (27/27: scan, A/NX/MX/TXT/SOA/CAA/PTR, HTTP
redirect chain 301 → 302 → 200, follow=0 expect 301, 404, slow warn, TCP,
ping, DNS check, trace + hop probe, trace stop, `--list`) and busybox-only
alpine (23/23, HTTP checks report "curl is not installed"); event driving
with stubs 38/38 + 2; 8,145 frames (Windows fixtures 7,545, Linux and
macOS 300 each), 0 failures. Not verified: a real macOS host (parsers tested on
captured-format fixtures), `nmcli`/`iw` Wi-Fi on real hardware, the
systemd-resolved flush, an elevated Windows flush, and a real TTY.

**Jump** (`O`, `do_jump`): metrics (INTERFACES), dns (DNS), env (the Proxy row of INFO:
only that tool writes the proxy variables).

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. Gateway, traffic, DNS and MAC of an
interface; the INFO sheet shows its value in the row.
