# Users Manager — Work Plan

For the `users` tool (`tools/users/`), drawing number `USR-018`. Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in the root
[PLAN.md](../../PLAN.md) Task 1. The tool's contract (backends, scan, state
words, guards, writes) is AGENTS.md §5r.

**Files** (all in this folder)

| File            | Role                                                             |
| --------------- | ---------------------------------------------------------------- |
| `run.sh`        | The TUI (`./cli.sh users`), `--list`, `--help`                   |
| `tool.conf`     | name=Users, desc=Users, groups, sudo rights, SSH keys and logins |
| `settings.conf` | UI preferences (created on first change, git-ignored)            |
| `PLAN.md`       | This file                                                        |

---

## Status at a glance

| #   | Task                 | Status |
| --- | -------------------- | ------ |
| —   | No outstanding tasks | —      |

## Decisions (2026-12-03)

- Keys follow DESIGN.md §6 and the other sheet tools: `S` is "rescan as
  root" (as in ports/firewall), so sudo grant/revoke is `A` (admin). Extra
  keys: `w` set password, `E` account expiry, `n` rename, `T` sudoers check
  (`visudo -c`), `L` follow the auth log, `p` system accounts.
- KEYS lists every readable `authorized_keys` entry of every account (one
  row per key, user in the aux column); `t` disables a key with the toolbox
  marker `#~ ` (reversible).
- Password state comes from `/etc/shadow` directly (glibc and BusyBox
  alike; no `chage`/`passwd -S`, which BusyBox lacks); unreadable → `?`
  until `S`.
- Key-only accounts get `*` instead of `!` so sshd without PAM (Alpine)
  does not treat them as locked. `!*` (a locked key-only account) reads as
  locked.
- Guards: root, the operator (`$SUDO_USER`/`$USER`), the last admin who can
  log in, and the key the current SSH session used (from the auth log's
  `Accepted publickey … from <ip> port <port>`; unknown → typed name). An
  admin with no password and no key does not count, except the operator;
  root counts only with a password or a key.
- Lock offers to expire the account too (shadow) or to turn its keys off
  (BusyBox), because a locked password does not stop key logins; unlock
  clears both.
- Sudoers drop-ins are checked with `visudo -cf` before install (0440
  root), then the whole config with `visudo -c`; a failure removes the file.
- Windows scan (2026-12-08): one PowerShell run instead of ~25 `net`
  launches (52 s → 6 s for `--list` on a host where a process start costs
  ~0.65 s); `net` stays the fallback and the way every change is made.
  `USERS_WIN_SCAN=net` forces the fallback (tests with a stub `net`).
- `USERS_BACKEND` (linux|macos|windows) and `USERS_AUTHLOG` override
  detection for tests. Tool-local helpers use the `us_` prefix; key lines,
  dates and `net.exe` come from `lib/` (see below).

## Next step

One live run in a real terminal (cannot be done headlessly): Windows
Terminal / mintty with an elevated Git Bash (create, disable/enable, admin
grant on a throwaway account), a Linux server over SSH with sudo (the
session-key guard against a real `auth.log`, `w` password prompt through
sudo, `L` follow then Ctrl-C back, `e` on a sudo file with `visudo`), and
macOS `/bin/bash` 3.2 (dscacheutil read, `sysadminctl -addUser`,
`dseditgroup` admin).
macOS: confirm `disabled` after `pwpolicy -disableuser` and failed logins
after `S`.

---

## How to verify (repeatable)

1. Fast checks + portability audit (AGENTS.md §6), `--help` (16 lines),
   `--list` (also from a lone copy of the folder, and with stdin not a TTY).
