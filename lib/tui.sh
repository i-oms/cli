#!/usr/bin/env bash
# ============================================================================
#  lib/tui.sh — shared runtime for the CLI Toolbox design system (DESIGN.md)
#
#  One copy of the theme for the dispatcher and every tool, so the palette,
#  accent overrides, text helpers, settings contract, overlay geometry, key
#  decoder and terminal lifecycle cannot drift apart again.
#
#  This file is a library, not a program: sourcing it only defines functions
#  and globals. It never draws, reads input, installs traps or writes files.
#  Callers do that.
#
#  Usage, from an entry script (resolve relative to itself, never $PWD):
#     TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"   # SCRIPT_DIR found without a
#     [[ -r $TUI_LIB ]] && . "$TUI_LIB"          # fork (see any tools/*/run.sh)
#  Then check `_TUI_LIB_LOADED` before entering the TUI.
#
#  The caller provides (set before calling into the library):
#     TUI_TITLE     wordmark text for the gradient   (e.g. "CLI TOOLBOX")
#     SETTINGS_FILE settings.conf next to the entry script (used only when
#                   there is no toolbox root; inside it TOOLBOX_THEME_FILE,
#                   the root settings.conf, holds the one shared theme)
#     COUNT, SEL    list state the helpers manipulate
#     COLS, ROWS    window size from refresh_size / get_size
#  and calls make_blanks once before the first render.
#
#  Floor: bash 3.2, the /bin/bash that ships with macOS. No lowercase or
#  uppercase parameter expansion, no associative arrays, no array-read
#  builtins, no namerefs, no fractional read timeouts, and never expand a
#  possibly-empty array under set -u.
# ============================================================================

# Sourcing twice must be harmless (a tool may source the dispatcher's helpers).
if [[ -n ${_TUI_LIB_LOADED:-} ]]; then return 0; fi
_TUI_LIB_LOADED=1

