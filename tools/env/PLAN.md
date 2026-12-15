# Dev Environment — Work Plan

For the `env` tool (`tools/env/`), drawing number `ENV-014`. Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in the root
[PLAN.md](../../PLAN.md) Task 1. The contract (catalog, scan, block format,
writes) is AGENTS.md §5n — until the coordinator merges it, the text is in
`HANDOFF.md` in this folder.

**Files** (all in this folder)

| File            | Role                                                                          |
| --------------- | ----------------------------------------------------------------------------- |
| `run.sh`        | The TUI (`./cli.sh env`), `--list`, `--help`                                  |
| `tool.conf`     | Module metadata: name, description, entry                                     |
| `runtimes.conf` | Runtime catalog (6 `\|`-separated fields; built-in fallback in `run.sh`)      |
| `backups/`      | Profile backups made before every write (created on first write, git-ignored) |
| `settings.conf` | UI preferences (created on first change, git-ignored)                         |
| `HANDOFF.md`    | Doc text for the shared files (coordinator merges it, then deletes it)        |
| `PLAN.md`       | This file                                                                     |

---

## Status at a glance

| #   | Task                 | Status |
| --- | -------------------- | ------ |
| —   | No outstanding tasks | —      |

## Decisions (2026-12-03)

- Five sheets, not four: a **DOCTOR** sheet collects every problem with a
  one-key fix (`x`) where one exists; `Enter` jumps to the item.
- Writes are confined to one marked block in the managed profile; the block
  is regenerated from parsed state (vars, `# init:` sections, one front PATH
  line, `# dedupe PATH`), unknown lines inside it are kept, and removing it
  restores the file byte for byte. User lines are only ever commented out,
  after a diff.
- PATH reordering is real only where the tool owns the order: the block's
  front list and the Windows user PATH (registry). Anything else can be put
  first through the block (`K`).
- Windows registry writes use `reg add` with the value's original type
  (`setx` truncates at 1024 characters); a throwaway `setx` + `reg delete`
  broadcasts the change.
- Forks cost 1–3.5 s each on the (loaded) Windows dev host, so the scan
  indexes each PATH folder with one glob instead of a `stat` per file, runs
  probes, manager listings and `reg query` in one parallel batch under a
  watchdog, probes at most 3 copies per runtime, and caches versions of
  plain binaries (`-nt` against the cache file, no fork).
- Network installers (nvm/rustup/pyenv `curl | bash`) were not run in tests;
  the live manager test uses Debian's packaged `rbenv`.

## Next step

One live run in a real terminal (cannot be done headlessly): Windows
Terminal / mintty and macOS `/bin/bash` 3.2 (BSD `ls`/`sed`/`diff`, the
`/usr/bin` stub guard, zsh profile). Check: mouse and tab clicks, `i` with a
real nvm / pyenv / rustup install, `Enter` on a version, `p` in a project,
`K`/`J`/`x` on PATH with a new shell afterwards, `E` editing the profile,
and on Windows a user-registry PATH move (non-elevated is enough — `HKCU`).

---

## How to verify (repeatable)

1. Fast checks and the portability audit (AGENTS.md §6), `./cli.sh env
--help` (16 lines) and `--list` (also from a lone copy of the folder
   without `runtimes.conf`: the built-in catalog is used).
2. Frame sweep: source `run.sh`, `SETTINGS_FILE` scratch, `TUI_TITLE`,
   `TUI_DWG`, `COLOR_MODE`, `detect_colors`, `make_blanks`, feed a synthetic
   fixture (`H|`, `P|`, `M|`, `V|`, `W|`, `R|`, `Q|`, `E|`, `B|`, `Z|`, `U|`
   lines in `scan_job`'s field order) to `scan_apply`, `LOADED=1`, then per
   sheet `build_list` + `render`; replay with `check_frames.py`.
3. Actions on a scratch `HOME` (never the real profile): stub `term_open`,
   `term_close`, `init_term`, `restore_term`, `on_return`, `page`,
   `edit_file`; put fake `pyenv`/`rustup`/`fnm`/`reg`/`setx` scripts that log
   their arguments first on `PATH` (as `/c/...` paths — a `C:/` entry breaks
   PATH splitting), unset `NVM_HOME`/`NVM_SYMLINK`; set `BACKUP_DIR` to a
   scratch folder; feed answers with `< <(printf …)`. Do not name a harness
   variable `SB` (the library's selection-background color).
4. Live manager: a throwaway `debian:12-slim` container with the repo mounted
   read-only and `apt-get install rbenv ruby`; fake versions are folders in
   `~/.rbenv/versions`; phase 2 runs in `bash -ic` (Debian's `.bashrc` returns
   early for non-interactive shells).

**Latest results (2026-12-03, Windows 11 Git Bash bash 5.3; Debian 12
container bash 5.2 / dash):** `bash -n`, `check-theme`, portability and CRLF
greps clean; `--help` 16 lines; `--list` rc 0 on Windows and from a lone copy
(built-in catalog). Frames: 4,848 (widths 40, 52, 63, 64, 72, 80, 100, 120,
160, 200 × heights 8/16/24/40 × 5 sheets × truecolor/256/16 ×
plain/help/settings/search/no-results/toast/busy/last, plus pending and empty
states), 0 failures. Scratch-HOME actions 65/65: scan (managers, versions,
pins, PATH sources, profile vars, bash_profile check), block var
add/edit/escape round trip/remove back to byte-identical, bad names and PATH
refused, user line commented out, override wins, PATH put-first / add / move /
remove / dedupe (bash), doctor fixes (nvm init, bash_profile), pyenv
global/install/uninstall, nvm through its shell function, `d` answered n,
rustup default, pins (`.python-version`, `rust-toolchain.toml`,
`.tool-versions` in place), Windows registry PATH move/remove and variable
add/edit (type kept)/remove with fake `reg`/`setx`, helpers. Container
(rbenv): 19/19 — fix writes the init section, interactive shell gets the
shims, `rbenv global`, `.ruby-version`, ruby owned by rbenv, version in use,
dedupe block passes `dash -n` and works under dash, `--list`. Scan time on
the dev host: ~45–60 s cold and ~45 s cached while three other agents
loaded the machine (forks ~3.4 s each); most of it is process start-up.

## Known limitations

- Scan speed depends on fork cost: every probe and manager listing is a
  process. On a loaded Windows host a cold scan can take a minute (it runs
  in the background; the list shows `…` meanwhile).
- At most 3 copies per runtime are probed; further copies show `-` until `v`.
- A manager listing slower than `ENV_TMO` (12 s) is cut off and its versions
  are missing until the next refresh (seen with `uv python list` under load).
- Version managers that are shell functions (nvm, sdkman, rvm) are run via
  `bash -c '. <init>; …'`; conda environments are listed only; volta cannot
  uninstall node versions; jenv installs nothing (it adds existing JDKs).
- Profiles: bash and zsh files are read; fish is not managed. Debian's
  default `.bashrc` returns early for non-interactive shells, so the block
  (appended at the end) applies to interactive shells only.
- Removing a block that sits after user's own trailing blank lines drops one
  of them (the separator rule cannot tell them apart).
- Windows: the system PATH (`HKLM`) is read-only here (needs an
  administrator); registry changes reach new programs only.
- Not verified: macOS (`/bin/bash` 3.2, BSD tools, the stub guard), zsh,
  real network installs through managers, a real TTY.
