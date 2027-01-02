# Changelog

Notable user-facing changes. Format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), versions follow
[semantic versioning](https://semver.org/). `./cli.sh version` and
`./cli.sh update --check` read the same tags.

## [Unreleased]

### Added

- **`ssh` on many hosts:** `Space` and `a` mark hosts. `X` runs one command on all of them at once
  and shows exit codes and output per host (`ssh run HOSTS COMMAND`).
- **`ssh` facts** (`F`, `ssh facts HOSTS`): system, kernel, uptime, load, memory and disk of a host,
  kept with the time they were asked.
- **`ssh` tags** (`t`, `ssh tag HOSTS TAGS`): kept as a `# tags:` comment above the host in your
  config; `/` finds `tag:web`. The tags of the `fleet` tool are shown too.
- **`ssh` file copies** (`f`, `ssh send`, `ssh fetch`): files and folders to or from a host with
  progress. Replacing something asks for its name.
- **`ssh` key age and replacement:** `R` on a key makes a new one, adds it to every host that uses
  the old one, and removes the old one only where a login with just the new key worked.
- **`ssh` certificates:** `S` signs a user or host key with a CA key. Certificates are listed with
  their names and validity.
- **`ssh` tunnels that start by themselves** (`A` on a tunnel, `ssh boot-on` / `boot-off`): a systemd
  user service, a launchd agent or a scheduled task, shown before it is installed.
- **`ssh` audit** (`V`) and **`ssh --check`:** host key checking turned off, agent forwarding to every
  host, keys used by many hosts, certificates that end soon or ended, changed host keys.
- **`ssh --list --json`:** new `tags`, `fleet_tags`, `age_days`, `starts_itself`, `certificates`,
  `facts` and `findings`.
- **`services` limits** (`m`): memory, CPU, tasks and open files of a systemd service, with what it
  uses now beside each field. They are kept in a file of their own; empty fields remove it.
- **`services` restart history** (`H`): when and why a service stopped or restarted: exit code,
  signal, out of memory, watchdog, or because somebody asked. On Windows from the event log.
- **`services` environment** (`V`): what the running process got, the unit and its environment files,
  secrets hidden. Says when the process still has an old value, and edits a file with a copy kept.
- **`services` hardening** (`X`): the exposure score and largest findings of a systemd service, and
  settings that a normal service does not notice. They are taken back when it does not stay up.
- **`services` log by time** (`f`): one system start, since a time, or from a priority up.
- **`services` must run** (`W`): marked services show as `down`, and `--check` is critical, when they
  do not run or are gone.
- **`services` sockets:** sheet 5 lists systemd socket and path units and what they start.
- **`services` on Windows:** `F` shows and changes what happens after a failure.
- **`services` on macOS:** Homebrew formulas with a service are listed and started through `brew services`.
- `services --list --json` has `sockets` and `must_run`.
- **cron: a real run history.** `H` records every run of a crontab job: start, end and exit code. The list shows the last run, its result and how long it took; the detail pane adds a strip of the last runs. The command itself does not change, and `H` takes the record off again without a trace in the line.
- **cron: guards on the same key.** One run at a time, a time limit (the job is ended, exit code 124), its output kept in a file with a size cap, and a ping address called after each successful run. The address is masked everywhere and never appears in the process list.
- **cron: missed runs.** A recorded job that did not start when it was due is marked, and `--check` reports it. A run that took longer than the time between two runs is marked too.
- **cron: another user's crontab** with `S`, root first, with the same backups and checks as your own.
- **cron: setting lines as rows.** `MAILTO`, `CRON_TZ`, `PATH`, `SHELL` and others can be edited and removed, `V` adds one. Next runs follow `CRON_TZ` where the installed cron does.
- **cron: busy hours** with `W`: jobs per weekday and hour, and the minutes several jobs share.
- **cron: `at` and anacron jobs** on the timers sheet: view, remove, and add a new `at` job.
- **cron: a crontab job becomes a systemd timer** with `m`. The old line is paused only once the timer is on and due at the same time. New timers can also catch up, wait a random delay and start a unit on failure.
- **logs**: a saved search can count only what is new since the last check, also when the log was rotated, compressed or emptied in between. It can alert a `toolbox notify` channel, with a quiet time, and `A` schedules it. `--check` takes several names, `--quiet`, `--json` and `--notify CHANNEL`.
- **logs**: lines and errors per minute of the last hour for every source, with a sudden jump named as a spike, and a chart over 1 hour to 30 days (`m`).
- **logs**: searches can show lines before and after each match.
- **logs**: new sheet **access** for the logs of nginx, Apache, Caddy and Traefik: requests per hour, status codes, busiest and slowest paths, addresses and programs.
- **logs**: the kernel log is a source, and hardware errors (disk, memory, network link) have their own group on **errors**.
- **logs**: JSON logs can be searched by field (`status>=500 level=error`), with only the fields you want to see.
- **logs**: `e` on **space** makes or changes the logrotate rule of a file, the journal's limits and docker's log defaults. Files that nothing rotates are marked.
- **logs**: several marked sources of any kind can be followed in one view, in time order.
- **logs**: new sheet **shipping** shows where rsyslog, syslog-ng, promtail, alloy, vector, fluent-bit or filebeat send the logs, whether they run and their last error.
- **logs**: `B` bookmarks a time range with a note; `Enter` shows all its sources in time order, `D` packs them into one archive.
- **`users` review** (sheet 7): accounts without a password, a second root, sudo rules that give
  more than they say, one SSH key on several accounts, accounts that never logged in or not for 90
  days, passwords that never expire, and every administrator. `v` shows it as one report.
- **`users` sessions** (sheet 6): who is logged in, on which terminal, from where and idle for how
  long. `K` ends a session, `m` writes a message to it. The session the toolbox runs in is never
  ended, also behind ssh, sudo, su, tmux and screen.
- **`users` lockouts:** failed logins and how long an account is still locked out; `c` lets it try
  again.
- **`users` sudo rules** for single commands can get a name (`Cmnd_Alias`), and a command that gives
  a shell anyway (editors, pagers, interpreters, wildcards) is named before the rule is installed
  and in the list. `H` shows who ran what with sudo and who was refused.
- **`users` offboarding** (`X`, Linux): lock, end sessions, archive and verify the home folder,
  remove crontab and keys, list files elsewhere. Every step asks.
- **`users` accounts from a file** (`I`, `users import FILE`, Linux): `name|groups|public key` per
  line, checked and shown first.
- **`users`** shows the size and newest change of home folders (`M`), the password policy (`V`),
  whether a second factor is set up, and the name and country of an address (`w` on logins).
- **`users` from a script:** `end-session`, `clear-fails` and `import`. `--list --json` has the new
  tables `sessions` and `review`.
- **`users --check`** warns about administrators nobody uses, a second root and locked-out accounts.
- **`proc` crashes** (sheet 6): which processes the kernel killed for lack of memory, with size, group
  and the limit that was hit, and the core dumps on this machine. `d` deletes dumps, `c` the old
  ones. A process whose name was killed before says so in its details.
- **`proc` open files, I/O and swap:** new columns and sort orders on Linux, with a warning from 80 %
  of the limit of open files. Windows shows I/O and open handles.
- **`proc` watch rules** (sheet 7): "must run", "under N % CPU" or "under N MB", if you like only after
  some minutes. `proc --check` reports them, and `t` checks them on a schedule and sends a
  notification.
- **`proc --check`** also warns about processes near their limit of open files, recent memory kills and
  high pressure.
- **`proc` zombies:** `K` names the parent that did not collect the process and offers to remind it
  or to end it.
- **`proc` groups** (sheet 5): memory, limit, peak, CPU and kills per control group (v1 and v2).
- **`proc` pressure:** how long programs waited for CPU, memory and I/O, on the system sheet (Linux).
- **`proc` tuning:** `C` picks the processors a process may use (Linux, Windows), `I` its I/O
  priority (Linux), `H` lists its threads.
- **`proc` trace** (`D`, Linux): which system calls a process makes, or where each thread stands,
  through strace or gdb. It asks first, shows no arguments and saves nothing.
- **`proc --list --json`:** new `oom_kills`, `core_dumps`, `cgroups`, `rules` and `pressure_*`, and
  swap, I/O and open files per process.
- **`net` tells you when a check goes down or comes back:** `S` (or `net schedule 5 ops`) runs the
  watched checks every 1 to 60 minutes, also while the tool is closed, and tells a notify channel
  once per change. `--check --notify` does the same: it no longer repeats what is still down.
- **`net` mute:** `m` on a check, or `net mute CHECK 2h`, silences one check or all until a time.
  It keeps running and keeps its history.
- **`net` response times:** 50th, 95th and 99th percentile of every check, and 100 runs of history
  instead of 30.
- **`net` live rates:** `t` shows what every interface receives and sends per second, with a graph;
  `O` opens metrics for the longer view.
- **`net` bridges, bonds, VLANs and tunnels** are a tree with the state of each member. `--check`
  warns when a bond has lost a member (Linux).
- **`net` LAN sheet:** the devices this machine talked to, with the maker of the network card, and
  saved devices that `Enter` or `net wake NAME` wakes up.
- **`net` packet capture** (`C`, `net capture`): tcpdump on an interface with a filter and limits on
  time, packets and size, into a file only you can read.
- **`net` path MTU** (`M`): the largest packet that reaches a host, and a warning when larger ones
  vanish silently.
- **`net` port scan** (`x`): which TCP ports of one of your own hosts accept a connection.
- **`net` throughput** (`B`): an iperf3 test, an iperf3 server here for a set time, or the speed and
  timings of a download.
- **`net --list --json`:** new `neighbours`, `saved_devices`, `part_of`, `link`, `p50_ms`, `p95_ms`
  and `muted_until`.
- **`net` hides passwords and tokens in watched addresses:** `user:pass@`, every query value and the
  value of `header=` show as `***` in the sheets, `--list`, `--json`, `--check`, the raw view,
  `state.conf` and messages. They were printed whole, and every user of the machine could read them
  in the `curl` command line; `curl` now gets them on its input. `watch.conf` is written so that only
  you can read it. A check no longer reads `~/.curlrc`.
- **`net --check NAME`** also takes a check's label, and says "paused" (unknown, exit 3) for a paused
  check instead of ok. `--list --json` has the `label` of every check.
- **`net`:** changing an option in an open window no longer undoes a `net schedule` made meanwhile.
- **`fleet` and `@tag:NAME` read the tags of `~/.ssh/config`,** the `# tags: web prod` comments the
  `ssh` tool keeps. A machine known only from there joins when its tag is asked for, never a plain
  `fleet --check` or `@tag:all`; `hosts.conf` wins where it lists the same machine, and `fleet` shows
  where a tag comes from. `fleet --list --json` lists these machines as `ssh_config_hosts`.
- **`users` password policy** (`V`, Linux): after the view you can change the minimum password
  length, the maximum age for new accounts, and after how many wrong tries an account is locked and
  for how long. The difference is shown first, weaker or risky values get a warning, and an older
  copy can be put back. PAM files are never changed; the page says when PAM does not use a setting.
- **`users` password policy** shows which file each of these values comes from, drop-in files and
  PAM lines included.
- **`env` support dates:** runtimes and versions show when their support ends, amber once it has.
  The list of dates says so when it is over a year old.
- **`env` global packages** (sheet 6): what npm, pipx, cargo, go and gem installed. `R` asks the
  registries for newer versions, `Enter` updates, `d` uninstalls (`env update`, `env remove`).
- **`env` for the whole system** (`S`): PATH and variables of every user, in `/etc/environment`,
  `/etc/profile.d` or the Windows system registry. On Linux a change that breaks the login is taken
  back at once.
- **`env` compare** (`m`, `env save`, `env compare`): runtimes and packages against a saved profile
  or another machine, names and versions only.
- **`env` proxy settings** (`P`): see, set and remove `http_proxy`, `https_proxy` and `no_proxy`. A
  password in a proxy address is hidden and warned about.
- **`env` backups** (`U`) can be put back, and `env --check` reports runtimes out of support, broken
  PATH entries, missing pins and proxy passwords.
- **`disk` deleted files that are still open** (HELD): space that comes back only when a program restarts,
  with its size and owner; `O` opens that service or process. `disk --check` warns above 1 GB.
- **`disk` growth:** EXPLORE shows how much a folder grew since it was first measured, VOLUMES in how many
  days a volume is full (from the `metrics` recorder).
- **`disk` filter for large files** (`f`): older than N days, by last change or last read, by ending.
- **`disk` entries** (`I`): the folders with the most files, for a volume that runs out of inodes.
- **`disk` cleanup rules** (RULES, `disk clean RULE`): remove files by folder, pattern and age, with a
  list first, limits per run, a log, and a schedule once you confirmed the rule.
- **`disk` files:** change the owner (`W`), make a link (`i`), SHA-256 to the clipboard (`H`), compare two
  folders (`D`).
- **`disk` volumes:** `O` opens `storage`; your quota shows where quotas are on.
- **`disk --list --json`:** new `deleted`, `rules`, `inodes_percent` and `full_in_days`.
- **`vpn` peers on and off** (`t` on a peer, `vpn peer-on` / `peer-off NAME`): switches one peer off
  without deleting it. Its keys and address stay in the config.
- **`vpn` end dates** (`X`, `vpn expire NAME DATE`): a peer for a guest works until a day. `A` sets up
  an hourly check that switches expired peers off. It never switches off the last peer of a tunnel or
  one that carries an SSH session, and `--check` is critical until such a peer is dealt with.
- **`vpn` QR code:** after `i` the new client config can be shown as a QR code for a phone. The tool
  asks first, and clears the screen and scrollback afterwards (needs `qrencode`).
- **`vpn` traffic and silence:** bytes per peer over 7 days with a graph of 14, the age of each key,
  and a warning for a keepalive peer without a handshake for `VPN_STALE` minutes.
- **`vpn` new tunnel** (`N`): a WireGuard server step by step: a free address range, a port, internet
  access for its peers, and the port through the firewall tool. Over SSH the start undoes itself
  unless you keep it.
- **`vpn` endpoint lookup** (`R`, `vpn lookup`): looks the host name of a peer up again when its
  address has changed.
- **`vpn` Tailscale:** shows what `serve` and `funnel` publish (funnel in coral, it is public), routes
  that wait for approval, when keys expire, and whether Tailscale SSH is on.
- **`vpn` leak test** (`T`, `vpn leak-test`): whether traffic, IPv6 or DNS goes around the tunnel. It
  asks an outside service for your public address only after you agree.
- **`vpn` OpenVPN and strongSwan:** servers, clients and sessions are listed. `d` revokes an OpenVPN
  client through easy-rsa, after its name is typed.
- **`vpn --list --json`:** peers have `off`, `ends`, `key_since`, `bytes_7_days` and `routes`; new
  table `served`.
- **`ports` baseline:** `B` (or `ports baseline`) saves what listens now. A new sheet, `--list` and
  `--check` then show what is new, reachable more widely, owned by another program or gone. `Enter`
  accepts one change.
- **`ports` tells you:** `N` (or `ports schedule 5 ops`) checks watched ports and the baseline every 1
  to 60 minutes, also while the tool is closed, and tells a notify channel once per change. Watched
  ports now keep a history of their last runs and outages.
- **`ports` by remote address:** `w` on connections shows one row per address with what it is
  connected to. `x` hands an address to the firewall tool to deny it; never the one of your SSH session.
- **`ports` traffic:** `M` shows bytes in and out per second per port and connection (Linux TCP, macOS
  per process).
- **`ports` packet capture:** `C` (or `ports capture 443 file.pcap 30`) records one port with tcpdump.
- **`ports`** says what a port is usually used for, and `--check` and `--list --json` cover the baseline.
- **`hosts` checks every entry:** `R` (or `hosts --check entries`) says which addresses do not answer and
  which names DNS has somewhere else.
- **`hosts` block lists stay fresh:** an imported list can keep its address. `R` on the group (or
  `hosts refresh ads`) downloads it again and shows what is new and gone; `A` does it daily or weekly on
  Linux and macOS. Only blocking addresses are written, and a list that suddenly shrinks or grows is
  not applied.
- **`hosts` copies a group to other machines:** `C` (or `hosts sync team web1,tag:lab`) shows a diff per
  machine, asks for each, and backs up the file there.
- **`hosts --check`** now works: lines the system cannot read, broken groups, names with two addresses
  and lists that were refused.
- **`hosts`** no longer passes control characters from names, comments and group names in the file to the
  terminal.
- **`git` report** (sheet 08) about the selected repository. **Size:** how big `.git` is, loose objects,
  Git LFS, and the ten files that take the most room over all their versions, also those deleted long
  ago. `Enter` on a file lists its commits. **Pull request:** the pull or merge request of the current
  branch, its review, checks and last runs, through `gh` or `glab`. Both start only when you press `Enter`.
- **`git` report, signing:** whether commits and tags are signed, with which key, and how many of the
  last 200 commits of the default branch have no signature.
- **`git` report, server side:** the installed hooks and whether git runs them, the key files in
  `core.sshCommand` and whether ssh would refuse them, passwords saved in remote addresses, and the
  `safe.directory` entries, with a warning for `*`.
- **`git` lists bare repositories** (`name.git` folders on a server) as `bare`; `--list --json` has
  a `bare` field. They were skipped.
- **`git` commits per week** as a small graph over 24 weeks in the detail pane.
- **ssl: certificates from a commercial CA.** `C` makes a key and a request
  (CSR), and the request stays on the inventory sheet until it is answered. `I`
  installs what the CA sent (PEM, DER or P7B): only when it belongs to the key,
  with the chain in the right order and a copy of the file it replaces. Also
  `toolbox ssl csr` and `toolbox ssl install`.
- **ssl: other formats.** `F` makes a PFX for Windows and Java, also in the older
  form that old systems need, takes a PFX apart, and converts PEM and DER. Also
  `toolbox ssl convert`.
- **ssl: your own CA.** The new `ca` sheet makes a certificate authority for
  internal names and client certificates (mTLS): passphrase by default, limits to
  your names and networks, server and client certificates (PFX too), revocation
  and its list. `--list` and `--check` cover it. It never changes what a machine
  trusts.
- **ssl: ZeroSSL as a second choice** for certificates through acme.sh.
- **ssl: `T` tests more API keys**: DigitalOcean, Linode, Vultr, Porkbun,
  Namecheap and Route 53, besides GoDaddy and Cloudflare.
- **nginx**: `S` sets what a site needs without writing nginx lines: security headers and HSTS, gzip and Brotli, a request limit, the largest upload, an address list, a login, and how long browsers keep static files. It is one marked block; switched off, the file is as it was. `toolbox nginx set SITE SETTING VALUE` does the same.
- **nginx**: `M` puts a site in maintenance: a short page with the code 503 and a time to come back, while the addresses you name see the site. Certificates still renew. `toolbox nginx maintenance SITE on`.
- **nginx**: new sheet **upstreams** shows every server behind nginx and whether it answers. `t` takes one out before you work on it. `--check` reports servers that do not answer.
- **nginx**: `V` shows the requests of a site: per hour by status, errors by address and path, slowest paths, busiest paths, addresses and programs. The **logs** sheet has the last 24 hours.
- **nginx**: live connections and requests per second on the **server** sheet, and a status page for it that only this machine can reach.
- **nginx**: `c` empties a cache of nginx, after showing its folder, size and number of files.
- **nginx**: new templates for PHP-FPM, single-page apps, several servers in turn, WebSocket only, and TCP proxies.
- **`uninstall --yes`** keeps the install folder when a certificate authority made by `ssl` is in it: its key cannot be made again.
- **runners: a clean that is safe beside jobs.** `c` (also `toolbox runners clean NAME`) lists checkouts, downloaded actions, temporary files and the tool cache with their sizes, and removes them only while the runner has no job. If a job starts in that moment, the folders are put back. Links and folders the runner did not make are never touched.
- **runners: a disk guard.** On SETUP you can let the toolbox clean idle runners by itself when their disk is fuller than a limit, biggest folders first. It runs only as you confirmed it, keeps a log, and `runners --check` warns when it stops.
- **runners: QUEUE**, the jobs that wait for a runner and why: all matching runners busy, offline, or a label no runner has.
- **runners: several registrations at once.** Mark them with `Space` or `a`, then add, remove or replace labels (`E`) or move them to a runner group (`m`).
- **runners: GitLab runners** on their own sheet where `gitlab-runner` is installed: register, verify and remove. Tokens never appear on a command line, on the screen or in the log.
- **wsl: what WSL may take of this PC.** The `.wslconfig` row compares memory, processors and swap with what the PC has, shows what the running VM uses now, and names values that are too high, too low, not readable, in the wrong section, or not applied yet.
- **wsl: memory and disk per distro.** How much a running distro's own programs use, how its disk grew over the last weeks, how much of the disk is files, and what compacting could free. Docker Desktop's data disk is shown too.
- **wsl: exports on a schedule** with `A`: every day or week into a folder you choose, keeping the newest few. It checks for room first, and an older export goes only after the new one is complete.
- **wsl `--check`:** limits that do not fit this PC, a drive that runs full, an export that failed or is late.
- **wsl `--list` and `--list --json`** include the limits, memory, growth and exports.
- **agents: updates.** `R` asks npm which installed agents have a newer version (only when you press it), and the list marks them. `U` updates all of them, or the ones you marked with `Space` or `a`, after one question, with a result for each agent.
- **`docker` compose files** (`f`, `e`, `U`): the files of a project are shown, with secrets hidden,
  before up, stop, restart or down runs. Edit one: compose checks it, the old file is kept, and `U`
  puts it back. `m` starts, restarts, stops or scales one service.
- **`docker` volume files** (`f`, `B`, `U`): look into a volume, back it up to a `.tar.gz` that is read
  back before it counts, and restore it into a new volume or, with its name typed, an existing one.
- **`docker` events** (`W`): watch starts, exits, out-of-memory kills and failing health checks live; the
  details of a container count them.
- **`docker` images** (`n`, `P`, `B`, `U`): give an image another name, push it, save it to a file and load
  one. `C` makes an image from a container.
- **`docker` image scan** (`T`): known weak spots with `trivy` or `grype`, when one is installed.
- **`docker` rename and shell** (`n`, `w`): rename a container, open a shell as a user and in a folder you name.
- **`docker` networks** (`m`): connect and disconnect containers.
- **`docker` registry logins** (system sheet): which registries this account is logged in to, log in and out.
- **`docker` swarm** (sheet 7, when the machine is in one): services, tasks and nodes; scale, roll back, logs.
  `--check` reports services with too few containers and nodes that are down.
- **firewall: rules that end by themselves.** An allow can last 30 minutes, 2 hours, up to 30 days; the kernel (or firewalld) ends it, also when the toolbox is gone. `toolbox firewall allow 8080 any 30m`. Not on Windows and macOS, and the tool says so.
- **firewall: address sets.** Named lists of addresses for rules on nftables, iptables and firewalld: add and remove entries (also for a time), or load a file or an `https` address in one step. A set can block a country or a blocklist from a list you supply. A set that holds your own address cannot be blocked.
- **firewall: limits** on nftables, iptables and firewalld too: so many new connections a minute, per address (firewalld: all together). `toolbox firewall limit 22 10`.
- **firewall: forwards.** A new sheet shows the ports that lead to another machine or port, adds and removes them, and turns IP forwarding on or off. On Windows with `netsh interface portproxy`.
- **firewall: outgoing traffic.** Setting the outgoing default to deny asks first what has to get out (DNS, time, DHCP, web, package mirrors, ping, your own ports).
- **firewall: compare and export.** `v` on a backup shows what changed since; `E` or `--export` writes the rules as a script of the firewall itself.
- **firewall: more actions from scripts**, also on another machine: `limit`, `preset NAME`, `set-add`, `set-remove`, `set-load`. `toolbox @web1 firewall preset web` keeps the lockout protection and the undo timer there; `toolbox @web1 firewall keep` keeps the change.
- **firewall: `--check`** warns about a forward that goes nowhere because IP forwarding is off, and about an empty set a rule depends on.
- **`backup` encryption:** `encrypt=` with an age or gpg public key, or a passphrase file. A scheduled run
  needs no secret. Verify, drill and restore read encrypted snapshots. Without the private key these backups
  are lost, and the screen says so.
- **`backup` copies elsewhere:** `copy=` sends each snapshot to another machine (rsync over ssh) or to cloud
  storage (rclone), compares it there, and keeps its own number of copies. `F` or `--fetch` brings one back.
- **`backup` keeps by age:** so many daily, weekly, monthly and yearly snapshots. Only checked ones count, and
  `c` shows what stays and what goes, and why.
- **`backup` with restic or borg:** a folder job can keep its snapshots in a repository of one of them.
- **`backup` tells you:** a message through `toolbox notify` when a run fails (or always), and a secret address
  called after each good run (`P`), so that a run that never starts is noticed too.
- **`backup` limits:** a longest run time, a time window, and a lower CPU and disk priority.
- **`backup` Docker volumes and configuration:** job types `volume` (restored into a new volume) and `config`
  (`/etc` with the package list, crontabs and toolbox settings).
- **`backup` 3-2-1 report** (`W`, `--report`): copies, places and off-site copies of each source.
- **`backup` point in time** (`H`, `--pitr`): whether a Postgres or MySQL server could go back to any moment.
  It only looks.
- **`backup --list --json`:** new `encrypted`, `engine`, `copy_to`, `copy_ok`, `copies`, `copy_text` and
  `left_undone`.
- **`db` query plans** (`X`): how the server would run a query. After a yes it also measures it, only for
  a statement that certainly reads, in a read-only transaction with a time limit that is rolled back.
- **`db` Redis view** (`a` on databases): memory and limit, hit rate, snapshots and append-only file,
  cluster and Sentinel state, largest keys and key prefixes from a sample (`DB_SAMPLE`), settings. `E` changes
  a setting; writing it to the config file is a question of its own.
- **`db` table growth** (`a` on tables): sizes are remembered once a day when you open a database; the view
  shows the change per day and where it leads in 30 days.
- **`db` saved queries as checks** (`A` on queries): warn or alert when a query gives too many rows or a
  number crosses a limit, with `db --check query:NAME` or at set times. A checks file changed from outside
  does not run until you confirm it.
- **`db` Postgres settings and extensions** (`a` on databases): advice with the numbers behind it, what waits
  for a restart, extensions older than the files on the server.
- **`db` reclaimable space** (`a` twice on objects): tables and indexes with much free space (Postgres
  estimated without reading the tables, MySQL / MariaDB as the server counts it).
- **`db` copy** (`C`): a database or a table to another server or another database. Copying onto itself is
  refused, the target is typed, and a copy that stops half-way says what is left there.
- **`db` rights** (`E` on users): grant or revoke for a database, a schema, tables or tables made later.
- **`db` change one value** (`E` in the rows of a table): by the full primary key, written only if nobody
  changed the row meanwhile and exactly one row is hit.
- `health`: **fewer, better messages.** Set how many runs a problem must last before
  you hear of it, whether you hear when it is fine again, and after how many hours a
  standing problem is repeated (sheet 05, Message rules). The built-in rules stay as
  they were. A message that could not be sent is tried again at the next run.
- `health`: **maintenance windows** (`M`, or `toolbox health window-start 2h`): no
  message about everything, the security checks or single checks until a time. The
  states stay visible, the window ends by itself, and what is still wrong then is told.
- `health`: when the network is down, that is one problem. The DNS, HTTP, TCP and TLS
  checks behind it say `skipped`.
- `health`: new checks: disk health (SMART), RAID and pools, temperature, clock offset,
  open files, the firewall's connection table, and the end of support of the system
  (from a dated table for Debian and Ubuntu, or from what the system says itself).
- `health`: "Filling up" warns days before a volume is full, from the metrics recorder
  or from its own history. Each check shows its trend and how often it was ok in 7 and
  30 days.
- `health`: a daily or weekly digest, a heartbeat for a monitor elsewhere, a file for
  Prometheus, and the last run as one web page (`--report --html`).
- `health`: link a runbook to a check (`B`); `Enter` on the finding offers it. `O` opens
  the tool that owns the check. `v` on the update rows lists the CVEs behind them.
- **`net` changes an interface** (`e`, Linux): address or DHCP, gateway, DNS servers and MTU, through
  netplan, systemd-networkd or NetworkManager. You see the exact change first. It takes itself back
  after 120 seconds unless you keep it, also when the connection is lost, the tool is killed or the
  machine restarts. The interface of your SSH session needs its address typed; `net keep` keeps a
  change from a new connection. When it is unclear which program runs the interface, or cloud-init
  writes its file, nothing is changed and the tool says why.
- **`db` MongoDB:** databases, collections, indexes, sessions and users of servers and containers, a
  document browser with a filter and an order, queries, `mongosh`, and dump / restore with
  `mongodump` / `mongorestore`. `K` stops an operation, twice ends its session.
- **`db` PgBouncer and ProxySQL:** pools, waiting clients and servers, refreshed while you look. `t`
  pauses and resumes, asked first.
- **`db` SQL Server** through `sqlcmd`, mostly for reading: databases, tables, objects, sessions,
  logins, rows and queries; `K` twice ends a session. Not tried on a real server yet.
- **`db` Redis Cluster and Sentinel** (`f` on sessions): nodes with their replicas and slots, masters
  with their quorum, what is down or has no replica.
- **`db --check`** reports MongoDB replica set members that are behind or not running.
- **`O` opens the row:** from `map`, `disk` and `docker` the other tool opens on the row you came from.
- **`map` and other proxies:** sites of Apache, Caddy, HAProxy and Traefik are joined like those of nginx, with
  their targets, certificates and findings.
- **`toolbox report`** lists the sites and servers of these proxies and compares them.
- **`docker --check`** warns when a compose project is partly down. Finished one-shot jobs do not count.
- **`toolbox doctor`** knows the packages of many more programs, and tests that the `state` folders can be written.
- **`nginx` deny list:** `S` (or `nginx set SITE deny ADDRESSES`) refuses addresses and ranges for one
  site and lets everyone else in. Together with "only from" the deny list wins.
- **`net`:** `O` on the Proxy row opens the `env` tool, where `P` sets the proxy.
- **`storage`: mount options to choose from** in the forms for a new fstab line, an NFS mount and an edit: no access times, read-only, no programs, can be unplugged, compressed. They fit the file system, and typing them stays possible.
- **`dns`: port 25 of the mail servers** is tried by `T` and `--check mx`. A failure reads "not reachable from here", since many networks block that port.
- **`dns`: zone files of a local BIND** are checked with `named-checkzone`.
- **`security`: CrowdSec bans** show since when they are in force.
- **`cloud`: backups of Linodes** on the storage sheet, with those that failed.
- `toolbox doctor` names the helper programs of `storage` and `security`.
- **`security`: country of a banned address** also for fail2ban, from a database on this machine.
- **`backup` whole servers** (`postgres-all`, `mysql-all`): every database of a server as one job, with
  its roles or accounts. A drill restores each of them.
- **`backup` MongoDB jobs:** one database or the whole server, with verify, drill and restore.
- **`backup` Elasticsearch / OpenSearch jobs:** a snapshot into a repository registered at the server, with
  retention. Indices are restored under new names.
- **`backup` WSL jobs** (Windows): a distro as a file, restored as a new distro.
- **`backup --check`:** warns of a newest snapshot nobody checked, for jobs with age classes, or for
  all with `BACKUP_VERIFY_DAYS`.
- **`backup --pitr`:** looks for the record of a Postgres base backup and for the first log file it needs.
- **`runners` upgrade** (`U`, `runners upgrade RUNNER`): the newest runner version in the same folder, with the
  old one put back when it does not start. Registration, settings and work folder stay.
- **`runners` just-in-time:** a runner that takes one job and is then gone from GitHub.

### Changed

- `services` asks before it stops, restarts or disables a core Windows service, also after an edit of
  its record, and before it stops the socket of a core service on Linux.
- **cron: `H` opens a form** instead of adding the record at once. Jobs recorded by 1.5.0 keep working; the next `H` moves them to the new record.
- **cron: backups of a crontab** can be read by you only.
- **`env` on Windows** reads a registry value again right before it writes, keeps the old one in a
  backup and refuses when another program changed it. PATH entries keep their `%VARIABLES%`.
- **`disk --list`** gives each cache 20 seconds instead of 60 and says "not measured" for the rest.
- **nginx**: `--check` can now report more than before: a site in maintenance, and servers behind nginx that do not answer.
- **runners: `c` works on a running runner** as long as it has no job; before, the runner had to be stopped. It no longer empties the whole work folder, only what the runner made.
- **runners: GITHUB lists up to 1000 runners** per repository or organization instead of 100.
- **`docker` helper image**: the small container that reads logs and volumes is now one fixed build of
  `alpine` instead of whatever the tag points to, and measuring logs can no longer write to them.
- **`docker` compose** (`t`, `R`, `Enter`): asks before it runs. The resolved config (`v`) hides secrets.
- **`backup` jobs file:** options may follow the eighth field, one `key=value` each. Existing files work as
  before. A job whose new options are unknown or not usable does not run. Text after the eighth field was
  ignored until now; it stops the job.
- **`backup`** keeps a copy of `jobs.conf` before each change, and says which words in the options field it
  does not know.
- **`db`:** a Redis container is asked on the port its server really uses, not always on 6379.
- **`toolbox report --diff`** says "not compared" for a table that the older report does not have.
- **`firewall`:** nftables rules the tool writes have a counter, so hits and "never matched" work for
  them. Older rules stay as they are; editing one adds it. Rules saved for boot or exported start
  counting at 0.
- **`services --check`:** also reports services marked as "must run" in the other scope (user or system).
  When no user manager can be reached they are `unknown`, not `critical`.

### Fixed

- On bash 3.2 (macOS), a path or name with an apostrophe broke scheduled jobs, generated scripts
  and the undo timer, and the commands shown on screen were quoted wrong.
- **`db`:** on MySQL and MariaDB, text with accents or emoji could be stored wrong when the client
  ran without a UTF-8 locale, as in the `mysql` container.
- **`db`:** a dump of one database from a MySQL server with GTIDs can be restored on that server again;
  a dump of one table no longer holds the routines and events of the database.
- **`db`:** a dump made by MariaDB's tools can be restored into MySQL with MySQL's own client; it
  stopped at the first line.
- **`db`:** a dump made with MariaDB's `mysqldump` from a MySQL database with generated columns asks
  first, because MySQL cannot restore it.
- **`db`:** `ssl=1` works with MySQL's own client and also counts for dumps and restores; a password
  typed with `A` wins over `~/.my.cnf` and may hold `#`, quotes and backslashes.
- **`db`:** MySQL and MariaDB servers are no longer all shown as "replica"; rights given to a new user
  on `my_app` no longer also cover names like `myXapp`; MariaDB roles can be dropped.
- `system`, `health`, `updates`: on Debian without a reboot marker, a newer installed kernel now
  counts as "restart needed"; before, they said no restart was needed.
- **`ssh`:** a changed host key is reported as changed; it was shown as "down".
- **`ssh`:** renaming a host also rewrites `ProxyJump` hops in files read through `Include`, and no
  longer changes a user name in a hop that looks like the host.
- **`ssh`:** the backup of a file read through `Include` is kept in `~/.ssh`. Beside the file, a line
  like `Include config.d/*` made ssh read the backup too.
- **`ssh`:** no tunnel is started or stopped through a folder that is a link, belongs to someone else
  or can be written to by others.
- `services` shows the service a timer really starts when its name differs.
- `services` no longer tests Git Bash's own sshd config before it restarts the Windows sshd.
- **cron: a new timer whose command holds `%` or `$`** got a changed command, because systemd replaces both.
- **cron: `--list` from a copy of the folder alone** printed "command not found" lines.
- **logs**: lines appeared late when a log was followed live on Debian and Ubuntu.
- **`users`:** accounts of a directory (LDAP, Active Directory) were shown as having an empty
  password. They are marked `directory` now and cannot be edited here.
- **`users`:** the account you came in through with `su` can no longer be locked, deleted or expired.
- **`users`, BusyBox:** deleting a home folder is refused while programs of that account still run,
  because they could lead root to other folders.
- **`env`** comments a profile line out only when it is still the line you saw, and refuses a change
  that would leave the profile with a syntax error.
- **`env`** showed secrets in the preview of a change and passed them to `reg` on the command line.
- **`env`** replaced `|` with `!` in a value you edited, and did not see some secret names on Windows.
- **`disk`:** `.` (hide dot files) and bookmarks (`B`) work again; both broke when FILES became part of
  EXPLORE. An excluded path with `[`, `*` or `?` in its name is now really excluded. A folder that holds a second
  mount of the same disk can no longer be deleted. Help shows all seven sheets.
- **`services`** says so when a service does not stay up after the restart that applies a change, instead
  of reporting success. Hardening (`X`) no longer takes good settings back after a restart by systemd itself.
- **`git`** no longer starts the program a repository names as `core.fsmonitor` while it scans (git 2.31 or
  newer). Programs for `filter.*.clean` still run, as with `git status` itself.
- **firewall: undo with firewalld** left files in place that the change had made, so the first change of a zone was not undone. They are removed now.
- **firewall: the outgoing default of nftables** was shown as "?".
- **firewall: outgoing rules on Windows** named the port of this machine instead of the port of the other side.
- **`backup`** never removes the last good snapshot when all newer ones were found damaged.
- **`backup`** writes the manifest before the snapshot gets its name, so a run that is cut short leaves no
  snapshot without one.
- **`db`:** the result of a query typed on one line (`R`) was not shown when it fitted on the screen.
- **`db` on bash 3.2 (macOS):** names and values with an apostrophe were quoted wrongly.
- `health`: the notify hook, `v` on the schedule and `--report` got the help text of
  `toolbox report` instead of the health report.
- `health`: on the bash 3.2 of macOS, the saved check interval was rejected with
  "division by 0", and times were shown without the hour.
- `health`: a problem that the open screen saw first is now also told by the next
  scheduled run.
- On narrow screens the line with the colour legend or the marked rows could be wider than the window.
- **`security`:** a CrowdSec reason with a comma no longer shifts the columns of a ban.
- **`net`:** a user name and password in the proxy address (`http_proxy`) were printed by the INFO sheet,
  `--list` and `--json`; they show as `***` now.
- **`runners`:** a runner started as root for another account kept the output of the calling script open.
- **`runners`:** the group of some runners showed as `null`.
- **`backup`:** Elasticsearch retention asks the repository right before it removes anything; a server that does not
  answer no longer marks a snapshot as damaged, and its login never goes through an HTTP proxy.
- **`backup`:** MySQL dumps hold scheduled events, and a whole server the character set of each database. An account
  the server cannot show no longer takes the others out of the backup. A login that sees only some databases is a warning.
- **`backup`:** a MongoDB restore that restored nothing, or refused documents, is an error.
- **`db`:** dump files are closed to other users from the first byte, for every engine.
- **`notify`:** a message to `http://localhost` no longer goes through an HTTP proxy.

## [1.5.1] — 2027-01-02

### Security

- **`users`:** when root added, changed or removed an SSH key of another account, it followed links
  that this account had put in place of its `authorized_keys` or `.ssh`. A local user could so become
  the owner of any file, for example `/etc/shadow`, as soon as an administrator changed their keys.
  The work is now done with the rights of that account. Update if you manage other accounts with this
  tool; on a machine with users you do not trust, also look for `authorized_keys` links that lead out
  of their home folder.

### Fixed

- **`users`:** an `authorized_keys` that could not be read was treated as empty, so adding a key
  could remove the others. It is refused now.
- **`users`:** a full disk can no longer leave half an `authorized_keys`; the old file stays.

## [1.5.0] — 2027-01-02

### Added

- **`ssl` inventory:** sheet 4 lists every certificate certbot and acme.sh do not hold, with days
  left, whether its key belongs to it, and the nginx, Apache, HAProxy, Caddy or Traefik
  configuration that uses it. `i` adds a folder to search.
- **`ssl` inspect** (`v`, `V`, `ssl inspect FILE-OR-HOST:PORT [KEY]`): chain order, names, issuer,
  key, signature and expiry of any PEM, DER or PFX file without a password; for a server also trust,
  OCSP stapling and the TLS versions it takes.
- **`ssl` chain repair** (`ssl fix-chain FILE [NEW-FILE]`): writes the certificates in the right
  order to a new file and says when an intermediate is missing.
- **`ssl` renewal history** (`L`): past renewals and the reason of a failure from the logs of
  certbot and acme.sh, and the next date. `--check` warns when the last renewal failed, and is
  critical when a configured certificate is missing, expired or has the wrong key.
- **`ssl` revoke and delete** show names, serial, expiry and who still uses the certificate first,
  and delete now wants the name typed too.
- **`firewall` and Docker:** ports that Docker publishes past the firewall are marked `bypass`, with
  the container's name. `Enter` closes such a port or lets one address in; the rules in
  `DOCKER-USER` are listed, added, edited, moved and deleted like the others.
- **`firewall` rule order:** `K` / `J` move a rule up or down (ufw, nftables, iptables,
  `DOCKER-USER`), with the lockout protection and the undo timer. A rule an earlier one covers is
  marked "never reached".
- **`firewall` and IPv6:** a rule that exists for one IP version only is marked when the other one
  does something else, and so is an IPv6 policy that lets everything in.
- **`firewall` counters:** packets per rule for ufw, iptables and pf too, and "never matched".
- **`firewall --check`** warns about Docker ports past the rules, IPv6 open where IPv4 is closed,
  and a deny that never works.
- **`firewall --list --json`:** new `docker`, `docker_ports`, `packets`, `shadowed_by`,
  `other_ip_version`.
- **`nginx` backups:** every change of a config file is copied first, and taken back when the config
  test fails or nginx refuses it at the reload. `U` puts an earlier copy back, `D` shows what the
  last change did and the history.
- **`nginx` HTTPS:** `A` gives a site a certificate of the `ssl` tool, with HTTP/2 and a redirect
  from HTTP that leaves certificate renewal working. Certificates that do not fit are listed with
  the reason.
- **`nginx` probe:** `P` asks a site on this machine, without DNS: status, time, certificate and
  redirects.
- **`nginx` lint:** a new row on the server sheet for server names served twice, blocks that never
  get a request, a missing `default_server`, old TLS versions and `root` / `alias` mix-ups.
- `nginx --check` reports certificates that are missing, expired or end soon, and names or blocks
  that get no request.
- `nginx ask`, `https`, `diff`, `restore` and `lint` work from scripts; `--list --json` has
  `certificates`, `lint` and `lint_state`.
- **`db` locks:** `f` on SESSIONS shows who blocks whom and for how long, as a tree, with circles and
  prepared transactions. `K` on a blocker asks the server again first whether it is the same session and still in
  the way.
- **`db` open transactions and replication** (`f` again): idle transactions, prepared ones and the
  transaction id age of every Postgres database; replicas with their delay in bytes and seconds, MySQL
  channels with their last error, replication slots and the WAL they hold.
- **`db` slowest queries** (`f` again): `pg_stat_statements`, the MySQL / MariaDB digests, Redis' slow log without
  values. `c` starts the count again, `i` sets the Postgres extension up and keeps what is loaded already.
- **`db` index advice:** `a` on OBJECTS lists invalid, duplicate and unused indexes, foreign keys without an
  index and tables that are often read whole, with how long the server has been counting. Advice only.
- **`db` dumps:** the size is guessed and compared with the free space of the folder. Too little is a
  question; a script needs `--yes` to go on.
- **`db --check`** also reports transactions left open, old prepared transactions, transaction ids
  running out, and replication slots nobody reads.
- **`backup` restore drills:** `D`, `--drill JOB` or `drill=weekly` in a job's options restores the
  newest snapshot into a scratch copy, checks it, counts rows with your own query and removes it.
  The live database is never written to. What cannot be tested safely is "not drilled" with the
  reason, never "ok"; `--check` reports failed and overdue drills.
- **`backup` size trend:** a run that is far smaller than usual ends with a warning and does not push
  out older snapshots. How long runs take is shown too.
- **`backup` destination:** a run is refused when the disk it wrote to before is not mounted
  (`mount=PATH` asks for it from the start, `mount=no` switches it off), and the tool says in how
  many days the destination is full.
- `docker`: **copy files** out of a container and into it (`y`), with the size and what would be
  replaced shown first. A copy out never overwrites a file and never leaves the folder you name.
- `docker`: **limits and restart policy** of a container (`E`), shown as now → new. A memory limit
  below what it uses now is refused.
- `docker`: a **health column** with what the last probe printed in the details; `--list --json` has
  a `health` field.
- `docker`: **taken ports** are named before a run or a compose `up`.
- `docker`: every **prune lists what goes** before it asks, and lists it again when more joined it.
- **`secrets`**, a new tool: env files, private keys and credential files under the folders you
  name, with their modes, whether git tracks or ignores them, how old they are and what leaked
  into tracked files or the shell history (all commits with gitleaks or trufflehog). Values stay
  hidden: one is revealed or copied after a question. Add, edit and remove keys without
  touching another byte of the file, set mode 600, encrypt with age or sops to a public key
  and decrypt; a copy is kept before each change. `--check` for cron. Nothing is read before
  you add a folder.
- **`k8s`**, a new tool: Kubernetes through `kubectl`. Contexts, workloads, pods, services,
  ingresses, nodes and events; logs, shell, describe with values hidden, rollout restart, scale,
  delete, cordon, drain, and port forwards that stay open on 127.0.0.1. Every command names its
  context and namespace, a production context has to be typed before a change, an object is read
  again just before it is changed, and what a login may not see is shown as "not allowed".
  `--check` reports broken nodes, workloads and pods. No cluster is asked before you open one.
- **`vm`**, a new tool: the guests of libvirt, Proxmox, LXD, Incus, Podman, Multipass and Hyper-V in
  one list, with snapshots, storage pools, networks and what the running guests may use against what
  the host has. Start, shut down, reboot, resize, clone, snapshot, revert, edit and delete. A shut
  down is followed until the guest is off; forcing it off, reverting and deleting want the name.
  A guest's disks are a question of their own that `--yes` does not answer. `--check` for cron.
- **`mail`**, a new tool for the Postfix or Exim of a machine: the queue grouped by the reason a
  mail waits, by domain or by sender; deliver now, hold, release, and delete one, the marked or
  all mail of a sender, with the queue read again just before; headers and the start of a mail;
  a test mail that is followed in the log; settings with a judgement on open relay and TLS;
  SPF, DKIM, DMARC and PTR of the sending domains, OpenDKIM keys, blacklists with where to ask for
  removal; sent, deferred, bounced and rejected per hour with the top senders; `--check` for
  cron. DNS and blacklists are asked only when you open that sheet or switch them on.
- **`queues`**, a new tool: RabbitMQ, Kafka, NATS JetStream and Redis streams, found in `docker ps` and on
  this machine. Depth, rates, consumer lag, partitions, users and vhosts; a look at messages that takes
  none; new queues, purge, delete, and a reset of a Kafka group's offsets that shows the plan first and
  refuses an active group. `--check` reports what piles up and what nobody reads.
- **`cloud`**, a new tool: instances, firewall rules, storage, cost and identity at AWS, Google Cloud,
  Azure, DigitalOcean, Hetzner, Oracle Cloud, Linode, Vultr, Scaleway, OpenStack and Alibaba Cloud, each
  through its own command line program. It marks databases and admin ports open to the whole
  internet, public buckets, volumes that nothing uses and old keys. Start, stop and reboot, after saying
  what a stop loses or still costs at that provider. Every command names its profile and region, a
  production target has to be typed, and no provider is asked before you open its sheet.
  `--check TARGET` for cron.
- **`dns`**, a new tool: zones and records at Cloudflare, DigitalOcean, GoDaddy, Linode,
  Vultr, Porkbun and Route 53 (Namecheap is shown only), with the keys the
  `ssl` tool already saved. Add, edit, delete, duplicate, undo, BIND import and
  export; every change shows old and new, is read back from the provider and
  kept in a history. A record set is read again before it is replaced, and its
  other records go back exactly as they came. Checks for name servers,
  propagation, MX, SPF, DKIM, DMARC, CAA and DNSSEC (`--check` for cron), and
  the local resolvers (BIND, Unbound, dnsmasq, Pi-hole, systemd-resolved). No
  provider is contacted before you ask for its zones, and public resolvers are
  never asked about private zones.
- **`apps`**, a new tool for the programs that pm2 and supervisord keep running, with the
  masters of gunicorn, uwsgi and puma beside them (to look at only). Start, stop, restart,
  reload a pm2 cluster without a gap, scale, read and empty logs, add and delete apps, edit
  the config, save pm2's list and switch the start at boot. Environment values, passwords
  and tokens are hidden, and looking never starts pm2. A supervisor config that is refused,
  interrupted or breaks a program that ran is put back. Another user's pm2 or supervisor
  runs without access to your terminal. With `--check`, `--list --json` and actions without
  the screen.
- **`proxy`**, a new tool for Apache, Caddy, HAProxy and Traefik, with the php-fpm pools
  behind them. Sites on and off, new ones from templates (static, proxy, redirect, PHP),
  import, copy, rename and remove; the servers behind them with their state; config, logs
  and the service. HAProxy servers can be set to drain, maint or ready and given a weight.
  Every change is backed up, tested with the proxy's own test and reloaded only when that
  passes. If the proxy does not survive the reload, or your session ends in the middle, the
  old config comes back; a reload that is only slow keeps the change and says "not
  confirmed". With `--check`, `--list --json` and actions without the screen.
- **Runbooks**: lists of steps for work you do again and again, as Markdown files in
  `runbooks/`. Press `R` in the toolbox or use `toolbox runbook run NAME`: each command is
  shown in full and runs only when you press `y`, a failing step asks before going on, and
  the action log keeps the exit codes and times. A new runbook, or one that changed, is
  shown in full and has to be confirmed before it runs. `runbook list`, `show` and `trust`
  work without the screen; two examples are included.
- `toolbox export FILE.tar.gz` writes your own settings (theme, hosts, jobs, connections,
  watch lists, checks, searches, presets, tunnels, bookmarks, hosts profiles) to one file,
  readable by you only. State, logs, backups, keys and `notify.conf` are never in it, and a
  file that may hold a secret is named.
- `toolbox import FILE.tar.gz` shows what each file would change and asks for each one
  (`--yes` for all, `--dry-run` to look). It refuses an archive that holds anything else,
  keeps what it replaces in `state/replaced` (last 10 imports), and lists the commands in
  health checks, backup hooks and cache entries. Imported health checks do not run until
  you confirm them, and neither does a backup job with a script that is new here:
  `backup --trust`, or `T` in the tool.
- A tool that somebody else has open says so when it starts: "also open: root from
  203.0.113.7 since 09:12". A notice only, nothing is blocked.

### Changed

- `services`: `O` on pm2's boot hook or on supervisord opens the `apps` tool.
- `security`: a jail whose log is missing is named before the question, with the place
  fail2ban looked at, and no longer after the file was written and taken back. The jail
  form has the field "log" and `jail-on NAME [LOGPATH]` takes a path, for a log that is
  elsewhere (nginx in Docker).

### Fixed

- **`backup`:** restoring into an existing database other than the job's own asked nothing and replaced
  its tables. Its name has to be typed now, and a failed `createdb` ends the restore.
- **`backup`:** a run refused because the destination is inside the source no longer leaves an empty
  folder there, and a destination that cannot be written to now shows as a failed run.
- **`backup`:** on Windows, free space was read wrong when the name of the drive holds a space.
- **macOS (bash 3.2):** a screen that stayed open for a long time could crash, because bash kept a
  file handle open for every list it read. They are now closed as you go.
- **macOS (bash 3.2):** `disk` and `db` printed `bad array subscript` where they rank the largest items.
- `docker stop` and `docker restart` from the command line asked nothing on a production machine. They need
  `--yes --confirm HOSTNAME` there now; elsewhere nothing changes.
- `firewall` on nftables: new outgoing rules could go to a nat chain, Docker's for example.
- `firewall`: editing or deleting an iptables rule stops when the rules have changed since the list
  was read, instead of hitting the rule that has the number now.
- `map`: a Docker port that `DOCKER-USER` stops is no longer shown as reachable.
- `nginx enable`, `disable` and `t` no longer leave a change in place when the config test fails.
- `nginx`: a reload that nginx refuses, for example because the port is taken, is no longer reported
  as done after a change.
- On Alpine and other BusyBox systems, tools that show a difference before they write a system file
  showed nothing.
- **`ssl`:** a new certificate through acme.sh 3.1.8 failed on the form's default key: that version
  refuses `ec-256` without `--force`. The default for acme.sh is now `ec-384`, picking 256 passes
  `--force`, and changing the domains of a certificate keeps the curve it has instead of going back
  to 256.
- **`nginx`:** `R` and `reload` said "reloaded" when nginx passed the config test but refused the
  config at the reload (a port that is taken, for example) and went on with the old one. They now
  wait for the new workers, say what nginx refused, and exit 1.
- **`db`:** an index that backs an exclusion constraint or the replica identity was marked "never used".
- **`db`:** `K` names the session by its start time too, so a process number that was given to another session
  in the meantime ends nobody.
- **`db`:** a copy of the folder outside the toolbox printed "command not found" before its list.
- **`db --check`:** every replication channel of MySQL and MariaDB is judged, also the named ones.
- `health --trust` and `T`: a command with escape sequences in `custom.conf` could draw over
  the list you confirm. They are shown as `?`.
- `system`, `storage`, `security`: adding a line to a file that only root can read
  (`/etc/fstab`, sysctl, limits, sshd, fail2ban) could drop its other lines when the tool ran
  as a user with sudo. It is read as root now, and nothing is written when that fails.
- As root the toolbox changes a system file only where nobody but root controls the way to
  it, else it says who does: a link planted there could lead to any file.
- Backups of system files are readable only by their owner, keep the mode and owner of the
  file and give them back when a removed file is restored. A backup that cannot be read is
  refused.
- A mounted file keeps its old text when the disk is full, and a tool ended by a signal
  leaves no helper process behind.

## [1.4.0] — 2026-12-30

Also holds what 1.3.6 and 1.3.7 brought.

### Added

- **`map`**, a new tool: how the machine is wired, from the domain over nginx and the port
  to the container or service and its database. It lists what leads nowhere: a site whose
  target nobody listens on, a port open to the network with nothing in front, a
  certificate no site uses, a database without a backup job, a name that resolves
  elsewhere. `map --check` for cron, `map --dot` for a Graphviz diagram.
- **`toolbox find TEXT`** searches the lists of every tool at once: a port, a domain, a
  user. In the toolbox press `f`; `Enter` opens the tool with that search.
- **`toolbox report`** describes the whole machine as Markdown, one HTML page or JSON, with
  secrets masked. `report --accept` keeps the state as the baseline and `report --diff`
  says what was added, removed or changed since: a port, a firewall rule, an account, a
  job. `health` has the check `drift` for it (`a` accepts the changes).
- `nginx --list --json` has the tables `servers` (one row per server block) and `upstreams`.
- **`metrics`**, a new tool: CPU, memory, volumes, disks and network over a day, a
  week and a month, "volume full in N days", and what was running at 03:12. Cron or
  Task Scheduler records one sample a minute; export as CSV or for Prometheus.
  `health` shows the forecast next to the disk space, `w` in `proc` looks back.
- **`security`**, a new tool: a hardening score with the evidence behind it, bans
  (fail2ban, CrowdSec), sshd settings against a baseline, SELinux / AppArmor denials,
  SUID and world-writable files, and audit rules. Fix one finding at a time; an sshd
  change is refused when you could not log in again, and undoes itself unless kept.
  `users`: `i` on the logins sheet bans the address.
- **`storage`**, a new tool: disks and their SMART health, RAID (md, ZFS, btrfs,
  Storage Spaces), LVM, mounts and `/etc/fstab`, live I/O and network shares. Mount,
  edit fstab safely, extend a volume, take a snapshot, start a scrub or a self-test.
- **`system`**, a new tool: hostname, time zone and NTP, kernel values, limits, swap,
  hardware and sensors, and restarts. A network value of the kernel undoes itself
  unless you keep it.
- **`updates`**, a new tool: pending updates of apt, dnf, yum, apk, pacman, zypper,
  brew, winget, scoop and choco, security updates first. Upgrade one, all or
  security only, hold packages, see the history, and whether a restart waits.
- **`fleet`**, a new tool: the health of all your machines over SSH on one sheet,
  with tags and notes, `fleet --check` for cron, and `Enter` to open the toolbox
  there. `toolbox @tag:web disk --check` reaches every host with a tag.
- **Remote mode.** `toolbox @host docker` runs any tool on a machine you can ssh
  to, with nothing installed there: only program files are copied, never settings
  or data. `@a,b,c` with `--list` or `--check` asks several at once, `@` in the
  toolbox opens another machine, `@host --clean` removes the copy.
- **Actions from scripts.** `toolbox services restart nginx`: 17 tools (services,
  docker, nginx, ssl, backup, cron, firewall, hosts, users, ssh, vpn, db, updates, system,
  storage, security, metrics) run
  their main actions without the screen, with the same safety checks. `--yes` and
  `--confirm NAME` answer the questions, `--dry-run` shows the command, and the
  exit code is the command's. The list is in the user guide.
- **Dry run and read-only mode.** `toolbox --dry-run` (before or after any
  command) shows and logs each change without making it; `--read-only`, or
  `readonly=1` in `settings.conf`, refuses changes. Works in all 30 tools, in
  `backup --run` and in `install`, `uninstall`, `update` and `notify`.
- **Notify channels in the toolbox settings** (`s`, the `Notify` row): list,
  add, test and remove them without the command line.
- **`check-gate.sh`** fails when a tool changes something without asking the
  dry-run gate. `check.sh` runs it.
- **JSON output.** `toolbox <tool> --list --json` prints a tool's facts as one
  JSON object, in all 30 tools; `toolbox list --json` lists the tools, and
  `health` takes `--json` with `--check` and `--report` too.
- **Action log.** The commands the toolbox runs to change something are kept in
  `actions.log`, with secrets masked: `toolbox log [N]`, or `L` in the toolbox
  screen. `TOOLBOX_NO_LOG=1` turns it off.
- **Tab completion** for bash and zsh. `toolbox install` sets it up (run it
  again on an existing install); `toolbox completion bash|zsh` prints the line.
- **`--check` in 21 tools** for cron and monitoring: prints only problems and
  exits 0 ok, 1 warning, 2 critical or 3 unknown. Takes names, `--quiet`,
  `--json` and `--notify CHANNEL`. The thresholds are in the user guide. Tools
  with nothing to check now exit 3 for `--check` (they printed the list).
- **`db --check`** also reports replication that stopped or lags, and sessions
  waiting long for a lock (Postgres, MySQL / MariaDB; Redis: replication only).
- **`cron`: `H` records a job's last run** (exit code, duration, when) in the
  details, in `--json` and in `--check`. `--check` also reports timers and
  Windows tasks whose last run failed.
- **`doctor` prints the install command** for what is missing.
- The health notify hook is picked from your channels instead of typed.
- The action log also records file edits, cache and snapshot deletions, agent
  installs and database statements that change data.
- **Production machines.** `prod=` host patterns in `settings.conf` mark a
  machine: a red `PROD` in every header, and a yes needs the host's name typed.
- **Notifications.** `toolbox notify` keeps channels (ntfy, Slack, Discord,
  Teams, webhook, mail, a command), tests them and sends to them. `health`'s
  notify hook takes `@NAME` to use one.
- **`toolbox doctor`** shows which programs each tool needs and which are
  missing on this machine.
- **`disk --list` no longer waits on a huge cache.** Each cache gets
  `DISK_TMO` seconds to be measured (default 60, `0` = no limit); one that
  takes longer shows `timeout` instead of a size. The TUI is unchanged.
- **`runners`: the runner under each job.** Every row of the JOBS sheet
  shows its runner's name as a dim second line (one line per job when the
  list area is under 6 lines).
