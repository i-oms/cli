# CLI Toolbox

One command for a growing set of terminal tools. Every tool is a folder you can
copy in or out; the dispatcher finds it, lists it, and opens it. The interactive
screens share one look — same palette, keys, overlays and terminal handling.

```
v1.1.0 · MIT licensed · Bash 3.2+ · no build step, no package manager
```

## What you get

- **`toolbox`** — one command, from any directory: a picker for your tools,
  plus `list`, `help`, `version`, `install`, `uninstall` and `update`.
- **A tool table for scripts** — `toolbox list` works without a terminal.
- **One visual language** — header, tabs, details pane, search, settings and
  help overlays, compact mode on small terminals, mouse support.
- **Tools stay portable** — copy `tools/<name>/` out and it still runs on its
  own; nothing is registered centrally.
- **The `agents` tool** — a catalog of CLI coding agents you can install, open,
  uninstall and clear the cache of, with disk usage shown per agent.

## Quick start

One command, nothing to clone by hand:

```sh
curl -fsSL https://raw.githubusercontent.com/i-oms/cli/main/bootstrap.sh | bash
```

Anything you pipe into a shell is worth reading first:

```sh
curl -fsSLO https://raw.githubusercontent.com/i-oms/cli/main/bootstrap.sh
less bootstrap.sh && bash bootstrap.sh
```

Already have a copy? Run the installer from inside it:

```sh
./cli.sh install
```

Installing requires a released version: a git checkout must carry a `vX.Y.Z`
tag, and a copied/tarball folder must carry the `.toolbox-release` marker the
no-git bootstrap writes. With no release, `install` stops with a
`no release found` error and writes nothing.

Either way you end up with a `toolbox` command on your `PATH`:

```sh
toolbox version
toolbox
```

Bootstrap options: `--dir DIR` (where the toolbox lives, default
`~/.local/share/cli-toolbox`), `--ref REF` (branch or tag), `--name NAME`,
`--bin DIR` and `--no-install` (fetch without adding a command).
`./cli.sh install` takes just `--name` and `--bin`. The installer also adds its
directory to your shell profile (a marked block in `~/.zshrc`, `~/.bashrc` or
`~/.bash_profile`), so `toolbox` works in a new shell with nothing to edit by
hand; if it cannot write a profile it prints the exact `export PATH=…` line.

By default the bootstrap installs the **newest version tag** (for example
`v1.1.0`), never the `main` branch. Only `vX.Y.Z` tags count as releases; if the
repository has no such tag it stops and says so. `--ref main` still installs a
branch when you explicitly want it.

## Requirements

| Platform | Shell |
| --- | --- |
| Windows | **Git Bash** (not `cmd` or PowerShell — they have no bash or pty) |
| macOS | the stock `/bin/bash` 3.2, no Homebrew needed |
| Linux | bash 4 or 5 |

- **bash 3.2 or newer.** The code avoids everything newer, so the macOS
  built-in shell works.
- **Optional: git** — only for `toolbox update`. Without it the toolbox runs
  normally and installs from the release archive instead.
- **Optional: curl + tar** — only for the one-command bootstrap when git is
  absent.
- **Optional: node + npm** — only if you use the `agents` tool to install
  coding agents. The toolbox itself never needs Node.

There is no build step, no runtime, and no package manager. The whole
installation is a folder plus one small launcher command.

## Use

```sh
toolbox                     # interactive toolbox (the default)
toolbox list                # the tool table, no TUI
toolbox agents              # run a tool
toolbox agents --list       # pass arguments straight through
toolbox help                # usage
toolbox version             # v1.1.0 (v1.1.0) when installed from git
```

Arguments after a tool name go to that tool unchanged, and its exit status
becomes `toolbox`'s exit status, so tools compose in scripts. An unknown tool
name prints the table and exits `2`.

In the interactive toolbox:

| Key | Action |
| --- | --- |
| `↑` `↓` / `j` `k` | move |
| `PgUp` `PgDn` | jump a page |
| `Home` `End` / `g` `G` | first / last |
| `Enter` / `o` | run the selected tool |
| `/` | search (Enter keeps the query, Esc clears) |
| `s` | settings |
| `r` | rescan `tools/` |
| `u` | remove the `toolbox` command (asks first) |
| `?` | help |
| `q` / `Ctrl-C` | quit |

Mouse: click a row to select, click it again to run, wheel to scroll. Running a
tool from the toolbox gives it the real screen; when it exits, `Press Enter`
brings you back to a refreshed list. Below 64×16 the UI switches to a compact
one-line-per-tool layout, and below 40×8 it says the terminal is too small
instead of drawing something broken.

## Update

```sh
toolbox update --check       # any newer release?
toolbox update               # fast-forward to the newest version tag
toolbox update v1.1.0        # or to a specific tag
toolbox update main          # a branch, only when you ask for it
toolbox update --force       # discard local changes and reset to the target
```

