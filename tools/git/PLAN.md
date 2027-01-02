# Repositories (git) — Work Plan

For the `git` tool (`tools/git/`), drawing number `GIT-015`. Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in the root
[PLAN.md](../../PLAN.md) Task 1.

**Files:** `run.sh`, `tool.conf` (name=Repos, desc=Every git repository
under your folders: status, branches, sync), `roots.conf` (folders to scan,
git-ignored), `settings.conf`, `PLAN.md`.

---

## Status at a glance

| #   | Task                 | Status |
| --- | -------------------- | ------ |
| —   | No outstanding tasks | —      |

## Important: this repo's invariant 11

AGENTS.md invariant 11 forbids **agents** from mutating git in this
repository. This tool is for the **user** to manage _their_ repositories;
the tool may run mutating git commands only when the user presses the key
and confirms. During development and testing the agent runs those actions
only inside scratch repositories it created, never in this checkout.

## Goal

A dashboard of every repo under configured roots: dirty, ahead/behind,
stale branches, stashes, last commit, remote — with safe bulk actions
(fetch all, fast-forward pull where clean) and quick drill-down.

## Sheets

| #   | Sheet    | Rows                                                                                        | Detail                                                                                                                                                                                               |
| --- | -------- | ------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 01  | REPOS    | repos found under `roots.conf` (find `.git` up to depth N, skipping `node_modules`, vendor) | branch, upstream, ahead/behind (from the last fetch; `F` fetches), changed/untracked/conflicted counts, stashes, last commit (age, author, subject), remote URL (credentials masked), size of `.git` |
| 02  | CHANGES  | files changed in the selected repo (`git status --porcelain=v1 -b`)                         | diff stat; `v` shows the diff in a pager                                                                                                                                                             |
| 03  | BRANCHES | local branches of the selected repo                                                         | merged into default?, last commit age, upstream gone?, ahead/behind                                                                                                                                  |
| 04  | STASHES  | stash list                                                                                  | files, age                                                                                                                                                                                           |

| 05 | TAGS | tags of the selected repo (`for-each-ref refs/tags`, newest first) | type (annotated/lightweight/at HEAD), creator+age, message subject, peeled target |
| 06 | HISTORY | last 1000 commits (`log --all`, lazy job) | oid, author, age, parents, decorations; `v` shows the commit |
| 07 | REMOTES | every remote of the selected repo (config parse, masked) | masked fetch/push URLs, fetch refspec, tracking-branch count |
| 08 | REPORT | what makes the selected repo big, and what its history holds | size, value, note, suggested action |

## Keys

`F` fetch (selected; with marks: all marked; `--prune`), `P` pull
fast-forward only (`pull --ff-only`, refused when dirty), `Enter` open a
shell in the repo (outside the TUI), `v` diff / log graph (`log --oneline
--graph -30`), `e` open in `$EDITOR`/`code`, `d` on BRANCHES delete a
merged branch (`branch -d`, never `-D` without a typed name), `x` prune
gone branches (list → confirm), `i` add a root folder / clone a URL into a
root, `t` on STASHES apply/pop menu, `Space` marks, `a` mark all, `r`, `/`.

## Advanced

- Scan is parallel per repo in the background (`git -C <repo> status
--porcelain=v2 -b` + `for-each-ref`), with `GIT_OPTIONAL_LOCKS=0` so the
  dashboard never takes index locks.
- No network unless `F`/`P` (fetch timestamps shown: "fetched 3 h ago").
- Default branch detection via `refs/remotes/origin/HEAD`.
- Warnings: detached HEAD, rebase/merge in progress, conflicts, huge
  untracked dirs, repos with no remote, unpushed commits on a branch with
  no upstream.

## Steps

All landed (2026-12-03): root config + discovery + parallel lock-free scan;
CHANGES/BRANCHES/STASHES drill-down; actions with guards; marks + bulk
fetch/pull; verification and the hand-off (`HANDOFF.md`, for the
coordinator to merge into the shared docs — this agent did not edit them).

## How to verify (repeatable)

Scratch harnesses live in the session scratchpad (`git/`); rebuild them from
this description if it is gone.

1. Fast checks and the portability audit (AGENTS.md §6), `./cli.sh git
--help` (16 lines), `--list` (also from a lone copy of the folder: it
   needs no library).
2. Scratch repositories (`mk.sh <dir>`): a bare `origin.git` with `main`,
   `feature/merged` (merged), `feature/open`; clones `clean`, `behind`,
   `ahead`, `dirty` (staged + modified + renamed + added + untracked file
   with a space + untracked folder), `conflict` (merge stopped), `rebasing`
   (rebase stopped), `detached`, `gone` (three gone upstreams, merged and
   unmerged branches), `stashes` (2), `local-only` (no remote), `empty` (no
   commit), `creds` (credentials in a URL pointing at 127.0.0.1:9, plus a
   second remote), a worktree, a repo under `node_modules` (pruned), one 5
   levels deep (skipped), `group/inner one/proj`, and 20 clones in a second
   root; a missing third root. Always with `GIT_CONFIG_GLOBAL=<scratch>` and
   `GIT_CONFIG_NOSYSTEM=1`; never against this checkout.
3. Frames (`frames.sh`): fixtures for every repo state, changes, branches,
   stashes; widths 40, 52, 63, 64, 72, 80, 100, 106, 108, 120, 160, 200 ×
   heights 8/16/24/40 × 4 sheets × truecolor/256/16 × plain/help/settings/
   search/no-results/toast/busy/last/marks/mid, plus no-roots, no repos, git
   missing, nothing picked, detail pending; replay with `check_frames.py`.