- **`hosts`: `U` restores the selected backup**, as in `cron`, `backup`, `db`
  and `firewall`. `Enter` still does.
- **`agents`: `d` uninstalls**, as "remove" does in every other tool. `u`
  still works.
- **`check-keys.sh`** fails when a tool binds a key twice or binds one the
  shared key map takes first; `check.sh` runs it.
- **Lists: column headings and more columns.** Every tool except `agents`
  names its columns in the rule above the list and uses the free width of a
  wide terminal for facts that were only in the details: a container's image
  and ports, a service's memory, pid and restarts, a backup job's last and
  next run, a certificate's names and renewal, a file's age and folder, and
  so on.
- **Lists: sort by any column.** `=` sorts by the next column, `,` reverses,
  or click a heading. Sizes, durations, dates and versions sort by value;
  groups and trees stay together. `S` in `proc` and `git` still works.

### Changed

- **`health`: security updates on Fedora, RHEL and Rocky count packages**, not
  advisories, so the number is lower than before (30 became 23 on one host) and can
  fall under your critical threshold. Security is unknown, not 0, when the
  repositories publish no advisories. openSUSE now gets real numbers.
- **An unknown word or option after a tool's name is an error (exit 2).** Before,
  `toolbox docker restart web` printed the list and exited 0. `health` now exits 2
  for one too, except with `--check` (3, as before).
