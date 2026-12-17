# AGENTS.md: the `runners` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5u). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5u. The `runners` tool

Entry: `tools/runners/run.sh` (`./cli.sh runners`, or directly). Drawing
number `RUN-021`. GitHub Actions **self-hosted runners**: create, register,
run, watch and remove them. Flags: `--list`/`-l` (plain tables of the
runners on this machine and their recent jobs; local only, no network;
exit 0), `--help`/`-h` (header lines 5–20). No TTY → `--list`. Both work
from a lone copy of the folder: everything above the "The TUI" banner is
library-free (`rn_*`), with a `[[`-guarded one-line `nt_nopc`. Env:
`RUNNERS_HOME` (where new runners go, default `~/actions-runners`, as root
on Linux `/opt/actions-runners`; root's `~/actions-runners` stays listed),
`RUNNERS_CONF`, `RUNNERS_TARGETS`, `RUNNERS_CACHE` (file overrides, used by
every test), `GH_TOKEN` / `GITHUB_TOKEN`, `GH_HOST` (default host for a
bare `owner/repo`), `RUNNERS_OS` (`linux`|`macos`|`windows`, tests).

**Facts about GitHub's runner the tool relies on** (read from the
`actions/runner` source, 2026-12-11): the config script takes any argument
from the environment as `ACTIONS_RUNNER_INPUT_<ARG>`, so the token is
passed as `ACTIONS_RUNNER_INPUT_TOKEN` and never appears in an argument
list; `config.sh` refuses root unless `RUNNER_ALLOW_RUNASROOT` is set;
`svc.sh` does not exist until the runner is registered (it is written from
`bin/systemd.svc.sh.template` / the darwin one), needs root on Linux
(`install [user]`, `start`, `stop`, `status`, `uninstall`) and refuses root
on macOS; the `.service` file holds the systemd unit name (Linux), the
plist path (macOS) or the service name (Windows, only with
`--runasservice` at registration, elevated); `.runner` is JSON (`agentId`,
`agentName`, `poolName`, `gitHubUrl`, `workFolder`, `ephemeral`; read with
the key case ignored); logs are `_diag/Runner_YYYYMMDD-HHMMSS-utc.log`
and `Worker_…`, and the listener log carries `…Z: Running job: NAME` and
`…Z: Job NAME completed with result: RESULT` lines.

**Sheets** (`1`–`4`): runners (the folders: `running`, `busy`, `stopped`,
`failed`, `not set up` = unpacked but not registered, `broken` = no config
script), github (the registrations GitHub has for each scope, grouped under
headings: `online`, `busy`, `offline`; an unreadable scope is one coral
row with the API's reason), jobs (recent jobs from the runners' own logs,
newest first, at most 300), setup (five rows: GitHub access, latest runner
release, runners folder, download cache, watched scopes).

