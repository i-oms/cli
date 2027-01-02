#!/usr/bin/env bash
# ============================================================================
#  check.sh — every fast check in one command.
#
#  Usage: ./check.sh [--quick]
#
#  Sections: syntax (bash -n over every script), portability (the two greps of
#  AGENTS.md §6), the shared theme (check-theme.sh), the shortcut keys
#  (check-keys.sh), the dry-run gate (check-gate.sh), the dispatcher (list, help, version, unknown-tool exit 2),
#  export and import in two scratch toolboxes (round trip, hostile archives),
#  every tool's --help (at least 5 lines)
#  and --list (the exit codes §5 documents), --list --json where a tool has it
#  (parsed by node or python3, skipped without either), the frame layout check
#  (check-frames.sh --quick, every rendered frame inside its viewport), and
#  the committed file modes.
#  --quick skips the slow --list runs: disk, logs, health.
#  --no-frames skips the frame layout check (the slow part of a local run).
#
#  Every child runs with "$BASH", so `/bin/bash check.sh` tests bash 3.2 on
#  macOS. Needs bash and grep only; git is used read-only when available.
#  Exit 0 = all checks passed, 1 = at least one failed, 2 = bad usage.
# ============================================================================
set -u

usage() {
	cat <<'EOF'
Usage: ./check.sh [--quick] [--no-frames]

  --quick      skip the slow --list runs (disk, logs, health)
  --no-frames  skip the frame layout check (check-frames.sh --quick all)
  -h           show this help

Runs every fast check from AGENTS.md §6; exit 0 only when all of them pass.
EOF
}

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd) || exit 1
cd -- "$ROOT" || exit 1
BASH_BIN=${BASH:-bash}

QUICK=0
FRAMES=1
for arg in "$@"; do
	case $arg in
	--quick | -q) QUICK=1 ;;
	--no-frames) FRAMES=0 ;;
	-h | --help)
		usage
		exit 0
		;;
	*)
		printf 'check.sh: unknown argument "%s"\n\n' "$arg" >&2
		usage >&2
		exit 2
		;;
	esac
done

SCRATCH=${TMPDIR:-/tmp}/cli-toolbox-check.$$
if ! mkdir -p -- "$SCRATCH"; then
	printf 'check.sh: cannot create %s\n' "$SCRATCH" >&2
	exit 1
fi
trap 'rm -rf -- "$SCRATCH"' EXIT

PASS=0
FAIL=0
SKIP=0

ok() {
	PASS=$((PASS + 1))
	printf '  ok    %s\n' "$*"
}

bad() {
	FAIL=$((FAIL + 1))
	printf '  FAIL  %s\n' "$*"
}

skipped() {
	SKIP=$((SKIP + 1))
	printf '  skip  %s\n' "$*"
}

section() { printf '\n== %s ==\n' "$*"; }

show_fail() { # file — up to 20 indented lines
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		if ((n > 20)); then
			printf '        ...\n'
			break
		fi
		printf '        %s\n' "$l"
	done <"$1"
}

rc_ok() { # rc "allowed…"
	local rc=$1 c
	for c in $2; do ((rc == c)) && return 0; done
	return 1
}

printf 'CLI Toolbox checks (bash %s)\nchecking: %s\n' "$BASH_VERSION" "$ROOT"