- **`health` asks the tools.** Backups, certificates, Docker and scheduled jobs
  now get the state that `toolbox <tool> --check` gives. A weekly backup no
  longer warns after 48 hours, a late one is critical, and so are a restarting
  container, a stopped Docker engine and a stopped cron service. Failed crontab
  jobs and certificates that nothing renews are found too. Your own thresholds
  and mutes still count.
- **The same task has the same key in every tool** (DESIGN.md §6). The old keys
  are gone, or do what the table there says:

  | Tool     | Task                       | Was       | Now       |
  | -------- | -------------------------- | --------- | --------- |
  | `vpn`    | copy a key or address      | `c`       | `y`       |
  | `net`    | flush the DNS cache        | `D`       | `F`       |
  | `users`  | set password / must change | `w` / `P` | `P` / `W` |
  | `git`    | new branch, stash, tag     | `n`       | `i`       |
  | `git`    | rename a branch            | `N`       | `n`       |
  | `git`    | prune gone branches        | `x`       | `c`       |
  | `git`    | fetch one remote           | `F`, `x`  | `F`       |
  | `cron`   | run now                    | `x`       | `R`       |
  | `backup` | apply retention            | `x`       | `c`       |
  | `health` | test the notify hook       | `x`       | `T`       |

- **`logs` shows `L` for "follow"** like the other tools; `f` still works.
- **Lists: values are no longer cut to 7 or 10 cells.** From about 100
  terminal columns the status and value columns of every sheet tool grow to
  fit what they show (up to 16 cells). Narrower terminals are unchanged.

