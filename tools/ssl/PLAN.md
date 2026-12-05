# SSL Manager — Work Plan

For the `ssl` tool inside this toolbox (`tools/ssl/`). Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1: add a task here before
touching the tool, mark steps as they land, and clear finished tasks
(invariant 13). The contract (openssl rules, sheets, safety) is AGENTS.md §5d;
the visual rules are DESIGN.md; the frame, keys and
leave-the-TUI helpers come from the sheet layer in `lib/tui.sh`.

**Files** (all in this folder)

| File | Role |
| --- | --- |
| `run.sh` | The TUI (`./cli.sh ssl`), `--list`, `--help` |
| `tool.conf` | Module metadata: name, description, entry |
| `settings.conf` | UI preferences (created on first change, git-ignored) |
| `hosts.conf` | Watched `host[:port]` endpoints, one per line (created on first add, git-ignored) |
| `paths.conf` | Extra certificate directories, one per line (optional, git-ignored) |
| `certs/` | Keys, CSRs and self-signed certs this tool creates (git-ignored — private keys never reach git) |
| `PLAN.md` | This file |

---

## Status at a glance

| # | Task | Status |
| --- | --- | --- |
| — | No outstanding tasks | — |

## Next step

One live run in a real terminal (cannot be done headlessly): Windows Terminal
and mintty, a Linux host with certbot, and macOS (LibreSSL, `/bin/bash`
3.2). Check mouse and tab clicks, Enter → `less` and back, `i` self-signed
with SANs, `v`, `e` PFX (password prompt), `d` answered `n`, adding a host
and watching the spinner until it resolves, a certbot `R` with a sudo prompt,
and resize between full and compact. Auto-renew: `A` on a self-signed cert
installing the job (macOS cron may need Full Disk Access), and `A` on a real
certbot cert with a disabled `certbot.timer`.

---

## How to verify (repeatable)

1. Fast checks and the portability audit from AGENTS.md §6, plus
   `./cli.sh ssl --help` and `./cli.sh ssl --list`.
2. Render harness like the docker tool's: source `run.sh`, set
   `SETTINGS_FILE` to a scratch path, `TUI_TITLE`/`TUI_DWG`/`COLOR_MODE`,
   `detect_colors`, `make_blanks`, `OS_NAME`/`SHELL_NAME`, feed fixture lines
   to the apply functions, `LOADED=1`, then per sheet `build_list` + `render`;
   replay the escape stream (no write past `COLS`, no row past `ROWS`, the
   divider on column `lw+1`). Widths 40–200 × heights 8/16/24/40 × sheets ×
   truecolor/256/16 + help/settings/search/toast/busy states.
3. Real openssl: create a self-signed cert in a scratch `certs/` through the
   action function with scripted stdin, scan it, check days left and SANs.
   `SSL_TOOL_CERTS=<scratch>` points the tool at a scratch certs dir; stub
   `term_close` (it re-enters the TUI) and feed answers on stdin.
4. Event driving: stub `term_close`, `bg_start`, `run_shown`, `page`,
   `render`; set `HOSTS_FILE`/`SETTINGS_FILE` to scratch paths after sourcing;
   call `handle_ev` and assert the recorded command / toast / file contents.

**Latest results (2026-12-01, Windows 11, Git Bash, bash 5.3, OpenSSL 3.5.7
mingw64):** `bash -n`, `./check-theme.sh` (ok, 85 shared functions),
portability grep and CRLF grep clean; `bash cli.sh ssl --help` prints the
16 usage lines; `./cli.sh ssl --list` rc 0 (also from a lone copy of the
folder without `lib/tui.sh`). Frame sweep: 4,105 frames (widths 40, 50, 63,
64, 72, 80, 100, 106, 108, 120, 160, 200 × heights 8/16/24/40 × 4 sheets ×
truecolor/256/16 × plain/help/settings/search/no-results/toast/busy, plus
openssl missing/pending, empty sheets, forced compact/comfortable): 0 writes
past `COLS`, 0 rows past `ROWS`, divider `┬│┴` on column `lw+1` in all 1,634
full-layout frames, no 256/truecolor SGR in forced 16 colors. Events: 40/40
assertions (sheet keys 1–4, search, d/R refused outside `certs/`, delete
inside with y/n, host add (URL and port parsing, duplicates, bad names) and
unwatch rewriting `hosts.conf`, certbot renew/dry-run/delete/new-webroot
commands, missing openssl/certbot toasts, busy refusal, hosted `Q` → 201,
civil-date and CN parsing for OpenSSL and LibreSSL/slash forms). Real
openssl: wildcard self-signed (`*.dev.local` + localhost, 127.0.0.1 as
`IP:`) and EC key + CSR created in a path with spaces; scan read 90 days
left and all SANs; `v` key match ✔ and verify reports self-signed;
re-issue to 10 days; PFX export opened with `pkcs12 -info`; delete removed
crt/key/cnf. Endpoints: github.com:443 ok (EC 256, 57 d), unknown host →
"host not found", 127.0.0.1:1 → "connection refused", github.com:22 → "no
TLS on this port", blackhole 10.255.255.1 → "no answer within 3s"
(`HOST_TMO=3`).

**Shared-helper extraction (2026-12-03, root PLAN Task 2, group A).**
`civil()` moved to `lib/dates.sh` as `dt_civil` (same formula, same `CIV`
output). The scan and the unattended `--renew-due` need it even in a lone
copy of this folder, so `run.sh` defines a `[[`-guarded copy of `dt_civil`
only when the library is missing (the agents tool's `on_windows` pattern;
check-theme ignores it). `iso_days` stays here (ssl-only, no range check).
Verified: equivalence (part of 243/243), frames 630 byte-identical before and
after, `--renew-due` 8/8 with real openssl in the repo and from a lone copy
(due cert renewed for 90 days, a 200-day cert left alone, both logged), lone
`--list` rc 0.

## Known limitations

- Auto-renew of self-signed certs only re-signs the files; a server keeps the
  old one until reloaded — add `certs/renew-hook.sh`. The daily job runs
  as the user who installed it, so it cannot reload a root-owned nginx
  without passwordless sudo in the hook.
- Manual DNS (`certbot --manual`) certificates cannot renew on their own;
  use a DNS-provider plugin for unattended wildcard renewals.
- Not verified headlessly: mouse, truecolor look, alt-screen restore, real
  `less`, sudo prompts, a live certbot (none on this host), macOS LibreSSL
  and stock bash 3.2 (reviewed by reading only).
- Endpoint checks: `host[:port]` only (no IPv6 literals); SNI = host. On
  Windows the watchdog kills the shell wrapper; a native `openssl.exe` stuck
  on a dead host may linger until its own TCP timeout (results still arrive
  after ~`HOST_TMO`).
- `/etc/letsencrypt/live` is root-only on most systems: the certbot sheet
  then shows `root only` and the domains from `webroot_map` only; the hosts
  sheet is the way to watch those expiries without root.
- Chain verification (`v`) uses openssl's default trust store; native
  Windows openssl may have none, so public certs can report "unable to get
  local issuer".
- `d` and `R` on sheet 01 only act on files inside `certs/`; other files
  are read-only here by design.
- The PFX export writes a short-lived 0600 cert+key file in `certs/`
  (pkcs12 reads its input twice, so stdin cannot be used) and deletes it.
- Measured dispatcher overhead: `./cli.sh ssl --help` took ~8.5 s here vs
  ~3 s for `bash tools/ssl/run.sh --list` directly — the delay is in
  `cli.sh`, not this tool.
