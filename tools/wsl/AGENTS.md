# AGENTS.md: the `wsl` tool

The root [AGENTS.md](../../AGENTS.md) (working agreement, invariants,
verification, pitfalls) applies here.

## 5v. The `wsl` tool

Entry: `tools/wsl/run.sh` (`./cli.sh wsl`, or directly). Drawing number
`WSL-025`, `group=system`. Manages **WSL** on Windows: distros, their
`.vhdx` disks and their config. Flags: `--list`/`-l` (plain tables of the
three sheets; exit 0, 1 when `wsl.exe` is missing; off Windows it prints
"Windows only" and exits 0), `--help`/`-h` (header lines 5–20). No TTY →
`--list`. Both work from a lone copy of the folder: everything above the
"Job control" banner is library-free, with a `[[`-guarded one-line
`nt_nopc`. Env: `WSL_CONFIG` (the `.wslconfig` path), `WSL_FIXTURES=DIR`
(replay recorded output; implies Windows and turns every change off).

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
never over an existing file · `I` import a `.tar` / `.tar.gz`
(`pick_file`, name checked against `[A-Za-z0-9._-]`, install folder
default `%USERPROFILE%\WSL\NAME`, must be empty or new) · `c` compact
(elevated shell only, else a toast: `wsl --shutdown`, then `diskpart /s`
with `select vdisk` / `attach vdisk readonly` / `compact vdisk` /
`detach vdisk`; sizes before → after) · `d` unregister (the name typed;
says the disk and every file in it are deleted, names the managing app) ·
`e` edit (`.wslconfig` through `edit_file`; `wsl.conf` as root with the
distro's `nano` or `vi`, which starts it) · `v` view a config. Every
change runs through `run_shown` with the command shown as `wsl …`.

On the Kali sheet: `I` install Kali · `U` set its default user · `Enter`
create the first user · `w` install `kali-win-kex` (confirmed; optional
kali-linux-large default No) · `W` uninstall (stops win/esm sessions,
apt remove, optional purge) · `p` add/update a Windows Terminal Win-KeX
profile (optional, confirm-gated; backs up settings.json first; hidden with
a toast when Windows Terminal is absent) · `s` Win-KeX sessions (start with
sound, start silent, stop, reconnect with `--start-client`, change password,
per window/seamless/enhanced, as the Kali user or with a second root confirm
via sudo; ARM64 defaults to enhanced and adds `--ip`; `--stop` is shown,
the rest run in a TTY). `s` is only offered when Kali is running and kex
is installed; stopped Kali says "start Kali to manage Win-KeX" and no kex
says "install Win-KeX first (w)".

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
K12 2026-12-20: Windows Terminal Win-KeX profile (`do_kali_wt_profile`,
`KEY:p`, add/update + replace-by-GUID, backup-before-write, missing-WT
toast); bash -n clean, check-theme (275/24), check-frames --quick wsl
1386 frames/0 clean; insert/replace logic verified by fixture test.
K14 2026-12-20: `--list` gains a dedicated KALI section (verdict,
version, user, kex per candidate; `(none)` when no candidates); exit
codes unchanged; `./cli.sh wsl --list` exit 0 (`docker-desktop` KALI
`-`); lone-folder `--list` without `lib/` prints tables (exit 0);
bash -n, check-theme, check-frames --quick wsl 1386/0 all pass.
K15 2026-12-20: `kali-stopped` fixture (D_RUN=0, D_KALI=unknown -> row
"kali", detail "candidate (unconfirmed)", no `s` hint); quick sweep 1326
frames clean. Full sweep not run headlessly (geometry sweep exceeds the
available time budget here); needs a real terminal / longer run. Live
K16 (real Kali/Win-KeX) still open.

**Known limitations.** Not run: a real TTY (mouse, truecolor, alt-screen
restore, the interactive shell and editor round trip, winpty under
mintty), `c` compact in an elevated shell, and the Explorer jump. K9 live
start/stop/reconnect/passwd not exercised headlessly (needs a real WSL/Kali
with Win-KeX); the stub harness bypasses the forms and PTY.
`reg.exe` prints in the ANSI code page, so a non-ASCII base path may
show garbled. Localized `wsl -l -v` state words are shown as they come
(running comes from `--running -q`, so the dot is right). Inside a WSL
distro the toolbox runs as Linux and says "Windows only". Jumping from a
disk to the disk tool waits for R4.