- **`check-frames.sh`: targets are checked in parallel.** One per CPU by
  default, `--jobs=N` to change it. `check.sh` shows each target's result as
  it finishes, and a CI check job now times out after 25 minutes (was 15).
- **Changelog: one section per release.** The entries of v1.2.1 to v1.3.5
  moved from `[Unreleased]` into dated sections (text unchanged; `[1.2.1]`
  also holds what came before that tag, back to 1.1).

### Fixed

- `firewall`: the first `deny` on a machine without any nftables or iptables rules now
  asks before it cuts your SSH session, like every later one.
- `firewall` and `vpn` assume the worst when a session came in over SSH but `sudo` or `su`
  hides from where: they ask for the port or the name.
- `firewall` asks in more cases that can cut your SSH session: a ufw rule that replaces
  the allow, IPv6 policies, firewalld zones and rules that only exist until a reload,
  outgoing policies, and starting the nftables service.
- `vpn` asks before a tunnel goes up, or an edited one is applied, when that can take the
  way back to your SSH session, and sees that a session came through the tunnel also when
  it was opened to another address of the server.
- `firewall`: a rule with a condition the tool does not know (a source port, a set, a
  negation) no longer counts as "accepts everything" when it judges whether you stay
  connected; the lists say "unknown" for it. The guard also sees IPv6 sessions with
  `IPV6=no` in ufw, Windows rules that share a name, and every sshd port. Without root it
  no longer says "the firewall is off".
- `firewall`: the automatic undo is tested before the change. On an nftables host whose
  rules cannot be loaded again it used to fail silently; now the change is refused
  (`FW_BACKEND=iptables` works there). Backups and the rules saved for boot get the same test.
- `firewall`: editing an iptables rule keeps it above the final DROP, where it still works,
  and changes the rule's own IP family only.
- `firewall`: jumps to other chains, interfaces, connection states, combined sets
  (`ip saddr . tcp dport`) and Windows ranges are followed when the tool judges whether you
  stay connected or a port is open. `--check` can say "unknown" (3) where it guessed before.
- `firewall`: rules can be added and deleted again in an nftables table that has a named set.
- `cron` and `db` no longer leave an empty folder in `/tmp` after `--list` and `--check`.
- `sudo`, `su` and `doas` no longer hide the SSH session from the lockout guards
  of firewall, vpn, services, ports and users.
- `backup --verify JOB SNAPSHOT` takes the name `--list` shows, and a wrong name is
  no longer recorded as a damaged snapshot.
- **`check-frames.sh` parallel workers no longer claim the same target.**
  The target claim used `mkdir`, which Ubuntu 26.04's coreutils can let two
  workers succeed at once; the duplicate runs corrupted each other's frame
  stream. It now claims with an atomic noclobber redirection.
- **`backup` cannot start the same job twice at once.** Its runner lock also
  used `mkdir`, which Ubuntu 26.04's coreutils can let two processes acquire;
  it is now an append-ordered pid log cleared on unlock, with legacy lock
  directories still honoured while their pid lives.
- **Docker Images, nginx Logs and ssl Certs details no longer print bash
  errors into the screen on stock macOS bash 3.2.** Their ranking of the
  largest images/logs and soonest certificates tested a sentinel with
  `((top < 0 || arr[k] > arr[top]))`; bash 3.2 evaluates `arr[-1]` anyway,
  so `bad array subscript` landed mid-frame and garbled the rows when
  switching to those sheets. The sentinel is now tested first, as in `env`.
- **`env` PATH details no longer jump around when moving the selection**,
  and detail panes no longer clip bar glyphs under a plain `C` locale:
  the shadowing examples are capped at two wrapped lines (`(+n more)`
  shows the rest), the shared UI switches to a UTF-8 locale at startup
  when the inherited one is not multibyte, and the PATH ranking no
  longer prints bash errors into the screen on stock macOS bash 3.2.
- Commands with a time limit could run on past it where `ps` is missing or is
  busybox's (small containers, Alpine).
- `health` no longer counts its own scheduled check as a failed task.
- `cron` no longer calls the daemon stopped on systems without `ps`.
- **Four shortcuts that never ran.** `services`: start at boot was `b`, which
  leaves the tool inside the toolbox; it is `A`. `runners`: GitHub's record of
  a job was `o`, the same as `Enter`; it is `O`. `git`: search history was
  `G` (last row) and is `f`; update submodules was a second `Y` and is `m`.
  The `disk` help no longer lists `S` sort and `M`, which did nothing.
- **`wsl`: the Win-KeX desktop can be opened.** On the KALI sheet `w` opens it
  in its own window (and still installs Win-KeX when it is missing). Sessions
  moved from `s`, which always opened Settings, to `S`, with new status and
  kill actions. Win-KeX now runs as the distro's real default user instead of
  root when `wsl.conf` names none, running sessions show under the right
  mode, a failed stop is no longer reported as stopped, password prompts work
  in Git Bash windows, and the Win-KeX version and low-disk sizes are shown.
- **`users`: the KEYS details no longer end with another key's state** when
  the account has more than one key.
- **Lists say "1 user", not "1 users"** (also hits, rows, names, fails, jobs,
  rules and tunnels), and a docker network's `internal` reads yes or no.

### Security

- The action log hides more forms of a password: `mysql -pX`, `sshpass -p X`,
  `redis-cli -a X`, `curl --user=u:X`, mount options, connection strings, JSON, headers
  without a space, Telegram bot addresses.
- **`db`, `backup`: temp files inside a database container get a random
  name** (`mktemp`), not `/tmp/.dbtool.<pid>` or a fixed name that another
  process in the container could plant as a link first. Images without
  `mktemp` keep the old name.

## [1.3.5] — 2026-12-21

### Added

- **`runners`: job details from the worker logs.** The JOBS sheet shows
  each job with its repository and how long it took (`--list` gains TOOK
  and REPO). The detail pane adds the workflow, run number and attempt,
  branch or pull-request head and base, commit, event, actor and the run's
  link, plus set-up time, steps with a bar per step (failed, skipped,
  slowest), the worker's exit code, the checkout's size, live process
  count, memory and CPU while the job runs, and average, longest and
  success rate for that job on the runner. Everything is read locally, in
  the background after the scan; GitHub is not contacted.
- **`runners`: a job's record on GitHub and current CPU.** `o` on a job
  asks GitHub for that run's job list: how long the job waited from created
  to started, its labels and link, and GitHub's step times (with "Set up
  job" and "Complete job"). A running job's CPU % is now measured over one
  second on Linux and Windows instead of a lifetime average (Windows had
  none).
- **Update badge in every header.** While a newer release exists, every
  tool's header shows `↑ vX.Y.Z` next to the version, until you update
  (dismissing the popup does not hide it). Tools only read the toolbox's
  cached result once at startup, so they never wait on the network.
- **`wsl`: Kali Linux support (Windows).** Sheet 04 manages a Kali distro:
  install (`wsl --install -d kali-linux`), set its default user, create its
  first user, install/uninstall `kali-win-kex`, manage Win-KeX sessions
  (window/seamless/enhanced, as the Kali user or root), add/update a
  Windows Terminal Win-KeX profile per mode (`p`, `kex --wtstart -s`) and
  remove it again (`P`); settings.json is backed up first and every other
  profile is left as it was; a Kali rootfs imports with `I` and `Enter` then
  creates its first user; unregistering Kali offers to delete its cached
  images and Windows Terminal profiles and reports any leftover files; and `--list` now prints a Kali section (verdict,
  version, user, kex).

### Changed

- **One theme for every tool.** Accent, colours and layout now live in the
  toolbox's root `settings.conf`, so a change made with `s` in any tool
  (or the toolbox menu) applies to all of them. Before, each tool kept its
  own file, so one tool could show green on one machine and orange on
  another. Old per-tool `settings.conf` files are ignored. A tool whose
  folder runs outside the toolbox still uses its own file;
  `TOOLBOX_THEME_FILE` overrides the path. Returning from a tool opened in
  the toolbox (or from another tool) picks up a theme changed there.
- **`toolbox update` is quieter.** On a terminal the fetch and the
  fast-forward (or `--force` reset) run behind the shared spinner, and a
  successful update no longer lists every commit it applied — it prints
  only `Updated to <version>. Restart the toolbox to use it.` A failure
  still shows git's own output, scripted (non-TTY) runs keep the plain
  `fetching`/`updating` lines, and `update --check` still previews up to
  ten commits.

### Fixed

- **Overlay boxes keep one background and no longer flicker.** Settings,
  help and the update popup lost their navy surface after each color reset
  inside a line, and every key press painted the screen under the box before
  the box itself, so the box seemed to close and reopen. Each box row is now
  merged into the screen row it covers and written once.

## [1.3.4] — 2026-12-19

### Added

- **Update-available popup in the toolbox.** Opening `toolbox` checks the
  remote at most once a day in the background; when a newer `vX.Y.Z`
  release exists, a popup shows it (any key dismisses and snoozes that
  version on the build that dismissed it, so an older checkout still sees
  the release). `U` checks on demand; `TOOLBOX_NO_UPDATE_CHECK=1`
  disables the automatic check.
- **`git`: tags, history and remotes (Repos sheets 05–07).** The Tags
  sheet lists every tag (annotated or lightweight, marked when it points
  at HEAD) with create (lightweight, or annotated with the message in your
  editor), name-typed local delete, and background push of one tag or all
  tags — never forced. History lists recent commits with decorations and
  a show view; Remotes lists each remote's masked fetch/push URLs and
  tracking-branch count. Fetch keeps git's default tag-following.
- **`git`: push from Repos.** `p` on Repos/Branches pushes the current
  branch in the background (marks included), confirming branch, remote
  and ahead count first and setting the upstream when there is none.
  Uncommitted changes stay behind, a non-fast-forward push is refused
  with git's message, and force push is never offered.
- **`git`: commit and amend from Repos.** `C` on Changes commits the
  staged files with a message from your editor (hooks run visibly, no
  `--no-verify` shortcut); `A` amends HEAD behind a typed `amend` and
  refuses when HEAD is detached or already pushed.
- **`git`: manage remotes from Repos.** On Remotes: add, rename, edit
  fetch/push URLs (masked credential URLs are refused), delete (name
  typed), fetch just one remote, and push the current branch to the
  selected remote. `D` deletes a branch or tag on its remote (name
  typed) while the local copy stays.
- **`git`: history searches.** `H` shows a file's history and `B` its
  blame from Changes; `G` on History searches all commits for a text
  (`log -S`) in the pager.
- **`git`: merge, rebase, pick and revert from Repos.** Merge or rebase
  a branch (rebasing a pushed branch is refused), cherry-pick or revert
  any commit in History, abort a stopped operation with `X`, create and
  rename branches, and check out a remote branch as a new tracking
  local — all behind typed confirmations where history is rewritten.
- **`git`: worktrees, submodules and cleanup (finishing G1).** Worktrees
  list in the Repos detail pane with add/remove/prune (`W`), submodules
  list and update with `Y`, untracked cleanup behind a typed `clean`
  preview contract (`c`), gc/object-count/reflog-expire housekeeping
  (`K`), stash creation from Stashes, clone options (depth, branch,
  single-branch, submodules) and new-repository init in the add menu.

### Fixed

- **`services` now asks before restarting a core service.** Restarting a unit
  in its `CRITICAL` list (dbus, journald, networking, sshd, …) ran with no
  warning; it now asks first like stop/mask/disable, and an sshd restart runs
  `sshd -t` first when sshd is found.