`update` fetches `origin` including tags and fast-forwards to the **newest
version tag**, not to `main`; with no version tag on the remote it stops and
says so. It fast-forwards **only** when no tracked file has local changes and
no local commits diverge — a half-finished edit is never overwritten, and local
state such as `settings.conf` never blocks it. When a normal update refuses (or
a shallow tag clone hits a git error), `toolbox update --force` resets hard to
the target commit: it discards local tracked changes and ignores divergence, but
leaves git-ignored state like `settings.conf` in place. `--check` changes
nothing and exits `1` when an update is available, which makes it scriptable:

```sh
toolbox update --check >/dev/null && echo "up to date"
```

It needs `git` and a real checkout. A copy without `.git` (for example one
fetched from the release archive) says so plainly and offers no update; install
again with the bootstrap or a clone to get updates. Restart the toolbox after
updating. See [CHANGELOG.md](CHANGELOG.md) for what changed between versions.

## Uninstall

```sh
toolbox uninstall                   # the installed `toolbox` command
                                    # (or press `u` in the interactive toolbox)
./cli.sh uninstall                  # from the checkout
~/.local/share/cli-toolbox/cli.sh uninstall   # a bootstrap install
```

That removes the launcher command — it looks for the launcher on `PATH`
first, so a custom `--bin` directory works too — and it refuses to delete a
file it did not write. When run through the installed `toolbox` command it also
deletes the install folder (`~/.local/share/cli-toolbox`) and the `PATH` line
the installer added, so nothing is left behind. Run as `./cli.sh uninstall`
from a source checkout it removes only the command and keeps the folder (it may
be your repo); the toolbox folder is never deleted from a checkout.

## Configuration

Press `s` in any screen to change the look; the choice is saved and reused.

| Setting | Values | Default | Effect |
| --- | --- | --- | --- |
| `accent` | `blue` `violet` `cyan` `green` | `blue` | accent colour, gradient, selection tint |
| `colors` | `auto` `truecolor` `256` `16` | `auto` | colour depth; `16` emits only basic colours |
| `layout` | `auto` `comfortable` `compact` | `auto` | `auto` goes compact below 64×16 |

Preferences live in `settings.conf` next to the entry script (the repo root for
the dispatcher) and are git-ignored. Invalid values are ignored on load, so a
damaged file cannot break startup. Tool state stays inside each tool's folder.

## Tools

### `agents` — install and open CLI coding agents

```sh
toolbox agents              # open the agent launcher
toolbox agents --list       # plain table: agent, category, state, disk usage
toolbox agents --help
```

The catalog is `tools/agents/agents.conf` (id, display name, category, npm
package, binary, description, auth note) — `free` or `paid`. Inside the TUI:
`i` installs, `o`/`Enter` opens, `u` uninstalls, `c` clears the agent's cache
directories, `r` re-detects what is installed. Sizes come from the agent's
package directory and its cache; credentials and settings are never touched.

## Troubleshooting

**`toolbox: command not found`** — the installer's directory is not on `PATH`
yet. Re-run `./cli.sh install`: it adds the directory to your shell profile
(`~/.bashrc`, `~/.zshrc`, or `~/.bash_profile`) automatically. Open a new shell,
or `source` that file, to pick it up. If it could not edit a profile it prints
the exact `export PATH=…` line to add yourself.

**`update` refuses to run** — it says why: no `.git` (archive install), no
version tag on the remote, tracked files modified (commit or stash), or local
commits diverging from the remote (push them first). Nothing is overwritten
either way.

**`list` says "No tools yet"** — the folder is incomplete: `tools/<name>/` and
`lib/tui.sh` must sit next to `cli.sh`. A single copied `cli.sh` is not an
installation.

**The agents tool cannot install an agent** — it shells out to `npm`, so Node
and npm must be installed and on `PATH`. Auth notes for paid agents are printed
by the tool.

**The screen looks broken** — use a real terminal (Windows Terminal, Git Bash,
iTerm, a modern Linux terminal) at 64×16 or larger. Below 40×8 the UI only
prints a notice.

## Contributing

Bug reports, tools and improvements are welcome: [CONTRIBUTING.md](CONTRIBUTING.md)
covers the rules (plan first, no dependencies, bash 3.2, one shared UI
runtime), how to add a tool, and how to verify a change. Design decisions live
in [DESIGN.md](DESIGN.md); project status in [PLAN.md](PLAN.md). By taking part
you agree to the [Code of Conduct](CODE_OF_CONDUCT.md).

## License

[MIT](LICENSE) © 2026 Sharafas OM. Use it, change it, ship it.

## Layout

```
cli.sh               entry point: picker, table, dispatch, install, update
bootstrap.sh         one-command installer (fetch, then cli.sh install)
lib/tui.sh           shared TUI runtime: palette, helpers, keys, terminal
tools/<name>/        one folder per tool: tool.conf, entry script, its config
settings.conf        your UI preferences (git-ignored, created on first change)
.github/             issue templates
CODE_OF_CONDUCT.md   Contributor Covenant 2.1
```
