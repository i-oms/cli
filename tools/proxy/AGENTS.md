## 5ze. The proxy tool (`tools/proxy/`)

Apache, Caddy, HAProxy and Traefik as one sheet tool (SITES, BACKENDS, CONFIG, LOGS, SERVER,
PHP-FPM) on `lib/rows.sh` and `lib/files.sh`; nginx has its own tool. `BK` is the proxy on
screen, `X` takes the next installed one; php-fpm rows show for every proxy. The scan reads all.

**Row model.** KIND `<proxy>:<kind>` (`site`, `server`, `main` / `include` / `site`,
`access` / `error` / `journal`, `fpm:master`, `fpm:pool`); EXTRA `name=value¦…`, read with
`xf ROW NAME` -> V. A new field needs no new column. Facts: `fv NAME` -> `F_<BK>_<NAME>`.

**How a site is switched off** (field `how`, function `site_toggle`)

| how    | used by                                                   | off is                            |
| ------ | --------------------------------------------------------- | --------------------------------- |
| `link` | Apache with `sites-available`                             | no link in `sites-enabled`        |
| `file` | Apache `conf.d` / `vhosts.d`, Traefik's folder            | the file ends in `.disabled`      |
| `mark` | Caddy; an Apache `<VirtualHost>` inside a shared file     | its lines start with `#~ `        |
| `word` | HAProxy frontend / listen                                 | the keyword `disabled`            |
| `-`    | the main server of Apache, a Caddyfile without braces, Traefik's one-file provider, labels | not possible here |

Other sites that go with it are named first (`shared`): the other names in a file, and sites
on a port that only this file opens (field `sole`). `--yes` does not cover them. An Apache
`conf.d` file with directives beside its sites (field `stray`) is never renamed: only the block
is marked. A link in `sites-enabled` may have another name (`010-shop.conf`) or there may be two:
`links_off` notes them in `links` beside the backups, `links_on` makes the same ones again.
Off and on gives the same file, byte for byte: also without a last line end (`same_end`), and a
`disabled # comment` of the user is marked with `#~ `, not deleted (`word_text`).

**A change is a transaction.** `tx_begin`, then `tx_put` / `tx_move` / `tx_del` / `tx_link` /
`tx_unlink`, then `tx_end TEXT`: the proxy's own test, then the reload, then a look whether it
runs. Never write a config file another way.

- Each step is noted before it is made, so an undo is safe at any point. If something fails,
  `tx_undo` takes every step back in reverse, through `lib/files.sh` like the change itself.
- `TERM` and `HUP` (`tx_stop`) undo an open change first, then exit: 143 / 129 for an action,
  130 for the screen. Ctrl-C ends the running test, which then counts as failed.
- `unchanged FILE` before the first step refuses a file that is not what the scan read (`cksum`).
- Only when the test failed before the change too may the user keep it (default no).
- `TX_STAY=1` keeps the screen open for "edit your text again".
- A removed file is not set aside in its folder (`import sites/*` would still read it): the copy
  in the backups is the way back.

**A reload is checked** (`reload_now`), since a signal only says that it was sent. 0: a process
came up that was not there before and stayed (Caddy's `reload` answers itself; a php-fpm without
children only has to live on). 1: the command failed or the program is gone: undo, then
`come_back` reloads, or starts it again, and says so plainly when that fails too. 2: it runs, but
nothing new came up within 12 s: old connections, a slow name server, or it refused the config.
Then the tested config stays and the message says "not confirmed" in yellow: an undo would leave
the program with the new config and the file with the old one. After an undo a new process counts
as proof only when no earlier reload can still be under way (`L_SURE`). `TX_LIVE` says that a
reload was sent and is not settled; `tx_stop` calls `come_back` by it, also for `R`.
Before the reload `ports_free` looks for a port of the config that
another program holds (`lib/ports.sh`; without `ss`, `netstat` or `lsof` a connection to a port
that is new for this proxy) and for a pool whose socket folder is missing.

| Proxy   | Test in the scan        | Test of a change                          | Reload                                 |
| ------- | ----------------------- | ----------------------------------------- | -------------------------------------- |
| Apache  | `apache2 -t` / `httpd -t` | `apachectl configtest`                  | service manager, else `graceful`       |
| Caddy   | `caddy adapt`           | `caddy validate` as Caddy's user          | service manager, else `caddy reload`   |
| HAProxy | `haproxy -c -f …`       | the same                                  | service manager, `USR2` to the master, `-sf` without one |
| Traefik | none                    | its API is asked for the router (`tr_judge`) | it watches its folder               |
| php-fpm | `php-fpm -t` on a copy  | `php-fpm -t -y`                           | service manager, else `USR2`           |

**The scan creates nothing** outside its own temporary folder. `caddy validate` and
`php-fpm -t` open the log files (as root they would leave files the service cannot write), so
the scan uses `caddy adapt` and a copy of the php-fpm config without its log lines
(`scan_fpm_copy`); `apache2ctl` makes run folders, so `test_quiet` calls `apache2` itself; every
start of Caddy makes `~/.step`, so `STEPPATH` points elsewhere. The scan's input is
`/dev/null`: an `awk` without a file must not wait. An action runs the real test, Caddy's as
Caddy's user.

