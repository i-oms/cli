# CLI Toolbox — Project Plan

Project-wide work plan. Tool plans stay inside their module
(`tools/<name>/PLAN.md`). Follow [AGENTS.md](AGENTS.md) strictly.

## Working rule (read first)

This file is the primary working rule, [AGENTS.md](AGENTS.md) invariant 1:

1. **Plan first** — read this file, add the task (goal, scope, steps) and mark
   it `active` before touching any other file.
2. **Do the work** — mark each step `done` as it lands, not at the end.
3. **Mark it complete** — flip the row to `done`, record the verification
   commands and their real results, then note limitations and the next step.

No task is too small for an entry. When a session ends for any reason, this
file must be accurate enough for a new agent to continue unaided.

## Goal

One entry point for a growing set of terminal tools, with every tool (and the
dispatcher itself) sharing the TUI language in [DESIGN.md](DESIGN.md).

## Status

| # | Task | Status |
| --- | --- | --- |
| 1 | Dispatcher: discovery, list, run, args pass-through | done |
| 2 | Agents module packaged under `tools/agents/` | done |
| 3 | Shared design system (`DESIGN.md`) + binding rule | done |
| 4 | Interactive toolbox TUI in `cli.sh` per DESIGN.md | done |
| 5 | macOS / Linux portability pass (bash 3.2 floor, LF, exec bits) | done |
| 6 | Shared TUI runtime in `lib/tui.sh` + `check-theme.sh` guard | done |
| 7 | Toolbox launch returns to the UI instead of `exec`-ing the tool | done |
| 8 | Reuse promoted to strict invariant 3 in `AGENTS.md` | done |
| 9 | Plan-first workflow promoted to primary invariant 1 in `AGENTS.md` | done |
| 10 | Enter does nothing in both TUIs when the terminal sends LF | done |
| 11 | Single-command install + argument-based update (`install`/`uninstall`/`update`/`version`) | done |
| 12 | `bootstrap.sh`: paste-and-run install with no manual clone | done |
| 13 | README as a user guide + the open-source essentials (LICENSE, CONTRIBUTING, CHANGELOG) | done |
| 14 | `toolbox install` / `toolbox uninstall` act on the shim they were started from | done |
| 15 | `u` in the toolbox TUI removes the launcher command; custom command names found | done |
| 16 | Open-source community set: `CODE_OF_CONDUCT.md` + `.github/ISSUE_TEMPLATE/` | done |
| 17 | Install and update target the latest version tag; abort when none is tagged | done |
| 18 | Release workflow on tag push; strict `vX.Y.Z` tag format; `VERSION` 1.1.0 | done |
| 19 | `cli.sh install` refuses when no `vX.Y.Z` release tag exists | done |
| 20 | Install auto-adds the bin dir to the shell profile; `update --force` | done |

## Task 20 — Install adds the bin dir to PATH; `update --force` (done)

**Request** (1) The installer only *prints* the `export PATH=…` line; the user
must add it by hand, so `toolbox` is "command not found" right after a
bootstrap. The install process must add the directory to the shell profile
itself. (2) `toolbox update` sometimes fails with a git error; the user wants
`update` to be able to force the update through.

**Scope / decisions**

1. `cmd_install` calls a new `ensure_on_path "$BIN"` after writing the shim. It
   is idempotent (a marked block `# >>> cli-toolbox PATH >>>` … `# <<<`), so a
   re-install never duplicates the line.
2. Profile target by `$SHELL`: zsh → `~/.zshrc`; bash/unknown → `~/.bashrc`
   (plus `~/.bash_profile` when it already exists, since a bash login shell
   reads that, not `.bashrc`); fish → prints a `fish_add_path` hint (different
   syntax, not edited). No new profile file is created and `.profile` is never
   shadowed. With no `HOME`, or when nothing could be written, it falls back to
   the current printed hint.
3. `update` gains `--force` / `-f`: after resolving the target ref it compares
   `HEAD` to the ref commit and, when they differ, runs `git reset --hard <ref>`
   — discarding local tracked changes and ignoring divergence/detached HEAD.
   This avoids `rev-list` on shallow tag clones (the bootstrap clone is
   `--depth 1`). Without `--force` the safe ff-only path is unchanged; its
   refusal messages now point at `update --force`. `settings.conf` is git-ignored
   so `reset --hard` never touches it.
4. Uninstall is left alone (no profile edit): a `--bin` dir may hold other
   shims, so removing the shared PATH line is not safe. Docs updated.

**Steps**

1. `cli.sh`: add `PATH_MARK_*`, `profile_has_block`, `append_path_block`,
   `ensure_on_path`; call it in `cmd_install` (replace the printed hint block).
2. `cli.sh`: add `force` parsing + forced `reset --hard` branch in `cmd_update`;
   update `update --help` and the dirty/diverge messages.
3. Docs: AGENTS §4 install/update rows + paragraphs, README install/update/
   troubleshooting, CHANGELOG.
4. Verify: `bash -n`, `check-theme.sh`, list/help commands, portability greps;
   install into a scratch HOME (profile gets one marked block, re-run does not
   duplicate); forced update on a scratch clone with a dirty tracked file and a
   diverged commit resets to the target and keeps the ignored file.

**Result** `cmd_install` now calls `ensure_on_path "$BIN"` after writing the
shim. `ensure_on_path` appends a marked block (`PATH_MARK_BEGIN`/`END`) to the
shell profile chosen by `$SHELL` — `~/.zshrc` for zsh, `~/.bashrc` (plus
`~/.bash_profile` when it exists) otherwise, a `fish_add_path` hint for fish —
idempotently (`profile_has_block`/`append_path_block`), creating no new profile
file and never shadowing `~/.profile`; it falls back to the printed
`export PATH=…` line with no `HOME` or when nothing is writable. `cmd_update`
gained `--force`/`-f` (and a `--check`+`--force` conflict guard, rc 2): after
resolving the ref it compares `HEAD` to the ref commit with `rev-parse` (not
`rev-list`, which is unreliable on the `--depth 1` tag clone) and runs
`git reset --hard <commit>` when they differ, discarding local tracked changes
and ignoring divergence while leaving git-ignored state (e.g. `settings.conf`)
in place. The safe ff-only path is unchanged; its dirty/diverge refusals now
say "or run `toolbox update --force`". AGENTS §4 (install/update rows + the
Install-and-update paragraphs), README (quick start, Update, Troubleshooting)
and CHANGELOG document both.

**Verification**

- `bash -n` clean for `cli.sh`, `bootstrap.sh`, `lib/tui.sh`,
  `tools/agents/run.sh`; `./check-theme.sh` → ok (26 shared functions, 2
  entries); `./cli.sh list` and `./cli.sh update --help` show the new text.
- Portability grep (bash-4 constructs) and CRLF grep print nothing.
- `ensure_on_path` in a scratch `HOME`: first call writes one marked block to
  `.bashrc`, second call does not duplicate it (`grep -c` = 1); a dir already on
  `PATH` prints "already on PATH" and writes nothing.
