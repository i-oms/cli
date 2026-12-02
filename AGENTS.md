# AGENTS.md — Working Instructions for AI Agents

Read this before changing anything. It describes what this repository is, the
contracts that must not break, and how to verify work without a real terminal.

Companion docs: [README.md](README.md) (user guide: install, use, update),
[CONTRIBUTING.md](CONTRIBUTING.md) (contributor rules and verification),
[CHANGELOG.md](CHANGELOG.md) (released changes per tag),
[CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) (Contributor Covenant 2.1),
[DESIGN.md](DESIGN.md) (the shared TUI design system — mandatory for every
tool), [tools/agents/PLAN.md](tools/agents/PLAN.md) (the agents tool's task
status, design notes and verification log) and
[tools/docker/PLAN.md](tools/docker/PLAN.md),
[tools/nginx/PLAN.md](tools/nginx/PLAN.md) and [tools/ssl/PLAN.md](tools/ssl/PLAN.md) (the
same for the docker, nginx and ssl tools).

---

## 1. What this project is

A dependency-free Bash **toolbox** for terminal utilities.

- One small dispatcher (`cli.sh`) discovers tools, lists them, runs one, and
  hosts the interactive toolbox TUI.
- Every tool is a **self-contained folder** under `tools/` with its own
  metadata, entry script, config and data. Dropping the folder in is the only
  installation step; the one thing tools share is the TUI runtime in
  `lib/tui.sh`.
- Four tools exist today: `agents` (the Agent Launcher TUI), which installs,
  opens and manages CLI coding agents; `docker` (the Docker Manager TUI),
  which manages containers, images, volumes, networks, compose projects and
  disk usage through the `docker` CLI; `nginx` (the Nginx Manager TUI), which
  manages sites, config files, logs and the nginx service; and `ssl` (the SSL
  Manager TUI), which inspects certificate files and live endpoints, drives
  certbot and creates keys, CSRs and self-signed certificates with `openssl`.
  docker, nginx and ssl are "sheet tools" built on the sheet layer in
  `lib/tui.sh` (DESIGN.md §5).


There is no build step, no package manager, no test framework, and no runtime
other than Bash (plus `node`/`npm` on the host for the agents tool's job, not
for the script itself).

Supported hosts, all first-class: **Windows + Git Bash**, **macOS** (including
stock `/bin/bash` 3.2, no Homebrew bash required) and **Linux**. Paths contain
spaces (`C:/Users/Sharafas OM/Desktop/work/cli`), so **quote every path
variable**.

---

## 2. Invariants — do not break these

