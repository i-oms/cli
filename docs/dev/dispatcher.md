# Dispatcher contract (`cli.sh`)

Moved unchanged from `AGENTS.md` §4; "§" numbers still refer to
`AGENTS.md` and its tool files. Read this before changing what it covers.

**Commands**

| Invocation                                          | Behavior                                                                                                                                                                                               | Exit                                               |
| --------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | -------------------------------------------------- |
| `./cli.sh`                                          | opens the toolbox TUI on a TTY; otherwise usage + tool table                                                                                                                                           | 0                                                  |
| `./cli.sh list` / `ls` `[--json]`                   | tool table only                                                                                                                                                                                        | 0                                                  |
| `./cli.sh doctor [TOOL]`                            | the toolbox itself (bash, terminal, settings and every existing `state/` really writable) and each tool's `needs=` programs, found or missing on `PATH`, and the install command for apt, dnf, apk, pacman, zypper, brew or winget (`DOCTOR_PKGS`) | 0, 1 toolbox problem, 2 bad argument               |
| `./cli.sh notify [list\|add\|test\|send\|remove]`   | the channels of `lib/notify.sh`; targets and tokens come from a prompt or stdin, never from argv                                                                                                       | 0, 1 failed, 2 bad argument or unknown channel     |
| `./cli.sh find [--json] TEXT [TOOL…]`               | the rows of every `--list --json` that hold `TEXT` (see "Search")                                                                                                                                      | 0, 1 not found, 2 bad argument, 3 not found but a tool did not answer|
| `./cli.sh report [--md\|--html\|--json] [--out FILE]`, `--snapshot`, `--snapshots`, `--accept [NAME]`, `--diff [--json] [OLD [NEW]]` | describes the machine and says what changed since the accepted snapshot (see "Report") |
| `./cli.sh export FILE [--yes]`, `import FILE [--yes]` | the user's own settings as one `.tar.gz`, and back (see "Export and import") | 0, 1 failed, 2 bad argument, refused archive, or nobody to ask |
| `./cli.sh log [N]`                                  | the newest `N` (30) lines of the action log                                                                                                                                                            | 0, 2 bad argument                                  |
| `./cli.sh runbook [list\|show NAME\|run NAME\|trust NAME]` | the runbooks: list, print, walk step by step (needs a terminal), confirm (see "Runbooks") | 0, 1 stopped / failed / refused, 2 bad argument, unknown name or no terminal |
| `./cli.sh completion bash\|zsh [NAME]`              | prints the profile line that turns on Tab completion                                                                                                                                                   | 0, 2 bad argument                                  |
| `./cli.sh help` / `-h` / `--help`                   | usage only                                                                                                                                                                                             | 0                                                  |
| `./cli.sh <tool> [args…]`                           | runs that tool, passing all args through                                                                                                                                                               | tool's status                                      |
| `./cli.sh install [--name N] [--bin DIR]`           | writes a launcher shim into a directory on `PATH` and adds that directory to the shell profile; refuses when no `vX.Y.Z` release tag exists                                                            | 0 / 1                                              |
| `./cli.sh uninstall [--name N] [--bin DIR] [--yes]` | removes the shim, its install folder and its PATH line (folder only via the installed command, and only after a `y` or `--yes`)                                                                        | 0 / 1                                              |
| `./cli.sh update [REF] [--check] [--force]`         | fetches and fast-forwards to the newest version tag (or `REF`); `--force` resets hard over local changes                                                                                               | 0, 1 if update available (`--check`) or on failure |
| `./cli.sh version` / `-v` / `--version`             | re-stamps and prints the project version, plus git describe when that adds detail                                                                                                                      | 0                                                  |
| `./cli.sh <tool> VERB [ARG…] [--yes] [--confirm NAME]` | runs one action without the TUI ("Scriptable actions" below); an unknown word exits 2 |
| `./cli.sh @HOST[,HOST…] [tool] [args…]` | the same command on a machine reached by ssh ("Remote" below); `@HOST --clean [--yes] [--confirm HOST]` removes the copy there |
| unknown tool                                        | error + tool table on stderr                                                                                                                                                                           | 2                                                  |

