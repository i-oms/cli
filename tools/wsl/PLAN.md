# WSL Manager — Work Plan

For the `wsl` tool inside this toolbox (`tools/wsl/`). Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1: add a task here before
touching the tool, mark steps as they land, and clear finished tasks
(invariant 13). The project task is R12 in [../../PLAN.md](../../PLAN.md);
the frame comes from the sheet layer in `lib/tui.sh` (DESIGN.md §5 "Sheet
tools"), smallest reference `tools/nginx/run.sh`.

**Files** (all in this folder)

| File            | Role                                                      |
| ---------------- | --------------------------------------------------------- |
| `run.sh`         | The TUI (`./cli.sh wsl`), `--list`, `--help`               |
| `tool.conf`      | Module metadata: name, description, entry, `group=system` |
| `frames.sh`      | Frame fixtures for `check-frames.sh`                      |
| `settings.conf`  | UI preferences (created on first change, git-ignored)     |
| `PLAN.md`        | This file                                                 |

No new files are planned: Kali support lives in `run.sh` + `frames.sh`
(sheet 04), unless K1 proves a helper belongs in `lib/` beside `lib/tui.sh`
(invariant 3 — propose that separately, never paste a second copy).

---

## Status at a glance

| #   | Task                                        | Status |
| --- | ------------------------------------------- | ------ |
| K16 | Docs (AGENTS §5v, tools.md, CHANGELOG)      | active |

## Next step

K1–K15 are done in code; their verification is in `tools/wsl/AGENTS.md`
§5v. Next: **K16 live run (owner, real terminal)** — the checks listed in
K16 step 3, on a throwaway name first. `docker-desktop` must stay unchanged
(`wsl -l -v` before and after).

One live run in a real terminal (cannot be done headlessly) stays open
from before: Windows Terminal and Git Bash (mintty, with and without
winpty). Check mouse and tab clicks, `Enter` into a distro shell and
`exit` back to the TUI, `e` on `.wslconfig` and on a running distro's
`wsl.conf`, `c` compact in an elevated Git Bash on a throwaway distro,
`Enter` on a disk (Explorer), and resize between full and compact.

---

## Task: Kali Linux + Win-KeX in WSL (approved 2026-12-20)

**Goal:** from the `wsl` tool, a Windows user can install Kali Linux into
WSL 2, create its first user, install and run Win-KeX (window, seamless
and enhanced-session modes), manage the distro, and cleanly uninstall —
without leaving the toolbox or touching other distros.

**Scope:** extend `tools/wsl` with sheet 04 `KALI`. Install methods A
(`wsl --install kali-linux`) and B (Kali `.wsl` image). Win-KeX full
lifecycle. Install C (rootfs/AppxBundle import) is K13, later.

**Out of scope:** a separate `kali` tool; silently elevating, rebooting,
or running `wsl --update --pre-release`; collecting or storing any Kali,
VNC or RDP password; bypassing Windows firewall / VcXsrv first-launch
prompts; touching `docker-desktop` or any managed distro.

### Decisions (owner-approved 2026-12-20)

- **Placement:** sheet 04 in the existing `wsl` tool (drawing `WSL-025`
  unchanged), not a new tool — reuses the distro scan, registry parsing,
  typed-name `d` unregister, `E` export / `I` import / `c` compact and
  the `managed`-distro warnings. A new folder would duplicate all of it.
- **Install methods:** A + B in this milestone; C later (K13) by reusing
  the existing `I` import key.
- **Win-KeX:** full lifecycle — install/uninstall `kali-win-kex`,
  start/stop/reconnect all three modes for the Kali user and root,
  sound toggle, interactive password handoff. `kali-linux-large` and
  the Windows Terminal profile (K12) are separate, confirm-gated extras.
- **No stored secrets:** Kali login, `sudo` inside Kali, VNC (`kex
  --passwd`, Win) and RDP/ESM passwords are always typed inside the
  distro/Win-KeX prompt via `run_tty`. The tool shows commands
  (`run_shown`) but never reads, echoes to a file, or saves a password.
- **Never start a stopped distro to probe it** (existing rule for
  `wsl.conf`, applied to Kali too): OS release, default user detail and
  Win-KeX status are read only while Kali runs; a stopped Kali shows
  "stopped — start to check". Probes run in `scan_job` (background),
  never on the render path (invariant 8: fork-free frames).
- **Names are data, not trust:** distro names from `wsl -l -v` / registry
  still pass the existing `[A-Za-z0-9._-]`-style guards before any
  command is built; every action echoes the exact `wsl …` command.
- **`WSL_FIXTURES` turns every change off** (existing rule extended):
  fixture replay can display/install-plan but never runs `wsl.exe`,
  `apt`, `curl` or `kex`.

### Sources (fetched 2026-12-20)

- Kali WSL preparations — <https://www.kali.org/docs/wsl/wsl-preparations/>
  (page updated 2025-Jun-18): modern 2025 `.wsl` architecture
  (`wsl --update --pre-release`, images at `kali.download/wsl-images/`,
  or `wsl --install kali-linux`); WSL 1→2 upgrade
  (`wsl --set-version kali-linux 2`); Store / helper-script / rootfs /
  AppxBundle installs; "do NOT overwrite install methods — unregister
  first"; troubleshooting checklist (arch, Windows build, virtualization,
  `VirtualMachinePlatform`, kernel, `wsl --status`/`--version`).
