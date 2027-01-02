# AGENTS.md: the `git` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5o). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5o. The `git` tool (Repos)

Entry: `tools/git/run.sh` (`./cli.sh git`, or directly). Drawing number
`GIT-015`, display name **Repos**. Flags: `--list`/`-l` (plain table of every
repository; works from a lone copy of the folder, no library needed),
`--help`/`-h` (header lines 5–20). No TTY → `--list`. Env:
`GIT_TOOL_ROOTS` (the roots file), `GIT_TOOL_DEPTH` (default 3),
`GIT_TOOL_JOBS` (probes side by side, default 8), `GIT_TOOL_BIG_MB` (500: a
`.git` above it is `big` on 08), `GIT_TOOL_TIMEOUT` (120 s for reading a whole
history on 08).

**Invariant 11 and this tool.** Invariant 11 binds agents, not the user:
Repos runs mutating git commands (fetch, pull, stage, discard, branch
delete, switch, stash apply/pop/drop, tag create/delete/push, clone,
`safe.directory`) only when the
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
Bare repositories are found in the same `find` by `*.git/objects` (so only
folders named `….git`), then `gt_is_bare` checks `HEAD`, `objects`, `refs`.

**Bare repositories** (`R_BARE`, `GBARE` from `gt_gitdir`, field 25 of an `R|`
line): the probe runs `rev-parse HEAD` in place of `status`, the branch is read
from `HEAD`, the state is `bare` (mint) or `empty`, no upstream or "no remote"
warning. Always read with `git -C`, never `--git-dir`: naming the git dir skips
git's owner check. Pull, push, amend, commit, clean, switch, merge, rebase,
stash, pick and revert are refused (`gt_pull_block`, `gt_push_block`,
`gt_op_block`, `gt_bare_stop`).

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