## [1.3.3] — 2026-12-18

### Added

- **`db`: search engines.** Elasticsearch, OpenSearch, Typesense and
  Meilisearch, grouped under their own heading on servers. Browse indexes,
  fields and documents (filter, order, count); manage indexes (create,
  drop, refresh, force-merge, replicas, reindex, clone, aliases), single
  documents and delete-by-query; export and import JSONL; templates,
  pipelines, lifecycle policies, synonyms and the rest of each engine's
  objects; snapshots, dumps and restores; tasks; users, roles and API
  keys; and raw `METHOD /path` requests in the query runner. Everything
  goes through `curl` with TLS verified; deletes want the name typed, and
  read-only mode covers them too.

### Fixed

- **`users`: sudo rules for other hosts no longer count.** A rule such as
  `bob db1 = (ALL) ALL` made bob an admin on every machine, so the last-admin
  guard could let the real last admin go. Host names, full names, wildcards,
  `Host_Alias` and `!` are now matched like sudo does; an IP, network or
  netgroup shows `sudo?` and does not count as an admin.
- **`users` on macOS: disabled accounts and failed logins.** A disabled
  account (`pwpolicy -disableuser`) now shows as disabled, no longer counts
  as an admin who can log in, and <kbd>t</kbd> enables it. <kbd>S</kbd> also
  reads the last day of failed SSH logins from the unified log.

## [1.3.2] — 2026-12-17

### Added

- **`vpn`: WireGuard and Tailscale.** Tunnels, peers, configs and the system
  around them on Linux, macOS and Windows. Bring a tunnel up or down, add a
  peer (the next free address, its keys and a client config shown once),
  edit and apply a config without dropping the tunnel, rotate a key,
  remove a peer, ping, and pick a Tailscale exit node. Private and
  preshared keys are never shown or passed as arguments, every change
  backs the config up first, and the tunnel or peer your SSH session uses
  wants its name typed.
- **`db`: a query runner.** <kbd>R</kbd> runs SQL or Redis commands on the
  current server and database, typed on one line or written in your editor,
  and shows the result as the engine prints it. A new **queries** sheet
  (<kbd>7</kbd>) keeps saved queries and the last 100 runs: run again, edit,
  save by name, export one `SELECT` to CSV. Reads run at once, changes ask
  first, and `DROP`, `TRUNCATE` or a `DELETE` / `UPDATE` without `WHERE` need
  the database name typed. Reads run under the server's read-only guard, so
  a function that writes is caught and asked about. <kbd>W</kbd> (or
  `DB_READONLY=1`) turns on a read-only mode that the server enforces too. A query that looks like it holds
  a password is never written to the history.
- **`health`: five more security checks.** Weak `authorized_keys` (DSA, short
  RSA), sudo rules without a password or with full rights, accounts with an
  empty password, loose modes on `~/.ssh` and private keys, and fail2ban
  installed but not running. What cannot be read without root is `unknown`,
  never `ok`. Sudo rules follow sudoers' own grammar (aliases, host lists,
  includes), and a rule for a shell, `su` or another way to a root shell counts
  as full sudo. `f` on the overview shows only the security checks.

### Changed

- **A short README.** Each tool's full section moved to
  [docs/tools.md](docs/tools.md), and keys, installer options, update,
  uninstall, settings and troubleshooting to [docs/guide.md](docs/guide.md).
  Added `SECURITY.md`, a pull request template and a Sponsor button
  (`.github/FUNDING.yml`).

## [1.3.1] — 2026-12-16

### Added

- **`O` jumps to the related tool**: ports → firewall or docker, proc → docker,
  docker and services → logs, nginx → ssl. `q` comes back to where you were.
- **Text can be selected and copied.** `Ctrl-T` in any tool, the log viewer, a
  form or a command's output freezes the screen and gives the mouse back to the
  terminal, so a normal drag selects. `Tab` there shows the selected item's
  details alone with long values in full. `Esc` returns.

### Changed

- **`L` opens the log instead of only following it** (docker, nginx, services,
  runners, cron, users, firewall). It starts at the newest line; `f` follows
  live and `Ctrl-C` comes back.

### Fixed

- **`health`: `q` and `Q` work in a tool opened from a finding.** The tool ran as
  if started alone: `q` ended on an extra "press Enter" screen and `Q` did not
  quit the toolbox.
- **A killed tool gives the terminal back.** Ended by a signal while it waited
  for a key, a tool could leave the shell without echo or line editing.
- **Logs, tables and files can be browsed to the end.** A table showed 100 rows
  and a hidden "next" prompt, a log its last 60-500 lines, a file its first
  64 KB. The viewer now reads the next block when you scroll to an edge and
  forgets the ones far away, so a log of any size opens at once. `g` / `G` go to
  the real start and end, `/` searches the whole text, and the footer says where
  you are and whether more follows. This covers `db` rows, `logs`, `docker`,
  `nginx`, `services`, `runners`, `cron`, `users`, `firewall` and `disk`.
- **`cron` and `users` logs are no longer empty for a normal account.** The
  system journal is read through `sudo`, as `services` and `firewall` already
  did. A refused password is asked for once (three tries) and the log is not
  opened.
- **`Esc` on a list clears a search that was kept with `Enter`**, as the empty
  list always said. It worked only while typing. Marks go first, then the
  search, then a running job.
- **db rows no longer repeat or go missing between pages**: they are ordered by
  the primary key. A table without one says that its order is not fixed.
- **Cut lists say so.** `db` tables, objects and Redis keys and `disk` large
  files and duplicates show `+ more` in the footer, and `+` loads further.

### Security

- **`firewall`: presets and restores go through the lockout guard.** Over SSH,
  a preset that would cut the session, and every restore, wants the port typed.
- **`firewall`: "kept" is only said when it is true.** The undo timer runs while
  a slow change is applied, so it could fire with the keep question still open
  and a "y" then reported the undone change as kept. The question now waits
  only for the time left, and a late answer says the change was undone. A
  failed undo is now said in red and left to the timer (it was reported as
  rolled back).
- **`users`: a NOPASSWD rule needs a final yes.** Accounts with only some
  commands are shown as `limited` and no longer count as an admin for the
  last-admin guard, unverified group membership is shown as `sudo?`, and
  `ALL, !bob` no longer makes bob an admin.
- **`db`: the MySQL password file is removed when the client is stopped**, on
  the host and inside containers. Only SIGKILL leaves it behind.
- **`agents`: npm is not retried with `sudo` without asking.**
- **`hosts`: imports are https only**, and curl refuses a redirect to http
  (wget, used when curl is missing, has no portable option for that).
- **`bootstrap.sh`: a download cut off half-way does nothing** instead of
  running the part that arrived.

Fixed earlier:

## [1.3.0] — 2026-12-15

### Changed

- **Actions stay in the app.** New, edit, remove, logs, views and command output
  no longer drop to the plain terminal: every action opens a themed screen with
  input fields, Yes / No dialogs (No by default), hidden password entry, a file
  picker, scrollable command output and a built-in viewer with search (`less`
  is no longer used). Questions that belong together are one-page forms with
  checks, in every tool that creates or edits something: a wrong answer names
  the field to fix instead of cancelling, only the fields that apply are
  shown, and schedules (`cron`, `backup`) preview their next runs. Long lists open in full before a delete is
  confirmed. Shells and editors still get the whole terminal.
- **`users` edits an account on one page.** `e` shows name, shell, home and
  groups together and applies only what changed; it now says so when a change
  failed. `services` `e` on Windows works the same way.

### Fixed

- **runners no longer runs a runner account's files as root.** As root on Linux,
  the list ran each runner's program, and removal and service steps ran its
  scripts, as root, although a job can rewrite them. They now run as the
  folder's owner, without access to root's terminal, or the tool does the step
  itself.
- **firewall no longer widens a rule it cannot edit.** `e` on an ICMP, forward or
  log rule says so instead of offering a form.
- **users asks before it replaces a sudo rule file**, and puts the old file back
  when the new configuration fails its check.
- **`Esc` on a question no longer picks the riskier answer**, as when locking an
  account whose SSH keys would keep working.
- **No more lost key presses.** A key that landed just as the idle wait timed
  out was dropped (about 3% of steady typing).
- **runners creates runners as root.** On a Linux server, `i` as root either
  cancelled or, through `sudo`, unpacked into `/root` a runner whose service
  account could not read it. It now asks for the runner's account (default
  `ghrunner`, created on a yes; joining `docker` is a separate question),
  installs in `/opt/actions-runners` and registers and runs the service as
  that account. `i` can also create several runners at once with one token.
- **runners prints the right token page for an organization.** The link led to
  a 404; it now opens the organization's runner settings, with the click path.
- **No more stuck screens.** Holding an arrow key or spinning the wheel no
  longer leaves a backlog (2 s of `↓` took 5.6-7.6 s to settle, now 2.2 s).
  Cancelling or leaving a scan now stops everything it started; `du`, `find`
  and similar commands used to keep running and slow the machine. `firewall`
  no longer freezes for 4-5 s after each scan (its rules are parsed and
  checked in the background), and `proc`'s live refresh applies about three
  times faster. `docker` no longer re-asks endlessly for a container whose
  details could not be read. A command that hits its time limit is
  now ended with everything it started, and the timer itself leaves no `sleep`
  behind.
- **`Esc` cancels the running job.** A scan stops at once; an action asks for a
  second `Esc`, since it may be half done. After 10 s the status line shows the
  elapsed time and the hint.
- `install` / `uninstall` default to the `toolbox` shim already on `PATH`
  instead of re-guessing a directory, so `toolbox uninstall` also removes a
  command installed into a custom `--bin` folder.

## [1.2.9] — 2026-12-14

### Added

- **Scrollable detail panes with graphs (every sheet tool).** A detail pane
  taller than the screen now scrolls instead of dropping fields from the
  middle: `]` or a click focuses it (`↑`/`↓`, `PgUp`/`PgDn`, `g`/`G`),
  `Esc` / `[` return to the list, `Shift-↑`/`Shift-↓` and the wheel over
  the pane scroll it from anywhere. The caption rule shows `▲ 4-12/31 ▼`,
  the divider a scroll thumb, and lists show up to 40 entries. New detail
  graphs in `lib/tui.sh`: bar charts (`det_bars`), proportion bars
  (`det_stack`), history strips (`det_strip`) and section lines
  (`det_sub`). First tools to use them: `docker` (each image's share and
  the largest images, compose service states, disk usage and reclaimable
  space, CPU / memory history per container across refreshes), `disk`
  (used / free, all volumes, the largest entries in the folder, caches and
  large files with the selection highlighted, kept vs wasted for
  duplicates) and `proc` (memory meters, CPU per process of an app, top
  CPU / memory as bars, process states, the full child list).
  Then every other sheet tool:
  - `nginx`: every listen port, root and proxy target of a site, its
    location count, redirect target and log sizes; which sites write a log
    and the largest logs; site states and http/https as stacks.
  - `ssl`: days left as a ruler on the certificate's own lifetime, the full
    SAN list, issuer, key file and fingerprint, every certificate ranked by
    expiry; DNS providers list their certificates; engines stack theirs by
    expiry and renewal mode.
  - `ssh`: each key a host offers with its type and state, the hosts that
    jump through it, its forwards and live tunnels, options in full;
    known_hosts stacked by line state and key type.
  - `services`: restarts on a looping ruler, memory against the largest
    services, full journal lines, a host-wide state stack, the service a
    timer runs, and on BOOT the unit's share, the boot phases and the
    slowest units.
  - `ports`: connection states as a stack and the busiest remote addresses
    as bars per listener and process, and the other ports the owner listens
    on (a service name no longer shows as a stray remote port).
  - `hosts`: enabled vs disabled names, a group's entries, groups and
    profiles compared by size.
  - `cron`: the next five runs as a timeline (gaps visible) and each sheet's
    jobs, timers and tasks by state.
  - `firewall`: rules by action and per chain or zone, the exposure check
    as a stack, each rule's order and fallback policy, nftables hit
    counters with the rule highlighted, an applied meter for presets.
  - `net`: check history as a latency sparkline and a results strip, HTTP
    timings split into dns / connect / tls / wait / transfer, hop latency
    and per-interface traffic as bars, DNS answers and resolvers in full.
  - `env`: every copy and managed version of a runtime, which PATH entries
    hide or are hidden by the selection (with the hidden names), a PATH
    health stack and the folders with the most programs.
  - `git`: ahead / behind bars, a working-tree stack, full branch and stash
    lists, change kinds and the largest diffs, branch states.
  - `backup`: a run-history strip, a retention meter, a size sparkline, how
    many more snapshots fit at the destination, and snapshot sizes as bars.
  - `db`: the largest databases, schemas, tables and Redis keys as bars,
    sessions against `max_connections`, a table's data / index split and
    Postgres dead-tuple ruler, the full session query, sessions by state.
  - `users`: the user pane grouped into access, password, logins and SSH
    keys, with a password-age ruler, recent sessions and one row per
    authorized key; groups stack their accounts by state; failed logins
    compare the worst sources.
  - `logs`: errors and warnings per hour over the last day as sparklines
    (counted in the existing scan pass), the day's lines by level, live and
    rotated copies as size bars, the largest sources, a top message's
    share, a saved search's last count against its threshold.
  - `health`: a per-run state strip on findings, custom checks and history
    events, each run's worst state and the last run's checks by state, and
    multi-instance checks charted on one scale.
  - `runners`: a job result strip and duration sparkline, the runner folder
    as program vs work with every runner's size, labels in full, the
    scope's runners by state.
  - `wsl`: the host drive split into this `.vhdx`, other and free, every
    `.vhdx` on one scale, a drive meter per distro, and config panes
    grouped by section (their text now cleaned of control characters).
- **New tool `wsl`: WSL Manager (Windows).** Distros (state, version,
  default, the app that manages them), their `.vhdx` disks (size, free
  space on the drive) and `.wslconfig` / `wsl.conf`. Open a shell, start
  or terminate, set the default, `wsl --shutdown`, export to `.tar`
  (written as `.part`, never over a file), import a `.tar`, compact a disk
  (elevated shell; `diskpart`), unregister behind a typed name, edit the
  config. `./cli.sh wsl --list` prints the tables; off Windows it says
  "Windows only" and exits 0.

### Changed

- **CI finishes in minutes.** `.github/workflows/ci.yml` runs
  `check.sh --quick` (the slow `disk`, `logs` and `health --list` runs are
  skipped; `disk --list` alone took over 45 minutes on a Windows host), the
  frame check on Ubuntu only (`--no-frames` on macOS and Windows, where it
  took over 10 minutes), and each check job times out after 15 minutes.

### Fixed

- **runners finds service-installed runners anywhere.** Runners installed as
  systemd services outside `~/actions-runners` (for example
  `/opt/actions-runners/runner-N` from a provisioning script) were not
  listed. The tool now also reads `/etc/systemd/system/actions.runner.*.service`
  and lists each unit's `WorkingDirectory=` folder (`RUNNERS_UNITS` overrides
  the unit folder, for tests).
