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
| K1  | Research spike: `.wsl` image + `kex` flags  | done — findings below |
| K2  | Kali detection in the scan                  | done 2026-12-20 |
| K3  | Sheet 04 KALI (shell, no new actions)       | done 2026-12-20 |
| K4  | Preflight doctor (read-only checks)         | done 2026-12-20 |
| K5  | Install A: `wsl --install kali-linux`       | done 2026-12-20 |
| K6  | Install B: `.wsl` download + `--from-file`  | done 2026-12-20 |
| K7  | First-run user creation + default user      | done 2026-12-20 (code + stubs); live K16 check open |
| K8  | Win-KeX install / uninstall                 | done 2026-12-20 (code + stubs); live check open |
| K9  | Win-KeX session management (win/sl/esm)     | done 2026-12-20 (code + stubs); live K16 + frame fixture (K15) open |
| K11 | Uninstall Kali (typed-name, verified)       | active |
| K12 | Windows Terminal Win-KeX profile (optional) | active |
| K13 | Install C: rootfs/AppxBundle import (later) | active |
| K14 | `--list` parity + lone-folder + fixtures    | active |
| K16 | Docs (AGENTS §5v, tools.md, CHANGELOG)      | active |

## Next step

K1 done 2026-12-20 (findings under "K1 findings" below). K2–K6 done
2026-12-20. K7 done 2026-12-20 in code: do_kali_first_run now falls back
to the single non-root /etc/passwd user when wsl.conf still says root, says
"press Enter again" when there is no candidate, advises U when several
exist, drops the Kali verdict and rescans when the probe is not Kali, and
the header/help carry the I/U/Enter keys. Verified by an 18-assert stub
harness, check-theme (ok), check-frames --quick wsl (1146 clean) and
check.sh --quick --no-frames (11 passed, 4 skipped). The plan's live K16
check (real install, user created, wsl.conf default matches) is still open.
K8 done 2026-12-20 in code: kali_refresh_probe (mktemp, `-u root`
   probe, `PV_OSVER`/`PV_KUSER`) and kali_ensure_running helpers;
   do_kali_kex_install (`w`) and do_kali_kex_uninstall (`W`) on sheet 3
   with guards, the space precheck, apt update/install kali-win-kex, the
   optional kali-linux-large (default No), session stops via run_shown,
   apt remove and the optional purge (second confirm); KEY:w/W, the
   sheet-3 hints, det_shell_keys(i kali) and a two-line help. Verified
   by a 40-assert stub harness, check-theme (ok), check-frames --quick
   wsl (1146 clean) and check.sh --quick --no-frames (11 passed, 4
   skipped). The live K8/K16 check (real install, `kex --help`, uninstall)
   is still open.

K9 done 2026-12-20 in code: do_kali_sessions (`s`) opens a mode/action/run-as
form (win/sl/esm, ARM64 default esm; start/start-off/stop/reconnect/passwd),
adds `-s` by default, `--start-client` for reconnect, `--passwd`, per-mode
`--stop` (non-root shown, root via sudo/run_tty), and `--ip` for esm on
ARM64 except stop/passwd; Kali refresh on open, stopped/no-kex/non-Kali
toasts, simultaneous root+user allowed and documented, firewall prompts
documented. Verified by a 79-assert stub harness, bash -n, check-theme
(275/24), check-frames --quick wsl (1146 clean before the K15 fixture; 1326 after)
and check.sh --quick
--no-frames (11 passed, 4 skipped). Live K9 start/stop/reconnect/passwd on
the throwaway Kali (K16) and the stopped-Kali frame fixture (K15) are still
open.

Next: K11 — Uninstall Kali (typed-name, verified).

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

#### K1 — Research spike (no code)

