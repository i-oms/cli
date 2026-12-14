# Network Toolkit — Work Plan

For the `net` tool (`tools/net/`), drawing number `NET-013`. Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in the root
[PLAN.md](../../PLAN.md) Task 1. The tool's contract (data path, privacy,
DNS/checks/trace, keys) is AGENTS.md §5m once `HANDOFF.md` is merged.

**Files** (all in this folder)

| File            | Role                                                                            |
| --------------- | ------------------------------------------------------------------------------- |
| `run.sh`        | The TUI (`./cli.sh net`), `--list`, `--help`                                    |
| `tool.conf`     | Module metadata: name, description, entry                                       |
| `watch.conf`    | Watched checks, `kind                                                           | target | label | options` (created on first add, git-ignored) |
| `net.conf`      | Auto-check interval, public-IP lookup, resolvers to compare (git-ignored)       |
| `state.conf`    | Check results and history, DNS lookups, last public IP (git-ignored)            |
| `settings.conf` | UI preferences (created on first change, git-ignored)                           |
| `HANDOFF.md`    | Doc text for the coordinator to merge (parallel build); deleted after the merge |
| `PLAN.md`       | This file                                                                       |

---

## Status at a glance

| #   | Task                 | Status |
| --- | -------------------- | ------ |
| —   | No outstanding tasks | —      |

## Next step

The coordinator merges `HANDOFF.md` into README / AGENTS §5m / DESIGN §6 /
CHANGELOG / .gitignore and deletes it. Then one live run in a real terminal
(cannot be done headlessly): Windows Terminal and mintty, a Linux host with
NetworkManager (Wi-Fi via `nmcli`) and macOS with `/bin/bash` 3.2. Check
mouse and tab clicks, a trace filling in live on PATH and `t` stopping it,
`A` auto-checks raising a "down" toast when a target stops, `y` copy,
`P` asking before contacting the IP service, `D` with a sudo prompt
(systemd-resolved) and from an elevated Git Bash, and resize between full
and compact.

## Decisions (2026-12-03)

- Helper prefix is `nk_`: `lib/net.sh` already owns `nt_*`.
- One background job at a time (`JOB`): scan, check, dns, trace, hops,
  public; a second request gets a toast. A running trace blocks other jobs
  (`t` on PATH stops it) — tracert can take a minute.
- Streaming trace without a pipe: the tracer runs as a plain background
  command writing a file (`$!` is the tracer, so `t` can kill it), the job
  re-reads that file every 0.5 s, and `job_collect` reads the job's
  `$BG_OUT.part` on every tick.
- `NET_FIXTURES` + `NET_OS` replay captured command output through `nk_cap`
  (scan), `nk_cap_dns` (dns.<tool>.<type>, ping.<os>, trace.<os>, http.*):
  one host tests all three systems' parsers and renders.
- HTTP checks `cd` into the job's temp dir and pass bare file names to
  `curl` (Git Bash's curl.exe is native, like openssl in the ssl tool).
- A second `watch.conf` line with the same `kind:target` is skipped and
  counted, because results and history are kept per target.
- Windows `nslookup` answers an unknown type (CAA) with address records;
  that is reported as "type not supported by this nslookup (dig can ask
  it)", never as the answer. Busybox nslookup needs the `in-addr.arpa`
  name for PTR.
- `t` keeps its DESIGN.md meaning (on/off): pause a check / stop a trace;
  the auto-check interval moved to `A`. `C` (duplicate) was not needed.
- The Wi-Fi signal uses the Meter on the _missing_ part (100 − signal),
  so a weak signal turns amber/coral like a full disk does.

## How to verify (repeatable)

1. Fast checks and the portability audit from AGENTS.md §6, plus
   `bash tools/net/run.sh --help` (16 lines) and `--list` (also from a lone
   copy of the folder: rc 0, the flush label and TCP checks degrade).
2. Fixtures: synthetic (documentation-range addresses, no real host data)
   `ipconfig /all`, `netsh` subinterfaces/wlan/proxy, `netstat -rn`,
   `arp -a`; Linux `ip addr|route|-6 route|neigh`, `resolv.conf` with the
   systemd-resolved stub and `resolvectl dns`; macOS `ifconfig -a` (hex
   masks), `netstat -rn -f inet|inet6`, `arp -an`, `scutil --dns`,
   `networksetup`. `NET_OS=<os> NET_FIXTURES=<dir> scan_job` → `scan_apply`.
3. Render harness: source `run.sh` with `NET_WATCH`/`NET_STATE`/`NET_CONF`
   pointing at scratch files, set `SETTINGS_FILE`, `TUI_TITLE`,
   `TUI_DWG`, `COLOR_MODE`, `detect_colors`, `make_blanks`, apply the scan
   fixture plus `dns_apply` / `check_apply` / `trace_apply_line` /
   `hops_apply` lines, then per sheet `build_list` + `render`; replay with
   the shared `check_frames.py`.
4. Events: stub `bg_start` (record args), `term_open`/`term_close`,
   `run_shown`, `page`, `clip.exe`; drive `handle_ev` with scripted stdin.
