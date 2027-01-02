# AGENTS.md: the `nginx` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5c). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5c. The `nginx` tool

Entry: `tools/nginx/run.sh` (`./cli.sh nginx`, or directly). Drawing number
`NGX-003`. Flags: `--list`/`-l` (plain tables of sites, config files and
logs; exit 1 when nginx is not found), `--help`/`-h` (header lines 5–23).
No TTY → `--list`. `--list --json` also has `servers` (one row per server block,
`BLOCKS_AWK`) and `upstreams`, for the map tool: `listen` has ports or port ranges only,
`listen_on` the same as `address:port` (`*` = no address given), `certificate` every file
of the block, separated by spaces; an upstream has the `state` of its file and no servers
marked `down`. Sites have `maintenance`; `backends` has each upstream server and direct target
with its answer, `caches` the zones with size. Requests are not in it (they cost a log read). Includes are followed, patterns too, five deep. `not_read` names the files
and folders of enabled sites that could not be read (null: all were). `certificates` (site, file, `state`, `days_left`), `lint` (code, `at`,
text) and `lint_state` come from the lint below. Env overrides: `NGINX_BIN`, `NGINX_CONF`,
`NGINX_BACKUPS` (folder of the copies), `SSL_WARN` / `SSL_CRIT` (days, as in the ssl tool),
`NGINX_PROBE_TIME` (seconds per request of `P`), `NGX_SCAN_MB` (most that is read of one
access log, default 20), and `CERTBOT_DIR` / `ACME_HOME` as there.

**Actions without the TUI** (`cli_verb`, docs/dev/dispatcher.md): `enable` /
`disable SITE`, `test`, `reload`, `start`, `stop`, `ask SITE` (`P`), `https SITE
CERTIFICATE` (`A`, the name as the ssl tool lists it), `diff SITE` (`D`), `restore SITE
[TIME]` (`U`; without a time the newest copy that differs; also a config file or the path
of a removed site) `lint`, `set SITE SETTING VALUE` (`S`), `maintenance SITE on|off [ADDRESSES]` (`M`),
`mark UPSTREAM SERVER up|down` (`t`), `traffic NAME [1h|24h|7d]` (`V`; a site or an access
log), `status`, `status-page` and `purge CACHE` (`c`). `enable` / `disable` ask once before the link is made
(`cli_ok`), then reload; a failing `nginx -t` exits 1 and the change is taken back.
`ask` exits 1 on no answer, an untrusted certificate or a 5xx; `lint` 1 with findings, 3
when a part of the config cannot be read.

**Sheets** (`1`–`5`): sites, config, logs, server (rows: Service, Reload,
Config test, Full config, Version & modules, Lint, Live status, then one per cache; `V_ROWS`
is used by index, so new fixed rows go at the end of `V_BASE`), upstreams.

**Discovery runs only in `scan_job`** (background, one job): binary from
`NGINX_BIN`, `PATH`, then `/usr/sbin`, `/usr/local/sbin`,
`/usr/local/nginx/sbin`, `/opt/homebrew/bin`, `/usr/local/bin`; `nginx -V`
for version, prefix, conf/log/pid paths; the config dir `CD` is the parent
of `nginx.conf`. Sites come from `sites-available` (enabled = same name in
`sites-enabled`; a regular file only in `sites-enabled` is `enabled-only`
and cannot be toggled), `conf.d`, `http.d` and `servers` (enabled, or
`*.disabled`), plus `nginx.conf` itself when it holds `server {}` blocks
(`main`, not toggleable). `parse_conf` splits statements on `;` and braces
(so one-line `server { … }` blocks parse) with `set -f` (server names are
globs), and records names, ports, TLS, root, proxy target, certificate and
log paths; `|` in a value becomes `!` so the `|`-separated scan lines stay
intact. Logs: directive paths (relative → prefix; variables, `syslog:`,
`stderr`, `off` skipped), `-V` defaults, and the usual log folders; entries
that exist but are not regular files (Docker images link to `/dev/stdout`)
are dropped. One `du -k` measures config files and logs. The config test in
the scan runs without sudo and reports `ok`, `failed` or `no access`
(permission errors only).

**Service manager** (`SVC`): `systemd`, `openrc`, `brew`, `windows` (nginx.exe
started via `cmd /c start` from its folder, `-p <prefix>/`), else `direct`
(`nginx`, `nginx -s quit|reload`). Running state: `systemctl is-active`, then
the pid file + `/proc`/`ps -p`, then `tasklist` on Windows.

