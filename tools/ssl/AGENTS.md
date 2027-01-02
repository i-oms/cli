# AGENTS.md: the `ssl` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5d). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5d. The `ssl` tool

Entry: `tools/ssl/run.sh` (`./cli.sh ssl`, or directly). Drawing number
`SSL-004`. Requests and renews Let's Encrypt certificates (through acme.sh
also ZeroSSL), makes requests (CSR) for commercial CAs and installs what they
sign, converts formats, and runs an own CA (sheet `ca`). It makes no single
self-signed certificates. Flags: `--list`/`-l` (certificates, DNS API keys, renewal jobs;
read-only, no network, works from a lone folder), `--help`/`-h` (header lines
5–22), `--renew-due` (kept only so the old self-signed daily job does not
fail: prints a notice, exit 0). No TTY → `--list`. Env: `CERTBOT_DIR`
(default `/etc/letsencrypt`), `ACME_HOME` (default `$LE_WORKING_DIR`, else
`~/.acme.sh`), `CERTBOT_LOGS` (`/var/log/letsencrypt`), `SSL_ETC` (replaces
`/etc`, `/usr/local/etc` and `/opt/homebrew/etc`), `SSL_ROOTS`
(`roots.conf` beside run.sh), `SSL_INV_MAX` (300 files), `SSL_INV_SECS` (15).

**Actions without the TUI** (`cli_verb`, docs/dev/dispatcher.md): `renew
CERTIFICATE`, never forced; acme.sh's code 2 (not due yet) counts as 0.
Manual-DNS certificates are refused. `inspect FILE-OR-HOST:PORT [KEY]` exits
0, or 1 when something is wrong (a red line) or nothing could be read; it is a
read and works in every mode. `fix-chain FILE [NEW]` writes a new file. `csr
NAMES [FOLDER] [KEY-TYPE]`, `install CERTIFICATE KEY [CHAIN]` (to `KEY` with
`.crt`) and `convert FILE NEW-FILE [KEY]` (the ending of the new file decides;
a password needs a terminal, so a PFX cannot be made without one). There
is no verb for the own CA, revoke and delete; both ask through `ask_name` and `prod_typed`,
and "also delete" through `confirm_extra`, so `--yes` would answer neither.

**Two engines, one row model.** certbot (runs through `as_root`, as before)
and acme.sh (runs **as the user**, `"$AC_BIN" --home "$ACME_HOME" …`, never
sudo). acme.sh's own default CA is ZeroSSL, so every issue passes
`--server` with the CA of the form (`letsencrypt_test` for staging); the installer row
also runs `--set-default-ca --server letsencrypt`. `scan_job` prints one
`X|eng|name|dir|ecc|method|installed|cert|domains|st|auto|ca|next|hook|keyfile|<record>`
line per certificate: certbot from `renewal/*.conf` (authenticator,
installer, `pref_challs`, `server`, `renew_hook` = the deploy hook,
`autorenew`), acme.sh from `<home>/<domain>[_ecc]/<domain>.conf` (`Le_Alt`,
`Le_Webroot` = the method: `dns` manual, `dns_xx` API, `no` standalone,
`nginx`, a path = webroot; `Le_Keylength`, `Le_API`, `Le_NextRenewTimeStr`,
`Le_RealFullChainPath`, `Le_ReloadCmd`, base64-decoded with `openssl base64`).
Methods are normalized to `dns:<provider>`, `dns:manual`, `nginx`,
`webroot`, `standalone`. `auto` is 1, 0 (certbot `autorenew = False`) or 2
(manual DNS: renewal by hand). openssl reads the certificates (one `x509 -text`
parser, `parse_x509`: the first match of a field counts); a lone copy
defines the `[[`-guarded `dt_civil`.

**Sheets** (`1`–`5`): certs, dns (one row per provider in the
`EOF_PROVIDERS` heredoc of `lib/dnskeys.sh`, which also reads the saved keys: `id|name|acme dnsapi|variables|certbot plugin|ini
map|test|help`; `+VAR` = not secret, `VAR?` = optional), setup (certbot,
certbot renewal, acme.sh, acme.sh renewal cron, and the old self-signed job
while it is still installed — `lib/sched.sh`'s `sc_state`/`sc_remove` find
and remove `cli-toolbox-ssl-autorenew`), inventory, ca.