The TUI follows `DESIGN.md`: header, group tabs (`ALL n` plus one per
non-empty `group=` from `tool.conf`), tool list with details pane (command,
folder, entry, group, state), search that spans all groups, help and
settings overlays, mouse select/run and tab clicks, `←`/`→`, `Tab`/
`Shift-Tab` and `h`/`l` to cycle groups, a `u`
action that removes the launcher command (confirmed on an action screen, toast on
return), compact mode below 64×16 and a clipped notice below 40×8. Its preferences live in
`settings.conf` at the repo root (next to the dispatcher's entry). Launching a
tool from the TUI holds it in the dispatcher, not in place of it, and never
drops to the shell screen (`host_tool` in `lib/tui.sh`, which tools use too to
open each other): `term_suspend` leaves raw mode but keeps the
alternate screen, `draw_handoff` shows `CLI TOOLBOX › <tool>` with an
"opening <tool>…" line, and the tool runs as a child on that same screen. A
hosted tool ends with `leave_term`, which hands the screen back as it is, so
the round trip has no flash of the shell. A plain tool's output (and any
prompt it leaves) prints under the hand-off header and stays readable, and an
Enter step in the dock (`act_after`) returns to the toolbox with a refreshed list and a status
toast. `restore_term` leaves the alternate screen only when this process
entered it (`ALT_ON`). The child gets
`TOOLBOX_HOST=1`; a tool that exits with `HOST_RC_BACK` (200, its `q`/`b`) returns
straight to the list without the Enter step, and `HOST_RC_QUIT` (201, its
`Q`/`Ctrl-C`) quits the toolbox too (`QUIT_ALL`, DESIGN.md §6). Any other code
keeps the Enter step. `./cli.sh <tool>` still
`exec`s — only the interactive path owns the loop. Non-TTY output is unchanged,
which is what keeps scripts and the frame harness working.

**Discovery:** every `tools/<name>/` containing a `tool.conf` is a tool. The
folder name is the command name (case-sensitive), order is glob order
(alphabetical). Folders without `tool.conf` are silently ignored. There is no
registry file to edit.

**Metadata format** (`tool.conf`, plain `key=value`, parsed without executing
the file):

```ini
name=Agents                                  # display name
desc=Install, open and manage ... agents     # one line for the table
entry=run.sh                                 # file inside this folder
group=dev                                    # optional: system|network|dev|data
needs=npm ?node                              # programs it uses, for `doctor`
verbs=start NAME|stop NAME                   # optional: actions without the TUI
```

Missing `entry` defaults to `run.sh`. `group` is optional: `system`,
`network`, `dev` or `data`; missing or any other value means `other`. It
drives only the TUI group tabs and the `GROUP` column of `./cli.sh list` —
the command name (the folder) and the alphabetical `ALL` order never
change. Comments and blank lines are ignored.
Values may contain `=` (everything after the first `=` is the value).

`needs=` is a list of words, empty when the tool needs nothing: `a|b` means one
of them is enough, a leading `?` makes it optional, a trailing `@linux`,
`@macos` or `@windows` limits it to that system. Every program in it must be
named in "What each tool needs" of `docs/tools.md`; `check.sh` compares the two.

**Scriptable actions.** `./cli.sh <tool> VERB [ARG…] [--yes] [--confirm NAME]
[--dry-run] [--read-only]` runs an action without the TUI. `verbs=` lists them,
`|`-separated, each with its arguments (one in `[brackets]` is optional); help,
completion and the argument count all come from that line. The tool's last `case`
hands every other word to `act_cli` (`lib/tui.sh`), which parses the flags and
calls the tool's `cli_verb VERB ARG…`. Rules:

- A verb is an existing key. `cli_verb` scans, selects the row (`cli_sel`) and
  calls the key's own function, so the guards are the same code. A wrong name is
  `cli_bad "why"`; already as asked is `cli_same "text"` (exit 0: an action can
  be repeated).
