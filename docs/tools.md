# Tools

Every tool the toolbox ships, with its commands, sheets and keys. Back to the [README](../README.md); the keys every tool shares are in the [user guide](guide.md#keys).

Each tool also runs on its own, without the dispatcher: `tools/<name>/run.sh`.

The wider the terminal, the more columns a list shows. <kbd>=</kbd> sorts by
the next column, <kbd>,</kbd> reverses, and a click on a heading does the same
(every tool except `agents`).

## Contents

- [`agents`: install and open CLI coding agents](#agents-install-and-open-cli-coding-agents)
- [`apps`: pm2 and supervisord apps](#apps-pm2-and-supervisord-apps)
- [`docker`: manage containers, images, volumes, networks and compose](#docker-manage-containers-images-volumes-networks-and-compose)
- [`nginx`: manage sites, config, logs and the service](#nginx-manage-sites-config-logs-and-the-service)
- [`ssl`: certificates: Let's Encrypt, requests for other CAs, formats, your own CA](#ssl-certificates-lets-encrypt-requests-for-other-cas-formats-your-own-ca)
- [`ssh`: hosts, keys, agent, known hosts and tunnels](#ssh-hosts-keys-agent-known-hosts-and-tunnels)
- [`services`: start, stop, enable and inspect system services](#services-start-stop-enable-and-inspect-system-services)
- [`ports`: what is listening, who owns it, and live connections](#ports-what-is-listening-who-owns-it-and-live-connections)
- [`hosts`: the hosts file, entries, groups, profiles and the DNS cache](#hosts-the-hosts-file-entries-groups-profiles-and-the-dns-cache)
- [`disk`: where the space went, and getting it back safely](#disk-where-the-space-went-and-getting-it-back-safely)
- [`cron`: scheduled jobs on every system](#cron-scheduled-jobs-on-every-system)
- [`firewall`: rules, exposure, presets and lockout protection](#firewall-rules-exposure-presets-and-lockout-protection)
- [`proc`: processes, CPU and memory, trees, signals, crashes and watch rules](#proc-processes-cpu-and-memory-trees-signals-crashes-and-watch-rules)
- [`net`: interfaces, DNS, checks and trace route](#net-interfaces-dns-checks-and-trace-route)
- [`env`: runtimes, version managers, PATH and variables](#env-runtimes-version-managers-path-and-variables)
- [`git`: every repository under your folders](#git-every-repository-under-your-folders)
- [`backup`: backup jobs for folders and databases](#backup-backup-jobs-for-folders-and-databases)
- [`db`: Postgres, MySQL/MariaDB, MongoDB, SQL Server, Redis, SQLite, search engines and poolers](#db-postgres-mysqlmariadb-mongodb-sql-server-redis-sqlite-search-engines-and-poolers)
- [`users`: accounts, groups, sudo, SSH keys and logins](#users-accounts-groups-sudo-ssh-keys-and-logins)
- [`logs`: read, follow, search and clean logs](#logs-read-follow-search-and-clean-logs)
- [`health`: one status sheet for the machine](#health-one-status-sheet-for-the-machine)
- [`runners`: GitHub Actions self-hosted runners, and GitLab's](#runners-github-actions-self-hosted-runners-and-gitlabs)
- [`wsl`: WSL distros (Windows)](#wsl-wsl-distros-windows)
- [`vpn`: WireGuard, Tailscale, OpenVPN and IPsec](#vpn-wireguard-tailscale-openvpn-and-ipsec)
- [`fleet`: all your machines over SSH](#fleet-all-your-machines-over-ssh)
- [`updates`: pending package updates](#updates-pending-package-updates)
- [`dns`: zones, records and what the world sees](#dns-zones-records-and-what-the-world-sees)
- [`cloud`: instances, storage and cost at your providers](#cloud-instances-storage-and-cost-at-your-providers)
- [`queues`: RabbitMQ, Kafka, NATS and Redis streams](#queues-rabbitmq-kafka-nats-and-redis-streams)
- [`mail`: the queue, settings, sending domains and log](#mail-the-queue-settings-sending-domains-and-log)
- [`vm`: virtual machines and system containers](#vm-virtual-machines-and-system-containers)
- [`k8s`: Kubernetes contexts, workloads, pods and nodes](#k8s-kubernetes-contexts-workloads-pods-and-nodes)
- [`secrets`: env files, keys and what leaked](#secrets-env-files-keys-and-what-leaked)
- [`map`: how the machine is wired](#map-how-the-machine-is-wired)
- [`metrics`: what the machine did over time](#metrics-what-the-machine-did-over-time)
- [`proxy`: Apache, Caddy, HAProxy, Traefik and php-fpm](#proxy-apache-caddy-haproxy-traefik-and-php-fpm)
- [`security`: hardening score, bans and sshd](#security-hardening-score-bans-and-sshd)
- [`storage`: disks, RAID, volumes, mounts and shares](#storage-disks-raid-volumes-mounts-and-shares)
- [`system`: hostname, clock, kernel, swap and restarts](#system-hostname-clock-kernel-swap-and-restarts)
- [Add your own](#add-your-own)
- [What each tool needs](#what-each-tool-needs)

## `agents`: install and open CLI coding agents

```sh
toolbox agents              # open the agent launcher
toolbox agents --list       # plain table: agent, tier, state, size, package
toolbox agents --help       # usage and key map
```

It also runs on its own, without the dispatcher: `tools/agents/run.sh`.

A catalog of free and paid coding agents (OpenCode, GitHub Copilot CLI, Crush,
Kilo Code, Cline, Claude Code, Codex CLI, Gemini CLI, Qwen Code, Amp, Factory
Droid and more), grouped into tabs, with installed state and disk usage per
agent. The list opens straight away; disk usage is measured in the background
while a spinner runs, and the keys keep working.

| Key                                                                                                    | Action                               |
| ------------------------------------------------------------------------------------------------------ | ------------------------------------ |
| <kbd>Enter</kbd> · <kbd>o</kbd>                                                                        | open (installs first if missing)     |
| <kbd>i</kbd>                                                                                           | install                              |
| <kbd>d</kbd> · <kbd>u</kbd>                                                                            | uninstall (asks first)               |
| <kbd>c</kbd>                                                                                           | clear the agent's cache (asks first) |
| <kbd>R</kbd>                                                                                           | ask npm for newer versions           |
| <kbd>U</kbd>                                                                                           | update marked or all outdated agents |
| <kbd>Space</kbd> · <kbd>a</kbd>                                                                        | mark one / all installed             |
| <kbd>r</kbd>                                                                                           | re-detect what is installed          |
| <kbd>←</kbd> <kbd>→</kbd> · <kbd>h</kbd> <kbd>l</kbd> · <kbd>Tab</kbd> <kbd>Shift</kbd>+<kbd>Tab</kbd> | switch tab                           |

Moving, <kbd>/</kbd> search, <kbd>s</kbd> settings and <kbd>?</kbd> help
work the same as in the toolbox. Opened from the toolbox, <kbd>q</kbd> /
<kbd>b</kbd> go back to the tool list and <kbd>Q</kbd> /
<kbd>Ctrl</kbd>+<kbd>C</kbd> quit everything; run on its own, <kbd>q</kbd>
quits.

<kbd>R</kbd> asks npm once, in the background, which installed agents have a
newer version; nothing asks at start-up. <kbd>U</kbd> then lists old and new
versions, asks once, updates them one after another and gives a result for each.
Agents installed with pipx or `uv` are updated when you mark them. An agent from
its vendor's own installer is left to its own updater.

Cache cleanup only touches regenerable data such as caches, logs and temp
files. Credentials, settings and session history are never counted and never
deleted. The catalog lives in
[`tools/agents/agents.conf`](../tools/agents/agents.conf): one line per agent, no
code changes needed to add one. Agents install through npm, pipx, `uv` or the
vendor's own install script (shown and confirmed before it runs).

## `apps`: pm2 and supervisord apps

```sh
toolbox apps                    # open the App manager
toolbox apps --list             # plain tables: apps, logs, config, startup
toolbox apps --check web        # exit 2 when it is down (guide.md "Checks")
toolbox apps restart web --yes  # an action from a script (guide.md "Actions from scripts")
```

It also runs on its own: `tools/apps/run.sh`. It shows the apps that **pm2** and
**supervisord** keep running, and next to them the masters of **gunicorn**, **uwsgi** and
**puma** that run without a manager (to look at only).

Four sheets: **apps** (broken first; state, uptime, memory, CPU, restarts, ports, user),
**logs** (of every app and of the managers, with size), **config** (supervisord.conf with
its includes, ecosystem files) and **startup** (the daemon, whether it starts with the
machine, and whether pm2's saved list is up to date).

| Key | Action |
| --- | --- |
| <kbd>Enter</kbd> | open the logs of an app, a log, a config file; save pm2's list or switch the boot hook on **startup** |
| <kbd>t</kbd> | start or stop; brings back the saved apps when pm2 does not run |
| <kbd>R</kbd> | restart; a pm2 cluster can also be reloaded one by one, without a gap |
| <kbd>i</kbd> | new app: a script or an ecosystem file for pm2, a command for supervisor |
| <kbd>x</kbd> | how many processes a pm2 cluster has |
| <kbd>d</kbd> | delete (type its name); the files of the app stay |
| <kbd>L</kbd> · <kbd>c</kbd> | its logs · empty them |
| <kbd>v</kbd> · <kbd>e</kbd> | view with secrets hidden · edit the config behind it |
| <kbd>T</kbd> · <kbd>U</kbd> | check a config file, nothing is applied · put a backup back |
| <kbd>A</kbd> | start with the machine, on or off |
| <kbd>S</kbd> | ask as root (`sudo`), to see the managers of other users too |
| <kbd>O</kbd> | open the related tool: ports, proc, logs or services |

- **Secrets stay hidden.** pm2 keeps the whole environment of every app; none of its values is
  read into the lists, the logs of this tool or a temporary file. Passwords and tokens
  in a command line are shown as `***`.
- **Looking changes nothing.** Any pm2 command starts pm2's daemon, so this tool asks pm2 only
  when it already runs.
- **A broken supervisor file comes back.** An edit is backed up, read by supervisord before it counts, and
  you see which programs it restarts. When a program that ran does not start with
  it, the old file is put back.
- **As root it writes only where root alone can.** A config in a folder of another user (or one others may
  write to) is not edited, restored or deleted, since that user could lead the write to another file.
- **"looping"** means pm2 restarted an app 5 times or more (`APPS_RESTARTS`) and it
  still does not stay up.
- After a new app, a delete or a scale it offers to save pm2's list: only what is saved comes
  back after a restart of the machine.
- **Windows:** only your own pm2 is seen. supervisord, gunicorn and uwsgi do not run there, and pm2
  has no boot hook; a task at logon that runs `pm2 resurrect` does the same (`cron` tool).
  **macOS:** pm2, and supervisor from Homebrew; the boot hook is switched off with `pm2 unstartup`.

## `docker`: manage containers, images, volumes, networks and compose

```sh
toolbox docker              # open the Docker manager
toolbox docker --list       # plain tables of every sheet (exit 1 if the engine is down)
toolbox docker --help       # usage and key map
toolbox docker stop web     # an action from a script (guide.md "Actions from scripts")
```

It also runs on its own: `tools/docker/run.sh`. Needs the `docker` CLI and a
running engine (Docker Desktop or Docker Engine); compose actions use
`docker compose` (v2) or `docker-compose`. Optional: `trivy` or `grype` for image scans.

Six sheets: **containers** (state, health, ports, CPU and memory), **images** (size,
which containers use them, dangling ones), **volumes** and **networks** (who
uses them), **compose** projects (found from container labels, with per-service
state), **system** (disk usage and what can be reclaimed, container logs, registry logins) and, when the
machine is in a swarm, **swarm** (services and nodes). The list stays
usable while Docker is queried in the background; CPU, memory and disk usage
follow a moment later.

| Key | Action |
| --- | --- |
| <kbd>Enter</kbd> · <kbd>o</kbd> | main action, shown in the footer: shell into a running container or start a stopped one · run a container from an image · inspect a volume or network · `up -d` or logs for a compose project · prune a system row |
| <kbd>t</kbd> | start / stop (compose: up / stop) |
| <kbd>R</kbd> | restart |
| <kbd>p</kbd> | pause / resume (compose: pull images) |
| <kbd>e</kbd> · <kbd>L</kbd> | shell (bash if the image has it, else sh) · the whole log, opened at its newest line, scroll back to the start, <kbd>f</kbd> follows live (compose: follow) |
| <kbd>v</kbd> | inspect (compose: resolved config, secrets hidden; system: `docker info`) |
| <kbd>i</kbd> | new: run a container (image, name, ports, env, options, command), pull an image, create a volume or network |
| <kbd>K</kbd> · <kbd>d</kbd> | kill · remove (compose: `down`); both ask first |
| <kbd>c</kbd> | prune what the sheet lists: names everything that goes before it asks, looks again just before it removes, asks separately before touching named volumes or all unused images, and takes a minimum age (`12h`, `7d`; anything else cancels) |
| <kbd>x</kbd> | clear container logs: the selected or marked containers, or all of them from the system sheet; shows each log's size first |
| <kbd>y</kbd> | copy a file or folder out of the container or into it, also a stopped one: shows the size and what it would replace first; a copy out stays inside the folder you name |
| <kbd>E</kbd> | limits: restart policy, memory and CPU limit, shown as now → new; a memory limit below what the container uses is refused |
| <kbd>Space</kbd> · <kbd>a</kbd> · <kbd>Esc</kbd> | mark a row · mark all / none · drop the marks; <kbd>d</kbd> <kbd>t</kbd> <kbd>R</kbd> <kbd>K</kbd> <kbd>x</kbd> then act on every marked row with one confirmation |
| <kbd>n</kbd> · <kbd>C</kbd> · <kbd>w</kbd> | containers: rename · make an image of it · shell as a user and in a folder you name |
| <kbd>m</kbd> | containers and networks: connect / disconnect · compose: start, restart, stop or scale one service · swarm: scale a service |
| <kbd>n</kbd> · <kbd>P</kbd> · <kbd>B</kbd> · <kbd>U</kbd> · <kbd>T</kbd> | images: give another name · push · save to a `.tar` · load one · scan for known weak spots |
| <kbd>f</kbd> · <kbd>B</kbd> · <kbd>U</kbd> | volumes: browse the files (read only) · back up to a `.tar.gz` · restore one |
| <kbd>f</kbd> · <kbd>e</kbd> · <kbd>U</kbd> | compose: show the files (secrets hidden) · edit one · put a backup back |
| <kbd>U</kbd> | swarm: roll a service back |
| <kbd>W</kbd> | watch what the engine reports: starts, exits, out of memory, unhealthy |
| <kbd>H</kbd> | image layer history |
| <kbd>S</kbd> · <kbd>X</kbd> | live `docker stats` · switch docker context |
| <kbd>1</kbd>–<kbd>7</kbd> | jump to a sheet |

Quick changes (start, stop, restart, pause) run in
the background with a spinner and report back in the footer. Anything
interactive or destructive leaves the full-screen view, prints what it runs,
and returns on <kbd>Enter</kbd>. Log cleanup runs a short-lived helper
container that mounts Docker's container directory (the only way to reach the
files on Docker Desktop); it empties the live log and deletes rotated ones,
and the containers keep running and logging. On Windows, a docker command can take a
second or more to start from Git Bash, so a full refresh takes a few seconds
there; the screen stays usable meanwhile.

The HEALTH column appears when a container has a health check: healthy, unhealthy or
starting (<kbd>=</kbd> sorts by it). The details show what the last probe of the selected
container printed. Before a run or a compose `up` the tool looks whether the published ports are
taken, by another container or by a program on this machine, and asks when one is. With an
engine on another machine it can only see that engine's containers, and says so.

What a prune lists is worked out by the engine's own rules. Two things are an upper limit
and marked as such: the build cache, where the engine keeps what another entry still needs,
and entries shared with images. Docker cannot remove a limit from a container again; that
needs a new container. On Windows, folders with links in them may fail to copy out, because
creating links needs a privilege there.

Before a compose command runs, the tool shows the files it uses, because where they are is
read from the containers' labels. Values that may be secret are shown as `***`. An edit
is checked by compose, the old file is kept in `tools/docker/backups/`, and you are asked before
it is applied. Those copies can hold passwords: keep the folder private.

Volumes are read through a small helper container (`alpine`, pinned to one build, fetched once)
that sees only that volume. A backup is read back before it gets its name. A restore goes into a
new volume unless you name an existing one; that one has to be unused and its name typed, and
everything in it is replaced. A volume that is being written to, a database above all, can come out
broken: stop the container, or dump it with the `db` or `backup` tool. Extended attributes and ACLs
are not kept.

The system sheet shows which registries this account is logged in to and logs in or out; passwords are
typed hidden and never shown. An image scan needs `trivy` or `grype`; they download a database of some
hundred MB first. The details of a container count its exits and out-of-memory kills as far back as the
engine remembers (its newest 256 events).

`docker --check` also warns about a compose project that is partly down and names the services
(`docker --check "project shop"` for one). Finished one-shot jobs do not count. A stopped service without
a restart policy, a published port or another service that needs it healthy looks like a finished job
when it ended without an error, and is not reported.

## `nginx`: manage sites, config, logs and the service

```sh
toolbox nginx               # open the Nginx manager
toolbox nginx --list        # plain tables: sites, config files, logs (exit 1 if nginx is not found)
toolbox nginx --help        # usage and key map
toolbox nginx reload        # an action from a script (guide.md "Actions from scripts")
toolbox nginx ask shop      # does the site answer on this machine? status, certificate, redirects
toolbox nginx lint          # what nginx -t does not say
toolbox nginx traffic shop 7d                 # requests, errors, slowest paths
toolbox nginx maintenance shop on 192.0.2.7   # closed (503) for all others; off opens it
toolbox nginx set shop gzip on                # headers, hsts, gzip, rate, body, allow, deny, cache, login
toolbox nginx set shop deny 192.0.2.0/24      # refused (403), everyone else gets in; off takes it out
toolbox nginx mark app 10.0.0.5:3000 down     # no new requests for one server
```

It also runs on its own: `tools/nginx/run.sh`. Finds nginx on `PATH` or in
`/usr/sbin` (set `NGINX_BIN` / `NGINX_CONF` to point elsewhere) and works with
the Debian `sites-available` / `sites-enabled` layout, `conf.d`, Alpine's
`http.d` and Homebrew's `servers`. System installs need `sudo`; it is used
only for the step that needs it, and every such command is printed first.

Five sheets: **sites** (enabled or disabled, server names, ports, TLS, proxy
target or web root, log files), **config** (`nginx.conf`, includes, snippets,
modules), **logs** (size of every access and error log, and the requests of the last 24
hours), **server** (service state, reload, config test, `nginx -T`, `nginx -V`, lint, live
status, caches) and **upstreams** (every server behind nginx, and whether it answers). A site's details
show how long its certificate is still valid, what the lint found in its file, and the last change.

| Key                             | Action                                                                                                                                                                            |
| ------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd> | main action, shown in the footer: edit a site or config file · open a log · run a server row                                                                                      |
| <kbd>t</kbd>                    | enable / disable a site (symlink in `sites-enabled`, or rename to `*.disabled`) · start / stop the service · take a server of an upstream out, or back in |
| <kbd>e</kbd> · <kbd>v</kbd>     | edit in `$VISUAL` / `$EDITOR` (`sudo -e` for system files) · view in a pager                                                                                                      |
| <kbd>i</kbd>                    | new site from a template (below), with the option to edit it before it is tested; never overwrites a file |
| <kbd>I</kbd>                    | import a config file you already have (any path): copy it in, or link to it so your file stays the one you edit; enable now or later                                              |
| <kbd>C</kbd> · <kbd>n</kbd>     | copy a site under a new name (written disabled, opens the editor) · rename a site (its `sites-enabled` link follows)                                                              |
| <kbd>d</kbd>                    | remove a site (asks first; for a linked file only the link goes)                                                                                                                  |
| <kbd>L</kbd> · <kbd>x</kbd>     | a site's or a log's whole file, opened at its newest line, scroll back to the start, <kbd>f</kbd> follows live · empty a log in place (asks first)                                |
| <kbd>A</kbd>                    | HTTPS for a site, with a certificate the `ssl` tool manages                                                                                                                       |
| <kbd>P</kbd>                    | ask the site, on this machine and without DNS: status, time, certificate, redirects                                                                                               |
| <kbd>D</kbd> · <kbd>U</kbd>     | what the last change did, and the history · put a backup back (shown first, then tested)                                                                                          |
| <kbd>R</kbd> · <kbd>T</kbd>     | test the config, then reload only if it passed · run the config test                                                                                                              |
| <kbd>S</kbd> · <kbd>M</kbd>     | settings of a site · maintenance on / off |
| <kbd>V</kbd> · <kbd>c</kbd>     | requests of a site or a log · empty a cache (asks with number and size) |
| <kbd>1</kbd>–<kbd>5</kbd>       | jump to a sheet                                                                                                                                                                   |

Every change (enable, disable, new, import, copy, rename, edit, remove, restore, HTTPS,
settings, maintenance, a server marked down)
first copies the file to `tools/nginx/backups/`, then runs `nginx -t` and offers a reload
only when the test passes. When it fails, everything is put back as it was, and an edit can
be corrected. The same happens when nginx refuses the config at the reload, for example
because another program holds the port. A test that failed before the change is said as such.
The copies can hold passwords from your config: they are readable by their owner only, and
secrets are shown as `***` in every difference. When the tool runs as root, it does not
write into folders that other users can change.

**HTTPS for a site.** `A` lists the certificates of the `ssl` tool that fit: valid, for every
name of the site, with the right key. It adds the HTTPS lines at the top of the `server`
block and, if you want, sends HTTP to HTTPS; `/.well-known/acme-challenge/` stays on HTTP, so
renewing goes on working. You see the lines before they are written. It refuses, with the
reason, what it cannot edit safely: more than one `server` block in the file, parts in an
include, HTTPS that is there already, or an address that other sites use differently.

**Settings** (`S`) switches on, for one site: security headers and HSTS, compression (Brotli
too when nginx has the module), a limit of requests per second and address, the largest upload,
how long browsers keep static files, a list of addresses that may come in, a list of
addresses that are refused (an address in both lists is refused), and a login with
name and password. All of it is one marked block; switch it off and the file is as it was. The
password is typed hidden and only its hash is stored. Renewing a certificate over HTTP goes on
behind a login or an address list. Where nginx would not do what you expect, for example in a
location with headers of its own, the tool names the place before it writes.

**Maintenance** (`M`) answers visitors with a short page, code 503 and the time to come back,
so search engines keep the site. Addresses you name see the site as usual. `M` opens it again.

**Upstreams** lists every server behind nginx and connects to each one. `t` marks one `down`
before you work on it; when no other server answers, you type the upstream's name.
`--check` warns when a server does not answer and is critical when none of an upstream does.

**Requests** (`V`, and the details of a log): per hour by status, addresses and paths with
errors, slowest paths (when the log has times), busiest paths, addresses and programs. Rotated
copies are read too, at most 20 MB per log (`NGX_SCAN_MB`).

**Live status** (server sheet) shows connections and requests per second. It needs nginx's
status page; `Enter` adds one that only this machine can reach.

**Templates** (`i`): static files, reverse proxy, redirect, PHP through PHP-FPM, a single-page app,
several servers in turn, WebSocket only, and a TCP proxy for anything that is not HTTP (a
database, for example; needs nginx's stream module).

**Lint** (`Enter` on its row of the server sheet) finds server names that are served twice,
blocks that never get a request, a missing `default_server`, old TLS versions, `server_tokens`,
and `root` inside a `location` where `alias` was meant. `--check` reports only what breaks a
site: a certificate that is missing, expired or ends within 21 days (critical from 7), and names
or blocks that get no request.

**Bringing your own config.** `I` on the sites sheet asks for the path of a
file you already have (a project's `nginx/site.conf`, say), a site name, and
whether to **copy** it (nginx gets its own copy) or **link** to it (nginx
reads your file in place, so your edits go live on the next reload; Windows
always copies). It refuses a whole `nginx.conf` (one with `http {}` or
`events {}`, which would break nginx inside the sites folder) and asks before
importing a file with no `server {}` block. If the config test fails after
the import, it is undone, and you can import the file switched off instead. A link whose
file was later deleted shows as **broken** (coral); `Enter` or `d` removes it.
Links someone made by hand in `sites-enabled` show up as **linked**.

## `ssl`: certificates: Let's Encrypt, requests for other CAs, formats, your own CA

```sh
toolbox ssl                 # open the SSL manager
toolbox ssl --list          # plain tables: certificates, DNS API keys, renewal jobs
toolbox ssl --help          # usage and key map
toolbox ssl renew example.com # an action from a script (guide.md "Actions from scripts")
toolbox ssl inspect /etc/ssl/site.crt   # chain, names, key, expiry of any certificate file
toolbox ssl inspect example.com:443     # the same for a server, with protocols and stapling
toolbox ssl fix-chain /etc/ssl/site.crt # the chain in the right order, as a new file
toolbox ssl csr "shop.example.com www.shop.example.com"   # a key and a request (CSR)
toolbox ssl install signed.crt shop.example.com.key chain.crt # the answer of the CA, checked
toolbox ssl convert shop.example.com.crt shop.pfx             # PEM, DER, PFX, P7B
```

It also runs on its own: `tools/ssl/run.sh`. It requests and renews
**Let's Encrypt** certificates through either of two engines:

- **certbot** (Linux, macOS; runs through `sudo` when you are not root), and
- **acme.sh** (a shell script, no Python, runs as you; about 150 DNS
  providers built in, GoDaddy included). Here you can choose **ZeroSSL**
  instead; it wants an e-mail address once. Buypass is not offered: it stopped
  issuing TLS certificates on 31 October 2025.

`openssl` reads the certificates, `curl` to install acme.sh and
to test an API key.

Five sheets: **certs** (every Let's Encrypt certificate from both engines:
days left, names, method, how it renews, where it is installed), **dns** (API
keys per DNS provider: GoDaddy, Cloudflare, DigitalOcean, Route 53,
Namecheap, Linode, OVH, Porkbun, NameSilo, Vultr, DuckDNS), **setup**
(install certbot or acme.sh, turn their renewal job on), **inventory**
(every other certificate on the machine, and open requests) and **ca** (your
own certificate authority). Expiry shows as
green, amber within 30 days, coral once expired.

| Key                             | Action                                                                                                                                                           |
| ------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd> | certs: details · dns: set the provider's API key · setup: run that step                                                                                          |
| <kbd>i</kbd>                    | request a new certificate (single names, several names, wildcards)                                                                                               |
| <kbd>R</kbd>                    | renew now (optionally forced); a manual-DNS certificate walks through its TXT records again                                                                      |
| <kbd>E</kbd>                    | change a certificate's domains (requested again with the same engine and key)                                                                                    |
| <kbd>I</kbd>                    | install: acme.sh copies key + full chain into a folder and runs a reload command after every renewal; certbot gets a deploy hook (e.g. `systemctl reload nginx`) |
| <kbd>I</kbd> (inventory)        | install the certificate a commercial CA sent: checked against the key, chain put in order, the old file copied first                                             |
| <kbd>C</kbd>                    | new key and certificate request (CSR) for a commercial CA, from any sheet                                                                                        |
| <kbd>F</kbd>                    | another format: PFX (also for old systems), PEM, DER                                                                                                             |
| ca: <kbd>i</kbd>                | new CA, or a server or client certificate from it                                                                                                                |
| ca: <kbd>X</kbd> · <kbd>R</kbd> | revoke a certificate · write the revocation list (CRL) again                                                                                                     |
| <kbd>A</kbd>                    | certbot auto-renew on/off (its `autorenew` switch; offers to enable a disabled timer)                                                                            |
| <kbd>T</kbd>                    | certs: `certbot renew --dry-run` · dns: test the API key (all but OVH, NameSilo, DuckDNS)                                                                               |
| <kbd>X</kbd>                    | revoke: shows names, serial, expiry and which configurations use it, then wants the name typed; optionally deletes it                                            |
| <kbd>L</kbd>                    | renewal history: when it was renewed, why a renewal failed, when the next one is due                                                                             |
| <kbd>v</kbd> · <kbd>V</kbd>     | inspect the selected certificate · any file or `host:port`                                                                                                       |
| <kbd>d</kbd>                    | delete a certificate (the name typed) · forget a saved API key · inventory: stop searching a folder (<kbd>i</kbd> adds one)                                       |
| <kbd>1</kbd>–<kbd>5</kbd>       | jump to a sheet                                                                                                                                                  |

**Inventory.** Lists the certificates certbot and acme.sh do not hold: what
the configuration of nginx, Apache, HAProxy, Caddy and Traefik names, and the
files in `/etc/ssl`, `/etc/pki/tls`, those servers' folders and folders you
add. It shows days left, whether the key belongs to the certificate and who
uses it, and says what it could not read. "In no config" means that none of
those five names the file; another program may still use it. Keys are compared
through their public half and never shown; an encrypted key is "not compared".

**A certificate from a commercial CA.** <kbd>C</kbd> asks for the names and
makes a key (only its owner can read it) and the request, and shows the text to
paste into the form of the CA. The request stands on **inventory** until it is
answered. <kbd>I</kbd> there takes the file the CA sent (PEM, DER or P7B) and
its chain: it goes in only when it belongs to the key. The tool names the two
files for your server; reloading it is up to you.

**Other formats.** <kbd>F</kbd> makes a PFX (`.pfx`, `.p12`) for Windows and
Java, takes one apart into certificate and key, and turns PEM into DER and back.
A PFX of today's form is not read by old Windows (before 10 1709 / Server 2019)
and old Java (before 8u301); they say that the password is wrong. Choose "for
old systems" there, with a long password, because that form is weaker.

**Your own CA.** For names no public CA signs (`nas.internal`, `10.0.0.5`) and
for client certificates (mTLS). **Whoever has the key of a CA can impersonate any
site on machines that trust it.** So the key gets a passphrase, and "only for"
limits the CA to your names and networks. The tool never makes a machine trust
it: import `ca.crt` there yourself. A revocation counts only on servers that
have the list: copy `crl.pem` to them, and again before its date (shown, and
watched by `--check`), because after it they refuse every client. Everything is
in `tools/ssl/certs/ca/`. Keep a copy of it in a safe place; deleting the
toolbox folder deletes it too.

**Inspect.** Order of the chain, names, issuer, key, signature, expiry, and
for a server the trust of this machine, the name, OCSP stapling and TLS 1.0 to
1.3. "Cannot be tested here" means that this machine's openssl does not speak
that version. Only files and servers you name are read. When the chain is out of order
the tool offers to write a new file in the right order; a missing intermediate
is named, never downloaded.

**Renewal history.** Read from certbot's own log (root) and acme.sh's, which
keeps one only after `acme.sh --cron --log` or `LOG_FILE` in `account.conf`.
The next date of certbot is an estimate: the CA may ask for an earlier one.

**What a request asks.** Domains, engine, method, key type (`ec` or `rsa`)
and "staging first? [y/N]" — Enter means a real, trusted (production)
certificate. Then "more options? [y/N]": Enter skips it; `y` asks for the
account e-mail, the key size (RSA 2048/3072/4096) or curve (256/384; acme.sh: 384 by default), a
certificate name (certbot), how long to wait for DNS (API method), a DNS
alias domain (acme.sh) and a preferred chain. There is no company or
organization field: Let's Encrypt certifies domain names only and leaves
every other subject field out.

**Wildcards, automatic (API key).** Let's Encrypt proves a wildcard
(`*.example.com`) only through a DNS TXT record. Put the provider's key on
the **dns** sheet once (for GoDaddy: a _Production_ key and secret from
developer.godaddy.com/keys; <kbd>T</kbd> tests it), then <kbd>i</kbd> →
`example.com *.example.com` → method `api` → provider `godaddy`. acme.sh
(`--dns dns_gd`) or certbot (the `certbot-dns-godaddy` plugin) adds the TXT
record itself, and every renewal does the same without you. Keys are kept
where the engines read them: acme.sh's `~/.acme.sh/account.conf` and
certbot's `/etc/letsencrypt/godaddy.ini` (both mode 0600). They are typed
without echo, never shown again, and passed to acme.sh as environment
variables, never on the command line.

> GoDaddy only lets some accounts use its DNS API (it has asked for 10 or
> more domains or a paid plan). If <kbd>T</kbd> answers "403 — refuses DNS API
> access", use the manual method, or move the domain's DNS to a provider with
> an open API (Cloudflare is free) while the domain stays at GoDaddy.

**Wildcards, manual (TXT by hand).** Method `manual`: the tool shows the TXT
records to add (`_acme-challenge.example.com`, sometimes two values for the
same name — add both), can check that they are visible (<kbd>c</kbd>), and
then asks Let's Encrypt to verify. A manual certificate cannot renew on its
own: <kbd>R</kbd> repeats the steps about every 60 days.

HTTP methods (`nginx`, `webroot`, `standalone`) work for names that point at
this machine.

Earlier versions also made self-signed certificates and watched HTTPS
hosts. That is gone; their files in `tools/ssl/certs/` are left untouched, and if
the old daily self-signed renewal job is still installed the **setup** sheet
offers to remove it.

## `ssh`: hosts, keys, agent, known hosts and tunnels

```sh
toolbox ssh                 # open the SSH manager
toolbox ssh --list          # plain tables: hosts, keys, agent, known hosts, tunnels
toolbox ssh --help          # usage and key map
toolbox ssh --check         # exit 1/2 on risky settings, expiring certificates, changed host keys
toolbox ssh test web        # an action from a script (guide.md "Actions from scripts")
toolbox ssh run tag:web 'uptime' --yes     # one command on many hosts at once
toolbox ssh facts all                      # system, uptime, load and disk of every host
toolbox ssh tag web,db prod                # tags: +x adds, -x removes, "" clears
toolbox ssh send web ./site /var/www       # fetch web /etc/hosts ./here copies back
toolbox ssh boot-on my-tunnel --yes        # boot-off takes it away again
```

It also runs on its own: `tools/ssh/run.sh`. Needs the OpenSSH client (`ssh`,
`ssh-keygen`, `ssh-add`; Git for Windows ships them); `rsync` and `autossh` are
used when they are there. Everything it changes
lives in `~/.ssh` (`SSH_TOOL_DIR` points it at another folder).

Five sheets: **hosts** (every `Host` block in `~/.ssh/config` and the files it
`Include`s: address, key, ProxyJump chain, forwards, other options, and the
result of the last login test, tags and facts), **keys** (key pairs and
certificates with type, size, age, fingerprint, passphrase yes/no, permissions, which hosts use them and whether
the agent holds them; weak RSA, DSA, loose permissions and missing `.pub`
files are flagged), **agent** (what `ssh-agent` holds), **known** (each
`known_hosts` line; duplicates and hosts whose key changed are flagged) and
**tunnels** (local `-L`, remote `-R` and SOCKS `-D` forwards that keep running
after you leave the tool, or start by themselves).

| Key                                        | Action                                                                                                                                                                                                                                             |
| ------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd>            | connect to the host · show a key (fingerprints, random art) · add/remove a key in the agent · start/stop a tunnel                                                                                                                                  |
| <kbd>i</kbd>                               | new host (address, user, port, key picker, ProxyJump, agent forwarding, keep-alive, any extra option) · generate a key (ed25519, ed25519-sk hardware key, ecdsa, rsa 4096) · add a host key (`ssh-keyscan`, fingerprints shown first) · new tunnel |
| <kbd>e</kbd> · <kbd>C</kbd> · <kbd>n</kbd> | edit a host block in your editor · duplicate it · rename it (ProxyJump lines that hop through it follow); on keys: change the comment · rename (IdentityFile lines follow)                                                                         |
| <kbd>T</kbd> · <kbd>R</kbd>                | test the login of one host (or a tunnel's port) · test every host at once, in parallel; on keys <kbd>R</kbd> replaces the key on every host                                                                                                        |
| <kbd>Space</kbd> · <kbd>a</kbd>            | mark hosts · mark every host shown (none when all are marked). `T`, `X`, `F` and `t` then work on the marked ones                                                                                                                                  |
| <kbd>X</kbd>                               | run one command on the marked hosts at once: shown and asked once, a time limit per host, exit codes in a table, then the output per host                                                                                                          |
| <kbd>F</kbd> · <kbd>t</kbd>                | ask a host for its system, kernel, uptime, load, memory and disk (kept with the time) · set tags; `/` finds `tag:web`                                                                                                                              |
| <kbd>f</kbd>                               | copy a file or folder to or from the host, with progress (`rsync`, else `scp`); replacing something asks for its name                                                                                                                              |
| <kbd>V</kbd>                               | audit: risky settings, keys used by many hosts, certificates that ended                                                                                                                                                                  |
| <kbd>S</kbd>                               | on keys: sign a user or host key with a CA key (names, validity, identity)                                                                                                                                                                         |
| <kbd>A</kbd> (tunnels)                     | start a saved tunnel by itself at login or boot, or stop doing so                                                                                                                                                                                  |
| <kbd>K</kbd>                               | copy a public key to the host's `authorized_keys` (`ssh-copy-id`, or a portable fallback)                                                                                                                                                          |
| <kbd>P</kbd> · <kbd>x</kbd>                | change or remove a key's passphrase · fix permissions (`700`/`600`/`644`; on Windows also NTFS rights with `icacls`)                                                                                                                               |
| <kbd>a</kbd> · <kbd>c</kbd> · <kbd>A</kbd> | start an agent / add every key (optional lifetime) · clear the agent · agent autostart in your shell profile, or `AddKeysToAgent yes`                                                                                                              |
| <kbd>H</kbd>                               | hash `known_hosts`                                                                                                                                                                                                                                 |
| <kbd>v</kbd> · <kbd>y</kbd>                | view (a host's effective settings from `ssh -G`) · copy the `ssh <alias>` command or a public key to the clipboard                                                                                                                                 |
| <kbd>d</kbd>                               | remove a host block (and optionally its host key) · move a key pair to `~/.ssh/.trash-<time>/` · remove a known host line · stop and forget a tunnel (all ask first)                                                                               |
| <kbd>1</kbd>–<kbd>5</kbd>                  | jump to a sheet                                                                                                                                                                                                                                    |

**Config edits are safe.** Only the lines of the block you change are
rewritten: comments, other hosts, odd spacing and Windows line endings stay
as they were. The result is checked with `ssh -G` before it replaces the
file, and the old file is kept as `~/.ssh/<file>.bak-<time>` (the newest 10). New
hosts go above any `Host *` block, because ssh uses the first value it finds.

**Tunnels** run as `ssh -f -N` with a control socket, so they survive the
tool and Enter stops them cleanly; saved ones (in `tools/ssh/tunnels.conf`,
git-ignored) can be restarted later. `LocalForward`/`DynamicForward` lines
in the config show up as tunnels too. With `A` a saved tunnel starts by itself
and comes back when it ends: a systemd user service (Linux), a launchd agent
(macOS) or a scheduled task (Windows), shown before it is installed. It needs a
key without a passphrase. On Linux it runs from boot on only if systemd keeps
your services without a login (`loginctl enable-linger`, offered).

**Tags** are a comment above the host: `# tags: web prod`. The tags the `fleet`
tool keeps in `hosts.conf` are shown and found here too, but changed there.
`fleet` and `toolbox @tag:NAME` read the comment too; where `hosts.conf` lists the
machine, its tags count.

**Replacing a key** (`R` on a key) never locks you out of a host: the new key is
added next to the old one, a login with only the new key is tried, and only
then, after you agree, the old line is removed, over that same login. A host
that does not answer, or whose `authorized_keys` is unusual, keeps its old line
and is named. The old key stays here as `NAME.old-<time>`; `R` on it goes on
later. Machines and Git hosts that are not in your config are not known to it.

**Runs on hosts** never use agent forwarding, never ask for a password and never
accept a host key that is new or changed.

**Login tests never prompt or change anything:** they use `BatchMode`,
strict host key checking and a time limit, and report "logs in", "key not
accepted", "host key unknown", "host key changed" or "down".

## `services`: start, stop, enable and inspect system services

```sh
toolbox services            # open the Services manager
toolbox services --list     # plain tables: services, failed, timers, sockets, boot time
toolbox services --help     # usage and key map
toolbox services --check    # failed, crash-looping and missing services, for cron and CI
toolbox services restart nginx # an action from a script (guide.md "Actions from scripts")
```

It also runs on its own: `tools/services/run.sh`. It uses the service
manager the host actually has: **systemd** (system and `--user` services),
**OpenRC** (Alpine, Gentoo), **launchd** (macOS), **Windows services**
(`sc.exe`) or **SysV init** (`/etc/init.d` on Debian and Red Hat). System
services need `sudo`, used only for the step that needs it; on Windows,
changes need Git Bash started as administrator (it says so instead of
failing halfway). SysV has no supervisor, so a service made there runs in
the background and is stopped by pid.

Five sheets: **services** (failed first, then running; state, start at
boot, PID, memory, CPU time, restarts, restart policy, unit file and
drop-ins), **failed** (failed and crash-looping services with their last log
lines, and services you marked as "must run" that do not), **timers** (systemd timers and launchd interval jobs: next and last
run, schedule, what they start), **boot** (the slowest units from
`systemd-analyze blame`) and **sockets** (systemd socket and path units: what
they wait for and which service they start). On macOS the user services include
the Homebrew formulas that have a service; starting and stopping them goes
through `brew services`.

| Key                             | Action                                                                                                                                                                                                                                                                |
| ------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd> | status plus an actions menu (start, stop, restart, reload, boot on/off, logs, view) · on a timer: run it now · on the boot sheet: the unit's critical chain                                                                                                           |
| <kbd>t</kbd> · <kbd>R</kbd>     | start / stop · restart (in the background when no password is needed)                                                                                                                                                                                                 |
| <kbd>A</kbd>                    | start at boot on / off (Windows: pick automatic, delayed, manual or disabled)                                                                                                                                                                                         |
| <kbd>L</kbd>                    | the whole log (journal or the service's log file), opened at its newest line, scroll back to the start, <kbd>f</kbd> follows live; `log stream` on macOS, the event log on Windows                                                                                    |
| <kbd>v</kbd> · <kbd>D</kbd>     | view the unit file and its drop-ins · dependencies, both ways                                                                                                                                                                                                         |
| <kbd>e</kbd> · <kbd>E</kbd>     | edit an override that survives package updates (`systemctl edit`, `/etc/conf.d/<name>`, your own plist, the SysV init script) · edit the full unit (asks first); on Windows edit the SCM record (display name, binary path, dependencies, description)                |
| <kbd>M</kbd> · <kbd>c</kbd>     | mask / unmask (asks first; systemd only) · clear a failed state (`reset-failed`, OpenRC `zap`)                                                                                                                                                                        |
| <kbd>T</kbd>                    | verify the unit file (`systemd-analyze verify`, `sh -n`, `plutil -lint`, the Windows SCM record and its binary)                                                                                                                                                       |
| <kbd>i</kbd> · <kbd>d</kbd>     | new service from a template (command, user, working folder, restart policy, type, environment, wait for the network) · remove a service you created (never one a package installed; on Windows `sc delete` after saving the SCM record, and the binary stays on disk) |
| <kbd>m</kbd> | limits for memory, CPU, tasks and open files, with the current use beside them (systemd); they go into a file of their own, and empty fields remove it again |
| <kbd>V</kbd> | environment: what the running process got, the unit and its environment files, with secrets as `***`; a file can be edited (copy kept, same mode) (systemd) |
| <kbd>H</kbd> | why it stopped or restarted: exit code, signal, out of memory, watchdog, or asked for, newest first (systemd; on Windows the event log) |
| <kbd>f</kbd> | the log of one system start, since a time, or from a priority up (systemd) |
| <kbd>X</kbd> | hardening: the exposure score and the largest findings of `systemd-analyze security`, and a set of settings that a normal service does not notice. The service is restarted to test them; when it does not stay up they are taken back (systemd) |
| <kbd>W</kbd> | mark as "must run": `--check` is critical when it does not, for system and user services alike (saved in `tools/services/watch.conf`). It says `unknown` when the user's service manager cannot be reached |
| <kbd>F</kbd> | Windows: what happens after the first, second and later failures, the wait, and when counting starts again |
| <kbd>S</kbd>                    | switch between system and user services (systemd, launchd)                                                                                                                                                                                                            |

**Safety.** Stopping, restarting, masking or disabling a core service (dbus,
journald, logind, networking, sshd, …; on Windows RPC, the event log, the
firewall, DHCP, DNS, remote desktop, …) asks first. Restarting `sshd` runs
`sshd -t` first when sshd is found and is refused when the config test fails;
stopping or masking it asks you to type its name. Template units (`name@.service`)
appear once, with their running instances; Enter starts a new one.

## `ports`: what is listening, who owns it, and live connections

```sh
toolbox ports               # open the Ports manager
toolbox ports --list        # plain tables: listeners, connections, watched ports, baseline
toolbox ports --check       # watched ports and the baseline, exit 0-3 for monitoring
toolbox ports baseline      # save what listens now as the normal state
toolbox ports schedule 5 ops    # check every 5 minutes, tell the channel "ops"
toolbox ports --help        # usage and key map
```

It also runs on its own: `tools/ports/run.sh`. One call per refresh reads
the whole socket table: `ss` on Linux (`netstat` on busybox and older
systems), `lsof` on macOS, and `netstat -ano` plus `tasklist` on Windows
(which also names the Windows services inside each `svchost`). Without root,
Linux and macOS only show the owners of your own sockets; `S` rescans
through `sudo`. The parser lives in `lib/ports.sh`, so the tool needs the
toolbox folder (a lone copy of `tools/ports` says so and exits).

Four sheets: **listening** (one row per port and owner: bound addresses,
IPv4/IPv6, process, pid, user, uptime, command line, systemd unit, Docker
container that published the port, Windows services, clients connected now),
**connections** (grouped by process and remote address: established,
close-wait and other states, remote and local ports), **check** (ports
you watch: a local port is listening or free; a remote `host:port` is
probed only when you ask or on a schedule; with a history of its last runs) and
**baseline** (what should be listening, and what differs from it). The list refreshes itself every 5 seconds on
the first two sheets (`A` changes it).

| Key                                        | Action                                                                                                                                                                                                       |
| ------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| <kbd>Enter</kbd> · <kbd>o</kbd>            | listening: what it is plus an actions menu · connections: details with reverse DNS · check: probe it now                                                                                                     |
| <kbd>K</kbd>                               | kill the owner: TERM first, KILL only if it is still running after 3 s and you say so (Windows: `taskkill`, then `/F`)                                                                                       |
| <kbd>t</kbd>                               | stop the owner the proper way: `docker stop` for a published container port, `systemctl stop` for a unit, `brew services stop`, or `sc stop` for a Windows service (pick one when a `svchost` hosts several) |
| <kbd>v</kbd>                               | the full process view: command line, status, open network files (`lsof -p`) or `tasklist /V`                                                                                                                 |
| <kbd>i</kbd> · <kbd>d</kbd>                | watch a port or `host:port` (saved in `tools/ports/watch.conf`) · stop watching it                                                                                                                           |
| <kbd>R</kbd>                               | probe every watched port in parallel (3 s timeout each)                                                                                                                                                      |
| <kbd>B</kbd> · <kbd>Enter</kbd>            | save what listens now as the baseline · on a row of the baseline sheet: accept that one change                                                                                                               |
| <kbd>N</kbd>                               | check by itself every 1 to 60 minutes, also while the tool is closed, and tell a notify channel (`toolbox notify`)                                                                                            |
| <kbd>w</kbd> · <kbd>x</kbd>                | connections: one row per remote address, busiest first · deny that address: opens the firewall tool with the rule filled in                                                                                   |
| <kbd>M</kbd>                               | traffic: bytes in and out per second for each port and connection (Linux TCP; macOS per process)                                                                                                              |
| <kbd>C</kbd>                               | capture the packets of a port with tcpdump, with limits on time, packets and size, into a file only you can read                                                                                              |
| <kbd>f</kbd>                               | find the next free ports from a number, and offer to watch the first                                                                                                                                         |
| <kbd>p</kbd> · <kbd>S</kbd> · <kbd>A</kbd> | hide loopback-only rows · rescan as root (every owner) · auto-refresh off / 2 / 5 / 10 s                                                                                                                     |

**Exposure.** A listener on every interface that is usually local-only
(databases, Redis, Elasticsearch, RDP, SMB, …) is amber `exposed`; the
Docker API on 2375, telnet and memcached are coral. **Safety.** pid 0/1/4
and the toolbox itself are never killed; system processes (sshd, systemd,
dockerd, svchost, lsass, …) and the SSH server carrying your session need
their pid typed back.

**Baseline.** <kbd>B</kbd> remembers every listener: protocol, port, program
and how widely it can be reached. From then on the tool and `--check` report
what is new, what is reachable more widely than before, what belongs to
another program and what is gone. A new port is a warning; one that should
never be public and is reachable from outside is critical. Ports that the
system hands out at random are compared by program. Without a baseline nothing
is compared. Save it with the rights you check with: as a normal user Linux
and macOS hide some owners.

**Told once.** With a channel, the scheduled check sends one message when
something changes and one when it is back to normal, not one per run. A
message that could not be sent is tried again. The detail pane of a watched
port shows its last runs and when it was down.

**Deny an address.** `ports` writes no firewall rule itself: <kbd>x</kbd> hands
the address to the `firewall` tool, which shows the rule and asks. The address
of your own SSH session and those of this machine are never offered.
Connections that are already open may go on until they are closed.

## `hosts`: the hosts file, entries, groups, profiles and the DNS cache

```sh
toolbox hosts               # open the Hosts manager
toolbox hosts --list        # plain tables: entries, groups and runs, problems
toolbox hosts --help        # usage and key map
toolbox hosts --check       # problems in the file and refused lists, exit 0-3
toolbox hosts --check entries   # also ask DNS and every address
toolbox hosts refresh ads   # download a group's block list again
toolbox hosts sync team web1,tag:lab    # copy a group to other machines
toolbox hosts add 10.0.0.5 app.test # an action from a script (guide.md "Actions from scripts")
```

It also runs on its own: `tools/hosts/run.sh`. It manages `/etc/hosts`
(`C:\Windows\System32\drivers\etc\hosts` on Windows; `HOSTS_FILE` picks
another file) without ever reformatting it: comments, blank lines, odd
spacing, CRLF line endings and a byte-order mark all come back byte for byte,
and only the lines you change differ. Writing the system file needs `sudo`
on Linux and macOS (used only for the final copy, and shown first) and an
elevated Git Bash on Windows (the tool says so up front instead of failing).

Four sheets: **entries** (one row per host name: address, group, on/off,
duplicates and conflicts — the same name pointing at two addresses, where the
first line wins), **groups** (marked blocks you switch on and off at once),
**profiles** (saved copies of the whole file, such as `dev` and `staging`) and
**system** (the file, the DNS cache, the default `localhost` entries, and
every backup).

| Key                             | Action                                                                                                                                         |
| ------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd> | edit an entry · expand a folded group · show a group's entries · apply a profile · restore a backup                                            |
| <kbd>i</kbd>                    | add an entry (address defaults to `127.0.0.1`; warns when the name already points elsewhere and offers to switch the old line off) · new group |
| <kbd>e</kbd> · <kbd>E</kbd>     | edit the line (address, names, comment) · edit the whole file in your editor (checked before it is written)                                    |
| <kbd>t</kbd>                    | switch an entry or a whole group on / off (a disabled line starts with `#~`)                                                                   |
| <kbd>d</kbd>                    | remove a name, a line, a group (keep its entries or delete them), a profile or a backup (asks first)                                           |
| <kbd>m</kbd> · <kbd>x</kbd>     | move an entry into a group (a new name makes one; `-` takes it out) · split a line into one name per line                                      |
| <kbd>I</kbd>                    | import a hosts file or block list (file or https URL) into a group: replace, append or new, with a preview and a size guard                    |
| <kbd>T</kbd>                    | resolve the name now through the system resolver                                                                                               |
| <kbd>R</kbd> (entries)          | check every entry: does the address answer, and does DNS have the name somewhere else                                                            |
| <kbd>R</kbd> (groups)           | download the group's list again: shows what is new and gone, then asks                                                                          |
| <kbd>A</kbd>                    | refresh the lists by themselves, daily or weekly (Linux, macOS)                                                                                 |
| <kbd>C</kbd>                    | copy a group to other machines over SSH: a diff for each, then a question for each                                                              |
| <kbd>p</kbd> · <kbd>v</kbd>     | save the file as a profile · view the file, or the diff against a profile or backup                                                            |
| <kbd>n</kbd> · <kbd>f</kbd>     | rename a group · fold / unfold a big group                                                                                                     |
| <kbd>U</kbd>                    | restore the selected backup (shows the difference first)                                                                                       |
| <kbd>F</kbd>                    | flush the DNS cache (`ipconfig /flushdns`, `dscacheutil` + `mDNSResponder`, `resolvectl`, `nscd` or `dnsmasq`)                                 |

**Safety.** Every write backs the file up first (`tools/hosts/backups/`,
newest 10 kept) and is refused when the file changed since the tool read it.
Hosts files have no wildcards, so `*.example.com` is refused with that
explanation. **Big lists.** A group of more than 300 names, or a long run of
lines pointing at one address (a pasted block list), folds into one row so a
50,000-line file opens as fast as a short one; <kbd>Enter</kbd> expands it.

**Checking entries.** <kbd>R</kbd> tests up to 200 switched-on entries at once,
90 seconds at most. `no answer` means no ping and no answer on TCP 443, 22, 80 or
445; `DNS differs` means the line overrides DNS; `moved` means both, which is
usually a line that is out of date. Blocked names (`0.0.0.0`) are left out. DNS
is asked past the hosts file, with `dig` or `nslookup`; `HOSTS_DNS=ADDRESS`
picks the server.

**Lists that stay fresh.** <kbd>I</kbd> with an `https` address can keep that
address in the first line of the group. A refresh writes only blocking addresses
(`0.0.0.0`, `127.0.0.1`, `::`, `::1`) and never follows a list that sends a name
somewhere else. Names you switched off stay off, names you map yourself are left
out, and your own lines and notes in the group stay. A list that is suddenly less
than half or more than twice as long is not applied unless you say so.

**By itself.** Writing the system hosts file needs root, so <kbd>A</kbd> puts a
line in root's crontab and a copy of the refresh script in `/etc/cli-toolbox`,
which only root can change. Three backups and a log are kept there, and
`--check` warns when a list was refused or could not be downloaded. On Windows
this is not offered: an elevated task would run a script that your other programs
can change. Use <kbd>R</kbd> in an elevated Git Bash there.

**Other machines.** <kbd>C</kbd> needs an SSH login that asks for no password,
and root or `sudo` without a password on the other side. Each machine is read
first and only the group changes. Names that other lines there map elsewhere are
pointed out. The file is backed up as `/etc/hosts.toolbox-DATE` (three are kept),
a production machine needs its name typed, and one that fails does not stop the
others.

## `disk`: where the space went, and getting it back safely

```sh
toolbox disk                # open the Disk manager
toolbox disk --list         # plain tables: volumes and the size of every known cache
DISK_TMO=60 toolbox disk --list   # give each cache 60 s to be measured (default 20; 0 = no limit)
toolbox disk --check        # for cron: full volumes, deleted files still open, cleanup rules
toolbox disk clean app-logs --yes # run a cleanup rule (--dry-run only lists the files)
toolbox disk --help         # usage and key map
```

In `--list`, a cache that takes longer than `DISK_TMO` seconds to measure
shows `not measured` instead of a size. It also runs on its own: `tools/disk/run.sh` (`--list` works even from a copy
of the folder alone). Seven sheets: **volumes** (size, used, free, a usage
meter, filesystem type, mount options, inode use, your quota where quotas are on, and "full in N days"
while the `metrics` recorder runs), **explore**
(the folder you are in, biggest first; folders are measured in the
background a few at a time and fill in as they finish, and a folder you
already measured opens instantly; CHANGE says how much a folder grew since
the tool first measured it), **caches** (the caches of npm, Yarn,
pnpm, Bun, pip, uv, Poetry, Cargo, Go, Gradle, Maven, Composer, NuGet, Deno,
Playwright, Hugging Face, VS Code, Chrome, Edge, Firefox, Homebrew, Xcode,
Android, apt, dnf, apk, pacman, the systemd journal, Docker's build cache,
the trash and old temp files, whichever exist here), **large** (the biggest
files over a size you choose, or with `I` the folders with the most entries),
**dupes** (identical files: same size, then the same checksum; hard links are
not counted as waste), **held** (deleted files that a program still has open:
their space is free only after a restart of that program) and **rules** (old
files removed by rule, below).

| Key                                 | Action                                                                                                                                                                                                                                                |
| ----------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd>     | explore a volume · open a folder · view a file · clean a cache · list a duplicate group                                                                                                                                                               |
| <kbd>Backspace</kbd> · <kbd>J</kbd> | up one folder (the folder you came from stays selected) · jump to any path (`~`, relative, or a Windows `C:\` path)                                                                                                                                   |
| <kbd>d</kbd>                        | delete: the trash first (`gio`, `trash-put`, macOS `trash` / Finder, the Windows Recycle Bin), or permanently (more than 1 GB, or a folder not measured yet, needs `yes` typed); on DUPES, keep one copy and remove the others                        |
| <kbd>c</kbd>                        | clean a cache with its own tool (`npm cache clean --force`, `go clean -cache`, `brew cleanup`, `apt-get clean`, `docker builder prune`, `journalctl --vacuum-time`…), or by emptying its folder when that tool is missing; the freed size is reported |
| <kbd>x</kbd> · <kbd>X</kbd>         | exclude a folder from listings and searches (saved in `excludes.conf`) · show excluded rows again                                                                                                                                                     |
| <kbd>S</kbd> · <kbd>R</kbd>         | minimum size for LARGE / DUPES · measure or search again                                                                                                                                                                                              |
| <kbd>O</kbd> · <kbd>v</kbd>         | open the folder in Explorer / Finder / your file manager · view a file (its start, with control characters shown) or a folder listing                                                                                                                 |
| <kbd>f</kbd> | filter LARGE: size, older than N days (last change or last read), endings like `log,gz` |
| <kbd>I</kbd> | the folders with the most files in them, for a volume that runs out of inodes; again on LARGE: back to the files |
| <kbd>O</kbd> on other sheets | VOLUMES: open `storage`; HELD: open `services` or `proc` at the program that holds the file. <kbd>S</kbd> on HELD looks as root |
| <kbd>p</kbd>                        | show system filesystems too (tmpfs, snaps, macOS system volumes)                                                                                                                                                                                      |
| <kbd>B</kbd>                        | bookmark the folder you are in (`J` then lists bookmarks by number; saved in `bookmarks.conf`)                                                                                                                                                        |

**Files on EXPLORE.** `.` hides names that start with a dot; names with odd characters are listed, control characters drawn as
`?`. `Space` marks entries (`a` all, `Esc` none); the actions below take
the marks, or the selected entry when nothing is marked.

| Key                                        | Action                                                                                                                                                                                                                                                                                  |
| ------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>Backspace</kbd>    | open a folder, view a file, list an archive · up one folder                                                                                                                                                                                                                             |
| <kbd>i</kbd> · <kbd>n</kbd> · <kbd>e</kbd> | new folder, empty file or link · rename · edit in `$VISUAL` / `$EDITOR` (`sudo -e` when the file is not yours)                                                                                                                                                                                |
| <kbd>y</kbd> · <kbd>m</kbd> · <kbd>P</kbd> | copy · cut · paste here; a name that is already there asks: overwrite a file, merge a folder into the one there, keep both (`name (copy).ext`) or skip, a capital answer for all the rest; a folder is never pasted into itself. Copies and moves show their progress; Ctrl-C stops one |
| <kbd>C</kbd>                               | duplicate next to the original (`name (copy).ext`, `name (copy 2).ext`, …)                                                                                                                                                                                                              |
| <kbd>d</kbd>                               | delete: trash first, or permanently (a folder needs `yes` typed); each entry passes the same safety rules as EXPLORE                                                                                                                                                                    |
| <kbd>z</kbd> · <kbd>Z</kbd>                | pack into a `.tar.gz`, `.tgz`, `.tar` or `.zip` · unpack an archive (or a `.gz`) into a new folder next to it                                                                                                                                                                           |
| <kbd>A</kbd>                               | permissions (`chmod`: `644`, `u+x`, …; optionally inside folders too); not on Windows, where ACLs apply                                                                                                                                                                                 |
| <kbd>O</kbd> · <kbd>Y</kbd>                | open with its app (a folder: the file manager) · copy the path to the clipboard                                                                                                                                                                                                         |
| <kbd>W</kbd> | owner and group (`bob`, `bob:www`, `:www`; optionally inside folders too, after showing how many files that is); a link itself changes, never what it points to |
| <kbd>H</kbd> · <kbd>D</kbd> | SHA-256 of a file to the clipboard · compare two folders (mark two, or select one and type the other): names, sizes, and the contents if you want |

Every change runs on the plain terminal with the command shown, and uses
`sudo` only when the folder is not writable.

LARGE and DUPES search the folder that is open on EXPLORE (the header says
which). **Safety.** `d` never removes `/`, a drive or mount point, your home
folder or anything above it, your main folders (Documents, Downloads, …),
`~/.ssh`, system folders (`/usr`, `/etc`, `C:\Windows`, `Program Files`, …)
or this toolbox — move, rename and delete follow the same rules. A cache is only emptied when it is at least two levels
inside your home folder (never `~/.cache` itself) or a system cache under
`/var/cache`. Before a duplicate is removed it is compared byte by byte with
the copy you keep. Add your own caches in `tools/disk/caches.local.conf`, one
line each in the format documented above the table in `run.sh`.

**Cleanup rules.** A rule is a folder, a pattern (`*.log`), an age in days and two limits.
`i` makes one, `Enter` lists exactly which files would go and asks, `t` lets cron or the Task
Scheduler run it, `v` shows what it removed.

- A rule runs by itself only as you saw and confirmed it. After any edit you confirm it again.
- More files or bytes than the limit: nothing is removed and `--check` warns.
- Age counts from the last change, and from when the file arrived: a file unpacked today is new.
- Links are not followed, other volumes, `.ssh`, `.gnupg` and `.git` are skipped, and a file that
  changed since the list was made stays. The folders `d` refuses are refused here too, so `/var/log`
  stays with logrotate.
- Files are deleted for good, not moved to the trash. `tools/disk/state/removed.log` keeps the list.

## `cron`: scheduled jobs on every system

```sh
toolbox cron                # open the Cron manager
toolbox cron --list         # plain tables: your crontab, system jobs, timers, Task Scheduler
toolbox cron --help         # usage and key map
toolbox cron run nightly    # an action from a script (guide.md "Actions from scripts")
```

It also runs on its own: `tools/cron/run.sh` (`--list` works even from a copy
of the folder alone). Four sheets: **crontab** (your jobs, with the schedule
in words, the next three runs and what each line is waiting for: paused,
invalid, or a warning), **system** (`/etc/crontab`, `/etc/cron.d` and the
`cron.hourly/daily/weekly/monthly` scripts), **timers** (systemd timers,
system and user, including disabled ones; launchd agents on macOS; `at` and
anacron jobs) and
**windows** (Task Scheduler; your tasks, `p` adds the Windows system ones).
On Windows it opens on the Task Scheduler sheet.

| Key                             | Action                                                                                                                                                                                                                                                                                         |
| ------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>e</kbd> | edit a job (schedule presets or any expression, the next runs shown before saving) · edit a system file, a timer unit or a task's command and start time                                                                                                                                       |
| <kbd>i</kbd>                    | new job: every N minutes, hourly, daily, weekdays, weekly, monthly, at boot, or any cron expression; optional working folder and log file; a new `cron.d` file, systemd timer (OnCalendar checked by `systemd-analyze`; catch up, random delay, on failure), one-time `at` job or Task Scheduler task (a program, or a bash command through Git Bash) |
| <kbd>E</kbd>                    | edit the whole crontab in your editor; every line is checked before it is installed                                                                                                                                                                                                            |
| <kbd>t</kbd>                    | pause / resume a job (a `#~ ` marker, so it comes back exactly as it was) · a run-parts script's execute bit · a timer on/off · a task enabled/disabled                                                                                                                                        |
| <kbd>R</kbd>                    | run it now; crontab jobs can run with cron's own environment (`env -i`, the crontab's `PATH`/`SHELL`, `%` as stdin) to find "works in my shell, not in cron" problems                                                                                                                          |
| <kbd>d</kbd> · <kbd>C</kbd>     | remove (with the comment above it, if you like) · duplicate a job, paused by default                                                                                                                                                                                                           |
| <kbd>L</kbd> · <kbd>v</kbd>     | the job's log file, or cron's own log / the timer's journal: opened at its newest line, scroll back to the start, <kbd>f</kbd> follows live · view the line, the next 10 runs, its environment and checks                                                                                      |
| <kbd>N</kbd>                    | next-run calculator: type any cron expression and see it in words with its next 10 runs                                                                                                                                                                                                        |
| <kbd>H</kbd> | record every run of a job and guard it: one run at a time, a time limit, output kept in a file with a size cap, a ping address called after each success; or take all of it off again |
| <kbd>V</kbd> | add a setting line (`MAILTO`, `CRON_TZ`, `PATH`, `SHELL`, …); existing ones are rows: <kbd>e</kbd> edits, <kbd>d</kbd> removes |
| <kbd>W</kbd> | busy hours: jobs per weekday and hour for the next 7 days, and the minutes several jobs share |
| <kbd>m</kbd> | turn a crontab job into a systemd timer; the old line is paused once the timer is on and due at the same time |
| <kbd>S</kbd> | show and change another user's crontab, root first (needs root or sudo) |
| <kbd>U</kbd>                    | restore a crontab backup (shows the diff first)                                                                                                                                                                                                                                                |

**Checks on every job:** an unescaped `%` (cron cuts the command there), a
program that is not on cron's minimal `PATH`, a missing or non-executable
script, day-of-month and weekday both set (cron then runs on _either_),
`cron.d` files cron ignores (a dot in the name, no final newline), and
whether the cron daemon is running at all. **Safety:** every crontab and
system-file write is backed up first (newest 10 kept, in
`~/.local/state/cli-toolbox-cron`), and a write is refused if the crontab
changed since it was read. Package-owned timers and run-parts scripts are
switched off rather than deleted; Windows system tasks are never deleted
here. Windows asks for the account password when a task is changed;
"Interactive only" tasks are changed without one.

**Recorded jobs** show their last run, result and duration in the list, and a
strip of the last runs in the detail pane. A run that did not start when it was
due is marked as missed, and `--check` reports it. `H` puts one short prefix in
front of the command; what it needs lies in `~/.local/state/cli-toolbox-cron`,
not in the toolbox folder. If that folder is ever missing, the command still
runs, just without the record and the guards. Jobs whose command uses `exec` or
`trap` itself cannot be recorded. With "keep output" on, cron has nothing left
to mail.

`CRON_TZ` works only with cronie (Fedora, RHEL, Arch); Debian's cron and busybox
ignore it, and the tool says so.

## `firewall`: rules, exposure, presets and lockout protection

```sh
toolbox firewall            # open the Firewall manager
toolbox firewall --list     # plain tables: status, rules, exposure, presets
toolbox firewall --help     # usage and key map
toolbox firewall --export   # the live rules as a script of the firewall itself, on stdout
toolbox firewall allow 443/tcp # an action from a script (guide.md "Actions from scripts")
toolbox firewall allow 8080 any 30m              # open for 30 minutes, then shut again by itself
toolbox firewall limit 22 10                     # 10 new connections a minute per address
toolbox firewall set-load blocked list.txt       # replace the addresses in a set
toolbox @web1 firewall preset web                # a preset on another machine, then: toolbox @web1 firewall keep
```

It also runs on its own: `tools/firewall/run.sh` (`--list` works from a
copy of the folder alone; the exposure table then needs the toolbox's
`lib/ports.sh` and is skipped). It finds the firewall the host uses:
**ufw**, **firewalld**, **nftables**, **iptables** (Linux), the
**application firewall** (macOS, with pf shown read-only) or **Windows
Defender Firewall**; `X` switches when several are installed. Reading the
rules needs root on Linux: the tool uses `sudo -n` when that works without
a password, otherwise `S` asks for sudo once.

Six sheets: **status** (on/off, default policies, logging, profiles or
zones, your SSH session, other backends, backups, a running undo timer),
**rules** (normalized: action, direction, protocol, ports, source, comment;
`p` adds outbound, disabled and non-input-chain rules), **exposure** (every
listening port × the rules: _open_ by a rule, _blocked_, _unfiltered_,
_exposed_ when a database-like service is reachable with no rule, _bypass_
when Docker publishes a port past rules that block it, _idle_
when a rule allows a port nothing listens on, _local_ for loopback) and
**presets** (web, ssh, mail, dns, keep-databases-local, Docker Swarm,
Kubernetes node, WireGuard, RDP-from-LAN, plus your own in `presets.conf`),
**sets** (named lists of addresses for rules) and **forwards** (ports that lead to
another machine or port, masquerade, and the IP forwarding switch).

| Key                                        | Action                                                                                                                                                                                                                                        |
| ------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd>                           | status: turn on/off, set a default policy, logging, a profile or zone target, save for boot, restore a backup · rules: view · exposure: allow (anywhere or from a source) or deny that port · presets: apply (only the missing rules) · sets: view, add or remove an address, load a file, block them · forwards: IP forwarding on or off         |
| <kbd>i</kbd>                               | add a rule: allow / deny / reject / limit (not on Windows), and for an allow how long it lasts, in / out, tcp / udp / any (any becomes a TCP and a UDP rule), a port, list or range, from anywhere or an address or network, a comment (Windows: the rule name) · presets, sets and forwards sheet: a new one |
| <kbd>e</kbd> · <kbd>d</kbd> · <kbd>t</kbd> | edit a rule (Windows: in place; elsewhere delete + add, shown together) · delete a rule, a backup your preset, a set no rule uses or a forward · turn a rule on/off (Windows; macOS: allow/block an app) or the firewall itself                                             |
| <kbd>B</kbd> · <kbd>U</kbd>                | back up every rule (backend-native: `/etc/ufw` or `/etc/firewalld` archive, `nft list ruleset`, `iptables-save`, `netsh advfirewall export`) · restore a backup, or undo the last change now                                                  |
| <kbd>v</kbd> · <kbd>L</kbd>                | the backend's own listing (a rule's chain, a Windows rule in full, the process behind an exposed port) · the firewall log, opened at its newest line, scroll back to the start, <kbd>f</kbd> follows live                                     |
| <kbd>v</kbd> on a backup · <kbd>E</kbd> | what differs between the backup and the rules now · write the rules as a script (an nft file, `iptables-restore`, `ufw` or `firewall-cmd` commands) |
| <kbd>K</kbd> · <kbd>J</kbd> | move a rule up · down, where the order decides |
| <kbd>X</kbd> · <kbd>S</kbd> · <kbd>p</kbd> | switch backend · rescan as root · every rule, not only inbound                                                                                                                                                                                |

**Lockout protection.** Before a change runs, the tool works out whether
new connections would still get in. Over SSH it checks _your_ session
(`SSH_CONNECTION`): a change that would block it (turning the firewall on
with no allow for your port, a stricter default, deleting the rule that
lets you in, a deny that matches you) is refused unless you type the port
number. Turning the firewall on offers to allow your SSH port first. Locally
it warns when sshd would become unreachable.

**Undo timer.** Risky changes (on/off, default policies, deletes of allow
rules, denies, edits, restores, and every change made over SSH) take a
snapshot first and start a root timer (`FW_ROLLBACK`, default 60 s). Answer
`y` at "Keep it?" to keep the change; `n`, no answer or a dropped
connection puts the snapshot back. New rules are inserted above a
catch-all drop (nft, iptables) so they take effect. nft and iptables rules
can be saved for the next boot from the status sheet.

**Docker.** A port that Docker publishes never meets the rules of ufw, firewalld,
nftables or iptables: it is open even when they block it. EXPOSURE marks such a port
_bypass_, and <kbd>Enter</kbd> on it closes it or lets one address in, with a rule in
Docker's own chain `DOCKER-USER`. <kbd>i</kbd> adds one by hand ("for: containers"); the
port is the published one (8080 in `8080->80`). These rules are listed with the others, for
IPv4 and IPv6. Docker does not save the chain: it is empty after a restart of the machine.
With Docker's nftables backend the ports are shown, but there is no such chain to change. Docker
Desktop runs in a virtual machine, so there the rules of the host count as usual.

**What a rule is worth.** The list marks a rule that is _never reached_ because an
earlier one takes everything it is for, a rule that exists for _only IPv4_ (or IPv6) while
the other version does something else (only on a machine with a public or private IPv6 address), and in
`--list` one that _never matched_. Counters exist for ufw, iptables, pf and nftables
rules with a `counter` (every rule this tool writes has one; <kbd>e</kbd> on an older rule adds it), and
start again when the rules are loaded. Restoring an nftables backup brings its numbers back. <kbd>K</kbd> and <kbd>J</kbd>
move a rule up and down (ufw, nftables, iptables, `DOCKER-USER`), with the lockout protection and the
undo timer. firewalld zones and Windows have no order: there a deny wins.

**Rules that end by themselves.** An allow can last 30 minutes, 2 hours, up to 30 days
(ufw, nftables, iptables, firewalld). The time is part of the rule and the kernel or firewalld
watches it, so the port shuts also when the toolbox is gone. It may shut earlier, never later: with ufw
the rule stands in the kernel only, so a reload of ufw or a restart ends it, and with firewalld any
change that reloads it does. "Save for boot" leaves such rules out. Windows and macOS have nothing like it, and
there the tool says so and adds nothing.

**Limits.** `limit` lets one address open so many new connections a minute and drops what is
more; what is connected stays. firewalld can only count all addresses together, and the form says that.

**Address sets and countries.** A set (nftables, iptables with `ipset`, firewalld) holds IPv4 or
IPv6 addresses and networks. <kbd>i</kbd> fills one from a file or an `https://` address, one
entry per line, and can block all of them at once: for a country, download its list of networks and load that
file. Nothing is downloaded before you see the address and say yes. The list is refused when one line is not an address, when it has
more than 100,000 entries (`FW_SET_MAX`) or 4 MB; a line that means everybody is left out, private networks
are pointed out. A new list replaces the old one in one step. An entry can have its own time (not with firewalld).
A rule uses a set as its source: `@office`. A set with your own address in it cannot be blocked, and the set
that lets your session in cannot lose it without the port typed back. ufw and Windows have no sets.

**Forwards.** <kbd>i</kbd> leads a port to another machine or port, hides the source if you want it to, and
adds the rule that lets it pass when the forward policy refuses. IP forwarding is shown and only
changed when you say so. What Docker made is shown and never touched. On Windows this is `netsh interface
portproxy` (TCP only). ufw has no command for forwards, so there they are only shown.

**Outgoing traffic.** Set the outgoing default to deny on the status sheet and the tool first asks what has to get
out: DNS, time, DHCP, web, package mirrors, ping, and ports of your own. Answers to connections from outside always
get out, so your SSH session stays. The undo timer runs as for every risky change.

## `proc`: processes, CPU and memory, trees, signals, crashes and watch rules

```sh
toolbox proc                # open the Process manager
toolbox proc --list         # system summary, top processes by CPU, apps by memory
toolbox proc --check        # watch rules, open files, memory kills, pressure
toolbox proc --check rules  # the watch rules only
toolbox proc --help         # usage and key map
```

It also runs on its own: `tools/proc/run.sh`, and `--list` works from a lone
copy of the folder. One background scan per refresh reads the whole process
table: `ps` plus `/proc/<pid>/stat` on Linux (busybox too), `ps` and
`sysctl` on macOS, and one PowerShell call (`Win32_Process`) on Windows.
CPU % is measured between two scans, like `top`: per core, so a busy
multi-threaded process can pass 100 %. The list refreshes itself every
5 seconds (10 on Windows; `A` changes it).

Seven sheets: **top** (every process, sorted by CPU, memory, pid, name or CPU
time), **tree** (parents and children, foldable), **apps** (processes
grouped by name: count, total CPU and memory), **system** (CPU and memory
with history, swap, load, pressure, uptime, process counts, the top consumers),
**groups** (Linux control groups: memory, limit, peak, CPU, kills), **crashes**
(processes killed for lack of memory, and core dumps) and **rules**. The
detail pane shows a CPU sparkline per process, memory, user, threads,
priority, start time, CPU time, the parent chain, children, the systemd
unit or container (Linux), the Windows services inside a `svchost`, the
ports it listens on and the full command line. On Linux it adds open files
against their limit, I/O, swap and the processors it may use; I/O and files of
other users' processes need root. The kernel log often needs root too: the
crashes sheet then says so, and Enter on that row reads it with `sudo`.

**Watch rules.** A rule says that a process must run, or must stay under an
amount of CPU or memory, if you like only after some minutes. A name that starts
with `~` is looked for in the whole command line. The rules are in
`tools/proc/watch.conf`, which stays out of git. `t` checks them on a schedule and
reports to a channel of `toolbox notify`. `--check` exits 0, 1, 2 or 3 for ok,
warning, critical or unknown.

| Key                                        | Action                                                                                                                                          |
| ------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd>            | top / tree: what it is plus an actions menu · apps: show its processes · system: open the row                                                   |
| <kbd>K</kbd>                               | kill: TERM first, KILL only if it is still running after 3 s and you say so (Windows: `taskkill`, then `/F`); on apps, every process of the app |
| <kbd>x</kbd>                               | send any signal: HUP, INT, TERM, KILL, STOP, CONT, USR1, USR2, QUIT                                                                             |
| <kbd>t</kbd>                               | pause / resume (STOP / CONT; not on Windows)                                                                                                    |
| <kbd>N</kbd>                               | nice value (-20 to 19; lowering it uses `sudo`) · Windows: priority class                                                                       |
| <kbd>T</kbd>                               | kill the whole tree, children first (Windows: `taskkill /T`)                                                                                    |
| <kbd>f</kbd>                               | follow: show only the selection and its descendants (again: all)                                                                                |
| <kbd>Space</kbd> · <kbd>a</kbd>            | mark / mark all for one bulk kill, signal, pause or nice (top, apps) · fold / unfold all (tree)                                                 |
| <kbd>S</kbd> · <kbd>m</kbd> · <kbd>p</kbd> | sort · only my processes · show kernel threads (Windows: the idle process)                                                                      |
| <kbd>C</kbd> · <kbd>I</kbd> | the processors it may run on (Linux `taskset`, Windows) · I/O priority (Linux `ionice`); both until it ends |
| <kbd>H</kbd> · <kbd>D</kbd> | its threads · trace for some seconds (Linux): `strace` counts system calls, `gdb` shows where each thread stands |
| <kbd>i</kbd> · <kbd>e</kbd> · <kbd>d</kbd> · <kbd>E</kbd> | rules: new · edit · delete · open the file |
| <kbd>t</kbd> (rules) | check the rules on a schedule, or stop that |
| <kbd>d</kbd> · <kbd>c</kbd> | crashes: delete the selected or marked dumps · delete dumps older than some days |
| <kbd>w</kbd> | what was running at a time, from the `metrics` recorder |
| <kbd>v</kbd> · <kbd>A</kbd>                | everything about the process (`/proc` status, cwd, open files, limits, cgroup; `lsof -p`; `tasklist /V`) · auto-refresh off / 2 / 5 / 10 s      |

**Safety.** pid 0, 1 (and 2 on Linux, 4 on Windows), kernel threads and the
toolbox itself are never signalled. The processes carrying your session
(your shell, terminal, SSH login) and system processes (sshd, systemd,
dockerd, svchost, lsass, explorer, …) need their pid typed back — or, for
several at once, their count. Other users' processes go through `sudo`, and
the exact command is printed first.

A zombie has ended already: <kbd>K</kbd> names its parent and offers to remind
it (CHLD) or to end it. A trace slows the process down and is never attached to
system processes or your session; it shows no arguments and saves nothing. A
core dump holds the memory of the program, passwords included: the tool never
opens one and says when other users can read it.

## `net`: interfaces, DNS, checks and trace route

```sh
toolbox net                 # open the Network Toolkit
toolbox net --list          # plain tables: interfaces, routes, DNS servers, watched checks
toolbox net --check         # run the watched checks: exit 0 ok, 1 warning, 2 critical, 3 unknown
toolbox net --check --notify ops      # and tell a channel, once, when one goes down or comes back
toolbox net schedule 5 ops  # do that every 5 minutes, also while the tool is closed (unschedule ends it)
toolbox net mute "api health" 2h      # planned work: no alarm until then (or 18:30, 2027-01-31; "all"; unmute)
toolbox net wake nas        # wake-on-LAN for a saved device, or a MAC address
toolbox net keep            # keep a changed interface setting, also from a new connection
toolbox net capture eth0 /tmp/web.pcap 30 "port 443"   # record packets for 30 s at most
toolbox net --help          # usage and key map
```

It also runs on its own: `tools/net/run.sh`. It reads the interfaces with
`ip` (or `ifconfig`, `ipconfig /all` on Windows), and asks DNS with `dig`
when it is installed, otherwise with `nslookup` (Windows, macOS and busybox
all have one). **Nothing leaves this machine until you ask**: lookups,
checks and traces run when you press a key, and the header says `offline`
until you switch on auto-checks (`A`), a background check (`S`) or the
public-IP lookup (`P`).

Six sheets: **interfaces** (addresses, gateway, DNS, MAC, MTU, DHCP lease,
traffic, Wi-Fi network and signal; bridges, bonds, VLANs and tunnels as a tree
with the state of each member, and `t` for the rates per second), **dns** (a lookup console: A, AAAA,
CNAME, MX, TXT, NS, SOA, CAA, SRV, PTR from the system resolver or a server
you name, with the answer compared across 1.1.1.1, 8.8.8.8 and 9.9.9.9 and
a warning when the hosts file or a cache answers differently), **checks**
(watched targets with status, latency history and a sparkline), **path**
(trace route, hop by hop as the routers answer, then 5 pings per hop to see
where packets are lost), **info** (hostname, default route, resolvers,
public IP, Wi-Fi, routes, neighbours, proxy, DNS cache, background checks) and
**lan** (devices this machine talked to lately, with the maker of their network
card when a list of makers is installed, and the devices you saved to wake up).

| Key                                        | Action                                                                                                                                         |
| ------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd>            | main action, shown in the footer: raw interface view · ask again · check now · probe every hop · save or wake a device · the info row's action |
| <kbd>i</kbd>                               | new DNS lookup (DNS) · add a check (CHECKS) · new trace (PATH) · save a device (LAN)                                                           |
| <kbd>e</kbd> · <kbd>E</kbd>                | edit a check or a saved device · open `watch.conf` in your editor                                                                              |
| <kbd>d</kbd> · <kbd>c</kbd>                | remove a lookup, a check, a saved device (asks) or the trace · clear the lookups / a check's history                                           |
| <kbd>t</kbd>                               | live rates on / off (INTERFACES) · pause / resume a check · stop a running trace                                                               |
| <kbd>R</kbd>                               | run every check (CHECKS) · ping every hop 5 times (PATH)                                                                                       |
| <kbd>m</kbd>                               | compare a lookup across the system resolver and 1.1.1.1, 8.8.8.8, 9.9.9.9 (DNS) · mute a check, or all, until a time; again ends it (CHECKS)   |
| <kbd>e</kbd> (INTERFACES)                 | address or DHCP, gateway, DNS servers and MTU of the interface (Linux). It takes itself back unless you keep it                                |
| <kbd>A</kbd> · <kbd>S</kbd>                | auto-checks while the tool is open: off / every 30 / 60 / 300 s · checks in the background every 1 to 60 minutes, telling a notify channel     |
| <kbd>p</kbd> · <kbd>T</kbd> · <kbd>w</kbd> | ping · trace route · whois the selection (gateway, name, target, hop or device)                                                                |
| <kbd>M</kbd>                               | path MTU: the largest packet that reaches a host unsplit, and whether bigger ones vanish without a word                                        |
| <kbd>B</kbd>                               | throughput: an iperf3 test against a server, an iperf3 server here for a set time, or the speed of a download                                  |
| <kbd>x</kbd>                               | which TCP ports of one of your own hosts accept a connection (a list or ranges, 1024 at most)                                                  |
| <kbd>C</kbd>                               | capture packets with tcpdump: interface, filter, limits on time, packets and size                                                              |
| <kbd>O</kbd>                               | open metrics for the traffic of days and weeks (INTERFACES) · open dns for SPF, DKIM, DMARC and DNSSEC (DNS) · open env, where <kbd>P</kbd> sets the proxy (INFO, Proxy row) |
| <kbd>W</kbd> · <kbd>y</kbd>                | watch the selection (a gateway, a lookup, a hop, a device) · copy it to the clipboard                                                          |
| <kbd>v</kbd>                               | raw output: the interface, the lookup, a verbose `curl -v`, the route or neighbour table                                                       |
| <kbd>F</kbd> · <kbd>P</kbd>                | flush the DNS cache (asks; needs root or an elevated shell) · look up the public IP (asks first, or "always")                                  |
| <kbd>1</kbd>–<kbd>6</kbd>                  | jump to a sheet                                                                                                                                |

**Changing an interface** (`e`, Linux) works through the program that runs it:
netplan (with systemd-networkd), systemd-networkd or NetworkManager. The form
starts with the present settings; before the question you see what changes, as a
diff of the file or as `nmcli` commands, and the tool has asked the link whether
a new address is free.

- The change is only tried at first. It undoes itself after 120 seconds
  (`NET_ROLLBACK`, 10 to 900) unless you answer "keep", also when the connection
  drops or the tool ends. The file in `/etc` is written only when you keep it, so
  a restart before that brings the old settings back too.
- The interface your SSH session uses needs its address typed. After a change of
  that address the session stands still: connect to the new address and run
  `toolbox net keep` there.
- When a file is replaced, the old one is kept in `tools/net/state/backups`.
- It changes nothing and says why when more than one program claims the
  interface, when cloud-init writes the file (it shows how to take it over), when
  addresses or routes were added by hand, or when the file holds something it does
  not understand.
- Only IPv4 addresses, DNS servers and the MTU; IPv6 addresses stay as they are.
  Not for Wi-Fi, bonds and VLANs, netplan with NetworkManager, or ifupdown
  (`/etc/network/interfaces`): that one cannot try a change without taking the
  interface down.
- macOS and Windows are read-only here: they store a setting at once, so a
  restart would keep a bad one.

**Checks** live in `watch.conf` next to the tool, one per line:
`kind|target|label|options`, kind `ping`, `tcp` (`host:port`), `http`
(`http(s)://…`) or `dns` (a name). Options are `key=value` pairs separated
by `;`: `timeout`, `slow` (ms before it counts as slow), `paused=1`, `mute=YYYY-MM-DD HH:MM`; HTTP
`expect=200,3xx`, `contains=TEXT`, `method`, `header=Name: value`,
`follow=0`, `insecure=1`, `cert=DAYS` (warn when the certificate expires
sooner); DNS `type`, `server`, `expect=ANSWER`; ping `count`; TCP
`expect=closed`. An HTTP check records status, final URL and the redirect
chain, DNS/connect/TLS/first-byte/total times, size, server address and
days until the certificate expires. Results and the last 100 samples per
check are kept in `state.conf`, options (auto interval, public IP,
resolvers to compare) in `net.conf`; all three files are git-ignored.

**Passwords and tokens in an address** (`https://user:pass@host/`, `?token=…`)
stay in `watch.conf`, which only you can read, and in the edit form. Everywhere
else `net` shows `https://***@host/?token=***`: the sheets, `--list`, `--json`,
`--check`, `curl -v` output, `state.conf` and messages to a channel. All query
values are hidden, because nobody can tell which one is a secret, and so is the
value of `header=`. `curl` gets the address and the header on its input, not on
its command line, and does not read your `~/.curlrc`. `net --check` and `net mute`
take a check by its label, its real address or the address as it is shown; give
two checks that differ only in a hidden value a label. `y` copies the real address.

A check's history (100 runs, `hist=` in `net.conf`, up to 1000) also gives the
response times that 50, 95 and 99 percent of the runs stayed under. `--check`
records its results too, so the history grows while the tool is closed. A muted
check still runs, but it counts as fine and nobody is told; what is still down
when the mute ends is told then. Every channel hears about a change once. The
channel's own `quiet=` still applies: a check that goes down again within those
minutes (15 by default) is told when they are over. Channels are set up with
`toolbox notify add`.

`net --check NAME` of a paused check answers that it is paused (unknown, exit 3),
not ok. A plain `net --check` leaves paused checks out.

**Capture files** hold whatever was sent, passwords of unencrypted traffic
included. They are readable by you only; delete them when you are done. Capturing
needs root or `sudo`, and is not offered where `tcpdump` is missing (Windows).
The iperf3 server listens on all addresses without a password and ends by
itself. Scan only hosts that are your own.

## `env`: runtimes, version managers, PATH and variables

```sh
toolbox env                 # open the Dev Environment manager
toolbox env --list          # plain tables: runtimes, versions, PATH, variables, doctor
toolbox env --check         # exit 1 when a runtime is out of support, PATH is broken, …
toolbox env save work       # keep this machine's runtimes and packages as a profile
toolbox env compare work    # what differs from it (or from a machine: compare @web1)
toolbox env update npm typescript   # or remove; npm, pipx, cargo, go, gem
toolbox env --help          # usage and key map
```

It also runs on its own: `tools/env/run.sh`. Six sheets: **runtimes** (every
copy of node, python, go, java, ruby, rust, php, .NET, deno, bun, git, docker,
kubectl, terraform and the cloud CLIs on PATH, with its version, which copy
wins and who put it there: a version manager, brew, winget, the system),
**versions** (what each version manager holds, the default and the one in
use, the project's pin files), **path** (every PATH entry in order: missing
folders, duplicates, programs hidden by an earlier entry, and the profile
line or registry key it comes from), **vars** (variables from your shell
profiles, the Windows user registry and the usual `*_HOME` ones, secrets
masked), **doctor** (everything that looks wrong, most with a one-key
fix) and **packages** (what npm, pipx, cargo, go and gem installed globally).

Runtimes show when their support ends, amber once it has. The dates come with
the toolbox; when they are over a year old, the tool says so. Java's are those
of Eclipse Temurin.

| Key                             | Action                                                                                                                                                                                       |
| ------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd> | main action, shown in the footer: a runtime's versions · use a version as the default · list a PATH folder · edit a variable · go to the issue                                               |
| <kbd>i</kbd>                    | install a version through its manager (`nvm install --lts`, `pyenv install 3.13`, …), or the runtime itself through winget / brew / apt-get / dnf / apk · add a PATH folder · add a variable |
| <kbd>d</kbd>                    | uninstall a version or a global package (asks first) · remove a PATH entry · remove a variable                                                                                                                   |
| <kbd>p</kbd>                    | pin a version for a project folder (`.nvmrc`, `.python-version`, `.ruby-version`, `.go-version`, `.java-version` / `.sdkmanrc`, `rust-toolchain.toml`, or the line in `.tool-versions`)      |
| <kbd>K</kbd> · <kbd>J</kbd>     | move a PATH entry up / down (anything else can be put first)                                                                                                                                 |
| <kbd>x</kbd>                    | fix: dedupe PATH · the selected doctor issue (set up a manager, install a pinned version, …)                                                                                                 |
| <kbd>e</kbd> · <kbd>E</kbd>     | edit a variable, or the profile line a PATH entry comes from · edit the profile                                                                                                              |
| <kbd>v</kbd>                    | every copy with its full version output · versions a manager can install · a folder's programs · a masked value                                                                              |
| <kbd>1</kbd>–<kbd>6</kbd>       | jump to a sheet                                                                                                                                                                              |
| <kbd>S</kbd>                    | switch PATH and variables between yours and those of every user (`/etc/environment`, `/etc/profile.d`, the Windows system registry) |
| <kbd>P</kbd>                    | set or remove the proxy (`http_proxy`, `https_proxy`, `no_proxy`) for you or the whole system |
| <kbd>R</kbd>                    | ask the package registries which global packages have a newer version (on the packages sheet) |
| <kbd>m</kbd>                    | save this machine as a profile, or compare it with a profile or another machine |
| <kbd>U</kbd>                    | put a backup back: the profile, a system file or a registry value |

**Your profile is safe.** Everything the tool writes goes into one marked
block (`# >>> cli-toolbox env >>>` … `# <<< cli-toolbox env <<<`) in
`~/.bashrc` (`~/.zshrc` for zsh, or `ENV_PROFILE`), shown as a diff first and
backed up to `tools/env/backups/` (newest 10 kept). Removing the last thing
in it removes the block and leaves the file as it was. Your own lines are
never rewritten; removing one comments it out after showing the diff. On
Windows, PATH entries and variables can also go to the user registry (every
program sees them), written to the registry and announced to running programs.

Changes for the whole system need root, or Git Bash run as administrator on
Windows. On Linux the tool starts a login shell after each one and takes the
change back when that fails. Keep a second terminal open anyway. On macOS the
system's PATH is shown, not changed.

A proxy password is stored in readable form, because every program you start
has to read it. The tool hides it on screen, makes your profile readable by
you only, and refuses to store it for the whole system. On Windows the old
value of a secret is not backed up.

Profiles hold names and versions, never a variable. Comparing with another
machine copies the toolbox there, as `toolbox @HOST` does, and only reads.

## `git`: every repository under your folders

```sh
toolbox git                 # open Repos
toolbox git --list          # plain table: state, sync, branch, last commit, changes
toolbox git --help          # usage and key map
```

It also runs on its own: `tools/git/run.sh`. The folder you open it in is
always searched (or, inside a repository, that repository's top folder;
not for `/` or a drive root; `GIT_TOOL_HERE=0` turns it off), so `cd
~/projects && toolbox git` needs no setup. To keep other folders, add them
with `i` (or edit `tools/git/roots.conf`: one `path|depth` per line,
depth = folder levels searched, default 3; `~` is your home). Every
repository below those folders shows up — worktrees and nested repos too;
`node_modules`, `vendor`, virtualenvs and caches are skipped. Bare
repositories (a server's `name.git` folders) are listed as `bare`; what needs a
working tree is refused there.

Eight sheets: **repos** (state, ahead/behind, branch, last commit, remote,
default branch, stashes, when it was last fetched, and what needs
attention), then **changes**, **branches**, **stashes** and **tags** of the
repository selected on the first sheet, plus **history** (recent commits) and
**remotes** (masked URLs and tracking-branch counts; add, rename, edit,
delete, fetch and push there). Worktrees and submodules of the selected
repository list in its detail pane (`W`/`m` act there), with the commits per week
of the last 24 weeks once one of the sheets 02-05 was open.

The eighth, **report**, looks at the selected repository as a whole:

- **size** (press `Enter` on it): how big `.git` is, loose objects, Git LFS, and the
  ten files that take the most room over all their versions, deleted ones
  included. `Enter` on a file lists its commits. A `.git` above 500 MB is marked
  (`GIT_TOOL_BIG_MB`); reading stops after 120 seconds (`GIT_TOOL_TIMEOUT`), `Esc` cancels.
- **pull request** (press `Enter` on it): the pull or merge request of the current
  branch, its review and checks, and the last runs, through `gh` or `glab` and the login they
  have. It only reads, and only when you ask. A server neither of them is logged in to is not asked.
- **signing**: whether commits and tags are signed, with which key, and how many of the last
  200 commits of the default branch have no signature (it does not verify them).
- **server side**: bare or not, which hooks are installed and whether git runs them, the
  key files in `core.sshCommand`, and passwords saved in remote addresses (masked).
- **safe.directory**: the folders git trusts whoever owns them; `*` is marked.

| Key                                                                      | Action                                                                                                                                                                                                                                            |
| ------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd>                                          | repos: a shell in the repository · changes: diff · branches: log · stashes: show · tags: show · history: show commit · remotes: view (masked) · report: measure / ask / show                                                                                                     |
| <kbd>F</kbd> · <kbd>P</kbd>                                              | fetch (`--all --prune`) · pull, fast-forward only; with marks (<kbd>Space</kbd>, <kbd>a</kbd>) on every marked repository. A pull is refused on uncommitted changes, conflicts, a rebase/merge in progress, a detached HEAD or a missing upstream |
| <kbd>t</kbd>                                                             | changes: stage / unstage (a conflict: mark resolved) · stashes: apply or pop                                                                                                                                                                      |
| <kbd>d</kbd>                                                             | changes: discard (untracked folders need their name typed) · branches: delete (unmerged ones need the name typed) · stashes: drop · tags: delete local tag (name typed; a pushed copy survives) · remotes: delete (name typed)                    |
| <kbd>i</kbd> · <kbd>p</kbd> · <kbd>T</kbd>                               | tags: new tag on HEAD (lightweight or annotated; annotated message in your editor) · push the selected tag · push all tags (type `tags`); pushes run in the background and are never forced                                                       |
| <kbd>p</kbd>                                                             | repos/branches: push the current branch (one confirm lists branch, remote and ahead count; sets the upstream when there is none; uncommitted changes stay behind; never forced)                                                                   |
| <kbd>C</kbd> · <kbd>A</kbd>                                              | changes: commit staged files (message in your editor; hooks run visibly) · repos/branches: amend HEAD (type `amend`; refused on a detached HEAD or when HEAD is already pushed)                                                                   |
| <kbd>i</kbd> · <kbd>n</kbd>                                              | branches: new branch · rename a branch (not the checked-out one) · stashes: new stash                                                                                                                                                             |
| <kbd>i</kbd> · <kbd>n</kbd> · <kbd>e</kbd> · <kbd>F</kbd>                | remotes: add a remote (form) · rename (confirm) · set fetch/push URL (a masked `***` URL is refused — edit credentialed URLs in a shell) · fetch only this remote (pruning)                                                                       |
| <kbd>D</kbd>                                                             | branches/tags: delete the remote branch/tag (type its name; the local branch/tag stays)                                                                                                                                                           |
| <kbd>H</kbd> · <kbd>B</kbd> · <kbd>f</kbd>                               | changes: file history / blame in the pager (untracked files refused) · history: search every commit for a text (`log -S`, in the pager)                                                                                                           |
| <kbd>M</kbd> · <kbd>R</kbd> · <kbd>y</kbd> · <kbd>Y</kbd> · <kbd>X</kbd> | branches: merge · rebase onto the default branch (type the branch name; a pushed branch is refused) · history: cherry-pick · revert (message in your editor) · repos/branches/history: abort the operation in progress                            |
| <kbd>W</kbd> · <kbd>m</kbd> · <kbd>c</kbd> · <kbd>K</kbd>                | repos: worktrees menu (add / remove / prune) · update all submodules · delete untracked files (preview first, type `clean`; ignored files stay) · housekeeping (gc, object count, reflog expire)                                                  |
| <kbd>w</kbd> · <kbd>c</kbd>                                              | switch to a branch (local, or create + track a remote one) · delete branches whose upstream is gone                                                                                                                                               |
| <kbd>v</kbd> · <kbd>L</kbd> · <kbd>e</kbd>                               | status + log / diff · the whole graph · open in VS Code or `$EDITOR`                                                                                                                                                                              |
| <kbd>i</kbd> · <kbd>E</kbd> · <kbd>S</kbd>                               | add a folder, clone a URL (depth / branch / single-branch / submodules options), or init a new repository · edit `roots.conf` · sort (attention / name / last commit)                                                                             |

The scan never takes a lock (`GIT_OPTIONAL_LOCKS=0`) and never touches the
network (only the pull request row of the report does, when you ask): ahead/behind is as fresh as your last fetch, and the detail pane
says when that was. Fetches, pulls and tag pushes run without prompts in the
background (`GIT_TERMINAL_PROMPT=0`, ssh in batch mode); a repository that
needs a password reports it — press `Enter` for a shell there. Remote URLs
are shown with any credentials masked. A repository owned by another user
("dubious ownership") shows as `unsafe`; `Enter` offers to add it to git's
`safe.directory`.

## `backup`: backup jobs for folders and databases

```sh
toolbox backup                      # open the Backup manager
toolbox backup --list               # plain tables: jobs and snapshots
toolbox backup --run home-docs -v   # run one job now (what the scheduler calls)
toolbox backup --verify home-docs   # check the newest snapshot of a job
toolbox backup --drill home-docs    # restore the newest snapshot into a scratch copy, check it, remove it
toolbox backup --copy home-docs     # copy the newest snapshot to the job's second place now
toolbox backup --fetch home-docs    # list the copies there; with a name: bring that one back
toolbox backup --ping home-docs     # set the secret address that is called after a good run
toolbox backup --report             # 3-2-1: copies, places and off-site copies per source
toolbox backup --pitr shop-db       # could this database go back to any moment? (only looks)
toolbox backup --trust              # let scripts, copies and logins of imported jobs be used (T in the screen)
toolbox backup --jobs FILE --state DIR --list   # another jobs file / state folder (or BACKUP_JOBS, BACKUP_STATE)
toolbox backup --help               # usage and key map
toolbox backup run nightly          # an action from a script (guide.md "Actions from scripts")
```

It also runs on its own: `tools/backup/run.sh` (`--list`, `--run`, `--verify` and
`--drill` work from a copy of the folder alone). A **job** backs up a folder
or a database into a destination folder, by hand or on a schedule, and keeps
the newest N snapshots. Three sheets: **jobs** (type, source, destination and
its free space, schedule in words with the next run, whether the scheduler
entry is installed or out of date, the last run's size, time and result),
**snapshots** of the selected job (newest first, verified / damaged /
unchecked) and the **log** of every run, verify, restore and retention step.

Snapshots are plain, standard files, usable without this tool:

| Type            | Snapshot                                                                                                                                                                                         |
| --------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| folder          | `<id>-YYYYmmdd-HHMMSS.tar.gz` (excludes like `node_modules;.cache;*.tmp`), or with `mode=rsync` a folder snapshot where unchanged files are hard links to the previous one (`rsync --link-dest`) |
| postgres        | `pg_dump -Fc` → `.dump`                                                                                                                                                                          |
| mysql / mariadb | `mysqldump --single-transaction --routines --triggers`, and `--events` when there are some → `.sql.gz`                                                                                            |
| sqlite          | `sqlite3 .backup` (safe while the database is in use) → `.sqlite.gz`                                                                                                                             |
| redis           | `redis-cli --rdb` → `.rdb.gz`                                                                                                                                                                    |
| volume          | a Docker volume, read by a helper container without a network → `.tar.gz`                                                                                                                        |
| config          | a folder like `/etc` with the package list, crontabs and toolbox settings → `.tar.gz`, closed to others; run it as root, and encrypt it                                                          |
| postgres-all, mysql-all | every database of a server, each dumped as above, with its roles or accounts, in one `.tar.gz`, closed to others |
| mongodb | `mongodump --archive --gzip` of one database or the whole server → `.archive.gz` |
| elastic | Elasticsearch or OpenSearch: the server writes a snapshot into a repository that is registered there; the destination is `-` |
| wsl | a WSL distro, `wsl --export` → `.tar.gz` (Windows only) |

Each snapshot gets a `.manifest` next to it (source, time, checksum, file
list). Database sources are `dbname`, `[user@]host[:port]/dbname`, or
`docker:CONTAINER/dbname` (runs the dump inside the container, so no client
is needed on the host; the password comes from the container's own
environment). Passwords are never stored: use `~/.pgpass`, `~/.my.cnf`,
`REDISCLI_AUTH` or the container's environment.

Sources of the newer types:

```text
pg     | postgres-all | docker:shop-db                     | /mnt/backup | @daily | 7 | test_*
my     | mysql-all    | backup@db1:3306                    | /mnt/backup | @daily | 7
events | mongodb      | mongodb://db2/events?tls=true      | /mnt/backup | @daily | 7 | | user=backup | password=/root/.mongo.yml
search | elastic      | https://es1:9200/nightly           | -           | @daily | 7 | logs-* | user=backup | password=/root/.es-pass | ca=/etc/ssl/es-ca.crt
ubuntu | wsl          | Ubuntu-24.04                       | /d/backups  | manual | 3
```

- **A whole server** is `local`, `[user@]host[:port]` or `docker:CONTAINER`. The excludes name databases to
  leave out. Each dump is consistent in itself, not with the others. `U` restores one database, or gives you
  the files; roles and accounts (`globals.sql`, `accounts.sql`) are yours to look at and run.
  MySQL's `databases.sql` says how each database was made, and a restore uses its character set.
- **A login with few rights** sees only some databases. The run then ends with a warning that says so (MySQL,
  MongoDB). Without the right `EVENT` MySQL hides events, and without a superuser Postgres hides the passwords of
  roles: both stand in the run's message. MySQL accounts the server itself cannot show are named in a warning.
- **MongoDB**: with `docker:CONTAINER` the login comes from the container. Elsewhere `user=` and `password=FILE`
  (mode 600) go together; the file is a mongodump config file with the line `password: "…"`.
  The dump of a replica set that is written to is not one moment in time.
- **Elasticsearch / OpenSearch**: register the repository at the server first. `password=FILE` holds the password of
  `user=`, or without `user=` an API key. A check is the server's own record, not a read of the data, and there is no drill. `U` restores
  indices under new names beside the live ones.
- **WSL**: a running distro is copied as it is at that moment. `U` makes a new distro and never replaces one.

| Key                                        | Action                                                                                                                                                                                                                                                                 |
| ------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd>                           | run the job now in the background (spinner, then a toast) · list a snapshot's contents · read a log entry                                                                                                                                                              |
| <kbd>R</kbd>                               | run in the open terminal with progress                                                                                                                                                                                                                                 |
| <kbd>i</kbd> · <kbd>e</kbd> · <kbd>C</kbd> | new job (wizard: type, source, destination, excludes, tar or rsync, schedule preset or cron expression with the next runs shown, keep N, optional compression level, database user, free-space margin, pre/post hook scripts) · edit · duplicate                       |
| <kbd>E</kbd>                               | edit `jobs.conf` in your editor; bad lines show in coral with the reason                                                                                                                                                                                               |
| <kbd>t</kbd>                               | schedule on / off: a crontab line, or a Task Scheduler task on Windows (`cli-toolbox-backup-<id>`); an entry that no longer matches the job shows "out of date"                                                                                                        |
| <kbd>V</kbd>                               | verify: checksum against the manifest, then `gzip -t` + a full `tar` read, `pg_restore -l`, the dump's "completed" line, sqlite `integrity_check`, the RDB header, or every file of an rsync snapshot                                                                  |
| <kbd>D</kbd>                               | restore drill: restores the newest snapshot into a scratch copy, checks it and removes it (below)                                                                                                                                                                      |
| <kbd>U</kbd>                               | restore: verifies first; a whole snapshot or only files matching a pattern, into a new folder (default) — writing over the original source needs its path typed; databases restore into a new database (default `<db>_restore`), the live one, or any other that exists, only with its name typed |
| <kbd>F</kbd>                               | copies at the job's second place: list them, copy the newest one now, bring one back |
| <kbd>W</kbd> · <kbd>H</kbd> · <kbd>P</kbd> | 3-2-1 report · point-in-time check of a Postgres or MySQL job · the address called after a good run |
| <kbd>c</kbd>                               | apply retention now (shows first what stays and what goes)                                                                                                                                                                                                                            |
| <kbd>d</kbd>                               | delete a job (its scheduler entry too; its snapshots only if you type the job id) · delete one snapshot                                                                                                                                                                |
| <kbd>v</kbd> · <kbd>L</kbd>                | the job's line and recent log · a snapshot's manifest · the whole log · this job's log                                                                                                                                                                                 |

**Safety:** a job never runs twice at once (a lock per job; a stale lock
from a crashed run is cleared), a run checks free space at the destination
first (the last snapshot's size + 25 %, plus `min_free` MB), writes to a
hidden `.part` file and renames it only when complete, and deletes old
snapshots only after a successful run. A destination inside the source is
refused. Scheduled runs log to `tools/backup/state/backup.log`.

**Restore drills.** A backup counts once it was restored. `D`, `--drill` or `drill=weekly` in
a job's options (also `daily`, `monthly` or a number of days; "test restore" in the job form)
restores the newest snapshot into a scratch copy, checks it and removes it. A due drill runs
after the next good run. The live database and the source are never written to:

- folders and SQLite go into a hidden folder beside the snapshots, Redis into a server of its own
  (a container without a network, or a local one on a socket);
- Postgres and MySQL / MariaDB go into a new database `toolbox_drill_…` on the same server. The
  job's user must be allowed to create one, and the server does the work of a restore.
  A job of a whole server does this for each database in turn. MySQL events are left out, or they would
  start to run. When the tool runs inside the container of the Postgres server, start that container with
  `docker run --init`: without it Postgres can take a program of the drill for one of its own and restart;
- MongoDB goes into a server of its own, in a container without a network (`docker:` sources only). There is no
  drill for `elastic` and `wsl` jobs.

`drill_query=SELECT count(*) FROM orders` must then give a number above 0 (one `SELECT`, no `|`
or `;`). The result is "ok", "failed", or "not drilled" with the reason, which never counts as a
pass: no manifest, no room, no rights, an empty snapshot, or a dump that could act outside the
scratch copy (Postgres with `dblink`, `postgres_fdw`, `pg_cron` and the like; MySQL dumps that
name a database or set `GTID_PURGED`; for the last, put `set-gtid-purged=OFF` under
`[mysqldump]` in `my.cnf`). Where free space or memory cannot be seen, `drill_space=unchecked`
drills anyway. A drill ends after 240 minutes (`BACKUP_DRILL_MIN`).

**A check that could not run** (no answer from the server, a refused login, a missing program) ends with code 2 and
is not held against the snapshot.

**Snapshots nobody checked.** `--check` reports a damaged newest snapshot as critical. One that was never
verified or drilled is a warning for jobs with `keep_daily=` and the like, which count checked
snapshots only, and for every job when `BACKUP_VERIFY_DAYS=7` is set and the last good check is older than
that. Without either, only `--check --json` says so.

**Size and room.** A run that is less than half the usual size (the middle of the last 9 runs with
the same settings) ends with a warning, and the old snapshots stay until a normal one is made. The
detail pane shows how long runs take and, after 5 runs over 3 days, in how many days the
destination is full at this growth.

**Destinations on another disk.** If the disk the last good run wrote to is not mounted, the run
is refused instead of filling the disk underneath. `mount=/mnt/disk` in the options asks for it
from the first run on; `mount=no` switches the check off.

**More options of a job.** "off-site, encryption, limits" in the job form sets them. In `jobs.conf` they follow
the options field, one per field. A job with one that is unknown or not usable does not run:

```text
docs | folder | /home/me/docs | /mnt/backup | @daily | 7 | *.tmp | level=6 | encrypt=age:/home/me/backup.pub | copy=rsync:me@nas:/backups | keep_weekly=4
```

| Option | Meaning |
| --- | --- |
| `encrypt=` | `age:FILE`, `age:age1…`, `gpg:FINGERPRINT`, `gpg:FILE` (public keys) or `pass:FILE` (a passphrase, mode 600) |
| `identity=FILE` | the age private key (mode 600), only needed to check and restore on this machine |
| `copy=` | `rsync:[user@]host:/folder` or `rclone:remote:folder`; with `copy_keep=N` and `bwlimit=KB` |
| `keep_daily=N` `keep_weekly=N` `keep_monthly=N` `keep_yearly=N` | kept beside the newest `keep`; only snapshots that passed a check count |
| `engine=restic` or `borg`, `password=FILE` | a folder job in a repository at the destination; it encrypts by itself |
| `password=FILE`, `ca=FILE` | the login of `elastic` and `mongodb` jobs (mode 600), and the certificate that signed the Elasticsearch server's |
| `notify=CHANNEL`, `notify_when=problem` or `always`, `ping=yes` | tell somebody (`toolbox notify`), and call a secret address after a good run |
| `timeout=MINUTES`, `window=HH:MM-HH:MM`, `outside=skip` or `wait` | longest run time; only run at these times |
| `nice=0-19`, `ionice=idle` or `low` | lower priority; `ionice` exists on Linux only, Git Bash has neither. The log says what was not done |

- **Keep the private key (or passphrase file) in a second place.** Without it an encrypted backup is lost, and
  nobody can help. Without a private key on this machine a check compares the checksum only.
- SQLite and Redis need an unencrypted copy for a moment. It lies in the tool's state folder, closed to others,
  and a crash can leave it there until the next run.
- A copy gets its name only after it was compared at the other place. Only copies this machine made for this job
  are ever removed there. The ssh login or rclone remote has to work without a question.
- restic and borg repositories are local folders here. Remote ones are not supported.
- A volume is copied while its containers run. Stop them first when that matters.

**Back to any moment (point in time).** A dump restores to the time it was made. To go back to a moment between
two dumps the server must keep its log. `toolbox backup --pitr JOB` (`H`) says what is missing; the setup is yours, at the server.

*PostgreSQL* ([Continuous Archiving and Point-in-Time Recovery](https://www.postgresql.org/docs/current/continuous-archiving.html),
[recovery settings](https://www.postgresql.org/docs/current/runtime-config-wal.html)).
The dumps of a job are no base backup.

1. In `postgresql.conf`: `wal_level = replica`, `archive_mode = on`, and
   `archive_command = 'test ! -f "/mnt/server/archivedir/%f" && cp "%p" "/mnt/server/archivedir/%f"'`.
   The folder belongs on another machine or disk. Restart the server.
2. Take a base backup: `pg_basebackup -D /mnt/server/base/2027-01-02`. Repeat it now and then. Keep every log file from the
   first one the oldest base backup needs.
3. To go back: stop the server, set the old data folder aside, and put the base backup in its place, with an empty `pg_wal`
   (copy the old `pg_wal` into it if you still have it).
4. Set `restore_command = 'cp "/mnt/server/archivedir/%f" "%p"'` and `recovery_target_time = '2027-01-02 14:30:00+00'`,
   create an empty file `recovery.signal` in the data folder, keep other users out, and start the server.
5. Look at the data, then end recovery with `SELECT pg_wal_replay_resume();`.

`--pitr` finds a base backup by the record the server keeps of it. It cannot see where the backup is, and one
taken from a standby or as a disk snapshot leaves no record: then it says "unknown".

*MySQL* ([Point-in-Time Recovery Using Binary Log](https://dev.mysql.com/doc/refman/8.4/en/point-in-time-recovery-binlog.html),
[Using Event Positions](https://dev.mysql.com/doc/refman/8.4/en/point-in-time-recovery-positions.html),
[Backup Policy](https://dev.mysql.com/doc/refman/8.4/en/backup-policy.html)).

1. Keep the binary log on (`log_bin`, the default) and its files on another disk. They must reach back to the oldest dump you would start from.
2. Dump with the log position: `mysqldump --single-transaction --flush-logs --source-data=2 --all-databases`.
   The dumps of this tool do not write it down.
3. To go back: restore the dump. Find the position just before the mistake:
   `mysqlbinlog --start-datetime="2027-01-02 14:25:00" --stop-datetime="2027-01-02 14:35:00" --verbose bin.000123`.
4. Apply the log up to there, all files in one command:
   `mysqlbinlog --start-position=155 --stop-position=232 bin.000122 bin.000123 | mysql -u root -p`.
   MySQL advises against choosing the range by times alone, since events can be missed.

## `db`: Postgres, MySQL/MariaDB, MongoDB, SQL Server, Redis, SQLite, search engines and poolers

```sh
toolbox db                  # open the Database Manager
toolbox db --list           # plain table of every server it can see (read-only)
toolbox db --check          # problems with exit code 0-3; also query:NAME
toolbox db --help           # usage and key map
toolbox db dump shop        # an action from a script (guide.md "Actions from scripts")
```

It also runs on its own: `tools/db/run.sh`. It finds database containers in
`docker ps` (postgres, mysql, mariadb, mongo, SQL Server, redis/valkey, elasticsearch,
opensearch, typesense, meilisearch, PgBouncer and ProxySQL images) and talks to them
through `docker exec` — the container's own credentials are used and nothing
needs installing. Servers on the default local ports show up when their
client is installed, and you add any other server (or a SQLite file) with
`i`; those go to `tools/db/connections.conf` (git-ignored) **without
passwords**: use `~/.pgpass`, `~/.my.cnf`, `REDISCLI_AUTH`, or `A`, which
keeps a password in memory for the session only (it never reaches a command
line or a file — MySQL gets a 0600 defaults file that is deleted at once).

Seven sheets: **servers** (engine, version, uptime, sessions used of max,
total size, replication role, the error when one is down or needs a
password), **databases** (size, owner, encoding, tables; for Postgres the
current database's schemas as rows under it; Redis keyspaces with key
counts), **tables** (tables and views: row estimate, data and index size, the
table's indexes, last vacuum/analyze and dead tuples for Postgres; Redis keys
with type, TTL and memory), **objects** (indexes with their columns, size and
scan count — amber when Postgres has never used one, coral when invalid —,
functions and procedures with arguments, return type and language,
aggregates, triggers, sequences (Postgres and MariaDB) and MySQL events;
index sizes also for MySQL/MariaDB InnoDB and SQLite), **sessions** (who runs what for how long, waiting on what — amber
over a minute, coral over ten; refreshes itself every 5 s), **users**
(roles and rights, membership, lock state) and **queries** (your saved
queries and the last 100 you ran, with when, how long and the result).

**Query runner.** <kbd>R</kbd> on any sheet runs SQL (or Redis commands)
on the current server and database: one line in the prompt, or
<kbd>Enter</kbd> on an empty prompt for your editor (`$VISUAL`, `$EDITOR`,
nano or vim) for several statements. The result opens in the viewer as the
engine prints it: tables, row counts, `Query OK, 3 rows affected`, errors.
Reads run at once; a statement that changes data asks first, and `DROP`,
`TRUNCATE`, `FLUSHALL` or a `DELETE` / `UPDATE` without `WHERE` needs the
database name typed. <kbd>W</kbd> turns on **read-only mode** for the
session (`DB_READONLY=1` starts with it on): queries that change data are
refused, and the server enforces it too (a read-only transaction on
Postgres and MySQL/MariaDB, `query_only` and safe mode on SQLite). Reads
always run under that server guard, so a function that quietly writes is
stopped and you are asked before it runs again without it. <kbd>Ctrl-C</kbd>
cancels a running query; `DB_QTMO` sets a time limit. Queries go to
`tools/db/queries.conf` (git-ignored, `DB_QUERIES` moves it); one that
looks like it holds a password or key (`PASSWORD`, `IDENTIFIED BY`,
`AUTH`, `ACL SETUSER` …) is never written there.

**Plans.** <kbd>X</kbd> shows how the server would run the selected query, or one you type; the
query does not run for that. If it certainly only reads, you can have it measured: it then runs for real, in
a read-only transaction that is rolled back, for at most 30 s (`DB_XTMO`). SQLite only plans.

**Queries as checks.** <kbd>A</kbd> on a saved query turns it into a check: warn when it gives at least, or fewer
than, so many rows, or when the one number it returns crosses a limit. `toolbox db --check` then judges it
(`query:NAME` alone). Give it times (`*/15 * * * *`) and a channel of `toolbox notify`, and it runs and alerts by itself.
Only a single reading statement is taken, and the server enforces that. The checks are in `tools/db/checks.conf`
(git-ignored); after a change from outside none of them runs until <kbd>A</kbd> has shown them to you. A
scheduled run has no password typed with <kbd>A</kbd>: use `~/.pgpass` or `~/.my.cnf`.

| Key                         | Action                                                                                                                                                                                                                                                                                                                                                                                            |
| --------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd>            | servers → databases (or one schema) → tables → **rows**: all of a table's data: scroll on and the next page is read (`DB_ROWS`, default 100), <kbd>g</kbd> / <kbd>G</kbd> first / last, <kbd>w</kbd> a `WHERE` condition, <kbd>o</kbd> an `ORDER BY`, <kbd>x</kbd> one field per line, <kbd>c</kbd> a count, <kbd>E</kbd> change one value; an object's definition; a key's value, a query, a user's grants                      |
| <kbd>S</kbd>                | schema filter on tables and objects (Postgres): the next schema, then all again — or press <kbd>Enter</kbd> on a schema row under its database                                                                                                                                                                                                                                                    |
| <kbd>f</kbd>                | objects: show one kind — indexes, functions, procedures, aggregates, triggers, sequences, events — then all again · sessions: **locks** (who blocks whom), open **transactions**, **replication**, **slowest queries**, then the sessions again                                                                                                                                                   |
| <kbd>a</kbd>                | databases: **settings and extensions** (Postgres), **memory and settings** (Redis; <kbd>E</kbd> changes one) · tables: **growth** · objects (Postgres, MySQL, MariaDB): **index advice**, **reclaimable space**, and back                                                                                                                                                                                                                                                                                                                                    |
| <kbd>v</kbd>                | server settings · database or schema info · table **structure** (columns, indexes, constraints, foreign keys, then the DDL) · an object's definition (`CREATE INDEX`, the function or procedure source, the trigger and its function, sequence settings) · key value · full query · grants                                                                                                        |
| <kbd>c</kbd>                | exact row count of the selected table, in the background (the list shows the catalog's estimate)                                                                                                                                                                                                                                                                                                  |
| <kbd>i</kbd>                | new connection · create a database or, for Postgres, a schema in the current one · new user (password asked twice, hidden; optional grant)                                                                                                                                                                                                                                                        |
| <kbd>d</kbd>                | remove a saved connection · drop a database / schema / table / index / function / procedure / trigger / sequence / event / user — you type the name; system databases, the `public` schema, primary keys and built-in or in-use accounts are refused; a Postgres table or schema other objects depend on can be dropped with `CASCADE` after a second yes · delete a Redis key · flush a keyspace |
| <kbd>e</kbd>                | open the engine's own shell (`psql`, `mysql`, `redis-cli`, `sqlite3`, `mongosh`, `sqlcmd`, a pooler's console) on the selection                                                                                                                                                                                                                                                                                                            |
| <kbd>D</kbd> · <kbd>U</kbd> | dump a server, database, schema or table (`pg_dump` custom or plain, `mysqldump`, Redis RDB, SQLite `.backup`) to `~/db-dumps`, or only a table's rows as CSV (MySQL: tab-separated) · restore a `.dump`/`.sql`/`.sql.gz` into a new database or (typed name) an existing one                                                                                                                     |
| <kbd>C</kbd>                | copy a database or a table to another server, or another database (Postgres to Postgres, MySQL / MariaDB to each other) |
| <kbd>X</kbd>                | the plan of a query, and its measured run |
| <kbd>x</kbd>                | maintenance: Postgres analyze / vacuum / full vacuum / reindex (on objects: rebuild one index, concurrently on 12+), MySQL analyze / optimize / check, SQLite vacuum / analyze / integrity check                                                                                                                                                                                                  |
| <kbd>K</kbd>                | cancel the selected session's query; <kbd>K</kbd> again within 10 s ends the session (Redis: disconnect the client) · in the locks view also the blocker, asked again first |
| <kbd>t</kbd> · <kbd>P</kbd> | lock / unlock a user (PgBouncer / ProxySQL: pause or resume, asked first) · set a user's password · <kbd>E</kbd> on users: grant or revoke rights                                                                                                                                                                                                                                                                                                                                                      |
| <kbd>A</kbd> · <kbd>T</kbd> | password for this session · test the servers again                                                                                                                                                                                                                                                                                                                                                |
| <kbd>R</kbd> · <kbd>W</kbd> | run a query on the current database (one line, or the editor) · read-only mode on / off                                                                                                                                                                                                                                                                                                           |
| queries                     | <kbd>Enter</kbd> run the selected query again · <kbd>E</kbd> edit it, then run · <kbd>w</kbd> save it under a name · <kbd>v</kbd> the whole text · <kbd>D</kbd> its rows as CSV (MySQL: TSV) to `~/db-dumps` (one `SELECT`) · <kbd>A</kbd> use it as a check · <kbd>d</kbd> delete                                                                                                                                                 |
| <kbd>1</kbd>–<kbd>7</kbd>   | jump to a sheet                                                                                                                                                                                                                                                                                                                                                                                   |

**What slows a server down.** <kbd>f</kbd> on sessions goes through four views, each read only when you
open it, with a time limit on the server:

- **locks**: a tree of who blocks whom and for how long. <kbd>K</kbd> cancels the blocker's query, a second
  <kbd>K</kbd> ends its session and rolls it back; before that the server is asked whether it still blocks. A
  prepared transaction has no session: the view says how it is ended. MariaDB does not tell who holds
  a table lock.
- **transactions**: open for a minute or more, prepared ones, and for Postgres how close each
  database is to running out of transaction ids.
- **replication**: replicas with their delay in bytes and seconds, what a replica reads from, and the
  replication slots with the WAL they hold. Redis has this view too: for a Cluster it shows the nodes
  with their replicas and slots, for Sentinel the masters with their quorum, replicas and other sentinels.
- **slowest queries**: by total time, without the values. Postgres needs `pg_stat_statements`: <kbd>i</kbd>
  shows the setting as it is and as it would be, and writes it after a yes; you restart the
  server yourself. MySQL and MariaDB need `performance_schema` (off by default in MariaDB). <kbd>c</kbd>
  starts the count again for everybody.

<kbd>a</kbd> on objects gives **index advice**: invalid and duplicate indexes, those a longer one covers, those
no query used, foreign keys without an index, tables that are often read whole. It says since when the server
counts, and changes nothing: a replica has its own count, and a monthly job may need what looks unused.

**Settings, growth, space.** <kbd>a</kbd> opens a view with advice on three sheets; none of them changes anything.

- databases, Postgres: settings worth a look with the numbers behind the advice, those that wait for a restart,
  extensions older than the files on the server. Sizes are judged only when the login may read the server's memory.
- databases, Redis: memory against its limit, hit rate, snapshots and append-only file, cluster or Sentinel
  state, the largest keys and key prefixes from a sample (`DB_SAMPLE`, 2000 keys), settings. <kbd>E</kbd>
  changes a setting until the next restart, and asks again before it writes the server's config file.
- tables: the change per day and the size in 30 days. The sizes are remembered once a day when you open the
  database here, in `tools/db/state/`, so the view has something to say from the second day on.
- objects, second press: tables and indexes with much free space inside. Postgres is an estimate from its statistics
  and no table is read; MySQL and MariaDB give their own figure.

**Copy.** <kbd>C</kbd> sends a database or a table to another server through this machine, without a file. The same
database under another name is noticed and refused, as is a database that holds the same tables; you type the target. On
Postgres the target gets all or nothing. MySQL cannot do that: if the copy stops, the tool names what is left
there. A table that exists in the target is replaced only after you typed its name.

**One value.** <kbd>E</kbd> in the rows of a table asks for the primary key, the column and the new value (`\N` is NULL)
and shows the `UPDATE`. It is written only if the row is still as you saw it and exactly one row is hit.

Before a dump the free space of the folder is compared with a rough guess of its size; when it
may not fit you are asked.

Every change is printed as the statement or command it runs (passwords as
`***`) before it runs. Names you type for new databases and users must be
plain identifiers; names from the server's catalog are quoted, so nothing you
type is ever pasted into SQL as-is.

### MongoDB, SQL Server and poolers

**MongoDB** needs `mongosh` (and `mongodump` / `mongorestore` for dumps) in the container or here. The sheets are
databases, collections, objects (indexes), sessions, users and queries. <kbd>Enter</kbd> on a collection shows its documents:
<kbd>w</kbd> takes a filter and <kbd>o</kbd> an order, both as JSON (`{"qty": {"$gt": 5}}`, `{"created": -1}`).
<kbd>v</kbd> shows options, indexes and the fields found in 100 random documents. <kbd>R</kbd> runs a line for
`mongosh`, such as `db.orders.find({qty: 5})`: known reading calls run at once, everything else asks first, and
deleting all documents needs the name typed. Dumps are `.archive.gz`; <kbd>U</kbd> lists what one holds, puts a single
database under a new name if you like, and never deletes or replaces documents. <kbd>K</kbd> stops an operation, a second
<kbd>K</kbd> ends its session. A user kept in another database than `admin` needs the option `authdb=NAME`. `mongodb+srv` addresses are not supported.
A query that names a function without calling it, as in `find(db.orders.drop)`, asks first too. The password of a
server that is not a container is typed on the screen (<kbd>A</kbd>) and kept nowhere, so `--check` and `db dump` can log in only to
containers and to servers without a login. Names with a `|` or a control character are not listed; a note says how many.

**SQL Server** goes through `sqlcmd` and is mostly for reading: lists, definitions, rows, counts, queries
and <kbd>K</kbd> (twice) to end a session. Reading queries run in a transaction that is rolled back. Dumps, new and
dropped objects and rights are left to the shell (<kbd>e</kbd>). This part has not been tried on a real server yet.

**PgBouncer and ProxySQL** stand under POOLERS. Enter shows the pools: clients served and waiting, the longest wait, server
connections, for ProxySQL the servers of each hostgroup. <kbd>t</kbd> pauses or resumes one database, or all of them
on servers, and asks first. In a container no login is needed; else add the admin console with
<kbd>i</kbd> (a user of `admin_users`, port 6432; ProxySQL port 6032). The image `pgbouncer/pgbouncer` has no `psql`
inside, so it needs such a connection and `psql` here.

### Search engines

Elasticsearch, OpenSearch, Typesense and Meilisearch are listed under their
own SEARCH heading on servers, and need only `curl`. A container is reached
through `docker exec` with its own credentials (Typesense, which has no
curl, on its published port); a remote server is added with <kbd>i</kbd>
(options `tls=1`, `cacert=FILE`, `apikey=1`), and its password or key comes
from <kbd>A</kbd> or the environment (`ELASTIC_PASSWORD`,
`OPENSEARCH_PASSWORD`, `TYPESENSE_API_KEY`, `MEILI_MASTER_KEY`,
`MEILI_API_KEY`), never from a file. TLS is always verified.

For a search server the sheets are **indexes** (indices, data streams and
collections: health, documents, size, shards, aliases), **fields** (the
mapping or schema of the current index: types, multi-fields, facet / sort /
filterable flags), **objects** (aliases, index and component templates,
ingest pipelines, ILM / ISM policies, snapshot repositories and snapshots,
synonym sets, curation, stop words, presets, analytics rules, ranking rules,
embedders, webhooks — built-in ones dimmed; <kbd>f</kbd> shows one kind at a
time), **tasks** (running tasks or the
Meilisearch queue; refreshes itself) and **users** (users, roles, API keys).

| Key                                        | Action on a search server                                                                                                                                                                             |
| ------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd>                           | indexes → the **documents**, a page at a time: <kbd>w</kbd> a filter in the engine's own syntax, <kbd>o</kbd> an order, <kbd>x</kbd> one field per line, <kbd>c</kbd> a count                         |
| <kbd>v</kbd>                               | the definition, settings and stats of an index, object, task, user or key (keys as `***`) · on servers: nodes, cluster settings, allocation explain, pending tasks (stats / metrics on the others)    |
| <kbd>i</kbd> · <kbd>d</kbd>                | new index (its definition in your editor), object, user, role or API key · drop an index (typed name) or delete an object, user, role or key                                                          |
| <kbd>x</kbd>                               | index: refresh, flush, force-merge, clear caches, open / close, replicas, refresh interval, reindex, clone, delete-by-query, swap (Meilisearch) · repository: snapshot, verify · snapshot: restore    |
| <kbd>a</kbd> · <kbd>E</kbd>                | add, move or remove an alias · a document by id (view, edit in your editor, delete) · edit an object's or a role's definition in your editor                                                          |
| <kbd>D</kbd> · <kbd>U</kbd>                | export an index to `.jsonl` · import a `.jsonl` file (Elasticsearch bulk lines too) · on servers: a snapshot, Meilisearch dump or snapshot, Typesense snapshot                                        |
| <kbd>K</kbd> · <kbd>P</kbd> · <kbd>t</kbd> | cancel a task · set a user's password · turn an Elasticsearch user on or off                                                                                                                          |
| <kbd>R</kbd>                               | a request: `METHOD /path` on the first line, then a JSON body (the editor). Searches run at once, other writes ask, `DELETE` and delete-by-query need the index name; patterns and `_all` are refused |

A new API key goes to the clipboard, and is shown on screen only when you
ask. Read-only mode (<kbd>W</kbd>) refuses every change here too.

## `users`: accounts, groups, sudo, SSH keys and logins

```sh
toolbox users               # open the Users manager
toolbox users --list        # plain tables: users, sessions, groups, keys, sudo rules, failed logins, account review
toolbox users --help        # usage and key map
toolbox users --check       # empty passwords, locked-out accounts, administrators nobody uses
toolbox users lock bob      # an action from a script (guide.md "Actions from scripts")
toolbox users clear-fails bob       # let bob log in again after too many failed logins
toolbox users end-session pts/3     # end one login session
toolbox users import team.txt       # create accounts from a file (name|groups|public key)
```

It also runs on its own: `tools/users/run.sh`. Works with the shadow tools
(`useradd`, `usermod`, `gpasswd`, `chage`) and BusyBox (`adduser`,
`addgroup`, `passwd`) on Linux, `dscl`/`sysadminctl`/`dseditgroup` on macOS,
and `net user` / `net localgroup` on Windows. Reading other accounts'
password state, the sudoers files, their `authorized_keys` and the auth log
needs root: press <kbd>S</kbd> once to read everything through `sudo` (on
macOS this also reads the last day of failed SSH logins from the unified
log). Sudo rules written for other hosts (`bob db1 = ALL`) grant nothing
here; a rule for an IP, network or netgroup shows as `sudo?` and is not
counted as an admin.

Seven sheets: **users** (state: can log in, keys only, locked, expired, empty
password, must change; uid, groups, sudo and how it is granted, password age,
account expiry, last login, keys, what sshd's `AllowUsers`/`AllowGroups`/
`PermitRootLogin` say about it), **groups** (members, primary group of,
grants sudo), **keys** (every `authorized_keys` line of every account:
type and size, SHA256 fingerprint, options such as `from=`, `restrict`,
`expiry-time=`; weak RSA/DSA flagged), **logins** (failed attempts per
source address from the auth log, then recent sessions from `last`),
**sudo** (every sudoers rule, `NOPASSWD` flagged, drop-ins this tool wrote, and
a warning when a "single command" gives a shell anyway: editors, pagers,
interpreters, wildcards), **sessions** (who is logged in now, on which terminal,
from where, idle for how long) and **review** (accounts without a password, a
second root, risky sudo rules, one SSH key on several accounts, accounts that
never logged in or not for 90 days (`USERS_IDLE_DAYS`), passwords that never
expire, every administrator).

A user's details also show failed logins and lockouts (`pam_faillock`,
`pam_tally2`), whether a second factor (Google Authenticator) is set up, and the
size and newest change of its home folder after <kbd>M</kbd>. Accounts of a
directory (LDAP, Active Directory) are marked `directory`: they are shown, and
changed in the directory only.

| Key                                        | Action                                                                                                                                                                     |
| ------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd>            | edit a user · a group's members · view a key, a login source or a sudo file                                                                                                |
| <kbd>i</kbd>                               | new user (shell, home, groups, sudo, key-only or password, an SSH key) · group · key · sudo rule · on logins: ban the address (`security` tool)                            |
| <kbd>e</kbd> · <kbd>n</kbd>                | edit (shell, full name, groups, home; key options; `visudo` on a sudo file) · rename user or group                                                                         |
| <kbd>t</kbd>                               | lock / unlock a user (and expire it, so SSH keys stop too) · turn a key off/on (`#~`, reversible)                                                                          |
| <kbd>A</kbd>                               | sudo for a user: join the admin group, or a checked rule file in `/etc/sudoers.d` (with or without NOPASSWD); again revokes                                                |
| <kbd>K</kbd>                               | add an SSH key to the selected user (paste or a `.pub` file; `from=`, `restrict`, an expiry date)                                                                          |
| <kbd>P</kbd> · <kbd>W</kbd> · <kbd>E</kbd> | set the password · must change it at next login · account expiry date                                                                                                      |
| <kbd>d</kbd>                               | delete a user (typed name; home folder optional) · group · key · sudo drop-in                                                                                              |
| <kbd>v</kbd> · <kbd>T</kbd> · <kbd>L</kbd> | view details (`id`, `chage -l`, `sudo -l -U`) · check sudoers (`visudo -c`) · the auth log, opened at its newest line, scroll back to the start, <kbd>f</kbd> follows live |
| <kbd>K</kbd> · <kbd>m</kbd> (sessions)     | end the selected session (never the one this runs in) · write a message to its terminal                                                                                   |
| <kbd>c</kbd> · <kbd>X</kbd>                | forget failed logins so a locked-out user can try again · offboard somebody step by step (Linux)                                                                          |
| <kbd>I</kbd> · <kbd>M</kbd> · <kbd>V</kbd> | create accounts from a file (Linux) · measure the home folders · password policy, change it                                                                                   |
| <kbd>H</kbd> · <kbd>w</kbd>                | who ran what with sudo (sudo sheet) · name and country of an address (logins sheet)                                                                                       |
| <kbd>S</kbd> · <kbd>p</kbd>                | rescan as root · show system accounts                                                                                                                                      |

**Offboarding** (<kbd>X</kbd>) asks at each of six steps: lock and expire the
account; end its sessions and programs; archive the home folder to
`/var/backups/users` and compare the archive with it; remove its crontab (a copy
is kept); take its keys out; list the files it owns elsewhere. Crontab and keys
are only removed after the archive was verified. The account itself stays until
you delete it with <kbd>d</kbd>.

**Accounts from a file** (<kbd>I</kbd>): one per line, `name|groups|public key`,
for example `anna|sudo www-data|ssh-ed25519 AAAA… anna@laptop`. Groups and key
may be empty. Every line is checked and shown before anything is created. New
accounts get no password, and a password in the file is refused.

**Password policy** (<kbd>V</kbd>) shows which rules count and which file they
come from. On Linux you can then change four of them: the minimum length
(`minlen`), the maximum age (`PASS_MAX_DAYS`, for new accounts only), and after
how many wrong tries an account is locked and for how long (`deny`,
`unlock_time`). You see the difference before anything is written, with a warning
when a value is weaker than now or can lock people out, root included. "undo a
change" puts an older copy back. PAM files are never changed: when PAM does not
use a file, or a PAM line sets the same value, the page says that the change has
no effect.

**Address details** (<kbd>w</kbd>) ask your DNS resolver for the name, and only
when you press the key. The country needs a database on this machine
(`mmdblookup` with `GeoLite2-Country.mmdb`, or `geoiplookup`).

**Guards.** Root, the account you are using (`$SUDO_USER` or `$USER`) and
the last admin who can still log in cannot be deleted, locked, expired or
lose sudo, nor can the account you came in through with `su` or `sudo`, and the key your current SSH session logged in with (found in the
auth log) cannot be removed or turned off; when that key cannot be known,
removing one of your own keys over SSH asks you to type your account name.
`authorized_keys` writes keep a backup (newest 5) and `0600` (`.ssh` `0700`),
and refuse when the file changed since the scan. They are made with the rights of
the account, never as root inside its home folder, so a `.ssh` that belongs to
root is refused with the reason. Key files in a folder of root
(`AuthorizedKeysFile /etc/ssh/keys/%u`) are written as root; their backups are in
`tools/users/backups`, like those of the policy files. A sudo
rule is checked with `visudo -cf` before it is installed (`0440`, root),
then the whole configuration with `visudo -c`; a failure removes it again.
New key-only accounts get `*` as password (not `!`), so sshd without PAM
(Alpine) does not treat them as locked.

## `logs`: read, follow, search and clean logs

```sh
toolbox logs                # open the Logs manager
toolbox logs --list         # plain tables: sources, error counts, top messages, rotation
toolbox logs --check        # count every saved search; exit 1 when one is over its threshold
toolbox logs --check NAME   # one saved search (for cron or monitoring)
toolbox logs --check --json --notify ops   # as JSON, and alert the channel "ops"
toolbox logs --help         # usage and key map
```

It also runs on its own: `tools/logs/run.sh`. One list for every kind of
log on the machine: files under `/var/log` (macOS: also `/Library/Logs` and
`~/Library/Logs`; Windows: `C:\Windows\Logs`) with their rotated copies
folded in, journald (the whole journal and each unit), docker containers,
the kernel log (Linux), Windows event log channels and the macOS unified log — plus any file or
folder you add with <kbd>i</kbd>. Nothing is changed without a
confirmation, and root-only logs are read only after you press
<kbd>S</kbd>.

Six sheets: **sources** (size or state, errors and warnings of the last
hour), **errors** (counts per source for the last hour and 24 hours,
hardware errors from the kernel log, then the most repeated messages with numbers and addresses collapsed, so "the
same error 3,000 times" is one row), **space** (everything by size with
rotated copies, the logrotate rule that covers a file, journald usage and
limits, a container's log driver and `max-size`; files that nothing rotates are
marked), **searches** (saved searches with a threshold, and bookmarked incidents),
**access** (web access logs of nginx, Apache, Caddy and Traefik: requests per hour,
status codes, busiest and slowest paths, addresses, programs) and **shipping**
(where rsyslog, syslog-ng, promtail, alloy, vector, fluent-bit or filebeat send the
logs, whether they run, their last error; read only).

A source's details show lines and errors per minute of the last hour; a sudden jump
is named as a spike with its time.

| Key                                        | Action                                                                                                             |
| ------------------------------------------ | ------------------------------------------------------------------------------------------------------------------ |
| <kbd>Enter</kbd> · <kbd>o</kbd>            | view a log at its end · a source's errors · examples · run a search · an incident in time order · an access report |
| <kbd>L</kbd> · <kbd>f</kbd>                | follow live (<kbd>Ctrl-C</kbd> returns); several marked sources in one view, in time order                         |
| <kbd>F</kbd>                               | search: text, regex or JSON fields, a time window, a level, lines around each match; over every marked source      |
| <kbd>D</kbd>                               | export a time window to a file · an incident as one archive                                                        |
| <kbd>m</kbd>                               | chart of lines and errors over 1 hour to 30 days                                                                   |
| <kbd>B</kbd>                               | bookmark a time range with a note (an incident)                                                                    |
| <kbd>Space</kbd> · <kbd>a</kbd>            | mark sources · all / none                                                                                          |
| <kbd>x</kbd>                               | empty a log file in place (the program writing it keeps going)                                                     |
| <kbd>d</kbd>                               | delete rotated copies older than N days · stop watching a path · delete a saved search or incident                 |
| <kbd>z</kbd> · <kbd>R</kbd> · <kbd>c</kbd> | compress a rotated copy · force logrotate · journal vacuum (by age or size)                                        |
| <kbd>e</kbd>                               | on **space**: a file's rotation rule, the journal's limits, docker's log defaults · on **searches**: edit          |
| <kbd>i</kbd> · <kbd>E</kbd>                | watch a path / new saved search · open the conf file                                                               |
| <kbd>T</kbd> · <kbd>A</kbd>                | count a saved search in the background · schedule it                                                               |
| <kbd>v</kbd> · <kbd>y</kbd> · <kbd>S</kbd> | details (rotated copies, rotation rule) · copy the path · scan as root                                             |

**Search windows.** `30m`, `1h`, `2d`, `1w`, `today`, `yesterday`, a date
(`2026-12-10`), a range (`2026-12-10 10:00..11:00`) or `all`. Rotated
copies are searched too (`.gz`, `.bz2`, `.xz`, `.zst` unpacked on the fly);
with several sources every line is prefixed with its source.

**JSON logs.** Choose "json fields" in the search and write conditions:
`status>=500 level=error msg~timeout` (`=`, `!=`, `~` contains, `>`, `>=`, `<`, `<=`;
fields inside fields with a dot: `req.id`). "fields shown" picks what is printed; `*`
puts every field on its own line.

**Saved searches and monitoring.** After a search, answer `y` to keep it:
it gets a name and a threshold. `toolbox logs --check NAME` prints
`NAME: 12 matches in 1h (threshold 5) OVER` and exits 1 when the count is
over the threshold (0 when not, 2 for an unknown name or a bad line, 3 when
no source could be read). With the window `new` a check counts only what was
written since the last one, also when the log was rotated, compressed or emptied
in between. Give the search an alert channel (made with `toolbox notify`) and a
quiet time, then press <kbd>A</kbd> to run it from your crontab or Task Scheduler.
An alert names the search and the count, never the log lines. Searches live
in `tools/logs/searches.conf` (`name|sources|mode|window|severity|
threshold|pattern`), watched paths in `tools/logs/watch.conf`
(`path|label`), incidents in `tools/logs/incidents.conf`; all are plain text, validated on load and never executed.

**Rotation and limits (Linux).** <kbd>e</kbd> on **space** makes a logrotate rule
for a file (how often or at which size, how many copies, compressed or not), sets how
much the journal may keep, or docker's log limits for new containers. You see the
difference first, the rule is tested, the old file is kept in `tools/logs/backups/`,
and restarting journald or docker is asked separately.

**Guards.** A file is only emptied, deleted or compressed when it is a
regular file (not a symlink) inside a scanned log folder or a watched path;
emptying more than 100 MB wants the word `empty`, deleting more than 1 GB
or 20 files the word `delete`, a journal vacuum always the word `vacuum`
and a span or size that parses (`7d`, `2w`, `500M`). Control characters in
log lines are shown as `?`, so a log cannot send escape sequences to your
terminal. Settings: `LOGS_DIRS`, `LOGS_TAIL`, `LOGS_SCAN_MB`,
`LOGS_EXPORT_DIR` (see `--help`).

## `health`: one status sheet for the machine

```sh
toolbox health                    # open the Health sheet
toolbox health --list             # everything, plain
toolbox health --check --quiet    # for cron: only problems; exit 0 / 1 / 2
toolbox health --report --md      # the last recorded run as Markdown
toolbox health --report --html > health.html   # one page without scripts
toolbox health --report --prom    # for Prometheus
toolbox health window-start 2h    # no message for two hours (also: window-start 06:00 disk "new disk")
toolbox health window-end         # messages again
toolbox health --trust            # confirm custom.conf (its commands) from a terminal
toolbox health --conf FILE --custom FILE --state DIR --list   # other files (or HEALTH_CONF, HEALTH_CUSTOM, HEALTH_STATE)
toolbox health --help             # usage and key map
```

One status sheet for the machine. Health runs about forty read-only
checks — load, memory and swap, disk and inode fill, read-only or missing
mounts, failed services, zombies, the top memory and CPU process, time sync,
pending and security updates, a pending reboot, uptime, TLS certificates
(certbot, acme.sh), the firewall, sshd settings, risky public ports, Docker
containers, every backup job (failed, late, damaged), failed cron jobs, timers and tasks,
failed logins, expiring accounts, weak `authorized_keys`, passwordless and
full sudo rules, empty passwords, loose modes in `~/.ssh`, a stopped
fail2ban, and on Linux open files, the firewall's connection table, disk health
(SMART), RAID, temperatures and the end of support of the system — and shows them worst first. What an account may not read is
`unknown`, never `ok`: run it as root for the whole picture.

- **01 OVERVIEW** — a row per finding; the detail pane says what was found,
  the threshold, what to do, and `Enter` opens the tool that owns it (disk,
  services, ssl, firewall, ports, docker, backup, …). `R` re-runs one check,
  `m` mutes it until a date (or forever) with a note, `f` shows only the
  security checks. The details show how often it was ok in the last 7 and 30
  days and where its number is going; "Filling up" warns days before a volume is
  full. `B` links one of your runbooks: `Enter` then offers it. `v` on the
  update rows lists the CVEs behind them, with debsecan, arch-audit or dnf.
- **02 CHECKS** — switch checks on and off, edit warning / critical
  thresholds, override them for one volume, certificate or job, or hide it.
- **03 CUSTOM** — your own checks: a command, an HTTP status, a TCP port or
  a certificate's days left. Commands are shown before they are saved, and a
  `custom.conf` edited outside the tool does not run until you confirm it.
- **04 HISTORY** — every state change with its time; sparklines per check.
- **05 SCHEDULE** — a cron line or Task Scheduler task that runs
  `--check` every N minutes, and an optional notify hook that gets the report
  when something gets worse (`T` tests it). More rows below them:
  - **Message rules**: tell a problem only after it lasted some runs, tell when
    it is fine again, repeat it after some hours.
  - **Digest**: a summary once a day or a week.
  - **Heartbeat**: an https address of a monitor elsewhere, asked after every
    finished run. When the calls stop, the monitor knows this machine is down.
  - **Prometheus file**: every state and value for node_exporter's textfile
    collector.

`M` on any sheet starts a **maintenance window**: no message about everything,
the security checks or one check until a time. The states stay on the screen and
in the exit code. It ends by itself, and what is still wrong then is told.

Nothing contacts another host until you turn network checks on (`N`):
DNS, outbound reachability and the HTTP / TCP / TLS custom checks. When nothing
outside answers, that is one problem, and the checks behind it say `skipped`. Settings
live in `tools/health/checks.conf` and `custom.conf` (git-ignored).

## `runners`: GitHub Actions self-hosted runners, and GitLab's

```sh
toolbox runners                   # open the Runners sheet
toolbox runners --list            # runners on this machine and their jobs, plain
toolbox runners --check           # runners down, disk guard late: exit 0-3
toolbox runners clean web-1       # clean one runner's work folder (asks; --dry-run)
toolbox runners upgrade web-1     # the newest runner version in the same folder (asks; --dry-run)
toolbox runners --help            # usage and key map
```

Create and manage self-hosted runners for GitHub Actions on Windows, macOS
and Linux.

- **01 RUNNERS** — every runner folder on this machine: running, busy,
  stopped or not set up. `i` creates one: it asks for the repository or
  organization, a name and labels, downloads the newest runner release
  (SHA-256 checked), registers it and installs it as a service or starts it
  in the background. `t` start/stop, `R` restart, `S` service on/off, `L`
  follow the log, `e` edit its `.env`, `E` labels, `c` clean its work
  folder, `d` remove (unregister, then optionally delete the folder), `I`
  adopt a runner folder you already have.
- **02 GITHUB** — the runners GitHub has registered for your repositories
  and organizations: online, busy, offline, with labels. `d` deletes a
  registration that is left over from another machine. Mark several with
  `Space` or `a`: `E` adds, removes or replaces labels on all of them, `m`
  moves them to another runner group.
- **03 JOBS** — recent jobs, read from the runners' own logs: the job and
  its repository, the result and how long it took. The detail pane adds the
  workflow, run number and attempt, branch (or PR head and base), commit,
  event and actor, the run's link, set-up time, steps (failed, skipped,
  slowest), the worker's exit code, the size of the repository's checkout,
  the job's process count, memory and CPU while it runs, average and longest
  time and success rate for that job on the runner, and a bar per step.
  `Enter` opens the job's log; `O` asks GitHub for its record of the job:
  how long it waited from created to started, its labels and link, and
  GitHub's own step times (needs `gh` or a token with read access to the
  repository).
- **04 SETUP** — GitHub access, the latest runner release, the download
  cache, extra repositories to list, and the disk guard.
- **05 QUEUE** — jobs that wait for a runner, longest wait first, and why: all
  matching runners are busy or offline, or no runner has a label the job asks
  for (the label is named). Needs `gh` or a token that can read the repository.
- **06 GITLAB** — only when `gitlab-runner` is installed: its registered
  runners. `i` registers one (the token is typed hidden), `T` asks GitLab
  whether each is still valid, `d` removes one.

**Cleaning.** `c` removes old checkouts, downloaded actions, temporary files and,
if you want, the tool cache. It lists the sizes first and works only while the
runner has no job; if a job starts in that moment, everything is put back. Links
and folders the runner did not make stay. The **disk guard** does the same on a
schedule when a runner's disk is fuller than the limit you set, biggest folders
first, in the folders you confirmed. `--check` tells when it stops working.

**Upgrading.** Runners update themselves, unless they were registered with `--disableupdate`; GitHub stops
giving jobs to one that is too old. `U` puts the newest version in the same folder. Registration, labels,
`.env`, logs and work folder stay, the runner is stopped only for that moment, and the old version comes back
when the new one does not start. It is refused while a job runs.

**Just-in-time runners.** In the form of `i`, "kind" can be _stays_, _ephemeral_ or _just-in-time_. The last
takes one job and is gone from GitHub after it; it needs `gh` or `GH_TOKEN` and never runs as a service. Its
folder stays on this machine: `d` removes it, `Enter` uses it again. Use a fresh one when the jobs should not
see what earlier ones left.

For tokens the tool uses the GitHub CLI (`gh auth login`) or `GH_TOKEN`;
without either it asks you to paste the registration token from the
repository's or organization's _Settings › Actions › Runners_ page (it prints
the link). Tokens are never stored
and never put on a command line. Nothing contacts GitHub until you open
sheet 02 or 05 or run an action. New runners go to `~/actions-runners`
(`RUNNERS_HOME`).

On a Linux server you can run it as root or with `sudo`: `i` then asks which
account the runners belong to (default `ghrunner`, created if you agree),
installs them in `/opt/actions-runners` and runs each one as a service of that
account. It also asks how many to create; several are named `<name>-1`,
`<name>-2` and so on, share one registration token, and those already set up
are skipped. Adding the account to the `docker` group is a separate question,
because its members can become root.

## `wsl`: WSL distros (Windows)

```sh
toolbox wsl                       # open the WSL sheet
toolbox wsl --list                # distros, disks and config, plain
toolbox wsl --check               # limits, drives, scheduled exports: exit 0-3
toolbox wsl --help                # usage and key map
```

Manage the Windows Subsystem for Linux from Git Bash. On macOS and Linux
it says "Windows only" and exits.

- **01 DISTROS** — every distro: running or stopped, WSL 1 or 2, the
  default, and the app that manages it (Docker Desktop, Rancher Desktop,
  Podman). `Enter` opens a shell, `t` starts or terminates it, `D` makes it
  the default, `E` exports it to a `.tar`, `A` exports it every day or week
  into a folder and keeps the newest few, `I` imports one, `d`
  unregisters it (you type the name; its disk is deleted), `K` shuts WSL
  down. The detail pane shows how much memory a running distro's own programs
  use.
- **02 DISKS** — each distro's `ext4.vhdx`: size on the host and free
  space on that drive. `c` compacts it (in an elevated Git Bash; WSL is
  shut down first). It also shows how much a disk grew over the last weeks (from
  the second day on), how much of it is files and what compacting could free,
  and the size of Docker Desktop's data disk.
- **03 CONFIG** — `.wslconfig` and each running distro's `/etc/wsl.conf`.
  `e` edits them (`wsl.conf` as root inside the distro). For `.wslconfig` it
  compares the memory, processors and swap WSL may take with what this PC has,
  and points out values that are too high, too low, misspelled or not applied
  yet.
- **04 KALI** — Kali Linux distro (when one is installed). `I` installs
  Kali (`wsl --install -d kali-linux`), `U` sets its default user, `Enter`
  creates its first user, `w` opens the Win-KeX desktop
  (GUI) in its own window, or installs `kali-win-kex` when it is missing
  (keep that window open while you use the desktop), `W` uninstalls it, `p`
  adds/updates a Windows Terminal Win-KeX profile for the chosen mode
  (`kex [--sl|--esm] --wtstart -s`), `P` removes this tool's profiles again
  (both back settings.json up first and leave every other profile as it
  was), and `S` manages Win-KeX sessions
  (start, reconnect, stop, status, kill, password; window/seamless/enhanced,
  as the Kali user or root). Unregistering Kali (`d`)
  also offers to delete its cached `.wsl` images and its Windows Terminal
  profiles, and reports any files left in its folder. A Kali rootfs
  `.tar.gz` imports with `I` on DISTROS (named `kali-linux`); `Enter` then
  offers to create its first user, since an import starts as root. `S` is only
  offered when Kali is running and Win-KeX is installed; stopped Kali says
  "start Kali to manage Win-KeX".

A scheduled export runs as you while you are signed in. It checks for room first,
deletes an older export only after the new one is complete, and never touches
other files in that folder. Bring one back with `I`. Docker Desktop's distro is
left out, because its images and volumes are not in such an export.

## `vpn`: WireGuard, Tailscale, OpenVPN and IPsec

```sh
toolbox vpn                       # open the VPN sheet
toolbox vpn --list                # tunnels, peers, configs and system, plain
toolbox vpn --check               # exit 2 when a tunnel is down or an expired peer is still on
toolbox vpn up wg0                # an action from a script (guide.md "Actions from scripts")
toolbox vpn peer-off phone        # switch one peer off, keep its keys
toolbox vpn expire guest 14       # the peer works for 14 more days
toolbox vpn leak-test             # does anything go around the tunnel?
```

WireGuard tunnels (`wg`, `wg-quick`, or WireGuard for Windows) and your
Tailscale tailnet in one place, with OpenVPN servers and strongSwan
connections beside them to read. A server's keys are never shown: the tool
reads around them, and `v` shows a config with them hidden. WireGuard
details need root: without it you see what is up, and `S` asks for the sudo
password once and rescans.

- **01 TUNNELS**: every WireGuard interface or config, the tailnet, and
  OpenVPN and IPsec. `Enter` lists its peers, `t` brings it up or down
  (`wg-quick`, the `wg-quick@` service when it is enabled, or the Windows
  tunnel service), `x` picks a Tailscale exit node. `N` sets up a new
  WireGuard server: it offers a free address range and port, shows the whole
  config with its NAT and forwarding lines before writing it, and opens the
  port through the firewall tool. For Tailscale the details show what `serve`
  and `funnel` publish (coral: public on the internet), routes that wait for
  approval and the day the key expires.
- **02 PEERS**: WireGuard peers with their last handshake, endpoint, allowed
  IPs, traffic over 7 days and key age, named from a `# Name = …` comment in
  the config; Tailscale nodes; OpenVPN clients. `t` switches a WireGuard peer
  off or on, `X` gives it an end date, `R` looks the host name of its endpoint
  up again. `Enter` / `p` pings, `d` removes a WireGuard peer (from the live
  tunnel and the config) or revokes an OpenVPN client (you type the name),
  `y` copies a key or IP.
- **03 CONFIGS**: `*.conf` in `/etc/wireguard` (`VPN_WG_DIR` for another
  folder). `i` adds a peer: the next free address, a key pair and a preshared
  key, an end date if you want one, and the client config once, as a QR code
  for a phone (with `qrencode`), as text, or saved to a file. Whoever
  photographs the code has the key, so it is asked first and the screen is
  cleared afterwards. `e` edits (then applies it without dropping the
  tunnel), `K` rotates the key (you type the name). A file others can read is
  flagged.
- **04 SYSTEM**: versions, the kernel module, IP forwarding, Tailscale
  health, the expiry check, how long an OpenVPN revocation list is still
  good, and each listen port (`O` opens the firewall tool).

**End dates.** `A` sets up an hourly check in root's crontab that switches off
peers whose last day is over. It never switches off the last peer of a tunnel,
nor one that carries an SSH session at that moment; `--check` stays critical
and `/etc/wireguard/.toolbox-expire.log` says why. Without `A`, run
`toolbox vpn expire-run` yourself.

**Leak test.** `T` reads the routes, IPv6 and DNS on this machine. Your public
address can only be learned from outside: the tool names the service and asks
before it sends that one request (`VPN_IP_URL` for another service).

Every change backs the config up next to it first (the newest 5 are kept).
Taking down the tunnel your SSH session uses, or switching off or removing the
peer it comes from, wants the name typed.

## `fleet`: all your machines over SSH

```sh
toolbox fleet                     # open the host list
toolbox fleet --check             # ask every host now; prints problems, exit 0-3
toolbox fleet --check tag:web db1 # only these
toolbox fleet --list              # the last known state; contacts nobody
toolbox @tag:web disk --check     # any check or list on every host with a tag
```

One row per machine: its worst health state, the number of problems, when it was
last asked and last answered, its tags and your note. The pane on the right lists
what is wrong there.

| Key                             | What it does                                                             |
| ------------------------------- | ------------------------------------------------------------------------ |
| <kbd>Enter</kbd> / <kbd>o</kbd> | open the toolbox on that machine; quitting it brings you back            |
| <kbd>R</kbd> / <kbd>c</kbd>     | ask all hosts, or the shown ones during a search / only the selected one |
| <kbd>a</kbd>                    | add a host from `~/.ssh/config`, or type a name                          |
| <kbd>e</kbd> / <kbd>d</kbd>     | change its tags and note / take it off the list                          |
| <kbd>/</kbd>                    | search names, states and notes; `tag:web` shows one tag                  |

- The list is `hosts.conf` in the toolbox folder: `name|tags|note`, one host per
  line. It holds no address, user or key: those stay in `~/.ssh/config`.
- **Tags in `~/.ssh/config`** count too: a comment `# tags: web prod` directly above
  a `Host` line, as <kbd>t</kbd> in the `ssh` tool writes it. `fleet` only reads them.
  - A machine that only has such a tag joins when its tag is asked for (`--check tag:web`,
    `@tag:web`, or a search for `tag:web`), never a plain `--check`, `R` on the whole
    list or `@tag:all`. <kbd>a</kbd> puts it on the list for good.
  - Where `hosts.conf` lists the machine, its tags there are the ones that count.
  - The list, the pane and `--list` say which tags come from `~/.ssh/config`.
  - `Host` patterns such as `*.example.com` are never machines. Of several names on one
    `Host` line the first is used, or the one on your `prod=` list.
- A check never asks for a password, so it needs a key or an agent, and a host
  key you have accepted before. A host that does not answer is critical; one that
  answers but cannot run the toolbox is unknown, with the reason.
- `FLEET_TMO=90` is the number of seconds one host may take.

## `updates`: pending package updates

```sh
toolbox updates                   # open the update manager
toolbox updates --list            # everything as text; changes nothing
toolbox updates --check           # for cron: security, pending, reboot, lists
toolbox updates upgrade-security --yes
```

Works with apt, dnf, yum, apk, pacman, zypper, brew, winget, scoop and choco.
It never removes another package to upgrade one, and says "unknown" when a
manager or a repository did not answer.
Four sheets: what is pending (security updates first), what is held, what was
installed and removed before, and the system: how old the package lists are,
whether a restart is needed, automatic updates, caches and orphans.

| Key                                                 | What it does                                                    |
| --------------------------------------------------- | --------------------------------------------------------------- |
| <kbd>Enter</kbd> / <kbd>L</kbd>                     | details of the package / its changelog                          |
| <kbd>u</kbd> / <kbd>U</kbd> / <kbd>S</kbd>          | upgrade the selected or marked / everything / security only     |
| <kbd>H</kbd>                                        | hold a package at its version, or release it                    |
| <kbd>F</kbd>                                        | download the package lists (nothing is installed)               |
| <kbd>d</kbd> / <kbd>O</kbd>                         | remove packages nothing needs any more / clean caches in `disk` |
| <kbd>Space</kbd> / <kbd>a</kbd>                     | mark one / all shown                                            |

- The numbers are as new as the package lists. The tool never downloads them by
  itself; it says how old they are, and `F` gets new ones.
- Every change lists the packages and asks first. When the SSH server, the
  kernel, the init system, sudo or the network is among them, it says so.
- Held packages are never upgraded. Changed config files are kept.
- Security marks exist for apt, dnf, yum and zypper only; for the others the tool
  says that they do not tell.
- Arch: only everything at once, single upgrades are not supported there.

## `dns`: zones, records and what the world sees

```sh
toolbox dns                                   # open the sheets; no provider is asked yet
toolbox dns --list ZONES                      # the zones of every provider that has a key
toolbox dns --list example.com                # the records of one zone
toolbox dns add example.com www A 203.0.113.7
toolbox dns edit example.com www A 203.0.113.7 203.0.113.8
DNS_ZONES="example.com" toolbox dns --check   # for cron: name servers, SPF, DMARC, MX
```

Five sheets: zones, the records of the open zone, checks, the resolvers on this machine
(BIND, Unbound, dnsmasq, Pi-hole, systemd-resolved), and the history of changes.

| Key                         | What it does                                                          |
| --------------------------- | --------------------------------------------------------------------- |
| <kbd>Enter</kbd>            | read a provider's zones / open a zone / edit a record                 |
| <kbd>i</kbd> / <kbd>e</kbd> | add a record (with presets for mail and CAA) / edit it                |
| <kbd>d</kbd> / <kbd>C</kbd> | delete / duplicate                                                    |
| <kbd>U</kbd>                | undo the last change                                                  |
| <kbd>T</kbd>                | ask its name servers and two public resolvers; mail settings          |
| <kbd>D</kbd> / <kbd>I</kbd> | export the zone as a BIND file / import one (it only adds)            |
| <kbd>y</kbd>                | copy the value                                                        |

- **Providers:** Cloudflare, DigitalOcean, GoDaddy, Linode, Vultr, Porkbun and Route 53 (with
  the `aws` command). Namecheap is only shown, since its API replaces a whole zone at once.
- **Keys** are the ones the `ssl` tool saves for wildcard certificates. They are never shown.
- **A change is read back.** You see old and new first. The zone is read again before the
  change (it stops when somebody changed the record meanwhile) and after it. "Not confirmed"
  means the provider gave no clear answer: look at the zone before you try again.
- **Not every type everywhere:** SRV at GoDaddy and Linode, and CAA at GoDaddy, are only shown. A
  TTL outside the provider's limits is refused before anything is sent.
- **Import** checks the whole file first: a line that is there twice is used once, and a CNAME
  beside another record of the same name stops it before the first change.
- Undoing a Cloudflare delete brings comment and tags back; the record gets a new id.
- Two zones of one name at a provider: write `PROVIDER/ID:ZONE`; the message names the choices.
- Deleting an NS, MX or main record, and changing a name your SSH hosts use, asks for the name.
- **Who is asked:** the checks and the zone list use dns.google and cloudflare-dns.com, so the
  zone names go there, except private zones and names such as `.local` or `.internal`. Opening
  the tool and a plain `--list` contact nobody.
- The checks also open one connection to port 25 of each mail server of the zone; nothing is sent.
  "Not reachable from here" is no finding: many networks block outgoing port 25.
- **Zone files of BIND:** LOCAL and `--check local` run `named-checkzone` on the primary zones of
  this machine and say what is wrong in a file. Reverse zones are listed only when something is.
- "Served elsewhere" means the domain uses other name servers: changes have no effect.

## `secrets`: env files, keys and what leaked

```sh
toolbox secrets folder-add ~/projects --yes    # nothing is read before a folder is on the list
toolbox secrets                                # open the sheets
toolbox secrets --list                         # names, modes, leaks and age; never a value
pass show db | toolbox secrets edit ~/projects/shop/.env DB_PASSWORD --yes
toolbox secrets encrypt ~/projects/shop/.env age1… --yes
toolbox secrets --check                        # for cron: secrets in git, open modes, leaks
```

Five sheets: files (env files, private keys, cloud and login files), the keys of each env file,
leaks, the age of each secret, and the programs that store secrets.

| Key                         | What it does                                                            |
| --------------------------- | ----------------------------------------------------------------------- |
| <kbd>Enter</kbd>            | the keys of an env file / edit a value                                  |
| <kbd>i</kbd>                | add a folder to search; on KEYS a key                                   |
| <kbd>e</kbd> / <kbd>d</kbd> | edit a value (typed hidden) / remove a key, or a folder from the list   |
| <kbd>v</kbd> / <kbd>y</kbd> | reveal / copy one value, after a question                               |
| <kbd>m</kbd>                | note above a key that it was rotated today                              |
| <kbd>x</kbd>                | set mode 600                                                            |
| <kbd>z</kbd>                | encrypt with age or sops / decrypt                                      |
| <kbd>U</kbd> / <kbd>c</kbd> | put an older copy of an env file back / delete all copies               |
| <kbd>T</kbd>                | search every commit with gitleaks or trufflehog (LEAKS)                 |

- **Values stay hidden.** Lists, JSON, checks, the action log and the leaks show names, lines and
  kinds. Only <kbd>v</kbd> and <kbd>y</kbd> give one value out, after a question.
- **What it finds out:** files that git tracks or does not ignore, files every user can read, the
  same secret in two places, placeholders, keys that `.env.example` has and `.env` lacks,
  tokens in tracked files and in your shell history.
- **An edit changes one value** and no other byte. It stops when the file changed since it was
  read, and keeps a copy (mode 600, the last five) in `tools/secrets/backups/`. The copies hold old
  secrets in plain text: <kbd>c</kbd> deletes them.
- A value that programs would read in different ways (a `'` beside a `"`) is refused: write it in an
  editor.
- **Encryption** takes public keys only. The result is decrypted and compared; only then are you asked
  whether the plain file goes. Deleting is not wiping: a disk or a backup may still hold it.
- **Links** that lead out of your folders are listed, not read and not changed.
- On Windows modes mean little, so they are not judged, and `fix-mode` says so.
- The built-in search knows common tokens only. <kbd>T</kbd> is the thorough one.

## `k8s`: Kubernetes contexts, workloads, pods and nodes

```sh
toolbox k8s                                   # open the sheets; no cluster is asked yet
toolbox k8s --list .                          # everything in kubectl's current context
toolbox k8s --list staging shop               # one namespace of another context
toolbox k8s restart shop/deploy/web --yes     # rollout restart
toolbox k8s forward shop/svc/web 8080:80 --yes
K8S_CONTEXT=staging toolbox k8s --check       # for cron: broken nodes, workloads and pods
```

Seven sheets: contexts (and namespaces), workloads, pods, services with ingresses, nodes, events,
and your port forwards.

| Key                         | What it does                                                                  |
| --------------------------- | ----------------------------------------------------------------------------- |
| <kbd>Enter</kbd>            | use a context or namespace / logs / describe                                  |
| <kbd>X</kbd>                | use a context, and make it kubectl's own if you say yes                       |
| <kbd>n</kbd>                | choose the namespace, `*` for all                                             |
| <kbd>L</kbd> / <kbd>e</kbd> | logs (follow with <kbd>f</kbd>, or of the run before) / a shell               |
| <kbd>v</kbd>                | describe, with the values of variables hidden                                 |
| <kbd>R</kbd> / <kbd>x</kbd> | rollout restart / scale                                                       |
| <kbd>f</kbd>                | open a port of a pod, workload or service on 127.0.0.1                        |
| <kbd>t</kbd>                | cordon or uncordon a node / stop or start a forward                           |
| <kbd>d</kbd>                | delete (you type the name) / drain a node / forget a forward                  |

- **The cluster is always named.** Every command carries the context and the namespace, so a
  switch in another terminal cannot send a change to the wrong cluster. Choosing a context here
  does not change kubectl's own, unless you answer yes to that question.
- **Production:** a context or cluster whose name contains `prod`, or matches the patterns in the
  settings, colors the header, and every change wants the context's name typed.
- **"Not allowed" is not "none".** What your login may not list is shown as that.
- **Deleting** shows what goes with it: what a namespace holds, the pods of a workload, volume
  claims. The object is read again first; if it was replaced meanwhile, nothing happens.
- **Draining** lists the pods. Losing emptyDir data and deleting pods that nothing makes again
  are two questions of their own, asked before anything changes, and never covered by `--yes`.
- **Port forwards** stay open when you leave the tool, for this machine only.
- Secrets are never shown. Logs are shown as the program wrote them.
- `K8S_CONTEXT`, `K8S_NAMESPACE` and `KUBECONFIG` choose the cluster for the commands above.

## `vm`: virtual machines and system containers

```sh
toolbox vm                                    # open the sheets
toolbox vm --list                             # every guest of every hypervisor here
toolbox vm stop web --yes                     # asks the guest to shut down, waits, says if it did not
toolbox vm snapshot web before-upgrade --yes
toolbox vm resize proxmox:101 4 8G --yes      # "same" keeps a value: resize web same 8G
toolbox vm --check                            # for cron: crashed guests, full pools, overcommit
```

Five sheets: guests, snapshots, storage (pools and volumes), networks, and the host: what the running
guests may use against what there is. libvirt, Proxmox, LXD, Incus, Podman, Multipass and Hyper-V are
read at the same time; one that does not answer never hides the others.

| Key                         | What it does                                                            |
| --------------------------- | ----------------------------------------------------------------------- |
| <kbd>Enter</kbd>            | console of a running guest, else its definition                         |
| <kbd>t</kbd> / <kbd>R</kbd> | start or shut down / reboot                                             |
| <kbd>K</kbd>                | force off, like pulling the plug (you type the name)                    |
| <kbd>i</kbd>                | take a snapshot, or clone the guest                                     |
| <kbd>U</kbd>                | go back to a snapshot (says what is lost; you type the name)            |
| <kbd>x</kbd> / <kbd>A</kbd> | change CPUs and memory / start with the host                            |
| <kbd>e</kbd> / <kbd>v</kbd> | edit / view the definition, with passwords hidden                       |
| <kbd>d</kbd>                | delete a snapshot, or a guest (you type the name)                       |

- **Two guests of one name:** write `BACKEND:NAME` or the id, such as `proxmox:101`.
- **Disks are a second question.** `--yes` does not answer it; `toolbox vm delete web disks` does.
  Proxmox, LXD, Incus and Multipass cannot keep the disks of a deleted guest: a no deletes nothing.
  Hyper-V keeps the files and the tool lists them. With libvirt a disk that another guest uses, or
  that other disks are built on, always stays.
- **Your own SSH session:** a guest that you come from, or that you are in, is named before it is
  shut down, and you type its name.
- **Resizing** is refused above what the host has, and says when it takes effect.
- **Editing** works for libvirt, LXD, Incus and Proxmox. The old definition is kept in
  `tools/vm/backups/` (mode 600): it can hold passwords.
- **Proxmox** needs root (`sudo toolbox vm`), Hyper-V an administrator or a member of Hyper-V
  Administrators. Nothing asks for more rights by itself.
- **Podman** has no snapshots, and lists the containers of the user who asks.
- Not here: new guests from an ISO. WSL is in `wsl`, Docker in `docker`.
- `LIBVIRT_DEFAULT_URI` chooses another libvirt host, `VM_WAIT` how many seconds a guest gets to shut down.

## `mail`: the queue, settings, sending domains and log

```sh
toolbox mail                                  # open the sheets
toolbox mail --list                           # queue, settings, log as text; asks no DNS
toolbox mail hold 4k0wgb6ykcz4x21B            # also: release, retry, delete
toolbox mail delete-sender news@example.com --confirm 42
toolbox mail test me@example.org              # send one and follow it in the log
MAIL_DOMAINS="example.com" toolbox mail --check   # for cron, with SPF, DKIM, DMARC and PTR
```

Four sheets for the Postfix or Exim of this machine: the queue, grouped by the reason a mail waits;
the settings that matter and those that differ from the default; the sending domains with
OpenDKIM; and the log per hour with the top senders.

| Key                         | What it does                                                          |
| --------------------------- | --------------------------------------------------------------------- |
| <kbd>v</kbd> / <kbd>Enter</kbd> | show the headers and the start of a mail (it is private)          |
| <kbd>R</kbd>                | deliver now: this mail, the marked ones or the whole queue            |
| <kbd>t</kbd>                | hold / release                                                        |
| <kbd>d</kbd>                | delete: one, the marked, or all of one sender                         |
| <kbd>Space</kbd> / <kbd>a</kbd> | mark / mark all                                                   |
| <kbd>w</kbd>                | group by reason, domain, sender or not at all                         |
| <kbd>T</kbd>                | send a test mail and follow it in the log                             |
| <kbd>L</kbd>                | the log, or the lines of the selected mail                            |
| <kbd>x</kbd>                | ask blacklists about this server; on a hit, where to be removed       |
| <kbd>O</kbd> / <kbd>S</kbd> / <kbd>y</kbd> | the `dns` tool / read as root / copy                   |

- **Deleting** wants the id of one mail typed, or the number for several. The queue is read again
  first: mail that came in later stays, and so does a mail that got the id of an older one.
- **Open relay** is judged from the settings ("looks open", "looks wide"). Nothing is sent and no
  other server is asked. Tables that were not read are named.
- **Who is asked:** the list and a plain `--check` ask nobody. The DOMAINS sheet asks DNS about your
  domains, through the `dns` tool. Blacklists are asked only after you say yes, and only about the
  public address of this server (`MAIL_IP` names it behind NAT).
- Blacklists do not answer big public resolvers. That is shown as "no answer", never as "not
  listed" or "listed".
- Passwords in settings are hidden, and tables are shown by their path only. Lists show addresses but no
  subject and no text of a mail.
- Changes need root (`sudo`). Exim shows its queue to root and its own group only: <kbd>S</kbd>.
- Variables: `MAIL_MTA` (when Postfix and Exim are both there), `MAIL_LOG`, `MAIL_IP`, `MAIL_DOMAINS`,
  `MAIL_SELECTORS`, `MAIL_BLACKLIST=1`, `MAIL_BLACKLISTS`.
- macOS keeps the log of its Postfix in the system log: use the `logs` tool there.

## `queues`: RabbitMQ, Kafka, NATS and Redis streams

```sh
toolbox queues                                         # open the sheets
QUEUES_CONTAINERS='shop-*' toolbox queues --list       # only these containers
toolbox queues create shop-rabbit orders / --yes       # a queue, in the vhost /
toolbox queues purge shop-rabbit orders --confirm orders
toolbox queues reset shop-kafka billing orders earliest --yes --confirm billing
toolbox queues --check                                 # for cron: what piles up, what nobody reads
```

It finds brokers in `docker ps` and on the usual ports of this machine. Four sheets: brokers, queues
(with topics and streams), consumers with their lag, users and vhosts.

| Key                         | What it does                                                            |
| --------------------------- | ----------------------------------------------------------------------- |
| <kbd>Enter</kbd> / <kbd>v</kbd> | everything about it: bindings, partitions, members                  |
| <kbd>D</kbd>                | look at up to 100 messages; none is taken                               |
| <kbd>i</kbd>                | a new queue, topic or stream on the selected broker                     |
| <kbd>c</kbd> / <kbd>d</kbd> | purge / delete (you type the name, the depth is shown)                  |
| <kbd>x</kbd>                | set a Kafka group to another offset                                     |
| <kbd>y</kbd>                | copy the name                                                           |

- **Rates** (in and out a second) need two readings. The second one follows by itself on the screen;
  `--list` does not have them.
- **Looking at messages** commits nothing and uses no consumer group. RabbitMQ is the exception: it can
  only take messages out and put them back. They are marked as delivered before and may change their
  order, so the tool says so and asks.
- **Purging and deleting** read the broker once more after you typed the name, and stop when the number
  of readers has changed. What belongs to the broker itself (`amq.*`, `__consumer_offsets`) is refused.
- **Resetting offsets** shows Kafka's own plan first, asks twice, and works only while the group has no
  members.
- **Logins** come from the variables the programs use, and are never shown or put on a command line:
  `RABBITMQADMIN_USERNAME` and `RABBITMQADMIN_PASSWORD`, `REDISCLI_AUTH`, `NATS_USER` and
  `NATS_PASSWORD` (or `NATS_TOKEN`). For Kafka `QUEUES_KAFKA_CONFIG` names a properties file.
- **Which brokers:** `QUEUES_CONTAINERS` takes name patterns (or `none`), `QUEUES_HOST=0` leaves this
  machine out, `QUEUES_KAFKA=host:9092` and `NATS_URL` lead to brokers elsewhere.
- The NATS image has no client. Install `nats` and publish the port, or run a `natsio/nats-box`
  container beside it.
- Without the management API, RabbitMQ has no rates, no peek and no new queues here.
- Not tried on real systems yet: clusters, Kafka with a login, macOS.

## `cloud`: instances, storage and cost at your providers

```sh
toolbox cloud                                 # open the sheets; no provider is asked yet
toolbox cloud --list                          # the providers and profiles that have a login here
toolbox cloud --list aws:work instances       # one sheet of one profile, in its own region
toolbox cloud --list aws:work@all             # every region, slower
toolbox cloud stop gcloud web-1 --confirm web-1
CLOUD_TARGETS="aws:work hetzner" toolbox cloud --check   # for cron: open ports, public buckets, old keys
```

AWS, Google Cloud, Azure, DigitalOcean, Hetzner, Oracle Cloud, Linode, Vultr, Scaleway, OpenStack
(OVHcloud and others) and Alibaba Cloud, each through its own program and the login that program
saved. Six sheets: providers, instances, network, storage, cost, identity.

| Key                         | What it does                                                          |
| --------------------------- | --------------------------------------------------------------------- |
| <kbd>Enter</kbd>            | use a profile / start or stop an instance / read a cost               |
| <kbd>t</kbd> / <kbd>R</kbd> | start or stop / reboot                                                |
| <kbd>n</kbd> / <kbd>A</kbd> | another region / all regions and back                                 |
| <kbd>y</kbd>                | copy the address, or the id                                           |
| <kbd>O</kbd>                | open the `dns`, `ssh` or `firewall` tool                              |

- **A target** is `PROVIDER[:PROFILE][@REGION]`, and it always stands in the header. Every command
  names it, so a switch in another terminal changes nothing here. Names that look like production
  (your `prod=` patterns, or `prod` in the name) are red and have to be typed before a change.
- **Nobody is asked** before you open a sheet or name a target. Keys and tokens are never shown.
- **Only start, stop and reboot.** Before a stop you read what it costs or loses at that provider: an
  address that changes, a local disk that is emptied, a machine that is still billed. Azure's stop is
  *deallocate*, the one that ends the bill. Your own machine, and the one you come from with SSH, are
  named, and you type the name.
- **Network** marks databases and admin ports that are open to the whole internet.
- **Storage** marks public buckets and volumes that nothing uses. For Linode the backups of each
  Linode are listed too, with those that failed, and how many Linodes have none (25 are asked at most).
- **Cost:** AWS bills each question to Cost Explorer (0.01 USD), so the tool asks first; without the
  screen set `CLOUD_PAID=1`. Google Cloud, Hetzner and OpenStack have no command for it.
- **"Not allowed" is not "none".** What could not be read, or not completely, has its own line.
- Other settings: `CLOUD_TARGET` (opened first), `CLOUD_BUCKETS` (25, how many are looked at),
  `CLOUD_KEY_DAYS` (365).
- The tool was tested with the real programs against test servers that play the providers, not with
  real accounts. Compare the first lists with the provider's own page.

## `map`: how the machine is wired

```sh
toolbox map                       # open the map
toolbox map --list                # every chain as a tree
toolbox map --check               # for cron: upstream, exposed, certificate, backup, dns
toolbox map --dot | dot -Tsvg > map.svg   # a diagram, with Graphviz
```

Four sheets: the sites with everything behind them, the listening ports (who reaches them,
what they serve), the orphans, and which tools were read.

| Key              | What it does                                  |
| ---------------- | --------------------------------------------- |
| <kbd>Enter</kbd> | the whole chain of a row                      |
| <kbd>O</kbd>     | open the tool the row belongs to, on that row |
| <kbd>x</kbd>     | the map as Graphviz text                      |

- It changes nothing. It asks `nginx`, `proxy`, `ports`, `docker`, `services`, `db`, `ssl`, `hosts`,
  `firewall` and `backup`, and joins what they say. Run it as root to see every program.
- An orphan is a site whose target nobody listens on, a port that the network reaches with
  nothing in front, a certificate no site uses, a database without a backup job, or a
  name that resolves elsewhere.
- Ports that are meant to be open go into `MAP_DIRECT` (`22 80 443`). Behind NAT or a CDN,
  put the public addresses into `MAP_ADDR`, or names are not judged.
- Sites come from nginx, Apache, Caddy, HAProxy and Traefik on this machine, not from a proxy in a
  container. A HAProxy frontend with several backends is one row: which name goes to which backend is
  not worked out.
- Which database a program uses is read from its open connections; for containers it says
  "can reach" when both are on one Docker network.

## `metrics`: what the machine did over time

```sh
toolbox metrics                   # open the metrics sheets
toolbox metrics record-on --yes   # record from now on (also: record-off)
toolbox metrics --top 03:12       # which programs were busy then
toolbox metrics --csv cpu.busy 7d # for a spreadsheet; --csv alone names the series
toolbox metrics --prom FILE       # text format for the Prometheus node exporter
toolbox metrics --check           # for cron: recorder, disk, cpu, memory, steal
```

Seven sheets: now, the last day, week and month, the forecast of every volume, the
busiest programs, and the recorder.

| Key                         | What it does                                              |
| --------------------------- | --------------------------------------------------------- |
| <kbd>t</kbd> / <kbd>e</kbd> | recorder on or off / how often it records                 |
| <kbd>T</kbd>                | what was running at a time (<kbd>w</kbd> in `proc`)       |
| <kbd>Enter</kbd>            | every value of a row, or the programs of that minute      |
| <kbd>x</kbd>                | export CSV                                                |

- Nothing runs in the background: cron or Task Scheduler takes one sample a minute
  (every 5 minutes on Windows, where one takes seconds).
- Single samples stay 2 days, 5-minute averages 14 days, hourly ones 400 days
  (`MET_RAW`, `MET_FINE`, `MET_KEEP`).
- The forecast is a straight line through at most 14 days. An uneven volume says so,
  and never raises an alarm. `health` shows it next to the disk space.
- Only the 5 busiest and the 5 largest programs are kept, by name. Arguments are never
  kept: they can hold passwords. A program that lived between two samples is not seen.

## `proxy`: Apache, Caddy, HAProxy, Traefik and php-fpm

```sh
toolbox proxy                     # open the proxy sheets; X shows the next proxy
toolbox proxy --check             # for cron: service, config test, servers, php-fpm pools
PROXY_BACKEND=caddy toolbox proxy add shop proxy http://127.0.0.1:3000 shop.example.com 443
toolbox proxy disable old.example.com --yes
toolbox proxy server app/web2 drain          # HAProxy: finish its sessions, send no new ones
```

What the `nginx` tool does for nginx, for the other proxies. Six sheets: sites, the
servers behind them, config files, logs, the service, and the php-fpm pools.

| Key                             | What it does                                                          |
| ------------------------------- | --------------------------------------------------------------------- |
| <kbd>X</kbd>                    | the next proxy that is installed                                      |
| <kbd>t</kbd>                    | a site on or off; a HAProxy server drain, maint or ready; the service |
| <kbd>i</kbd> / <kbd>I</kbd>     | a new site (static, proxy, redirect, PHP) / import a file you have    |
| <kbd>C</kbd> <kbd>n</kbd> <kbd>d</kbd> | copy, rename or remove a site                                  |
| <kbd>w</kbd>                    | the weight of a HAProxy server                                        |
| <kbd>e</kbd> / <kbd>v</kbd>     | edit / view, with secrets as `***`                                    |
| <kbd>L</kbd> / <kbd>x</kbd>     | logs / empty a log                                                    |
| <kbd>T</kbd> / <kbd>R</kbd>     | the proxy's own config test / test, then reload                       |
| <kbd>U</kbd>                    | put a backup back, also of a removed site                             |

- **A broken change does not stay.** The old file is copied, the proxy's own test runs
  (`apachectl configtest`, `caddy validate`, `haproxy -c`, `php-fpm -t`), and it reloads
  only when that passes. Then the tool looks whether the proxy still runs and took the
  change. Else the old file is back (and the proxy started again if it had stopped), and you
  can edit your text again. The same happens when the terminal closes in the middle.
- A new port that another program already uses is refused before the reload.
- When the proxy runs on but no new process comes up, the tested change stays and the tool says
  "not confirmed": it may still wait for old connections. Its log (L) tells.
- As root it writes only where nobody but root can change the way to the file. If `/etc/caddy`
  or `/var/log/caddy` belongs to `caddy`, it says so and changes nothing: give the folder to
  root (Caddy only has to read its config), or run the toolbox as that user.
- When switching a file off also switches other sites off, they are named and asked about;
  `--yes` alone does not agree to that.
- Traefik has no config test. The tool asks its API what became of the file and takes it
  back when a router is refused. Without the API it says that nothing was checked.
  Traefik's routers can be on another port: `TRAEFIK_API=127.0.0.1:8090`.
- Drain, maint, ready and weights last until HAProxy is reloaded. The last ready server
  of a backend wants the name of the backend typed. The socket needs `level admin`.
- How a site is switched off depends on the proxy: Apache's link in `sites-enabled` or
  the ending `.disabled`, Traefik's `.disabled`, HAProxy's word `disabled`. A Caddy site
  gets `#~` in front of its lines.
- HAProxy and Traefik get proxy and redirect sites only: they serve no files.
- How busy a php-fpm pool is shows when it has `pm.status_path`.
- A proxy in a container is only named here (the `docker` tool manages it). Traefik in
  one still shows its routers when its API has a port on this machine.
- Windows: Apache, Caddy and Traefik; there is no HAProxy or php-fpm.

## `security`: hardening score, bans and sshd

```sh
toolbox security                  # open the security sheets
toolbox security --check          # for cron: score, sshd, jails, new SUID programs, denials
toolbox security ban 203.0.113.7
toolbox security jail-on nginx-http-auth '/srv/nginx/logs/*error.log'   # its log is elsewhere
toolbox security sshd-set passwordauthentication no
toolbox security keep             # after a new login worked: keep the sshd change
```

Six sheets: the score with every check behind it, bans, sshd, SELinux / AppArmor,
files, and the audit rules.

| Key                             | What it does                                                               |
| ------------------------------- | -------------------------------------------------------------------------- |
| <kbd>x</kbd> / <kbd>O</kbd>     | fix this one finding / open the tool that owns it                          |
| <kbd>i</kbd> / <kbd>d</kbd>     | ban an address, never ban one, new jail / unban, or take a setting back    |
| <kbd>t</kbd> / <kbd>e</kbd>     | a jail, SELinux or an AppArmor profile on or off / edit a value or a limit |
| <kbd>R</kbd> / <kbd>A</kbd>     | scan the files, or run AIDE, rkhunter, chkrootkit / accept the SUID files  |
| <kbd>T</kbd> / <kbd>U</kbd>     | test the settings of sshd and fail2ban / restore a backup                  |
| <kbd>L</kbd> / <kbd>v</kbd>     | the ban log or the audit log / the raw output                              |

- **You cannot lock yourself out easily.** A change of sshd is refused when your
  account could not log in again with it, it is tested first, and it undoes itself
  after a minute unless you keep it. Your open session stays either way, so try a
  second login before you answer.
- Your own address, this machine and the allow-list are never banned.
- Bans show since when they are in force, and the country when a database on this machine
  (`mmdblookup` with `GeoLite2-Country.mmdb`, or `geoiplookup`) or CrowdSec knows it.
- A jail needs a log to read. When fail2ban finds none (nginx is not installed, or runs
  in Docker), the tool says so before it asks, with the place it looked at. Give the
  path in the field "log" of the jail, or after the name with `jail-on`.
- Only one finding is fixed at a time, and each fix is shown before it runs.
- The score only counts what could be looked at; without root much is unknown, and
  the tool says so. A high score is no proof that a machine is safe.
- The first file scan accepts the SUID programs that packages brought. Later ones
  are "new" until you accept them.
- SELinux goes back to permissive after a minute too, unless you keep it.
- Changes are Linux only. Windows shows Defender, firewall, UAC, Remote Desktop,
  BitLocker and more; macOS shows Gatekeeper, SIP, FileVault and the firewall.

## `storage`: disks, RAID, volumes, mounts and shares

```sh
toolbox storage                   # open the storage sheets
toolbox storage --check           # for cron: disks, arrays, scrubs, mounts, shares
toolbox storage fstab-add /dev/sdb1 /srv/data
toolbox storage extend vg0/data +20G --yes
```

Seven sheets: devices, SMART, RAID, LVM, mounts, I/O (live) and shares.

| Key                             | What it does                                                             |
| ------------------------------- | ------------------------------------------------------------------------ |
| <kbd>Enter</kbd> / <kbd>v</kbd> | what the row offers / the raw output behind the sheet                    |
| <kbd>t</kbd>                    | mount or unmount; says who uses it when it is busy                       |
| <kbd>i</kbd>                    | new fstab line, volume, snapshot or NFS mount                            |
| <kbd>e</kbd> / <kbd>d</kbd>     | edit an fstab line / remove an fstab line or a snapshot                  |
| <kbd>x</kbd>                    | extend a volume and its file system, or grow a partition into free space |
| <kbd>R</kbd> / <kbd>c</kbd>     | start or stop a RAID check or scrub / trim an SSD                        |
| <kbd>T</kbd> / <kbd>U</kbd>     | self-test of a disk, test of `/etc/fstab` / restore a backup of it       |

- A disk can call itself healthy while it dies. The tool also remembers the error
  counters and warns when one **rises**; an old, steady number is only shown.
- A new fstab line is tested and mounted at once. If it does not mount, it is taken
  out again. New lines use the UUID and `nofail`, so a missing disk does not stop
  the start.
- Mount options are a choice: usual, no access times, read-only, no programs, can be unplugged
  (systemd), compressed (btrfs), or typed by hand. The line to be written is shown below the
  choice. NFS lines wait for the network; on FAT, exFAT and NTFS the files belong to you. In an
  edit the choice is added to what the line has.
- A line for `/`, `/boot`, `/usr` and the like needs the mount point typed.
- Not offered, on purpose: partitioning, `mkfs`, shrinking, removing volumes and
  taking disks out of an array.
- Changes are Linux only. Windows shows disks, Storage Spaces, volumes and shares;
  macOS shows disks, volumes and mounts.

## `system`: hostname, clock, kernel, swap and restarts

```sh
toolbox system                    # open the machine's sheets
toolbox system --check            # for cron: clock, restart, swap, temperature
toolbox system timezone Europe/Berlin
toolbox system sysctl vm.swappiness 10
toolbox system reboot 23:30 --confirm web1
```

Seven sheets: identity, time, kernel, limits, swap, hardware and power.

| Key                             | What it does                                                          |
| ------------------------------- | --------------------------------------------------------------------- |
| <kbd>Enter</kbd> / <kbd>v</kbd> | what the row offers / the raw output behind the sheet                 |
| <kbd>e</kbd>                    | change the hostname, the time zone or a kernel value                  |
| <kbd>i</kbd>                    | add a kernel value, a login limit or a swap file                      |
| <kbd>d</kbd> / <kbd>U</kbd>     | remove what the tool wrote / restore a backup                         |
| <kbd>t</kbd> / <kbd>T</kbd>     | NTP or a swap device on and off / test the clock, order of the files  |
| <kbd>c</kbd>                    | remove old kernels, never the running one or anything newer           |
| <kbd>R</kbd>                    | restart or shut down, now or later; cancel a scheduled one            |

- Kernel values go to `/etc/sysctl.d/90-toolbox.conf`, so they are there after a
  restart. Your own files are not touched.
- A `net.*` value can cut your connection: it undoes itself after 60 seconds
  unless you say that you are still there.
- Swap is not switched off when its content does not fit into memory.
- A restart needs the hostname typed.
- Changing kernel values, limits, swap and kernels is Linux only. Windows and
  macOS show what they tell, and can change the hostname, time zone and power.

## Add your own

From the toolbox folder (your checkout, or `~/.local/share/cli-toolbox`):

```sh
mkdir -p tools/mytool
printf 'name=My Tool\ndesc=What it does\nentry=run.sh\ngroup=dev\n' > tools/mytool/tool.conf
# write tools/mytool/run.sh, then:
chmod +x tools/mytool/run.sh
./cli.sh list               # it appears immediately
./cli.sh mytool             # and runs
```

See [CONTRIBUTING.md](../CONTRIBUTING.md) for the full guide and
[DESIGN.md](../DESIGN.md) for the shared UI every tool uses.

## What each tool needs

`toolbox doctor` checks this list on your machine: what each tool found and what is
missing. The toolbox itself needs only Bash. Each extra below is needed for one tool or feature only:

**Optional extras**, each needed for one feature only:

- `git`: for `toolbox update`.
- `curl` + `tar`: for the bootstrap when git is absent.
- `npm` (with `node`): for installing coding agents with the `agents` tool.
- `pm2` (`npm install -g pm2`) or `supervisorctl` (the package `supervisor`), `sudo` for the apps of other users: for the `apps` tool.
- `docker` (and its compose plugin), `trivy` or `grype` to scan an image: for the `docker` tool.
- `nginx` (and `sudo` for a system install; `openssl` for certificates, `curl` to ask a site): for the `nginx` tool.
- `certbot` or `acme.sh` (the `ssl` tool can install acme.sh), plus `openssl` for expiry dates: for the `ssl` tool.
- The OpenSSH client (`ssh`, `ssh-keygen`, `ssh-add`): for the `ssh` tool.
- `systemctl`, `rc-service`, `service`, `launchctl` or `sc.exe` (and `sudo` for system services): for the `services` tool.
- `ss`, `netstat` or `lsof` (Windows: the built-in `netstat` and `tasklist`; `sudo` to see other users' sockets), and `tcpdump` to record packets: for the `ports` tool.
- `awk` (every system has one; `sudo` on Linux and macOS, an elevated Git Bash on Windows, to write the system file; `curl` or `wget` to import a list from a URL, `curl` to refresh one; `ssh` to copy a group to other machines; `dig` or `nslookup` to check names against DNS): for the `hosts` tool.
- `df`, `du`, `find`, `ls`, `cksum`, `cmp` and `tar` (every system has them; `gio`, `trash-put`, `trash` or PowerShell for the trash; `zip` / `unzip` or bsdtar — Windows' own `tar.exe`, macOS `tar` — for `.zip` archives): for the `disk` tool.
- `crontab` (cronie, cron or busybox crond), `systemctl` for timers, `launchctl` (macOS) or Windows `schtasks` (built in): for the `cron` tool.
- `ufw`, `firewall-cmd`, `nft` or `iptables` (`sudo` to read and change the rules; macOS `pfctl` and Windows `netsh`: built in, an elevated Git Bash for Windows changes): for the `firewall` tool.
- `useradd`/`usermod` (shadow) or BusyBox `adduser`, `sudo` and `visudo` (Linux); `dscl`/`sysadminctl` (macOS); `net.exe` (Windows): for the `users` tool. Changes need root (sudo) or an elevated Git Bash.
- `ps` and `/proc` (Linux), `ps`, `sysctl` and `vm_stat` (macOS), or
  `powershell.exe` (Windows; `tasklist.exe` alone gives a reduced view):
  for the `proc` tool. `sudo` to act on other users' processes.
- `ping` and `nslookup` (or `dig`), `traceroute`/`tracepath` (`tracert` on Windows) and `curl` for HTTP checks: for the `net` tool; `tcpdump` (captures) and `iperf3` (throughput) are optional. Nothing else is needed; `ip` or `ifconfig` reads the interfaces (`ipconfig` on Windows).
- Nothing extra for `env`. It uses whatever version managers it finds (nvm, fnm, volta,
  nvm-windows, pyenv, pyenv-win, uv, conda, goenv, sdkman, jenv, rbenv, rvm,
  rustup) and the OS package manager (winget, brew, apt-get, dnf, apk) for
  runtime installs. On Windows it reads the user and system PATH with `reg`.
- `git`; `gh` or `glab` for the pull request of a branch, `git-lfs` where a repository uses it: for the `git` (Repos) tool.
- `ssh`, `tar` and `gzip` here, `bash`, `tar` and `gzip` on the other machines: for the `fleet` tool and `toolbox @host`.
- One of `apt-get`, `dnf`, `yum`, `apk`, `pacman`, `zypper`, `brew`, `winget`, `scoop`, `choco` (`sudo` for changes on Linux): for the `updates` tool.
- `lsblk` and `findmnt` (every Linux has them); `smartctl` (smartmontools) for disk health, `lvs` (lvm2), `zpool`, `btrfs`, `growpart`, `fstrim`, `mount.nfs` where you use them; `sudo` for SMART, LVM and changes: for the `storage` tool.
- One of `apachectl` (or `httpd`), `caddy`, `haproxy`, `traefik`; `socat` or `nc` with `-U` for the sockets of HAProxy and php-fpm; `sudo` for changes: for the `proxy` tool.
- `sshd`, `fail2ban-client` (fail2ban) or `cscli` (CrowdSec), `aa-enforce` (apparmor-utils), `auditctl` (auditd), `aide`, `rkhunter`, `chkrootkit` where you use them; `sudo` for most checks and for changes: for the `security` tool.
- `curl`, and a provider key that the `ssl` tool saved; `dig` to ask name servers directly, `aws` for Route 53, `named-checkzone` (comes with BIND) for the zone files of a local BIND: for the `dns` tool.
- the program of each provider you use, signed in: one of `aws`, `gcloud`, `az`, `doctl`, `hcloud`, `oci`, `linode-cli`, `vultr-cli`, `scw`, `openstack`, `aliyun`: for the `cloud` tool.
- `docker`, or on this machine `rabbitmqctl`, `kafka-topics.sh`, `nats`, `redis-cli`, each for its own broker: for the `queues` tool.
- `postfix`, or `exim` (`exim4` on Debian); `opendkim` where it signs, `sudo` for changes, `curl` (through the `dns` tool) for the checks of domains: for the `mail` tool.
- one of `virsh`, `qm` / `pct`, `incus`, `lxc`, `podman`, `multipass` or Hyper-V; `virt-clone` to clone a libvirt guest, `vmconnect` for the console of a Hyper-V guest: for the `vm` tool.
- `kubectl` and a kubeconfig: for the `k8s` tool.
- `awk`; `git` to know what is tracked, `age` or `sops` to encrypt, `gitleaks` or `trufflehog` to search all commits, `pass` and `vault` where you use them: for the `secrets` tool.
- `awk` and `df`, and `crontab` or Task Scheduler (`schtasks`, `powershell`) for the recorder: for the `metrics` tool.
- Nothing extra for `system`. It uses `timedatectl`, `chronyc` or `ntpq` for the clock, `sysctl`, and `dmidecode` and `sensors` for the hardware where they are, `powershell` on Windows (`sudo` for changes).
- `curl` for HTTP checks and the notify hook, `openssl` for certificate
  checks, `docker` for container checks: for the `health` tool. Each is optional.
- `awk` (every system has one); `gzip` for rotated files, `journalctl` for the
  journal and `docker` for container logs: for the `logs` tool. `logrotate` tests and runs rotation rules.
- `curl` and `tar`; `gh` (optional) for the GitHub side: for the `runners` tool.
- `wsl.exe` (Windows only): for the `wsl` tool.
- `tar` and `gzip` for the `backup` tool; `rsync` for its snapshot mode, and
  `pg_dump`/`pg_restore`, `mysqldump` (or `mariadb-dump`), `sqlite3`, `redis-cli` (or `docker`,
  for databases in containers) for database jobs; their restore drills also use `psql`, `mysql`
  (or `mariadb`) and `redis-server`. Optional: `age` or `gpg` to encrypt, `ssh` (with `rsync`) or
  `rclone` for copies elsewhere, `restic` or `borg` as the engine of a folder job, `curl` for messages
  and Elasticsearch, `pg_dumpall` for the roles of a whole Postgres server, `mongodump` and `mongorestore`, `wsl.exe` on Windows.
- `wg` and `wg-quick` (wireguard-tools; WireGuard for Windows on Windows)
  and/or `tailscale`: for the `vpn` tool. Root (sudo) or an elevated Git
  Bash for WireGuard details and changes. It also reads `openvpn` and
  `swanctl` (strongSwan) when they are there; `qrencode` shows a new client as
  a QR code.
- `psql` / `mysql` (or `mariadb`) / `redis-cli` / `sqlite3` / `mongosh` / `sqlcmd` for the `db` tool —
  or just `docker` for database containers (it talks to them through
  `docker exec`, no client needed); `pg_dump`/`mysqldump`/`mariadb-dump` (MongoDB: `mongodump`,
  `mongorestore`) for dumps of non-container servers.
