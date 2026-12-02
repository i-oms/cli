# Network Toolkit — Work Plan

For the `net` tool (`tools/net/`), drawing number `NET-013`. Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in the root
[PLAN.md](../../PLAN.md) Task 1.

**Files:** `run.sh`, `tool.conf` (name=Network, desc=Interfaces, DNS,
ping, trace, HTTP checks and watched endpoints), `watch.conf`
(git-ignored), `settings.conf`, `PLAN.md`.

---

## Status at a glance

| # | Task | Status |
| --- | --- | --- |
| 1 | Build the net tool | queued |

## Goal

Diagnose connectivity from one screen: interfaces and addresses, routes and
gateway, DNS servers and lookups (all record types), public IP, ping /
traceroute / MTR-style path, TCP port checks, HTTP(S) checks with timing
breakdown, and a watch list with status history.

## Sheets

| # | Sheet | Rows | Detail |
| --- | --- | --- | --- |
| 01 | INTERFACES | `ip -o addr` / `ifconfig` / `ipconfig /all` (parsed) | addresses v4/v6, MAC, MTU, state, gateway, DNS servers, DHCP lease (Windows/`nmcli` when present) |
| 02 | DNS | a lookup console: last queries as rows | A/AAAA/CNAME/MX/TXT/NS/SOA/CAA via `dig +short` → `nslookup -type=` fallback (Git Bash has nslookup), resolver used, TTL, compare across resolvers (system, 1.1.1.1, 8.8.8.8) to spot propagation issues |
| 03 | CHECKS | watched targets from `watch.conf`: `ping host`, `tcp host:port`, `http(s)://url` | last result, latency, history of last 20 results (sparkline component from the proc tool), for HTTP: status, `curl -w` timings (dns, connect, tls, ttfb, total), redirect chain, cert expiry days (links to ssl) |
| 04 | PATH | traceroute to a target (`traceroute -n -q 1 -w 2` / `tracert -d -w 1000`) streamed hop by hop in the background | hop, ip, rtt |
| 05 | INFO | public IP v4/v6 (`curl -s https://api.ipify.org`, opt-in setting since it contacts an outside service), routes (`ip route` / `netstat -rn` / `route print`), ARP/neighbours, Wi-Fi SSID/signal where available | |

## Keys

`i` add a watched target / new DNS query / new trace, `Enter` run it now,
`d` remove, `R` run all checks (parallel, watchdog per target like ssl's
`HOST_TMO`), `t` pause auto-checking (setting `interval=off|30|60|300`),
`v` raw command output, `D` flush DNS (shared with the hosts tool's helper),
`w` whois (when `whois` exists), `r`, `/`.

## Advanced

- No outside traffic unless the user triggers it or enables public IP /
  auto-checks (privacy rule in AGENTS.md); the header shows "offline mode".
- HTTP checks: method, expected status, body contains, header, timeout,
  follow redirects — stored per target in `watch.conf` (`|`-separated,
  documented schema, invariant 10).
- Speed test is out of scope (needs a third-party endpoint).

## Steps

- [ ] 1. INTERFACES + INFO parsers for Linux/macOS/Windows.
- [ ] 2. DNS console with fallbacks and multi-resolver compare.
- [ ] 3. CHECKS with watch.conf, parallel runner, history.
- [ ] 4. PATH streaming traceroute.
- [ ] 5. Verify + docs, clear task.

## How to verify

Fixture outputs per OS; live on this host (ipconfig, nslookup, tracert)
and in a container (ip, dig, traceroute); HTTP checks against a local
`python -m http.server`/nginx container (status, timing, redirect); frame
sweep.

## Known limitations (expected)

Raw ICMP may need root on some Linux setups (ping is usually setuid/caps);
Wi-Fi details only where a CLI exists.

## Next step

Queued after `proc`.
