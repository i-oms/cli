# Dev Environment — Work Plan

For the `env` tool (`tools/env/`), drawing number `ENV-014`. Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in the root
[PLAN.md](../../PLAN.md) Task 1.

**Files:** `run.sh`, `tool.conf` (name=Env, desc=Runtimes, version
managers, PATH and environment variables), `runtimes.conf` (data-driven
catalog, like agents.conf), `settings.conf`, `PLAN.md`.

---

## Status at a glance

| # | Task | Status |
| --- | --- | --- |
| 1 | Build the env tool | queued |

## Goal

See and fix the developer environment: which runtimes are installed (and
which copy wins on PATH), their version managers and installed versions,
switching/installing versions, PATH problems (duplicates, missing dirs,
shadowed binaries), and environment variables in the shell profile — on
Windows, macOS and Linux.

## Catalog (`runtimes.conf`)

`id | name | binaries | version cmd | managers` — node (nvm, fnm, volta,
nvm-windows), python (pyenv, pyenv-win, uv, conda), go (goenv, official
dirs), java (sdkman, jenv, `JAVA_HOME`), ruby (rbenv, rvm), rust (rustup),
php, dotnet, deno, bun, git, docker, kubectl, terraform, aws/az/gcloud. A
missing file falls back to a built-in copy (agents tool pattern).

## Sheets

| # | Sheet | Rows | Detail |
| --- | --- | --- | --- |
| 01 | RUNTIMES | catalog entries: installed version or "not installed" | every copy found on PATH (`type -a`) with versions — the first wins; manager in charge; install hint per OS (winget/brew/apt/dnf/apk) |
| 02 | VERSIONS | for the selected runtime's manager: installed versions, default/current, project pin files in cwd (`.nvmrc`, `.python-version`, `.tool-versions`, `go.mod` toolchain) | |
| 03 | PATH | each PATH entry in order | exists?, duplicate?, how many binaries, which ones shadow later entries, source (profile file + line when found) |
| 04 | VARS | variables set in the user's profile files (`~/.bashrc`, `~/.zshrc`, `~/.profile`, `~/.bash_profile`; Windows user env via `reg query HKCU\Environment`) | value (secrets masked: names matching KEY/TOKEN/SECRET/PASSWORD), file:line |

## Keys

`i` install a runtime version through its manager (`nvm install 22`,
`pyenv install 3.13`, `rustup toolchain install`…) in the open terminal,
`Enter` on VERSIONS = use / set default, `d` uninstall a version (confirmed),
`p` pin the version for a project dir (writes the pin file), on PATH:
`d` remove an entry from the profile line it came from (marked edit),
`K`/`J` move up/down (profile rewrite, previewed), `x` remove duplicates;
on VARS: `i` add, `e` edit, `d` remove (marked block `# >>> cli-toolbox env
>>>`, like `install`'s PATH block); `v` view, `r`, `/`.

## Advanced

- Diagnose: binaries shadowed by an earlier PATH entry (e.g. Windows
  `python.exe` store alias before pyenv-win), version managers not
  initialised in the profile, `JAVA_HOME` pointing at a missing dir.
- Edits are confined to the tool's marked block in the profile (never
  rewriting the user's own lines without showing a diff and asking);
  Windows user variables via `setx` (warn: affects new shells only).

## Steps

- [ ] 1. Catalog + RUNTIMES scan (`type -a`, version probes in parallel).
- [ ] 2. VERSIONS per manager (nvm, fnm, pyenv, uv, rustup, sdkman, rbenv, goenv first).
- [ ] 3. PATH analysis + profile source mapping + marked-block edits.
- [ ] 4. VARS sheet incl. Windows `reg query`/`setx`.
- [ ] 5. Verify + docs, clear task.

## How to verify

Scratch `HOME` with fake profiles and fake binaries on a scratch PATH
(version scripts printing known strings); live probes on this host
(read-only); frame sweep.

## Known limitations (expected)

Version managers that are shell functions (nvm) are called via `bash -lc`
sourcing their init script; conda environments are listed, not managed.

## Next step

Queued after `net`.
