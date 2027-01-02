# User guide

Everything beyond the [README](../README.md): the full key map, installer options, updating, uninstalling, settings and troubleshooting. Each tool's own sheets and keys are in [tools.md](tools.md).

- [Keys](#keys)
- [Installer options](#installer-options)
- [Update](#update)
- [Uninstall](#uninstall)
- [Configuration](#configuration)
- [Troubleshooting](#troubleshooting)
- [Project layout](#project-layout)

## Keys

| Key                                                                    | Action                                                                                                   |
| ---------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------- |
| <kbd>↑</kbd> <kbd>↓</kbd> · <kbd>j</kbd> <kbd>k</kbd>                  | move                                                                                                     |
| <kbd>PgUp</kbd> <kbd>PgDn</kbd>                                        | jump a page                                                                                              |
| <kbd>Home</kbd> <kbd>End</kbd> · <kbd>g</kbd> <kbd>G</kbd>             | first / last                                                                                             |
| <kbd>←</kbd> <kbd>→</kbd> · <kbd>Tab</kbd> · <kbd>h</kbd> <kbd>l</kbd> | switch tool group                                                                                        |
| <kbd>Enter</kbd> · <kbd>o</kbd>                                        | run the selected tool                                                                                    |
| <kbd>/</kbd>                                                           | search (<kbd>Enter</kbd> keeps the query, <kbd>Esc</kbd> clears)                                         |
| <kbd>=</kbd> <kbd>,</kbd>                                              | sort the list by the next column · reverse (or click a heading)                                          |
| <kbd>s</kbd>                                                           | settings                                                                                                 |
| <kbd>f</kbd>                                                           | find a text in the lists of every tool; <kbd>Enter</kbd> opens the tool there                           |
| <kbd>L</kbd>                                                           | action log: the last commands that were run                                                              |
| <kbd>R</kbd>                                                           | runbooks: lists of steps, walked one by one                                                              |
| <kbd>r</kbd>                                                           | rescan `tools/`                                                                                          |
| <kbd>u</kbd>                                                           | remove the `toolbox` command (asks first)                                                                |
| <kbd>Ctrl</kbd>+<kbd>T</kbd>                                           | select text with the mouse, to copy it                                                                   |
| <kbd>O</kbd>                                                           | open the related tool: ports → firewall / docker, proc → docker, docker and services → logs, services → apps, nginx → ssl |
| <kbd>?</kbd>                                                           | help                                                                                                     |
| <kbd>q</kbd> · <kbd>Ctrl</kbd>+<kbd>C</kbd>                            | quit                                                                                                     |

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

## Installer options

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

## Tab completion

`install` adds a second marked block to your shell profile that completes tool
names, commands and flags in bash and zsh (<kbd>Tab</kbd>). It starts no
program, neither when the shell opens nor on <kbd>Tab</kbd>. An existing
install gets it by running `toolbox install` again; `uninstall` removes it. To
add the line yourself: `toolbox completion bash` or `toolbox completion zsh`
prints it.

## Scripts and JSON

`--list` prints plain tables for people. `--list --json` prints the same facts
as one JSON object, uncut and without colours, on stdout:

```sh
toolbox list --json                          # the tools themselves
toolbox services --list --json | jq '.services[] | select(.state == "failed") | .name'
toolbox ssl --list --json | jq '.certificates[] | {name, days_left}'
```

- Every object starts with `tool` and `version` (the format's version, now 1).
  Fields may be added under the same version; a renamed or removed field
  raises it.
- The rest is single values and tables (arrays of objects). A value the tool
  could not read is `null`. Units are in the name: `size_kb`, `size_bytes`,
  `uptime_seconds`.
- The exit status is the one `--list` has: for example 1 when the docker
  engine is down. The JSON is still valid then and says why.
- Secrets stay masked, as in the tables. Private keys are never printed.
- `health` also takes `--json` with `--check` and `--report`.
- `net --list --json` probes nothing: its checks carry the last results the
  tool stored. `proc` lists every process, not only the top ones.

## Actions from scripts

Some keys also work as a command, with the same safety checks:

```sh
toolbox services restart nginx
toolbox docker stop web
toolbox nginx enable shop.example.com --yes
toolbox firewall deny 8080/tcp --dry-run    # show it, change nothing
```

| Tool | Actions | Good to know |
| --- | --- | --- |
| `services` | `start` `stop` `restart` `reload` `enable` `disable` NAME | a core service needs `--yes`; stopping sshd needs `--confirm` with its name |
| `docker` | `start` `stop` `restart` `kill` `remove` CONTAINER | containers only; `kill` and `remove` need `--yes`, on a [production machine](#production-machines) `stop` and `restart` too; anonymous volumes are kept |
| `nginx` | `enable` `disable` SITE, `test`, `reload`, `start`, `stop`, `ask` SITE, `https` SITE CERTIFICATE, `diff` SITE, `restore` SITE [TIME], `lint`, `set` SITE SETTING VALUE, `maintenance` SITE on or off, `mark` UPSTREAM SERVER down or up, `traffic` NAME [TIME], `status`, `status-page`, `purge` CACHE | `enable`, `disable`, `https` and `restore` need `--yes`, reload nginx when its test passes and are taken back when it fails; `ask` and `lint` exit 1 when something is wrong |
| `apps` | `start` `stop` `restart` `reload` `flush` `delete` APP, `scale` APP N, `save` [USER] | all but `start` need `--yes`, `delete` needs `--confirm` with the name; `reload` and `scale` for a pm2 cluster |
| `ssl` | `renew` CERTIFICATE | only when it is due; not for certificates with hand-made TXT records |
| `ssl` | `inspect` FILE-OR-HOST:PORT [KEY] | changes nothing; exit 1 when something is wrong: expired, chain out of order, wrong key or name |
| `ssl` | `csr` NAMES [FOLDER] [KEY-TYPE], `install` CERTIFICATE KEY [CHAIN], `convert` FILE NEW-FILE [KEY] | `install` needs `--yes` and a certificate that fits the key; the server is not reloaded |
| `ssl` | `fix-chain` FILE [NEW-FILE] | writes the certificates in the right order to a new file; the old one stays |
| `backup` | `run` JOB, `verify` JOB [SNAPSHOT], `drill` JOB, `copy` JOB [SNAPSHOT], `fetch` JOB [SNAPSHOT] | the same as `--run`, `--verify`, `--drill`, `--copy` and `--fetch` |
| `cron` | `run` `pause` `resume` JOB | a tag, `"line 3"`, a timer or a Windows task; `run` exits with the job's code |
| `firewall` | `allow` PORT[/PROTO] [FROM] [FOR], `deny` `delete` PORT[/PROTO] [FROM], `limit` PORT [PER-MINUTE], `preset` NAME, `set-add` `set-remove` SET ADDRESS, `set-load` SET FILE-OR-URL, `keep` | tcp when no protocol is given; need `--yes`; see the undo timer below |
| `hosts` | `add` ADDRESS NAME, `remove` `on` `off` NAME [ADDRESS], `profile` NAME, `flush`, `refresh` GROUP, `sync` GROUP HOST, `schedule` daily or weekly, `unschedule` | `on` and `off` take a group too; `remove` and `profile` need `--yes`; a line that also holds other names is refused, except by `remove` |
| `users` | `lock` `unlock` `clear-fails` USER, `end-session` TERMINAL, `import` FILE | `lock` needs `--yes` and also stops SSH key logins; the session you work in is never ended |
| `env` | `save` PROFILE, `compare` PROFILE or @HOST, `update` `remove` MANAGER PACKAGE | `compare` reads names and versions only |
| `disk` | `clean` RULE | lists the files first; deletes only with `--yes` |
| `ports` | `baseline`, `capture` PORT FILE SECONDS, `schedule` MINUTES [CHANNEL], `unschedule` | `baseline` accepts everything that listens now |
| `runners` | `clean` RUNNER | only while it runs no job; needs `--yes` |
| `net` | `mute` CHECK UNTIL, `unmute` CHECK, `schedule` MINUTES [CHANNEL], `unschedule`, `wake` DEVICE, `keep`, `capture` INTERFACE FILE SECONDS [FILTER] | `keep` makes an interface change permanent that waits to be undone; a capture can hold passwords; its file is only yours to read |
| `ssh` | `test` HOST, `run` HOSTS COMMAND, `facts` HOSTS, `tag` HOSTS TAGS, `send` HOST FILE [FOLDER], `fetch` HOST PATH [FOLDER], `boot-on` `boot-off` TUNNEL | `test` exits 1 when the login does not work; replacing a file wants its name |
| `vpn` | `up` `down` TUNNEL, `peer-on` `peer-off` PEER, `expire` PEER DATE, `expire-run`, `auto-on` `auto-off`, `lookup` [PEER], `revoke` CLIENT, `leak-test` | `down` and `peer-off` need `--yes`, or `--confirm` with the name when your session uses it; `leak-test` asks an outside service for your address |
| `updates` | `upgrade` PACKAGE, `upgrade-all`, `upgrade-security`, `hold` `unhold` PACKAGE, `refresh` | held packages are left out; `refresh` only downloads the package lists |
| `system` | `hostname` NAME, `timezone` ZONE, `ntp-on` `ntp-off`, `sysctl` KEY VALUE, `sysctl-remove` KEY, `swap-on` `swap-off` NAME, `reboot` `shutdown` [WHEN], `cancel` | `reboot` and `shutdown` need `--confirm` with the hostname; a `net.*` value over SSH needs a terminal |
| `metrics` | `record-on` [MINUTES], `record-off` | need `--yes`; 1, 2, 5, 10, 15 or 30 minutes |
| `security` | `ban` ADDRESS [JAIL], `unban` `allow` `allow-remove` ADDRESS, `jail-on` NAME [LOGPATH], `jail-off` NAME, `sshd-set` KEY VALUE, `sshd-remove` KEY, `keep`, `scan-files`, `accept-files` | need `--yes`, except `keep` and `scan-files`; an sshd change undoes itself unless `keep` follows; a VALUE that starts with `-` needs `--` before it |
| `dns` | `add` ZONE NAME TYPE VALUE [TTL] [PRIORITY], `edit` ZONE NAME TYPE OLD NEW [TTL], `delete` ZONE NAME TYPE [VALUE], `export` `import` ZONE FILE, `undo` | need `--yes`, or `--confirm` with the full name for NS, MX and main records; exit 3 = not confirmed; write `provider:zone` when two providers have the zone |
| `cloud` | `start` `stop` `reboot` TARGET INSTANCE | TARGET is `PROVIDER[:PROFILE][@REGION]`; need `--yes`, or `--confirm` with its name where an address or a disk is lost or it is your own machine; a production target also needs `--confirm TARGET`; use the id when a name is there twice |
| `queues` | `create BROKER QUEUE [OPTION]`, `purge` `delete` BROKER QUEUE [VHOST-OR-DB], `reset BROKER GROUP TOPIC TO` | OPTION is the vhost, the partitions, the subject or the first group; TO is earliest, latest, an offset or a UTC time; `create` needs `--yes`, `purge` and `delete` `--confirm QUEUE`, `reset` `--yes --confirm GROUP` |
| `mail` | `flush`, `retry` `hold` `release` ID, `delete` ID, `delete-sender` ADDRESS, `test` TO [FROM] | need `--yes`; `delete` needs `--confirm` with the id, `delete-sender` `--confirm` with the number of mails; ADDRESS `"<>"` stands for bounces; `test` ends with 1 when the mail was not handed over |
| `vm` | `start` `stop` `kill` `reboot` GUEST, `autostart` GUEST on/off, `resize` GUEST CPUS MEMORY, `snapshot` GUEST [NAME], `revert` `delete-snapshot` GUEST SNAPSHOT, `clone` GUEST NAME, `delete` GUEST [disks] | need `--yes`; `kill`, `revert`, `delete` need `--confirm GUEST`, `delete-snapshot` `--confirm SNAPSHOT`; `disks` deletes them too; write `BACKEND:GUEST` when a name is there twice |
| `k8s` | `restart` `delete` KIND/NAME, `scale` KIND/NAME N, `cordon` `uncordon` `drain` NODE, `forward` KIND/NAME [LOCAL:]PORT, `stop-forward` LOCAL-PORT, `use` CONTEXT | KIND is deploy, sts, ds, pod, svc, ing or ns, with `NAMESPACE/` before it if needed; need `--yes`, `delete` and `drain` `--confirm NAME`, a production context also `--confirm CONTEXT`; a drain that loses data needs a terminal |
| `secrets` | `folder-add` FOLDER [DEPTH], `folder-remove` FOLDER, `add` `edit` `remove` `rotated` FILE NAME, `fix-mode` FILE, `encrypt` FILE RECIPIENT [age or sops], `decrypt` FILE | need `--yes`; `remove` needs `--confirm` with the name of the key. `add` and `edit` read the value from stdin, never from an argument; RECIPIENT is a public key |
| `proxy` | `add` NAME TYPE TARGET [HOSTNAMES] [PORT], `enable` `disable` `remove` SITE, `server` BACKEND/SERVER ready, drain or maint, `weight` BACKEND/SERVER 0-256, `test` `reload` `start` `stop` [PROXY] | TYPE is static, proxy, redirect or php; php wants the folder and its socket as one TARGET; HOSTNAMES `'*'` means any. With several proxies `PROXY_BACKEND=caddy` says which; PROXY can be `fpm`. `remove` needs `--confirm` with the site, the last ready server `--confirm` with the backend |
| `storage` | `mount` `unmount` MOUNTPOINT, `fstab-add` DEVICE MOUNTPOINT [OPTIONS], `fstab-remove` MOUNTPOINT, `smart-test` DEVICE [short or long], `scrub` `scrub-stop` NAME, `trim` [MOUNTPOINT], `extend` VG/LV SIZE, `snapshot` VG/LV NAME [SIZE], `snapshot-remove` VG/LV | need `--yes`; `snapshot-remove` and the fstab line of `/` and the like need `--confirm` with the name |
| `db` | `dump` SERVER [DATABASE] | into `DB_DUMP_DIR`; the whole server without a database; refused without `--yes` when the folder may be too small |
| `health` | `window-start` TIME [WHAT] [NOTE], `window-end` [WHAT] | a maintenance window: no alerts until it ends, 31 days at most |

- In a terminal it asks what the tool would ask. In cron or CI nobody can answer,
  so say it up front: `--yes` for a yes / no question, `--confirm NAME` where the
  tool wants a name typed. A missing one is refused and named.
- `--yes` answers only what you asked for. Follow-ups such as "also remove its
  volumes?" get a no.
- Exit code: the command's own; 2 when nothing was done (wrong name, a missing
  flag, [read-only mode](#dry-run-and-read-only-mode)). Asking for what is already
  so exits 0. After a refusal nothing was changed.
- On a [production machine](#production-machines) a yes also needs
  `--confirm HOSTNAME`.
- Without a terminal `sudo` cannot ask for a password: run the script as root or
  allow the command without one.
- **Firewall undo timer.** A change that could lock you out undoes itself after
  about a minute (`FW_ROLLBACK`). Without a terminal, confirm it with a second
  command over a connection that still works: `toolbox firewall keep`. Until then
  the next change is refused.

## Other machines over SSH

Put `@host` before any command to run it on a machine you can `ssh` to. Nothing
has to be installed there except `bash`, `tar` and `gzip`:

```sh
toolbox @web1                              # the whole toolbox, on web1
toolbox @web1 docker                       # one tool
toolbox @deploy@web1 services restart nginx
toolbox @web1,web2,db1 services --check    # several at once: --list and --check
toolbox @tag:web disk --check              # every host with that tag
toolbox @web1 --clean                      # remove the copy again
```

- `host` is what you would give to `ssh`: a name from `~/.ssh/config` (port, key
  and jump host go there) or `user@host`. In the toolbox, <kbd>@</kbd> asks for one.
- The first call copies the program files to `~/.cache/cli-toolbox` there (about
  1 MB); later calls copy only after an update. **Your settings, connections,
  tokens and other data are never copied.**
- Tags come from `hosts.conf`, the list of the [`fleet`](tools.md#fleet-all-your-machines-over-ssh)
  tool, which also shows the health of all of them, and from a `# tags: web prod`
  comment above a `Host` line in `~/.ssh/config` (the `ssh` tool writes it).
  `@tag:all` is every host of `hosts.conf`.
- What you set up there (backup jobs, for example) is stored there and survives
  updates. A program file you edited there is kept as `FILE.edited` when a new
  version replaces it. `--clean` lists all of it and asks first. Cron lines that
  use the copy are listed too, but they stay: remove them with `crontab -e`.
- The header shows `@host`. Dry-run, read-only mode and your `prod=` list apply
  there too, matched with the name you typed and the machine's own name.
- The exit code is the remote command's; 255 means no connection and 92 that the
  machine cannot run the toolbox (with `--check` both are 3). With several hosts it is the worst one, and hosts that ask for a
  password or an unknown host key fail instead of asking.
- With a password instead of a key, `ssh` asks once per connection: once normally,
  three times when files are sent, and once more with `--check` or piped input.
- Windows machines work only with Git Bash as their SSH shell. Programs that only
  a login shell finds (Homebrew on a Mac, for example) may show up as missing.
- The action log is kept on the machine where the command ran.
- Stopping a call to several hosts ends the connections; a command that already
  runs there may still finish.

## Checks for cron and monitoring

`--check` looks once, prints only what is wrong, and says how bad it is with
its exit code: 0 ok, 1 warning, 2 critical, 3 unknown (it could not look).

```sh
toolbox ssl --check                       # every certificate
toolbox services --check nginx postgresql # these must be running
toolbox disk --check --quiet || echo "look at the disks"
0 * * * * toolbox backup --check --quiet --notify ops   # a crontab line
```

| Tool       | Critical                                                                                               | Warning                                                              | Thresholds                                                                                                                  |
| ---------- | ------------------------------------------------------------------------------------------------------ | -------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| `ssl`      | expired, or `SSL_CRIT` days or fewer left; a certificate a web server or proxy is configured to use is gone or has the wrong key | `SSL_WARN` days or fewer, a revocation list that ends soon, renewal off, last renewal failed | `SSL_WARN=21` `SSL_CRIT=7`                                                                                                  |
| `backup`   | last run failed, late, newest snapshot damaged, restore drill failed, destination not mounted          | schedule without a timer, run with warnings, drill due but not done, destination soon full, the copy to another machine failed, a missing channel or ping address, an unknown option | `BACKUP_LATE=60` (minutes) `BACKUP_FULL_DAYS=14`                                                                            |
| `services` | failed; not running when you name it or marked it (`W`), in either scope | restarted more than 3 times                                          |                                                                                                                             |
| `ssh` | a config ssh cannot read, an expired certificate | host key checking off, agent forwarding to every host, a changed or revoked host key, a private key others can read, a certificate that ends soon | `SSH_CERT_WARN=14` (days) |
| `env` | | a runtime out of support or broken, a PATH folder that does not exist, a version the project wants and is missing, a password in a proxy address | |
| `proc` | a watch rule "must run" that is broken, 95 % of the open files limit | another broken rule, 80 % of that limit, a memory kill, high pressure | your rules; `PROC_OOM_HOURS=24` |
| `docker`   | engine down, unhealthy, restarting, a swarm service with nothing running, a node not ready                                                                     | stopped with an error, a swarm service only partly up, a compose project that is partly down |                                                                                                                             |
| `db`       | server down, cluster red, sessions nearly used up, replication stopped or far behind, a long lock wait, transaction ids close to the limit | the same, less far gone; cluster yellow; a saved query over its own limit (either state)                              | `DB_SESS_WARN=80` `DB_SESS_CRIT=95` (%), `DB_LAG_WARN=30` `DB_LAG_CRIT=300`, `DB_WAIT_WARN=30` `DB_WAIT_CRIT=300` (seconds), and the ones below |
| `disk`     | space or inodes over `DISK_CRIT`                                                                       | over `DISK_WARN`, deleted files still held open over `DISK_HELD_WARN`, a cleanup rule whose last run failed                                                     | `DISK_WARN=85` `DISK_CRIT=95` (%) `DISK_HELD_WARN=1G`                                                                                           |
| `nginx`    | not running, no server of an upstream answers, `nginx -t` fails, a certificate missing, expired or within 7 days                         | a certificate within 21 days, a site in maintenance, a backend that does not answer, a server name or block that gets no request | `SSL_WARN=21` `SSL_CRIT=7` (days)                                                                                           |
| `net`      | a watched check is down                                                                                | a watched check is slow, a bond that lost a member (Linux)           |                                                                                                                             |
| `ports`    | a watched port is closed, a port that must never be public is exposed | with a saved baseline: a port that is new, gone, wider open or has another owner |                                                                                                                             |
| `hosts`    |  | a broken line or group, a name with two addresses, a scheduled refresh that failed or was refused |  |
| `firewall` | off                                                                                                    | on for some networks only, an exposed risky port, a port Docker opens past the rules, IPv6 open where IPv4 is closed, a deny behind an allow that covers it, a forward while IP forwarding is off, an empty address set a rule needs                     |                                                                                                                             |
| `users`    | an empty password                                                                                      | an administrator whose account or password expired or who has not logged in for `USERS_IDLE_DAYS`, a second account with uid 0, an account locked out after failed logins | `USERS_IDLE_DAYS=90` |
| `vpn`      | a tunnel that should be up is down, an expired or switched-off peer that is still live, a revoked client still connected, an expired tailnet key or revocation list                                                                     | a keepalive peer silent for `VPN_STALE` minutes, a peer, key or list that ends within `VPN_EXPIRE_WARN` days, a funnel open to the internet, a route not approved                      | `VPN_STALE=15` `VPN_EXPIRE_WARN=7`                                                                                                              |
| `runners`  | failed, or its service is stopped                                                                      | a disk guard that stopped, is late or changed since it was confirmed |                                                                                                                             |
| `wsl`      |  | limits that do not fit the PC, a full drive, a scheduled export that failed or is late |  |
| `cron`     | the daemon is stopped, a recorded job or a timer failed its last run                                   | a job line with a problem, a recorded job that did not start when due or never ended, a Windows task with a failing last result |                                                                                                                             |
| `fleet`    | a host is critical, or gives no answer                                                                 | a host has warnings                                                  | `FLEET_TMO=90` (seconds)                                                                                                    |
| `updates`  | `UPD_SEC_CRIT` or more security updates                                                                | security updates, `UPD_WARN` or more updates, a restart waits, lists older than `UPD_STALE` days | `UPD_SEC_CRIT=20` `UPD_WARN=50` `UPD_STALE=14`                                                                              |
| `system`   | swap over `SYS_SWAP_CRIT`, a sensor over its critical limit                                            | clock not in sync or off, a restart waits, swap, file handles or a sensor high                   | `SYS_NTP_MS=500` `SYS_REBOOT_DAYS=7` `SYS_SWAP_WARN=60` `SYS_SWAP_CRIT=90` `SYS_FILES_WARN=80`                              |
| `map` | | a site whose target nobody listens on, a port open to the network with nothing in front, an unused certificate, a database without a backup job, a name that resolves elsewhere | `MAP_DIRECT="22 80 443"` `MAP_ADDR=` `MAP_DNS=1` `MAP_TIMEOUT=60` |
| `apps` | errored or fatal; a manager that is down while it has apps; stopped when you name it | restarted again and again, exited, stopped, some of its processes down | `APPS_RESTARTS=5` |
| `metrics` | a volume that is full within `MET_FULL_CRIT` days | a volume that is full within `MET_FULL_WARN` days, a recorder that stopped, CPU, memory or stolen CPU time high for `MET_SUSTAIN` minutes | `MET_FULL_WARN=14` `MET_FULL_CRIT=3` `MET_CPU_WARN=90` `MET_MEM_WARN=95` `MET_STEAL_WARN=10` `MET_SUSTAIN=15` |
| `security` | sshd that accepts empty passwords, fail2ban stopped, a jail that should run and does not, files AIDE found changed | a score below the limit, root login with a password, a new SUID program, a file scan older than `SEC_SCAN_DAYS`, many SELinux / AppArmor denials in an hour | `SEC_SCORE_MIN=60` `SEC_MAC_WARN=50` `SEC_SCAN_DAYS=30` |
| `dns` | a zone without working name servers, more than one SPF record or one that allows all, a mail server without an address, a resolver config with an error | SPF or DMARC missing, name servers that differ, a mail server without a PTR name | `DNS_ZONES`, else every zone of your providers; asks dns.google and cloudflare-dns.com |
| `cloud` | a database or admin port open to the whole internet, a public bucket, an instance in an error state | SSH open to the whole internet, a storage account or bucket that may be public, a key older than `CLOUD_KEY_DAYS` (365), no second factor | targets after `--check`, else `CLOUD_TARGETS`, else nobody is asked (exit 3); the cost is never asked |
| `queues` | a broker that does not answer or has an alarm, a queue or a lag over the second limit, a partition without a leader | a queue or a lag over the first limit, messages that nobody reads, under-replicated partitions | `QUEUES_DEPTH_WARN=10000` `QUEUES_DEPTH_CRIT=100000` `QUEUES_LAG_WARN=10000` `QUEUES_LAG_CRIT=100000`, `QUEUES_CONTAINERS`, `QUEUES_HOST`; a refused login is unknown |
| `mail` | Postfix does not run, `MAIL_QUEUE_CRIT` mails in the queue, `MAIL_DEFERRED_CRIT` deferred, settings that look like an open relay, a blacklist that lists this server | `MAIL_QUEUE_WARN` mails, `MAIL_DEFERRED_WARN` deferred, a wide network that may send; SPF, DKIM, DMARC or PTR missing | `MAIL_QUEUE_WARN=100` `MAIL_QUEUE_CRIT=1000` `MAIL_DEFERRED_WARN=50` `MAIL_DEFERRED_CRIT=500`; DNS is asked only with `MAIL_DOMAINS` or when `spf dkim dmarc mx ptr` are named, blacklists only with `MAIL_BLACKLIST=1` or `blacklist` |
| `vm` | a crashed guest, one you name that is off, a pool from 95 % | a guest that should start with the host and is off, a paused one, a pool from 85 %, running guests that may use more memory than there is | guest names after `--check`, else all; a hypervisor that does not answer is unknown |
| `k8s` | a node that is not ready, a workload without ready pods or with a stuck rollout, pods in CrashLoopBackOff, ImagePullBackOff or an error | a cordoned node, a workload that is partly ready or rolling out, a pod that starts or ends for over five minutes | `K8S_CONTEXT` (else kubectl's current), `K8S_NAMESPACE` (else all); what may not be read is unknown |
| `secrets` | a secret file that git tracks, a private key every user can read, a file every user can write, a token in a tracked file, a sealed Vault | a secret file git does not ignore, one every user can read, a secret in the shell history, one older than `SECRETS_DAYS` | `SECRETS_DAYS=90` `SECRETS_ROOTS` `SECRETS_HISTORY`; exit 3 until a folder is on the list |
| `proxy` | a proxy or php-fpm that starts at boot and does not run, a config test that fails, a HAProxy backend without a ready server, a router Traefik refuses | a server that is down, a pool that reached `pm.max_children` or has requests waiting | |
| `storage`  | a disk that says it fails, a degraded array, a full thin pool or snapshot, a volume that became read-only, a share without an answer | an error counter that rises, unreadable sectors, an old scrub, an fstab line that is not mounted | `STO_SCRUB_DAYS=40` `STO_RISE_DAYS=30` `STO_THIN_WARN=80` `STO_THIN_CRIT=95` |

Name one or more things to check only those; a name that does not exist is
"unknown", never "ok". Add `--json` for one JSON object and
`--notify CHANNEL` to send problems to a [channel](#notifications). `health
--check` covers the whole machine (backups, certificates, Docker and scheduled
jobs with the answers of the tools above), and `logs --check` counts your saved
searches (there 1 = over a threshold, 2 = a bad search). `net` and `ports`
contact the hosts you watch. The other tools have nothing to check and exit 3.

- **`db`**: a MySQL or MariaDB user needs `PROCESS` and `REPLICATION CLIENT`
  for the last two checks; without them the answer is "unknown". `DB_LAG_WARN=0`
  or `DB_WAIT_WARN=0` turns one off. Redis lag is the time since the replica
  last heard from its master, so a few seconds are normal. Postgres, MySQL and MariaDB
  are also asked for the longest open transaction (`DB_XACT_WARN=3600` `DB_XACT_CRIT=86400` seconds), the
  longest idle in transaction (`DB_IDLETX_WARN=600` `DB_IDLETX_CRIT=14400`) and the oldest prepared
  transaction (`DB_PREP_WARN=900` `DB_PREP_CRIT=86400`); Postgres for the age of its transaction ids
  (`DB_WRAP_WARN=200` % of the server's `autovacuum_freeze_max_age`, `DB_WRAP_CRIT=75` % of the hard limit) and
  the WAL held by slots nobody reads (`DB_SLOT_WARN=1024` `DB_SLOT_CRIT=20480` MB). A `_WARN` of 0
  turns one off. A dump or report that runs for more than an hour is an open transaction too.
- **`cron`**: cron keeps no results. Press <kbd>H</kbd> on a job to have it
  record its runs. Only such jobs can be reported as failed or missed; the others
  are only checked for mistakes in the line.

## Production machines

Put the host names that matter in `settings.conf` in the toolbox folder:

```ini
prod=db-* web1.example.com
```

On a machine that matches (or with `TOOLBOX_PROD=1`), every header shows a red
`PROD`, and answering yes to a question also needs the host's name typed.
Keys that act without asking (starting a container, for example) still do.

## Dry run and read-only mode

```sh
toolbox --dry-run           # look around, press anything: changes are shown, not made
toolbox docker --dry-run    # the same for one tool
toolbox --read-only         # changes are refused
```

A dry run asks its questions as usual, then shows the command instead of
running it and records it in the action log with the status `dry`. Read-only
mode stops earlier, at the question. To keep a machine read-only, put
`readonly=1` in `settings.conf` in the toolbox folder; `TOOLBOX_DRY=1` and
`TOOLBOX_READONLY=1` do the same as the options. Read-only wins when both are
on. The header shows an amber `dry` or `read-only`.

- Shells, editors, agents and other programs a tool would hand the terminal to
  are not opened: the toolbox cannot know what you would change in them.
- Scheduled runs count too: with `readonly=1`, `backup --run` does nothing,
  fails with exit 1 and writes "skipped" to the job's log.
- Checks you wrote yourself (`cmd` lines of `health`, HTTP checks of `net`) are
  still run: they are meant to look, not to change. `health`'s notify command
  is not run; a channel (`@NAME`, `--notify`) is held back by a dry run only.
- The toolbox still writes its own settings, caches, history and action log.
- In a dry run a later step can look different from a real run, because the
  step before it did not happen.
- This guards against mistakes, not against people: whoever can edit
  `settings.conf` can switch it off. A `settings.conf` the toolbox may not
  read counts as read-only.

## Notifications

A channel is a place the toolbox can send an alert to: ntfy (phone), Slack,
Discord, Teams (a Workflows webhook), any JSON webhook, mail, or a command.

```sh
toolbox notify add ops slack            # asks for the webhook address
toolbox notify add phone ntfy min=crit token=ask
toolbox notify test ops
echo "nightly import failed" | toolbox notify send ops "Import" crit
toolbox notify                          # the channels, secrets hidden
```

The same in the toolbox screen: <kbd>s</kbd>, the `Notify` row, <kbd>Enter</kbd>
to list, add, test and remove channels.

`health` uses one when its notify hook (sheet 05) is `@ops`: a scheduled run
that finds a new problem sends the report there. The same title goes out at
most once per 15 minutes (`quiet=N` changes it, `quiet=0` turns that off) and
`min=warn` or `min=crit` drops lower levels.

A webhook address is a password, so it is asked for, never typed as an
argument. It is kept in `notify.conf` in the toolbox folder; on Linux and macOS
the toolbox refuses the file when other users can read it. Addresses must be
`https://` (plain `http://` only for this machine), and certificates are always
checked.

## Describe a machine, and see what changed

`toolbox report` writes one document about this machine: volumes, open ports, firewall,
services, scheduled jobs, accounts and sudo, web sites and the servers behind them (nginx, Apache,
Caddy, HAProxy, Traefik), certificates, containers,
databases, backup jobs and VPN. It changes nothing. Passwords in commands are masked in the usual forms (`--password X`,
`KEY=X`, `user:X@host`); look through a report before you give it away.

```sh
toolbox report --html --out server.html   # one page, no scripts; --md for Markdown
toolbox report --accept                   # this is how the machine should be
toolbox report --diff                     # what was added, removed or changed since
toolbox @web1 report --diff               # the same on another machine
toolbox report --snapshots                # what is kept: the newest 30
```

`--diff` ends with 0 (no change), 1 (changes) or 3 (nothing changed, but something could
not be read), so cron can use it. Once a state is accepted, `health` compares by itself:
its row **Drift from baseline** turns yellow, <kbd>Enter</kbd> shows the changes and
<kbd>a</kbd> accepts them.

- Take and compare reports with the same account: without root, firewall rules, sudo rules
  and other accounts cannot be read. What could not be read is named, never shown as removed.
- What moves by itself (free space, load, last runs) is in the report but not compared.
- A report still lists accounts, ports and addresses: treat the file as confidential.

## Move your settings to another machine

`toolbox export` writes your own settings into one file: theme, `hosts.conf`, backup
jobs, database connections and queries, watch lists, checks, saved searches, firewall
presets, tunnels, bookmarks and hosts profiles.

```sh
toolbox export my-toolbox.tar.gz          # lists the files, then writes the archive
toolbox import my-toolbox.tar.gz          # on the other machine: shows each change and asks
toolbox import my-toolbox.tar.gz --dry-run # only shows it; --yes takes every file
```

- State, logs, backups and keys are never in it, and neither is `notify.conf` (web
  addresses and tokens): add the channels again with `toolbox notify add`.
- The archive is readable by you only (on Linux and macOS), but not encrypted. A file that
  may hold a password, such as a check with a token in its header, is named: look at it
  before you give the archive away.
- `import` refuses an archive with anything in it that is not such a settings file. What
  it replaces is kept in `state/replaced`, for the last 10 imports.
- Read the commands it lists. `health` runs imported checks only after `toolbox health
  --trust`, and a backup job with a script that is new here only after `toolbox backup
  --trust`. Until then that job does not run and `backup --check` reports it. A new
  `drill_query` waits too; that job still makes its backups, only the drill is left out.

## Search everything

`toolbox find` looks for a text in the lists of every tool: who uses a port, where a
domain is set up, what belongs to a user.

```sh
toolbox find 5432                  # ports, containers, firewall rules, connections, ...
toolbox find shop.example.com
toolbox find "port 5432" ports     # only in the tools named
toolbox @web1,web2 find deploy     # on other machines
toolbox find --json 5432
```

In the toolbox screen press <kbd>f</kbd>, type the text, and <kbd>Enter</kbd> on a row
opens its tool with the text in the search bar. Upper and lower case are the same.

- Only what the tools list is searched, not the content of files or logs. Every tool is
  started with `--list --json` for it, a tool of your own too: it must not do work then.
- Each tool gets 20 seconds, on Windows 45 (`FIND_TIMEOUT`); one that did not answer is
  named. A search takes a few seconds on Linux and most of a minute on Windows.
- `map` repeats what other tools show, so it is searched only when you name it.
- The exit code is 0 when something was found, 1 when not, and 3 when nothing was found
  but a tool did not answer.

## Action log

The toolbox writes down the commands it runs to change something: when, which
tool, the exit status and the command as it was shown to you.

```sh
toolbox log                 # the last 30
toolbox log 200
```

In the toolbox screen press <kbd>L</kbd>. The file is `actions.log` in the
toolbox folder, readable by you only and kept at about the newest 2,000 lines.
Passwords, tokens and keys in a command are replaced by `***` before it is
written. `TOOLBOX_NO_LOG=1` turns the log off. It is a memory aid, not an audit
trail: you can edit it. File edits are logged as "edit FILE" or "write FILE",
without their content; database statements that change data are logged unless
they may hold a password. Not logged: what you type in a shell you open from a
tool, and changes to the toolbox's own lists and settings.

## Two people at once

When somebody else has the same tool open, it says so when it starts: "also open: root
from 203.0.113.7 since 09:12". It is a notice only, nothing is blocked. It works for
everybody who starts the tool from the same toolbox folder: a second copy of the toolbox
is not seen, and an account that may not write in its `state/` folder sees the others but
is not seen itself.

## Runbooks

A runbook is a list of steps for work you do again and again, or at 3 in the
morning: what to look at, what to run, in which order. Each one is a file
`runbooks/NAME.md` in the toolbox folder, and git ignores them all but the examples.

```markdown
# Restart the shop
When the shop answers slowly and nothing else is wrong.

1. Tell the shop team that it goes away for a minute
2. `docker compose -f /srv/shop/compose.yml restart web`
3. `curl -sI https://shop.example.com | head -n 1`
4. Watch the error log for five minutes
```

- The first line is the title, then come lines of description, then the steps,
  numbered 1, 2, 3. A step is **one line**: text, or one command that stands alone
  in backticks. A command holds no backtick itself (write `$(...)`) and no tab.
- Any other line after the first step is reported with its line number, and the
  runbook does not run until it is right: a step is never guessed at or left out.
- A file name has letters, digits, `.`, `_` and `-`.

In the toolbox screen press <kbd>R</kbd>. <kbd>Enter</kbd> walks the selected
runbook: every command is shown in full and runs only when you press
<kbd>y</kbd>; <kbd>s</kbd> skips it, <kbd>q</kbd> stops. When a command fails you are
asked whether to go on (default: no). <kbd>v</kbd> shows a runbook, <kbd>i</kbd> makes
one, <kbd>e</kbd> opens it in your editor, <kbd>d</kbd> deletes it.

```sh
toolbox runbook                 # the list
toolbox runbook show NAME       # the steps as they are read, and the lines that are wrong
toolbox runbook run NAME        # the same walk in this terminal
toolbox runbook trust NAME      # confirm it without running it
```

- **Confirmed once.** A new or changed runbook, the examples too, is shown in full
  and asks before its first run. The confirmation holds until the file changes. It
  notices a change by a checksum; it is no protection from somebody who can already
  write to your toolbox folder.
- A command runs as you, in a shell of its own (`bash -c`), in the folder you started
  the toolbox from. `cd` or a variable does not carry over to the next step.
- There is no option that answers yes for you, so `run` needs a terminal. A dry run
  shows the commands, read-only mode refuses the run, and on a production machine
  each <kbd>y</kbd> also needs the host's name.
- The action log gets each command with its exit code, and one line at the end with
  the time each step took. Secrets are masked there, but do not write any into a runbook.
- `toolbox @web1 runbook` shows the runbooks kept on web1: yours are not copied there.

## Update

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
[CHANGELOG.md](../CHANGELOG.md).

## Uninstall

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

## Configuration

Press <kbd>s</kbd> in any screen to change the look. Your choice is saved and
reused.

| Setting  | Values                                  | Default  | Effect                                      |
| -------- | --------------------------------------- | -------- | ------------------------------------------- |
| `accent` | `orange` `blue` `violet` `cyan` `green` | `orange` | accent colour, gradient, active tab         |
| `colors` | `auto` `truecolor` `256` `16`           | `auto`   | colour depth; `16` emits only basic colours |
| `layout` | `auto` `comfortable` `compact`          | `auto`   | `auto` goes compact below 64×16             |

Preferences live in one `settings.conf` at the toolbox root and are
git-ignored: a change made in any tool applies to every tool. A tool folder
run on its own, outside the toolbox, keeps its own `settings.conf`. Invalid
values are ignored on load, so a damaged file cannot break startup.

## Troubleshooting

Start with `toolbox doctor` (or `toolbox doctor TOOL`): it shows the bash
version, the terminal, whether settings can be saved, whether the `state`
folders can really be written (it writes and removes a small file in each), and for every tool which
programs were found on `PATH` and which are missing. It exits 1 only when the
toolbox itself has a problem, not when an optional program is missing. It also
prints the command that installs what is missing, with the packages your package
manager is known to have.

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

## Project layout

```
cli.sh               entry point: picker, table, dispatch, install, update
bootstrap.sh         one-command installer (fetch, then cli.sh install)
check-theme.sh       guard: no tool may redefine a shared UI function
check-keys.sh        guard: no shortcut key may be bound twice or hidden
check-gate.sh        guard: no change may bypass dry-run / read-only mode
check.sh             one command for every fast check (also runs in CI)
lib/tui.sh           shared TUI runtime: palette, helpers, keys, terminal
lib/ports.sh         shared socket-table parser (ports, firewall, proc, docker)
lib/net.sh           shared DNS-flush, resolver, elevation and Windows net.exe / netsh helpers (hosts, net, users, firewall)
lib/sched.sh         shared scheduler helpers: tagged crontab line / Task Scheduler job, cron expression evaluator (cron, backup, health)
lib/sshkeys.sh       shared SSH key-line parsing, key type names, weak-key rule, batch fingerprints (ssh, users)
lib/dates.sh         shared pure-bash calendar arithmetic (ssl, users, docker)
lib/dnskeys.sh       the DNS providers and reading their saved API keys (ssl)
lib/procs.sh         shared process-ending helpers: liveness, kill command, guards (proc, ports)
lib/docker.sh        shared docker CLI wrappers: path conversion off, winpty (docker, db)
lib/util.sh          shared command watchdog for systems without `timeout` (db, net)
tools/<name>/        one folder per tool: tool.conf, entry script, its config
completions/         Tab completion for bash and zsh
actions.log          the action log (git-ignored)
settings.conf        your UI preferences (git-ignored, created on first change)
.github/             issue templates, the CI checks and the release workflow
```
