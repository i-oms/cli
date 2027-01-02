<div align="center">

# CLI Toolbox

**One command for a growing set of terminal tools.**

Docker, nginx, SSL, SSH, services, ports, firewall, disk, logs, databases and
more: 22 managers in one keyboard-and-mouse terminal UI. Pure Bash, no
dependencies, on macOS, Linux and Windows.

[![Release](https://img.shields.io/github/v/tag/i-oms/cli?sort=semver&label=release&color=3b82f6)](https://github.com/i-oms/cli/releases)
[![CI](https://github.com/i-oms/cli/actions/workflows/ci.yml/badge.svg)](https://github.com/i-oms/cli/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-22c55e)](LICENSE)
![Bash 3.2+](https://img.shields.io/badge/bash-3.2%2B-8b5cf6?logo=gnubash&logoColor=white)
![Platforms](<https://img.shields.io/badge/platforms-macOS%20%7C%20Linux%20%7C%20Windows%20(Git%20Bash)-06b6d4>)
![Dependencies](https://img.shields.io/badge/dependencies-none-f59e0b)

[Quick start](#quick-start) ·
[Tools](#tools) ·
[Usage](#usage) ·
[User guide](docs/guide.md) ·
[Contributing](#contributing)

</div>

---

## Why

- **One entry point.** `toolbox` opens a picker for every tool, from any
  directory, with search, groups and mouse support.
- **One visual language.** Every tool shares the same header, tabs, details
  pane, search, help and settings ([DESIGN.md](DESIGN.md)).
- **Zero dependencies.** Pure Bash 3.2+. No build step, no runtime, no package
  manager.
- **Truly cross-platform.** Stock macOS `/bin/bash`, Linux bash 4/5 and Windows
  Git Bash are all first-class.
- **Safe by default.** Destructive actions ask first; firewall and user
  changes have lockout guards; cleanup never touches credentials.
- **Tools stay portable.** Each tool is a self-contained folder. Copy it out
  and it still runs on its own.

<p align="center">
  <a href="https://www.buymeacoffee.com/sharafas.om"
    ><img
      src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png"
      alt="Buy Me A Coffee"
      height="50"
  /></a>
</p>

## Quick start

```sh
curl -fsSL https://raw.githubusercontent.com/i-oms/cli/main/bootstrap.sh | bash
```

Open a new shell, then run:

```sh
toolbox
```

The installer fetches the newest release, adds a `toolbox` command and puts
it on your `PATH`. Re-running it is safe.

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

Options (install folder, command name, a specific release) are in the
[user guide](docs/guide.md#installer-options).

## Requirements

| Platform   | Shell                                                            |
| ---------- | ---------------------------------------------------------------- |
| 🍎 macOS   | the stock `/bin/bash` 3.2, no Homebrew needed                    |
| 🐧 Linux   | bash 4 or 5                                                      |
| 🪟 Windows | **Git Bash** (not `cmd` or PowerShell: they have no bash or pty) |

`git` is needed for `toolbox update`. Each tool uses the system program it
manages (`docker`, `nginx`, `certbot`, …); the full list is in
[What each tool needs](docs/tools.md#what-each-tool-needs).

## Tools

| Tool                                                                                       | What it does                                                                          |
| ------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------- |
| [`agents`](docs/tools.md#agents-install-and-open-cli-coding-agents)                        | Install, open and manage free and paid CLI coding agents                              |
| [`apps`](docs/tools.md#apps-pm2-and-supervisord-apps)                                      | Apps kept running by pm2 or supervisord: restart, reload, scale, logs, config, boot   |
| [`backup`](docs/tools.md#backup-backup-jobs-for-folders-and-databases)                     | Backup jobs for folders and databases: run, schedule, verify, restore                 |
| [`cloud`](docs/tools.md#cloud-instances-storage-and-cost-at-your-providers)                | Instances, open ports, storage, cost and keys at AWS, Google, Azure and eight others  |
| [`cron`](docs/tools.md#cron-scheduled-jobs-on-every-system)                                | Crontab, system cron, systemd timers, launchd and Task Scheduler                      |
| [`db`](docs/tools.md#db-postgres-mysqlmariadb-mongodb-sql-server-redis-sqlite-search-engines-and-poolers)             | Postgres, MySQL/MariaDB, MongoDB, SQL Server, Redis, SQLite, search engines and poolers, with a query runner |
| [`disk`](docs/tools.md#disk-where-the-space-went-and-getting-it-back-safely)               | Big folders, caches, large files, duplicates, safe cleanup and a file manager         |
| [`docker`](docs/tools.md#docker-manage-containers-images-volumes-networks-and-compose)     | Containers, images, volumes, networks and compose                                     |
| [`env`](docs/tools.md#env-runtimes-version-managers-path-and-variables)                    | Runtimes, version managers, PATH and environment variables                            |
| [`firewall`](docs/tools.md#firewall-rules-exposure-presets-and-lockout-protection)         | ufw, firewalld, nftables, iptables, macOS and Windows; Docker ports that pass the rules by; presets and lockout protection |
| [`fleet`](docs/tools.md#fleet-all-your-machines-over-ssh)                                  | The health of all your machines over SSH, by host and by tag                          |
| [`git`](docs/tools.md#git-every-repository-under-your-folders)                             | Every repository under your folders: status, branches, fetch and pull                 |
| [`health`](docs/tools.md#health-one-status-sheet-for-the-machine)                          | One status sheet for the machine, with thresholds and a scheduled `--check`           |
| [`dns`](docs/tools.md#dns-zones-records-and-what-the-world-sees)                           | DNS records at eight providers, propagation, SPF / DKIM / DMARC, local resolvers      |
| [`hosts`](docs/tools.md#hosts-the-hosts-file-entries-groups-profiles-and-the-dns-cache)    | The hosts file: entries, groups, profiles, backups and DNS flush                      |
| [`k8s`](docs/tools.md#k8s-kubernetes-contexts-workloads-pods-and-nodes)                    | Kubernetes contexts, workloads, pods, logs, port forwards and node drains             |
| [`logs`](docs/tools.md#logs-read-follow-search-and-clean-logs)                             | Read, follow, search and clean logs: files, journald, docker, event log               |
| [`mail`](docs/tools.md#mail-the-queue-settings-sending-domains-and-log)                    | The mail queue of Postfix or Exim, open relay, SPF / DKIM / DMARC, what was sent      |
| [`map`](docs/tools.md#map-how-the-machine-is-wired)                                        | How the machine is wired: domain, proxy, port, container or service, database         |
| [`metrics`](docs/tools.md#metrics-what-the-machine-did-over-time)                          | CPU, memory, disks and network over time, "volume full in N days", what ran at 03:12  |
| [`net`](docs/tools.md#net-interfaces-dns-checks-and-trace-route)                           | Interfaces, DNS lookups, ping, trace route and watched checks                         |
| [`nginx`](docs/tools.md#nginx-manage-sites-config-logs-and-the-service)                    | Sites, config, logs and the service                                                   |
| [`ports`](docs/tools.md#ports-what-is-listening-who-owns-it-and-live-connections)          | What is listening, who owns it, and live connections                                  |
| [`proc`](docs/tools.md#proc-processes-cpu-and-memory-trees-signals-crashes-and-watch-rules)         | Processes, CPU and memory, trees, signals, crashes, watch rules                         |
| [`proxy`](docs/tools.md#proxy-apache-caddy-haproxy-traefik-and-php-fpm)                    | Apache, Caddy, HAProxy and Traefik sites, HAProxy servers, php-fpm pools              |
| [`queues`](docs/tools.md#queues-rabbitmq-kafka-nats-and-redis-streams)                     | RabbitMQ, Kafka, NATS and Redis streams: depth, rates, consumer lag, peek and purge   |
| [`runners`](docs/tools.md#runners-github-actions-self-hosted-runners-and-gitlabs)                      | GitHub Actions self-hosted runners: download, register, service, jobs                 |
| [`services`](docs/tools.md#services-start-stop-enable-and-inspect-system-services)         | systemd, OpenRC, launchd and Windows services                                         |
| [`ssh`](docs/tools.md#ssh-hosts-keys-agent-known-hosts-and-tunnels)                        | Hosts, keys, the agent, known hosts and tunnels in `~/.ssh`                           |
| [`ssl`](docs/tools.md#ssl-certificates-lets-encrypt-requests-for-other-cas-formats-your-own-ca) | Let's Encrypt certificates with certbot or acme.sh, wildcards included; inspects any other certificate |
| [`storage`](docs/tools.md#storage-disks-raid-volumes-mounts-and-shares)                    | Disks and SMART, RAID, LVM, mounts and fstab, live I/O and network shares             |
| [`secrets`](docs/tools.md#secrets-env-files-keys-and-what-leaked)                          | Env files, keys and credential files: modes, git, leaks, age; values stay hidden      |
| [`security`](docs/tools.md#security-hardening-score-bans-and-sshd)                         | Hardening score, bans (fail2ban, CrowdSec), sshd settings, SELinux / AppArmor, risky files|
| [`system`](docs/tools.md#system-hostname-clock-kernel-swap-and-restarts)                   | Hostname, clock, kernel values, limits, swap, hardware and restarts                   |
| [`updates`](docs/tools.md#updates-pending-package-updates)                                 | Pending package updates, security first; holds, history, restart needed               |
| [`users`](docs/tools.md#users-accounts-groups-sudo-ssh-keys-and-logins)                    | Accounts, groups, sudo rights, SSH keys and logins, with lockout guards               |
| [`vm`](docs/tools.md#vm-virtual-machines-and-system-containers)                            | Guests of libvirt, Proxmox, LXD / Incus, Podman, Multipass, Hyper-V; snapshots        |
| [`vpn`](docs/tools.md#vpn-wireguard-tailscale-openvpn-and-ipsec)                                         | WireGuard tunnels and peers, the Tailscale tailnet, OpenVPN and IPsec                 |
| [`wsl`](docs/tools.md#wsl-wsl-distros-windows)                                             | WSL distros, their disks and config (Windows)                                         |

Want your own? Drop a folder into `tools/` and it shows up:
[Add your own](docs/tools.md#add-your-own).

## Usage

```sh
toolbox                     # interactive toolbox (the default)
toolbox list                # the tool table, no TUI, safe in scripts
toolbox docker              # open a tool
toolbox docker --list       # arguments pass straight through
toolbox help                # usage
toolbox version             # installed release
```

Every tool has a `--help`, a plain `--list` and a `--list --json` for scripts.
Its exit status becomes `toolbox`'s, so tools compose in scripts.

```sh
toolbox doctor              # which programs each tool needs: found or missing
toolbox notify add ops slack # a place to send alerts to (also ntfy, Teams, mail, ...)
toolbox ssl --check         # problems only; exit 0 ok, 1 warning, 2 critical, 3 unknown
toolbox services restart nginx # an action without the screen, same safety checks
toolbox @web1 docker        # any of this on a machine you can ssh to, nothing to install
toolbox find 5432           # a port, a name, an address: every tool that knows it
toolbox report --diff       # what changed on this machine since you accepted its state
toolbox export mine.tar.gz  # your settings as one file; `toolbox import` takes it in
toolbox log 50              # the last 50 commands the toolbox ran for you
toolbox runbook run NAME    # walk a list of steps, each command only after your y
toolbox --dry-run           # show each change instead of making it (--read-only refuses it)
toolbox ports --list --json # the same facts as --list, as one JSON object
```

`install` also sets up <kbd>Tab</kbd> completion for bash and zsh. More:
[scripts and JSON](docs/guide.md#scripts-and-json),
[action log](docs/guide.md#action-log),
[runbooks](docs/guide.md#runbooks).

| Key                                                   | Action                      |
| ----------------------------------------------------- | --------------------------- |
| <kbd>↑</kbd> <kbd>↓</kbd> · <kbd>j</kbd> <kbd>k</kbd> | move                        |
| <kbd>←</kbd> <kbd>→</kbd> · <kbd>Tab</kbd>            | switch tab or group         |
| <kbd>Enter</kbd>                                      | open / run                  |
| <kbd>/</kbd>                                          | search                      |
| <kbd>s</kbd>                                          | settings (accent, colors)   |
| <kbd>?</kbd>                                          | help for the current screen |
| <kbd>q</kbd> · <kbd>Ctrl</kbd>+<kbd>C</kbd>           | back / quit                 |

The mouse works too: click to select, click again to run, scroll with the
wheel. The full key map is in the [user guide](docs/guide.md#keys).

## Update and uninstall

```sh
toolbox update --check      # is a newer release available?
toolbox update              # fast-forward to the newest release
toolbox uninstall           # remove the command, its folder and its PATH line
```

Opening `toolbox` also checks once a day, in the background, whether a newer
release exists; if so, a popup shows the new version — dismiss it with any
key, then run `toolbox update`. Until you do, every tool's header shows
`↑ vX.Y.Z` next to the version. Press <kbd>U</kbd> in the toolbox to check on
demand, and set `TOOLBOX_NO_UPDATE_CHECK=1` to turn the automatic check off.

`update` never overwrites local changes; `uninstall` asks before deleting
anything. In a terminal, `update` shows a spinner while it fetches and
applies the release and then prints only `Updated to <version>` — restart
the toolbox to use it; the individual commits are not listed (run
`update --check` first to preview up to ten of them). Details:
[Update](docs/guide.md#update),
[Uninstall](docs/guide.md#uninstall),
[Troubleshooting](docs/guide.md#troubleshooting). Release notes are in
[CHANGELOG.md](CHANGELOG.md).

## Contributing

Bug reports, new tools and improvements are welcome. Start with
[CONTRIBUTING.md](CONTRIBUTING.md) (rules, adding a tool, `./check.sh`) and
[DESIGN.md](DESIGN.md) (the shared UI). By taking part you agree to the
[Code of Conduct](CODE_OF_CONDUCT.md).

Found a security problem? Please report it privately, as described in
[SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE) © 2026 Sharafas OM. Use it, change it, ship it.