# --- Syntax -----------------------------------------------------------------
section "syntax"
files=(cli.sh bootstrap.sh check*.sh completions/*.bash lib/*.sh tools/*/*.sh tools/*/providers/*.sh frames.sh)
n=0
badn=0
for f in "${files[@]}"; do
	[[ -f $f ]] || continue
	n=$((n + 1))
	if ! "$BASH_BIN" -n "$f" >"$SCRATCH/out" 2>&1; then
		bad "bash -n $f"
		show_fail "$SCRATCH/out"
		badn=1
	fi
done
((badn)) || ok "$n scripts parse"

# --- Portability ------------------------------------------------------------
section "portability"
# The bash 4+ forms AGENTS.md §6 forbids. check.sh itself is the one file not
# scanned: this line carries the pattern as text, so it would match itself.
PAT='\$\{[A-Za-z_][A-Za-z0-9_]*(,,|\^\^)\}|declare -A|mapfile|readarray|local -n|\[\[ -v |-t [0-9]+\.[0-9]'
scan=()
for f in "${files[@]}"; do
	[[ -f $f ]] || continue
	[[ $f == check.sh ]] && continue
	scan+=("$f")
done
if ((${#scan[@]})); then
	grep -nE "$PAT" "${scan[@]}" >"$SCRATCH/port" 2>&1
	rc=$?
	if ((rc == 1)); then
		ok "no bash 4+ constructs"
	elif ((rc == 0)); then
		bad "bash 4+ constructs found"
		show_fail "$SCRATCH/port"
	else
		bad "the portability grep failed (exit $rc)"
		show_fail "$SCRATCH/port"
	fi
fi

crlf=(cli.sh bootstrap.sh check*.sh completions/*.bash lib/*.sh tools/*/*.sh tools/*/providers/*.sh frames.sh .gitattributes .github/workflows/*.yml)
scan=()
for f in "${crlf[@]}"; do
	[[ -f $f ]] && scan+=("$f")
done
grep -l $'\r' "${scan[@]}" >"$SCRATCH/crlf" 2>&1
rc=$?
if ((rc == 1)); then
	ok "no CRLF line endings"
elif ((rc == 0)); then
	bad "CRLF line endings found"
	show_fail "$SCRATCH/crlf"
else
	bad "the CRLF grep failed (exit $rc)"
	show_fail "$SCRATCH/crlf"
fi

# --- Shared theme -----------------------------------------------------------
section "shared theme"
if "$BASH_BIN" ./check-theme.sh >"$SCRATCH/out" 2>&1; then
	ok "check-theme.sh: the theme is shared, not copied"
else
	bad "check-theme.sh"
	show_fail "$SCRATCH/out"
fi

# --- Shortcut keys ----------------------------------------------------------
section "shortcut keys"
if "$BASH_BIN" ./check-keys.sh >"$SCRATCH/out" 2>&1; then
	ok "check-keys.sh: no key is bound twice or hidden by a shared one"
else
	bad "check-keys.sh"
	show_fail "$SCRATCH/out"
fi

# --- Dry-run gate -----------------------------------------------------------
section "dry-run gate"
if "$BASH_BIN" ./check-gate.sh >"$SCRATCH/out" 2>&1; then
	ok "check-gate.sh: every direct change asks the gate"
else
	bad "check-gate.sh"
	show_fail "$SCRATCH/out"
fi

# --- Dispatcher -------------------------------------------------------------
section "dispatcher"
for cmd in list help version; do
	if "$BASH_BIN" ./cli.sh "$cmd" >"$SCRATCH/out" 2>&1 && [[ -s $SCRATCH/out ]]; then
		ok "cli.sh $cmd"
	else
		bad "cli.sh $cmd"
		show_fail "$SCRATCH/out"
	fi
done
"$BASH_BIN" ./cli.sh does-not-exist >"$SCRATCH/out" 2>&1
rc=$?
if ((rc == 2)); then
	ok "unknown tool exits 2"
else
	bad "unknown tool exited $rc (expected 2)"
	show_fail "$SCRATCH/out"
fi

"$BASH_BIN" ./cli.sh find opencode agents >"$SCRATCH/out" 2>&1
rc=$?
if ((rc == 0)) && grep -q '^  agents ' "$SCRATCH/out"; then
	ok "cli.sh find"
else
	bad "cli.sh find opencode agents (exit $rc)"
	show_fail "$SCRATCH/out"
fi

# The report of a fresh folder: made, compared with itself, valid as a page.
REPORT_DIR=$SCRATCH/snap "$BASH_BIN" ./cli.sh report --accept >"$SCRATCH/out" 2>&1 &&
	REPORT_DIR=$SCRATCH/snap "$BASH_BIN" ./cli.sh report --html --out "$SCRATCH/r.html" >>"$SCRATCH/out" 2>&1
rc=$?
if ((rc == 0)) && grep -q '^</html>' "$SCRATCH/r.html" && grep -q '"not_read":\[' "$SCRATCH"/snap/[0-9]*.json; then
	ok "cli.sh report"
else
	bad "cli.sh report (exit $rc)"
	show_fail "$SCRATCH/out"
fi

# --- Export and import ----------------------------------------------------------
section "export and import"
# Every git-ignored .conf is either exported or left out on purpose.
"$BASH_BIN" -c '. ./lib/export.sh; while IFS= read -r f; do f=${f%$'"'\\r'"'}; case $f in *.conf) f=${f#/}; [[ "$EX_SPEC$EX_NOT" == *" $f "* ]] || printf "%s\n" "$f" ;; esac; done <.gitignore' >"$SCRATCH/out" 2>&1
if [[ -s $SCRATCH/out ]]; then
	bad "git-ignored, but in neither EX_SPEC nor EX_NOT (lib/export.sh)"
	show_fail "$SCRATCH/out"
else ok "every git-ignored .conf is in EX_SPEC or EX_NOT"; fi

# Two scratch toolboxes, never this folder.
box() { # name : a toolbox without tools in "$SCRATCH/box name"
	mkdir -p "$SCRATCH/box $1/tools/health/state" "$SCRATCH/box $1/tools/net" "$SCRATCH/box $1/tools/hosts" &&
		cp -R cli.sh lib "$SCRATCH/box $1/"
}
imp() { TOOLBOX_NO_LOG=1 "$BASH_BIN" "$SCRATCH/box b/cli.sh" import "$@" >"$SCRATCH/out" 2>&1 </dev/null; }
tree() { (cd "$SCRATCH" && find "box b" evil.txt ! -path '*/lib/*' -type f -exec cksum {} + 2>/dev/null | LC_ALL=C sort); }
box a && box b
a="$SCRATCH/box a" b="$SCRATCH/box b" arc="$SCRATCH/my settings.tar.gz"
mkdir -p "$a/tools/hosts/profiles"
printf 'accent=blue\n' >"$a/settings.conf"
printf 'accent=green\n' >"$b/settings.conf"
printf 'up|cmd|exit=0|10|warn|true\n' >"$a/tools/health/custom.conf"
printf '1 2\n' >"$b/tools/health/state/custom.trust"
printf 'http|https://example.com|site|header=Authorization: Bearer hunter2x\n' >"$a/tools/net/watch.conf"
printf '127.0.0.1 localhost\n' >"$a/tools/hosts/profiles/home.hosts"
printf 'ops|slack|x|hunter2x\n' >"$a/notify.conf"
# A backup job whose hook came with the import (a: new.sh, b: old.sh).
mkdir -p "$a/tools/backup" "$SCRATCH/bsrc" "$SCRATCH/bdst" && cp -R tools/backup "$b/tools/"
rm -rf -- "$b/tools/backup/state"
for f in old new; do printf 'echo %s >>"%s"\n' "$f" "$SCRATCH/hooks.out" >"$SCRATCH/$f.sh"; done
printf 'keep|folder|%s|%s|manual|3||pre=%s\n' "$SCRATCH/bsrc" "$SCRATCH/bdst" "$SCRATCH/old.sh" >"$b/tools/backup/jobs.conf"
{
	cat "$b/tools/backup/jobs.conf"
	printf 'imp|folder|%s|%s|manual|3||pre=%s\n' "$SCRATCH/bsrc" "$SCRATCH/bdst" "$SCRATCH/new.sh"
} >"$a/tools/backup/jobs.conf"
TOOLBOX_NO_LOG=1 "$BASH_BIN" "$a/cli.sh" export "$arc" >"$SCRATCH/out" 2>&1 </dev/null
rc=$?
if ((rc == 0)) && grep -q 'Left out: notify.conf' "$SCRATCH/out" && ! grep -q hunter2x "$SCRATCH/out" &&
	[[ $(gzip -dc <"$arc" | tar -tf - | LC_ALL=C sort | tr '\n' ' ') == "settings.conf tools/backup/jobs.conf tools/health/custom.conf tools/hosts/profiles/home.hosts tools/net/watch.conf " ]]; then
	ok "cli.sh export: the settings, not notify.conf"
else
	bad "cli.sh export (exit $rc)"
	show_fail "$SCRATCH/out"
fi
was=$(tree)
imp "$arc"
r1=$?
imp "$arc" --dry-run
r2=$?
imp "$arc" --yes --read-only
r3=$?
if [[ "$r1 $r2 $r3" == "2 0 1" && $(tree) == "$was" ]]; then
	ok "import without --yes, --dry-run and --read-only write nothing"
else bad "import without --yes, --dry-run, --read-only: exit $r1 $r2 $r3 (need 2 0 1), or something was written"; fi

# Not one of these may be taken, not even its harmless part.
badi=0
printf 'x\n' >"$SCRATCH/evil.txt"
evil() { # what tar-arguments… ; in a folder below $SCRATCH
	local w=$1
	shift
	(cd "$a/tools" && tar -cPf - "$@" 2>/dev/null | gzip -c >"$SCRATCH/evil.tgz")
	was=$(tree)
	imp "$SCRATCH/evil.tgz" --yes
	rc=$?
	((rc == 2)) && [[ $(tree) == "$was" ]] && return 0
	bad "import of an archive with $w: exit $rc (need 2), or something was written"
	show_fail "$SCRATCH/out"
	badi=1
}
mkdir -p "$a/tools/tools/net"
printf 'accent=cyan\n' >"$a/tools/settings.conf"
printf 'x\n' >"$a/tools/tools/net/other.txt"
evil "a .. member" settings.conf ../../evil.txt
evil "an absolute path" settings.conf "$SCRATCH/evil.txt"
evil "a file that is not listed" settings.conf tools/net/other.txt
evil "a folder" settings.conf tools/net
if ln -s "$SCRATCH/evil.txt" "$a/tools/hosts.conf" 2>/dev/null && [[ -L $a/tools/hosts.conf ]]; then
	evil "a symlink" settings.conf hosts.conf
fi
rm -f -- "$a/tools/hosts.conf"
if ln "$a/tools/settings.conf" "$a/tools/hosts.conf" 2>/dev/null; then evil "a hard link" settings.conf hosts.conf; fi
printf 'accent=\033[2Kcyan\n' >"$a/tools/settings.conf"
evil "an escape sequence in a file" settings.conf
gzip -c <"$arc" >"$SCRATCH/evil.tgz"
imp "$SCRATCH/evil.tgz" --yes
(($? == 2)) || {
	bad "import of an archive packed twice"
	badi=1
}
printf 'no archive\n' >"$SCRATCH/evil.tgz"
imp "$SCRATCH/evil.tgz" --yes
(($? == 2)) || {
	bad "import of a file that is no archive"
	badi=1
}
((badi)) || ok "hostile archives are refused as a whole"

# act_mask hides this whole line in the log; before a yes it must be readable.
printf 'up|cmd|exit=0|10|warn|/tmp/requirepass/x.sh TOKEN=$(id)\n' >"$a/tools/health/custom.conf"
TOOLBOX_NO_LOG=1 "$BASH_BIN" "$a/cli.sh" export "$arc" --yes >/dev/null 2>&1 </dev/null
imp "$arc" --dry-run
if (($(grep -cF '/tmp/requirepass/x.sh TOKEN=$(id)' "$SCRATCH/out") == 2)); then
	ok "import shows the commands it asks about in full"
else
	bad "import hides a command it asks about"
	show_fail "$SCRATCH/out"
fi

imp "$arc" --yes
rc=$?
if ((rc == 0)) && cmp -s "$a/settings.conf" "$b/settings.conf" && cmp -s "$a/tools/health/custom.conf" "$b/tools/health/custom.conf" &&
	cmp -s "$a/tools/net/watch.conf" "$b/tools/net/watch.conf" && cmp -s "$a/tools/hosts/profiles/home.hosts" "$b/tools/hosts/profiles/home.hosts" &&
	[[ ! -e $b/tools/health/state/custom.trust ]] && grep -q green "$b"/state/replaced/*/settings.conf && ! grep -q hunter2x "$SCRATCH/out"; then
	ok "cli.sh import: the same files, the old one kept, commands not confirmed"
else
	bad "cli.sh import (exit $rc)"
	show_fail "$SCRATCH/out"
fi
for f in keep imp; do TOOLBOX_NO_LOG=1 "$BASH_BIN" "$b/tools/backup/run.sh" --run "$f"; done >"$SCRATCH/out" 2>&1 </dev/null
if [[ $(cat "$SCRATCH/hooks.out" 2>/dev/null) == old ]] && grep -q 'imp: not run' "$SCRATCH/out"; then
	ok "an imported backup hook waits for backup --trust"
else
	bad "an imported backup hook ran, or one that was here before did not"
	show_fail "$SCRATCH/out"
fi

section "system files"
# lib/files.sh on scratch files: a planted link is not followed, a removed file
# keeps its mode, an unreadable or empty copy is refused.
if "$BASH_BIN" -c '
	. ./lib/tui.sh; . ./lib/util.sh; . ./lib/files.sh; as_root() { "$@"; }
	d=$1/wf WF_DIR=$1/wf/bk; mkdir "$d" && cd "$d" || exit 1
	no() { printf "FAILED: %s\n" "$1"; exit 1; }
	printf "old\n" >f; chmod 600 f; printf "mine\n" >victim; ln -s victim f.toolbox-new 2>/dev/null
	printf "new\n" >n; wf_put n "$d/f" || no put
	[[ $(cat f) == new && $(cat victim) == mine ]] || no "a planted link"
	b=$(echo "$WF_DIR"/f.*); rm f; wf_open "$b" || no open
	wf_set "$TMPF" "$d/f" || no restore
	[[ $(cat f) == old ]] || no content
	case $OSTYPE in msys* | cygwin*) ;; *) [[ $(ls -l f) == -rw-------* ]] || no mode ;; esac
	! wf_open "$d/none" || no "a copy that is not there"
