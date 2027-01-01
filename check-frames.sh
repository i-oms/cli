#!/usr/bin/env bash
# ============================================================================
#  check-frames.sh — render every committed frame and prove it fits.
#
#  Usage: ./check-frames.sh [--quick] [--jobs=N] [--selftest] [--keep] [-v] [TARGET…]
#
#  Each target has a frames.sh next to its entry: tools/<name>/frames.sh, and
#  frames.sh at the repo root for the dispatcher (`toolbox`). The harness
#  sources the entry script, then frames.sh, and renders every state at every
#  width × height × color depth. One POSIX awk run per width replays the
#  escape stream: every row must stay inside COLS, every cursor address inside
#  ROWS, and every escape must be one draw_frame emits.
#
#  --quick     the CI grid (40 64 80 120 200 × 8 16 24 50, 3 depths)
#  --full      the full sweep (widths 40-200, heights 8-50); the default
#  --jobs=N    targets checked at the same time; default: the CPU count
#  --selftest  check the checker itself on hand-made streams
#  --keep      keep the scratch folder when something fails
#  -v          one line per width
#  TARGET      toolbox, a tools/<name> folder, or `all` (the default)
#
#  Exit 0 = every frame fit, 1 = at least one did not, 2 = bad usage.
#  Needs bash, awk, mkdir, cat and rm; no network, no state outside scratch.
# ============================================================================
set -u

usage() {
	cat <<'EOF'
Usage: ./check-frames.sh [--quick] [--jobs=N] [--selftest] [--keep] [-v] [TARGET...]

  --quick     the CI grid (40 64 80 120 200 x 8 16 24 50, 3 depths)
  --full      the full sweep (widths 40-200, heights 8-50); the default
  --jobs=N    targets checked at the same time; default: the CPU count
  --selftest  check the replay checker on hand-made streams
  --keep      keep the scratch folder when something fails
  -v          one line per width
  TARGET      toolbox, a tools/<name> folder, or all (the default)

Renders every state of every target that has a frames.sh and checks the
escape stream against the viewport; exit 0 only when every frame fits.
EOF
}

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd) || exit 1
cd -- "$ROOT" || exit 1

QUICK=0
SELFTEST=0
KEEP=0
VERBOSE=0
ALL=0
JOBS=""
TARGET_ARGS=()
for arg in "$@"; do
	case $arg in
	--quick | -q) QUICK=1 ;;
	--full) QUICK=0 ;;
	--jobs=*)
		JOBS=${arg#--jobs=}
		if [[ ! $JOBS =~ ^[1-9][0-9]{0,2}$ ]]; then
			printf 'check-frames.sh: --jobs needs a number from 1 to 999, got "%s"\n' "$JOBS" >&2
			exit 2
		fi
		;;
	--selftest) SELFTEST=1 ;;
	--keep) KEEP=1 ;;
	--verbose | -v) VERBOSE=1 ;;
	-h | --help)
		usage
		exit 0
		;;
	all) ALL=1 ;;
	-*)
		printf 'check-frames.sh: unknown argument "%s"\n\n' "$arg" >&2
		usage >&2
		exit 2
		;;
	*) TARGET_ARGS+=("$arg") ;;
	esac
