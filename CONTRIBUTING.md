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
   ```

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
`version`, `-v`, `--version`.

## Check your change

```sh
bash -n cli.sh
bash -n lib/tui.sh
bash -n tools/agents/run.sh
bash -n tools/docker/run.sh
./check-theme.sh             # theme is still shared, not copied
./cli.sh list
./cli.sh agents --list
./cli.sh docker --list       # read-only; needs a running Docker engine
./cli.sh does-not-exist      # exits 2
```

There is no test framework. Layout changes must be checked by rendering frames
and replaying the escape stream — the procedure is in [AGENTS.md](AGENTS.md)
§6. Say plainly what you could not verify: this project is developed without a
real TTY, so mouse, truecolor and alternate-screen restore need a live
terminal run by a human.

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
any other tag name, and the `release` job runs the fast checks and creates a
GitHub release with generated notes. `bootstrap.sh` and `toolbox update` select
the newest `vX.Y.Z` tag, so a tag that fails validation is never installed
automatically.

## Reporting a bug

Include your platform and shell (`toolbox version` prints the version, and
`uname -a` the platform), what you ran, what you expected and what happened.
For rendering problems, the terminal, its size and its font matter.

## License

By contributing you agree that your work is licensed under the
[MIT License](LICENSE), like the rest of the project.
