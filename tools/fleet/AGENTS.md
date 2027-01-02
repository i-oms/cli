## 5x. The fleet tool (`tools/fleet/`)

The health of every machine in the root `hosts.conf`, asked over remote mode
(`cli.sh @host`, docs/dev/dispatcher.md "Remote"). A sheet tool like the others,
not a sheet of the dispatcher: `cli.sh` has its own list, help and event code,
which clash with the sheet layer.

**Data.** `hosts.conf` (git-ignored, `TOOLBOX_HOSTS` overrides it) holds
`name|tags|note`, read by `lib/fleet.sh` (`fl_*`; `cmd_remote` uses it for
`@tag:NAME` too). A name is a Host of `~/.ssh/config`: no user, port, address or
key is stored. `state.conf` (git-ignored, `FLEET_STATE`) holds the last results:
`H|name|state|asked|answered|crit|warn|unknown|ok|system|text`, then its
`F|name|level|text` problems. `answered` is kept when a host gives no answer.

**Tags of `~/.ssh/config`.** `fl_ssh` adds the machines that only a `# tags:` comment
above a `Host` line describes (`sk_hosts` reads it, Include files and CRLF too; the ssh
tool writes it, this tool never does). They stand behind those of `hosts.conf` in `FL_NAME`,
with `FL_SRC` = `ssh`: every loop must decide whether it means them. They are shown, asked
and counted only when their tag is asked for (`tag:TAG`, a search with `tag:`, `@tag:TAG`),
never by a plain `--check`, by name or by `tag:all`. `hosts.conf` wins for a machine any of
whose names it lists; the config's tags then only show as `unused` (`FL_STAG`). One `Host`
line is one machine, by its first name, or by the one `prod=` matches: with another name
the typed confirmation would not come.

**A check.** `check_job NAME…` runs `cli.sh @host health --check --json` eight at
a time, each under `ut_tmo` (`FLEET_TMO`, 90 s), with `TOOLBOX_RT_BATCH=1`: ssh
never asks, and the exit codes 255 and 92 come back as they are instead of as 3.
`PARSE_AWK` reads the flattened JSON; muted findings are left out. 255 is `down`
(critical: "no contact"), any other missing answer is `unknown` with the last
line of stderr as its reason. `res_take` reads `state.conf` again before it
writes, under `state.conf.lock`, so a `--check` from cron and an open screen do not
undo each other. A host that was asked but has no result line (no room for
temporary files) becomes `unknown`: an old answer is never shown as a new one.
Rows of hosts that are not on the current list stay; `d` removes them.

**Flags.** `--list` and `--list --json` contact nobody. `--check [NAME |
tag:TAG]…` follows `lib/check.sh`, one entry per host, exit = the worst.

**Changes.** Only `hosts.conf` is written (`conf_put`: gated, comments and other
lines stay). The state file is the tool's own record and is not gated.

**Verified** (2027-01-02), Debian 12 with a real sshd: `--list`, `--check` (plain, tag, name,
unknown tag), `@tag:`, Include, CRLF, patterns, `--clean` refused without the production
name, the TUI through a pty; `--list` and `--check` by name on bash 3.2.

**Limits.** A machine in `hosts.conf` under a name its `Host` line does not have (an address)
is not recognised as the same one. The first check of a host sends the program files. Installing an
update there, or a report and a diff between hosts, is not part of this tool.
