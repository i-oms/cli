## 5zf. The apps tool (`tools/apps/`)

Programs kept running by **pm2** or **supervisord**, plus the masters of **gunicorn**,
**uwsgi** and **puma** by the shape of their processes (read-only). A sheet tool (APPS,
LOGS, CONFIG, STARTUP); the row model and the scan lines are in [PLAN.md](PLAN.md).

**Looking never starts pm2.** Every pm2 command, even `pm2 --version`, starts the daemon
and creates `~/.pm2`. A daemon is found in the process list by its title
(`PM2 v7.1.4: God Daemon (/root/.pm2)`), or by `pm2.pid` in our own folder, and only then
`pm2 jlist` is asked. The version comes from the title. Without a daemon the saved
list (`dump.pm2`) is read as a file. For root also the lists of the other users in
`/etc/passwd`. **A title is only text**: the folder in it must belong to the owner of the
process, only our own process is our daemon, and without `rpc.sock` in the folder nothing is asked.
Files of a manager are read by `ap_cat`: regular files only, 16 MB, 10 seconds, as the user they belong to.

**Secrets.** `pm2 jlist` and `dump.pm2` hold the whole environment of every app, at
several depths and under any key. `JL_AWK` reads them in the pipe with a fixed list of keys
by depth; everything else is never stored. Command lines go through `act_mask` before
`scan_job` prints them (its output is a temporary file). No here-document or here-string
with unmasked text: old bash writes those to disk. Never use `pm2 describe`, `pm2 env` or
`pm2 prettylist`. `v` and the diffs go through `HIDE_AWK`: `environment=`, `password=`,
every `env…` and `args` key and comments; in an ecosystem file (JavaScript, JSON, YAML) every
text and number that is not the value of a key in its list `OKK`, so a secret in a variable or
a YAML anchor is hidden too. `hide()` (`ARGS_AWK`) hides `NAME=value` and `-pPASSWORD` in command lines. What the programs print goes through
`mask_lines`: supervisord and node quote the line they cannot read. The editor (`e`) shows the
file as it is, from a 0600 copy below `BG_DIR`, removed before the screen waits and by every
exit. `scan_job` lets no control character out (C1 ones, `\302\200`-`\302\237`, neither); `mask_lines` and
`conf_text` do the same on the action screen. Backups are 0600 in `tools/apps/backups/`
(git-ignored), one folder per config folder.

**Whose program runs.** A manager is asked as its own user (`runuser`, `sudo -u`, `su`)
with a clean environment, never as root for somebody else: the user chose the program and
its plugins. **It has no terminal**: `SESS_SH` starts it in a session of its own (`setsid`, on macOS
`/usr/bin/perl`) with `/dev/null` as input, and root does that before it becomes the user; a program on root's
terminal could read root's keys. Without both it is not asked, and the row says so. supervisorctl is first tried as ourselves (its socket may be open to a group).
`S` scans through `sudo -n`, which has to allow root: root is what starts the session.

**Whose folder.** `conf_ours` comes before every edit, new file, delete and restore: a config of a manager that
runs as somebody else is edited as that user, and `wf_may` (lib/files.sh) decides the rest and says why not. As
root every link and folder on the way must belong to root and be writable by nobody else; the file itself may be
anybody's. A file we can write ourselves is written without sudo.

**States.** pm2: `looping` = it restarted `APPS_RESTARTS` times (5) or more, the last one by pm2
itself (`pm_uptime` more than a second after `created_at`; by hand they are equal) and is up less than 10
minutes; `saved` = only in the list. supervisor: by the text, since `status` exits 3 when one program
is down and `start` exits 0 for a program that dies a second later. After a start or restart
the state is read again after two seconds, and that decides the exit code; `starting` is waited for (12
seconds) and is no failure. A new program with `autostart=false` is loaded, then started.

