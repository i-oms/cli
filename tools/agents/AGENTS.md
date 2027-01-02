# AGENTS.md: the `agents` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5. The `agents` tool

Entry: `tools/agents/run.sh`, invoked as `./cli.sh agents` (or directly).

**Flags (non-interactive):**

- `--list` / `-l` — print the plain status table and exit.
- `--help` / `-h` — print the usage block: header lines 5–20 of the script
  itself, read by a bash loop (`usage`, no `sed` — two forks less). **Keep the usage text within header lines 5–20**,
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
  their files live in vendor-specific places), so `d` shows the binary path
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
- `d` (or `u`) runs `npm uninstall -g <pkg>` (`pipx uninstall` / `uv tool uninstall`
  for Python tools; script installs: see above); when npm fails, install and
  uninstall show the `sudo npm …` command and run it only after a `y`; `c`
  removes only the measured dirs, each guarded by `safe_cache_dir`: exists, a
  directory, under `$HOME/`, at least two levels deep, and not a shared root
  (`~/.cache`, `~/.config`, `~/.local`, `~/.local/share`, `~/.local/state`,
  `~/.npm`). Both restore the terminal, print what will change and require `y`.

**Newer versions** (`upd_*`). Nothing asks a registry at start-up, on refresh or
in `--list`. `R` runs one `npm outdated -g --parseable PKG…` (90 s limit) in the
background for the agents whose package folder is in the global `node_modules`;
an agent on `PATH` that npm did not install belongs to its own updater, since npm
would add a second copy. Copies nested in other packages are skipped, and a
version ahead of the newest release is no update (`upd_lt`). `U` takes the
marked agents (`Space`, `a`), else all with a newer version, and asks `R`'s
question first when nobody has. It lists old and new version and each command,
asks once, then runs them one by one: `npm install -g PKG@VERSION` (through
`sudo` when the global folder is not writable, shown before the question),
`pipx upgrade`, `uv tool upgrade`. npm's exit code is not enough: the version in
the package folder decides. Failed agents stay marked; Ctrl-C stops the rest.
pipx and uv agents are never reported as outdated, only updated when marked;
script installs are named and skipped.

Verified 2027-01-02 in a `node:22` container against the npm registry with small
packages in a scratch catalog: outdated found, declined, `--dry-run`,
`--read-only`, marked, all, a failing pipx, no registry (the reason is shown), an
npm that reports success without a change, `sudo` for a normal user. Quick frames
726, 0 failures; bash 3.2.57 `--help`, `--list`, `--json`. Not verified: updating
a real agent, an update on Windows while the agent runs, real `uv` / `pipx`.

**Settings (`settings.conf`)** — `key=value` lines, written only when changed
from the settings overlay. Inside the toolbox this is the shared root file
(DESIGN.md §7); the one in this folder is used only when it runs on its own.
Invalid values are ignored on load, so a corrupt file cannot crash startup.

| Key      | Values                                  | Default  | Effect                                                         |
| -------- | --------------------------------------- | -------- | -------------------------------------------------------------- |
| `accent` | `orange` `blue` `violet` `cyan` `green` | `orange` | accent + gradient + active tab (blueprint theme, DESIGN.md §2) |
| `colors` | `auto` `truecolor` `256` `16`           | `auto`   | color depth; forced 16 emits only basic SGR                    |
| `layout` | `auto` `comfortable` `compact`          | `auto`   | density                                                        |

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

| Key                                 | Action                                                      |
| ----------------------------------- | ----------------------------------------------------------- |
| `↑`/`↓`, `j`/`k`                    | move selection                                              |
| `PgUp`/`PgDn`                       | move 8 rows                                                 |
| `Home`/`g`, `End`/`G`               | first / last                                                |
| `←`/`→`, `Tab`/`Shift-Tab`, `h`/`l` | cycle filter tabs                                           |
| `Enter`, `o`                        | open selected (install first if missing)                    |
| `i`                                 | install selected                                            |
| `d`, `u`                            | uninstall selected (confirms with a dialog)                 |
| `c`                                 | clear the selected agent's cache (confirms with a dialog)   |
| `R`                                 | ask npm for newer versions                                  |
| `U`                                 | update the marked agents, or all with a newer version       |
| `Space`, `a`                        | mark an agent / all installed (`Esc` clears)                |
| `r`                                 | re-detect installed state                                   |
| `/`                                 | search (typing edits the query, Enter keeps it, Esc clears) |
| `s`                                 | settings overlay                                            |
| `?`                                 | help overlay (closes settings)                              |
| `q`, `Q`, `Ctrl-C`                  | quit (standalone run)                                       |
| `q`, `b`                            | started from the toolbox: back to its tool list (exit 200)  |
| `Q`, `Ctrl-C`                       | started from the toolbox: quit the toolbox too (exit 201)   |

**Mouse** (SGR protocol, enabled only in the interactive TUI): click a row to
select, click again to open, wheel scrolls, click a tab switches filter. Hit
tests read the globals `TAB_Y`, `LIST_TOP`, `LIST_BOTTOM`, so they follow the
active layout. Settings ignores mouse input.

**Terminal handling:** alternate screen, hidden cursor, single buffered repaint,
`stty` raw mode. Always restore on exit/signal — `restore_term` is trapped on
`EXIT`, `INT`, `TERM`, `HUP`. Do not add an exit path that skips it.