**Root.** `pick_sudo` sets `SUDO=sudo` only when not root, not on Windows,
and sudo exists. `as_root` always elevates (with `SUDO`), `w_root target …`
only when the target is not writable, `r_root file …` only when the file is
not readable; `cmd_label` prints the real command (with `sudo` when it will
apply, quoting arguments with spaces or shell characters). Anything that may
prompt for a password runs on an action screen; `quick` (background) is used only
when no root is needed (`svc_needs_root`).

**Every config change is one transaction** (`tx_*`, NGX-1): `tx_begin`, then `tx_put` /
`tx_copy` / `tx_move` / `tx_del` / `tx_link` / `tx_unlink`, then `tx_end`. New write paths
use these and nothing else.

- Before a step the file is copied with `wf_save` (`lib/files.sh`) to
  `backups/<path with % for />/` (git-ignored; mode 600, or 400 when the original has no
  write bit for its owner). That is outside every folder nginx includes. Toggles and renames
  keep a copy too. A copy that cannot be made stops the change. The folder is named after the
  file without `.disabled`, so both states of a site share one history.
- `tx_end` runs `nginx -t`. When it fails, every step is undone in reverse order: bytes,
  mode, owner and links. A test that failed before the change as well (`PRE`) is said as
  such and "Keep the change all the same?" is asked; without a terminal the answer is no.
- Reload only after a good test, when nginx runs, and when the master was started with this
  config (`live_conf` reads its `-c` / `-p`). `reload_now` then waits for a new worker. A
  taken port is not seen by `nginx -t`: it only shows as `[emerg]` in the error log while
  the old workers go on. That counts as a failure, and the change is taken back.
- `TERM` and `HUP` undo an open change (`tx_stop`); Ctrl-C ends the test, which then counts
  as failed. Each outcome is a line in `backups/history.log`.
- As root, `lib/files.sh` refuses a folder that somebody else can write to (`may`, said
  before anything happens).

`U` shows the difference first, asks, backs up the present file, and tests. `D` shows the
difference to the newest copy that differs, and the history. Every difference goes through
`CLEAN_AWK`: values of passwords, tokens, credentials and proxy headers are `***`. It masks
rather too much than too little. `R` is test-then-reload (`test_reload` in the background
when no root is needed) and looks for the new workers the same way (`reload_mark`, `took_it`);
there is no change to take back, so it only says what nginx refused. New sites never overwrite an existing file (or its `.disabled`
twin); templates: see NGX-12 below. Emptying a log (`x`) is no config
change and has no copy.

**HTTPS for a site** (`A`, `do_attach`, NGX-3). Certificates: certbot's `renewal/*.conf`,
and what acme.sh installed somewhere (`Le_RealFullChainPath`, `Le_RealKeyPath`; its own
folder is not for servers). `cert_fits` checks that it is readable, in date, covers every
`server_name`, that the key belongs to it, and that the account nginx runs under can read
both. The lines go right behind the `{` of the one server block, no other byte changes: a
`listen …:443 ssl` per address, `listen 80` when the block had no listen line, HTTP/2
(`http2 on;` from 1.25.1, before that the word in `listen`, only when no site uses 443 yet),
the certificate, and the redirect. The redirect is an `if` on a variable and leaves
`/.well-known/acme-challenge/` on HTTP. Refused, with the reason (`why` in `TREE_AWK`, and
`attach_find`): more than one block, a block in `nginx.conf` itself, parts of it in an
include, 443 or `ssl` already there, listen options that belong to the address, regex or
missing names, a block that only redirects, a redirect to https of its own, another program
on port 443, and mixing `*:443` with `1.2.3.4:443`. The last one matters: nginx serves a
specific address only from the blocks that name it, so a new one would take the other
sites off that address.

**Asking a site** (`P`, `do_probe`, NGX-8): `curl --resolve`, no proxy, no `-L`, 10 seconds,
for each plain name on each address it listens on that is an address of this machine. The
certificate is verified; when that fails, the reason is shown and the request repeated with
`-k`. Redirects are followed by hand, at most five, only to a name and port this nginx
serves; any other target is shown, not asked.

**Lint** (`TREE_AWK`, NGX-11): reads `nginx -T` (or, when that gives nothing, the files by
their includes: `conf_files`) and applies nginx's rules per address:port: exact name, longest
leading `*`, longest trailing `*`, first regex; `default_server` or the first block read.
Codes: `duplicate`, `unused`, `default`, `tokens`, `protocols`, `root`, `alias`. Nothing is
said when a part could not be read (`partly`) or while the test fails. `protocols` looks at
the default block of an address only, since that is the one nginx uses (a block's own value
counts only from 1.29.2). Regexes are never executed, so a name hidden by a wildcard or a
regex is not reported; nor is a doubled empty name, which only matters without a `Host`.
`--check` takes only what breaks a site: its certificates (missing, expired, 7 days:
critical; 21 days: warning) and `duplicate` / `unused` (warning). The rest would make a
fresh install warn.