- Questions go through `confirm_yes` or `ask … [y/N]` (`--yes`), `ask_name` for a
  typed name (`--confirm NAME`, may repeat), `ask_opt` for a choice (takes its
  default) and `confirm_extra` for a follow-up that does more than was asked
  (**`--yes` never covers it**: the answer is no). On a terminal they are asked;
  without one a missing flag refuses and is named. A plain `ask` needs a
  terminal. On a PROD machine a yes also needs `--confirm HOST`.
- When a question comes after the first change, ask it up front with `cli_ok`, so
  a refusal never leaves half a change.
- Exit: the first failing command's own code; 2 = wrong usage, unknown word or
  name, refused, or stopped by read-only mode; 0 in a dry run. `run_shown` and
  `quick` count by themselves; code that changes something directly, or finds out
  later that it failed, calls `cli_done RC`.
- Without a terminal `sudo` runs as `sudo -n` (no password can be typed), and
  output passes through a file, so `x=$(…)` does not wait for a service the
  command started. That merges stderr of the command into stdout.
- This is a public interface: verbs and exit codes may be added, not changed.
  In all tools an unknown word or option exits 2 (`check.sh`).

**JSON output.** Every tool answers `--list --json` (or `--json`) from its
`print_json`, next to `print_plain` and fed by the same scan, through the
writer in `lib/util.sh`: `js_open tool`, `js_val key value …`, `js_table name`

- `js_row key value …`, `js_close`. A key ending in `#` is a number and in `?` a
  boolean (the suffix is dropped); an empty or invalid value becomes `null`.
  `tool` and `version` belong to `js_open`: name a program's version
  `<program>_version`, and never give a table the name of a value. Nothing is cut
  or coloured, secrets are masked as in the tables, stderr stays empty and the
  exit code is `--list`'s. It needs `lib/util.sh`; a lone tool folder says so and
  exits 1. `check.sh` parses every tool's output. This is a public interface:
  adding a field is fine, renaming or removing one raises `version`.

**`--check [NAME…] [--quiet] [--json] [--notify CHANNEL]`.** `lib/check.sh`
holds the contract and the exit codes (0 ok, 1 warning, 2 critical, 3 unknown).
A tool's `tool_check` calls `ck_begin`, scans once, reports each thing with
`ck_add` (`na` for what this system can never tell; the healthy ones too: that is how a named thing is known to exist) and
ends with `ck_end`. It never asks and needs no terminal. "Could not look" is
`unknown`, never `ok`. A tool with nothing to check exits 3, because falling
through to the plain list would exit 0. `check.sh` runs all of them. Two older
forms differ and stay, since scripts use them: `logs` (1 = over the threshold,
2 = bad search, 3 = no source) and `health` (same codes, its own metric names;
it has its own checks, and asks backup, ssl, docker and cron for theirs).
`net --check --notify` tells the channel only when a check changes between up and
down, not on every failing run.

**Action log.** `run_shown` and `quick` (`lib/tui.sh`) record what they ran
through `act_log` into `actions.log` at the root: `time|tool|exit|command`,
`-` as exit for a cancelled job, mode 0600, trimmed to 2,000 lines at the first
write of a process. Only `SHOWN` is logged, masked once more by `act_mask`. A
change made any other way is not logged. `TOOLBOX_NO_LOG=1` (set by
`check-frames.sh`) turns it off, `TOOLBOX_LOG_FILE` moves it.

**Runbooks.** `lib/runbooks.sh` (`rb_*`) reads and walks `runbooks/NAME.md`; `cli.sh`
only loads it (`need_runbooks`) for `runbook` and the TUI's `R`. The format is in
`docs/guide.md`; `rb_parse` is its one reader.

- **A line it cannot read makes the runbook "broken"**: it does not run at all. Control
  characters are refused in every line, and invisible or reordering characters and tabs
  in a command, so what is shown is what runs.
- **Trust** is health's rule for `custom.conf`, shared as `ut_trust_ok` / `ut_trust_save`
  (`lib/util.sh`): the file's `cksum` in `state/runbooks/NAME.trust` (examples in
  `state/runbooks/examples/`). `rb_take` copies the file once; that copy is
  checked, shown, confirmed and run, so an edit in between has no effect. An edit with
  `e` asks too, right after the editor.