- Win-KeX overview — <https://www.kali.org/docs/wsl/win-kex/>:
  `sudo apt update && sudo apt install -y kali-win-kex`; modes
  `kex --win -s`, `kex --sl -s`, `kex --esm --ip -s` (ARM); optional
  `kali-linux-large`; Windows Terminal profile JSON examples.
- Window mode — <https://www.kali.org/docs/wsl/win-kex-win/>:
  TigerVNC, `kex` = `kex --win`, root via `sudo kex --win`,
  `kex --win --passwd`, `--win --start-client`, `--win --stop`, F8 menu,
  multiscreen notes.
- Seamless mode — <https://www.kali.org/docs/wsl/win-kex-sl/>:
  VcXsrv (needs VC++ 2015 redistributable `vcredist140`), `kex --sl`,
  sound `--sound`/`-s`, `kex --sl --stop`, first-launch firewall prompt
  ("Public networks") is the user's to answer.
- Enhanced Session Mode — <https://www.kali.org/docs/wsl/win-kex-esm/>:
  xrdp + native RDP client, only mode on ARM, `kex --esm --sound`,
  `--esm --ip` ARM workaround (password re-entry after reboot),
  `kex --esm --passwd`, `--esm --start-client`, `--esm --stop`,
  root via `sudo kex --esm`.
- Host probe (read-only, 2026-12-20): `wsl.exe --version` = WSL 3.0.5.0,
  kernel 6.18.58.1-1, Windows 10.0.26200.10250; `wsl.exe -l -v` shows
  only `docker-desktop` (stopped, v2, default). No Kali installed yet.
  `wsl.exe --help` confirms `--install --from-file/--location/--name/
  --version/--no-launch/--web-download/--fixed-vhd/--vhd-size` and
  `--manage --move/--set-sparse/--set-default-user/--resize/--compact`.

### Tasks

#### K16 — Docs + final verification

- **Files:** `tools/wsl/AGENTS.md` (§5v), `tools/wsl/run.sh` header
  (lines 5–20), `docs/tools.md` (wsl section), `CHANGELOG.md`
  ([Unreleased]), root `AGENTS.md` §5v pointer only if the contract
  summary changed. `README.md` only if the tool count/blurb changes
  (it should not).
- **Steps:**
  1. §5v: sheet 04 contract (detection rule, probe-only-when-running,
     install A/B commands, Win-KeX keys, guards, env, verification log
     with dates/host WSL version, known limitations incl. TTY items).
  2. Header keys block stays inside lines 5–20; `--help` output ≥5
     lines, exit 0.
  3. Live verification on a throwaway name first (import a small Kali
     rootfs or install A under a `--name` test distro): install →
     first-run user → Win-KeX install → Win/SL/ESM start+stop →
     export offer → typed unregister → folder gone. Only then one
     real `kali-linux` install/uninstall cycle. `docker-desktop`
     never changed (before/after `wsl -l -v` diff recorded).
     Carried over from K7–K9 and K12: the first user exists and
     `wsl.conf` names it as the default (`U`); `kex --help` answers
     after `w`, and `W` removes it again; Win-KeX reconnect and
     `--passwd`; the `p` profile opens from Windows Terminal and `P`
     removes it; a Kali rootfs imported with `I` (named `kali-linux`) and
     its first user created from `Enter` (adduser, sudo, default user).
     After the typed unregister: the folder report, then the prompts to
     delete the cached `.wsl` images and that distro's WT profiles.
