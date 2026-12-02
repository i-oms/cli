# Changelog

Notable user-facing changes. Format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), versions follow
[semantic versioning](https://semver.org/). `./cli.sh version` and
`./cli.sh update --check` read the same tags.

## [Unreleased]

### Added

- **nginx: import your own config, copy and rename sites.** `I` adds a
  config file you already have (any path) as a site, either copied in or
  linked so your file stays the one you edit, enabled now or later. A whole
  `nginx.conf` is refused, a file without a `server` block asks first, and
  if the config test fails the import can be undone in one answer. `C`
  copies a site under a new name (written disabled, opens the editor), `n`
  renames one (its `sites-enabled` link follows), and `i` offers to edit a
  new site before it is tested. Links whose file is gone show as `broken`
  and `Enter` removes them; hand-made links in `sites-enabled` show as
  `linked`.

- **ssl: auto-renew on/off, and wildcard certificates.** Press `A` on a
  self-signed certificate the tool made and a daily job (crontab on Linux and
  macOS, Task Scheduler on Windows; offered the first time) re-issues it with
  the same key and names once 30 days or fewer are left, then runs
  `certs/renew-hook.sh` if you add one (e.g. to reload nginx). `A` on a
  certbot certificate flips certbot's own `autorenew` switch and offers to
  turn on a disabled certbot timer. `toolbox ssl --renew-due` runs the
  renewal pass by hand; so does the new "Renew due certificates now" row.
  Deleting a certificate also takes it off the auto-renew list. Wildcards:
  a self-signed `*.example.com` now suggests `example.com` as an extra name,
  and Let's Encrypt wildcards can be requested through a DNS challenge
  (manual TXT record, or a DNS-provider plugin such as Cloudflare or Route 53).
  A `*` in the certbot domain list can no longer match local file names.

- **New tool: `nginx`, an nginx manager** (`toolbox nginx`). Four sheets:
  sites (enabled/disabled, server names, ports, TLS, proxy target or web root),
  config files, logs (with sizes) and the server (service state, reload,
  config test, `nginx -T`, `nginx -V`). Enable or disable a site (Debian
  `sites-available`/`sites-enabled` links, or `*.disabled` in `conf.d`,
  Alpine `http.d` and Homebrew `servers`), edit in your editor (`sudo -e`
  for system files), create a site from a static / reverse-proxy / redirect
  template, remove one, follow logs, empty a log in place, start/stop the
  service (systemd, OpenRC, Homebrew, Windows or plain `nginx -s`). Every
  change runs `nginx -t` and offers a reload only when the test passes; `R`
  is always test-then-reload. `sudo` is used only for the steps that need it,
  and every command is printed first. Verified live in the `nginx:alpine`
  image: create, enable, a failing test that refuses to reload, disable,
  edit, empty a log, remove, background reload.
- **New tool: `ssl`, a certificate manager** (`toolbox ssl`). Four sheets:
  certificate files (days left, names, issuer, key, paired key file) from its
  own `certs/` folder, Let's Encrypt, `/etc/nginx/ssl` and folders you add;
  live HTTPS endpoints you watch (checked in parallel, 10 s limit each);
  certbot certificates; and openssl recipes — self-signed certificate or
  key + CSR (SANs, RSA or EC), inspect a file, check a host, export a PFX,
  DH parameters. Verify a key pair and chain, re-issue a self-signed cert,
  `certbot renew` / dry run / delete / new. It only deletes files it created;
  its keys and watch lists are git-ignored. Works with Git Bash's native
  openssl and macOS LibreSSL; expiry math needs no GNU `date`.

- **New tool: `docker`, a full Docker manager** (`toolbox docker`). Six sheets
  — containers, images, volumes, networks, compose projects and system disk
  usage — in the same look and keys as the rest of the toolbox. Start, stop,
  restart, pause and kill containers; open a shell (bash or sh) or follow
  logs; inspect anything; run a new container with prompts for name, ports,
  env and options; pull images; create and remove volumes and networks;
  compose up / stop / restart / down / pull / logs / config per project;
  prune per sheet or the whole system; live `docker stats`; switch context.
  Removing, killing, `down` and pruning always ask first, with separate
  questions before deleting named volumes or every unused image. CPU, memory
  and reclaimable space appear as soon as Docker reports them; the list is
  usable before that. `toolbox docker --list` prints every sheet as plain
  tables. Verified against Docker 29.9 / compose 5.6 on Windows.
- **Docker cleanup tools.** Clear container logs (`x`): see each container's
  log size, then empty it; the container keeps running and logging. Works on
  Docker Desktop through a short-lived `alpine` helper, for both the
  `json-file` and `local` log drivers. Mark several rows with `Space` (`a`
  for all, `Esc` to clear) and remove, start/stop, restart, kill or clear the
  logs of all of them with one confirmation. Prunes now ask for a minimum age
  (`12h`, `7d`) — an answer that isn't an age cancels instead of pruning
  everything. Image layer history on `H`.

- **11 more agents in the launcher (24 total), from a Nov 2026 survey.**
  Antigravity CLI (Google's Gemini CLI successor), Kiro CLI, Qoder CLI and
  CodeBuddy Code (free tier); Cursor CLI, Auggie, Letta Code, Continue CLI,
  Pi, Mistral Vibe and Aider (paid / bring-your-own-key). The catalog's
  package field now also takes `pipx:<pkg>`, `uv:<pkg>` and
  `script:<sh-url> <ps1-url>` for agents not on npm; a vendor install script
  is shown and needs `y` before it runs (PowerShell on Windows), and `u` on
  one points at its binary instead of guessing what to delete. OpenCode now
  installs v2 (`@opencode/cli`); an existing v1 (`opencode-ai`) still shows as
  installed, but remove it with `npm uninstall -g opencode-ai`. npm's `sudo` retry is skipped on Windows and
  where `sudo` is absent. Considered but left out: iFlow CLI and Neovate Code
  (no release since mid-2026).
- **One version for the whole project, taken from the release tag.** The
  toolbox showed `v1.1.0` (hard-coded), the agents launcher `v2.0`, and the
  release was `v1.1.4`. Now no script carries a version number: every screen
  and `toolbox version` show the tag the copy was installed or updated to
  (`v1.1.4`, `v1.1.4+dev` for a checkout past it, `dev` before any stamp).
  Tagging a release is the only bump. It is read from a git-ignored
  `.toolbox-release` stamp without starting git (`git describe` takes ~1 s on
  Windows); install, update and version write it, and the toolbox refreshes a
  missing or stale one in the background.
- Opening a tool from the toolbox no longer drops to the shell screen in
  between. The toolbox stays on its full-screen view, shows
  `CLI TOOLBOX › <tool>` with an "opening <tool>…" line while the tool starts,
  and going back shows the toolbox again with no shell flash. Shared in
  `lib/tui.sh` (`term_suspend`, `leave_term`, `draw_handoff`).
- Back and quit-all from inside a tool. A tool opened from the toolbox shows
  `q back  Q quit` in its footer: `q` (or `b`) returns straight to the tool
  list with no "Press Enter" step, and `Q` (or `Ctrl-C`) quits the whole
  toolbox. Run on its own, a tool's `q` still just quits. Shared in
  `lib/tui.sh` (`TOOLBOX_HOST`, `host_exit`, `host_keys`, exit codes 200/201).
  `TOOLBOX_HOST` is dropped as soon as a tool reads it, so an agent started
  from the launcher does not pass it on to a `toolbox` run inside it.
- GitHub Actions release workflow (`.github/workflows/release.yml`): every
  pushed tag is validated, and a valid tag creates a GitHub release with
  generated notes.
- `bootstrap.sh`: install with one command
  (`curl -fsSL …/bootstrap.sh | bash`) — clones with git, falls back to the
  release archive when git is missing, then adds the `toolbox` command.
- `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md` (Contributor Covenant 2.1),
  `.github/ISSUE_TEMPLATE/` bug and feature forms, `LICENSE` (MIT) and this
  changelog.
- `u` in the interactive toolbox removes the launcher command, after a
  confirmation outside the TUI.
- `toolbox install` / `toolbox uninstall` act on the shim they were started
  from, so a command installed with `--name` is found without repeating it.
- `install` (and the bootstrap) adds its bin directory to your shell profile in
  a marked, idempotent block (`~/.zshrc`, `~/.bashrc`/`~/.bash_profile`, or a
  `fish_add_path` hint), so `toolbox` works in a new shell with nothing to edit.
- `toolbox uninstall` now removes everything: the command, the install folder
  and the PATH line (the folder is deleted only via the installed command, never
  a source checkout). The TUI's `u` still removes only the command.
- `toolbox update --force` (`-f`): resets hard to the target release when a
  normal update is blocked by local changes, divergence, or a shallow-clone git
  error, discarding local tracked changes but keeping git-ignored state such as
  `settings.conf`.

### Changed

- **One shared frame for multi-sheet tools.** The docker tool's tabs, list,
  detail pane, footer, compact layout, mouse, shared keys, quick background
  actions and leave-the-TUI helpers moved into `lib/tui.sh` (the "sheet
  layer"), and docker, nginx and ssl all draw through it. Docker looks and
  behaves exactly as before: 597 frames rendered before and after the move
  are byte-identical.
- The settings overlay, the help box's short-terminal fitting, the yes/no
  prompt and the OS detection now live once in `lib/tui.sh` instead of being
  copied into the toolbox and the agents tool (no visible change; tools
  written against the library get them for free).
- **New "blueprint" look for every screen, after [repad.dev](https://repad.dev/).**
  The theme now reads like an engineering drawing: ice-white text and
  pale-blue rules on navy surfaces, with an orange accent (the new default;
  `blue`, `violet`, `cyan` and `green` remain under `s`, retuned to the same
  palette). Mint marks installed/ready, amber needs action, coral is an error,
  sky is free and lavender is paid. The header shows a drawing number
  (`DWG AGT-001`), tabs are numbered sheets (`01 ALL 24`), the detail pane is
  captioned `DETAIL A — <name>`, the pane divider joins the rules around it,
  and the status line ends in `SHEET 01/04`. These extras drop out before any
  content on narrow terminals. A saved `accent=blue` keeps working but now
  shows the new blue. Verified headlessly: 3024 rendered frames (both TUIs,
  40–200 columns × 8–50 rows, all states, truecolor/256/16) with no overflow,
  joints on the divider column, and no extended color codes in 16-color mode.
  Not yet seen in a real terminal.
- `README.md` redesigned: centered header with release/license/platform
  badges, a contents bar, a feature table, collapsible install options and
  troubleshooting, key tables, an `agents` key map and an "add your own tool"
  recipe. It no longer hard-codes a version number. Every command, flag and
  default in it was checked against `cli.sh`, `bootstrap.sh` and
  `tools/agents/run.sh`. Docs only, no behavior change.
- `toolbox update` refusal messages (dirty tree, diverged commits) now point at
  `toolbox update --force`.
- **The agents launcher no longer freezes while it scans.** The list appears as
  soon as installed agents are detected. Disk usage and the node/npm versions
  load in the background behind a spinner (`⠋ scanning installed agents…`),
  sizes show `…` until they arrive, and keys keep working. Detection no longer
  spawns npm (`npm ls -g`, `npm root -g` and `npm -v` each took ~3 s on
  Windows); it derives the global `node_modules` from `npm_config_prefix`,
  `~/.npmrc`, `%APPDATA%` or `node`'s location, and all sizes come from one
  `du`. On Windows/Git Bash `agents --list` went from 22.7 s to about 2.9 s.
  Refresh after `r`, install, uninstall and clear cache uses the same path.
- `lib/tui.sh` gained the shared busy indicator (DESIGN.md §5): `spin_next`,
  `bg_start`, `bg_poll`, `bg_busy`, `bg_stop`, `bg_cleanup`, and an `EV_TICK`
  timed read that returns `EV=TICK`.

- Version tags are strictly `vX.Y.Z` (three numeric components, no leading
  zeros, no suffix). The old `v1.1` tag no longer counts as a release.
- `bootstrap.sh` installs the newest version tag instead of the `main` branch,
  and aborts when the repository has no version tag. `--ref` still selects an
  explicit branch or tag.
- `toolbox update` follows the newest version tag by default (or a given
  `REF`); with no version tag on the remote it stops and says so.
- `cli.sh install` now requires a release too: it refuses with a
  `no release found` error when the checkout has no `vX.Y.Z` tag (a copied or
  archive install proves it with the `.toolbox-release` marker bootstrap writes).

### Fixed

- **Typing in search no longer quits the TUI** (agents launcher and toolbox).
  The search branch of `handle_ev` ended in a bare `return`, which handed on
  `build_list`'s last test status (1), and the main loop read that as quit.
  It now returns 0 explicitly, and `build_list` ends in `return 0`.
- **Both screens now follow a window resize live.** The layout was always
  computed from the window size, but a resize was never noticed: there was no
  `SIGWINCH` trap, and a trapped signal does not interrupt bash's `read`
  anyway. So the old frame stayed until the next key press, and with help or
  settings open the size was never re-read. The UI now traps `SIGWINCH`, waits
  for keys with short timed reads, and re-lays out within about 0.25 s (1 s on
  macOS bash 3.2). It falls back to a once-a-second size check on terminals
  that send no signal, and clears the screen once to remove reflowed text.
  An idle screen still does not repaint. Verified headlessly by driving
  `read_ev` with a real `SIGWINCH`, the no-signal poll, an unchanged size,
  a key and EOF. Not yet tried by dragging a real window.

- Agent cache sizes were double-counted on case-insensitive filesystems
  (Windows, default macOS): `~/.<bin>/cache` and `~/.<bin>/Cache` are the same
  directory and were measured and listed twice.
- `install` / `uninstall` default to the `toolbox` shim already on `PATH`
instead of re-guessing a directory, so `toolbox uninstall` also removes a
command installed into a custom `--bin` folder.

## [1.1] — 2026-11-28

### Added

- `install` / `uninstall`: put a `toolbox` command on `PATH` and remove it
  again, without touching a file the toolbox did not write.
- `update [TAG] [--check]`: fast-forward to the newest release from git,
  with a dry-run mode that exits non-zero when an update exists.
- `version` (also `-v`, `--version`).
- The dispatcher resolves its own real path, so a symlinked `cli.sh` finds its
  tools instead of reporting "No tools yet".

### Changed

- `README.md` is a user guide; development rules moved to `CONTRIBUTING.md`.

## 1.0 — 2026-11-27

First tagged release; there is no earlier tag to compare against.

### Added

- Dispatcher TUI: tool list with details pane, search, help and settings
  overlays, mouse select/run, compact layout, and a tool table for scripts.
- Shared TUI runtime (`lib/tui.sh`) with one palette, key map and terminal
  lifecycle for every tool; `check-theme.sh` guards against copies.
- The `agents` tool: catalog of CLI coding agents, install/open, uninstall,
  clear cache, disk-usage column and sizes in the details pane.
- macOS/Linux portability: bash 3.2 floor, LF checkout, executable entries.
- Launching a tool from the TUI returns to the toolbox instead of replacing it.

[Unreleased]: https://github.com/i-oms/cli/compare/v1.1...HEAD
[1.1]: https://github.com/i-oms/cli/releases/tag/v1.1
