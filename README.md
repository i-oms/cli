# CLI Toolbox

A home for small terminal tools, with one entry point. Each tool is a
self-contained folder: its script, config and data live together, so adding,
removing or copying a tool never touches the dispatcher.

```
cli.sh                     entry point (TUI + list + dispatch)
bootstrap.sh               paste-and-run installer (fetch + add the command)
check-theme.sh             guard: the theme stays shared, never copied
lib/tui.sh                 the TUI runtime (theme, settings, input, boxes)
PLAN.md                    project-wide plan and verification log
DESIGN.md                  shared theme + UI rules for every tool
AGENTS.md                  working instructions for AI agents
tools/
  agents/                  one tool module
    tool.conf              name, description, entry file
    run.sh                 the tool (Agent Launcher TUI)
    agents.conf            its catalog
    PLAN.md                its work plan / design notes
```

## Requirements

Bash only — no build step, package manager or runtime. It runs the same on:

| Platform | Shell |
| --- | --- |
| Windows | Git Bash |
| macOS | the stock `/bin/bash` 3.2 (no Homebrew bash needed) |
| Linux | bash 4/5 |

Scripts are stored LF-only (`.gitattributes`) and should carry the executable
bit. If a fresh clone loses it, `bash cli.sh` works identically.

## Use

```sh
./cli.sh              # interactive toolbox (usage + table if not a TTY)
./cli.sh list         # just the tool table
./cli.sh agents       # run the agents tool
./cli.sh agents --list
./cli.sh version      # toolbox version (plus the git tag, when it has one)
```

Arguments after the tool name are passed straight through, and the tool's exit
status becomes the dispatcher's exit status. In the interactive toolbox:
`↑↓` move, `Enter` run, `/` search, `s` settings, `?` help, `q` quit; mouse
click selects and a second click runs.

Launching a tool from the toolbox gives it the real screen and then brings you
back: its output stays readable, `Press Enter` returns to the toolbox with a
refreshed list and a toast showing how the tool exited. `./cli.sh <tool>` still
replaces the process, so scripts and pipelines see the tool's own output and
exit status.

## Install with one command

No manual clone, one paste:

```sh
curl -fsSL https://raw.githubusercontent.com/i-oms/cli/main/bootstrap.sh | bash
```

Or read it first (recommended for anything you pipe into a shell):

```sh
curl -fsSLO https://raw.githubusercontent.com/i-oms/cli/main/bootstrap.sh
less bootstrap.sh && bash bootstrap.sh
```

It keeps the toolbox in `~/.local/share/cli-toolbox` and uses
`git clone --depth 1`, so `toolbox update` keeps working. Without git it
falls back to the release archive and says that this copy updates by
downloading again. Then `toolbox` works from any directory:

```sh
toolbox                    # the TUI
toolbox agents --list
toolbox update
```

Options: `--dir DIR` (where the toolbox lives), `--name NAME`, `--bin DIR`,
`--ref REF` (pin a branch or tag, e.g. `v1.1`), `--no-install` (fetch only).
They can be set once too: `TOOLBOX_DIR=… bash bootstrap.sh`.
On Windows paste the line into **Git Bash**: `curl | bash` needs a bash, which
PowerShell and `cmd` do not provide. The equivalent without the script:

```sh
git clone --depth 1 https://github.com/i-oms/cli.git "$HOME/.local/share/cli-toolbox" && "$HOME/.local/share/cli-toolbox/cli.sh" install
```

## Install from a checkout

One command, from anywhere in the toolbox folder:

```sh
./cli.sh install            # adds `toolbox` to a directory on PATH
```

It writes a 3-line launcher shim — not a symlink, so it works on Windows
without extra privileges — to the first writable directory already on `PATH`
(`~/.local/bin`, `~/bin`, then `/usr/local/bin`). After that:

```sh
toolbox                    # the TUI from any directory
toolbox agents --list
toolbox update
```

Options: `--name NAME` (default `toolbox`) and `--bin DIR` (force the
directory). If no candidate directory is on `PATH`, the command tells you the
exact `export PATH=…` line to add. `./cli.sh uninstall` removes the shim, and
refuses to delete a file it did not write. A hand-made symlink to `cli.sh`
works too: the dispatcher resolves its own real path.

## Update

```sh
./cli.sh update --check    # is there a newer release?
./cli.sh update            # fast-forward to it
./cli.sh update v1.2.0     # or to a specific tag
```

`update` fetches `origin` (tags included) and fast-forwards only when no
tracked file has local changes and no local commits diverge — a half-finished
edit is never overwritten, and ignored state like `settings.conf` never blocks
it. `--check` reports only and exits 1 when an update is available, which makes
it usable in a script:

```sh
./cli.sh update --check >/dev/null && echo "up to date"
```

This needs `git` and a real checkout; a folder copied without `.git` reports
that plainly and everything else keeps working. Restart the toolbox after an
update.

## Add a tool

1. Create `tools/<name>/` (the folder name is the command name).

2. Add `tools/<name>/tool.conf`:

   ```ini
   name=My Tool
   desc=One line shown in the tool table
   entry=run.sh
   ```

3. Add the entry script and make it executable:

   ```sh
   #!/usr/bin/env bash
   echo "hello from my tool: $*"
   ```

   ```sh
   chmod +x tools/<name>/run.sh
   ```

4. `./cli.sh list` — the tool appears immediately. No registration file to edit.

The entry can be any executable: bash, Python with a shebang, a compiled binary.
If it is not marked executable but ends in `.sh`, the dispatcher runs it with
bash.

If the tool has a TUI, source the shared runtime instead of copying theme
functions into it — resolve the path from the script, never from `$PWD`:

```sh
TUI_LIB="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../../lib/tui.sh"
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
TUI_TITLE="My Tool"          # wordmark; set before detect_colors
```

That gives the palette, accent variants, text helpers, settings contract,
overlay box, key decoder and terminal lifecycle. `./check-theme.sh` fails if an
entry script defines one of those functions itself.

Bash tools must stay compatible with macOS's stock bash 3.2: no `${var,,}` /
`${var^^}`, `declare -A`, `mapfile`, `${arr[-1]}` or fractional `read -t`.
See [AGENTS.md](AGENTS.md) rule 2. TUI code is never copied between tools —
source `lib/tui.sh` (rule 3).

## Conventions

- `list`, `ls`, `help`, `-h`, `--help`, `install`, `uninstall`, `update`,
  `version`, `-v`, `--version` are reserved and cannot be tool names.
- Keep each tool's config inside its own folder (`agents.conf` for the agents
  tool) so modules stay portable.
- Per-user state such as `settings.conf` is git-ignored.
- Every tool's TUI follows [DESIGN.md](DESIGN.md) by sourcing `lib/tui.sh`;
  copying its functions into a tool is a bug, not a shortcut.
- `agents` tool notes: [tools/agents/PLAN.md](tools/agents/PLAN.md)
- Working on this repo with an AI agent? Start at [AGENTS.md](AGENTS.md).