# The width helpers measure display cells with ${#s} and slicing, which
# count bytes under a C/POSIX locale on bash 3.2 and split multibyte
# glyphs (the ─ rules, █ bars). If the inherited locale is not
# multibyte, switch to a UTF-8 locale that verifies by test char;
# LC_ALL overrides LC_CTYPE when set, so it is saved and cleared, and
# both originals are restored untouched when no candidate works.
_tui_u8="─"
if ((${#_tui_u8} != 1)); then
	_tui_lc_all=${LC_ALL:-} _tui_lc_all_set=${LC_ALL+x}
	_tui_lc_ctype=${LC_CTYPE:-} _tui_lc_ctype_set=${LC_CTYPE+x}
	unset LC_ALL
	for _tui_lc in C.UTF-8 en_US.UTF-8; do
		LC_CTYPE=$_tui_lc
		((${#_tui_u8} == 1)) && break
	done
	if ((${#_tui_u8} != 1)); then
		if [[ -n $_tui_lc_all_set ]]; then LC_ALL=$_tui_lc_all; else unset LC_ALL; fi
		if [[ -n $_tui_lc_ctype_set ]]; then LC_CTYPE=$_tui_lc_ctype; else unset LC_CTYPE; fi
	fi
	unset _tui_lc_all _tui_lc_all_set _tui_lc_ctype _tui_lc_ctype_set _tui_lc
fi
unset _tui_u8

# macOS ships /bin/bash 3.2, which rejects fractional read timeouts. Whole
# seconds are fine there: an escape sequence arrives in one write, so only a
# bare Esc ever waits for the timeout.
if ((BASH_VERSINFO[0] >= 4)); then READ_TMO=0.04; else READ_TMO=1; fi

# Busy ticks (DESIGN.md §5 busy indicator). While a background job runs, a tool
# sets EV_TICK to TICK_TMO so read_ev returns EV=TICK when no key arrives and
# the spinner can advance. 0 means block until a key, the normal idle state.
# Bash 3.2 only takes whole seconds, so its spinner ticks once a second.
if ((BASH_VERSINFO[0] >= 4)); then TICK_TMO=0.12; else TICK_TMO=1; fi
EV_TICK=0
SPIN_FRAMES=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
SPIN_I=0
SPIN=${SPIN_FRAMES[0]}
BG_PID=0
BG_SEQ=0
BG_DIR=""
BG_OUT=""
# 1 only while bg_start is forking: bg_busy is already true then, so the busy
# line drawn by SPIN_DRAW shows the spinner during the fork itself (0.25-1.2 s
# on Windows), not after it. SPIN_DRAW names the function that rewrites just
# the footer status line (agents sets its own; a no-op before the first frame).
BG_STARTING=0
BG_T0=-1    # $SECONDS when the running job started, -1 before the first one
BG_CANCEL=0 # job_cancel killed the job: the next bg_poll reports it as died
SPIN_DRAW=sheet_spin_draw
# Determinate busy progress (DESIGN.md §5 "Busy indicator"): a tool that can
# count its job's steps sets BUSY_PCT (0-100) on each busy tick, builtins
# only; -1 (the default, reset by every bg_start) shows the plain spinner.
BUSY_PCT=-1
# Generic step counting for background jobs (prog_begin/prog_step/prog_poll
# below). BUSY_PFILE is the job's progress file: the parent writes the
# total, workers append one line per finished step. Named BUSY_* because
# the disk tool already owns PROG_FILE for its fd-9 job reader.
BUSY_PFILE=""
BUSY_PSEQ=0
BUSY_PN=0
BUSY_PT=0

# Hosted tools (DESIGN.md §6). The toolbox TUI starts a tool with
# TOOLBOX_HOST=1; the tool then offers `b`/`q` = back to the tool list and
# `Q`/Ctrl-C = quit the whole toolbox, and reports the choice with one of these
# exit codes. A standalone run (HOSTED=0) keeps q/Q = quit, exit 0.
HOST_RC_BACK=200
HOST_RC_QUIT=201
HOSTED=0
[[ ${TOOLBOX_HOST:-} == 1 ]] && HOSTED=1
# A text to open the search bar with, from `f` in the toolbox. Dropped here, so
# a tool opened from this one starts without it.
START_QUERY=${TOOLBOX_SEARCH:-}
unset TOOLBOX_SEARCH
# Read once, then dropped: an agent this tool starts must not inherit it, or a
# `toolbox agents` run inside that agent would think it is hosted.
unset TOOLBOX_HOST
EXIT_RC=0
# sudo, su and doas drop SSH_CONNECTION, and with it every "this is the way you
# are connected" guard. As root, take it back from the processes that started us.
ssh_conn_find() {
	local pid=$PPID v s n
	[[ -z ${SSH_CONNECTION:-} && ${EUID:-1} == 0 ]] || return 0
	for ((n = 0; n < 12 && pid > 1; n++)); do
		if [[ -r /proc/$pid/environ ]]; then
			while IFS= read -r -d '' v; do
				[[ $v == SSH_CONNECTION=?* ]] || continue
				export SSH_CONNECTION=${v#*=}
				return 0
			done <"/proc/$pid/environ"
			IFS= read -r s <"/proc/$pid/stat" || return 0
			s=${s##*) } # the name before it may hold spaces
			read -r _ pid _ <<<"$s"
		elif [[ ${OSTYPE:-} == darwin* ]]; then
			v=" $(ps eww -o command= -p "$pid" 2>/dev/null)"
			if [[ $v =~ \ SSH_CONNECTION=([^ ]+\ [0-9]+\ [^ ]+\ [0-9]+) ]]; then
				export SSH_CONNECTION=${BASH_REMATCH[1]}
				return 0
			fi
			pid=$(ps -o ppid= -p "$pid" 2>/dev/null)
			pid=${pid//[!0-9]/}
		else return 0; fi
		[[ $pid =~ ^[0-9]+$ ]] || return 0
	done
	return 0
} 2>/dev/null
ssh_conn_find
# The toolbox root, from this file's own place: where host_tool's callers find
# the other tools.
TUI_ROOT=${BASH_SOURCE[0]%/*}/..
# One theme for the whole toolbox (DESIGN.md §7): inside it every TUI reads and
# writes the root settings.conf, so the accent is the same in every tool. An
# exported TOOLBOX_THEME_FILE wins (check-frames.sh points it at scratch);
# with no toolbox root around, load/save fall back to the caller's
# SETTINGS_FILE.
if [[ -z ${TOOLBOX_THEME_FILE:-} && -r $TUI_ROOT/cli.sh ]]; then
	TOOLBOX_THEME_FILE=$TUI_ROOT/settings.conf
fi
HOST_TOOL_RC=0 # how the last tool opened from here ended (host_tool)
QUIT_NOW=0     # 1 = it chose "quit everything": sheet_loop ends

# One project version (see resolve_version below); "dev" until resolved.
TOOLBOX_VERSION=dev

# Update-available overlay (draw_update_box below): the caller sets these —
# the dispatcher does, from its once-a-day remote check. Tools leave them be.
UPD_POPUP=0
UPD_FROM=""
UPD_TO=""
UPD_CMD=""

# Defaults live here, once. Settings may override them at startup.
ACCENT=orange
COLOR_MODE=auto
DENSITY=auto
TUI_TITLE=${TUI_TITLE:-}

# ============================================================================
#  Palette (DESIGN.md §2) — "blueprint": an engineering drawing sheet
# ============================================================================
# Ink-on-navy drafting colors: ice-white text, pale-blue construction lines,
# navy surfaces and one redline accent (orange by default). Truecolor when
# available, then 256-color, then 16-color. Never paint a full background:
# only surfaces (selection, active tab, overlay box) get one.
detect_colors() {
	TC=0
	C256=0
	case ${COLOR_MODE:-auto} in
	truecolor) TC=1 ;;
	256) C256=1 ;;
	16) : ;;
	*)
		[[ "${COLORTERM:-}" == *truecolor* || "${COLORTERM:-}" == *24bit* ]] && TC=1
		if ((! TC)); then
			# `tput colors` is a fork: ask it once per process, and not at all
			# when TERM already says it (terminfo answers 256 for *256color).
			if [[ -z ${TERM_COLORS:-} ]]; then
				case ${TERM:-} in
				*256col*) TERM_COLORS=256 ;;
				*) TERM_COLORS=$(tput colors 2>/dev/null || echo 8) ;;
				esac
				[[ $TERM_COLORS =~ ^[0-9]+$ ]] || TERM_COLORS=8
			fi
			((TERM_COLORS >= 256)) && C256=1
		fi
		;;
	esac
	R=$'\e[0m'
	B=$'\e[1m'
	D=$'\e[2m'
	if ((TC)); then
		CY=$'\e[38;2;143;211;255m' # sky: free tier, info
		GR=$'\e[38;2;95;224;168m'  # mint: ready / installed
		YE=$'\e[38;2;255;210;122m' # amber: needs action
		RE=$'\e[38;2;255;147;136m' # coral: error
		DI=$'\e[38;2;120;146;186m' # dim: labels, hints
		TX=$'\e[38;2;222;233;250m' # ice: body text
		MU=$'\e[38;2;185;204;232m' # muted: values
		RU=$'\e[38;2;52;79;115m'   # construction line: rules, divider
		SB=$'\e[48;2;20;54;95m'    # raised navy sheet: selection, overlay
		TABFG=$'\e[38;2;10;35;66m' # navy ink on the active tab
	elif ((C256)); then
		CY=$'\e[38;5;117m'
		GR=$'\e[38;5;79m'
		YE=$'\e[38;5;222m'
		RE=$'\e[38;5;210m'
		DI=$'\e[38;5;67m'
		TX=$'\e[38;5;189m'
		MU=$'\e[38;5;153m'
		RU=$'\e[38;5;60m'
		SB=$'\e[48;5;17m'
		TABFG=$'\e[38;5;17m'
	else
		CY=$'\e[36m'
		GR=$'\e[32m'
		YE=$'\e[33m'
		RE=$'\e[31m'
		DI=$'\e[90m'
		TX=$'\e[37m'
		MU=$'\e[37m'
		RU=$'\e[34m'
		SB=$'\e[44m'
		TABFG=$'\e[30m'
	fi
	apply_accent
}

# The accent sets A (accent), A2 (secondary: paid tier), TABBG and the two
# wordmark gradient stops; everything else is fixed. TITLEG follows the accent
# and the caller's TUI_TITLE (the gradient is per-character).
apply_accent() {
	local tc a a2 c256 c2 c16 b16 g1 g2
	case $ACCENT in
	blue) tc="122;170;255" a2="185;168;255" c256=111 c2=147 c16=34 b16=44 g1="122 170 255" g2="143 211 255" ;;
	violet) tc="185;168;255" a2="122;170;255" c256=147 c2=111 c16=35 b16=45 g1="185 168 255" g2="122 170 255" ;;
	cyan) tc="143;211;255" a2="185;168;255" c256=117 c2=147 c16=36 b16=46 g1="143 211 255" g2="95 224 168" ;;
	green) tc="95;224;168" a2="143;211;255" c256=79 c2=117 c16=32 b16=42 g1="95 224 168" g2="143 211 255" ;;
	*) tc="255;122;89" a2="185;168;255" c256=209 c2=147 c16=91 b16=41 g1="255 122 89" g2="255 176 120" ;;
	esac
	if ((TC)); then
		A=$'\e[38;2;'"${tc}m"
		A2=$'\e[38;2;'"${a2}m"
		TABBG=$'\e[48;2;'"${tc}m"
	elif ((C256)); then
		A=$'\e[38;5;'"${c256}m"
		A2=$'\e[38;5;'"${c2}m"
		TABBG=$'\e[48;5;'"${c256}m"
	else
		A=$'\e['"${c16}m"
		A2=$'\e[35m'
		[[ $c16 == 35 ]] && A2=$'\e[34m'
		TABBG=$'\e['"${b16}m"
	fi
	grad TITLEG "$TUI_TITLE" $g1 $g2
}

# Horizontal gradient string used for the wordmark, written into a variable
# (a `$(grad …)` subshell is a fork on every start and settings change).
grad() { # var text r1 g1 b1 r2 g2 b2
	local _v=$1
	shift
	local s="$1" r1=$2 g1=$3 b1=$4 r2=$5 g2=$6 b2=$7
	if ((! TC)); then
		printf -v "$_v" '%s%s%s' "$B" "$A" "$s"
		return
	fi
	local n=${#s} i ch t out=""
	for ((i = 0; i < n; i++)); do
		ch=${s:i:1}
		((n > 1)) && t=$((i * 100 / (n - 1))) || t=0
		out+=$'\e[38;2;'"$((r1 + (r2 - r1) * t / 100));$((g1 + (g2 - g1) * t / 100));$((b1 + (b2 - b1) * t / 100))m$ch"
	done
	printf -v "$_v" '%s%s' "$B" "$out"
}

# ============================================================================
#  Text helpers (DESIGN.md §3)
# ============================================================================
# Every drawing helper writes into a variable instead of printing. A full
# repaint must not spawn subshells: on Windows/MSYS each fork costs ~10ms.
# Display width is counted in cells by treating every character as one cell,
# so only ASCII may pass through a printf field width.
BLANKS=""
make_blanks() { printf -v BLANKS '%*s' 600 ''; }

spaces_to() { # var width
	local n=$2
	((n < 0)) && n=0
	((n > 600)) && n=600
	printf -v "$1" '%s' "${BLANKS:0:$n}"
}

rule_to() { # var width
	local n=$2 _s
	((n < 0)) && n=0
	((n > 600)) && n=600
	_s="${BLANKS:0:$n}"
	printf -v "$1" '%s' "${_s// /─}"
}

SEL_FULL=0 # 1 only while sel_page builds the details: nothing is cut or wrapped

fit_to() { # var text width : truncate with an ellipsis, then pad to width
	# The pad is set by branch, never w - ${#s} after truncating: under a C
	# locale ${#s} counts bytes, … is 3, and ${BLANKS:0:-2} is 598 spaces.
	local s="$2" w=$3 pad
	((w < 1)) && {
		printf -v "$1" '%s' ''
		return
	}
	if ((${#s} > w)); then
		((SEL_FULL)) || s="${s:0:$((w - 1))}…"
		pad=0
	else
		pad=$((w - ${#s}))
	fi
	printf -v "$1" '%s%s' "$s" "${BLANKS:0:$pad}"
}

clip_to() { # var colored_text width : clip to display width, keep escape codes
	local s="$2" w=$3 out="" vis=0 i=0 n ch
	n=${#s}
	while ((i < n)); do
		if [[ ${s:i:1} == $'\e' ]]; then
			out+=${s:i:1}
			i=$((i + 1))
			if [[ ${s:i:1} == '[' ]]; then
				out+=${s:i:1}
				i=$((i + 1))
				while ((i < n)); do
					ch=${s:i:1}
					out+=$ch
					i=$((i + 1))
					[[ $ch == [A-Za-z] ]] && break
				done
			fi
			continue
		fi
		((vis >= w)) && break
		out+=${s:i:1}
		vis=$((vis + 1))
		i=$((i + 1))
	done
	printf -v "$1" '%s%s' "$out" "$R"
}

strip_to() { # var colored_text : plain text without escape codes
	local s="$2" out="" i=0 n ch
	n=${#s}
	while ((i < n)); do
		if [[ ${s:i:1} == $'\e' ]]; then
			i=$((i + 1))
			if [[ ${s:i:1} == '[' ]]; then
				i=$((i + 1))
				while ((i < n)); do
					ch=${s:i:1}
					i=$((i + 1))
					[[ $ch == [A-Za-z] ]] && break
				done
			fi
			continue
		fi
		out+=${s:i:1}
		i=$((i + 1))
	done
	printf -v "$1" '%s' "$out"
}

spread_to() { # var left_colored left_plain right_colored right_plain width
	local gap=$(($6 - ${#3} - ${#5} - 1))
	((gap > 600)) && gap=600
	if ((gap < 1)); then
		printf -v "$1" '%s' "$2"
		return
	fi
	printf -v "$1" '%s%s%s' "$2" "${BLANKS:0:$gap}" "$4"
}

# ============================================================================
#  Settings (DESIGN.md §7)
# ============================================================================
load_settings() { # TOOLBOX_THEME_FILE, else SETTINGS_FILE -> ACCENT, COLOR_MODE, DENSITY
	local f=${TOOLBOX_THEME_FILE:-$SETTINGS_FILE} k v
	PROD_PAT="" GATE_CONF=""
	if [[ ! -r $f ]]; then
		[[ -e $f ]] && GATE_CONF=1 # there, but not for us to read: it may say readonly=
		prod_set
		gate_set
		return 0
	fi
	while IFS='=' read -r k v || [[ -n ${k:-} ]]; do
		k=${k%$'\r'}
		v=${v%$'\r'}
		case $k in
		prod) PROD_PAT=$v ;;
		*readonly*) # typed by hand: spaces around it must not switch it off
			k=${k//[[:space:]]/}
			[[ $k == readonly ]] && GATE_CONF=${v//[[:space:]]/}
			;;
		accent) [[ $v =~ ^(orange|blue|violet|cyan|green)$ ]] && ACCENT=$v ;;
		colors) [[ $v =~ ^(auto|truecolor|256|16)$ ]] && COLOR_MODE=$v ;;
		layout) [[ $v =~ ^(auto|comfortable|compact)$ ]] && DENSITY=$v ;;
		esac
	done <"$f"
	prod_set
	gate_set
}

# The gate (DESIGN.md §6 "Dry run and read-only"): TOOLBOX_DRY=1 shows and logs
# every change without making it; TOOLBOX_READONLY=1, or `readonly=1` in
# settings.conf, refuses it and wins over a dry run. run_shown, quick, run_tty,
# w_root and lib/sched.sh stop here on their own, and a command counts as a
# change unless it is run with run_read. Code that changes something directly
# asks first:  gate "write $f" || return 1
# The toolbox's own settings, scan caches and action log are not gated.
GATE="" # "" | dry | ro
GATE_CONF=""
GATE_HIT=0   # the gate stopped something: result lines say so until the next key
GATE_READ=0  # 1 for the next run_shown / run_tty / confirm_yes: it only reads
gate_set() { # -> GATE ; anything but empty, 0, no, off or false switches a mode on
	local v
	GATE=""
	for v in "dry:${TOOLBOX_DRY:-}" "ro:${TOOLBOX_READONLY:-}" "ro:$GATE_CONF"; do
		case ${v#*:} in "" | 0 | no | off | false) ;; *) GATE=${v%%:*} ;; esac
	done
	return 0
}
gate_set

gate_stop() { # text : log what the gate stopped and make every result line say so
	GATE_HIT=1
	CLI_RAN=1
	if [[ $GATE == dry ]]; then
		act_log dry "$1"
		TOAST="dry run — nothing was changed"
	else
		TOAST="read-only mode — nothing was changed"
	fi
	TOASTC=${YE:-}
}

gate() { # text : 0 = no mode is on, go ahead; 1 = stopped (shown and, in a dry run, logged)
	local w="not allowed in read-only mode"
	[[ -n $GATE ]] || return 0
	gate_stop "$1"
	[[ $GATE == dry ]] && w="dry run, not done"
	if ((UI_ACTIVE)); then
		ctl_clean TOAST "$w: $1"
	else
		printf '  %s%s: %s%s\n' "${YE:-}" "$w" "$1" "${R:-}"
	fi
	return 1
}

# A production machine (DESIGN.md §6): `prod=` in settings.conf holds host name
# patterns ("db-* web1.example.com"), TOOLBOX_PROD=1 forces it. The header then
# says PROD and a yes to any yes / no question also needs the host's name typed.
PROD_ON=0 PROD_PAT="" PROD_HOST=""
prod_set() { # -> PROD_ON, PROD_HOST (fork-free)
	# Remote mode (cli.sh @host) hands over the name used there and the patterns.
	local p h=${HOSTNAME:-} r=${TOOLBOX_REMOTE:-} nc=0 IFS=$' ,\t'
	local pats="$PROD_PAT ${TOOLBOX_PROD_NAMES:-}"
	r=${r##*@}
	PROD_ON=0
	PROD_HOST=${h%%.*}
	[[ -n $PROD_HOST ]] || PROD_HOST=production
	if [[ ${TOOLBOX_PROD:-} == 1 ]]; then
		PROD_ON=1
		return 0
	fi
	[[ $pats != " " && -n $h$r ]] || return 0
	shopt -q nocasematch || {
		shopt -s nocasematch
		nc=1
	}
	set -f
	for p in $pats; do
		# shellcheck disable=SC2053 # a pattern on purpose
		[[ $h == $p || ${h%%.*} == $p || $r == $p || ${r%%.*} == $p ]] && PROD_ON=1
	done
	set +f
	((nc)) && shopt -u nocasematch
	return 0
}

prod_typed() { # after a yes: 0 when this is no production machine, or its name was typed
	local w=""
	((PROD_ON)) || return 0
	ask_name w "  PROD: type ${PROD_HOST} to go on: " "$PROD_HOST"
	[[ $w == "$PROD_HOST" ]] && return 0
	printf '  %snot confirmed: nothing was done%s\n' "$YE" "$R"
	return 1
}

save_settings() {
	printf 'accent=%s\ncolors=%s\nlayout=%s\n%s%s' \
		"$ACCENT" "$COLOR_MODE" "$DENSITY" "${PROD_PAT:+prod=$PROD_PAT$'\n'}" \
		"${GATE_CONF:+readonly=$GATE_CONF$'\n'}" >"${TOOLBOX_THEME_FILE:-$SETTINGS_FILE}" 2>/dev/null || true
}

cycle_word() { # current direction items...
	local cur=$1 dir=$2
	shift 2
	local -a items=("$@") i idx=0
	for i in "${!items[@]}"; do [[ ${items[$i]} == "$cur" ]] && idx=$i; done
	idx=$(((idx + dir + ${#items[@]}) % ${#items[@]}))
	CW=${items[$idx]} # a global, not stdout: no subshell per settings key
}

change_setting() { # direction : applies and persists one settings row
	local dir=$1 CW=""
	case $SET_ROW in
	0) cycle_word "$ACCENT" "$dir" orange blue violet cyan green && ACCENT=$CW ;;
	1) cycle_word "$COLOR_MODE" "$dir" auto truecolor 256 16 && COLOR_MODE=$CW ;;
	2) cycle_word "$DENSITY" "$dir" auto comfortable compact && DENSITY=$CW ;;
	esac
	detect_colors
	save_settings
}

# ============================================================================
#  Geometry, notification and list primitives
# ============================================================================
# Defensive defaults for the globals the helpers below read, so a tool that
# forgets one still renders instead of dying under set -u.
: "${COLS:=80}" "${ROWS:=24}" "${SEL:=0}" "${COUNT:=0}" \
	"${TOAST:=}" "${TOASTC:=}" "${SET_ROW:=0}" "${OFF:=0}"

refresh_size() { # ask the terminal, fall back to 80×24
	local sz
	sz=$(stty size 2>/dev/null)
	if [[ -n $sz ]]; then
		ROWS=${sz%% *}
		COLS=${sz##* }
	fi
	[[ $ROWS =~ ^[0-9]+$ ]] || ROWS=24
	[[ $COLS =~ ^[0-9]+$ ]] || COLS=80
}

# ----------------------------------------------------------------------------
#  Live resize (DESIGN.md §6). Every layout is computed from COLS/ROWS, so a
#  resize only has to be noticed. Bash does not interrupt a `read` for a
#  trapped signal (it restarts it; a blocking read even defers the trap), so
#  the idle wait in read_ev is a short timed read that checks the WINCHED flag
#  set by the trap. Terminals that never send SIGWINCH (some Windows consoles)
#  are covered by an `stty size` poll, which stops for good as soon as one
#  real SIGWINCH proves the signal works. The poll is a fork (up to a second
#  on a busy Windows host, and a key pressed meanwhile waits for it), so it
#  backs off while the size stays put: about 1 s, 2 s, then every 4 s, and
#  back to 1 s right after a change (a drag-resize is caught quickly).
# ----------------------------------------------------------------------------
if ((BASH_VERSINFO[0] >= 4)); then IDLE_TMO=0.25; else IDLE_TMO=1; fi
WINCHED=0     # a SIGWINCH arrived since the last check
WINCH_SEEN=0  # the terminal delivers SIGWINCH, so polling is unnecessary
POLL_GAP=1    # seconds between polls now (1, 2, 4); by the clock, so the
POLL_AT=0     # busy tick (0.12 s) polls no more often than the idle wait
FRAME_CLEAR=0 # the next draw_frame clears the screen first (after a resize)

on_winch() {
	WINCHED=1
	WINCH_SEEN=1
}

size_changed() { # 0 when COLS/ROWS changed (and were updated); forks only when due
	local oc=$COLS or=$ROWS
	if ((WINCHED)); then
		WINCHED=0
	elif ((! WINCH_SEEN)); then
		((SECONDS < POLL_AT)) && return 1
	else
		return 1
	fi
	refresh_size
	if ((COLS == oc && ROWS == or)); then
		((POLL_GAP < 4)) && POLL_GAP=$((POLL_GAP * 2))
		POLL_AT=$((SECONDS + POLL_GAP))
		return 1
	fi
	POLL_GAP=1
	POLL_AT=$((SECONDS + 1))
	FRAME_CLEAR=1
	return 0
}

# Cached size: the loop must not fork just to learn the window shape.
get_size() {
	((COLS < 1)) && COLS=80
	((ROWS < 1)) && ROWS=24
}

say() { printf '  %s\n' "$*"; } # a line on an action screen

toast() {
	((GATE_HIT)) && return 0 # "saved" would be a lie: the gate's own line stays
	TOAST="${1:-}"
	TOASTC="${2:-$MU}"
}

move_sel() { # rows to move, clamped to the filtered list
	((COUNT == 0)) && return
	SEL=$((SEL + $1))
	((SEL < 0)) && SEL=0
	((SEL >= COUNT)) && SEL=$((COUNT - 1))
	sel_skip $(($1 < 0 ? -1 : 1))
}

sel_skip() { # direction : step SEL off group heading rows (add_head), in the list
	# Headings are never selected; at an end of the list the step turns round.
	local d=${1:-1} n=0
	while ((COUNT > 0 && n < COUNT)) && [[ ${F_DC[SEL]:-} == h ]]; do
		SEL=$((SEL + d))
		if ((SEL < 0)); then
			SEL=0 d=1
		elif ((SEL >= COUNT)); then
			SEL=$((COUNT - 1)) d=-1
		fi
		n=$((n + 1))
	done
}

sel_view() { # visible rows : keep SEL off headings and on screen (OFF), its heading too
	sel_skip 1
	((SEL < OFF)) && OFF=$SEL
	((SEL >= OFF + $1)) && OFF=$((SEL - $1 + 1))
	# The first row of a group brings its heading into view.
	((SEL == OFF && OFF > 0 && $1 > 1)) && [[ ${F_DC[OFF - 1]:-} == h ]] && OFF=$((OFF - 1))
	((OFF < 0)) && OFF=0
	return 0
}

# Names and values that come from outside the toolbox (process names, file
# and folder names, key comments, config lines, DNS answers) may hold escape
# sequences or other control characters. Drawn raw they could move the
# cursor, recolor the screen or fake a prompt, so the sheet layer draws
# every control character as "?" (add_row, det_field, dl_wrap).
ctl_clean() { # var text : text with control characters as "?" (fork-free; only rewritten when needed)
	if [[ $2 == *[[:cntrl:]]* ]]; then
		printf -v "$1" '%s' "${2//[[:cntrl:]]/?}"
	else
		printf -v "$1" '%s' "$2"
	fi
}

det_field() { # label value : one aligned key/value row in the detail panel
	local lbl v dfv
	printf -v lbl '%-9s' "$1"
	ctl_clean dfv "$2"
	fit_to v "$dfv" $((DET_W - 9))
	DL+=("${DI}${lbl}${R}${MU}${v}${R}")
}

# ----------------------------------------------------------------------------
#  Blueprint chrome (DESIGN.md §5): the screen reads as a drawing sheet.
# ----------------------------------------------------------------------------
# TUI_DWG is the tool's drawing number shown in the header ("DWG AGT-001");
# empty means no tag.
TUI_DWG=${TUI_DWG:-}

det_head() { # name : the detail pane's caption "DETAIL A — name" and its rule
	# The caption turns accent while the pane has the focus (DET_FOCUS); the
	# rows after the rule are the part that scrolls (DET_BODY, det_trim).
	local _r _c=$DI
	((DET_FOCUS)) && _c="${B}${A}"
	DL+=("${_c}DETAIL A${R} ${RU}—${R} ${B}${A}$1${R}")
	rule_to _r "$DET_W"
	DL+=("${RU}${_r}${R}")
	DET_BODY=${#DL[@]}
}

joint_rule_to() { # var width col glyph : a rule with a junction glyph at col (0-based)
	local _a _b
	if (($3 < 0 || $3 >= $2)); then
		rule_to _a "$2"
		printf -v "$1" '%s' "$_a"
		return
	fi
	rule_to _a "$3"
	rule_to _b $(($2 - $3 - 1))
	printf -v "$1" '%s%s%s' "$_a" "$4" "$_b"
}

sheet_tag() { # n total -> SH (colored) / SHP (plain): "SHEET 01/04"
	local n t
	printf -v n '%02d' "$1"
	printf -v t '%02d' "$2"
	SHP="SHEET ${n}/${t}"
	SH="${DI}SHEET${R} ${A}${n}${R}${DI}/${t}${R}"
}

dwg_tag() { # -> DW (colored) / DWP (plain): "DWG AGT-001 · " or nothing
	if [[ -n $TUI_DWG ]]; then
		DWP="DWG ${TUI_DWG} · "
		DW="${DI}DWG${R} ${A}${TUI_DWG}${R} ${RU}·${R} "
	else
		DWP=""
		DW=""
	fi
}

search_bar() { # cols -> S_BAR: the prompt replaces whatever row it sits on
	local cols=$1 q=$QUERY plain="  / ${QUERY}▏"
	if ((${#plain} >= cols)); then
		local keep=$((cols - 6))
		((keep < 1)) && keep=1
		q="${QUERY: -keep}"
		plain="  / …${q}▏"
		S_BAR="  ${A}/${R} ${DI}…${R}${TX}${q}${R}${A}▏${R}"
	else
		S_BAR="  ${A}/${R} ${TX}${QUERY}${R}${A}▏${R}"
	fi
	# Belt and braces: a pathological width must never overflow the row.
	((${#plain} > cols)) && S_BAR="${S_BAR:0:cols}"
}

small_notice() { # message -> one clipped notice line on row 2 of L
	local msg="  ${YE}Terminal too small${R} — $1"
	clip_to msg "$msg" "$COLS"
	L=("")
	L+=("$msg")
}

# ============================================================================
#  Overlay box (DESIGN.md §5)
# ============================================================================
# One box renderer for every overlay. Callers fill BOX with already-colored
# body lines and set the three knobs, then call draw_box.
BOX=()
BOX_TITLE=""
BOX_PAD=4  # horizontal padding added to the widest line
BOX_MINW=0 # floor for the resulting width (0 = no floor)
# draw_box geometry and rows (one string per box row, no cursor moves).
# With BOX_DEFER set (draw_frame) it only fills these: draw_frame then writes
# each covered row as frame-left + box + frame-right, so no cell is painted
# twice in a frame (painting the frame and then the box over it flickers).
BOX_DEFER=0 BOX_TOP=0 BOX_LFT=0 BOX_W=0
BOX_SEG=()

draw_box() {
	# bash 3.2 + set -u treats "${BOX[@]}" on an empty array as unbound.
	((${#BOX[@]} == 0)) && BOX=("")
	local -a body=("${BOX[@]}")
	local l plain w=0 n i line pad rg
	for l in "${body[@]}"; do
		strip_to plain "$l"
		n=${#plain}
		((n > w)) && w=$n
	done
	w=$((w + BOX_PAD))
	((BOX_MINW > 0 && w < BOX_MINW)) && w=$BOX_MINW
	((w > COLS - 4)) && w=$((COLS - 4))
	((w < 10)) && w=10

	local h=$((${#body[@]} + 2))
	local top=$(((ROWS - h) / 2))
	((top < 2)) && top=2
	local lft=$(((COLS - w) / 2))
	((lft < 2)) && lft=2
	local title="${BOX_TITLE}"
	local buf="" rs="${R}${SB}"
	BOX_TOP=$top BOX_LFT=$lft BOX_W=$w
	BOX_SEG=()

	rule_to rg $((w - 3 - ${#title}))
	BOX_SEG+=("${SB}${A}╭─${R}${SB}${B}${TX}${title}${R}${SB}${A}${rg}╮${R}")
	for ((i = 0; i < ${#body[@]}; i++)); do
		# A reset inside a line would drop the SB surface for the rest of it.
		line="${body[$i]//"$R"/$rs}"
		strip_to plain "$line"
		((${#plain} > w - 4)) && {
			clip_to line "$line" $((w - 4))
			strip_to plain "$line"
		}
		local padn=$((w - 4 - ${#plain}))
		((padn < 0)) && padn=0
		spaces_to pad "$padn"
		BOX_SEG+=("${SB}${A}│${R}${SB} ${line}${SB}${pad}${A} │${R}")
	done
	rule_to rg $((w - 2))
	BOX_SEG+=("${SB}${A}╰${rg}╯${R}")
	# draw_frame merges BOX_SEG into its rows itself (BOX_DEFER).
	((BOX_DEFER)) && return 0
	for ((i = 0; i < h; i++)); do
		buf+=$'\e['"$((top + i));${lft}H${BOX_SEG[i]}"
	done
	printf '%s' "$buf"
}

cut_cells_to() { # lvar rvar colored_text a b : cells [0,a) padded to a, cells [b,end)
	# The line is split once on ESC, then each short piece is handled whole:
	# string operations on the long line cost O(length) each (multibyte), so
	# a per-character or per-run walk over it is too slow per frame. The right
	# part keeps every escape code, so its colors are right.
	local a=$4 b=$5 l="" r="" vis=0 t e n st i noglob=0 IFS=$'\e'
	local -a parts=()
	[[ $- == *f* ]] && noglob=1
	set -f
	[[ -n $3 ]] && parts=($3)
	((noglob)) || set +f
	for ((i = 0; i < ${#parts[@]}; i++)); do
		t=${parts[i]}
		if ((i > 0)); then # the piece follows an ESC: split off its code
			e=$'\e'
			if [[ $t == '['* ]]; then
				n=${t#?}
				n=${n%%[A-Za-z]*}
				e+=${t:0:${#n}+2}
				t=${t:${#n}+2}
			fi
			((vis < a)) && l+=$e
			r+=$e
		fi
		n=${#t}
		((n)) || continue
		((vis < a)) && l+=${t:0:a-vis}
		if ((vis + n > b)); then
			st=$((b - vis))
			((st < 0)) && st=0
			r+=${t:st}
		fi
		vis=$((vis + n))
	done
	((vis > a)) && vis=$a
	printf -v "$1" '%s%s%s' "$l" "$R" "${BLANKS:0:a-vis}"
	printf -v "$2" '%s' "$r"
}

# ============================================================================
#  Frame and terminal lifecycle (DESIGN.md §5, §6)
# ============================================================================
draw_frame() { # L -> one buffered write, then the active overlay on top
	local buf="" i
	# After a resize the terminal may have reflowed the old frame: wipe it once.
	if ((FRAME_CLEAR)); then
		buf=$'\e[2J'
		FRAME_CLEAR=0
	fi
	BOX_SEG=()
	BOX_DEFER=1
	if ((HELP)); then
		draw_help
	elif ((SETTINGS)); then
		draw_settings
	elif ((UPD_POPUP)) && ! ((${SEARCHING:-0})); then
		draw_update_box
	fi
	BOX_DEFER=0
	local nb=${#BOX_SEG[@]} k lp rp
	for ((i = 0; i < ${#L[@]}; i++)); do
		k=$((i + 1 - BOX_TOP))
		if ((nb && k >= 0 && k < nb)); then
			# frame left of the box (padded to it), the box row, the rest
			cut_cells_to lp rp "${L[$i]}" $((BOX_LFT - 1)) $((BOX_LFT - 1 + BOX_W))
			buf+=$'\e['"$((i + 1));1H${lp}${BOX_SEG[k]}${rp}${R}"$'\e[K'
		else
			buf+=$'\e['"$((i + 1));1H${L[$i]}"$'\e[K'
		fi
	done
	for ((k = ${#L[@]} + 1 - BOX_TOP; k < nb; k++)); do # box rows below the frame
		((k >= 0)) && buf+=$'\e['"$((BOX_TOP + k));${BOX_LFT}H${BOX_SEG[k]}"
	done
	printf '%s' "$buf"
}

UI_ACTIVE=0 # raw mode + mouse on
ALT_ON=0    # this process switched to the alternate screen and must leave it
TTY_STATE=""
TTY_AGAIN=0 # a signal ended the program inside a read: restore once more

# Entering the alternate screen while already on it only clears it, so a
# hosted tool (or the toolbox coming back from one) can always call this.
init_term() {
	((UI_ACTIVE)) && return
	# Every stty is a fork (about a second on a busy Windows host), so the
	# cooked state is saved once per process — restore_term/term_suspend put it
	# back, so it stays valid across term_open/term_close round trips — and raw
	# mode is one call (the fallback is for an stty that refuses -ixon).
	[[ -n $TTY_STATE ]] || TTY_STATE=$(stty -g 2>/dev/null) || TTY_STATE=""
	stty -echo -icanon min 1 time 0 -ixon 2>/dev/null ||
		stty -echo -icanon min 1 time 0 2>/dev/null
	printf '\e[?1049h\e[?25l\e[?1000h\e[?1006h'
	trap on_winch WINCH
	UI_ACTIVE=1
	ALT_ON=1
	[[ -n $LOCK_F ]] || lock_open
}

restore_term() {
	# A read that a signal trap leaves with `exit` puts its own (raw) terminal
	# state back after this; the EXIT trap runs later still and calls us again.
	if ((TTY_AGAIN)); then
		TTY_AGAIN=0
		if [[ -n $TTY_STATE ]]; then stty "$TTY_STATE" 2>/dev/null; else stty sane 2>/dev/null; fi
	fi
	if ((UI_ACTIVE || ACT_ON)); then
		[[ ${FUNCNAME[*]} == *read_ev* ]] && TTY_AGAIN=1 # no spaces to rely on: IFS is empty in there
		printf '\e[r\e[?1006l\e[?1000l'
		if [[ -n $TTY_STATE ]]; then stty "$TTY_STATE" 2>/dev/null; else stty sane 2>/dev/null; fi
		trap - WINCH
		UI_ACTIVE=0
		ACT_ON=0
	fi
	if ((ALT_ON)); then
		printf '\e[?25h\e[?1049l'
		ALT_ON=0
	fi
	return 0
}

# Seamless hand-off (DESIGN.md §6): leave raw mode and mouse reporting but stay
# on the alternate screen, so a hosted tool draws over this UI instead of the
# shell showing through. restore_term still leaves the screen later.
term_suspend() {
	((UI_ACTIVE)) || return 0
	printf '\e[?1006l\e[?1000l'
	if [[ -n $TTY_STATE ]]; then stty "$TTY_STATE" 2>/dev/null; else stty sane 2>/dev/null; fi
	UI_ACTIVE=0
}

# The frame shown between the toolbox and a tool it opens (DESIGN.md §6): the
# header with a breadcrumb, a rule, and a busy line. A TUI tool paints over it
# at once; a plain tool prints below it, cursor visible, still inside the app.
draw_handoff() { # name
	local _r
	rule_to _r "$COLS"
	printf '\e[2J\e[H  %s%s  %s› %s%s\n%s%s%s\n\n  %s%s opening %s…%s\n\n\n\e[?25h' \
		"$TITLEG" "$R" "$DI" "$1" "$R" "$RU" "$_r" "$R" "$YE" "${SPIN_FRAMES[0]}" "$1" "$R"
}

# A tool's final exit. Hosted, the screen goes back to the toolbox as it is
# (no flash of the shell); standalone, the terminal is fully restored.
leave_term() {
	if ((HOSTED)); then
		term_suspend
		ALT_ON=0 # the toolbox owns the alternate screen now
	else
		restore_term
	fi
}

# ============================================================================
#  Input (DESIGN.md §6 key map)
# ============================================================================
# Bash 3.2 keeps the handle of every `< <(…)` open until the outermost function
# returns, which for a screen is when it ends; near number 257 it crashes. They
# are numbered from 63 down. Its own saved handles start at 10: stop well above.
if ((BASH_VERSINFO[0] >= 4)); then fd_sweep() { :; }; else
	fd_sweep() {
		local i
		for ((i = 63; i >= 24; i--)); do
			[[ -e /dev/fd/$i ]] || return 0
			eval "exec $i<&-"
		done
	}
fi

read_ev() {                       # -> EV: UP DOWN LEFT RIGHT SLEFT SRIGHT HOME END PGUP PGDN TAB SHIFTTAB ENTER
	local c="" c2="" ch="" seq="" rc # BACKSPACE ESC ALT CTRLC CTRLT RESIZE EOF TICK KEY:x MOUSE:...
	((UI_ACTIVE)) && GATE_HIT=0
	fd_sweep
	if ((SEL_WANT)); then
		SEL_WANT=0
		select_mode
		return
	fi
	if [[ $EV_TICK != 0 ]]; then
		# Timed read while busy. A timeout is >128 on bash 4+ but 1 on bash 3.2
		# (the same status as EOF), so in tick mode any failure is a TICK; the
		# idle read below is what reports a real EOF.
		# A key that lands just as the time runs out is in c although read reports
		# a timeout: dropping it lost about 3% of steady typing. With -d "" that
		# holds for Enter too (an LF is then a character, not the delimiter).
		IFS= read -rsn1 -d "" -t "$EV_TICK" c
		rc=$?
		if ((rc != 0)) && [[ -z $c ]]; then
			if size_changed; then EV=RESIZE; else EV=TICK; fi
			return 0
		fi
	else
		# Idle: short timed reads, so a resize is noticed without a key press
		# (see size_changed). Nothing is returned, and nothing repaints, until a
		# key arrives or the size really changed.
		local t0
		while :; do
			t0=$SECONDS
			IFS= read -rsn1 -d "" -t "$IDLE_TMO" c
			rc=$?
			((rc == 0)) || [[ -n $c ]] && break
			# bash 4+: a timeout is >128, anything else is EOF. bash 3.2 returns 1
			# for both, but a real timeout waited a whole second, so SECONDS moved.
			if ((rc > 128 || (BASH_VERSINFO[0] < 4 && SECONDS != t0))); then
				if size_changed; then
					EV=RESIZE
					return 0
				fi
				continue
			fi
			EV=EOF
			return 1
		done
	fi
	case "$c" in
	# CR is Enter in raw mode; some terminals (Windows/ConPTY) send LF instead,
	# which arrives as a character thanks to -d "".
	$'\r' | $'\n')
		EV=ENTER
		return 0
		;;
	# An empty read with status 0 is then a NUL byte: Ctrl-Space, not a key here.
	'')
		EV=NONE
		return 0
		;;
	$'\t')
		EV=TAB
		return 0
		;;
	$'\x7f' | $'\b')
		EV=BACKSPACE
		return 0
		;;
	$'\x03')
		EV=CTRLC
		return 0
		;;
	$'\x14')
		# Not at once: after NONE the caller draws what it still owes (a frame
		# skipped while keys were waiting), and its next read opens the mode.
		if ((SEL_ON)); then EV=CTRLT; else EV=NONE SEL_WANT=1; fi
		return 0
		;;
	$'\x1b')
		if IFS= read -rsn1 -t "$READ_TMO" c2; then
			if [[ $c2 == '[' ]]; then
				seq=""
				while IFS= read -rsn1 -t "$READ_TMO" ch; do
					seq+="$ch"
					[[ $ch == [A-Za-z~] ]] && break
				done
				case "$seq" in
				A) EV=UP ;; B) EV=DOWN ;; C) EV=RIGHT ;; D) EV=LEFT ;;
				"1;2C") EV=SRIGHT ;; "1;2D") EV=SLEFT ;;
				"1;2A") EV=SUP ;; "1;2B") EV=SDOWN ;;
				H | 1~ | 7~) EV=HOME ;; F | 4~ | 8~) EV=END ;;
				5~) EV=PGUP ;; 6~) EV=PGDN ;; Z) EV=SHIFTTAB ;;
				"<"*) EV="MOUSE:${seq#<}" ;;
				*) EV=NONE ;;
				esac
				return 0
			elif [[ $c2 == 'O' ]]; then
				IFS= read -rsn1 -t "$READ_TMO" ch
				case "$ch" in
				A) EV=UP ;; B) EV=DOWN ;; C) EV=RIGHT ;; D) EV=LEFT ;;
				H) EV=HOME ;; F) EV=END ;; *) EV=NONE ;;
				esac
				return 0
			else
				EV=ALT
				return 0
			fi
		fi
		EV=ESC
		return 0
		;;
	*)
		EV="KEY:${c}"
		return 0
		;;
	esac
}

# ============================================================================
#  Select text mode (DESIGN.md §6)
# ============================================================================
# Mouse reporting takes the drag away from the terminal, so no text could be
# selected. Ctrl-T hands the mouse back and freezes the screen: anything drawn
# while a selection is up would drop it. read_ev calls this itself, so every
# loop (sheets, viewer, forms, prompts, agents, cli.sh) has the mode and sees
# only the event it ends with: NONE, which every loop answers by drawing again
# and nothing else. (Not RESIZE: that wipes the output on an action screen.)
SEL_ON=0
SEL_WANT=0 # Ctrl-T was pressed: the next read_ev enters the mode

select_mode() { # -> EV: NONE, RESIZE (the window changed meanwhile) or EOF
	local SEL_ON=1 EV_TICK=0 _det=0 _off=0 _max=0 _rc=0
	local -a SP_T=() SP_C=()
	printf '\e[?1006l\e[?1000l'
	sel_hint
	# Ctrl-C is "copy" to many hands: here it must not end the program. The key
	# is unbound, because read -n turns isig back on by itself; a trap would not
	# do, since the toolbox hosting this tool gets the signal too.
	stty intr undef 2>/dev/null
	while :; do
		read_ev || {
			_rc=1
			break
		}
		case $EV in
		ESC | CTRLT | KEY:q) break ;;
		RESIZE) break ;;
		TAB)
			# An action screen has no details behind it.
			((ACT_ON)) || ! declare -F build_details >/dev/null && continue
			_det=$((1 - _det)) _off=0
			if ((_det)); then
				sel_page
				sel_draw
			else
				FRAME_CLEAR=1
				render
				sel_hint
			fi
			;;
		UP | DOWN | PGUP | PGDN | HOME | END | KEY:[jkgG])
			((_det && _max > 0)) || continue
			case $EV in
			UP | KEY:k) _off=$((_off - 1)) ;;
			DOWN | KEY:j) _off=$((_off + 1)) ;;
			PGUP) _off=$((_off - ROWS + 2)) ;;
			PGDN) _off=$((_off + ROWS - 2)) ;;
			HOME | KEY:g) _off=0 ;;
			END | KEY:G) _off=$_max ;;
			esac
			((_off > _max)) && _off=$_max
			((_off < 0)) && _off=0
			sel_draw
			;;
		esac
	done
	stty intr '^C' 2>/dev/null
	printf '\e[?1000h\e[?1006h'
	((_rc)) && return 1
	[[ $EV == RESIZE ]] || EV=NONE
	((ACT_ON)) || FRAME_CLEAR=1
	return 0
}

sel_hint() { # the last row says which mode this is (uses select_mode's locals)
	# The way out comes first: a narrow window cuts the end.
	local h="Esc back"
	if ((_det)); then
		h+=" · Tab screen"
		((_max > 0)) && h+=" · ↑↓ $((_off + 1))-$((_off + ROWS - 1))/${#SP_T[@]}"
	elif ((! ACT_ON)) && declare -F build_details >/dev/null; then
		h+=" · Tab full details"
	fi
	if ((COLS >= 80)); then h+=" · drag to select, then copy as usual"; elif ((COLS >= 64)); then h+=" · drag to select"; fi
	h="${B}${A}SELECT TEXT${R} ${DI}${h}${R}"
	clip_to h "$h" $((COLS - 3))
	printf '\e[%s;1H  %s\e[K' "$ROWS" "$h"
}

# The selected item's details on the whole screen, as plain text from column 1
# so that a copy carries no list, divider, colors or margin. A line longer than
# the screen is cut into rows (SP_T) and the rows after its first are marked
# (SP_C); sel_draw prints them in one go, so the terminal itself wraps the line
# and copies it back as one.
sel_page() { # -> SP_T, SP_C, _max
	local SEL_FULL=1 DET_W=$COLS CTA_AT=-1 DET_BODY=0 DET_MAX=0 DET_THUMB_A=-1 DET_THUMB_B=-1
	local -a DL=()
	local i n s t c
	build_details 0
	n=${#DL[@]}
	((CTA_AT > 0 && CTA_AT < n)) && n=$CTA_AT # the key hints are not details
	SP_T=() SP_C=()
	for ((i = 0; i < n; i++)); do
		s=${DL[i]} t=""
		while [[ $s == *$'\e['* ]]; do # colors only: every value went through ctl_clean
			t+=${s%%$'\e['*}
			s=${s#*$'\e['}
			s=${s#*m}
		done
		t+=$s
		t=${t%"${t##*[! ]}"}
		c=0
		while :; do
			sel_cut "$t"
			SP_T+=("${t:0:SC}")
			SP_C+=("$c")
			t=${t:SC}
			c=1
			[[ -n $t ]] || break
		done
	done
	_max=$((${#SP_T[@]} - ROWS + 1))
	((_max < 0)) && _max=0
	return 0
}

sel_cut() { # text -> SC, how many of its characters fill one row
	# Only here do double-width characters (CJK, emoji) count as two cells: a
	# row cut too long would wrap over the next one.
	local s=${1:0:COLS} i n cp w=0
	SC=$COLS
	[[ $s == *[![:print:]]* || $s == *[!\ -~]* ]] || return 0
	n=${#s}
	for ((i = 0; i < n; i++)); do
		printf -v cp '%d' "'${s:i:1}" 2>/dev/null || cp=0
		w=$((w + 1))
		((cp >= 0x1100 && (cp <= 0x115F || (cp >= 0x2E80 && cp <= 0xA4CF) || (cp >= 0xAC00 && cp <= 0xD7A3) || (\
		cp >= 0xF900 && cp <= 0xFAFF) || (cp >= 0xFE30 && cp <= 0xFE6F) || (cp >= 0xFF00 && cp <= 0xFF60) || (\
		cp >= 0xFFE0 && cp <= 0xFFE6) || (cp >= 0x1F300 && cp <= 0x1FAFF) || (cp >= 0x20000 && cp <= 0x3FFFD)))) && w=$((w + 1))
		if ((w > COLS)); then
			SC=$((i > 0 ? i : 1))
			return 0
		fi
	done
}

sel_draw() {
	local i b=$'\e[0m\e[2J'
	for ((i = 0; i < ROWS - 1 && _off + i < ${#SP_T[@]}; i++)); do
		((i > 0 && SP_C[_off + i])) || b+=$'\e['"$((i + 1));1H"
		b+=${SP_T[_off + i]}
	done
	printf '%s' "$b"
	sel_hint
}

# ============================================================================
#  Busy work (DESIGN.md §5 busy indicator)
# ============================================================================
# Slow work runs as one background job so the UI never freezes. The job's
# stdout is only handed over as BG_OUT (by bg_poll, after the job's done
# marker appears), so a reader never sees half a result. Polling is fork-free:
# a file test plus the `kill -0` builtin. A tool drives it like this:
#   bg_start my_slow_fn arg   then EV_TICK=$TICK_TMO
#   on each TICK: spin_next; bg_poll && apply "$BG_OUT"
#   on exit:      bg_cleanup   (from the EXIT trap)

spin_next() { # advance SPIN to the next frame
	SPIN_I=$(((SPIN_I + 1) % ${#SPIN_FRAMES[@]}))
	SPIN=${SPIN_FRAMES[$SPIN_I]}
}

# --- Counting a background job's steps (BUSY_PCT above) ----------------------
# Contract: the parent calls prog_begin [TOTAL] before bg_start; workers inside
# the job (a sequential loop or parallel subshells) call prog_step as each
# unit finishes; prog_poll on the busy tick turns the file into BUSY_PCT —
# builtins only, monotonic, capped at 99 while the job runs, spinner (-1)
# when no total is known. A job that is a single command never calls these
# and keeps the spinner, which is its honest progress. prog_end removes the
# file (call it when the job is collected); bg_cleanup removes it too.

prog_begin() { # [total] : parent side, before bg_start
	# No total (or 0): create the file only — the job sets the real total
	# with prog_total once it knows it. A non-numeric total is a no-op.
	# The file lives in BG_DIR under a fresh name (a cancelled job's workers
	# can never count into the next one), so prog_end needs no `rm` fork:
	# bg_cleanup removes the whole directory.
	local total=${1:-}
	if [[ -n $total && ! $total =~ ^[0-9]+$ ]]; then return 0; fi
	BUSY_PFILE=""
	bg_dir || return 0
	BUSY_PSEQ=$((BUSY_PSEQ + 1))
	BUSY_PFILE="$BG_DIR/prog.${BUSY_PSEQ}"
	BUSY_PN=0
	BUSY_PT=0
	BUSY_PCT=-1
	: >"$BUSY_PFILE" 2>/dev/null || {
		BUSY_PFILE=""
		return 0
	}
	if [[ -n $total ]] && ((total > 0)); then
		printf 'T %s\n' "$total" >>"$BUSY_PFILE" 2>/dev/null
	fi
	export BUSY_PFILE
}

prog_step() { # worker side: one unit of the job finished (builtin append)
	[[ -n ${BUSY_PFILE:-} ]] || return 0
	printf '.\n' >>"$BUSY_PFILE" 2>/dev/null
}

prog_total() { # n : worker side — set/adjust the total (last T line wins)
	[[ -n ${BUSY_PFILE:-} && ${1:-} =~ ^[0-9]+$ ]] || return 0
	printf 'T %s\n' "$1" >>"$BUSY_PFILE" 2>/dev/null
}

prog_poll() { # parent busy tick: BUSY_PFILE -> BUSY_PCT, builtins only
	[[ -n ${BUSY_PFILE:-} && -f $BUSY_PFILE ]] || return 0
	local line n=0 t=0 p
	while IFS= read -r line || [[ -n $line ]]; do
		case $line in
		'T '*) t=${line#T } ;;
		'.') n=$((n + 1)) ;;
		esac
	done <"$BUSY_PFILE"
	[[ $t =~ ^[0-9]+$ ]] && ((t > 0)) || return 0
	BUSY_PN=$n
	BUSY_PT=$t
	p=$((n * 100 / t))
	((p > 99)) && p=99
	((p > BUSY_PCT)) && BUSY_PCT=$p
}

prog_set() { # done total : parent-side counting (tick/apply in the parent)
	local t=${2:-0} p
	if [[ $t =~ ^[0-9]+$ ]] && ((t > 0)); then
		p=$((${1:-0} * 100 / t))
		((p > 99)) && p=99
		((p > BUSY_PCT)) && BUSY_PCT=$p
	else
		BUSY_PCT=-1
	fi
}

prog_end() { # the job is collected/stopped: forget its progress file (no fork)
	BUSY_PFILE=""
	BUSY_PN=0
	BUSY_PT=0
	BUSY_PCT=-1
}

bg_dir() { # make BG_DIR once per process; 1 when no temp dir can be made
	[[ -n $BG_DIR && -d $BG_DIR ]] && return 0
	BG_DIR=$(mktemp -d "${TMPDIR:-/tmp}/tui.XXXXXX" 2>/dev/null) || {
		BG_DIR=""
		return 1
	}
}

bg_start() { # cmd [args...] -> run detached; 1 when no temp dir can be made
	bg_stop
	bg_dir || return 1
	# A fresh name per job instead of deleting the last one: no `rm` fork, and
	# a stale result can never be mistaken for this job's. bg_cleanup removes
	# the whole directory. The temp dir itself is made once per process.
	BG_SEQ=$((BG_SEQ + 1))
	BUSY_PCT=-1
	BG_OUT="$BG_DIR/out.$BG_SEQ"
	# The job writes BG_OUT.part (progress readers tail it) and then creates
	# BG_OUT.ok with a builtin redirection — no `mv` fork per job (about a
	# second each on a busy Windows host). bg_poll points BG_OUT at the
	# finished .part file once the marker is there.
	# The busy line goes up before the fork, so the key press shows at once.
	BG_STARTING=1
	((UI_ACTIVE)) && [[ -n $SPIN_DRAW ]] && "$SPIN_DRAW"
	# Job control (set -m) puts the job in its own process group, so bg_stop
	# ends everything it started, not only this subshell: an orphaned du or
	# docker would keep the machine busy. A command in it that asks on the
	# terminal is stopped by the system instead of taking the UI's keys.
	set -m
	(
		set +m
		"$@" >"$BG_OUT.part" 2>/dev/null
		: >"$BG_OUT.ok"
	) </dev/null >/dev/null 2>&1 &
	BG_PID=$!
	set +m
	BG_T0=$SECONDS
	CANCEL_AT=-9 # a first Esc on an earlier action does not count for this one
	BG_STARTING=0
	return 0
}

bg_busy() { ((BG_PID || BG_STARTING)); } # 0 while a job is starting, running or not yet collected

bg_poll() { # 0 when the job finished (output in BG_OUT); 1 running/idle; 2 died
	((BG_PID)) || return 1
	if ((BG_CANCEL)); then
		BG_CANCEL=0
		BG_PID=0
		return 2
	fi
	if [[ ! -e $BG_OUT.ok ]]; then
		kill -0 "$BG_PID" 2>/dev/null && return 1
		[[ -e $BG_OUT.ok ]] || {
			BG_PID=0
			return 2
		}
	fi
	wait "$BG_PID" 2>/dev/null
	BG_PID=0
	BG_OUT="$BG_OUT.part" # the finished output, read as BG_OUT by every tool
	return 0
}

bg_stop() { # cancel a running job and everything it started; its output is discarded
	((BG_PID)) || return 0
	# The whole group (see bg_start). CONT: a process stopped while asking on
	# the terminal only sees TERM once it continues.
	kill -TERM -- "-$BG_PID" 2>/dev/null || kill "$BG_PID" 2>/dev/null
	kill -CONT -- "-$BG_PID" 2>/dev/null
	wait "$BG_PID" 2>/dev/null
	BG_PID=0
	BG_CANCEL=0
}

# Esc on a running job (DESIGN.md §5 busy indicator). The killed job goes
# through the tool's own collect function as "died" (bg_poll 2), so every tool
# resets its state and, after an action, rescans. An action may be half done,
# so it needs a second Esc within 5 s.
JOB_COLLECT=job_collect # the tool's collect function (agents sets its own)
CANCEL_AT=-9
job_cancel() { # 0 when Esc was used on the running job
	((BG_PID)) || return 1
	[[ -e $BG_OUT.ok ]] && return 1 # finished just now: the loop collects it
	local p=$BG_PID what=${BUSY_MSG%…}
	if [[ ${JOB:-} == act ]] && ((SECONDS - CANCEL_AT > 5)); then
		CANCEL_AT=$SECONDS
		toast "Esc again stops it — it may be half done" "$YE"
		return 0
	fi
	CANCEL_AT=-9
	bg_stop
	[[ ${JOB:-} == act ]] && act_log - "$ACT_SHOWN"
	BG_PID=$p
	BG_CANCEL=1
	"$JOB_COLLECT"
	toast "cancelled${what:+: $what}" "$YE"
	return 0
}

bg_cleanup() { # stop the job and remove its temp dir (call from the EXIT trap)
	bg_stop
	BUSY_PFILE=""
	[[ -n $BG_DIR && -d $BG_DIR ]] && rm -rf -- "$BG_DIR" 2>/dev/null
	BG_DIR=""
	[[ -f $LOCK_F ]] && rm -f -- "$LOCK_F" 2>/dev/null
	return 0
}

# ============================================================================
#  Hosted exit (DESIGN.md §6): leave a tool started from the toolbox
# ============================================================================
host_exit() { # back|quit -> sets EXIT_RC, returns 1 so `handle_ev || break` ends the loop
	if ((HOSTED)); then
		if [[ $1 == back ]]; then EXIT_RC=$HOST_RC_BACK; else EXIT_RC=$HOST_RC_QUIT; fi
	else
		EXIT_RC=0
	fi
	return 1
}

# ============================================================================
#  Project version: one number for the toolbox and every tool
# ============================================================================
# The version is the release tag, nothing else: there is no number to bump in
# a file. `cli.sh install`, `update` and `version` (and bootstrap's no-git
# path) stamp `.toolbox-release` in the root: line 1 the vX.Y.Z tag, line 2
# the commit that tag points at. Reading it costs no fork (`git describe` takes
# ~1 s on Windows), so every tool can call this at startup.
git_head_sha() { # root -> HS = the checked-out commit, or 1 when unknown
	local g="$1/.git" h="" l s n
	HS=""
	if [[ -f $g ]]; then # a worktree: ".git" names the real git dir
		{ IFS= read -r l || true; } <"$g"
		l=${l%$'\r'}
		[[ $l == gitdir:\ * ]] || return 1
		g=${l#gitdir: }
		[[ $g == /* || $g == [A-Za-z]:* ]] || g="$1/$g"
	fi
	[[ -r $g/HEAD ]] || return 1
	{ IFS= read -r h || true; } <"$g/HEAD"
	h=${h%$'\r'}
	if [[ $h == ref:\ * ]]; then
		l=${h#ref: }
		h=""
		if [[ -r $g/$l ]]; then
			{ IFS= read -r h || true; } <"$g/$l"
			h=${h%$'\r'}
		elif [[ -r $g/packed-refs ]]; then
			while read -r s n; do
				if [[ $n == "$l" ]]; then
					h=$s
					break
				fi
			done <"$g/packed-refs"
		fi
	fi
	[[ $h =~ ^[0-9a-f]{40}([0-9a-f]{24})?$ ]] || return 1
	HS=$h
}

resolve_version() { # root -> TOOLBOX_VERSION: vX.Y.Z, vX.Y.Z+dev or dev
	local m="$1/.toolbox-release" t="" c=""
	if [[ -r $m ]]; then
		{
			IFS= read -r t || true
			IFS= read -r c || true
		} <"$m"
		t=${t%$'\r'}
		c=${c%$'\r'}
	fi
	if [[ ! $t =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
		TOOLBOX_VERSION=dev
		return 0
	fi
	TOOLBOX_VERSION=$t
	# A checkout that has moved past the stamped release is a development build.
	if [[ -n $c && -e $1/.git ]] && git_head_sha "$1" && [[ $HS != "$c" ]]; then
		TOOLBOX_VERSION="$t+dev"
	fi
	upd_badge_read "$1"
	return 0
}

# Update badge (DESIGN.md §5 Header): the newest release the toolbox's daily
# check cached in <root>/.update-check (cli.sh owns that file and the network
# check). Tools only read it here, once: builtins, no fork, no network.
UPD_BADGE=""       # vX.Y.Z when newer than this build's release, else ''
upd_badge_read() { # root -> UPD_BADGE from the cache's latest= line
	local f="$1/.update-check" k v latest=""
	if [[ -r $f ]]; then
		while IFS='=' read -r k v || [[ -n ${k:-} ]]; do
			[[ $k == latest ]] && latest=${v%$'\r'}
		done <"$f"
	fi
	upd_badge_set "$latest"
}

upd_badge_set() { # latest -> UPD_BADGE: latest when newer than TOOLBOX_VERSION's release
	UPD_BADGE=""
	local re='^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$' x y z
	[[ ${TOOLBOX_VERSION%+dev} =~ $re ]] || return 0
	x=${BASH_REMATCH[1]} y=${BASH_REMATCH[2]} z=${BASH_REMATCH[3]}
	[[ ${1:-} =~ $re ]] || return 0
	if ((BASH_REMATCH[1] > x || (BASH_REMATCH[1] == x && (\
		BASH_REMATCH[2] > y || (BASH_REMATCH[2] == y && BASH_REMATCH[3] > z))))); then
		UPD_BADGE=$1
	fi
	return 0
}

hdr_ver() { # cols title right_plain -> HV / HVP: header version (+ badge when it fits)
	HV="${DI}${TOOLBOX_VERSION}${R}"
	HVP=$TOOLBOX_VERSION
	local fl="" flp="" # never dropped: without room they take the version's place
	((PROD_ON)) && fl="${RE}${B}PROD${R}" flp="PROD"
	case $GATE in
	ro) fl+="${fl:+  }${YE}read-only${R}" flp+="${flp:+  }read-only" ;;
	dry) fl+="${fl:+  }${YE}dry${R}" flp+="${flp:+  }dry" ;;
	esac
	if [[ -n ${TOOLBOX_REMOTE:-} ]]; then # which machine this is: cut to the room there is
		local rh room=$(($1 - 2 - ${#2} - 2 - ${#flp} - 2 - 1 - ${#3}))
		ctl_clean rh "@$TOOLBOX_REMOTE"
		if ((${#rh} > room && room > 1)); then rh="${rh:0:$((room - 1))}…"; fi
		if ((room > 1)); then fl="${YE}${rh}${R}${fl:+  }$fl" flp="$rh${flp:+  }$flp"; fi
	fi
	if [[ -n $flp ]]; then
		if ((2 + ${#2} + 2 + ${#HVP} + 2 + ${#flp} + 1 + ${#3} < $1)); then
			HV+="  $fl"
			HVP+="  $flp"
		else
			HV=$fl
			HVP=$flp
		fi
	fi
	[[ -n $UPD_BADGE ]] || return 0
	local add="  ↑ ${UPD_BADGE}"
	# spread_to needs a gap of at least one cell: else drop the badge, not the right side
	((2 + ${#2} + 2 + ${#HVP} + ${#add} + 1 + ${#3} < $1)) || return 0
	HV+="  ${A}↑ ${UPD_BADGE}${R}"
	HVP+=$add
}

# ============================================================================
#  Shared overlays and prompts (DESIGN.md §5, §6) — one copy for every tool
# ============================================================================
# SET_XLAB / SET_XVAL: rows of the caller below them, each opened with Enter.
SET_XLAB=()
SET_XVAL=()
draw_settings() { # the settings overlay: Accent / Colors / Layout rows
	local -a labels=(Accent Colors Layout) vals=("$ACCENT" "$COLOR_MODE" "$DENSITY")
	local -a body=()
	local i mk lbl pad
	labels+=(${SET_XLAB[@]+"${SET_XLAB[@]}"})
	vals+=(${SET_XVAL[@]+"${SET_XVAL[@]}"})
	for ((i = 0; i < ${#labels[@]}; i++)); do
		mk=" "
		lbl="${DI}"
		if ((i == SET_ROW)); then
			mk="${A}▌${R}"
			lbl="${B}${TX}"
		fi
		spaces_to pad $((9 - ${#labels[$i]}))
		if ((i < 3)); then
			body+=("${mk}${lbl}${labels[$i]}${R}${pad} ${DI}◀${R} ${A}${vals[$i]}${R} ${DI}▶${R}")
		else
			body+=("${mk}${lbl}${labels[$i]}${R}${pad}   ${A}${vals[$i]:-}${R}")
		fi
	done
	if ((SET_ROW > 2)); then body+=("${DI}Enter open   ·   Esc close${R}"); else body+=("${DI}←→ change   ·   Esc close${R}"); fi

	BOX=("${body[@]}")
	BOX_TITLE=" SETTINGS "
	BOX_PAD=4
	BOX_MINW=30
	draw_box
}

draw_update_box() { # UPD_FROM / UPD_TO / UPD_CMD -> the "newer release" overlay
	local from to cmd
	ctl_clean from "${UPD_FROM:-}"
	ctl_clean to "${UPD_TO:-}"
	ctl_clean cmd "${UPD_CMD:-}"
	[[ -n $from && -n $to ]] || return 0
	BOX=("${TX}${from} ${DI}-> ${A}${to} ${TX}is available")
	[[ -n $cmd ]] && BOX+=("${DI}Run: ${B}${TX}${cmd}")
	BOX+=("${DI}any key to dismiss")
	BOX_TITLE=" UPDATE AVAILABLE "
	BOX_PAD=4
	BOX_MINW=30
	draw_box
}

help_det_lines() { # sheet tools: the detail-scroll keys, under the moving keys in BOX
	((SHEET_TOOL)) || return 0
	local k n=${#BOX[@]} at
	local l1="${B}]${R} ${DI}/${R} ${B}[${R}          details: scroll with ${B}↑ ↓${R} ${DI}/${R} back to the list"
	local l2="${B}Shift-↑ ↓${R}      scroll the details ${DI}(or the wheel over them)${R}"
	local l3="${B}=${R} ${DI}/${R} ${B},${R}          sort by the next column ${DI}/${R} reverse ${DI}(or click a heading)${R}"
	at=$n
	for ((k = 0; k < n; k++)); do
		[[ ${BOX[k]} == *PgUp* ]] && at=$((k + 1)) && break
	done
	if ((at == n)); then
		for ((k = 0; k < n; k++)); do
			[[ ${BOX[k]} == *"move selection"* ]] && at=$((k + 1)) && break
		done
	fi
	BOX=(${BOX[@]+"${BOX[@]:0:at}"} "$l1" "$l2" "$l3" ${BOX[@]+"${BOX[@]:at}"})
}

help_sel_line() { # every tool: the select text key, on the "toggle this help" row of BOX
	# No row of its own: a short terminal would lose another key for it.
	local k
	for ((k = 0; k < ${#BOX[@]}; k++)); do
		[[ ${BOX[k]} == *"toggle this help"* ]] || continue
		BOX[k]+=" ${DI}·${R} ${B}Ctrl-T${R} copy text"
		return 0
	done
}

help_box() { # BOX = the tool's help lines -> the HELP overlay, fitted to ROWS
	((${#BOX[@]} == 0)) && BOX=("")
	help_det_lines
	help_sel_line
	local l
	local -a body=("${BOX[@]}")
	# Short terminals cannot fit the spaced-out list: drop the blank separators
	# first, so the box never spills past the last row.
	if ((${#body[@]} + 3 > ROWS)); then
		local -a compact=()
		for l in "${body[@]}"; do [[ -n $l ]] && compact+=("$l"); done
		((${#compact[@]})) || compact=("")
		body=("${compact[@]}")
	fi
	# Even that can be too tall on an 8-15 row terminal: truncate, don't spill.
	if ((${#body[@]} + 3 > ROWS)); then
		local lim=$((ROWS - 3)) i2
		((lim < 2)) && lim=2
		local -a short=()
		for ((i2 = 0; i2 < lim - 1 && i2 < ${#body[@]}; i2++)); do short+=("${body[$i2]}"); done
		short+=("${DI}…${R}")
		body=("${short[@]}")
	fi
	BOX=("${body[@]}")
	BOX_TITLE=" HELP "
	BOX_PAD=6
	BOX_MINW=0
	draw_box
}

confirm_yes() { # prompt -> 0 when the user answered yes (a Yes / No dialog on an action screen)
	local a
	# Read-only: every yes leads to a change. GATE_READ=1 marks a question that does not.
	if [[ $GATE == ro ]] && ((! GATE_READ)); then
		gate "${1#"${1%%[! ]*}"}"
		return 1
	fi
	if ((ACT_ON)); then
		ACT_VIEWED=0
		act_label a "$1"
		act_answer_yn "$1" "$a" 1
		return
	fi
	if ((CLI_ON)); then
		cli_yes "$1"
		return
	fi
	printf '%s' "$1"
	read -r a || {
		printf '\n'
		return 1
	}
	printf '\n'
	[[ $a == [yY]* ]] && prod_typed
}

# ============================================================================
#  Platform detection — the one place that names the host OS (AGENTS.md §2)
# ============================================================================
on_windows() {
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}

detect_os() { # -> OS_NAME (macOS / Windows / Linux / uname) and SHELL_NAME
	case "${OSTYPE:-$(uname -s 2>/dev/null)}" in
	darwin*) OS_NAME="macOS" ;;
	msys* | cygwin* | win32) OS_NAME="Windows" ;;
	linux*) OS_NAME="Linux" ;;
	*) OS_NAME="$(uname -s 2>/dev/null || echo Unix)" ;;
	esac
	local sb="${SHELL:-}"
	sb="${sb##*/}"
	SHELL_NAME="${sb:-bash}"
}

host_keys() { # -> HK (colored) / HKP (plain): the footer's leave keys
	if ((HOSTED)); then
		HK="${B}q${R}${DI} back  ${R}${B}Q${R}${DI} quit${R}"
		HKP="q back  Q quit"
	else
		HK="${B}q${R}${DI} quit${R}"
		HKP="q quit"
	fi
}

# ============================================================================
#  Privilege helpers — root for the one step that needs it (sheet tools)
# ============================================================================
# SUDO is "sudo" only when we are not root, not on Windows (Git Bash runs as
# the user; Windows 11's own sudo.exe is not this) and sudo exists. A tool
# calls pick_sudo once in main; until then SUDO is empty (nothing elevates).
# These run only on action paths: never from --list or another path that
# must work without this library.
SUDO=""
pick_sudo() {
	SUDO=""
	on_windows && return 0
	((${EUID:-0} == 0)) && return 0
	command -v sudo >/dev/null 2>&1 && SUDO=sudo
	return 0
}

needs_sudo() { [[ -n $SUDO ]]; }

as_root() { # cmd... : through sudo when that is needed and possible
	if [[ -z $SUDO ]]; then
		"$@"
	elif ((CLI_ON && ! CLI_TTY)); then
		sudo -n "$@" # nobody can type a password: fail instead of waiting
	else sudo "$@"; fi
}

writable() { # path : 0 when we may change it (or create it in its folder)
	[[ -e $1 || -L $1 ]] && {
		[[ -w $1 ]]
		return
	}
	[[ -w ${1%/*} ]]
}

w_root() { # target cmd... : as root only when target is not writable
	local t=$1
	shift
	gate "$*" || return 1
	if writable "$t"; then "$@"; else as_root "$@"; fi
}

r_root() { # file cmd... : as root only when file is not readable
	local t=$1
	shift
	if [[ -r $t ]]; then "$@"; else as_root "$@"; fi
}

pick_editor() { # -> ED, the user's editor ($VISUAL, $EDITOR, nano, vim, vi)
	ED=${VISUAL:-${EDITOR:-}}
	[[ -n $ED ]] && return 0
	for ED in nano vim vi; do command -v "$ED" >/dev/null 2>&1 && return 0; done
	ED=vi
}

edit_file() { # file : open it in the editor (sudo -e when not writable)
	# -> 0 changed, 1 unchanged, 2 could not open. Used by nginx and services.
	local f=$1 before="" after="" t rd=$GATE_READ
	GATE_READ=0 # GATE_READ=1 edit_file: a scratch file, what it leads to is gated later
	# A symlinked site is edited at its target (sudo -e refuses symlinks).
	if [[ -L $f ]]; then
		t=$(readlink "$f" 2>/dev/null)
		[[ $t == /* ]] || t="${f%/*}/$t"
		f=$t
	fi
	((rd)) || gate "edit $f" || return 1 # "unchanged", also for a file that does not exist yet
	pick_editor
	[[ -r $f ]] && before=$(cksum <"$f" 2>/dev/null)
	if writable "$f"; then
		# The editor may carry flags ("code --wait"), so it is split on spaces.
		# shellcheck disable=SC2086
		GATE_READ=$rd run_tty $ED "$f"
	elif [[ -n $SUDO ]]; then
		GATE_READ=$rd run_tty env SUDO_EDITOR="$ED" sudo -e "$f"
	else
		printf '  %s%s is not writable and sudo is missing.%s
' "$RE" "$f" "$R"
		return 2
	fi
	if [[ -r $f ]]; then
		after=$(cksum <"$f" 2>/dev/null)
	elif [[ -n $SUDO ]]; then
		after=changed # unreadable without sudo: assume it changed and test
	fi
	[[ -n $before && $before == "$after" ]] && return 1
	# A temp copy is not the file: what installs it is logged instead.
	case $f in "${TMPDIR:-/tmp}"/*) ;; *) act_log 0 "edit $f" ;; esac
	return 0
}

# ============================================================================
#  Sheet layer (DESIGN.md §5 "Sheet tools") — the multi-sheet list + detail
#  frame shared by the docker, nginx, ssl and ssh tools
# ============================================================================
# A sheet tool shows numbered sheets (tabs), a list on the left and a detail
# pane on the right, and leaves the TUI for anything interactive. Everything
# generic about that lives here; the tool supplies data and these hooks:
#
#   build_list          fill F_IDX/F_NAME/F_ST/F_DC/F_AUX/F_MK (add_row), COUNT;
#                       a grouped list adds add_head rows (reset NHEAD to 0);
#                       list_sort follows COUNT, before SEL is clamped
#   build_details VIS   fill DL for the selection (det_head, det_field, …,
#                       cta_mark before the action hints, then det_trim VIS)
#   prim_label          PRIM = what Enter does for the selection
#   activate            Enter / o / a second click
#   draw_help           the HELP overlay (lines in BOX, then help_box)
#   sheet_keys          KK = the sheet's own "key|action" pairs, by priority
#   sheet_legend        ST_C / ST_P = the idle status legend of the sheet
#   sheet_counts        CNP = footer counters, e.g. "4 shown  ·  2 running"
#   header_right2 COLS  H2 / H2P = right side of header row 2 (SUBTITLE left)
#   empty_msg           EMSG = compact layout's empty-list line
#   job_collect         apply a finished background job; 0 when it did
#   handle_ev           the tool's keys; call sheet_ev first (0/1/2 below)
#   on_return           after term_close: usually a rescan
#   item_key SHEET IDX  IK = a row's identity for marks (only with marks)
#   jump_to IDX         JT = the tool that owns more of this row, "" = none
#                       (only with sheet_jump on the O key)
#   sheet_columns       COLH = the sheet's column headings, then its extra
#                       columns (optional; see "List columns" below)
#   row_cols IDX        ROWC = the extra values of one row, ROWA = its aux value
#                       when it differs from F_AUX (only with extra columns)
#   cmd_label CMD…      SHOWN = how run_shown prints a command (optional)
#
# and these globals: TUI_NAME ("Docker Manager", for "Press Enter to return
# to …"), SUBTITLE, SHEETS, SHEET, SEL_MEM, SHEET_FULL / SHEET_ABBR (tab
# labels), SHEET_COUNTED (1 = the tab shows CNT[i]), CNT, LOADED (0 shows …
# for counts), MARKS / NMARK (" " / 0 without marks), MARK_ACT (the bulk
# hint), JOB (the running background job; "act" is a quick action).
SHEET_COUNTED=()
MARK_ACT="d remove all"
TUI_NAME=${TUI_NAME:-}
SUBTITLE=""
TOAST_ACK="" # compact layout: a toast differing from this is new and takes the key row
CTA_AT=-1
KK=()
# Detail scroll (DESIGN.md §5 "Detail panel"): the rows between the caption
# (DET_BODY) and the action hints (CTA_AT) scroll. det_trim sets DET_MAX (0 =
# everything fits), DET_PAGE and the thumb rows on the divider; sheet_render
# resets DET_OFF when the selection changes (DET_KEY). DET_FOCUS = the keys
# scroll the pane; DET_X0 = its first screen column (0 = no pane on screen).
DET_OFF=0
DET_MAX=0
DET_PAGE=1
DET_FOCUS=0
DET_BODY=0
DET_KEY=""
DET_X0=0
DET_THUMB_A=-1
DET_THUMB_B=-1
SHEET_TOOL=0

dot_of() { # state code -> DC (color) and DG (glyph): g y r d
	case $1 in
	g) DC=$GR DG="●" ;;
	y) DC=$YE DG="●" ;;
	r) DC=$RE DG="●" ;;
	*) DC=$DI DG="○" ;;
	esac
}

ralign_to() { # var text width : right-align text (cells counted as characters)
	local _t=$2 _w=$3 _p
	((${#_t} > _w)) && _t="${_t:0:$((_w - 1))}…"
	spaces_to _p $((_w - ${#_t}))
	printf -v "$1" '%s%s' "$_p" "$_t"
}

kb_human() { # KB -> KBH, e.g. 1.4M ("-" for a negative value)
	local kb=$1
	if ((kb < 0)); then
		KBH="-"
	elif ((kb < 1024)); then
		KBH="${kb}K"
	elif ((kb < 1048576)); then
		KBH="$((kb / 1024)).$(((kb % 1024) * 10 / 1024))M"
	else
		KBH="$((kb / 1048576)).$(((kb % 1048576) * 10 / 1048576))G"
	fi
}

meter_to() { # var width pct [code] : a usage bar (DESIGN.md §5 "Meter"), colored by level or code
	local _w=$2 _p=$3 _f _i _c _a="" _b=""
	((_p < 0)) && _p=0
	((_p > 100)) && _p=100
	_f=$(((_p * _w + 50) / 100))
	((_p > 0 && _f == 0)) && _f=1
	for ((_i = 0; _i < _f; _i++)); do _a+="█"; done
	for ((_i = _f; _i < _w; _i++)); do _b+="░"; done
	case ${4:-} in
	g) _c=$GR ;;
	y) _c=$YE ;;
	r) _c=$RE ;;
	d) _c=$DI ;;
	*) if ((_p >= 90)); then _c=$RE; elif ((_p >= 75)); then _c=$YE; else _c=$GR; fi ;;
	esac
	printf -v "$1" '%s%s%s%s%s%s' "$_c" "$_a" "$R" "$DI" "$_b" "$R"
}

spark_to() { # var width "v1 v2 …" [max] [code] : a history line (DESIGN.md §5 "Sparkline"); "-" = nothing was measured
	local _w=$2 _m=${4:-0} _top _i _n _v _l _c _s="" _pad=""
	local -a _vs=() _g=("▁" "▂" "▃" "▄" "▅" "▆" "▇" "█")
	read -r -a _vs <<<"$3"
	_n=${#_vs[@]}
	_i=$((_n > _w ? _n - _w : 0))
	_top=$_m
	if ((_top <= 0)); then
		for ((_l = _i; _l < _n; _l++)); do [[ ${_vs[_l]} != - ]] && ((_vs[_l] > _top)) && _top=${_vs[_l]}; done
	fi
	for ((_l = _n - _i; _l < _w; _l++)); do _pad+="·"; done
	for (( ; _i < _n; _i++)); do
		_v=${_vs[_i]}
		[[ $_v == - ]] && _s+="·" && continue
		((_v < 0)) && _v=0
		if ((_top <= 0)); then _l=0; else _l=$((_v * 7 / _top)); fi
		((_l > 7)) && _l=7
		_s+=${_g[_l]}
	done
	_c=$GR
	if ((_m > 0 && _n > 0)) && [[ ${_vs[_n - 1]} != - ]]; then
		_v=$((${_vs[_n - 1]} * 100 / _m))
		if ((_v >= 90)); then _c=$RE; elif ((_v >= 75)); then _c=$YE; fi
	fi
	if [[ -n ${5:-} ]]; then
		code_color "$5"
		_c=$CC
	fi
	printf -v "$1" '%s%s%s%s%s%s' "$DI" "$_pad" "$R" "$_c" "$_s" "$R"
}

ruler_to() { # var width value warn crit max [code] : a warn/crit scale (DESIGN.md §5 "Threshold ruler")
	local _w=$2 _v=${3:-} _lw=${4:--} _lc=${5:--} _max=${6:-0} _code=${7:-}
	local _i _p=-1 _pw=-1 _pc=-1 _valc _s="" _ch
	((_w > 0)) || {
		printf -v "$1" '%s' ''
		return
	}
	((_max > 0)) || _max=1
	if [[ $_v =~ ^[0-9]+$ ]]; then
		_v=$((10#$_v))
		_p=$(((_v * (_w - 1) + _max / 2) / _max))
		((_p > _w - 1)) && _p=$((_w - 1))
	fi
	if [[ $_lw =~ ^[0-9]+$ ]]; then
		_lw=$((10#$_lw))
		_pw=$(((_lw * (_w - 1) + _max / 2) / _max))
		((_pw > _w - 1)) && _pw=$((_w - 1))
	fi
	if [[ $_lc =~ ^[0-9]+$ ]]; then
		_lc=$((10#$_lc))
		_pc=$(((_lc * (_w - 1) + _max / 2) / _max))
		((_pc > _w - 1)) && _pc=$((_w - 1))
	fi
	case $_code in
	g) _valc=$GR ;;
	y) _valc=$YE ;;
	r) _valc=$RE ;;
	d) _valc=$DI ;;
	*) _valc=$MU ;;
	esac
	for ((_i = 0; _i < _w; _i++)); do
		if ((_i == _p)); then
			_ch="${_valc}●${R}"
		elif ((_i == _pc)); then
			_ch="${RE}┼${R}"
		elif ((_i == _pw)); then
			_ch="${YE}┼${R}"
		else
			_ch="${RU}─${R}"
		fi
		_s+=$_ch
	done
	printf -v "$1" '%s' "$_s"
}

det_meter_row() { # label pct text [code] : a detail row "label   ████░░ text" (Meter)
	local lbl w mt
	printf -v lbl '%-9s' "$1"
	w=$((DET_W - 10 - ${#3}))
	((w > 20)) && w=20
	if ((w < 4)); then
		det_field "$1" "$3"
		return
	fi
	meter_to mt "$w" "$2" "${4:-}"
	DL+=("${DI}${lbl}${R}${mt} ${MU}${3}${R}")
}

det_ruler_row() { # label value warn crit max text [code] : a detail row "label   ──┼──●── text" (ruler)
	local lbl txt w rl
	printf -v lbl '%-9s' "$1"
	txt=${6:-$2}
	w=$((DET_W - 10 - ${#txt}))
	((w > 24)) && w=24
	if ((w < 4)); then
		det_field "$1" "$txt"
		return
	fi
	ruler_to rl "$w" "$2" "$3" "$4" "$5" "${7:-}"
	DL+=("${DI}${lbl}${R}${rl} ${MU}${txt}${R}")
}

det_spark_row() { # label histvar value max [code] : a detail row "label   ▂▃▅▇ value"
	# histvar names a variable holding the history ("v1 v2 …", oldest first).
	local lbl w sp hv=$2
	printf -v lbl '%-9s' "$1"
	w=$((DET_W - 10 - ${#3}))
	((w > 24)) && w=24
	if ((w < 4)); then
		det_field "$1" "$3"
		return
	fi
	spark_to sp "$w" "${!hv:-}" "$4" "${5:-}"
	DL+=("${DI}${lbl}${R}${sp} ${MU}${3}${R}")
}

det_long() { # label text [rows] : a long value over up to N rows (default 3)
	local lbl=$1 t=$2 max=${3:-3} w=$((DET_W - 9)) n=0
	((SEL_FULL)) && max=1
	((w < 8)) && w=8
	while [[ -n $t ]] && ((n < max)); do
		if ((n == max - 1)); then
			det_field "$lbl" "$t"
			return 0
		fi
		det_field "$lbl" "${t:0:w}"
		t=${t:w}
		lbl=""
		n=$((n + 1))
	done
	return 0
}

sel_gi() { # -> GI, the selected item's index in its sheet's arrays; 1 when none
	((COUNT > 0)) || return 1
	[[ ${F_DC[SEL]:-} == h ]] && return 1 # a group heading is no item
	GI=${F_IDX[$SEL]}
}

not_here() { # key what : a yellow "this key does nothing here" toast
	toast "$1: $2" "$YE"
}

# Two-line rows: a sheet that passes add_row a seventh argument gets it as a
# dim second line under each name (DESIGN.md §5). F_SUB holds the texts by row;
# its tool clears it in build_list, and list_fit sets the lines per row.
F_SUB=()
ROW_H=1
VIS=1
list_fit() { # list lines -> ROW_H (lines per row) and VIS (rows that fit)
	ROW_H=1
	((${#F_SUB[@]} > 0 && $1 >= 6)) && ROW_H=2
	VIS=$(($1 / ROW_H))
	((VIS < 1)) && VIS=1
	return 0
}

add_row() { # index name status code aux hay [second line] : one list row, if the search matches
	local mk=0
	# Marks count even when the search hides the row: a bulk action acts on
	# every marked item of the sheet, and the footer says how many that is.
	if [[ $MARKS != " " ]]; then
		item_key "$SHEET" "$1"
		if [[ -n $IK && $MARKS == *" $IK "* ]]; then
			mk=1
			NMARK=$((NMARK + 1))
		fi
	fi
	if [[ -n $QUERY ]]; then
		[[ $6 == *"$QUERY"* ]] || return 0
	fi
	if (($# > 6)); then
		local sub # printf -v cannot set an array element on bash 3.2
		ctl_clean sub "$7"
		F_SUB[${#F_IDX[@]}]=$sub
	fi
	F_MK+=("$mk")
	F_IDX+=("$1")
	if [[ $2$3$5 == *[[:cntrl:]]* ]]; then
		local arn ars ara
		ctl_clean arn "$2"
		ctl_clean ars "$3"
		ctl_clean ara "$5"
		F_NAME+=("$arn")
		F_ST+=("$ars")
		F_AUX+=("$ara")
	else
		F_NAME+=("$2")
		F_ST+=("$3")
		F_AUX+=("$5")
	fi
	F_DC+=("$4")
}

# Group headings: a list may split its rows into groups (DESIGN.md §5
# "Group headings"). add_head opens a group; add_head_end drops it again when
# the search left it empty, else writes its count. Heading rows have code h
# and index -1, are never selected (sel_skip) and are counted in NHEAD, so
# "shown" counters use COUNT - NHEAD.
NHEAD=0
HEAD_AT=-1
add_head() { # label : a heading row; its rows follow (add_row), then add_head_end
	HEAD_AT=${#F_IDX[@]}
	F_MK+=(0)
	F_IDX+=(-1)
	F_NAME+=("$1")
	F_ST+=("")
	F_DC+=(h)
	F_AUX+=("")
}

add_head_end() { # the group opened by add_head: its count, or gone when empty
	local n=$((${#F_IDX[@]} - HEAD_AT - 1))
	((HEAD_AT >= 0)) || return 0
	if ((n == 0)); then
		unset "F_MK[$HEAD_AT]" "F_IDX[$HEAD_AT]" "F_NAME[$HEAD_AT]" "F_ST[$HEAD_AT]" "F_DC[$HEAD_AT]" "F_AUX[$HEAD_AT]"
	else
		F_ST[HEAD_AT]=$n
		NHEAD=$((NHEAD + 1))
	fi
	HEAD_AT=-1
	return 0
}

set_sheet() { # sheet number
	SEL_MEM[SHEET]=$SEL
	MARKS=" " # marks belong to one sheet; switching drops them
	SHEET=$1
	SEL=${SEL_MEM[$1]:-0}
	OFF=0
	HOFF=0
	build_list
}

cycle_sheet() { # +1 / -1
	set_sheet $(((SHEET + $1 + SHEETS) % SHEETS))
}

# --- Detail pane helpers (det_field / det_head are above) ---------------------
dl_wrap() { # color text [max lines] : word-wrap text into DL at DET_W
	local line="" word dwt dws=$'\t\n\r' noglob=0 max=${3:-0} n=0 more=0 marker=""
	ctl_clean dwt "${2//[$dws]/ }"
	# The split below must not glob: a '*' or '[...]' in outside text (a
	# query, a path) would expand against the caller's directory.
	case $- in *f*) ;; *)
		set -f
		noglob=1
		;;
	esac
	for word in $dwt; do
		if ((max && n >= max)); then
			more=$((more + 1))
			continue
		fi
		if ((${#line} == 0)); then
			line=$word
		elif ((SEL_FULL || ${#line} + 1 + ${#word} <= DET_W)); then
			line+=" $word"
		elif ((max && n + 1 >= max)); then
			more=$((more + 1)) # the last kept line is full: count the rest
		else
			DL+=("$1${line}${R}")
			n=$((n + 1))
			line=$word
		fi
	done
	((noglob)) && set +f
	if ((more)); then
		# Show the overflow count on the last kept line, trimming whole
		# words from its end until the marker fits (render still clips a
		# single overlong word, as before).
		while [[ -n $line && $line == *" "* ]]; do
			marker=" (+$more more)"
			((${#line} + ${#marker} <= DET_W)) && break
			more=$((more + 1))
			line=${line% *}
		done
		marker=" (+$more more)"
		line+="$marker"
	fi
	[[ -n $line ]] && DL+=("$1${line}${R}")
}

DET_LIST_MAX=200
det_list() { # label list sep : one row per item, at most DET_LIST_MAX, then "(+n more)"
	# The pane scrolls (det_trim), so long lists show in full up to the cap.
	local lbl=$1 s=$2 sep=$3 item n=0 more=0
	[[ -n $s ]] || {
		det_field "$lbl" "-"
		return
	}
	while [[ -n $s ]]; do
		item=${s%%"$sep"*}
		if [[ $item == "$s" ]]; then s=""; else s=${s#*"$sep"}; fi
		[[ -n $item ]] || continue
		if ((n < DET_LIST_MAX)); then
			det_field "$lbl" "$item"
			lbl=""
		else
			more=$((more + 1))
		fi
		n=$((n + 1))
	done
	((more)) && det_field "" "(+$more more)"
	return 0
}

det_state() { # code text : the colored state row
	local lbl
	dot_of "$1"
	printf -v lbl '%-9s' "state"
	DL+=("${DI}${lbl}${R}${DC}${DG} $2${R}")
}

dl_keys() { # "k|action"... : key hints, wrapped to DET_W
	local p k a line="" plain="" piece pp
	for p in "$@"; do
		k=${p%%|*}
		a=${p#*|}
		piece="${B}${k}${R}${DI} ${a}${R}"
		pp="$k $a"
		if [[ -z $plain ]]; then
			line=$piece plain=$pp
		elif ((${#plain} + 3 + ${#pp} <= DET_W)); then
			line+="${DI} · ${R}${piece}"
			plain+=" · $pp"
		else
			DL+=("$line")
			line=$piece plain=$pp
		fi
	done
	[[ -n $plain ]] && DL+=("$line")
}

dl_cta() { # code text action : the "● ready · Enter to …" line
	dot_of "$1"
	DL+=("${DC}${DG}${R}${TX} $2${R}  ${DI}·${R}  ${B}Enter${R}${DI} $3${R}")
}

cta_mark() { # the action hints start here: a blank line, then the hints
	CTA_AT=${#DL[@]}
	DL+=("")
}

det_trim() { # visible rows : too tall for the pane -> scroll the body (DESIGN.md §5)
	# The caption (rows before DET_BODY) and the action hints (from CTA_AT)
	# stay put; the rows between them are a window DET_OFF rows down. A pane
	# without hints scrolls to its end. Sets DET_MAX (0 = all of it fits),
	# DET_PAGE, the divider's thumb rows and the "▲ 3-20/48 ▼" rule.
	local h=${1:-0} n=${#DL[@]} b0=${DET_BODY:-0} ft=$CTA_AT bh blen i ts tp
	DET_MAX=0 DET_THUMB_A=-1 DET_THUMB_B=-1
	((h > 0 && n > h)) || return 0
	((ft > 0 && ft <= n)) || ft=$n
	((b0 > ft)) && b0=0
	bh=$((h - b0 - (n - ft)))
	((bh < 1)) && bh=1 # as before: the caption, its rule and at least one row
	((bh > h - b0)) && bh=$((h - b0))
	blen=$((ft - b0))
	((bh > 0 && blen > bh)) || return 0
	DET_MAX=$((blen - bh))
	((DET_OFF > DET_MAX)) && DET_OFF=$DET_MAX
	((DET_OFF < 0)) && DET_OFF=0
	DET_PAGE=$((bh > 2 ? bh - 1 : 1))
	local -a out=()
	for ((i = 0; i < b0; i++)); do out+=("${DL[$i]}"); done
	for ((i = b0 + DET_OFF; i < b0 + DET_OFF + bh; i++)); do out+=("${DL[$i]}"); done
	for ((i = ft; i < n; i++)); do out+=("${DL[$i]}"); done
	DL=("${out[@]}")
	ts=$((bh * bh / blen))
	((ts < 1)) && ts=1
	tp=$(((DET_OFF * (bh - ts) + DET_MAX / 2) / DET_MAX))
	DET_THUMB_A=$((b0 + tp))
	DET_THUMB_B=$((DET_THUMB_A + ts - 1))
	((b0 >= 1)) && det_scroll_rule $((b0 - 1)) "$((DET_OFF + 1))-$((DET_OFF + bh))/$blen"
	return 0
}

det_scroll_rule() { # row range : rewrite the caption rule as "──── ] scroll ▲ 3-20/48 ▼"
	local up=$DI dn=$DI c=$MU hint="" hp="" w _r
	((DET_FOCUS)) && c=$A
	((DET_OFF > 0)) && up=$c
	((DET_OFF < DET_MAX)) && dn=$c
	if ((! DET_FOCUS)); then
		hint="${B}]${R}${DI} scroll${R} "
		hp="] scroll "
	fi
	# cells: the rule (w), a space, the hint, then "▲ range ▼" (range + 4)
	w=$((DET_W - ${#2} - ${#hp} - 5))
	if ((w < 3)); then
		hint="" hp=""
		w=$((DET_W - ${#2} - 5))
	fi
	((w < 3)) && return 0
	rule_to _r "$w"
	DL[$1]="${RU}${_r}${R} ${hint}${up}▲${R} ${DI}$2${R} ${dn}▼${R}"
}

det_scroll() { # rows (+ down, - up) : move the detail window, clamped
	DET_OFF=$((DET_OFF + $1))
	((DET_OFF > DET_MAX)) && DET_OFF=$DET_MAX
	((DET_OFF < 0)) && DET_OFF=0
	return 0
}

# --- Detail graphs (DESIGN.md §5 "Bar chart", "Proportion bar", "History strip")
# Items are "name|value|…" strings; values are integers. Like the Meter, the
# glyphs are single-cell but multi-byte, so they are built cell by cell and
# never pass through a printf field width; the number always sits beside them.
code_color() { # code -> CC: g mint, y amber, r coral, c sky, a accent, d dim, else muted
	case $1 in
	g) CC=$GR ;;
	y) CC=$YE ;;
	r) CC=$RE ;;
	c) CC=$CY ;;
	a) CC=$A ;;
	d) CC=$DI ;;
	*) CC=$MU ;;
	esac
}

det_sub() { # title : a section line "title ─────" that groups the rows below it
	local _r w=$((DET_W - ${#1} - 1))
	if ((w < 2)); then
		DL+=("${DI}$1${R}")
		return 0
	fi
	rule_to _r "$w"
	DL+=("${DI}$1${R} ${RU}${_r}${R}")
}

det_bars() { # max "name|value|text[|code]"... : a bar chart, one row per item
	# All bars share one scale: max, or the largest value when max is 0.
	# Eighth-cell precision; a value above 0 always shows a sliver. The
	# default color is sky; a code (code_color) overrides it per bar.
	local max=$1 mx=0 it nm v t c nw=0 tw=0 bw e f i bar nmv cap
	local -a gl=("" "▏" "▎" "▍" "▌" "▋" "▊" "▉")
	shift
	(($# > 0)) || return 0
	for it in "$@"; do
		nm=${it%%|*} it=${it#*|}
		v=${it%%|*} it=${it#*|}
		t=${it%%|*}
		((${#nm} > nw)) && nw=${#nm}
		((${#t} > tw)) && tw=${#t}
		[[ $v =~ ^[0-9]+$ ]] && ((10#$v > mx)) && mx=$((10#$v))
	done
	((max > 0)) || max=$mx
	cap=$((DET_W / 3))
	((cap > 18)) && cap=18
	((cap < 6)) && cap=6
	((nw > cap)) && nw=$cap
	bw=$((DET_W - nw - tw - 2))
	((bw > 24)) && bw=24
	for it in "$@"; do
		nm=${it%%|*} it=${it#*|}
		v=${it%%|*} it=${it#*|}
		t=${it%%|*}
		c=""
		[[ $it == *"|"* ]] && c=${it#*|}
		if ((bw < 4)); then
			det_field "$nm" "$t"
			continue
		fi
		[[ $v =~ ^[0-9]+$ ]] || v=0
		v=$((10#$v))
		e=0
		((max > 0)) && e=$((v * bw * 8 / max))
		((e > bw * 8)) && e=$((bw * 8))
		((v > 0 && e == 0)) && e=1
		bar=""
		f=$((e / 8))
		for ((i = 0; i < f; i++)); do bar+="█"; done
		if ((e % 8)); then
			bar+=${gl[e % 8]}
			f=$((f + 1))
		fi
		for ((i = f; i < bw; i++)); do bar+=" "; done
		ctl_clean nmv "$nm"
		fit_to nmv "$nmv" "$nw"
		code_color "${c:-c}"
		DL+=("${MU}${nmv}${R} ${CC}${bar}${R} ${TX}${t}${R}")
	done
	return 0
}

det_stack() { # label "name|value|code[|text]"... : one proportion bar and its legend
	# The bar is the whole (the sum of the values) split by share, then the
	# legend names every part with its text (default: its share in %),
	# wrapped under the bar. Nothing to split: a plain "-" row.
	local lbl=$1 tot=0 it nm v c t w seg cum=0 end prev=0 i bar="" line="" plain="" piece pp ind
	local -a leg=()
	shift
	for it in "$@"; do
		v=${it#*|}
		v=${v%%|*}
		[[ $v =~ ^[0-9]+$ ]] && tot=$((tot + 10#$v))
	done
	if ((tot == 0)); then
		det_field "$lbl" "-"
		return 0
	fi
	w=$((DET_W - 9))
	((w > 32)) && w=32
	printf -v ind '%9s' ""
	for it in "$@"; do
		nm=${it%%|*} it=${it#*|}
		v=${it%%|*} it=${it#*|}
		c=${it%%|*}
		t=""
		[[ $it == *"|"* ]] && t=${it#*|}
		[[ $v =~ ^[0-9]+$ ]] || v=0
		v=$((10#$v))
		if [[ -z $t ]]; then
			t="$((v * 100 / tot))%"
			((v > 0 && v * 100 < tot)) && t="<1%"
		fi
		code_color "$c"
		cum=$((cum + v))
		end=$(((cum * w + tot / 2) / tot))
		seg=""
		for ((i = prev; i < end; i++)); do seg+="█"; done
		[[ -n $seg ]] && bar+="${CC}${seg}${R}"
		prev=$end
		((v > 0)) || continue # an empty part has no cell and no legend entry
		ctl_clean nm "$nm"
		piece="${CC}●${R} ${MU}${nm}${R} ${DI}${t}${R}"
		pp="● $nm $t"
		if [[ -z $plain ]]; then
			line=$piece plain=$pp
		elif ((${#plain} + 3 + ${#pp} <= DET_W - 9)); then
			line+="   $piece"
			plain+="   $pp"
		else
			leg+=("${ind}${line}")
			line=$piece plain=$pp
		fi
	done
	[[ -n $plain ]] && leg+=("${ind}${line}")
	if ((w >= 4)); then
		local lb
		printf -v lb '%-9s' "$lbl"
		DL+=("${DI}${lb}${R}${bar}")
	fi
	DL+=("${leg[@]}")
	return 0
}

det_strip() { # label codes [text] [nopad] : a history strip, one cell per run, oldest first
	# codes is a string of state codes (code_color: g ok, y warn, r failed,
	# d skipped/unknown); the newest that fit are drawn as colored "▌" cells,
	# missing history on the left as dim "·" (like the Sparkline).
	# "nopad" leaves that padding out: a fixed map (hours, weekdays) is not a history.
	local lbl codes=$2 t=${3:-} w n i s="" pad=""
	printf -v lbl '%-9s' "$1"
	w=$((DET_W - 10 - ${#t}))
	((w > 30)) && w=30
	if ((w < 4)); then
		det_field "$1" "${t:--}"
		return 0
	fi
	n=${#codes}
	if ((n > w)); then
		codes=${codes:n-w}
		n=$w
	fi
	[[ ${4:-} == nopad ]] || for ((i = n; i < w; i++)); do pad+="·"; done
	for ((i = 0; i < n; i++)); do
		code_color "${codes:i:1}"
		s+="${CC}▌${R}"
	done
	DL+=("${DI}${lbl}${R}${DI}${pad}${R}${s} ${MU}${t}${R}")
}

# --- Frame pieces ---------------------------------------------------------------
# Horizontal scroll of the list's name column (DESIGN.md §6): `<`/`>`,
# Shift-←/→ and the sideways mouse wheel move it by HSTEP cells. HOFF is
# clamped to the longest name in view (the rows on screen, so a 50k-row list
# costs nothing more) and resets on a sheet switch or a new search.
HOFF=0
HSTEP=8
hscroll() { # +1 / -1 : scroll the name column one step, clamped
	local k max=0 n fi top=${LIST_TOP:-0} bot=${LIST_BOTTOM:-0}
	for ((k = 0; k < (bot - top + 1) / ROW_H; k++)); do
		fi=$((OFF + k))
		((fi < COUNT)) || break
		[[ ${F_DC[fi]} == h ]] && continue
		n=$((${#F_NAME[fi]} - NAMEW + 1))
		((n > max)) && max=$n
	done
	HOFF=$((HOFF + $1 * HSTEP))
	((HOFF > max)) && HOFF=$max
	((HOFF < 0)) && HOFF=0
	return 0
}

# List columns (DESIGN.md §5 "List columns"). sheet_columns sets COLH to
# (NAME STATE AUX [LABEL:MAX[:r|:n]]…): three headings, then the extra columns by
# priority, each at most MAX cells wide (r = right-aligned, n = cannot be
# sorted, e.g. dates in the system's own format). row_cols runs for
# the rows on screen only, so it may format values, but must not fork.
# cols_fit gives the state and aux columns the width their values need and
# adds extra columns while the names keep theirs. Widths only grow until the
# sheet or the pane changes, so scrolling does not make the columns jump.
COLH=()
ROWC=()
ROWA=""
STW=10 AUXW=7 ROW_W=0
XC_N=0 XC_NX=0 XC_W=() XC_R=() XC_J=() # shown extra columns: width, right-aligned, index in ROWC
XV=() XVA=()                           # their values and the aux values, by visible row
CW_KEY="" CW_NM=0 CW_ST=0 CW_AUX=0 CW_X=()

cols_plain() { # row width : the fixed columns, no extras (narrow and compact)
	STW=10 AUXW=7 ROW_W=$1 XC_N=0
	XVA=() COLH=()
	declare -F sheet_columns >/dev/null && sheet_columns
	return 0
}

cols_fit() { # pane width : -> NAMEW STW AUXW XC_*, from the rows on screen
	local lw=$1 k i j n v spec cap keep slack nx=0 lbl
	cols_plain "$lw"
	((${#COLH[@]} > 3)) && nx=$((${#COLH[@]} - 3))
	if [[ $CW_KEY != "$SHEET:$lw:$nx" ]]; then
		CW_KEY="$SHEET:$lw:$nx"
		CW_NM=0 CW_ST=0 CW_AUX=0 CW_X=()
	fi
	XV=()
	for ((k = 0; k < VIS && OFF + k < COUNT; k++)); do
		i=$((OFF + k))
		[[ ${F_DC[i]} == h ]] && continue
		ROWC=() ROWA=${F_AUX[i]}
		((nx)) && row_cols "${F_IDX[i]}"
		ctl_clean v "$ROWA"
		XVA[k]=$v
		((${#v} > CW_AUX)) && CW_AUX=${#v}
		((${#F_NAME[i]} > CW_NM)) && CW_NM=${#F_NAME[i]}
		((${#F_ST[i]} > CW_ST)) && CW_ST=${#F_ST[i]}
		for ((j = 0; j < nx; j++)); do
			ctl_clean v "${ROWC[j]:-}"
			XV[k * nx + j]=$v
			((${#v} > ${CW_X[j]:-0})) && CW_X[j]=${#v}
		done
	done
	# What the names keep: the longest one, at most two fifths of the pane.
	keep=$((lw * 2 / 5))
	((CW_NM < keep)) && keep=$CW_NM
	((keep < 10)) && keep=10
	slack=$((NAMEW - keep))
	((slack < 0)) && slack=0
	n=$((CW_ST > 16 ? 6 : CW_ST - STW))
	((n > slack)) && n=$slack
	((n > 0)) && STW=$((STW + n)) slack=$((slack - n))
	n=$((CW_AUX > 16 ? 9 : CW_AUX - AUXW))
	((n > slack)) && n=$slack
	((n > 0)) && AUXW=$((AUXW + n)) slack=$((slack - n))
	NAMEW=$((lw - 6 - STW - AUXW))
	XC_NX=$nx
	for ((j = 0; j < nx; j++)); do
		((${CW_X[j]:-0})) || continue # nothing to show on this sheet
		spec=${COLH[j + 3]}
		lbl=${spec%%:*} cap=${spec#*:}
		XC_R[XC_N]=0
		[[ $cap == *:r ]] && XC_R[XC_N]=1
		cap=${cap%:[rn]}
		n=${CW_X[j]}
		((n > cap)) && n=$cap
		((n < ${#lbl})) && n=${#lbl}
		if ((n + 2 > slack)); then
			n=$((slack - 2)) # the last column may be cut, but not to a stub
			((n >= 10 && n >= ${#lbl})) || break
		fi
		XC_W[XC_N]=$n XC_J[XC_N]=$j
		XC_N=$((XC_N + 1))
		slack=$((slack - n - 2))
		NAMEW=$((NAMEW - n - 2))
	done
	return 0
}

col_put() { # end|"" start|"" label column : a heading in the rule being built (_cr, at cell _cp)
	local g c=$DI l=$3 s=$2 e
	if (($4 == ${SORT_C[SHEET]:-0} && COUNT <= SORT_MAX)); then
		c=$A
		((${SORT_R[SHEET]:-0})) && l+="▼" || l+="▲"
	fi
	[[ -n $1 ]] && s=$(($1 - ${#l}))
	if [[ $l != "$3" ]] && ((s < _cp || s + ${#l} > _cw)); then
		l="${3%?}${l: -1}" # no cell to spare: the marker takes the last letter's
		[[ -n $1 ]] && s=$(($1 - ${#l}))
	fi
	e=$((s + ${#l}))
	[[ -n $3 ]] && ((s >= _cp && s > 0 && e <= _cw)) || return 0
	g=""
	if ((s > _cp)); then # else it follows the last heading's blank directly
		rule_to g $((s - 1 - _cp))
		g+="${R} "
	fi
	_cr+="${g}${R}${c}${l}${R}${RU}"
	COL_HITS+=("$((s + 1)):$e:$4")
	_cp=$e
	((e < _cw)) && _cr+=" " _cp=$((e + 1)) # flush with the divider: no gap
	return 0
}

cols_rule_to() { # var width pane glyph : the rule above the list, with the headings in it
	local _cr="" _cp=0 _cw=$3 _g _x _j
	COL_HITS=()
	if ((COUNT > 0 && ${#COLH[@]} > 0)); then
		col_put "" 4 "${COLH[0]}" 1
		_x=$((5 + NAMEW + STW))
		col_put "$_x" "" "${COLH[1]:-}" 2
		if ((SHOW_AUX)); then
			_x=$((_x + 1 + AUXW))
			col_put "$_x" "" "${COLH[2]:-}" 3
			for ((_j = 0; _j < XC_N; _j++)); do
				_x=$((_x + 2))
				if ((XC_R[_j])); then
					col_put $((_x + XC_W[_j])) "" "${COLH[XC_J[_j] + 3]%%:*}" $((XC_J[_j] + 4))
				else
					col_put "" "$_x" "${COLH[XC_J[_j] + 3]%%:*}" $((XC_J[_j] + 4))
				fi
				_x=$((_x + XC_W[_j]))
			done
		fi
	fi
	joint_rule_to _g $(($2 - _cp)) $(($3 - _cp)) "$4"
	printf -v "$1" '%s%s' "$_cr" "$_g"
}

# Sorting (DESIGN.md §5 "Sorting"). A sheet with headings can be sorted by any
# column on screen: 1 = name, 2 = state, 3 = aux, 4… = the extras. build_list
# calls list_sort once F_* is filled, so SEL, marks and actions always see the
# sorted rows. Rows stay inside their group, equal rows keep the tool's order
# and rows without a value go last. SORT_C / SORT_R hold column and direction
# by sheet; 0 is the tool's own order, which costs nothing. Rows that belong
# to the one above (sort_child IDX returns 0, an optional hook) move with it,
# and a row with index -1 ("..") stays first. SORT_KEEP lists sheets that keep
# their order, e.g. " 1 " for a process tree. Where a cell's text does not
# order ("Mon 02:30"), the optional hook sort_key COLUMN IDX sets SKEY, the text
# to sort by instead.
SORT_C=()
SORT_R=()
SORT_KEEP=" "
SKEY=""
SORT_L=()     # the sorted heading by sheet: another column set drops the sort
SORT_MAX=2000 # more rows than this keep the tool's order (a rebuild per key)
LS_NM=()      # the rows as last sorted, with sheet and search: list_sort finds
LS_ID=()      # the selected item in them again after a rescan
LS_AT=""
COL_HITS=() # the headings on screen, "first cell:last cell:column"
# Reads group, rank and text; writes them back with a key that sort(1) orders:
# numbers with their units (1.4M, 0.09%, 2d 3h, 5 minutes ago) by value, other
# text without case and with every number in it padded (web-2 before web-10).
LIST_SORT_AWK='
BEGIN {
	FS = OFS = "\037"
	n = split("%=1 b=1 k=1024 kb=1024 kib=1024 m=1048576 mb=1048576 mib=1048576 g=1073741824 gb=1073741824 gib=1073741824 t=1099511627776 tb=1099511627776 tib=1099511627776 ms=.001 s=1 sec=1 secs=1 second=1 seconds=1 min=60 mins=60 minute=60 minutes=60 h=3600 hr=3600 hour=3600 hours=3600 d=86400 day=86400 days=86400 w=604800 week=604800 weeks=604800 mo=2592000 month=2592000 months=2592000 y=31536000 year=31536000 years=31536000", p, " ")
	for (i = 1; i <= n; i++) { split(p[i], q, "="); U[q[1]] = q[2] + 0 }
}
function num(t,   v, x, u, neg, parts) { # -> NV; 0 when t is no plain number
	if (t == "now" || t == "just now") { NV = 0; return 1 }
	sub(/^in /, "", t)
	if (t ~ / ago$/) { sub(/^([Aa]bout|[Ll]ess than) /, "", t); sub(/^an? /, "1 ", t) }
	if (match(t, / [a-z]+$/) && !(substr(t, RSTART + 1) in U)) t = substr(t, 1, RSTART - 1) # "3 days ago", "12k rows"
	sub(/^([<>~+]|≥) */, "", t)
	if (t ~ /^-[0-9]/) { neg = 1; t = substr(t, 2) }
	v = parts = 0
	while (match(t, /^[0-9]+(\.[0-9]+)?/)) {
		x = substr(t, 1, RLENGTH); t = substr(t, RLENGTH + 1)
		sub(/^ +/, "", t); u = 1
		if (match(t, /^[A-Za-z%]+/)) {
			u = substr(t, 1, RLENGTH); t = substr(t, RLENGTH + 1)
			# a small m after or before other time parts is minutes, else mega
			if (u == "m") u = 60
			else if (tolower(u) in U) u = U[tolower(u)]
			else return 0
			sub(/^ +/, "", t)
		} else if (t != "" || (parts && x != "")) return 0
		v += x * u; parts++
	}
	if (t != "" || !parts) return 0
	NV = neg ? -v : v
	return 1
}
function text(t,   o) {
	t = tolower(t); o = ""
	while (match(t, /[0-9]+/)) {
		o = o substr(t, 1, RSTART - 1) substr("000000000000", 1, 12 - RLENGTH) substr(t, RSTART, RLENGTH)
		t = substr(t, RSTART + RLENGTH)
	}
	return o t
}
{
	g = $1; r = $2; t = $3; c = 1
	gsub(/^ +| +$/, "", t)
	if (r == "h") { c = 0; k = "" }
	else if (t == "" || t == "-" || t == "—" || t == "–" || t == "…" || t == "?") { c = 2; k = "" }
	else if (!ver && num(t)) k = r (NV < 0 ? sprintf("0%026.4f", NV + 1e12) : sprintf("1%026.4f", NV))
	else k = r "2" text(t)
	print g, c, k, NR - 1
}'

list_sort() { # order F_* by the sheet's sort column; build_list calls it after COUNT
	local c=${SORT_C[SHEET]:-0} rv="" i ver=0 at="$SHEET|$QUERY" nm="" id=0 n=0
	# SEL still points into the rows as they were: which item was that?
	if [[ $at == "$LS_AT" && -n ${LS_NM[SEL]+x} ]]; then
		nm=${LS_NM[SEL]} id=${LS_ID[SEL]}
		# Of several with one name, the n-th in the scan's order.
		for ((i = 0; i < ${#LS_NM[@]}; i++)); do
			[[ ${LS_NM[i]} == "$nm" ]] && ((LS_ID[i] < id)) && n=$((n + 1))
		done
	fi
	LS_NM=() LS_ID=() LS_AT=""
	((c > 0 && COUNT > 0 && COUNT <= SORT_MAX)) || return 0
	COLH=()
	declare -F sheet_columns >/dev/null && sheet_columns
	if ((c > ${#COLH[@]})) || [[ -n ${SORT_L[SHEET]:-} && ${COLH[c - 1]%%:*} != "${SORT_L[SHEET]}" ]]; then
		SORT_C[SHEET]=0 # another engine's columns
		return 0
	fi
	((${SORT_R[SHEET]:-0})) && rv=r
	((c == 1)) && ver=1 # a name is text, also "22  sshd"
	case ${COLH[c - 1]%%:*} in VERSION | LATEST | PINNED) ver=1 ;; esac
	local -a o fi=() fn=() fs=() fd=() fa=() fm=() fu=()
	# shellcheck disable=SC2207 # row numbers only
	o=($(list_sort_rows "$c" | LC_ALL=C awk -v ver="$ver" "$LIST_SORT_AWK" |
		LC_ALL=C sort -t $'\037' -k1,1n -k2,2n -k3,3"$rv" -k4,4n | cut -d $'\037' -f4))
	((${#o[@]} == COUNT)) || return 0 # no awk or sort: keep the tool's order
	for i in "${o[@]}"; do
		fi+=("${F_IDX[i]}") fn+=("${F_NAME[i]}") fs+=("${F_ST[i]}")
		fd+=("${F_DC[i]}") fa+=("${F_AUX[i]}") fm+=("${F_MK[i]:-0}") fu+=("${F_SUB[i]-}")
	done
	((${#F_SUB[@]})) && F_SUB=("${fu[@]}")
	F_IDX=("${fi[@]}") F_NAME=("${fn[@]}") F_ST=("${fs[@]}")
	F_DC=("${fd[@]}") F_AUX=("${fa[@]}") F_MK=("${fm[@]}")
	LS_NM=("${F_NAME[@]}") LS_ID=("${F_IDX[@]}") LS_AT=$at
	[[ -n $nm ]] || return 0
	# The rows of that name, by scan index: the n-th is the selected item.
	local j=-1 k r
	for ((i = 0; i < COUNT; i++)); do
		[[ ${F_NAME[i]} == "$nm" && ${F_DC[i]} != h ]] || continue
		r=0
		if ((n)); then
			for ((k = 0; k < COUNT; k++)); do
				[[ ${F_NAME[k]} == "$nm" ]] && ((F_IDX[k] < F_IDX[i])) && r=$((r + 1))
			done
		fi
		((n)) || {
			((j < 0 || F_IDX[i] < F_IDX[j])) && j=$i
			continue
		}
		((r == n)) && j=$i && break
	done
	((j >= 0)) && SEL=$j
	return 0
}

list_sort_rows() { # column : one line per row, "group US rank US text" (runs in a pipe)
	local i g=0 k=0 v="" kid=0 key=0
	declare -F sort_child >/dev/null && kid=1
	declare -F sort_key >/dev/null && key=1
	for ((i = 0; i < COUNT; i++)); do
		if ((kid)) && [[ ${F_DC[i]} != h ]] && sort_child "${F_IDX[i]}"; then
			printf '%s\037%s\037%s\n' "$g" "$k" "$v" # its parent's key: right below it
			continue
		fi
		k=0 v=""
		if [[ ${F_DC[i]} == h ]]; then
			g=$((g + 1)) k=h
		elif [[ ${F_IDX[i]} == -1 ]]; then
			k=h
		elif (($1 == 1)); then
			v=${F_NAME[i]}
		elif (($1 == 2)); then
			v=${F_ST[i]}
			# A state sorts by its dot first: problems on top.
			[[ ${COLH[1]} == STATE ]] && case ${F_DC[i]} in r) ;; y) k=1 ;; c) k=2 ;; a) k=3 ;; g) k=4 ;; *) k=5 ;; esac
		else
			ROWC=() ROWA=${F_AUX[i]}
			((${#COLH[@]} > 3)) && row_cols "${F_IDX[i]}"
			(($1 == 3)) && v=$ROWA || v=${ROWC[$1 - 4]:-}
		fi
		if ((key)) && [[ ${F_DC[i]} != h ]]; then
			SKEY=$v
			sort_key "$1" "${F_IDX[i]}"
			v=$SKEY
		fi
		[[ $v == *[[:cntrl:]]* ]] && v=${v//[[:cntrl:]]/?}
		printf '%s\037%s\037%s\n' "$g" "$k" "$v"
	done
}

sort_set() { # column reversed(0/1) : sort this sheet; the selected item stays selected
	local id=${F_IDX[SEL]:-} nm=${F_NAME[SEL]:-} i l=${COLH[$1 > 0 ? $1 - 1 : 0]:-}
	l=${l%%:*}
	if [[ $SORT_KEEP == *" $SHEET "* ]]; then
		toast "this sheet keeps its order" "$YE"
		return 0
	fi
	if [[ ${COLH[$1 > 0 ? $1 - 1 : 0]:-} == *:n ]]; then
		toast "this column cannot be sorted" "$YE"
		return 0
	fi
	if ((COUNT > SORT_MAX)); then
		toast "more than $SORT_MAX rows: search first, then sort" "$YE"
		return 0
	fi
	SORT_C[SHEET]=$1 SORT_R[SHEET]=$2 SORT_L[SHEET]=$l
	build_list
	for ((i = 0; i < COUNT; i++)); do
		[[ ${F_IDX[i]} == "$id" && ${F_NAME[i]} == "$nm" ]] && SEL=$i && break
	done
	if (($1 == 0)); then
		toast "back to the sheet's own order" "$MU"
	elif (($2)); then
		toast "sorted by $l ▼" "$MU"
	else
		toast "sorted by $l ▲ · , reverses" "$MU"
	fi
}

sort_next() { # = : the next column on screen, after the last one the sheet's own order
	local c=${SORT_C[SHEET]:-0} j k n=$((SHOW_AUX ? 3 : 2))
	if ((${#COLH[@]} == 0)); then
		toast "this sheet has no columns to sort" "$YE"
		return 0
	fi
	for ((j = 0; j < n + XC_N; j++)); do
		((j < n)) && k=$((j + 1)) || k=$((XC_J[j - n] + 4))
		((k > c)) && [[ -n ${COLH[k - 1]:-} && ${COLH[k - 1]} != *:n ]] && sort_set "$k" 0 && return 0
	done
	sort_set 0 0
}

sort_flip() { # , : the other direction
	local c=${SORT_C[SHEET]:-0}
	if ((c)); then
		sort_set "$c" $((! ${SORT_R[SHEET]:-0}))
	else
		toast ", reverses a sort; = picks a column first" "$DI"
	fi
}

LR=""
sheet_row() { # filtered index -> LR, exactly the left pane width
	local i=$1 nm st sz="" xs="" xv j
	if [[ ${F_DC[$i]} == h ]]; then
		# A group heading: "  INDEXES 12 ──────" in the accent, never selected.
		local hw=$ROW_W hl ht
		ht="${F_NAME[$i]} ${F_ST[$i]}"
		((${#ht} > hw - 4)) && ht="${ht:0:$((hw - 5))}…"
		rule_to hl $((hw - ${#ht} - 4))
		LR="  ${A}${B}${F_NAME[$i]}${R} ${DI}${F_ST[$i]}${R} ${RU}${hl}${R} "
		((${#F_NAME[$i]} + 1 + ${#F_ST[$i]} > hw - 4)) && LR="  ${A}${B}${ht}${R}${RU}${hl}${R}  "
		return
	fi
	nm=${F_NAME[$i]}
	if ((HOFF > 0 && ${#nm} > NAMEW)); then
		# Scrolled sideways (hscroll): a long name moves until its end shows;
		# names that fit stay put, so every row keeps something to read.
		local sh=$((${#nm} - NAMEW + 1))
		((sh > HOFF)) && sh=$HOFF
		nm="…${nm:sh}"
	fi
	fit_to nm "$nm" "$NAMEW"
	ralign_to st "${F_ST[$i]}" "$STW"
	dot_of "${F_DC[$i]}"
	local sc=$DC
	[[ ${F_DC[$i]} == d ]] && sc=$DI
	((SHOW_AUX)) && ralign_to sz "${XVA[i - OFF]-${F_AUX[$i]}}" "$AUXW"
	for ((j = 0; j < XC_N; j++)); do
		xv=${XV[(i - OFF) * XC_NX + XC_J[j]]:-}
		if ((XC_R[j])); then ralign_to xv "$xv" "${XC_W[j]}"; else fit_to xv "$xv" "${XC_W[j]}"; fi
		xs+="  $xv"
	done
	local ms=" " mu=" " # the mark sits in the gap after the selection bar
	if ((${F_MK[i]:-0})); then
		ms="${A}✔${R}${SB}"
		mu="${A}✔${R}"
	fi
	if ((i == SEL)); then
		LR="${SB}${A}▌${R}${SB}${ms}${DC}${DG}${R}${SB} ${B}${TX}${nm}${R}${SB} ${sc}${st}${R}"
		((SHOW_AUX)) && LR+="${SB} ${DI}${sz}${xs}${R}"
	else
		LR=" ${mu}${DC}${DG}${R} ${TX}${nm}${R} ${sc}${st}${R}"
		((SHOW_AUX)) && LR+=" ${DI}${sz}${xs}${R}"
	fi
}

sheet_line() { # list line (0 = the first) -> LR, that line of the left pane; 1 when it is empty
	local i=$((OFF + $1 / ROW_H)) t
	(($1 < VIS * ROW_H && i < COUNT)) || return 1
	if (($1 % ROW_H == 0)); then
		sheet_row "$i"
		return 0
	fi
	fit_to t "${F_SUB[i]-}" $((ROW_W - 4))
	if ((i == SEL)); then
		LR="${SB}${A}▌${R}${SB}   ${DI}${t}${R}"
	else
		LR="    ${DI}${t}${R}"
	fi
	return 0
}

# Sheet tabs (DESIGN.md §5), shared by both layouts: TB / TBP / TAB_HITS.
# With many sheets the last degrade step keeps the label on the active tab
# only and shows the others by number.
sheet_tabs() {
	local style i label x no cnt
	for style in counts abbr numbered bare active digits; do
		TB="  "
		TBP="  "
		TAB_HITS=()
		x=2
		for ((i = 0; i < SHEETS; i++)); do
			no="0$((i + 1))"
			[[ $style == digits ]] && no=$((i + 1)) # eight tabs in 40 columns
			cnt=""
			if ((${SHEET_COUNTED[i]:-1})); then
				cnt=${CNT[$i]}
				((LOADED)) || cnt="…"
			fi
			case $style in
			counts) label=" ${no} ${SHEET_FULL[$i]}${cnt:+ $cnt} " ;;
			abbr) label=" ${no} ${SHEET_ABBR[$i]}${cnt:+ $cnt} " ;;
			numbered) label=" ${no} ${SHEET_ABBR[$i]} " ;;
			bare) label=" ${SHEET_ABBR[$i]} " ;;
			*) if ((i == SHEET)); then label=" ${no} ${SHEET_ABBR[$i]} "; else label=" ${no} "; fi ;;
			esac
			TBP+="$label"
			if ((i == SHEET)); then
				TB+="${TABBG}${TABFG}${B}${label}${R}"
			elif [[ $style == bare ]]; then
				TB+="${DI}${label}${R}"
			else
				TB+=" ${A}${no}${R}${DI}${label:${#no} + 1}${R}"
			fi
			TAB_HITS+=("$((x + 1)):$((x + ${#label})):$i")
			x=$((x + ${#label}))
			if ((i < SHEETS - 1)); then
				TB+=" "
				TBP+=" "
				x=$((x + 1))
			fi
		done
		((${#TBP} <= COLS - 14)) && return 0
		[[ $style == active ]] && ((${#TBP} <= COLS)) && return 0
	done
	return 0
}

range_tail() { # vis -> RT / RTP, the " first-last / count " counter
	local first=0 last=0 i hb=0 hw=0
	if ((COUNT > 0)); then
		first=$((OFF + 1))
		last=$((OFF + $1))
		((last > COUNT)) && last=$COUNT
	fi
	if ((NHEAD > 0)); then
		# Items, not rows: group headings above and inside the window drop out.
		for ((i = 0; i < last; i++)); do
			[[ ${F_DC[i]} == h ]] || continue
			if ((i < OFF)); then hb=$((hb + 1)); else hw=$((hw + 1)); fi
		done
		first=$((first - hb))
		last=$((last - hb - hw))
		((first > last)) && first=$last
	fi
	RTP=" ${first}-${last} / $((COUNT - NHEAD)) "
	RT="${DI}${RTP}${R}"
}

# Footer key legend: the sheet's own keys (hook sheet_keys -> KK), as many as
# fit, leave keys last.
sheet_keys_fit() { # width -> KEYS / KEYSP
	local cols=$1 sep="  " ent="⏎" n i k a
	((cols >= 108)) && sep="   " ent="Enter"
	KK=()
	local -a kk
	if ((DET_FOCUS)); then
		# The details have the focus: the legend is about scrolling them.
		kk=("↑↓|scroll details" "PgUp PgDn|page" "g G|top / end" "Esc [|back to the list")
	else
		sheet_keys
		kk=("↑↓|move" "$ent|$PRIM" ${KK[@]+"${KK[@]}"} "/|find" "?|help" "←→|sheet" "r|refresh")
	fi
	host_keys
	n=${#kk[@]}
	while :; do
		KEYS="" KEYSP=""
		for ((i = 0; i < n; i++)); do
			k=${kk[$i]%%|*}
			a=${kk[$i]#*|}
			KEYS+="${B}${k}${R}${DI} ${a}${sep}${R}"
			KEYSP+="${k} ${a}${sep}"
		done
		KEYS="  ${KEYS}${HK}"
		KEYSP="  ${KEYSP}${HKP}"
		((${#KEYSP} <= cols - 1 || n == 0)) && break
		n=$((n - 1))
	done
}

# Status text for the footer: spinner while busy, else the toast, else the
# marks, else the sheet's legend (hook sheet_legend).
busy_hint() { # -> BH, " · 12s · Esc cancels" once a job has run for 10 s
	BH=""
	((BG_T0 >= 0 && SECONDS - BG_T0 >= 10)) && BH=" · $((SECONDS - BG_T0))s · Esc cancels"
	return 0
}

sheet_status() { # width -> ST_C / ST_P
	local w=$1 t=$TOAST max
	max=$((w - 6))
	((max < 4)) && max=4
	((${#t} > max)) && t="${t:0:$((max - 1))}…"
	if bg_busy; then
		local m=${t:-$BUSY_MSG} bp="" bpp=""
		busy_hint
		if ((BUSY_PCT >= 0)); then
			local bw=10 filled pct=$BUSY_PCT bar="" tarp="" i
			((pct > 100)) && pct=100
			if ((w >= 80)); then bw=12; elif ((w < 56)); then bw=6; fi
			max=$((max - bw - ${#pct} - 5))
			((max < 4)) && max=4
			filled=$(((pct * bw + 50) / 100))
			((pct > 0 && filled == 0)) && filled=1
			for ((i = 0; i < filled; i++)); do
				bar+="█"
				tarp+="#"
			done
			for ((i = filled; i < bw; i++)); do
				bar+="░"
				tarp+="-"
			done
			bp="  ${A}${bar}${R} ${DI}${pct} %${R}"
			bpp="  ${tarp} ${pct} %"
		fi
		((${#m} + ${#BH} <= max)) && m+=$BH
		((${#m} > max)) && m="${m:0:$((max - 1))}…"
		if [[ -n $t ]]; then
			ST_C="  ${YE}${SPIN}${R} ${TOASTC}${m}${R}${bp}"
		else
			ST_C="  ${YE}${SPIN} ${m}${R}${bp}"
		fi
		ST_P="  ${SPIN} ${m}${bpp}"
	elif [[ -n $t ]]; then
		ST_C="  ${TOASTC}${t}${R}"
		ST_P="  ${t}"
	elif ((NMARK > 0)); then
		local ma=${MARK_ACT%% *} mb=${MARK_ACT#* }
		ST_C="  ${A}✔${R} ${B}${TX}${NMARK} marked${R}${DI}  ·  ${R}${B}Space${R}${DI} toggle  ${R}${B}a${R}${DI} all/none  ${R}${B}${ma}${R}${DI} ${mb}${R}"
		ST_P="  ✔ ${NMARK} marked  ·  Space toggle  a all/none  ${MARK_ACT}"
	else
		sheet_legend
		# The mouse hint only when it fits next to the legend (48 cells).
		if ((w >= 106 && ${#ST_P} + 48 < w)); then
			ST_C+="${DI}  ·  click twice for Enter · Ctrl-T to copy text${R}"
			ST_P+="  ·  click twice for Enter · Ctrl-T to copy text"
		fi
	fi
	# A legend (or the marks with a long action) can be wider than the screen.
	if ((w > 2 && ${#ST_P} >= w)); then
		clip_to ST_C "$ST_C" $((w - 2))
		ST_C+="…"
		ST_P="${ST_P:0:$((w - 2))}…"
	fi
}

# The footer's last line, built in one place so the busy tick can rewrite just
# that line (sheet_spin_draw) instead of the whole frame.
SL_ROW=0 SL_COLS=0 SL_COMPACT=0

sheet_status_line() { # width -> SL (full layout: status left, counters+tag right)
	local cols=$1 rinf rinfp
	prim_label
	sheet_status "$cols"
	sheet_tag $((SHEET + 1)) "$SHEETS"
	sheet_counts
	local rinf="${DI}${CNP}${R}  ${RU}│${R}  ${SH}"
	local rinfp="${CNP}  │  ${SHP}"
	if ((cols - ${#ST_P} - ${#rinfp} < 4)); then
		rinf="${DI}${CNP}${R}"
		rinfp="${CNP}"
	fi
	if ((cols - ${#ST_P} - ${#rinfp} < 4)); then
		rinf=""
		rinfp=""
	fi
	spread_to SL "$ST_C" "$ST_P" "$rinf" "$rinfp" "$cols"
}

sheet_status_line_compact() { # width -> SL (busy work and fresh toasts take the key row)
	local cols=$1 keys kp rinf="" rinfp=""
	prim_label
	if bg_busy || [[ -n $TOAST && $TOAST != "$TOAST_ACK" ]]; then
		sheet_status "$cols"
		keys=$ST_C kp=$ST_P
	else
		sheet_keys_fit $((cols - 12))
		keys=$KEYS kp=$KEYSP
	fi
	if ((cols - ${#kp} >= 14)); then
		rinfp="$((COUNT - NHEAD)) shown"
		rinf="${DI}${rinfp}${R}"
		if ((NMARK > 0)); then
			rinfp="✔ ${NMARK} marked"
			rinf="${A}✔${R} ${B}${TX}${NMARK} marked${R}"
		fi
	fi
	spread_to SL "$keys" "$kp" "$rinf" "$rinfp" "$cols"
}

# A busy tick only advances one spinner glyph; the frame above the status line
# did not change, so rewriting it would cost 5-30 ms (measured) per tick for
# nothing. One cursor-addressed line replaces render for that tick.
sheet_spin_draw() { # rewrite the footer status line; 1 when it should not
	((SL_ROW > 0 && SL_COLS > 0)) || return 1
	((HELP || SETTINGS)) && return 1 # an overlay hides the line: do not animate
	if ((SL_COMPACT)); then
		sheet_status_line_compact "$SL_COLS"
	else
		sheet_status_line "$SL_COLS"
	fi
	printf '\e[%d;1H%s\e[K' "$SL_ROW" "$SL"
}

sheet_render_compact() {
	get_size
	local cols=$COLS rows=$ROWS
	L=()
	if ((cols < 40 || rows < 8)); then
		small_notice "compact mode needs 40×8 (now ${cols}×${rows})."
		while ((${#L[@]} < rows)); do L+=(""); done
		draw_frame
		return
	fi
	local _r _s
	hdr_ver "$cols" "${TUI_TITLE}" "${OS_NAME}"
	spread_to _s "  ${TITLEG}${R}  ${HV}" "  ${TUI_TITLE}  ${HVP}" \
		"${DI}${OS_NAME}${R}" "${OS_NAME}" "$cols"
	L+=("$_s")
	rule_to _r "$cols"
	L+=("${RU}${_r}${R}")

	TAB_Y=3
	local vis=$((rows - 6))
	((vis < 1)) && vis=1
	list_fit "$vis"
	sel_view "$VIS"
	if ((SEARCHING)); then
		TAB_HITS=()
		search_bar "$cols"
		L+=("$S_BAR")
	else
		sheet_tabs
		range_tail "$VIS"
		spread_to _s "$TB" "$TBP" "$RT" "$RTP" "$cols"
		L+=("$_s")
	fi
	L+=("${RU}${_r}${R}")

	LIST_TOP=5
	LIST_BOTTOM=$((rows - 2))
	SHOW_AUX=0
	NAMEW=$((cols - 16))
	if ((cols >= 76)); then
		SHOW_AUX=1
		NAMEW=$((cols - 24))
	fi
	((NAMEW < 8)) && NAMEW=8
	cols_plain $((cols - 1))
	COL_HITS=()
	local k msg
	for ((k = 0; k < vis; k++)); do
		if sheet_line "$k"; then
			L+=("$LR")
		elif ((k == 0)); then
			# No detail pane here: the empty state is the list's first line.
			empty_msg
			clip_to msg "  ${DI}${EMSG}${R}" $((cols - 1))
			L+=("$msg")
		else
			L+=("")
		fi
	done

	L+=("${RU}${_r}${R}")
	sheet_status_line_compact "$cols"
	L+=("$SL")
	SL_ROW=$((${#L[@]}))
	SL_COLS=$cols
	SL_COMPACT=1
	while ((${#L[@]} < rows)); do L+=(""); done
	draw_frame
}

sheet_render() {
	get_size
	local cols=$COLS rows=$ROWS
	L=()
	local compact=0
	SHEET_TOOL=1
	DET_X0=0 DET_MAX=0 DET_THUMB_A=-1 DET_THUMB_B=-1 # no pane until step 3 below
	[[ $DENSITY == compact ]] && compact=1
	[[ $DENSITY == auto ]] && ((cols < 64 || rows < 16)) && compact=1
	if ((compact)); then
		DET_FOCUS=0
		sheet_render_compact
		return
	fi
	if ((cols < 64 || rows < 16)); then
		small_notice "this UI needs at least 64×16 (now ${cols}×${rows})."
		while ((${#L[@]} < rows)); do L+=(""); done
		draw_frame
		return
	fi

	local lw=$((cols * 46 / 100))
	((lw < 36)) && lw=36
	((lw > cols - 26)) && lw=$((cols - 26))
	local rw=$((cols - lw - 1))
	SHOW_AUX=0
	NAMEW=$((lw - 15))
	if ((lw >= 46)); then
		SHOW_AUX=1
		NAMEW=$((lw - 23))
	fi
	((NAMEW < 10)) && NAMEW=10
	DET_W=$((rw - 1))

	# 1 header
	local _r _s
	dwg_tag
	hdr_ver "$cols" "${TUI_TITLE}" "${DWP}${OS_NAME} · ${SHELL_NAME}"
	spread_to _s "  ${TITLEG}${R}  ${HV}" "  ${TUI_TITLE}  ${HVP}" \
		"${DW}${DI}${OS_NAME}${R} ${RU}·${R} ${DI}${SHELL_NAME}${R}" "${DWP}${OS_NAME} · ${SHELL_NAME}" "$cols"
	L+=("$_s")
	header_right2 "$cols"
	spread_to _s "  ${DI}${SUBTITLE}${R}" "  ${SUBTITLE}" "$H2" "$H2P" "$cols"
	L+=("$_s")
	rule_to _r "$cols"
	L+=("${RU}${_r}${R}")

	# 2 sheet tabs
	local content_end=$((rows - 3))
	TAB_Y=4
	LIST_TOP=6
	LIST_BOTTOM=$content_end
	local vis=$((content_end - 6 + 1))
	((vis < 1)) && vis=1
	list_fit "$vis"
	sel_view "$VIS"
	if ((SEARCHING)); then
		TAB_HITS=()
		search_bar "$cols"
		L+=("$S_BAR")
	else
		sheet_tabs
		range_tail "$VIS"
		spread_to _s "$TB" "$TBP" "$RT" "$RTP" "$cols"
		L+=("$_s")
	fi
	if ((SHOW_AUX)); then cols_fit "$lw"; else cols_plain "$lw"; fi
	cols_rule_to _r "$cols" "$lw" "┬"
	L+=("${RU}${_r}${R}")

	# 3 content
	# A new selection (or sheet) starts its details at the top.
	local dk="$SHEET:$SEL:${F_NAME[SEL]:-}"
	if [[ $dk != "$DET_KEY" ]]; then
		DET_KEY=$dk
		DET_OFF=0
	fi
	DET_X0=$((lw + 2))
	DET_BODY=0
	build_details "$vis"
	local k right dv thc=$MU
	((DET_FOCUS)) && thc=$A
	for ((k = 0; k < vis; k++)); do
		sheet_line "$k" || spaces_to LR "$lw"
		right="${DL[$k]:-}"
		((${#right} > DET_W)) && clip_to right "$right" "$DET_W"
		dv="${RU}│${R}"
		((k >= DET_THUMB_A && k <= DET_THUMB_B)) && dv="${thc}┃${R}"
		L+=("${LR}${dv}${right}")
	done

	# 4 footer
	joint_rule_to _r "$cols" "$lw" "┴"
	L+=("${RU}${_r}${R}")
	prim_label
	sheet_keys_fit "$cols"
	L+=("$KEYS")
	sheet_status_line "$cols"
	L+=("$SL")
	SL_ROW=$((${#L[@]}))
	SL_COLS=$cols
	SL_COMPACT=0

	while ((${#L[@]} < rows)); do L+=(""); done
	draw_frame
}

# --- Input ----------------------------------------------------------------------
sheet_mouse() { # SGR payload : wheel scrolls, click a tab, click (again) a row
	((SETTINGS)) && return
	local b x y act s="$1" h hs rest he hm
	act="${s: -1}"
	s="${s%?}"
	IFS=';' read -r b x y <<<"$s"
	[[ $b =~ ^[0-9]+$ ]] || return
	if ((b >= 64)); then
		# 64/65 up/down; 66/67 (and Shift + wheel, 68/69) scroll sideways.
		# The wheel scrolls the pane under the pointer: the details when they
		# can scroll and the pointer is over them, else the list.
		if ((DET_X0 > 0 && x >= DET_X0 && DET_MAX > 0 && (b == 64 || b == 65))); then
			((b == 64)) && det_scroll -3 || det_scroll 3
			return
		fi
		case $b in
		64) move_sel -3 ;; 65) move_sel 3 ;;
		66 | 68) hscroll -1 ;; 67 | 69) hscroll 1 ;;
		esac
		return
	fi
	((b & 32)) && return       # motion
	(((b & 3) != 0)) && return # left button only
	[[ $act == "M" ]] || return
	for h in ${TAB_HITS[@]+"${TAB_HITS[@]}"}; do
		hs=${h%%:*} rest=${h#*:}
		he=${rest%%:*} hm=${rest#*:}
		if ((y == TAB_Y && x >= hs && x <= he)); then
			set_sheet "$hm"
			return
		fi
	done
	if ((y == LIST_TOP - 1)); then # a heading: sort by it, then reverse, then the own order
		for h in ${COL_HITS[@]+"${COL_HITS[@]}"}; do
			hs=${h%%:*} rest=${h#*:}
			he=${rest%%:*} hm=${rest#*:}
			((x >= hs && x <= he)) || continue
			if ((hm != ${SORT_C[SHEET]:-0})); then
				sort_set "$hm" 0
			elif ((${SORT_R[SHEET]:-0})); then
				sort_set 0 0
			else
				sort_set "$hm" 1
			fi
			return
		done
	fi
	if ((y >= LIST_TOP && y <= LIST_BOTTOM)); then
		# A click on a scrollable detail pane gives it the focus; a click on
		# the list takes it back (and selects, as always).
		if ((DET_X0 > 0 && x >= DET_X0 && DET_MAX > 0)); then
			DET_FOCUS=1
			return
		fi
		DET_FOCUS=0
		local idx=$(((y - LIST_TOP) / ROW_H))
		((idx < (LIST_BOTTOM - LIST_TOP + 1) / ROW_H)) || return 0 # the odd line left over
		idx=$((OFF + idx))
		if ((idx < COUNT)) && [[ ${F_DC[idx]} != h ]]; then
			if ((idx == SEL)); then activate; else SEL=$idx; fi
		fi
	fi
}

search_drop() { # Esc on the bare list : clear a search kept with Enter; 1 = there is none
	[[ -n $QUERY ]] || return 1
	QUERY="" SEL=0 OFF=0 HOFF=0
	build_list
}

# The keys every sheet tool shares (DESIGN.md §6). A tool's handle_ev calls
# this first: 0 = handled, 1 = leave the loop, 2 = not a shared key.
sheet_ev() {
	if ((SEARCHING)); then
		case "$EV" in
		ENTER) SEARCHING=0 ;;
		ESC | CTRLC)
			SEARCHING=0
			QUERY=""
			SEL=0
			OFF=0
			HOFF=0
			build_list
			;;
		BACKSPACE)
			QUERY="${QUERY%?}"
			SEL=0
			OFF=0
			HOFF=0
			build_list
			;;
		UP) move_sel -1 ;;
		DOWN) move_sel 1 ;;
		KEY:*)
			QUERY+="${EV#KEY:}"
			SEL=0
			OFF=0
			HOFF=0
			build_list
			;;
		esac
		return 0 # explicit: build_list's last test must not end the loop
	fi

	if ((SETTINGS)); then
		case "$EV" in
		UP | KEY:k) ((SET_ROW > 0)) && SET_ROW=$((SET_ROW - 1)) || SET_ROW=2 ;;
		DOWN | KEY:j) ((SET_ROW < 2)) && SET_ROW=$((SET_ROW + 1)) || SET_ROW=0 ;;
		LEFT | KEY:h) change_setting -1 ;;
		RIGHT | KEY:l | TAB | ENTER) change_setting 1 ;;
		KEY:s | ESC) SETTINGS=0 ;;
		EOF) return 1 ;;
		CTRLC | KEY:Q)
			host_exit quit
			return 1
			;;
		esac
		return 0
	fi

	# The detail pane has the focus: the moving keys scroll it. Once it no
	# longer scrolls (a resize, a rescan) the focus goes back to the list.
	if ((DET_FOCUS && ! HELP)); then
		if ((DET_MAX == 0)); then
			DET_FOCUS=0
		else
			case "$EV" in
			UP | KEY:k | SUP)
				det_scroll -1
				return 0
				;;
			DOWN | KEY:j | SDOWN)
				det_scroll 1
				return 0
				;;
			PGUP)
				det_scroll -"$DET_PAGE"
				return 0
				;;
			PGDN)
				det_scroll "$DET_PAGE"
				return 0
				;;
			HOME | KEY:g)
				DET_OFF=0
				return 0
				;;
			END | KEY:G)
				DET_OFF=$DET_MAX
				return 0
				;;
			ESC | "KEY:[" | "KEY:]")
				DET_FOCUS=0
				return 0
				;;
			esac
		fi
	fi

	case "$EV" in
	RESIZE | NONE) return 0 ;;
	EOF) return 1 ;;
	SUP) det_scroll -1 ;;
	SDOWN) det_scroll 1 ;;
	"KEY:]")
		if ((DET_MAX > 0)); then
			DET_FOCUS=1
			HELP=0
		elif ((DET_X0 > 0)); then
			toast "the details fit the pane — nothing to scroll" "$DI"
		fi
		;;
	"KEY:[") ;;
	KEY:q)
		host_exit back
		return 1
		;;
	KEY:b)
		if ((HOSTED)); then
			host_exit back
			return 1
		fi
		return 2
		;;
	CTRLC | KEY:Q)
		host_exit quit
		return 1
		;;
	ESC)
		# Esc closes an overlay first; on the bare list it drops the marks,
		# then a kept search, then cancels the running job.
		if ((! HELP && ! SETTINGS)); then
			if ((NMARK > 0)); then
				MARKS=" "
				build_list
			else
				search_drop || job_cancel
			fi
		fi
		HELP=0
		SETTINGS=0
		;;
	UP | KEY:k) move_sel -1 ;;
	DOWN | KEY:j) move_sel 1 ;;
	PGUP) move_sel -8 ;;
	PGDN) move_sel 8 ;;
	HOME | KEY:g) SEL=0 ;;
	END | KEY:G) SEL=$((COUNT > 0 ? COUNT - 1 : 0)) ;;
	LEFT | KEY:h | SHIFTTAB) cycle_sheet -1 ;;
	RIGHT | KEY:l | TAB) cycle_sheet 1 ;;
	SLEFT | "KEY:<") hscroll -1 ;;
	SRIGHT | "KEY:>") hscroll 1 ;;
	KEY:=) sort_next ;;
	KEY:,) sort_flip ;;
	KEY:[1-9])
		local n=${EV#KEY:}
		((n <= SHEETS)) || return 2
		set_sheet $((n - 1))
		;;
	ENTER | KEY:o) activate ;;
	KEY:/) SEARCHING=1 ;;
	KEY:s)
		SETTINGS=1
		HELP=0
		;;
	KEY:\?)
		HELP=$((! HELP))
		((HELP)) && SETTINGS=0
		;;
	MOUSE:*) sheet_mouse "${EV#MOUSE:}" ;;
	*) return 2 ;;
	esac
	return 0
}

# Idle ticks (auto-refresh). A tool that sets IDLE_EVERY=1 gets EV=TICK about
# once a second while idle and its optional hook `sheet_idle` is called; it
# returns 0 when it changed something (e.g. started a rescan) and the frame is
# redrawn, 1 to leave the screen alone. 0 (the default) keeps the plain idle
# read, so tools without auto-refresh behave exactly as before. In tick mode a
# closed stdin also reads as TICK, but it returns at once: several instant
# ticks in a row end the loop like EOF does.
IDLE_EVERY=0

# Keys can arrive faster than a frame is drawn (key repeat is ~30/s, a frame
# 20-130 ms on Windows). Drawing one frame per key then leaves a backlog and
# the list keeps moving after the key is released. So after a moving or typing
# event the frame is skipped while more input waits, but never for longer than
# 0.1 s. Any other event first gets the skipped frame (ev_settle): clicks and
# actions rely on the geometry render computes. Bash 3.2 has no `read -t 0`
# and always draws.
FR_DIRTY=0 # a frame was skipped
FR_AT=0    # when the last frame was done (µs; skipped frames before bash 5)

ev_moves() { # 0 when EV only moves the selection, scrolls or types a query
	case ${EV:-} in
	UP | DOWN | PGUP | PGDN | SUP | SDOWN | MOUSE:64* | MOUSE:65*) return 0 ;;
	KEY:j | KEY:k) return 0 ;;
	KEY:* | BACKSPACE) ((SEARCHING)) && return 0 ;;
	esac
	return 1
}

keys_waiting() { # 0 when a moving or typing event was handled and more input waits
	((BASH_VERSINFO[0] >= 4)) && ev_moves && read -t 0
}

draw_due() { # render, or skip this frame because more keys are waiting
	local now=${EPOCHREALTIME:-}
	now=${now//[!0-9]/}
	if keys_waiting; then
		if [[ -n $now ]]; then
			((now - FR_AT < 100000)) && FR_DIRTY=1 && return 0
		else
			FR_AT=$((FR_AT + 1))
			((FR_AT < 4)) && FR_DIRTY=1 && return 0
		fi
	fi
	render
	FR_DIRTY=0
	now=${EPOCHREALTIME:-0}
	FR_AT=${now//[!0-9]/}
}

ev_settle() { # before handling EV: draw the skipped frame unless EV moves too
	((FR_DIRTY)) || return 0
	ev_moves && return 0
	render
	FR_DIRTY=0
}

sheet_seek() { # START_QUERY: go to the first sheet with a row that matches; 1 = none yet
	local i k at=$SHEET
	for ((i = 0; i < SHEETS; i++)); do
		set_sheet "$i"
		((COUNT > NHEAD)) || continue
		# The row of that very name, before one that only contains it ("80", "8080").
		SEL=0
		for ((k = 0; k < COUNT; k++)); do
			[[ ${F_DC[k]:-} != h && " ${F_NAME[k]} " == *" $QUERY "* ]] && SEL=$k && break
		done
		return 0
	done
	set_sheet "$at"
	return 1
}

sheet_loop() { # the main loop: collect jobs, draw, read one event, act
	local draw=1 t0 fast=0 seek=0
	if [[ -n $START_QUERY ]]; then
		seek=1 QUERY=$START_QUERY
		((LOADED)) && build_list
	fi
	while :; do
		# While a key is held, a finished job waits: applying it (up to a few
		# tenths of a second) would interrupt the scrolling.
		keys_waiting || { job_collect && draw=1; }
		if ((seek && LOADED && draw)); then
			if sheet_seek; then
				seek=0
			elif ! bg_busy; then
				seek=0
				# `toolbox find "port 5432"` matches the name of a column too.
				QUERY=${START_QUERY##* }
				if [[ $QUERY == "$START_QUERY" ]] || ! sheet_seek; then
					QUERY=""
					build_list
					toast "the search here finds no “$START_QUERY”" "$YE"
				fi
			fi
		fi
		((draw || FR_DIRTY)) && draw_due
		draw=1
		if bg_busy; then
			EV_TICK=$TICK_TMO
		elif ((IDLE_EVERY > 0)); then
			EV_TICK=$IDLE_EVERY
		else
			EV_TICK=0
		fi
		t0=$SECONDS
		read_ev || break
		if [[ $EV == TICK ]]; then
			if bg_busy; then
				# A tool that can count its job (BUSY_PCT) refreshes the
				# number here, before the spinner advances: builtins only.
				# prog_poll is the generic counter (prog_begin/prog_step);
				# a tool's own sheet_busy_tick may still override it.
				prog_poll
				declare -F sheet_busy_tick >/dev/null && sheet_busy_tick
				spin_next
				# The frame above the status line did not change; rewrite only
				# that line (sheet_spin_draw) and skip the full render.
				sheet_spin_draw
				draw=0
			else
				if ((SECONDS == t0)); then
					fast=$((fast + 1))
					((fast > 3)) && break
				else
					fast=0
				fi
				draw=0
				declare -F sheet_idle >/dev/null && sheet_idle && draw=1
			fi
			continue
		fi
		fast=0
		ev_settle
		seek=0
		TOAST_ACK=$TOAST # a key press has seen the current toast
		handle_ev || break
		((QUIT_NOW)) && break
	done
}

# --- The action log (DESIGN.md §6 "Action log") --------------------------------
# One line per command the toolbox ran for the user, in actions.log at the
# toolbox root: "YYYY-MM-DD HH:MM:SS|tool|exit code|command" ("-" = cancelled).
# Only the shown text is recorded (SHOWN: the tool's cmd_label has masked its
# own secrets), and act_mask masks once more what a user typed into a command.
# A lone copy of a tool, an unwritable folder or TOOLBOX_NO_LOG=1 log nothing.
ACT_LOGF=""
ACT_SHOWN="" # the running quick action, as the log will name it
[[ -r $TUI_ROOT/cli.sh ]] && ACT_LOGF=${TOOLBOX_LOG_FILE:-$TUI_ROOT/actions.log}
case ${SCRIPT_DIR:-} in # the entry script set it before sourcing this file
"") ACT_TOOL=toolbox ;;
.) ACT_TOOL=${PWD##*/} ;;
*) ACT_TOOL=${SCRIPT_DIR##*/} ;;
esac
ACT_LOG_MAX=2200 # lines before a trim, and what the trim keeps
ACT_LOG_KEEP=2000
ACT_TRIMMED=0

# Each pattern is "(what stays)(the secret)", tried again behind every match.
AM_SEC='(pass|pwd|token|secret|credential|cookie|authorization|(api|access|private|encryption|auth|master|signing|account|storage|shared)[_-]?key)'
AM_N='[A-Za-z0-9_.-]*' # the rest of such a name
AM_U="(\\\\.|[^ '\"&;|]|'[^ ';&|)][^']*'|\"[^ \";&|)][^\"]*\")" # part of a word
AM_Q="('[^']*'|\"(\\\\.|[^\"\\])*\"|[\"'][^\"']+\$)$AM_U*" # a word that starts with a quote
AM_V="($AM_Q|$AM_U+)"
AM_USER='(-[A-Za-z]*u|--(proxy-)?user)[= ]*' # curl -u name:password
AM_ANY=( # in upper or lower case
	"(hooks\\.slack\\.com/|discord(app)?\\.com/api/|\\.webhook\\.office\\.com/|api\\.telegram\\.org/bot)([^ \"'?]+)"
	"(://[^ \"'?]*[?])([^ \"']+)"
	"([\"'][A-Za-z-]*$AM_SEC$AM_N *[:=] *)([^\"']+)"
	"([^A-Za-z0-9_./\\-]($AM_N$AM_SEC$AM_N|[A-Za-z0-9_]*_PAT|AUTH)\\\\?[\"']? *[:=]+ *((Bearer|Basic|Token|Digest) +)?)$AM_V"
	"([ \"']--?[A-Za-z0-9-]*$AM_SEC$AM_N +)($AM_Q|[^- '\"&;|]$AM_U*)"
	"( set $AM_N$AM_SEC$AM_N +)$AM_V"
	"([^A-Za-z]Bearer +)$AM_V"
	"( ${AM_USER}[\"'][^\"':/=]*:)([^\"']+)"
	"( ${AM_USER}[^ \"':/=]*:)$AM_V"
	"( -U *[^ \"'%]+%)$AM_V"
)
AM_CMD=() # programs that take a password after a short option: "name option separator"
am_cmd() {
	local w="([^ ;|&-][^ ;|&]*|-[^$2 ;|&][^ ;|&]*|-)?" # any other word
	AM_CMD+=("([^A-Za-z0-9_-]($1)[^ ;|&]*( $w)* -$2$3)$AM_V")
}
am_cmd 'mysql|mariadb|7z' p '' # with a space they ask for it
am_cmd sshpass p ' *'
am_cmd redis-cli a ' +'
am_cmd 'mongo|docker login|podman login' p ' +'
am_cmd 'zip|sqlcmd' P ' *'
am_cmd ldap w ' *'
am_cmd openssl k ' +'
am_cmd curl b ' *'
unset -f am_cmd

am_sub() { # pattern [replacement] : on ACT_AM
	local r=$ACT_AM m
	ACT_AM=""
	while [[ -n $r && $r =~ $1 ]]; do
		m=${BASH_REMATCH[0]}
		ACT_AM+="${r%%"$m"*}${BASH_REMATCH[1]}${2:-***}"
		r=${r#*"$m"}
	done
	ACT_AM+=$r
}

act_mask() { # text -> ACT_AM: one line, secrets as *** (fork-free)
	local t=$1 k nc=0
	ACT_AM=""
	t=${t//[$'\n\r\t']/ }
	((${#t} > 2000)) && t="${t:0:2000}…"
	ctl_clean t "$t"
	shopt -q nocasematch || {
		shopt -s nocasematch
		nc=1
	}
	# SQL and Redis put the secret anywhere in the statement: not recorded at all,
	# unless the tool already wrote *** in its place.
	for k in "identified by" "identified with" "password '" 'password "' "password for" requirepass masterauth "acl setuser" "config set*pass"; do
		# shellcheck disable=SC2053
		[[ $t == *$k* && $t != *$k*'***'* ]] || continue
		ACT_AM="(not recorded: it may hold a secret)"
		t=""
		break
	done
	case $t in # most texts hold none of it, and the patterns take time
	*pass* | *pwd* | *token* | *secret* | *credential* | *cookie* | *auth* | *key* | *_pat* | *bearer* | *://* | *" -"* | *hook* | *telegram*) ;;
	*) [[ -z $t ]] || ACT_AM=$t t="" ;;
	esac
	if [[ -n $t ]]; then
		ACT_AM=" ${t//NOPASSWD:/$'\001'}" # sudoers: "NOPASSWD: ALL" is no secret
		for k in "${AM_ANY[@]}"; do am_sub "$k"; done
		am_sub "(://)[^ /?\"']+@" '***@'
		am_sub "(://[^ /:\"']*:)[^ \"'@]+@" '***@' # a password with a slash
		shopt -u nocasematch # -p is a password, -P a port
		for k in "${AM_CMD[@]}"; do am_sub "$k"; done
		ACT_AM=${ACT_AM//$'\001'/NOPASSWD:}
		ACT_AM=${ACT_AM# }
		((nc)) || shopt -s nocasematch
		return 0
	fi
	((nc)) && shopt -u nocasematch
	return 0
}

now_text() { # var : YYYY-MM-DD HH:MM:SS (a fork only before bash 4.2)
	if ((BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 2))); then
		printf -v "$1" '%(%Y-%m-%d %H:%M:%S)T' -1
	else
		printf -v "$1" '%s' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
	fi
}

act_log() { # rc text : append one line to the action log; never fails, never prints
	local ts="" n
	[[ -n $ACT_LOGF && ${TOOLBOX_NO_LOG:-} != 1 && -n ${2:-} ]] || return 0
	if [[ ! -e $ACT_LOGF ]]; then
		(umask 077 && : >>"$ACT_LOGF") 2>/dev/null || return 0
	fi
	[[ -f $ACT_LOGF && -w $ACT_LOGF ]] || return 0
	if ((! ACT_TRIMMED)); then # once per process, beside a command that ran anyway
		ACT_TRIMMED=1
		n=$(wc -l <"$ACT_LOGF" 2>/dev/null)
		n=${n//[!0-9]/}
		if ((${n:-0} > ACT_LOG_MAX)); then
			(umask 077 && tail -n "$ACT_LOG_KEEP" "$ACT_LOGF" >"$ACT_LOGF.tmp") 2>/dev/null &&
				mv -f "$ACT_LOGF.tmp" "$ACT_LOGF" 2>/dev/null || rm -f "$ACT_LOGF.tmp" 2>/dev/null
		fi
	fi
	now_text ts
	act_mask "$2"
	{ printf '%s|%s|%s|%s\n' "$ts" "$ACT_TOOL" "$1" "$ACT_AM" >>"$ACT_LOGF"; } 2>/dev/null
	return 0
}

# --- Who else has this tool open (DESIGN.md §6 "Also open") ----------------------
# Every open tool has a file state/TOOL.PID.lock: "pid|user|tty|address|since".
# It is a notice, never a lock: nothing waits for it, and an unwritable state/
# only means that others do not see this one. One file each, so that two
# starting or ending together cannot lose each other's line.
LOCK_F="" # this process's file; "-" = none

lock_live() { # pid : is it still this tool? The number may belong to another program by now
	local w
	if [[ -r /proc/self/cmdline ]]; then
		while IFS= read -r -d '' w; do
			[[ $w == *"${0##*/}" ]] && return 0
		done 2>/dev/null <"/proc/$1/cmdline"
		return 1
	fi
	[[ $(ps -o command= -p "$1" 2>/dev/null) == *"${0##*/}"* ]]
}

own_like() { # [-R] path… : as root, what was just made belongs to the owner of the toolbox
	local u g
	[[ ${EUID:-1} == 0 && ! -O $TUI_ROOT ]] || return 0
	read -r _ _ u g _ <<<"$(ls -ldn -- "$TUI_ROOT" 2>/dev/null)"
	[[ $u =~ ^[0-9]+$ && $g =~ ^[0-9]+$ ]] || return 1
	chown "$u:$g" "$@" 2>/dev/null
}

state_dir() { # the folder state/ : open to read for others, so that they see who has a tool open
	[[ -d $TUI_ROOT/state ]] && return 0
	(umask 022 && mkdir -- "$TUI_ROOT/state") 2>/dev/null || return 1
	own_like "$TUI_ROOT/state"
}

lock_open() { # note this tool as open, and say who else has it open (first init_term)
	local d=$TUI_ROOT/state f p u t a s now who="" n=0
	LOCK_F=-
	[[ $ACT_TOOL != toolbox && -r $TUI_ROOT/cli.sh ]] || return 0
	now_text now
	for f in "$d/$ACT_TOOL".*.lock; do
		p=${f%.lock} p=${p##*.}
		[[ -f $f && $p =~ ^[0-9]+$ ]] || continue
		# This tool, or one that opened it (O in docker, then O back again).
		[[ " $$ ${TOOLBOX_OPEN:-} " == *" $p "* ]] && continue
		if ! lock_live "$p"; then
			# Another account's processes may be hidden from this one.
			[[ -O $f || ${EUID:-1} == 0 ]] && rm -f -- "$f" 2>/dev/null
			continue
		fi
		u="" t="" a="" s=""
		{ IFS='|' read -r _ u t a s <"$f"; } 2>/dev/null
		[[ -n $s ]] || continue # being written right now
		n=$((n + 1))
		[[ ${s%% *} == "${now%% *}" ]] && s=${s#* }
		((n > 1)) || who="${u:-?} from ${a:-${t:-this machine}} since ${s%:*}"
	done
	if ((n)); then
		((n > 1)) && who+=" and $((n - 1)) more"
		ctl_clean who "$who"
		toast "also open: $who" "$YE"
	fi
	export TOOLBOX_OPEN="${TOOLBOX_OPEN:-} $$"
	state_dir || return 0
	u=${SUDO_USER:-${USER:-${LOGNAME:-${USERNAME:-uid $EUID}}}}
	t=$(tty 2>/dev/null) || t=""
	a=${SSH_CONNECTION:-}
	{ printf '%s|%s|%s|%s|%s\n' "$$" "${u//|/?}" "${t#/dev/}" "${a%% *}" "$now" >"$d/$ACT_TOOL.$$.lock"; } 2>/dev/null &&
		LOCK_F=$d/$ACT_TOOL.$$.lock
	return 0
}

# --- Quick actions behind the spinner -----------------------------------------
busy_note() { # text : show it now, before a short foreground step (a fork or two)
	# For work too short for a job, or that must not stop the running one
	# (quick/bg_start cancel it): the toast is on screen before the UI waits.
	toast "${SPIN} $1" "$MU"
	((UI_ACTIVE)) && render
	return 0
}

action_busy() { # 0 (and a toast) while a quick action is still running
	[[ $JOB == act ]] || return 1
	toast "wait — ${BUSY_MSG}" "$YE"
	return 0
}

act_job() { # cmd... : a quick action's job body -> "R|rc", then its output
	local out rc
	out=$("$@" 2>&1)
	rc=$?
	printf 'R|%s\n%s\n' "$rc" "$out"
}

quick() { # busy-label ok-toast cmd... : run a short action behind the spinner
	local rd=$GATE_READ _ok
	if ((CLI_ON)); then # no screen to keep alive: run it in the open
		_ok=$2
		shift 2
		run_shown "$@" && toast "✔ $_ok" "$GR"
		return 0
	fi
	GATE_READ=0 # GATE_READ=1 quick …: this action only reads
	action_busy && return 0
	BUSY_MSG=$1
	BUSY_PCT=-1
	BUSY_PFILE=""
	ACT_OK=$2
	shift 2
	if declare -F cmd_label >/dev/null; then cmd_label "$@"; else SHOWN="$*"; fi
	ACT_SHOWN="$SHOWN   # $BUSY_MSG" # some quick actions run a function: say what it does
	((rd)) || gate "$ACT_SHOWN" || return 0
	JOB=act
	toast "" ""
	bg_start act_job "$@" || {
		JOB=""
		toast "cannot start a background job" "$RE"
	}
}

act_apply() { # BG_OUT of act_job -> a toast with the result
	local rc="" line last="" tag
	{
		IFS='|' read -r tag rc
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			[[ -n $line ]] && last=$line
		done
	} <"$BG_OUT"
	act_log "${rc:-?}" "$ACT_SHOWN"
	if [[ $rc == 0 ]]; then
		toast "✔ $ACT_OK" "$GR"
	else
		toast "✖ ${last:-failed (code ${rc:-?})}" "$RE"
	fi
}

# --- Action screens (DESIGN.md §5 "Action screen") ----------------------------
# Every action runs on a screen of the app, never on the shell's: a header with
# a breadcrumb, a body where the tool's text and its commands' output scroll (a
# terminal scroll region), and a four-row dock at the bottom that holds the
# prompt, the running command or the result. The UI comes back after Enter and
# refreshes (hook on_return). Ctrl-C ends the child (logs -f, stats), never the
# tool. Only programs that need a whole terminal (shells, editors) get one,
# through run_tty.
ACT_ON=0     # an action screen is open: prompts, page and run_shown are themed
ACT_TITLE="" # its breadcrumb
ACT_TOP=3    # first row of the scrolling body
ACT_BOT=20   # last row of it; the dock is the four rows below
ACT_VIEWED=0 # the user just left a viewer: term_close skips its Enter step
ACT_LOG=""   # what run_shown printed on this screen ("" = nothing yet)
ACT_SEQ=0
ACT_RES="" # colored result line for the dock
AE_VAL=""  # act_edit's answer

on_signal() {
	bg_cleanup
	restore_term
	exit 130
}

act_raw() { # keys one by one, no echo, mouse on, cursor hidden
	stty -echo -icanon min 1 time 0 2>/dev/null
	printf '\e[?25l\e[?1000h\e[?1006h'
}

act_cooked() { # the normal line mode a child process expects
	printf '\e[?1006l\e[?1000l\e[?25h'
	if [[ -n $TTY_STATE ]]; then stty "$TTY_STATE" 2>/dev/null; else stty sane 2>/dev/null; fi
}

act_chrome() { # header, rule and scroll region; moves the cursor (callers save it)
	local _b _w=$((COLS - 7 - ${#TUI_TITLE}))
	ACT_TOP=3
	ACT_BOT=$((ROWS - 4))
	((ACT_BOT < ACT_TOP + 1)) && ACT_BOT=$((ACT_TOP + 1))
	((_w < 1)) && _w=1
	rule_to _b "$COLS"
	printf '\e[%s;%sr\e[1;1H  %s%s  %s› %s%s%s\e[K\e[2;1H%s%s%s' "$ACT_TOP" "$ACT_BOT" \
		"${TITLEG:-$TUI_TITLE}" "$R" "$DI" "$R$B" "${ACT_TITLE:0:_w}" "$R" "$RU" "$_b" "$R"
}

act_dock() { # line1 line2 keys (colored, already fitted): the four rows below the body
	local _b
	rule_to _b "$COLS"
	printf '\e[%s;1H%s%s%s\e[%s;1H  %s\e[K\e[%s;1H  %s\e[K\e[%s;1H  %s\e[K' \
		"$((ACT_BOT + 1))" "$RU" "$_b" "$R" "$((ACT_BOT + 2))" "$1" \
		"$((ACT_BOT + 3))" "$2" "$((ACT_BOT + 4))" "$3"
}

act_fit() { # var plain-text : cut to the dock's width
	local _t=$2 _n=$((COLS - 4))
	((${#_t} > _n)) && _t="${_t:0:_n-1}…"
	printf -v "$1" '%s' "$_t"
}

act_status() { # text : the dock while a command runs (cursor stays in the body)
	local _l _k
	act_fit _l "$1"
	act_fit _k "Ctrl-C stops the command"
	printf '\e7'
	act_chrome
	act_dock "$YE▸$R $DI${_l:0:COLS-6}$R" "" "$DI$_k$R"
	printf '\e8'
}

act_label() { # var prompt : its text without colors and outer blanks
	local _t
	strip_to _t "$2"
	_t=${_t//$'\n'/ }
	_t=${_t#"${_t%%[![:space:]]*}"}
	_t=${_t%"${_t##*[![:space:]]}"}
	printf -v "$1" '%s' "$_t"
}

act_resized() { # after EV=RESIZE inside a prompt: the old dock may sit in the body
	printf '\e[r\e[%s;1H\e[J' "$ACT_TOP"
	act_chrome
	printf '\e[%s;1H\e7' "$ACT_TOP"
}

# One key of line editing on AE_VAL / AE_POS: 0 when EV was an editing key.
AE_POS=0
act_key() {
	case $EV in
	BACKSPACE)
		if ((AE_POS > 0)); then
			AE_VAL="${AE_VAL:0:AE_POS-1}${AE_VAL:AE_POS}"
			AE_POS=$((AE_POS - 1))
		fi
		;;
	LEFT) ((AE_POS > 0)) && AE_POS=$((AE_POS - 1)) ;;
	RIGHT) ((AE_POS < ${#AE_VAL})) && AE_POS=$((AE_POS + 1)) ;;
	HOME | KEY:$'\x01') AE_POS=0 ;;
	END | KEY:$'\x05') AE_POS=${#AE_VAL} ;;
	KEY:$'\x15')
		AE_VAL=${AE_VAL:AE_POS}
		AE_POS=0
		;;
	KEY:[[:cntrl:]]) ;;
	KEY:*)
		AE_VAL="${AE_VAL:0:AE_POS}${EV#KEY:}${AE_VAL:AE_POS}"
		AE_POS=$((AE_POS + 1))
		;;
	*) return 1 ;;
	esac
	return 0
}

act_field() { # var width masked : AE_VAL with the cursor, scrolled to keep it in view
	local _d=$AE_VAL _o=0
	if (($3)); then
		spaces_to _d "${#AE_VAL}"
		_d=${_d// /•}
	fi
	((AE_POS > $2)) && _o=$((AE_POS - $2))
	printf -v "$1" '%s' "$TX${_d:_o:AE_POS-_o}$A▏$R$TX${_d:AE_POS:$2-AE_POS+_o}$R"
}

# One line of input in the dock. Enter accepts; Esc clears the text, and on an
# empty field leaves it empty (what every tool reads as "cancel"). With a
# default, an empty field means the default, so Esc never invents an answer.
act_edit() { # masked(0/1) label default -> AE_VAL ; 1 when left with Esc
	local _lb=$2 _k _sh EV_TICK=0
	AE_VAL="" AE_POS=0
	while :; do
		if ((BASH_VERSINFO[0] < 4)) || ! read -t 0; then
			act_fit _lb "$2"
			if [[ -n $3 ]]; then
				act_fit _k "Enter keep $3 · Tab edit it"
			else
				act_fit _k "Enter accept · Esc clear / leave empty"
			fi
			if [[ -z $AE_VAL ]]; then
				ctl_clean _sh "${3:0:COLS-8}"
				_sh="$A▏$R$DI$_sh$R"
			else
				act_field _sh $((COLS - 8)) "$1"
			fi
			act_dock "$B$_lb$R" "$A›$R $_sh" "$DI$_k$R"
		fi
		read_ev || {
			AE_VAL=""
			return 1
		}
		case $EV in
		ENTER) return 0 ;;
		ESC)
			[[ -z $AE_VAL && -z $3 ]] && return 1
			AE_VAL="" AE_POS=0
			;;
		TAB) [[ -z $AE_VAL ]] && AE_VAL=$3 && AE_POS=${#AE_VAL} ;;
		RESIZE) act_resized ;;
		*) act_key ;;
		esac
	done
}

# Yes / No in the dock. Keys only move the choice and Enter confirms it, so the
# old habit "y, Enter" does the same thing and never leaks an Enter onwards.
act_yesno() { # label default(0 = yes, 1 = no) -> 0 yes, 1 no
	local _lb=$1 _c=$2 _y _n EV_TICK=0 _x _r
	act_fit _lb "$_lb"
	while :; do
		if ((_c == 0)); then
			_y="$SB$A$B › Yes $R" _n="$DI   No $R"
		else
			_y="$DI   Yes $R" _n="$SB$A$B › No $R"
		fi
		act_fit _x "←→ choose · Enter confirm · Esc no"
		act_dock "$B$_lb$R" "$_y  $_n" "$DI$_x$R"
		read_ev || return 1
		case $EV in
		ENTER) return "$_c" ;;
		ESC) return 1 ;;
		KEY:[yY]) _c=0 ;;
		KEY:[nN]) _c=1 ;;
		LEFT | KEY:h) _c=0 ;;
		RIGHT | KEY:l) _c=1 ;;
		TAB | SHIFTTAB) _c=$((1 - _c)) ;;
		RESIZE)
			act_resized
			act_label _lb "$1"
			act_fit _lb "$_lb"
			;;
		MOUSE:0\;*M)
			# A click selects; a second click on the choice confirms it.
			_x=${EV#MOUSE:0;}
			_r=${_x#*;}
			_r=${_r%M}
			_x=${_x%%;*}
			((_r == ACT_BOT + 3)) || continue
			if ((_x >= 3 && _x <= 9)); then
				((_c == 0)) && return 0
				_c=0
			elif ((_x >= 12 && _x <= 17)); then
				((_c == 1)) && return 1
				_c=1
			fi
			;;
		esac
	done
}

# Text for the viewer, one line per record: no CR, tabs expanded, colors kept,
# every other control sequence or character made harmless. Each line gets an
# "x" in front so that splitting on newlines keeps the empty ones. Capped by
# size only (an endless producer ends when awk does); "lines bytes" of the
# result go to the file named by the argument.
ACT_BYTES=268435456
act_prep() { # [totals-file] : stdin -> stdout
	PB_M=${1:-} LC_ALL=C awk -v max="$ACT_BYTES" '
	function plain(s) {
		gsub(/\033\[[0-9;?]*[@-~]/, "", s)
		gsub(/\302[\200-\237]/, "?", s)
		gsub(/[\001-\010\013-\037\177]/, "?", s)
		return s
	}
	{
		sub(/\r+$/, "")
		if (match($0, /.*\r/)) $0 = substr($0, RLENGTH + 1)
		s = $0; out = ""
		while (match(s, /\033\[[0-9;]*m/)) {
			out = out plain(substr(s, 1, RSTART - 1)) substr(s, RSTART, RLENGTH)
			s = substr(s, RSTART + RLENGTH)
		}
		s = out plain(s)
		if (index(s, "\t")) {
			n = split(s, p, "\t"); out = p[1]
			for (i = 2; i <= n; i++) {
				t = out; gsub(/\033\[[0-9;]*m/, "", t); gsub(/[\200-\277]/, "", t)
				k = 8 - length(t) % 8
				out = out sprintf("%" k "s", "") p[i]
			}
			s = out
		}
		print "x" s
		b += length(s) + 2
		if (b >= max) {
			s = "x… cut here: the first " int(max / 1048576) " MB are shown"
			print s; b += length(s) + 1; NR++
			exit
		}
	}
	END { if (ENVIRON["PB_M"] != "") print NR, b + 0 > ENVIRON["PB_M"] }'
}

VW=()        # the viewer's lines, each with its leading "x"
act_load() { # prepared-file -> VW
	local _g=1 _s IFS=$'\n'
	[[ $- == *f* ]] && _g=0
	_s=$(<"$1")
	set -f
	# shellcheck disable=SC2206
	VW=($_s)
	((_g)) && set +f
	((${#VW[@]})) || VW=(x)
}

# --- The viewer ---------------------------------------------------------------
# Long sources (a big log, a table) are read a block at a time, so nothing is
# cut off and nothing is loaded whole. A block source is a function
#   FN OP CURSOR   with OP first | last | next | prev | find
# that prints one block on stdout and sets PB_A / PB_Z (its cursors: prev gets
# the first loaded block's PB_A, next the last one's PB_Z), PB_H / PB_T (1 = it
# holds the very start / end) and PB_LAB (what the footer calls it) or PB_LN
# (its first line's number). It returns non-zero, with the reason on stdout,
# when it could not read. `find` is optional (PB_FIND=1): the block starting at
# the line with PB_Q, from CURSOR on in direction PB_DIR; 1 = not there.
PB_FN=""        # the open source ("" = VW holds everything)
PB_FIND=0       # 1 = the source answers `find`
PB_KEYFN=""     # KEY -> 0 and PB_GO=first|last (read again), 1 nothing to read, 2 not its key
PB_HINT=""      # its keys, for the dock
PB_NOTE=""      # a one-time message for the dock
PB_FOLLOW=()    # what `f` runs to follow the source live (Ctrl-C comes back)
PB_LINES=""     # lines in all, when known
PB_KEEP=4000    # lines kept around the view; blocks further away are dropped
PB_BYTES=131072 # size of a file block
PB_A="" PB_Z="" PB_H=0 PB_T=0 PB_LAB="" PB_LN="" PB_GO="" PB_Q="" PB_DIR=1 PB_GOT=0
PBK_N=() PBK_A=() PBK_Z=() PBK_H=() PBK_T=() PBK_LAB=() PBK_LN=() # the loaded blocks

# Load a block into VW. It moves act_view's _top and _hit along with the lines
# it adds in front or drops.
pb_fetch() { # op [keep] : keep = a failed `first` leaves the view as it is
	local _op=$1 _k=${#PBK_N[@]} _c="" _f="$BG_DIR/block" _i _n _rc
	local -a _o
	case $_op in
	next)
		((PBK_T[_k - 1])) && return 1
		_c=${PBK_Z[_k - 1]}
		;;
	prev)
		((PBK_H[0])) && return 1
		_c=${PBK_A[0]}
		;;
	find) if ((PB_DIR > 0)); then _c=${PBK_Z[_k - 1]}; else _c=${PBK_A[0]}; fi ;;
	esac
	PB_A="" PB_Z="" PB_H=0 PB_T=0 PB_LAB="" PB_LN="" PB_GOT=0
	act_status "reading…"
	"$PB_FN" "$_op" "$_c" </dev/null >"$_f.raw"
	_rc=$?
	if [[ $PB_FN == pb_file && $PB_PREP == 1 ]]; then
		_f="$_f.raw"
	else
		act_prep <"$_f.raw" >"$_f"
	fi
	_o=(${VW[@]+"${VW[@]}"})
	_n=0
	VW=()
	[[ -s $_f ]] && act_load "$_f" && _n=${#VW[@]}
	if ((_rc != 0 && _k)) && [[ $_op != first || -n ${2:-} ]]; then
		[[ $_op == find ]] || PB_NOTE="could not read on: ${VW[0]:+${VW[0]:1}}"
		VW=(${_o[@]+"${_o[@]}"})
		return 1
	fi
	((_rc != 0)) && PB_H=1 PB_T=1
	PB_GOT=$_n
	case $_op in
	next)
		if ((_n == 0)); then
			VW=(${_o[@]+"${_o[@]}"})
			PBK_T[_k - 1]=1
			return 1
		fi
		VW=(${_o[@]+"${_o[@]}"} "${VW[@]}")
		PBK_N[_k]=$_n PBK_A[_k]=$PB_A PBK_Z[_k]=$PB_Z PBK_H[_k]=0 PBK_T[_k]=$PB_T
		PBK_LAB[_k]=$PB_LAB PBK_LN[_k]=$PB_LN
		_i=0
		_n=${#VW[@]}
		while ((_n - PBK_N[_i] >= PB_KEEP)); do
			_n=$((_n - PBK_N[_i]))
			_i=$((_i + 1))
		done
		if ((_i)); then
			_top=$((_top - (${#VW[@]} - _n))) _hit=$((_hit - (${#VW[@]} - _n)))
			VW=("${VW[@]:${#VW[@]}-_n}")
			PBK_N=("${PBK_N[@]:_i}") PBK_A=("${PBK_A[@]:_i}") PBK_Z=("${PBK_Z[@]:_i}")
			PBK_H=("${PBK_H[@]:_i}") PBK_T=("${PBK_T[@]:_i}")
			PBK_LAB=("${PBK_LAB[@]:_i}") PBK_LN=("${PBK_LN[@]:_i}")
		fi
		;;
	prev)
		if ((_n == 0)); then
			VW=(${_o[@]+"${_o[@]}"})
			PBK_H[0]=1
			return 1
		fi
		VW=("${VW[@]}" ${_o[@]+"${_o[@]}"})
		_top=$((_top + _n)) _hit=$((_hit + _n))
		PBK_N=("$_n" "${PBK_N[@]}") PBK_A=("$PB_A" "${PBK_A[@]}") PBK_Z=("$PB_Z" "${PBK_Z[@]}")
		PBK_H=("$PB_H" "${PBK_H[@]}") PBK_T=(0 "${PBK_T[@]}")
		PBK_LAB=("$PB_LAB" "${PBK_LAB[@]}") PBK_LN=("$PB_LN" "${PBK_LN[@]}")
		_i=$_k
		_n=${#VW[@]}
		while ((_n - PBK_N[_i] >= PB_KEEP)); do
			_n=$((_n - PBK_N[_i]))
			_i=$((_i - 1))
		done
		if ((_i < _k)); then
			_i=$((_i + 1))
			VW=("${VW[@]:0:_n}")
			PBK_N=("${PBK_N[@]:0:_i}") PBK_A=("${PBK_A[@]:0:_i}") PBK_Z=("${PBK_Z[@]:0:_i}")
			PBK_H=("${PBK_H[@]:0:_i}") PBK_T=("${PBK_T[@]:0:_i}")
			PBK_LAB=("${PBK_LAB[@]:0:_i}") PBK_LN=("${PBK_LN[@]:0:_i}")
		fi
		;;
	*)
		_hit=-1
		((_n)) || VW=("x(empty)")
		PBK_N=("${#VW[@]}") PBK_A=("$PB_A") PBK_Z=("$PB_Z") PBK_H=("$PB_H") PBK_T=("$PB_T")
		PBK_LAB=("$PB_LAB") PBK_LN=("$PB_LN")
		;;
	esac
	return 0
}

pb_fill() { # load until the wanted view (_top, _h of act_view) is covered
	while :; do
		_n=${#VW[@]}
		if ((_top + _h > _n && ! PBK_T[${#PBK_T[@]} - 1])); then
			pb_fetch next || break
		elif ((_top < 0 && ! PBK_H[0])); then
			pb_fetch prev || break
		else
			break
		fi
	done
	_n=${#VW[@]}
}

pb_foot() { # var row : where the line at index row is, for the footer
	local _i _s=0 _k=${#PBK_N[@]} _t="" _e=$2 _m=" · more below"
	for ((_i = 0; _i < _k - 1; _i++)); do
		((_e < _s + PBK_N[_i])) && break
		_s=$((_s + PBK_N[_i]))
	done
	if [[ -n ${PBK_LN[_i]} ]]; then
		_e=$((PBK_LN[_i] + _e - _s))
		_s=$((_e - _h + 1))
		((_s < 1)) && _s=1
		_t="lines $_s-$_e${PB_LINES:+ of $PB_LINES}"
	else
		_t=${PBK_LAB[_i]}
	fi
	(($2 >= ${#VW[@]} - 1 && PBK_T[_k - 1])) && _m=" · end"
	[[ -n $_t ]] || _m=${_m# · }
	printf -v "$1" '%s' "$_t$_m"
}

pb_stopped() { # Esc (bash 4+) or Ctrl-C during a long search
	((PB_STOP)) && return 0
	((BASH_VERSINFO[0] >= 4)) && read -t 0 || return 1
	read_ev
	[[ $EV == ESC || $EV == CTRLC || $EV == KEY:q ]]
}

pb_search() { # text from step : past the loaded lines when needed -> _top ; 1 = not found
	local PB_STOP=0 _rc=1 _w=end _i
	if act_find "$1" "$2" "$3" 1; then
		_top=$AF
		return 0
	fi
	(($3 < 0)) && _w=start
	PB_Q=$1 PB_DIR=$3
	if ((PB_FIND)); then
		if ((! ($3 > 0 ? PBK_T[${#PBK_T[@]} - 1] : PBK_H[0]))) && pb_fetch find; then
			_top=0 AF=0
			return 0
		fi
		PB_NOTE="not found up to the $_w"
		return 1
	fi
	trap 'PB_STOP=1' INT
	_w="not found up to the $_w"
	while :; do
		if (($3 > 0)); then pb_fetch next || break; else pb_fetch prev || break; fi
		if (($3 > 0)); then _i=$((${#VW[@]} - PB_GOT)); else _i=$((PB_GOT - 1)); fi
		act_find "$1" "$_i" "$3" 1 && _rc=0 && _top=$AF && break
		pb_stopped && _w="search stopped here · n goes on" && break
	done
	trap ':' INT
	if ((_rc)); then
		PB_NOTE=$_w
		if (($3 > 0)); then _top=$((${#VW[@]} - _h)); else _top=0; fi
		((_top < 0)) && _top=0
	fi
	return "$_rc"
}

# How the viewer colors a line of plain text, without a fork: the search term
# stands out, and with VW_SEV=1 (a tool that shows logs sets it once) a line
# with an error is red, one with a warning yellow. nocasematch is on.
VW_SEV=0
VW_ERE='(^|[^a-zA-Z])(err|error|crit|critical|alert|emerg|fatal|panic|fail|failed|failure|exception|traceback)([^a-zA-Z]|$)|" 5[0-9][0-9] '
VW_WRE='(^|[^a-zA-Z])(warn|warning|deprecated|denied|timeout|timed out)([^a-zA-Z]|$)|" 4[0-9][0-9] '
vw_paint() { # var text term-as-regex ("" = none)
	local _t=$2 _o="" _c="" _n=0 _m _u
	if ((VW_SEV)); then
		if [[ $_t =~ $VW_ERE ]]; then _c=$RE; elif [[ $_t =~ $VW_WRE ]]; then _c=$YE; fi
	fi
	while [[ -n $3 && -n $_t && $_t =~ $3 ]] && ((_n++ < 50)); do
		_m=${BASH_REMATCH[0]}
		_u=${_t%%"$_m"*}
		_o+="$_u$R$A$B$_m$R$_c"
		_t=${_t:${#_u}+${#_m}}
	done
	printf -v "$1" '%s' "$_c$_o$_t"
}

vw_term() { # var text : the text as a regex that matches only itself
	local _i _x="" _ch
	for ((_i = 0; _i < ${#2}; _i++)); do
		_ch=${2:_i:1}
		case $_ch in [][\\.^\$*+?\(\)\{\}\|]) _x+="\\$_ch" ;; *) _x+=$_ch ;; esac
	done
	printf -v "$1" '%s' "$_x"
}

# It draws in the body, so what it showed last stays on the screen for a
# question that follows. Keys are read from the terminal even when the caller's
# stdin is a file.
act_view() { # title [end] : show VW, or the block source PB_FN
	local _t=$1 _top=0 _left=0 _h _n=${#VW[@]} _i _l _b _w _q="" _s _a _z _k _f _p="" _hit=-1 _qr="" EV_TICK=0
	act_raw
	_h=$((ACT_BOT - ACT_TOP + 1))
	if [[ -n $PB_FN ]]; then
		PBK_N=()
		if [[ ${2:-} == end ]]; then pb_fetch last; else pb_fetch first; fi
		_n=${#VW[@]}
		[[ ${2:-} == end ]] && _top=$((_n - _h))
	elif [[ ${2:-} == end ]]; then
		_top=$_n
	fi
	while :; do
		_w=$((COLS - 3))
		[[ -n $PB_FN ]] && pb_fill
		((_top > _n - _h)) && _top=$((_n - _h))
		((_top < 0)) && _top=0
		if ((BASH_VERSINFO[0] < 4)) || ! read -t 0; then
			_b=$'\e[?7l'
			_a=0
			[[ -n $_q || $VW_SEV == 1 ]] && ! shopt -q nocasematch && _a=1 && shopt -s nocasematch
			for ((_i = 0; _i < _h; _i++)); do
				_b+=$'\e['"$((ACT_TOP + _i));1H"
				if ((_top + _i < _n)); then
					_l=${VW[_top + _i]#x}
					_s="  "
					[[ -n $_q && $_l == *"$_q"* ]] && _s=" $A▸$R"
					if [[ $_l == *$'\e'* ]]; then
						if ((_left > 0)); then
							strip_to _l "$_l"
							_l=${_l:_left:_w}
						elif ((${#_l} > _w)); then
							clip_to _l "$_l" "$_w"
						fi
					else
						_l=${_l:_left:_w}
						[[ -n $_q || $VW_SEV == 1 ]] && vw_paint _l "$_l" "$_qr"
					fi
					_b+="$_s$_l$R"
				fi
				_b+=$'\e[K'
			done
			((_a)) && shopt -u nocasematch
			printf '%s\e[?7h' "$_b"
			_z=$((_top + _h))
			((_z > _n)) && _z=$_n
			if [[ -n $PB_FN ]]; then
				pb_foot _f $((_z - 1))
			else
				_f="lines $((_top + 1))-$_z of $_n"
			fi
			((_left)) && _f+=" · column $((_left + 1))"
			[[ -n $_q ]] && _f+=" · /$_q"
			[[ -n $PB_NOTE ]] && _f="$PB_NOTE · $_f"
			PB_NOTE=""
			act_fit _f "$_f"
			act_fit _l "$_t"
			if [[ -n $PB_HINT ]]; then
				_k="↑↓ PgUp PgDn scroll · ←→ sideways · g G ends · / search · $PB_HINT · q back"
				((${#_k} > COLS - 4)) && _k="↑↓ ←→ g G · / · $PB_HINT · q back"
			elif ((COLS >= 84)); then
				_k="↑↓ PgUp PgDn scroll · ←→ sideways · g G ends · / search · n N next · q back"
			else
				_k="↑↓ scroll · ←→ · / search · q back"
			fi
			act_fit _k "$_k"
			act_dock "$B$_l$R" "$DI$_f$R" "$DI$_k$R"
		fi
		if [[ -n $_p ]]; then
			EV=$_p
			_p=""
		else
			read_ev || break
		fi
		_i=${#PBK_N[@]}
		case $EV in
		UP | KEY:k) _top=$((_top - 1)) ;;
		DOWN | KEY:j) _top=$((_top + 1)) ;;
		PGUP) _top=$((_top - _h + 1)) ;;
		PGDN | 'KEY: ') _top=$((_top + _h - 1)) ;;
		HOME | KEY:g)
			[[ -n $PB_FN ]] && ((! PBK_H[0])) && pb_fetch first keep
			_top=0 _left=0
			;;
		END | KEY:G)
			# Read again even at the end: a live log has grown meanwhile.
			[[ -n $PB_FN ]] && pb_fetch last
			_top=$((${#VW[@]} - _h))
			;;
		RIGHT | KEY:l) _left=$((_left + 8)) ;;
		LEFT | KEY:h) _left=$((_left > 8 ? _left - 8 : 0)) ;;
		MOUSE:64*) _top=$((_top - 3)) ;;
		MOUSE:65*) _top=$((_top + 3)) ;;
		KEY:/ | KEY:n | KEY:N)
			_z=1 _a=$((_top + 1))
			if [[ $EV == KEY:/ ]]; then
				act_edit 0 "Search (empty: no search)" ""
				_q=$AE_VAL _a=$_top
				vw_term _qr "$_q"
			else
				# From the last hit while it is in view: near the end it is not at the top.
				[[ $EV == KEY:N ]] && _z=-1 _a=$((_top - 1))
				((_hit >= _top && _hit < _top + _h)) && _a=$((_hit + _z))
			fi
			if [[ -n $_q ]]; then
				if [[ -n $PB_FN ]]; then pb_search "$_q" "$_a" "$_z"; else act_find "$_q" "$_a" "$_z" && _top=$AF; fi && _hit=$AF
			fi
			;;
		RESIZE)
			act_resized
			_h=$((ACT_BOT - ACT_TOP + 1))
			;;
		ENTER | ESC | KEY:q | KEY:Q | KEY:b) break ;;
		KEY:*)
			if [[ $EV == KEY:f && -n $PB_FN && -n ${PB_FOLLOW[0]:-} ]]; then
				act_resized
				act_status "following live"
				act_cooked
				"${PB_FOLLOW[@]}"
				act_raw
				act_resized
				pb_fetch last
				_top=$((${#VW[@]} - _h)) _left=0
			elif [[ -n $PB_KEYFN ]]; then
				PB_GO=first
				if "$PB_KEYFN" "${EV#KEY:}"; then
					pb_fetch "$PB_GO"
					_top=0 _left=0
					[[ $PB_GO == last ]] && _top=$((${#VW[@]} - _h))
				fi
			fi
			;;
		esac
		# A held key must not queue up reads: drop its repeats that came in
		# while a block was loading, keep any other key.
		if [[ -n $PB_FN ]] && ((BASH_VERSINFO[0] >= 4)); then
			_b=$_top
			pb_fill
			if ((_b != _top || _i != ${#PBK_N[@]})); then
				_l=$EV
				while read -t 0; do
					read_ev || break
					[[ $EV == "$_l" ]] || { _p=$EV && break; }
				done
			fi
		fi
	done
	printf '\e[%s;1H\n' "$ACT_BOT"
	act_cooked
	ACT_VIEWED=1
	PB_FN="" PB_FIND=0 PB_KEYFN="" PB_HINT="" PB_LINES="" PB_NOTE="" PB_FOLLOW=()
}

AF=0
act_find() { # text from step [1 = stop at the ends] : the next line of VW with the text -> AF
	local _i=$2 _c=0 _n=${#VW[@]} _set=0 _rc=1 _l
	shopt -q nocasematch || _set=1
	shopt -s nocasematch
	while ((_c < _n)); do
		((${4:-0} && (_i < 0 || _i >= _n))) && break
		_i=$(((_i + _n) % _n))
		_l=${VW[_i]#x}
		if [[ $_l == *"$1"* ]]; then
			AF=$_i _rc=0
			break
		fi
		_i=$((_i + $3))
		_c=$((_c + 1))
	done
	((_set)) && shopt -u nocasematch
	return "$_rc"
}

# The block source for files: cursors are byte offsets at line starts, so any
# place in a file of any size costs one seek and one block.
PB_FILE="" # the file
PB_PREP=0  # 1 = act_prep's output (no further cleaning, line numbers known)
PB_SIZE=0
pb_size() { # file -> PB_SIZE (-1 = no answer)
	PB_SIZE=-1
	read -r _ _ _ _ PB_SIZE _ < <(r_root "$1" ls -lnLd -- "$1" 2>/dev/null)
	[[ $PB_SIZE =~ ^[0-9]+$ ]] || PB_SIZE=-1
}

pb_mb() { # var bytes : "12.3 MB"
	if (($2 < 1048576)); then
		printf -v "$1" '%s KB' "$((($2 + 1023) / 1024))"
	else
		printf -v "$1" '%s.%s MB' "$(($2 / 1048576))" "$(($2 % 1048576 * 10 / 1048576))"
	fi
}

pb_bytes() { # offset count : that part of PB_FILE, NULs made harmless so that awk can count
	# shellcheck disable=SC2094
	r_root "$PB_FILE" tail -c "+$(($1 + 1))" -- "$PB_FILE" 2>/dev/null | head -c "$2" | LC_ALL=C tr '\000' '?'
}

pb_file() { # op cursor
	local _a=0 _z _n _x _y _ln="" _m="$BG_DIR/block.m" _op=$1
	if ((! PB_PREP)); then
		pb_size "$PB_FILE"
		if ((PB_SIZE < 0)); then
			printf 'cannot read %s\n' "$PB_FILE"
			return 1
		fi
	fi
	case $_op in
	first) ((PB_PREP)) && _ln=1 ;;
	find)
		_a=$2 _n=$((PB_SIZE - $2))
		((PB_DIR < 0)) && _a=0 _n=$2
		((_n > 0)) || return 1
		_x="" _y=""
		: >"$_m"
		pb_bytes "$_a" "$_n" | PB_Q=$PB_Q LC_ALL=C awk -v BINMODE=3 -v d="$PB_DIR" -v prep="$PB_PREP" '
			BEGIN { q = tolower(ENVIRON["PB_Q"]) }
			index(tolower(prep ? substr($0, 2) : $0), q) { o = p + 0; l = NR; f = 1; if (d > 0) exit }
			{ p += length($0) + 1 }
			END { if (f) print o, l }' >"$_m"
		read -r _x _y <"$_m"
		[[ -n $_x ]] || return 1
		_a=$((_a + _x))
		if ((PB_PREP)); then
			_ln=$_y
			((PB_DIR > 0)) && _ln=$((PBK_LN[${#PBK_LN[@]} - 1] + PBK_N[${#PBK_N[@]} - 1] + _y - 1))
		fi
		;;
	next)
		_a=$2
		((PB_PREP)) && _ln=$((PBK_LN[${#PBK_LN[@]} - 1] + PBK_N[${#PBK_N[@]} - 1]))
		;;
	last | prev)
		_z=$2
		[[ $_op == last ]] && _z=$PB_SIZE
		((_z > PB_SIZE)) && _z=$PB_SIZE # the log was emptied or rotated
		_a=$((_z > PB_BYTES ? _z - PB_BYTES : 0))
		;;
	esac
	_n=$PB_BYTES
	case $_op in
	last | prev) _n=$((_z - _a)) _x=0 ;;
	*)
		((_a + _n > PB_SIZE)) && _n=$((PB_SIZE - _a))
		_x=1
		;;
	esac
	PB_A=$_a PB_Z=$_a
	if ((_n <= 0)); then
		PB_H=$((_a == 0)) PB_T=1
		return 0
	fi
	# Whole lines only: forwards the cut last line waits for the next block,
	# backwards the cut first one belongs to the block before. A line longer
	# than a block is shown in pieces.
	: >"$_m"
	pb_bytes "$_a" "$_n" | PB_M=$_m LC_ALL=C awk -v BINMODE=3 -v n="$_n" -v fwd="$_x" \
		-v edge="$((_x ? _a + _n >= PB_SIZE : _a == 0))" '
		!fwd && !edge && NR == 1 { held = $0; h = length($0) + 1; next }
		{
			l = length($0) + 1
			if (p + l > n - h) {
				if (fwd && !edge && p > 0) exit
				l = n - h - p
			}
			p += l; c++
			print
		}
		END {
			if (h && !c) { print held; c = 1; h = 0; p = n }
			print h + 0, h + p, c + 0 > ENVIRON["PB_M"]
		}'
	_x=0 _y=$_n _z=1
	read -r _x _y _z <"$_m"
	if ((${_z:-0} == 0)); then
		printf 'cannot read %s\n' "$PB_FILE"
		return 1
	fi
	PB_A=$((_a + ${_x:-0})) PB_Z=$((_a + ${_y:-_n}))
	PB_H=$((PB_A == 0)) PB_T=$((PB_Z >= PB_SIZE))
	if ((PB_PREP)); then
		case $_op in
		last) _ln=$((PB_LINES - _z + 1)) ;;
		prev) _ln=$((PBK_LN[0] - _z)) ;;
		esac
		PB_LN=$_ln
	else
		pb_mb _x "$PB_Z"
		pb_mb _y "$PB_SIZE"
		PB_LAB="$_x of $_y ($((PB_SIZE ? PB_Z * 100 / PB_SIZE : 100))%)"
	fi
	return 0
}

pb_span() { # first last ("YYYY-MM-DD?HH:MM:SS…") -> PB_LAB
	local _a="${1:0:10} ${1:11:8}" _z="${2:0:10} ${2:11:8}"
	[[ ${1:0:10} == "${2:0:10}" ]] && _z=${2:11:8}
	PB_LAB="$_a → $_z"
}

# The block source for the systemd journal. A cursor is "i:C" (from entry C on)
# or "a:C" (after it), read in the direction of the block, so the two ends of a
# block never repeat or lose an entry.
PB_JC=() # the command: journalctl --no-pager -q -o short-iso [filters]
PB_JN=500
pb_journal() { # op cursor
	local _c=$2 _rev=0 _x _n=0 _cur="" _f="" _l="" _m="$BG_DIR/block.m"
	local -a _a
	case $1 in
	first)
		_x=""
		IFS= read -r _x < <("${PB_JC[@]}" -o json 2>/dev/null)
		_x=${_x#*__CURSOR\"}
		_x=${_x#*\"}
		_c=""
		[[ -n $_x ]] && _c="i:${_x%%\"*}"
		;;
	last) _rev=1 _c="" ;;
	prev) _rev=1 ;;
	esac
	_a=(-n "$PB_JN" --show-cursor)
	((_rev)) && _a+=(-r)
	case $_c in
	i:*) _a+=("--cursor=${_c#i:}") ;;
	a:*) _a+=("--after-cursor=${_c#a:}") ;;
	esac
	: >"$_m"
	"${PB_JC[@]}" "${_a[@]}" 2>&1 | PB_M=$_m LC_ALL=C awk -v rev="$_rev" '
		/^-- cursor: / { cur = substr($0, 12); next }
		/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T/ {
			n++; l = substr($0, 1, 19)
			if (f == "") f = l
			e[++k] = $0
			next
		}
		/^-- / || !k { e[++k] = $0; next }
		{ e[k] = e[k] "\n" $0 }
		END {
			if (rev) for (i = k; i > 0; i--) print e[i]
			else for (i = 1; i <= k; i++) print e[i]
			print n + 0, k + 0 > ENVIRON["PB_M"]
			print cur > ENVIRON["PB_M"]
			if (rev) print l, f > ENVIRON["PB_M"]
			else print f, l > ENVIRON["PB_M"]
		}'
	{
		read -r _n _x
		IFS= read -r _cur
		read -r _f _l
	} <"$_m"
	if ((${_n:-0} == 0)); then
		((${_x:-0} > 0)) && return 1 # its message is the output
		PB_H=1 PB_T=1
		return 0
	fi
	if ((_rev)); then
		PB_A="a:$_cur" PB_H=$((_n < PB_JN))
		case $_c in
		i:*) PB_Z="a:${_c#i:}" ;;
		a:*) PB_Z="i:${_c#a:}" ;;
		*) PB_T=1 ;;
		esac
	else
		PB_Z="a:$_cur" PB_T=$((_n < PB_JN))
		case $_c in
		i:*) PB_A="a:${_c#i:}" ;;
		a:*) PB_A="i:${_c#a:}" ;;
		esac
		[[ $1 == first ]] && PB_H=1
	fi
	pb_span "$_f" "$_l"
	return 0
}

page_journal() { # journalctl-command... : that journal in the viewer, newest entry first on screen
	# sudo asks for its password here, on the open screen; refused = no viewer
	if [[ $1 == as_root ]] && needs_sudo && ! as_root "$2" -n 0 -q >/dev/null; then
		PB_FOLLOW=() ACT_RES="${YE}not opened, it needs root$R"
		return 1
	fi
	PB_JC=("$@")
	page_blocks pb_journal end
}

# Show an act_prep result ("lines bytes" beside it in FILE.m): small ones from
# memory, bigger ones a block at a time.
act_show() { # prepared-file title [end]
	local _l="" _b=""
	[[ -r $1.m ]] && read -r _l _b <"$1.m"
	if [[ -z $_b ]]; then # cut short by Ctrl-C
		pb_size "$1"
		_b=$PB_SIZE
	fi
	if ((_b <= PB_BYTES * 4)); then
		PB_FN=""
		act_load "$1"
	else
		[[ -n $_l ]] || read -r _l _ < <(wc -l <"$1")
		PB_FN=pb_file PB_FILE=$1 PB_PREP=1 PB_FIND=1 PB_SIZE=$_b PB_LINES=$_l
	fi
	if [[ -t 0 ]]; then act_view "$2" "${3:-}"; else act_view "$2" "${3:-}" </dev/tty; fi
}

page_blocks() { # FN [end] : a block source in the viewer (the contract is above)
	if ((! ACT_ON)) || ! bg_dir; then
		if [[ ${2:-} == end ]]; then "$1" last ""; else "$1" first ""; fi
		return
	fi
	PB_FN=$1
	[[ -n ${PB_FOLLOW[0]:-} ]] && PB_HINT="f follow live"
	if [[ -t 0 ]]; then act_view "$ACT_TITLE" "${2:-}"; else act_view "$ACT_TITLE" "${2:-}" </dev/tty; fi
	return 0
}

page_file() { # file [end] : a file of any size in the viewer
	if ((! ACT_ON)); then
		r_root "$1" cat -- "$1"
		return
	fi
	if [[ ! -r $1 ]] && needs_sudo && ! as_root tail -c 1 -- "$1" >/dev/null; then
		PB_FOLLOW=() ACT_RES="${YE}not opened, it needs root$R" # see page_journal
		return 1
	fi
	PB_FILE=$1 PB_PREP=0 PB_FIND=1
	page_blocks pb_file "${2:-}"
}

term_open() { # title
	local _u=$UI_ACTIVE
	bg_stop
	JOB=""
	ACT_VIEWED=0 ACT_LOG="" ACT_RES=""
	if ((! _u)); then # not in the UI: plain output
		((CLI_ON)) || printf '\n'
		printf '\n  %s%s%s\n\n' "$B" "$1" "$R"
		trap ':' INT
		return 0
	fi
	bg_dir # here, not in a subshell that would lose the name (page, act_list)
	act_label ACT_TITLE "$1"
	ctl_clean ACT_TITLE "$ACT_TITLE"
	UI_ACTIVE=0
	ACT_ON=1
	printf '\e[2J'
	act_chrome
	printf '\e[%s;1H\n' "$ACT_TOP"
	act_status "working…"
	act_cooked
	trap ':' INT
}

# TERM_NOWAIT=1 (set by the tool just before) skips the Enter step once: for a
# screen the user has already left with a key of its own (the db tool's row
# browser ends on "q"), where a second prompt would only be in the way.
TERM_NOWAIT=0
term_close() { # [toast] [color]
	if ((CLI_ON)); then # no screen to go back to
		TERM_NOWAIT=0
		trap - INT
		toast "${1:-}" "${2:-$MU}"
		return 0
	fi
	if ((TERM_NOWAIT || ACT_VIEWED)); then
		TERM_NOWAIT=0
	elif ((ACT_ON)); then
		[[ -n ${1:-} ]] && ACT_RES="${2:-$DI}$1$R"
		((GATE_HIT)) && ACT_RES="$TOASTC$TOAST$R"
		act_wait
	else
		printf '\n  %sPress Enter to return to %s…%s' "$DI" "$TUI_NAME" "$R"
		read -r _ || true
	fi
	trap on_signal INT
	if ((ACT_ON)); then
		ACT_ON=0
		printf '\e[r'
		act_raw
		if ((WINCHED)); then
			WINCHED=0
			refresh_size
		fi
		UI_ACTIVE=1
		FRAME_CLEAR=1
	else
		init_term
	fi
	toast "${1:-}" "${2:-$MU}"
	declare -F on_return >/dev/null && on_return
	return 0
}

act_wait() { # the result stays up until Enter; a long output can be scrolled
	local _k _n=0 EV_TICK=0
	_k="Enter return to $TUI_NAME"
	if [[ -n $ACT_LOG && -s $ACT_LOG ]]; then
		act_prep "$ACT_LOG.v.m" <"$ACT_LOG" >"$ACT_LOG.v" 2>/dev/null && read -r _n _ <"$ACT_LOG.v.m"
		((_n > ACT_BOT - ACT_TOP - 2)) && _k+=" · ↑ scroll the output ($_n lines)"
	fi
	act_fit _k "$_k"
	act_raw
	printf '\e7'
	while :; do
		act_dock "${ACT_RES:-${DI}finished$R}" "" "$DI$_k$R"
		read_ev || break
		case $EV in
		ENTER | ESC | KEY:q | KEY:Q | KEY:b) break ;;
		UP | PGUP | HOME | KEY:k | KEY:v | MOUSE:64*)
			((_n)) && act_show "$ACT_LOG.v" "Output — $ACT_TITLE" end && break
			;;
		RESIZE) act_resized ;;
		esac
	done
}

# Programs that talk to the user themselves keep the terminal as their output:
# with a file behind it they would hide their prompts or refuse to ask.
act_direct() { # cmd... : 0 when its output must not be captured
	local _c
	while (($#)); do
		case $1 in
		as_root | sudo | command | nt_nopc | wcmd | env) shift ;;
		w_root | r_root | ut_tmo) shift 2 || return 1 ;;
		*) break ;;
		esac
	done
	_c=${1:-}
	_c=${_c##*/}
	case ${_c%.exe} in
	ssh* | su | passwd | adduser | chsh | visudo | certbot | acme.sh | gh | dk_tty | winpty | tail | \
		log | apt | apt-get | dnf | yum | pacman | zypper | apk | brew | winget | choco | pip* | npm | \
		bash | diskpart | rm | curl | wget | ev_sh_mgr | nvm | fnm | volta | pyenv | goenv | rbenv | \
		jenv | uv | sdk | ufw | gpg) return 0 ;;
	systemctl | sda | sd | dk | compose_in | docker | git | journalctl | sh)
		shift
		case " $* " in *" edit "* | *" -f "* | *" -it "* | *" login "* | *" commit "*) return 0 ;; esac
		;;
	esac
	return 1
}

act_follow() { # file : print it as it grows, until file.end exists (or a signal ended the tool)
	local _l _e=0
	while :; do
		[[ -e $1.end || ! -e $1 ]] && _e=1
		_l=""
		while IFS= read -r _l; do printf '%s\n' "$_l"; done
		[[ -n $_l ]] && printf '%s' "$_l"
		((_e)) && break
		sleep 0.1
	done <"$1"
}

run_shown() { # cmd... : print the command, run it, report the exit code -> RC
	local _o="" _p _s _rd=$GATE_READ
	GATE_READ=0 # for this command only, not for what it calls
	if [[ -n ${SHOWN_AS:-} ]]; then
		SHOWN=$SHOWN_AS SHOWN_AS="" # lib/files.sh: its script says nothing to a reader
	elif declare -F cmd_label >/dev/null; then cmd_label "$@"; else SHOWN="$*"; fi
	_s=$SHOWN
	printf '  %s$ %s%s\n\n' "$DI" "$SHOWN" "$R"
	if [[ -n $GATE ]] && ((! _rd)); then
		# A dry run goes on as if it had worked, to show the commands that follow.
		RC=0
		[[ $GATE == ro ]] && RC=1
		gate_stop "$_s"
		ACT_VIEWED=0
		ACT_RES="$YE$TOAST$R"
		printf '  %s\n' "$ACT_RES"
		return "$RC"
	fi
	if ((ACT_ON)); then
		ACT_VIEWED=0
		act_status "$SHOWN"
		if [[ -t 1 ]] && ! act_direct "$@" && bg_dir; then
			ACT_SEQ=$((ACT_SEQ + 1))
			_o="$BG_DIR/act.$ACT_SEQ"
		fi
	elif ((CLI_ON)) && [[ ! -t 1 ]] && bg_dir; then
		# x=$(toolbox nginx start) must not wait for the service it started.
		ACT_SEQ=$((ACT_SEQ + 1))
		_o="$BG_DIR/act.$ACT_SEQ"
	fi
	if [[ -n $_o ]] && : >"$_o"; then
		# A file, not a pipe: a service the command leaves running can keep it
		# open without holding this screen or dying of a broken pipe.
		act_follow "$_o" &
		_p=$!
		"$@" >"$_o" 2>&1
		RC=$?
		: >"$_o.end"
		wait "$_p" 2>/dev/null || wait "$_p" 2>/dev/null # Ctrl-C ends the first one early
		[[ -n $ACT_LOG ]] || ACT_LOG="$BG_DIR/act.log.$ACT_SEQ"
		{
			printf '$ %s\n\n' "$SHOWN"
			cat -- "$_o"
			printf '\n(exit code %s)\n\n' "$RC"
		} >>"$ACT_LOG"
	else
		"$@"
		RC=$?
	fi
	act_log "$RC" "$_s"
	((_rd)) || cli_done "$RC"
	printf '\n'
	if ((RC == 0)); then
		ACT_RES="$GR✔ done$R"
	else
		ACT_RES="$RE✖ exited with code $RC$R"
	fi
	printf '  %s\n' "$ACT_RES"
	return "$RC"
}

run_read() { # cmd... : run_shown for a command that only reads, so the gate lets it through
	GATE_READ=1
	run_shown "$@"
}

# A program that needs the whole terminal (a shell, an editor): the themed
# hand-off header, then the program, then the action screen again.
run_tty() { # cmd... -> its exit code, also in RC
	local _t _rd=$GATE_READ
	GATE_READ=0
	# What happens inside a shell or an editor is out of our hands: both modes refuse.
	if [[ -n $GATE ]] && ((! _rd)) && ! gate "open $*"; then
		RC=1
		return 1
	fi
	if ((! ACT_ON)); then
		"$@"
		RC=$?
		return "$RC"
	fi
	printf '\e[r'
	draw_handoff "$ACT_TITLE"
	"$@"
	RC=$?
	# What a failed program said (ssh, docker exec) must stay readable.
	if ((RC != 0)); then
		_t=$ACT_TITLE
		act_after "$ACT_TITLE" "$RC"
		ACT_ON=1 ACT_TITLE=$_t
		act_cooked
	fi
	# A full-screen program leaves the alternate screen when it ends.
	printf '\e[?1049h\e[0m\e[2J'
	((WINCHED)) && WINCHED=0 && refresh_size
	act_chrome
	printf '\e[%s;1H\n' "$ACT_TOP"
	act_status "working…"
	ACT_VIEWED=$((RC != 0)) # its Enter step is already done
	ACT_RES="$GR✔ closed$R"
	return "$RC"
}

ask() { # var prompt [default] : one line from the user, default when empty
	local _ans _lb
	if ((ACT_ON)); then
		ACT_VIEWED=0
		act_label _lb "$2"
		case $_lb in
		*'[y/N]' | *'[Y/n]')
			_ans=1
			[[ $_lb == *'[Y/n]' ]] && _ans=0
			if act_answer_yn "$2" "$_lb" "$_ans"; then _ans=y; else _ans=n; fi
			printf -v "$1" '%s' "$_ans"
			return 0
			;;
		esac
		printf '%s\e7' "$2"
		act_raw
		act_chrome
		act_edit 0 "$_lb" "${3:-}"
		_ans=$AE_VAL
		[[ -z $_ans ]] && _ans=${3:-}
		printf '\e8'
		act_cooked
		ctl_clean _lb "$_ans"
		printf '%s%s%s\n' "$A" "$_lb" "$R"
		printf -v "$1" '%s' "$_ans"
		return 0
	fi
	if ((CLI_ON)); then
		case $2 in
		*'[y/N]'* | *'[Y/n]'*)
			if cli_yes "$2"; then _ans=y; else _ans=n; fi
			printf -v "$1" '%s' "$_ans"
			return 0
			;;
		esac
		if ((! CLI_TTY)); then
			printf '%s' "$2"
			cli_refuse "a terminal"
			printf -v "$1" '%s' ""
			return 0
		fi
	fi
	if [[ -n ${3:-} ]]; then
		printf '%s%s[%s]%s ' "$2" "$DI" "$3" "$R"
	else
		printf '%s' "$2"
	fi
	IFS= read -r _ans || _ans=""
	[[ -z $_ans ]] && _ans=${3:-}
	printf -v "$1" '%s' "$_ans"
}

act_answer_yn() { # prompt label default : the dialog, with question and answer kept in the body
	local _r
	printf '%s\e7' "$1"
	act_raw
	act_chrome
	act_yesno "${2%\[*\]}" "$3"
	_r=$?
	printf '\e8'
	act_cooked
	if ((_r == 0)); then printf '%syes%s\n' "$A" "$R"; else printf '%sno%s\n' "$A" "$R"; fi
	((_r == 0)) && { prod_typed || _r=1; }
	return "$_r"
}

ask_secret() { # var prompt : one hidden line; nothing of it is ever printed
	local _ans _lb
	if ((ACT_ON)); then
		ACT_VIEWED=0
		act_label _lb "$2"
		printf '%s\e7' "$2"
		act_raw
		act_chrome
		act_edit 1 "$_lb" ""
		_ans=$AE_VAL
		AE_VAL=""
		printf '\e8'
		act_cooked
		if [[ -n $_ans ]]; then printf '%s(hidden)%s\n' "$DI" "$R"; else printf '\n'; fi
	elif ((CLI_ON && ! CLI_TTY)); then
		printf '%s' "$2"
		cli_refuse "a terminal"
		_ans=""
	else
		printf '%s' "$2"
		IFS= read -rs _ans || _ans=""
		printf '\n'
	fi
	printf -v "$1" '%s' "$_ans"
}

# --- Forms (DESIGN.md §5 "Form") -------------------------------------------------
# Several questions on one page, on an open action screen:
#   form_new
#   form_add VAR LABEL KIND [default] [hint] [choices]
#       KIND  text | secret | yn (y / n) | pick (one of "a|b|c"; VAR = its text)
#   form_run BUTTON [CHECK] [LIVE]   -> 0 the VARs are set, 1 cancelled (Esc)
# LIVE runs after every change with the VARs set: it may hide a field with
# form_off VAR 1 (0 shows it again) and fill FORM_NOTES, lines shown under the
# fields (form_note TEXT adds one, wrapped). CHECK runs on submit: to refuse, it calls form_bad VAR "why" and
# returns 1. Neither may draw or ask.
FF_VAR=() FF_LAB=() FF_KIND=() FF_VAL=() FF_HINT=() FF_OPT=() FF_OFF=()
FORM_NOTES=()
FORM_ERR=""
FORM_BAD=""

form_new() {
	FF_VAR=() FF_LAB=() FF_KIND=() FF_VAL=() FF_HINT=() FF_OPT=() FF_OFF=()
	FORM_NOTES=() FORM_ERR="" FORM_BAD=""
}

form_add() { # var label kind [default] [hint] [choices]
	local _v=${4:-}
	[[ $3 == pick && -z $_v ]] && _v=${6%%|*}
	[[ $3 == yn && $_v != y ]] && _v=n
	FF_VAR+=("$1") FF_LAB+=("$2") FF_KIND+=("$3") FF_VAL+=("$_v")
	FF_HINT+=("${5:-}") FF_OPT+=("${6:-}") FF_OFF+=(0)
}

form_off() { # var 0|1
	local _i
	for ((_i = 0; _i < ${#FF_VAR[@]}; _i++)); do
		[[ ${FF_VAR[_i]} == "$1" ]] && FF_OFF[_i]=$2
	done
	return 0
}

form_bad() { # var message
	FORM_BAD=$1
	FORM_ERR=$2
}

form_note() { # text : add it to FORM_NOTES, wrapped to the page
	local -a DL=()
	local DET_W=$((COLS - 6))
	dl_wrap "" "$1"
	FORM_NOTES+=(${DL[@]+"${DL[@]}"})
}

form_sync() { # live-fn : the VARs get their values, then the live hook runs
	local _i
	for ((_i = 0; _i < ${#FF_VAR[@]}; _i++)); do printf -v "${FF_VAR[_i]}" '%s' "${FF_VAL[_i]}"; done
	[[ -z $1 ]] || "$1"
	return 0
}

form_step() { # index 1|-1 : the next option of a pick, or the other half of a yn
	local _o _n _i _c=0 _g=1 IFS='|'
	if [[ ${FF_KIND[$1]} == yn ]]; then
		if [[ ${FF_VAL[$1]} == y ]]; then FF_VAL[$1]=n; else FF_VAL[$1]=y; fi
		return 0
	fi
	[[ $- == *f* ]] && _g=0
	set -f
	# shellcheck disable=SC2206
	_o=(${FF_OPT[$1]})
	((_g)) && set +f
	_n=${#_o[@]}
	for ((_i = 0; _i < _n; _i++)); do [[ ${_o[_i]} == "${FF_VAL[$1]}" ]] && _c=$_i; done
	FF_VAL[$1]=${_o[(_c + $2 + _n) % _n]}
}

form_run() { # button [check] [live]
	local _s=0 _i _n=${#FF_VAR[@]} _lw=0 _vw _b _l _row _top=0 _h _k _rc=1 _ch=1 _tx _y EV_TICK=0
	local -a _vis
	((ACT_ON)) || return 1
	ACT_VIEWED=0
	for _l in "${FF_LAB[@]}"; do ((${#_l} > _lw)) && _lw=${#_l}; done
	((_lw > COLS / 3)) && _lw=$((COLS / 3))
	AE_VAL=${FF_VAL[0]} AE_POS=${#FF_VAL[0]}
	act_raw
	act_chrome
	while :; do
		((_ch)) && _ch=0 && form_sync "${3:-}"
		# _s is a field index, _n the button; rows hold only the visible fields.
		_vis=()
		for ((_i = 0; _i < _n; _i++)); do ((FF_OFF[_i])) || _vis+=("$_i"); done
		_vis+=("$_n")
		for ((_row = 0; _row < ${#_vis[@]}; _row++)); do ((_vis[_row] == _s)) && break; done
		_h=$((ACT_BOT - ACT_TOP))
		((_row < _top)) && _top=$_row
		((_row >= _top + _h)) && _top=$((_row - _h + 1))
		if ((BASH_VERSINFO[0] < 4)) || ! read -t 0; then
			_vw=$((COLS - _lw - 8))
			_b=$'\e[?7l\e['"$ACT_TOP;1H"$'\e[K'
			for ((_i = 0; _i < _h; _i++)); do
				_b+=$'\e['"$((ACT_TOP + 1 + _i));1H"
				_y=$((_top + _i))
				if ((_y < ${#_vis[@]})); then
					_y=${_vis[_y]}
					if ((_y == _n)); then
						if ((_s == _n)); then _b+=" $A▌$R $SB$A$B $1 $R"; else _b+="   $DI[ $1 ]$R"; fi
					else
						_l=${FF_LAB[_y]:0:_lw}
						fit_to _l "$_l" "$_lw"
						case ${FF_KIND[_y]} in
						yn)
							_tx=no
							[[ ${FF_VAL[_y]} == y ]] && _tx=yes
							;;
						secret)
							spaces_to _tx "${#FF_VAL[_y]}"
							_tx=${_tx// /•}
							;;
						*) ctl_clean _tx "${FF_VAL[_y]}" ;;
						esac
						if ((_y == _s)); then
							case ${FF_KIND[_y]} in
							text) act_field _tx "$_vw" 0 ;;
							secret) act_field _tx "$_vw" 1 ;;
							*) _tx="$A‹$R $TX$B${_tx:0:_vw-4}$R $A›$R" ;;
							esac
							_b+=" $A▌$R $B$_l$R  $_tx"
						else
							[[ -z $_tx ]] && _tx="$DI—" || _tx=$TX${_tx:0:_vw}
							_b+="   $DI$_l$R  $_tx$R"
						fi
					fi
				else
					_y=$((_y - ${#_vis[@]} - 1))
					if ((_y >= 0 && _y < ${#FORM_NOTES[@]})); then
						strip_to _l "${FORM_NOTES[_y]}"
						_b+="   $DI${_l:0:COLS-5}$R"
					fi
				fi
				_b+=$'\e[K'
			done
			printf '%s\e[?7h' "$_b"
			_l="" _k="↑↓ field · Enter next · Esc cancel"
			if ((_s < _n)); then
				_l=${FF_HINT[_s]}
				case ${FF_KIND[_s]} in yn | pick) _k="←→ change · $_k" ;; esac
			else
				_k="Enter $1 · ↑ back to the fields · Esc cancel"
			fi
			act_fit _k "$_k"
			if [[ -n $FORM_ERR ]]; then
				act_fit _l "$FORM_ERR"
				_l="$YE$_l$R"
			else
				act_fit _l "$_l"
				_l="$DI$_l$R"
			fi
			act_dock "$B${ACT_TITLE:0:COLS-4}$R" "$_l" "$DI$_k$R"
		fi
		read_ev || break
		_y=$_row
		case $EV in
		ESC) break ;;
		UP | SHIFTTAB | MOUSE:64*) _y=$((_row - 1)) FORM_ERR="" ;;
		DOWN | TAB | MOUSE:65*) _y=$((_row + 1)) FORM_ERR="" ;;
		ENTER)
			if ((_s < _n)); then
				_y=$((_row + 1))
			else
				FORM_ERR="" FORM_BAD=""
				if [[ -z ${2:-} ]] || "$2"; then
					_rc=0
					break
				fi
				for ((_i = 0; _i < _n; _i++)); do
					[[ ${FF_VAR[_i]} == "$FORM_BAD" ]] || continue
					for ((_y = 0; _y < ${#_vis[@]}; _y++)); do ((_vis[_y] == _i)) && break; done
				done
				((_y >= ${#_vis[@]})) && _y=$_row
			fi
			;;
		MOUSE:0\;*M)
			_l=${EV%M}
			_i=$((${_l##*;} - ACT_TOP - 1 + _top))
			if ((_i >= 0 && _i < ${#_vis[@]})); then
				if ((_i != _row)); then
					_y=$_i
				elif ((_s < _n)); then
					case ${FF_KIND[_s]} in yn | pick) form_step "$_s" 1 && _ch=1 ;; esac
				fi
			fi
			;;
		RESIZE) act_resized ;;
		*)
			if ((_s < _n)); then
				FORM_ERR=""
				case ${FF_KIND[_s]} in
				yn | pick)
					case $EV in
					LEFT | KEY:h) form_step "$_s" -1 && _ch=1 ;;
					RIGHT | KEY:l | 'KEY: ') form_step "$_s" 1 && _ch=1 ;;
					KEY:[yYnN])
						if [[ ${FF_KIND[_s]} == yn ]]; then
							FF_VAL[_s]=n
							[[ $EV == KEY:[yY] ]] && FF_VAL[_s]=y
							_ch=1
						fi
						;;
					esac
					;;
				*)
					if act_key && [[ $AE_VAL != "${FF_VAL[_s]}" ]]; then
						FF_VAL[_s]=$AE_VAL
						_ch=1
					fi
					;;
				esac
			fi
			;;
		esac
		((_y < 0)) && _y=0
		((_y >= ${#_vis[@]})) && _y=$((${#_vis[@]} - 1))
		if ((_y != _row)); then
			_s=${_vis[_y]}
			if ((_s < _n)); then AE_VAL=${FF_VAL[_s]} AE_POS=${#FF_VAL[_s]}; fi
		fi
	done
	AE_VAL=""
	printf '\e[%s;1H\e[J\n' "$ACT_TOP"
	act_cooked
	act_status "working…"
	if ((_rc)); then
		printf '  cancelled.\n'
	else
		# The answers stay on the page for the confirmation that follows.
		for ((_i = 0; _i < _n; _i++)); do
			((FF_OFF[_i])) && continue
			fit_to _l "${FF_LAB[_i]}" "$_lw"
			case ${FF_KIND[_i]} in
			secret) _tx="${FF_VAL[_i]:+(hidden)}" ;;
			yn) if [[ ${FF_VAL[_i]} == y ]]; then _tx=yes; else _tx=no; fi ;;
			*) ctl_clean _tx "${FF_VAL[_i]}" ;;
			esac
			[[ -n $_tx ]] && printf '  %s%s%s  %s\n' "$DI" "$_l" "$R" "$_tx"
		done
		printf '\n'
	fi
	FF_VAL=() # it may hold a secret
	return "$_rc"
}

# --- Choosing a file ------------------------------------------------------------
PF_E=() # the folder's entries: folders, files matching the glob, other files
PF_K=() # d | m | f for each
PF_ND=0
pf_scan() { # dir glob hidden(0/1) filter
	local _f _b _ng=0 _nc=0
	local -a _d _m _o
	_d=() _m=() _o=()
	[[ $- == *f* ]] && _ng=1
	set +f
	shopt -q nocasematch && _nc=1
	shopt -s nocasematch
	for _f in "$1"/* "$1"/.[!.]* "$1"/..?*; do
		[[ -e $_f || -L $_f ]] || continue
		_b=${_f##*/}
		(($3)) || [[ $_b != .* ]] || continue
		[[ -z $4 || $_b == *"$4"* ]] || continue
		if [[ -d $_f ]]; then
			_d+=("$_b")
		elif [[ -n $2 && $_b == $2 ]]; then
			_m+=("$_b")
		else
			_o+=("$_b")
		fi
	done
	((_nc)) || shopt -u nocasematch
	((_ng)) && set -f
	PF_E=() PF_K=() PF_ND=${#_d[@]}
	for _b in ${_d[@]+"${_d[@]}"}; do PF_E+=("$_b") PF_K+=(d); done
	for _b in ${_m[@]+"${_m[@]}"}; do PF_E+=("$_b") PF_K+=(m); done
	for _b in ${_o[@]+"${_o[@]}"}; do PF_E+=("$_b") PF_K+=(f); done
}

pf_typed() { # var text base-dir : a typed path made absolute
	# Terminals quote dropped paths; Windows users paste C:\.
	local _t=$2
	_t=${_t#[\"\']}
	_t=${_t%[\"\']}
	[[ $_t == "~" ]] && _t=$HOME
	[[ $_t == "~/"* ]] && _t="$HOME/${_t#\~/}"
	if on_windows && [[ $_t == *\\* || $_t == [A-Za-z]:* ]] && command -v cygpath >/dev/null 2>&1; then
		_t=$(cygpath -u "$_t")
	fi
	[[ $_t == /* ]] || _t="$3/$_t"
	printf -v "$1" '%s' "$_t"
}

pf_real() { # var dir : the real path (.. and links resolved) without a fork; 1 when it cannot be opened
	local _x=$PWD _r
	CDPATH='' cd -P -- "$2" 2>/dev/null || return 1
	_r=$PWD
	CDPATH='' cd -- "$_x" 2>/dev/null
	printf -v "$1" '%s' "$_r"
}

# pick_file var [start-dir] [glob] : choose a file on the open action screen,
# starting where the toolbox was opened ($PWD). Files matching glob (e.g.
# *.conf) are listed before the rest. Sets var to the file's absolute path;
# returns 1 when cancelled.
pick_file() {
	local _pv=$1 _pd=${2:-$PWD} _pg=${3:-} _ph=0 _pq="" _ps=0 _pt=0 _pn _pr _pi _pl _pb _pw _pm="" _px
	local _pre=1 EV_TICK=0
	[[ -d $_pd ]] || _pd=$HOME
	if ((! ACT_ON)); then
		ask _pl "  file (a path, empty cancels) "
		[[ -n $_pl ]] || return 1
		pf_typed _pl "$_pl" "$_pd"
		[[ -f $_pl && -r $_pl ]] || return 1
		printf -v "$_pv" '%s' "$_pl"
		return 0
	fi
	act_raw
	act_chrome
	while :; do
		if ((_pre)); then
			_pre=0
			_pd=${_pd%/}
			pf_scan "$_pd" "$_pg" "$_ph" "$_pq"
			PF_E=(".." ${PF_E[@]+"${PF_E[@]}"})
			PF_K=(u ${PF_K[@]+"${PF_K[@]}"})
			_ps=0 _pt=0
			((${#PF_E[@]} > 1)) && _ps=1
		fi
		_pn=${#PF_E[@]}
		_pr=$((ACT_BOT - ACT_TOP + 1))
		((_ps >= _pn)) && _ps=$((_pn - 1))
		((_ps < 0)) && _ps=0
		((_ps < _pt)) && _pt=$_ps
		((_ps >= _pt + _pr)) && _pt=$((_ps - _pr + 1))
		_pw=$((COLS - 6))
		_pb=$'\e[?7l'
		for ((_pi = 0; _pi < _pr; _pi++)); do
			_pb+=$'\e['"$((ACT_TOP + _pi));1H"
			if ((_pt + _pi < _pn)); then
				ctl_clean _pl "${PF_E[_pt + _pi]}"
				case ${PF_K[_pt + _pi]} in
				u | d) _pl="$B${_pl:0:_pw}/$R" ;;
				m) _pl="$GR${_pl:0:_pw}$R" ;;
				*) _pl="$TX${_pl:0:_pw}$R" ;;
				esac
				if ((_pt + _pi == _ps)); then _pb+=" $A▌$R $_pl"; else _pb+="   $_pl"; fi
			fi
			_pb+=$'\e[K'
		done
		printf '%s\e[?7h' "$_pb"
		_pl="${_pd:-/}  ·  $((_pn - 1)) entries"
		[[ -n $_pq ]] && _pl+=" matching \"$_pq\""
		ctl_clean _pl "$_pl"
		act_fit _pl "$_pl"
		act_fit _px "↑↓ move · Enter open / pick · ← up · / filter · . hidden · p type a path · Esc cancel"
		act_dock "${B}Choose a file$R${_pm:+  $YE$_pm$R}" "$DI$_pl$R" "$DI$_px$R"
		_pm="" _px=""
		read_ev || {
			_ps=-1
			break
		}
		case $EV in
		UP | KEY:k) _ps=$((_ps - 1)) ;;
		DOWN | KEY:j) _ps=$((_ps + 1)) ;;
		MOUSE:64*) _ps=$((_ps - 3)) ;;
		MOUSE:65*) _ps=$((_ps + 3)) ;;
		MOUSE:0\;*M)
			_pl=${EV%M}
			_pl=${_pl##*;}
			_pi=$((_pt + _pl - ACT_TOP))
			if ((_pl >= ACT_TOP && _pl <= ACT_BOT && _pi < _pn)); then
				((_pi == _ps)) && _px="$_pd/${PF_E[_ps]}"
				_ps=$_pi
			fi
			;;
		PGUP) _ps=$((_ps - _pr)) ;;
		PGDN) _ps=$((_ps + _pr)) ;;
		HOME | KEY:g) _ps=0 ;;
		END | KEY:G) _ps=$((_pn - 1)) ;;
		ENTER | RIGHT | KEY:l) _px="$_pd/${PF_E[_ps]}" ;;
		LEFT | BACKSPACE | KEY:h) _px="$_pd/.." ;;
		KEY:.) _ph=$((1 - _ph)) _pre=1 ;;
		KEY:/)
			act_edit 0 "Filter (empty: show everything)" ""
			_pq=$AE_VAL _pre=1
			;;
		KEY:p)
			act_edit 0 "Path of a file or folder (~ and C:\\ work)" ""
			[[ -n $AE_VAL ]] && pf_typed _px "$AE_VAL" "$_pd"
			;;
		RESIZE) act_resized ;;
		ESC | KEY:q)
			if [[ -n $_pq ]]; then
				_pq="" _pre=1
			else
				_ps=-1
				break
			fi
			;;
		esac
		[[ -n $_px ]] || continue
		if [[ -d $_px ]]; then
			if pf_real _pl "$_px"; then
				_pd=$_pl _pq="" _pre=1
			else
				_pm="cannot open this folder"
			fi
		elif [[ -f $_px && -r $_px ]]; then
			break
		else
			_pm="not a readable file"
		fi
	done
	printf '\e[%s;1H\e[J\e[%s;1H\n' "$ACT_TOP" "$ACT_TOP"
	act_cooked
	act_status "working…"
	((_ps < 0)) && return 1
	ctl_clean _pl "$_px"
	printf '  file: %s%s%s\n' "$A" "$_pl" "$R"
	printf -v "$_pv" '%s' "$_px"
	return 0
}

# PAGE_END=1 opens the viewer at the end of the text (the newest log lines).
PAGE_END=0
page() { # cmd... : long output in the viewer; what fits the screen is just printed
	local _f _n _i _w=0 _l
	if ((! ACT_ON)) || ! bg_dir; then
		"$@" 2>&1
		return
	fi
	ACT_SEQ=$((ACT_SEQ + 1))
	_f="$BG_DIR/page.$ACT_SEQ"
	act_status "reading…"
	("$@") 2>&1 | act_prep "$_f.m" >"$_f"
	_n=$ACT_BOT # unknown when Ctrl-C ended it: the viewer sorts it out
	[[ -r $_f.m ]] && read -r _n _ <"$_f.m"
	if ((_n < ACT_BOT)); then act_load "$_f"; else _w=1; fi
	for ((_i = 0; _i < _n && _i < ACT_BOT && ! _w; _i++)); do
		strip_to _l "${VW[_i]}"
		((${#_l} > COLS - 1)) && _w=1 && break
	done
	if ((! _w && _n < ACT_BOT - ACT_TOP - 3)); then
		for ((_i = 0; _i < _n; _i++)); do printf '%s%s\n' "${VW[_i]#x}" "$R"; done
		ACT_VIEWED=0
		return 0
	fi
	_l=""
	((PAGE_END)) && _l=end
	act_show "$_f" "$ACT_TITLE" "$_l"
	return 0
}

act_list() { # stdin : a list to read before a question; one too long for the screen opens the viewer first
	local _f _n=0 _i _r _l
	if ((! ACT_ON)) || [[ -z $BG_DIR ]]; then
		cat
		return
	fi
	_f="$BG_DIR/list.$ACT_SEQ"
	act_prep "$_f.m" >"$_f"
	read -r _n _ <"$_f.m"
	_r=$((ACT_BOT - ACT_TOP - 8))
	((_r < 3)) && _r=3
	if ((_n > _r)); then
		act_show "$_f" "$ACT_TITLE — the full list, q goes on to the question" </dev/tty
	else
		_r=$_n
	fi
	for ((_i = 0; _i < _r; _i++)); do
		IFS= read -r _l
		printf '%s%s\n' "${_l#x}" "$R"
	done <"$_f"
	((_n > _r)) && printf '    %s… and %s more lines%s\n' "$DI" "$((_n - _r))" "$R"
	return 0
}

# A hosted tool that ended without asking for the list (a plain tool, a crash)
# leaves its output on the screen: keep it, put the dock under it and wait.
act_after() { # name exit-code ; the caller calls init_term next
	ACT_TITLE=$1 ACT_LOG=""
	refresh_size
	printf '\e[r\e[%s;1H\n\n\n\n' "$ROWS"
	ACT_ON=1
	act_chrome
	if (($2 == 0)); then ACT_RES="$DI$1 returned$R"; else ACT_RES="$RE✖ $1 exited with code $2$R"; fi
	act_wait
	printf '\e[r'
	ACT_ON=0
}

# Open another tool over this UI and come back (DESIGN.md §6): the one
# hand-off, used by the toolbox and by tools that open each other. The shell
# never shows through. HOST_TOOL_RC tells the caller what was chosen:
# HOST_RC_QUIT = quit everything (the screen is left as it is), HOST_RC_BACK =
# straight back, anything else = its output was shown until Enter.
host_tool() {      # name cmd...
	draw_handoff "$1" # first: term_suspend's stty is a fork (up to a second)
	term_suspend
	TOOLBOX_HOST=1 "${@:2}"
	HOST_TOOL_RC=$?
	((HOST_TOOL_RC == HOST_RC_QUIT)) && return 0
	((HOST_TOOL_RC == HOST_RC_BACK)) || act_after "$1" "$HOST_TOOL_RC"
	# The tool may have changed the shared theme (s): pick it up, or this
	# side keeps the old colors and its next save writes them back.
	load_settings
	detect_colors
	make_blanks
	# The fork first, while the old frame is still up; then clear and draw.
	refresh_size
	init_term
	printf '\e[2J\e[H'
}

sheet_open_tool() { # name [text] : a sheet tool opens a neighbour, on the row that matches text; 1 = it did not open
	action_busy && return 1
	if [[ ! -r $TUI_ROOT/cli.sh || ! -r $TUI_ROOT/tools/$1/tool.conf ]]; then
		toast "the $1 tool is not installed beside this one" "$YE"
		return 1
	fi
	if [[ -n ${2:-} ]]; then
		sheet_host "$1" env TOOLBOX_SEARCH="$2" bash "$TUI_ROOT/cli.sh" "$1"
	else sheet_host "$1" bash "$TUI_ROOT/cli.sh" "$1"; fi
}

sheet_host() { # name cmd… : host_tool from a sheet tool, then back to it or quit all
	bg_stop
	JOB=""
	host_tool "$@"
	if ((HOST_TOOL_RC == HOST_RC_QUIT)); then
		QUIT_NOW=1
		host_exit quit
		return 0
	fi
	toast "back from $1" "$MU"
	on_return
	return 0
}

sheet_jump() { # what O does here : open the tool the selected row belongs to
	JT="" JQ="" # jump_to sets JT, the tool, and may set JQ, what to search for there
	sel_gi && jump_to "$GI"
	if [[ -n $JT ]]; then sheet_open_tool "$JT" "$JQ"; else not_here O "$1"; fi
	return 0
}

# --- Actions without the TUI (docs/dev/dispatcher.md "Scriptable actions") ------
# `toolbox <tool> VERB NAME [--yes] [--confirm NAME] [--dry-run]`. The verbs are
# the `verbs=` line of the tool's tool.conf ("start UNIT|stop UNIT"). A tool
# defines cli_verb VERB ARGS…, which scans, selects the row and calls the same
# function as the key; a wrong name or usage is cli_bad "why". Prompts are
# answered by the flags, asked on a terminal, and refused without one.
CLI_ON=0  # an action was started from the command line
CLI_TTY=0 # … and somebody is there to answer
CLI_YES=0
CLI_OKD=0 # cli_ok got the yes for the whole action (follow-ups are still asked)
CLI_NAMES=() # --confirm values
CLI_REF=0    # a question could not be answered, or cli_bad
CLI_RAN=0    # a change ran (or a mode stopped it)
CLI_RC=0     # the first exit code that was not 0
CLI_TOOL=""

cli_bad() { # why : wrong usage or name; the action ends with exit 2
	printf '%s: %s\n' "$CLI_TOOL" "$1" >&2
	CLI_REF=1
	return 1
}

cli_done() { # rc : count a step that did not go through run_shown or quick
	((CLI_ON)) || return 0
	CLI_RAN=1
	((CLI_RC == 0)) && CLI_RC=$1
	return 0
}

cli_refuse() { # flag : a question nobody can answer
	printf '\n  %srefused: this needs %s (there is no terminal to ask on)%s\n' "$YE" "$1" "$R" >&2
	CLI_REF=1
}

cli_same() { # text : already as asked; an action may be repeated safely
	toast "$1"
	cli_done 0
}

cli_ok() { # prompt : ask once, before the first change, for an action that asks in the middle
	confirm_yes "  $1 [y/N] " || return 1
	CLI_OKD=1
	CLI_NAMES+=("$PROD_HOST")
}

cli_sel() { # item index : select its row on the current sheet; 1 when it has none
	local _i
	for ((_i = 0; _i < COUNT; _i++)); do
		[[ ${F_IDX[_i]} == "$1" && ${F_DC[_i]:-} != h ]] || continue
		SEL=$_i
		return 0
	done
	return 1
}

cli_yes() { # prompt -> 0 yes; for every yes / no question of an action
	local _a=""
	if ((CLI_YES || CLI_OKD)) || [[ $GATE == dry ]]; then
		printf '%syes\n' "$1"
	elif ((CLI_TTY)); then
		printf '%s' "$1"
		IFS= read -r _a || printf '\n'
		[[ $_a == [yY]* ]] || return 1
	else
		printf '%s' "$1"
		cli_refuse --yes
		return 1
	fi
	prod_typed
}

# A follow-up that does more than was asked for ("also delete its volumes?").
# From the command line --yes does not cover it: the answer is no.
confirm_extra() { # prompt -> 0 yes
	if ((CLI_ON)) && { ((CLI_YES || ! CLI_TTY)) || [[ $GATE == dry ]]; }; then
		printf '%sno\n' "$1"
		return 1
	fi
	local CLI_OKD=0
	confirm_yes "$1"
}

ask_opt() { # var prompt default : a choice; from the command line its default, unless somebody can answer
	if ((CLI_ON)) && { ((CLI_YES || ! CLI_TTY)) || [[ $GATE == dry ]]; }; then
		printf '%s%s\n' "$2" "$3"
		printf -v "$1" '%s' "$3"
	else ask "$1" "$2" "$3"; fi
}

ask_name() { # var prompt name... : a typed name as confirmation; the caller compares
	local _v=$1 _p=$2 _n _c
	shift 2
	if ((! CLI_ON)); then
		ask "$_v" "$_p"
		return
	fi
	for _n in "$@"; do
		for _c in ${CLI_NAMES[@]+"${CLI_NAMES[@]}"}; do
			[[ $_c == "$_n" ]] || continue
			printf '%s%s\n' "$_p" "$_n"
			printf -v "$_v" '%s' "$_n"
			return 0
		done
	done
	if [[ $GATE == dry ]]; then
		printf '%s%s\n' "$_p" "$1"
		printf -v "$_v" '%s' "$1"
	elif ((CLI_TTY)); then
		ask "$_v" "$_p"
	else
		printf '%s' "$_p"
		cli_refuse "--confirm $1"
		printf -v "$_v" '%s' ""
	fi
}

cli_verbs() { # -> CLI_V (verbs), CLI_U (their usage) from the tool's tool.conf
	local l IFS='|'
	CLI_V=() CLI_U=()
	[[ -r $SCRIPT_DIR/tool.conf ]] || return 0
	while read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		[[ $l == verbs=* ]] || continue
		read -r -a CLI_U <<<"${l#verbs=}"
	done <"$SCRIPT_DIR/tool.conf"
	for l in ${CLI_U[@]+"${CLI_U[@]}"}; do CLI_V+=("${l%% *}"); done
}

cli_help() { # the actions, for a tool's --help
	local l
	cli_verbs
	((${#CLI_U[@]})) || return 0
	printf '\n Actions without the screen: [--yes] [--confirm NAME] [--dry-run]\n'
	for l in "${CLI_U[@]}"; do printf '   %s\n' "$l"; done
}

act_cli() { # tool args... -> exit code: the action's own, or 2 = refused / wrong usage
	local a verb="" i use=""
	local -a rest=()
	CLI_TOOL=$1
	shift
	while (($#)); do
		a=$1
		shift
		case $a in
		--yes | -y) CLI_YES=1 ;;
		--dry-run) export TOOLBOX_DRY=1 ;;
		--read-only) export TOOLBOX_READONLY=1 ;;
		--confirm)
			if [[ -z ${1:-} ]]; then
				cli_bad "--confirm needs a name"
				return 2
			fi
			CLI_NAMES+=("$1")
			shift
			;;
		--)
			rest+=("$@")
			break
			;;
		-*)
			cli_bad "unknown option $a (see --help)"
			return 2
			;;
		*) if [[ -z $verb ]]; then verb=$a; else rest+=("$a"); fi ;;
		esac
	done
	cli_verbs
	for ((i = 0; i < ${#CLI_V[@]}; i++)); do
		[[ ${CLI_V[i]} == "$verb" ]] && use=${CLI_U[i]}
	done
	if [[ -z $use ]]; then
		cli_bad "unknown action \"$verb\" (one of: ${CLI_V[*]})"
		return 2
	fi
	# As many arguments as the usage names; one in [brackets] may be left out.
	local -a want
	local min=0
	read -r -a want <<<"$use"
	for a in "${want[@]:1}"; do [[ $a == \[* ]] || min=$((min + 1)); done
	if ((${#rest[@]} < min || ${#rest[@]} > ${#want[@]} - 1)); then
		cli_bad "usage: $CLI_TOOL $use [--yes] [--confirm NAME] [--dry-run]"
		return 2
	fi
	for a in ${rest[@]+"${rest[@]}"}; do
		[[ -n $a && $a != *[[:cntrl:]]* ]] && continue
		cli_bad "an empty name, or one with control characters"
		return 2
	done
	load_settings
	[[ -t 1 ]] && detect_colors
	detect_os
	pick_sudo
	CLI_ON=1
	[[ -t 0 && -t 1 ]] && CLI_TTY=1
	trap bg_cleanup EXIT
	cli_verb "$verb" ${rest[@]+"${rest[@]}"}
	i=$CLI_RC
	if ((CLI_REF || ! CLI_RAN)) || { ((GATE_HIT)) && [[ $GATE == ro ]]; }; then i=2; fi
	if ((! GATE_HIT)) && [[ -n $TOAST ]]; then
		if ((i)); then printf '  %s%s%s\n' "$TOASTC" "$TOAST" "$R" >&2; else printf '  %s%s%s\n' "$TOASTC" "$TOAST" "$R"; fi
	elif ((i == 2 && ! CLI_REF && ! CLI_RAN)); then
		printf '  %snothing was done%s\n' "$YE" "$R" >&2
	fi
	return "$i"
}

# Running this file directly is always a mistake: it defines names, it does
# not start a UI.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	printf 'lib/tui.sh is a library — source it from an entry script, do not run it.\n' >&2
	exit 1
fi
