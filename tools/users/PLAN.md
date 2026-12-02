# Users Manager — Work Plan

For the `users` tool (`tools/users/`), drawing number `USR-018`. Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1; shared rules in the root
[PLAN.md](../../PLAN.md) Task 1.

**Files:** `run.sh`, `tool.conf` (name=Users, desc=Users, groups, sudo
rights, SSH keys and logins), `settings.conf`, `PLAN.md`.

---

## Status at a glance

| # | Task | Status |
| --- | --- | --- |
| 1 | Build the users tool | queued |

## Goal

Server account administration: users and groups, sudo/admin rights, each
user's `authorized_keys`, password/lock state and expiry, recent logins and
failed attempts — with the guards needed to never lock out the operator.

## Backends

Linux (`getent passwd/group`, `useradd/usermod/userdel/gpasswd`, `chage
-l`, `passwd -S`, `lastlog`/`last`, `journalctl -u ssh*` or
`/var/log/auth.log` for failures; busybox `adduser/deluser` on Alpine),
macOS (`dscl . -list /Users UniqueID`, `dseditgroup`, `sysadminctl`;
read-mostly), Windows (`net user`, `net localgroup Administrators`; read
+ enable/disable with elevation).

## Sheets

| # | Sheet | Rows | Detail |
| --- | --- | --- | --- |
| 01 | USERS | human users (UID ≥ 1000 / 500 macOS) first, system accounts behind `p` | uid/gid, home, shell, groups, sudo (direct or via group), locked?, password age/expiry, last login, keys count |
| 02 | GROUPS | groups with member counts | members, gid |
| 03 | KEYS | `authorized_keys` of the selected user | type, fingerprint, comment, options (`from=`, `command=`), weak keys amber |
| 04 | LOGINS | recent logins and failed attempts (top sources) | |
| 05 | SUDO | `/etc/sudoers` + `/etc/sudoers.d/*` rules (read; `visudo -c` status) | |

## Keys

`i` new user (name validated, shell picker, home, groups, optional sudo,
optional SSH key paste), `e` edit (shell, groups, comment), `d` delete
(keep/remove home asked separately; refuses root, the current user, the
last sudo-capable user), `t` lock/unlock, `S` grant/revoke sudo (group
membership `sudo`/`wheel`/`admin`, or a `sudoers.d` drop-in validated with
`visudo -cf` before install), `K` add an authorized key (paste or from the
ssh tool's keys; validated with `ssh-keygen -lf`), `d` on KEYS remove a key,
`P` force password change at next login (`chage -d 0`), `v`, `r`, `/`.

## Advanced — lockout guards

- Never remove the operator's own sudo, last admin, or the key the current
  SSH session authenticated with (matched via `SSH_CONNECTION` + `auth.log`
  fingerprint when readable; otherwise a typed confirmation).
- `authorized_keys` writes keep perms (`700`/`600`, owner) and back up the
  file first.

## Steps

- [ ] 1. Linux read side (users, groups, sudo detection, keys, logins).
- [ ] 2. Actions with guards (create, edit, lock, sudo, keys, delete).
- [ ] 3. macOS + Windows read side and basic actions.
- [ ] 4. Verify + docs, clear task.

## How to verify

Debian and Alpine containers: create/edit/lock/sudo/keys/delete users,
guards against removing the last admin; an sshd container login to prove a
key added by the tool works; Windows `net user` read-only on this host;
frame sweep.

## Known limitations (expected)

LDAP/AD users are listed from `getent` but not editable; macOS and Windows
are read-mostly.

## Next step

Queued after `db` (last in the suite).
