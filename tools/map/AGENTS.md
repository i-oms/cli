## 5zd. The map tool (`tools/map/`)

How the machine is wired: domain, proxy, port, container or service, database, with the
certificate, the firewall and the backup job on the way. A read-only sheet tool (SITES,
PORTS, ORPHANS, SOURCES) on `lib/rows.sh`; it has no verbs and changes nothing.

**No scanner of its own.** `read_tools` runs nginx, ports, docker, services, db, ssl,
hosts, firewall and backup with `--list --json` at once (`MAP_TIMEOUT` seconds each) and
one awk (`MAP_AWK`, on top of `UT_ROWS_AWK`) joins them. New facts belong in the tool that
owns them: nginx got the tables `servers` (one row per server block, includes followed),
`upstreams` and the field `not_read` for this. Only names (`nt_resolve`) and the machine's own
addresses (`nt_addrs`) are read here.

**Values from JSON are text in awk.** Compare numbers as `J["pid"] + 0 > 4`; without the
`+ 0`, "35" is less than "4".

**Joins**

| From                     | To                     | On                                                            |
| ------------------------ | ---------------------- | ------------------------------------------------------------- |
| domain                   | nginx server blocks    | `server_name`; blocks of one name (80 and 443) are one row    |
| nginx target             | listener               | address and port, after `upstream` names and hosts entries    |
| listener                 | container              | `ports` says so, else the published port of `docker`          |
| listener                 | unit                   | `ports` says so, else the PID in `services`                   |
| listener / container     | database               | container name, else host and port in `db`                    |
| program                  | database it uses       | an open connection of that PID to the port of a database      |
| container                | database it can reach  | a Docker network both are on (not the default ones)           |
| nginx certificate        | `ssl` certificate      | each file, else the certificate covers the name               |
| listener                 | firewall               | protocol and port in the exposure table                       |
| database                 | backup job             | container, host and port, or the SQLite file                  |
| site folder              | backup job             | a folder that holds it                                        |

A target is looked up by address and port, so a listener on another address only is "nobody listens". A port that
Docker publishes counts as reachable although ufw or iptables blocks it, or has no row for
it (without docker-proxy there is no socket). A listener on `0.0.0.0` only does not serve
an IPv6 target.

**Findings** (`--check` names): `upstream` (a site whose target nobody listens on),
`exposed` (TCP, reachable, no site in front, not in `MAP_DIRECT`, not sshd; one per
program), `certificate` (no nginx site uses it), `backup` (postgres, mysql, redis, sqlite
without a job), `dns`. All are warnings. `dns` only judges when this machine has a public
address or `MAP_ADDR` names it, and at least one name resolved.

A SQLite file inside a folder job stays a `backup` finding, with its own note: the copy of
a file that programs write to may be damaged.

**What could not be read is unknown, never ok and never a finding.** `state(tool)` says ok,
away (not installed: the check does not apply), error, late or none. `lacks` stops a check
whose tool did not answer, `unsure` adds an unknown when something may be missing (docker,
nginx files, a port the firewall tool does not list, a slow name server). Findings that
do hold stay. With unread nginx files no certificate is called unused, and only a database
is called `exposed`. While the firewall needs root its verdicts are ignored: it calls
every port "unfiltered" then.

**Row model:** EXTRA is `column¦column¦tree line¦…`; a tree line is depth (one digit),
color code, text. `G|` lines are Graphviz statements. **Fixtures:** `MAP_FIXTURES=DIR` with
`TOOL.json`, `rc`, `addrs`, `dns`.

**Limits.** nginx on this machine is the only proxy it knows (none in a container, no
Traefik or Caddy). A socket, a variable or another machine as target is not checked.
Which database a program uses is seen from its open connections at that moment (of the
process that listens, not its workers); for containers only that they share a network.
Without root, `ports` may not name a program and the firewall may not be readable. `O`
opens the tool, not the row in it.

Not understood in nginx files: `memcached_pass`, `return URL` without a code, a certificate
set for the whole of nginx, quoted paths with spaces. `|` in a name is shown as `!` (the
rows are split by it). A published port range is read up to 2000 ports.

**Verified** (2026-12-30): one fixture set with 13 sites gives the same output with mawk,
gawk and busybox, bash 3.2 and 5; Debian 12 with a real nginx, app and redis, the screen
through tmux; Windows 11 `--list` (9 s). A second set (unread sources, listen addresses,
upstreams, certificates) also with the awk that macOS has (Debian `original-awk`). Not run: macOS, a server with a firewall and
Docker for real.