**Sheets 02–08** show the repository that was selected on 01 (`CUR`). The
detail job (02–05) runs `status --porcelain=v2`, `diff --numstat` (worktree and
`--cached`, `--no-renames`), `for-each-ref` for branches (with `%(HEAD)` and
`upstream:track`) and for tags (`refs/tags`, peeled target, object type and
creator, newest first, plus `tag --points-at HEAD` side by side),
`branch --merged <remote>/<default>`, `stash list` (only
when a stash exists), `worktree list --porcelain` and `submodule status`
(both parsed in the job) and `du -sk` of the git dir, side by side. Sheets 06–07
use lazy jobs of their own (`start_history`: `log --all -1000`, every ref so
cherry-pick can reach other branches' commits; `start_remotes`: all
remotes parsed from the common-dir config in bash plus a `refs/remotes`
count, URLs masked by `gt_mask` in the job before any array exists), with the
same failure semantics as detail (a dead job clears its arrays, never another
repo's). A loader starts when its sheet opens and the data belongs to another
repository; `after_change` and `r` invalidate all three.

**Detail pane** (scrolls, `det_trim`). Repos: `det_sub` sections sync
(upstream, ahead/behind — `det_bars` when diverged, else one row — fetched),
working tree (a `det_stack` of staged / changed / new / conflict counts from
the probe), remote; when the detail job has already read this repository
(`DCUR`), every local branch (state word as the label) and every stash (age
as the label). Changes: the repo's change kinds as a stack and the five
files with the most changed lines (`det_bars`, selected file accent).
Branches: ahead/behind of the branch and a stack of all branch states.
Stashes: "n of N". Tags: type/at-HEAD state word, creator and age, message
subject, peeled target. History: oid, author, parents, decorations. Remotes:
masked fetch/push URLs, fetch refspec, tracking-branch count.
Worktrees and submodules list under their own `det_sub` sections on 01 when
the detail data is loaded: worktree branch (or detached) plus flags, and
submodule state char + short oid + path. The tallies and the top-5 ranking (`gt_tally`) are cached
per detail data set (`D_GEN`, bumped by `detail_apply`), not per frame. No
extra git calls, except one: the detail job counts the commits of `HEAD` per
week over 24 weeks by committer date (`G|` line, `D_WEEKS`), the "activity"
sparkline on 01. It is there once 02-05 was opened for the repository; the scan
of all repositories does not count.

**Sheet 08 REPORT** (`Q_*`, lines `Q|group|name|word|code|size|value|note|action`).
Three jobs fill it, each with its own owner path and state; `rep_rows` joins them:

- `insp` (`gt_insp_job`, when the sheet opens): signing (config, and how many of
  the last 200 commits of the default branch carry a `gpgsig` header, counted
  from the raw commits; no signature is verified and gpg is never started);
  the server side (bare or not, hooks by name and whether they are executable,
  `core.hooksPath`, `core.sshCommand` and the keys it names with their mode,
  passwords saved in remote addresses); `safe.directory` of the system and global
  config. Hooks are never run and key files never opened. `gt_mask` +
  `act_mask` mask in the job, before any array.
- `size` (Enter): `du`, `count-objects`, LFS, and the ten files that take the
  most packed room over all versions (`rev-list --objects --all` into
  `cat-file --batch-check`; 100 KB up). `ut_tmo` bounds it, Esc cancels; a
  part that did not finish says so. Enter on a file lists its commits.
- `pr` (Enter, network): the pull / merge request of the current branch and its
  runs, through `gh` or `glab` with `--repo`, from an empty folder, 30 s per
  question (at most three). Only github.com, `*.ghe.com`, gitlab.com and hosts that stand in
  the CLI's own config (or `GH_HOST` / `GITLAB_HOST`) are asked: an address in a
  repository must not choose where a token goes. A pull request counts only when its head
  belongs to the owner of the branch's remote; a remote named `upstream` is
  asked second (forks). No token is read, passed or shown; `gh auth token` /
  `auth status` are never called.

Nothing there starts by itself except `insp`, and a running job is never stopped
for another of these. `gt_need_detail` drops a `pending` state whose job an action
screen has stopped.

**What a repository's own config may run.** Every new read goes through `gt_ro`:
plumbing only, `core.fsmonitor=false`, `GIT_ALLOW_PROTOCOL=none` and
`GIT_NO_LAZY_FETCH=1` (a partial clone fetches nothing), no pager, no
textconv, no `log` (`log.showSignature` starts `gpg.program`). Use it for any
further read. The older scan and
detail jobs run `git status` and `git diff` plainly; `core.fsmonitor=false` reaches
them through `GIT_CONFIG_COUNT` at the top of `run.sh` (git 2.31+). **Known gap:**
`filter.*.clean` of a repository below a scanned folder still runs, because without it
`status` is wrong for LFS files. Git's owner check is the only guard, and it does not
help for an unpacked archive that contains a `.git` folder.

**Guards.** `P` (pull) is `--ff-only` and refused on staged/unstaged
changes, conflicts, an operation in progress, a detached HEAD, no
upstream, or a gone upstream (marks: those are skipped and counted).
Fetch/pull run in the background with `GIT_TERMINAL_PROMPT=0` and, unless
`GIT_SSH_COMMAND`/`GIT_SSH` is set, `GIT_SSH_COMMAND="<core.sshCommand or
ssh> -o BatchMode=yes` — a passphrase prompt would otherwise read the TUI's
terminal. Branch delete refuses the checked-out and the default branch;
`-d` for merged branches, `-D` only after the branch name is typed. Prune
gone (`c`, 03) deletes with `-d`, then offers `-D` for the unmerged ones after
the word `force`. Discard: tracked files `checkout HEAD --` (confirmed),
new staged files only unstaged (`rm --cached`), untracked files deleted
(confirmed; folders need their name typed), conflicts and renames refused
(the toast says why). Stash apply/pop refused during conflicts or an
operation. Tags: create (`i`, 05) refuses empty repositories,
leading-dash/whitespace/`check-ref-format`-invalid and duplicate names, then
tier1-confirms; annotated messages go through the shared `gt_edit_msg`
(`$EDITOR` temp file, `#` lines stripped, one-line fallback), signing stays
shell-only. Delete (`d`, 05) is local-only and tier2 (type the name). Push
(`p`; `T` for all tags, tier2 = type `tags`) runs in the background through
`gt_net_many push` — one refspec per invocation (`NET_REMOTE` +
`GT_PUSH_SPEC`, caller resolves origin-else-first), the BatchMode env of
fetch/pull, never forced; deleting a remote tag/branch lands with the
remotes phase. Branch push (`p`, 01/03) pushes the current branch only:
per-repo remote is the upstream's remote (refspec `branch:upstream-branch`)
else origin/first with `-u` set in the same push; marks push each repo's
current branch through one `gt_net_many push` of composite items
(path US remote US spec US uflag), skip-counted like pull. One tier1
confirm lists branch, remote, ahead and dirty state (uncommitted changes
are allowed but never pushed); detached/empty/no-remote/op-in-progress are
refused by `gt_push_block`. A non-fast-forward rejection toasts git's fatal
line plus the pull --ff-only hint; `--force` is never offered. Commit
(`C`, 02) commits staged files only (tier1 confirm names the count;
unstaged/untracked stay, never `-a`); the message comes from
`gt_edit_msg` (editor temp file primary, one-line `ask` fallback) and
runs through `run_shown git commit -F/-m` so hooks stay visible —
`--no-verify` is never offered, and the success toast's subject passes
`ctl_clean`. Amend (`A`, tier3 = type `amend`) refuses detached, op in
progress, conflicts, empty and any HEAD already on its upstream
(`merge-base --is-ancestor`); keep-message uses `--no-edit`, edit
prefills the current message in the editor (the no-editor fallback is
subject-only and says so). An untracked-but-pushed branch with no
upstream is not detected — shell territory. Remotes (07): add (`i`, form
with inline name/URL validation; duplicates refused against the loaded list
and by git itself), rename (`n`, tier1), set-url (`e`, fetch or push; a URL
containing `***` is refused — credentialed URLs are edited in a shell),
delete (`d`, tier2 = type the name; its tracking branches go too), fetch-one
(`F`: single-remote prune fetch through `gt_net_many`, other
remotes' fetched buckets untouched by design), push current branch to the
selected remote (`p`, tier1; `-u` when the selected remote is not the
upstream's). Remote-ref delete (`D` on 03/05, tier2 = type the branch/tag
name) pushes `--delete refs/heads|tags/<name>` in the background; the
default branch name is refused locally before asking. Remote HEAD repair
(`remote set-head`) stays shell-only (P4.7 skipped: `gt_default` already
reads `refs/remotes/<r>/HEAD`; repair is rare and ls-remote-shaped). History
reads (`H`/`B` on 02, `f` on 06) are pager-only: `log --follow -- <path>` and
`blame -- <path>` (both refuse untracked files with a toast) and a prompted
`log -S <pattern> -- .`; the in-sheet list stays the lazy 1000-commit job
(P0), the full graph stays on `L`. Worktrees (01 detail section + `W` menu;
gate recorded in PLAN): add via form (path + branch, `-b` creation optional;
a branch checked out elsewhere is refused by git), remove is tier2 (type the
full listed path; the main worktree is refused; never `--force` — dirty or
locked removals fail to the shell), prune tier1. `gt_ensure_detail` loads
the detail arrays in the foreground when 01 has not read them; post-action
invalidation is `after_change` clearing detail state as usual. Submodules:
`m` (01, tier1) runs `submodule update --init` non-recursive. Clean (`c`,
01/02, tier3 = type `clean`): the `clean -nd` preview is the contract,
execution is `clean -fd` only (never `-x`; ignored files survive), refused
during an operation. Housekeeping (`K`, 01): `gc --auto` (tier1),
`count-objects -v` (read-only), `reflog expire --expire=now --all` (tier3 =
type `expire`). Stash create (`i`, 04) prompts a message (Enter = git
default) and an untracked choice, then tier1-confirms. Clone options (depth/branch/
single-branch/recurse, form-validated) and init (`i` menu `n`, refuses an
existing `.git`, offers the parent as a scanned root) ride the add form.
Probe v2 (tag summary on REPOS rows, marks on CHANGES) stays deferred:
no measured-equal timing evidence exists, so the probe keeps its
2-process budget untouched (P7.7 gate not met). Merge (`M`, tier1), rebase (`R`, tier2 =
type the branch name: switch first when needed, onto `<remote>/<default>`
only, refused when the branch tip is already on its upstream), cherry-pick
(`y`) and revert (`Y`, editor message via `gt_edit_msg`, then
`revert --no-commit` + `commit -F`; merge commits refused — shell `-m 1`)
share `gt_op_block` (op/conflicts refused; merge/rebase also require a clean
tracked tree, untracked allowed). A stopped operation shows on 02 CHANGES;
`X` (01/03/06) aborts by kind (`merge|rebase|cherry-pick|revert --abort`,
bisect shell-only) behind tier1. Conflict resolution and `rebase --continue`
stay in the shell. Branch create (`i`) starts from the selected branch (no
switch; tag-start deferred), rename (`n`) refuses the checked-out branch.
`w` gains a local/remote menu: a remote branch creates a tracking local
branch (or switches to the existing local of that name). Fetch keeps git's default tag-following; there is
deliberately no `--prune-tags` (it would delete offline-created local tags).
Repos rows carry no tag summary: the probe-summary sub-step was deferred at
its timing gate (detail-only). Credentials in remote URLs are masked
(`https://***@host/…`) before they reach any array, toast or table — the
remotes view goes through
the masking `gt_view_remotes`, never raw `git remote -v`.

Verified (2026-12-03, Windows 11 Git Bash, git 2.55): frames, scratch-repo
actions and Linux (`alpine` busybox find) — see `tools/git/PLAN.md`.
Not verified: macOS (BSD `find -mmin`, `/bin/bash` 3.2 by reading only), a
real TTY, VS Code opening, ssh fetches with a passphrase-protected key.
G1 P0–P1 (2026-12-19, Windows Git Bash): `check-frames.sh --quick git` 1206
frames clean (1026 before), `check.sh --quick --no-frames` all 11 passed
(frames skipped there, run separately), scratch tests green for the hist/remt
loaders, tag create (lightweight + annotated via a stub editor), invalid and
duplicate refusal, typed delete, and tag push / push-all to a bare origin.
Not re-verified there: the full frame sweep, a real TTY push over https/ssh.
P2 (same day): scratch push tests green — ahead push, dirty tree pushes the
commit only, non-fast-forward refused with the pull hint, `-u` sets the
upstream, every `gt_push_block` reason, marks pushing one repo and skipping
a remote-less one; frames 1206 clean. P3 (same day): scratch commit/amend
tests green — staged-only commit, empty-message and failing-hook aborts,
control-char subject cleaned in the toast, amend keep/edit on a local HEAD,
pushed and detached amend refused; frames 1206 clean. P4 (same day):
scratch remote tests green — add (valid/duplicate/invalid), rename
(duplicate refused, then renamed), masked set-url refused + push-url set,
typed delete, fetch-one advancing only the selected remote, `D` deleting a
remote tag and branch with locals surviving, `p` pushing to the selected
remote and setting its upstream; no credential substring in captured
output; frames 1206 clean. P5 (same day): scratch history tests green —
`H` pages a follow-log, `B` pages blame, untracked files refused with a
toast and no pager, `f` pages `log -S` (the real search verified to find
its commit), empty-repo and detached-HEAD history jobs, a 300-char subject
kept whole for the list clipper; frames 1266 clean (histempty added). P6
(same day): scratch merge/rebase tests green — ff merge, conflicted merge
stopped then `X` abort restored a clean tree, rebase of a local branch
(switch + onto origin/main), pushed-branch rebase refused, cross-branch
cherry-pick (after the history job went `--all`), revert with an editor
message, branch create/rename guards, remote-branch checkout tracking;
frames 1266 clean, P5 scratch re-run green. Two bugs were caught by the
scratch tests before landing: `checkout -- <branch>` parses as a pathspec,
and a HEAD-only history made cherry-pick unreachable. P7 (same day):
scratch tests green — worktree add (existing + new branch), typed remove,
prune; submodule `--init` update; stash create with untracked included;
clean preview+execute with the ignored file surviving (`-x` never used);
housekeeping count/gc/expire (typo refused); shallow single-branch clone
via `file://`; init mode. Frames 1266 clean.

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. Branch, commit age, author and message, from
the fields the scan already holds. `S` (`do_sort`) clears the column sort.
Remote URLs keep their masked credentials.

Sheet 08, bare repositories and the sparkline (2027-01-02): Alpine (git 2.56,
bash 5) and `bash:3.2` (busybox userland) containers, on repositories made there: signed and
unsigned commits (ssh), a `gpgsig` line in a message, hooks with and without the
execute bit, keys missing / too open / with a space, a password in
`core.sshCommand` and in an address, a worktree named `x.git`, a bare repository as
root, a partial clone, a time limit of 1 s, Esc during a request, read-only mode.
A repository whose config names a program in every place above started none of them from
the new reads, and did from the old scan. `gh` and `glab` answers came from
stubs; the real `gh` 2.106 and `glab` 1.133 were run only without network (flags,
`gh`'s missing login). Parsers also under gawk, mawk and busybox awk. Frames:
1446 clean, bash 5 and 3.2, with the `digits` tab style in `lib/tui.sh` that
eight sheets need at 40 columns. Not verified: a real answer of GitHub or GitLab, macOS, hooks
named only in the config (`hook.<name>.command`; they are not listed).
