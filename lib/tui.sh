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
#     TUI_LIB="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)/lib/tui.sh"
#     [[ -r $TUI_LIB ]] && . "$TUI_LIB"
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
			local n
			n=$(tput colors 2>/dev/null || echo 8)
			[[ $n =~ ^[0-9]+$ ]] || n=8
			((n >= 256)) && C256=1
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
	TITLEG=$(grad "$TUI_TITLE" $g1 $g2)
}

# Horizontal gradient string used for the wordmark.
grad() {
	local s="$1" r1=$2 g1=$3 b1=$4 r2=$5 g2=$6 b2=$7
	if ((! TC)); then
		printf '%s%s%s' "$B" "$A" "$s"
		return
	fi
	local n=${#s} i ch t out=""
	for ((i = 0; i < n; i++)); do
		ch=${s:i:1}
		((n > 1)) && t=$((i * 100 / (n - 1))) || t=0
		out+=$'\e[38;2;'"$((r1 + (r2 - r1) * t / 100));$((g1 + (g2 - g1) * t / 100));$((b1 + (b2 - b1) * t / 100))m$ch"
	done
	printf '%s%s' "$B" "$out"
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
	local s="$2" w=$3
	((w < 1)) && {
		printf -v "$1" '%s' ''
		return
	}
	((${#s} > w)) && s="${s:0:$((w - 1))}…"
	printf -v "$1" '%s%s' "$s" "${BLANKS:0:$((w - ${#s}))}"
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
	printf '%s' "${items[$idx]}"
}

change_setting() { # direction : applies and persists one settings row
	local dir=$1
	case $SET_ROW in
	0) ACCENT=$(cycle_word "$ACCENT" "$dir" orange blue violet cyan green) ;;
	1) COLOR_MODE=$(cycle_word "$COLOR_MODE" "$dir" auto truecolor 256 16) ;;
	2) DENSITY=$(cycle_word "$DENSITY" "$dir" auto comfortable compact) ;;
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
#  are covered by an `stty size` poll about once a second, which stops for
#  good as soon as one real SIGWINCH proves the signal works.
# ----------------------------------------------------------------------------
if ((BASH_VERSINFO[0] >= 4)); then IDLE_TMO=0.25 IDLE_POLL=4; else IDLE_TMO=1 IDLE_POLL=1; fi
WINCHED=0     # a SIGWINCH arrived since the last check
WINCH_SEEN=0  # the terminal delivers SIGWINCH, so polling is unnecessary
IDLE_N=0      # idle timeouts since the last poll
FRAME_CLEAR=0 # the next draw_frame clears the screen first (after a resize)

on_winch() {
	WINCHED=1
	WINCH_SEEN=1
}

size_changed() { # 0 when COLS/ROWS changed (and were updated); forks only when due
	local oc=$COLS or=$ROWS
	if ((WINCHED)); then
		WINCHED=0
	elif ((!WINCH_SEEN)); then
		IDLE_N=$((IDLE_N + 1))
		((IDLE_N < IDLE_POLL)) && return 1
	else
		return 1
	fi
	IDLE_N=0
	refresh_size
	((COLS == oc && ROWS == or)) && return 1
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
}

det_field() { # label value : one aligned key/value row in the detail panel
	local lbl v
	printf -v lbl '%-9s' "$1"
	fit_to v "$2" $((DET_W - 9))
	DL+=("${DI}${lbl}${R}${MU}${v}${R}")
}

# ----------------------------------------------------------------------------
#  Blueprint chrome (DESIGN.md §5): the screen reads as a drawing sheet.
# ----------------------------------------------------------------------------
# TUI_DWG is the tool's drawing number shown in the header ("DWG AGT-001");
# empty means no tag.
TUI_DWG=${TUI_DWG:-}

det_head() { # name : the detail pane's caption "DETAIL A — name" and its rule
	local _r
	DL+=("${DI}DETAIL A${R} ${RU}—${R} ${B}${A}$1${R}")
	rule_to _r "$DET_W"
	DL+=("${RU}${_r}${R}")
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
	TTY_STATE=$(stty -g 2>/dev/null) || TTY_STATE=""
	stty -echo -icanon min 1 time 0 2>/dev/null
	stty -ixon 2>/dev/null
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
read_ev() {           # -> EV: UP DOWN LEFT RIGHT HOME END PGUP PGDN TAB SHIFTTAB ENTER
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
# stdout lands in BG_OUT, which only appears (by rename) once the job has
# finished, so a reader never sees half a result. Polling is fork-free:
# a file test plus the `kill -0` builtin. A tool drives it like this:
#   bg_start my_slow_fn arg   then EV_TICK=$TICK_TMO
#   on each TICK: spin_next; bg_poll && apply "$BG_OUT"
#   on exit:      bg_cleanup   (from the EXIT trap)

spin_next() { # advance SPIN to the next frame
	SPIN_I=$(((SPIN_I + 1) % ${#SPIN_FRAMES[@]}))
	SPIN=${SPIN_FRAMES[$SPIN_I]}
}

bg_start() { # cmd [args...] -> run detached; 1 when no temp dir can be made
	bg_stop
	if [[ -z $BG_DIR || ! -d $BG_DIR ]]; then
		BG_DIR=$(mktemp -d "${TMPDIR:-/tmp}/tui.XXXXXX" 2>/dev/null) || {
			BG_DIR=""
			return 1
		}
	fi
	# A fresh name per job instead of deleting the last one: no `rm` fork, and
	# a stale result can never be mistaken for this job's. bg_cleanup removes
	# the whole directory. The temp dir itself is made once per process.
	BG_SEQ=$((BG_SEQ + 1))
	BG_OUT="$BG_DIR/out.$BG_SEQ"
	(
		"$@" >"$BG_OUT.part" 2>/dev/null
		mv -f -- "$BG_OUT.part" "$BG_OUT"
	) </dev/null >/dev/null 2>&1 &
	BG_PID=$!
	return 0
}

bg_busy() { ((BG_PID)); } # 0 while a job is running or not yet collected

bg_poll() { # 0 when the job finished (output in BG_OUT); 1 running/idle; 2 died
	((BG_PID)) || return 1
	if [[ ! -e $BG_OUT ]]; then
		kill -0 "$BG_PID" 2>/dev/null && return 1
		[[ -e $BG_OUT ]] || {
			BG_PID=0
			return 2
		}
	fi
	wait "$BG_PID" 2>/dev/null
	BG_PID=0
	return 0
}

bg_stop() { # cancel a running job; its partial output is discarded
	((BG_PID)) || return 0
	kill "$BG_PID" 2>/dev/null
	wait "$BG_PID" 2>/dev/null
	BG_PID=0
}

bg_cleanup() { # stop the job and remove its temp dir (call from the EXIT trap)
	bg_stop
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

help_box() { # BOX = the tool's help lines -> the HELP overlay, fitted to ROWS
	((${#BOX[@]} == 0)) && BOX=("")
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
on_windows() { case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac; return 1; }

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

# Running this file directly is always a mistake: it defines names, it does
# not start a UI.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	printf 'lib/tui.sh is a library — source it from an entry script, do not run it.\n' >&2
	exit 1
fi