1. **Plan first, work second, mark it complete — the primary working rule, no
   exceptions, no size threshold.** The plan file is the handoff contract: any
   agent may be cut off at any moment, and a new one has only the repository to
   go on. The order is fixed:
   - **Before touching any file:** read the existing plan, add the task with its
     goal, scope and the steps you intend to take, and mark it `active`.
   - **While working:** mark each step `done` as it lands — before starting the
     next one — never all at the end. The plan tracks reality, not history.
   - **After finishing:** capture anything the next agent needs (verification
     results, known limitations, decisions) in the durable doc it belongs to —
     `CHANGELOG.md`, code comments, `AGENTS.md`/`DESIGN.md` — then **remove the
     task from the plan file**. Work is not finished until the plan reflects
     reality; a finished task does not stay in the plan (invariant 13).
   - **A one-line edit still gets a one-line entry.** "Too small" is not an
     exemption; if it is genuinely trivial, say so in a single line.
   - Store the plan next to the work it covers: project-wide work in `PLAN.md`
     at the repo root, tool-specific work in `tools/<name>/PLAN.md` (the agents
     tool's is `tools/agents/PLAN.md`).
   - Required contents: goal and scope, decisions made, a status table
     (active / blocked — completed tasks are cleared, not listed), the exact
     verification commands with their latest results, known limitations, and the
     next concrete step.
   - When you stop for any reason — context loss, crash, timeout, a brand-new
     session — leave the plan accurate so the next agent continues without
     re-deriving the work.
2. **Cross-platform is the first technical requirement — Windows, macOS and
   Linux must all run — strictly required, no exceptions.** Verify portability
   before style. Concretely:
   - Target the lowest common shell: stock macOS `/bin/bash` 3.2, Linux bash
     4/5 and Git Bash. **No bash 4+ syntax:** `${var,,}` / `${var^^}`,
     `declare -A`, `mapfile`/`readarray`, `${var:1:-1}`, `${arr[-1]}`,
     namerefs (`local -n`), `[[ -v x ]]`, globstar, `&>>`, `|&`. For
     case-insensitive search use `shopt -s nocasematch` (restored after the
     match), not `${var,,}`.
   - **Fractional `read -t` timeouts are bash 4+.** On bash 3.2
     (`BASH_VERSINFO[0] < 4`) use whole seconds via the `READ_TMO` global, and
     never treat a `read -t` failure as EOF — bash 3.2 returns 1 there while
     bash 4+ returns >128.
   - **No GNU-only flags** for `sed`, `grep`, `tr`, `stty`, `tput`, `stat`,
     `readlink`, `date`, `mktemp`, `sleep`. BSD userland must accept every
     invocation (`stty size` is portable; `sed -i ''` is not).
   - **Scripts are LF-only** (`.gitattributes` enforces it — a CRLF shebang
     fails on macOS with `bad interpreter`), start with
     `#!/usr/bin/env bash`, and are committed executable (`100755`). They must
     also work when started as `bash cli.sh`, so a checkout never depends on
     the executable bit.
   - Platform specifics (OS label, terminal size, package manager, home paths)
     go through the existing detection code; never add a hardcoded
     `uname`/`OS` branch somewhere else.
   - Report which platforms you could actually run and which you could not
     (§6). "It works on Windows" is not a portability claim.
3. **Share the UI, never copy it — strictly required, no exceptions.** Every
   TUI in this repository sources [`lib/tui.sh`](lib/tui.sh); nothing keeps a
   private copy of the theme. Reuse is the default, not a preference:
   - Shared appearance and behavior — palette, accent variants, gradient, text
     and width helpers, settings parsing, key decoding, overlay box, frame
     drawing, terminal setup/restore — lives in `lib/tui.sh` and nowhere else.
   - New shared behavior goes into the library first, then into the tool. If
     two tools need the same non-UI helper, extract it beside the library
     instead of pasting it twice.
   - A defect in shared code is fixed once, in `lib/tui.sh`. Never patch a copy
     inside a tool, and never "temporarily" fork a helper.
   - `./check-theme.sh` must pass: it fails when an entry script does not source
     the library or redefines a function the library owns.
   - If reuse genuinely cannot apply, record why in the plan file before
     writing the duplicate.
4. **One visual language for every tool — strictly required.** All current and
   future tools must reuse the Agent Launcher theme exactly as specified in
   [DESIGN.md](DESIGN.md): the palette tokens and accent variants, color-depth
   fallbacks, glyph set, 2-cell margins, header/tabs/content/footer structure,
   overlay boxes, search bar behavior, key map, mouse semantics, settings
   contract and terminal restore. A tool's UI is not done until it matches that
   system at full and compact sizes. Do not invent a second theme, a new color,
   emoji, custom borders or a different help/settings pattern. If the system
   genuinely lacks something, extend `DESIGN.md` first, then implement it.
5. **Keep modules self-contained.** A tool's config and state live inside its
   own folder and are resolved relative to its entry script, never relative to
   the caller's working directory. Do not add a central registry of tool paths.
   The single exception is `lib/tui.sh`, the shared TUI runtime: it belongs to
   the toolbox, not to any one tool, so a tool resolves it from its own location
   (`../../lib/tui.sh`) and never from `$PWD`. Never copy a theme helper into a
   script — `./check-theme.sh` fails when a function is defined twice.
6. **Keep each tool entry directly runnable.** `tools/<name>/<entry>` must work
   on its own (`./run.sh`), not only through `cli.sh`. A folder copied out of
   the toolbox keeps its non-interactive paths (`--list`, `--help`, non-TTY)
   working and prints a clear error if the TUI cannot reach `lib/tui.sh`.
7. **No new dependencies** for the dispatcher or the agents TUI: Bash builtins,
   `printf`, `stty`, `tput`, `command -v`, `npm` at runtime. Do not reach for
   `jq`, `python`, `dialog`, `fzf`, etc. The one exception is `git` in
   `cli.sh update`, which must be optional: every other command keeps working
   when git is absent or the folder is not a checkout.
8. **The interactive render path must stay fork-free.** Drawing helpers write
   into variables with `printf -v`; never call `$(...)`, `wc`, `sed`, `awk` or
   similar while rendering. Forks inside `render` cause visible flicker
   (≈10 ms each on this host).
9. **Measure widths in display cells, not bytes.** Bash `printf '%-*s'` and
   `${#var}` count bytes/characters, not cells. Multi-byte or double-width
   characters in padded strings break column alignment. Use ASCII for anything
   that passes through `printf` field widths.
10. **Do not change the config schemas** without updating the docs, the
   fallback parser, and the plan file in the same change.
11. **Never change anything with git — read-only history inspection only.** Do
   not run `add`, `commit`, `push`, `pull`, `fetch`, `merge`, `rebase`, `reset`,
   `checkout`/`restore`, `stash`, `clean`, `tag`, `branch` deletions/renames,
   `remote` changes or `config` writes, not even to "tidy up" finished work.
   The only git commands allowed on your own initiative are non-mutating looks
   at history and state: `git log`, `git show`, `git diff`, `git status`,
   `git blame`. Leave staging and commits to the user; act only if the user
   explicitly asks for that exact git action in the current conversation.
12. **Keep `AGENTS.md`, `README.md`, `DESIGN.md` and the plan file accurate**
    when behavior or layout changes.
13. **The plan holds outstanding work only — clear completed tasks.** A done
    task is removed from `PLAN.md` / `tools/<name>/PLAN.md` once its result,
    verification and limitations are captured in the durable doc they belong to
    (`CHANGELOG.md`, code comments, `AGENTS.md`/`DESIGN.md`). The status table
    lists `active` / `blocked` rows only; it never accumulates `done` rows. This
    keeps the plan a short handoff of what is left, not a history log (history
    lives in git and the changelog).

---

## 3. Directory map

```
cli/
├── cli.sh                  dispatcher: TUI, usage, list, run a tool
├── bootstrap.sh            paste-and-run installer (fetch, then `cli.sh install`)
├── check-theme.sh          guard: no entry script may redefine a theme function
├── lib/
│   └── tui.sh              shared TUI runtime (palette, helpers, input, boxes)
├── PLAN.md                 project-wide plan (dispatcher, structure)
├── README.md               user-facing: what it is, install, use, update
├── CONTRIBUTING.md         contributor rules, add-a-tool, how to verify
├── CHANGELOG.md            Keep a Changelog entries per tag
├── LICENSE                 MIT
├── AGENTS.md               this file
├── DESIGN.md               shared TUI design system (mandatory)
├── .gitattributes          LF line endings for every text file (portability)
├── .gitignore              settings, test scratch, OS/editor files
├── CODE_OF_CONDUCT.md      Contributor Covenant 2.1
├── .github/ISSUE_TEMPLATE/ bug report / feature request forms
├── .github/workflows/      release.yml — tag validation + GitHub release
└── tools/
    └── agents/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh)
        ├── agents.conf     agent catalog (7 pipe-separated fields)
        ├── settings.conf   UI prefs; created on first change, git-ignored
        └── PLAN.md         work plan, design notes, verification log
    └── docker/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh)
        ├── settings.conf   UI prefs; created on first change, git-ignored
        └── PLAN.md         work plan, decisions, verification log
    └── nginx/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh)
        ├── settings.conf   UI prefs; created on first change, git-ignored
        └── PLAN.md         work plan, decisions, verification log
    └── ssl/
        ├── tool.conf       module metadata
        ├── run.sh          the TUI (sources ../../lib/tui.sh)
        ├── hosts.conf      watched endpoints; created on first add, git-ignored
        ├── paths.conf      extra certificate folders (optional, git-ignored)
        ├── certs/          keys/CSRs/certs the tool creates; git-ignored
        ├── settings.conf   UI prefs; created on first change, git-ignored
        └── PLAN.md         work plan, decisions, verification log
```

---

## 4. Dispatcher contract (`cli.sh`)

**Commands**

| Invocation | Behavior | Exit |
| --- | --- | --- |
| `./cli.sh` | opens the toolbox TUI on a TTY; otherwise usage + tool table | 0 |
| `./cli.sh list` / `ls` | tool table only | 0 |
| `./cli.sh help` / `-h` / `--help` | usage only | 0 |
| `./cli.sh <tool> [args…]` | runs that tool, passing all args through | tool's status |
| `./cli.sh install [--name N] [--bin DIR]` | writes a launcher shim into a directory on `PATH` and adds that directory to the shell profile; refuses when no `vX.Y.Z` release tag exists | 0 / 1 |
| `./cli.sh uninstall [--name N] [--bin DIR]` | removes the shim, its install folder and its PATH line (folder only via the installed command) | 0 / 1 |
| `./cli.sh update [REF] [--check] [--force]` | fetches and fast-forwards to the newest version tag (or `REF`); `--force` resets hard over local changes | 0, 1 if update available (`--check`) or on failure |
| `./cli.sh version` / `-v` / `--version` | re-stamps and prints the project version, plus git describe when that adds detail | 0 |
| unknown tool | error + tool table on stderr | 2 |

The TUI follows `DESIGN.md`: header, a single `TOOLS n` section tab, tool list
with details pane, search, help and settings overlays, mouse select/run, a `u`
action that removes the launcher command (confirmed outside the TUI, toast on
return), compact mode below 64×16 and a clipped notice below 40×8. Its preferences live in
`settings.conf` at the repo root (next to the dispatcher's entry). Launching a
tool from the TUI holds it in the dispatcher, not in place of it, and never
drops to the shell screen: `term_suspend` leaves raw mode but keeps the
alternate screen, `draw_handoff` shows `CLI TOOLBOX › <tool>` with an
"opening <tool>…" line, and the tool runs as a child on that same screen. A
hosted tool ends with `leave_term`, which hands the screen back as it is, so
the round trip has no flash of the shell. A plain tool's output (and any
prompt it leaves) prints under the hand-off header and stays readable, and a
`Press Enter` step returns to the toolbox with a refreshed list and a status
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
```

Missing `entry` defaults to `run.sh`. Comments and blank lines are ignored.
Values may contain `=` (everything after the first `=` is the value).

**Entry resolution (command path):** if the entry file is executable, `exec`
it. If it is not executable but ends in `.sh`, run it with `bash`. Otherwise
fail with a message. Missing entry file also fails (status 1). Because
`./cli.sh <tool>` `exec`s the tool, there is no post-tool hook on that path and
the tool's exit status is the dispatcher's; the TUI path runs it as a child
(see above).

**Reserved names:** `list`, `ls`, `help`, `-h`, `--help`, `install`, `uninstall`,
`update`, `version`, `-v`, `--version`. A tool folder with one of these names
can never be dispatched.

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

**One version for the whole project.** The version *is* the release tag; no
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
through the installed command (`TOOLBOX_SHIM` set and owned, i.e.
`toolbox uninstall`): run as `./cli.sh uninstall` from a source checkout it
removes the shim and refuses to delete the folder (it may be the repo). The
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

**Releases.** Pushing a tag runs `.github/workflows/release.yml`. Its `validate`
job accepts only `vX.Y.Z` (three numeric components, no leading zeros, no
prerelease/build suffix); any other tag fails and never reaches the `release`
job. A valid tag runs the fast checks and creates a GitHub release with
generated notes through the runner's `gh` CLI and `GITHUB_TOKEN` (idempotent: an
existing release is left alone). The bootstrap and `update` selectors use the
same regex, so an invalid tag can never be installed automatically. An explicit
`--ref` / `update REF` still accepts a branch or arbitrary tag as an escape
hatch.

---

## 5. The `agents` tool

Entry: `tools/agents/run.sh`, invoked as `./cli.sh agents` (or directly).

**Flags (non-interactive):**

- `--list` / `-l` — print the plain status table and exit.
- `--help` / `-h` — print the usage block, generated by `sed -n '5,20p'` of
  the script's own header. **Keep the usage text within header lines 5–20**,
  or `--help` breaks.
- No TTY on stdin/stdout → automatically prints the plain table.
- Any other argument is ignored; unknown flags are not rejected.

**Catalog (`agents.conf`)** — one agent per line, seven `|`-separated fields:

```
id | display name | category | package | binary | description | auth note
```

- `category` must be `free` or `paid` (drives tab grouping and color).
- `package` names the installer, parsed fork-free by `pkg_split`: a bare name
  is an npm global package; `pipx:<pkg>` and `uv:<pkg>` are Python tools
  (`pipx install`, falling back to `pip3 --user`; `uv tool install`);
  `script:<sh-url> <ps1-url>` is the vendor's install script — on Windows the
  PowerShell URL runs through `powershell.exe` (`irm … | iex`), elsewhere
  `curl -fsSL … | bash`. A script install prints the exact command and needs
  `y`. Script installs have no automated uninstall (vendors ship none and
  their files live in vendor-specific places), so `u` shows the binary path
  and leaves it to the user. Displays (`--list`, details pane) show
  `PK_LABEL`: the npm name, `pipx <pkg>`, `uv <pkg>` or `install script`.
- An agent is installed when `binary` is on `PATH` (`command -v`) or, for npm
  packages, its package directory exists under the global `node_modules`. That directory
  comes from `npm_root_guess` without spawning npm (`npm_config_prefix`, a
  `prefix=` line in `~/.npmrc`, `%APPDATA%/npm` on Windows, else the prefix
  of `node`'s path); `npm root -g` is only a fallback inside the background
  scan. **Do not add `npm ls`/`npm root`/`npm -v` calls on the startup or
  refresh path:** each one measured ~3 s on Windows and froze the UI.
- Lines with fewer than 6 pipes are dropped; `#` comments and blanks skipped;
  leading whitespace and CR (`\r`) are stripped.
- If the file is missing, unreadable, or yields no valid lines, the built-in
  `TOOLS` array inside `run.sh` is used. The two lists are currently identical;
  edits normally go to `agents.conf`, but keep the fallback in mind.

**Disk usage.** The list shows a right-aligned total footprint (`1.2M`, `-`
when not installed) once the pane is wide enough (full layout `lw >= 46`,
compact `cols >= 76`); the details pane always shows the package/cache split.
The plain `--list` table has a `SIZE` column too.

- **Size** = the installed package directory (`<global node_modules>/<pkg>`,
  the pipx venv, or the `uv tool` dir; none for script installs) plus the
  cache dirs below. Only installed agents are
  measured, with **one** `du -sk` over all their dirs, in `scan_job`.
- **Refresh is two-phase** (`start_scan`): installed state is detected at once
  and the list is drawn; then `scan_job` runs as a background job (`bg_start`
  in `lib/tui.sh`) that measures sizes and reads the node/npm versions.
  Meanwhile the footer shows the busy spinner, installed rows show `…` for
  size, the main loop reads input with `EV_TICK` so it stays responsive, and
  `scan_collect` applies the result (`scan_apply`) when the job finishes.
  `c` is refused with a toast until sizes are known. `--list` runs the same
  `scan_job` in the foreground. Rendering only reads `SIZE_KB`/`CACHE_KB`/
  `CACHE_DIRS`, so the fork-free rule still holds.
- **"Cache" means regenerable data only**, derived from the agent's binary and
  package: `~/.<bin>/{cache,Cache,tmp,log,logs,statsig}`, `~/.cache/<bin>`,
  `~/.cache/<pkg>`, `~/.local/share/<bin>/{cache,log}`. Credentials, settings,
  session history and project data are never counted and never deleted —
  `~/.claude` itself is not a target, only e.g. `~/.claude/statsig`.
- `u` runs `npm uninstall -g <pkg>` (`pipx uninstall` / `uv tool uninstall`
  for Python tools; script installs: see above); `c`
  removes only the measured dirs, each guarded by `safe_cache_dir`: exists, a
  directory, under `$HOME/`, at least two levels deep, and not a shared root
  (`~/.cache`, `~/.config`, `~/.local`, `~/.local/share`, `~/.local/state`,
  `~/.npm`). Both restore the terminal, print what will change and require `y`.

**Settings (`settings.conf`)** — `key=value` lines, written only when changed
from the settings overlay. Invalid values are ignored on load, so a corrupt
file cannot crash startup.

| Key | Values | Default | Effect |
| --- | --- | --- | --- |
| `accent` | `orange` `blue` `violet` `cyan` `green` | `orange` | accent + gradient + active tab (blueprint theme, DESIGN.md §2) |
| `colors` | `auto` `truecolor` `256` `16` | `auto` | color depth; forced 16 emits only basic SGR |
| `layout` | `auto` `comfortable` `compact` | `auto` | density |

**Layout rules**

- `auto` uses compact when `cols < 64 || rows < 16`; otherwise full.
- Full layout needs at least 64×16, compact needs at least 40×8. Below those
  minimums the render shows a "Terminal too small" notice instead of overflowing.
- Full layout: header rows 1–3, tabs row 4, list rows 6…`rows-3`; selection
  details on demand, help/settings overlays centered.
- Compact layout: header 1, rule 2, tabs 3, rule 4, list 5…`rows-2`, rule
  `rows-1`, keys row `rows`. One line per agent, no detail pane.
- While searching, the search prompt **replaces the tab row** so the query is
  never squeezed out at narrow widths. The query keeps its tail and a cursor
  (`/ …tail▏`).
- Tab labels degrade when the row is too narrow: `ALL 16` → `INST 16` → `INST`.
- Footer keys shorten below ~72 columns and the counter is dropped when the
  remaining gap is under 4 cells.

**Keys**

| Key | Action |
| --- | --- |
| `↑`/`↓`, `j`/`k` | move selection |
| `PgUp`/`PgDn` | move 8 rows |
| `Home`/`g`, `End`/`G` | first / last |
| `←`/`→`, `Tab`/`Shift-Tab`, `h`/`l` | cycle filter tabs |
| `Enter`, `o` | open selected (install first if missing) |
| `i` | install selected |
| `u` | uninstall selected (confirms outside the TUI) |
| `c` | clear the selected agent's cache (confirms outside the TUI) |
| `r` | re-detect installed state |
| `/` | search (typing edits the query, Enter keeps it, Esc clears) |
| `s` | settings overlay |
| `?` | help overlay (closes settings) |
| `q`, `Q`, `Ctrl-C` | quit (standalone run) |
| `q`, `b` | started from the toolbox: back to its tool list (exit 200) |
| `Q`, `Ctrl-C` | started from the toolbox: quit the toolbox too (exit 201) |

**Mouse** (SGR protocol, enabled only in the interactive TUI): click a row to
select, click again to open, wheel scrolls, click a tab switches filter. Hit
tests read the globals `TAB_Y`, `LIST_TOP`, `LIST_BOTTOM`, so they follow the
active layout. Settings ignores mouse input.

**Terminal handling:** alternate screen, hidden cursor, single buffered repaint,
`stty` raw mode. Always restore on exit/signal — `restore_term` is trapped on
`EXIT`, `INT`, `TERM`, `HUP`. Do not add an exit path that skips it.

---

## 5b. The `docker` tool

Entry: `tools/docker/run.sh` (`./cli.sh docker`, or directly). Drawing number
`DKR-002`. Flags: `--list`/`-l` (plain tables of all six sheets; exit 1 when
the engine is down or docker is missing), `--help`/`-h` (header lines 5–20,
same rule as the agents tool). No TTY → `--list`.

**Sheets** (tabs `01`–`06`, also keys `1`–`6`): containers, images, volumes,
networks, compose, system. Compose projects are **derived from container
labels** (`com.docker.compose.project`, `.working_dir`, `.config_files`,
`.service`), so listing needs no compose plugin. Usage counts (image → its
containers, volume/network → members) are computed in `derive`, fork-free.
Each sheet remembers its own selection (`SEL_MEM`).

**Data path — never call docker in front of the UI.** Every docker launch
costs 1–6 s from Git Bash on Windows (≈0.5 s from PowerShell; `docker info`
7 s), and in parallel they finish 2–3× sooner than in a row. So:

- `scan_job` (background, `bg_start`) runs `ps -a`, `images`, `volume ls`,
  `network ls` in parallel. `ps` doubles as the reachability check (its
  exit code and first stderr line become `ENGINE=down` + `ENGINE_ERR`).
  `docker version` and the compose probe only run on a **full** scan:
  the first one, after the engine was down, or after a context switch
  (`ENGINE_VER="…"` forces one). Do not add calls to this job casually —
  each one is seconds on Windows.
- `extra_job` follows: `system df` + `stats --no-stream`, filling the
  system sheet, the CPU column and the memory/net/disk details (`…` until
  then, `EXTRA_PENDING`).
- `docker info` / `docker context show` are never on the refresh path; the
  context is read from `DOCKER_CONTEXT`, `DOCKER_HOST`, or
  `~/.docker/config.json` (`docker_context`).
- Output is `|`-separated Go templates (`F_C`, `F_I`, …) with the free-form
  command last, parsed by `IFS='|' read`.
- `dk` wraps docker with `MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*'`, so Git
  Bash never rewrites `/bin/sh` or container paths. Always call `dk`, never a
  bare `docker`. `dk_tty` adds `winpty` for `-it` under mintty.

**Actions.** `JOB` is `scan`, `extra` or `act`; only one background job runs.
Quick state changes (`t`, `R`, `p`, `Enter` on a stopped container, compose
up/stop/restart) go through `quick` → `act_job` with the spinner and a
`✔`/`✖` toast, then a rescan; while one runs, other actions and `r` are
refused with a toast. Everything interactive or destructive (`e` shell, `L`
logs, `v` inspect, `S` stats, `i` run/pull/create, `d` remove/down, `K` kill,
`c` prune, `X` context) leaves the TUI via `term_open`/`term_close`: plain
output, the exact command printed by `run_shown`, `confirm_yes` before
anything destructive (named volumes and "all unused images" are separate
questions), Enter to return. `term_open` traps INT to a no-op, so Ctrl-C ends
`logs -f`/`stats`, not the tool. Compose commands run through `compose_in`,
which `cd`s into the project's working dir and passes its existing config
files, so a compose file in the caller's directory is never used. Built-in
networks (`bridge`, `host`, `none`) cannot be removed.

**Marks (multi-select).** `Space` marks, `a` marks all shown / none, `Esc`
drops them; switching sheets drops them too. Marks are stored by identity in
`MARKS` (`" key key "`, from `item_key`: full container id, image `repo:tag`
or id, volume name, network id), so they survive a rescan and a search, and
`NMARK` counts hidden marked rows too. With marks, `d` (all sheets 0–3), `t`,
`R`, `K` and `x` (containers) act on every marked item with **one**
confirmation and **one** docker command; built-in networks are skipped.
Every bulk action ends with `clear_marks` (resets and recounts at once).

**Age filter.** Container, image, network and build-cache prunes, and system
prune without `--volumes`, ask for a minimum age: `12h`, `30m`, `7d` (days
become hours, since Docker's `until` takes Go durations). An answer that does
not parse **cancels** the prune, so a typo can never widen it to any age.
Volume prune has no `until` in Docker and never asks.

**Container logs (`x`, system row "Container logs").** On Docker Desktop the
log files live inside the engine's VM, unreachable from the host. `log_helper`
runs `alpine` (`DOCKER_TOOL_HELPER_IMAGE` overrides it) with
`--rm --network none --log-driver none -v <DockerRootDir>/containers:/c` and
the `LOG_SH` script: `size` sums `*-json.log*` (json-file driver) and
`local-logs/` (local driver, Docker Desktop's default); `clear` empties the
live file with `: >` and deletes rotated files. Verified on Docker 29 with
both drivers: the engine keeps appending and `docker logs` keeps working.
`DockerRootDir` comes from `docker info` once per session (`log_root`, slow,
only on this path).

**Footer keys** are fitted per sheet by `sheet_keys_fit` (lib; the tool lists
its pairs in the `sheet_keys` hook) (drops lowest-priority
pairs until the line fits; the leave keys always stay). In compact layout a
fresh toast (`TOAST != TOAST_ACK`) takes the key row until the next key.
The detail pane is trimmed from the middle when too tall (`cta_mark`), so the
caption and the action hints always show.

---

## 5c. The `nginx` tool

Entry: `tools/nginx/run.sh` (`./cli.sh nginx`, or directly). Drawing number
`NGX-003`. Flags: `--list`/`-l` (plain tables of sites, config files and
logs; exit 1 when nginx is not found), `--help`/`-h` (header lines 5–20).
No TTY → `--list`. Env overrides: `NGINX_BIN`, `NGINX_CONF`.

**Sheets** (`1`–`4`): sites, config, logs, server (rows: Service, Reload,
Config test, Full config, Version & modules).

**Discovery runs only in `scan_job`** (background, one job): binary from
`NGINX_BIN`, `PATH`, then `/usr/sbin`, `/usr/local/sbin`,
`/usr/local/nginx/sbin`, `/opt/homebrew/bin`, `/usr/local/bin`; `nginx -V`
for version, prefix, conf/log/pid paths; the config dir `CD` is the parent
of `nginx.conf`. Sites come from `sites-available` (enabled = same name in
`sites-enabled`; a regular file only in `sites-enabled` is `enabled-only`
and cannot be toggled), `conf.d`, `http.d` and `servers` (enabled, or
`*.disabled`), plus `nginx.conf` itself when it holds `server {}` blocks
(`main`, not toggleable). `parse_conf` splits statements on `;` and braces
(so one-line `server { … }` blocks parse) with `set -f` (server names are
globs), and records names, ports, TLS, root, proxy target, certificate and
log paths; `|` in a value becomes `!` so the `|`-separated scan lines stay
intact. Logs: directive paths (relative → prefix; variables, `syslog:`,
`stderr`, `off` skipped), `-V` defaults, and the usual log folders; entries
that exist but are not regular files (Docker images link to `/dev/stdout`)
are dropped. One `du -k` measures config files and logs. The config test in
the scan runs without sudo and reports `ok`, `failed` or `no access`
(permission errors only).

**Service manager** (`SVC`): `systemd`, `openrc`, `brew`, `windows` (nginx.exe
started via `cmd /c start` from its folder, `-p <prefix>/`), else `direct`
(`nginx`, `nginx -s quit|reload`). Running state: `systemctl is-active`, then
the pid file + `/proc`/`ps -p`, then `tasklist` on Windows.

**Root.** `pick_sudo` sets `SUDO=sudo` only when not root, not on Windows,
and sudo exists. `as_root` always elevates (with `SUDO`), `w_root target …`
only when the target is not writable, `r_root file …` only when the file is
not readable; `cmd_label` prints the real command (with `sudo` when it will
apply, quoting arguments with spaces or shell characters). Anything that may
prompt for a password runs outside the TUI; `quick` (background) is used only
when no root is needed (`svc_needs_root`).

**Every config change is guarded.** Enable/disable, new site, edit (only
when the file's `cksum` changed) and remove end in `apply_flow`: `nginx -t`
(with sudo when the scan's test was not `ok`), and only when it passes and
nginx is running, "Reload nginx now? [Y/n]". `R` is test-then-reload
(`test_reload` in the background when no root is needed). A failing test
never reloads. New sites never overwrite an existing file (or its
`.disabled` twin); templates are static, reverse proxy, redirect.

**Site management.** `i` new (then an optional edit before the test), `I`
import, `C` copy, `n` rename, `d` remove; names are plain file names
(`ok_name`) and `site_file` refuses a taken one (including its `.disabled`
twin and a `sites-enabled` entry). `I` takes any readable file: copy (`cp`)
or link (`ln -s`, not offered on Windows); `conf_kind` refuses a whole
`nginx.conf` (`http`/`events` block) and asks when there is no `server`
block; "enable now?" decides between the `sites-enabled` link or the plain
name vs `*.disabled`; a failed test offers `undo_added` (remove the link,
then the file). `C` writes the copy disabled (same server names) and offers
the editor, then enabling. `n` moves the file and re-creates an enabled
site's link. Scan: a symlink whose target is gone is `broken` (coral, `Enter`
= `d` removes only the link, `t` refused), a symlink in `sites-enabled`
without a `sites-available` twin is kind `linked` (removable, not
toggleable); the link target travels as the 14th `F|` field (`S_LINK`).
`edit_file` (shared by `e`, `i`, `C`) edits a symlink's target, because
`sudo -e` refuses symlinks. Verified live in `nginx:alpine` (41/41: copy and
link imports serving, whole-conf refused, failing import undone while nginx
kept serving, no-server-block both answers, taken/missing/bad names, copy +
edit + enable serving on the new port, rename relinking, broken link removed,
hand-made link removed with its file kept, new + edit, and the `conf.d`
layout: import disabled, rename keeping `.disabled`, enable, link import,
copy) and 7,788 frames with broken/linked fixtures.

Verified live in `nginx:alpine` (busybox userland) with the repo mounted
read-only: `--list`, new proxy/static site, enable with a failing test (no
reload), disable, conf.d rename toggle, edit unchanged/changed (stub
`EDITOR`), empty a log, remove, background test+reload, `T`. Not verified:
systemd/OpenRC/Homebrew/Windows service paths, `sudo -e`, and a real TTY.

## 5d. The `ssl` tool

Entry: `tools/ssl/run.sh` (`./cli.sh ssl`, or directly). Drawing number
`SSL-004`. Flags: `--list`/`-l` (plain tables of files, hosts and certbot
certs; it checks the watched hosts over the network), `--help`/`-h` (header
lines 5–20). No TTY → `--list`. Env: `SSL_TOOL_CERTS` (the certs folder),
`CERTBOT_DIR` (default `/etc/letsencrypt`), `HOST_TMO` (endpoint timeout,
default 10 s).

**Sheets** (`1`–`4`): files, hosts, certbot, tools. User data lives in the
tool folder and is git-ignored: `certs/` (keys, CSRs, certs, their `.cnf`),
`hosts.conf` (`host[:port]` per line), `paths.conf` (extra folders).

**openssl on Git Bash.** `openssl` there is the native
`/mingw64/bin/openssl.exe`: it cannot open `/c/...` paths and MSYS rewrites
`/CN=…` arguments. So every call goes through `ossl` (MSYS conversion off),
inputs are fed on **stdin**, outputs are written by `cd`-ing into the folder
(`in_dir`) and using **bare file names**, and subjects/SANs go into a
`<name>.cnf` instead of `-subj`. Keep all three rules for new openssl calls.

**Parsing.** One `x509 -noout -fingerprint -sha256 -text` per certificate,
parsed by markers shared by OpenSSL 1.1/3.x and LibreSSL (CN from `CN = x`
or `/CN=x`). Days left come from a pure-bash days-from-civil calculation;
"today" is one `date -u` call inside the scan job (no GNU `date -d`). Codes:
coral expired, amber ≤ 30 days, mint otherwise. The same certificate under
two names (`cert.pem` / `fullchain.pem`) is listed once (by fingerprint).

**Jobs.** `scan_job` (files + certbot renewal confs, local) then `host_job`
(every watched host in parallel: `s_client -connect h:p -servername h
</dev/null`, each under a `HOST_TMO` watchdog, since macOS has no
`timeout`). Hosts show `…` until checked.

**Safety.** `d` and `R` on the files sheet act only on files inside
`certs/` (`in_certs`); everything else is read-only. Deletes list every file
first and confirm; the PFX password travels in an environment variable, not
argv; the PFX export's short-lived cert+key file is `umask 077` and removed
right after. Certbot runs through `as_root` (sudo only when not root and
sudo exists), outside the TUI.

**Auto-renew.** Self-signed: `certs/autorenew.conf` (`name days` per line)
lists what `run.sh --renew-due [certs-dir]` re-issues (from the cert's own
`.key` and `.cnf`) once ≤ `SSL_RENEW_BEFORE` (30) days are left; it logs to
`certs/autorenew.log` and then runs `sh certs/renew-hook.sh <names…>` when
present. `--renew-due` needs neither a TTY nor `lib/tui.sh` (it runs from the
scheduler) and, on Windows, puts `/mingw64/bin` on a bare `PATH`. The daily
job (03:17) is a crontab line tagged `# cli-toolbox-ssl-autorenew` (install
rewrites the crontab without the old tagged line, so it never duplicates and
keeps the user's lines) or the Task Scheduler task `cli-toolbox-ssl-autorenew`
(`schtasks`, running Git's `bin/bash.exe` with `cygpath -m` paths).
`job_state` (`on`/`off`/`na`) is read in the scan. `A` toggles a cert; the
first enable offers to install the job, the last disable (or `d` on the last
listed cert) offers to remove it. Certbot: `A` writes `autorenew =
True|False` into the renewal conf's `[renewalparams]` (certbot's own switch)
through a temp file and `as_root cp`; the scan reports the scheduler
(`certbot.timer` / `snap.certbot.renew.timer` / cron / none) and enabling
offers `systemctl enable --now` for a disabled timer, or a root crontab line
when there is none.

**Wildcards.** Self-signed `*.x` offers `x` as a SAN (a wildcard does not
cover the apex; `-` declines). Certbot wildcards must use DNS-01: a wildcard
domain forces the `dns` method — `manual` (`--manual --preferred-challenges
dns`, no automatic renewal) or `--dns-<plugin>` with a credentials file
(`route53` uses AWS credentials instead). Domain lists are split with
`read -ra`, never an unquoted expansion, so `*` cannot glob.

Verified (2026-12-02): real openssl renew-due (due cert renewed, not-due
skipped, hook run, the flag from a lone copy), A on/off, bad days refused,
delete drops the entry; Windows Task Scheduler create → `/Run` → the task
renewed through Git's bash with a space in the path → delete; crontab in
`nginx:alpine` (busybox) install twice = one line, user line kept, the job's
command renewed a 5-day cert, remove; certbot conf rewrite with and without
an existing `[renewalparams]`; wildcard/cloudflare/manual/route53 command
lines; 1,764 frames, 0 failures. Not verified: a real certbot, systemd timer
enabling, macOS cron (may need Full Disk Access for `crontab`).

Limitations: endpoints are `host[:port]` only (no IPv6 literals); on Windows
a native `openssl.exe` stuck on a dead host can outlive the watchdog; the
live Let's Encrypt files are usually root-only (the certbot sheet then says
`root only` — watch the domain on the hosts sheet instead); `v` uses
openssl's default trust store, which native Windows openssl may lack.

## 6. Verification

This environment has **no real TTY**, so the interactive UI cannot be exercised
directly. Verify what you can, and say plainly what you could not.

**Fast checks (always run):**

```sh
bash -n cli.sh
bash -n lib/tui.sh
bash -n tools/agents/run.sh
bash -n tools/docker/run.sh
bash -n tools/nginx/run.sh
bash -n tools/ssl/run.sh
./check-theme.sh            # no entry redefines a shared theme function
./cli.sh list
./cli.sh agents --list      # 24 rows from agents.conf
./cli.sh agents --help
./cli.sh docker --help
./cli.sh docker --list      # read-only; exit 1 when the engine is down
./cli.sh nginx --help
./cli.sh nginx --list       # read-only; exit 1 when nginx is not found
./cli.sh ssl --help
./cli.sh ssl --list         # read-only; checks the watched hosts over the network
./cli.sh does-not-exist     # exits 2, prints the tool table
```

**Portability audit (always run; both must print nothing):**

```sh
# bash 4+ constructs that break stock macOS /bin/bash 3.2
grep -nE '\$\{[A-Za-z_][A-Za-z0-9_]*(,,|\^\^)\}|declare -A|mapfile|readarray|local -n|\[\[ -v |-t [0-9]+\.[0-9]' \
  cli.sh lib/tui.sh tools/*/run.sh
# CRLF must never reach a committed script
grep -l $'\r' cli.sh lib/tui.sh tools/*/run.sh .gitattributes
```

Then run the scripts with `bash cli.sh` as well as `./cli.sh`: a missing
executable bit is a macOS/Linux failure that Git Bash hides.

**Frame rendering** (the usual way to check layout changes):

1. Source `tools/agents/run.sh` (or `cli.sh`) — safe because `main` is guarded
   by `[[ "${BASH_SOURCE[0]}" == "$0" ]]`. Note: sourcing runs `load_catalog`
   / `load_tools` and sources `lib/tui.sh`.
2. Set `SETTINGS_FILE` **after** sourcing so the user's real settings are not
   read (and never let a test write to it). Set `TUI_TITLE`, `TUI_DWG` and
   `COLOR_MODE` yourself: the library has no way to know which tool is
   rendering (both are set in `main`/`run_tui`, which sourcing skips).
3. Call `detect_colors`, then `make_blanks`.
4. Set `COLS`, `ROWS`, `OS_NAME`, `SHELL_NAME`, `NODE_VER`, `NPM_VER`, seed
   `INSTALLED`, then `build_list`.
5. Set state (`DENSITY`, `MODE`, `SEL`, `QUERY`, `SEARCHING`, `HELP`,
   `SETTINGS`, `TOAST`) and call `render` with output redirected to a file.
   These state names are reset by sourcing, so apply overrides after it; use
   `FORCE_*` variables in a harness if you need to distinguish source-time
   values from injected ones.
6. Replay the escape stream with a small script: split on `ESC[<row>;<col>H`,
   strip SGR sequences, and assert every row length ≤ `COLS` and every cursor
   address ≤ `ROWS`. The divider must sit on the same column in every row of a
   frame (`lw = floor(cols*46/100)` clamped to `[36, cols-26]`).
7. Sweep: widths 40–200, heights 8–50. Re-check after every state change
   (help, settings, search, compact toggle, toast, long names, busy).
8. Busy state: set `SIZES_PENDING=1` and `BUSY_MSG` (and a non-zero `BG_PID`
   if you want `bg_busy` true) to render the spinner and `…` sizes without a
   job. For the real path, call `start_scan`, then loop `scan_collect` until
   `bg_busy` fails, and `bg_cleanup` at the end. Time with `$EPOCHREALTIME`
   (bash 5, harness only), not `$(date)`: a fork costs ~250 ms on this host
   and swamps the measurement.

**Event driving:** call `handle_ev` directly with `UP`, `DOWN`, `TAB`, `END`,
`KEY:/`, `KEY:s`, `KEY:q`, `MOUSE:0;80;9M`, etc., then re-render and re-check
alignment. `handle_ev` returns 1 to mean "quit". The dispatcher is source-safe
the same way (`load_tools` runs at source time), so `source cli.sh`, set
`COLS`/`ROWS`, then call `render` to check the toolbox TUI with the same replay
script.

**Not verifiable here:** real mouse events, truecolor rendering, alternate
screen and cursor restore, key repeat — and stock macOS bash 3.2 itself. State
that explicitly in your report and ask the user to run `./cli.sh agents` in
Windows Terminal or Git Bash, and `./cli.sh` on a Mac with the system bash
(`/bin/bash cli.sh` also proves the 3.2 path). Keep the 3.2-only paths
(`READ_TMO=1`, `nocasematch` search) reviewed by reading, since they cannot be
exercised in this environment.

Test artifacts (frame dumps, `.tui-test/`, `settings.conf`) are git-ignored;
delete them after use.

---

## 7. Cookbook

**Add or remove an agent:** edit `tools/agents/agents.conf` (keep 7 fields,
`free`/`paid` category, a `package` in one of the forms in §5 — check the npm
name and `bin` with `npm view <pkg> bin`). Optionally mirror the change in the
built-in `TOOLS` fallback in `run.sh`. No code changes.

**Add a tool:**

```sh
mkdir -p tools/mytool
printf 'name=My Tool\ndesc=What it does\nentry=run.sh\n' > tools/mytool/tool.conf
# create tools/mytool/run.sh, then:
chmod +x tools/mytool/run.sh
./cli.sh list                       # appears immediately
```

The entry can be any executable with a shebang, or a non-executable `.sh`.

**Build a UI for a new tool:** follow the checklist in `DESIGN.md` §8, reuse
its palette tokens and geometry (the reference is `tools/agents/run.sh`), and
verify at 40/64/80/100/120/200 columns in all three color depths.
A tool with several sheets, a list and a detail pane is a **sheet tool**: set
the globals and define the hooks listed at the top of the "Sheet layer"
section of `lib/tui.sh` (the smallest complete example is
`tools/nginx/run.sh`), call `sheet_ev` first in `handle_ev` and `sheet_loop`
in `main`. Do not copy another tool's `render`.

**Change a default:** edit the globals near the top of `run.sh`
(`ACCENT`, `COLOR_MODE`, `DENSITY`) and the fallback values in
`load_settings`/`save_settings` handling. Update the settings table in this
file and `PLAN.md`.

**Fix an alignment bug:** reproduce it by rendering at the specific size,
inspect the frame's row lengths, and fix the width computation at the source.
Do not "fix" it by clipping the line afterwards.

**Change layout geometry:** update `render`, `render_compact`,
`build_tabs`, the mouse hit tests and the layout description in this file and
`PLAN.md` together.

---

## 8. Pitfalls (learned the hard way)

- **Colored/plain twin strings must have identical display width.** The footer
  and rows are built by pairing a colored string with a plain one for length
  math (`spread_to`). If they diverge, lines overflow silently at narrow widths.
- **`printf '%-*s'` pads by bytes**, and wide/box-drawing characters are
  multi-byte. Never use Unicode in a padded field; the separator rows in
  `cli.sh` use ASCII `----` for exactly this reason.
- **CRLF:** files edited on Windows may carry `\r`; strip it when parsing config
  (`v=${v%$'\r'}`, `${line%$'\r'}`).
- **Enter can arrive as CR or LF.** `read -rsn1` returns `\r` for CR but an
  **empty string with status 0** for LF (it swallows the newline as its
  delimiter). `read_ev` must map both — plus the empty read — to `ENTER`;
  otherwise Windows terminals silently drop the key and no error is printed.
  Test the decoder with bytes, not just `handle_ev "ENTER"`: the wiring was fine
  while the byte path was not.
- **Don't execute config files.** `tool.conf` and `settings.conf` are parsed,
  not sourced. Keep them non-executable and validate values.
- **`HELP`, `SEARCHING`, `TOAST` and friends reset on source.** Any test
  harness must apply its overrides after sourcing.
- **Editing the header can break `--help`.** `usage()` reads lines 5–20 of the
  script itself; keep the key map and config line inside that window.
- **Mouse coordinates depend on layout.** A change to rows above the list must
  update `TAB_Y`, `LIST_TOP`/`LIST_BOTTOM`, or clicks land on the wrong row.
- **Two launch paths, different process models.** `./cli.sh <tool>` `exec`s
  (exit status is the tool's, nothing runs afterwards); the TUI runs the tool
  as a child so it can re-enter. Do not move cleanup code after `run_tool` and
  expect it to run, and do not `exec` from `launch_selected` — that would kill
  the toolbox again.
- **A tool folder without `tool.conf` is invisible**, and a reserved name is
  unreachable. Check both when a new module "does not show up".
- **`clip_to` and `fit_to` shadow locals named `s`/`w`.** Bash uses dynamic
  scope, so `clip_to s "$s" 40` writes the helper's own local and silently does
  nothing. Use a different target name (`msg`, `line`, `right`).
- **Settings are per-folder state.** Never resolve `settings.conf` from `$PWD`;
  it must stay next to the entry script (the dispatcher's entry is `cli.sh` at
  the repo root, so its settings belong there).
- **The theme has exactly one home.** `lib/tui.sh` owns the palette, text
  helpers, settings contract, `draw_box`, `draw_settings`, `help_box`,
  `draw_frame`, `read_ev`, `confirm_yes`, `on_windows`, `detect_os`, the
  terminal lifecycle and the sheet layer (`sheet_*`, `add_row`, `det_*`,
  `dl_*`, `term_open`/`term_close`, `run_shown`, `ask`, `page`, `quick`). (The agents tool keeps an `on_windows` fallback that is
  only defined when the library is missing, so its `--list` still works from
  a lone folder; the line starts with `[[`, which `check-theme.sh` ignores on
  purpose.) A tool sources it and sets `TUI_TITLE`; copying a helper
  back into a script is the drift `./check-theme.sh` exists to catch.
- **`draw_box` takes its input through globals.** Bash 3.2 has no namerefs, so
  set `BOX` (an array of already-colored lines), `BOX_TITLE`, `BOX_PAD` and
  `BOX_MINW`, then call it. It prints the whole box in one write; do not
  reimplement the border in a tool.
- **Sourcing `lib/tui.sh` must stay inert.** It defines functions and defaults
  only. Top-level code there runs in every tool's process at startup — no
  drawing, no traps, no file writes, no input reads.
- **No ad-hoc colors or borders.** If a new tool needs a color, map the meaning
  to an existing token in `DESIGN.md`; if it truly needs a new token, add it to
  the design system first and use it everywhere.
- **Never "helpfully" stage or commit.** `git add -A` to make a tree look clean
  is a history change; report the state instead and let the user decide.
- **`--list` must not need the library.** It runs from a lone tool folder
  (invariant 6), so the helpers it calls (`cell`, `emit`, a scratch-dir
  helper) stay tool-local and must not share a name with a `lib/tui.sh`
  function (`check-theme.sh` would fail). Everything on the TUI path comes
  from the library.
- **Sheet-layer changes are checked against docker's frames.** Moving the
  sheet layer into the library was verified by rendering 597 docker frames
  before and after and comparing them byte for byte; do the same when
  changing `sheet_*` (it now draws three tools).
- **Leave a hosted tool through `host_exit`, never a bare `return 1`.** The
  exit code is the toolbox's only signal: 200 = back to the list, 201 = quit
  everything, anything else = "show the output, wait for Enter". A tool that
  exits 200/201 for other reasons is misread, so keep those codes reserved.
- **A trapped signal does not interrupt `read`.** Bash restarts the read after
  running the trap, and a plain blocking `read` even defers the trap until a
  key arrives (measured on bash 5.3). That is why resize detection
  (DESIGN.md §6 "Live resize") uses short timed idle reads plus the `WINCHED`
  flag. Never switch the idle wait back to a blocking `read`, or resizes go
  unnoticed until the next key. On bash 3.2 a timeout and EOF both return 1;
  `read_ev` tells them apart by whether `$SECONDS` advanced, with no fork.
- **Slow work never runs in front of the UI.** Anything that spawns npm,
  walks the disk or touches the network goes through `bg_start` with the busy
  spinner (DESIGN.md §5). Forks are expensive on Windows (~250 ms each here),
  so draw the frame first and fork after (`start_scan` renders before
  `bg_start`), and batch work into one fork (one `du` for all dirs).
- **`cache` and `Cache` are the same directory on Windows and default macOS.**
  Compare paths with `[[ $a -ef $b ]]`, not by spelling, or a dir is measured
  and listed twice (this used to overstate Claude Code and Codex by ~1.4M
  each).
- **Stock macOS bash is 3.2 and it is the floor.** `${var,,}` / `${var^^}` are
  runtime `bad substitution` errors there (not syntax errors — `bash -n`
  passes), `declare -A`, `mapfile` and `local -n` are missing, `${var:1:-1}`
  and `${arr[-1]}` fail. Test the script mentally against 3.2 before shipping.
- **Fractional `read -t` is bash 4+.** `read -t 0.04` prints `invalid timeout
  specification` and fails on 3.2, which aborts the input loop (a bare Esc
  ends the TUI). Use `$READ_TMO` / `$IDLE_TMO` and, on 3.2, remember a
  timeout returns status 1, the same as EOF. The idle wait in `read_ev` is
  a timed read only because it checks whether `$SECONDS` advanced, which a
  real whole-second timeout always does. Keep that guard, or a closed stdin
  spins forever.
- **The executable bit is part of the contract.** The index must record
  `100755` for `cli.sh` and each tool entry; git on Windows does not track
  mode changes, so a Windows-only commit can leave a Mac clone with
  `permission denied`. Keep `bash cli.sh` working as the fallback.
- **CRLF breaks more than parsing.** A `\r` on line 1 makes the kernel reject
  the shebang (`bad interpreter: /usr/bin/env bash^M`) and shifts the
  `sed -n '5,20p'` usage window. `.gitattributes` pins `eol=lf`; do not
  remove it.

---

## 9. Current status

All planned work (agents TUI rewrite, alignment fixes, external catalog,
settings overlay, compact mode, toolbox packaging, the shared design system,
the dispatcher TUI, the macOS/Linux portability pass, the extraction of the
shared runtime into `lib/tui.sh`, the toolbox launch returning to the UI
instead of `exec`-ing the tool, PATH auto-add on install, `update --force`, the
force-refresh tag fetch, the 2026 free/paid catalog refresh, the
"blueprint" redesign after repad.dev — DESIGN.md §2/§5 — the `docker`
tool, §5b, the sheet layer extracted from it into `lib/tui.sh`, and the `nginx`
and `ssl` tools, §5c/§5d) is complete. Per invariant 13 the plan files hold
**no** completed tasks — `PLAN.md` and every `tools/*/PLAN.md` are cleared to
outstanding work only.
The visual language is codified in `DESIGN.md`, and reuse is strict invariant 3:
one implementation lives in `lib/tui.sh` and every tool sources it (the
settings overlay, help-box fitting, `confirm_yes`, `on_windows` and
`detect_os` moved there when the docker tool became the third user). The only
outstanding item is a live-run check in a real terminal for all five TUIs:
mouse, truecolor, alt-screen restore, the round trip out to a tool and back
(for docker: a shell, `logs -f` with Ctrl-C, and a confirm prompt; for nginx:
`sudo -e`, a systemd reload and `tail -f` with Ctrl-C; for ssl: `less`, a
certbot run, LibreSSL on macOS), and a stock-macOS (`/bin/bash` 3.2) run.

The plan files are the handoff contract. Before ending any turn that leaves
work unfinished, write the current state and the next step into the relevant
`PLAN.md` — a new agent has only the repository to go on.