done
if ((${#TARGET_ARGS[@]} == 0)); then ALL=1; fi

SCRATCH=${TMPDIR:-/tmp}/cli-toolbox-frames.$$
if ! mkdir -p -- "$SCRATCH"; then
	printf 'check-frames.sh: cannot create %s\n' "$SCRATCH" >&2
	exit 1
fi
FAILED=0
cleanup() {
	if ((KEEP && FAILED)); then
		printf 'frames: scratch kept at %s\n' "$SCRATCH"
	else
		rm -rf -- "$SCRATCH"
	fi
}
trap cleanup EXIT

# --- The replay checker -----------------------------------------------------
# POSIX awk only (BWK, gawk, mawk, busybox awk). Input is one frame per marker
# line:
#   @@FRAME <cols> <rows> <label>
# followed by the render stream (no newline inside it) and a newline. Cells
# are UTF-8 lead bytes: the continuation bytes 0x80-0xBF are not cells. That
# matches the library's `${#}` width contract, which is ASCII by design.
AWK_FILE=$SCRATCH/frame-check.awk
cat >"$AWK_FILE" <<'AWK'
BEGIN {
	ESC = sprintf("%c", 27)
	CONT = "[" sprintf("%c", 128) "-" sprintf("%c", 191) "]"
	label = ""; COLS = 0; ROWS = 0
	frames = 0; badcount = 0
	row = 1; col = 1; moved = 0; dead = 0; bad = 0
}
function cells(s,   n) {
	n = length(s)
	if (n == 0) return 0
	return n - gsub(CONT, "", s)
}
function fail(why) {
	if (bad) return
	bad = 1
	printf "  FAIL  %s: %s\n", (label == "" ? "(no frame)" : label), why
}
function text(s,   n) {
	n = cells(s)
	if (n == 0) return
	if (!moved) { fail("text before the first cursor move"); return }
	if (col + n - 1 > COLS) fail("row " row " reaches column " (col + n - 1) " (COLS " COLS ")")
	col += n
}
function scan(s,   i, pre, rest, seq, a) {
	while ((i = index(s, ESC)) > 0) {
		pre = substr(s, 1, i - 1)
		text(pre)
		rest = substr(s, i)
		if (match(rest, "^" ESC "\\[[0-9]+;[0-9]+H")) {
			seq = substr(rest, 3, RLENGTH - 3)
			split(seq, a, ";")
			row = a[1] + 0
			col = a[2] + 0
			moved = 1
			if (row < 1 || row > ROWS) fail("cursor row " row " outside 1.." ROWS)
			if (col < 1 || col > COLS) fail("cursor column " col " outside 1.." COLS)
			s = substr(rest, RLENGTH + 1)
			continue
		}
		if (match(rest, "^" ESC "\\[[0-9;]*m")) { s = substr(rest, RLENGTH + 1); continue }
		if (match(rest, "^" ESC "\\[[0-9]*K")) { s = substr(rest, RLENGTH + 1); continue }
		# Action screens: the scroll region and auto-wrap off / on.
		if (match(rest, "^" ESC "\\[[0-9]+;[0-9]+r")) {
			split(substr(rest, 3, RLENGTH - 3), a, ";")
			if (a[1] + 0 >= a[2] + 0 || a[2] + 0 > ROWS) fail("scroll region " a[1] ".." a[2] " outside 1.." ROWS)
			s = substr(rest, RLENGTH + 1)
			continue
		}
		if (match(rest, "^" ESC "\\[[?]7[lh]")) { s = substr(rest, RLENGTH + 1); continue }
		if (match(rest, "^" ESC "\\[2J")) { s = substr(rest, RLENGTH + 1); continue }
		if (match(rest, "^" ESC "\\[H")) {
			row = 1
			col = 1
			moved = 1
			s = substr(rest, 4)
			continue
		}
		fail("unknown escape near \"" substr(rest, 1, 14) "\"")
		dead = 1
		return
	}
	if (!dead) text(s)
}
function finish() {
	if (label == "") return
	frames++
	if (!moved) fail("no cursor addressing")
	if (bad) badcount++
}
/^@@FRAME / {
	finish()
	split($0, p, " ")
	COLS = p[2] + 0
	ROWS = p[3] + 0
	label = p[4]
	row = 1; col = 1; moved = 0; dead = 0; bad = 0
	next
}
{ if (label != "") scan($0) }
END {
	finish()
	printf "@@CHECK %d %d\n", frames, badcount
	exit (badcount > 0 ? 1 : 0)
}
AWK

# --- Self-test --------------------------------------------------------------
selftest() {
	local d=$SCRATCH/selftest rc out badn=0
	mkdir -p -- "$d" || return 1

	printf '@@FRAME 80 24 good\n\033[2J\033[1;1H\033[0mhello\033[K\033[2;1H\033[38;2;1;2;3mworld\033[0m\033[K\n' >"$d/good"
	out=$(LC_ALL=C awk -f "$AWK_FILE" "$d/good" 2>&1)
	rc=$?
	if ((rc == 0)); then
		printf '  ok    selftest: a good stream is accepted\n'
	else
		printf '  FAIL  selftest: a good stream was rejected\n%s\n' "$out"
		badn=1
		FAILED=1
	fi

	printf '@@FRAME 80 24 wide\n\033[1;1Hxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\n' >"$d/wide"
	out=$(LC_ALL=C awk -f "$AWK_FILE" "$d/wide" 2>&1)
	rc=$?
	if ((rc != 0)) && [[ $out == *"reaches column"* ]]; then
		printf '  ok    selftest: a too-wide row is rejected\n'
	else
		printf '  FAIL  selftest: a too-wide row was not rejected\n%s\n' "$out"
		badn=1
		FAILED=1
	fi

	printf '@@FRAME 80 24 tall\n\033[25;1Hx\n' >"$d/tall"
	out=$(LC_ALL=C awk -f "$AWK_FILE" "$d/tall" 2>&1)
	rc=$?
	if ((rc != 0)) && [[ $out == *"cursor row"* ]]; then
		printf '  ok    selftest: a cursor below the last row is rejected\n'
	else
		printf '  FAIL  selftest: a cursor below the last row was not rejected\n%s\n' "$out"
		badn=1
		FAILED=1
	fi

	printf '@@FRAME 80 24 escape\n\033[5n\n' >"$d/escape"
	out=$(LC_ALL=C awk -f "$AWK_FILE" "$d/escape" 2>&1)
	rc=$?
	if ((rc != 0)) && [[ $out == *"unknown escape"* ]]; then
		printf '  ok    selftest: an unknown escape is rejected\n'
	else
		printf '  FAIL  selftest: an unknown escape was not rejected\n%s\n' "$out"
		badn=1
		FAILED=1
	fi
	return "$badn"
}

if ((SELFTEST)); then
	selftest || exit 1
	exit 0
fi

# --- Grid ------------------------------------------------------------------
Q_WIDTHS=(40 64 80 120 200)
Q_HEIGHTS=(8 16 24 50)
MODES=(truecolor 256 16)

# --- Targets ----------------------------------------------------------------
T_NAME=()
T_DIR=()
T_ENTRY=()
T_FRAMES=()
CE_ENTRY=""

conf_entry() { # tool.conf -> CE_ENTRY (first entry= wins, default run.sh)
	local f=$1 k v got=0
	CE_ENTRY=run.sh
	[[ -r $f ]] || return 0
	while IFS='=' read -r k v || [[ -n ${k:-} ]]; do
		k=${k%$'\r'}
		v=${v%$'\r'}
		if [[ $k == entry ]] && ((got == 0)); then
			CE_ENTRY=${v:-run.sh}
			got=1
		fi
	done <"$f"
	return 0
}

add_target() { # name dir entry frames
	T_NAME+=("$1")
	T_DIR+=("$2")
	T_ENTRY+=("$3")
	T_FRAMES+=("$4")
}

if ((ALL)); then
	if [[ -r $ROOT/frames.sh ]]; then
		add_target toolbox "$ROOT" cli.sh "$ROOT/frames.sh"
	fi
	for d in "$ROOT"/tools/*/; do
		d=${d%/}
		[[ -f $d/tool.conf && -r $d/frames.sh ]] || continue
		conf_entry "$d/tool.conf"
		add_target "${d##*/}" "$d" "$CE_ENTRY" "$d/frames.sh"
	done
	if ((${#T_NAME[@]} == 0)); then
		printf 'check-frames.sh: no frames.sh targets found\n' >&2
		exit 1
	fi
else
	for spec in "${TARGET_ARGS[@]+"${TARGET_ARGS[@]}"}"; do
		if [[ $spec == toolbox ]]; then
			if [[ ! -r $ROOT/frames.sh ]]; then
				printf 'check-frames.sh: no frames.sh at the repo root\n' >&2
				exit 1
			fi
			add_target toolbox "$ROOT" cli.sh "$ROOT/frames.sh"
			continue
		fi
		d=$ROOT/tools/$spec
		if [[ ! -f $d/tool.conf ]]; then
			printf 'check-frames.sh: unknown target "%s"\n' "$spec" >&2
			exit 2
		fi
		if [[ ! -r $d/frames.sh ]]; then
			printf 'check-frames.sh: %s has no frames.sh\n' "$spec" >&2
			exit 1
		fi
		conf_entry "$d/tool.conf"
		add_target "$spec" "$d" "$CE_ENTRY" "$d/frames.sh"
	done
fi

# --- Driver ----------------------------------------------------------------
# Two grids, and why: §6's sweep is two moves — every width x height for the
# main screens, then a re-check of every other state. Rendering every state at
# every one of the 6,923 sizes would take about an hour per tool, so:
#   boundary grid  the sizes where layout switches happen (40 64 80 120 200 x
#                  8 16 24 50), every state, every color depth — this is
#                  --quick and what CI runs;
#   deep grid      widths 40-200 x heights 8-50, the states printed by the
#                  optional frames_deep hook (the first state by default), in
#                  truecolor only (color depth changes bytes, not geometry;
#                  the boundary grid already covers all three depths).
# A state that fixes its own size (FR_COLS / FR_ROWS, the "too small" states)
# renders once per depth in the boundary grid and is skipped in the deep grid.
reset_frame_state() {
	HELP=0
	UPD_BADGE=""
	SETTINGS=0
	SET_ROW=0
	SEARCHING=0
	QUERY=""
	TOAST=""
	TOASTC=""
	TOAST_ACK=""
	DENSITY=auto
	FRAME_CLEAR=0
	SEL=0
	OFF=0
	BG_PID=0
	BUSY_MSG=""
	SIZES_PENDING=0
	FR_COLS=""
	FR_ROWS=""
	DET_OFF=0
	DET_FOCUS=0
	DET_KEY=""
}

emit_frame() { # width height mode state batch stderr -> 0, or 1 on a failed apply
	local w=$1 h=$2 mode=$3 st=$4 batch=$5 errf=$6 cols rows
	reset_frame_state
	fd_sweep # no read_ev here that would do it
	COLOR_MODE=$mode
	ACCENT=orange
	detect_colors
	COLS=$w
	ROWS=$h
	# "<state>+detmid" / "+detend": the state with its detail pane focused
	# and scrolled (harness-made for sheet tools, see "Detail scroll" below).
	local base=${st%+det*} dmod=""
	[[ $base != "$st" ]] && dmod=${st##*+det}
	if ! frames_apply "$base"; then
		printf '  FAIL  %s: frames_apply %s failed\n' "${T_NAME[$RUN_I]}" "$base"
		return 1
	fi
	if [[ -n $dmod ]]; then
		COLS=${FR_COLS:-$w}
		ROWS=${FR_ROWS:-$h}
		render >/dev/null 2>&1 # pins DET_KEY and measures DET_MAX
		DET_FOCUS=1
		DET_OFF=2
		[[ $dmod == end ]] && DET_OFF=99999
	fi
	cols=$w
	rows=$h
	[[ -n ${FR_COLS:-} ]] && cols=$FR_COLS
	[[ -n ${FR_ROWS:-} ]] && rows=$FR_ROWS
	COLS=$cols
	ROWS=$rows
	printf '@@FRAME %s %s %s\n' "$cols" "$rows" "$st/$mode" >>"$batch"
	render >>"$batch" 2>>"$errf"
	printf '\n' >>"$batch"
	return 0
}

check_batch() { # file label width
	local out arc last nf nb line
	out=$(LC_ALL=C awk -f "$AWK_FILE" "$1" 2>&1)
	arc=$?
	last=${out##*$'\n'}
	nf=0
	nb=0
	case $last in
	"@@CHECK "*)
		set -- $last
		nf=$2
		nb=$3
		;;
	esac
	FRAMES=$((FRAMES + nf))
	BAD=$((BAD + nb))
	if ((arc != 0)); then
		while IFS= read -r line; do
			case $line in
			"@@CHECK "*) ;;
			*) printf '%s\n' "$line" ;;
			esac
		done <<<"$out"
		if ((nb == 0)); then
			printf '  FAIL  %s at %s: the checker failed (awk exit %s)\n' \
				"${T_NAME[$RUN_I]}" "$2" "$arc"
		else
			printf '  FAIL  %s at %s: %s frame(s) outside the viewport\n' \
				"${T_NAME[$RUN_I]}" "$2" "$nb"
		fi
	elif ((VERBOSE)); then
		printf '  ok    %s %s: %s frame(s)\n' "${T_NAME[$RUN_I]}" "$2" "$nf"
	fi
}

run_target() { # index -> 0 when every rendered frame fits
	RUN_I=$1
	local name=${T_NAME[$1]} dir=${T_DIR[$1]} entry=${T_ENTRY[$1]} ffile=${T_FRAMES[$1]}
	local ts=$SCRATCH/targets/$name
	mkdir -p -- "$ts" || {
		printf '  FAIL  %s: cannot create the scratch folder\n' "$name"
		return 1
	}
	(
		cd -- "$dir" || exit 1
		unset TOOLBOX_HOST
		SETTINGS_FILE=$ts/settings.conf
		# The shared theme file too: fixtures never read or write the user's.
		TOOLBOX_THEME_FILE=$ts/settings.conf
		export SETTINGS_FILE TOOLBOX_THEME_FILE
		export TOOLBOX_NO_LOG=1
		# shellcheck disable=SC1090
		. "./$entry" || exit 1
		# shellcheck disable=SC1090
		. "$ffile" || exit 1
		SETTINGS_FILE=$ts/settings.conf
		export SETTINGS_FILE

		for fn in render build_list frames_seed frames_states frames_apply; do
			if ! declare -F "$fn" >/dev/null 2>&1; then
				printf '  FAIL  %s: %s is not defined\n' "$name" "$fn"
				exit 1
			fi
		done

		ACCENT=orange
		detect_colors
		make_blanks
		detect_os
		FR_QUICK=$QUICK
		frames_seed || {
			printf '  FAIL  %s: frames_seed failed\n' "$name"
			exit 1
		}
		frames_states >"$ts/states" || {
			printf '  FAIL  %s: frames_states failed\n' "$name"
			exit 1
		}

		STATES=()
		while IFS= read -r st; do
			[[ -n $st ]] && STATES+=("$st")
		done <"$ts/states"
		# Detail scroll: a sheet tool (sheet_render sets SHEET_TOOL) also
		# renders its frames_deep states (or the first) with the detail pane
		# focused and scrolled to row 3 and to the end.
		SHEET_TOOL=0
		if ((${#STATES[@]} > 0)); then
			reset_frame_state
			COLS=100
			ROWS=24
			frames_apply "${STATES[0]}" >/dev/null 2>&1 && render >/dev/null 2>&1
		fi
		if ((SHEET_TOOL)); then
			local -a dbase=()
			if declare -F frames_deep >/dev/null 2>&1 && frames_deep >"$ts/dbase" 2>/dev/null; then
				while IFS= read -r st; do
					[[ -n $st ]] && dbase+=("$st")
				done <"$ts/dbase"
			fi
			((${#dbase[@]} == 0)) && dbase=("${STATES[0]}")
			for st in "${dbase[@]}"; do
				STATES+=("$st+detmid" "$st+detend")
			done
		fi
		if ((${#STATES[@]} == 0)); then
			printf '  FAIL  %s: frames_states printed no states\n' "$name"
			exit 1
		fi

		# Probe each state once: a state that fixes its own size must not be
		# rendered 20,000 times at the same fixed size.
		S_OVC=()
		S_OVR=()
		for st in "${STATES[@]}"; do
			reset_frame_state
			COLS=80
			ROWS=24
			if ! frames_apply "${st%+det*}"; then
				printf '  FAIL  %s: frames_apply %s failed\n' "$name" "$st"
				exit 1
			fi
			S_OVC+=("${FR_COLS:-}")
			S_OVR+=("${FR_ROWS:-}")
		done

		DEEP=()
		if ((! QUICK)); then
			if declare -F frames_deep >/dev/null 2>&1; then
				if ! frames_deep >"$ts/deep" 2>/dev/null; then
					printf '  FAIL  %s: frames_deep failed\n' "$name"
					exit 1
				fi
				while IFS= read -r st; do
					[[ -n $st ]] && DEEP+=("$st")
				done <"$ts/deep"
			fi
			((${#DEEP[@]} == 0)) && DEEP=("${STATES[0]}")
			for st in "${DEEP[@]}"; do
				local found=0 s2
				for s2 in "${STATES[@]}"; do
					[[ $s2 == "$st" ]] && found=1
				done
				if ((! found)); then
					printf '  FAIL  %s: frames_deep names unknown state %s\n' "$name" "$st"
					exit 1
				fi
			done
		fi

		FRAMES=0
		BAD=0

		# Boundary grid: every state, every color depth.
		local si st w h mode
		for w in "${Q_WIDTHS[@]}"; do
			batch=$ts/q$w.batch
			: >"$batch" || exit 1 # scratch gone: the run was interrupted
			for h in "${Q_HEIGHTS[@]}"; do
				for mode in "${MODES[@]}"; do
					for ((si = 0; si < ${#STATES[@]}; si++)); do
						st=${STATES[$si]}
						# Fixed-size states: one frame per depth is enough.
						if [[ -n ${S_OVC[$si]}${S_OVR[$si]} ]] && ((w != Q_WIDTHS[0] || h != Q_HEIGHTS[0])); then
							continue
						fi
						emit_frame "$w" "$h" "$mode" "$st" "$batch" "$ts/stderr" || exit 1
					done
				done
			done
			check_batch "$batch" "boundary ${w}w" "$w"
		done

		if ((! QUICK)) && ((${#DEEP[@]})); then
			for ((w = 40; w <= 200; w++)); do
				batch=$ts/d$w.batch
				: >"$batch" || exit 1 # scratch gone: the run was interrupted
				for ((h = 8; h <= 50; h++)); do
					for st in "${DEEP[@]}"; do
						# A fixed-size deep state is the same frame every time.
						for ((si = 0; si < ${#STATES[@]}; si++)); do
							[[ ${STATES[$si]} == "$st" ]] || continue
							[[ -n ${S_OVC[$si]}${S_OVR[$si]} ]] && continue 2
						done
						emit_frame "$w" "$h" truecolor "$st" "$batch" "$ts/stderr" || exit 1
					done
				done
				check_batch "$batch" "full ${w}w" "$w"
			done
		fi

		if [[ -s $ts/stderr ]]; then
			printf '  FAIL  %s: render wrote to stderr:\n' "$name"
			n=0
			while IFS= read -r line; do
				printf '          %s\n' "$line"
				n=$((n + 1))
				((n >= 8)) && break
			done <"$ts/stderr"
			exit 1
		fi
		if ((BAD > 0)); then
			printf '  FAIL  %s: %s of %s frame(s) outside the viewport\n' \
				"$name" "$BAD" "$FRAMES"
			exit 1
		fi
		printf '  ok    %s: %s frame(s)\n' "$name" "$FRAMES"
		: >"$ts/finished"
	)
	rc=$?
	[[ -e $ts/finished ]] || {
		((rc == 0)) && rc=1
		printf '  FAIL  %s: the frame run aborted (exit %s)\n' "$name" "$rc"
	}
	return "$rc"
}

# Workers share the targets: a noclobber redirection claims one atomically
# (bash 3.2 has no `wait -n`). A target's output is printed in one piece when
# it finishes.
worker() {
	local i c
	for ((i = 0; i < ${#T_NAME[@]}; i++)); do
		c=$SCRATCH/claims/$i
		( set -C; : >"$c.lock" ) 2>/dev/null || continue
		mkdir -- "$c" || continue
		run_target "$i" >"$c/out" 2>&1 && : >"$c/ok"
		cat -- "$c/out"
	done
}

mkdir -- "$SCRATCH/claims" || exit 1
if [[ -z $JOBS ]]; then
	JOBS=$(getconf _NPROCESSORS_ONLN 2>/dev/null)
	[[ $JOBS =~ ^[1-9][0-9]{0,2}$ ]] || JOBS=4
fi
((JOBS > ${#T_NAME[@]})) && JOBS=${#T_NAME[@]}
for ((i = 0; i < JOBS; i++)); do worker & done
wait

FAILED=0
nfailed=0
for ((i = 0; i < ${#T_NAME[@]}; i++)); do
	if [[ ! -e $SCRATCH/claims/$i/ok ]]; then
		FAILED=1
		nfailed=$((nfailed + 1))
	fi
done

if ((nfailed)); then
	printf 'frames: %d of %d target(s) failed\n' "$nfailed" "${#T_NAME[@]}"
	exit 1
fi
printf 'frames: %d target(s) clean\n' "${#T_NAME[@]}"
exit 0
