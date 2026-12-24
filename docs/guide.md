# User guide

Everything beyond the [README](../README.md): the full key map, installer options, updating, uninstalling, settings and troubleshooting. Each tool's own sheets and keys are in [tools.md](tools.md).

- [Keys](#keys)
- [Installer options](#installer-options)
- [Update](#update)
- [Uninstall](#uninstall)
- [Configuration](#configuration)
- [Troubleshooting](#troubleshooting)
- [Project layout](#project-layout)

## Keys

| Key                                                                    | Action                                                                                                   |
| ---------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------- |
| <kbd>↑</kbd> <kbd>↓</kbd> · <kbd>j</kbd> <kbd>k</kbd>                  | move                                                                                                     |
| <kbd>PgUp</kbd> <kbd>PgDn</kbd>                                        | jump a page                                                                                              |
| <kbd>Home</kbd> <kbd>End</kbd> · <kbd>g</kbd> <kbd>G</kbd>             | first / last                                                                                             |
| <kbd>←</kbd> <kbd>→</kbd> · <kbd>Tab</kbd> · <kbd>h</kbd> <kbd>l</kbd> | switch tool group                                                                                        |
| <kbd>Enter</kbd> · <kbd>o</kbd>                                        | run the selected tool                                                                                    |
| <kbd>/</kbd>                                                           | search (<kbd>Enter</kbd> keeps the query, <kbd>Esc</kbd> clears)                                         |
| <kbd>=</kbd> <kbd>,</kbd>                                              | sort the list by the next column · reverse (or click a heading)                                          |
| <kbd>s</kbd>                                                           | settings                                                                                                 |
| <kbd>r</kbd>                                                           | rescan `tools/`                                                                                          |
| <kbd>u</kbd>                                                           | remove the `toolbox` command (asks first)                                                                |
| <kbd>Ctrl</kbd>+<kbd>T</kbd>                                           | select text with the mouse, to copy it                                                                   |
| <kbd>O</kbd>                                                           | open the related tool: ports → firewall / docker, proc → docker, docker and services → logs, nginx → ssl |
| <kbd>?</kbd>                                                           | help                                                                                                     |
| <kbd>q</kbd> · <kbd>Ctrl</kbd>+<kbd>C</kbd>                            | quit                                                                                                     |

**Mouse:** click a row to select, click again to run, click a group tab to
switch to it, scroll with the wheel.

**Copying text:** press <kbd>Ctrl</kbd>+<kbd>T</kbd> in any tool. The screen
freezes and the mouse selects text as in a plain terminal; copy with your
terminal's own key (Windows Terminal: <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>C</kbd>).
<kbd>Tab</kbd> shows the selected item's details alone, with long values in
full. <kbd>Esc</kbd> goes back.

**Detail pane (every tool but `agents`):** when the details on the right are
longer than the screen they scroll. Press <kbd>]</kbd> (or click the pane)
and <kbd>↑</kbd> <kbd>↓</kbd>, <kbd>PgUp</kbd> <kbd>PgDn</kbd>,
<kbd>g</kbd> <kbd>G</kbd> scroll it; <kbd>Esc</kbd> or <kbd>[</kbd> go back
to the list. <kbd>Shift</kbd>+<kbd>↑</kbd> <kbd>↓</kbd> and the mouse wheel
over the pane scroll it at any time. The pane shows `▲ 4-12/31 ▼` and a
scroll thumb on the divider when there is more.

**Cancelling:** <kbd>Esc</kbd> stops the scan that is running. While an action
runs (the status line says which), press <kbd>Esc</kbd> twice: it may be half
done.

**Running a tool** opens it inside the same full-screen app: no trip back to
the shell on the way in or out. Inside a tool started from here,
<kbd>q</kbd> or <kbd>b</kbd> goes straight back to this list and
<kbd>Q</kbd> or <kbd>Ctrl</kbd>+<kbd>C</kbd> quits the whole toolbox. When a
tool exits on its own, <kbd>Enter</kbd> brings you back to a refreshed list.

**Small terminals:** below 64×16 the UI switches to a compact
one-line-per-item layout; below 40×8 it shows a "terminal too small" notice
instead of drawing something broken.

## Installer options

Pass options through the pipe with `bash -s --`:

```sh
curl -fsSL https://raw.githubusercontent.com/i-oms/cli/main/bootstrap.sh | bash -s -- --name tb
```

| Option         | Environment   | Meaning                    | Default                                                                                            |
| -------------- | ------------- | -------------------------- | -------------------------------------------------------------------------------------------------- |
| `--dir DIR`    | `TOOLBOX_DIR` | where the toolbox lives    | `~/.local/share/cli-toolbox`                                                                       |
| `--ref REF`    | `TOOLBOX_REF` | branch or tag to install   | newest `vX.Y.Z` tag                                                                                |
| `--name NAME`  |               | name of the command        | `toolbox`                                                                                          |
| `--bin DIR`    |               | where the launcher goes    | first writable of `~/.local/bin`, `~/bin`, `/usr/local/bin` already on `PATH`, else `~/.local/bin` |
| `--no-install` |               | fetch only, add no command |                                                                                                    |
| `-h`, `--help` |               | show the bootstrap help    |                                                                                                    |

- **Re-running is safe.** On an existing toolbox folder the bootstrap only
  re-links the command.
- **Releases only by default.** The bootstrap installs the newest `vX.Y.Z` tag,
  never `main`. Use `--ref main` when you really want a branch.
- **Git is optional.** With git it makes a shallow clone (so `update` works);
  without it, it downloads the release archive with `curl` + `tar`.
- **PATH is handled for you.** The installer adds its directory to your shell
  profile in a marked block (`~/.zshrc`, `~/.bashrc` or `~/.bash_profile`). If
  it cannot write a profile, it prints the exact `export PATH=…` line.
- **A release is required.** A git checkout must carry a `vX.Y.Z` tag, and a
  copied folder must carry the `.toolbox-release` marker. Without one,
  `install` stops with `no release found` and writes nothing.

## Update

```sh
toolbox update --check      # is a newer release available?
toolbox update              # fast-forward to the newest version tag
toolbox update v1.1.4       # or to a specific tag
toolbox update main         # a branch, only when you ask for it
toolbox update --force      # discard local changes and reset to the target
```

> [!NOTE]
> `update` is careful by design. It only fast-forwards when no tracked file has
> local changes and no local commits diverge, so a half-finished edit is never
> overwritten. Your `settings.conf` never blocks it.

- `--force` resets hard to the target commit when a normal update refuses (or
  a shallow clone hits a git error). It discards local tracked changes but
  keeps git-ignored state like `settings.conf`.
- `--check` changes nothing; it exits `0` when up to date and `1` when an
  update is available (it cannot be combined with `--force`):

  ```sh
  toolbox update --check >/dev/null && echo "up to date"
  ```

- `update` needs `git` and a real checkout. An archive install says so plainly;
  reinstall with the bootstrap or a clone to get updates.

Restart the toolbox after updating. What changed between versions is in
[CHANGELOG.md](../CHANGELOG.md).

## Uninstall

```sh
toolbox uninstall           # remove the command, its folder and its PATH line
```

Through the installed command, this removes **everything**: the launcher, the
install folder it runs from (`~/.local/share/cli-toolbox` for a bootstrap
install) and the `PATH` line the installer added. It finds the command it was
started from, so a custom `--name` or `--bin` needs no flags. The launcher and
the `PATH` line are only removed when the toolbox wrote them; the folder is
named and deleted only after you answer `y` (it also holds your settings and
any tool you added). In a script, `toolbox uninstall --yes` answers for you;
without a terminal and without `--yes` the folder is kept.

> [!TIP]
> Run from a source checkout as `./cli.sh uninstall`, it removes only the
> command and keeps the folder, since that folder may be your repo. The TUI's
> <kbd>u</kbd> also removes only the command.

## Configuration

Press <kbd>s</kbd> in any screen to change the look. Your choice is saved and
reused.

| Setting  | Values                                  | Default  | Effect                                      |
| -------- | --------------------------------------- | -------- | ------------------------------------------- |
| `accent` | `orange` `blue` `violet` `cyan` `green` | `orange` | accent colour, gradient, active tab         |
| `colors` | `auto` `truecolor` `256` `16`           | `auto`   | colour depth; `16` emits only basic colours |
| `layout` | `auto` `comfortable` `compact`          | `auto`   | `auto` goes compact below 64×16             |

Preferences live in one `settings.conf` at the toolbox root and are
git-ignored: a change made in any tool applies to every tool. A tool folder
run on its own, outside the toolbox, keeps its own `settings.conf`. Invalid
values are ignored on load, so a damaged file cannot break startup.

## Troubleshooting

<details>
<summary><b><code>toolbox: command not found</code></b></summary>

The installer's directory is not on `PATH` yet. Open a new shell, or `source`
your profile (`~/.bashrc`, `~/.zshrc` or `~/.bash_profile`). Still missing?
Re-run the installer (`~/.local/share/cli-toolbox/cli.sh install` for a
bootstrap install, `./cli.sh install` in a checkout); if it cannot edit a
profile it prints the exact `export PATH=…` line to add yourself.

</details>

<details>
<summary><b><code>update</code> refuses to run</b></summary>

It always says why: no `.git` (archive install), no version tag on the remote,
modified tracked files, or local commits that diverge from the remote. Nothing
is overwritten. To discard local changes, use `toolbox update --force`.

</details>

<details>
<summary><b><code>list</code> says "No tools yet"</b></summary>

The folder is incomplete: `tools/<name>/` and `lib/tui.sh` must sit next to
`cli.sh`. A single copied `cli.sh` is not an installation.

</details>

<details>
<summary><b>The agents tool cannot install an agent</b></summary>

It shells out to `npm`, so Node and npm must be installed and on `PATH`. Auth
notes for paid agents are shown in the tool.

</details>

<details>
<summary><b>The screen looks broken</b></summary>

Use a real terminal (Windows Terminal, Git Bash, iTerm, any modern Linux
terminal) at 64×16 or larger. Below 40×8 the UI only prints a notice.

</details>

## Project layout

```
cli.sh               entry point: picker, table, dispatch, install, update
bootstrap.sh         one-command installer (fetch, then cli.sh install)
check-theme.sh       guard: no tool may redefine a shared UI function
check-keys.sh        guard: no shortcut key may be bound twice or hidden
check.sh             one command for every fast check (also runs in CI)
lib/tui.sh           shared TUI runtime: palette, helpers, keys, terminal
lib/ports.sh         shared socket-table parser (ports, firewall, proc)
lib/net.sh           shared DNS-flush, resolver, elevation and Windows net.exe / netsh helpers (hosts, net, users, firewall)
lib/sched.sh         shared scheduler helpers: tagged crontab line / Task Scheduler job, cron expression evaluator (cron, backup, health)
lib/sshkeys.sh       shared SSH key-line parsing, key type names, weak-key rule, batch fingerprints (ssh, users)
lib/dates.sh         shared pure-bash calendar arithmetic (ssl, users)
lib/procs.sh         shared process-ending helpers: liveness, kill command, guards (proc, ports)
lib/docker.sh        shared docker CLI wrappers: path conversion off, winpty (docker, db)
lib/util.sh          shared command watchdog for systems without `timeout` (db, net)
tools/<name>/        one folder per tool: tool.conf, entry script, its config
settings.conf        your UI preferences (git-ignored, created on first change)
.github/             issue templates, the CI checks and the release workflow
```
