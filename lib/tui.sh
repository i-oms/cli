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
#     SETTINGS_FILE settings.conf next to the entry script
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
# Read once, then dropped: an agent this tool starts must not inherit it, or a
# `toolbox agents` run inside that agent would think it is hosted.
unset TOOLBOX_HOST
EXIT_RC=0

# One project version (see resolve_version below); "dev" until resolved.
TOOLBOX_VERSION=dev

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

fit_to() { # var text width : truncate with an ellipsis, then pad to width
	# The pad is set by branch, never w - ${#s} after truncating: under a C
	# locale ${#s} counts bytes, … is 3, and ${BLANKS:0:-2} is 598 spaces.
	local s="$2" w=$3 pad
	((w < 1)) && {
		printf -v "$1" '%s' ''
		return
	}
	if ((${#s} > w)); then
		s="${s:0:$((w - 1))}…"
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
load_settings() { # SETTINGS_FILE -> ACCENT, COLOR_MODE, DENSITY
	local f=$SETTINGS_FILE k v
	[[ -r $f ]] || return 0
	while IFS='=' read -r k v || [[ -n ${k:-} ]]; do
		k=${k%$'\r'}
		v=${v%$'\r'}
		case $k in
		accent) [[ $v =~ ^(orange|blue|violet|cyan|green)$ ]] && ACCENT=$v ;;
		colors) [[ $v =~ ^(auto|truecolor|256|16)$ ]] && COLOR_MODE=$v ;;
		layout) [[ $v =~ ^(auto|comfortable|compact)$ ]] && DENSITY=$v ;;
		esac
	done <"$f"
}

save_settings() {
	printf 'accent=%s\ncolors=%s\nlayout=%s\n' \
		"$ACCENT" "$COLOR_MODE" "$DENSITY" >"$SETTINGS_FILE" 2>/dev/null || true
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

toast() {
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
	local buf=""

	rule_to rg $((w - 3 - ${#title}))
	buf+=$'\e['"${top};${lft}H${SB}${A}╭─${R}${SB}${B}${TX}${title}${R}${SB}${A}${rg}╮${R}"
	for ((i = 0; i < ${#body[@]}; i++)); do
		line="${body[$i]}"
		strip_to plain "$line"
		((${#plain} > w - 4)) && {
			clip_to line "$line" $((w - 4))
			strip_to plain "$line"
		}
		local padn=$((w - 4 - ${#plain}))
		((padn < 0)) && padn=0
		spaces_to pad "$padn"
		buf+=$'\e['"$((top + 1 + i));${lft}H${SB}${A}│${R}${SB} ${line}${pad}${A} │${R}"
	done
	rule_to rg $((w - 2))
	buf+=$'\e['"$((top + h - 1));${lft}H${SB}${A}╰${rg}╯${R}"
	printf '%s' "$buf"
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
	for ((i = 0; i < ${#L[@]}; i++)); do
		buf+=$'\e['"$((i + 1));1H${L[$i]}"$'\e[K'
	done
	printf '%s' "$buf"
	if ((HELP)); then draw_help; elif ((SETTINGS)); then draw_settings; fi
}

UI_ACTIVE=0 # raw mode + mouse on
ALT_ON=0    # this process switched to the alternate screen and must leave it
TTY_STATE=""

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
}

restore_term() {
	if ((UI_ACTIVE)); then
		printf '\e[?1006l\e[?1000l'
		if [[ -n $TTY_STATE ]]; then stty "$TTY_STATE" 2>/dev/null; else stty sane 2>/dev/null; fi
		trap - WINCH
		UI_ACTIVE=0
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
	printf '\e[2J\e[H  %s%s  %s› %s%s\n%s%s%s\n\n  %s%s opening %s…%s\n\n\e[?25h' \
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
read_ev() {           # -> EV: UP DOWN LEFT RIGHT SLEFT SRIGHT HOME END PGUP PGDN TAB SHIFTTAB ENTER
	local c c2 ch seq rc #    BACKSPACE ESC ALT CTRLC RESIZE EOF TICK KEY:x MOUSE:...
	if [[ $EV_TICK != 0 ]]; then
		# Timed read while busy. A timeout is >128 on bash 4+ but 1 on bash 3.2
		# (the same status as EOF), so in tick mode any failure is a TICK; the
		# idle read below is what reports a real EOF.
		IFS= read -rsn1 -t "$EV_TICK" c
		rc=$?
		if ((rc != 0)); then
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
			IFS= read -rsn1 -t "$IDLE_TMO" c
			rc=$?
			((rc == 0)) && break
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
	# and `read -n1` swallows an LF as its delimiter, returning an empty string
	# with status 0 -- so '' is Enter too, not an empty KEY:.
	$'\r' | $'\n' | '')
		EV=ENTER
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
	return 0
}

# ============================================================================
#  Shared overlays and prompts (DESIGN.md §5, §6) — one copy for every tool
# ============================================================================
draw_settings() { # the settings overlay: Accent / Colors / Layout rows
	local -a labels=(Accent Colors Layout) vals=("$ACCENT" "$COLOR_MODE" "$DENSITY")
	local -a body=()
	local i mk lbl pad
	for i in 0 1 2; do
		mk=" "
		lbl="${DI}"
		if ((i == SET_ROW)); then
			mk="${A}▌${R}"
			lbl="${B}${TX}"
		fi
		spaces_to pad $((9 - ${#labels[$i]}))
		body+=("${mk}${lbl}${labels[$i]}${R}${pad} ${DI}◀${R} ${A}${vals[$i]}${R} ${DI}▶${R}")
	done
	body+=("${DI}←→ change   ·   Esc close${R}")

	BOX=("${body[@]}")
	BOX_TITLE=" SETTINGS "
	BOX_PAD=4
	BOX_MINW=30
	draw_box
}

help_det_lines() { # sheet tools: the detail-scroll keys, under the moving keys in BOX
	((SHEET_TOOL)) || return 0
	local k n=${#BOX[@]} at
	local l1="${B}]${R} ${DI}/${R} ${B}[${R}          details: scroll with ${B}↑ ↓${R} ${DI}/${R} back to the list"
	local l2="${B}Shift-↑ ↓${R}      scroll the details ${DI}(or the wheel over them)${R}"
	at=$n
	for ((k = 0; k < n; k++)); do
		[[ ${BOX[k]} == *PgUp* ]] && at=$((k + 1)) && break
	done
	if ((at == n)); then
		for ((k = 0; k < n; k++)); do
			[[ ${BOX[k]} == *"move selection"* ]] && at=$((k + 1)) && break
		done
	fi
	BOX=(${BOX[@]+"${BOX[@]:0:at}"} "$l1" "$l2" ${BOX[@]+"${BOX[@]:at}"})
}

help_box() { # BOX = the tool's help lines -> the HELP overlay, fitted to ROWS
	((${#BOX[@]} == 0)) && BOX=("")
	help_det_lines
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

confirm_yes() { # prompt -> 0 when the user answered yes (plain, outside the TUI)
	local a
	printf '%s' "$1"
	read -r a || {
		printf '\n'
		return 1
	}
	printf '\n'
	[[ $a == [yY]* ]]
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
	if [[ -n $SUDO ]]; then sudo "$@"; else "$@"; fi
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
	local f=$1 before="" after="" t
	# A symlinked site is edited at its target (sudo -e refuses symlinks).
	if [[ -L $f ]]; then
		t=$(readlink "$f" 2>/dev/null)
		[[ $t == /* ]] || t="${f%/*}/$t"
		f=$t
	fi
	pick_editor
	[[ -r $f ]] && before=$(cksum <"$f" 2>/dev/null)
	if writable "$f"; then
		printf '  %s$ %s %s%s
' "$DI" "$ED" "$f" "$R"
		# The editor may carry flags ("code --wait"), so it is split on spaces.
		# shellcheck disable=SC2086
		$ED "$f"
	elif [[ -n $SUDO ]]; then
		printf '  %s$ sudo -e %s%s
' "$DI" "$f" "$R"
		SUDO_EDITOR=$ED sudo -e "$f"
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
#                       a grouped list adds add_head rows (reset NHEAD to 0)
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

spark_to() { # var width "v1 v2 …" [max] : a history line (DESIGN.md §5 "Sparkline")
	local _w=$2 _m=${4:-0} _top _i _n _v _l _c _s="" _pad=""
	local -a _vs=() _g=("▁" "▂" "▃" "▄" "▅" "▆" "▇" "█")
	read -r -a _vs <<<"$3"
	_n=${#_vs[@]}
	_i=$((_n > _w ? _n - _w : 0))
	_top=$_m
	if ((_top <= 0)); then
		for ((_l = _i; _l < _n; _l++)); do ((_vs[_l] > _top)) && _top=${_vs[_l]}; done
	fi
	for ((_l = _n - _i; _l < _w; _l++)); do _pad+="·"; done
	for (( ; _i < _n; _i++)); do
		_v=${_vs[_i]}
		((_v < 0)) && _v=0
		if ((_top <= 0)); then _l=0; else _l=$((_v * 7 / _top)); fi
		((_l > 7)) && _l=7
		_s+=${_g[_l]}
	done
	_c=$GR
	if ((_m > 0 && _n > 0)); then
		_v=$((${_vs[_n - 1]} * 100 / _m))
		if ((_v >= 90)); then _c=$RE; elif ((_v >= 75)); then _c=$YE; fi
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

det_spark_row() { # label histvar value max : a detail row "label   ▂▃▅▇ value"
	# histvar names a variable holding the history ("v1 v2 …", oldest first).
	local lbl w sp hv=$2
	printf -v lbl '%-9s' "$1"
	w=$((DET_W - 10 - ${#3}))
	((w > 24)) && w=24
	if ((w < 4)); then
		det_field "$1" "$3"
		return
	fi
	spark_to sp "$w" "${!hv:-}" "$4"
	DL+=("${DI}${lbl}${R}${sp} ${MU}${3}${R}")
}

det_long() { # label text [rows] : a long value over up to N rows (default 3)
	local lbl=$1 t=$2 max=${3:-3} w=$((DET_W - 9)) n=0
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

add_row() { # index name status code aux hay : one list row, if the search matches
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
dl_wrap() { # color text : word-wrap text into DL at DET_W
	local line="" word dwt dws=$'\t\n\r' noglob=0
	ctl_clean dwt "${2//[$dws]/ }"
	# The split below must not glob: a '*' or '[...]' in outside text (a
	# query, a path) would expand against the caller's directory.
	case $- in *f*) ;; *)
		set -f
		noglob=1
		;;
	esac
	for word in $dwt; do
		if ((${#line} == 0)); then
			line=$word
		elif ((${#line} + 1 + ${#word} <= DET_W)); then
			line+=" $word"
		else
			DL+=("$1${line}${R}")
			line=$word
		fi
	done
	((noglob)) && set +f
	[[ -n $line ]] && DL+=("$1${line}${R}")
}

DET_LIST_MAX=40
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

det_strip() { # label codes [text] : a history strip, one cell per run, oldest first
	# codes is a string of state codes (code_color: g ok, y warn, r failed,
	# d skipped/unknown); the newest that fit are drawn as colored "▌" cells,
	# missing history on the left as dim "·" (like the Sparkline).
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
	for ((i = n; i < w; i++)); do pad+="·"; done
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
	for ((k = 0; k <= bot - top; k++)); do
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

LR=""
sheet_row() { # filtered index -> LR, exactly the left pane width
	local i=$1 nm st sz=""
	if [[ ${F_DC[$i]} == h ]]; then
		# A group heading: "  INDEXES 12 ──────" in the accent, never selected.
		local hw=$((NAMEW + 15)) hl ht
		((SHOW_AUX)) && hw=$((hw + 8))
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
	ralign_to st "${F_ST[$i]}" 10
	dot_of "${F_DC[$i]}"
	local sc=$DC
	[[ ${F_DC[$i]} == d ]] && sc=$DI
	((SHOW_AUX)) && ralign_to sz "${F_AUX[$i]}" 7
	local ms=" " mu=" " # the mark sits in the gap after the selection bar
	if ((${F_MK[i]:-0})); then
		ms="${A}✔${R}${SB}"
		mu="${A}✔${R}"
	fi
	if ((i == SEL)); then
		LR="${SB}${A}▌${R}${SB}${ms}${DC}${DG}${R}${SB} ${B}${TX}${nm}${R}${SB} ${sc}${st}${R}"
		((SHOW_AUX)) && LR+="${SB} ${DI}${sz}${R}"
	else
		LR=" ${mu}${DC}${DG}${R} ${TX}${nm}${R} ${sc}${st}${R}"
		((SHOW_AUX)) && LR+=" ${DI}${sz}${R}"
	fi
}

# Sheet tabs (DESIGN.md §5), shared by both layouts: TB / TBP / TAB_HITS.
# With many sheets the last degrade step keeps the label on the active tab
# only and shows the others by number.
sheet_tabs() {
	local style i label x no cnt
	for style in counts abbr numbered bare active; do
		TB="  "
		TBP="  "
		TAB_HITS=()
		x=2
		for ((i = 0; i < SHEETS; i++)); do
			no="0$((i + 1))"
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
				TB+=" ${A}${no}${R}${DI}${label:3}${R}"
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
		# The mouse hint only when it fits next to the legend (49 cells).
		if ((w >= 106 && ${#ST_P} + 49 < w)); then
			ST_C+="${DI}  ·  click a row to select, click again for Enter${R}"
			ST_P+="  ·  click a row to select, click again for Enter"
		fi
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
	spread_to _s "  ${TITLEG}${R}  ${DI}${TOOLBOX_VERSION}${R}" "  ${TUI_TITLE}  ${TOOLBOX_VERSION}" \
		"${DI}${OS_NAME}${R}" "${OS_NAME}" "$cols"
	L+=("$_s")
	rule_to _r "$cols"
	L+=("${RU}${_r}${R}")

	TAB_Y=3
	local vis=$((rows - 6))
	((vis < 1)) && vis=1
	sel_view "$vis"
	if ((SEARCHING)); then
		TAB_HITS=()
		search_bar "$cols"
		L+=("$S_BAR")
	else
		sheet_tabs
		range_tail "$vis"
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
	local k fi msg
	for ((k = 0; k < vis; k++)); do
		fi=$((OFF + k))
		if ((fi < COUNT)); then
			sheet_row "$fi"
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
	spread_to _s "  ${TITLEG}${R}  ${DI}${TOOLBOX_VERSION}${R}" "  ${TUI_TITLE}  ${TOOLBOX_VERSION}" \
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
	sel_view "$vis"
	if ((SEARCHING)); then
		TAB_HITS=()
		search_bar "$cols"
		L+=("$S_BAR")
	else
		sheet_tabs
		range_tail "$vis"
		spread_to _s "$TB" "$TBP" "$RT" "$RTP" "$cols"
		L+=("$_s")
	fi
	joint_rule_to _r "$cols" "$lw" "┬"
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
	local k fi right dv thc=$MU
	((DET_FOCUS)) && thc=$A
	for ((k = 0; k < vis; k++)); do
		fi=$((OFF + k))
		if ((fi < COUNT)); then
			sheet_row "$fi"
		else
			spaces_to LR "$lw"
		fi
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
	if ((y >= LIST_TOP && y <= LIST_BOTTOM)); then
		# A click on a scrollable detail pane gives it the focus; a click on
		# the list takes it back (and selects, as always).
		if ((DET_X0 > 0 && x >= DET_X0 && DET_MAX > 0)); then
			DET_FOCUS=1
			return
		fi
		DET_FOCUS=0
		local idx=$((OFF + y - LIST_TOP))
		if ((idx < COUNT)) && [[ ${F_DC[idx]} != h ]]; then
			if ((idx == SEL)); then activate; else SEL=$idx; fi
		fi
	fi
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
		# then cancels the running job.
		if ((! HELP && ! SETTINGS)); then
			if ((NMARK > 0)); then
				MARKS=" "
				build_list
			else
				job_cancel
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

sheet_loop() { # the main loop: collect jobs, draw, read one event, act
	local draw=1 t0 fast=0
	while :; do
		# While a key is held, a finished job waits: applying it (up to a few
		# tenths of a second) would interrupt the scrolling.
		keys_waiting || { job_collect && draw=1; }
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
		TOAST_ACK=$TOAST # a key press has seen the current toast
		handle_ev || break
	done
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
	action_busy && return 0
	BUSY_MSG=$1
	BUSY_PCT=-1
	BUSY_PFILE=""
	ACT_OK=$2
	shift 2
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
	if [[ $rc == 0 ]]; then
		toast "✔ $ACT_OK" "$GR"
	else
		toast "✖ ${last:-failed (code ${rc:-?})}" "$RE"
	fi
}

# --- Leaving the TUI for plain output (DESIGN.md §6) --------------------------
# Shells, logs, prompts and anything destructive run on the normal screen as a
# child process; the UI comes back after Enter and refreshes (hook on_return).
# Ctrl-C ends the child (logs -f, stats), never the tool.
on_signal() {
	bg_cleanup
	restore_term
	exit 130
}

term_open() { # title
	bg_stop
	JOB=""
	restore_term
	printf '\n\n  %s%s%s\n  %s%s%s\n\n' "$B" "$1" "$R" "$RU" \
		"──────────────────────────────────────────────" "$R"
	trap ':' INT
}

# TERM_NOWAIT=1 (set by the tool just before) skips the Enter step once: for a
# screen the user has already left with a key of its own (the db tool's row
# browser ends on "q"), where a second prompt would only be in the way.
TERM_NOWAIT=0
term_close() { # [toast] [color]
	if ((TERM_NOWAIT)); then
		TERM_NOWAIT=0
	else
		printf '\n  %sPress Enter to return to %s…%s' "$DI" "$TUI_NAME" "$R"
		read -r _ || true
	fi
	trap on_signal INT
	init_term
	toast "${1:-}" "${2:-$MU}"
	on_return
}

run_shown() { # cmd... : print the command, run it, report the exit code -> RC
	if declare -F cmd_label >/dev/null; then cmd_label "$@"; else SHOWN="$*"; fi
	printf '  %s$ %s%s\n\n' "$DI" "$SHOWN" "$R"
	"$@"
	RC=$?
	printf '\n'
	if ((RC == 0)); then
		printf '  %s✔ done%s\n' "$GR" "$R"
	else
		printf '  %s✖ exited with code %s%s\n' "$RE" "$RC" "$R"
	fi
	return "$RC"
}

ask() { # var prompt [default] : one line from the user, default when empty
	local _ans
	if [[ -n ${3:-} ]]; then
		printf '%s%s[%s]%s ' "$2" "$DI" "$3" "$R"
	else
		printf '%s' "$2"
	fi
	IFS= read -r _ans || _ans=""
	[[ -z $_ans ]] && _ans=${3:-}
	printf -v "$1" '%s' "$_ans"
}

# pick_file var [start-dir] [glob] : choose a file in the open terminal (after
# term_open) from numbered folder listings, starting where the toolbox was
# opened ($PWD). A number opens a folder or picks a file, 0 goes up; a typed
# path (quoted, ~, or C:\ on Windows) opens that folder or picks that file;
# n / p page, /text filters (/ alone clears), . shows hidden entries, Enter
# alone cancels. Files matching glob (e.g. *.conf) are listed before the
# rest. Sets var to the file's absolute path; returns 1 when cancelled.
pick_file() {
	local _pv=$1 _pd=${2:-$PWD} _pg=${3:-} _ph=0 _pq="" _pp=0 _pin _pf _pb _pi _pn _per _pt _px
	local _pnoglob=0 _pnc=0
	local -a _pe _pk _pdd _pfm _pfo
	[[ $- == *f* ]] && _pnoglob=1
	[[ -d $_pd ]] || _pd=$HOME
	_per=$((${ROWS:-24} - 9))
	((_per < 8)) && _per=8
	while :; do
		_pd=${_pd%/}
		_pdd=() _pfm=() _pfo=()
		set +f
		shopt -q nocasematch && _pnc=1
		shopt -s nocasematch
		for _pf in "$_pd"/* "$_pd"/.[!.]* "$_pd"/..?*; do
			[[ -e $_pf || -L $_pf ]] || continue
			_pb=${_pf##*/}
			((_ph)) || [[ $_pb != .* ]] || continue
			[[ -z $_pq || $_pb == *"$_pq"* ]] || continue
			if [[ -d $_pf ]]; then
				_pdd+=("$_pb")
			elif [[ -n $_pg && $_pb == $_pg ]]; then
				_pfm+=("$_pb")
			else
				_pfo+=("$_pb")
			fi
		done
		((_pnc)) || shopt -u nocasematch
		((_pnoglob)) && set -f
		_pe=() _pk=()
		for _pb in ${_pdd[@]+"${_pdd[@]}"}; do _pe+=("$_pb") _pk+=(d); done
		for _pb in ${_pfm[@]+"${_pfm[@]}"}; do _pe+=("$_pb") _pk+=(m); done
		for _pb in ${_pfo[@]+"${_pfo[@]}"}; do _pe+=("$_pb") _pk+=(f); done
		_pn=${#_pe[@]}
		_pt=$(((_pn + _per - 1) / _per))
		((_pt < 1)) && _pt=1
		((_pp >= _pt)) && _pp=$((_pt - 1))
		printf '\n  %s%s/%s  %s%s folders · %s files%s%s\n' "$B" "$_pd" "$R" "$DI" \
			"${#_pdd[@]}" "$((${#_pfm[@]} + ${#_pfo[@]}))" "${_pq:+ · matching \"$_pq\"}" "$R"
		printf '  %s%4s%s  ..\n' "$DI" 0 "$R"
		for ((_pi = _pp * _per; _pi < _pn && _pi < (_pp + 1) * _per; _pi++)); do
			case ${_pk[_pi]} in
			d) printf '  %s%4s%s  %s%s/%s\n' "$DI" "$((_pi + 1))" "$R" "$B" "${_pe[_pi]}" "$R" ;;
			m) printf '  %s%4s%s  %s%s%s\n' "$DI" "$((_pi + 1))" "$R" "$GR" "${_pe[_pi]}" "$R" ;;
			*) printf '  %s%4s  %s%s\n' "$DI" "$((_pi + 1))" "${_pe[_pi]}" "$R" ;;
			esac
		done
		((_pn)) || printf '  %s      (nothing here%s)%s\n' "$DI" "${_pq:+ matching \"$_pq\"}" "$R"
		((_pt > 1)) && printf '  %spage %s/%s — n next · p previous%s\n' "$DI" "$((_pp + 1))" "$_pt" "$R"
		printf '  %snumber = open / pick · type a path · /text filter · . hidden · Enter = cancel%s\n' "$DI" "$R"
		ask _pin "  > "
		_pin=${_pin#"${_pin%%[![:space:]]*}"}
		_pin=${_pin%"${_pin##*[![:space:]]}"}
		case $_pin in
		"") return 1 ;;
		n)
			((_pp + 1 < _pt)) && _pp=$((_pp + 1))
			continue
			;;
		p)
			((_pp > 0)) && _pp=$((_pp - 1))
			continue
			;;
		.)
			_ph=$((1 - _ph)) _pp=0
			continue
			;;
		/*)
			# /text filters; /a/b (or anything that exists) is a path.
			if [[ ! -e $_pin && ${_pin#/} != */* ]]; then
				_pq=${_pin#/} _pp=0
				continue
			fi
			;;
		esac
		if [[ $_pin == *[!0-9]* ]]; then
			# A typed path. Terminals quote dropped paths; Windows users paste C:\.
			_pin=${_pin#[\"\']}
			_pin=${_pin%[\"\']}
			[[ $_pin == "~" ]] && _pin=$HOME
			[[ $_pin == "~/"* ]] && _pin="$HOME/${_pin#\~/}"
			if on_windows && [[ $_pin == *\\* || $_pin == [A-Za-z]:* ]] && command -v cygpath >/dev/null 2>&1; then
				_pin=$(cygpath -u "$_pin")
			fi
			[[ $_pin == /* ]] || _pin="$_pd/$_pin"
		elif ((10#$_pin == 0)); then
			_pin=${_pd%/*}
			[[ -n $_pin ]] || _pin=/
		elif ((10#$_pin <= _pn)); then
			_pin="$_pd/${_pe[10#$_pin - 1]}"
		else
			printf '  %sno entry %s%s\n' "$YE" "$_pin" "$R"
			continue
		fi
		if [[ -d $_pin ]]; then
			# The real path (.. and links resolved) without a fork.
			_px=$PWD
			if CDPATH='' cd -P -- "$_pin" 2>/dev/null; then
				_pd=$PWD
				CDPATH='' cd -- "$_px" 2>/dev/null
			else
				printf '  %scannot open %s%s\n' "$YE" "$_pin" "$R"
			fi
			_pq="" _pp=0
		elif [[ -f $_pin && -r $_pin ]]; then
			printf -v "$_pv" '%s' "$_pin"
			return 0
		else
			printf '  %s%s is not a readable file%s\n' "$YE" "$_pin" "$R"
		fi
	done
}

page() { # cmd... : long output through less when it exists
	# PAGE_FLAGS replaces the default -R for one call, e.g. -RSFX for tables:
	# long lines scroll sideways and a short answer stays on the screen.
	local fl=${PAGE_FLAGS:--R}
	if ! command -v less >/dev/null 2>&1; then
		"$@" 2>&1
		return
	fi
	if [[ $fl == -*S* && $fl == -*F* ]]; then
		# -F quits when the text fits the screen's height, even when its lines
		# are wider than the screen: -S then leaves the columns cut off with no
		# way to scroll. So look at both sizes first; only output that fits
		# both is printed, anything wider opens less without -F (←/→ scroll).
		local tf line n=0 big=0 h=$((ROWS - 1))
		tf=$(mktemp "${TMPDIR:-/tmp}/tui-page.XXXXXX" 2>/dev/null) || {
			"$@" 2>&1 | less "$fl"
			return
		}
		("$@") >"$tf" 2>&1
		while IFS= read -r line || [[ -n $line ]]; do
			n=$((n + 1))
			line=${line%$'\r'}
			((${#line} > COLS || n > h)) && big=1 && break
		done <"$tf"
		if ((big)); then
			less "${fl//F/}" "$tf"
		else
			cat -- "$tf"
		fi
		rm -f -- "$tf"
		return 0
	fi
	"$@" 2>&1 | less "$fl"
}

# Running this file directly is always a mistake: it defines names, it does
# not start a UI.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	printf 'lib/tui.sh is a library — source it from an entry script, do not run it.\n' >&2
	exit 1
fi