- `update --force` on a scratch `--depth 1` tag clone (with `cli.sh`+`lib` copied
  in so ROOT is the clone) that had a dirty tracked file, a local diverged
  commit and a git-ignored `settings.conf`: normal `update` refused
  (`diverge … not fast-forwarding` + the `--force` hint); `update --force`
  reset to `v1.1.0`, `f.txt` returned to the committed value (dirty discarded),
  and `settings.conf` survived with its content intact.
- `update --check --force` → rc 2 with the cannot-combine message.

**Known limitations**

- The profile edit targets the file matching `$SHELL`; a bash login shell that
  reads only `~/.profile` (no `~/.bashrc`/`~/.bash_profile`) is not covered and
  falls back to the printed hint. fish gets a hint, not an automatic edit.
- `uninstall` does not remove the PATH block (a `--bin` dir may hold other
  shims); the leftover export is harmless.
- Stock macOS bash 3.2 and a live `curl | bash` run remain unverified here; the
  new code uses only POSIX-ish builtins and `printf`, no bash-4 syntax.

## Task 19 — `cli.sh install` requires a released `vX.Y.Z` tag (done)

**Request** No tag is released yet, but `./cli.sh install` still succeeds. If no
release tag exists, nothing may be installed — fail with a "no release found"
error. Applies to **every** install path.

**Root cause** `bootstrap.sh` already aborts without a `vX.Y.Z` tag
(`latest_tag_remote`), but `cmd_install` in `cli.sh` only writes the launcher
shim and never checks for a release. Installing directly from a clone (or any
folder with no tag) therefore bypassed the release requirement.

**Scope / decisions**