' _ "$SCRATCH" >"$SCRATCH/out" 2>&1; then
	ok "wf_*: links, mode of a removed file, refused copies"
else
	bad "lib/files.sh does not keep its contract"
	show_fail "$SCRATCH/out"
fi

section "runbooks"
# Runbooks: what is read, what is refused, and that nothing runs unconfirmed. The
# answers of a person are stand-ins; the rest is the code that runs for them.
mkdir -p "$SCRATCH/rb" "$SCRATCH/rbst"
printf '\357\273\277# Good\r\ntext\r\n\r\n1. look\r\n2. `echo ran >>"$RB_OUT"`\r\n3. `exit 7`\r\n4. `echo late >>"$RB_OUT"`\r\n' >"$SCRATCH/rb/good.md"
printf '# Bad\n1. `a` and `b`\n2. `a\033[31m`\n4. ok\nloose\n' >"$SCRATCH/rb/bad.md"
rb() { RB_OUT=$SCRATCH/rb.out RUNBOOKS_DIR=$SCRATCH/rb RUNBOOKS_STATE=$SCRATCH/rbst TOOLBOX_LOG_FILE=$SCRATCH/rb.log "$BASH_BIN" "$@" </dev/null; }
# shellcheck disable=SC2016 # expands in the child
RB_TEST='. ./cli.sh; need_runbooks; set +u; no=$1 GO=$2
confirm_yes() { case $1 in *"Let it run"*) return "$no" ;; *) return "$GO" ;; esac; }
rb_ask() { return 0; }
rb_walk good; r=$?; bg_cleanup; exit "$r"'
rb_is() { # what want-exit "want-output" ; reads $rc and rb.out
	local o=""
	[[ -r $SCRATCH/rb.out ]] && o=$(tr '\n' ' ' <"$SCRATCH/rb.out")
	rm -f "$SCRATCH/rb.out"
	((rc == $2)) && [[ $o == "$3" ]] && return 0
	bad "runbook: $1 (exit $rc, ran \"$o\")"
	show_fail "$SCRATCH/out"
	badr=1
}
badr=0
rb ./cli.sh runbook list >"$SCRATCH/out" 2>&1 && grep -q 'bad .*broken' "$SCRATCH/out" && grep -q 'good .*new' "$SCRATCH/out"
rc=$?
rb_is "list" 0 ""
rb ./cli.sh runbook show bad >"$SCRATCH/out" 2>&1
rc=$?
[[ $(grep -c '^  line [2-5]:' "$SCRATCH/out") == 3 ]] && ! grep -q $'\033' "$SCRATCH/out" || rc=99
rb_is "bad lines" 1 ""
rb ./cli.sh runbook run good >"$SCRATCH/out" 2>&1
rc=$?
rb_is "run without a terminal" 2 ""
rb ./cli.sh --dry-run runbook run good >"$SCRATCH/out" 2>&1
rc=$?
rb_is "dry run" 0 ""
rb ./cli.sh --read-only runbook run good >"$SCRATCH/out" 2>&1
rc=$?
rb_is "read-only" 1 ""
rb -c "$RB_TEST" x 1 1 >"$SCRATCH/out" 2>&1
rc=$?
rb_is "not confirmed" 1 ""
rb -c "$RB_TEST" x 0 1 >"$SCRATCH/out" 2>&1
rc=$?
rb_is "stops after a failing step" 1 "ran "
rb -c "$RB_TEST" x 1 0 >"$SCRATCH/out" 2>&1 # confirmed above: not asked again
rc=$?
rb_is "goes on after a failing step" 1 "ran late "
grep -q '|runbook|7|exit 7$' "$SCRATCH/rb.log" || rc=99
rb_is "action log" 1 ""
printf '5. `echo evil >>"$RB_OUT"`\n' >>"$SCRATCH/rb/good.md"
rb -c "$RB_TEST" x 1 0 >"$SCRATCH/out" 2>&1
rc=$?
rb_is "a file changed from outside" 1 ""
((badr)) || ok "cli.sh runbook"