**Inventory** (sheet 4, `inv_scan`, in the scan job). Certificates no engine
holds: first every file a configuration names, then `*.pem crt cer cert der
p12 pfx` under `ssl`, `pki/tls` and the server folders of `ETCS` and under the
user's folders (`roots.conf`, one full path per line, `#` comments; `i` adds,
`d` takes off). Bounds: depth 6, 1 MiB a file, `INV_MAX`, `INV_SECS` for the
one `find` and again for reading; a configured file is always read, because
`--check` judges it. Left out: the system's CA bundles and links (`inv_skip`),
files with more than 20 CA certificates, keys and requests. What was not read
is a `W|` note (detail pane, `--list`, JSON `notes`). `refs_read` finds the
users of a file by following the configurations of nginx, Apache, HAProxy,
Caddy and Traefik with their includes (`REF_AWK`; no program is run; paths
with variables are skipped), so "in no config" never means "unused". A named
file of an engine's certificate goes to that certificate (`G|`, `le_hit`:
fingerprint, folder or installed copy).

**Keys.** `key_cmp` compares public halves: the key file is piped into
`openssl pkey -pubout`, never stored, shown or in argv. Encrypted keys are
recognised first and a dummy `-passin` is given, so openssl never asks. A key
found beside a certificate by a generic name counts only when it fits.

**Inspect** (`v` the row, `V` any file or `host:port`; `x_*`). Text in a
certificate is its maker's: it reaches the screen through `ctl_clean` only,
and lines of `s_client` / `verify` count only from the start of a line, because
a name can read like "Verify return code: 0 (ok)". PEM, DER and PFX without a
password; only certificate blocks are written to the temp folder (`TMPD`,
0700, at most 12). `x_chain` starts at the first non-CA certificate and looks
for the issuer by name, then by signature (`verify -partial_chain
-no_check_time`; LibreSSL has neither, so key ids decide there and the report
says so). The last issuer is looked up in the machine's CA store. A name
without a port is a file, so no host is contacted by accident. Servers: SNI
for names, `ut_tmo` 10 s per connection, STARTTLS by port (25 587 110 143 21
3306 5432 389). `x_proto` tells "not offered" (the server answered no) from
"cannot be tested here" (openssl wrote 0 bytes). Warnings exit 0.

**Repair** (`x_fix`, offered after an inspect). Only PEM with every
certificate readable: a new file, never over an existing one (`set -C`), the
chain first, leftovers at the end, no private key. A missing intermediate is
named with its download address, never fetched.

**Renewal history** (`L`, and the newest event of each certificate in the
scan as `H|`). certbot: `letsencrypt.log` and its rotations, `.gz` too, dry
runs left out; acme.sh: only when `LOG_FILE` is set in `account.conf`. The awk
prints outcome and reason, tokens as `***` (`mask`), never a raw line. Next
date: acme.sh's own `Le_NextRenewTimeStr`; for certbot an **estimate**
(`cb_next`: `renew_before_expiry`, else 30 days before certbot 4, else a third
of the lifetime, half under 10 days; ARI can make it earlier).

**`--check`** adds: a failed last renewal (warning; not when it is older than
the certificate) and inventory files that a configuration names: expired,
`SSL_CRIT` days, missing, or a key that does not fit = critical. Files in no
configuration are judged only when named as an argument.

**Credentials.** acme.sh: `account.conf` `SAVED_<VAR>='…'` (what acme.sh's
`_saveaccountconf_mutable` writes; a plain `VAR=` line of an older provider is
read too and kept in step). `acct_get`/`acct_put` read and rewrite it (temp
file, `cat >` keeps the mode, 0600). Before acme.sh runs, the provider's
values are exported in a subshell (`acme_env`) — never argv; `cmd_label`
shows `VAR=***`. certbot: `/etc/letsencrypt/<id>.ini` written by
`ini_write` (0600 temp file → `as_root sh -c 'umask 077 && cat > "$1"'`).
DNS plugins run as `--authenticator dns-<id> --dns-<id>-credentials <ini>`,
which works for official plugins and third-party ones (`certbot-dns-godaddy`;
the `--dns-<id>` shorthand exists only for official plugins). The scan
prints provider state (`P|i|saved|ini`) and saved variable **names**
(`N|VAR`), never values. `T` tests GoDaddy (`/v1/domains`, `sso-key`) and
Cloudflare (`/user/tokens/verify`) keys with `curl -H @<0600 header file>`;
DigitalOcean, Linode, Vultr, Porkbun, Namecheap and Route 53 (`aws`) by listing
the zones with the code of the dns tool: `pv_test_zones` sources
`tools/dns/run.sh` in a subshell, so from a lone folder these have no test. OVH,
NameSilo and DuckDNS have none. `DNS_TEST_API` (loopback only) points it at a stub;
GoDaddy 403 = the account is not allowed to use the DNS API (GoDaddy's
policy), explained on screen.

