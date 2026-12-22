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
`NET_DNS_TOOL=nslookup` (skip dig).

**Sheets** (`1`–`5`): interfaces, dns, checks, path, info (10 fixed rows).

**Privacy.** Offline by default (AGENTS.md "private"): nothing contacts
another host until the user asks (a lookup, a check, a trace, `P`). `A`
(auto-checks every 30/60/300 s) and the public-IP "always" answer are the
only things that run on their own; both are in `net.conf`, both show in the
header (`auto 60s · public ip`, amber) and INFO row 10 turns both off.

**Data path — one background job at a time** (`JOB` = scan | check | dns |
trace | hops | public; others are refused with a toast). `scan_job` runs the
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
certificate within `cert` days) / fail; history keeps `hist` (30) samples
(fail = -1) for the sparkline and min/avg/max/failure rate; a check that
goes down or comes back raises a toast even from an auto run.

**Trace.** `trace_job` starts `tracert -d -w 1000 -h 30` (Windows),
`traceroute -n -q 1 -w 2 -m 30` or `tracepath -n -m 30` as a plain
background command (so `$!` is the tracer and `t` can kill it — through a
function it would survive in a subshell), writes its pid to a file, and
re-reads its output file every 0.5 s, printing `P|hop|ip|ms` as hops
arrive; `job_collect` reads `$BG_OUT.part` on every tick, so the PATH sheet
fills in live. `R` pings every answering hop 5 times in parallel (loss,
avg, a per-hop sparkline across runs). A 3-minute cap ends a stuck trace.

**Actions.** Interactive or root steps (`D` flush, `p` ping, `w` whois, `v`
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

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. Gateway, traffic, DNS and MAC of an
interface; the INFO sheet shows its value in the row.