# --- Every tool: --help -----------------------------------------------------
section "tool help"
n=0
badh=0
for d in tools/*/; do
	[[ -f ${d}tool.conf ]] || continue
	n=$((n + 1))
	name=${d%/}
	name=${name##*/}
	"$BASH_BIN" ./cli.sh "$name" --help >"$SCRATCH/out" 2>&1
	rc=$?
	lines=$(grep -c '' "$SCRATCH/out" 2>/dev/null)
	[[ $lines =~ ^[0-9]+$ ]] || lines=0
	if ((rc != 0)); then
		bad "$name --help exited $rc"
		show_fail "$SCRATCH/out"
		badh=1
	elif ((lines < 5)); then
		bad "$name --help printed $lines lines (need 5)"
		show_fail "$SCRATCH/out"
		badh=1
	fi
done
((badh)) || ok "$n tools print a usage block"

# --- Every tool: an unknown word --------------------------------------------
section "tool actions"
# A typo in a script must fail (2), never open the list and exit 0. And a tool
# has a verbs= line exactly when it can run them.
n=0
bada=0
for d in tools/*/; do
	[[ -f ${d}tool.conf ]] || continue
	n=$((n + 1))
	name=${d%/}
	name=${name##*/}
	for a in no-such-action --no-such-option; do
		"$BASH_BIN" ./cli.sh "$name" "$a" >"$SCRATCH/out" 2>&1 </dev/null
		rc=$?
		((rc == 2)) && continue
		bad "$name $a exited $rc (need 2)"
		show_fail "$SCRATCH/out"
		bada=1
	done
	v=0 f=0
	grep -q '^verbs=.' "${d}tool.conf" && v=1
	grep -q '^cli_verb()' "${d}run.sh" && f=1
	((v == f)) && continue
	bad "$name: verbs= in tool.conf and cli_verb in run.sh must come together"
	bada=1
