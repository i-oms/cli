## 5zh. The secrets tool (`tools/secrets/`)

Env files, private keys and credential files below the folders in `roots.conf`: names, modes,
git, leaks, age, and the programs that store secrets. A sheet tool (FILES, KEYS, LEAKS, AGE,
STORES) on `lib/rows.sh`; changes go through `lib/files.sh`.

**Nothing is read before a folder is on the list.** No default root: one would mean walking the
whole home folder. Without a folder the shell history is not read either; only STORES looks for
programs. Found names and the skipped folders are in `find_in`; `type_of` gives each its type.

**Where a value may be.** In awk's memory (`ENV_AWK`, `LEAK_AWK`, `HIST_AWK`) and, for one key and
one step, in the shell variables `V`, `NV`, `QV`, `txt`. Never in an argument, the environment
(`export -n` at the start), a here-string or heredoc (bash 3.2 writes them to a file), a row, the
action log, an error text or JSON. Two exceptions: `v` and `y`, after a question, and the copies
`sk.old` / `sk.new` / `sk.now` (mode 600, in the private temporary folder) that `wipe` or the exit
trap removes. A LEAKS row has file, line and kind. Lengths below 8 are shown as `< 8`. The size
of a value is shown otherwise. A verb takes its value from stdin (one line) or a hidden prompt.

**The parser** works in bytes (`LC_ALL=C`): every key has the offset and length of its value and
of its line. An edit is `head -c` + the new text + `tail -c`, so all other bytes stay, CRLF, BOM and a
missing last line end included. Sizes that do not add up (a NUL byte in awks that stop there)
make the file read only. Style `o` (text after the closing quote, a backtick, a quote that never
closes, a backslash at the end) is shown and never changed. No `{n,m}` in awk patterns: older mawk lacks it.
Records of the parser, split by `\037`: see the comment above `ENV_AWK`.

**A change** (`set_key`, `key_remove`, `key_rotated`, `do_restore`): `snap` copies the file and compares
its checksum with the one of the scan; the new text is parsed and the key must come back exactly
as typed; question or typed name; checksum again; backup; `wf_put`, which keeps mode and owner;
`cmp`. `quote` refuses what programs read in different ways instead of guessing.

- Links that leave the folders are listed as "leads out", not read and not changed (`goes_to`).
- Backups: `backups/<folder with % for />/`, mode 600, 5 per file, in a folder with its own
  `.gitignore` of `*`. `put_new` trims names with a leading dot itself: `wf_trim` does not see them.
- Root changes, encrypts and decrypts only where nobody else controls the folder (`wf_may`).
- `m` writes `# rotated: YYYY-MM-DD` above the key; AGE prefers it to the file's time.
- Windows: modes are not shown, not judged, and `fix-mode` refuses, since chmod does nothing there.

**Encryption.** Public keys only: age, or sops with `--age` for env files. `sops_run` drops every
`SOPS_*` variable. The result is made with noclobber and goes away when the program fails.
`enc_verify` decrypts it with the own identity and compares; for sops it also looks for a name whose value stayed
plain. Without an identity it says "not verified" and never offers to delete the plain file. That is a
second question with the name to type. sops refuses values over several lines and drops blank lines.

**Leaks.** Every scan searches the files git tracks (`git grep` with `LEAK_RE`, judged by
`LEAK_AWK`) and the shell history. `T` reads all commits with gitleaks (`--redact`) or trufflehog
(`--no-verification`: otherwise it sends finds to their providers). A pattern goes in both
`LEAK_RE` and `LEAK_AWK`. `gitleaks:allow` in a line skips it.

**Environment.** `SECRETS_ROOTS`, `SECRETS_HISTORY` (`A|B`, `none`), `SECRETS_IDENTITY` (set but missing = no
identity, no fallback), `SECRETS_BACKUPS`, `SECRETS_DAYS`, `SECRETS_TIMEOUT`, `SECRETS_MAX`. For a run
that touches nothing of this machine: a scratch `SECRETS_ROOTS`, `SECRETS_HISTORY=none`, a missing
`SECRETS_IDENTITY`, an empty `PASSWORD_STORE_DIR`, no `VAULT_ADDR`. **Never develop against real
secrets**: plant fakes that share a word, and grep every output for it.

**Checks:** tracked, mode, leaks, age, vault, scan. Exit codes: `lib/check.sh`.

**Verified** (2027-01-01) with planted fakes: in a container with bash 5, gawk, mawk and busybox awk; list, check and
edits also with bash 3.2 (busybox), on Debian 12 (mawk, BWK awk) and on Git Bash; real age 1.4, sops 3.12, gitleaks,
trufflehog 3.101, pass and a Vault dev server (open and sealed). `execve` was traced for every verb and a
session on the screen: no fake in an argument, the environment, a log or a file left behind.

**Limits.** Env files over 1 MB and a key that is there twice are not edited by verbs. Values over several
lines can be replaced by one line, not typed. Windows access lists are not judged. A deleted plain file
is not wiped. The built-in patterns are few; `T` is the thorough search. gitleaks honours a
repository's own `.gitleaksignore`, so a find can be hidden there.
