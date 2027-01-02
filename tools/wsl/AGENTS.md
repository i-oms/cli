# AGENTS.md: the `wsl` tool

The root [AGENTS.md](../../AGENTS.md) (working agreement, invariants,
verification, pitfalls) applies here.

## 5v. The `wsl` tool

Entry: `tools/wsl/run.sh` (`./cli.sh wsl`, or directly). Drawing number
`WSL-025`, `group=system`. Manages **WSL** on Windows: distros, their
`.vhdx` disks and their config. Flags: `--list`/`-l` (plain tables of the
three sheets; exit 0, 1 when `wsl.exe` is missing; off Windows it prints
"Windows only" and exits 0), `--help`/`-h` (header lines 5–20). No TTY →
`--list`. `--check [NAME]` (lib/check.sh; 3 off Windows): `.wslconfig` against
this PC, each distro's drive, its scheduled export. `--export-now NAME` is what
an export schedule starts. `run.sh` sources `watch.sh` (`ws_*`: limits, memory,
disk history, scheduled export). `--list` works from a lone copy of the folder: everything above the
"Job control" banner is library-free, with a `[[`-guarded one-line
`nt_nopc`. Env: `WSL_CONFIG` (the `.wslconfig` path), `WSL_FIXTURES=DIR`
(replay recorded output; implies Windows and turns every change off),
`WSL_STATE` (another `state/`, tests).

