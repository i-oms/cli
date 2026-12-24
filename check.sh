#!/usr/bin/env bash
# ============================================================================
#  check.sh — every fast check in one command.
#
#  Usage: ./check.sh [--quick]
#
#  Sections: syntax (bash -n over every script), portability (the two greps of
#  AGENTS.md §6), the shared theme (check-theme.sh), the shortcut keys
#  (check-keys.sh), the dispatcher (list, help, version, unknown-tool exit 2),
#  every tool's --help (at least 5 lines)
#  and --list (the exit codes §5 documents), the frame layout check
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
files=(cli.sh bootstrap.sh check*.sh lib/*.sh tools/*/run.sh tools/db/search.sh frames.sh tools/*/frames.sh)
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

crlf=(cli.sh bootstrap.sh check*.sh lib/*.sh tools/*/run.sh tools/db/search.sh frames.sh tools/*/frames.sh .gitattributes .github/workflows/*.yml)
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

# --- Every tool: --list -----------------------------------------------------
section "tool --list"
# Scratch paths so a run never reads the developer's watch lists, saved
# searches, thresholds or repo roots, and never probes their watched hosts.
export LOGS_SEARCHES="$SCRATCH/logs-searches.conf"
export PORTS_WATCH="$SCRATCH/ports-watch.conf"
export NET_WATCH="$SCRATCH/net-watch.conf"
export NET_CONF="$SCRATCH/net.conf"
export NET_STATE="$SCRATCH/net-state.conf"
export HEALTH_STATE="$SCRATCH/health-state"
export HEALTH_CONF="$SCRATCH/health-checks.conf"
export HEALTH_CUSTOM="$SCRATCH/health-custom.conf"
export GIT_TOOL_ROOTS="$SCRATCH/git-roots.conf"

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