- **Done when:** exact commands under "Verification" pass and results
  are recorded in §5v; remaining TTY-only checks listed for the owner.

### Verification (exact commands, run per task + finally in K16)

```sh
bash -n tools/wsl/run.sh tools/wsl/frames.sh
./check-theme.sh
./check.sh --quick --no-frames
./check-frames.sh --quick wsl
./check-frames.sh --full wsl
./cli.sh wsl --help          # exit 0, >= 5 lines
./cli.sh wsl --list          # exit 0; 1 only when wsl.exe missing
WSL_FIXTURES=<dir> ./cli.sh wsl --list   # replay; must run no wsl.exe/apt/curl
```

Portability (both must print nothing; `check.sh` runs them):

```sh
grep -nE '\$\{[A-Za-z_][A-Za-z0-9_]*(,,|\^\^)\}|declare -A|mapfile|readarray|local -n|\[\[ -v |-t [0-9]+\.[0-9]' cli.sh bootstrap.sh check*.sh lib/*.sh tools/*/run.sh
grep -l $'\r' cli.sh bootstrap.sh check*.sh lib/*.sh tools/*/run.sh .gitattributes .github/workflows/*.yml
```

Also run as `bash tools/wsl/run.sh --list` (executable-bit fallback).
Latest results: K1 2026-12-20 (research only, see K1 findings). K2
2026-12-20: `bash -n` clean; fixture replay (`WSL_FIXTURES` scratch set,
deleted after) — running `kali-linux` → `yes 2026.3`, stopped `kali-old`
→ `?`, Ubuntu → `-`, Kali detail pane shows version/user/win-kex/sessions;
live `--list` on this host exit 0 (`docker-desktop` KALI `-`);
`check-theme.sh` ok (275 shared funcs); `check-frames.sh --quick wsl`
1086 frames, 0 failures. Probe session patterns (`Xvnc`/`xrdp`/`xfce4`)
are best-effort until the live K16 run. macOS/Linux + real TTY unverified.
K3 2026-12-20: `bash -n` clean; `--help` exit 0 (header window intact,
sheet 04 line added); sheet-04 renders verified by sourcing (candidate
detail + no-Kali heading row/detail); `handle_ev` TAB×3 reaches sheet 3,
`KEY:D` under fixtures toasts without executing; `check-theme` ok;
`check-frames --quick wsl` 1146 frames, 0 failures. Mouse tab clicks and
real TTY unverified (headless host).
K4 2026-12-20: `bash -n` clean; doctor rendered by sourcing — all-ok
case (WSL 3.0.5.0-class fixture, amd64, name free, space ok) and
WSL-1-default fixture (✗ + `wsl --set-default-version 2` /
`wsl --set-version` remedies); live scan now yields `WSL_DEFVER=2`,
`PF_FREE`/`PF_TOT` from the config-folder df; `check-theme` ok;
`check-frames --quick wsl` 1146 frames 0 failures; live `--list` exit 0.
Nothing executed to check (scan forks only: `--status` + `df`).
K5 2026-12-20: `bash -n` clean; stub-driven paths verified — form live
note + summary print the exact `wsl.exe --install -d kali-linux --name …
--location … --version 2` command; `--no-launch` (default) runs via
`run_shown`, launch+`--web-download` via `run_tty` (first-run prompt
must not be captured); `WSL_FIXTURES` refuses before the form opens;
`check-theme` ok; `check-frames --quick wsl` 1146/0. Live install is
K16 (throwaway name first). Note: K5's launch toggle runs the first-run
creation itself; K7 detection/hand-off covers the `--no-launch` path.
K6 2026-12-20: install form gained method pick (`store` / `.wsl file`,
irrelevant fields hidden via `form_off`); method B fetches
`kali.download/wsl-images/current/SHA256SUMS`, strict-validates hash +
filename patterns, reuses a hash-verified cache hit or downloads via
`run_shown curl` to `.part`, verifies SHA-256 (mismatch deletes the
part, shows both hashes, stops), renames into
`%USERPROFILE%\WSL\.downloads\kali\`, then installs via
`wsl --install --from-file …` with K5's summary/confirm/launch handling
and a keep-or-delete cache prompt (default keep); `--from-file`
failure prints the manual `wsl --update --pre-release` hint, never runs
it. Stub-verified: corrupt sums stop before install (part deleted),
verified cache renders the exact `--from-file` command, method A
unchanged; `bash -n`/theme/frames (1146/0) pass. Live download at K16.

### K1 findings (2026-12-20, research only — nothing downloaded/installed)

- **`.wsl` images:** `https://kali.download/wsl-images/current/` holds
  `kali-linux-<VER>-wsl-rootfs-<amd64|arm64>.wsl` + `SHA256SUMS`.
  Current at probe time: `2026.3` (amd64 240.3 MiB, arm64 237.4 MiB,
  2026-Oct-24; sums file 2026-Oct-25). **Never hardcode the version:**
  K6 fetches `SHA256SUMS` (standard `<hash>  <filename>` lines, both
  arches, 210 B today), picks the host-arch line, verifies the
  download against it, and derives the URL from the filename. Arch
  from `PROCESSOR_ARCHITECTURE` (AMD64→amd64, ARM64→arm64).
