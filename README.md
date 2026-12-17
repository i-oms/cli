<div align="center">

# CLI Toolbox

**One command for a growing set of terminal tools.**

Drop a folder into `tools/` and it shows up: listed, searchable and one
keypress away, all in one shared terminal UI.

[![Release](https://img.shields.io/github/v/tag/i-oms/cli?sort=semver&label=release&color=3b82f6)](https://github.com/i-oms/cli/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-22c55e)](LICENSE)
![Bash 3.2+](https://img.shields.io/badge/bash-3.2%2B-8b5cf6?logo=gnubash&logoColor=white)
![Platforms](<https://img.shields.io/badge/platforms-macOS%20%7C%20Linux%20%7C%20Windows%20(Git%20Bash)-06b6d4>)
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

|                             |                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  |
| --------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 🧰 **One entry point**      | `toolbox` opens a picker for every tool, from any directory.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| 🎨 **One visual language**  | Header, tabs, details pane, search, help and settings overlays, mouse support, the same in every tool.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           |
| 📦 **Tools stay portable**  | Each tool is a self-contained folder. Copy it out and it still runs on its own; there is no central registry.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| 🪶 **Zero dependencies**    | Pure Bash 3.2+. No build step, no runtime, no package manager.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| 🖥️ **Truly cross-platform** | Stock macOS `/bin/bash`, Linux bash 4/5 and Windows Git Bash are all first-class.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                |
| 🤖 **Batteries included**   | Ships with `agents`, a launcher that installs and manages CLI coding agents, `docker`, a full Docker manager, `nginx` for sites, config, logs and the service, `ssl` for Let's Encrypt certificates through certbot or acme.sh, wildcards included (GoDaddy and other DNS API keys, or manual TXT records), `ssh` for hosts, keys, the agent and tunnels, `services` for systemd, OpenRC, launchd and Windows services, `ports` for listeners, their owners and live connections, `hosts` for the hosts file: entries, groups, profiles, backups and the DNS cache, `disk` for disk space: volumes, folders by size, caches, large files and duplicates, with safe cleanup, plus a file manager (copy, move, rename, archive, permissions), `cron` for scheduled jobs: your crontab, system cron, systemd timers, launchd and Task Scheduler, `firewall` for ufw, firewalld, nftables, iptables and the macOS and Windows firewalls, with presets, an exposure check and lockout protection, `proc` for processes: live CPU and memory, a process tree, apps grouped by name, signals, priorities and safe kills, `net` for interfaces, DNS lookups, watched ping/TCP/HTTP checks and trace route, `env` for runtimes, version managers, PATH and environment variables, `git` for every repository under your folders: state, branches, stashes, fetch and fast-forward pull, `backup` for folder and database backup jobs with schedules, verify and restore, `db` for Postgres, MySQL/MariaDB, Redis and SQLite, with a query runner, `users` for accounts, groups, sudo rights, SSH keys and logins, with lockout guards, `logs` for reading, following, searching and cleaning logs (files, journald, docker, the Windows event log), `health`, one status sheet for the machine with thresholds, custom checks and a `--check` for cron, `runners` for GitHub Actions self-hosted runners: download, register, run as a service, watch jobs and remove, and `wsl` (Windows) for WSL distros: shell, start and stop, default, export and import, disk compaction and unregister. |

<p align="center">
  <a href="https://www.buymeacoffee.com/sharafas.om"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" alt="Buy Me A Coffee" height="50"></a>
</p>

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

| Option         | Environment   | Meaning                    | Default                                                                                            |
| -------------- | ------------- | -------------------------- | -------------------------------------------------------------------------------------------------- |
| `--dir DIR`    | `TOOLBOX_DIR` | where the toolbox lives    | `~/.local/share/cli-toolbox`                                                                       |
| `--ref REF`    | `TOOLBOX_REF` | branch or tag to install   | newest `vX.Y.Z` tag                                                                                |
| `--name NAME`  |               | name of the command        | `toolbox`                                                                                          |
| `--bin DIR`    |               | where the launcher goes    | first writable of `~/.local/bin`, `~/bin`, `/usr/local/bin` already on `PATH`, else `~/.local/bin` |
| `--no-install` |               | fetch only, add no command |                                                                                                    |
| `-h`, `--help` |               | show the bootstrap help    |                                                                                                    |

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

| Platform   | Shell                                                            |
| ---------- | ---------------------------------------------------------------- |
| 🍎 macOS   | the stock `/bin/bash` 3.2, no Homebrew needed                    |
| 🐧 Linux   | bash 4 or 5                                                      |
| 🪟 Windows | **Git Bash** (not `cmd` or PowerShell: they have no bash or pty) |

**Optional extras**, each needed for one feature only:

- `git`: for `toolbox update`.
- `curl` + `tar`: for the bootstrap when git is absent.
- `node` + `npm`: for installing coding agents with the `agents` tool.
- `docker` (and its compose plugin): for the `docker` tool.
- `nginx` (and `sudo` for a system install): for the `nginx` tool.
- `certbot` or `acme.sh` (the `ssl` tool can install acme.sh), plus `openssl` for expiry dates: for the `ssl` tool.
- The OpenSSH client (`ssh`, `ssh-keygen`, `ssh-add`): for the `ssh` tool.
- `systemctl`, `rc-service`, `launchctl` or `sc.exe` (and `sudo` for system services): for the `services` tool.
- `ss`, `netstat` or `lsof` (Windows: the built-in `netstat` and `tasklist`; `sudo` to see other users' sockets): for the `ports` tool.
- `awk` (every system has one; `sudo` on Linux and macOS, an elevated Git Bash on Windows, to write the system file): for the `hosts` tool.
- `df`, `du`, `find`, `ls`, `cksum`, `cmp` and `tar` (every system has them; `gio`, `trash-put`, `trash` or PowerShell for the trash; `zip` / `unzip` or bsdtar — Windows' own `tar.exe`, macOS `tar` — for `.zip` archives): for the `disk` tool.
- `crontab` (cronie, cron or busybox crond), `systemctl` for timers, or Windows `schtasks` (built in): for the `cron` tool.
- `ufw`, `firewall-cmd`, `nft` or `iptables` (`sudo` to read and change the rules; macOS and Windows: built in, an elevated Git Bash for Windows changes): for the `firewall` tool.
- `useradd`/`usermod` (shadow) or BusyBox `adduser`, `sudo` and `visudo` (Linux); `dscl`/`sysadminctl` (macOS); `net.exe` (Windows): for the `users` tool. Changes need root (sudo) or an elevated Git Bash.
- `ps` and `/proc` (Linux), `ps`, `sysctl` and `vm_stat` (macOS), or
  `powershell.exe` (Windows; `tasklist.exe` alone gives a reduced view):
  for the `proc` tool. `sudo` to act on other users' processes.
- `ping` and `nslookup` (or `dig`), `traceroute`/`tracepath` (`tracert` on Windows) and `curl` for HTTP checks: for the `net` tool. Nothing else is needed; `ip` or `ifconfig` reads the interfaces (`ipconfig` on Windows).
- Nothing extra for `env`. It uses whatever version managers it finds (nvm, fnm, volta,
  nvm-windows, pyenv, pyenv-win, uv, conda, goenv, sdkman, jenv, rbenv, rvm,
  rustup) and the OS package manager (winget, brew, apt-get, dnf, apk) for
  runtime installs. On Windows it reads the user and system PATH with `reg`.
- `git`: for the `git` (Repos) tool.
- `tar` and `gzip` for the `backup` tool; `rsync` for its snapshot mode, and
  `pg_dump`/`pg_restore`, `mysqldump`, `sqlite3`, `redis-cli` (or `docker`,
  for databases in containers) for database jobs.
- `psql` / `mysql` (or `mariadb`) / `redis-cli` / `sqlite3` for the `db` tool —
  or just `docker` for database containers (it talks to them through
  `docker exec`, no client needed); `pg_dump`/`mysqldump` for dumps of
  non-container servers.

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

| Key                                                                    | Action                                                           |
| ---------------------------------------------------------------------- | ---------------------------------------------------------------- |
| <kbd>↑</kbd> <kbd>↓</kbd> · <kbd>j</kbd> <kbd>k</kbd>                  | move                                                             |
| <kbd>PgUp</kbd> <kbd>PgDn</kbd>                                        | jump a page                                                      |
| <kbd>Home</kbd> <kbd>End</kbd> · <kbd>g</kbd> <kbd>G</kbd>             | first / last                                                     |
| <kbd>←</kbd> <kbd>→</kbd> · <kbd>Tab</kbd> · <kbd>h</kbd> <kbd>l</kbd> | switch tool group                                                |
| <kbd>Enter</kbd> · <kbd>o</kbd>                                        | run the selected tool                                            |
| <kbd>/</kbd>                                                           | search (<kbd>Enter</kbd> keeps the query, <kbd>Esc</kbd> clears) |
| <kbd>s</kbd>                                                           | settings                                                         |
| <kbd>r</kbd>                                                           | rescan `tools/`                                                  |
| <kbd>u</kbd>                                                           | remove the `toolbox` command (asks first)                        |
| <kbd>Ctrl</kbd>+<kbd>T</kbd>                                           | select text with the mouse, to copy it                           |
| <kbd>O</kbd>                                                           | open the related tool: ports → firewall / docker, proc → docker, docker and services → logs, nginx → ssl|
| <kbd>?</kbd>                                                           | help                                                             |
| <kbd>q</kbd> · <kbd>Ctrl</kbd>+<kbd>C</kbd>                            | quit                                                             |

**Mouse:** click a row to select, click again to run, click a group tab to
switch to it, scroll with the wheel.

**Copying text:** press <kbd>Ctrl</kbd>+<kbd>T</kbd> in any tool. The screen
freezes and the mouse selects text as in a plain terminal; copy with your
terminal's own key (Windows Terminal: <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>C</kbd>).
<kbd>Tab</kbd> shows the selected item's details alone, with long values in
full. <kbd>Esc</kbd> goes back.

**Detail pane (every tool but `agents`):** when the details on the right are
longer than the screen they scroll. Press <kbd>]</kbd> (or click the pane)
and <kbd>↑</kbd> <kbd>↓</kbd>, <kbd>PgUp</kbd> <kbd>PgDn</kbd>,
<kbd>g</kbd> <kbd>G</kbd> scroll it; <kbd>Esc</kbd> or <kbd>[</kbd> go back
to the list. <kbd>Shift</kbd>+<kbd>↑</kbd> <kbd>↓</kbd> and the mouse wheel
over the pane scroll it at any time. The pane shows `▲ 4-12/31 ▼` and a
scroll thumb on the divider when there is more.

**Cancelling:** <kbd>Esc</kbd> stops the scan that is running. While an action
runs (the status line says which), press <kbd>Esc</kbd> twice: it may be half
done.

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

| Key                                                                                                    | Action                               |
| ------------------------------------------------------------------------------------------------------ | ------------------------------------ |
| <kbd>Enter</kbd> · <kbd>o</kbd>                                                                        | open (installs first if missing)     |
| <kbd>i</kbd>                                                                                           | install                              |
| <kbd>u</kbd>                                                                                           | uninstall (asks first)               |
| <kbd>c</kbd>                                                                                           | clear the agent's cache (asks first) |
| <kbd>r</kbd>                                                                                           | re-detect what is installed          |
| <kbd>←</kbd> <kbd>→</kbd> · <kbd>h</kbd> <kbd>l</kbd> · <kbd>Tab</kbd> <kbd>Shift</kbd>+<kbd>Tab</kbd> | switch tab                           |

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

| Key                                              | Action                                                                                                                                                                                                             |
| ------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| <kbd>Enter</kbd> · <kbd>o</kbd>                  | main action, shown in the footer: shell into a running container or start a stopped one · run a container from an image · inspect a volume or network · `up -d` or logs for a compose project · prune a system row |
| <kbd>t</kbd>                                     | start / stop (compose: up / stop)                                                                                                                                                                                  |
| <kbd>R</kbd>                                     | restart                                                                                                                                                                                                            |
| <kbd>p</kbd>                                     | pause / resume (compose: pull images)                                                                                                                                                                              |
| <kbd>e</kbd> · <kbd>L</kbd>                      | shell (bash if the image has it, else sh) · the whole log, opened at its newest line, scroll back to the start, <kbd>f</kbd> follows live (compose: follow)                                                        |
| <kbd>v</kbd>                                     | inspect (compose: resolved config; system: `docker info`)                                                                                                                                                          |
| <kbd>i</kbd>                                     | new: run a container (image, name, ports, env, options, command), pull an image, create a volume or network                                                                                                        |
| <kbd>K</kbd> · <kbd>d</kbd>                      | kill · remove (compose: `down`); both ask first                                                                                                                                                                    |
| <kbd>c</kbd>                                     | prune what the sheet lists: asks first, asks separately before touching named volumes or all unused images, and takes a minimum age (`12h`, `7d`; anything else cancels)                                           |
| <kbd>x</kbd>                                     | clear container logs: the selected or marked containers, or all of them from the system sheet; shows each log's size first                                                                                         |
| <kbd>Space</kbd> · <kbd>a</kbd> · <kbd>Esc</kbd> | mark a row · mark all / none · drop the marks; <kbd>d</kbd> <kbd>t</kbd> <kbd>R</kbd> <kbd>K</kbd> <kbd>x</kbd> then act on every marked row with one confirmation                                                 |
| <kbd>H</kbd>                                     | image layer history                                                                                                                                                                                                |
| <kbd>S</kbd> · <kbd>X</kbd>                      | live `docker stats` · switch docker context                                                                                                                                                                        |
| <kbd>1</kbd>–<kbd>6</kbd>                        | jump to a sheet                                                                                                                                                                                                    |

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

| Key                             | Action                                                                                                                                                                            |
| ------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd> | main action, shown in the footer: edit a site or config file · open a log · run a server row                                                                                      |
| <kbd>t</kbd>                    | enable / disable a site (symlink in `sites-enabled`, or rename to `*.disabled`) · start / stop the service                                                                        |
| <kbd>e</kbd> · <kbd>v</kbd>     | edit in `$VISUAL` / `$EDITOR` (`sudo -e` for system files) · view in a pager                                                                                                      |
| <kbd>i</kbd>                    | new site from a template: static files, reverse proxy (with forwarded and websocket headers) or redirect, with the option to edit it before it is tested; never overwrites a file |
| <kbd>I</kbd>                    | import a config file you already have (any path): copy it in, or link to it so your file stays the one you edit; enable now or later                                              |
| <kbd>C</kbd> · <kbd>n</kbd>     | copy a site under a new name (written disabled, opens the editor) · rename a site (its `sites-enabled` link follows)                                                              |
| <kbd>d</kbd>                    | remove a site (asks first; for a linked file only the link goes)                                                                                                                  |
| <kbd>L</kbd> · <kbd>x</kbd>     | a site's or a log's whole file, opened at its newest line, scroll back to the start, <kbd>f</kbd> follows live · empty a log in place (asks first)                                |
| <kbd>R</kbd> · <kbd>T</kbd>     | test the config, then reload only if it passed · run the config test                                                                                                              |
| <kbd>1</kbd>–<kbd>4</kbd>       | jump to a sheet                                                                                                                                                                   |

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

### `ssl`: Let's Encrypt certificates (certbot and acme.sh), wildcards included

```sh
toolbox ssl                 # open the SSL manager
toolbox ssl --list          # plain tables: certificates, DNS API keys, renewal jobs
toolbox ssl --help          # usage and key map
```

It also runs on its own: `tools/ssl/run.sh`. It manages **Let's Encrypt
certificates only**, through either of two engines:

- **certbot** (Linux, macOS; runs through `sudo` when you are not root), and
- **acme.sh** (a shell script, no Python, runs as you; about 150 DNS
  providers built in, GoDaddy included). The tool always asks it for
  Let's Encrypt (`--server letsencrypt`), not acme.sh's default CA.

`openssl` is only used to read expiry dates, `curl` to install acme.sh and
to test an API key.

Three sheets: **certs** (every Let's Encrypt certificate from both engines:
days left, names, method, how it renews, where it is installed), **dns** (API
keys per DNS provider: GoDaddy, Cloudflare, DigitalOcean, Route 53,
Namecheap, Linode, OVH, Porkbun, NameSilo, Vultr, DuckDNS) and **setup**
(install certbot or acme.sh, turn their renewal job on). Expiry shows as
green, amber within 30 days, coral once expired.

| Key                             | Action                                                                                                                                                           |
| ------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd> | certs: details · dns: set the provider's API key · setup: run that step                                                                                          |
| <kbd>i</kbd>                    | request a new certificate (single names, several names, wildcards)                                                                                               |
| <kbd>R</kbd>                    | renew now (optionally forced); a manual-DNS certificate walks through its TXT records again                                                                      |
| <kbd>E</kbd>                    | change a certificate's domains (requested again with the same engine and key)                                                                                    |
| <kbd>I</kbd>                    | install: acme.sh copies key + full chain into a folder and runs a reload command after every renewal; certbot gets a deploy hook (e.g. `systemctl reload nginx`) |
| <kbd>A</kbd>                    | certbot auto-renew on/off (its `autorenew` switch; offers to enable a disabled timer)                                                                            |
| <kbd>T</kbd>                    | certs: `certbot renew --dry-run` · dns: test the API key (GoDaddy, Cloudflare)                                                                                   |
| <kbd>X</kbd>                    | revoke (you type the name to confirm), optionally deleting it                                                                                                    |
| <kbd>d</kbd>                    | delete a certificate · forget a saved API key                                                                                                                    |
| <kbd>1</kbd>–<kbd>3</kbd>       | jump to a sheet                                                                                                                                                  |

**What a request asks.** Domains, engine, method, key type (`ec` or `rsa`)
and "staging first? [y/N]" — Enter means a real, trusted (production)
certificate. Then "more options? [y/N]": Enter skips it; `y` asks for the
account e-mail, the key size (RSA 2048/3072/4096) or curve (256/384), a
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
hosts. That is gone; files in `tools/ssl/certs/` are left untouched, and if
the old daily self-signed renewal job is still installed the **setup** sheet
offers to remove it.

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

| Key                                        | Action                                                                                                                                                                                                                                             |
| ------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd>            | connect to the host · show a key (fingerprints, random art) · add/remove a key in the agent · start/stop a tunnel                                                                                                                                  |
| <kbd>i</kbd>                               | new host (address, user, port, key picker, ProxyJump, agent forwarding, keep-alive, any extra option) · generate a key (ed25519, ed25519-sk hardware key, ecdsa, rsa 4096) · add a host key (`ssh-keyscan`, fingerprints shown first) · new tunnel |
| <kbd>e</kbd> · <kbd>C</kbd> · <kbd>n</kbd> | edit a host block in your editor · duplicate it · rename it (ProxyJump lines that hop through it follow); on keys: change the comment · rename (IdentityFile lines follow)                                                                         |
| <kbd>T</kbd> · <kbd>R</kbd>                | test the login of one host (or a tunnel's port) · test every host at once, in parallel                                                                                                                                                             |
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
**OpenRC** (Alpine, Gentoo), **launchd** (macOS), **Windows services**
(`sc.exe`) or **SysV init** (`/etc/init.d` on Debian and Red Hat). System
services need `sudo`, used only for the step that needs it; on Windows,
changes need Git Bash started as administrator (it says so instead of
failing halfway). SysV has no supervisor, so a service made there runs in
the background and is stopped by pid.

Four sheets: **services** (failed first, then running; state, start at
boot, PID, memory, CPU time, restarts, restart policy, unit file and
drop-ins), **failed** (failed and crash-looping services with their last log
lines), **timers** (systemd timers and launchd interval jobs: next and last
run, schedule, what they start) and **boot** (the slowest units from
`systemd-analyze blame`).

| Key                             | Action                                                                                                                                                                                                                                                                |
| ------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd> | status plus an actions menu (start, stop, restart, reload, boot on/off, logs, view) · on a timer: run it now · on the boot sheet: the unit's critical chain                                                                                                           |
| <kbd>t</kbd> · <kbd>R</kbd>     | start / stop · restart (in the background when no password is needed)                                                                                                                                                                                                 |
| <kbd>b</kbd>                    | start at boot on / off (Windows: pick automatic, delayed, manual or disabled)                                                                                                                                                                                         |
| <kbd>L</kbd>                    | the whole log (journal or the service's log file), opened at its newest line, scroll back to the start, <kbd>f</kbd> follows live; `log stream` on macOS, the event log on Windows                                                                                    |
| <kbd>v</kbd> · <kbd>D</kbd>     | view the unit file and its drop-ins · dependencies, both ways                                                                                                                                                                                                         |
| <kbd>e</kbd> · <kbd>E</kbd>     | edit an override that survives package updates (`systemctl edit`, `/etc/conf.d/<name>`, your own plist, the SysV init script) · edit the full unit (asks first); on Windows edit the SCM record (display name, binary path, dependencies, description)                |
| <kbd>M</kbd> · <kbd>c</kbd>     | mask / unmask (asks first; systemd only) · clear a failed state (`reset-failed`, OpenRC `zap`)                                                                                                                                                                        |
| <kbd>T</kbd>                    | verify the unit file (`systemd-analyze verify`, `sh -n`, `plutil -lint`, the Windows SCM record and its binary)                                                                                                                                                       |
| <kbd>i</kbd> · <kbd>d</kbd>     | new service from a template (command, user, working folder, restart policy, type, environment, wait for the network) · remove a service you created (never one a package installed; on Windows `sc delete` after saving the SCM record, and the binary stays on disk) |
| <kbd>S</kbd>                    | switch between system and user services (systemd, launchd)                                                                                                                                                                                                            |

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

| Key                                        | Action                                                                                                                                                                                                       |
| ------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| <kbd>Enter</kbd> · <kbd>o</kbd>            | listening: what it is plus an actions menu · connections: details with reverse DNS · check: probe it now                                                                                                     |
| <kbd>K</kbd>                               | kill the owner: TERM first, KILL only if it is still running after 3 s and you say so (Windows: `taskkill`, then `/F`)                                                                                       |
| <kbd>t</kbd>                               | stop the owner the proper way: `docker stop` for a published container port, `systemctl stop` for a unit, `brew services stop`, or `sc stop` for a Windows service (pick one when a `svchost` hosts several) |
| <kbd>v</kbd>                               | the full process view: command line, status, open network files (`lsof -p`) or `tasklist /V`                                                                                                                 |
| <kbd>i</kbd> · <kbd>d</kbd>                | watch a port or `host:port` (saved in `tools/ports/watch.conf`) · stop watching it                                                                                                                           |
| <kbd>R</kbd>                               | probe every watched port in parallel (3 s timeout each)                                                                                                                                                      |
| <kbd>f</kbd>                               | find the next free ports from a number, and offer to watch the first                                                                                                                                         |
| <kbd>p</kbd> · <kbd>S</kbd> · <kbd>A</kbd> | hide loopback-only rows · rescan as root (every owner) · auto-refresh off / 2 / 5 / 10 s                                                                                                                     |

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

| Key                             | Action                                                                                                                                         |
| ------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd> | edit an entry · expand a folded group · show a group's entries · apply a profile · restore a backup                                            |
| <kbd>i</kbd>                    | add an entry (address defaults to `127.0.0.1`; warns when the name already points elsewhere and offers to switch the old line off) · new group |
| <kbd>e</kbd> · <kbd>E</kbd>     | edit the line (address, names, comment) · edit the whole file in your editor (checked before it is written)                                    |
| <kbd>t</kbd>                    | switch an entry or a whole group on / off (a disabled line starts with `#~`)                                                                   |
| <kbd>d</kbd>                    | remove a name, a line, a group (keep its entries or delete them), a profile or a backup (asks first)                                           |
| <kbd>m</kbd> · <kbd>x</kbd>     | move an entry into a group (a new name makes one; `-` takes it out) · split a line into one name per line                                      |
| <kbd>I</kbd>                    | import a hosts file or block list (file or https URL) into a group: replace, append or new, with a preview and a size guard                          |
| <kbd>T</kbd>                    | resolve the name now through the system resolver                                                                                               |
| <kbd>p</kbd> · <kbd>v</kbd>     | save the file as a profile · view the file, or the diff against a profile or backup                                                            |
| <kbd>n</kbd> · <kbd>f</kbd>     | rename a group · fold / unfold a big group                                                                                                     |
| <kbd>F</kbd>                    | flush the DNS cache (`ipconfig /flushdns`, `dscacheutil` + `mDNSResponder`, `resolvectl`, `nscd` or `dnsmasq`)                                 |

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
of the folder alone). Six sheets: **volumes** (size, used, free, a usage
meter, filesystem type, mount options and, on Linux, inode use), **explore**
(the folder you are in, biggest first; folders are measured in the
background a few at a time and fill in as they finish, and a folder you
already measured opens instantly), **caches** (the caches of npm, Yarn,
pnpm, Bun, pip, uv, Poetry, Cargo, Go, Gradle, Maven, Composer, NuGet, Deno,
Playwright, Hugging Face, VS Code, Chrome, Edge, Firefox, Homebrew, Xcode,
Android, apt, dnf, apk, pacman, the systemd journal, Docker's build cache,
the trash and old temp files, whichever exist here), **large** (the biggest
files over a size you choose) and **dupes** (identical files: same size,
then the same checksum; hard links are not counted as waste) and **files**, a
file manager (below).

| Key                                 | Action                                                                                                                                                                                                                                                |
| ----------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd>     | explore a volume · open a folder · view a file · clean a cache · list a duplicate group                                                                                                                                                               |
| <kbd>Backspace</kbd> · <kbd>J</kbd> | up one folder (the folder you came from stays selected) · jump to any path (`~`, relative, or a Windows `C:\` path)                                                                                                                                   |
| <kbd>d</kbd>                        | delete: the trash first (`gio`, `trash-put`, macOS `trash` / Finder, the Windows Recycle Bin), or permanently (more than 1 GB, or a folder not measured yet, needs `yes` typed); on DUPES, keep one copy and remove the others                        |
| <kbd>c</kbd>                        | clean a cache with its own tool (`npm cache clean --force`, `go clean -cache`, `brew cleanup`, `apt-get clean`, `docker builder prune`, `journalctl --vacuum-time`…), or by emptying its folder when that tool is missing; the freed size is reported |
| <kbd>x</kbd> · <kbd>X</kbd>         | exclude a folder from listings and searches (saved in `excludes.conf`) · show excluded rows again                                                                                                                                                     |
| <kbd>S</kbd> · <kbd>R</kbd>         | minimum size for LARGE / DUPES · measure or search again                                                                                                                                                                                              |
| <kbd>O</kbd> · <kbd>v</kbd>         | open the folder in Explorer / Finder / your file manager · view a file (its start, with control characters shown) or a folder listing                                                                                                                 |
| <kbd>p</kbd>                        | show system filesystems too (tmpfs, snaps, macOS system volumes)                                                                                                                                                                                      |
| <kbd>B</kbd> · <kbd>M</kbd>         | bookmark the folder you are in (`J` then lists bookmarks by number; saved in `bookmarks.conf`) · the same folder on the other sheet (EXPLORE sizes ↔ FILES)                                                                                           |

**FILES** lists a folder at once (one `ls`, nothing is measured): folders
first, then files, sorted by name, size, date or type (`S`), hidden entries
(dot names, and on Windows the hidden attribute) on `.`. Owners show by
name; names with odd characters are listed, control characters drawn as
`?`. `Space` marks entries (`a` all, `Esc` none); the actions below take
the marks, or the selected entry when nothing is marked.

| Key                                        | Action                                                                                                                                                                                                                                                                                  |
| ------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>Backspace</kbd>    | open a folder, view a file, list an archive · up one folder                                                                                                                                                                                                                             |
| <kbd>i</kbd> · <kbd>n</kbd> · <kbd>e</kbd> | new folder or empty file · rename · edit in `$VISUAL` / `$EDITOR` (`sudo -e` when the file is not yours)                                                                                                                                                                                |
| <kbd>y</kbd> · <kbd>m</kbd> · <kbd>P</kbd> | copy · cut · paste here; a name that is already there asks: overwrite a file, merge a folder into the one there, keep both (`name (copy).ext`) or skip, a capital answer for all the rest; a folder is never pasted into itself. Copies and moves show their progress; Ctrl-C stops one |
| <kbd>C</kbd>                               | duplicate next to the original (`name (copy).ext`, `name (copy 2).ext`, …)                                                                                                                                                                                                              |
| <kbd>d</kbd>                               | delete: trash first, or permanently (a folder needs `yes` typed); each entry passes the same safety rules as EXPLORE                                                                                                                                                                    |
| <kbd>z</kbd> · <kbd>Z</kbd>                | pack into a `.tar.gz`, `.tgz`, `.tar` or `.zip` · unpack an archive (or a `.gz`) into a new folder next to it                                                                                                                                                                           |
| <kbd>A</kbd>                               | permissions (`chmod`: `644`, `u+x`, …; optionally inside folders too); not on Windows, where ACLs apply                                                                                                                                                                                 |
| <kbd>O</kbd> · <kbd>Y</kbd>                | open with its app (a folder: the file manager) · copy the path to the clipboard                                                                                                                                                                                                         |

Every change runs on the plain terminal with the command shown, and uses
`sudo` only when the folder is not writable.

LARGE and DUPES search the folder that is open on EXPLORE (the header says
which). **Safety.** `d` never removes `/`, a drive or mount point, your home
folder or anything above it, your main folders (Documents, Downloads, …),
`~/.ssh`, system folders (`/usr`, `/etc`, `C:\Windows`, `Program Files`, …)
or this toolbox — FILES' move, rename and delete follow the same rules. A cache is only emptied when it is at least two levels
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

| Key                             | Action                                                                                                                                                                                                                                                                                         |
| ------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>e</kbd> | edit a job (schedule presets or any expression, the next runs shown before saving) · edit a system file, a timer unit or a task's command and start time                                                                                                                                       |
| <kbd>i</kbd>                    | new job: every N minutes, hourly, daily, weekdays, weekly, monthly, at boot, or any cron expression; optional working folder and log file; a new `cron.d` file, systemd timer (OnCalendar checked by `systemd-analyze`) or Task Scheduler task (a program, or a bash command through Git Bash) |
| <kbd>E</kbd>                    | edit the whole crontab in your editor; every line is checked before it is installed                                                                                                                                                                                                            |
| <kbd>t</kbd>                    | pause / resume a job (a `#~ ` marker, so it comes back exactly as it was) · a run-parts script's execute bit · a timer on/off · a task enabled/disabled                                                                                                                                        |
| <kbd>x</kbd>                    | run it now; crontab jobs can run with cron's own environment (`env -i`, the crontab's `PATH`/`SHELL`, `%` as stdin) to find "works in my shell, not in cron" problems                                                                                                                          |
| <kbd>d</kbd> · <kbd>C</kbd>     | remove (with the comment above it, if you like) · duplicate a job, paused by default                                                                                                                                                                                                           |
| <kbd>L</kbd> · <kbd>v</kbd>     | the job's log file, or cron's own log / the timer's journal: opened at its newest line, scroll back to the start, <kbd>f</kbd> follows live · view the line, the next 10 runs, its environment and checks                                                                                      |
| <kbd>N</kbd>                    | next-run calculator: type any cron expression and see it in words with its next 10 runs                                                                                                                                                                                                        |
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

### `firewall`: rules, exposure, presets and lockout protection

```sh
toolbox firewall            # open the Firewall manager
toolbox firewall --list     # plain tables: status, rules, exposure, presets
toolbox firewall --help     # usage and key map
```

It also runs on its own: `tools/firewall/run.sh` (`--list` works from a
copy of the folder alone; the exposure table then needs the toolbox's
`lib/ports.sh` and is skipped). It finds the firewall the host uses:
**ufw**, **firewalld**, **nftables**, **iptables** (Linux), the
**application firewall** (macOS, with pf shown read-only) or **Windows
Defender Firewall**; `X` switches when several are installed. Reading the
rules needs root on Linux: the tool uses `sudo -n` when that works without
a password, otherwise `S` asks for sudo once.

Four sheets: **status** (on/off, default policies, logging, profiles or
zones, your SSH session, other backends, backups, a running undo timer),
**rules** (normalized: action, direction, protocol, ports, source, comment;
`p` adds outbound, disabled and non-input-chain rules), **exposure** (every
listening port × the rules: _open_ by a rule, _blocked_, _unfiltered_,
_exposed_ when a database-like service is reachable with no rule, _idle_
when a rule allows a port nothing listens on, _local_ for loopback) and
**presets** (web, ssh, mail, dns, keep-databases-local, Docker Swarm,
Kubernetes node, WireGuard, RDP-from-LAN, plus your own in `presets.conf`).

| Key                                        | Action                                                                                                                                                                                                                                        |
| ------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd>                           | status: turn on/off, set a default policy, logging, a profile or zone target, save for boot, restore a backup · rules: view · exposure: allow (anywhere or from a source) or deny that port · presets: apply (only the missing rules)         |
| <kbd>i</kbd>                               | add a rule: allow / deny / reject (ufw: limit), in / out, tcp / udp / any (any becomes a TCP and a UDP rule), a port, list or range, from anywhere or an address or network, a comment (Windows: the rule name) · presets sheet: a new preset |
| <kbd>e</kbd> · <kbd>d</kbd> · <kbd>t</kbd> | edit a rule (Windows: in place; elsewhere delete + add, shown together) · delete a rule, a backup or your preset · turn a rule on/off (Windows; macOS: allow/block an app) or the firewall itself                                             |
| <kbd>B</kbd> · <kbd>U</kbd>                | back up every rule (backend-native: `/etc/ufw` or `/etc/firewalld` archive, `nft list ruleset`, `iptables-save`, `netsh advfirewall export`) · restore a backup, or undo the last change now                                                  |
| <kbd>v</kbd> · <kbd>L</kbd>                | the backend's own listing (a rule's chain, a Windows rule in full, the process behind an exposed port) · the firewall log, opened at its newest line, scroll back to the start, <kbd>f</kbd> follows live                                     |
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

### `proc`: processes, CPU and memory, trees, signals and priorities

```sh
toolbox proc                # open the Process manager
toolbox proc --list         # system summary, top processes by CPU, apps by memory
toolbox proc --help         # usage and key map
```

It also runs on its own: `tools/proc/run.sh`, and `--list` works from a lone
copy of the folder. One background scan per refresh reads the whole process
table: `ps` plus `/proc/<pid>/stat` on Linux (busybox too), `ps` and
`sysctl` on macOS, and one PowerShell call (`Win32_Process`) on Windows.
CPU % is measured between two scans, like `top`: per core, so a busy
multi-threaded process can pass 100 %. The list refreshes itself every
5 seconds (10 on Windows; `A` changes it).

Four sheets: **top** (every process, sorted by CPU, memory, pid, name or CPU
time), **tree** (parents and children, foldable), **apps** (processes
grouped by name: count, total CPU and memory) and **system** (CPU and memory
with history, swap, load, uptime, process counts, the top consumers). The
detail pane shows a CPU sparkline per process, memory, user, threads,
priority, start time, CPU time, the parent chain, children, the systemd
unit or container (Linux), the Windows services inside a `svchost`, the
ports it listens on and the full command line.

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
| <kbd>v</kbd> · <kbd>A</kbd>                | everything about the process (`/proc` status, cwd, open files, limits, cgroup; `lsof -p`; `tasklist /V`) · auto-refresh off / 2 / 5 / 10 s      |

**Safety.** pid 0, 1 (and 2 on Linux, 4 on Windows), kernel threads and the
toolbox itself are never signalled. The processes carrying your session
(your shell, terminal, SSH login) and system processes (sshd, systemd,
dockerd, svchost, lsass, explorer, …) need their pid typed back — or, for
several at once, their count. Other users' processes go through `sudo`, and
the exact command is printed first.

### `net`: interfaces, DNS, checks and trace route

```sh
toolbox net                 # open the Network Toolkit
toolbox net --list          # plain tables: interfaces, routes, DNS servers, watched checks
toolbox net --help          # usage and key map
```

It also runs on its own: `tools/net/run.sh`. It reads the interfaces with
`ip` (or `ifconfig`, `ipconfig /all` on Windows), and asks DNS with `dig`
when it is installed, otherwise with `nslookup` (Windows, macOS and busybox
all have one). **Nothing leaves this machine until you ask**: lookups,
checks and traces run when you press a key, and the header says `offline`
until you switch on auto-checks (`A`) or the public-IP lookup (`P`).

Five sheets: **interfaces** (addresses, gateway, DNS, MAC, MTU, DHCP lease,
traffic, Wi-Fi network and signal), **dns** (a lookup console: A, AAAA,
CNAME, MX, TXT, NS, SOA, CAA, SRV, PTR from the system resolver or a server
you name, with the answer compared across 1.1.1.1, 8.8.8.8 and 9.9.9.9 and
a warning when the hosts file or a cache answers differently), **checks**
(watched targets with status, latency history and a sparkline), **path**
(trace route, hop by hop as the routers answer, then 5 pings per hop to see
where packets are lost) and **info** (hostname, default route, resolvers,
public IP, Wi-Fi, routes, neighbours, proxy, DNS cache).

| Key                                        | Action                                                                                                                 |
| ------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd>            | main action, shown in the footer: raw interface view · ask again · check now · probe every hop · the info row's action |
| <kbd>i</kbd>                               | new DNS lookup (DNS) · add a check (CHECKS) · new trace (PATH)                                                         |
| <kbd>e</kbd> · <kbd>E</kbd>                | edit a check (a form; Enter keeps a value, `-` clears it) · open `watch.conf` in your editor                           |
| <kbd>d</kbd> · <kbd>c</kbd>                | remove a lookup, a check (asks) or the trace · clear the lookups / a check's history                                   |
| <kbd>t</kbd>                               | pause / resume a check · stop a running trace                                                                          |
| <kbd>R</kbd>                               | run every check (CHECKS) · ping every hop 5 times (PATH)                                                               |
| <kbd>m</kbd>                               | compare a lookup across the system resolver and 1.1.1.1, 8.8.8.8, 9.9.9.9                                              |
| <kbd>A</kbd>                               | auto-checks off / every 30 / 60 / 300 s (a toast names a target that goes down or comes back)                          |
| <kbd>p</kbd> · <kbd>T</kbd> · <kbd>w</kbd> | ping · trace route · whois the selection (gateway, name, target or hop)                                                |
| <kbd>W</kbd> · <kbd>y</kbd>                | watch the selection (a gateway, a lookup, a hop) · copy it to the clipboard                                            |
| <kbd>v</kbd>                               | raw output: the interface, the lookup, a verbose `curl -v`, the route or neighbour table                               |
| <kbd>D</kbd> · <kbd>P</kbd>                | flush the DNS cache (asks; needs root or an elevated shell) · look up the public IP (asks first, or "always")          |
| <kbd>1</kbd>–<kbd>5</kbd>                  | jump to a sheet                                                                                                        |

**Checks** live in `watch.conf` next to the tool, one per line:
`kind|target|label|options`, kind `ping`, `tcp` (`host:port`), `http`
(`http(s)://…`) or `dns` (a name). Options are `key=value` pairs separated
by `;`: `timeout`, `slow` (ms before it counts as slow), `paused=1`; HTTP
`expect=200,3xx`, `contains=TEXT`, `method`, `header=Name: value`,
`follow=0`, `insecure=1`, `cert=DAYS` (warn when the certificate expires
sooner); DNS `type`, `server`, `expect=ANSWER`; ping `count`; TCP
`expect=closed`. An HTTP check records status, final URL and the redirect
chain, DNS/connect/TLS/first-byte/total times, size, server address and
days until the certificate expires. Results and the last 30 samples per
check are kept in `state.conf`, options (auto interval, public IP,
resolvers to compare) in `net.conf`; all three files are git-ignored.

### `env`: runtimes, version managers, PATH and variables

```sh
toolbox env                 # open the Dev Environment manager
toolbox env --list          # plain tables: runtimes, versions, PATH, variables, doctor
toolbox env --help          # usage and key map
```

It also runs on its own: `tools/env/run.sh`. Five sheets: **runtimes** (every
copy of node, python, go, java, ruby, rust, php, .NET, deno, bun, git, docker,
kubectl, terraform and the cloud CLIs on PATH, with its version, which copy
wins and who put it there: a version manager, brew, winget, the system),
**versions** (what each version manager holds, the default and the one in
use, the project's pin files), **path** (every PATH entry in order: missing
folders, duplicates, programs hidden by an earlier entry, and the profile
line or registry key it comes from), **vars** (variables from your shell
profiles, the Windows user registry and the usual `*_HOME` ones, secrets
masked) and **doctor** (everything that looks wrong, most with a one-key
fix).

| Key                             | Action                                                                                                                                                                                       |
| ------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd> | main action, shown in the footer: a runtime's versions · use a version as the default · list a PATH folder · edit a variable · go to the issue                                               |
| <kbd>i</kbd>                    | install a version through its manager (`nvm install --lts`, `pyenv install 3.13`, …), or the runtime itself through winget / brew / apt-get / dnf / apk · add a PATH folder · add a variable |
| <kbd>d</kbd>                    | uninstall a version (asks first) · remove a PATH entry · remove a variable                                                                                                                   |
| <kbd>p</kbd>                    | pin a version for a project folder (`.nvmrc`, `.python-version`, `.ruby-version`, `.go-version`, `.java-version` / `.sdkmanrc`, `rust-toolchain.toml`, or the line in `.tool-versions`)      |
| <kbd>K</kbd> · <kbd>J</kbd>     | move a PATH entry up / down (anything else can be put first)                                                                                                                                 |
| <kbd>x</kbd>                    | fix: dedupe PATH · the selected doctor issue (set up a manager, install a pinned version, …)                                                                                                 |
| <kbd>e</kbd> · <kbd>E</kbd>     | edit a variable, or the profile line a PATH entry comes from · edit the profile                                                                                                              |
| <kbd>v</kbd>                    | every copy with its full version output · versions a manager can install · a folder's programs · a masked value                                                                              |
| <kbd>1</kbd>–<kbd>5</kbd>       | jump to a sheet                                                                                                                                                                              |

**Your profile is safe.** Everything the tool writes goes into one marked
block (`# >>> cli-toolbox env >>>` … `# <<< cli-toolbox env <<<`) in
`~/.bashrc` (`~/.zshrc` for zsh, or `ENV_PROFILE`), shown as a diff first and
backed up to `tools/env/backups/` (newest 10 kept). Removing the last thing
in it removes the block and leaves the file as it was. Your own lines are
never rewritten; removing one comments it out after showing the diff. On
Windows, PATH entries and variables can also go to the user registry (every
program sees them), written with `reg` and announced to running programs.

### `git`: every repository under your folders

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
`node_modules`, `vendor`, virtualenvs and caches are skipped.

Four sheets: **repos** (state, ahead/behind, branch, last commit, remote,
default branch, stashes, when it was last fetched, and what needs
attention), then **changes**, **branches** and **stashes** of the repository
selected on the first sheet.

| Key                                        | Action                                                                                                                                                                                                                                            |
| ------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd>            | repos: a shell in the repository · changes: diff · branches: log · stashes: show                                                                                                                                                                  |
| <kbd>F</kbd> · <kbd>P</kbd>                | fetch (`--all --prune`) · pull, fast-forward only; with marks (<kbd>Space</kbd>, <kbd>a</kbd>) on every marked repository. A pull is refused on uncommitted changes, conflicts, a rebase/merge in progress, a detached HEAD or a missing upstream |
| <kbd>t</kbd>                               | changes: stage / unstage (a conflict: mark resolved) · stashes: apply or pop                                                                                                                                                                      |
| <kbd>d</kbd>                               | changes: discard (untracked folders need their name typed) · branches: delete (unmerged ones need the name typed) · stashes: drop                                                                                                                 |
| <kbd>w</kbd> · <kbd>x</kbd>                | switch to a branch · delete branches whose upstream is gone                                                                                                                                                                                       |
| <kbd>v</kbd> · <kbd>L</kbd> · <kbd>e</kbd> | status + log / diff · the whole graph · open in VS Code or `$EDITOR`                                                                                                                                                                              |
| <kbd>i</kbd> · <kbd>E</kbd> · <kbd>S</kbd> | add a folder or clone a URL into one · edit `roots.conf` · sort (attention / name / last commit)                                                                                                                                                  |

The scan never takes a lock (`GIT_OPTIONAL_LOCKS=0`) and never touches the
network: ahead/behind is as fresh as your last fetch, and the detail pane
says when that was. Fetches and pulls run without prompts in the
background (`GIT_TERMINAL_PROMPT=0`, ssh in batch mode); a repository that
needs a password reports it — press `Enter` for a shell there. Remote URLs
are shown with any credentials masked. A repository owned by another user
("dubious ownership") shows as `unsafe`; `Enter` offers to add it to git's
`safe.directory`.

### `backup`: backup jobs for folders and databases

```sh
toolbox backup                      # open the Backup manager
toolbox backup --list               # plain tables: jobs and snapshots
toolbox backup --run home-docs -v   # run one job now (what the scheduler calls)
toolbox backup --verify home-docs   # check the newest snapshot of a job
toolbox backup --help               # usage and key map
```

It also runs on its own: `tools/backup/run.sh` (`--list`, `--run` and
`--verify` work from a copy of the folder alone). A **job** backs up a folder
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
| mysql / mariadb | `mysqldump --single-transaction --routines --triggers` → `.sql.gz`                                                                                                                               |
| sqlite          | `sqlite3 .backup` (safe while the database is in use) → `.sqlite.gz`                                                                                                                             |
| redis           | `redis-cli --rdb` → `.rdb.gz`                                                                                                                                                                    |

Each snapshot gets a `.manifest` next to it (source, time, checksum, file
list). Database sources are `dbname`, `[user@]host[:port]/dbname`, or
`docker:CONTAINER/dbname` (runs the dump inside the container, so no client
is needed on the host; the password comes from the container's own
environment). Passwords are never stored: use `~/.pgpass`, `~/.my.cnf`,
`REDISCLI_AUTH` or the container's environment.

| Key                                        | Action                                                                                                                                                                                                                                                                 |
| ------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd>                           | run the job now in the background (spinner, then a toast) · list a snapshot's contents · read a log entry                                                                                                                                                              |
| <kbd>R</kbd>                               | run in the open terminal with progress                                                                                                                                                                                                                                 |
| <kbd>i</kbd> · <kbd>e</kbd> · <kbd>C</kbd> | new job (wizard: type, source, destination, excludes, tar or rsync, schedule preset or cron expression with the next runs shown, keep N, optional compression level, database user, free-space margin, pre/post hook scripts) · edit · duplicate                       |
| <kbd>E</kbd>                               | edit `jobs.conf` in your editor; bad lines show in coral with the reason                                                                                                                                                                                               |
| <kbd>t</kbd>                               | schedule on / off: a crontab line, or a Task Scheduler task on Windows (`cli-toolbox-backup-<id>`); an entry that no longer matches the job shows "out of date"                                                                                                        |
| <kbd>V</kbd>                               | verify: checksum against the manifest, then `gzip -t` + a full `tar` read, `pg_restore -l`, the dump's "completed" line, sqlite `integrity_check`, the RDB header, or every file of an rsync snapshot                                                                  |
| <kbd>U</kbd>                               | restore: verifies first; a whole snapshot or only files matching a pattern, into a new folder (default) — writing over the original source needs its path typed; databases restore into a new database (default `<db>_restore`), the live one only with its name typed |
| <kbd>x</kbd>                               | apply retention now (lists what goes first)                                                                                                                                                                                                                            |
| <kbd>d</kbd>                               | delete a job (its scheduler entry too; its snapshots only if you type the job id) · delete one snapshot                                                                                                                                                                |
| <kbd>v</kbd> · <kbd>L</kbd>                | the job's line and recent log · a snapshot's manifest · the whole log · this job's log                                                                                                                                                                                 |

**Safety:** a job never runs twice at once (a lock per job; a stale lock
from a crashed run is cleared), a run checks free space at the destination
first (the last snapshot's size + 25 %, plus `min_free` MB), writes to a
hidden `.part` file and renames it only when complete, and deletes old
snapshots only after a successful run. A destination inside the source is
refused. Scheduled runs log to `tools/backup/state/backup.log`.

### `db`: Postgres, MySQL/MariaDB, Redis and SQLite

```sh
toolbox db                  # open the Database Manager
toolbox db --list           # plain table of every server it can see (read-only)
toolbox db --help           # usage and key map
```

It also runs on its own: `tools/db/run.sh`. It finds database containers in
`docker ps` (postgres, mysql, mariadb, redis/valkey images) and talks to them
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

| Key                         | Action                                                                                                                                                                                                                                                                                                                                                                                            |
| --------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd>            | servers → databases (or one schema) → tables → **rows**: all of a table's data: scroll on and the next page is read (`DB_ROWS`, default 100), <kbd>g</kbd> / <kbd>G</kbd> first / last, <kbd>w</kbd> a `WHERE` condition, <kbd>o</kbd> an `ORDER BY`, <kbd>x</kbd> one field per line, <kbd>c</kbd> a count; an object's definition; a key's value, a query, a user's grants                      |
| <kbd>S</kbd>                | schema filter on tables and objects (Postgres): the next schema, then all again — or press <kbd>Enter</kbd> on a schema row under its database                                                                                                                                                                                                                                                    |
| <kbd>f</kbd>                | objects: show one kind — indexes, functions, procedures, aggregates, triggers, sequences, events — then all again                                                                                                                                                                                                                                                                                 |
| <kbd>v</kbd>                | server settings · database or schema info · table **structure** (columns, indexes, constraints, foreign keys, then the DDL) · an object's definition (`CREATE INDEX`, the function or procedure source, the trigger and its function, sequence settings) · key value · full query · grants                                                                                                        |
| <kbd>c</kbd>                | exact row count of the selected table, in the background (the list shows the catalog's estimate)                                                                                                                                                                                                                                                                                                  |
| <kbd>i</kbd>                | new connection · create a database or, for Postgres, a schema in the current one · new user (password asked twice, hidden; optional grant)                                                                                                                                                                                                                                                        |
| <kbd>d</kbd>                | remove a saved connection · drop a database / schema / table / index / function / procedure / trigger / sequence / event / user — you type the name; system databases, the `public` schema, primary keys and built-in or in-use accounts are refused; a Postgres table or schema other objects depend on can be dropped with `CASCADE` after a second yes · delete a Redis key · flush a keyspace |
| <kbd>e</kbd>                | open the engine's own shell (`psql`, `mysql`, `redis-cli`, `sqlite3`) on the selection                                                                                                                                                                                                                                                                                                            |
| <kbd>D</kbd> · <kbd>U</kbd> | dump a server, database, schema or table (`pg_dump` custom or plain, `mysqldump`, Redis RDB, SQLite `.backup`) to `~/db-dumps`, or only a table's rows as CSV (MySQL: tab-separated) · restore a `.dump`/`.sql`/`.sql.gz` into a new database or (typed name) an existing one                                                                                                                     |
| <kbd>x</kbd>                | maintenance: Postgres analyze / vacuum / full vacuum / reindex (on objects: rebuild one index, concurrently on 12+), MySQL analyze / optimize / check, SQLite vacuum / analyze / integrity check                                                                                                                                                                                                  |
| <kbd>K</kbd>                | cancel the selected session's query; <kbd>K</kbd> again within 10 s ends the session (Redis: disconnect the client)                                                                                                                                                                                                                                                                               |
| <kbd>t</kbd> · <kbd>P</kbd> | lock / unlock a user · set a user's password                                                                                                                                                                                                                                                                                                                                                      |
| <kbd>A</kbd> · <kbd>T</kbd> | password for this session · test the servers again                                                                                                                                                                                                                                                                                                                                                |
| <kbd>R</kbd> · <kbd>W</kbd> | run a query on the current database (one line, or the editor) · read-only mode on / off                                                                                                                                                                                                                                                                                                       |
| queries                     | <kbd>Enter</kbd> run the selected query again · <kbd>E</kbd> edit it, then run · <kbd>w</kbd> save it under a name · <kbd>v</kbd> the whole text · <kbd>D</kbd> its rows as CSV (MySQL: TSV) to `~/db-dumps` (one `SELECT`) · <kbd>d</kbd> delete                                                                                                                                                |
| <kbd>1</kbd>–<kbd>7</kbd>   | jump to a sheet                                                                                                                                                                                                                                                                                                                                                                                   |

Every change is printed as the statement or command it runs (passwords as
`***`) before it runs. Names you type for new databases and users must be
plain identifiers; names from the server's catalog are quoted, so nothing you
type is ever pasted into SQL as-is.

### `users`: accounts, groups, sudo, SSH keys and logins

```sh
toolbox users               # open the Users manager
toolbox users --list        # plain tables: users, groups, keys, sudo rules, failed logins
toolbox users --help        # usage and key map
```

It also runs on its own: `tools/users/run.sh`. Works with the shadow tools
(`useradd`, `usermod`, `gpasswd`, `chage`) and BusyBox (`adduser`,
`addgroup`, `passwd`) on Linux, `dscl`/`sysadminctl`/`dseditgroup` on macOS,
and `net user` / `net localgroup` on Windows. Reading other accounts'
password state, the sudoers files, their `authorized_keys` and the auth log
needs root: press <kbd>S</kbd> once to read everything through `sudo`.

Five sheets: **users** (state: can log in, keys only, locked, expired, empty
password, must change; uid, groups, sudo and how it is granted, password age,
account expiry, last login, keys, what sshd's `AllowUsers`/`AllowGroups`/
`PermitRootLogin` say about it), **groups** (members, primary group of,
grants sudo), **keys** (every `authorized_keys` line of every account:
type and size, SHA256 fingerprint, options such as `from=`, `restrict`,
`expiry-time=`; weak RSA/DSA flagged), **logins** (failed attempts per
source address from the auth log, then recent sessions from `last`) and
**sudo** (every sudoers rule, `NOPASSWD` flagged, drop-ins this tool wrote).

| Key                                        | Action                                                                                                                      |
| ------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd>            | edit a user · a group's members · view a key, a login source or a sudo file                                                 |
| <kbd>i</kbd>                               | new user (shell, home, groups, sudo, key-only or password, an SSH key) · group · key · sudo rule                            |
| <kbd>e</kbd> · <kbd>n</kbd>                | edit (shell, full name, groups, home; key options; `visudo` on a sudo file) · rename user or group                          |
| <kbd>t</kbd>                               | lock / unlock a user (and expire it, so SSH keys stop too) · turn a key off/on (`#~`, reversible)                           |
| <kbd>A</kbd>                               | sudo for a user: join the admin group, or a checked rule file in `/etc/sudoers.d` (with or without NOPASSWD); again revokes |
| <kbd>K</kbd>                               | add an SSH key to the selected user (paste or a `.pub` file; `from=`, `restrict`, an expiry date)                           |
| <kbd>w</kbd> · <kbd>P</kbd> · <kbd>E</kbd> | set the password · must change it at next login · account expiry date                                                       |
| <kbd>d</kbd>                               | delete a user (typed name; home folder optional) · group · key · sudo drop-in                                               |
| <kbd>v</kbd> · <kbd>T</kbd> · <kbd>L</kbd> | view details (`id`, `chage -l`, `sudo -l -U`) · check sudoers (`visudo -c`) · the auth log, opened at its newest line, scroll back to the start, <kbd>f</kbd> follows live |
| <kbd>S</kbd> · <kbd>p</kbd>                | rescan as root · show system accounts                                                                                       |

**Guards.** Root, the account you are using (`$SUDO_USER` or `$USER`) and
the last admin who can still log in cannot be deleted, locked, expired or
lose sudo, and the key your current SSH session logged in with (found in the
auth log) cannot be removed or turned off; when that key cannot be known,
removing one of your own keys over SSH asks you to type your account name.
`authorized_keys` writes keep a backup (newest 5), the owner and `0600`
(`.ssh` `0700`), and refuse when the file changed since the scan. A sudo
rule is checked with `visudo -cf` before it is installed (`0440`, root),
then the whole configuration with `visudo -c`; a failure removes it again.
New key-only accounts get `*` as password (not `!`), so sshd without PAM
(Alpine) does not treat them as locked.

### `logs`: read, follow, search and clean logs

```sh
toolbox logs                # open the Logs manager
toolbox logs --list         # plain tables: sources, error counts, top messages, rotation
toolbox logs --check        # count every saved search; exit 1 when one is over its threshold
toolbox logs --check NAME   # one saved search (for cron or monitoring)
toolbox logs --help         # usage and key map
```

It also runs on its own: `tools/logs/run.sh`. One list for every kind of
log on the machine: files under `/var/log` (macOS: also `/Library/Logs` and
`~/Library/Logs`; Windows: `C:\Windows\Logs`) with their rotated copies
folded in, journald (the whole journal and each unit), docker containers,
Windows event log channels and the macOS unified log — plus any file or
folder you add with <kbd>i</kbd>. Nothing is changed without a
confirmation, and root-only logs are read only after you press
<kbd>S</kbd>.

Four sheets: **sources** (size or state, errors and warnings of the last
hour), **errors** (counts per source for the last hour and 24 hours, then
the most repeated messages with numbers and addresses collapsed, so "the
same error 3,000 times" is one row), **space** (everything by size with
rotated copies, the logrotate rule that covers a file, journald usage and
limits, a container's log driver and `max-size`) and **searches** (saved
searches with a threshold).

| Key                                        | Action                                                                                   |
| ------------------------------------------ | ---------------------------------------------------------------------------------------- |
| <kbd>Enter</kbd> · <kbd>o</kbd>            | view a log at its end · a source's errors · a message's examples · run a saved search    |
| <kbd>f</kbd> · <kbd>L</kbd>                | follow live (<kbd>Ctrl-C</kbd> returns)                                                  |
| <kbd>F</kbd>                               | search in the logs: text or regex, time window, severity floor; over every marked source |
| <kbd>D</kbd>                               | export a time window to a file                                                           |
| <kbd>Space</kbd> · <kbd>a</kbd>            | mark sources · all / none                                                                |
| <kbd>x</kbd>                               | empty a log file in place (the program writing it keeps going)                           |
| <kbd>d</kbd>                               | delete rotated copies older than N days · stop watching a path · delete a saved search   |
| <kbd>z</kbd> · <kbd>R</kbd> · <kbd>c</kbd> | compress a rotated copy · force logrotate · journal vacuum (by age or size)              |
| <kbd>i</kbd> · <kbd>e</kbd> · <kbd>E</kbd> | watch a path / new saved search · edit a search · open the conf file                     |
| <kbd>T</kbd>                               | count a saved search in the background                                                   |
| <kbd>v</kbd> · <kbd>y</kbd> · <kbd>S</kbd> | details (rotated copies, rotation rule) · copy the path · scan as root                   |

**Search windows.** `30m`, `1h`, `2d`, `1w`, `today`, `yesterday`, a date
(`2026-12-10`), a range (`2026-12-10 10:00..11:00`) or `all`. Rotated
copies are searched too (`.gz`, `.bz2`, `.xz`, `.zst` unpacked on the fly);
with several sources every line is prefixed with its source.

**Saved searches and monitoring.** After a search, answer `y` to keep it:
it gets a name and a threshold. `toolbox logs --check NAME` prints
`NAME: 12 matches in 1h (threshold 5) OVER` and exits 1 when the count is
over the threshold (0 when not, 2 for an unknown name or a bad line, 3 when
no source could be read), so one cron line can alert on it. Searches live
in `tools/logs/searches.conf` (`name|sources|mode|window|severity|
threshold|pattern`), watched paths in `tools/logs/watch.conf`
(`path|label`); both are plain text, validated on load and never executed.

**Guards.** A file is only emptied, deleted or compressed when it is a
regular file (not a symlink) inside a scanned log folder or a watched path;
emptying more than 100 MB wants the word `empty`, deleting more than 1 GB
or 20 files the word `delete`, a journal vacuum always the word `vacuum`
and a span or size that parses (`7d`, `2w`, `500M`). Control characters in
log lines are shown as `?`, so a log cannot send escape sequences to your
terminal. Settings: `LOGS_DIRS`, `LOGS_TAIL`, `LOGS_SCAN_MB`,
`LOGS_EXPORT_DIR` (see `--help`).

### `health`: one status sheet for the machine

```sh
toolbox health                    # open the Health sheet
toolbox health --list             # everything, plain
toolbox health --check --quiet    # for cron: only problems; exit 0 / 1 / 2
toolbox health --report --md      # the last recorded run as Markdown
toolbox health --help             # usage and key map
```

One status sheet for the machine. Health runs about thirty read-only
checks — load, memory and swap, disk and inode fill, read-only or missing
mounts, failed services, zombies, the top memory and CPU process, time sync,
pending and security updates, a pending reboot, uptime, TLS certificates
(certbot, acme.sh), the firewall, sshd settings, risky public ports, Docker
containers, the last result of every backup job, failed timers and tasks,
failed logins, expiring accounts, weak `authorized_keys`, passwordless and
full sudo rules, empty passwords, loose modes in `~/.ssh` and a stopped
fail2ban — and shows them worst first. What an account may not read is
`unknown`, never `ok`: run it as root for the whole picture.

- **01 OVERVIEW** — a row per finding; the detail pane says what was found,
  the threshold, what to do, and `Enter` opens the tool that owns it (disk,
  services, ssl, firewall, ports, docker, backup, …). `R` re-runs one check,
  `m` mutes it until a date (or forever) with a note, `f` shows only the
  security checks.
- **02 CHECKS** — switch checks on and off, edit warning / critical
  thresholds, override them for one volume, certificate or job, or hide it.
- **03 CUSTOM** — your own checks: a command, an HTTP status, a TCP port or
  a certificate's days left. Commands are shown before they are saved, and a
  `custom.conf` edited outside the tool does not run until you confirm it.
- **04 HISTORY** — every state change with its time; sparklines per check.
- **05 SCHEDULE** — a cron line or Task Scheduler task that runs
  `--check` every N minutes, and an optional notify hook that gets the report
  when something gets worse.

Nothing contacts another host until you turn network checks on (`N`):
DNS, outbound reachability and the HTTP / TCP / TLS custom checks. Settings
live in `tools/health/checks.conf` and `custom.conf` (git-ignored).

### `runners`: GitHub Actions self-hosted runners

```sh
toolbox runners                   # open the Runners sheet
toolbox runners --list            # runners on this machine and their jobs, plain
toolbox runners --help            # usage and key map
```

Create and manage self-hosted runners for GitHub Actions on Windows, macOS
and Linux.

- **01 RUNNERS** — every runner folder on this machine: running, busy,
  stopped or not set up. `i` creates one: it asks for the repository or
  organization, a name and labels, downloads the newest runner release
  (SHA-256 checked), registers it and installs it as a service or starts it
  in the background. `t` start/stop, `R` restart, `S` service on/off, `L`
  follow the log, `e` edit its `.env`, `E` labels, `c` empty the work
  folder, `d` remove (unregister, then optionally delete the folder), `I`
  adopt a runner folder you already have.
- **02 GITHUB** — the runners GitHub has registered for your repositories
  and organizations: online, busy, offline, with labels. `d` deletes a
  registration that is left over from another machine.
- **03 JOBS** — recent jobs with their result, read from the runners' own
  logs; `Enter` opens the job's log.
- **04 SETUP** — GitHub access, the latest runner release, the download
  cache, extra repositories to list.

For tokens the tool uses the GitHub CLI (`gh auth login`) or `GH_TOKEN`;
without either it asks you to paste the registration token from the
repository's or organization's _Settings › Actions › Runners_ page (it prints
the link). Tokens are never stored
and never put on a command line. Nothing contacts GitHub until you open
sheet 02 or run an action. New runners go to `~/actions-runners`
(`RUNNERS_HOME`).

On a Linux server you can run it as root or with `sudo`: `i` then asks which
account the runners belong to (default `ghrunner`, created if you agree),
installs them in `/opt/actions-runners` and runs each one as a service of that
account. It also asks how many to create; several are named `<name>-1`,
`<name>-2` and so on, share one registration token, and those already set up
are skipped. Adding the account to the `docker` group is a separate question,
because its members can become root.

### `wsl`: WSL distros (Windows)

```sh
toolbox wsl                       # open the WSL sheet
toolbox wsl --list                # distros, disks and config, plain
toolbox wsl --help                # usage and key map
```

Manage the Windows Subsystem for Linux from Git Bash. On macOS and Linux
it says "Windows only" and exits.

- **01 DISTROS** — every distro: running or stopped, WSL 1 or 2, the
  default, and the app that manages it (Docker Desktop, Rancher Desktop,
  Podman). `Enter` opens a shell, `t` starts or terminates it, `D` makes it
  the default, `E` exports it to a `.tar`, `I` imports one, `d`
  unregisters it (you type the name; its disk is deleted), `K` shuts WSL
  down.
- **02 DISKS** — each distro's `ext4.vhdx`: size on the host and free
  space on that drive. `c` compacts it (in an elevated Git Bash; WSL is
  shut down first).
- **03 CONFIG** — `.wslconfig` and each running distro's `/etc/wsl.conf`.
  `e` edits them (`wsl.conf` as root inside the distro).

### Add your own

From the toolbox folder (your checkout, or `~/.local/share/cli-toolbox`):

```sh
mkdir -p tools/mytool
printf 'name=My Tool\ndesc=What it does\nentry=run.sh\ngroup=dev\n' > tools/mytool/tool.conf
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
started from, so a custom `--name` or `--bin` needs no flags. The launcher and
the `PATH` line are only removed when the toolbox wrote them; the folder is
named and deleted only after you answer `y` (it also holds your settings and
any tool you added). In a script, `toolbox uninstall --yes` answers for you;
without a terminal and without `--yes` the folder is kept.

> [!TIP]
> Run from a source checkout as `./cli.sh uninstall`, it removes only the
> command and keeps the folder, since that folder may be your repo. The TUI's
> <kbd>u</kbd> also removes only the command.

## 🔧 Configuration

Press <kbd>s</kbd> in any screen to change the look. Your choice is saved and
reused.

| Setting  | Values                                  | Default  | Effect                                      |
| -------- | --------------------------------------- | -------- | ------------------------------------------- |
| `accent` | `orange` `blue` `violet` `cyan` `green` | `orange` | accent colour, gradient, active tab         |
| `colors` | `auto` `truecolor` `256` `16`           | `auto`   | colour depth; `16` emits only basic colours |
| `layout` | `auto` `comfortable` `compact`          | `auto`   | `auto` goes compact below 64×16             |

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
check.sh             one command for every fast check (also runs in CI)
lib/tui.sh           shared TUI runtime: palette, helpers, keys, terminal
lib/ports.sh         shared socket-table parser (ports, firewall, proc)
lib/net.sh           shared DNS-flush, resolver, elevation and Windows net.exe / netsh helpers (hosts, net, users, firewall)
lib/sched.sh         shared scheduler helpers: tagged crontab line / Task Scheduler job, cron expression evaluator (cron, backup, health)
lib/sshkeys.sh       shared SSH key-line parsing, key type names, weak-key rule, batch fingerprints (ssh, users)
lib/dates.sh         shared pure-bash calendar arithmetic (ssl, users)
lib/procs.sh         shared process-ending helpers: liveness, kill command, guards (proc, ports)
lib/docker.sh        shared docker CLI wrappers: path conversion off, winpty (docker, db)
lib/util.sh          shared command watchdog for systems without `timeout` (db, net)
tools/<name>/        one folder per tool: tool.conf, entry script, its config
settings.conf        your UI preferences (git-ignored, created on first change)
.github/             issue templates, the CI checks and the release workflow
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
