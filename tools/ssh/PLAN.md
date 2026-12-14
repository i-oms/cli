# SSH Manager — Work Plan

For the `ssh` tool (`tools/ssh/`), drawing number `SSH-005`. Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1: add a task here before
touching the tool, mark steps as they land, and clear finished tasks
(invariant 13). The tool's contract — sheets, scan, config writer, tunnels,
keys — is in AGENTS.md §5e; the frame comes from the sheet layer in
`lib/tui.sh`; visual rules are DESIGN.md.

**Files** (all in this folder)

| File            | Role                                                  |
| --------------- | ----------------------------------------------------- |
| `run.sh`        | The TUI (`./cli.sh ssh`), `--list`, `--help`          |
| `tool.conf`     | Module metadata: name, description, entry             |
| `settings.conf` | UI preferences (created on first change, git-ignored) |
| `tunnels.conf`  | Saved tunnels `name                                   | kind | spec | host` (created on first add, git-ignored) |
| `PLAN.md`       | This file                                             |

Keys, config and known hosts stay in `~/.ssh`; only saved tunnel
definitions live in the tool folder.

---

## Status at a glance

| #   | Task                 | Status |
| --- | -------------------- | ------ |
| —   | No outstanding tasks | —      |

## Next step

One live run in a real terminal (cannot be done headlessly): Windows Terminal
and mintty, Linux, and macOS with `/bin/bash` 3.2 (BSD `ls`, launchd agent,
`ssh-add --apple-use-keychain`). Check mouse and tab clicks, Enter → an
interactive session and back, `i` key with a typed passphrase, `P`, `K` with
a password prompt, `e` in a real editor, a tunnel started with a passphrase
prompt, `v` in `less`, `y` into the real clipboard, and resize between full
and compact.

---

## How to verify (repeatable)

1. Fast checks + portability audit (AGENTS.md §6), `--help`, `--list` (also
   from a lone copy of the folder, with `SSH_TOOL_DIR` at an empty folder).
2. Frames: build a fixture `~/.ssh` (`SSH_TOOL_DIR=<scratch>`: keys of each
   kind incl. passphrase, weak RSA, orphan private key, pub-only key; a
   config with top options, `Include config.d/*.conf`, ProxyJump, forwards,
   `Match`, `Host *`; known_hosts with dup, changed, hashed and `@revoked`
   lines), capture `scan_job` output, append agent (`A|`) and tunnel (`T|`)
   lines, set `RC_*` results, then per sheet `build_list` + `render` and
   replay the escape stream (no write past `COLS`, no row past `ROWS`, the
   divider on column `lw+1`).
3. Live on Linux: an alpine client container (`bash openssh-client
openssh-keygen`, repo mounted read-only) and an alpine sshd container on
   a private docker network (user/password for `K` through `SSH_ASKPASS`
   with `SSH_ASKPASS_REQUIRE=force`). Source `run.sh`, stub `init_term`,
   `restore_term` and `page`, make `on_return` a synchronous rescan, feed
   answers with `< <(printf …)` (not a pipe, or the action's toast is lost),
   drain `quick` jobs with `job_collect`. `ssh-keygen` reads passphrases
   from stdin only without a terminal, which is why this runs in a
   container. Remove both containers and the network afterwards.
4. Live on Windows (Git Bash): the same harness with `SSH_TOOL_DIR` and the
   sshd container's published port, for config edits, session, test,
   ControlMaster tunnel, `clip.exe` (stub on a POSIX path in `PATH`: a
   `C:/…` entry splits on its colon) and `icacls`.

**Latest results (2026-12-02):** `bash -n`, `check-theme` (92 shared
functions, 6 entries), portability and CRLF greps clean; `--help` 16 lines;
`--list` rc 0 (also lone). Frames: 5,442 (widths 40, 52, 63, 64, 72, 80,
100, 120, 160, 200 × heights 8/16/24/40 × 5 sheets × truecolor/256/16 ×
plain/help/settings/search/no-results/toast/busy/last/mid, plus empty
sheets with a config error, pending and missing): 0 failures. Live Linux:
66/66. Live Windows: 9/9. Scan time on the Windows dev host ~5 s in the
background (mostly `sc.exe`); the first frame draws before it.

**Shared-helper extraction (2026-12-03, root PLAN Task 2, group A).**
`short_type` moved to `lib/sshkeys.sh` as `sk_short` (unchanged table), and
the weak-key rule in `key_state` is `sk_kweak` (RSA under 3072 bits = weak;
DSA is handled before it, as before). Only the TUI uses them, so `--list`
from a lone copy still works (rc 0). The scan's fingerprint batch stays
here: it runs in the background in parallel with the per-private-key calls
and falls back to each `.pub` file by path, a different shape from
`sk_fp_batch`. Verified: old-vs-new table/rule equivalence (part of 243/243),
frames 1,392 (reduced widths) byte-identical before and after.

**Task 3 (2026-12-03):** `y` now uses `ut_clip` (`lib/util.sh`, shared with
net; the tool sources `lib/util.sh` for the TUI). Differences from the old
`clip_copy`: `clip.exe` is used wherever it exists (also WSL), and a failing
clipboard command falls back to OSC 52. Stub suite (no real clipboard
touched): 12/12, including `do_yank`'s toast.

## Known limitations

- Windows: Git Bash's agent and the Windows OpenSSH agent service are
  separate; the tool manages the one the current shell can reach and says
  so in the AGENT detail.
- `Match` blocks and the file's top options are listed, viewed and edited
  as text (`e`), not through forms; `C`/`n`/`T`/`K` refuse patterns.
- A host block's end is its last option line; comments directly above a
  `Host` line belong to it (they are removed with it).
- `ssh -G` evaluates `Match exec` commands, as ssh itself does on connect.
- Key passphrase state is read from the file header, so a key in an
  unknown format shows `?`.
- Login tests use `StrictHostKeyChecking=yes`: an unknown host reports
  "key ?" until its key is added (KNOWN sheet `i`, or one interactive
  connect).
- Tunnel pids and control sockets live in `$TMPDIR` and vanish on reboot;
  saved tunnels then show stopped and Enter restarts them.
- Not verified: macOS (BSD `ls`, launchd agent, keychain), a real TTY, a
  real clipboard on Linux/macOS (stubbed), hardware (`-sk`) keys.
