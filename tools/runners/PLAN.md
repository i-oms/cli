# Runners — Work Plan

For the `runners` tool inside this toolbox (`tools/runners/`): create and
manage GitHub Actions self-hosted runners. Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1: add a task here before
touching the tool, mark steps as they land, and clear finished tasks
(invariant 13).

**Files** (all in this folder)

| File            | Role                                                    |
| --------------- | ------------------------------------------------------- |
| `run.sh`        | The TUI (`./cli.sh runners`), `--list`, `--help`        |
| `tool.conf`     | Module metadata: name, description, entry               |
| `runners.conf`  | Adopted runner folders, one path per line (git-ignored) |
| `targets.conf`  | Extra GitHub scopes to list (git-ignored)               |
| `cache/`        | Downloaded runner packages (git-ignored)                |
| `settings.conf` | UI preferences (created on first change, git-ignored)   |
| `PLAN.md`       | This file                                               |

---

## Status at a glance

| #   | Task                                               | Status |
| --- | -------------------------------------------------- | ------ |
| F2  | Create runners as root, like a server setup script | active |

### F2 — Create runners as root (2026-12-15)

Goal: `i` works on a Linux server as root or through sudo. Normal-user,
macOS and Windows installs keep their current behavior, plus the count.

1. [ ] As root, ask for the runner's account (default `ghrunner`); create it
       if missing, after a yes. Joining the `docker` group is a separate
       question that says it is root-equivalent.
2. [ ] As root, install in `/opt/actions-runners`; still list runners in the
       old folder. The account owns the files, runs `config.sh` (token only
       in the environment) and runs the service.
3. [ ] As root, run `installdependencies.sh` before registering.
4. [ ] Ask how many runners (default 1): `<name>-1..N`, one token, skip
       those already configured, report each result.
5. [ ] Verify in containers (root, sudo, normal user), frames, `check.sh`;
       update tools/runners/AGENTS.md, README and CHANGELOG.

The tool's contract, decisions, verification results and limitations are in
[../../AGENTS.md](../../AGENTS.md) §5u; the release note is in
`CHANGELOG.md` ("Added").

## Next step

One run against GitHub itself, which no test here did (no runner was
downloaded or registered): on a Linux host with systemd, a Mac and Windows
(Git Bash, once elevated), press `i` for a throwaway repository and check
the download + SHA-256 line, `config.sh` taking the token from
`ACTIONS_RUNNER_INPUT_TOKEN`, the service (`svc.sh install` / `start`, the
Windows `--runasservice` path), a job showing as `busy` and then on the
JOBS sheet, `t` / `R` on a hand-started runner (the real `run.sh` wrapper
loop), `E` labels, and `d` with the removal token. Then the usual live
look: mouse, tab clicks, resize between full and compact, `L` then Ctrl-C
back to the TUI.

## How to verify (repeatable)

1. Fast checks and the portability audit from AGENTS.md §6, plus
   `./cli.sh runners --help` and `./cli.sh runners --list`.
2. Fixtures: point `RUNNERS_HOME` at a scratch folder whose subfolders hold
   an empty `config.sh`, a `.runner` JSON and `_diag/Runner_*.log` lines
   (`…Z: Running job: X`, `…Z: Job X completed with result: Succeeded`);
   always set `RUNNERS_CONF`, `RUNNERS_TARGETS`, `RUNNERS_CACHE` and `HOME`
   to scratch paths.
3. Frames: source `run.sh`, set `SETTINGS_FILE` to a scratch path,
   `TUI_TITLE` / `TUI_DWG` / `COLOR_MODE`, `detect_colors`, `make_blanks`,
   feed `B|`, `U|`, `J|` lines to `scan_apply` and `G|`, `X|`, `Y|` lines to
   `remote_apply` (field order in the comments above `rn_scan` and
   `rn_remote`), `LOADED=1`, `REMOTE=loaded`, `scopes_build`, then per sheet
   `build_list` + `render`; replay the escape stream as in AGENTS.md §6.
4. Actions: a stub runner package (a `config.sh` that writes `.runner` and
   copies a stub `svc.sh`, a `run.sh` that execs a looping
   `bin/Runner.Listener`), stub `gh` and `curl` first on `PATH`, `init_term`
   / `restore_term` / `render` stubbed, `on_return` and `quick` made
   synchronous, answers fed with `< <(printf …)`. Run it in a Linux
   container without network as a non-root user (the `postgres:18` image has
   bash, procps and mawk; `debian:12-slim` has no `ps`).