- **Running:** `run_shown "$BASH" -c COMMAND`, which keeps the terminal (`act_direct`)
  and passes the gate; `cmd_label` in `cli.sh` prints and logs the command line alone.
  Input typed while a command ran is dropped (`rb_flush`): it must not answer the next
  question. A `y` on a PROD machine goes through `prod_typed`.
- **Log:** tool `runbook`, a line per command, then one line with the exit code and time of
  every step (the format has no field for a time); its exit is 0, 1, or `-` when stopped.
- Exit codes: 0 done, 1 stopped, refused or a step failed, 2 wrong use or no terminal.
- `RUNBOOKS_DIR` and `RUNBOOKS_STATE` move both folders (tests). Remote mode copies
  neither the runbooks nor the examples: they are data, not program files.

**Dry run and read-only.** `--dry-run` and `--read-only` are taken out of the
arguments wherever they stand and exported as `TOOLBOX_DRY=1` /
`TOOLBOX_READONLY=1`, so every tool sees them; the gate is in `lib/tui.sh`
(DESIGN.md §6). `install`, `uninstall`, `update` and `notify add` / `remove`
ask it through `cli_gate`: a dry run then exits 0, a refusal 1. `update
--check` still fetches. Alerts (`nt_send`) are held back by a dry run only. Without
`lib/tui.sh`, `update` still runs unless a mode was asked for.

**Notifications.** `lib/notify.sh` (`nt_*`, data library, needs `lib/util.sh`)
sends to the channels in `notify.conf`: `name|kind|options|target`, the target
last because a command may hold `|`. Rules: the file must be the user's own and
closed to others (not checkable on NTFS); URL, token and body reach `curl` as a
config on stdin; `curl -q`, no redirects, TLS verified; only `nt_show` output
may be printed. `nt_send` returns 3 for a message held back by `min=` or
`quiet=`, and marks a message as sent only after success.

**Completion.** `completions/toolbox.bash` is sourced with the command name and
the root. `install` writes it as its own marked block, one per command name,
because the `PATH` block is skipped when the folder is already on `PATH`;
`uninstall` removes it. Add a new command or tool flag to its word lists.

**Entry resolution (command path):** if the entry file is executable, `exec`
it. If it is not executable but ends in `.sh`, run it with `bash`. Otherwise
fail with a message. Missing entry file also fails (status 1). Because
`./cli.sh <tool>` `exec`s the tool, there is no post-tool hook on that path and
the tool's exit status is the dispatcher's; the TUI path runs it as a child
(see above).

**Reserved names:** `list`, `ls`, `help`, `-h`, `--help`, `install`, `uninstall`,
`update`, `version`, `-v`, `--version`, `log`, `find`, `report`, `runbook`, `export`, `import`, `completion`, `doctor`, `notify`. A tool folder with one of these names, or one
that starts with `@`, can never be dispatched.

**Search.** `cmd_find` runs `--list --json` of every tool, eight at a time
(`find_worker` claims the next one), each under `ut_tmo` (`FIND_TIMEOUT`, 20 s, Windows 45), and
filters the rows with `UT_ROWS_AWK` + `FIND_AWK`. The match is on the row as printed, all
values joined, so a new tool with `--list --json` is searched without any change. `map`
is left out unless named (`FIND_SKIP`: it runs ten others again), and so are rows of
`proc` that are this search itself. The TUI's `f` runs the same command with
`TOOLBOX_FIND_OUT=FILE`, shows the rows (`find_pick`) and opens the tool with
`TOOLBOX_SEARCH=TEXT`; `sheet_loop` in `lib/tui.sh` puts that in the search bar and goes
to the first sheet with a match (`sheet_seek`).
Of several matches the row whose name holds the text as a whole word is selected (`80` before `8080`).
`sheet_open_tool NAME TEXT` uses the same variable for the jumps of `O`.

**Report.** `cmd_report` asks the tools named in `RP_SPEC` (`lib/report.sh`) for
`--list --json` (`ask_tools`, shared with the search; `REPORT_TIMEOUT`, 60 s each) and
writes one `js_*` file: the head, one table per id, and `not_read`. The Markdown and
HTML pages and `--diff` are made from such files only.