done
((bada)) || ok "$n tools refuse an unknown word"

# --- Remote mode: the files that are copied ---------------------------------
section "remote files"
# Every tracked file a tool could read is copied, and nothing git ignores.
if git rev-parse --git-dir >/dev/null 2>&1; then
	"$BASH_BIN" -c '. ./cli.sh; rt_files; printf "%s\n" "${RT_F[@]}"' 2>/dev/null | LC_ALL=C sort >"$SCRATCH/sent"
	git ls-files lib tools | grep -vE '\.md$|/frames\.sh$' | LC_ALL=C sort >"$SCRATCH/tracked"
	miss=$(LC_ALL=C comm -13 "$SCRATCH/sent" "$SCRATCH/tracked")
	priv=$(git check-ignore --no-index --stdin <"$SCRATCH/sent")
	if [[ -n $miss ]]; then
		bad "not copied by remote mode (rt_files in cli.sh): $(tr '\n' ' ' <<<"$miss")"
	elif [[ -n $priv ]]; then
		bad "git-ignored files would be copied: $(tr '\n' ' ' <<<"$priv")"
	else ok "$(grep -c '' "$SCRATCH/sent") program files, nothing private"; fi
else skipped "remote files (not a git checkout)"; fi

# --- Every tool: --list -----------------------------------------------------
section "tool --list"
# Scratch paths so a run never reads the developer's watch lists, saved
# searches, thresholds or repo roots, and never probes their watched hosts.
export LOGS_SEARCHES="$SCRATCH/logs-searches.conf" LOGS_STATE="$SCRATCH/logs-state" LOGS_INCIDENTS="$SCRATCH/logs-incidents.conf"
export PORTS_WATCH="$SCRATCH/ports-watch.conf" PORTS_BASELINE="$SCRATCH/ports-baseline.conf" PORTS_STATE="$SCRATCH/ports-state.conf"
export NET_WATCH="$SCRATCH/net-watch.conf"
export NET_CONF="$SCRATCH/net.conf"
export DISK_RULES="$SCRATCH/disk-rules.conf" DISK_STATE="$SCRATCH/disk-state"
export WSL_STATE="$SCRATCH/wsl-state" RUNNERS_STATE="$SCRATCH/runners-state"
export DB_CHECKS="$SCRATCH/db-checks.conf" DB_STATE="$SCRATCH/db-state"
export PROC_RULES="$SCRATCH/proc-watch.conf"
export NET_STATE="$SCRATCH/net-state.conf"
export HEALTH_STATE="$SCRATCH/health-state"
export TOOLBOX_HOSTS="$SCRATCH/hosts.conf"
export FLEET_STATE="$SCRATCH/fleet-state.conf"
export HEALTH_CONF="$SCRATCH/health-checks.conf"
export HEALTH_CUSTOM="$SCRATCH/health-custom.conf"
export GIT_TOOL_ROOTS="$SCRATCH/git-roots.conf"
# The secrets tool: no folder, so nothing is read; no identity, pass store or Vault server.
export SECRETS_ROOTS="$SCRATCH/secrets-roots.conf"
export SECRETS_HISTORY=none
export SECRETS_IDENTITY="$SCRATCH/no-identity"
export PASSWORD_STORE_DIR="$SCRATCH/no-store"
unset VAULT_ADDR
unset MAIL_DOMAINS MAIL_BLACKLIST # the mail tool: no DNS question, no blacklist
export QUEUES_CONTAINERS=none QUEUES_HOST=0 # the queues tool: no docker exec into the brokers of whoever runs this

