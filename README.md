<div align="center">

# CLI Toolbox

**One command for a growing set of terminal tools.**

Drop a folder into `tools/` and it shows up: listed, searchable and one
keypress away, all in one shared terminal UI.

[![Release](https://img.shields.io/github/v/tag/i-oms/cli?sort=semver&label=release&color=3b82f6)](https://github.com/i-oms/cli/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-22c55e)](LICENSE)
![Bash 3.2+](https://img.shields.io/badge/bash-3.2%2B-8b5cf6?logo=gnubash&logoColor=white)
![Platforms](https://img.shields.io/badge/platforms-macOS%20%7C%20Linux%20%7C%20Windows%20(Git%20Bash)-06b6d4)
![Dependencies](https://img.shields.io/badge/dependencies-none-f59e0b)

[Quick start](#-quick-start) ·
[Usage](#-usage) ·
[Tools](#-tools) ·
[Update](#-update) ·
[Configuration](#-configuration) ·
[Troubleshooting](#-troubleshooting) ·
[Contributing](#-contributing)

</div>

---

## ✨ Why

| | |
| --- | --- |
| 🧰 **One entry point** | `toolbox` opens a picker for every tool, from any directory. |
| 🎨 **One visual language** | Header, tabs, details pane, search, help and settings overlays, mouse support, the same in every tool. |
| 📦 **Tools stay portable** | Each tool is a self-contained folder. Copy it out and it still runs on its own; there is no central registry. |
| 🪶 **Zero dependencies** | Pure Bash 3.2+. No build step, no runtime, no package manager. |
| 🖥️ **Truly cross-platform** | Stock macOS `/bin/bash`, Linux bash 4/5 and Windows Git Bash are all first-class. |
| 🤖 **Batteries included** | Ships with `agents`, a launcher that installs and manages CLI coding agents, `docker`, a full Docker manager, `nginx` for sites, config, logs and the service, `ssl` for certificates and HTTPS expiry, `ssh` for hosts, keys, the agent and tunnels, `services` for systemd, OpenRC, launchd and Windows services, `ports` for listeners, their owners and live connections, `hosts` for the hosts file: entries, groups, profiles, backups and the DNS cache, `disk` for disk space: volumes, folders by size, caches, large files and duplicates, with safe cleanup, and `cron` for scheduled jobs: your crontab, system cron, systemd timers, launchd and Task Scheduler. |

## 🚀 Quick start

Install with one command (nothing to clone by hand):

```sh
curl -fsSL https://raw.githubusercontent.com/i-oms/cli/main/bootstrap.sh | bash
```

Then open a new shell and run:

```sh
toolbox
```

<details>
<summary><b>Prefer to read the script before running it?</b></summary>

```sh
curl -fsSLO https://raw.githubusercontent.com/i-oms/cli/main/bootstrap.sh
less bootstrap.sh && bash bootstrap.sh
```

</details>

<details>
<summary><b>Already have a checkout?</b></summary>

```sh
./cli.sh install            # options: --name NAME, --bin DIR
```

</details>

<details>
<summary><b>Bootstrap options and what the installer does</b></summary>

Pass options through the pipe with `bash -s --`:

```sh
curl -fsSL https://raw.githubusercontent.com/i-oms/cli/main/bootstrap.sh | bash -s -- --name tb
```

| Option | Environment | Meaning | Default |
| --- | --- | --- | --- |
| `--dir DIR` | `TOOLBOX_DIR` | where the toolbox lives | `~/.local/share/cli-toolbox` |
| `--ref REF` | `TOOLBOX_REF` | branch or tag to install | newest `vX.Y.Z` tag |
| `--name NAME` | | name of the command | `toolbox` |
| `--bin DIR` | | where the launcher goes | first writable of `~/.local/bin`, `~/bin`, `/usr/local/bin` already on `PATH`, else `~/.local/bin` |
| `--no-install` | | fetch only, add no command | |
| `-h`, `--help` | | show the bootstrap help | |

- **Re-running is safe.** On an existing toolbox folder the bootstrap only
  re-links the command.
- **Releases only by default.** The bootstrap installs the newest `vX.Y.Z` tag,
  never `main`. Use `--ref main` when you really want a branch.
- **Git is optional.** With git it makes a shallow clone (so `update` works);
  without it, it downloads the release archive with `curl` + `tar`.
- **PATH is handled for you.** The installer adds its directory to your shell
  profile in a marked block (`~/.zshrc`, `~/.bashrc` or `~/.bash_profile`). If
  it cannot write a profile, it prints the exact `export PATH=…` line.
- **A release is required.** A git checkout must carry a `vX.Y.Z` tag, and a
  copied folder must carry the `.toolbox-release` marker. Without one,
  `install` stops with `no release found` and writes nothing.

</details>

## 📋 Requirements

| Platform | Shell |
| --- | --- |
| 🍎 macOS | the stock `/bin/bash` 3.2, no Homebrew needed |
| 🐧 Linux | bash 4 or 5 |
| 🪟 Windows | **Git Bash** (not `cmd` or PowerShell: they have no bash or pty) |

**Optional extras**, each needed for one feature only:

- `git`: for `toolbox update`.
- `curl` + `tar`: for the bootstrap when git is absent.
- `node` + `npm`: for installing coding agents with the `agents` tool.
- `docker` (and its compose plugin): for the `docker` tool.
- `nginx` (and `sudo` for a system install): for the `nginx` tool.
- `openssl` (and optionally `certbot`): for the `ssl` tool.
- The OpenSSH client (`ssh`, `ssh-keygen`, `ssh-add`): for the `ssh` tool.
- `systemctl`, `rc-service`, `launchctl` or `sc.exe` (and `sudo` for system services): for the `services` tool.
- `ss`, `netstat` or `lsof` (Windows: the built-in `netstat` and `tasklist`; `sudo` to see other users' sockets): for the `ports` tool.
- `awk` (every system has one; `sudo` on Linux and macOS, an elevated Git Bash on Windows, to write the system file): for the `hosts` tool.
- `df`, `du`, `find`, `ls`, `cksum` and `cmp` (every system has them; `gio`, `trash-put`, `trash` or PowerShell for the trash): for the `disk` tool.
- `crontab` (cronie, cron or busybox crond), `systemctl` for timers, or Windows `schtasks` (built in): for the `cron` tool.

## 🎮 Usage

```sh
toolbox                     # interactive toolbox (the default)
toolbox list                # the tool table, no TUI, safe in scripts
toolbox agents              # run a tool
toolbox agents --list       # arguments pass straight through
toolbox help                # usage
toolbox version             # installed release (the same in every tool)
```

Arguments after a tool name reach that tool unchanged, and its exit status
becomes `toolbox`'s, so tools compose in scripts. An unknown tool name prints
the table and exits `2`.

### Keys

| Key | Action |
| --- | --- |
| <kbd>↑</kbd> <kbd>↓</kbd> · <kbd>j</kbd> <kbd>k</kbd> | move |
| <kbd>PgUp</kbd> <kbd>PgDn</kbd> | jump a page |
| <kbd>Home</kbd> <kbd>End</kbd> · <kbd>g</kbd> <kbd>G</kbd> | first / last |
| <kbd>Enter</kbd> · <kbd>o</kbd> | run the selected tool |
| <kbd>/</kbd> | search (<kbd>Enter</kbd> keeps the query, <kbd>Esc</kbd> clears) |
| <kbd>s</kbd> | settings |
| <kbd>r</kbd> | rescan `tools/` |
| <kbd>u</kbd> | remove the `toolbox` command (asks first) |
| <kbd>?</kbd> | help |
| <kbd>q</kbd> · <kbd>Ctrl</kbd>+<kbd>C</kbd> | quit |

**Mouse:** click a row to select, click again to run, scroll with the wheel.

**Running a tool** opens it inside the same full-screen app: no trip back to
the shell on the way in or out. Inside a tool started from here,
<kbd>q</kbd> or <kbd>b</kbd> goes straight back to this list and
<kbd>Q</kbd> or <kbd>Ctrl</kbd>+<kbd>C</kbd> quits the whole toolbox. When a
tool exits on its own, <kbd>Enter</kbd> brings you back to a refreshed list.

**Small terminals:** below 64×16 the UI switches to a compact
one-line-per-item layout; below 40×8 it shows a "terminal too small" notice
instead of drawing something broken.

## 🧩 Tools

### `agents`: install and open CLI coding agents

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

| Key | Action |
| --- | --- |
| <kbd>Enter</kbd> · <kbd>o</kbd> | open (installs first if missing) |
| <kbd>i</kbd> | install |
| <kbd>u</kbd> | uninstall (asks first) |
| <kbd>c</kbd> | clear the agent's cache (asks first) |
| <kbd>r</kbd> | re-detect what is installed |
| <kbd>←</kbd> <kbd>→</kbd> · <kbd>h</kbd> <kbd>l</kbd> · <kbd>Tab</kbd> <kbd>Shift</kbd>+<kbd>Tab</kbd> | switch tab |

Moving, <kbd>/</kbd> search, <kbd>s</kbd> settings and <kbd>?</kbd> help
work the same as in the toolbox. Opened from the toolbox, <kbd>q</kbd> /
<kbd>b</kbd> go back to the tool list and <kbd>Q</kbd> /
<kbd>Ctrl</kbd>+<kbd>C</kbd> quit everything; run on its own, <kbd>q</kbd>
quits.

Cache cleanup only touches regenerable data such as caches, logs and temp
files. Credentials, settings and session history are never counted and never
deleted. The catalog lives in
[`tools/agents/agents.conf`](tools/agents/agents.conf): one line per agent, no
code changes needed to add one. Agents install through npm, pipx, `uv` or the
vendor's own install script (shown and confirmed before it runs).

### `docker`: manage containers, images, volumes, networks and compose

```sh
toolbox docker              # open the Docker manager
toolbox docker --list       # plain tables of every sheet (exit 1 if the engine is down)
toolbox docker --help       # usage and key map
```

It also runs on its own: `tools/docker/run.sh`. Needs the `docker` CLI and a
running engine (Docker Desktop or Docker Engine); compose actions use
`docker compose` (v2) or `docker-compose`.

Six sheets: **containers** (state, ports, CPU and memory), **images** (size,
which containers use them, dangling ones), **volumes** and **networks** (who
uses them), **compose** projects (found from container labels, with per-service
state), and **system** (disk usage and what can be reclaimed, plus container logs). The list stays
usable while Docker is queried in the background; CPU, memory and disk usage
follow a moment later.

| Key | Action |
| --- | --- |
| <kbd>Enter</kbd> · <kbd>o</kbd> | main action, shown in the footer: shell into a running container or start a stopped one · run a container from an image · inspect a volume or network · `up -d` or logs for a compose project · prune a system row |
| <kbd>t</kbd> | start / stop (compose: up / stop) |
| <kbd>R</kbd> | restart |
| <kbd>p</kbd> | pause / resume (compose: pull images) |
| <kbd>e</kbd> · <kbd>L</kbd> | shell (bash if the image has it, else sh) · follow logs (<kbd>Ctrl</kbd>+<kbd>C</kbd> to stop) |
| <kbd>v</kbd> | inspect (compose: resolved config; system: `docker info`) |
| <kbd>i</kbd> | new: run a container (image, name, ports, env, options, command), pull an image, create a volume or network |
| <kbd>K</kbd> · <kbd>d</kbd> | kill · remove (compose: `down`); both ask first |
| <kbd>c</kbd> | prune what the sheet lists: asks first, asks separately before touching named volumes or all unused images, and takes a minimum age (`12h`, `7d`; anything else cancels) |
| <kbd>x</kbd> | clear container logs: the selected or marked containers, or all of them from the system sheet; shows each log's size first |
| <kbd>Space</kbd> · <kbd>a</kbd> · <kbd>Esc</kbd> | mark a row · mark all / none · drop the marks; <kbd>d</kbd> <kbd>t</kbd> <kbd>R</kbd> <kbd>K</kbd> <kbd>x</kbd> then act on every marked row with one confirmation |
| <kbd>H</kbd> | image layer history |
| <kbd>S</kbd> · <kbd>X</kbd> | live `docker stats` · switch docker context |
| <kbd>1</kbd>–<kbd>6</kbd> | jump to a sheet |

Quick changes (start, stop, restart, pause, compose up/stop/restart) run in
the background with a spinner and report back in the footer. Anything
interactive or destructive leaves the full-screen view, prints what it runs,
and returns on <kbd>Enter</kbd>. Log cleanup runs a short-lived `alpine`
container that mounts Docker's container directory (the only way to reach the
files on Docker Desktop); it empties the live log and deletes rotated ones,
and the containers keep running and logging. On Windows, a docker command can take a
second or more to start from Git Bash, so a full refresh takes a few seconds
there; the screen stays usable meanwhile.

### `nginx`: manage sites, config, logs and the service

```sh
toolbox nginx               # open the Nginx manager
toolbox nginx --list        # plain tables: sites, config files, logs (exit 1 if nginx is not found)
toolbox nginx --help        # usage and key map
```

It also runs on its own: `tools/nginx/run.sh`. Finds nginx on `PATH` or in
`/usr/sbin` (set `NGINX_BIN` / `NGINX_CONF` to point elsewhere) and works with
the Debian `sites-available` / `sites-enabled` layout, `conf.d`, Alpine's
`http.d` and Homebrew's `servers`. System installs need `sudo`; it is used
only for the step that needs it, and every such command is printed first.

Four sheets: **sites** (enabled or disabled, server names, ports, TLS, proxy
target or web root, log files), **config** (`nginx.conf`, includes, snippets,
modules), **logs** (size of every access and error log) and **server**
(service state, reload, config test, `nginx -T`, `nginx -V`).

| Key | Action |
| --- | --- |
| <kbd>Enter</kbd> · <kbd>o</kbd> | main action, shown in the footer: edit a site or config file · follow a log · run a server row |
| <kbd>t</kbd> | enable / disable a site (symlink in `sites-enabled`, or rename to `*.disabled`) · start / stop the service |
| <kbd>e</kbd> · <kbd>v</kbd> | edit in `$VISUAL` / `$EDITOR` (`sudo -e` for system files) · view in a pager |
| <kbd>i</kbd> | new site from a template: static files, reverse proxy (with forwarded and websocket headers) or redirect, with the option to edit it before it is tested; never overwrites a file |
| <kbd>I</kbd> | import a config file you already have (any path): copy it in, or link to it so your file stays the one you edit; enable now or later |
| <kbd>C</kbd> · <kbd>n</kbd> | copy a site under a new name (written disabled, opens the editor) · rename a site (its `sites-enabled` link follows) |
| <kbd>d</kbd> | remove a site (asks first; for a linked file only the link goes) |
| <kbd>L</kbd> · <kbd>x</kbd> | follow a site's or a log's file (<kbd>Ctrl</kbd>+<kbd>C</kbd> to stop) · empty a log in place (asks first) |
| <kbd>R</kbd> · <kbd>T</kbd> | test the config, then reload only if it passed · run the config test |
| <kbd>1</kbd>–<kbd>4</kbd> | jump to a sheet |

Every change (enable, disable, new, import, copy, rename, edit, remove) runs
`nginx -t` right away and offers a reload only when the test passes, so a typo
never takes the running server down.

**Bringing your own config.** `I` on the sites sheet asks for the path of a
file you already have (a project's `nginx/site.conf`, say), a site name, and
whether to **copy** it (nginx gets its own copy) or **link** to it (nginx
reads your file in place, so your edits go live on the next reload; Windows
always copies). It refuses a whole `nginx.conf` (one with `http {}` or
`events {}`, which would break nginx inside the sites folder) and asks before
importing a file with no `server {}` block. If the config test fails after
the import, it offers to undo it, so nginx is left as it was. A link whose
file was later deleted shows as **broken** (coral); `Enter` or `d` removes it.
Links someone made by hand in `sites-enabled` show up as **linked**.

### `ssl`: certificates, HTTPS expiry, certbot and openssl recipes

```sh
toolbox ssl                 # open the SSL manager
toolbox ssl --list          # plain tables: cert files, watched hosts, certbot certs
toolbox ssl --help          # usage and key map
```

It also runs on its own: `tools/ssl/run.sh`. Needs `openssl` (OpenSSL or
macOS's LibreSSL; Git Bash ships one); `certbot` is optional.

Four sheets: **files** (certificate files in the tool's own `certs/` folder,
`/etc/letsencrypt/live`, `/etc/nginx/ssl`, `/etc/ssl/localcerts` and any
folder listed in `tools/ssl/paths.conf`: days left, names, issuer, key,
paired key file), **hosts** (live HTTPS endpoints you watch, checked in
parallel with a 10 s limit each), **certbot** (Let's Encrypt certificates
from `/etc/letsencrypt/renewal`) and **tools** (openssl recipes). Expiry
shows as green, amber within 30 days, coral once expired.

| Key | Action |
| --- | --- |
| <kbd>Enter</kbd> · <kbd>o</kbd> | main action: view the full certificate · show a host's chain · `certbot certificates` · run a tools row |
| <kbd>i</kbd> | new: self-signed certificate or key + CSR (with SANs, RSA or EC; wildcards like `*.example.com` too) · watch a host · request a certbot certificate (wildcards through a DNS challenge) |
| <kbd>v</kbd> · <kbd>e</kbd> | verify the key pair and chain · export a PFX (PKCS#12) |
| <kbd>R</kbd> · <kbd>T</kbd> | re-issue a self-signed cert / `certbot renew` one · `certbot renew --dry-run` |
| <kbd>A</kbd> | auto-renew on / off: for a self-signed cert, a daily job re-issues it when 30 days or fewer are left; for a certbot cert, sets its `autorenew` switch (and offers to enable a disabled certbot timer) |
| <kbd>d</kbd> | delete files this tool made (only inside `certs/`) · stop watching a host · `certbot delete` (all ask first) |
| <kbd>1</kbd>–<kbd>4</kbd> | jump to a sheet |

**Auto-renew for self-signed certificates.** <kbd>A</kbd> puts a certificate
on the list in `certs/autorenew.conf` and, the first time, offers to install
one daily job: a crontab line on Linux and macOS, a Task Scheduler task
(`cli-toolbox-ssl-autorenew`) on Windows. The job runs
`tools/ssl/run.sh --renew-due`, which signs a fresh certificate with the same
key, names and settings when 30 days or fewer are left (`SSL_RENEW_BEFORE`
changes that), logs to `certs/autorenew.log`, and then runs
`certs/renew-hook.sh <names…>` if you create one, for example to reload nginx.
Turning the last one off, or deleting it, offers to remove the job. The
**Renew due certificates now** row on the tools sheet runs the same pass by
hand.

**Wildcards.** A self-signed `*.example.com` works out of the box; the tool
also suggests `example.com` as an extra name, because a wildcard does not
cover the bare domain. Let's Encrypt only issues wildcards through a DNS
challenge, so a wildcard request uses the `dns` method: `manual` (certbot shows
the TXT record to add; it cannot renew on its own) or a DNS-provider plugin
such as `cloudflare` or `route53` (needs the `certbot-dns-<provider>` plugin and
an API credentials file; renews automatically).

To open a self-signed site by name on this machine, point the name at
`127.0.0.1` with the [`hosts`](#hosts-the-hosts-file-entries-groups-profiles-and-the-dns-cache)
tool (`i`, the address defaults to `127.0.0.1`).

Keys, CSRs and certificates it creates go to `tools/ssl/certs/` (override
with `SSL_TOOL_CERTS`); the folder, `hosts.conf` and `paths.conf` are
git-ignored, so private keys never end up in a commit. Files elsewhere are
read-only here. Certbot runs through `sudo` when needed, and every command is
printed before it runs.

### `ssh`: hosts, keys, agent, known hosts and tunnels

```sh
toolbox ssh                 # open the SSH manager
toolbox ssh --list          # plain tables: hosts, keys, agent, known hosts, tunnels
toolbox ssh --help          # usage and key map
```

It also runs on its own: `tools/ssh/run.sh`. Needs the OpenSSH client (`ssh`,
`ssh-keygen`, `ssh-add`; Git for Windows ships them). Everything it changes
lives in `~/.ssh` (`SSH_TOOL_DIR` points it at another folder).

Five sheets: **hosts** (every `Host` block in `~/.ssh/config` and the files it
`Include`s: address, key, ProxyJump chain, forwards, other options, and the
result of the last login test), **keys** (key pairs with type, size,
fingerprint, passphrase yes/no, permissions, which hosts use them and whether
the agent holds them; weak RSA, DSA, loose permissions and missing `.pub`
files are flagged), **agent** (what `ssh-agent` holds), **known** (each
`known_hosts` line; duplicates and hosts whose key changed are flagged) and
**tunnels** (local `-L`, remote `-R` and SOCKS `-D` forwards that keep running
after you leave the tool).

| Key | Action |
| --- | --- |
| <kbd>Enter</kbd> · <kbd>o</kbd> | connect to the host · show a key (fingerprints, random art) · add/remove a key in the agent · start/stop a tunnel |
| <kbd>i</kbd> | new host (address, user, port, key picker, ProxyJump, agent forwarding, keep-alive, any extra option) · generate a key (ed25519, ed25519-sk hardware key, ecdsa, rsa 4096) · add a host key (`ssh-keyscan`, fingerprints shown first) · new tunnel |
| <kbd>e</kbd> · <kbd>C</kbd> · <kbd>n</kbd> | edit a host block in your editor · duplicate it · rename it (ProxyJump lines that hop through it follow); on keys: change the comment · rename (IdentityFile lines follow) |
| <kbd>T</kbd> · <kbd>R</kbd> | test the login of one host (or a tunnel's port) · test every host at once, in parallel |
| <kbd>K</kbd> | copy a public key to the host's `authorized_keys` (`ssh-copy-id`, or a portable fallback) |
| <kbd>P</kbd> · <kbd>x</kbd> | change or remove a key's passphrase · fix permissions (`700`/`600`/`644`; on Windows also NTFS rights with `icacls`) |
| <kbd>a</kbd> · <kbd>c</kbd> · <kbd>A</kbd> | start an agent / add every key (optional lifetime) · clear the agent · agent autostart in your shell profile, or `AddKeysToAgent yes` |
| <kbd>H</kbd> | hash `known_hosts` |
| <kbd>v</kbd> · <kbd>y</kbd> | view (a host's effective settings from `ssh -G`) · copy the `ssh <alias>` command or a public key to the clipboard |
| <kbd>d</kbd> | remove a host block (and optionally its host key) · move a key pair to `~/.ssh/.trash-<time>/` · remove a known host line · stop and forget a tunnel (all ask first) |
| <kbd>1</kbd>–<kbd>5</kbd> | jump to a sheet |

**Config edits are safe.** Only the lines of the block you change are
rewritten: comments, other hosts, odd spacing and Windows line endings stay
as they were. The result is checked with `ssh -G` before it replaces the
file, and the old file is kept as `config.bak-<time>` (the newest 10). New
hosts go above any `Host *` block, because ssh uses the first value it finds.

**Tunnels** run as `ssh -f -N` with a control socket, so they survive the
tool and Enter stops them cleanly; saved ones (in `tools/ssh/tunnels.conf`,
git-ignored) can be restarted later. `LocalForward`/`DynamicForward` lines
in the config show up as tunnels too.

**Login tests never prompt or change anything:** they use `BatchMode`,
strict host key checking and a time limit, and report "logs in", "key not
accepted", "host key unknown", "host key changed" or "down".

### `services`: start, stop, enable and inspect system services

```sh
toolbox services            # open the Services manager
toolbox services --list     # plain tables: services, failed, timers, boot time
toolbox services --help     # usage and key map
```

It also runs on its own: `tools/services/run.sh`. It uses the service
manager the host actually has: **systemd** (system and `--user` services),
**OpenRC** (Alpine, Gentoo), **launchd** (macOS) or **Windows services**
(`sc.exe`); plain SysV `service` is listed read-only. System services need
`sudo`, used only for the step that needs it; on Windows, changes need Git
Bash started as administrator (it says so instead of failing halfway).

Four sheets: **services** (failed first, then running; state, start at
boot, PID, memory, CPU time, restarts, restart policy, unit file and
drop-ins), **failed** (failed and crash-looping services with their last log
lines), **timers** (systemd timers and launchd interval jobs: next and last
run, schedule, what they start) and **boot** (the slowest units from
`systemd-analyze blame`).

| Key | Action |
| --- | --- |
| <kbd>Enter</kbd> · <kbd>o</kbd> | status plus an actions menu (start, stop, restart, reload, boot on/off, logs, view) · on a timer: run it now · on the boot sheet: the unit's critical chain |
| <kbd>t</kbd> · <kbd>R</kbd> | start / stop · restart (in the background when no password is needed) |
| <kbd>b</kbd> | start at boot on / off (Windows: pick automatic, delayed, manual or disabled) |
| <kbd>L</kbd> | follow the logs (`journalctl -f`, the service's log file, `log stream`, or the Windows event log) |
| <kbd>v</kbd> · <kbd>D</kbd> | view the unit file and its drop-ins · dependencies, both ways |
| <kbd>e</kbd> · <kbd>E</kbd> | edit an override that survives package updates (`systemctl edit`, `/etc/conf.d/<name>`, your own plist) · edit the full unit (asks first) |
| <kbd>M</kbd> · <kbd>c</kbd> | mask / unmask (asks first) · clear a failed state (`reset-failed`, OpenRC `zap`) |
| <kbd>T</kbd> | verify the unit file (`systemd-analyze verify`, `sh -n`, `plutil -lint`) |
| <kbd>i</kbd> · <kbd>d</kbd> | new service from a template (command, user, working folder, restart policy, type, environment, wait for the network) · remove a service you created (never one a package installed) |
| <kbd>S</kbd> | switch between system and user services (systemd, launchd) |

**Safety.** Stopping, masking or disabling a core service (dbus, journald,
logind, networking, sshd, …) asks first. Over SSH, restarting `sshd` runs
`sshd -t` first and is refused when the config test fails; stopping or
masking it asks you to type its name. Template units (`name@.service`)
appear once, with their running instances; Enter starts a new one.

### `ports`: what is listening, who owns it, and live connections

```sh
toolbox ports               # open the Ports manager
toolbox ports --list        # plain tables: listeners, connections, watched ports
toolbox ports --help        # usage and key map
```

It also runs on its own: `tools/ports/run.sh`. One call per refresh reads
the whole socket table: `ss` on Linux (`netstat` on busybox and older
systems), `lsof` on macOS, and `netstat -ano` plus `tasklist` on Windows
(which also names the Windows services inside each `svchost`). Without root,
Linux and macOS only show the owners of your own sockets; `S` rescans
through `sudo`. The parser lives in `lib/ports.sh`, so the tool needs the
toolbox folder (a lone copy of `tools/ports` says so and exits).

Three sheets: **listening** (one row per port and owner: bound addresses,
IPv4/IPv6, process, pid, user, uptime, command line, systemd unit, Docker
container that published the port, Windows services, clients connected now),
**connections** (grouped by process and remote address: established,
close-wait and other states, remote and local ports) and **check** (ports
you watch: a local port is listening or free; a remote `host:port` is
probed only when you ask). The list refreshes itself every 5 seconds on
the first two sheets (`A` changes it).

| Key | Action |
| --- | --- |
| <kbd>Enter</kbd> · <kbd>o</kbd> | listening: what it is plus an actions menu · connections: details with reverse DNS · check: probe it now |
| <kbd>K</kbd> | kill the owner: TERM first, KILL only if it is still running after 3 s and you say so (Windows: `taskkill`, then `/F`) |
| <kbd>t</kbd> | stop the owner the proper way: `docker stop` for a published container port, `systemctl stop` for a unit, `brew services stop`, or `sc stop` for a Windows service (pick one when a `svchost` hosts several) |
| <kbd>v</kbd> | the full process view: command line, status, open network files (`lsof -p`) or `tasklist /V` |
| <kbd>i</kbd> · <kbd>d</kbd> | watch a port or `host:port` (saved in `tools/ports/watch.conf`) · stop watching it |
| <kbd>R</kbd> | probe every watched port in parallel (3 s timeout each) |
| <kbd>f</kbd> | find the next free ports from a number, and offer to watch the first |
| <kbd>p</kbd> · <kbd>S</kbd> · <kbd>A</kbd> | hide loopback-only rows · rescan as root (every owner) · auto-refresh off / 2 / 5 / 10 s |

**Exposure.** A listener on every interface that is usually local-only
(databases, Redis, Elasticsearch, RDP, SMB, …) is amber `exposed`; the
Docker API on 2375, telnet and memcached are coral. **Safety.** pid 0/1/4
and the toolbox itself are never killed; system processes (sshd, systemd,
dockerd, svchost, lsass, …) and the SSH server carrying your session need
their pid typed back.

### `hosts`: the hosts file, entries, groups, profiles and the DNS cache

```sh
toolbox hosts               # open the Hosts manager
toolbox hosts --list        # plain tables: entries, groups and runs, problems
toolbox hosts --help        # usage and key map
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

| Key | Action |
| --- | --- |
| <kbd>Enter</kbd> · <kbd>o</kbd> | edit an entry · expand a folded group · show a group's entries · apply a profile · restore a backup |
| <kbd>i</kbd> | add an entry (address defaults to `127.0.0.1`; warns when the name already points elsewhere and offers to switch the old line off) · new group |
| <kbd>e</kbd> · <kbd>E</kbd> | edit the line (address, names, comment) · edit the whole file in your editor (checked before it is written) |
| <kbd>t</kbd> | switch an entry or a whole group on / off (a disabled line starts with `#~`) |
| <kbd>d</kbd> | remove a name, a line, a group (keep its entries or delete them), a profile or a backup (asks first) |
| <kbd>m</kbd> · <kbd>x</kbd> | move an entry into a group (a new name makes one; `-` takes it out) · split a line into one name per line |
| <kbd>I</kbd> | import a hosts file or block list (file or URL) into a group: replace, append or new, with a preview and a size guard |
| <kbd>T</kbd> | resolve the name now through the system resolver |
| <kbd>p</kbd> · <kbd>v</kbd> | save the file as a profile · view the file, or the diff against a profile or backup |
| <kbd>n</kbd> · <kbd>f</kbd> | rename a group · fold / unfold a big group |
| <kbd>F</kbd> | flush the DNS cache (`ipconfig /flushdns`, `dscacheutil` + `mDNSResponder`, `resolvectl`, `nscd` or `dnsmasq`) |

**Safety.** Every write backs the file up first (`tools/hosts/backups/`,
newest 10 kept) and is refused when the file changed since the tool read it.
Hosts files have no wildcards, so `*.example.com` is refused with that
explanation. **Big lists.** A group of more than 300 names, or a long run of
lines pointing at one address (a pasted block list), folds into one row so a
50,000-line file opens as fast as a short one; <kbd>Enter</kbd> expands it.

### `disk`: where the space went, and getting it back safely

```sh
toolbox disk                # open the Disk manager
toolbox disk --list         # plain tables: volumes and the size of every known cache
toolbox disk --help         # usage and key map
```

It also runs on its own: `tools/disk/run.sh` (`--list` works even from a copy
of the folder alone). Five sheets: **volumes** (size, used, free, a usage
meter, filesystem type, mount options and, on Linux, inode use), **explore**
(the folder you are in, biggest first; folders are measured in the
background a few at a time and fill in as they finish, and a folder you
already measured opens instantly), **caches** (the caches of npm, Yarn,
pnpm, Bun, pip, uv, Poetry, Cargo, Go, Gradle, Maven, Composer, NuGet, Deno,
Playwright, Hugging Face, VS Code, Chrome, Edge, Firefox, Homebrew, Xcode,
Android, apt, dnf, apk, pacman, the systemd journal, Docker's build cache,
the trash and old temp files, whichever exist here), **large** (the biggest
files over a size you choose) and **dupes** (identical files: same size,
then the same checksum; hard links are not counted as waste).

| Key | Action |
| --- | --- |
| <kbd>Enter</kbd> · <kbd>o</kbd> | explore a volume · open a folder · view a file · clean a cache · list a duplicate group |
| <kbd>Backspace</kbd> · <kbd>J</kbd> | up one folder (the folder you came from stays selected) · jump to any path (`~`, relative, or a Windows `C:\` path) |
| <kbd>d</kbd> | delete: the trash first (`gio`, `trash-put`, macOS `trash` / Finder, the Windows Recycle Bin), or permanently (more than 1 GB, or a folder not measured yet, needs `yes` typed); on DUPES, keep one copy and remove the others |
| <kbd>c</kbd> | clean a cache with its own tool (`npm cache clean --force`, `go clean -cache`, `brew cleanup`, `apt-get clean`, `docker builder prune`, `journalctl --vacuum-time`…), or by emptying its folder when that tool is missing; the freed size is reported |
| <kbd>x</kbd> · <kbd>X</kbd> | exclude a folder from listings and searches (saved in `excludes.conf`) · show excluded rows again |
| <kbd>S</kbd> · <kbd>R</kbd> | minimum size for LARGE / DUPES · measure or search again |
| <kbd>O</kbd> · <kbd>v</kbd> | open the folder in Explorer / Finder / your file manager · view a file (its start, with control characters shown) or a folder listing |
| <kbd>p</kbd> | show system filesystems too (tmpfs, snaps, macOS system volumes) |

LARGE and DUPES search the folder that is open on EXPLORE (the header says
which). **Safety.** `d` never removes `/`, a drive or mount point, your home
folder or anything above it, your main folders (Documents, Downloads, …),
`~/.ssh`, system folders (`/usr`, `/etc`, `C:\Windows`, `Program Files`, …)
or this toolbox. A cache is only emptied when it is at least two levels
inside your home folder (never `~/.cache` itself) or a system cache under
`/var/cache`. Before a duplicate is removed it is compared byte by byte with
the copy you keep. Add your own caches in `tools/disk/caches.local.conf`, one
line each in the format documented above the table in `run.sh`.

### `cron`: scheduled jobs on every system

```sh
toolbox cron                # open the Cron manager
toolbox cron --list         # plain tables: your crontab, system jobs, timers, Task Scheduler
toolbox cron --help         # usage and key map
```

It also runs on its own: `tools/cron/run.sh` (`--list` works even from a copy
of the folder alone). Four sheets: **crontab** (your jobs, with the schedule
in words, the next three runs and what each line is waiting for: paused,
invalid, or a warning), **system** (`/etc/crontab`, `/etc/cron.d` and the
`cron.hourly/daily/weekly/monthly` scripts), **timers** (systemd timers,
system and user, including disabled ones; launchd agents on macOS) and
**windows** (Task Scheduler; your tasks, `p` adds the Windows system ones).
On Windows it opens on the Task Scheduler sheet.

| Key | Action |
| --- | --- |
| <kbd>Enter</kbd> · <kbd>e</kbd> | edit a job (schedule presets or any expression, the next runs shown before saving) · edit a system file, a timer unit or a task's command and start time |
| <kbd>i</kbd> | new job: every N minutes, hourly, daily, weekdays, weekly, monthly, at boot, or any cron expression; optional working folder and log file; a new `cron.d` file, systemd timer (OnCalendar checked by `systemd-analyze`) or Task Scheduler task (a program, or a bash command through Git Bash) |
| <kbd>E</kbd> | edit the whole crontab in your editor; every line is checked before it is installed |
| <kbd>t</kbd> | pause / resume a job (a `#~ ` marker, so it comes back exactly as it was) · a run-parts script's execute bit · a timer on/off · a task enabled/disabled |
| <kbd>x</kbd> | run it now; crontab jobs can run with cron's own environment (`env -i`, the crontab's `PATH`/`SHELL`, `%` as stdin) to find "works in my shell, not in cron" problems |
| <kbd>d</kbd> · <kbd>C</kbd> | remove (with the comment above it, if you like) · duplicate a job, paused by default |
| <kbd>L</kbd> · <kbd>v</kbd> | follow the job's log file, or cron's own log / the timer's journal · view the line, the next 10 runs, its environment and checks |
| <kbd>N</kbd> | next-run calculator: type any cron expression and see it in words with its next 10 runs |
| <kbd>U</kbd> | restore a crontab backup (shows the diff first) |

**Checks on every job:** an unescaped `%` (cron cuts the command there), a
program that is not on cron's minimal `PATH`, a missing or non-executable
script, day-of-month and weekday both set (cron then runs on *either*),
`cron.d` files cron ignores (a dot in the name, no final newline), and
whether the cron daemon is running at all. **Safety:** every crontab and
system-file write is backed up first (newest 10 kept, in
`~/.local/state/cli-toolbox-cron`), and a write is refused if the crontab
changed since it was read. Package-owned timers and run-parts scripts are
switched off rather than deleted; Windows system tasks are never deleted
here. Windows asks for the account password when a task is changed;
"Interactive only" tasks are changed without one.

### Add your own

From the toolbox folder (your checkout, or `~/.local/share/cli-toolbox`):

```sh
mkdir -p tools/mytool
printf 'name=My Tool\ndesc=What it does\nentry=run.sh\n' > tools/mytool/tool.conf
# write tools/mytool/run.sh, then:
chmod +x tools/mytool/run.sh
./cli.sh list               # it appears immediately
./cli.sh mytool             # and runs
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for the full guide and
[DESIGN.md](DESIGN.md) for the shared UI every tool uses.

## 🔄 Update

```sh
toolbox update --check      # is a newer release available?
toolbox update              # fast-forward to the newest version tag
toolbox update v1.1.4       # or to a specific tag
toolbox update main         # a branch, only when you ask for it
toolbox update --force      # discard local changes and reset to the target
```

> [!NOTE]
> `update` is careful by design. It only fast-forwards when no tracked file has
> local changes and no local commits diverge, so a half-finished edit is never
> overwritten. Your `settings.conf` never blocks it.

- `--force` resets hard to the target commit when a normal update refuses (or
  a shallow clone hits a git error). It discards local tracked changes but
  keeps git-ignored state like `settings.conf`.
- `--check` changes nothing; it exits `0` when up to date and `1` when an
  update is available (it cannot be combined with `--force`):

  ```sh
  toolbox update --check >/dev/null && echo "up to date"
  ```

- `update` needs `git` and a real checkout. An archive install says so plainly;
  reinstall with the bootstrap or a clone to get updates.

Restart the toolbox after updating. What changed between versions is in
[CHANGELOG.md](CHANGELOG.md).

## 🧹 Uninstall

```sh
toolbox uninstall           # remove the command, its folder and its PATH line
```

Through the installed command, this removes **everything**: the launcher, the
install folder it runs from (`~/.local/share/cli-toolbox` for a bootstrap
install) and the `PATH` line the installer added. It finds the command it was
started from, so a custom `--name` or `--bin` needs no flags, and it never
deletes a file it did not write.

> [!TIP]
> Run from a source checkout as `./cli.sh uninstall`, it removes only the
> command and keeps the folder, since that folder may be your repo. The TUI's
> <kbd>u</kbd> also removes only the command.

## 🔧 Configuration

Press <kbd>s</kbd> in any screen to change the look. Your choice is saved and
reused.

| Setting | Values | Default | Effect |
| --- | --- | --- | --- |
| `accent` | `orange` `blue` `violet` `cyan` `green` | `orange` | accent colour, gradient, active tab |
| `colors` | `auto` `truecolor` `256` `16` | `auto` | colour depth; `16` emits only basic colours |
| `layout` | `auto` `comfortable` `compact` | `auto` | `auto` goes compact below 64×16 |

Preferences live in `settings.conf` next to each entry script (the repo root
for the toolbox itself) and are git-ignored. Invalid values are ignored on
load, so a damaged file cannot break startup.

## 🩺 Troubleshooting

<details>
<summary><b><code>toolbox: command not found</code></b></summary>

The installer's directory is not on `PATH` yet. Open a new shell, or `source`
your profile (`~/.bashrc`, `~/.zshrc` or `~/.bash_profile`). Still missing?
Re-run the installer (`~/.local/share/cli-toolbox/cli.sh install` for a
bootstrap install, `./cli.sh install` in a checkout); if it cannot edit a
profile it prints the exact `export PATH=…` line to add yourself.

</details>

<details>
<summary><b><code>update</code> refuses to run</b></summary>

It always says why: no `.git` (archive install), no version tag on the remote,
modified tracked files, or local commits that diverge from the remote. Nothing
is overwritten. To discard local changes, use `toolbox update --force`.

</details>

<details>
<summary><b><code>list</code> says "No tools yet"</b></summary>

The folder is incomplete: `tools/<name>/` and `lib/tui.sh` must sit next to
`cli.sh`. A single copied `cli.sh` is not an installation.

</details>

<details>
<summary><b>The agents tool cannot install an agent</b></summary>

It shells out to `npm`, so Node and npm must be installed and on `PATH`. Auth
notes for paid agents are shown in the tool.

</details>

<details>
<summary><b>The screen looks broken</b></summary>

Use a real terminal (Windows Terminal, Git Bash, iTerm, any modern Linux
terminal) at 64×16 or larger. Below 40×8 the UI only prints a notice.

</details>

## 📁 Project layout

```
cli.sh               entry point: picker, table, dispatch, install, update
bootstrap.sh         one-command installer (fetch, then cli.sh install)
check-theme.sh       guard: no tool may redefine a shared UI function
lib/tui.sh           shared TUI runtime: palette, helpers, keys, terminal
lib/ports.sh         shared socket-table parser (ports tool)
lib/net.sh           shared DNS-flush, resolver and elevation helpers (hosts tool)
lib/sched.sh         shared tagged crontab line / Task Scheduler job helpers (ssl, cron)
tools/<name>/        one folder per tool: tool.conf, entry script, its config
settings.conf        your UI preferences (git-ignored, created on first change)
.github/             issue templates and the release workflow
```

## 🤝 Contributing

Bug reports, new tools and improvements are welcome.
[CONTRIBUTING.md](CONTRIBUTING.md) covers the rules (plan first, no
dependencies, Bash 3.2, one shared UI runtime), how to add a tool, and how to
verify a change. Design decisions live in [DESIGN.md](DESIGN.md) and project
status in [PLAN.md](PLAN.md). By taking part you agree to the
[Code of Conduct](CODE_OF_CONDUCT.md).

## 📄 License

[MIT](LICENSE) © 2026 Sharafas OM. Use it, change it, ship it.
