# AGENTS.md: the `env` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5n). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5n. The `env` tool

Entry: `tools/env/run.sh` (`./cli.sh env`, or directly). Drawing number
`ENV-014`. Flags: `--list`/`-l` (plain tables of all five sheets),
`--help`/`-h` (header lines 5–20). No TTY → `--list`. Env: `ENV_PROFILE`
(the profile file to manage; default `~/.zshrc` for zsh, else `~/.bashrc`),
`ENV_PROJECT` (project folder for pins; default `$PWD`), `ENV_TMO` (version
probe watchdog, default 12 s), `ENV_CATALOG` (the catalog file).

**Catalog (`runtimes.conf`)** — `id | name | binaries | version args |
managers | install`, `|`-separated; `install` is `key=value` words
(`winget= brew= brewcask= apt= dnf= apk=`). Comments/blank lines skipped,
CR stripped; a missing or empty file falls back to the built-in
`EV_BUILTIN` copy (same list), like the agents catalog.

**Sheets** (`1`–`5`): runtimes, versions, path, vars, doctor.

**Scan (one background job).** PATH is split once and every folder is
indexed with one glob (`ev_index`, a readdir — `stat` per file is slow on
Windows); copies are looked up in that index. Every copy of a runtime
binary is probed in parallel (`exec <bin> <version args>`, at most 3 per
runtime) under one `ENV_TMO` watchdog; versions of plain binaries are cached
in `${TMPDIR}/cli-toolbox-env.<user>.cache` until the binary is newer than
the cache (`-nt`, no fork); copies a version manager owns (shims, nvm links,
rustup proxies) are always asked again. Version managers list what they
hold in the same parallel batch (`fnm list`, `pyenv versions`, `rustup
toolchain list`, `uv python list --only-installed --python-preference
only-managed`, `conda env list`; nvm, nvm-windows, sdkman and rvm are read
from their folders). Windows `reg query` (user env + system PATH) runs in
the batch too. The shadow map (names an earlier PATH entry already
provides; on Windows by `.exe/.cmd/.bat/.com`, case-insensitive) is one
`awk`. macOS `/usr/bin` stubs (git, python3, java without a JDK) are never
run — they open an install dialog. Owners come from the path
(`ev_owner`: nvm, fnm, volta, pyenv(-win), uv, conda, goenv, sdkman, jenv,
rbenv, rvm, rustup, brew, scoop, winget, choco, store, system).

**Doctor** (`derive`, fork-free): broken copies (no version within the
timeout), Store aliases ahead of a real copy, a manager's copy hidden by
another (`shadow`), managers installed but not set up (fix: add their init
lines to the block) or set up but inactive in this shell, project pins not
installed (fix: install through the manager), missing/duplicate/empty PATH
entries (fix: dedupe), `*_HOME/*_ROOT/*_DIR/GOPATH` pointing at a missing
folder, and `~/.bash_profile` not reading `~/.bashrc` (fix: a marked block
there).

**Detail pane** (scrolls, `det_trim`). Runtimes: `det_sub` sections "copies
on PATH" (every copy, PATH order) and "versions" (every version a manager
holds, `in use` / `default` as the row label; `ev_ver_rows`). Versions: the
same list for the runtime with the selected row marked `< this`. PATH: a
"shadowing" section (hidden count, `by #n` — the entries that win — up to
24 hidden names, displayed over at most 2 wrapped lines with `(+n more)`,
and `hides … in #n` for the later entries it beats), then
"whole PATH": a `det_stack` of entry states (ok / shadowed / missing /
duplicate / empty) and `det_bars` of the five folders with the most programs
(plus the selected one, accent; a pass over P_* per frame — PATH is short).
Vars: a PATH-like value (`*PATH*`, not secret) listed one entry per row.
Doctor: a problems / warnings stack. The `by` / `over` lists and the 24-name
cap come from the existing shadow-map `awk` (two more `P|` fields, no extra
process; empty awk fields travel as `-`, since `read` collapses tabs).

**Writes.** Only the marked block in the managed profile
(`# >>> cli-toolbox env >>>` … `# <<< cli-toolbox env <<<`), regenerated
from parsed state (`block_read` ↔ `block_text` must stay in step): vars
(`export N="v"`, `"`/`\`/backtick escaped, `$` live), `# init: <mgr>` …
`# end init` sections, one `export PATH="a:b:$PATH"` front line (entries are
written raw, so `front_ok` refuses a folder name with `"`, a backtick, `\`,
`$` or `:` before it gets there), and
`# dedupe PATH` + a POSIX snippet (checked with `dash -n`; drops repeats and
empty entries, keeps order). Unknown lines inside the block are kept. The
block is replaced where it stands (new: appended after one blank line);
removing it entirely also drops that blank line, so add + remove is
byte-identical. Every write: diff (`diff -u`), `confirm_yes`, backup to
`tools/env/backups/<file>.<ts>` (newest 10), then `cat > file` (owner and
mode kept). User lines are never edited — removing one comments it out
(`# (disabled by toolbox env) …`) after the same diff. PATH moves: block
entries move within the block, Windows user-registry entries within the
user PATH (`reg add … /t <original type>`, then `setx` on a throwaway name

- `reg delete` to broadcast the change); anything else can only be put
  first through the block. Windows variables: block or user registry
  (`reg add`/`reg delete`, type kept). Version actions go through the
  manager in the open terminal (`mgr_cmd`); nvm, sdkman and rvm are shell
  functions, called via `bash -c '. <init>; <fn> "$@"'` (`ev_sh_mgr`).

Verified (2026-12-03): scratch-HOME action suite 65/65 on Windows Git Bash
(fake managers and fake `reg`/`setx` record their arguments), Debian
container with apt's `rbenv` 19/19 (fix → init section, interactive shell
gets the shims, `rbenv global`, `.ruby-version`, version in use, dedupe
snippet under `dash`), frame sweep 4,848 frames / 0 failures, `--list` on
Windows, from a lone copy (built-in catalog) and in the container. Not verified: macOS (`/bin/bash` 3.2, BSD `ls`/`sed`, the stub
guard), zsh profiles, real nvm/pyenv/sdkman/rustup installs (network
installers were not run), an elevated Windows shell, a real TTY.

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. Pinned version, binary and note of a runtime.
Variable values go through `ev_mask`: a column must never show a value the
details hide.
