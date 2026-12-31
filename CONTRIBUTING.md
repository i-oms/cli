# Contributing

Thanks for taking a look. This project is small on purpose: a dependency-free
Bash toolbox where every tool is a folder you can copy in or out.

## Before you change anything

Read, in this order:

1. [AGENTS.md](AGENTS.md) — the working rules. It applies to humans as well as
   AI agents, because the code has a few non-obvious constraints.
2. [DESIGN.md](DESIGN.md) — the shared visual language every tool's UI follows.
3. [PLAN.md](PLAN.md) — project plan, status table and verification log.

The rules that surprise people:

- **Plan first, with permission.** Any change beyond a trivial edit gets an
  entry in `PLAN.md` (or `tools/<name>/PLAN.md`) before code: goal, steps,
  decisions. `PLAN.md` is sacred — show the exact edit and wait for the user's
  approval before adding, ticking or removing a task. Record the real
  verification results when you propose the completion edit. A new agent may
  pick up your work with only the repository to go on.
- **Never duplicate TUI code.** Every interactive tool sources `lib/tui.sh`.
  Add shared behavior there; `./check-theme.sh` fails if an entry script
  redefines one of its functions.
- **One key per task.** Pick a new action's key from the table in DESIGN.md §6;
  `./check-keys.sh` fails when a key is bound twice or is a shared one.
- **Every change asks the gate.** Run it through `run_shown` / `quick`, or call
  `gate "…"` first (DESIGN.md §6, "Dry run and read-only"); a command that only
  reads uses `run_read`. `./check-gate.sh` finds direct changes that do not ask.
- **Bash 3.2 is the floor** (macOS's stock `/bin/bash`): no `${var,,}`,
  `declare -A`, `mapfile`, `${arr[-1]}` or fractional `read -t`.
- **No new dependencies**: bash builtins, `printf`, `stty`, `tput`,
  `command -v`. `git` is optional and used only by `cli.sh update`.
- **The render path is fork-free**: no `$(...)`, `wc`, `sed` or `awk` inside
  `render`. Draw with `printf -v` into strings.
- **Widths are display cells, not bytes**: keep padded text ASCII.

## Adding a tool

1. Create `tools/<name>/` — the folder name is the command name.
2. Add `tools/<name>/tool.conf`:

   ```ini
   name=My Tool
   desc=One line shown in the tool table
   entry=run.sh
   group=dev
   needs=curl ?openssl
   ```

   `group` picks the dispatcher's tab: one of `system`, `network`, `dev`,
   `data` (missing or anything else means `other`).
   `needs` lists the commands the tool calls (`?` = optional, `a|b` = either,
   `@linux` / `@macos` / `@windows` = only there); `toolbox doctor` checks them.

3. Add the entry script and make it executable:

   ```sh
   #!/usr/bin/env bash
   echo "hello from my tool: $*"
   ```

   ```sh
   chmod +x tools/<name>/run.sh
   ```

4. `./cli.sh list` — it appears immediately. There is no registry to edit.

The entry can be any executable (bash, Python with a shebang, a compiled
binary). A non-executable `*.sh` entry is run with `bash`.

If it has a TUI, source the shared runtime from the script's own location —
never `$PWD`:

```sh
TUI_LIB="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../../lib/tui.sh"
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
TUI_TITLE="My Tool"          # wordmark; set before detect_colors
```

Reserved command names (a tool folder with one of these can never run):
`list`, `ls`, `help`, `-h`, `--help`, `install`, `uninstall`, `update`,
`version`, `-v`, `--version`, `export`, `import`, `runbook`.

## Check your change

```sh
./check.sh                   # every fast check: syntax, portability, theme, tools
./check.sh --quick           # skips the slow --list runs (disk, logs, health)
```

It runs on pull requests targeting `main` and on direct pushes to `main` on
Linux, macOS and Windows Git Bash (`.github/workflows/ci.yml`) — a PR merge
landing on `main` is skipped, its PR run already checked the code — and on
macOS again with the stock `/bin/bash` 3.2, the oldest shell the project
supports. CI runs `--quick` so a run takes minutes: the frame check runs on
Linux only (`--no-frames` elsewhere), and each job stops after 25 minutes.
Run the full `./check.sh` locally before a release.

There is no test framework. Layout changes are checked by rendering frames
and replaying the escape stream:

```sh
./check-frames.sh                 # every target with frames.sh, full sweep
./check-frames.sh --quick         # the grid CI runs
./check-frames.sh toolbox agents  # one or more targets
./check-frames.sh --jobs=2        # fewer targets at once (default: CPU count)
./check-frames.sh --selftest      # the replay checker itself
```

A target is `toolbox` (the dispatcher) or a tool folder name. The harness
sources the target's entry script, then its `frames.sh` (`frames.sh` at the
repo root for the dispatcher) and calls:

- `frames_seed` — fill the tool's arrays with fixture values, once. Nothing
  may run a command or write outside the harness scratch folder.
- `frames_states` — print one state name per line.
- `frames_apply STATE` — set the tool's globals for that state. Call
  `build_list` yourself when the tool needs it; the harness calls `render`
  next and restores `COLS`/`ROWS` from `FR_COLS`/`FR_ROWS` when set.
- `frames_deep` (optional) — the states for the full 40–200 × 8–50 geometry
  sweep; the first state is the default.

Every state renders at the boundary grid (widths 40 64 80 120 200, heights
8 16 24 50) in truecolor, 256 and 16 colors. The deep states also render at
every width and height from 40–200 × 8–50, in truecolor (color depth changes
bytes, not geometry). A state that fixes its own size with `FR_COLS` /
`FR_ROWS` — the "too small" notices — renders once per depth. A frame passes
when every row stays inside the width, every cursor address inside the
height, and every escape is one `draw_frame` emits. The checker counts UTF-8
lead bytes, so it matches the library's `${#}` width contract; double-width
glyphs are not measured.

Give every UI tool a `frames.sh` next to its entry: fixtures with a long
name, a wide-character name and an empty list, plus the states that can
change the layout (list, search, help, settings, toast, busy, compact, too
small). Say plainly what you could not verify: this project is developed
without a real TTY, so mouse, truecolor and alternate-screen restore need a
live terminal run by a human.

Keep the file modes: scripts stay executable, text stays LF (`.gitattributes`).

## Releasing

Tags are the releases, and only `vX.Y.Z` is valid (three numeric components, no
leading zeros, no prerelease/build suffix). The tag is the version: no file
carries a version number, so there is nothing to bump. The toolbox and every
tool show the tag they were installed or updated to (`vX.Y.Z`, or
`vX.Y.Z+dev` for a checkout past it). Tag and push:

```sh
git tag v1.2.0
git push origin v1.2.0
```

The tag push runs `.github/workflows/release.yml`: the `validate` job rejects
any other tag name, and the `release` job runs `bash check.sh --quick` and
creates a GitHub release with generated notes. `bootstrap.sh` and `toolbox
update` select the newest `vX.Y.Z` tag, so a tag that fails validation is never
installed automatically.

## Reporting a bug

Include your platform and shell (`toolbox version` prints the version, and
`uname -a` the platform), what you ran, what you expected and what happened.
For rendering problems, the terminal, its size and its font matter.

## License

By contributing you agree that your work is licensed under the
[MIT License](LICENSE), like the rest of the project.
