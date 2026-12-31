# Proxy — plan (PRX-029)

Apache, Caddy, HAProxy and Traefik on one screen, and php-fpm behind them. The contract,
limits and verification log are in [AGENTS.md](AGENTS.md); this file holds the design and
what is still open.

## Design

- **Sheets:** SITES, BACKENDS, CONFIG, LOGS, SERVER, PHP-FPM. One proxy on screen, `X`
  shows the next; the scan reads all of them at once. `--list`, `--json` and `--check` show all.
- **Row model:** `lib/rows.sh`. KIND is `<proxy>:<kind>`, EXTRA is `name=value` split by
  `¦` (`pk` writes, `xf` reads). Facts are `F_<proxy>_<name>`.
- **Scan:** one background job. Everything that starts a program or asks a socket runs at
  the same time through `ut_cap`; awk parsers read the files; one `cksum` for all of them.
- **Keys:** as in nginx (t i I C n d e v L x T R U), plus `X` next proxy, `w` weight,
  `S` rescan as root, `O` the ssl tool.
- **Guards:** a change is a transaction (`tx_*`): refused when the file is not what the
  scan read, backed up, written, tested, reloaded, and every step taken back when one
  fails. Removing a site wants its name typed; taking the last ready server of a HAProxy
  backend away wants the name of the backend.
- **Overrides:** `PROXY_BACKEND`, `APACHE_CONF`, `CADDYFILE`, `HAPROXY_CFG`, `TRAEFIK_CONF`,
  `TRAEFIK_API`, `PROXY_BACKUPS`; `PROXY_FIXTURES=DIR` for tests.
- **Test plan:** parsers on recorded output of real programs with mawk, gawk, busybox,
  the awk of macOS, bash 3.2 and 5; every verb and key against real programs in a
  container; frames; the guards.

## Status

| Task                                                              | State  |
| ----------------------------------------------------------------- | ------ |
| A run on macOS (Homebrew httpd, caddy, haproxy, traefik)          | active |
| A run on Windows (Apache, Caddy, Traefik)                         | active |
| A run on a server with a real systemd                             | active |

Next step: `bash tools/proxy/run.sh --list`, then `t` on and off for one site of each
proxy, on one of these systems.
