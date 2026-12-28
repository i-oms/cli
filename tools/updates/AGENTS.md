## 5y. The updates tool (`tools/updates/`)

Pending package updates: what is there, what is held, what was done, and whether a
restart waits. A sheet tool (PENDING, HELD, HISTORY, SYSTEM).

**Managers.** `pk_find` (`lib/pkgs.sh`) takes the first of apt-get, dnf, yum, apk,
pacman, zypper, and besides it brew, winget, scoop and choco. macOS's own
`softwareupdate` is not covered.

**`lib/pkgs.sh` (`pk_*`, shared with health).** `pk_cmd BK` / `pk_sec_cmd BK` give
the read-only commands (`PK_C`), `pk_read BK RC` and `pk_read_sec BK` parse their
output from stdin into `PK_*`, `pk_reboot` answers "restart needed?". The commands
use what is already downloaded and never the network (winget, scoop and choco ask
their source every time). Security marks: apt by the archive name, dnf / yum by
the advisories, zypper as a number of patches (they name no package). apk, pacman,
brew and the Windows managers do not say, and the tool says that they do not.
A failed query, or repositories that publish no advisories (exit 5 of
`pk_sec_cmd`), is "security unknown", never "none".

**The scan.** `scan_job` runs every command at once, each output in a file of a
temporary folder, then parses; `UPD_FIXTURES=DIR` points at such a folder (with the
manager names in `managers`) and refuses changes. Lines: `B|manager|lists epoch|error`,
`P|manager|name|old|new|source|sec|flag`, `N|zypper|patches`,
`H|manager|name|version|how`, `T|manager|when|action|count|command|packages|id`,
`Y|key|value|code|note`, `O|manager|orphan`, `S|manager|why security is unknown`,
`W|manager|what it left out`. A manager that gives no answer is an
error, never "nothing pending" (winget: only its own two codes for "nothing" count),
a repository that was skipped makes `pending` unknown, and lists that are missing or older than
`UPD_STALE` days are said wherever the number is. zypper as root
runs its commands one after the other (each locks the others out): about 25 s. dnf keeps its lists per user: a scan uses
`sudo -n` when that works, and never asks for a password.

**Changes.** All through `run_shown` after `ask_change`, which lists the packages.
`sensitive` names what could cut this session off or stop a boot (SSH server,
kernel, init system, sudo, network and firewall); over SSH the question names it too.
- The yes was given here, so the managers run without questions. apt keeps
  changed config files (`--force-confold`; the new one stays as `.dpkg-dist`).
- A held package is never upgraded: `u` refuses, `U` and `S` leave it out. In
  `/etc/apk/world` only `NAME=VERSION` is a hold; a range stays open, and what the
  plan of `apk upgrade -s` leaves out is "held back".
- `apt_names`: `--no-remove`, so an upgrade that needs a removal stops with an
  error, and packages that were installed automatically are marked so again.
- `zyp`: 102 is success with a restart needed, 103 runs the command again.
- `apt_lists`: apt exits 0 when every download failed; the text decides. The age of
  its lists is the change time of the `*Release` files, which only a check that
  worked moves.
- Orphans on Arch: the list has what goes with them, and exactly the list is removed.
- `hold` refuses a package that is not installed: dnf and zypper would say "done".
- pacman gets no single-package upgrade (Arch supports none); apk and pacman have
  no hold command, the tool says which file to edit.
- `S` refuses where the manager marks nothing.
- `F` is the only step that downloads lists. Names go in without `--`: dnf 5
  refuses it. A name that starts with `-` is dropped by `pk_add`.

**Verbs:** `upgrade`, `upgrade-all`, `upgrade-security`, `hold`, `unhold`,
`refresh`; a name may carry its manager (`winget:Git.Git`).

**`--check`:** `security` (warn; critical from `UPD_SEC_CRIT`), `pending` (warn from
`UPD_WARN`), `reboot`, `lists` (warn from `UPD_STALE` days, unknown when there are
none). What a system can never tell (security on apk and pacman, restart on Alpine)
is left out, and unknown when asked for by name. Health keeps its own rows and thresholds and names this tool as
owner of `updates` and `updates_sec` (`reboot` belongs to system).

**Limits.** dnf / yum do not list a package under `versionlock` as pending.
dnf 5 does not say that it left out a repository. An apt update that is deferred
for a staged rollout is not shown when apt does not name it, and a security update
is not marked when a newer version from another archive hides it. dnf 4 cuts the command in its history to the width it assumes. After upgrading
everything on Rocky 9 dnf had no lists any more and needed `F` again. No history for apk, brew
and the Windows managers.