- **Files:** this file only (findings recorded under K1 below).
- **Steps:**
  1. Resolve the current `.wsl` image name/URL pattern and checksum
     source under `https://kali.download/wsl-images/current/` (HEAD
     requests only); record exact filenames for amd64/arm64.
  2. Confirm on Microsoft's current WSL docs: `--install --from-file
     <path>` requirements and whether `--pre-release` is needed on
     WSL 3.x; `--web-download` vs Store behaviour when the Store is
     signed-out/blocked; `--location` must be empty/new; `--name`
     validation rules.
  3. Confirm every `kex` flag used later from the three mode pages
     above (`--win/--sl/--esm`, `-s/--sound`, `--passwd`, `--stop`,
     `--start-client`, `--ip`, `--wtstart`, root forms) — anything not
     in the docs is not offered in the UI.
  4. Decide the `.wsl` cache directory (proposed:
     `%USERPROFILE%\WSL\.downloads\kali\`, beside the existing import
     default `%USERPROFILE%\WSL\NAME`) and the probe commands for K2
     (single in-distro batch: `/etc/os-release`, `id`, `command -v kex`,
     `dpkg-query -W kali-win-kex`, session `pgrep` checks).
- **Done when:** findings + chosen URL pattern, cache dir and probe
  batch are written under "K1 findings" below; no code changed.

#### K2 — Kali detection in the scan

- **Files:** `tools/wsl/run.sh` (`scan_job`, `scan_apply`, state arrays),
  `tools/wsl/frames.sh` (fixture fields later used by K15).
- **Steps:**
  1. Add a per-distro Kali verdict array (e.g. `D_KALI`:
     `yes|no|unknown`) + probe fields (OS `VERSION_ID`, default user,
     `kex` present/version, per-mode session state).
  2. Heuristic, in order: name matches `kali*` (case-insensitive via
     `nocasematch`, restored after) → candidate; if that distro is
     running, one parallel probe batch (`wsl.exe -d NAME -e …` style,
     like the `wsl.conf` reads) confirms `ID=kali` in `/etc/os-release`.
     Stopped candidate → `unknown`, shown as "Kali? (stopped)".
     Non-Kali names are never probed (no extra forks for Ubuntu etc.).
  3. New scan record type (e.g. `Y|name|osver|user|kexstate|…`) parsed
     in `scan_apply` like `D`/`K`; `|` in user-controlled text splits
     on the established rest-of-line rule where needed.
  4. Fixtures: recorded probe output replays identically under
     `WSL_FIXTURES` (UTF-16/BOM/CRLF handled by existing parsers).
- **Done when:** `--list` and the distros sheet flag a fixture
  `kali-linux` (v2, running) as Kali with version/user, a stopped one
  as unknown, and Ubuntu as not-Kali; `bash -n` clean.

#### K3 — Sheet 04 KALI (shell only)

- **Files:** `tools/wsl/run.sh` (state block, `build_list`/detail,
  `handle_ev`, help text), `frames.sh`.
- **Steps:**
  1. `SHEETS=4`, `SHEET_FULL=(DISTROS DISKS CONFIG KALI)`,
     `SHEET_ABBR=(DIST DISK CONF KALI)`, `SHEET_COUNTED`, `SEL_MEM` and
     `CNT` extended; header lines 5–20 updated (usage window!);
     mouse tab hit-tests follow the sheet layer — verify, don't assume.
  2. Rows: one per Kali-candidate distro (K2 verdict); when none
     exists, a single "No Kali distro — press I to install" state row
     (never an empty sheet). Detail pane reuses existing pieces: distro
     line (state/version/default), `.vhdx` drive Meter/`det_stack` from
     scan `Z`/`F` rows, then Kali version, default user, Win-KeX
     package + session states (or "start Kali to check").
  3. Keys in this task: only navigation/search/refresh + existing
     distro keys reused as-is (`t`, `D`, `E`, `c`, `d`, `e`, `v` act on
     the candidate distro). New Kali keys land in K5–K11.
  4. `SUBTITLE`, help box (`?`) and settings overlay copy updated;
     compact (<64×16) and tiny layouts checked via K15.
- **Done when:** `check-frames.sh --quick wsl` passes with KALI states;
     tab/mouse switching reaches sheet 4; no action key changes a
     distro yet.

#### K4 — Preflight doctor (read-only)

- **Files:** `tools/wsl/run.sh` (new `kali_preflight`, toast/detail text).
- **Steps:**
  1. Checks, cheapest first, all read-only: `wsl_win` + `wsl.exe`
     present; WSL version parsed (`WVER`); default version is 2
     (`wsl.exe --status` parse, fixture-safe); no existing distro with
     the target name (any install method — Kali docs: unregister
     first, never overwrite); free space on the target drive from scan
     `F` rows (warn under a K1-set threshold, never block silently);
     architecture (`PROCESSOR_ARCHITECTURE` → amd64/arm64 image pick).
  2. Failures render as a checklist in the detail pane / toast with the
     exact remedy command shown (`wsl --update`, DISM feature enable
     as administrator, reboot note) — the tool never runs elevated
     DISM/`--pre-release` updates itself in this task.
  3. Elevated-shell only actions (`c` compact) keep the existing toast.
- **Done when:** on this host (WSL 3.0.5.0, no Kali) preflight passes
     with amd64 noted; fixture with WSL 1 default shows the
     `wsl --set-version` remedy; nothing was executed to check.

#### K5 — Install A: `wsl --install kali-linux`

- **Files:** `tools/wsl/run.sh` (form + action, `handle_ev` key on
  sheet 04, e.g. `I` when no Kali exists).
- **Steps:**
  1. `form_*` prompt: distro name (default `kali-linux`, validated
     `[A-Za-z0-9._-]`, refused if `wsl -l` already lists it), install
     folder (empty/new, default from `--location` semantics — show the
     exact path the command will use), toggles: `--web-download`,
     `--no-launch`, version pinned `2`. Summary line shows the full
     `wsl.exe --install -d kali-linux …` command before confirming.
  2. Run via `run_shown` (progress visible, output kept on failure);
     long downloads go through the existing busy/spinner path, never
     a bare foreground wait with no feedback.
  3. On success: rescan (`quick` pattern), toast, and hand off to K7
     first-run creation. On failure: captured `wsl.exe` error shown,
     distro-name/folder left untouched (no half-registered cleanup
     magic — if a name now exists, say so and offer K11).
- **Done when:** fixture mode refuses to run but renders the exact
     command; live throwaway run (K16) installs a distro that appears
     in sheet 04 after rescan.

#### K6 — Install B: `.wsl` image download + `--from-file`

- **Files:** `tools/wsl/run.sh` (download job, checksum verify, cache).
- **Steps:**
  1. URL + checksum file from K1 findings; architecture picks the file.
  2. Download to `NAME.wsl.part` in the K1 cache dir, verify size and
     SHA-256 (parse the published sums file; mismatch = delete `.part`,
     hard stop, show both hashes), then rename into place — same
     `.part` discipline as `E` export.
  3. Confirm form (name/folder as K5) → `wsl.exe --install --from-file
     <path>` via `run_shown`. If WSL says a pre-release build is
     required: stop, show `wsl --update --pre-release` as a manual
     step with confirm — never run it silently.
  4. Post-install prompt: keep or delete the cached `.wsl` (default
     keep; K11 can remove it later). Re-runs reuse a verified cache
     instead of re-downloading.
- **Done when:** corrupted-checksum fixture stops before install;
     verified-cache fixture renders the `--from-file` command; live
     run in K16 installs from cache.

#### K7 — First-run user creation + default user

- **Files:** `tools/wsl/run.sh`.
- **Steps:**
  1. Detect uninitialized Kali: registry `DefaultUid` `0` with no
     probe user (running) or fresh-install flag from K5/K6 completion.
  2. Action launches the distro interactively (`run_tty wsl.exe -d
     NAME`, winpty under mintty like `do_shell`) so Kali's own
     "create default UNIX user / password" prompt owns the terminal;
     the tool sends no keystrokes and stores nothing.
  3. After exit: rescan; if a user now probes, offer "set as default"
     via `wsl.exe --manage NAME --set-default-user USER` (`run_shown`).
     Also expose "change default user" for an existing Kali (list
     users from the running probe; confirm type-to-accept like `d`).
- **Done when:** live K16 run creates user `kali`-equivalent on a
     throwaway install and `wsl.conf [user] default=` matches;
     fixture with `DefaultUid=0` shows the create-user action.

#### K8 — Win-KeX install / uninstall

- **Files:** `tools/wsl/run.sh`.
- **Steps:**
  1. Probe (K2 batch): `kali-win-kex` package state via `dpkg-query`.
  2. Install action (Kali must be running; starting it is explicit,
     confirmed): `run_tty`/`act_direct` sequence shown step by step —
     `sudo apt update`, `sudo apt install -y kali-win-kex` — with the
     distro's own `sudo` password prompt on screen. Space precheck from
     scan `F` rows before starting.
  3. Optional follow-up prompt (default No): `sudo apt install -y
     kali-linux-large` ("Kali with the lot", several GB — say so).
  4. Uninstall: confirm → stop all sessions (K9 `--stop` per mode) →
     `sudo apt remove -y kali-win-kex` (purge only on second confirm).
- **Done when:** live K16 run installs Win-KeX on the throwaway Kali
     and `kex --help` answers inside it; detail pane flips from
     "not installed" to the package version without a rescan fork
     outside `scan_job`.

#### K9 — Win-KeX session management

- **Files:** `tools/wsl/run.sh` (sheet-04 keys, shown commands).
- **Steps:**
  1. Start/stop/reconnect per mode, as Kali user and (second confirm)
     root: Win `kex --win`, SL `kex --sl`, ESM `kex --esm`; each with
     `-s` sound toggle (default on, per Kali docs examples). Root forms
     `sudo kex --win|--sl|--esm` run via `run_tty` handoff.
  2. ARM64 host (`PROCESSOR_ARCHITECTURE` arm64): ESM is the default
     and `--ip` is added automatically; detail text says why and warns
     the RDP password must be re-entered after reboot. On amd64 `--ip`
     is not offered.
  3. `… --passwd` per mode and `--start-client` reconnect actions hand
     off via `run_tty` (VNC/RDP prompts are Kali's/Win-KeX's, never
     collected by the tool). `--stop` per mode is a shown
     `wsl.exe -d NAME -e kex --win --stop`-style command.
  4. Status text from the K2 running-only probe (session processes);
     stopped Kali ⇒ "start Kali to manage Win-KeX". Simultaneous
     root+user sessions are allowed by Win-KeX — the UI warns, never
     blocks. First-launch Windows firewall prompts (VcXsrv/pulseaudio)
     are documented in the detail text; the tool never pre-allows them.
- **Done when:** each mode starts/stops on the live throwaway (K16),
     reconnect works after closing the client, and a stopped-Kali
     fixture shows no start keys armed.

#### K10 — Management extras

- **Files:** `tools/wsl/run.sh`.
- **Steps:**
  1. `u` on sheet 01: any WSL 1 distro (plan body says Kali candidate; its
     done-when says "a v1 fixture distro", so I propose all v1). Shows
     `wsl.exe --set-version NAME 2` with current→target, confirmed, background
     job with progress, then rescans.
  2. `m` on sheet 01: any distro. `wsl.exe --manage NAME --move <folder>`;
     target may be created when missing, otherwise must exist and be empty
     (never overwrites); a running distro is stopped through the existing `t`
     terminate confirm first; confirm shows source, destination and free
     space; background job with progress, then rescans.
  3. Untouched: `D` default, `t`, `E` export, `c` compact, `e`/`v` on
     `wsl.conf`.
  4. `--set-sparse`/`--resize` out of scope unless K3 says they are general
     distros keys.
- **Done when:** a v1 fixture shows `u` and a v2 one doesn't; the move form
     validates the target offline (missing created / non-empty refused).

#### K11 — Uninstall Kali

- **Files:** `tools/wsl/run.sh` (sheet-04 `d` path).
- **Steps:**
  1. Reuse the typed-name unregister guard; Kali-specific preamble:
     the `.vhdx` and every file in it are deleted, Win-KeX sessions
     inside die with it, and (Store installs) the Start-menu launcher
     may remain until the Store app is removed in Windows Settings —
     the tool never deletes Store registrations itself.
  2. Offer export-first (`E` flow to `NAME.tar`, `.part` discipline)
     before unregistering; declining continues to the typed confirm.
  3. After unregister: rescan verifies the name is gone; check the
     registry `BasePath` folder is gone too, and report (not-prune)
     leftovers. Optional prompts: delete cached `.wsl` (K6) and the
     K12 WT profile, each default No.
- **Done when:** wrong typed name refuses (existing behaviour); live
     K16 uninstall of the throwaway leaves no distro, no folder, and
     `docker-desktop` untouched.

#### K12 — Windows Terminal Win-KeX profile (optional, flag-gated)

- **Files:** `tools/wsl/run.sh`; writes only `%LOCALAPPDATA%\…\
  Packages\Microsoft.WindowsTerminal…\settings.json` after backup.
- **Steps:**
  1. Skip entirely when WT settings are absent. Back up `settings.json`
     beside it (timestamped) before any edit; parse-don't-execute —
     edit via the same line-based discipline as config writes, never
     `jq`/python (invariant 7).
  2. Add/update one profile from Kali's documented JSON (`wsl -d
     kali-linux kex --wtstart -s`, `--sl`/`--esm` variants), preserving
     the documented GUIDs; icon/`startingDirectory` (`//wsl$/kali-linux/
     home/<user>`) only when the K1 probe saw the icon path — else the
     basic form.
  3. Removal mirrors the add (backup first, confirm); K11 prompts.
- **Done when:** fixture WT settings gain exactly one profile and keep
     all other profiles byte-identical outside the edit; no WT ⇒
     action hidden with a toast saying why. Deferrable without
     blocking K5–K11.

#### K13 — Install C (later): rootfs / AppxBundle import

- **Files:** `tools/wsl/run.sh` (existing `I` import path).
- **Steps:** when scheduled: accept Kali rootfs `.tar.gz` in the
  existing import form (name prefilled `kali-linux`, folder rules
  unchanged), note the first-run root shell difference (Kali docs:
  imported rootfs starts as root) in the confirm text, and re-check
  K7 detection for `DefaultUid`. AppxBundle/`Install.ps1` handling
  only if K1 finds a supported non-interactive path.
- **Done when:** scheduled separately. Until then the import form's
  help text notes Kali rootfs works via the generic import.

#### K14 — `--list` parity, lone-folder, fixtures-off

- **Files:** `tools/wsl/run.sh` (library-free region above the
  "Job control" banner — invariant 6).
- **Steps:**
  1. `--list` gains a Kali section (candidate distros, verdict,
     version/user/kex when probed); exit codes unchanged (0, or 1 when
     `wsl.exe` missing; 0 "Windows only" elsewhere).
  2. Everything non-interactive works from a lone copy of the folder:
     probes degrade to `unknown`, install actions refuse with the
     existing "needs lib/…" style message; `nt_nopc`-style one-line
     fallbacks (`[[`-guarded) for any new helper the list path needs.
  3. `WSL_FIXTURES` replays every new record; no fixture path runs
     `wsl.exe`, `curl`, `apt` or `kex`.
- **Done when:** `./cli.sh wsl --list` on this host shows "no Kali"
     today; fixture replay shows all K2/K3 states; lone-folder copy
     in a scratch dir still prints tables.

#### K15 — Frame fixtures + geometry sweep

- **Files:** `tools/wsl/frames.sh`.
- **Steps:**
  1. States: `kali-absent`, `kali-stopped`, `kali-running`, `kali-kex`
     (per-mode session glyphs), `kali-v1`, `kali-install-form`,
     `kali-downloading` (busy), plus existing states rechecked at
     `SHEETS=4`.
  2. `frames_deep` gains `kali-running` (40–200 × 8–50 sweep).
  3. Mouse: tab-click hit row for the 4th tab at compact sizes.
- **Done when:** `check-frames.sh --quick wsl` and `--full wsl` pass
     with 0 failures; divider column holds on every Kali frame.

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
