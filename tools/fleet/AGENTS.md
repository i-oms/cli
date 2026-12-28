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

**Limits.** The first check of a host sends the program files. Installing an
update there, or a report and a diff between hosts, is not part of this tool.