**Where runners are.** `rn_dirs`: the lines of `runners.conf` (adopted
folders, `I`), every folder in `RUNNERS_HOME` that holds `config.sh` /
`config.cmd`, the `WorkingDirectory=` folder of every
`actions.runner.*.service` in `RUNNERS_UNITS` (default
`/etc/systemd/system`, Linux only; the unit `svc.sh install` writes from
`actions.runner.service.template`, so runners installed anywhere, such as
`/opt/actions-runners/runner-N`, are found without adopting them), and
`~/actions-runner` (the folder GitHub's own instructions use); duplicates
are dropped with `-ef`. A **scope** is where a runner
registers: `rn_scope` accepts a URL, `owner/repo`, `org` or
`enterprises/name` and gives the API path (`repos/o/r`, `orgs/o`,
`enterprises/e`) and host (GitHub Enterprise Server: `https://HOST/api/v3`,
`gh --hostname`).

**Data path.** `rn_scan` (background, `JOB=scan`) starts everything that
is a process at once and reads it after one `wait`: `uname -m`, one `ps`
(Windows: one PowerShell `Win32_Process` query for `Runner.*`), `launchctl
list` (macOS), and per runner `bin/Runner.Listener --version` and its
service state (`systemctl is-active`, `sc.exe query`). A runner is
`running` when a listener process started from its folder exists or its
service is active, `busy` when a `Runner.Worker` from its folder exists.
The scan's own `--version` probes are skipped when the process list is
read (they once showed up as the listener's pid). Jobs come from one awk
(`RN_JOBS_AWK`, POSIX) over the newest four listener logs of every runner,
then one `sort`. Two follow-up jobs run one at a time (`next_job`): `remote`
(`rn_remote`, one API call per scope side by side, parsed by the generic
JSON flattener `UT_FLAT_AWK` in `lib/util.sh` — no `jq`; first 100 runners per scope) and
`sizes` (`du -sk` of every runner folder, every work folder and the cache;
`…` until then). Render reads arrays only.

**Network.** The start-up scan is local. GitHub is contacted only when the
GITHUB sheet is first shown (`want_remote`; after that a rescan refreshes
it), by `Enter` on "Latest runner", and by the actions that say so (a
token for register / remove, labels, deleting a registration, the package
download). `--list` never does.

**GitHub access** (`rn_api METHOD HOST PATH [JSON]`): `gh api` when gh is
installed (its own login), else `curl` with `GH_TOKEN` / `GITHUB_TOKEN` —
header, method and body go to curl as a config on **stdin** (`-K -`), never
argv, never a file. Neither → `i` and `d` ask the user to paste the
registration / removal token from the scope's settings page (`scope_page`:
`/OWNER/REPO/settings/actions/runners`,
`/organizations/ORG/settings/actions/runners`; an enterprise gets the docs'
click path, Policies › Actions › Runners) (read
hidden). Tokens are never stored and never printed; `cmd_label` shows
`(token in the environment)`.

**New runner (`i`)**: questions first (scope, how many (1-99), name `[A-Za-z0-9._-]{1,64}`,
extra labels, runner group for an organization / enterprise, ephemeral,
replace an existing registration of that name, service), the registration
token, a summary and one confirmation; then `pkg_get` (newest release from
`api.github.com/repos/actions/runner/releases/latest`, its SHA-256 for this
platform from the `BEGIN SHA <platform>` marks, download to
`cache/<file>.part`, compared with `sha256sum` / `shasum -a 256` — a
mismatch deletes the file and nothing is unpacked; no checksum tool or no
published sum asks first; a checked package gets an `.ok` marker and is
reused, also offline), unpack (`tar -xzf`; Windows `unzip`, else System32
`tar.exe`), `rn_cfg` (`./config.sh --unattended --url … --name … --work
_work [--labels] [--runnergroup] [--ephemeral] [--replace]
[--runasservice]`; Windows `cmd.exe /c .\config.cmd`, the `.\` is needed).
A failed registration on Linux offers `bin/installdependencies.sh` (root)
and one retry, then offers to delete the new folder. Service: Linux with a
running systemd `svc.sh install <user>` + `start` (through `sudo sh -c 'cd
… && exec ./svc.sh …'`, since `as_root` cannot `cd`); macOS the same
without root; Windows only from an elevated shell (`nt_is_admin`), chosen
at registration. Without a service the runner is started in the background
(`nohup <dir>/run.sh`, output in `_diag/toolbox-run.log`). `Enter` on a
`not set up` row runs the same questions for the existing folder
(`do_register`).

**Several at once.** More than one runner is named `<name>-1 … -N` and
registered with one token. A name already registered from this machine for
that scope (`name_here`, whatever its folder) or whose folder has a
`.runner` is skipped, an unpacked folder is only registered, and the first
failure stops the batch; a result list ends it.

**As root on Linux** (`wiz_acct`, `RN_AS`) the wizard asks for the runner's
account (default `ghrunner`, for an existing folder its owner), offers to
create it (`useradd`) and, when the group exists, to add it to `docker`
(asked apart: that group is root-equivalent). Nothing is created before the
final confirmation. Root unpacks (`tar -o`), runs
`bin/installdependencies.sh` while the folder is still root's, then
`chown -Rh`s it (`acct_give`, which also checks that the account can enter
the folder). `config.sh` runs through `runuser -u`, which keeps the
environment, so the token still is in no argument list. The service account
(`svc_user`) and a background start (`rn_bg_start`) follow the folder's
owner, never `SUDO_USER`. Typing `root` as the account keeps the old
run-as-root path behind its own confirmation.

**Root runs nothing from another account's folder** (`rn_foreign`): a job can
rewrite every file in there. For such a folder the scan reads the version
from `bin/Runner.Listener.deps.json` instead of running the listener;
`config.sh` and `run.sh` run as the owner (`rn_as`) or, when the owner has no
usable name, not at all (`rn_root_bad`); `rn_unit` does what `svc.sh` would
do, with the unit name checked against `actions.runner.*.service` and the
unit's `WorkingDirectory`; `installdependencies.sh` is not offered. Keep new
root commands behind the same check. Folders owned by root or by you still
use GitHub's scripts. Whatever runs as the owner goes through `setsid`
(`rn_as`, `rn_as_bg`, `rn_unit`): with root's controlling terminal it could
type into it (`TIOCSTI`). Ctrl-C does not cross sessions, so `rn_as` waits and
passes a TERM to the whole group. Never call `runuser` without `setsid`.

**Other actions.** `t` / `Enter` start/stop and `R` restart (`rn_ctl`:
`svc.sh` / `sc.exe` for a service, else `rn_bg_start` / `rn_bg_stop`);
background `quick` when no password and no question is needed, in the open
terminal when sudo may ask or a job is running (stopping fails that job:
confirmed). Stopping a hand-started runner re-checks that the pid still is
a process of that folder (`rn_pid_here`: `/proc/<pid>/cmdline`, `ps -p`,
`tasklist` on Windows), ends the `run.sh` wrappers first, sends TERM and
waits 15 s. `S` installs or removes the service. `L` opens (and `f` there follows) the newest
listener log (and the worker's while a job runs), `v` pages a report,
`Enter` on a job pages its worker log (the last `Worker_*` file started
before the job ended); every log line goes through `rn_clean`, so control
characters show as `?`. `e` edits the runner's `.env`. `E` sets the custom
labels through `PUT …/actions/runners/ID/labels`. `c` empties the work
folder of a stopped runner. `d` removes a runner — its name typed, then
stop, `svc.sh uninstall`, `config.sh remove` with a removal token
(`--local` after a second yes when no token can be had: GitHub then keeps
an offline entry), then optionally the folder — or, on the GITHUB sheet,
deletes a registration that lives elsewhere (name typed; a local one is
refused with a pointer to sheet 01). `I` adopts a folder.

**Detail graphs** (from the scan's `J` and `Z` rows, no extra fork). A
runner pane has a `jobs` section — the last job, a result strip
(`det_strip`, one cell per job in its `_diag` log, oldest first: green
succeeded, coral failed, amber running / canceled) and a duration
sparkline of the finished jobs (`job_dur`: end − start from the log's
UTC stamps, a job past midnight adds a day) — and a `disk` section: the
folder as runner program vs work folder (`det_stack`) and every runner's
size as `det_bars`, this one in the accent (it replaces the `size` row;
the row stays when there is nothing to chart). Labels show in full (up to
6 rows). A job pane adds `took` and, when the runner ran that job name
before, the same strip and sparkline for that job only. A GITHUB
registration adds its scope's runners as idle / busy / offline
(`det_stack`) when the scope has more than one.

**Guards.** `guard_dir` (work folder, runner folder): a real directory,
not a symlink, resolved with `cd -P`, at least two levels below `/` (three
on Windows: `/c/x/y`), not the home folder or above it, not the toolbox,
inside it or above it; compared ignoring case on Windows and macOS.
`guard_runner_dir` also wants `config.sh` / `config.cmd` and `bin/`.

Verified (2026-12-11): action suite 64/64 in an offline Linux container
(`postgres:18` image: bash 5.2, mawk, procps; stub runner package, stub
`gh` and `curl`, scratch HOME, non-root) — new runner with the token from
the API and with a pasted one, token only in the environment and never
printed, checksum match / mismatch / cached package, wrong token with the
folder removed again, bad names and scopes, organization options, stop /
start / restart of a real process with a new pid, a stale pid refused,
work-folder clean and its refusals, every guard, service install / remove
through `svc.sh`, the GitHub list with labels, `PUT` labels, `DELETE` of a
registration and the refusal for a local one, watched scopes, adopt,
remove with an API token / `--local` / folder delete / forget, the job's
worker log and the report free of escape sequences. Windows Git Bash:
events 23/23 (sheet switch asks GitHub once, search, refusals, mouse,
every detail pane) including the real `cmd.exe /c .\config.cmd` path with
a stub batch file (arguments with commas intact, token from the
environment) and the guards on `/c`, `C:\Windows` and the home folder;
`--list` on fixtures and from this host. Frames: 8,970 (13 widths 40–200 × 10 heights 8–50 × 23 states × 3 color depths), 0 failures.
Not verified: a real registration against GitHub (no runner was downloaded
or registered: the real package was never run here), a real `svc.sh`
(systemd and launchd), a Windows service, the real `gh` and a real token,
`installdependencies.sh`, macOS and `/bin/bash` 3.2, a real TTY.

Verified (2026-12-15, F2): a Debian 13 container with real systemd, GitHub's
real 2.339.0 package and its real `svc.sh` / unit templates, with
`config.sh` and the listener stubbed: as root and through sudo, one and
several runners, services active as `ghrunner`, a re-run that skips, a bad
token stopping the batch, background start and removal, registering an
unpacked folder, a normal user with sudo, and the refusals. The unmodified
`config.sh` ran as `ghrunner` up to GitHub rejecting a fake token. Not
verified: a registration GitHub accepts, RHEL-family hosts.

Limitations: no manual upgrade (a registered runner updates itself); the
first 100 runners per scope; a Windows service can only be chosen when the
runner is registered and from an elevated shell; a runner started by hand
on Windows may end when its console closes; jobs are read from the newest
four listener logs (the runner deletes logs after 30 days) and their times
are UTC; a service that runs as another user leaves files `c` and `d` need
sudo for; just-in-time (`--jitconfig`) runners and runner-group management
are out of scope.