**Site management.** `i` new (then an optional edit before the test), `I`
import, `C` copy, `n` rename, `d` remove; names are plain file names
(`ok_name`) and `site_file` refuses a taken one (including its `.disabled`
twin and a `sites-enabled` entry). `I` picks the file with the shared
`pick_file` (`lib/tui.sh`): folder listings starting in the folder the
toolbox was opened in (`$PWD`), `*.conf` files first, a typed/pasted path
still accepted. It takes any readable file: copy (`cp`)
or link (`ln -s`, not offered on Windows); `conf_kind` refuses a whole
`nginx.conf` (`http`/`events` block) and asks when there is no `server`
block; "enable now?" decides between the `sites-enabled` link or the plain
name vs `*.disabled`; after a failed test nothing is left, and the file can be
imported switched off instead. `C` writes the copy disabled (same server names) and offers
the editor, then enabling. `n` moves the file and re-creates an enabled
site's link. Scan: a symlink whose target is gone is `broken` (coral, `Enter`
= `d` removes only the link, `t` refused), a symlink in `sites-enabled`
without a `sites-available` twin is kind `linked` (removable, not
toggleable); the link target travels as the 14th `F|` field (`S_LINK`).
`edit_change` edits a private copy (`scratch`), shows the difference and writes
it through the transaction (a symlink stays one); after a failed test the text can be
corrected. Verified live in `nginx:alpine` (41/41: copy and
link imports serving, whole-conf refused, failing import undone while nginx
kept serving, no-server-block both answers, taken/missing/bad names, copy +
edit + enable serving on the new port, rename relinking, broken link removed,
hand-made link removed with its file kept, new + edit, and the `conf.d`
layout: import disabled, rename keeping `.disabled`, enable, link import,
copy) and 7,788 frames with broken/linked fixtures.

Verified live in `nginx:alpine` (busybox userland) with the repo mounted
read-only: `--list`, new proxy/static site, enable with a failing test (no
reload), disable, conf.d rename toggle, edit unchanged/changed (stub
`EDITOR`), empty a log, remove, background test+reload, `T`. Not verified:
systemd/OpenRC/Homebrew/Windows service paths, `sudo -e`, and a real TTY.

**Jump** (`O`, `jump_to`, AGENTS.md §8 `host_tool`): ssl, from a site with a certificate.

**Detail pane** (U1). Sites group into `det_sub` sections (server / serves
/ files): every `listen` port, every `root` and `proxy_pass` target in the
file (`parse_stmt` keeps them all with `add_word`, not only the first), the
`location` block count, the first `return 30x` target, and the size of the
site's access/error log when the LOGS sheet has it (`log_kb`). Two scan
fields were added to the `F|` line (16: locations, 17: return target; no
new forks). LOGS: the sites writing to the file (`det_log_users`) and the
largest logs as `det_bars` with the selection in accent (`det_log_sizes`,
a short list ranked per frame). SERVER → Service: `det_overview` stacks the
site states (enabled / disabled / broken) and http vs https, plus the total
log size.

**Our own blocks** (`marks_write`, `site_marks`): `# >>> toolbox settings id=… …` to
`# <<< toolbox settings` right behind the `{` of every server block that serves (not of one
that only redirects), with a second part marked `(http)` before the first `server` for what
only works there (`geo`, `limit_req_zone`, `map`). The values are in the marker line: that is
what `S` reads back. The id is random because those names are global in nginx; `C` gives a copy
new ids. Taking a block off gives the file back byte for byte (CRLF, no final newline).
Stream sites have none.

**Settings** (`S`, `do_settings`, NGX-2). The choices that are not obvious:

- Inheritance: an `add_header` in a location drops those of the server. From 1.29.3 the block
  sets `add_header_inherit merge`; before that the affected locations are named (`NOTES`).
- Allow-list: `geo` and `if … return 403`, not `allow` / `deny`, so a location cannot lose it.
  Deny-list: a second `geo`, asked after the first, so an address in both lists is refused,
  whatever range is the smaller one. `deny=` stands in the marker line only when it is set.
  Login: `auth_basic $variable`. All let exactly `/.well-known/acme-challenge/<token>`
  through; the pattern ends there, so nothing can be hidden behind it.
- Static files: `expires $map`, only when the answer has no `Cache-Control` of its own. No
  new location, so none of the site's is shadowed.
- Brotli only when its module is loaded (`NGX_BR`).
- Password: `ask_secret`, hashed by `openssl passwd -6 -stdin` (`-apr1` on macOS and Windows,
  whose `crypt` has no `$6$`, and where openssl has no `-6`). The file is
  `toolbox-<site>-<id>.htpasswd` beside `nginx.conf`, `0640 root:<nginx group>`. It is removed
  with the login, unless another site (a copy) uses it.