2. Frame sweep: source `run.sh`, feed fixture lines (`O|`, `U|`, `G|`, `K|`,
   `R|`, `H|`, `W|`, `A|`, `X|`, `S|`, `N|` in `scan_job`'s field order) to
   `scan_apply`, `LOADED=1`, then per sheet `build_list` + `render`; fixtures
   for Linux glibc, BusyBox, macOS and Windows; replay the escape stream (no
   write past `COLS`, no row past `ROWS`, divider on column `lw+1`, no
   256/truecolor SGR in 16 colors).
3. Live, in throwaway containers named `cli-users-*` (never on a real host):
   Debian 12 with `sudo openssh-server`, an operator `op` with a NOPASSWD
   drop-in and `sshd` running; source `run.sh`, stub `init_term`,
   `restore_term`, `page`, set `on_return` to a synchronous rescan, and feed
   answers on stdin with `< <(printf '%s\n' …)` (a pipe would lose the
   toast). Run once as `op` and once as root (last-admin guards). Alpine
   with `bash sudo openssh` (BusyBox userland, sshd without PAM).
4. Windows / macOS command lines: shadow `net`, `sysadminctl`,
   `dseditgroup`, `pwpolicy`, `dscl`, `chsh`, `passwd` with recording
   functions, load the Windows/macOS fixtures, drive every action; `HOME`
   pointed at a scratch folder for key writes. Never change a real account
   on the dev host.

**Latest results (2026-12-03, Windows 11 Git Bash bash 5.3 for frames and
stubs; Debian 12 and Alpine containers for live):** `bash -n`,
`./check-theme.sh`, portability and CRLF greps clean; render path fork-free
(only `$((…))`); `--help` 16 lines; `--list` rc 0 on this Windows host
(read-only), from a lone copy and with no TTY. Frames: 21,741 (widths 40,
52, 63, 64, 72, 80, 100, 120, 160, 200 × heights 8/16/24/40 × 5 sheets ×
truecolor/256/16 × plain/help/settings/search/no-results/toast/busy/last/
system-accounts × 4 fixtures, plus every row's detail pane and the
pending/error states): 0 failures. Live Debian as operator `op`: 81/81; as
root: 8/8; Alpine: 20/20; Windows/macOS stubbed command lines: 28/28.
Found and fixed by the live runs: unlocking a locked _and_ expired account
left the `!` in place (Debian's PAM sshd hid it); a locked key-only account
(`!*`) read as "no password", which made the last-admin guard count it.

**Shared-helper extraction (2026-12-03, root PLAN Task 2, group A).** Key
lines, key type names, the weak-key rule and batch fingerprinting now come
from `lib/sshkeys.sh` (`sk_ktype`, `sk_ksplit`, `sk_kshort`, `sk_kweak`,
`sk_fp_batch`), dates from `lib/dates.sh` (`dt_from_iso` → `CIV`,
`dt_to_iso` → `DT`), and `net.exe` from `lib/net.sh` (`nt_net`,
`nt_win_cols`, `nt_win_val`); the `us_*` copies are gone. Verified:
old-vs-new equivalence 243/243 (users/ssh/ssl helpers on edge inputs,
including a rejected key in the fingerprint batch); frames 3,264 (quick
sweep) byte-identical before and after; live Debian 12 as op 81/81 and as
root 8/8, Alpine 20/20; Windows and macOS recording stubs 28/28 with
identical recorded commands.

**Decision: lone-folder `--list` degrades, it does not fail (invariant 6).**
A lone copy of this folder has no `lib/`; `run.sh` then defines
`[[ -n ${_XX_LIB_LOADED:-} ]] || name() { …; }` one-line stand-ins
(ignored by `check-theme.sh`) for `sk_ktype`, `sk_ksplit`, `sk_kshort`,
`sk_kweak`, `sk_fp_batch`, `dt_to_iso`, `dt_from_iso`, `nt_net`,
`nt_win_cols`, `nt_win_val`. Reduced output: no fingerprints or key sizes
(so no weak-RSA flag), expiry as `epoch+Nd`, Windows group members split
at spaces; one note on stderr. The TUI still needs `lib/`. Verified
(2026-12-03, Windows Git Bash): in the repo `--list` output identical
before/after the change (diff empty, rc 0); lone copy under `%TEMP%` rc 0,
same tables except the version (`dev`), the stderr note and one group
member line; stand-ins checked against the libs (`nt_win_val` on real
`net user` output identical; `sk_ksplit` with and without options);
`bash -n` and `./check-theme.sh` ok. Not run: the lone path on Linux/macOS
(the key stand-ins are only exercised there).

**Task 3 (2026-12-03):** `nt_win_cols` (`lib/net.sh`) no longer splits a
member longer than the 25-cell column (`net localgroup` prints one member
per line; `net user` packs names of at most 20 characters into 25-cell
columns whose full cells end in padding). The lone-copy stand-in is now an
`awk` one-liner with the same rule (it used to split at every space). Real
`net localgroup Users` / `net user` on this host and synthetic captures with
long and spaced names: library and stand-in agree on all 4. Frames 3,264
byte-identical before/after; Windows/macOS stub suite 28/28.

## Known limitations

- Windows: `net` output is parsed in English; account names with spaces
  split in group member lists; changes need an elevated Git Bash; `net user
/expires:` takes the system's date format (MM/DD/YYYY is sent).
- macOS: lock state and login history are not read (per-user `pwpolicy`,
  `log show` are too slow for the scan); actions verified with stubs only.
- BusyBox has no usermod/chage: shell/comment edits, rename, must-change and
  expiry are refused with a toast; locking offers to turn the keys off.
- The session-key guard needs a readable auth log; otherwise removing your
  own key over SSH asks for your account name.
- `L` (tail -f / journalctl -f), password prompts and `visudo` need a real
  terminal; LDAP/AD accounts are listed but belong to the directory.