**Backups:** one folder per file under `backups/`, named after its path with `/` as `%`
(`back_dir`, `back_path`). Copies, mode and owner: `wf_save` in `lib/files.sh`.

**Root and folders of others.** Every write, remove, rename, link and emptying goes through
`lib/files.sh`: as root only where nobody else can change the way to the file. `may` asks that
before a form opens. So an `/etc/caddy` that belongs to `caddy` is refused, with the reason; so
is emptying a log in `/var/log/caddy`. Text that is written again comes from `wf_get` (`WF_OLD`):
a file that cannot be read stops the action, never gives a file without its old lines.

**HAProxy's socket** (`sock_talk`): `socat`, `nc -U`, or `/dev/tcp` for a TCP socket on this
machine. `set server` answers nothing when it worked, and any text is an error. The number of
ready servers is asked before the question and again right before a drain, maint or weight 0
(`ha_guard`), not taken from the scan; a server of weight 0 does not count. No `level
admin`: read-only. The state is gone after a reload, and the tool says so.

**Network:** only this machine, with a time limit: Traefik's API (`api.insecure`, or
`TRAEFIK_API`), Caddy's admin address, a TCP stats socket, php-fpm's status over FastCGI. All
through `/dev/tcp`, so no curl. An admin address elsewhere is not asked.

**Secrets and control characters.** Every parser prints through `out` / `cl2` and `mk`
(`mask`); `v`, diffs, templates and test output go through `clean`. A new parser must do the
same; a log goes through `clean` too (`page_log`, `clean_live`). Masked: password hashes,
`user:pass@` in URLs, 32+ hex digits, `?key=` and the like, what follows a word like password,
token, secret, `*_key`, `kid`, `stats auth`, the value of a header sent to a server
(`RequestHeader`, `header_up`, `http-request set-header`, Traefik's `customRequestHeaders`), a
`SetEnv` with such a name, and the indented text below a masked YAML key (`>-`, `|`). `env[…]` and `php_*` values of a pool are never read.

Section names of HAProxy stand once, in `HAP_SEC`. A dot in a Traefik name is `%2E` in the paths
of `FLAT_AWK`. Removing a HAProxy site also removes its `NAME_be`, unless that name stands
anywhere else or a `use_backend %[…]` could build it; it is said before the name is typed.

A new HAProxy site is a frontend and a backend `NAME_be`: HAProxy 3.3 refuses one name for both.

**Forms and verbs** share `new_check`: names, hosts, addresses, paths and ports are
matched against what they may contain, so nothing typed can end a line, a quote or a block.

**Findings** (`--check` names): `<proxy>-service` (critical only when it is enabled at boot),
`<proxy>-config`, `haproxy-BACKEND` (no server ready), `haproxy-BACKEND/SERVER`,
`caddy-backend`, `traefik-ROUTER`, `traefik-SERVICE/URL`, `fpm<version>-service`,
`fpm<version>-config`, `fpm<version>-POOL`. `health` has no check of its own for these, so
it has no owner mapping.

**Fixtures:** `PROXY_FIXTURES=DIR` with `root/` (the files of the machine, programs as empty
executables), `procs`, `argv.PID`, `units` and the saved outputs under their `cap` names
(`stat`, `tr.routers`, `caddy.up`, `apache.t` with `.rc`, …). Actions are refused then.

**Limits.** Checking a reload needs to see the processes: where it cannot, the message says so.
A reload by hand (`R`) has no older file to go back to. When the disk fills between a change and
its undo, the undo fails and says so; the copy is in the backups. In a container without an init
process Apache may refuse to start again after it died (its zombie holds the PID). Traefik: only the file provider can be changed; YAML flow maps, anchors and Go
templates in its files are not read; its static file needs a restart, which is not offered.
Caddy: a JSON config is not read, sites made through its API do not show, snippets are not
expanded. Apache: `<If>`, `<Macro>` and variables other than those of `envvars` are not worked
out; `<VirtualHost>` inside `<IfModule>` counts as active; the state of balancer members is
not known. HAProxy: conditional blocks (`.if`) are read as if true. Includes are followed 5
levels deep. A folder only root may enter needs the whole tool run as root; single files are
read with `sudo` when it works without a password (`S`). `map` joins the
sites and servers and `toolbox report` lists them (`proxy_sites`, `proxy_servers`), both through
`--list --json`: renaming a field there breaks them. `map` sets `PROXY_BACKEND` to open the right proxy.

**Verified** (2026-12-31), in containers with the real programs, every verb: Debian 12 (Apache
2.4.72, HAProxy 2.6.12, Caddy 2.6.2, Traefik 3.8.3, PHP 8.2), also the screen through tmux as
a user with sudo; Alpine 3.22; Fedora 43 (its Caddy and Traefik only in part); the current
HAProxy 3.5.2 over a TCP socket and Caddy 2.11.9. systemd was a stand-in script that answers
`systemctl show`. One recorded machine gives the same `--list --json` with mawk, gawk, busybox
awk and `original-awk` (the awk of macOS), bash 3.2 and 5.2. Not run: macOS, a Windows with a
proxy, a real systemd, a real mouse.
