# Update Manager — Work Plan

For the `updates` tool inside this toolbox (`tools/updates/`). Workflow per
[../../AGENTS.md](../../AGENTS.md) invariant 1: add a task here before touching
the tool, and clear finished tasks (invariant 13). No task is open.

**Files** (all in this folder)

| File        | Role                                                      |
| ----------- | --------------------------------------------------------- |
| `run.sh`    | The TUI (`./cli.sh updates`), `--list`, `--check`, `--help` |
| `tool.conf` | Module metadata, `group=system`                           |
| `frames.sh` | Frame fixtures for `check-frames.sh`                      |
| `AGENTS.md` | The tool's contract (§5y)                                 |
| `PLAN.md`   | This file                                                 |

The parsers for pending updates live in `lib/pkgs.sh`, shared with health.

---

## Status at a glance

| #   | Task                 | Status |
| --- | -------------------- | ------ |

---

## Design

**Managers.** One of apt, dnf, yum, apk, pacman, zypper; besides it brew,
winget, scoop and choco when they are there.

**Sheets**

| #   | Sheet   | Rows                                                                                     |
| --- | ------- | ---------------------------------------------------------------------------------------- |
| 01  | pending | package, installed, available, security flag where the manager says so, source           |
| 02  | held    | pins, holds, locks and ignored packages                                                  |
| 03  | history | transactions from the manager's own log, newest first                                    |
| 04  | system  | managers, age of the lists, restart needed, automatic updates, cache size, orphans       |

**Scan lines:** `B|manager|lists epoch|error`,
`P|manager|name|old|new|source|sec|flag`, `N|manager|security patches`,
`H|manager|name|version|how`, `T|manager|when|action|count|command|packages|id`,
`Y|key|value|code|note`, `O|manager|orphan`.

**Keys:** `Enter` details, `L` changelog, `u` upgrade the selected or marked,
`U` upgrade all, `S` security only, `H` hold on/off, `F` download the lists (the
only network step, asked first), `d` remove orphans, `Space` / `a` marks, `O` the
disk tool.

**Guards.** Every change lists what it touches and asks. Over SSH a change that
includes openssh, the kernel, systemd, sudo or the network names them in the
question. A held package is never upgraded. pacman gets no partial upgrades.

**Overrides:** `UPD_FIXTURES` (a folder with saved output), `UPD_TMO`,
`UPD_WARN`, `UPD_SEC_CRIT`, `UPD_STALE`.

**Tests.** Recorded output of every manager; live in Debian, Fedora, Rocky,
Alpine, openSUSE and Arch containers; winget read-only on this host.