**Names.** `all`, `-x`, anything with `/`, with `.json`, `.yml` or `.config.js` in it, and what JavaScript
reads as a number (`1e0`) mean something else to pm2: such an app is refused, and so is a name with `?` or `!`,
which may stand for something not printed. `pm2 start` gets the numbers of a name with a dot, since it would look for a file.
A supervisor program `all` is addressed as `all:all`; `update all` cannot be, so it is neither loaded nor deleted.
`start` / `restart` of one saved app is refused on the command line when more are saved (`pm2 resurrect`
starts them all). A script path with a blank is refused in the form, since pm2 hands it to a shell.
Ports: in cluster mode the daemon owns the socket, so a port belongs to an app only when
it is the one cluster app.

**supervisor files.** Order: unchanged since the scan → the diff → backup → write → `reread`.
An error puts the file back. Then what `update` will do to each group, a yes, and `update` with only those
names: the groups of this file (`OWN`, also when they waited already) and what is newly waiting; what else waited
stays alone. Each process is compared with its state just before: one that ran and is down after it puts the file back and
`update` runs again; one that was down already does not. A second `reread` must have nothing left for these
groups, else the result is "saved, not applied". When the toolbox runs inside one of them, its name is asked instead of a yes, and
nothing is undone afterwards. `d` cuts the section out (refused when there is none), and removes the file when nothing is left and
supervisord no longer has the program; a member of a `[group:x]` is refused. A change in `[supervisord]` needs a
restart of its service, which this tool does not do.

**Stopped half-way.** From `conf_change` to `conf_settle` a TERM or HUP runs `conf_abort`: the old file goes back (a new one goes),
supervisord reads it, and groups already updated are updated again; an action from a script then ends with 143 or 129.
A deleted file comes back with its mode and owner (`wf_open` + `wf_put`). What is rewritten is read with
`wf_get`, so an unreadable file never counts as empty. When the file changed while the editor was open, the edited text is kept as a backup.

**Ecosystem files** are programs: read as text, `node --check` before pm2 gets them, run only by
`pm2 startOrReload` after a yes (which keeps the number of processes of a running app). Which apps a file names is not
known, so when the toolbox runs inside any app of that pm2, that name is asked. The form for a new app takes
no script that pm2 would read as such a file.

**Boot.** The pm2 hook is the unit with `Environment=PM2_HOME=<folder>` whatever its name; `A` runs
`pm2 startup` once, later `systemctl enable` / `disable` (rc-update on OpenRC). Never `pm2 unstartup`:
it stops every app first. OpenRC has one pm2 script, for one user and always `~user/.pm2`: known by its `user=`
(or `PM2_USER` in `conf.d`), and not replaced when it is somebody else's. A folder or program path with characters beyond
letters, digits and `_ . / @ + -` is refused: it would end up in a script root runs. The saved list is compared by name, script, folder, arguments and count.

**Verbs** (exit codes as everywhere): `start` `stop` `restart` `reload` `flush` `delete` APP, `scale` APP N,
`save` [USER]. `pm2:web`, `supervisor:web` or `pm2@bob:web` when a name is there twice. `--check`:
see docs/guide.md. `--list` always exits 0.

**Jump** (`O`): ports for an app that listens, proc for another app server, logs, services.

**Limits.** Windows: only our own pm2 (no supervisord, no app servers, no other users, no boot hook).
A second cluster app hides whose port is whose. `include` lines of supervisor are followed once, as
supervisor does. Only ecosystem files in the folder of an app are found. The saved list says
nothing about changed environment values. Container apps are seen as processes only.

**Verified** (2026-12-31): Debian 12 container with node 22, pm2 7.1.4, supervisor 4.2.5, gunicorn, uwsgi
and puma 5.6: every verb, and through tmux new app (both), edit (accepted, refused, does not start),
delete, restore, scale, boot hook, `S` as another user; planted secrets in no output, log or temporary file; a
user without pm2 has no `~/.pm2` after four scans; another user's pm2 that opens `/dev/tty` (with setsid, perl, runuser,
sudo and su), a false daemon title, pipes as `dump.pm2` and config, links planted beside a config; TERM and HUP at each step
of a change; `i` `A` `x` `c` `U` in dry-run and read-only mode. Recorded output under bash 3.2 with busybox awk. The
boot hook with the real `pm2 startup` but a stand-in for `systemctl`. Not run: systemd for real, macOS.
Alpine 3 (busybox ps and awk) with real pm2, supervisor and OpenRC: list, stop, start, restart, boot hook on.
