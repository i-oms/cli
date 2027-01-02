# AGENTS.md: the `ssh` tool

Moved unchanged from the root [AGENTS.md](../../AGENTS.md) (section 5e). The root
file's working agreement, invariants, verification and pitfalls apply here.

## 5e. The `ssh` tool

Entry: `tools/ssh/run.sh` (`./cli.sh ssh`, or directly). Drawing number
`SSH-005`. Flags: `--list`/`-l`, `--help`/`-h` (header lines 5–27), `--check [HOST | KEY]…` (lib/check.sh). No TTY →
`--list`. Env: `SSH_TOOL_DIR` (default `~/.ssh`; when set, every ssh call
gets `-F <dir>/config -o UserKnownHostsFile=<dir>/known_hosts`, because
ssh reads the account's passwd home, not `$HOME`, in Git Bash),
`SSH_TOOL_TUNNELS` (default `tools/ssh/tunnels.conf`, git-ignored),
`SSH_TOOL_FACTS` (default `tools/ssh/facts.conf`, a cache, 0600), `SSH_CERT_WARN`
(14 days), `SSH_KEY_HOSTS` (5: a key for that many hosts gets a note).

**Actions without the TUI** (`cli_verb`, docs/dev/dispatcher.md): `test HOST`
(an alias of the config, not a pattern): exit 0 when the login works, else 1;
`run HOSTS COMMAND`, `facts HOSTS`, `tag HOSTS TAGS`, `send HOST FILE [FOLDER]`,
`fetch HOST PATH [FOLDER]`, `boot-on|boot-off TUNNEL`. HOSTS is `all` or names and
`tag:NAME` with commas between (`hosts_named`).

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
keeps `<file>.bak-<time>` (newest 10; for an included file in `~/.ssh` itself,
since `Include config.d/*` would read a backup beside it), then moves it in (a
symlinked config is written through). New hosts go before the first `Host *` block. Renaming a
host rewrites `ProxyJump` hops through it (`jump_lines`: host part only, in every
config file) and saved tunnels; renaming a key
rewrites matching `IdentityFile` lines in every config file.

**Tunnels**: `ssh -f -N -M -S <sock> -o ExitOnForwardFailure=yes` with
`ServerAliveInterval`; the pid comes from `ssh -S <sock> -O check`, both
live in `${TMPDIR}/cli-toolbox-ssh-$UID/` (refused when it is a link, not ours or
writable by others: `tun_dir_ok`, `tun_dir_make`); stop is `-O exit` (kill as the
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
TUNNELS: the host's address and its last test state. Key age comes
from `stat` (`K_EPOCH`), not from the `ls` text in `K_DATE`.

**List columns:** `sheet_columns` / `row_cols` (DESIGN.md §5 "List columns"),
from data the scan already holds. Address, users of a key, comment and
fingerprint. Never a private key's content.

**Runs on hosts.** Everything nobody watches goes through `ssh_q`: BatchMode,
`ConnectTimeout`, `StrictHostKeyChecking=yes`, `ForwardAgent=no`, no terminal, a
`ut_tmo` limit. `fan` starts one job per host (in a subshell: a bare `wait` in
`run_shown` would wait for its helper too). Output passes `text_clean` /
`ctl_clean`. Scripts go over stdin (`sh -s`), wrapped in `main() { }`. `why_of`
turns ssh's words into a state; it reads the whole output.

**Tags** (`# tags:` directly above the `Host` line, `tags_line`, `tags_write`)
belong to this tool. `hosts.conf` tags are read with `fl_load` and shown, never
written. The other way round `fl_ssh` of lib/fleet.sh reads the comment, for the fleet
tool and `@tag:NAME`.

**Audit** (`audit`, in `derive`, fork-free): own block plus the matching `Host`
patterns, the global options and `Match all`; other `Match` blocks are not judged.
crit / warn feed `--check`; notes never do. It fills `K_ALL` (hosts that name a
key) and `K_MAY` (hosts naming none, for the default key names).

**Rotation** (`key_rotate`). `ROT_SH` adds the new line with the options of the old
one; `only_login` proves the key: a config written from `ssh -G` with that one
IdentityFile, no agent for a key without a passphrase, and "publickey" in
`ssh -v`. The old line goes only over such a login, only when exactly one line
holds it, and another login follows. Forced commands, CA lines, links and several
lines are left alone. Interrupted runs resume: `NAME.new` is reused, `R` on
`NAME.old-<time>` finishes the removal. `~/.ssh/authorized_keys.bak-cli-toolbox`
on the host is the file before the last step.

**Certificates.** `cert_scan` parses `ssh-keygen -L`; `key_sign` refuses an empty
list of names (valid for everybody) and keeps the old certificate.

**Boot tunnels** (`boot_*`, `BK` by `$OSTYPE`): `cli-toolbox-tunnel-NAME.service`
in the user's systemd folder, `com.cli-toolbox.tunnel.NAME.plist`, or a task of
that name (XML, `conhost --headless`, logon trigger repeated every 5 minutes
because Task Scheduler does not restart a program that ended). A file without our
mark is never touched. `autossh` on Linux / macOS when present. Names and
paths for the task must be ASCII.

Verified (2027-01-02), OpenSSH 9.2 in Debian 12 with sshd in the same container,
and bash 3.2.57 with OpenSSH 10.6 in Alpine: test, run, facts, tag (LF and CRLF
round trip identical), send / fetch with rsync and scp, each refused, `--dry-run`
and `--read-only`; rename through two hops in an included file; signing, and a
login with the certificate; rotation with and without passphrase, resumed,
finished later, and left alone for two lines, a link, a forced command, a dead
host and a new line that was gone; tunnel folder as a link, foreign, writable;
boot tunnels with systemd 252 (Debian only): killed ssh comes back with and
without `autossh`, and after a container restart without a login.

Not run: the launchd agent (text parsed by `plistlib`, states from recorded
output), the Windows task (XML accepted by Task Scheduler's parser, never
registered), a real terminal (tmux only), rotation on a host without `awk`.