**Maintenance** (`M`, `do_maint`, NGX-4): 503 with a short page, `Retry-After`, `no-store`, and
the same opening for ACME tokens. The addresses in the list see the site as usual. A closed
site is `closed` on the sheet and a warning in `--check`.

**Upstreams** (NGX-5): `backends` connects to each TCP address and socket, 2 seconds, in
parallel, in every scan (so also in `--list` and `--check`). UDP, variables and sockets that
cannot be seen are `not asked`. `t` adds or takes `down` in that one line (`mark_line`);
when no other server of the upstream answers, its name is typed. `--check`: critical when none
answers, warning for one of them or for a direct target.

**Requests** (`V`, NGX-7): `al_scan` of `lib/access.sh`, no parser here. The LOGS sheet reads
all logs once in a background job (`traffic_job`, the last 24 hours, never with sudo); `V` asks
for the time and reads one log with its rotated copies.

**Live status** (NGX-6): asks a `stub_status` page that the config has; while its row is
selected, once a second in the background. `status-page` writes the site `toolbox-status`, on
127.0.0.1:18080 only. The tool's own question is taken out of the numbers.

**Cache** (`c`, `do_purge`, NGX-10): `CACHE_SH` runs inside the folder, which must be a
`proxy_cache_path` (or fastcgi, uwsgi, scgi) of `nginx -T`. It refuses a link, anything that is
no cache file, a folder near the root and one that holds the nginx config, and deletes only
files with a 32-hex name. Asked with number and size.

**Templates** (`i`, NGX-12): static, proxy, redirect, php (PHP-FPM; only scripts that exist run),
spa, balanced (upstream with keepalive), websocket (426 for anything else) and stream (TCP).
A stream goes to the folder that `stream {}` includes (`NGX_SDIR`). Without a `stream {}` one
is added to the end of `nginx.conf`, marked, in the same transaction. A `stream {}` without an
include is refused.

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. Scheme, listen ports and target of a site;
size and path of a file.

**Verification of NGX-1 to NGX-11.** Live in containers on 2027-01-02, nginx started
directly: Debian 12 (1.22.1, `sites-available`), Alpine 3.22 (1.28.3, `http.d`), the
official images 1.18.0 and 1.30.9 (`conf.d`). `--check` of each untouched install is ok.
A broken config, a config broken before, a full disk, a read-only folder, a full backup
disk, a port held by another program, a master started with another `-c`, TERM, HUP and
Ctrl-C during the test: the config tree afterwards was compared (text, mode, owner, links)
and was the same. A user with sudo; certbot folders with self-made certificates; the screen
with tmux. Lint against the real nginx: 300 random configs on 1.18.0 and 1.30.9, each
block probed with 15 names on five addresses: no wrong `unused` or `duplicate`. `TREE_AWK`
and `CLEAN_AWK` give the same output in mawk, gawk, original-awk and three busybox
versions (bash 3.2 image too). Not run: systemd, OpenRC, Homebrew, Windows nginx, macOS,
certificates issued by certbot or acme.sh themselves (their files were made by hand), a
master that is not root, and a failing import through the screen.

**Verification of NGX-2, 4, 5, 6, 7, 10 and 12.** Live in containers on 2027-01-02: Debian 12
(1.22.1, with the brotli and stream modules) every action done once, refused once, with
`--dry-run` and `--read-only`; settings and maintenance on 1.18.0, 1.26.3 (Alpine 3.20) and
1.30.9 too, and with bash 3.2. After taking everything off, the files were compared and were
the same. Requests were made against each setting, the 503, a token, each template (PHP-FPM
8.2, a WebSocket upgrade, two stream proxies). nginx reads `$6$`, `$5$`, `$apr1$` and `$1$`
on all three. As a user with sudo: settings, maintenance through the screen (tmux), purge.
`./check-frames.sh --quick nginx`: 1,746 frames. Not run: macOS and Windows nginx,
RHEL, the `c` and `t` confirm screens by hand, a cache with more than 30 files.

The deny-list (2027-01-02): nginx 1.30.9 on Alpine with bash 3.2, requests from two other
containers: refused, let in, in both lists, a token; through the form and as a verb; bad
values refused; byte for byte the old file after both lists were taken off.

**Limits.** A direct target outside this machine is connected to as well. Behind a proxy or CDN
the addresses are the proxy's unless `real_ip` is set up. A rotated log that is larger than
`NGX_SCAN_MB` is read from its end. A `limit_req`, `auth_basic` or `expires` in a location
of the site wins there; `S` says so.