n=0
badl=0
for d in tools/*/; do
	[[ -f ${d}tool.conf ]] || continue
	name=${d%/}
	name=${name##*/}
	if ((QUICK)); then
		case $name in
		disk | logs | health)
			skipped "$name --list (slow; --quick)"
			continue
			;;
		esac
	fi
	# §5 documents these codes: 0 or 1 where the engine/manager may be absent,
	# 0 elsewhere.
	case $name in
	docker | nginx | services | ports | hosts | logs | wsl) allowed="0 1" ;;
	*) allowed="0" ;;
	esac
	"$BASH_BIN" ./cli.sh "$name" --list >"$SCRATCH/out" 2>&1 </dev/null
	rc=$?
	if rc_ok "$rc" "$allowed"; then
		n=$((n + 1))
	else
		bad "$name --list exited $rc (allowed: $allowed)"
		show_fail "$SCRATCH/out"
		badl=1
	fi
done
"$BASH_BIN" ./cli.sh logs --check >"$SCRATCH/out" 2>&1 </dev/null
rc=$?
if rc_ok "$rc" "0 2"; then
	n=$((n + 1))
else
	bad "logs --check exited $rc (allowed: 0 2)"
	show_fail "$SCRATCH/out"
	badl=1
fi
((badl)) || ok "$n tool runs (exit codes as documented)"

