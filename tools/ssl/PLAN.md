# SSL Manager — Work Plan

For the `ssl` tool inside this toolbox (`tools/ssl/`). Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1: add a task here before
touching the tool, mark steps as they land, and clear finished tasks
(invariant 13). The contract (engines, credentials, sheets, safety) is
AGENTS.md §5d; the visual rules are DESIGN.md; the frame, keys and
leave-the-TUI helpers come from the sheet layer in `lib/tui.sh`.

Since 2026-12-09 the tool manages **Let's Encrypt only** (certbot and
acme.sh). Self-signed certificates, CSRs, PFX export, watched hosts and the
openssl recipes were removed at the user's request.

**Files** (all in this folder)

| File            | Role                                                                      |
| --------------- | ------------------------------------------------------------------------- |
| `run.sh`        | The TUI (`./cli.sh ssl`), `--list`, `--help`, `--renew-due` (notice only) |
| `tool.conf`     | Module metadata: name, description, entry                                 |
| `settings.conf` | UI preferences (created on first change, git-ignored)                     |
| `PLAN.md`       | This file                                                                 |

Old user data (`certs/`, `hosts.conf`, `paths.conf`) is no longer read; it
stays git-ignored and untouched. Credentials live where the engines read
them, never in this folder: `$ACME_HOME/account.conf` and
`/etc/letsencrypt/<provider>.ini`.

---

## Status at a glance

| #   | Task                 | Status |
| --- | -------------------- | ------ |
| —   | No outstanding tasks | —      |

## Next step

A live run on a Linux server with a real domain (cannot be done here):
acme.sh install from SETUP, a GoDaddy key on the DNS sheet with `T` (expect
200, or 403 when GoDaddy refuses the account), `i` → `example.com
*.example.com` → `api` → `godaddy` with staging first, then production;
`I` install with `sudo systemctl reload nginx`; `R` forced; the manual
method end to end (TXT records at the registrar, `c` check, verify);
certbot with `certbot-dns-godaddy` (`pip install` into certbot's Python)
and `certbot reconfigure --deploy-hook`; revoke a staging certificate; one
request through "more options" (e-mail, RSA 4096, a DNS wait with the API
method, an acme.sh DNS alias) — only its argv was checked, with stubs.
Also a real TTY (mouse, resize) and macOS (`/bin/bash` 3.2).

---

## How to verify (repeatable)

1. Fast checks and the portability audit from AGENTS.md §6, plus
   `./cli.sh ssl --help` and `./cli.sh ssl --list`.
2. Fixture: a scratch folder with `bin/certbot`, `bin/curl` and
   `acme/acme.sh` stubs that log their arguments (acme.sh also logs the
   `GD_*`/`CF_*` variables it receives, and prints `Domain:`/`TXT value:`
   lines for a manual `--issue`), real openssl test certificates in
   `le/live/<name>/cert.pem` and `acme/<domain>_ecc/<domain>.cer`, a
   `le/renewal/<name>.conf`, `<domain>.conf` files with `Le_*` keys and an
   `account.conf`. Run with `PATH=<fixture>/bin:$PATH
CERTBOT_DIR=<fixture>/le ACME_HOME=<fixture>/acme` (on Git Bash use a
   `/c/...` path: a `C:` in PATH splits it). Native Windows openssl cannot
   open a file name with `*`, so the wildcard fixture uses `wild.test` with
   `*.wild.test` as its alt name.
3. Frames: source `run.sh`, scratch `SETTINGS_FILE`, `TUI_TITLE`/`TUI_DWG`,
   `scan_apply <<<"$(scan_job)"`, then per color mode × state (plain, help,
   search, toast, no certificates, no engine) × widths 40–200 × heights
   8–40 × sheets × selections: `build_list` + `render`; replay the escape
   stream (no write past `COLS`, no row past `ROWS`, no 256/truecolor SGR in
   forced 16 colors).
4. Events: stub `term_open`/`term_close`/`render`, `SUDO=""`, feed answers on
   stdin and assert the stubs' argument logs, `account.conf`, the written
   `.ini` and the renewal conf. Run one copy at a time: the suite toggles
   shared fixture files.

**Latest results (2026-12-09, Windows 11, Git Bash, bash 5.3, OpenSSL 3.5.7
mingw64):** `bash -n` of every script, `./check-theme.sh` ok (179 shared
functions), portability and CRLF greps clean, `tools/ssl/run.sh` is
`100755`. `--help` 16 lines; `--list` rc 0 with and without engines;
`--renew-due` prints the notice, rc 0. Frames: 8,100 (3 color modes × 6
states × 10 widths × 5 heights × 3 sheets × 3 selections), 0 failures.
Events: 28/28 — acme.sh + GoDaddy wildcard (exact argv, `GD_Key`/`GD_Secret`
reach acme.sh as variables, label shows `GD_Key=***`), acme.sh manual
wildcard (two TXT values for one name parsed and shown, second run
`--renew --force --yes-I-know… --ecc`), certbot + `dns-godaddy` with
`--authenticator`/`--dns-godaddy-credentials`, `--key-type rsa --staging`,
wildcard over HTTP refused, invalid domain refused, set GoDaddy key
(`SAVED_GD_Key`/`SAVED_GD_Secret` written, other lines kept, certbot ini
written with both keys, the secret never echoed, curl header file
`sso-key K:S`, 403 explained, 200 counts domains), forget a plain-form
`CF_Token`, acme.sh forced renew with `--ecc`, certbot revoke after the typed
name (and refused on a wrong name), `E` on certbot keeps `--cert-name` and
adds a domain, `A` writes `autorenew = False`, `A` on acme.sh explains the
cron job, `I` acme.sh `--install-cert` with folder and reload command,
acme.sh delete keeps the folder on "n", `T` acme.sh refused / certbot dry
run, SETUP Enter installs the acme.sh cron job.

## Known limitations

- acme.sh is read from one home (`ACME_HOME`, default `~/.acme.sh`): root's
  acme.sh certificates are not listed for another user, and acme.sh always
  runs as the current user (an install folder must be writable by you; the
  reload command can use `sudo`).
- `/etc/letsencrypt/live` is root-only on most systems: certbot rows then
  show `root only` without days left.
- GoDaddy restricts its DNS API (it has required 10+ domains or a paid plan):
  `T` reports the 403; manual DNS, or DNS moved to another provider, works.
- The key test exists for GoDaddy and Cloudflare only; other providers are
  only proven by a real request (use staging first).
- certbot's DNS plugins must be installed in certbot's own Python (snap,
  pip, distro packages); the tool does not install them. `certbot
reconfigure` needs certbot 2.3+ (older: the `renew_hook` line to add is
  printed).
- Manual DNS certificates (both engines) cannot renew on their own.
- Not verified here: real certbot or acme.sh runs against Let's Encrypt,
  sudo prompts, a real TTY, macOS.