1. New helper `require_release` in `cli.sh`: resolves the checkout's release tag
   and returns non-zero when there is none. A git checkout must carry a `vX.Y.Z`
   tag (`latest_tag`); a non-git copy must carry a `.toolbox-release` marker
   (written by `bootstrap.sh`'s no-git tarball path, which fetched a tag).
2. `cmd_install` calls it first (after `--help`); on failure it prints a
   "no release found" error + hint and returns 1. No shim is written.
3. `bootstrap.sh` no-git path writes `$DIR/.toolbox-release` with the resolved
   tag so the copied folder can prove it came from a release. The git clone path
   already has the real tag, so it needs no marker.
4. `uninstall`, `update`, the TUIs and all non-install commands are untouched.

**Steps**

1. `cli.sh`: add `require_release`, call it at the top of `cmd_install`.
2. `bootstrap.sh`: write the marker in the no-git branch.
3. Docs: AGENTS §4 install row, README install/troubleshooting, CHANGELOG.
4. Verify: git clone with no tag → install fails (1); with a `vX.Y.Z` tag →
   succeeds; no-git folder with/without marker; bootstrap no-git writes marker;
   `bash -n`, `check-theme.sh`, list commands, portability greps.

**Result** `cli.sh` gained `require_release`: a git checkout must carry a local
`vX.Y.Z` tag (`latest_tag`); any other copy must carry a `.toolbox-release`
marker whose first line is a `vX.Y.Z` tag. `cmd_install` calls it right after
`--help` and, on failure, prints `no release found …` plus a tagging hint and
returns 1 without writing a shim. `bootstrap.sh`'s no-git tarball branch now
writes `$DIR/.toolbox-release` with the resolved tag so that copy can prove it
came from a release; the git clone path already has the real tag. `.gitignore`
ignores the marker. AGENTS §4 (install row + Install/update paragraph), README
(install section) and CHANGELOG document the rule.

**Verification**

- `bash -n` clean for `cli.sh`, `bootstrap.sh`, `lib/tui.sh`,
  `tools/agents/run.sh`; `./check-theme.sh` → ok (26 shared functions, 2
  entries); `./cli.sh list`, `./cli.sh agents --list` unchanged.
- Install gate, five cases: this repo (only the non-strict `v1.1` tag) → fails
  rc 1; scratch git repo with no tag → fails rc 1; scratch git repo tagged
  `v1.2.0` → installs rc 0; no-git copy with no marker → fails rc 1; no-git copy
  with `.toolbox-release` = `v1.2.0` → installs rc 0.
- Portability grep (bash-4 constructs) prints nothing; no CRLF in `cli.sh`,
  `bootstrap.sh`, `.gitattributes`.

**Known limitations**

- `latest_tag` reads local tags; a checkout must have fetched the tag (the
  bootstrap tag clone does). A copied folder with a hand-written marker is
  trusted — the marker is not a cryptographic proof.
- Stock macOS bash 3.2 and a live `curl | bash` run remain unverified here.

## Task 18 — Tag-push release workflow + strict `vX.Y.Z` tags (done)

**Request** Every pushed tag must run a GitHub Action that verifies the tag
name and creates a GitHub release. Only `vX.Y.Z` is a valid version tag.
Install/update must accept the same format, and the embedded version becomes
`1.1.0`.

**Decisions**

1. The workflow triggers on **all** tags (`'**'`), so an invalid tag fails the
   validation job loudly instead of being silently ignored.
2. Validation is strict semver-style: `v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$`
   — three numeric components, no leading zeros, no prerelease/build suffix.
3. The release job uses the runner's preinstalled `gh` CLI with the built-in
   `GITHUB_TOKEN` (`contents: write`) and `--generate-notes`; no third-party
   release action. It is idempotent (an existing release is left alone) and
   runs the fast checks first (`bash -n`, `check-theme.sh`, list commands) using
   `bash <script>` because the checkout may not carry executable bits.
4. Automatic selection in `bootstrap.sh`/`update` uses the same strict regex;
   an explicit `--ref`/`update REF` remains an escape hatch for branches or
   arbitrary tags.
5. `VERSION` becomes `1.1.0`; the existing `v1.1` tag no longer matches, so a
   new `vX.Y.Z` tag must be pushed before install/update can resolve a release.

**Steps**

1. `.github/workflows/release.yml`: `validate` job (tag regex) → `release` job
   (checkout, sanity checks, `gh release create --verify-tag --generate-notes`).
2. Tighten the tag regex/comments in `bootstrap.sh` and `cli.sh`; bump
   `VERSION` and the script header to `1.1.0`.
3. Update README/AGENTS/CHANGELOG/PLAN examples and the release rules.
4. Verify: YAML parse (`js-yaml` via `npx`, check only), tag regex against
   valid/invalid names, `bash -n`, `check-theme.sh`, list commands, scratch
   remotes with `vX.Y.Z` tags, and the no-tag abort path.

**Result** `.github/workflows/release.yml` runs on every tag push. Its
`validate` job accepts only `vX.Y.Z` (strict numeric components, no leading
zeros, no suffix); invalid tags fail there and never reach the `release` job.
A valid tag checks out the repo, runs the fast checks, then creates a GitHub
release with generated notes through the preinstalled `gh` CLI and
`GITHUB_TOKEN` (`contents: write`); an existing release is skipped. The tag
regex in `bootstrap.sh` and `cli.sh` was tightened to the same format, the
embedded `VERSION` is now `1.1.0` (header and README examples updated), and
README/AGENTS/CONTRIBUTING/CHANGELOG describe the release rule.

**Verification**

- Workflow YAML parsed with `js-yaml` (fetched via `npx` for the check only,
  not a project dependency); all three `run:` blocks pass `bash -n`.
- Tag matrix: `v1.1.0`, `v1.0.0`, `v10.20.30`, `v0.0.0` accepted; `v1.1`,
  `v1.1.0-rc1`, `v01.2.3`, `1.2.3`, `v1.2.3.4`, `v1.2.x` rejected. The
  validation step wrote `tag=v1.2.0` to `GITHUB_OUTPUT` and failed `v1.2`.
- `bash -n` clean for `cli.sh`, `bootstrap.sh`, `lib/tui.sh`,
  `tools/agents/run.sh`, `check-theme.sh`; `bash check-theme.sh` → ok;
  `bash cli.sh version` → `v1.1.0 (v1.1-3-g…)`; `list`, `agents --list`,
  `update --help` unchanged except the new `REF`/`vX.Y.Z` wording.
- Portability grep prints nothing; no CRLF in scripts or the workflow.
- Scratch remote with `v1.0.0 v1.9.0 v1.10.0 v2.0.0` plus an invalid `v1.1`:
  bootstrap auto-installed `v2.0.0`; a remote with only `v1.1` aborted (1);
  `update` from a `v1.0.0` clone reported `v2.0.0` available and
  fast-forwarded to it. The strict selector ignores the two-part tag.
- No live GitHub Actions run (tags are not pushed here); GitHub validates the
  workflow on first tag push.

**Known limitations**

- The workflow verifies the tag **name**, not that it matches `VERSION` in
  `cli.sh`; bump both before tagging.
- A failed validation leaves the pushed tag on the remote; delete it yourself
  if it was a mistake.
- The old `v1.1` tag is no longer a release under the strict rule; a new
  `vX.Y.Z` tag (the embedded version is `1.1.0`) must be pushed.
- Executable bits are still recorded as `100644` in this Windows checkout, so
  the workflow calls `bash <script>` rather than `./<script>`; the index mode
  is left for the user to fix.

## Task 17 — Install/update the latest version tag, never a branch (done)

**Request** `bootstrap.sh` installed `main`, which can be ahead of the last
release. Installing must use the newest version tag; if the repository has no
version tag, abort. `toolbox update` follows the same rule (a tag clone is a
detached HEAD, so the old branch-based update would fail after a tag install).

**Decisions**

1. Version tags are `v?N(.N)*` (e.g. `v1.1`, `1.2.3`); prerelease/suffixed
   tags are ignored. The newest is picked by numeric component comparison —
   not `sort -V` (GNU-only) and not `git ls-remote --sort` (git 2.18+ only).
   **Superseded by Task 18:** the accepted format is now strictly `vN.N.N`.
2. `--ref` / `TOOLBOX_REF` still accept an explicit branch or tag and bypass
   the lookup. No `--ref` means latest version tag; none found means exit 1
   with a clear message.
3. Without git, bootstrap resolves tags from the GitHub tags API (curl is
   already required on that path). A non-GitHub `TOOLBOX_REPO` without git
   cannot list tags, so it aborts and asks for `--ref`.
4. `cli.sh update` fetches tags first, then fast-forwards to the newest
   version tag unless a REF is given (`update main` still works).
5. The small version selector is repeated in `bootstrap.sh` because the
   bootstrap is downloaded and run standalone before any repo file exists
   (invariant 3 exception recorded here before writing it); `cli.sh` keeps
   its own copy next to `cmd_update`.

**Steps**

1. `bootstrap.sh`: `REF` defaults to empty; resolve the latest tag (git
   `ls-remote` or GitHub API); abort when none; update header/usage text.
2. `cli.sh update`: default to the newest fetched tag; abort when none;
   update the help text.
3. `README.md`, `AGENTS.md`, `CHANGELOG.md`: install/update now target
   releases.
4. Verify: tag selection (`v1.9` vs `v1.10`, no tags), bootstrap git and
   no-git paths against a local bare remote, update from an older tag clone,
   no-tag abort, explicit `--ref`/TAG still work, `bash -n`, `check-theme.sh`,
   portability greps.

**Result** `bootstrap.sh` now defaults to the newest version tag: with git it
reads `git ls-remote --tags --refs`, without git it reads the GitHub tags API,
and both feed the same numeric comparator (`v1.10` beats `v1.9`). No version
tag prints a clear abort (exit 1); `--ref`/`TOOLBOX_REF` bypasses the lookup.
The clone is still `--depth 1 --branch <tag>`, and its fetch refspec is reset
to branches so a later `update main` also works; the no-git archive loop now
tries tags first (no spurious 404 for the default path). `cli.sh update`
fetches tags, picks the newest version tag unless a REF is given, aborts when
there is none, and falls back to `origin/<ref>` for branches in a detached
clone. README, AGENTS.md and CHANGELOG describe the new defaults.

**Verification**

- `bash -n` clean for `cli.sh`, `bootstrap.sh`, `lib/tui.sh`,
  `tools/agents/run.sh`, `check-theme.sh`; `./check-theme.sh` → ok (26 shared
  functions, 2 entries); `./cli.sh list`, `agents --list`, `agents --help`,
  unknown tool → 2, `update --help` show the new `REF` text.
- Portability grep (AGENTS.md §6, including `bootstrap.sh`/`lib/tui.sh`) prints
  nothing; no CRLF in any script.
- Scratch remote `/tmp/reltest`: tags `v1.0 v1.9 v1.10 v2.0`, `main` one
  commit past `v2.0`. Auto bootstrap → `latest version tag: v2.0`, installed
  `version` = `v2.0`; `--ref main` → `9.9-dev`; re-run says
  `New versions: … update`; explicit re-run says `Switch it to v1.0`.
- `update` from a `v1.0` shallow clone: `--check` listed `v1.0 -> v2.0`
  (3 commits) and exited 1; `update` fast-forwarded to `v2.0`; a second
  `update` said `up to date` (0); `update main` fast-forwarded to the branch
  tip through the `origin/main` fallback.
- No-tag bare remote: bootstrap aborted (1) with the tagging hint; `update`
  fetched and aborted (1) with `no version tag found on origin`.
- `/tmp/vsort`: only `v1.9`/`v1.10` → `v1.10`; only non-version tags
  (`rel-1`, `latest`) → abort.
- No-git path with a restricted `PATH` (git absent, curl/tar present): resolved
  `v1.1` from the real GitHub tags API and installed the tag archive; a
  non-GitHub `TOOLBOX_REPO` without git aborted as documented.
- A checkout ahead of the newest tag (`v2.0-1-g…`) reports `up to date` plus
  `1 local commit(s) not on v2.0` (0), never moving backwards.
- Rendering is untouched, so no frame sweep was required.

**Known limitations**

- The no-git lookup reads the first 100 tags from the GitHub API; a repository
  with more tags could miss the newest one.
- `latest_tag` uses local tags after `fetch --tags`; a locally created,
  unpushed tag could be selected.
- A branch checkout ahead of the newest tag is reported as up to date (with
  the extra commits noted); `update` never rewinds history to a release.
- Stock macOS bash 3.2 and a live `curl | bash` pipeline remain unverified
  here (the no-git path was exercised with a restricted `PATH`, not a pipe).

## Task 13 — README as a user guide + open-source essentials (done)

**Request** Keep the README to real use-case information (install, update, use)
and add the files an open-source project is expected to ship.

**Research** opensource.guide *Starting an Open Source Project* lists exactly
four must-haves — license, README, contributing guidelines, code of conduct —
and notes the license is what makes a repository open source at all
(unlicensed code is "all rights reserved"). OSS best-practice guides add a
changelog/release notes once versions exist, and say the README must answer
what it does, who it is for, requirements, install, and usage.

**Decision** README becomes the user-facing front door; development rules move
to `CONTRIBUTING.md`, which points at `AGENTS.md` / `DESIGN.md` instead of
restating them (restating would drift). Add `LICENSE` (MIT) because an
unlicensed repo is not open source, and `CHANGELOG.md` because `update` makes
version history user-visible. A code of conduct is boilerplate the maintainer
must own; it is not added silently — noted as a next step instead.

**Steps**
1. `LICENSE` (MIT, copyright the repo author), `CONTRIBUTING.md`,
   `CHANGELOG.md` (Keep a Changelog, matching the `v1.1` tag).
2. Rewrite `README.md`: what it is, quick start, requirements, usage, update,
   uninstall, configuration, agents tool, troubleshooting, contributing,
   license, layout.
3. `AGENTS.md` §3 map gains the three files; no invariant changes.
4. Verify: every relative link resolves, commands quoted in the README are the
   real ones, license/year/author correct, `check-theme.sh` and `bash -n`
   unaffected.

**Result** `README.md` is now organised by use case — what it is, quick start,
requirements, use (commands, exit codes, key map, mouse, small terminals),
update, uninstall, configuration, the agents tool, troubleshooting, then
contributing/license/layout. Development material (add a tool, conventions,
reserved names, verification) lives in `CONTRIBUTING.md`, which points at
`AGENTS.md` and `DESIGN.md` as the authority rather than copying their rules.
New files: `LICENSE` (MIT, © 2026 Sharafas OM), `CHANGELOG.md` (Keep a
Changelog, `v1.1` entry matching the tag, bootstrap under Unreleased),
`CONTRIBUTING.md`. `AGENTS.md` companion list and §3 map name all three.

**Verification**
- Every relative Markdown link in README/CONTRIBUTING/CHANGELOG resolves
  (checked mechanically); external links are HTTPS only.
- Commands quoted in the README exist with the flags shown: `install`
  takes `--name`/`--bin` (no `--dir` — corrected after a first draft wrongly
  claimed one), the agents TUI really binds `i`/`u`/`c`/`r`/`o`, `update`
  takes `[TAG]`/`--check`, `uninstall` takes `--name`/`--bin`.
- Claim audit against the code: compact below 64×16, notice below 40×8,
  unknown tool exits 2, `--check` exits 1 when behind, sizes come from the
  package dir plus cache dirs, `settings.conf` is git-ignored.
- `bash -n cli.sh`/`bootstrap.sh`, `./check-theme.sh` ok, `./cli.sh version`,
  `./cli.sh list` unchanged.

**Known limitations**
- A code of conduct is still missing: it is boilerplate only the maintainer
  should adopt, so it was not added silently. Recommended next.
- Markdown rendering itself was not viewed (no browser check requested);
  tables and fenced blocks are conventional syntax.

## Task 12 — Paste-and-run bootstrap (done)

**Request** Install without cloning by hand: paste one command, get a working
`toolbox` command.

**Scope** A `bootstrap.sh` at the repo root, published as
`curl -fsSL https://raw.githubusercontent.com/i-oms/cli/main/bootstrap.sh | bash`.
It fetches the toolbox and then calls `cli.sh install`.

| Option | Effect |
| --- | --- |
| `--dir DIR` | where the checkout lives (default `~/.local/share/cli-toolbox`) |
| `--name NAME` / `--bin DIR` | forwarded to `cli.sh install` |
| `--ref REF` | branch or tag to install (default `main`) |
| `--no-install` | fetch only, add no command |

**Decisions**
1. **git first, tarball second.** `git clone --depth 1` keeps `update`
   working (verified: a shallow clone reports `up to date`). The
   `codeload.github.com` tarball is the fallback when git is absent; it has no
   `.git`, so the script says so and `update` will refuse by design.
2. **Re-running is idempotent.** An existing `$DIR/cli.sh` is not re-cloned;
   the script re-links the command and points at `cli.sh update`.
3. **Plain bash, no build.** Same floor as everything else: `mktemp`, `curl`,
   `tar`, `git`; no `wget`, no unzip, no array expansion that breaks on 3.2.
4. **No `sed -n` usage text.** When piped into `bash`, `$0` is `bash` and the
   file is not on disk, so `usage` is a heredoc.
5. **Tag the release separately.** `v1.1` is tagged on the commit that already
   contains install/update (this file's Task 11), so `--ref v1.1` works
   immediately; bootstrap ships in the commit after it.

**Steps**
1. `bootstrap.sh`.
2. README: one-line install section (both forms, review-before-run note).
3. Verify the real network path, idempotent re-run, no-git fallback, bad ref,
   `--no-install`, then `bash -n`.
4. Tag `v1.1` locally (pushing stays with the user).

**Result** `bootstrap.sh` (139 lines) installs with one paste. git path:
`git clone --depth 1 --branch REF`, so `toolbox update` keeps working; no-git
path: `codeload` archive for `refs/heads/REF` then `refs/tags/REF`, unpacked
into a temp dir and copied (archive top folder detected by looking for
`cli.sh`). Re-running on an existing folder only re-links the command. Local
tag `v1.1` was created on `65fe4ca`; it is **not pushed** — until it is,
`--ref v1.1` fails against GitHub because the remote has no such ref.

**Verification**
- `bash -n bootstrap.sh` clean; `--help` prints the heredoc (works when piped).
- Real network, git path: `--dir /tmp/bs/tb --bin /tmp/bs/bin` → clone +
  shim; `toolbox version`/`list` from `/tmp` show `v1.1 (65fe4ca)`.
- Idempotent re-run: "already present", re-links, suggests `update`.
- `--no-install` fetches without writing a command; `--ref nope` exits 1 with
  git's message and leaves no directory; a directory that is not a toolbox is
  refused (exit 1); `--wat` exits 2.
- No-git path: a PATH without git but with a stub `curl` serving a prepared
  `cli-main.tar.gz` → archive unpacked, top folder found, shim written,
  `toolbox version` works, and `update --check` correctly refuses (rc 1) for
  the archive copy.
- `--ref v1.1` against a local bare remote that has the tag: installs at the
  tag, `version` prints `v1.1 (v1.1)`.
- `./check-theme.sh` still ok (bootstrap is not a TUI entry, so the guard
  ignores it); `cli.sh list` unchanged.

**Known limitations**
- `curl` exists only next to git on this host, so the no-git branch was proven
  with a stub `curl`, not a real download.
- The GitHub tag path (`refs/tags/v1.1`) is untested until the tag is pushed;
  the same code ran against a local bare remote.
- `curl | bash` itself is untested as a pipeline (no TTY here); the script was
  always run from a file, which is the same code path.

## Task 11 — Install as a command + update from git (done)

**Request** A single command that installs the toolbox so it can be called from
any directory, and an argument-driven update path that pulls new releases from
the git remote.

**Scope** Four new dispatcher subcommands, all non-interactive and plain-text:

| Command | Behavior |
| --- | --- |
| `install [--name N] [--bin DIR]` | writes a launcher shim into a directory on `PATH` |
| `uninstall [--name N] [--bin DIR]` | removes that shim, refuses anyone else's file |
| `update [TAG] [--check]` | fetch, compare, ff-only merge; `--check` reports only |
| `version` / `--version` | script `VERSION` plus the git tag/describe if any |

**Decisions**

1. **Shim, not symlink.** `ln -s` needs privileges on Windows and breaks on
   cross-drive targets; a 4-line `exec` shim works everywhere and survives
   `git pull` (the repo path does not change). A shim is also recognisable, so
   `uninstall` can refuse to delete a file it did not write (marker line).
2. **Symlinks still work.** `ROOT` is currently `dirname $BASH_SOURCE`, so a
   symlink pointing at `cli.sh` resolves to the *link's* directory and prints
   "No tools yet". A `self_dir` walker (no `readlink -f`; macOS lacks it) makes
   a manually created symlink behave too.
3. **Update tracks the upstream branch**, falling back to a tag when one is
   given (`update v1.1.0`). The repo has no tags yet, so the branch is the
   real path today; tags start working the moment the first release is cut.
4. **Refuse a dirty tree.** `--untracked-files=no` so ignored files
   (`settings.conf`) never block, but a half-finished edit does — a merge over
   local edits is how users lose work.
5. **git stays optional at runtime.** `list`, `help`, `<tool>` and both TUIs
   keep working from a plain copied folder; only `update` needs `.git` and
   says so plainly.

**Steps**
1. `self_dir` + `ROOT` resolution in `cli.sh`; same in `tools/agents/run.sh`
   so a symlinked tool entry keeps finding `lib/tui.sh`.
2. `cmd_install`, `cmd_uninstall`, `cmd_update`, `cmd_version`.
3. Wire the commands into the entry `case`; extend `usage()`.
4. Reserve the new names (`install`, `uninstall`, `update`, `version`).
5. Docs: `AGENTS.md` §4 command table + §5 reserved names, `README.md`
   install/update section, this file.
6. Verify: plain commands unchanged, shim works from another directory with a
   space in the repo path, symlink resolves, `update --check` and a real
   ff-update against a scratch bare remote in `/tmp`, dirty-tree refusal,
   `uninstall` refusing a foreign file, `bash -n` + `check-theme.sh` + frame
   sweep.

**Result** `cli.sh` v1.1 has `install`, `uninstall`, `update [TAG] [--check]`
and `version`. `self_dir` resolves `ROOT` through a symlink chain before the
library is sourced; `run.sh` keeps `dirname` because the dispatcher always
`exec`s it by real path. `install` writes the marked shim with `printf '%q'`,
so a repo path with spaces stays valid. `AGENTS.md` §4/§5/§6/§7 and
`README.md` document the commands, the reserved names and the optional git
dependency.

**Verification**
- Shim written to a scratch dir on `PATH`, then `toolbox version` and
  `toolbox list` run from `/tmp`: correct, with the repo path containing a
  space (`/c/Users/Sharafas OM/…`).
- `install` refuses an existing foreign file (rc 1); `uninstall` refuses it
  (rc 1), removes our shim (rc 0), and is idempotent when absent (rc 0).
- Default directory with no PATH candidate: created `$HOME/.local/bin`, printed
  the `export PATH=…` hint.
- Symlink walker: native symlinks are **not permitted on this host** (MSYS `ln
  -s` copies instead, `MSYS=winsymlinks:nativestrict` → "Operation not
  permitted"), so a two-hop chain was simulated by substituting the link
  primitive with a table; it resolved to the real directory. Unverified for a
  real symlink — see limitations.
- Update, against a throwaway bare remote in `/tmp` (user repo untouched):
  `--check` behind 1 → listed commit, rc 1; `update` fast-forwarded, rc 0;
  second `update` → `up to date`, rc 0; dirty tracked file → refused rc 1 with
  `M NEWS.txt`; **untracked and ignored** files did not block (rc 0);
  `update v0.9.0` followed a tag; unknown tag → rc 1; one local commit plus a
  remote commit → `diverge`, rc 1, and the local commit was preserved.
- A copy without `.git` → clear message, rc 1; `update --bogus` → rc 2.
- Unchanged paths: `bash -n` clean, `./check-theme.sh` ok (26 functions, 2
  entry scripts), portability grep prints nothing, `agents --list`/`--help`
  and unknown-tool rc 2 unchanged.
- Frames re-checked after the version bump and the new commands: 40×8, 64×16,
  80×24, 120×40, 200×50, 50×10, 30×7 plus help/settings/search/toast/compact —
  all rows within `COLS`, all addresses within `ROWS`.

**Known limitations**
- No real symlink and no real TTY here: symlink support is logic-verified only,
  and the interactive flow after an update (`Restart the toolbox`) is untested.
- `update` tracks: a branch, so "releases" only matter once tags exist; there
  are none yet (the first `git tag v1.x` makes `update TAG` meaningful).
- Network failure paths were exercised only as "no remote reachable" — the
  fetch error branch prints the git output verbatim.
- Stock macOS bash 3.2 still unverified (new code avoids 4.x-only constructs:
  no `readlink -f`, `%q` and `${@:2}`-free positional handling).

## Task 4 — Toolbox TUI

**Scope** `./cli.sh` with no arguments on a TTY opens the themed picker:
header, single `TOOLS n` tab, tool list with details pane, footer, search,
help and settings overlays, mouse select/run, wheel scrolling, compact mode
below 64×16, notice below 40×8. Non-TTY, `list`, `help` and `<tool>` behavior
must not change.

**Constraints** Follow DESIGN.md tokens exactly: palette per color depth,
accent variants, glyphs, 2-cell margins, footer structure, overlays, settings
contract (`accent`, `colors`, `layout`), alternate screen + restore. No new
dependencies; render path fork-free.

**Settings** `settings.conf` at the repo root (next to the entry script), same
key schema as the agents tool.

## Task 5 — macOS / Linux portability (done)

**Symptom** `./cli.sh` failed on macOS. Found defects:

| Defect | Effect on macOS | Fix |
| --- | --- | --- |
| `${QUERY,,}` / `${hay,,}` in both `build_list`s | runtime `bad substitution`; toolbox and agents TUI abort on the first search and on startup | `shopt -s nocasematch` around the match, restored immediately |
| `read -rsn1 -t 0.04` in both `read_ev`s | `invalid timeout specification` on bash 3.2, so every Esc quit the UI | `READ_TMO` = `0.04` on bash 4+, `1` on bash 3.2 |
| all tracked files mode `100644` | `./cli.sh` → permission denied on a fresh mac/Linux clone | scripts `chmod +x`; docs point at `bash cli.sh` as fallback |
| no `.gitattributes`, `core.autocrlf=true` on Windows | CRLF checkout → `bad interpreter` and shifted `--help` lines | new `.gitattributes` with `eol=lf` |

**Constraints** Stay dependency-free; the fork-free render path is untouched
(the fixes are in `build_list` and `read_ev`, neither of which draws).

**Verification** syntax checks, portability grep audit (no bash-4 construct,
no CRLF), `./cli.sh list|agents --list|--help|does-not-exist`, and a frame
sweep at 40/64/80/120 × 8/16/24/40 to prove rendering is unchanged.

**Known limitation** Stock macOS bash 3.2 is not available here; its two code
paths (`READ_TMO=1`, nocasematch search) were reviewed by reading only.

## Task 6 — Shared TUI runtime (done)

**Problem** `cli.sh` and `tools/agents/run.sh` each carried a private copy of
the design system: 22 functions (palette, accent overrides, text helpers,
settings contract, key decoder, frame and terminal lifecycle) were identical or
differed only in comments — about 265 duplicated lines. The copies had already
drifted: the agents "Terminal too small" notice was never clipped (63 cells in
a 40-column terminal), `cli.sh` scrolled one row per wheel notch where
`DESIGN.md` §6 says three, and `search_bar` had a clip guard in one copy only.

**Decision** One library at the repo root, sourced by every entry script, plus
a guard that catches a reappearing copy. Rejected: vendoring generated copies
(adds a build step the repo promises not to have) and keeping the duplication
with only an audit (leaves the fix double-applied forever).

| Piece | Role |
| --- | --- |
| `lib/tui.sh` | 26 shared functions: palette/accent/gradient, `make_blanks`, `spaces_to`, `rule_to`, `fit_to`, `clip_to`, `strip_to`, `spread_to`, settings load/save/cycle/apply, `refresh_size`, `get_size`, `toast`, `move_sel`, `det_field`, `search_bar`, `small_notice`, `draw_box`, `draw_frame`, `init_term`, `restore_term`, `read_ev` |
| `cli.sh`, `tools/agents/run.sh` | resolve `lib/tui.sh` from their own location, source it, keep only app logic |
| `check-theme.sh` | fails if an entry script does not source the library or redefines one of its functions |

**Constraints** Definitions only in the library (no traps, drawing, input or
file writes at source time); bash 3.2 floor unchanged; the render path stays
fork-free (sourcing happens once at startup, never inside `render`);
`run.sh` header lines 5–20 stay put because `--help` reads them; `settings.conf`
still resolves next to each entry script.

**Size** `cli.sh` 973 → 625 lines, `tools/agents/run.sh` 1134 → 785,
`lib/tui.sh` 451, `check-theme.sh` 64.

**Trade-off accepted** A tool folder is no longer fully standalone: its TUI
needs `lib/tui.sh` two levels up. `--list`, `--help` and non-TTY output still
work from a copied-out folder, and the TUI prints an explicit error if the
library is unreachable. `AGENTS.md` invariants 5 and 6 were amended to state
this instead of pretending otherwise, and reuse became a strict invariant
(now 3 — see Task 8).

**Verification** see the log below.

## Task 10 — Enter is ignored when the terminal sends LF (done)

**Symptom** Pressing Enter in the toolbox TUI does not run the selected tool;
nothing happens at all. The `o` key still works, so the launch code is fine and
the event never arrives.

**Root cause** `read_ev` in `lib/tui.sh` decodes Enter with
`$'\r' | $'\n'`, but `read -rsn1` consumes the newline as its *delimiter*: for a
CR byte it returns `\r`, while for an LF byte it returns an **empty string with
status 0**. That empty string falls through to `*) EV="KEY:${c}"`, producing
`KEY:` with no key name, which `handle_ev` matches against nothing and drops.
Both TUIs share the decoder, so both are affected. Confirmed:
`printf '\r' | read_ev` → `ENTER`, `printf '\n' | read_ev` → `KEY:`.

**Plan**
1. Treat an empty successful read as `ENTER` in `read_ev` (LF Enter), keeping
   the CR path unchanged.
2. Verify both byte forms decode to `ENTER`, that `o`/`q`/ESC/search/arrows are
   unaffected, and that `ENTER` really reaches `launch_selected`/
   `activate_selected` end to end with a stub tool.

**Fix** One line in `read_ev`: the Enter arm is now
`$'\r' | $'\n' | ''` (with a comment explaining why the empty case exists). No
tool code changed — invariant 3 paying off, since both TUIs share the decoder.

**Verification**
- Byte matrix through `read_ev` with a real pipe: `\r`→`ENTER`, `\n`→`ENTER`,
  `o`→`KEY:o`, `j`→`KEY:j`, `q`→`KEY:q`, Tab→`TAB`, `\x7f`→`BACKSPACE`,
  `\e[A`→`UP`, `\e`→`ESC`, `\x03`→`CTRLC`, `/`→`KEY:/`.
- End to end, toolbox: `handle_ev ENTER` on a stub tool printed its output,
  `demo returned`, the Enter prompt, and returned with toast `demo closed`.
- End to end, agents: `ENTER` and `KEY:o` both reach `activate_selected`.
- `bash -n` on `cli.sh`/`lib/tui.sh`/`tools/agents/run.sh`, `./check-theme.sh`
  ok, `./cli.sh list`, `agents --list` (22 lines), unknown tool → 2.
- Limitation: a pasted CRLF sends CR then LF, so it becomes two `ENTER`s; the
  second only dismisses the return prompt, but it is untested on a live TTY.
  The real fix still needs one live run on Windows Terminal / Git Bash.

## Task 9 — Plan first is the primary working rule (done)

**Request** The user made plan hygiene the project's primary working rule:
update the plan **first**, do the task, then mark the plan **completed** — for
every task, including small ones.

**Plan of record**
1. Promote the plan rule to `AGENTS.md` invariant 1 (primary), folding the
existing plan-file contract into it so there is exactly one authoritative plan
rule; delete the old invariant 3. Renumber cross-platform 1→2 and reuse 2→3;
items 4–12 keep their numbers.
2. Fix every cross-reference (`README.md` rule pointers, `PLAN.md` reuse
mention, `AGENTS.md` §9).
3. Record the ordering inside this file's own Status table so the next agent
sees the flow.
4. Mark this row done and log verification.

**Result** `AGENTS.md` invariant 1 is now the plan-first rule (plan → work →
mark complete, no size threshold), with the old plan-file contract folded into
it so there is a single authoritative statement; the old invariant 3 was
deleted. Cross-platform moved 1→2, reuse 2→3, items 4–12 unchanged. README
pointers now say rule 2 (portability) and rule 3 (reuse); `AGENTS.md` §9 says
invariant 3. This file gained a `Working rule` block at the top and its own
Status table records row 9.

**Verification** `grep -nE '^[0-9]+\. \*\*' AGENTS.md` lists 1–12 with no gaps
or duplicates; `grep -rn 'invariant [0-9]\|rule [0-9]'` shows only the updated
references; `./check-theme.sh` and `bash -n` on every script still pass; no
script behavior changed, so no frame re-render was required.

## Task 7 — Launch returns to the toolbox (done)

**Problem** `launch_selected` restored the terminal and `exec`ed the tool, so
the toolbox vanished for good: the tool's output landed on top of whatever the
shell left behind, and quitting a tool dropped the user at the prompt. That
contradicts `DESIGN.md` §6, which already required "restore, run, wait for
Enter, re-enter the TUI and refresh".

**Change** The TUI path now runs the tool as a child, leaves the alternate
screen first, prints a clean `name returned` / `name exited with code N`
footer, waits for Enter, then re-inits the terminal, re-measures, rebuilds the
list and shows the result as a toast. `./cli.sh <tool>` keeps `exec` and the
status passthrough, so scripting behavior is untouched.

**Verification** in-process harness with a stub tool that exits 3: the tool
ran (`HELLO FROM TOOL`), its exit code surfaced, `RETURNED-FROM-LAUNCH` printed
(proving no `exec`), `TOAST` = `hello failed (code 3)` and the re-rendered
frame at 100×30 stayed in bounds. `( run_tool hello )` still exits 3 and an
unknown tool still exits 2. Live feel (alt-screen flicker between tool and
toolbox) still needs a real terminal.

## Task 8 — Reuse is a strict rule (done)

`AGENTS.md` gained the reuse invariant: every TUI sources `lib/tui.sh`, shared behavior
is added there first, a shared defect is fixed once, `./check-theme.sh` must
pass, and any exception is recorded in the plan before the duplicate is
written. Invariants 2–11 were renumbered to 3–12 and the cross-references
updated (README pointers now rule 2 and rule 3, invariant 5/6 references kept).

## Verification

- `bash -n cli.sh` (and `tools/agents/run.sh` unchanged).
- `./cli.sh list`, `./cli.sh help`, `./cli.sh agents --list`,
  unknown-tool exit code 2.
- Frame replay: source `cli.sh` (main guarded), set `COLS`/`ROWS`, call
  `render`, assert row lengths ≤ `COLS`, cursor rows ≤ `ROWS`, exact row count,
  stable divider column; sweep 40/64/80/100/120/200 × 8/16/24/40.
- Event drive: `UP`, `DOWN`, `END`, `KEY:/`, typing, `KEY:s`, `KEY:q`,
  `MOUSE:0;...`; re-render and re-check.
- Force each color mode; 16-color must emit no truecolor/256 SGR.

**Known limitation** No TTY here: live mouse/truecolor/alt-screen restore must
still be checked once in Windows Terminal or Git Bash.

## Verification log (toolbox TUI)

- `bash -n cli.sh` clean; `list`, `help`, `agents --list`, unknown-tool exit 2
  unchanged; non-TTY no-arg path still prints usage + table.
- Frame sweep 40/50/63/64/80/100/120/200 × 8/10/15/16/24/40 (48 frames): all
  addresses in bounds, every row drawn, one divider column in full layout, no
  line wider than the terminal.
- States: help and settings at 30–100 cols, long search queries at 40/80, long
  toast at 80, forced comfortable at 50×10 (notice now clipped), forced compact
  at 120×40.
- Color modes: 16 (verified no truecolor/256 SGR), 256, truecolor.
- 13-tool catalog: End/scroll offset, mouse row select in full (64×16, 80×24)
  and compact (40×8), wheel, search filter, overlays — bounds re-checked after
  every state.
- Settings: cycling writes `accent`/`colors`/`layout` and reloads them.
- Defects found and fixed: the "too small" notice overflowed narrow widths,
  and `clip_to msg "$msg"` was needed because the helper shadows a local named
  `s`.

## Verification log (portability)

- `bash -n cli.sh` and `bash -n tools/agents/run.sh`: clean.
- Portability grep: no `${var,,}`/`${var^^}`, `declare -A`, `mapfile`,
  `local -n`, `[[ -v` or fractional `read -t` left; no CRLF in scripts.
- `./cli.sh list`, `./cli.sh agents --list` (16 rows), `./cli.sh agents
  --help`, `./cli.sh does-not-exist` (exit 2) unchanged.
- Frame sweep after the change: full and compact layouts at 40/64/80/120 ×
  8/16/24/40, help/settings/search/toast states; all rows inside `COLS`, all
  cursor addresses inside `ROWS`, one divider column.

## Verification log (launch UX)

- Stub tool exits 3 → output shown, `exited with code 3`, Enter prompt, control
  returned to the loop (no `exec`), toast set and drawn, frame in bounds.
- `( run_tool hello )` → 3; `( run_tool nope )` → 2: the command path still
  `exec`s and still passes status through.
- `bash -n cli.sh`, `./check-theme.sh` clean, `./cli.sh list` and
  `./cli.sh agents --list` unchanged.

## Verification log (shared runtime)

- `bash -n` clean for `cli.sh`, `lib/tui.sh`, `tools/agents/run.sh`,
  `check-theme.sh`; portability grep (AGENTS.md §6) prints nothing including
  the new files; no CRLF.
- `./check-theme.sh` → `ok — 26 shared functions, 2 entry script(s)`; adding a
  `fit_to` copy to a scratch `cli.sh` makes it fail with the offending file.
- **Byte-for-byte frame comparison against the HEAD versions** through one
  harness (plain/search/help/settings/toast/compact at 40×8, 64×16, 80×24,
  120×40, 200×50, plus forced-comfortable 40×8 and forced-compact 30×7):
  `cli.sh` frames are **identical**; agents frames differ only in the seven
  "Terminal too small" states, where the old build emitted 63 cells into a
  40-column terminal and 58 into a 30-column one. Both are now clipped.
- 64 new frames replayed: every row ≤ `COLS`, every cursor row ≤ `ROWS`, exactly
  `ROWS` lines drawn, in full, compact, search, help, settings and toast states.
- Event drive on both: `/` + typing filters, `Esc` clears the query and restores
  `nocasematch`, `End`/`PgUp`/`PgDn` move, `s` cycles settings and persists to
  the overridden `settings.conf`, `?` toggles, a mouse row click selects, tabs
  cycle (agents), `q` returns 1.
- `./cli.sh list`, `./cli.sh agents --list` (identical to the previous output,
  including the rule glyph), `./cli.sh agents --help`, unknown tool → exit 2.
- A copied-out `tools/agents/` folder (no `lib/`) still prints its `--list`
  table; the TUI path reports the missing library instead of crashing.

## Task 14 — install/uninstall find the shim on `PATH` (done)

**Request** "uninstall also available through toolbox?" — yes: the shim
`exec`s `cli.sh "$@"`, so `toolbox uninstall` already reached
`cmd_uninstall`. The question exposed a real gap: with no `--bin`, the command
directory came from `pick_bindir` (only `~/.local/bin`, `~/bin`,
`/usr/local/bin`), so a shim installed into a custom `--bin` folder was not
found — `toolbox uninstall` answered "nothing to remove" while the file sat on
`PATH`.

**Decision** Resolve the directory from the marked shim already on `PATH`
(`installed_bindir`, reusing `shim_owned`) and fall back to `pick_bindir` only
when there is none. The shim itself stays a 3-line `exec` file, so shims
written earlier keep working and `shim_owned`'s 5-line scan is unchanged.

**Verification**
- `install --bin <custom>` + `PATH=<custom>:… toolbox uninstall` → removed
  (previously "Nothing to remove"); plain `~/bin` flow unchanged.
- A foreign `toolbox` earlier in `PATH` is ignored (not ours), and the `~/.local/bin`
  fallback path is used instead; the foreign file is left untouched.
- Nothing installed → "Nothing to remove", exit 0; `bash -n cli.sh` ok.
- Limitation: a shim whose directory is *not* on `PATH` and that is started by
  absolute path cannot be discovered — `uninstall --bin DIR` still removes it.

## Task 15 — `u` in the toolbox TUI + install/update/uninstall audit (done)

**Request** "proceed with Suggested followups" — the first two were (a) an
uninstall action in the interactive toolbox and (b) an audit of the whole
install/update/uninstall flow.

**Design** `DESIGN.md` §6 already reserves `u` for "uninstall (confirmed)", so
the dispatcher TUI uses the same key and the same confirmation style as the
agents tool: leave the alternate screen, show what will be removed, ask
`[y/N]`, `Press Enter` back, then toast the outcome. The shim now exports its
own path (`TOOLBOX_SHIM="$0" exec …` on line 3 — still a 3-line file, still
inside `shim_owned`'s 5-line scan), so a shim installed with a custom `--name`
is found by `toolbox install` / `toolbox uninstall` / `u` instead of only the
default `toolbox`.

**Steps**
1. Shim line 3 gains the `TOOLBOX_SHIM` assignment.
2. `installed_bindir` + `parse_install_args` + `current_shim` resolve name and
directory from that shim, keeping `--name`/`--bin` authoritative when given.
3. `remove_command` (TUI `u`), help overlay line, `handle_ev` binding.
4. Audit fixes: header still said `v1.0`; `bootstrap.sh` re-run ignored `--ref`
   silently; `update --help` did not say `--check` fetches.
5. Docs: README key table + uninstall, AGENTS §4/§5, CHANGELOG, this file.

**Verification**
- Shim line 3 is `TOOLBOX_SHIM="$0" exec …`; `cat` confirms it and `tb version`
  works through it. `tb uninstall` with no flags removed `$BIN/tb` (rc 0); the
  same shim answers `parse_install_args` with NAME=tb, and `--name other` /
  `--bin /x` still win over the shim defaults.
- `remove_command` driven with a scripted answer: `y` → cmd_uninstall removes the
  file, toast `tb command removed`, folder empty; `n` → `cancelled — nothing
  removed`, toast `uninstall cancelled`, shim still there; no shim on `PATH` →
  toast `no toolbox command on PATH to remove`.
- Frame sweep 40×8 … 200×50 (main, help with the new `u` line, search, long
  search, toast): 0 failures — every row ≤ `COLS`, every cursor address inside
  the screen. Help at 80×24 shows `u  remove the toolbox command`.
- Audit fixes verified: header now `v1.1`; `update --help` states that `--check`
  fetches and changes nothing; `bootstrap.sh` re-run prints
  `Switch it to <REF>: <dir>/cli.sh update <REF>` when `--ref` is not `main`
  (logic read + `bash -n`; the branch needs a fetch to exercise).
- `bash -n cli.sh`, `bash -n bootstrap.sh`, `./check-theme.sh` (26 shared
  functions, 2 entries), `./cli.sh version`, `./cli.sh list`, unknown tool rc 2.
- Not verified: the live keypress path for `u` (no TTY) — the action function
  was exercised directly instead.

## Task 16 — Code of conduct + issue templates (done)

**Request** the third follow-up: finish the GitHub community set.

**Decision** `CODE_OF_CONDUCT.md` is the Contributor Covenant 2.1 (the text
opensource.guide points to), with enforcement handled through GitHub's private
reporting instead of inventing an email address. Issue templates use the modern
`.github/ISSUE_TEMPLATE/*.yml` forms (structured fields, no blank prose
issues) for bugs and feature requests. `CONTRIBUTING.md` links both.

**Verification**
- `CODE_OF_CONDUCT.md` is Contributor Covenant 2.1 with GitHub private
  reporting in the Enforcement section (no placeholder e-mail).
- `bug_report.yml`, `feature_request.yml`, `config.yml` written; every quoted
  local link (`README.md`, `CONTRIBUTING.md`, security advisories) resolves.
- Every relative Markdown link in README/AGENTS/CONTRIBUTING/CHANGELOG/CoC
  resolves; `check-theme.sh` and the frame sweep are unaffected.
- Limitation: no YAML parser on this host (no python3, no yaml CLI), so the
  forms were only checked by inspection — GitHub validates them on push.

## Next step

Commit the uncommitted set — `cli.sh`, `bootstrap.sh`, `README.md`,
`AGENTS.md`, `CONTRIBUTING.md`, `DESIGN.md`, `CHANGELOG.md`, `PLAN.md`, the new
`.github/workflows/release.yml`, plus `CODE_OF_CONDUCT.md` and
`.github/ISSUE_TEMPLATE/` — and push. Then push a valid tag (`v1.1.0` matches
the embedded `VERSION`) to trigger the release workflow; the old `v1.1` tag is
no longer recognized and is not a release under the strict rule. Watch the
Action and confirm the GitHub release, then run the one-liner on a real
machine, press `u` in the live TUI, and let GitHub validate the issue forms on
first push (no YAML parser here).

Then run `./cli.sh` in Windows Terminal or Git Bash: confirm mouse select/run,
wheel, gradient, alt-screen restore, and that launching a tool then exiting it
returns cleanly to the shell. Then run `/bin/bash cli.sh` on a stock Mac to
exercise the bash 3.2 path (search, Esc, arrow keys).