**Sources** (`scan_job`, one background job). `export WSL_UTF8=1` at the
top makes `wsl.exe` write UTF-8; the parsers still drop NULs (bash's
`read` does) and a UTF-16 BOM, so an older `wsl.exe` that ignores the
variable parses too. One batch of four parallel forks and one `wait`:
`wsl.exe -l -v` (state, version, `*` default; the header is skipped as
the first non-empty line, whatever its language), `wsl.exe -l --running
-q` (running names, locale-free), `wsl.exe --version` (line 1 and 2 values
after the last `: `), and `reg.exe query
HKCU\Software\Microsoft\Windows\CurrentVersion\Lxss /s` (per-GUID
`DistributionName`, `BasePath` with `\\?\` stripped, `VhdFileName`,
`Version`, `DefaultUid`, `Flags`, `DockerDesktopBuildNumber`; root
`DefaultDistribution`). Registry rows give paths, `-l -v` gives state and
adds a distro the registry read missed. Windows paths become Git Bash
(`/d/…`) or Cygwin (`/cygdrive/d/…`) form in bash (`w2u`, no `cygpath`).
Then `ls -ln` over every `.vhdx` and `df -kP` over their folders, in
parallel. `.wslconfig` is read in bash; `/etc/wsl.conf` is read only from
running distros (`wsl.exe -d NAME -e cat /etc/wsl.conf`, parallel), since
reading a stopped distro's files would start it. Record lines: `E`, `W`,
`D`, `Z`, `F`, `K`, `B` (`B|row|text`: the text is the rest of the line,
`|` included).

**Sheets** (`1`–`4`): distros (dot: running green, stopped dim, changing
yellow — Installing / Converting / Uninstalling; aux `v2`, `def` for the
default), disks (one row per WSL 2 distro: size on the host, drive letter;
yellow when that drive has under 10 % free), config (`.wslconfig`, then
one `wsl.conf · NAME` row per distro: present, absent or stopped = not
read), Kali (sheet 4, one Kali distro): the probe verdict, WSL version,
kex installed/version, running sessions, free space, and the ARM64 default /
root+user / firewall / reboot notes from `det_kali_fields`. Distros managed
by an app (Docker Desktop by the registry value or
the `docker-desktop*` name, `rancher-desktop*`, `podman-machine*`) carry a
`managed` field and a warning.

**Limits** (`ws_limits`, the `.wslconfig` row; also `--list`, `--json`,
`--check`). `memory`, `processors` and `swap` under `[wsl2]` against this PC
(`/proc/meminfo` of Git Bash, `NUMBER_OF_PROCESSORS`); without a value WSL's
default counts: half the memory, all processors, swap a quarter of the memory
rounded up to a GB. Named: a value that is no size or number, more than this PC
has, less than a quarter left for Windows, under 1 GB, a key outside `[wsl2]`,
and a running VM that still has other limits (its `MemTotal` differs by more
than the few percent its kernel keeps).

**Use per distro** (`WS_PROBE`, one `sh -c` in each **running** distro, no `$`
in it; a stopped one is never started). Memory is resident less shared of the
processes it can see (`/proc/*/statm`), not the VM's file cache. `df /` inside
gives the files; the `.vhdx` minus that is what `c` could free. Docker Desktop's
`../disk/docker_data.vhdx` shows as `data` and counts in the growth and
`--check` figure.

**Growth** (`state/disks.hist`: `DAY|KB|NAME`, one line per distro and day, a
year kept). Written by the screen, `--check` and nothing else; not in dry-run or
read-only mode. Shown from the second day, against the oldest line of the last
30 days.

**Scheduled export (`A`).** `lib/sched.sh`, tag `cli-toolbox-wsl-export-NAME`,
daily or weekly at a time, into a folder, keeping N. `state/export-NAME.conf`
(`dir|`, `keep|`, `every|`) runs only as confirmed (`ut_trust_*`). `export_now`
wants the distro registered, the folder there and room (110 % of the last
export, or of the whole `.vhdx` the first time), writes
`NAME-YYYYMMDD-HHMMSS.tar.part`, renames it, and only then deletes the oldest of
that exact name pattern beyond N; a `.part` goes when it is a day old. Result in
`.last`; `--check` warns on a failed, late, changed or unscheduled one. Distros
of an app (Docker Desktop) are refused: their data is not in the export.

**Detail graphs** (from the scan's `Z` / `F` rows, no extra fork): a
distro with a `.vhdx` gets a `drive` Meter (host drive used, free beside
it, amber under 10 % free). A disk row gets a `host drive · SIZE` section
with a `det_stack` (this `.vhdx` as a share, the rest in use, free) and
an `all disks` section, every `.vhdx` as `det_bars` on one scale with the
selected one in the accent. A config row draws each `[section]` as a
`det_sub` rule with its keys under it, comments dim; every line goes
through `ctl_clean` and is fitted to the pane. A Kali row adds the probe
verdict, kex installed/version, sessions, free space, and the
ARM64/root+user/firewall/reboot notes.

**Keys.** `Enter` open a shell (`wsl.exe -d NAME --cd ~`, through winpty
under mintty when present) / open the folder in Explorer (disks) / edit
(config) · `t` start (`wsl.exe -d NAME -e true`, a quick job; WSL stops
an idle distro again) or terminate (confirmed) · `D` set default (quick) ·
`K` `wsl --shutdown` (lists what is running, confirmed) · `E` export to
`DIR/NAME.tar`, written as `NAME.tar.part` and renamed after success,
never over an existing file · `A` export on a schedule, or stop that · `I` import a `.tar` / `.tar.gz`
(`pick_file`, name checked against `[A-Za-z0-9._-]`, install folder
default `%USERPROFILE%\WSL\NAME`, must be empty or new) · `c` compact
(elevated shell only, else a toast: `wsl --shutdown`, then `diskpart /s`
with `select vdisk` / `attach vdisk readonly` / `compact vdisk` /
`detach vdisk`; sizes before → after) · `d` unregister (the name typed;
says the disk and every file in it are deleted, names the managing app;
for Kali it also offers export first, then reports whether the folder is
gone, and offers to delete the cached `.wsl` images and that distro's
Windows Terminal profiles, each default No) ·
`e` edit (`.wslconfig` through `edit_file`; `wsl.conf` as root with the
distro's `nano` or `vi`, which starts it) · `v` view a config. Every
change runs through `run_shown` with the command shown as `wsl …`.

On the Kali sheet: `I` install Kali · `U` set its default user · `Enter`
create the first user · `w` open the Win-KeX GUI, or install
`kali-win-kex` when it is missing (confirmed; optional kali-linux-large
default No) · `W` uninstall (stops win/esm sessions,
apt remove, optional purge) · `p` add/update a Windows Terminal Win-KeX
profile for one mode (`wsl.exe -d NAME kex [--sl|--esm] --wtstart -s`, `--ip`
for ARM64 enhanced; a toast when no settings.json is found) · `P` remove this
tool's profiles (confirmed) · `S` Win-KeX sessions (start with sound,
start silent, reconnect with `--start-client`, stop, status of every mode,
kill, change password). `s` is the shared Settings key and never reaches
the tool. `S` is only offered when Kali is running and kex is installed;
stopped Kali says "start Kali to manage Win-KeX" and no kex says "install
Win-KeX first (w)".

**Win-KeX start** (`kali_kex_start`, from `w` and `S`): mode, sound, user
or root (second confirm; `-u root`, no sudo). It opens a window of its own,
`cmd.exe /c start "TITLE" wsl.exe -d NAME -u USER -e kex --MODE [-s] [--ip]
--wtstart`, so kex can ask for passwords and a live `wsl.exe` keeps the
distro up. `--wtstart` only knows display :1 and the user's password file,
so root (display :2) and reconnect run `sh -c "kex …; read _"` instead.
Starting enhanced mode restarts xrdp, so a running one is confirmed. ARM64
offers enhanced only (kex refuses the others) and adds `--ip`, also for the
password, which is stored per address. `kex --kill` returns its last
`pkill`'s code, so the tool probes again to judge it.

**Kali probe:** the default user is `wsl.conf` `[user] default`, else the
registry `DefaultUid` looked up in the distro's passwd (first run and
`--set-default-user` write only the registry). Sessions: window =
`Xtigervnc`, enhanced = `xrdp`, seamless = `xfce4-session` in the distro
plus `vcxsrv.exe` in the Windows task list. The probe script has no `$`:
`sh -c` would expand it.

**Verification log (2026-12-14, Windows 11 Git Bash, bash 5.3, WSL
2.7.3.0):** `bash -n`, `check-theme`, portability greps clean. `--list`
live (read-only against `docker-desktop`). Fixtures (UTF-16 LE with BOM,
CRLF, a base path with spaces, `\\?\` prefix, a distro only in `-l`, a
Converting state, a `wsl.conf` with `|` in values): tables and every
field as expected. Live on a throwaway `wsltest` (Alpine 3.21.3
minirootfs, SHA-256 checked), through the tool's own functions with
answers fed on stdin: import, start, set default and back, terminate (n,
then y), `wsl.conf` read once running, export (`.part` renamed; a second
export refused), compact refused without elevation, unregister refused on
a wrong name and done on the typed one. `docker-desktop` was never
changed. `handle_ev` driving: sheet switches, `not_here` toasts, search.
Frames: `check-frames.sh --quick wsl` 846 frames and `--full wsl`
14,872 frames, 0 failures.
K8/K9 2026-12-20: stub harness 79/79 (K8/K9 sections; form defaults, per-mode
commands, root sudo + decline, stopped/no-kex/non-Kali toasts, ARM64
default/--ip, `s` in details/legend); bash -n, check-theme
(275/24), check.sh --quick --no-frames 11 passed/4 skipped. Live
K8/K9/K16 runs still open.
K12 2026-12-21 (rework of the 2026-12-20 cut): `p` (`do_kali_wt_profile`)
writes one profile per mode, `P` (`do_kali_wt_remove`) removes them. The
GUIDs are the tool's own, one per mode (`wt_guid`), because Kali's
documented examples reuse one GUID for window and seamless. `P` also
removes the first cut's `{4d9e7f2a-…}` profile. settings.json is found at
the stable, preview or unpackaged path (learn.microsoft.com, "Settings JSON
file"). The edit is line-based and pure bash, with no forks
(`wt_strip`/`wt_scan`): it skips strings and `//` comments, refuses a
one-line list or a profile that does not sit on its own lines, keeps CRLF,
a missing final newline and a symlinked file, re-checks the result, backs
up as `settings.json.bak-<stamp>`, and writes in place. `icon` is added
only when `%USERPROFILE%\Pictures\icons\kali-menu.png` exists;
`startingDirectory` (`\\wsl$\NAME\home\USER`) only for a known non-root
user. Verified by a 35-assert fixture test (LF, CRLF with no final newline,
the legacy profile, a `//` comment with braces, an empty list, a minified
list refused; valid JSON each time; add is idempotent; removing everything
restores the original byte for byte), identical output on bash 3.2.57
(docker `bash:3.2`) and 5.3, and a dry run on a copy of a real 11-profile
settings.json (47 ms, valid, round trip byte-identical). Also: stub guard
test, bash -n, check-theme (275/24), check.sh --quick --no-frames 11
passed/4 skipped, check-frames --quick wsl 1386/0. Live check: open the
profile from Windows Terminal (K16).
K14 2026-12-20: `--list` gains a dedicated KALI section (verdict,
version, user, kex per candidate; `(none)` when no candidates); exit
codes unchanged; `./cli.sh wsl --list` exit 0 (`docker-desktop` KALI
`-`); lone-folder `--list` without `lib/` prints tables (exit 0);
bash -n, check-theme, check-frames --quick wsl 1386/0 all pass.
K15 2026-12-20: `kali-stopped` fixture (D_RUN=0, D_KALI=unknown -> row
"kali", detail "candidate (unconfirmed)", no `s` hint); quick sweep 1326
frames clean.
K15 2026-12-21: states `kali-kex` (window, seamless and enhanced sessions
all running), `kali-v1` (the `u` hint) and `kali-busy` (the scan spinner on
KALI) added. `kali` (running) joins the deep sweep, and the duplicate
`kali-stopped` in the full list is gone. check-frames --quick wsl: 1566
frames, 0 failures. --full wsl: 29678 frames, 0 failures (EXIT=0, run in
the background). Not covered: the install form, because the harness does
not render action screens, and clicking the 4th tab, because mouse hits
are not swept. Live K16 (real Kali/Win-KeX) still open.

K11 step 3 2026-12-21 (`kali_after_unregister`, after a successful
unregister of a Kali or Kali-candidate distro): reports the `BasePath`
folder as gone, left empty, or still holding files (up to 5 names, nothing
deleted). Offers to delete `*.wsl` / `*.wsl.part` and `SHA256SUMS` in the K6
cache (`kali_cache_dir`; other files stay). Offers to remove only the
Windows Terminal profiles whose commandline launches that distro (`wt_ours
FILE NAME`; another Kali's profiles stay), backed up via `wt_commit`. Both
prompts default No. `P` now shares `wt_ours` / `wt_drop_ours` / `wt_commit`.
Verified by an 11-assert stub test (non-Kali plain; a clean Kali; leftover
files reported and kept; images deleted and other files kept; profiles
removed with a backup; another distro's profile kept; declining keeps
everything; an empty folder; `P` still removes all), check-theme (275/24),
check.sh --quick --no-frames 11 passed/4 skipped, check-frames --quick wsl
clean. Live: the K16 throwaway uninstall.
K13 2026-12-21 (Install C): a Kali rootfs `.tar`/`.tar.gz` (Kali docs,
"Import rootfs": `wsl --import NAME DIR kali-linux-rolling-wsl-rootfs-amd64.tar.gz`)
imports through the generic `I` on DISTROS. Help reads "import .tar (Kali
rootfs too)". A `kali*` file is named `kali-linux` by default (the file's own
name when that is taken) and gets a note that it starts as root. Such an
import has no first-run prompt, so `Enter` on KALI (`do_kali_first_run`)
now offers `kali_add_user` when no uid >= 1000 user exists: it asks for a
name (`^[a-z_][a-z0-9_-]{0,31}$`), runs `adduser` as root in a TTY (the
password goes to Kali, never to the tool), runs `usermod -aG sudo`, then
`wsl --manage NAME --set-default-user` (listed by `wsl.exe --help` on WSL
2.7.3.0; Microsoft's basic-commands page still only shows the launcher's
`config --default-user`, which imports lack). Kali's own build-script
rootfs already holds a `kali` user, so the existing K7 path offers it as
the default. AppxBundle is left out: Kali documents only a self-signed
`Install.ps1` with no non-interactive options. Verified by a 10-assert
stub test (naming when the name is free or taken and for a non-Kali file;
empty, invalid and declined names; the adduser/usermod/default commands;
adduser failing stops the chain), bash -n, check-theme (275/24), check.sh
--quick --no-frames 11 passed/4 skipped, check-frames --quick wsl clean,
`--list` exit 0. Live: import a real rootfs in K16.

K17 2026-12-24 (Win-KeX GUI, `S` sessions, default user, session probe):
stub test 34/34 through `handle_ev` (every `w` / `S` / `W` command, root,
ARM64, declines, failed stop, kill, `s` still Settings, default user and
session parsing); `cmd.exe /c start` with the held `sh -c` form opened a
window with a TTY live on `docker-desktop`; check.sh --quick --no-frames 11
passed/4 skipped; check-frames --quick wsl 1566 frames, 0 failures;
`--list` and `--help` exit 0. No Kali on this host: a real Win-KeX desktop
is still K16.

Limits, use, growth, scheduled export 2027-01-02: fixtures for every limit
finding (CRLF, comments, other case, wrong section, running VM different) and the
history (old, foreign and broken lines); the live host read-only
(`docker-desktop`: VM memory, distro memory, files, data disk). The export with
`wsl.exe`, `schtasks.exe` and `reg.exe` replaced by shell functions: set up, dry
run, read-only, done, rotation that leaves foreign files alone, failed, no room,
distro gone, changed file, stop. bash 3.2.57 and 5.x; check-frames --quick wsl
1806 frames, 0 failures. Not run: a real scheduled `wsl --export`, a real Task
Scheduler entry.

**Known limitations.** A scheduled export runs as you, while you are signed in
(Task Scheduler's default); a missed time is skipped. WSL exports a running
distro as it is at that moment. Not run: a real TTY (mouse, truecolor, alt-screen
restore, the interactive shell and editor round trip, winpty under
mintty), `c` compact in an elevated shell, and the Explorer jump. K9 live
start/stop/reconnect/passwd not exercised headlessly (needs a real WSL/Kali
with Win-KeX); the stub harness bypasses the forms and PTY.
`reg.exe` prints in the ANSI code page, so a non-ASCII base path may
show garbled. Localized `wsl -l -v` state words are shown as they come
(running comes from `--running -q`, so the dot is right). Inside a WSL
distro the toolbox runs as Linux and says "Windows only". Jumping from a
disk to the disk tool waits for R4.

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. Disk size, free space on its drive, manager
and folder.