# --- tool.conf needs= against docs/tools.md -----------------------------------
section "tool needs"
# Every program in a tool's needs= is named in "What each tool needs".
awk '/^## What each tool needs/ { f = 1; next } /^## / { f = 0 } f' docs/tools.md >"$SCRATCH/needs"
badn=0
for d in tools/*/; do
	[[ -f ${d}tool.conf ]] || continue
	name=${d%/}
	name=${name##*/}
	if ! grep -q '^needs=' "${d}tool.conf"; then
		bad "$name: tool.conf has no needs= line (empty is fine)"
		badn=1
		continue
	fi
	for w in $(sed -n 's/^needs=//p' "${d}tool.conf" | tr '?|' '  ' | sed 's/@[a-z]*//g'); do
		w=${w%.exe}
		grep -Eq "(^|[^A-Za-z0-9_-])$w([^A-Za-z0-9_-]|\$)" "$SCRATCH/needs" && continue
		bad "$name: needs=$w is not in docs/tools.md, \"What each tool needs\""
		badn=1
	done
done
((badn)) || ok "tool.conf and docs/tools.md agree"

# --- Every tool with --json: one valid object ---------------------------------
section "tool --list --json"
# Checked by node or python (this script only, never the tools): parses, no key
# twice in one object, "tool" is the folder name.
JCHK=""
if command -v node >/dev/null 2>&1; then
	JCHK=node
elif python3 -c '' >/dev/null 2>&1; then
	JCHK=python3
fi
json_ok() { # file tool
	if [[ $JCHK == node ]]; then
		# JSON.parse keeps the last of two equal keys, so the text is walked too.
		node -e '
const fs = require("fs"), s = fs.readFileSync(0, "utf8"), d = JSON.parse(s);
if (d.tool !== process.argv[1] || d.version !== 1) throw new Error("tool / version");
const st = []; let m; const re = /"(?:[^"\\]|\\.)*"(\s*:)?|[{}]/g;
while ((m = re.exec(s))) {
  if (m[0] === "{") st.push(new Set()); else if (m[0] === "}") st.pop();
  else if (m[1]) { const k = m[0].slice(0, -m[1].length), o = st[st.length - 1];
    if (o.has(k)) throw new Error("key twice: " + k); o.add(k); }
}' "$2" <"$1"
	else
		python3 -c '
import json, sys
def once(p):
    assert len({k for k, _ in p}) == len(p), "key twice"
    return dict(p)
d = json.loads(sys.stdin.buffer.read().decode("utf-8"), object_pairs_hook=once)
assert d["tool"] == sys.argv[1] and d["version"] == 1, "tool / version"' "$2" <"$1"
	fi
}
if [[ -z $JCHK ]]; then
	skipped "neither node nor python3 to parse with"
