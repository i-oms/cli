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
ACCENT=blue
COLOR_MODE=auto
DENSITY=auto
TUI_TITLE=${TUI_TITLE:-}

# ============================================================================
#  Palette (DESIGN.md §2)
# ============================================================================
# Truecolor when available, then 256-color, then 16-color. Never paint a
# background except on surfaces (selection, active tab, overlay box).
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
		A=$'\e[38;2;122;162;247m'  # accent blue
		A2=$'\e[38;2;187;154;247m' # accent violet
		CY=$'\e[38;2;125;207;255m' # cyan
		GR=$'\e[38;2;158;206;106m' # green (ready)
		YE=$'\e[38;2;224;175;104m' # yellow (needs action)
		RE=$'\e[38;2;247;118;142m' # red
		DI=$'\e[38;2;110;119;158m' # dim
		TX=$'\e[38;2;200;208;240m' # body text
		MU=$'\e[38;2;154;165;206m' # muted
		RU=$'\e[38;2;60;68;100m'   # rules
		SB=$'\e[48;2;39;44;66m'    # selection bg
		TABBG=$'\e[48;2;122;162;247m'
		TABFG=$'\e[38;2;23;25;38m'
	elif ((C256)); then
		A=$'\e[38;5;111m'
		A2=$'\e[38;5;141m'
		CY=$'\e[38;5;117m'
		GR=$'\e[38;5;149m'
		YE=$'\e[38;5;179m'
		RE=$'\e[38;5;204m'
		DI=$'\e[38;5;243m'
		TX=$'\e[38;5;189m'
		MU=$'\e[38;5;103m'
		RU=$'\e[38;5;238m'
		SB=$'\e[48;5;237m'
		TABBG=$'\e[48;5;111m'
		TABFG=$'\e[38;5;16m'
	else
		A=$'\e[36m'
		A2=$'\e[35m'
		CY=$'\e[36m'
		GR=$'\e[32m'
		YE=$'\e[33m'
		RE=$'\e[31m'
		DI=$'\e[90m'
		TX=$'\e[37m'
		MU=$'\e[37m'
		RU=$'\e[90m'
		SB=$'\e[44m'
		TABBG=$'\e[46m'
		TABFG=$'\e[30m'
	fi
	apply_accent
}

# Accent overrides the blue defaults above; TITLEG follows the accent and the
# caller's TUI_TITLE (the gradient is per-character, so it needs the length).
apply_accent() {
	local g1="122 162 247" g2="187 154 247"
	if ((TC)); then
		case $ACCENT in
		violet)
			A=$'\e[38;2;187;154;247m'
			A2=$'\e[38;2;122;162;247m'
			SB=$'\e[48;2;44;39;66m'
			TABBG=$'\e[48;2;187;154;247m'
			;;
		cyan)
			A=$'\e[38;2;125;207;255m'
			A2=$'\e[38;2;122;162;247m'
			SB=$'\e[48;2;30;43;61m'
			TABBG=$'\e[48;2;125;207;255m'
			g1="125 207 255"
			g2="122 162 247"
			;;
		green)
			A=$'\e[38;2;158;206;106m'
			A2=$'\e[38;2;125;207;255m'
			SB=$'\e[48;2;33;45;35m'
			TABBG=$'\e[48;2;158;206;106m'
			g1="158 206 106"
			g2="125 207 255"
			;;
		*)
			A=$'\e[38;2;122;162;247m'
			A2=$'\e[38;2;187;154;247m'
			SB=$'\e[48;2;39;44;66m'
			TABBG=$'\e[48;2;122;162;247m'
			;;
		esac
	elif ((C256)); then
		case $ACCENT in
		violet)
			A=$'\e[38;5;141m'
			A2=$'\e[38;5;111m'
			TABBG=$'\e[48;5;141m'
			;;
		cyan)
			A=$'\e[38;5;117m'
			A2=$'\e[38;5;111m'
			TABBG=$'\e[48;5;117m'
			;;
		green)
			A=$'\e[38;5;149m'
			A2=$'\e[38;5;117m'
			TABBG=$'\e[48;5;149m'
			;;
		*)
			A=$'\e[38;5;111m'
			A2=$'\e[38;5;141m'
			TABBG=$'\e[48;5;111m'
			;;
		esac
	else
		case $ACCENT in
		violet)
			A=$'\e[35m'
			A2=$'\e[36m'
			TABBG=$'\e[45m'
			;;
		cyan)
			A=$'\e[36m'
			A2=$'\e[35m'
			TABBG=$'\e[46m'
			;;
		green)
			A=$'\e[32m'
			A2=$'\e[36m'
			TABBG=$'\e[42m'
			;;
		*)
			A=$'\e[36m'
			A2=$'\e[35m'
			TABBG=$'\e[46m'
			;;
		esac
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
		accent) [[ $v =~ ^(blue|violet|cyan|green)$ ]] && ACCENT=$v ;;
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
	0) ACCENT=$(cycle_word "$ACCENT" "$dir" blue violet cyan green) ;;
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
	UI_ACTIVE=1
	ALT_ON=1
}

restore_term() {
	if ((UI_ACTIVE)); then
		printf '\e[?1006l\e[?1000l'
		if [[ -n $TTY_STATE ]]; then stty "$TTY_STATE" 2>/dev/null; else stty sane 2>/dev/null; fi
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
		# idle blocking read below is what reports a real EOF.
		IFS= read -rsn1 -t "$EV_TICK" c
		rc=$?
		if ((rc != 0)); then
			EV=TICK
			return 0
		fi
	else
		IFS= read -rsn1 c
		rc=$?
	fi
	if ((rc > 128)); then
		EV=RESIZE
		return 0
	fi # interrupted (window resize)
	((rc != 0)) && {
		EV=EOF
		return 1
	}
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
