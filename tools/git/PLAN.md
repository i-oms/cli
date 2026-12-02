# Repositories (git) — Work Plan

For the `git` tool (`tools/git/`), drawing number `GIT-015`. Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in the root
[PLAN.md](../../PLAN.md) Task 1.

**Files:** `run.sh`, `tool.conf` (name=Repos, desc=Every git repository
under your folders: status, branches, sync), `roots.conf` (folders to scan,
git-ignored), `settings.conf`, `PLAN.md`.

---

## Status at a glance

| # | Task | Status |
| --- | --- | --- |
| 1 | Build the git tool | queued |

## Important: this repo's invariant 11

AGENTS.md invariant 11 forbids **agents** from mutating git in this
repository. This tool is for the **user** to manage *their* repositories;
the tool may run mutating git commands only when the user presses the key
and confirms. During development and testing the agent runs those actions
only inside scratch repositories it created, never in this checkout.

## Goal

A dashboard of every repo under configured roots: dirty, ahead/behind,
stale branches, stashes, last commit, remote — with safe bulk actions
(fetch all, fast-forward pull where clean) and quick drill-down.

## Sheets

| # | Sheet | Rows | Detail |
| --- | --- | --- | --- |
| 01 | REPOS | repos found under `roots.conf` (find `.git` up to depth N, skipping `node_modules`, vendor) | branch, upstream, ahead/behind (from the last fetch; `F` fetches), changed/untracked/conflicted counts, stashes, last commit (age, author, subject), remote URL (credentials masked), size of `.git` |
| 02 | CHANGES | files changed in the selected repo (`git status --porcelain=v1 -b`) | diff stat; `v` shows the diff in a pager |
| 03 | BRANCHES | local branches of the selected repo | merged into default?, last commit age, upstream gone?, ahead/behind |
| 04 | STASHES | stash list | files, age |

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

- [ ] 1. Root config + discovery + REPOS scan (parallel, lock-free).
- [ ] 2. CHANGES/BRANCHES/STASHES drill-down for the selected repo.
- [ ] 3. Actions with guards (fetch, ff-pull, branch delete/prune, stash).
- [ ] 4. Marks + bulk fetch/pull.
- [ ] 5. Verify + docs, clear task.

## How to verify

Scratch repos built by the test (bare remote + clones with ahead/behind,
dirty, conflicts, stashes, gone upstreams) in the scratchpad; every action
run against those only; frame sweep.

## Known limitations (expected)

Ahead/behind is only as fresh as the last fetch; submodules are listed as
separate repos.

## Next step

Queued after `env`.
