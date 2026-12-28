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

**The scan.** `scan_job` runs every command at once, each output in a file of a
temporary folder, then parses; `UPD_FIXTURES=DIR` points at such a folder (with the
manager names in `managers`) and refuses changes. Lines: `B|manager|lists epoch|error`,
`P|manager|name|old|new|source|sec|flag`, `N|zypper|patches`,
`H|manager|name|version|how`, `T|manager|when|action|count|command|packages|id`,
`Y|key|value|code|note`, `O|manager|orphan`. A manager that gives no answer is an
error, never "nothing pending", and lists that are missing or older than
`UPD_STALE` days are said wherever the number is. zypper as root
runs its commands one after the other (each locks the others out): about 25 s. dnf keeps its lists per user: a scan uses
`sudo -n` when that works, and never asks for a password.

**Changes.** All through `run_shown` after `ask_change`, which lists the packages.
`sensitive` names what could cut this session off or stop a boot (SSH server,
kernel, init system, sudo, network and firewall); over SSH the question names it too.
- The yes was given here, so the managers run without questions. apt keeps
  changed config files (`--force-confold`; the new one stays as `.dpkg-dist`).
- A held package is never upgraded: `u` refuses, `U` and `S` leave it out.
- pacman gets no single-package upgrade (Arch supports none); apk and pacman have
  no hold command, the tool says which file to edit.
- `S` refuses where the manager marks nothing.
- `F` is the only step that downloads lists. Names go in without `--`: dnf 5
  refuses it. A name that starts with `-` is dropped by `pk_add`.

**Verbs:** `upgrade`, `upgrade-all`, `upgrade-security`, `hold`, `unhold`,
`refresh`; a name may carry its manager (`winget:Git.Git`).

**`--check`:** `security` (warn; critical from `UPD_SEC_CRIT`), `pending` (warn from
`UPD_WARN`), `reboot`, `lists` (warn from `UPD_STALE` days, unknown when there are
none). Health keeps its own rows and thresholds and names this tool as
owner of `updates` and `updates_sec` (`reboot` belongs to system).

**Limits.** dnf / yum do not list a package under `versionlock` as pending.
dnf 4 cuts the command in its history to the width it assumes. After upgrading
everything on Rocky 9 dnf had no lists any more and needed `F` again. No history for apk, brew
and the Windows managers.