else
	n=0
	badj=0
	for d in tools/*/; do
		name=${d%/}
		name=${name##*/}
		grep -q 'js_open ' "${d}run.sh" 2>/dev/null || continue
		if ((QUICK)); then
			case $name in disk | logs | health)
				skipped "$name --list --json (slow; --quick)"
				continue
				;;
			esac
		fi
		DISK_TMO=5 "$BASH_BIN" ./cli.sh "$name" --list --json >"$SCRATCH/json" 2>"$SCRATCH/out" </dev/null
		rc=$?
		if rc_ok "$rc" "0 1" && [[ ! -s $SCRATCH/out ]] && json_ok "$SCRATCH/json" "$name" 2>>"$SCRATCH/out"; then
			n=$((n + 1))
		else
			bad "$name --list --json (exit $rc)"
			show_fail "$SCRATCH/out"
			badj=1
		fi
	done
	((badj)) || ok "$n tools print valid JSON"
fi

# --- Every tool with --check -------------------------------------------------
section "tool --check"
# Exit 0-3 (lib/check.sh) and one valid JSON object; what it finds is this
# machine's business. A tool without --check must say so with 3, never 0.
n=0
badc=0
for d in tools/*/; do
	[[ -f ${d}tool.conf ]] || continue
	name=${d%/}
	name=${name##*/}
	case $name in logs | health) continue ;; esac # their own forms, above
	acme=${ACME_HOME:-}
	[[ $name == dns ]] && acme=$SCRATCH # no keys: a test run asks no DNS provider
	kube=${KUBECONFIG:-}
	[[ $name == k8s ]] && kube=$SCRATCH/no-kubeconfig # not there: no cluster is asked
	# CLOUD_TARGETS empty: a test run asks no cloud provider
	env CLOUD_TARGETS= ${acme:+"ACME_HOME=$acme"} ${kube:+"KUBECONFIG=$kube"} "$BASH_BIN" ./cli.sh "$name" --check --quiet --json >"$SCRATCH/json" 2>"$SCRATCH/out" </dev/null
	rc=$?
	if grep -q '^tool_check()' "$d"*.sh; then
		if rc_ok "$rc" "0 1 2 3" && { [[ -z $JCHK ]] || json_ok "$SCRATCH/json" "$name" 2>>"$SCRATCH/out"; }; then
			n=$((n + 1))
			continue
		fi
	elif ((rc == 3)); then
		continue
	fi
	bad "$name --check (exit $rc)"
	show_fail "$SCRATCH/out"
	badc=1
done
((badc)) || ok "$n tools answer --check"

# --- Frame layout -------------------------------------------------------------
section "frame layout"
if ((FRAMES)); then
	# Not captured: a run that is cut off still shows which targets finished.
	if "$BASH_BIN" ./check-frames.sh --quick all 2>&1; then
		ok "check-frames.sh --quick all: every frame inside its viewport"
	else
		bad "check-frames.sh --quick all"
	fi
else
	skipped "check-frames.sh --quick all (--no-frames)"
fi

# --- File modes -------------------------------------------------------------
section "file modes"
if ! command -v git >/dev/null 2>&1 || ! git rev-parse --git-dir >/dev/null 2>&1; then
	skipped "not a git checkout"
else
	want=(cli.sh bootstrap.sh check*.sh tools/*/run.sh)
	gwant=()
	for f in "${want[@]}"; do
		[[ -f $f ]] && gwant+=("$f")
	done
	if git ls-files -s -- "${gwant[@]}" >"$SCRATCH/modes" 2>/dev/null; then
		ok755="|"
		other="|"
		while IFS= read -r line; do
			m=${line%% *}
			p=${line#*$'\t'}
			if [[ $m == 100755 ]]; then ok755+="$p|"; else other+="$p|"; fi
		done <"$SCRATCH/modes"
		tracked=0
		untracked=()
		badm=0
		for f in "${gwant[@]}"; do
			case $ok755 in
			*"|$f|"*)
				tracked=$((tracked + 1))
				continue
				;;
			esac
			if [[ $other == *"|$f|"* ]]; then
				bad "$f is not committed as 100755"
				badm=1
			elif [[ -x $f ]]; then
				untracked+=("$f")
			else
				bad "$f is not executable"
				badm=1
			fi
		done
		((badm)) || ok "$tracked scripts are 100755 in git"
		if ((${#untracked[@]})); then
			skipped "untracked, mode checked on disk: ${untracked[*]}"
		fi
	else
		bad "git ls-files failed"
	fi
fi

# --- Summary ----------------------------------------------------------------
printf '\n'
if ((FAIL == 0)); then
	printf 'All %d checks passed' "$PASS"
	((SKIP)) && printf ' (%d skipped)' "$SKIP"
	printf '.\n'
	exit 0
fi
printf '%d passed, %d failed' "$PASS" "$FAIL"
((SKIP)) && printf ', %d skipped' "$SKIP"
printf '.\n'
exit 1