5. Live: a local `python -m http.server` on 127.0.0.1 for HTTP/TCP checks
   on Windows; a private docker network with `nginx:alpine` (a 301 → 302
   → 200 chain), an alpine client with dig/curl/iproute2/iputils/
   traceroute/openssl and a busybox-only alpine client, all named
   `cli-net-*` and removed afterwards.

**Latest results (2026-12-03, Windows 11 Git Bash, bash 5.3; alpine
containers, bash 5.3, busybox 1.37):** `bash -n`, `check-theme` (ok, 128
shared functions, 19 entries), portability and CRLF greps clean.
Frames: 8,145 — Windows fixtures 7,545 (widths 40, 52, 63, 64, 72, 80,
100, 106, 120, 160, 200 × heights 8/12/16/24/40 × 5 sheets ×
truecolor/256/16 × plain/help/settings/search/no-results/toast/busy/last/
mid, plus empty, pending, missing and tracing states), Linux and macOS
fixtures 300 each: 0 writes past `COLS`, 0 rows past `ROWS`, divider on
`lw+1`, no 256/truecolor SGR in forced 16 colors. Windows live (read-only;
local targets plus a few public DNS lookups): 36/36 — scan (adapters,
loopback, default route, resolvers, routes), A / NXDOMAIN / MX, TXT via
1.1.1.1 / NS / 4-resolver compare / re-run replacing its row / CAA refused
with a reason / system-resolver column, HTTP status + timings + body text +
size, 404, body-text miss, refused port, TCP open / closed /
`expect=closed`, ping, history, state reload, the "down" transition,
tracert + hop probe to 127.0.0.1. Linux: full tools 27/27, busybox 23/23
(scan, A/NX/MX/TXT/SOA/CAA/PTR, redirect chain 301 → 302 → 200 with the
final URL, `follow=0` expecting 301, 404, slow warning, TCP, ping, DNS
check, trace + hop probe, trace stop kills the tracer, `--list`; busybox
HTTP checks say "curl is not installed"). Events: 38/38 plus 2 duplicate
checks (lookups with type normalising and PTR default, compare, busy
refusal, remove, copy, watch twice, trace from DNS and stop, add/edit/
pause/resume/run/remove a check, `-` clearing an option, history clear,
`A` cycle and the auto tick, flush refused without elevation and run with
it, public IP asking first / "always" / offline mode, routes pager, ping
gateway, not_here toasts). Measured on this host while other agents were
running: scan ~40 s (forks cost seconds), a DNS lookup 5–20 s.

Bugs the tests found and fixed: curl writing to `/tmp` paths on Windows,
duplicate targets sharing one result, CAA answered with addresses on
Windows, busybox PTR, the trace stop leaving the tracer running, a
negative array index in the add-check form skipping the duplicate guard,
and a `\<` in a regex (a GNU word anchor) in the hop parser.

**Shared-helper extraction (2026-12-03, root PLAN Task 2, group C).**
The certificate check's 6 s watchdog (a `kill -0` poll loop) is now
`ut_tmo` from `lib/util.sh` (shared with db) around `nk_cert_fetch`; a
lone copy gets a one-line fallback without a watchdog. Not moved: net's
trace streamer (a poll loop that emits hops while it waits — a different
pattern). Fixed on the way: `nk_cert_days` called `nk_today` after
`nk_civil`, and `nk_today` (when today is not cached yet) uses
`nk_civil` too, overwriting the expiry, so the first check after start
reported 0 days. Results: frames identical apart from the harness's
wall-clock "Ns ago" (300, quick mode); in an Alpine container, old vs
new code side by side: a 30-day cert reads 30 (was 0), a blackhole stops
at 6 s, a refused port returns at once; `--help` 16 lines; `--list` rc 0
here and from a lone copy.

**Task 3 (2026-12-03):** `y` now uses `ut_clip` (`lib/util.sh`, shared with
ssh) and says "no clipboard tool found" when nothing took the text (it used
to claim an OSC 52 copy even when the write failed); the checks sheet's
history row is `det_spark_row` (`lib/tui.sh`), capped at 24 cells with the
run count in the muted color. Frames (quick sweep, Windows/Linux/macOS
fixtures): 300 each, only the history rows (and the clock-based "checked …
ago" rows) differ, 0 layout failures; clipboard stub suite 12/12.

## Known limitations

- Not verified: a real macOS host (parsers tested on captured-format
  fixtures), `nmcli`/`iw` Wi-Fi on real hardware, the systemd-resolved /
  nscd / dnsmasq flush, an elevated Windows flush, a real TTY (mouse,
  truecolor, alt-screen restore), stock `/bin/bash` 3.2 (reviewed by
  reading).
- HTTP checks need `curl` (busybox `wget` is not used); certificate days
  need `openssl` (no certificate row otherwise).
- Windows output is parsed in English (`ipconfig`, `netsh`, `ping`,
  `tracert`); other display languages may lose fields.
- Latency on a loaded Windows host includes process start-up (forks cost
  ~1 s there), so `slow` thresholds can fire falsely under load.
- `tracert` always sends 3 probes per hop (`-q` does not exist); a trace
  through many silent routers takes up to a minute (capped at 3 minutes).
- No speed test and no Wi-Fi scanning (needs third-party endpoints or
  privileges).
