# AGENTS.md: the `ssh` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5e). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5e. The `ssh` tool

Entry: `tools/ssh/run.sh` (`./cli.sh ssh`, or directly). Drawing number
`SSH-005`. Flags: `--list`/`-l`, `--help`/`-h` (header lines 5–20). No TTY →
`--list`. Env: `SSH_TOOL_DIR` (default `~/.ssh`; when set, every ssh call
gets `-F <dir>/config -o UserKnownHostsFile=<dir>/known_hosts`, because
ssh reads the account's passwd home, not `$HOME`, in Git Bash),
`SSH_TOOL_TUNNELS` (default `tools/ssh/tunnels.conf`, git-ignored).

**Actions without the TUI** (`cli_verb`, docs/dev/dispatcher.md): `test HOST`
(an alias of the config, not a pattern): exit 0 when the login works, else 1.

**Sheets** (`1`–`5`): hosts, keys, agent, known, tunnels. Hosts come from a
bash parser of `~/.ssh/config` plus `Include` files (globs, depth 4), one
row per `Host`/`Match` block plus the file's top options; keys are files
whose first line says `PRIVATE KEY` (plus `.pub` files without a private
twin); passphrase state is read from the key file itself (OpenSSH format:
cipher `none` in the base64 header; PEM: `ENCRYPTED`), never by trying.
Key type names (`sk_short`) and the weak-key rule (`sk_kweak`: RSA under
3072 bits) come from `lib/sshkeys.sh`; only the TUI uses them, so `--list`
works from a lone folder. The scan's fingerprint batch stays in the tool (it
runs in the background beside the per-private-key calls).

**Scan** (`scan_job`, background): `ssh -V` (first scan only), `ssh -G -F
config` (config error in the header), `ssh-add -l`, `sc.exe query
ssh-agent` (Windows), one `ls -lna` for modes and dates, and **one**
`ssh-keygen -l` over all public keys (fingerprints, in order; a count
mismatch falls back to one call per key) all start at once and are read
after one `wait` — each launch costs 0.5–2.5 s on Windows. Output files
use a unique prefix in `$TMPDIR` (no `mkdir` fork). Reachability is not
part of the scan: `T`/`R` run `test_job` (parallel, `BatchMode=yes`,
`StrictHostKeyChecking=yes`, `UpdateHostKeys=no`, `ConnectTimeout=6`, a
15 s watchdog), and results (`RC_*`) survive rescans.

**Config writer.** `cfg_load` keeps every line byte for byte (a CR stays on
its line, a missing final newline is remembered); actions change only their
block (`blk_range`: the `Host` line to its last option, plus the comment
lines directly above it), `block_check` refuses when the file changed since
the scan, and `cfg_save` writes a 0600 temp file, runs `ssh -G -F <temp>`,
keeps `<file>.bak-<time>` (newest 10), then moves it in (a symlinked config
is written through). New hosts go before the first `Host *` block. Renaming a
host rewrites `ProxyJump` hops through it and saved tunnels; renaming a key
rewrites matching `IdentityFile` lines in every config file.

**Tunnels**: `ssh -f -N -M -S <sock> -o ExitOnForwardFailure=yes` with
`ServerAliveInterval`; the pid comes from `ssh -S <sock> -O check`, both
live in `${TMPDIR}/cli-toolbox-ssh-$UID/`; stop is `-O exit` (kill as the
fallback) through `quick`. Config forwards appear as `cfg:<alias>` tunnels.
Starting runs in the open terminal (a passphrase or password may be asked).

**Other rules.** Key removal moves files to `~/.ssh/.trash-<time>/`.
`ssh-keygen`/`ssh-add` own every passphrase prompt (nothing is stored or put
in argv). `K` uses `ssh-copy-id` unless `SSH_TOOL_DIR` is set or it is
missing, then a portable `sh -c` append that skips an existing line.
`ssh-keyscan` output is filtered to key lines (newer versions print `#`
banners on stdout). `y` copies with `ut_clip` (`lib/util.sh`, shared with
net): `clip.exe`, `pbcopy`, `wl-copy`, `xclip`/`xsel`, else — or when that
command fails — OSC 52 to the terminal. `x` on Windows can
also run `icacls /inheritance:r /grant:r %USERNAME%:F` (for the Windows
OpenSSH client). `a` starts an agent for the session and writes
`~/.ssh/agent.env`; `A` adds/removes a marked autostart block
(`# >>> cli-toolbox ssh-agent >>>`) in `~/.bashrc` (`~/.zshrc` for zsh) or
`AddKeysToAgent yes` at the top of the config.

Verified (2026-12-02): Linux (alpine client container, bash 5.3, OpenSSH
10.3) against a throwaway sshd container: 66/66 live checks (keys of each
kind incl. passphrase, weak RSA, refusals; host new/refusals/insert above
`Host *`; test states hostkey → auth → ok; keyscan add; copy-id; a real
session; edit saved, bad edit rejected and discarded; duplicate; rename with
ProxyJump; remove without double blanks; CRLF round trip byte-identical;
Include file edits; comment, key rename with IdentityFile follow,
passphrase, `.pub` rebuild, perms detect + fix, trash; agent start, add with
lifetime, background remove, add all, clear, autostart block works in a new
shell and is removed, AddKeysToAgent; known remove and hash; L tunnel
carrying the sshd banner, test, stop, restart, remove; SOCKS; config
forwards; clipboard; view). Windows Git Bash: 9/9 (host new, `ssh -G -F`,
session, test, ControlMaster tunnel up/down, `clip.exe`, `icacls` lock,
remove). 5,442 frames, 0 failures.

**Detail pane** (U1). `derive` (fork-free, once per scan) adds three cross
references: `H_KEYS` (the key indexes each host's `IdentityFile` lines
match), `H_VIA` (hosts that `ProxyJump` through a host) and the
known_hosts counts `NK_*` (by state and by key type). HOSTS: sections auth
/ forwards / options / source; each matched key as a state-dot row
(`dot_line`: name · type bits · key state; raw paths only when a file did
not match a key), "hop for", config forwards plus the saved tunnels through
the host with their state. KEYS: sections key / used by, the private and
public file paths, and the tunnels through hosts that use the key. AGENT:
comment and hosts of the key. KNOWN: the whole file as two `det_stack`s
(lines ok / hashed / dup / bad / CA; types ed25519 / ecdsa / rsa / other).
TUNNELS: the host's address and its last test state. Key age is not shown:
`K_DATE` is `ls` text (a time instead of a year for recent files), not a
date.

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. Address, users of a key, comment and
fingerprint. Never a private key's content.
