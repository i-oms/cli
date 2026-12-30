# AGENTS.md: the `nginx` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5c). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5c. The `nginx` tool

Entry: `tools/nginx/run.sh` (`./cli.sh nginx`, or directly). Drawing number
`NGX-003`. Flags: `--list`/`-l` (plain tables of sites, config files and
logs; exit 1 when nginx is not found), `--help`/`-h` (header lines 5–20).
No TTY → `--list`. `--list --json` also has `servers` (one row per server block,
`BLOCKS_AWK`) and `upstreams`, for the map tool: `listen` has ports or port ranges only,
`listen_on` the same as `address:port` (`*` = no address given), `certificate` every file
of the block, separated by spaces; an upstream has the `state` of its file and no servers
marked `down`. Includes are followed, patterns too, five deep. `not_read` names the files
and folders of enabled sites that could not be read (null: all were). Env overrides: `NGINX_BIN`, `NGINX_CONF`.

**Actions without the TUI** (`cli_verb`, docs/dev/dispatcher.md): `enable` /
`disable SITE`, `test`, `reload`, `start`, `stop`. `enable` / `disable` ask once
before the link is made (`cli_ok`), then reload; a failing `nginx -t` exits 1
with the link in place, as `t` leaves it.

**Sheets** (`1`–`4`): sites, config, logs, server (rows: Service, Reload,
Config test, Full config, Version & modules).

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

**Every config change is guarded.** Enable/disable, new site, edit (only
when the file's `cksum` changed) and remove end in `apply_flow`: `nginx -t`
(with sudo when the scan's test was not `ok`), and only when it passes and
nginx is running, "Reload nginx now? [Y/n]". `R` is test-then-reload
(`test_reload` in the background when no root is needed). A failing test
never reloads. New sites never overwrite an existing file (or its
`.disabled` twin); templates are static, reverse proxy, redirect.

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
name vs `*.disabled`; a failed test offers `undo_added` (remove the link,
then the file). `C` writes the copy disabled (same server names) and offers
the editor, then enabling. `n` moves the file and re-creates an enabled
site's link. Scan: a symlink whose target is gone is `broken` (coral, `Enter`
= `d` removes only the link, `t` refused), a symlink in `sites-enabled`
without a `sites-available` twin is kind `linked` (removable, not
toggleable); the link target travels as the 14th `F|` field (`S_LINK`).
`edit_file` (shared by `e`, `i`, `C`) edits a symlink's target, because
`sudo -e` refuses symlinks. Verified live in `nginx:alpine` (41/41: copy and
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
log size. Status-code and requests-per-hour graphs would need the access
log read in the scan and are not built.

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. Scheme, listen ports and target of a site;
size and path of a file.
