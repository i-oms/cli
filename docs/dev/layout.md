# Directory layout: every tool folder

Moved unchanged from `AGENTS.md` §3; "§" numbers still refer to
`AGENTS.md` and its tool files. Read this before changing what it covers.

```
tools/
    └── agents/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh)
        ├── agents.conf     agent catalog (7 pipe-separated fields)
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, design notes, verification log
    └── docker/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/docker.sh, lib/ports.sh, lib/dates.sh, lib/util.sh, lib/check.sh)
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── nginx/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/util.sh, lib/check.sh, lib/files.sh, lib/dates.sh)
        ├── backups/        copies of changed config files and history.log; git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── ssl/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/sched.sh, lib/dates.sh, lib/dnskeys.sh, lib/net.sh)
        ├── roots.conf      folders the inventory also searches, one path per line; created by i, git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── ssh/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/sshkeys.sh, lib/util.sh)
        ├── tunnels.conf    saved tunnels; created on first add, git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── services/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh)
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── ports/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/ports.sh, lib/procs.sh)
        ├── watch.conf      watched ports / host:port; git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── hosts/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh and lib/net.sh)
        ├── backups/        hosts-file backups (newest 10); git-ignored
        ├── profiles/       saved copies + index.conf; git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── disk/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/util.sh); cache catalog inside
        ├── excludes.conf   paths skipped by listings and searches; git-ignored
        ├── bookmarks.conf  bookmarked folders (B / J); git-ignored
        ├── caches.local.conf  your extra cache entries (optional, git-ignored)
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── cron/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/sched.sh)
        ├── runner.sh       put in front of a recorded job; copied to the state folder, plain sh
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── firewall/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/ports.sh, lib/net.sh)
        ├── presets.conf    your presets (name|description|rules); git-ignored
        ├── backups/        rule backups per backend; git-ignored
        ├── state/          undo-timer snapshots, scripts, tokens, log; git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── users/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/net.sh, lib/sshkeys.sh, lib/dates.sh)
        ├── backups/        copies of policy files and central key files; git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── proc/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/ports.sh, lib/procs.sh)
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── net/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/net.sh, lib/ports.sh, lib/util.sh)
        ├── watch.conf      watched checks; created on first add, git-ignored
        ├── net.conf        auto interval, public IP, resolvers; git-ignored
        ├── state.conf      check results/history, DNS lookups; git-ignored
        ├── state/          undo timer of an interface change, backups of network files; git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── env/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh)
        ├── runtimes.conf   runtime catalog (6 |-separated fields; built-in fallback)
        ├── backups/        profile backups before each write; git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── git/
        ├── tool.conf       module metadata (name=Repos)
        ├── run.sh          the TUI (sources ../../lib/tui.sh)
        ├── roots.conf      folders to scan, "path|depth"; created by i, git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── backup/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/sched.sh); --run / --verify runner
        ├── store.sh        job options, encryption, retention classes, copies, limits, messages; sourced
        ├── engine.sh       restic and borg, docker volumes, config sets, the two reports; sourced
        ├── types.sh        whole servers, MongoDB, Elasticsearch, WSL distros; sourced
        ├── jobs.conf       backup jobs; created on first save, git-ignored
        ├── state/          logs, last-run records, size history, drill results, locks, verify results; git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── db/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/docker.sh, lib/util.sh)
        ├── search.sh       the search engines over HTTP (sourced by run.sh)
        ├── insight.sh      locks, transactions, replication, slow queries, index advice (sourced by run.sh)
        ├── advice.sh       Redis facts, settings advice, bloat, table growth (sourced by run.sh)
        ├── change.sh       explain, query checks, copies, rights, row editing (sourced by run.sh)
        ├── mongo.sh        MongoDB through mongosh (sourced by run.sh)
        ├── mssql.sh        SQL Server through sqlcmd (sourced by run.sh)
        ├── pooler.sh       PgBouncer and ProxySQL (sourced by run.sh)
        ├── checks.conf     saved queries that run as checks; git-ignored
        ├── state/          table sizes over time, what was confirmed; git-ignored
        ├── connections.conf saved connections, no passwords; git-ignored
        ├── queries.conf    saved and recent queries (0600, no secrets); git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── logs/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/dates.sh, lib/docker.sh, lib/util.sh, lib/net.sh); --check runner
        ├── watch.conf      watched files / folders, "path|label"; created by i, git-ignored
        ├── searches.conf   saved searches (7 |-separated fields); git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── health/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/util.sh, lib/dates.sh, lib/ports.sh, lib/sched.sh, lib/docker.sh, lib/told.sh); --check / --report runner
        ├── eol.conf        end-of-life dates of Linux releases; refresh when one comes out
        ├── checks.conf     settings, thresholds, overrides, mutes; created on first change, git-ignored
        ├── custom.conf     your own checks + the notify hook; created on first save, git-ignored
        ├── state/          history, last run, custom.conf trust, what was told, the heartbeat address, schedule launcher; git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── runners/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/net.sh, lib/util.sh, lib/sched.sh, lib/check.sh)
        ├── clean.sh        work folders: cleaning them, the disk guard; sourced
        ├── hub.sh          waiting jobs, labels and groups at GitHub; sourced
        ├── gitlab.sh       the GITLAB sheet; sourced
        ├── upgrade.sh      manual upgrade, just-in-time runners; sourced
        ├── state/          the disk guard's rule, its log; git-ignored
        ├── runners.conf    adopted runner folders, one path per line; git-ignored
        ├── targets.conf    extra GitHub scopes to list; git-ignored
        ├── cache/          downloaded runner packages; git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── fleet/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/util.sh, lib/check.sh, lib/sshkeys.sh, lib/fleet.sh); --check runner
        ├── state.conf      the last results per host; git-ignored (the host list is hosts.conf at the root)
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        └── frames.sh       frame fixtures for check-frames.sh (see §6)
    └── apps/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/util.sh, lib/check.sh, lib/ports.sh, lib/files.sh); --check runner
        ├── backups/        copies of supervisor and ecosystem files before a change; git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         design, scan lines, outstanding tests
    └── map/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/util.sh, lib/check.sh, lib/net.sh, lib/rows.sh); --dot, --check runner
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        └── frames.sh       frame fixtures for check-frames.sh (see §6)
    └── metrics/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/util.sh, lib/check.sh, lib/dates.sh, lib/sched.sh, lib/rows.sh); --sample recorder, --check runner
        ├── state/          the samples per day, the forecast, the last reading; git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        └── frames.sh       frame fixtures for check-frames.sh (see §6)
    └── secrets/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/util.sh, lib/check.sh, lib/rows.sh, lib/files.sh, lib/dates.sh); --check runner
        ├── roots.conf      the folders to search, FOLDER|DEPTH; git-ignored
        ├── backups/        env files before a change: plain secrets, mode 600; git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         status, next step
    └── k8s/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/util.sh, lib/check.sh, lib/rows.sh, lib/docker.sh); --check runner
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         status, next step
    └── vm/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/util.sh, lib/check.sh, lib/net.sh, lib/files.sh, lib/docker.sh); --check runner
        ├── backups/        definitions before an edit, they can hold passwords, mode 600; git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         status, next step
    └── mail/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/util.sh, lib/check.sh, lib/rows.sh, lib/net.sh); --check runner
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         status, next step
    └── queues/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/util.sh, lib/check.sh, lib/rows.sh, lib/docker.sh); --check runner
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         status, next step
    └── cloud/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/util.sh, lib/check.sh, lib/rows.sh, lib/net.sh, lib/dates.sh, providers/*.sh); --check runner
        ├── providers/      one file per provider with the same hooks; sourced, not run
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         status, next step
    └── dns/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/util.sh, lib/check.sh, lib/net.sh, lib/rows.sh, lib/dnskeys.sh); --check runner
        ├── history.log     every change with its old value; git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         status, next step
    └── proxy/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/util.sh, lib/check.sh, lib/files.sh, lib/rows.sh, lib/ports.sh); --check runner
        ├── backups/        a folder per changed file (its path, / as %), 10 copies each; git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         design, decisions, test plan
    └── security/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/util.sh, lib/check.sh, lib/net.sh, lib/undo.sh, lib/files.sh, lib/rows.sh, lib/sshkeys.sh); --check runner
        ├── backups/        copies of the files it changed, 10 per file; git-ignored
        ├── state/          undo timers, the last file scan, accepted SUID files; git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        └── frames.sh       frame fixtures for check-frames.sh (see §6)
    └── storage/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/util.sh, lib/check.sh, lib/net.sh, lib/dates.sh, lib/files.sh, lib/rows.sh); --check runner
        ├── backups/        copies of /etc/fstab, 10 kept; git-ignored
        ├── state/          SMART error counters and when they rose; git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        └── frames.sh       frame fixtures for check-frames.sh (see §6)
    └── system/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/util.sh, lib/check.sh, lib/pkgs.sh, lib/net.sh, lib/undo.sh, lib/files.sh, lib/rows.sh); --check runner
        ├── backups/        copies of the files it changed, 10 per file; git-ignored
        ├── state/          undo timers of net.* values; git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        └── frames.sh       frame fixtures for check-frames.sh (see §6)
    └── updates/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/util.sh, lib/check.sh, lib/pkgs.sh); --check runner
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions
    └── wsl/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/net.sh, lib/util.sh, lib/sched.sh, lib/check.sh)
        ├── watch.sh        limits, disk growth, the scheduled export; sourced
        ├── state/          disk sizes over time, scheduled exports; git-ignored
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
    └── vpn/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh, lib/net.sh, lib/util.sh, lib/dates.sh, lib/sched.sh, lib/undo.sh, lib/files.sh, lib/check.sh)
        ├── settings.conf   UI prefs, only when run outside the toolbox; git-ignored
        ├── state/          traffic per peer over time; git-ignored
        ├── frames.sh       frame fixtures for check-frames.sh (see §6)
        └── PLAN.md         work plan, decisions, verification log
```