- **No more silent freezes: slow steps show a busy state first.** Every
  background job now draws its spinner line _before_ it forks (`bg_start`
  marks itself busy while starting and calls `SPIN_DRAW`), so a key press
  answers at once instead of after 0.25–1.2 s on Windows — this covers
  every `quick` action and job starter in all tools. Short foreground
  steps that must not cancel a running job show a `busy_note` toast first
  (clipboard copies, starting ssh-agent, saving health's custom.conf, the
  runners admin check, now asked once per run). `prog_end` no longer forks
  `rm` after every scan (progress files live in the job's temp folder),
  which removes a hitch on each proc/ports auto-refresh. git, runners and
  net now show their step progress bars (the count was started inside the
  job, where the screen never saw it). disk resolves paths without a
  subshell, so moving, cleaning, renaming or deleting marked items no
  longer freezes for seconds; hosts writes a toggle behind the spinner;
  hosts `E`, firewall `B`, db rows and git trust open their screen before
  any fork; the toolbox paints "opening <tool>…" before leaving raw mode
  and keeps the tool's last screen until its own frame is ready.

## [1.2.8] — 2026-12-14

### Added

- **`docker`: graphical container details and a structured inspect screen.**
  The container detail pane now draws CPU and memory as Disk-style meter
  bars (the System sheet's reclaimable space likewise) and, from a
  background per-selection `docker inspect` fetch, shows health, restarts,
  started time, IPs, image id, writable size, memory/CPU limits, restart
  policy, network mode, log driver, privileged/user and detailed mounts.
  Environment variables appear in the pane only as a count; `I` opens a
  scrollable inspect screen (State / Config / Environment with values /
  Labels / Mounts / Networks / Ports / Host / Size), and `v` keeps paging
  the raw `docker inspect` JSON. `--list` is unchanged.
- **`db`: the USERS detail pane shows permissions.** Selecting a user now
  shows a summary in the right pane without leaving the TUI: MySQL/MariaDB
  schema and global privileges (plus a table-level grant count), Postgres
  databases the role can connect to and its per-schema grants in the
  current database, and Redis/Valkey ACL keys/commands/channels.
  Summaries are aggregated per schema/database while scanning (capped by
  construction); `v` still pages the full grants.

### Fixed

- **`db`: every Postgres database lists its own schemas.** DATABASES showed
  only the current database's schemas, so a server with several databases
  never showed the others' schemas without entering each one first. The
  background scan now reads one schema query per connectable database (in
  parallel) and lists each database's schemas under its own row; moving
  the selection to another database — or one of its schemas — switches the
  current database there (MySQL/MariaDB databases and Redis keyspaces
  too), with tables and objects reloading in the background, and schema
  view/drop/dump act in the schema's own database.

## [1.2.7] — 2026-12-13

### Added

- **`check-frames.sh`: the frame-layout sweep is a committed harness.**
  `./check-frames.sh [--quick|--full] [target]` renders every tool's
  fixture states (`frames.sh` next to each entry, and at the root for the
  dispatcher) through the real `render` at the boundary grid
  (40/64/80/120/200 × 8/16/24/50, all three color depths) and fails when
  any frame draws outside its viewport or emits an unknown escape;
  `--full` adds the 40–200 × 8–50 geometry sweep. `check.sh` runs
  `--quick all` (skip with `--no-frames`), so CI checks the layout of
  every screen (on Ubuntu; see "CI finishes in minutes").
- **`check.sh`: every fast check in one command, and CI on Linux, macOS and
  Windows.** `./check.sh` runs `bash -n` over every script, the two
  portability greps (bash 4+ syntax and CRLF), `check-theme.sh`, the
  dispatcher's `list` / `help` / `version` and the unknown-tool exit code,
  every tool's `--help` (at least 5 lines) and `--list` with the exit codes
  each tool documents, and the committed `100755` mode of every script;
  `--quick` skips the slow `--list` runs (disk, logs, health). Every child
  runs with `$BASH`, so `/bin/bash check.sh` proves the stock macOS 3.2 path.
  The new `.github/workflows/ci.yml` runs it on Ubuntu, macOS and Windows Git
  Bash on pull requests targeting `main` and on direct pushes to `main`
  (macOS also with `/bin/bash`); a PR merge landing on `main` is skipped —
  its PR run already checked the code. The release workflow's sanity step
  is now `bash check.sh --quick`.
- **Tool groups in the dispatcher.** `tool.conf` takes an optional
  `group=` (`system`, `network`, `dev`, `data`; missing or unknown means
  `other`): the toolbox TUI gains group tabs beside `ALL` (←/→,
  Tab/Shift-Tab, `h`/`l` or a click; search still spans all groups), the
  details pane shows the group, and `./cli.sh list` gains a `GROUP`
  column. Command names and the alphabetical `ALL` order are unchanged.

### Fixed

- **`fit_to` overflowed rows under a C locale.** After truncating with `…` it
  padded by `${BLANKS:0:$((w - ${#s}))}`; with byte-counted lengths (CI's Git
  Bash has no UTF-8 locale) the length went negative and bash emitted 598
  spaces, so `check-frames.sh --quick` failed on Windows with rows reaching
  column 615. The pad is now set by branch and never negative; output under
  UTF-8 is unchanged.
- **`dl_wrap` no longer glob-expands the text it wraps.** Word splitting
  ran unquoted, so a `*` or `[...]` in outside text (a SQL query in the db
  tool's session pane) expanded against the caller's directory; the
  library now disables globbing while it splits.
- **Variables directly followed by a multibyte character lost their value
  on stock macOS bash 3.2.** `$VAR…` (and `$VAR–`) swallowed the ellipsis
  or dash into the name under a UTF-8 locale, in cron, db, disk, docker,
  health, hosts and proc; every such expansion is now braced.
- **cron: `@reboot` in `cl_sched_info` expanded an empty array.** Zero
  next runs are now joined explicitly, which also keeps `set -u` shells
  alive.

## [1.2.6] — 2026-12-13

### Added

- **`health`: every detail pane explains its numbers with a graphic, and
  the theme gains a Threshold ruler.** The inner pane of all five sheets
  now pairs the value with a shared component from `lib/tui.sh`: a
  percentage finding is a **Meter** bar colored by its own state (the new
  optional code argument; the check's thresholds decide, not the bar's
  75 / 90 levels), a days / hours / count finding is a **Threshold ruler**
  (`──┼──●── 5d`) with the warn and crit limits as ticks, the CHECKS sheet
  shows the same ruler as a threshold scale (`85 / 95`, or the live value
  when the check has exactly one instance), CUSTOM findings get a
  pass/fail sparkline, a HISTORY event draws its value against today's
  limits (`today: warn >= 85 %`), and SCHEDULE rows show elapsed time
  against the interval (`██████░░░ 12m of every 15 min`). `--list`,
  `--check` and `--report` output is unchanged; the ruler appears in
  DESIGN.md §5 for every tool.

## [1.2.5] — 2026-12-12

### Added

- **Determinate progress bar for every background job that can count
  its steps.** A generic `prog_*` protocol in `lib/tui.sh`
  (`prog_begin [TOTAL]` before `bg_start`, `prog_step` per finished
  unit inside the job, `prog_total N` to set the total when it is only
  known there, `prog_poll` on the busy tick, `prog_end` when the job
  is collected) now covers every sheet tool: disk, net, runners, cron,
  db, git, logs, agents, backup, docker and the sheet tools env,
  firewall, hosts, nginx, ports, proc, services, ssh, ssl and users.
  Jobs with no countable steps (a single command) keep the spinner.
- **`health`: the footer shows scan progress.** While a scan runs, the busy
  line gains a bar and a percent (`running the checks… ████░░░░░░ 42 %`)
  counting the probes that have finished, so the roughly minute-long
  Windows scan reads as progress instead of a hang. The count is read from
  the collector's own capture files on the busy tick — builtins only, no
  extra processes on the render path. Generic `BUSY_PCT` support also works
  for any sheet tool that can count its job's steps (DESIGN.md §5); tools
  that cannot keep the plain spinner.

### Changed

- **A busy tick repaints only the footer status line.** While a background
  job runs, a spinner tick rewrites just that line (`sheet_spin_draw` in
  `lib/tui.sh`, `agents_spin_draw` in the agents tool) instead of the
  whole frame; the frame above it does not redraw. Frames stay
  byte-identical. `trace_progress` in the net tool documents why its
  whole-file re-read is bounded by the trace hop cap and left as is.

### Fixed

- **`health`: a scan no longer looks stuck.** Findings stream in as each
  probe finishes instead of arriving all at once after the slowest one —
  on a busy Windows host the fast checks (time sync, firewall, scheduled
  jobs) now appear within about a second while the PowerShell probe is
  still running, instead of the sheet sitting at 99 % until it ends. The
  footer progress bar is unchanged; the foreground `--list` / `--check`
  output is identical.
- **`disk`: start-up no longer measures every cache, and a long measurement
  no longer glitches the list.** Opening the tool measured every cache path
  (including `%TEMP%`, 30 s+ on Windows) before the first frame; now only the
  volumes are scanned at start, and the caches are measured in the background
  when the CACHES sheet is opened (again on `R`/`r`, after a clean, or when an
  interrupted job is queued again), one path per `du`, so sizes fill in entry
  by entry. The progress reader re-read the whole job file from byte 0 every
  tick and parsed a half-written last line, which cost O(n²) reads and left a
  truncated row on screen; it now reads only what was appended (a persistent
  file position) and carries a partial line to the next tick. `--list` still
  measures everything in the foreground.

## [1.2.4] — 2026-12-11

### Added

- **`runners`: GitHub Actions self-hosted runners (`RUN-021`).** Create a
  runner in one flow — repository or organization, name, labels, group,
  ephemeral — with the newest runner release downloaded and checked against
  its published SHA-256, registered, and installed as a service (systemd,
  launchd, a Windows service from an elevated shell) or started in the
  background. Sheets for the runners on this machine (start/stop, restart,
  service on/off, follow logs, `.env`, labels, clean the work folder,
  remove), the registrations GitHub has for the same repositories and
  organizations (delete a leftover one), recent jobs with their logs, and
  setup. Tokens come from `gh` or `GH_TOKEN`, or are pasted; they are never
  stored and reach the runner through the environment, not a command line.
  Nothing contacts GitHub until sheet 02 is opened or an action needs it.
  Verified with a stub runner package and stub `gh` / `curl` in a Linux
  container (64 action checks) and on Windows Git Bash; **not** verified
  against GitHub itself: no real runner was downloaded or registered.
- **`logs`: a Logs Manager (`LOG-019`).** One list for log files (rotated
  copies folded in, `.gz`/`.bz2`/`.xz`/`.zst` read on the fly), journald
  units, docker containers, Windows event log channels and the macOS
  unified log, plus your own watched files and folders (`i`). `Enter`
  views, `f` follows, `F` searches the marked sources by text or regex,
  time window (`1h`, `today`, `2026-12-10 10:00..11:00`) and severity, `D`
  exports a window to a file. The **errors** sheet counts errors and
  warnings of the last hour and day per source in one background pass and
  lists the most repeated messages with numbers collapsed. The **space**
  sheet shows what the logs cost (rotated copies, logrotate rules, journald
  limits, containers without `max-size`) and cleans up behind
  confirmations: `x` empty in place, `d` delete rotated copies older than N
  days, `z` compress, `R` force logrotate, `c` journal vacuum. Searches can
  be saved with a threshold: `toolbox logs --check NAME` prints the count
  and exits 1 when it is over, for cron or monitoring. Root-only logs are
  read through `sudo` only after `S`; changes are refused outside the log
  folders and on symlinks; control characters in log lines never reach the
  terminal. Verified on Windows Git Bash (real event log, read-only),
  Debian (mawk, a real journald, logrotate, sudo) and Alpine (busybox);
  the macOS backend only against recorded-format fixtures.
- **health** (`HLT-020`): a new Health tool — one status sheet for the
  machine. About two dozen read-only checks (load, memory, swap, disk and
  inodes, mounts, failed services, zombies, top processes, time sync,
  updates, reboot, uptime, TLS certificates, firewall, sshd, risky ports,
  Docker, backup results, failed timers / tasks, failed logins, expiring
  accounts; DNS and outbound only with network checks on) on Linux, macOS
  and Windows; thresholds, per-volume overrides and mutes in
  `checks.conf`; custom command / HTTP / TCP / TLS checks that only run
  from a confirmed `custom.conf`; a history with sparklines and state
  changes; `--check` (exit 0 / 1 / 2) for cron, `--report [--md]`, and a
  scheduled check with a notify hook through `lib/sched.sh`. `Enter` on a
  finding opens the tool that owns it.

### Changed

- **`ssl`: optional "more options" step in the request wizard (`i`, `E`).**
  After the staging question (still default no, so a request is a production
  certificate unless you say otherwise) `y` asks for the account e-mail, the
  key size or curve, a certbot certificate name, the DNS wait for the API
  method, an acme.sh DNS alias domain and a preferred chain; Enter skips the
  step and the request is exactly what it was. Checked with stub `certbot`
  and `acme.sh` (argv for both engines, bad e-mail and key size refused);
  the DNS-wait flag and a real request were not run.
- **Repos: a `?` after ahead/behind** (`=?`, `-3?`) in the table and
  `--list` when the last fetch is over a month old or there was none.
- README: the `env` examples render as a code block again (two zero-width
  spaces broke the fence).

### Security

Fixes from a source check of an outside audit (2026-12-11). Verified on
Windows Git Bash with scratch files and throwaway processes only; not run
on macOS or Linux.

The items that audit left open (2026-12-16), tested with stubs on Git Bash and,
for `firewall`, `users`, `db` and `bootstrap.sh`, on bash 3.2 in a container;
not run on a Mac or against a live firewall, sudo or MySQL:

- **`uninstall` asks before it deletes the install folder.** It names the
  folder (and says when it is a git checkout) and wants `y`; without a
  terminal the folder is kept unless `--yes` is given. The folder is also
  only considered when the launcher that started the command points at this
  very folder — `TOOLBOX_SHIM` is inherited by shells opened from a toolbox
  session, so another checkout could be taken for the install. Before, a
  `./cli.sh install` from a clone you work in followed by `toolbox
uninstall` removed the clone without a question.
- **PATH block removal** leaves a profile alone when the block's end
  marker is missing (it used to drop everything below the start marker)
  and writes the file in place, so a symlinked profile stays a link.
- **`disk`: the delete guard ignores case on Windows and macOS.**
  `/c/windows/System32`, `/c/users/<you>/.ssh` or the toolbox folder typed
  in another case passed the guard (`cd -P` keeps the typed case). The
  cache-cleaning guard got the same rule, and a folder that holds a mount
  point is refused (`rm -rf` does not stop at a filesystem boundary).
- **`proc`, `ports`: a signal only goes to the process you saw.** The
  table is as old as the last scan and a pid can be reused: before a
  signal the pid's current name is compared with the listed one
  (`pk_keep_same`, `lib/procs.sh`), and across the "Force it (KILL)?"
  question the start time is compared (`pk_stamp`; on Windows the image
  name), so a pid that became another program is left alone. `proc`'s
  background pause and renice check too. `systemd-journald` now gets the
  typed-pid guard on Linux (its 15-character name never matched the list).
- **`services`: a SysV script made by the tool stops only what it
  started.** It keeps the process's start time beside the pid
  (`/run/<name>.start`) and checks it before every signal; a stale pid file
  no longer gets an unrelated process killed (as root, with `kill -9`).
  Scripts made earlier keep the old behaviour until recreated.
- **`backup`: "destination inside the source" is checked on resolved
  paths** (symlinks, `..`, and case on Windows/macOS), in the runner and in
  the restore guard. An interrupted run removes its unfinished `.part` and
  temp files.
- **`env`: a folder whose name holds `"`, a backtick, `\`, `$` or `:` is
  refused for the block's PATH line** — it would break the profile or run
  as code in every new shell.
- **Control characters in names are drawn as `?` in every sheet tool.**
  List names, status and aux cells, detail values and wrapped text go
  through `ctl_clean` (`lib/tui.sh`), so an escape sequence in a process
  name, folder name, key comment or config line cannot move the cursor or
  fake a prompt. Only the disk tool did this before. Not covered: the
  hosts tool's bulk-copied rows.
- **`nginx`: enable / disable by rename refuses when the other name
  already exists** instead of overwriting that file.
- **`firewall`: the rollback timer logs a failed restore as
  `ROLLBACK FAILED`**, not as "rolled back".

## [1.2.3] — 2026-12-09

### Added

- **`disk`: a file manager (sheet 06 FILES).** Browse any folder without
  waiting for sizes (one `ls`, folders first, sort by name / size / date /
  type with `S`, hidden entries on `.`), mark entries with `Space`, and
  manage them: `i` new folder or file, `n` rename, `e` edit, `C`
  duplicate, `y` / `m` / `P` copy, cut and paste (keep both, overwrite a
  file, merge a folder or skip on a name clash; a folder is never pasted
  into itself; copies show their progress and Ctrl-C stops one), `d` delete (trash first), `A` chmod, `z` / `Z` pack and
  unpack `.tar.gz`, `.tar`, `.zip` (`zip`/`unzip`, else bsdtar — Windows'
  `tar.exe`) and `.gz`, `O` open with its app, `Y` copy the path. Owners
  show by name and Windows hidden files stay hidden until `.`. Names with
  line breaks, control or (on busybox) non-ASCII characters are listed
  correctly on EXPLORE, FILES, LARGE and DUPES. Moves, renames and deletes pass the same guard as EXPLORE
  (never `/`, `~`, mount points, system folders or the toolbox). New on
  EXPLORE too: `B` bookmarks the folder (`bookmarks.conf`, git-ignored)
  and `J` lists bookmarks by number; `M` opens the same folder on the
  other sheet.
- **Sideways scroll in every sheet tool's list.** Names too long for the
  left pane used to end in `…` with no way to read the rest there. `>` and
  `<` (also `Shift-→`/`Shift-←` and a sideways mouse wheel or Shift + wheel)
  now scroll the name column 8 cells at a time, up to the longest name on
  screen; a scrolled name starts with `…`, short names and the status and
  size columns stay where they are. Switching sheets or searching resets it.
- **`nginx`: `I` (import) lists files to pick from.** Instead of asking for
  a path, it shows the folders and files of the folder the toolbox was
  opened in, numbered (`*.conf` first): a number opens a folder or picks
  the file, `0` goes up, `/text` filters, `.` shows hidden entries, `n`/`p`
  page. Typing or pasting a path still works. The picker is the shared
  `pick_file` in `lib/tui.sh`, for any tool that needs a file.
- **`git` (Repos): the folder you open the toolbox in is scanned.** No
  `roots.conf` needed: the current folder is searched for repositories
  every time (3 levels deep), and when you stand inside a repository its
  top folder is used, so that repository is always listed. It is not
  saved; `i` can still add the folder to `roots.conf`. Skipped for `/` and
  drive roots; `GIT_TOOL_HERE=0` turns it off.

### Changed

- **`ssl` is now a Let's Encrypt manager, with acme.sh beside certbot and
  automatic wildcards from DNS API keys.** New **dns** sheet: save a
  provider's API key once (GoDaddy, Cloudflare, DigitalOcean, Route 53,
  Namecheap, Linode, OVH, Porkbun, NameSilo, Vultr, DuckDNS, or any other
  acme.sh DNS API by name) and request `*.example.com` with method `api`; the
  engine adds the TXT record itself and renews on its own. `T` tests a
  GoDaddy or Cloudflare key and explains GoDaddy's 403 (its API is closed to
  some accounts). Keys are typed without echo, stored only where the engines
  read them (`~/.acme.sh/account.conf`, `/etc/letsencrypt/<provider>.ini`,
  mode 0600) and never put on a command line. **Manual** wildcards show the
  TXT records to add, can check they are visible, then verify. New keys:
  `E` change a certificate's domains, `I` install (acme.sh copies the files
  and reloads your server after every renewal; certbot gets a deploy hook),
  `X` revoke. New **setup** sheet: install acme.sh (no root) or see how to
  install certbot, and turn either renewal job on. acme.sh is always asked
  for Let's Encrypt, not its default CA.
- **`db`: objects are grouped by kind.** The objects sheet no longer mixes
  indexes, functions, procedures, aggregates, triggers, sequences and events
  in one list: each kind has its own heading (`INDEXES 3 ───`,
  `FUNCTIONS 2 ───`, …) and the selection skips the headings. Indexes and
  triggers show their table in the right-hand column; `f` still narrows the
  list to one kind, and a search keeps only the groups that match. The
  shared sheet layer gained these group headings (DESIGN.md §5).

### Fixed

- **`db`: wide table rows could not be scrolled sideways.** A page of rows
  short enough to fit on the screen but wider than it was printed cut off at
  the right edge (`less -F` quits as soon as the height fits), so columns
  past the edge were unreachable. Such a page now opens in `less` without
  `-F`: `←`/`→` scroll the columns, `q` returns to the row prompt. Pages
  that fit both ways are still printed directly. The fix is in the shared
  `page` helper (`lib/tui.sh`), so any table output paged with `-S` gets it.

### Removed

- **`ssl`: self-signed certificates, CSRs, PFX export, the files and hosts
  sheets and the openssl tools.** Self-signed certificates are no use in
  production; the tool now covers Let's Encrypt only. Files already in
  `tools/ssl/certs/` are left alone, `--renew-due` only prints a notice
  (exit 0) so an old daily job does not fail, and the setup sheet offers to
  remove that job.

## [1.2.2] — 2026-12-08

### Added

- **`db`: schemas, objects, table rows and structure.** A sixth sheet,
  **objects**, lists indexes (columns, size, scans; amber when Postgres has
  never used one, coral when invalid), functions, procedures, aggregates,
  triggers, sequences and MySQL events; `f` shows one kind at a time,
  `Enter`/`v` shows the definition (`CREATE INDEX`, the routine's source,
  the trigger with its function), `d` drops one (typed name; primary keys
  refused) and `x` rebuilds a Postgres index, concurrently on 12+. Postgres
  **schemas** appear as rows under the current database (`Enter` opens that
  schema's tables, `v` what it holds, `D` dumps it, `i` creates one, `d`
  drops it — `public` refused, `CASCADE` only after a second yes) and `S`
  cycles a schema filter on tables and objects. `Enter` on a table now
  **browses its rows** a page at a time (next / previous / first, a `WHERE`
  condition, an `ORDER BY`, one field per line, count; `DB_ROWS` sets the
  page size), `v` shows its **structure** (columns, indexes, constraints,
  foreign keys) before the DDL, `c` counts its rows exactly in the
  background, and `D` can export just its rows as CSV (MySQL:
  tab-separated; an empty table gives a header-only file). The browser
  says when a page is the last one. MariaDB sequences are listed, index
  sizes are shown for MySQL/MariaDB (InnoDB) and SQLite too, and routines
  are read on Postgres 10 and older. Postgres views are listed with the
  tables. Sessions and users moved to sheets 5 and 6.

### Changed

- **Faster start-up and fewer stalls on Windows (every tool).** Each process
  launch costs from tens of milliseconds to over a second on Git Bash, so the
  hot paths no longer fork: the toolbox reads every `tool.conf` in one pass
  (it ran `basename` plus three `$(…)` per tool — about 70 forks — on every
  start, including before `./cli.sh <tool>` hands over); `cli.sh` and every
  tool find their own folder with `cd` in the running shell instead of
  `$(cd "$(dirname …)" && pwd)`; the duplicate `stty size` in every tool's
  start-up is gone; `tput colors` is asked once (not at all for a
  `*256color` `TERM`); the title gradient and the settings keys no longer run
  a subshell; returning from an action reuses the saved terminal state and
  sets raw mode in one `stty`. Every background job (scans, quick actions)
  finishes with a marker file instead of an `mv`, one fork less per job.
  Terminals that do not send `SIGWINCH` are polled for their size every 1, 2,
  then 4 s while it stays the same (was every second idle and about twice a
  second while a scan ran), so a key press no longer waits behind the poll.
  Scans: `$EPOCHSECONDS` instead of `date +%s` (git, hosts, users, backup),
  `$(<file)` instead of `$(cat file)` (users), no `tr` pipeline per Windows
  group (users) or for the hosts-file drive letter (hosts), and the disk
  cache catalog loads without a subshell. Measured on a Windows 11 host
  while forks cost ~1.2 s each: `./cli.sh list` 102 s → 3.5 s,
  `services --help` 9.7 s → 6.3 s. Verified: syntax, `check-theme`, both
  portability audits, the gradient title byte-identical in all 15 color/
  accent combinations, a `bg_start`/`bg_poll` round trip (finished and
  died jobs) and the settings keys, `hosts`/`users`/`git --list` unchanged.
  Not verified: a real TTY (resize back-off, the hand-off round trip) and
  macOS `/bin/bash` 3.2 (reviewed by reading: `$(<f)` simply forks there).
- **Follow-ups to the faster start-up (2026-12-08).** `--help` of every tool
  reads its header with a bash loop instead of `sed | sed` (output
  byte-identical for all 18 tools; a tool's `--help` 2.7 s → 0.45 s on the
  slow Windows host). The `users` Windows scan is one PowerShell run
  (`Get-LocalUser`, `Get-LocalGroup`, `Get-LocalGroupMember`) instead of
  about 25 `net` launches: `users --list` 52 s → 6 s, the listing identical;
  `net` remains the fallback (no PowerShell, a group PowerShell cannot
  read, `USERS_WIN_SCAN=net`) and a never-set password now reads `Never`
  (`net` printed the current time). The fork-free folder lookup no longer
  leaves a starting directory it could not return to (deleted or closed):
  tools then use the path as written, `cli.sh` and the disk tool resolve it
  in a subshell. The scripts are recorded executable (`100755`) in git —
  they were `100644`, so `./cli.sh` failed with "permission denied" on a
  macOS/Linux clone. Not verified: the deleted-directory path after the
  guard (read only), the PowerShell scan on a domain-joined or non-English
  Windows, the `net` fallback for a single unreadable group (no such group
  here), macOS and a real TTY.

## [1.2.1] — 2026-12-05

### Added

- **New tool: `db`, a database manager** (`toolbox db`) for Postgres,
  MySQL/MariaDB, Redis and SQLite. Database containers are found in
  `docker ps` and used through `docker exec` (no client install, their own
  credentials); other servers and SQLite files are added with `i` and saved
  without passwords. Sheets: servers (version, uptime, sessions used/max,
  size, role, why one is down), databases, tables (sizes, row estimates,
  dead tuples; Redis keys with type/TTL/memory), live sessions (refreshing
  every 5 s, cancel a query with `K`, end the session with `K` twice) and
  users. Create and drop databases, tables and users (drops need the typed
  name; system databases and built-in accounts are refused), lock/unlock
  users and set passwords (shown as `***`), dump a server/database/table and
  restore into a new or existing database, vacuum/analyze/optimize, view DDL
  and grants, and open `psql`/`mysql`/`redis-cli`/`sqlite3` on the
  selection. User input never reaches SQL unquoted.
- **New tool: `backup`, a backup manager** (`toolbox backup`). Jobs back up a
  folder (tar.gz archives with excludes, or rsync snapshots where unchanged
  files are hard links) or a database (postgres `pg_dump -Fc`, mysql/mariadb
  `mysqldump`, sqlite `.backup`, redis RDB — also straight from a docker
  container) into a folder, by hand or on a schedule (crontab line or Task
  Scheduler task), keeping the newest N. Every snapshot has a manifest with a
  checksum; `V` verifies it, `U` restores a whole snapshot or files matching
  a pattern (into a new folder or database by default; writing over the
  original needs its path or name typed). Runs are locked against overlap,
  check free space first, write to a temporary file and log every step.
  `toolbox backup --run ID` is what the scheduler calls; `--verify ID` checks
  the newest snapshot.
- **New tool: `git` (Repos)** (`toolbox git`). Every git repository under
  the folders you list (`i` adds one, or clones a URL into one): state
  (dirty, ahead/behind, detached, conflict, rebase/merge in progress),
  branch and upstream, last commit, remote (credentials masked), default
  branch, stashes and when it was last fetched — attention first. Sheets
  for the picked repository's changes (stage/unstage, diff, discard),
  branches (switch, delete — unmerged only after typing the name — and
  prune branches whose upstream is gone) and stashes (apply, pop, show,
  drop). `F` fetch and `P` fast-forward pull work on one repository or on
  every marked one, side by side, without prompts; pulls are refused on
  uncommitted changes. Scans never lock a repository or touch the network.
- **New tool: `env`, a dev-environment manager** (`toolbox env`). Five
  sheets: runtimes (every copy of node, python, go, java, ruby, rust and 11
  more on PATH, which one wins and who installed it), versions (what nvm,
  fnm, volta, nvm-windows, pyenv, uv, conda, goenv, sdkman, jenv, rbenv,
  rvm and rustup hold, the default and the one in use), PATH (order,
  missing folders, duplicates, hidden programs and where each entry comes
  from), variables (profiles and the Windows user registry, secrets masked)
  and a doctor with one-key fixes. Install, use, uninstall and pin versions
  (`.nvmrc`, `.python-version`, `rust-toolchain.toml`, `.tool-versions`, …),
  move and dedupe PATH entries, and add, edit or remove variables. Every
  profile change goes into one marked block, shown as a diff and backed up
  first; your own lines are never rewritten.
- **New tool: `net`, a network toolkit** (`toolbox net`). Five sheets:
  interfaces (addresses, gateway, resolvers, MAC, MTU, DHCP lease, traffic,
  Wi-Fi signal), a DNS lookup console (A, AAAA, CNAME, MX, TXT, NS, SOA,
  CAA, SRV, PTR; any resolver; `m` compares the answer across 1.1.1.1,
  8.8.8.8 and 9.9.9.9 and flags a hosts-file or cache override), watched
  checks (ping, TCP, HTTP with status, redirect chain, timing breakdown,
  body text and certificate days, DNS answers) with latency history and
  sparklines, trace route that fills in hop by hop and then pings every hop
  to find packet loss, and an info sheet (default route, public IP on
  request, routes, neighbours, proxy, DNS cache flush). Offline by default:
  nothing leaves the machine until you ask, and the header shows when
  auto-checks or the public-IP lookup are on. Works with iproute2, busybox,
  net-tools, macOS and Windows (`ipconfig`, `netsh`, `nslookup`, `tracert`).
- **New tool: `proc`, a process manager** (`toolbox proc`). Four sheets:
  top (sorted by CPU, memory, pid, name or CPU time), a foldable process
  tree, apps grouped by name, and the system (CPU and memory with history,
  swap, load, uptime, the top consumers). CPU is measured between scans
  like `top`, with a per-process sparkline. Kill (TERM, then KILL only if
  needed and confirmed), any signal, pause/resume, renice (Windows:
  priority class), kill a whole tree, follow a subtree, show only your
  processes, and mark several processes or whole apps for one bulk action.
  Guards: pid 1, kernel threads and the toolbox itself are refused; your
  session's shell, terminal and SSH login and system processes need their
  pid typed back; other users' processes go through `sudo`. Linux (busybox
  too), macOS and Windows (PowerShell).
- **New tool: `users`, an accounts manager** (`toolbox users`). Five
  sheets: users (who can log in, locked, expired, empty password; sudo
  and how it is granted; password age; last login; keys; what sshd's
  AllowUsers/AllowGroups say), groups, every `authorized_keys` line of
  every account (fingerprints, options, weak keys), logins (failed
  attempts per source from the auth log, recent sessions) and sudo rules.
  Create users key-only or with a password, edit shell/groups/home, lock
  (and expire, so SSH keys stop too), sudo through the admin group or a
  `visudo`-checked rule file, add keys with `from=`/`restrict`/expiry,
  turn keys off and on, rename, set expiry, delete. Guards keep you from
  locking yourself out: root, your own account, the last admin who can log
  in and the key your SSH session used are protected. Works with the
  shadow tools and BusyBox on Linux, `dscl` on macOS and `net user` on
  Windows (elevated). Verified live in Debian and Alpine containers.
- **New tool: `firewall`, a firewall manager** (`toolbox firewall`). One
  view over ufw, firewalld, nftables, iptables, the macOS application
  firewall (pf read-only) and Windows Defender Firewall: status (on/off,
  default policies, logging, profiles or zones), every rule in one format,
  an **exposure** check of every listening port against the rules (open,
  blocked, unfiltered, exposed, or allowed with nothing listening) and
  **presets** (web, ssh, mail, dns, keep databases local, Docker Swarm,
  Kubernetes node, WireGuard, RDP from the LAN, plus your own). Add, edit,
  delete and switch rules, set policies and logging, back up and restore
  every rule, and save nft/iptables rules for boot. **Lockout protection:**
  over SSH, a change that would block your own session needs the port typed
  back, and turning the firewall on offers to allow your SSH port first.
  **Undo timer:** risky changes take a snapshot and undo themselves after
  60 s unless you answer "keep" — also when the connection drops. Verified
  live in containers (ufw, nftables, iptables, firewalld, a sudo user); on
  Windows the real firewall was only read.
- **New tool: `cron`, a scheduled-jobs manager** (`toolbox cron`). Four
  sheets: your crontab, system cron (`/etc/crontab`, `cron.d`, the
  `cron.daily`-style scripts), systemd timers (system and user, disabled
  ones included) and launchd agents, and Windows Task Scheduler. Every job
  shows its schedule in words and its next runs (a pure-bash cron
  evaluator), plus checks for the classic mistakes: an unescaped `%`, a
  program not on cron's minimal PATH, a missing script, day-of-month and
  weekday both set, `cron.d` files cron ignores, and a stopped cron daemon.
  New jobs from presets (every N minutes, daily, weekdays, …) or any
  expression, with an optional log file; edit, pause/resume without losing
  the line, duplicate, remove, edit the whole crontab with validation, run
  now with cron's own environment, follow the log, a next-run calculator,
  and restore from automatic backups. Timers: new (OnCalendar validated),
  run, on/off, logs, remove your own. Task Scheduler: new (a program or a
  Git Bash command), run, enable/disable, change command and start time,
  delete your own.
- **Shared scheduler helpers (`lib/sched.sh`).** The ssl tool's auto-renew
  job (a tagged crontab line or Task Scheduler task) now uses a shared
  library that the cron and backup tools reuse; behaviour is unchanged.
- **New tool: `disk`, a disk-space manager** (`toolbox disk`). Five sheets:
  volumes (size, used, free, a usage meter, type, options, inodes), explore
  (any folder, biggest first, folders measured in the background and filled
  in live, remembered when you come back), caches (npm, pnpm, Yarn, Bun,
  pip, uv, Poetry, Cargo, Go, Gradle, Maven, Composer, NuGet, Deno,
  Playwright, Hugging Face, VS Code, browsers, Homebrew, Xcode, Android, apt,
  dnf, apk, pacman, the journal, Docker's build cache, the trash and old
  temp files — whichever exist), large files over a size you choose, and
  duplicates (same size and checksum, hard links not counted). Delete goes
  to the trash first (Recycle Bin on Windows) and never touches `/`, mount
  points, your home or main folders, `~/.ssh`, system folders or the
  toolbox; caches are cleaned with their own tools and the freed size is
  reported; duplicates are compared byte by byte before one is removed;
  folders can be excluded from listings and searches. A shared **Meter**
  component (usage bar) joins the design system.
- **New tool: `hosts`, the hosts file manager** (`toolbox hosts`). Four
  sheets: entries (one row per name, with duplicates and conflicts — the
  same name at two addresses, where the first line wins), groups (marked
  blocks switched on and off as a whole), profiles (saved copies of the whole
  file) and system (the file, the DNS cache, the default `localhost` entries
  and every backup). Add (the address defaults to `127.0.0.1`, and a name
  that already points elsewhere offers to switch the old line off), edit a
  line or the whole file (checked before it is written), on/off, remove,
  move to a group, split a line, import a hosts file or block list from a
  file or URL into a group, resolve a name now, apply a profile or restore a
  backup (both show the diff first), and flush the DNS cache on Windows,
  macOS and Linux (systemd-resolved, nscd, dnsmasq). The file is never
  reformatted: comments, spacing, CRLF and a byte-order mark come back byte
  for byte. Every write is backed up first (newest 10 kept) and refused if
  the file changed since it was read; Windows says up front that the system
  file needs an elevated Git Bash. Big groups and long block-list runs fold
  into one row, so a 50,000-line file opens as fast as a short one. The
  DNS-flush, resolver and elevation helpers are a new shared library,
  `lib/net.sh`, for the coming `net` tool.
- **New tool: `ports`, what is listening and who owns it** (`toolbox
ports`). Three sheets: listening ports (process, pid, user, uptime,
  command line, bound addresses, the systemd unit, the Docker container that
  published the port, the Windows services inside a `svchost`, clients
  connected now, and an exposure warning for databases and other usually
  local services listening on every interface), live connections grouped by
  process and remote address (close-wait leaks in amber), and watched ports
  (is my local port up or free, can I reach `host:port`). `K` kills the
  owner with TERM first and KILL only after a second yes; `t` stops it the
  proper way (`docker stop`, `systemctl stop`, `brew services stop`,
  `sc stop`); `f` finds free ports; `S` rescans through sudo to see every
  owner; the list refreshes itself every 5 s (`A` changes it). System
  processes and the SSH server carrying your session need their pid typed
  back. Works with `ss`/`netstat` (Linux), `lsof` (macOS) and `netstat` +
  `tasklist` (Windows). The parser is a shared library, `lib/ports.sh`, for
  the firewall and process tools to come; sheet tools can now refresh
  themselves on idle ticks (`IDLE_EVERY`, `sheet_idle`).
- **New tool: `services`, a service manager** (`toolbox services`) for
  systemd (system and user), OpenRC, launchd and Windows services, with a
  read-only SysV fallback. Four sheets: services (failed first; state, start
  at boot, PID, memory, CPU time, restarts, unit file and drop-ins), failed
  (with their last log lines), timers and boot time. Start, stop, restart,
  reload, start at boot on/off (Windows start types too), mask, clear a
  failed state, follow logs, view the unit and its dependencies, verify the
  unit file, edit an override that survives package updates (or the full
  unit), create a service from a template and remove the ones you made.
  Core services ask before they are stopped; over SSH, sshd is tested with
  `sshd -t` before a restart. Changes that need no password run in the
  background; Windows changes need an elevated Git Bash and say so.
- **lib: `edit_file`** (open a file in the editor, `sudo -e` when it is not
  writable, report whether it changed) moved from the nginx tool to
  `lib/tui.sh` for the services tool.
- **New tool: `ssh`, an SSH manager** (`toolbox ssh`). Five sheets: hosts
  from `~/.ssh/config` (and its `Include` files), key pairs, the agent,
  `known_hosts` and tunnels. Add, edit, duplicate, rename and remove hosts
  (only that block is rewritten, checked with `ssh -G`, with a backup);
  connect with Enter; test one or every login in the background without
  prompts; copy a key to a server; generate ed25519 / hardware-key / ecdsa /
  rsa keys, change passphrases and comments, rename (hosts follow), fix
  permissions (also NTFS rights on Windows), move keys to a trash folder;
  start an agent, add keys with a lifetime, clear it, add an autostart
  block to your shell; add host keys after seeing their fingerprints, remove
  or hash `known_hosts` lines; run local, remote and SOCKS tunnels that keep
  going after you leave and stop cleanly. Weak keys, loose permissions,
  missing key files and changed host keys are flagged.
- **lib: shared privilege helpers.** `pick_sudo`, `as_root`, `w_root`,
  `r_root` and `pick_editor` now live in `lib/tui.sh` for every tool
  (nginx and ssl had their own copies); on Windows nothing is run through
  a `sudo` command any more.
- **nginx: import your own config, copy and rename sites.** `I` adds a
  config file you already have (any path) as a site, either copied in or
  linked so your file stays the one you edit, enabled now or later. A whole
  `nginx.conf` is refused, a file without a `server` block asks first, and
  if the config test fails the import can be undone in one answer. `C`
  copies a site under a new name (written disabled, opens the editor), `n`
  renames one (its `sites-enabled` link follows), and `i` offers to edit a
  new site before it is tested. Links whose file is gone show as `broken`
  and `Enter` removes them; hand-made links in `sites-enabled` show as
  `linked`.
- **ssl: auto-renew on/off, and wildcard certificates.** Press `A` on a
  self-signed certificate the tool made and a daily job (crontab on Linux and
  macOS, Task Scheduler on Windows; offered the first time) re-issues it with
  the same key and names once 30 days or fewer are left, then runs
  `certs/renew-hook.sh` if you add one (e.g. to reload nginx). `A` on a
  certbot certificate flips certbot's own `autorenew` switch and offers to
  turn on a disabled certbot timer. `toolbox ssl --renew-due` runs the
  renewal pass by hand; so does the new "Renew due certificates now" row.
  Deleting a certificate also takes it off the auto-renew list. Wildcards:
  a self-signed `*.example.com` now suggests `example.com` as an extra name,
  and Let's Encrypt wildcards can be requested through a DNS challenge
  (manual TXT record, or a DNS-provider plugin such as Cloudflare or Route 53).
  A `*` in the certbot domain list can no longer match local file names.
- **New tool: `nginx`, an nginx manager** (`toolbox nginx`). Four sheets:
  sites (enabled/disabled, server names, ports, TLS, proxy target or web root),
  config files, logs (with sizes) and the server (service state, reload,
  config test, `nginx -T`, `nginx -V`). Enable or disable a site (Debian
  `sites-available`/`sites-enabled` links, or `*.disabled` in `conf.d`,
  Alpine `http.d` and Homebrew `servers`), edit in your editor (`sudo -e`
  for system files), create a site from a static / reverse-proxy / redirect
  template, remove one, follow logs, empty a log in place, start/stop the
  service (systemd, OpenRC, Homebrew, Windows or plain `nginx -s`). Every
  change runs `nginx -t` and offers a reload only when the test passes; `R`
  is always test-then-reload. `sudo` is used only for the steps that need it,
  and every command is printed first. Verified live in the `nginx:alpine`
  image: create, enable, a failing test that refuses to reload, disable,
  edit, empty a log, remove, background reload.
- **New tool: `ssl`, a certificate manager** (`toolbox ssl`). Four sheets:
  certificate files (days left, names, issuer, key, paired key file) from its
  own `certs/` folder, Let's Encrypt, `/etc/nginx/ssl` and folders you add;
  live HTTPS endpoints you watch (checked in parallel, 10 s limit each);
  certbot certificates; and openssl recipes — self-signed certificate or
  key + CSR (SANs, RSA or EC), inspect a file, check a host, export a PFX,
  DH parameters. Verify a key pair and chain, re-issue a self-signed cert,
  `certbot renew` / dry run / delete / new. It only deletes files it created;
  its keys and watch lists are git-ignored. Works with Git Bash's native
  openssl and macOS LibreSSL; expiry math needs no GNU `date`.
- **New tool: `docker`, a full Docker manager** (`toolbox docker`). Six sheets
  — containers, images, volumes, networks, compose projects and system disk
  usage — in the same look and keys as the rest of the toolbox. Start, stop,
  restart, pause and kill containers; open a shell (bash or sh) or follow
  logs; inspect anything; run a new container with prompts for name, ports,
  env and options; pull images; create and remove volumes and networks;
  compose up / stop / restart / down / pull / logs / config per project;
  prune per sheet or the whole system; live `docker stats`; switch context.
  Removing, killing, `down` and pruning always ask first, with separate
  questions before deleting named volumes or every unused image. CPU, memory
  and reclaimable space appear as soon as Docker reports them; the list is
  usable before that. `toolbox docker --list` prints every sheet as plain
  tables. Verified against Docker 29.9 / compose 5.6 on Windows.
- **Docker cleanup tools.** Clear container logs (`x`): see each container's
  log size, then empty it; the container keeps running and logging. Works on
  Docker Desktop through a short-lived `alpine` helper, for both the
  `json-file` and `local` log drivers. Mark several rows with `Space` (`a`
  for all, `Esc` to clear) and remove, start/stop, restart, kill or clear the
  logs of all of them with one confirmation. Prunes now ask for a minimum age
  (`12h`, `7d`) — an answer that isn't an age cancels instead of pruning
  everything. Image layer history on `H`.
- **11 more agents in the launcher (24 total), from a Nov 2026 survey.**
  Antigravity CLI (Google's Gemini CLI successor), Kiro CLI, Qoder CLI and
  CodeBuddy Code (free tier); Cursor CLI, Auggie, Letta Code, Continue CLI,
  Pi, Mistral Vibe and Aider (paid / bring-your-own-key). The catalog's
  package field now also takes `pipx:<pkg>`, `uv:<pkg>` and
  `script:<sh-url> <ps1-url>` for agents not on npm; a vendor install script
  is shown and needs `y` before it runs (PowerShell on Windows), and `u` on
  one points at its binary instead of guessing what to delete. OpenCode now
  installs v2 (`@opencode/cli`); an existing v1 (`opencode-ai`) still shows as
  installed, but remove it with `npm uninstall -g opencode-ai`. npm's `sudo` retry is skipped on Windows and
  where `sudo` is absent. Considered but left out: iFlow CLI and Neovate Code
  (no release since mid-2026).
- **One version for the whole project, taken from the release tag.** The
  toolbox showed `v1.1.0` (hard-coded), the agents launcher `v2.0`, and the
  release was `v1.1.4`. Now no script carries a version number: every screen
  and `toolbox version` show the tag the copy was installed or updated to
  (`v1.1.4`, `v1.1.4+dev` for a checkout past it, `dev` before any stamp).
  Tagging a release is the only bump. It is read from a git-ignored
  `.toolbox-release` stamp without starting git (`git describe` takes ~1 s on
  Windows); install, update and version write it, and the toolbox refreshes a
  missing or stale one in the background.
- Opening a tool from the toolbox no longer drops to the shell screen in
  between. The toolbox stays on its full-screen view, shows
  `CLI TOOLBOX › <tool>` with an "opening <tool>…" line while the tool starts,
  and going back shows the toolbox again with no shell flash. Shared in
  `lib/tui.sh` (`term_suspend`, `leave_term`, `draw_handoff`).
- Back and quit-all from inside a tool. A tool opened from the toolbox shows
  `q back  Q quit` in its footer: `q` (or `b`) returns straight to the tool
  list with no "Press Enter" step, and `Q` (or `Ctrl-C`) quits the whole
  toolbox. Run on its own, a tool's `q` still just quits. Shared in
  `lib/tui.sh` (`TOOLBOX_HOST`, `host_exit`, `host_keys`, exit codes 200/201).
  `TOOLBOX_HOST` is dropped as soon as a tool reads it, so an agent started
  from the launcher does not pass it on to a `toolbox` run inside it.
- GitHub Actions release workflow (`.github/workflows/release.yml`): every
  pushed tag is validated, and a valid tag creates a GitHub release with
  generated notes.
- `bootstrap.sh`: install with one command
  (`curl -fsSL …/bootstrap.sh | bash`) — clones with git, falls back to the
  release archive when git is missing, then adds the `toolbox` command.
- `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md` (Contributor Covenant 2.1),
  `.github/ISSUE_TEMPLATE/` bug and feature forms, `LICENSE` (MIT) and this
  changelog.
- `u` in the interactive toolbox removes the launcher command, after a
  confirmation outside the TUI.
- `toolbox install` / `toolbox uninstall` act on the shim they were started
  from, so a command installed with `--name` is found without repeating it.
- `install` (and the bootstrap) adds its bin directory to your shell profile in
  a marked, idempotent block (`~/.zshrc`, `~/.bashrc`/`~/.bash_profile`, or a
  `fish_add_path` hint), so `toolbox` works in a new shell with nothing to edit.
- `toolbox uninstall` now removes everything: the command, the install folder
  and the PATH line (the folder is deleted only via the installed command, never
  a source checkout). The TUI's `u` still removes only the command.
- `toolbox update --force` (`-f`): resets hard to the target release when a
  normal update is blocked by local changes, divergence, or a shallow-clone git
  error, discarding local tracked changes but keeping git-ignored state such as
  `settings.conf`.

### Changed

- **`services` now manages SysV init and Windows services fully.** SysV
  (`/etc/init.d`, or `SERVICES_INITD`) is no longer read-only: start, stop,
  restart, reload, boot on/off, edit the init script, follow logs, view,
  dependencies and verify all work, and `i` writes an LSB-tagged init script
  while `d` removes only a script the tool wrote (a package/admin script is
  kept). Boot changes use `update-rc.d`, `chkconfig` or the `rcN.d` links.
  On Windows, `e` edits the SCM record (`sc config`: display name, binary
  path, dependencies, description), `i` is `sc create`, `T` checks the
  record and the image path, and `d` saves the SCM record to
  `tools/services/backups/` before `sc delete` (the binary stays).
- **One clipboard helper, shared detail rows.** `y` in the ssh and net
  tools now goes through `ut_clip` (`lib/util.sh`): both fall back to OSC
  52 when a clipboard command fails, and net says "no clipboard tool found"
  instead of claiming a copy when nothing took it. disk's usage meters and
  net's check history use the shared `det_meter_row` / `det_spark_row`
  (`lib/tui.sh`), so they look like proc's: the meter is at most 20 cells
  with the number in the muted text color, and the history is at most 24
  cells.
- **One shared frame for multi-sheet tools.** The docker tool's tabs, list,
  detail pane, footer, compact layout, mouse, shared keys, quick background
  actions and leave-the-TUI helpers moved into `lib/tui.sh` (the "sheet
  layer"), and docker, nginx and ssl all draw through it. Docker looks and
  behaves exactly as before: 597 frames rendered before and after the move
  are byte-identical.
- The settings overlay, the help box's short-terminal fitting, the yes/no
  prompt and the OS detection now live once in `lib/tui.sh` instead of being
  copied into the toolbox and the agents tool (no visible change; tools
  written against the library get them for free).
- **New "blueprint" look for every screen, after [repad.dev](https://repad.dev/).**
  The theme now reads like an engineering drawing: ice-white text and
  pale-blue rules on navy surfaces, with an orange accent (the new default;
  `blue`, `violet`, `cyan` and `green` remain under `s`, retuned to the same
  palette). Mint marks installed/ready, amber needs action, coral is an error,
  sky is free and lavender is paid. The header shows a drawing number
  (`DWG AGT-001`), tabs are numbered sheets (`01 ALL 24`), the detail pane is
  captioned `DETAIL A — <name>`, the pane divider joins the rules around it,
  and the status line ends in `SHEET 01/04`. These extras drop out before any
  content on narrow terminals. A saved `accent=blue` keeps working but now
  shows the new blue. Verified headlessly: 3024 rendered frames (both TUIs,
  40–200 columns × 8–50 rows, all states, truecolor/256/16) with no overflow,
  joints on the divider column, and no extended color codes in 16-color mode.
  Not yet seen in a real terminal.
- `README.md` redesigned: centered header with release/license/platform
  badges, a contents bar, a feature table, collapsible install options and
  troubleshooting, key tables, an `agents` key map and an "add your own tool"
  recipe. It no longer hard-codes a version number. Every command, flag and
  default in it was checked against `cli.sh`, `bootstrap.sh` and
  `tools/agents/run.sh`. Docs only, no behavior change.
- `toolbox update` refusal messages (dirty tree, diverged commits) now point at
  `toolbox update --force`.
- **The agents launcher no longer freezes while it scans.** The list appears as
  soon as installed agents are detected. Disk usage and the node/npm versions
  load in the background behind a spinner (`⠋ scanning installed agents…`),
  sizes show `…` until they arrive, and keys keep working. Detection no longer
  spawns npm (`npm ls -g`, `npm root -g` and `npm -v` each took ~3 s on
  Windows); it derives the global `node_modules` from `npm_config_prefix`,
  `~/.npmrc`, `%APPDATA%` or `node`'s location, and all sizes come from one
  `du`. On Windows/Git Bash `agents --list` went from 22.7 s to about 2.9 s.
  Refresh after `r`, install, uninstall and clear cache uses the same path.
- `lib/tui.sh` gained the shared busy indicator (DESIGN.md §5): `spin_next`,
  `bg_start`, `bg_poll`, `bg_busy`, `bg_stop`, `bg_cleanup`, and an `EV_TICK`
  timed read that returns `EV=TICK`.
- Version tags are strictly `vX.Y.Z` (three numeric components, no leading
  zeros, no suffix). The old `v1.1` tag no longer counts as a release.
- `bootstrap.sh` installs the newest version tag instead of the `main` branch,
  and aborts when the repository has no version tag. `--ref` still selects an
  explicit branch or tag.
- `toolbox update` follows the newest version tag by default (or a given
  `REF`); with no version tag on the remote it stops and says so.
- `cli.sh install` now requires a release too: it refuses with a
  `no release found` error when the checkout has no `vX.Y.Z` tag (a copied or
  archive install proves it with the `.toolbox-release` marker bootstrap writes).
- **Helpers the tools had copied now live once, in shared libraries.**
  Screens are unchanged (frames byte-identical before and after for every
  tool touched); a tool folder copied out on its own still runs `--list`
  (and ssl's `--renew-due`, backup's `--run`), with less detail where a
  library is missing.
  - **SSH keys, dates, Windows commands.** The users and ssh tools share one
    key-line parser, key type table, weak-key rule and batch fingerprinting
    (`lib/sshkeys.sh`); ssl and users share the pure-bash date arithmetic
    (`lib/dates.sh`); users and firewall share the Windows `net.exe` /
    `netsh` wrappers and parsers (`lib/net.sh`). A lone copy of the users
    folder lists without fingerprints and with raw expiry days.
  - **Ending a process.** proc and ports share `lib/procs.sh`: the same
    liveness check, TERM → 3 s → KILL escalation, system-pid rules and one
    list of critical processes that need the pid typed back (ports now also
    protects e.g. `explorer.exe`, `dbus-daemon`, `kernel_task`; proc
    `com.docker.backend.exe`). The "still running" line lists the pids, and
    on Windows proc no longer waits 3 s after a refused graceful close. The
    long-value and meter/sparkline detail rows moved to `lib/tui.sh`
    (`det_long`, `det_meter_row`, `det_spark_row`).
  - **Docker wrappers and command watchdog.** `dk`/`dk_tty` live once in
    `lib/docker.sh` (docker and db tools) and the command watchdog once in
    `lib/util.sh` (db, and net's certificate check).
  - **One cron evaluator.** The pure-bash cron expression evaluator, the
    cron → Task Scheduler schedule mapping, the long-command launcher for
    Task Scheduler and the Windows path conversion live once, in
    `lib/sched.sh`, for the cron and backup tools. Backup schedules whose
    day-of-month or weekday starts with `*/` (for example `0 0 */2 * 1`)
    now get the same next-run times real cron uses.

### Fixed

- **users: long Windows group members.** A member longer than the 25-cell
  column of `net` output (`NT AUTHORITY\Authenticated Users`) was split
  into two names; `nt_win_cols` (`lib/net.sh`) now tells `net user`'s
  columns from `net localgroup`'s one member per line. A lone copy of the
  users folder no longer splits member names at spaces either.
- **net: certificate days on the first check.** The first HTTPS check
  after starting the tool reported 0 days left; it now shows the real
  number.
- **Typing in search no longer quits the TUI** (agents launcher and toolbox).
  The search branch of `handle_ev` ended in a bare `return`, which handed on
  `build_list`'s last test status (1), and the main loop read that as quit.
  It now returns 0 explicitly, and `build_list` ends in `return 0`.
- **Both screens now follow a window resize live.** The layout was always
  computed from the window size, but a resize was never noticed: there was no
  `SIGWINCH` trap, and a trapped signal does not interrupt bash's `read`
  anyway. So the old frame stayed until the next key press, and with help or
  settings open the size was never re-read. The UI now traps `SIGWINCH`, waits
  for keys with short timed reads, and re-lays out within about 0.25 s (1 s on
  macOS bash 3.2). It falls back to a once-a-second size check on terminals
  that send no signal, and clears the screen once to remove reflowed text.
  An idle screen still does not repaint. Verified headlessly by driving
  `read_ev` with a real `SIGWINCH`, the no-signal poll, an unchanged size,
  a key and EOF. Not yet tried by dragging a real window.
- Agent cache sizes were double-counted on case-insensitive filesystems
  (Windows, default macOS): `~/.<bin>/cache` and `~/.<bin>/Cache` are the same
  directory and were measured and listed twice.

## [1.1] — 2026-11-28

### Added

- `install` / `uninstall`: put a `toolbox` command on `PATH` and remove it
  again, without touching a file the toolbox did not write.
- `update [TAG] [--check]`: fast-forward to the newest release from git,
  with a dry-run mode that exits non-zero when an update exists.
- `version` (also `-v`, `--version`).
- The dispatcher resolves its own real path, so a symlinked `cli.sh` finds its
  tools instead of reporting "No tools yet".

### Changed

- `README.md` is a user guide; development rules moved to `CONTRIBUTING.md`.

## 1.0 — 2026-11-27

First tagged release; there is no earlier tag to compare against.

### Added

- Dispatcher TUI: tool list with details pane, search, help and settings
  overlays, mouse select/run, compact layout, and a tool table for scripts.
- Shared TUI runtime (`lib/tui.sh`) with one palette, key map and terminal
  lifecycle for every tool; `check-theme.sh` guards against copies.
- The `agents` tool: catalog of CLI coding agents, install/open, uninstall,
  clear cache, disk-usage column and sizes in the details pane.
- macOS/Linux portability: bash 3.2 floor, LF checkout, executable entries.
- Launching a tool from the TUI returns to the toolbox instead of replacing it.

[Unreleased]: https://github.com/i-oms/cli/compare/v1.5.0...HEAD
[1.5.0]: https://github.com/i-oms/cli/releases/tag/v1.5.0
[1.4.0]: https://github.com/i-oms/cli/releases/tag/v1.4.0
[1.3.5]: https://github.com/i-oms/cli/releases/tag/v1.3.5
[1.3.4]: https://github.com/i-oms/cli/releases/tag/v1.3.4
[1.3.3]: https://github.com/i-oms/cli/releases/tag/v1.3.3
[1.3.2]: https://github.com/i-oms/cli/releases/tag/v1.3.2
[1.3.1]: https://github.com/i-oms/cli/releases/tag/v1.3.1
[1.3.0]: https://github.com/i-oms/cli/releases/tag/v1.3.0
[1.2.9]: https://github.com/i-oms/cli/releases/tag/v1.2.9
[1.2.8]: https://github.com/i-oms/cli/releases/tag/v1.2.8
[1.2.7]: https://github.com/i-oms/cli/releases/tag/v1.2.7
[1.2.6]: https://github.com/i-oms/cli/releases/tag/v1.2.6
[1.2.5]: https://github.com/i-oms/cli/releases/tag/v1.2.5
[1.2.4]: https://github.com/i-oms/cli/releases/tag/v1.2.4
[1.2.3]: https://github.com/i-oms/cli/releases/tag/v1.2.3
[1.2.2]: https://github.com/i-oms/cli/releases/tag/v1.2.2
[1.2.1]: https://github.com/i-oms/cli/releases/tag/v1.2.1
[1.1]: https://github.com/i-oms/cli/releases/tag/v1.1