**Choice of CA** (`ca_pick`, acme.sh only). Let's Encrypt (default) or ZeroSSL,
plus the CA a certificate already comes from (google, sslcom, actalis) on `E`.
Names from acme.sh's wiki page "Server". Buypass is left out on purpose: it
issues no certificates since 2025-10-31 (its notice "discontinues issuance of
TLS/SSL certificates") and acme.sh dropped it. ZeroSSL needs an account, so the
e-mail is required until `ca/acme.zerossl.com/v2/DV90/account.json` exists; it
has no staging CA.

**Requests for a commercial CA** (`C` on any sheet: `csr_*`; `I` on INVENTORY:
`sg_*`). Folder: `/etc/ssl/<name>` as root, else `~/certs/<name>`; it joins
`roots.conf`, so the request stands on INVENTORY as `request` until a
certificate lies beside it. `sg_install` reads PEM, DER and P7B, compares the key
(an encrypted one through the request), orders the chain with `x_chain`, drops
the root, refuses an expired certificate, a target that holds a private key and
a target changed meanwhile, and replaces through `wf_put` (backups in
`certs/backups`). Nothing is reloaded: the two paths are shown.

**Formats** (`F`: `cv_*`, `pfx_*`). New PFX form: AES-256 + SHA-256; "for old
systems": 3DES + SHA-1, named by algorithm, so `-legacy` and its provider are not
needed. The new file is opened with its password before it counts as made, and
removed when that fails.

**Files and passwords.** `x_make` creates exclusively under an umask (keys and
PFX 077) and never overwrites. Passwords are two lines on stdin (`pw_feed`:
`-passin stdin -passout stdin`), never argv, environment, file or action log.

**Own CA** (sheet 5: `ca_*`). One folder per CA under `certs/ca` (`SSL_CA_DIR`;
git-ignored; `toolbox uninstall` with its folder removes it, so the screen says to
keep a copy): `ca.key`, `ca.crt`, openssl's database, `newcerts/` (by serial),
`certs/` (certificate, key, PFX), `issued` (kind and name by serial), `limits`,
`crl.pem`. All changes run through `openssl ca` under `ut_lock` (`ca_locked`).
Passphrase by default (8+ characters, AES-256), `pathlen:0`, optional name
constraints (`limits`: names and networks; the address family not named is
excluded whole), random 128-bit serials, leaves 1–825 days and never longer than
the CA. Names outside the limits are refused before anything is made (`lim_ok`) and
the finished certificate is verified again. `X` wants the name typed, asks a reason
and writes the CRL at once; the CRL is valid `CRL_DAYS` (365), its end is on
screen and in `--check`, as is every CA and leaf that ends soon (revoked, replaced
and long expired ones are not judged). No trust store is ever changed, and there
is no delete: `d` only says so.

**Requests (`i`, `E`).** `le_new [index]`, one form
(`le_new_live` shows the fields in use, `le_new_check` validates): domains (validated, split with
`read -ra` so `*` never globs), engine (asked when both exist), method
(`api`, `manual`, `nginx`, `webroot`, `standalone`; a wildcard allows only
`api`/`manual`), provider (the note says whether its key is saved;
a missing one is asked on a second page, `cred_collect`), key type (new only),
staging (default no = production), "more options" (default no), then the shown
command and a confirmation. The optional fields (every answer
validated, empty = default): account e-mail (certbot `--email`, which only
counts when certbot registers its account; acme.sh keeps it on the CA
account, so `--register-account -m` then `--update-account -m` run before
the issue), key size (`--rsa-key-size` / `--elliptic-curve secp<N>r1`;
acme.sh `--keylength 2048|3072|4096|ec-256|ec-384`, new only; acme.sh gets ec-384
unless 256 is picked, which adds `--force` because 3.1.8 refuses it otherwise; a change
of domains keeps the curve it has), certbot
`--cert-name` (new only), DNS wait for `api` (`--dnssleep`;
`--<plugin>-propagation-seconds`), acme.sh `--challenge-alias` for the DNS
methods, `--preferred-chain`. Deliberately absent: organization fields
(Let's Encrypt is domain-validated and drops them) and OCSP must-staple
(Let's Encrypt no longer issues it). `E` re-runs it for one
certificate: same engine and key type, certbot `--cert-name`, acme.sh
`--force` with the main domain kept first (acme.sh names the cert after
it). **Manual DNS on acme.sh** is two runs (`acme_manual`): the first
(`--issue … --dns --yes-I-know-dns-manual-mode-enough-go-ahead-please`,
output kept by `acme_tee`) prints `Domain:` / `TXT value:` pairs, which are
shown as a table; `c` checks them at 8.8.8.8 (`dig`, else `nslookup`), Enter
runs `--renew --force …` to verify. certbot manual is certbot's own
interactive prompt; its `R` re-runs `certonly --manual --force-renewal`
because `certbot renew` cannot answer a manual challenge.

**Other actions.** `R` renew (optional force), `I` install: acme.sh
`--install-cert` (key/fullchain/cert into a folder + `--reloadcmd`), certbot
shows the `live/` paths and sets `--deploy-hook` through `certbot
reconfigure` (certbot ≥ 2.3; older: the `renew_hook` line is printed). `A`
certbot `autorenew` switch (as before; acme.sh renews everything from its
one cron job → SETUP). `T` certbot `renew --dry-run` (acme.sh has none).
`X` and `d` first show names, serial, expiry and the configurations that still
name the files, read fresh (`cert_facts`), want the name typed, and stop when
the serial changed meanwhile (`same_cert`). `X` revoke (certbot `--non-interactive
--[no-]delete-after-revoke`; acme.sh `--revoke`, then optionally `--remove`).
`d` certbot `delete`; acme.sh `--remove`, then the folder only after a
second yes. SETUP: certbot plugins / install hints, the certbot timer or a
root cron line, acme.sh install from `get.acme.sh` (curl, as the user,
optional e-mail) or `--upgrade`, `--install-cronjob`/`--uninstall-cronjob`.

Verified (2026-12-09, Windows Git Bash with stub `certbot`, `acme.sh` and
`curl` and real openssl certificates): see `tools/ssl/PLAN.md`. Not verified:
a real certbot or acme.sh issuing against Let's Encrypt, a real GoDaddy key
(the 401/403/200 handling is stub-tested), `certbot reconfigure`, macOS.

Verified (2027-01-02, containers, Pebble as the CA): certbot 5.10 and 2.1 and
acme.sh 3.1.8 with failed renewals, revoke and delete through the screen;
inspect with OpenSSL 3.5 and 1.1.1 and LibreSSL 4.4; bash 3.2.57. Not verified:
macOS, Traefik / Caddy / Apache as running programs (their files only).

Verified (2027-01-02, containers; CSR, install, formats, own CA): OpenSSL 3.5.10
and 1.1.1w, LibreSSL 4.4.1, bash 5.2 and 3.2.57, and the same functions with
OpenSSL 3.5.7 under Git Bash; the screen through a pty; each action done, refused,
`--dry-run` and `--read-only`; no password in argv, environment or `actions.log`;
a client certificate accepted by `openssl s_server` with the CRL, and refused after
`X`; key tests and ZeroSSL against a stub server and a stub acme.sh (the account
path read in the source of 3.1.8). Not verified: a real
commercial CA, ZeroSSL or provider, a PFX opened by Windows, macOS or Java.

Limitations: LibreSSL holds the CN of a client certificate without an e-mail
address against the limits of its CA and refuses a single word (the form says so);
OpenSSL accepts it. acme.sh is read from one home (`ACME_HOME`); certificates made
by root's acme.sh (`/root/.acme.sh`) are not listed for another user.
`/etc/letsencrypt/live` is root-only, so certbot rows then say `root only`
without days left. GoDaddy's DNS API is restricted by GoDaddy for some
accounts — manual DNS still works there.

**Detail pane** (U1). CERTS: `det_sub` sections (names (n) / validity /
renewal / files): the full SAN list, issued and until dates, a
`det_ruler_row` of days left on the certificate's own lifetime (until −
issued, 90 when unknown; amber ┼ at 30 days, coral ┼ at 0 — the
thresholds of `days_txt`), the issuer next to the ACME CA, the key file and
the SHA-256 fingerprint (`det_long`), and `det_expiry_bars`: every readable
cert's days left, soonest first, this one in accent. DNS: the certificates
issued with that provider ("used by", `LE_METH == dns:<id>`). SETUP:
`det_eng_certs` stacks an engine's certificates by expiry (valid / soon /
expired / unknown) on the certbot and acme.sh rows, and by renewal (auto /
by hand / off) on the two renewal rows. All from the existing scan; no new
data, plus the last renewal and "named in".

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. Until, renewal and names. `sort_key` orders
DAYS LEFT by the number of days, so expired certificates come first. DNS API
keys are never a column.