- **`RP_SPEC` is the one place** that says which tables and columns count: `*` is part of
  a row's name, `!` a change of it is reported, `~` the same but not when one side is
  empty, no mark = shown only. **What moves by itself (sizes, PIDs, last runs) must stay
  without a mark**, else every comparison reports it. Rows that come and go by themselves
  are left out in `RP_PICK_AWK` (fail2ban's own rules, high UDP ports and mDNS, a login's services).
- **What could not be read is never "removed":** a tool without an answer, or one that says
  it needs root, puts its tables in `not_read`, and `--diff` leaves them out on both sides.
  Tables that depend on the account are left out when two accounts took the reports.
- **Secrets:** every text goes through `act_mask` before it is written, so snapshots
  hold what it hides neither. It knows the usual forms, not every program: a new pattern
  belongs in its lists (`AM_ANY`, `am_cmd`), not here.
- **Files:** `state/snapshots/YYYYMMDD-HHMMSS.json` (git-ignored, mode 600 in a 700 folder;
  `REPORT_DIR` moves it), the newest 30 and always the accepted one, whose name is in
  `accepted`. `--diff` ends with 0 no change, 1 changes, 2 wrong use, 3 something that was
  read before could not be read now, or no report could be made.
- **Remote:** `@host report` runs there and keeps its snapshots there; `--out` names a file
  on this machine.
- `health` runs `report --diff --json` for its `drift` check.
- **New tables and old snapshots:** the head has `tables`, the ids the report was asked for (`RP_IDS`).
  A table that one side does not know is "not compared" and does not change the exit code.
  `proxy_sites` and `proxy_servers` come from `proxy --list --json`; servers that Traefik did not read from
  a file are left out, since Docker gives them new addresses.

**Doctor.** `DOCTOR_PKGS` has one row per command: apt, dnf, apk, pacman, zypper, brew, winget, `-` = no
such package. One unknown name stops a whole `apt-get install`, so an apt name must exist in Debian stable,
oldstable and the Ubuntu LTS. Commands that come with the system have no row. `doctor_state` writes and removes
`.doctor.PID` in `state/` and each `tools/*/state` that exists; a folder that refuses makes the exit code 1.

**Export and import.** `cmd_settings` runs `ex_export` / `ex_import` of
`lib/export.sh`. Both work on this machine only (refused after `@host`).

- **`EX_SPEC` is the one allow-list**, for both directions (plus
  `tools/hosts/profiles/NAME.hosts`). A new git-ignored `.conf` goes there or in `EX_NOT`
  (secrets and state); `check.sh` fails when it is in neither. Only the files in the
  toolbox folder count, not one a tool was pointed at with a variable. `notify.conf` is
  never exported. A file with a line `act_mask` would mask is named, not left out.
- **An archive is hostile.** `ex_unpack` unpacks it once, up to 64 MB, and refuses all of
  it for a name that is not on the list (so for `..`, absolute paths and folders too), a
  name twice, a link or other special member, too many or too big files, a control
  character in a file, or a second layer of compression (bsdtar opens one by itself).
  It then looks at what really arrived. `ex_export` reads its own archive back the same way.
- **Each file** is shown as a diff (control characters as `?`, secrets as `***`) and asked
  for. In a file that holds commands the new lines are **not** masked or cut (`ex_show`,
  `ex_commands`): nobody can say yes to a line they do not see. As root, what is made
  belongs to the owner of the toolbox folder (`own_like`, `lib/tui.sh`); `--yes` takes all. Without a terminal it needs `--yes` or `--dry-run`. The old file
  goes to `state/replaced/YYYYMMDD-HHMMSS-PID/` (git-ignored, the newest 10 stay), then the
  new one is moved into place with the old one's mode. Links are never followed.
- **Commands do not get trusted.** Importing `tools/health/custom.conf` removes
  `state/custom.trust`, so health asks again. Hooks of `tools/backup/jobs.conf` that
  are new here wait for `backup --trust` (`ex_hooks`, tools/backup/AGENTS.md "Imported hooks"). A new
  file that holds commands belongs in `ex_commands`.

