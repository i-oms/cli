# AGENTS.md: the `git` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5o). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5o. The `git` tool (Repos)

Entry: `tools/git/run.sh` (`./cli.sh git`, or directly). Drawing number
`GIT-015`, display name **Repos**. Flags: `--list`/`-l` (plain table of every
repository; works from a lone copy of the folder, no library needed),
`--help`/`-h` (header lines 5–20). No TTY → `--list`. Env:
`GIT_TOOL_ROOTS` (the roots file), `GIT_TOOL_DEPTH` (default 3),
`GIT_TOOL_JOBS` (probes side by side, default 8).

**Invariant 11 and this tool.** Invariant 11 binds agents, not the user:
Repos runs mutating git commands (fetch, pull, stage, discard, branch
delete, switch, stash apply/pop/drop, clone, `safe.directory`) only when the
user presses the key and confirms. Agents test those paths only on scratch
repositories they created, with `GIT_CONFIG_GLOBAL` pointing at a scratch
file — never on this checkout.

**Roots.** First the folder the toolbox was opened in (`gt_here`, every
session, never saved): `$PWD`, or the top folder of the repository `$PWD` is
inside (a `.git` in it or a parent), searched `GIT_TOOL_DEPTH` deep;
skipped for `/` and drive roots (`/c`, `C:`, `/mnt/c`) and with
`GIT_TOOL_HERE=0`. `ROOT_HERE=1` marks `ROOT_PATH[0]` as that folder, so
`i` can still save it. Then `roots.conf` (git-ignored): one `path|depth`
per line, `#`
comments, `~` expanded, CR stripped; missing folders are listed, not fatal.
Discovery is one `find -maxdepth depth+1 … -name .git -print -prune` per
root (so worktrees and submodules, whose `.git` is a file, are found),
pruning `node_modules`, `vendor`, `.venv`/`venv`, `.tox`, `.cache`,
`bower_components`, `Library`, `AppData`, the recycle bin and `.Trash`,
sorted with `LC_ALL=C sort` and de-duplicated across overlapping roots.

**Data path — two git processes per repository.** Forks cost ~1 s each on
the Windows host, so a probe runs exactly `git status --porcelain=v2
--branch` and one `for-each-ref refs/heads` (side by side), and reads the
rest from the git dir in bash: `.git` files (`gitdir:`) and `commondir` for
worktrees, the remote URL and count from `config`, the default branch from
`refs/remotes/<remote>/HEAD` (else `main`/`master`/`trunk`/`develop`, loose
or packed), the stash count from `logs/refs/stash`, an operation in
progress from `rebase-merge`/`rebase-apply`/`MERGE_HEAD`/
`CHERRY_PICK_HEAD`/`REVERT_HEAD`/`BISECT_LOG`. A detached HEAD costs one
extra `git log -1`. Probes run `GIT_TOOL_JOBS` at a time (a pid queue;
bash 3.2 has no `wait -n`). "Fetched" is bucketed (hour / day / week /
month / older / never) by four `find FETCH_HEAD… -mmin -N` calls for all
repositories at once — never one `date -r` per repository. Scans export
`GIT_OPTIONAL_LOCKS=0` and use `LC_ALL=C` (English messages to parse).
`dubious ownership` → state `unsafe`. Discovery (job `find`) and probing
(job `scan`) are separate background jobs, so rows appear (`…`) before they
are probed; after an action only the repositories it touched are probed
again and merged in (`scan_apply` matches by path), and known rows keep
their data across a rediscovery.

**Sheets 02–04** show the repository that was selected on 01 (`CUR`). The
detail job runs `status --porcelain=v2`, `diff --numstat` (worktree and
`--cached`, `--no-renames`), `for-each-ref` (with `%(HEAD)` and
`upstream:track`), `branch --merged <remote>/<default>`, `stash list` (only
when a stash exists) and `du -sk` of the git dir, side by side. It starts
when one of those sheets opens and the data belongs to another repository.

**Detail pane** (scrolls, `det_trim`). Repos: `det_sub` sections sync
(upstream, ahead/behind — `det_bars` when diverged, else one row — fetched),
working tree (a `det_stack` of staged / changed / new / conflict counts from
the probe), remote; when the detail job has already read this repository
(`DCUR`), every local branch (state word as the label) and every stash (age
as the label). Changes: the repo's change kinds as a stack and the five
files with the most changed lines (`det_bars`, selected file accent).
Branches: ahead/behind of the branch and a stack of all branch states.
Stashes: "n of N". The tallies and the top-5 ranking (`gt_tally`) are cached
per detail data set (`D_GEN`, bumped by `detail_apply`), not per frame. No
extra git calls; a commits-per-week sparkline would need a `git log` per
repository and was left out.

**Guards.** `P` (pull) is `--ff-only` and refused on staged/unstaged
changes, conflicts, an operation in progress, a detached HEAD, no
upstream, or a gone upstream (marks: those are skipped and counted).
Fetch/pull run in the background with `GIT_TERMINAL_PROMPT=0` and, unless
`GIT_SSH_COMMAND`/`GIT_SSH` is set, `GIT_SSH_COMMAND="<core.sshCommand or
ssh> -o BatchMode=yes` — a passphrase prompt would otherwise read the TUI's
terminal. Branch delete refuses the checked-out and the default branch;
`-d` for merged branches, `-D` only after the branch name is typed. Prune
gone (`x`) deletes with `-d`, then offers `-D` for the unmerged ones after
the word `force`. Discard: tracked files `checkout HEAD --` (confirmed),
new staged files only unstaged (`rm --cached`), untracked files deleted
(confirmed; folders need their name typed), conflicts and renames refused
(the toast says why). Stash apply/pop refused during conflicts or an
operation. Credentials in remote URLs are masked (`https://***@host/…`)
before they reach any array, toast or table.

Verified (2026-12-03, Windows 11 Git Bash, git 2.55): frames, scratch-repo
actions and Linux (`alpine` busybox find) — see `tools/git/PLAN.md`.
Not verified: macOS (BSD `find -mmin`, `/bin/bash` 3.2 by reading only), a
real TTY, VS Code opening, ssh fetches with a passphrase-protected key.