4. Actions (`act.sh`): source `run.sh`, stub `render`/`init_term`/
   `restore_term`/`page`/`code`, a fake `$SHELL` and `$EDITOR`, drive
   `handle_ev` with scripted stdin and drain the real background jobs.
   Test variables must not be named `R`, `A`, `B`, … (lib color tokens).

**Opened-in folder as a root (2026-12-09, Windows Git Bash):** `--list`
with a missing `GIT_TOOL_ROOTS` file — from `tools/nginx` → root is this
checkout's top (1 repo, "opened in" line); from a plain scratch folder → 0
repos under 1 folder; from `/` and with `GIT_TOOL_HERE=0` → "No folders to
scan". `--help` still 16 lines; syntax, `check-theme`, portability greps
clean. The frame sweep was not re-run (the only render change is one
`dl_wrap` line in the "no repositories found" detail).

**Latest results (2026-12-03, Windows 11 Git Bash, bash 5.3, git 2.55; the
host was shared with three other build agents):** `bash -n`,
`check-theme` (ok), portability and CRLF greps clean; `--help` 16 lines;
`--list` rc 0 from the repo and from a lone copy. Frames: 5,880 (final
code), 0 failures. Actions: 72 checks, 69 passed on the first run; the
three failures (a diverged branch reached `pull --ff-only`, the merge guard
came after "already checked out", an added folder was re-spelled `/tmp/…`
by `cd && pwd`) were fixed and re-run on a fresh scratch copy: all pass
(one rerun check mis-selected a row in the harness; the tool did the right
thing — it skipped the diverged and the dirty repo and pulled the other).
Covered: discovery (prune, depth, worktree, nested path with spaces,
missing root, the same root spelled twice), every state word, credential
masking (never in any field or toast), fetch buckets, `F` one/bulk with a
failing remote, `P` ff / refused dirty, merge, detached, diverged, stage /
unstage (incl. both sides of a rename), discard (tracked, untracked file,
untracked folder by typed name, staged new file), `e`, `v` (diff of an
untracked file, status+log, branch log, stash), `L`, branch delete (refused
current/default, merged `-d`, unmerged by typed name), prune gone, switch,
stash apply/drop/show, shell, `i` folder/duplicate/clone/clone onto an
existing folder, `E`, `S`, "dubious ownership" → `unsafe` → `Enter` adds
`safe.directory` to the scratch global config. Linux (`alpine`, busybox
`find -mmin`, bash 5): `--list`, fetch buckets, a file name with a space,
the detail job. Scan time for 34 repos: ~90 s here (forks ~1 s each on this
loaded host); `GIT_TOOL_JOBS=16` was no faster than 8.

## Known limitations

- Ahead/behind is only as fresh as the last fetch (the detail says when).
- Submodules and worktrees are listed as separate repositories.
- Fetch/pull never prompt: a remote that needs a password or a
  passphrase-protected key fails with git's message — `Enter` opens a shell
  there to do it by hand.
- Discard refuses renames and conflicts (do those in a shell).
- Signing, hunk staging, interactive rebase and conflict resolution stay in the shell (`Enter`); `w` does check out remote branches as new tracking locals (P6).
- On Windows each git call costs ~1 s, so a scan of many repositories takes
  minutes in the background; the list is usable meanwhile.
- Not verified: macOS (BSD `find -mmin`, `/bin/bash` 3.2 — reviewed by
  reading), a real TTY (mouse, `less`, the shell round trip), VS Code
  opening (`e` with `code` on PATH), ssh remotes.

## Decisions (2026-12-03)

- Forks cost ~1 s each on the Windows dev host, so the scan uses exactly
  two git processes per repo (`status --porcelain=v2 --branch` and one
  `for-each-ref`), run 8 at a time (`GIT_TOOL_JOBS`); everything else
  (HEAD, remotes, default branch, stash count, rebase/merge state) is read
  from the git dir by bash. Discovery (`find`, one per root) is its own
  job so rows appear before the probes finish. After an action only the
  affected repos are probed again and merged in.
- "Fetched" age: four `find <every FETCH_HEAD> -maxdepth 0 -mmin -N` calls
  (1 h / 1 d / 7 d / 30 d) per scan, not one `date -r` per repo.
- Sheets 02–04 work on the repo that was selected on REPOS (`CUR`); a
  detail job (status, numstat ×2, for-each-ref, merged, stash list, du)
  runs when one of them opens.
- Extra keys beyond the plan: `t` stage/unstage (CHANGES), `d` discard
  (CHANGES) / drop (STASHES), `w` switch branch, `E` edit `roots.conf`,
  `S` sort cycle, `L` log graph; `Enter` on an "unsafe" repo offers
  `safe.directory`. Pulls are also refused on a diverged branch.
- Added folders are kept as typed (only `~`, backslashes and relative
  paths are resolved); duplicate roots are recognised by identity (`-ef`).

## Next step

P7 complete 2026-12-19 (worktrees section + W menu per recorded
P7.1 gate, submodules + Y, clean, housekeeping, stash create,
clone options + init; probe v2 deferred at timing gate;
verification in tools/git/AGENTS.md). Independent verifier PASS
2026-12-19 (findings 1/2/5 folded in). G1 implementation complete;
G1 section cleared from this plan (invariant 13). Standing:
live-run check (real TTY, macOS bash 3.2, conflict/pager
round-trips) unverified.
