# AGENTS.md: the `runners` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5u). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5u. The `runners` tool

Entry: `tools/runners/run.sh` (`./cli.sh runners`, or directly). Drawing
number `RUN-021`. GitHub Actions **self-hosted runners**: create, register,
run, clean, watch and remove them, plus the queue that waits for them and the
runners of an installed `gitlab-runner`. `run.sh` sources `clean.sh` (`wk_*`
cleaning, `gd_*` disk guard), `hub.sh` (`hq_*` queue, `hb_*` several
registrations, `hg_*` groups), `gitlab.sh` (`gl_*`) and `upgrade.sh` (`up_*`, `jit_*`). Flags: `--list`/`-l` (plain tables of the
runners on this machine and their recent jobs; local only, no network;
exit 0), `--help`/`-h` (header lines 5–20). No TTY → `--list`. Both work
from a lone copy of the folder: everything above the "The TUI" banner is
library-free (`rn_*`), with a `[[`-guarded one-line `nt_nopc`. Env:
`RUNNERS_HOME` (where new runners go, default `~/actions-runners`, as root
on Linux `/opt/actions-runners`; root's `~/actions-runners` stays listed),
`RUNNERS_CONF`, `RUNNERS_TARGETS`, `RUNNERS_CACHE` (file overrides, used by
every test), `GH_TOKEN` / `GITHUB_TOKEN`, `GH_HOST` (default host for a
bare `owner/repo`), `RUNNERS_OS` (`linux`|`macos`|`windows`, tests),
`RUNNERS_STATE` (the disk guard's folder, default `state/`),
`GITLAB_RUNNER_CONFIG`. Also `--check [NAME]` (runners, gitlab-runner, disk
guard), `--clean-idle` (what the guard's schedule starts) and the actions
`clean RUNNER` and `upgrade RUNNER`.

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

**Sheets** (`1`–`5`, `6` with gitlab-runner): runners (the folders: `running`, `busy`, `stopped`,
`failed`, `not set up` = unpacked but not registered, `broken` = no config
script), github (the registrations GitHub has for each scope, grouped under
headings: `online`, `busy`, `offline`; an unreadable scope is one coral
row with the API's reason), jobs (recent jobs from the runners' own logs,
newest first, at most 300; a row is `job · repo`, result, duration,
with the runner's name as a dim second line), setup (GitHub access, latest runner
release, runners folder, download cache, watched scopes, disk guard), queue,
gitlab.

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
then one `sort`. Three follow-up jobs run one at a time (`next_job`): `remote`
(`rn_remote`, one API call per scope side by side, parsed by the generic
JSON flattener `UT_FLAT_AWK` in `lib/util.sh` — no `jq`; pages of 100, at most 1000 runners per scope) and
`meta` (`rn_meta`: one awk, `RN_META_AWK`, over the listed jobs' `Worker_*`
logs and the newest four listener logs per runner — the job message's
`github` context (repository, workflow, run id / number / attempt, ref, sha,
event, actor, server, PR head / base), each step's
`Processing step: DisplayName='…'` / `Step result:` / `Skipping step …`
stamps, and `Worker finished for job ID. Code: N`; a message belongs to the
listed job of that runner whose run holds its time; then `du -sk` of each
repository's `_work/<repo>` and, for a busy runner, the worker's process
tree (`rn_procs`: cpu % from two samples 1 s apart — Linux `/proc/*/stat`
utime+stime in `CLK_TCK` ticks, Windows `Win32_Process` user+kernel time in
100 ns over the gap PowerShell timed; elsewhere `ps -eo pid,ppid,pcpu,rss`);
`U_BUSY` holds the worker's pid) and
`sizes` (`du -sk` of every runner folder, every work folder and the cache;
`…` until then). Render reads arrays only.

**Network.** The start-up scan is local. GitHub is contacted only when the
GITHUB or QUEUE sheet is first shown (`want_remote`, `want_queue`; after that a
rescan refreshes it), by `Enter` on "Latest runner", by `O` on a job (`rn_ghjob`: the run attempt's job list, background job `ghjob`), and by the actions that say so (a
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
labels through `PUT …/actions/runners/ID/labels`. `c` cleans (below). `d` removes a runner — its name typed, then
stop, `svc.sh uninstall`, `config.sh remove` with a removal token
(`--local` after a second yes when no token can be had: GitHub then keeps
an offline entry), then optionally the folder — or, on the GITHUB sheet,
deletes a registration that lives elsewhere (name typed; a local one is
refused with a pointer to sheet 01). `I` adopts a folder.

**Cleaning (`c`, `clean RUNNER`, `wk_*`).** Only while no job runs, and only
what the runner made in its own work folder: `_tool` (tool cache), `_actions`,
`_temp`, checkouts (`REPO/REPO`) and its own leftovers. Links, other folders,
`_update*` and `_PipelineMapping` stay. There is no way to pause a runner, so
`wk_run` first **renames** each folder into `_work/.toolbox-clean.PID`, reads
the process list again, and puts everything back when a job started meanwhile;
only then it deletes. `wk_guard` / `wk_mounted` / `wk_busy` refuse: a link as
work folder, one shared with or nested in another runner's, a mount below it, a
worker whose path cannot be read (a runner in a container, `hidepid`). In
another account's folder it runs as that account; root removes only the folder
that was set aside. Files of root's (Docker jobs) that stay are named, code 4.
A tool cache outside the work folder (`RUNNER_TOOL_CACHE`) is never touched.

**Upgrade (`U`, `upgrade RUNNER`, `up_*`).** For runners with `--disableupdate`, or ahead of the
runner's own update. GitHub documents no manual steps; a package holds only `bin`, `externals` and
scripts, so `up_swap` moves those aside (`.toolbox-old.PID`), moves the new ones in, renews `runsvc.sh`
(a copy of `bin/runsvc.sh` that names the node version) and asks the new listener for its version; any
other answer puts the old program back. `.runner`, `.credentials*`, `.env`, `_diag`, `_work` are never
touched. Unpacked beside the runner before it is stopped; refused while a job runs (`wk_busy`, read again
after the download). Another account's folder: everything in it happens as that account (`rn_own`).

**Just in time (`jit_*`).** "kind" in the new-runner form. `POST …/actions/runners/generate-jitconfig`
(name, group id, labels: GitHub adds none, so `self-hosted`, OS and architecture are sent) needs gh or a
token with administration rights. The answer holds the runner's key: it reaches `run.sh` as
`ACTIONS_RUNNER_INPUT_JITCONFIG`, never argv, a file or the screen. No `config.sh`, no service. A runner
that does not take it within 20 s is deleted on GitHub again. After its job the runner removes its own
registration files and the folder shows as `not set up`; Enter uses it again (GitHub warns that a
reused machine can leak data of earlier jobs).

**Disk guard (SETUP, `gd_*`).** When the volume of a runner is at N % or more,
the scheduled `--clean-idle` removes the biggest folders of idle runners first,
the tool cache only if allowed and last, until it is below. Written by
`lib/sched.sh` under the tag `cli-toolbox-runners-clean`. `state/clean.conf`
(`percent|`, `every|30m,1h,1d`, `toolcache|`, `runner|DIR|WORK`) runs only as it
was confirmed (`clean.ok`, `ut_trust_*`); `clean.last` holds the last result,
`cleaned.log` what went. `--check` warns when it is late, changed or its schedule
is gone.

**Queue (`hub.sh`).** The jobs that wait in up to 20 repositories (a watched
organization: its 10 most recently pushed), 20 runs per status, longest wait
first. `hq_why` compares a job's labels with the registered runners: can start,
all busy, offline, no runner (and which label is missing, or that no single
runner has them all). GitHub-hosted jobs are left out. A group's repository list
and a runner's other limits are not known to it: "can start" says so.

**Several registrations.** `Space` / `a` mark rows on 02; `E` adds, removes or
replaces labels on all of them, `m` moves them to a runner group (organization
or enterprise; one scope at a time). One confirmation, one result per runner.

**GitLab (`gitlab.sh`).** Sheet 06, only where `gitlab-runner` is installed.
`GL_AWK` reads `config.toml` itself and never its tokens (`gitlab-runner list`
prints them). `i` registers (the token is typed hidden and reaches the program
as `CI_SERVER_TOKEN`, never in argv), `T` verifies, `d` removes after the name
is typed. A `glrt-` token is shared: unregistering drops this machine only, the
runner stays in GitLab, and the text says so. Service start and stop belong to
the `services` tool.

**Detail graphs** (from the scan's `J` and `Z` rows, no extra fork). A
runner pane has a `jobs` section — the last job, a result strip
(`det_strip`, one cell per job in its `_diag` log, oldest first: green
succeeded, coral failed, amber running / canceled) and a duration
sparkline of the finished jobs (`job_dur`: end − start from the log's
UTC stamps, a job past midnight adds a day) — and a `disk` section: the
folder as runner program vs work folder (`det_stack`) and every runner's
size as `det_bars`, this one in the accent (it replaces the `size` row;
the row stays when there is nothing to chart). Labels show in full (up to
6 rows). A job pane has `repository` (repo, workflow, run, branch, commit,
trigger, run URL; `…` until `meta` answers), `timing` (started, ended, took,
set up = listener start to first step, steps, slowest, the worker's exit
code, live load, the checkout's size), and, when the runner ran that job
name before, the same strip and sparkline for that job only with average,
longest and success rate (also on the runner pane), then `steps`: one
`det_bars` row per step, colored by result. `O` (`GET
repos/O/R/actions/runs/ID/attempts/N/jobs?per_page=100`, the job matched by
name, then runner name; `J_GH` pending / ok / err, kept until a rescan, not
by a `meta` re-run) adds a `github` section — result, `waited` (`created_at`
to `started_at`; the docs do not call `created_at` the queue time), labels,
the job's URL — or the API's reason in coral, and GitHub's steps (with
"Set up job" / "Complete job") replace the log's as `steps · github`. A GITHUB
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

Verified (2026-12-21, J1 job details): `RN_META_AWK` on fixture worker and
listener logs gives the same output under gawk 5.4, mawk 1.3.4 (`postgres:18`)
and busybox awk (`nginx:alpine`) — escaped quotes, nested `event` keys ignored,
a one-line `k`/`v` pair, a skipped step, a running job; `next_job` → `meta` →
`sizes` with `job_collect`, search by repository; `--list` on Windows Git Bash
and Linux; the process-tree sum on Windows (`Win32_Process`) and Linux (`ps`).
`bash check.sh --quick --no-frames`: 11 passed. Frames (`./check-frames.sh
runners`, new states `joblong`, `jobpend`): 16,492, 0 failures. Not verified:
a real runner's worker log.

Verified (2026-12-21, J2 GitHub record + sampled cpu): `o` with a stub `gh` on
Windows Git Bash and in `postgres:18` (mawk) — the request path
`repos/acme/web/actions/runs/987654/attempts/2/jobs?per_page=100`, the job
matched by name + runner name, `null` times, a `|` in a label, an HTTP 404 as
the coral row, a job without a run id refused; `rn_procs` reads a busy loop as
100.0 % on Linux (`/proc`) and real figures on Windows. `bash check.sh --quick
--no-frames`: 11 passed; `./check-frames.sh --quick runners`: 1,206, 0
failures; full sweep (`./check-frames.sh runners`, new states `jobgh`,
`jobgherr`): 16,612, 0 failures. Not verified: a real GitHub answer and
token, macOS.

Verified (2026-12-22, J3 runner name under each job): on Windows Git Bash, both
layouts — a click on either line of a job, a second click opens it, the last
job scrolls into view, one line per job under 6 list lines, the RUNNERS sheet
unchanged. `bash check.sh --quick --no-frames`: 11 passed; frames: the quick
grid 1,326 and the 40-200 x 8-50 sweep (now with `jobs`) 20,769, 0 failures.
Not verified: a real terminal, macOS and `/bin/bash` 3.2.

Verified (2027-01-02, cleaning, guard, queue, groups, GitLab): Debian 12 and
Alpine containers. Clean: done, no `--yes`, `--dry-run`, `--read-only`, busy,
unreadable worker, mount below, link and shared work folder refused, a job that
starts after the rename gets its folders back, root's files reported. Guard with
a real crontab on a tmpfs volume: 87 % to 61 %, second run nothing, changed file
refused. Queue, labels and groups with a stub `gh` (paging, 404, 422, mixed
scopes). GitLab with the real gitlab-runner 19.6.2 against a stub server:
register, rejected, verify, unregister; no token in output, `argv` or the action
log. Windows Git Bash on scratch folders: busy refused, clean done, the target
of an NTFS junction untouched. bash 3.2.57: `--help`, `--list`, `--json`,
`--check`, frames (quick, 1566). Not verified: GitHub's and GitLab's real
answers, the guard through Task Scheduler, macOS.

Verified (2027-01-02, against the real GitHub, a private test repository and a fine-grained token with
Administration and Actions, Debian 12): upgrade 2.338.2 to 2.339.1 of a running runner, as its owner, as root
in another account's folder and as a systemd service, each online again, a job done after it; rollback;
dry run; just-in-time as a user and as root with `ghrunner`: one job, registration gone; name taken (409),
bad token, a runner that does not start; `d` with GitHub's removal token. `up_swap` also in Git Bash and bash
3.2 with a stand-in program. Not verified: a real Windows or macOS runner, organizations, runner groups.

Limitations: at
most 1000 runners per scope; a Windows service can only be chosen when the
runner is registered and from an elevated shell; a runner started by hand
on Windows may end when its console closes; jobs are read from the newest
four listener logs (the runner deletes logs after 30 days) and their times
are UTC; the worker-log format (indented job-message JSON, the `github`
context as `k`/`v` pairs) comes from the `actions/runner` source, not from a
real log; macOS cpu % is `ps`'s decaying one-minute average; `O` reads the first
100 jobs of a run and needs read access to the repository (classic token:
`repo` for a private one; without gh or a token it says so); a service that runs as another user leaves files `c` and `d` need
sudo for; the queue shows waiting jobs as GitHub lists them at that moment.

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. Scope, version and last job of a runner;
branch and start of a job.