- **Install A name confirmed:** `wsl.exe -l -o` on this host lists
  `kali-linux` ("Kali Linux Rolling"). MS Learn basic-commands
  (updated 2026-06-02) confirms `--web-download` = online source
  instead of the Store, plus `--location`/`--no-launch`; `--name` is
  in `wsl.exe --help` on this host. Name/folder validation reuses the
  existing import guards (`[A-Za-z0-9._-]`, empty-or-new folder).
- **`--from-file`:** MS Learn "Build a custom distro" — a `.wsl` file
  is a tar with a `.wsl` extension, installed via
  `wsl --install --from-file <path>` (composes with `--name` /
  `--location`). Kali's `--pre-release` note dates from Nov 2024;
  this host runs GA WSL 3.0.5.0, so K6 assumes GA works but keeps the
  graceful path: if `wsl.exe` refuses, show `wsl --update
  --pre-release` as a manual, confirmed step — never run it silently.
  Definitive check is the live K16 run.
- **`kex` flags (only these will be offered):** modes `--win`
  (default; bare `kex` = Win), `--sl`, `--esm`; `-s`/`--sound`;
  `--passwd` (per mode); `--stop` (per mode); `--start-client`;
  `--ip` (ARM ESM only); `--wtstart` (Windows Terminal launches, K12).
  Root forms are `sudo kex …` inside Kali. Packages:
  `kali-win-kex` (required), `kali-linux-large` (optional, K8 prompt).
  Sources: the three mode pages + overview fetched 2026-12-20.
- **Cache dir decided:** `%USERPROFILE%\WSL\.downloads\kali\`
  (beside the import default `%USERPROFILE%\WSL\NAME`), holding the
  versioned `.wsl` file after checksum verification (`.part` during
  download, K6). K11's delete prompt targets this dir only.
- **Probe batch (K2, one fork per running candidate, `-u root`):**
  `wsl.exe -d NAME -u root -e sh -c` printing marker sections
  `@@OS@@` (`cat /etc/os-release`), `@@CONF@@` (`cat /etc/wsl.conf`),
  `@@ID@@` (`id -un; id -u`), `@@KEX@@` (`command -v kex` +
  `dpkg-query -W kali-win-kex`), `@@SESS@@` (best-effort `pgrep`
  for `Xvnc`/`xrdp`/`xfce4-session`). Root-user probe works before
  first-run user creation and needs no `sudo`. Session detection is
  best-effort — the UI must tolerate `unknown` and K16 verifies the
  patterns live. Batch joins the existing parallel `wsl.conf` reads
  in `scan_job`; stopped candidates are never probed or started.

## Design

The tool's contract (sources, sheets, keys, guards, env overrides) and its
verification log are in [AGENTS.md](AGENTS.md) (§5v).

## Known limitations

- Not verified: a real TTY (mouse, truecolor, alt-screen restore).
- Inside a WSL distro the toolbox runs as Linux and says "Windows only",
  even though `wsl.exe` may be reachable through interop.
- Kali/Win-KeX not implemented yet (this plan, 2026-12-20). Live
  items that cannot be verified headlessly: first-run user creation,
  `kex` VNC/RDP password prompts, VcXsrv/pulseaudio firewall prompts,
  ESM `--ip` password re-entry after reboot, and a real multi-GB
  download/install/uninstall cycle (K16, throwaway distro first).