**Remote.** `cmd_remote` (`rt_*` in `cli.sh`) runs a command on another machine
with nothing installed there; it needs `sh`, `bash`, `tar`, `gzip` and `mktemp`.

- **What is copied:** the allow-list in `rt_files` (`cli.sh`, `lib/*.sh`, each
  tool's `tool.conf` and entry, three named files). **A new file that a tool reads
  at run time must be added there**; `check.sh` fails when a tracked one is
  missing. Settings, data and anything git-ignored never leave this machine.
- **Where:** `~/.cache/cli-toolbox/app/`, one folder for every version, closed to
  other users and owned by the login (`tar -o`). `.remote-stamp` holds the version
  and a checksum of the files; `.remote-files` lists them, so a new copy replaces
  or removes program files only and what the tools saved there stays.
  `.remote-sums` tells which program files were edited there: they are kept as
  `FILE.edited`. `app.lock`, which holds the sender's pid, keeps two senders apart.
- **Connections:** the run script checks the stamp and exits 113 (`RT_STALE`)
  before starting anything; only then the files are sent (`RT_SHIP`) and the
  command runs again, at most three times when another version keeps replacing it.
  A command's own 113 comes back as 1, so nothing ever runs twice. Input that is
  not a terminal, and `--check`, ask for `help` with an empty stdin first: the real
  input is read once, and a login shell that runs nothing is not taken for an answer.
- **Quoting:** `rt_q` puts everything in single quotes. Not `printf %q`: its
  `$'…'` is unknown to `dash` and `ash`. Backslashes stay outside the quotes,
  because `fish` reads them inside. The scripts themselves go as one line through
  `printf %b`: `csh` takes no newline in quotes. Host names are checked against a pattern
  and may not start with `-`.
- **What travels:** `TOOLBOX_REMOTE` (the header's `@host`), dry-run and read-only
  mode (also from this machine's `settings.conf`), `TOOLBOX_PROD`, and the `prod=`
  patterns as `TOOLBOX_PROD_NAMES`: `prod_set` compares them with the remote's own
  name and with the name used here.
- **Tags:** `tag:NAME` in the host list stands for the hosts of `hosts.conf` with
  that tag (`lib/fleet.sh`) and those with a `# tags:` comment in `~/.ssh/config`
  (`fl_ssh`, read only; `hosts.conf` wins); `all` is every one of `hosts.conf`. `TOOLBOX_RT_BATCH=1` (the fleet
  tool) never lets `ssh` ask and keeps the codes 255 and 92 with `--check`.
- **`--clean`** removes `app` and its temporary folders only. `RT_DATA` lists the
  data, the edited program files and the cron lines, and ends with `end`: without
  it nothing is removed. The PROD question goes by the server's own name too.
- **Exit code:** the remote command's; 255 = no connection, 92 = the machine
  cannot run the toolbox. With `--check` both are 3 (unknown). Several hosts:
  `--list` / `--check` / `list` / `doctor` / `version` / `find` only, eight at a time,
  without password prompts; the worst code wins (for `--check`: 2, 1, 3, 0).
- The copy itself is not a change in the sense of dry-run and read-only mode;
  `--clean` is. In the TUI `@` opens it (`remote_screen`), hosts from `sk_hosts`.

**Install and update.** `bootstrap.sh` is the paste-and-run wrapper around
these commands: `curl …/bootstrap.sh | bash` resolves the newest version tag
(`vN.N.N`, compared numerically — no `sort -V`/git 2.18-only flags), clones
it with `--depth 1` (so `update` keeps working) or downloads the tag archive
when git is absent, then runs `cli.sh install`. No version tag means exit 1
with a clear message; `--ref REF` / `TOOLBOX_REF` still selects an explicit
branch or tag. Without git, the tag list comes from the GitHub tags API (curl
is already required on that path); a non-GitHub `TOOLBOX_REPO` with no git
cannot list tags and aborts. Re-running it on an existing folder only re-links
the command. Its usage text is a heredoc — a piped script has no `$0` to `sed`.

`cli.sh install` itself also requires a release: `require_release` resolves the
checkout's `vX.Y.Z` tag (a git checkout via `latest_tag`; a copied/tarball
folder via the `.toolbox-release` marker bootstrap's no-git path writes) and
refuses with a "no release found" error when there is none. So a plain clone
with no tag cannot be installed until a release is tagged.

**One version for the whole project.** The version _is_ the release tag; no
script carries a version number (the old `VERSION="1.1.0"` in `cli.sh` and
`VERSION="2.0"` in the agents tool are gone, so there is nothing to bump).
Every screen shows `TOOLBOX_VERSION`, set by `resolve_version <root>` in
`lib/tui.sh`, which reads the git-ignored `.toolbox-release` stamp (line 1 the
`vX.Y.Z` tag, line 2 that tag's commit) and `.git/HEAD` (refs, `packed-refs`,
detached HEAD and worktrees) **without forking**: `git describe` costs ~1 s on
Windows. It yields `vX.Y.Z` (HEAD is the release), `vX.Y.Z+dev` (HEAD has moved
past it) or `dev` (no valid stamp). `stamp_release` in `cli.sh` writes the stamp
from git (nearest strict tag reachable from HEAD) after `install`, after every
`update` and on `version`; bootstrap's no-git path writes the tag line only.
The toolbox TUI re-stamps in the background (`bg_start stamp_release`, after
the first frame) when it starts as `dev` or `+dev`, so a stale or missing stamp
heals itself. Never reintroduce a version constant in a script.

`install` writes a 3-line shim whose last line is
`TOOLBOX_SHIM="$0" exec <cli.sh> "$@"` (default command
`toolbox`, default directory the first writable one already on `PATH`:
`~/.local/bin`, `~/bin`, `/usr/local/bin`), not a symlink: symlinks need extra
privileges on Windows and can point across drives. The shim carries a `#
toolbox-launcher` marker, so `install` never overwrites and `uninstall` never
deletes a file it did not write. Both commands default to the directory of the
marked shim already on `PATH` (`installed_bindir`) and only fall back to
`pick_bindir` when there is none, so `toolbox install` / `toolbox uninstall`
act on the very command you are running even for a custom `--bin` directory.
`TOOLBOX_SHIM` is how that identity travels: the shim exports its own path, so
a bare `uninstall` (or the TUI's `u`) removes `tb` when the command is named
`tb`, without any flag. Older shims lack it; the `toolbox` default still works. `ROOT` is resolved through `self_dir`, which
follows a symlink chain by hand (`readlink -f` does not exist on macOS), so a
hand-made symlink to `cli.sh` also works; every other path stays resolved from
the script, never `$PWD`.

After writing the shim, `install` also puts its directory on `PATH` via
`ensure_on_path`: it appends a marked block (`# >>> cli-toolbox PATH >>>` …
`# <<<`) to the user's profile — `~/.zshrc` for zsh, `~/.bashrc` (plus
`~/.bash_profile` when it already exists, since a bash login shell reads that)
otherwise, and a `fish_add_path` hint for fish (different syntax, not edited).
The block is idempotent, so a re-install never duplicates the line; no profile
file is created and `~/.profile` is never shadowed. With no `HOME`, or when
nothing can be written, it falls back to printing the `export PATH=…` line.
`uninstall` removes that marked block again (only the lines it added).

`uninstall` removes the launcher shim, the install folder and the marked PATH
block — one meaning, remove everything. The folder is deleted only when run
through the installed command (`TOOLBOX_SHIM` set, owned, and — `shim_runs_here`
— a shim whose exec line starts this very folder's `cli.sh`; the variable is
inherited by any shell opened from a toolbox session, so it alone proves
nothing), and only after the folder was named and `y` answered (`--yes` for
scripts; with no terminal and no `--yes` the folder is kept): an install made
from a working clone is a git checkout too, so nothing in the folder tells
the two apart. Run as `./cli.sh uninstall` from a source checkout it
removes the shim and refuses to delete the folder (it may be the repo).
`remove_path_block` leaves a profile whose end marker is missing untouched
and writes in place (`cat >`), so a symlinked profile stays a link. The
folder is removed via an `EXIT` trap (`trap 'rm -rf "$ROOT"' EXIT`) so the
running script is deleted only after bash has finished reading it. The TUI's
`u` action removes only the command (the folder is kept, since the toolbox is
running from it).

`update` needs `git` and a real checkout — it prints the reason and exits 1 for
a copied folder. It fetches `origin` (tags included), compares `HEAD` with the
newest version tag (or the `REF` argument, branch or tag), and fast-forwards
only when the tree has no changes to tracked files (`--untracked-files=no`, so
git-ignored `settings.conf` never blocks) and no local commits diverge. With no
version tag on the remote it stops and exits 1; it never rewrites history and
never touches ignored state. `--force` (`-f`) is the escape hatch for the git
errors a shallow tag clone can hit: it compares `HEAD` to the target commit
directly (not `rev-list`, unreliable on `--depth 1`) and runs `git reset --hard`
to that commit, discarding local tracked changes and ignoring divergence while
leaving ignored state (e.g. `settings.conf`) in place. `--check` and `--force`
cannot be combined. The core commands (`list`, `help`, `<tool>`, both
TUIs) must keep working without git installed.

The fetch, merge and reset run through `upd_run` (cli.sh): backgrounded with
output captured to a `mktemp` file — an internal detail, never shown on
success, so no commit list or git chatter follows an update, only
`Updated to <new>. Restart the toolbox to use it.` On a TTY the shared
spinner (`spin_next`/`SPIN_FRAMES` from lib/tui.sh) redraws the step's line
while it runs; without a TTY the plain `fetching`/`updating` lines print as
before and nothing spins. A failure still prints the captured git output.
Update never restarts the toolbox itself (owner decision, 2026-12-20) — the
completion message is the restart instruction. `--check` still previews up
to 10 commits with `git log --oneline`.

**Update notification.** The TUI (`./cli.sh` with no args on a TTY) checks the
`origin` remote at most once a day — a background `git ls-remote --tags origin`
after the first frame, sequenced after the stamp job — and caches
`checked`/`latest`/`dismissed` in `.update-check` next to `cli.sh`
(git-ignored, parsed, never sourced). When the newest remote `vX.Y.Z` tag is
newer than this checkout's version it shows the shared update box
(`draw_update_box` in `lib/tui.sh`; HELP/SETTINGS outrank it in `draw_frame`
and it hides while searching): current -> new plus `toolbox update`. The
first key or click dismisses it (consumed, so it does not also act) and
snoozes that exact version in the cache, recording the build that dismissed
it (`snooze_base`); a newer release than the dismissed one, or the same
version on a different build, pops up again. A cache written before that
field existed has no build to attribute the snooze to, so it does not
suppress a popup. `U` in the dispatcher TUI forces a fresh check (popup or
toast; an explicit press overrides the snooze), `TOOLBOX_NO_UPDATE_CHECK=1`
disables the automatic check, and everything stays silent without git,
without `.git`/`origin`, or on a `dev` build with no stamp. Failed attempts
cache the try time (the last tag seen is kept), the job shares the one
background slot and is killed on exit, and no other command or tool shows the
popup. The header badge (`↑ vX.Y.Z`, DESIGN.md §5) is shown everywhere:
`resolve_version` (lib/tui.sh) reads the cache's `latest=` once at startup
(`upd_badge_read`, builtins only) and `upd_apply` refreshes it when the
check ends. The snooze does not hide it; updating does (the base catches up).
A tool shows what the toolbox last cached: one only ever run on its own shows
no badge until the toolbox has checked once.

**Releases.** Pushing a tag runs `.github/workflows/release.yml`. Its `validate`
job accepts only `vX.Y.Z` (three numeric components, no leading zeros, no
prerelease/build suffix); any other tag fails and never reaches the `release`
job. A valid tag runs `bash check.sh --quick` and creates a GitHub release with
generated notes through the runner's `gh` CLI and `GITHUB_TOKEN` (idempotent: an
existing release is left alone). The bootstrap and `update` selectors use the
same regex, so an invalid tag can never be installed automatically. An explicit
`--ref` / `update REF` still accepts a branch or arbitrary tag as an escape
hatch.
