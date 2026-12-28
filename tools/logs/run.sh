#!/usr/bin/env bash
# ============================================================================
#  LOGS MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Every log in one place: read, follow, search, count errors, free space.
#  Sheets 01 sources   02 errors   03 space (rotation)   04 saved searches
#  Keys   ↑↓ / j k  move   ←→ / Tab / h l  sheet   Space / a  mark sources
#         Enter  view (pager)   L / f  follow live   F  search in the logs
#         D export a time range   v details   y copy the path   S scan as root
#         x empty a file   d remove (watch entry · old rotated files · search)
#         c journal vacuum   R force logrotate   z compress a rotated file
#         i add (watched path · saved search)   e edit   E edit the conf file
#         T count a saved search   r refresh   / find   ? help   s settings
#         q quit;  from the toolbox: q / b back,  Q / Ctrl-C quit all
#  Flags  -l / --list [--json]  plain tables, or JSON; exit 1: no source
#         --check [NAME]  count saved searches; exit 1 when over a threshold
#         -h / --help   this text
#  Env    LOGS_DIRS (a:b folders), LOGS_WATCH, LOGS_SEARCHES, LOGS_TAIL (500),
#         LOGS_SCAN_MB (16), LOGS_EXPORT_DIR, LOGS_NO_DOCKER, LOGS_BACKEND
#  Needs  tail, awk, find; optional journalctl, docker, logrotate, wevtutil
#  Config settings.conf, watch.conf, searches.conf next to this script
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Logs Manager needs bash."
	exit 1
}

SELF="${BASH_SOURCE[0]}"
# This script's folder without forking (see tools/nginx/run.sh).
SCRIPT_DIR=${BASH_SOURCE[0]%/*}
[[ $SCRIPT_DIR == "${BASH_SOURCE[0]}" ]] && SCRIPT_DIR=.
[[ -n $SCRIPT_DIR ]] || SCRIPT_DIR=/
if [[ -d $PWD && -x $PWD ]] && CDPATH='' cd -- "$SCRIPT_DIR" 2>/dev/null; then
	SCRIPT_DIR=$PWD
	CDPATH='' cd -- "$OLDPWD" 2>/dev/null
elif [[ $SCRIPT_DIR != /* ]]; then
	SCRIPT_DIR=$PWD/$SCRIPT_DIR
fi
SETTINGS_FILE="${SCRIPT_DIR}/settings.conf"
WATCH_FILE=${LOGS_WATCH:-${SCRIPT_DIR}/watch.conf}
SEARCH_FILE=${LOGS_SEARCHES:-${SCRIPT_DIR}/searches.conf}

# Shared TUI runtime, resolved from this script (never $PWD). --list, --check
# and --help work from a lone copy of this folder; only the TUI needs it.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"
# Data libraries, each with a one-line stand-in for a lone folder (AGENTS.md
# §8): dates (dt_civil), the docker wrapper (dk), the watchdog (ut_tmo; the
# stand-in runs the command without one) and Git Bash's argument conversion
# switch (nt_nopc, for wevtutil's /c: /q: /f: arguments).
for _lg_l in dates docker util net; do
	# shellcheck disable=SC1090
	[[ -r ${SCRIPT_DIR}/../../lib/${_lg_l}.sh ]] && . "${SCRIPT_DIR}/../../lib/${_lg_l}.sh"
done
unset _lg_l
[[ -n ${_DT_LIB_LOADED:-} ]] || dt_civil() {
	local y=$((10#$1)) m=$((10#$2)) d=$((10#$3)) e o
	((m <= 2)) && y=$((y - 1))
	e=$(((y >= 0 ? y : y - 399) / 400))
	o=$((y - e * 400))
	CIV=$((e * 146097 + o * 365 + o / 4 - o / 100 + (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1 - 719468))
}
[[ -n ${_DK_LIB_LOADED:-} ]] || dk() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' docker "$@"; }
[[ -n ${_UT_LIB_LOADED:-} ]] || ut_tmo() {
	shift
	"$@"
}
[[ -n ${_NT_LIB_LOADED:-} ]] || nt_nopc() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$@"; }
# Progress counting for the busy bar (lib/tui.sh prog_*), no-ops in a lone
# copy: scan_job/errs_job also run under --list with no library and no bar.
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."

# --- State ------------------------------------------------------------------
SHEETS=4 # 0 sources  1 errors  2 space  3 saved searches
SHEET=0
SEL_MEM=(0 0 0 0)
SEL=0
OFF=0
QUERY=""
SEARCHING=0
HELP=0
SETTINGS=0
SET_ROW=0
TOAST=""
TOASTC=""
TOAST_ACK=""
TUI_NAME="Logs Manager"
SUBTITLE="read, follow, search, clean"
SHEET_FULL=(SOURCES ERRORS SPACE SEARCHES)
SHEET_ABBR=(SRC ERR SPC SAVED)
SHEET_COUNTED=(1 1 0 1)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="view"
MARKS=" "
NMARK=0
MARK_ACT="F search all"
F_MK=()
F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21
CNT=(0 0 0 0)

LOADED=0     # 1 after the first scan
ERR_STATE="" # "" not run · pending · done
JOB=""       # scan | errs | count | act
RESUME=""    # the job term_open interrupted (on_return starts it again)
DIRTY=0      # 1 when an action changed something a rescan must pick up
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
SUDO_SCAN=0 # S: the scans read through sudo -n (after a sudo -v)
LG_ELEV=""  # how a feeder reads an unreadable file: "" skip · n sudo -n · p sudo
COUNT_QI=-1 # the saved search the count job runs for
SEL_SRC=0   # the source last selected on SOURCES (default of a new saved search)

US=$'\037' # field separator of every job line (paths and messages hold "|")
PS=$'\034' # separates the patterns of one logrotate stanza
BK=""      # linux | macos | windows
NOWL=0     # now as local wall-clock seconds (lg_now)
TZOFF=0    # minutes east of UTC
CY=0 CM=0 CD=0
SCAN_NOW=0 # NOWL of the last scan (ages are relative to it)

case ${LOGS_TAIL:-} in "" | *[!0-9]*) LOGS_TAIL=500 ;; esac
case ${LOGS_SCAN_MB:-} in "" | *[!0-9]* | 0) LOGS_SCAN_MB=16 ;; esac
case ${LOGS_DEPTH:-} in "" | *[!0-9]* | 0) LOGS_DEPTH=3 ;; esac
case ${LOGS_BIG_MB:-} in "" | *[!0-9]*) LOGS_BIG_MB=100 ;; esac
SCAN_MAX=$((LOGS_SCAN_MB * 1048576))
EXPORT_DIR=${LOGS_EXPORT_DIR:-$HOME/log-exports}

# Sources (scan_apply), one index per source:
#   kind  file | journal | docker | event | oslog        key  kind:id
#   file    id = path; ORG watch|watchfile|dir, ROOT its folder, BY bytes (-1 =
#           no live file), MT/MTS last write, RN/RBY/ROT rotated siblings
#   journal id = unit ("" = the whole journal; BY = its disk usage)
#   docker  id = container name; ST state, P1 image, P2 log driver, P3 max-size,
#           P4 max-file, P5 log path, BY bytes of the log file (-1 unknown)
#   event   id = channel; P1 enabled, P2 max bytes, P3 mode, P4 records,
#           P5 ok|denied, BY file size, MT last write
S_KIND=() S_ID=() S_NAME=() S_KEY=() S_ORG=() S_ROOT=() S_LABEL=() S_BY=() S_MT=() S_MTS=()
S_RN=() S_RBY=() S_ROT=() S_RD=() S_ST=() S_P1=() S_P2=() S_P3=() S_P4=() S_P5=() S_LR=()
S_E1=() S_W1=() S_E24=() S_W24=() S_EFL=() S_LN=()
S_L24=() S_HE=() S_HW=() # lines in 24 h, and errors / warnings per hour of it ("n n …", oldest first)
SP_ORD=()                # source indices by size, largest first (SPACE sheet)
NSRC=0
# Top repeated error / warning messages (errs_apply), most frequent first.
T_CNT=() T_SRC=() T_LVL=() T_C1=() T_FIRST=() T_LAST=() T_MSG=() T_EX1=() T_EX2=()
# logrotate stanzas and journald limits.
G_FILE=() G_PATS=() G_FREQ=() G_ROT=() G_COMP=() G_SIZE=() G_AGE=() G_DEXT=()
J_STATE=none J_NOTE="" J_USE=-1 J_MAXUSE="" J_KEEP="" J_RET="" J_STORE=""
D_STATE=none
# watch.conf and searches.conf (parsed, never sourced).
W_PATH=() W_LABEL=() W_LINE=() W_BADN=0 W_BAD=()
Q_NAME=() Q_SRC=() Q_MODE=() Q_WIN=() Q_SEV=() Q_THR=() Q_PAT=() Q_BAD=() Q_LINE=() Q_LAST=()
ROOTS=()

# ============================================================================
#  Library-free core: everything --list and --check need (no lib/tui.sh)
# ============================================================================
lg_bk() { # -> BK
	case ${LOGS_BACKEND:-} in
	linux | macos | windows)
		BK=$LOGS_BACKEND
		return 0
		;;
	esac
	case ${OSTYPE:-} in
	msys* | cygwin* | win32*) BK=windows ;;
	darwin*) BK=macos ;;
	*) BK=linux ;;
	esac
}

lg_has() { # command : 0 when it can be used (fixtures: a has-<command> file)
	if [[ -n ${LOGS_FIXTURES:-} ]]; then
		[[ -e $LOGS_FIXTURES/has-$1 ]]
		return
	fi
	command -v "$1" >/dev/null 2>&1
}

lg_cap() { # name cmd... : the command's output, or the fixture of that name (tests)
	local n=$1
	shift
	if [[ -n ${LOGS_FIXTURES:-} ]]; then
		[[ -r $LOGS_FIXTURES/$n ]] && cat -- "$LOGS_FIXTURES/$n"
		return
	fi
	"$@"
}

lg_el() { # cmd... : a real command, through sudo -n while the root scan is on
	if ((SUDO_SCAN)); then sudo -n env LC_ALL=C "$@"; else "$@"; fi
}

lg_trim() { # var text : text without leading / trailing blanks
	local _t=$2
	_t=${_t#"${_t%%[![:space:]]*}"}
	_t=${_t%"${_t##*[![:space:]]}"}
	printf -v "$1" '%s' "$_t"
}

lg_hum() { # var bytes : 812B, 12K, 1.4M, 2.1G ("-" when negative or empty)
	local _b=$2 _k
	if [[ -z $_b || $_b == *[!0-9]* ]]; then
		printf -v "$1" '%s' "-"
	elif ((_b < 1024)); then
		printf -v "$1" '%sB' "$_b"
	else
		_k=$((_b / 1024))
		if ((_k < 1024)); then
			printf -v "$1" '%sK' "$_k"
		elif ((_k < 1048576)); then
			printf -v "$1" '%s.%sM' "$((_k / 1024))" "$(((_k % 1024) * 10 / 1024))"
		else
			printf -v "$1" '%s.%sG' "$((_k / 1048576))" "$(((_k % 1048576) * 10 / 1048576))"
		fi
	fi
}

lg_age() { # var seconds : 40s, 12m, 3h, 5d ("-" when unknown)
	local _a=$2
	if [[ -z $_a || $_a == -* ]]; then
		printf -v "$1" '%s' "-"
	elif ((_a < 90)); then
		printf -v "$1" '%ss' "$_a"
	elif ((_a < 5400)); then
		printf -v "$1" '%sm' "$((_a / 60))"
	elif ((_a < 172800)); then
		printf -v "$1" '%sh' "$((_a / 3600))"
	else
		printf -v "$1" '%sd' "$((_a / 86400))"
	fi
}

lg_unwin() { # path -> UW: ~ expanded; on Windows C:\x or C:/x as /c/x (fork-free)
	UW=$1
	[[ $UW == "~" ]] && UW=$HOME
	[[ $UW == "~/"* ]] && UW="$HOME/${UW#\~/}"
	[[ $BK == windows ]] || return 0
	if [[ $UW == [A-Za-z]:[\\/]* || $UW == [A-Za-z]: ]]; then
		local dr=${UW:0:1} rest=${UW:2} up=ABCDEFGHIJKLMNOPQRSTUVWXYZ lo=abcdefghijklmnopqrstuvwxyz pre
		if [[ $up == *"$dr"* ]]; then
			pre=${up%%"$dr"*}
			dr=${lo:${#pre}:1}
		fi
		rest=${rest//\\//}
		UW="/$dr$rest"
	fi
	return 0
}

lg_now() { # -> NOWL, TZOFF, CY CM CD (one `date` fork; LOGS_NOW / LOGS_TZ for tests)
	local y mo d h mi s z sg=1 re='^([0-9]{4})-([0-9]{2})-([0-9]{2}) ([0-9]{2}):([0-9]{2}):([0-9]{2})$'
	if [[ ${LOGS_NOW:-} =~ $re ]]; then
		y=${BASH_REMATCH[1]} mo=${BASH_REMATCH[2]} d=${BASH_REMATCH[3]}
		h=${BASH_REMATCH[4]} mi=${BASH_REMATCH[5]} s=${BASH_REMATCH[6]}
		z=${LOGS_TZ:-+0000}
	else
		read -r y mo d h mi s z <<EOF
$(date '+%Y %m %d %H %M %S %z')
EOF
	fi
	CY=$((10#$y)) CM=$((10#$mo)) CD=$((10#$d))
	dt_civil "$y" "$mo" "$d"
	NOWL=$((CIV * 86400 + 10#$h * 3600 + 10#$mi * 60 + 10#$s))
	[[ $z == -* ]] && sg=-1
	z=${z#[+-]}
	case $z in [0-9][0-9][0-9][0-9]) ;; *) z=0000 ;; esac
	TZOFF=$((sg * (10#${z:0:2} * 60 + 10#${z:2:2})))
}

lg_tpoint() { # "YYYY-MM-DD[ HH:MM[:SS]]" | "HH:MM[:SS]" [day] -> TP, TPD (1 = a date only), TPM (1 = no seconds)
	local v=$1 y mo d h mi s
	local re1='^([0-9]{4})-([0-9]{1,2})-([0-9]{1,2})([ T]([0-9]{1,2}):([0-9]{2})(:([0-9]{2}))?)?$'
	local re2='^([0-9]{1,2}):([0-9]{2})(:([0-9]{2}))?$'
	TPD=0 TPM=0
	if [[ $v =~ $re1 ]]; then
		y=${BASH_REMATCH[1]} mo=${BASH_REMATCH[2]} d=${BASH_REMATCH[3]}
		h=${BASH_REMATCH[5]} mi=${BASH_REMATCH[6]} s=${BASH_REMATCH[8]}
		((10#$mo >= 1 && 10#$mo <= 12 && 10#$d >= 1 && 10#$d <= 31)) || return 1
		dt_civil "$y" "$mo" "$d"
		TP=$((CIV * 86400))
		if [[ -n $h ]]; then
			((10#$h <= 23 && 10#$mi <= 59 && 10#${s:-0} <= 59)) || return 1
			TP=$((TP + 10#$h * 3600 + 10#$mi * 60 + 10#${s:-0}))
			[[ -z $s ]] && TPM=1
		else
			TPD=1
		fi
		return 0
	fi
	if [[ $v =~ $re2 ]]; then
		h=${BASH_REMATCH[1]} mi=${BASH_REMATCH[2]} s=${BASH_REMATCH[4]}
		((10#$h <= 23 && 10#$mi <= 59 && 10#${s:-0} <= 59)) || return 1
		TP=$((${2:-$((NOWL - NOWL % 86400))} + 10#$h * 3600 + 10#$mi * 60 + 10#${s:-0}))
		[[ -z $s ]] && TPM=1
		return 0
	fi
	return 1
}

# A time window as the user types it: 30m 1h 2d 1w · today · yesterday ·
# 2026-12-10 · 2026-12-10 10:00 (since then) · A..B where each side is a date,
# a date and time, or a time (the left side's day) · all / empty = no limit.
lg_window() { # text -> W_SINCE / W_UNTIL (local seconds, 0 = open); 1 when invalid
	local v a b n u day re='^([0-9]+)([mhdw])$'
	W_SINCE=0 W_UNTIL=0
	lg_trim v "$1"
	day=$((NOWL - NOWL % 86400))
	case $v in
	"" | all) return 0 ;;
	today)
		W_SINCE=$day
		return 0
		;;
	yesterday)
		W_SINCE=$((day - 86400)) W_UNTIL=$((day - 1))
		return 0
		;;
	esac
	if [[ $v =~ $re ]]; then
		n=${BASH_REMATCH[1]} u=${BASH_REMATCH[2]}
		((${#n} <= 6 && 10#$n > 0)) || return 1
		case $u in m) u=60 ;; h) u=3600 ;; d) u=86400 ;; *) u=604800 ;; esac
		W_SINCE=$((NOWL - 10#$n * u))
		return 0
	fi
	if [[ $v == *..* ]]; then
		lg_trim a "${v%%..*}"
		lg_trim b "${v#*..}"
		lg_tpoint "$a" || return 1
		W_SINCE=$TP
		[[ -z $b ]] && return 0
		lg_tpoint "$b" $((W_SINCE - W_SINCE % 86400)) || return 1
		W_UNTIL=$TP
		((TPD)) && W_UNTIL=$((TP + 86399))
		((TPM)) && W_UNTIL=$((TP + 59)) # "..11:31" includes that minute
		((W_UNTIL >= W_SINCE)) || return 1
		return 0
	fi
	lg_tpoint "$v" || return 1
	W_SINCE=$TP
	((TPD)) && W_UNTIL=$((TP + 86399))
	return 0
}

lg_floor() { # word -> FL (the weakest level that still passes; 9 = any); 1 when invalid
	case $1 in
	"" | any | all) FL=9 ;;
	debug) FL=7 ;;
	info) FL=6 ;;
	notice) FL=5 ;;
	warn | warning) FL=4 ;;
	err | error) FL=3 ;;
	crit | critical) FL=2 ;;
	*) return 1 ;;
	esac
	return 0
}

# --- The line parser (one awk for every job) ------------------------------------
# Input: the sources' lines, each source behind a marker line
#   \001<nonce>\037<idx>\037<name>\037<mode>\037<cut>\037<force>
# (the nonce is random per run, so a log line cannot pose as a marker). mode
# t = text, j = `journalctl -o json`, w = `wevtutil /f:RenderedXml`; cut = 1
# drops the first line (a tail that starts mid-line); force = a level for
# every line, or p = "already filtered by level".
#   op=scan   C|idx|err 1h|warn 1h|err 24h|warn 24h|flags|lines|lines 24h|err/h|warn/h
#             per source (err/h, warn/h: 24 counts per hour, oldest first)
#             T|count|idx|e/w|count 1h|first|last|message|example|example
#   op=find   the matching lines (control characters as "?"), a source prefix
#             when multi=1; the summary "count undated sources" goes to `sum`
#   op=count  only that summary, on stdout
# Times are local wall-clock seconds; a zone in the line (Z, +hh:mm) is
# converted with tzm (minutes east). Levels: 2 crit 3 err 4 warn 5 notice
# 6 info 7 debug. POSIX awk only (mawk, busybox, BWK): no intervals, no
# character classes, no gawk extensions.
IFS= read -r -d '' LG_AWK <<'AWK'
function dfc(y, m, d,    era, yoe, doy) {
	if (m <= 2) y -= 1
	era = int((y >= 0 ? y : y - 399) / 400)
	yoe = y - era * 400
	doy = int((153 * (m > 2 ? m - 3 : m + 9) + 2) / 5) + d - 1
	return era * 146097 + yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy - 719468
}
function cfd(z,    era, doe, yoe, y, doy, mp, d, m) {
	z += 719468
	era = int((z >= 0 ? z : z - 146096) / 146097)
	doe = z - era * 146097
	yoe = int((doe - int(doe / 1460) + int(doe / 36524) - int(doe / 146096)) / 365)
	y = yoe + era * 400
	doy = doe - (365 * yoe + int(yoe / 4) - int(yoe / 100))
	mp = int((5 * doy + 2) / 153)
	d = doy - int((153 * mp + 2) / 5) + 1
	m = mp < 10 ? mp + 3 : mp - 9
	if (m <= 2) y++
	return sprintf("%04d-%02d-%02d", y, m, d)
}
function fmt(t,    dd, r) {
	if (t < 0) return "                   "
	dd = int(t / 86400)
	r = t - dd * 86400
	return cfd(dd) sprintf(" %02d:%02d:%02d", int(r / 3600), int((r % 3600) / 60), r % 60)
}
function zone(s,    c, h, m, n) { # the text after the seconds -> 1 + ZO (minutes), ZL (cells used)
	n = 0
	if (match(s, /^[.,][0-9]+/)) {
		n = RLENGTH
		s = substr(s, n + 1)
	}
	ZL = n
	c = substr(s, 1, 1)
	if (c == "Z") {
		ZO = 0
		ZL = n + 1
		return 1
	}
	if (c == " " && substr(s, 2, 5) ~ /^[+-][0-9][0-9][0-9][0-9]/) {
		s = substr(s, 2)
		c = substr(s, 1, 1)
		n++
	}
	if ((c == "+" || c == "-") && substr(s, 2, 2) ~ /^[0-9][0-9]$/) {
		h = substr(s, 2, 2) + 0
		if (substr(s, 4, 1) == ":") {
			m = substr(s, 5, 2) + 0
			ZL = n + 6
		} else if (substr(s, 4, 2) ~ /^[0-9][0-9]$/) {
			m = substr(s, 4, 2) + 0
			ZL = n + 5
		} else {
			m = 0
			ZL = n + 3
		}
		ZO = (h * 60 + m) * (c == "-" ? -1 : 1)
		return 1
	}
	return 0
}
function ts(l,    p, s, t, y, mo, d, rest) { # -> local seconds or -1; TSE = end of a leading stamp, TSF = 4 for syslog
	TSE = 0
	TSF = 0
	if (match(l, /[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9][T ][0-9][0-9]:[0-9][0-9]:[0-9][0-9]/) && (RSTART <= 48 || substr(l, 1, 1) == "{")) {
		p = RSTART
		s = substr(l, p, 19)
		t = dfc(substr(s, 1, 4) + 0, substr(s, 6, 2) + 0, substr(s, 9, 2) + 0) * 86400 + substr(s, 12, 2) * 3600 + substr(s, 15, 2) * 60 + substr(s, 18, 2)
		rest = substr(l, p + 19, 16)
		if (zone(rest)) t = t - ZO * 60 + tzm * 60
		if (p <= 2) TSE = p + 18 + ZL
		return t
	}
	if (match(l, /[0-9][0-9][0-9][0-9]\/[0-9][0-9]\/[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9]/) && RSTART <= 48) {
		p = RSTART
		s = substr(l, p, 19)
		if (p <= 2) TSE = p + 18
		return dfc(substr(s, 1, 4) + 0, substr(s, 6, 2) + 0, substr(s, 9, 2) + 0) * 86400 + substr(s, 12, 2) * 3600 + substr(s, 15, 2) * 60 + substr(s, 18, 2)
	}
	if (match(l, /\[[0-9][0-9]\/[A-Z][a-z][a-z]\/[0-9][0-9][0-9][0-9]:[0-9][0-9]:[0-9][0-9]:[0-9][0-9] [+-][0-9][0-9][0-9][0-9]\]/)) {
		s = substr(l, RSTART + 1, 26)
		mo = MON[substr(s, 4, 3)]
		if (mo) {
			t = dfc(substr(s, 8, 4) + 0, mo, substr(s, 1, 2) + 0) * 86400 + substr(s, 13, 2) * 3600 + substr(s, 16, 2) * 60 + substr(s, 19, 2)
			if (zone(substr(s, 22, 5))) t = t - ZO * 60 + tzm * 60
			return t
		}
	}
	if (l ~ /^[A-Z][a-z][a-z] [ 0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9]/) {
		mo = MON[substr(l, 1, 3)]
		if (mo) {
			d = substr(l, 5, 2) + 0
			y = cy
			if (mo > cm || (mo == cm && d > cd + 1)) y--
			TSE = 15
			TSF = 4
			return dfc(y, mo, d) * 86400 + substr(l, 8, 2) * 3600 + substr(l, 11, 2) * 60 + substr(l, 14, 2)
		}
	}
	if (l ~ /^\[[A-Z][a-z][a-z] [A-Z][a-z][a-z] [ 0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9]/) {
		mo = MON[substr(l, 6, 3)]
		if (mo && match(l, /[0-9][0-9][0-9][0-9]\]/)) {
			y = substr(l, RSTART, 4) + 0
			TSE = RSTART + 4
			return dfc(y, mo, substr(l, 10, 2) + 0) * 86400 + substr(l, 13, 2) * 3600 + substr(l, 16, 2) * 60 + substr(l, 19, 2)
		}
	}
	if (substr(l, 1, 1) == "{" && match(l, /"(ts|time|timestamp|@timestamp)":[ ]*1[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]/))
		return substr(l, RSTART + RLENGTH - 10, 10) + tzm * 60
	return -1
}
function jget(l, k,    p, s, out, i, q) { # the value of "k": in a JSON line ("" when absent)
	p = index(l, "\"" k "\":")
	if (!p) return ""
	s = substr(l, p + length(k) + 3, 700)
	sub(/^[ ]+/, "", s)
	if (substr(s, 1, 1) != "\"") {
		if (match(s, /^[-+.0-9A-Za-z]+/)) return substr(s, 1, RLENGTH)
		return ""
	}
	s = substr(s, 2)
	out = ""
	while ((i = index(s, "\"")) > 0) {
		q = 0
		while (i - 1 - q >= 1 && substr(s, i - 1 - q, 1) == "\\") q++
		if (q % 2 == 0) {
			out = out substr(s, 1, i - 1)
			s = ""
			break
		}
		out = out substr(s, 1, i)
		s = substr(s, i + 1)
	}
	out = out s
	gsub(/\\[nrt]/, " ", out)
	gsub(/\\"/, "\"", out)
	gsub(/\\\\/, "\\", out)
	return out
}
function lname(w) {
	if (w ~ /^(emerg|emergency|alert|crit|critical|fatal|panic)$/) return 2
	if (w ~ /^(err|error|severe)$/) return 3
	if (w ~ /^(warn|warning)$/) return 4
	if (w == "notice") return 5
	if (w ~ /^(info|information|informational)$/) return 6
	if (w ~ /^(debug|trace|verbose)$/) return 7
	return 0
}
function lvl(l, low,    v, n, w, pl) {
	if (substr(l, 1, 1) == "{") {
		v = jget(l, "level")
		if (v == "") v = jget(l, "severity")
		if (v == "") v = jget(l, "lvl")
		if (v == "") v = jget(l, "levelname")
		if (v == "") v = jget(l, "PRIORITY")
		if (v != "") {
			if (v ~ /^[0-9]+$/) {
				n = v + 0
				if (n <= 7) return (n < 2 ? 2 : n)
				if (n >= 60) return 2
				if (n >= 50) return 3
				if (n >= 40) return 4
				if (n >= 30) return 6
				return 7
			}
			n = lname(tolower(v))
			if (n) return n
		}
	}
	# macOS `log show --style compact`: a type column after the time stamp.
	if (l ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9:.]+ +(E|F|Df|I|Db|A) /) {
		w = l
		sub(/^[0-9-]+ [0-9:.]+ +/, "", w)
		w = substr(w, 1, 2)
		if (w == "F ") return 2
		if (w == "E ") return 3
		if (w == "Db") return 7
	}
	if (match(low, /\[(emerg|alert|crit|error|warn|notice|info|debug)\]/))
		return lname(substr(low, RSTART + 1, RLENGTH - 2))
	if (match(low, /(level|severity|lvl)=["]?[a-z]+/)) {
		w = substr(low, RSTART, RLENGTH)
		sub(/^[a-z]+=["]?/, "", w)
		n = lname(w)
		if (n) return n
	}
	if (match(" " l " ", /[^A-Za-z0-9_](FATAL|CRITICAL|CRIT|ERROR|ERR|SEVERE|WARN|WARNING|NOTICE|INFO|DEBUG|TRACE)[^A-Za-z0-9_]/)) {
		w = substr(" " l " ", RSTART, RLENGTH)
		gsub(/[^A-Z]/, "", w)
		n = lname(tolower(w))
		if (n) return n
	}
	if (match(l, /, (Info|Error|Warning) /)) return lname(tolower(substr(l, RSTART + 2, RLENGTH - 3)))
	if (match(l, /" [1-5][0-9][0-9] /)) {
		n = substr(l, RSTART + 2, 1) + 0
		return (n == 5 ? 3 : (n == 4 ? 4 : 6))
	}
	pl = " " low " "
	if (pl ~ /[^a-z0-9_](emerg|emergency|crit|critical|fatal|panic|segfault)[^a-z0-9_]/) return 2
	if (pl ~ /[^a-z0-9_](err|error|errors|fail|failed|failure|exception|traceback|denied|refused)[^a-z0-9_]/) return 3
	if (pl ~ /[^a-z0-9_](warn|warning|warnings|deprecated)[^a-z0-9_]/) return 4
	return 6
}
function clean(s) {
	gsub(/[\001-\010\013-\037\177]/, "?", s)
	return s
}
function norm(l,    m, v) { # the message of a line with numbers, ids and addresses collapsed
	m = l
	if (substr(l, 1, 1) == "{") {
		v = jget(l, "msg")
		if (v == "") v = jget(l, "message")
		if (v == "") v = jget(l, "MESSAGE")
		if (v == "") v = jget(l, "error")
		if (v == "") v = jget(l, "log")
		if (v != "") m = v
	} else if (TSE > 0) {
		m = substr(l, TSE + 1)
		sub(/^[] ,:|-]+/, "", m)
		if (TSF == 4) sub(/^[^ ]+ /, "", m)
	} else if (match(l, /"[A-Z]+ [^"]*" [1-5][0-9][0-9] /)) {
		m = substr(l, RSTART, RLENGTH - 1)
	}
	gsub(/[0-9a-fA-F]+-[0-9a-fA-F]+-[0-9a-fA-F]+-[0-9a-fA-F]+-[0-9a-fA-F]+/, "<id>", m)
	gsub(/0x[0-9a-fA-F]+/, "<hex>", m)
	gsub(/\[[0-9]+:[0-9a-fA-F]+\]/, "[N:N]", m) # macOS process[pid:thread]
	gsub(/[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/, "<ip>", m)
	gsub(/[0-9]+/, "N", m)
	gsub(/[ \t]+/, " ", m)
	sub(/^ /, "", m)
	m = clean(substr(m, 1, 160))
	return (m == "" ? "(empty)" : m)
}
function handle(line, low, t, lv, i, nm, notop,    k, key, msg, hh) {
	if (op == "scan") {
		lines[i]++
		if (t < 0 || t >= now - 86400) l24[i]++
		if (lv > 4) return
		if (t > now + 300) t = now
		k = (lv <= 3 ? "e" : "w")
		if (t < 0) {
			und[i] = 1
			c24[i, k]++
		} else if (t >= now - 86400) {
			c24[i, k]++
			if (t >= now - 3600) c1[i, k]++
			hh = int((now - t) / 3600)
			hb[i, k, (hh < 0 ? 0 : (hh > 23 ? 23 : hh))]++
		} else return
		if (notop) return
		msg = norm(line)
		key = i SUBSEP k SUBSEP msg
		if (!(key in mc)) {
			if (nkeys >= 4000) key = i SUBSEP k SUBSEP "(other messages)"
			if (!(key in mc)) {
				nkeys++
				mfirst[key] = t
				mex1[key] = clean(substr(line, 1, 300))
			}
		}
		mc[key]++
		if (t >= now - 3600) m1[key]++
		mlast[key] = t
		mex2[key] = line
		return
	}
	if (t >= 0) {
		if (since && t < since) return
		if (until && t > until) return
	} else if (since || until) undated++
	if (force != "p" && lv > floor) return
	if (pat != "") {
		if (re) {
			if ((ci ? low : line) !~ pat) return
		} else if (!index((ci ? low : line), pat)) return
	}
	cnt++
	per[i]++
	if (op == "find") print (multi ? nm ": " : "") clean(line)
}
function jline(l,    v, t, lv, u, id, m, line) {
	v = jget(l, "__REALTIME_TIMESTAMP")
	t = (v != "" ? int(v / 1000000) + tzm * 60 : -1)
	lv = jget(l, "PRIORITY")
	lv = (lv ~ /^[0-7]$/ ? lv + 0 : 6)
	if (lv < 2) lv = 2
	u = jget(l, "_SYSTEMD_UNIT")
	id = jget(l, "SYSLOG_IDENTIFIER")
	m = jget(l, "MESSAGE")
	if (m == "") m = "(binary message)"
	line = fmt(t) " " (id != "" ? id : (u != "" ? u : "?")) ": " m
	TSE = 19
	TSF = 0
	if (u != "" && (u in umap)) {
		handle(line, tolower(line), t, lv, idx, name, 1)
		TSE = 19
		handle(line, tolower(line), t, lv, umap[u], u, 0)
	} else handle(line, tolower(line), t, lv, idx, name, 0)
}
function wev(e,    lvn, t, prov, id, msg, p, q, w, lv, rid) {
	p = index(e, "<Level>")
	lvn = (p ? substr(e, p + 7, 1) + 0 : 4)
	t = -1
	if (match(e, /SystemTime=.[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9][^ \/>]*/))
		t = ts(substr(e, RSTART + 12, RLENGTH - 13))
	prov = "?"
	if (match(e, /<Provider Name=.[^\047"]*/)) prov = substr(e, RSTART + 16, RLENGTH - 16)
	id = ""
	if (match(e, /<EventID[^>]*>[0-9]+/)) {
		id = substr(e, RSTART, RLENGTH)
		sub(/^.*>/, "", id)
	}
	if (ridf != "" && match(e, /<EventRecordID>[0-9]+/)) {
		rid = substr(e, RSTART + 15, RLENGTH - 15) + 0
		if (rid > ridmax) ridmax = rid
		if (!ridmin || rid < ridmin) ridmin = rid
	}
	p = index(e, "<Message>")
	q = index(e, "</Message>")
	msg = (p && q > p ? substr(e, p + 9, q - p - 9) : "(no description)")
	gsub(/&#13;|&#10;|&#9;/, " ", msg)
	gsub(/&lt;/, "<", msg)
	gsub(/&gt;/, ">", msg)
	gsub(/&quot;/, "\"", msg)
	gsub(/&apos;/, "\047", msg)
	gsub(/&amp;/, "\\&", msg)
	gsub(/[ \t]+/, " ", msg)
	lv = 6
	w = "Info"
	if (lvn == 1) { lv = 2; w = "Critical" }
	else if (lvn == 2) { lv = 3; w = "Error" }
	else if (lvn == 3) { lv = 4; w = "Warning" }
	else if (lvn == 5) { lv = 7; w = "Verbose" }
	wn++
	wl[wn] = fmt(t) " " w " " prov "[" id "]: " msg
	wt[wn] = t
	wlv[wn] = lv
}
function wline(l,    n, j, ev) {
	buf = buf " " l
	n = split(buf, ev, "</Event>")
	for (j = 1; j < n; j++) wev(ev[j])
	buf = ev[n]
}
function flushw(    j) { # events arrive newest first: hand them over oldest first
	for (j = wn; j >= 1; j--) {
		TSE = 19
		TSF = 0
		handle(wl[j], tolower(wl[j]), wt[j], wlv[j], idx, name, 0)
		delete wl[j]
	}
	wn = 0
	buf = ""
}
BEGIN {
	US = "\037"
	mk = "\001" ENVIRON["LG_NONCE"] US
	pat = ENVIRON["LG_PAT"]
	if (ci) pat = tolower(pat)
	split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", mn, " ")
	for (i = 1; i <= 12; i++) MON[mn[i]] = i
	n = split(ENVIRON["LG_MAP"], mp, "\n")
	for (i = 1; i <= n; i++) {
		p = index(mp[i], US)
		if (p) umap[substr(mp[i], 1, p - 1)] = substr(mp[i], p + 1)
	}
	idx = ""
	last = -1
	wn = 0
	ridmax = 0
	floor += 0
	if (!floor) floor = 9
}
{
	if (substr($0, 1, 1) == "\001" && index($0, mk) == 1) {
		flushw()
		split($0, f, US)
		idx = f[2]
		name = f[3]
		mode = f[4]
		skip1 = f[5] + 0
		force = f[6]
		last = -1
		nsrc++
		seen[idx] = 1
		# The journal was read for every unit: a unit without lines counted 0.
		if (mode == "j") for (u in umap) seen[umap[u]] = 1
		next
	}
	if (idx == "") next
	sub(/\r$/, "")
	if (skip1) {
		skip1 = 0
		next
	}
	if ($0 == "") next
	# The column header of `log show --style compact` (macOS) is not a log line.
	if (substr($0, 1, 10) == "Timestamp " && index($0, "Process[PID:TID]")) next
	if (mode == "w") {
		wline($0)
		next
	}
	if (mode == "j") {
		jline($0)
		next
	}
	t = ts($0)
	if (t < 0) t = last
	else last = t
	low = tolower($0)
	handle($0, low, t, (force ~ /^[0-9]$/ ? force + 0 : lvl($0, low)), idx, name, 0)
}
END {
	flushw()
	if (ridf != "") print ridmax, ridmin > ridf
	if (op == "scan") {
		for (i in seen) {
			# per hour of the last 24 h, oldest first ("" when there is nothing)
			he = hw = ""
			if (c24[i, "e"] + c24[i, "w"] > 0)
				for (hh = 23; hh >= 0; hh--) {
					he = he (hh < 23 ? " " : "") (hb[i, "e", hh] + 0)
					hw = hw (hh < 23 ? " " : "") (hb[i, "w", hh] + 0)
				}
			printf "C%s%s%s%d%s%d%s%d%s%d%s%s%s%d%s%d%s%s%s%s\n", US, i, US, c1[i, "e"], US, c1[i, "w"], US, c24[i, "e"], US, c24[i, "w"], US, (und[i] ? "u" : ""), US, lines[i], US, l24[i], US, he, US, hw
		}
		for (key in mc) {
			split(key, kp, SUBSEP)
			printf "T%s%d%s%s%s%s%s%d%s%d%s%d%s%s%s%s%s%s\n", US, mc[key], US, kp[1], US, kp[2], US, m1[key], US, mfirst[key], US, mlast[key], US, kp[3], US, mex1[key], US, clean(substr(mex2[key], 1, 300))
		}
	} else if (op == "count") {
		print cnt + 0, undated + 0, nsrc + 0
	} else if (sum != "") {
		print cnt + 0, undated + 0, nsrc + 0 > sum
		for (i in per) print "P", i, per[i] > sum
	}
}
AWK

# --- The file lister (ls -lnL lines -> sources and their rotated siblings) ------
# Input: `LC_ALL=C ls -lnL` lines behind "#ROOT|org|dir|label" (a scanned
# folder), "#FILE|path|label" (a watched file; reported even when missing) or
# "#DIR|dir" (a plain `ls` of one folder: names are relative) markers.
# Output, sorted by the caller (rank, live path, then the siblings):
#   f|rank|live|0|org|root|label|bytes|mtime|ls date|rotated n|rotated bytes
#   f|rank|live|1|path|bytes|mtime|compressed
# A rotated sibling is the live name plus .N, -YYYYMMDD…, .YYYY-MM-DD, .old /
# .prev / .bak, each optionally compressed (.gz .bz2 .xz .zst .Z), or the live
# name plus only a compression suffix. Binary state files are left out.
IFS= read -r -d '' LG_LS_AWK <<'AWK'
function dfc(y, m, d,    era, yoe, doy) {
	if (m <= 2) y -= 1
	era = int((y >= 0 ? y : y - 399) / 400)
	yoe = y - era * 400
	doy = int((153 * (m > 2 ? m - 3 : m + 9) + 2) / 5) + d - 1
	return era * 146097 + yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy - 719468
}
function rotsplit(n,    b) { # -> RB (the live name), RK (1 = a rotated sibling), RC (1 = compressed)
	b = n
	RK = 0
	RC = 0
	if (b ~ /\.(gz|bz2|xz|zst|Z)$/) {
		sub(/\.[A-Za-z0-9]+$/, "", b)
		RK = 1
		RC = 1
	}
	if (b ~ /\.[0-9]+$/) {
		sub(/\.[0-9]+$/, "", b)
		RK = 1
	} else if (b ~ /-[0-9][0-9][0-9][0-9][0-9][0-9]+$/ || b ~ /-[0-9][0-9][0-9][0-9][0-9][0-9]+-[0-9]+$/) {
		sub(/-[0-9]+$/, "", b)
		sub(/-[0-9]+$/, "", b)
		RK = 1
	} else if (b ~ /\.[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/) {
		sub(/\.[0-9-]+$/, "", b)
		RK = 1
	} else if (b ~ /\.(old|prev|bak)$/) {
		sub(/\.[a-z]+$/, "", b)
		RK = 1
	}
	if (b == "") {
		b = n
		RK = 0
	}
	RB = b
}
function pathof(l,    i, p) {
	p = l
	for (i = 1; i <= 8; i++) {
		sub(/^[ ]+/, "", p)
		sub(/^[^ ]+/, "", p)
	}
	return substr(p, 2)
}
BEGIN {
	US = "\037"
	split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", mn, " ")
	for (i = 1; i <= 12; i++) MON[mn[i]] = i
	nr = 0
}
/^#ROOT\037/ {
	split($0, f, US)
	org = f[2]
	root = f[3]
	lab = f[4]
	rk = (org == "watch" ? 0 : 1)
	rel = ""
	wfile = ""
	next
}
/^#FILE\037/ {
	split($0, f, US)
	org = "watchfile"
	root = f[2]
	lab = f[3]
	rk = 0
	rel = ""
	wfile = f[2]
	want[wfile] = lab
	next
}
/^#DIR\037/ {
	split($0, f, US)
	org = "dir"
	root = f[2]
	lab = ""
	rk = 1
	rel = f[2] "/"
	wfile = ""
	next
}
/^-/ {
	sub(/\r$/, "")
	p = pathof($0)
	if (rel != "") p = rel p
	if (p == "" || (p in seen)) next
	seen[p] = 1
	n = p
	sub(/^.*\//, "", n)
	dir = substr(p, 1, length(p) - length(n))
	ln = tolower(n)
	if (p != wfile && (ln ~ /^(wtmp|btmp|utmp|lastlog|faillog|tallylog)/ || ln ~ /\.(journal|journal~|etl|evtx|cab|xml|html|htm|db|sqlite|pid|lock|sock|dat|bin|edb|jrs|chk|jfm|blf|mdb|png|jpg|zip|exe|dll)$/)) next
	by = $5 + 0
	mo = MON[$6]
	d = $7 + 0
	if (!mo) t = 0
	else if ($8 ~ /:/) {
		y = cy
		if (mo > cm || (mo == cm && d > cd + 1)) y--
		t = dfc(y, mo, d) * 86400 + substr($8, 1, 2) * 3600 + substr($8, 4, 2) * 60
	} else t = dfc($8 + 0, mo, d) * 86400
	rotsplit(n)
	if (p == wfile) RK = 0
	if (RK) {
		g = dir RB
		rn[g]++
		rby[g] += by
		nr++
		rg[nr] = g
		rl[nr] = p US by US t US RC
	} else {
		g = p
		live[g] = 1
		lby[g] = by
		lt[g] = t
		lmts[g] = $6 " " $7 " " $8
	}
	if (!(g in gorg) || !RK) {
		gorg[g] = org
		groot[g] = root
		glab[g] = lab
		grk[g] = rk
	}
}
END {
	for (g in want)
		if (!(g in gorg)) {
			gorg[g] = "watchfile"
			groot[g] = g
			glab[g] = want[g]
			grk[g] = 0
		}
	for (g in gorg) {
		if (only != "" && g != only) continue
		printf "f%s%d%s%s%s0%s%s%s%s%s%s%s%d%s%d%s%s%s%d%s%d\n", US, grk[g], US, g, US, US, gorg[g], US, groot[g], US, glab[g], US, ((g in live) ? lby[g] : -1), US, lt[g], US, lmts[g], US, rn[g], US, rby[g]
	}
	for (i = 1; i <= nr; i++) {
		g = rg[i]
		if (only != "" && g != only) continue
		printf "f%s%d%s%s%s1%s%s\n", US, grk[g], US, g, US, US, rl[i]
	}
}
AWK

# --- Config files (parsed line by line; never sourced, never executed) ---------
# watch.conf: one `path|label` per line (label optional), # comments. A path is
# a log file or a folder of logs; ~ is expanded.
load_watch() { # -> W_PATH / W_LABEL / W_LINE; W_BAD = "line N: why" for refused lines
	local line p lab n=0 i dup
	W_PATH=() W_LABEL=() W_LINE=() W_BAD=()
	[[ -r $WATCH_FILE ]] || return 0
	while IFS= read -r line || [[ -n $line ]]; do
		n=$((n + 1))
		line=${line%$'\r'}
		lg_trim p "${line//$'\t'/ }"
		[[ -z $p || $p == \#* ]] && continue
		if [[ $p == *[[:cntrl:]]* ]]; then
			W_BAD+=("line $n: control characters")
			continue
		fi
		lab=""
		if [[ $p == *"|"* ]]; then
			lg_trim lab "${p#*|}"
			lg_trim p "${p%%|*}"
		fi
		lg_unwin "$p"
		p=$UW
		[[ $p == */ && $p != / ]] && p=${p%/}
		if [[ $p != /* ]]; then
			W_BAD+=("line $n: not an absolute path")
			continue
		fi
		if ((${#lab} > 40)) || [[ $lab == *"|"* ]]; then
			W_BAD+=("line $n: the label is too long or holds a |")
			continue
		fi
		dup=0
		for ((i = 0; i < ${#W_PATH[@]}; i++)); do [[ ${W_PATH[$i]} == "$p" ]] && dup=1; done
		if ((dup)); then
			W_BAD+=("line $n: listed twice")
			continue
		fi
		W_PATH+=("$p")
		W_LABEL+=("$lab")
		W_LINE+=("$line")
	done <"$WATCH_FILE"
	return 0
}

lg_key_ok() { # key : 0 when it names a source the feeders understand
	local id=${1#*:}
	local re_u='^[A-Za-z0-9@:._\\-]+$' re_d='^[A-Za-z0-9][A-Za-z0-9_.-]*$' re_e='^[A-Za-z0-9][A-Za-z0-9 /_.-]*$'
	case $1 in
	file:/*) [[ $id != *[\;\|]* ]] ;;
	journal: | oslog:) return 0 ;;
	journal:*) [[ $id =~ $re_u ]] ;;
	docker:*) [[ $id =~ $re_d ]] ;;
	event:*) [[ $id =~ $re_e ]] ;;
	*) return 1 ;;
	esac
}

# searches.conf: name|sources|mode|window|severity|threshold|pattern
#   name       letters, digits, . _ - (at most 40)
#   sources    ;-separated keys: file:/path  journal:  journal:UNIT
#              docker:NAME  event:CHANNEL  oslog:
#   mode       text | text-cs | regex | regex-cs   (-cs = case-sensitive)
#   window     30m 1h 7d 1w | today | all
#   severity   any debug info notice warn err crit   (this level or worse)
#   threshold  --check exits 1 when the count is above it
#   pattern    the rest of the line (may hold |); empty = every line
lg_sq_parse() { # line -> P_NAME P_SRC P_MODE P_WIN P_SEV P_THR P_PAT; 1 + P_BAD when invalid
	local rest k re_n='^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$' re_w='^[0-9]{1,6}[mhdw]$' re_t='^[0-9]{1,9}$'
	P_BAD="" P_NAME="" P_SRC="" P_MODE="" P_WIN="" P_SEV="" P_THR="" P_PAT=""
	if [[ $1 == *[[:cntrl:]]* ]]; then
		P_BAD="control characters"
		return 1
	fi
	IFS='|' read -r P_NAME P_SRC P_MODE P_WIN P_SEV P_THR P_PAT <<EOF
$1
EOF
	[[ $P_NAME =~ $re_n ]] || {
		P_BAD="bad name"
		P_NAME=${P_NAME:0:40}
		return 1
	}
	[[ -n $P_SRC ]] || {
		P_BAD="no sources"
		return 1
	}
	rest=$P_SRC
	while [[ -n $rest ]]; do
		k=${rest%%;*}
		if [[ $k == "$rest" ]]; then rest=""; else rest=${rest#*;}; fi
		lg_key_ok "$k" || {
			P_BAD="bad source \"$k\""
			return 1
		}
	done
	case $P_MODE in text | text-cs | regex | regex-cs) ;; *)
		P_BAD="mode must be text, text-cs, regex or regex-cs"
		return 1
		;;
	esac
	case $P_WIN in all | today) ;; *)
		[[ $P_WIN =~ $re_w ]] || {
			P_BAD="window must be like 30m, 1h, 7d, today or all"
			return 1
		}
		;;
	esac
	[[ -n $P_SEV ]] && lg_floor "$P_SEV" || {
		P_BAD="severity must be any, debug, info, notice, warn, err or crit"
		return 1
	}
	[[ $P_THR =~ $re_t ]] || {
		P_BAD="threshold must be a number"
		return 1
	}
	if [[ $P_MODE == regex* && -n $P_PAT ]]; then
		[[ "" =~ $P_PAT ]] 2>/dev/null
		if (($? == 2)); then
			P_BAD="the pattern is not a valid regular expression"
			return 1
		fi
	fi
	return 0
}

load_searches() { # searches.conf -> Q_*; a bad line stays listed (Q_BAD), never run
	local line t n=0 i dup
	local -a old_n=("${Q_NAME[@]}") old_l=("${Q_LAST[@]}")
	Q_NAME=() Q_SRC=() Q_MODE=() Q_WIN=() Q_SEV=() Q_THR=() Q_PAT=() Q_BAD=() Q_LINE=() Q_LAST=()
	[[ -r $SEARCH_FILE ]] || return 0
	while IFS= read -r line || [[ -n $line ]]; do
		n=$((n + 1))
		line=${line%$'\r'}
		lg_trim t "$line"
		[[ -z $t || $t == \#* ]] && continue
		lg_sq_parse "$line"
		if [[ -z $P_BAD ]]; then
			dup=0
			for ((i = 0; i < ${#Q_NAME[@]}; i++)); do [[ ${Q_NAME[$i]} == "$P_NAME" && -z ${Q_BAD[$i]} ]] && dup=1; done
			((dup)) && P_BAD="the name is used twice"
		fi
		[[ -n $P_BAD && -z $P_NAME ]] && P_NAME="line $n"
		Q_NAME+=("$P_NAME")
		Q_SRC+=("$P_SRC")
		Q_MODE+=("$P_MODE")
		Q_WIN+=("$P_WIN")
		Q_SEV+=("$P_SEV")
		Q_THR+=("$P_THR")
		Q_PAT+=("$P_PAT")
		Q_BAD+=("${P_BAD:+line $n: $P_BAD}")
		Q_LINE+=("$line")
		t=""
		for ((i = 0; i < ${#old_n[@]}; i++)); do [[ ${old_n[$i]} == "$P_NAME" ]] && t=${old_l[$i]}; done
		Q_LAST+=("$t")
	done <"$SEARCH_FILE"
	return 0
}

# --- Feeding lines to the parser ------------------------------------------------
lg_mark() { # idx name mode cut force : the marker line in front of a source's lines
	printf '\n\001%s\037%s\037%s\037%s\037%s\037%s\n' "$LG_NONCE" "$1" "$2" "$3" "$4" "$5"
}

lg_catv() { # file -> CATV, the command that prints it (unpacking by suffix)
	case $1 in
	*.gz | *.Z) CATV=(gzip -dc -- "$1") ;;
	*.bz2) CATV=(bzip2 -dc -- "$1") ;;
	*.xz) CATV=(xz -dc -- "$1") ;;
	*.zst) CATV=(zstd -dc -- "$1") ;;
	*) CATV=(cat -- "$1") ;;
	esac
}

lg_rd() { # file cmd... : run cmd; through sudo when the file is unreadable and LG_ELEV says so
	local f=$1
	shift
	if [[ -r $f ]]; then
		"$@"
	elif [[ $LG_ELEV == n ]]; then
		sudo -n "$@"
	elif [[ $LG_ELEV == p ]]; then
		sudo "$@"
	else
		return 1
	fi
}

lg_sibs() { # live path -> SIB_P / SIB_BY / SIB_T / SIB_C, its rotated siblings, oldest first
	local p=$1 d=${1%/*} tag rk g one a b c e
	SIB_P=() SIB_BY=() SIB_T=() SIB_C=()
	[[ -d $d ]] || return 0
	while IFS=$US read -r tag rk g one a b c e; do
		[[ $one == 1 ]] || continue
		SIB_P+=("$a")
		SIB_BY+=("$b")
		SIB_T+=("$c")
		SIB_C+=("$e")
	done < <({
		printf '#DIR%s%s\n' "$US" "$d"
		lg_rd "$d" env LC_ALL=C ls -lnL -- "$d"
	} 2>/dev/null | LC_ALL=C awk -v cy="$CY" -v cm="$CM" -v cd="$CD" -v only="$p" "$LG_LS_AWK" | LC_ALL=C sort -t "$US" -k7,7n)
	return 0
}

F_SINCE=0 F_UNTIL=0 F_FLOOR=9 F_PAT="" F_RE=0 F_CI=1
FS_KEYS=() FS_NAMES=()

lg_feed() { # key ord name : one source's lines behind a marker (find / count / export)
	local key=$1 n=$2 nm=$3 kind=${1%%:*} id=${1#*:} i e1 e2 force="" q="" lv=""
	local -a cmd
	e1=$((F_SINCE - TZOFF * 60)) e2=$((F_UNTIL - TZOFF * 60))
	case $kind in
	file)
		lg_sibs "$id"
		for ((i = 0; i < ${#SIB_P[@]}; i++)); do
			# A sibling last written before the window holds nothing of it
			# (a day of slack: old files only carry a date).
			((F_SINCE > 0 && SIB_T[i] < F_SINCE - 86400)) && continue
			lg_mark "$n" "$nm" t 0 ""
			lg_catv "${SIB_P[$i]}"
			lg_rd "${SIB_P[$i]}" "${CATV[@]}"
		done
		if [[ -f $id ]]; then
			lg_mark "$n" "$nm" t 0 ""
			lg_rd "$id" cat -- "$id"
		fi
		;;
	journal)
		cmd=(journalctl --no-pager -q -o short-iso)
		[[ -n $id ]] && cmd+=(-u "$id")
		((F_SINCE > 0)) && cmd+=(--since "@$e1")
		((F_UNTIL > 0)) && cmd+=(--until "@$e2")
		if ((F_FLOOR <= 7)); then
			cmd+=(-p "$F_FLOOR")
			force=p
		fi
		lg_mark "$n" "$nm" t 0 "$force"
		if [[ $LG_ELEV == n ]]; then
			lg_cap journal-find sudo -n "${cmd[@]}"
		else
			lg_cap journal-find "${cmd[@]}"
		fi
		;;
	docker)
		cmd=(logs --timestamps)
		((F_SINCE > 0)) && cmd+=(--since "$e1")
		((F_UNTIL > 0)) && cmd+=(--until "$e2")
		lg_mark "$n" "$nm" t 0 ""
		lg_cap "docker-logs-$id" ut_tmo 120 dk "${cmd[@]}" "$id" 2>&1
		;;
	event)
		((F_SINCE > 0)) && q="TimeCreated[timediff(@SystemTime) <= $(((NOWL - F_SINCE) * 1000))]"
		case $F_FLOOR in
		2) lv="Level=1" ;;
		3) lv="(Level=1 or Level=2)" ;;
		4) lv="(Level=1 or Level=2 or Level=3)" ;;
		esac
		[[ -n $lv ]] && q="${q:+$q and }$lv"
		[[ -n ${EV_AFTER:-} ]] && q="${q:+$q and }EventRecordID>$EV_AFTER" # follow_events: only what is new
		[[ -n ${EV_BEFORE:-} ]] && q="${q:+$q and }EventRecordID<$EV_BEFORE"
		cmd=(wevtutil qe "$id" /f:RenderedXml "/c:${LOGS_EVENT_MAX:-5000}" "/rd:${EV_NEWEST:-true}")
		[[ -n $q ]] && cmd+=("/q:*[System[$q]]")
		lg_mark "$n" "$nm" w 0 ""
		lg_cap "wevt-qe-$id" nt_nopc "${cmd[@]}"
		;;
	oslog)
		# The unified log has no "everything": without a window, the last hour.
		i=60
		((F_SINCE > 0)) && i=$(((NOWL - F_SINCE) / 60 + 1))
		cmd=(log show --style compact --last "${i}m")
		if ((F_FLOOR <= 3)); then
			cmd+=(--predicate 'messageType == error OR messageType == fault')
			force=p
		fi
		lg_mark "$n" "$nm" t 0 "$force"
		lg_cap oslog-show ut_tmo 180 "${cmd[@]}"
		;;
	esac
	return 0
}

lg_find_run() { # op out sum : FS_KEYS / FS_NAMES through the parser with the F_* filters
	local op=$1 out=$2 sum=$3 i multi=0
	((${#FS_KEYS[@]} > 1)) && multi=1
	LG_NONCE="$RANDOM$RANDOM$RANDOM"
	{
		for ((i = 0; i < ${#FS_KEYS[@]}; i++)); do lg_feed "${FS_KEYS[$i]}" "$i" "${FS_NAMES[$i]}"; done
	} 2>/dev/null | LG_NONCE=$LG_NONCE LG_PAT=$F_PAT LG_MAP="" LC_ALL=C awk -v op="$op" -v now="$NOWL" -v tzm="$TZOFF" \
		-v cy="$CY" -v cm="$CM" -v cd="$CD" -v since="$F_SINCE" -v until="$F_UNTIL" -v floor="$F_FLOOR" \
		-v re="$F_RE" -v ci="$F_CI" -v multi="$multi" -v sum="$sum" -v ridf="${LG_RIDF:-}" "$LG_AWK" >"$out"
}

lg_keys_split() { # "k1;k2" -> FS_KEYS and FS_NAMES (a short name per key)
	local rest=$1 k
	FS_KEYS=() FS_NAMES=()
	while [[ -n $rest ]]; do
		k=${rest%%;*}
		if [[ $k == "$rest" ]]; then rest=""; else rest=${rest#*;}; fi
		[[ -n $k ]] || continue
		FS_KEYS+=("$k")
		case $k in
		file:*) FS_NAMES+=("${k##*/}") ;;
		journal:) FS_NAMES+=("journal") ;;
		oslog:) FS_NAMES+=("unified log") ;;
		*) FS_NAMES+=("${k#*:}") ;;
		esac
	done
}

lg_key_usable() { # key : 0 when its lines can be fetched here and now
	case $1 in
	file:*) [[ -r ${1#file:} ]] || { [[ $LG_ELEV == n ]] && sudo -n true 2>/dev/null; } ;;
	journal:*) lg_has journalctl ;;
	docker:*) lg_has docker ;;
	event:*) lg_has wevtutil ;;
	oslog:) lg_has log ;;
	*) return 1 ;;
	esac
}

lg_mode_set() { # saved-search mode -> F_RE / F_CI
	F_RE=0 F_CI=1
	case $1 in regex*) F_RE=1 ;; esac
	case $1 in *-cs) F_CI=0 ;; esac
}

# --check [NAME]: count the saved searches without a terminal. One line each:
#   NAME: N matches in WINDOW (threshold T) ok|OVER
# Exit 1 when a count is over its threshold; else 2 for an unknown name or a
# bad line, 3 when a search had no usable source, 0 when all is well.
lg_check() { # [name] -> the exit status
	local want=${1:-} i k rc=0 over=0 bad=0 nosrc=0 hit=0 cnt und ns ok
	lg_bk
	load_searches
	if ((${#Q_NAME[@]} == 0)); then
		printf 'logs: no saved searches in %s\n' "$SEARCH_FILE" >&2
		return 2
	fi
	lg_now
	for ((i = 0; i < ${#Q_NAME[@]}; i++)); do
		[[ -n $want && ${Q_NAME[$i]} != "$want" ]] && continue
		hit=1
		if [[ -n ${Q_BAD[$i]} ]]; then
			printf '%s: bad line, not run (%s)\n' "${Q_NAME[$i]}" "${Q_BAD[$i]}"
			bad=1
			continue
		fi
		lg_window "${Q_WIN[$i]}" || {
			printf '%s: bad window\n' "${Q_NAME[$i]}"
			bad=1
			continue
		}
		F_SINCE=$W_SINCE F_UNTIL=$W_UNTIL
		lg_floor "${Q_SEV[$i]}"
		F_FLOOR=$FL
		F_PAT=${Q_PAT[$i]}
		lg_mode_set "${Q_MODE[$i]}"
		lg_keys_split "${Q_SRC[$i]}"
		ok=0
		for k in "${FS_KEYS[@]}"; do lg_key_usable "$k" && ok=1; done
		if ((! ok)); then
			printf '%s: no usable source (%s)\n' "${Q_NAME[$i]}" "${Q_SRC[$i]}"
			nosrc=1
			continue
		fi
		cnt=0 und=0 ns=0
		read -r cnt und ns <<EOF
$(lg_find_run count /dev/stdout "")
EOF
		case $cnt in "" | *[!0-9]*) cnt=0 ;; esac
		if ((cnt > Q_THR[i])); then
			over=1
			printf '%s: %s matches in %s (threshold %s) OVER\n' "${Q_NAME[$i]}" "$cnt" "${Q_WIN[$i]}" "${Q_THR[$i]}"
		else
			printf '%s: %s matches in %s (threshold %s) ok\n' "${Q_NAME[$i]}" "$cnt" "${Q_WIN[$i]}" "${Q_THR[$i]}"
		fi
	done
	if ((! hit)); then
		printf 'logs: no saved search named "%s" in %s\n' "$want" "$SEARCH_FILE" >&2
		return 2
	fi
	((over)) && return 1
	((bad)) && return 2
	((nosrc)) && return 3
	return 0
}

# --- Background scan ------------------------------------------------------------
# Finds every source. Output lines (fields separated by \037):
#   f|…                    files and their rotated siblings (see LG_LS_AWK)
#   j|unit|bytes           journald: "" = the whole journal (bytes = disk usage)
#   d|name|id|state|image|driver|max-size|max-file|log path|bytes
#   w|channel|enabled|max bytes|mode|file bytes|records|last write|ok/denied
#   m|name                 the macOS unified log
#   o|i1 i2 …              source indices by size, largest first
#   g|conf|patterns|freq|rotate|compress|size|maxage|dateext   logrotate stanza
#   u|usage|SystemMaxUse|SystemKeepFree|MaxRetentionSec|Storage   journald
#   b|backend|now|tz|journal state|journal note|docker state
CHANNELS=()
lg_channels() { # -> CHANNELS (Windows event log channels to list)
	local rest=${LOGS_CHANNELS:-Application,System,Security,Setup} c
	CHANNELS=()
	while [[ -n $rest ]]; do
		c=${rest%%,*}
		if [[ $c == "$rest" ]]; then rest=""; else rest=${rest#*,}; fi
		lg_trim c "$c"
		[[ -n $c && $c != *[!A-Za-z0-9\ /_.-]* ]] && CHANNELS+=("$c")
	done
}

lg_roots() { # -> ROOTS, the folders scanned for log files
	local rest d
	ROOTS=()
	if [[ -n ${LOGS_DIRS+x} ]]; then
		rest=$LOGS_DIRS
		while [[ -n $rest ]]; do
			d=${rest%%:*}
			if [[ $d == "$rest" ]]; then rest=""; else rest=${rest#*:}; fi
			# C:/x on Windows: the drive letter is not a list separator.
			if [[ $BK == windows && $d == [A-Za-z] && $rest == [\\/]* ]]; then
				d="$d:${rest%%:*}"
				if [[ $rest == *:* ]]; then rest=${rest#*:}; else rest=""; fi
			fi
			[[ -n $d ]] || continue
			lg_unwin "$d"
			[[ $UW == */ && $UW != / ]] && UW=${UW%/}
			ROOTS+=("$UW")
		done
		return 0
	fi
	case $BK in
	windows)
		if [[ -n ${SYSTEMROOT:-} ]]; then
			lg_unwin "$SYSTEMROOT"
			ROOTS=("$UW/Logs")
		fi
		;;
	macos) ROOTS=(/var/log /Library/Logs "$HOME/Library/Logs") ;;
	*) ROOTS=(/var/log) ;;
	esac
}

lg_tmpdir() { # -> TMPJ, a private folder for a job's side files
	if [[ -n ${BG_DIR:-} && -d ${BG_DIR:-} ]]; then
		TMPJ="$BG_DIR/j$RANDOM$RANDOM"
		mkdir "$TMPJ" 2>/dev/null && return 0
	fi
	TMPJ=$(mktemp -d "${TMPDIR:-/tmp}/logs-tool.XXXXXX" 2>/dev/null)
}

lg_find() { # folder : ls -lnL lines of the files below it (binary journal folders pruned)
	lg_el env LC_ALL=C find "$1" -maxdepth "$LOGS_DEPTH" -name journal -prune -o \( -type f -o -type l \) -exec ls -lnLd {} + 2>/dev/null
}

lg_ls_roots() { # the lister's input: watched entries first, then the roots
	local i d
	for ((i = 0; i < ${#W_PATH[@]}; i++)); do
		d=${W_PATH[$i]}
		if [[ -d $d ]]; then
			printf '#ROOT%s%s%s%s%s%s\n' "$US" watch "$US" "$d" "$US" "${W_LABEL[$i]}"
			lg_find "$d"
		else
			printf '#FILE%s%s%s%s\n' "$US" "$d" "$US" "${W_LABEL[$i]}"
			lg_el env LC_ALL=C ls -lnLd -- "$d" "$d".* "$d"-* 2>/dev/null
		fi
	done
	for d in ${ROOTS[@]+"${ROOTS[@]}"}; do
		[[ -d $d ]] || continue
		printf '#ROOT%s%s%s%s%s\n' "$US" dir "$US" "$d" "$US"
		lg_find "$d"
	done
}

LR_P="" LR_INC=()
LRD_FREQ="" LRD_ROT="" LRD_COMP=0 LRD_SIZE="" LRD_AGE="" LRD_DEXT=0
LRC_FREQ="" LRC_ROT="" LRC_COMP=0 LRC_SIZE="" LRC_AGE="" LRC_DEXT=0
lg_lr_dir() { # directive prefix(LRD = defaults, LRC = this stanza)
	local w1 w2 rest
	lg_trim rest "$1"
	w1=${rest%%[[:space:]]*}
	w2=""
	[[ $rest == *[[:space:]]* ]] && lg_trim w2 "${rest#*[[:space:]]}"
	w2=${w2%%[[:space:]]*}
	case $w1 in
	hourly | daily | weekly | monthly | yearly) printf -v "${2}_FREQ" '%s' "$w1" ;;
	rotate) printf -v "${2}_ROT" '%s' "$w2" ;;
	compress) printf -v "${2}_COMP" '%s' 1 ;;
	nocompress) printf -v "${2}_COMP" '%s' 0 ;;
	size | minsize | maxsize) printf -v "${2}_SIZE" '%s' "$w1 $w2" ;;
	maxage) printf -v "${2}_AGE" '%s' "$w2" ;;
	dateext) printf -v "${2}_DEXT" '%s' 1 ;;
	nodateext) printf -v "${2}_DEXT" '%s' 0 ;;
	esac
}

lg_lr_pats() { # text : its (possibly quoted) path patterns appended to LR_P
	local t=$1 w
	while :; do
		lg_trim t "$t"
		[[ -n $t ]] || break
		if [[ $t == \"* || $t == \'* ]]; then
			w=${t:0:1}
			t=${t:1}
			if [[ $t == *"$w"* ]]; then
				local v=${t%%"$w"*}
				t=${t#*"$w"}
				w=$v
			else
				w=$t
				t=""
			fi
		else
			w=${t%%[[:space:]]*}
			if [[ $w == "$t" ]]; then t=""; else t=${t#*[[:space:]]}; fi
		fi
		[[ -n $w ]] && LR_P+="${LR_P:+$PS}$w"
	done
}

lg_lr_file() { # file main(1 = its loose directives are the defaults) : g lines
	local line st=0 w
	[[ -f $1 && -r $1 ]] || return 0
	LR_P=""
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		[[ $line == *"#"* ]] && line=${line%%#*}
		lg_trim line "$line"
		[[ -z $line ]] && continue
		if ((st == 2)); then
			[[ $line == endscript ]] && st=1
			continue
		fi
		if ((st == 0)); then
			case $line in
			include[[:space:]]*)
				lg_trim w "${line#include}"
				LR_INC+=("$w")
				;;
			*"{"*)
				lg_lr_pats "${line%%\{*}"
				st=1
				LRC_FREQ=$LRD_FREQ LRC_ROT=$LRD_ROT LRC_COMP=$LRD_COMP LRC_SIZE=$LRD_SIZE LRC_AGE=$LRD_AGE LRC_DEXT=$LRD_DEXT
				;;
			/* | \"* | \'* | \~*) lg_lr_pats "$line" ;;
			*) (($2)) && lg_lr_dir "$line" LRD ;;
			esac
			continue
		fi
		case $line in
		"}"*)
			[[ -n $LR_P ]] && printf 'g%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s\n' "$US" "$1" "$US" "${LR_P//|/?}" "$US" "$LRC_FREQ" \
				"$US" "$LRC_ROT" "$US" "$LRC_COMP" "$US" "$LRC_SIZE" "$US" "$LRC_AGE" "$US" "$LRC_DEXT"
			st=0
			LR_P=""
			;;
		postrotate | prerotate | firstaction | lastaction | preremove) st=2 ;;
		*) lg_lr_dir "$line" LRC ;;
		esac
	done <"$1"
}

lg_lr_scan() { # logrotate.conf and the stanza files it includes
	local conf=${LOGS_ROTATE_CONF:-/etc/logrotate.conf} inc f
	LR_INC=()
	LRD_FREQ="" LRD_ROT="" LRD_COMP=0 LRD_SIZE="" LRD_AGE="" LRD_DEXT=0
	lg_lr_file "$conf" 1
	[[ -n ${LOGS_ROTATE_D:-} ]] && LR_INC=("$LOGS_ROTATE_D")
	((${#LR_INC[@]})) || LR_INC=(/etc/logrotate.d)
	for inc in "${LR_INC[@]}"; do
		if [[ -d $inc ]]; then
			for f in "$inc"/*; do
				case $f in *"~" | *.bak | *.dpkg-* | *.disabled | *.rpmsave | *.rpmorig | *.rpmnew | *.swp) continue ;; esac
				lg_lr_file "$f" 0
			done
		else
			lg_lr_file "$inc" 0
		fi
	done
}

lg_jconf() { # journald.conf and its drop-ins (the last value wins) -> JC_*
	local f line k v
	JC_MU="" JC_KF="" JC_RET="" JC_ST=""
	for f in ${LOGS_JOURNALD_CONF:-/etc/systemd/journald.conf /usr/lib/systemd/journald.conf.d/*.conf /etc/systemd/journald.conf.d/*.conf}; do
		[[ -r $f ]] || continue
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			lg_trim line "$line"
			[[ $line == \#* || $line != *=* ]] && continue
			k=${line%%=*} v=${line#*=}
			v=${v//$US/}
			case $k in
			SystemMaxUse) JC_MU=$v ;;
			SystemKeepFree) JC_KF=$v ;;
			MaxRetentionSec) JC_RET=$v ;;
			Storage) JC_ST=$v ;;
			esac
		done <"$f"
	done
}

lg_iso_local() { # 2026-12-11T06:05:37.21Z (UTC) -> IL, local wall-clock seconds (0 when not a stamp)
	local re='^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})'
	IL=0
	[[ $1 =~ $re ]] || return 1
	local h=${BASH_REMATCH[4]} mi=${BASH_REMATCH[5]} s=${BASH_REMATCH[6]}
	dt_civil "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}"
	IL=$((CIV * 86400 + 10#$h * 3600 + 10#$mi * 60 + 10#$s + TZOFF * 60))
}

scan_job() {
	local i n ch line a b c e f g h jst=none jnote="" dst=none use=-1 T ids lp x1 x2 x3 x4 x5
	local re_u='take up ([0-9]+)(\.([0-9]))?[0-9]*([BKMGT])'
	lg_bk
	lg_now
	lg_roots
	lg_channels
	lg_tmpdir || return 1
	T=$TMPJ
	# The slow probes run side by side with the file listing.
	if [[ -z ${LOGS_NO_JOURNAL:-} && $BK == linux ]] && lg_has journalctl; then
		lg_cap journal-units lg_el journalctl -F _SYSTEMD_UNIT >"$T/ju" 2>"$T/jue" &
		lg_cap journal-usage lg_el journalctl --disk-usage >"$T/jd" 2>/dev/null &
	fi
	if [[ -z ${LOGS_NO_DOCKER:-} ]] && lg_has docker; then
		(
			lg_cap docker-ps ut_tmo 40 dk ps -a --no-trunc --format '{{.Names}}|{{.ID}}|{{.State}}|{{.Image}}' >"$T/dp" 2>"$T/dpe" || exit 0
			ids=""
			while IFS='|' read -r a b c e; do [[ -n $b && $b != *[!0-9a-f]* ]] && ids+=" $b"; done <"$T/dp"
			# shellcheck disable=SC2086
			[[ -n $ids ]] && lg_cap docker-inspect ut_tmo 40 dk inspect --format \
				'{{.Id}}|{{.HostConfig.LogConfig.Type}}|{{index .HostConfig.LogConfig.Config "max-size"}}|{{index .HostConfig.LogConfig.Config "max-file"}}|{{.LogPath}}' \
				$ids >"$T/di" 2>/dev/null
		) &
	fi
	if [[ $BK == windows ]] && lg_has wevtutil; then
		n=0
		for ch in ${CHANNELS[@]+"${CHANNELS[@]}"}; do
			lg_cap "wevt-gl-$ch" nt_nopc wevtutil gl "$ch" >"$T/wg.$n" 2>/dev/null &
			lg_cap "wevt-gli-$ch" nt_nopc wevtutil gli "$ch" >"$T/wi.$n" 2>/dev/null &
			n=$((n + 1))
		done
	fi
	lg_ls_roots | LC_ALL=C awk -v cy="$CY" -v cm="$CM" -v cd="$CD" -v only="" "$LG_LS_AWK" | LC_ALL=C sort >"$T/src"
	wait

	# Determinate progress: one step per source. The listing is done, so the
	# file count is known; the rest is counted from the probe output. Runs
	# only while a busy bar is up (prog_begin in start_scan set BUSY_PFILE);
	# --list pays nothing for it.
	if [[ -n ${BUSY_PFILE:-} ]]; then
		local pgfc=0 pgx=0 pgn
		pgfc=$(LC_ALL=C awk -F "$US" '$1 == "f" && $4 == 0 { n++ } END { print n + 0 }' "$T/src" 2>/dev/null)
		case $pgfc in "" | *[!0-9]*) pgfc=0 ;; esac
		if [[ -s $T/ju ]] || { [[ -s $T/jd ]] && [[ $(<"$T/jd") =~ $re_u ]]; }; then
			pgx=1
			if [[ -s $T/ju ]]; then
				pgn=$(LC_ALL=C awk 'NF && !seen[$0]++ { n++ } END { print n + 0 }' "$T/ju" 2>/dev/null)
				case $pgn in "" | *[!0-9]*) pgn=0 ;; esac
				((pgn > 400)) && pgn=400
				pgx=$((pgx + pgn))
			fi
		fi
		if [[ -e $T/dp ]]; then
			pgn=$(LC_ALL=C awk -F '|' '$1 != "" && $2 != "" { n++ } END { print n + 0 }' "$T/dp" 2>/dev/null)
			case $pgn in "" | *[!0-9]*) pgn=0 ;; esac
			pgx=$((pgx + pgn))
		fi
		if [[ $BK == windows ]]; then
			pgn=0
			for ch in ${CHANNELS[@]+"${CHANNELS[@]}"}; do
				[[ -s $T/wg.$pgn ]] && pgx=$((pgx + 1))
				pgn=$((pgn + 1))
			done
		fi
		[[ $BK == macos ]] && lg_has log && pgx=$((pgx + 1))
		prog_total $((pgfc + pgx))
		for ((i = 0; i < pgfc; i++)); do prog_step; done
	fi

	# journald: the whole journal, then one source per unit it holds.
	# A journal exists when it reports its disk usage or names a unit (entries
	# written without a unit field, e.g. by systemd-cat, name none).
	if [[ -s $T/jd ]] && [[ $(<"$T/jd") =~ $re_u ]]; then jst=ok; fi
	if [[ -s $T/ju || $jst == ok ]]; then
		jst=ok
		if [[ -r $T/jd ]] && [[ $(<"$T/jd") =~ $re_u ]]; then
			use=$((10#${BASH_REMATCH[1]} * 10 + 10#${BASH_REMATCH[3]:-0}))
			case ${BASH_REMATCH[4]} in
			B) use=$((use / 10)) ;;
			K) use=$((use * 1024 / 10)) ;;
			M) use=$((use * 1048576 / 10)) ;;
			G) use=$((use * 1073741824 / 10 + 53687091)) ;;
			T) use=$((use * 1099511627776 / 10)) ;;
			esac
		fi
		printf 'j%s%s%s\n' "$US" "$US" "$use" >>"$T/src"
		prog_step
		[[ -e $T/ju ]] || : >"$T/ju"
		LC_ALL=C sort -u "$T/ju" >"$T/jus"
		n=0
		while IFS= read -r line; do
			line=${line%$'\r'}
			[[ -n $line && $line != *[[:cntrl:]]* ]] || continue
			printf 'j%s%s%s0\n' "$US" "$line" "$US" >>"$T/src"
			prog_step
			n=$((n + 1))
			((n >= 400)) && break
		done <"$T/jus"
		[[ -s $T/jue && $(<"$T/jue") == *"not seeing messages"* ]] && jnote=limited
	elif [[ -e $T/ju ]]; then
		jst=empty
		[[ -s $T/jue ]] && IFS= read -r jnote <"$T/jue"
		jnote=${jnote//$US/ }
	fi

	# docker: one source per container.
	if [[ -e $T/dp ]]; then
		if [[ -s $T/dp ]]; then
			dst=ok
			while IFS='|' read -r a b c e; do
				e=${e%$'\r'}
				[[ -n $a && -n $b ]] || continue
				f="" g="" h="" lp="" i=-1
				if [[ -r $T/di ]]; then
					while IFS='|' read -r x1 x2 x3 x4 x5; do
						[[ $x1 == "$b" ]] || continue
						f=$x2 g=$x3 h=$x4 lp=${x5%$'\r'}
						break
					done <"$T/di"
				fi
				[[ -n $lp && -r $lp ]] && i=$(wc -c <"$lp" 2>/dev/null) && i=${i//[!0-9]/}
				printf 'd%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s\n' "$US" "$a" "$US" "${b:0:12}" "$US" "$c" "$US" "$e" "$US" "$f" \
					"$US" "$g" "$US" "$h" "$US" "$lp" "$US" "${i:--1}" >>"$T/src"
				prog_step
			done <"$T/dp"
		elif [[ -s $T/dpe ]]; then
			dst=down
		else
			dst=ok
		fi
	fi

	# Windows event log channels.
	if [[ $BK == windows ]]; then
		n=0
		for ch in ${CHANNELS[@]+"${CHANNELS[@]}"}; do
			a="" b="" c="" e="" f="" g=0 h=denied
			if [[ -s $T/wg.$n ]]; then
				while IFS= read -r line; do
					line=${line%$'\r'}
					lg_trim line "$line"
					case $line in
					"enabled: "*) a=${line#*: } ;;
					"maxSize: "*) b=${line#*: } ;;
					"retention: "*) c=${line#*: } ;;
					"autoBackup: "*) [[ ${line#*: } == true ]] && c=archive ;;
					esac
				done <"$T/wg.$n"
				case $c in true) c="keep (no overwrite)" ;; false) c="overwrite oldest" ;; esac
				if [[ -s $T/wi.$n ]]; then
					while IFS= read -r line; do
						line=${line%$'\r'}
						case $line in
						"fileSize: "*) e=${line#*: } h=ok ;;
						"numberOfLogRecords: "*) f=${line#*: } ;;
						"lastWriteTime: "*)
							lg_iso_local "${line#*: }"
							g=$IL
							;;
						esac
					done <"$T/wi.$n"
				fi
				printf 'w%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s\n' "$US" "$ch" "$US" "$a" "$US" "$b" "$US" "$c" "$US" "$e" "$US" "$f" "$US" "$g" "$US" "$h" >>"$T/src"
				prog_step
			fi
			n=$((n + 1))
		done
	fi

	if [[ $BK == macos ]] && lg_has log; then
		printf 'm%sunified log\n' "$US" >>"$T/src"
		prog_step
	fi

	printf '%s\n' "$(<"$T/src")"
	# The size order for the SPACE sheet (sorting is a job for sort, not the UI).
	LC_ALL=C awk -F "$US" 'BEGIN { i = 0 }
		$1 == "f" && $4 == 1 { next }
		{
			z = 0
			if ($1 == "f") z = ($8 > 0 ? $8 : 0) + $12
			else if ($1 == "j") z = ($3 > 0 ? $3 : 0)
			else if ($1 == "d") z = ($10 > 0 ? $10 : 0)
			else if ($1 == "w") z = $6 + 0
			printf "%.0f %d\n", z, i++
		}' "$T/src" | LC_ALL=C sort -k1,1nr -k2,2n >"$T/ord"
	line=""
	while read -r a b; do line+="$b "; done <"$T/ord"
	printf 'o%s%s\n' "$US" "$line"
	if [[ $BK != windows ]]; then
		lg_lr_scan
		if [[ $jst == ok ]]; then
			lg_jconf
			printf 'u%s%s%s%s%s%s%s%s%s%s\n' "$US" "$use" "$US" "$JC_MU" "$US" "$JC_KF" "$US" "$JC_RET" "$US" "$JC_ST"
		fi
	fi
	printf 'b%s%s%s%s%s%s%s%s%s%s%s%s\n' "$US" "$BK" "$US" "$NOWL" "$US" "$TZOFF" "$US" "$jst" "$US" "$jnote" "$US" "$dst"
	rm -rf -- "$T" 2>/dev/null
	return 0
}

src_add() { # kind id name : a new source at index NSRC with empty fields
	local n=$NSRC
	S_KIND[n]=$1 S_ID[n]=$2 S_NAME[n]=$3 S_KEY[n]="$1:$2"
	S_ORG[n]="" S_ROOT[n]="" S_LABEL[n]="" S_BY[n]=-1 S_MT[n]=0 S_MTS[n]="" S_RN[n]=0 S_RBY[n]=0 S_ROT[n]=""
	S_RD[n]=1 S_ST[n]="" S_P1[n]="" S_P2[n]="" S_P3[n]="" S_P4[n]="" S_P5[n]="" S_LR[n]=""
	S_E1[n]="" S_W1[n]="" S_E24[n]="" S_W24[n]="" S_EFL[n]="" S_LN[n]="" S_L24[n]="" S_HE[n]="" S_HW[n]=""
	NSRC=$((n + 1))
}

scan_apply() { # stdin: scan_job output -> S_*, G_*, J_*; 1 when the job said nothing
	local tag a b c d e f g h i j k l got=0 n nm
	S_KIND=() S_ID=() S_NAME=() S_KEY=() S_ORG=() S_ROOT=() S_LABEL=() S_BY=() S_MT=() S_MTS=()
	S_RN=() S_RBY=() S_ROT=() S_RD=() S_ST=() S_P1=() S_P2=() S_P3=() S_P4=() S_P5=() S_LR=()
	S_E1=() S_W1=() S_E24=() S_W24=() S_EFL=() S_LN=() S_L24=() S_HE=() S_HW=()
	SP_ORD=() NSRC=0
	G_FILE=() G_PATS=() G_FREQ=() G_ROT=() G_COMP=() G_SIZE=() G_AGE=() G_DEXT=()
	J_STATE=none J_NOTE="" J_USE=-1 J_MAXUSE="" J_KEEP="" J_RET="" J_STORE="" D_STATE=none
	while IFS=$US read -r tag a b c d e f g h i j k l; do
		case $tag in
		f)
			if [[ $c == 0 ]]; then
				# a rank · b live path · d org · e root · f label · g bytes · h mtime · i ls date · j/k rotated
				nm=${b##*/}
				case $d in
				watchfile) [[ -n $f ]] && nm=$f ;;
				*) [[ $b == "$e"/* ]] && nm=${b#"$e"/} ;;
				esac
				n=$NSRC
				src_add file "$b" "$nm"
				S_ORG[n]=$d S_ROOT[n]=$e S_LABEL[n]=$f S_BY[n]=$g S_MT[n]=$h S_MTS[n]=$i S_RN[n]=${j:-0} S_RBY[n]=${k:-0}
				if [[ $g == -1 ]]; then
					S_RD[n]=0
					((${j:-0} > 0)) && S_RD[n]=1
				elif [[ ! -r $b ]]; then
					S_RD[n]=0
				fi
			elif ((NSRC > 0)) && [[ ${S_ID[NSRC - 1]} == "$b" ]]; then
				# d path · e bytes · f mtime · g compressed
				S_ROT[NSRC - 1]+="${e}${US}${f}${US}${g}${US}${d}"$'\n'
			fi
			;;
		j)
			n=$NSRC
			src_add journal "$a" "${a:-journal (all units)}"
			S_BY[n]=${b:--1}
			[[ -n $a ]] && S_BY[n]=-1
			;;
		d)
			n=$NSRC
			src_add docker "$a" "$a"
			S_ST[n]=$c S_P1[n]=$d S_P2[n]=$e S_P3[n]=$f S_P4[n]=$g S_P5[n]=$h S_BY[n]=${i:--1}
			;;
		w)
			n=$NSRC
			src_add event "$a" "$a"
			S_P1[n]=$b S_P2[n]=$c S_P3[n]=$d S_BY[n]=${e:--1} S_P4[n]=$f S_MT[n]=${g:-0} S_P5[n]=$h
			[[ $h == ok ]] || S_RD[n]=0
			;;
		m) src_add oslog "" "$a" ;;
		o)
			read -r -a SP_ORD <<EOF
$a
EOF
			;;
		g)
			G_FILE+=("$a")
			G_PATS+=("$b")
			G_FREQ+=("$c")
			G_ROT+=("$d")
			G_COMP+=("${e:-0}")
			G_SIZE+=("$f")
			G_AGE+=("$g")
			G_DEXT+=("${h:-0}")
			;;
		u) J_USE=${a:--1} J_MAXUSE=$b J_KEEP=$c J_RET=$d J_STORE=$e ;;
		b)
			BK=$a SCAN_NOW=${b:-0} TZOFF=${c:-0} J_STATE=$d J_NOTE=$e D_STATE=$f
			got=1
			;;
		esac
	done
	((got)) || return 1
	return 0
}

# --- Background error scan ------------------------------------------------------
# One pass over the last LOGS_SCAN_MB of every readable file (plus a sibling
# rotated within the day), `journalctl -p warning` of the last 24 h as JSON,
# `docker logs --since 24h` per running container and the warning-or-worse
# events of each channel, all through one awk; output sorted so the most
# repeated message comes first (C and T lines, see LG_AWK).
# Several files behind their markers (LG_BM, one per line, in argument order).
LG_CAT_AWK='BEGIN { split(ENVIRON["LG_BM"], M, "\n"); k = 0 }
FNR == 1 { while (k < ARGC && ARGV[++k] != FILENAME) ; print ""; print M[k] }
{ print }'

errs_job() {
	local i n=0 pgd=0 T map="" cut rot rt line a b c d bm=""
	local -a bf=()
	lg_now
	lg_tmpdir || return 1
	T=$TMPJ
	LG_NONCE="$RANDOM$RANDOM$RANDOM"
	for ((i = 0; i < NSRC; i++)); do
		case ${S_KIND[$i]} in
		journal)
			if [[ -n ${S_ID[$i]} ]]; then
				map+="${S_ID[$i]}${US}${i}"$'\n'
				prog_step
			else
				pgd=$((pgd + 1))
				{
					lg_mark "$i" journal j 0 ""
					lg_cap journal-json lg_el journalctl -p warning --since "24 hours ago" -o json --no-pager -q -n "${LOGS_JOURNAL_MAX:-20000}"
				} >"$T/s.$i" 2>/dev/null &
			fi
			;;
		docker)
			[[ ${S_ST[$i]} == running ]] || {
				prog_step
				continue
			}
			((n >= 16)) && {
				prog_step
				continue
			}
			n=$((n + 1)) pgd=$((pgd + 1))
			{
				lg_mark "$i" "${S_NAME[$i]}" t 0 ""
				lg_cap "docker-logs-${S_ID[$i]}" ut_tmo 30 dk logs --since 24h --timestamps --tail 20000 "${S_ID[$i]}" 2>&1
			} >"$T/s.$i" 2>/dev/null &
			;;
		event)
			[[ ${S_P5[$i]} == ok ]] || {
				prog_step
				continue
			}
			pgd=$((pgd + 1))
			{
				lg_mark "$i" "${S_NAME[$i]}" w 0 ""
				lg_cap "wevt-qe-${S_ID[$i]}" nt_nopc wevtutil qe "${S_ID[$i]}" \
					"/q:*[System[(Level=1 or Level=2 or Level=3) and TimeCreated[timediff(@SystemTime) <= 86400000]]]" \
					/f:RenderedXml "/c:${LOGS_EVENT_MAX:-5000}" /rd:true
			} >"$T/s.$i" 2>/dev/null &
			;;
		oslog)
			pgd=$((pgd + 1))
			{
				lg_mark "$i" "${S_NAME[$i]}" t 0 3
				lg_cap oslog-errors ut_tmo 60 log show --last 1h --style compact --predicate 'messageType == error OR messageType == fault'
			} >"$T/s.$i" 2>/dev/null &
			;;
		esac
	done
	wait
	# The launched non-file sources ran in parallel; count them in bulk now
	# (skipped and map-only ones already stepped above).
	for ((i = 0; i < pgd; i++)); do prog_step; done
	{
		for ((i = 0; i < NSRC; i++)); do
			if [[ ${S_KIND[$i]} != file ]]; then
				[[ -r $T/s.$i ]] && cat "$T/s.$i"
				continue
			fi
			[[ ${S_BY[$i]} == -1 ]] && {
				prog_step
				continue
			}
			[[ -r ${S_ID[$i]} ]] || ((SUDO_SCAN)) || {
				prog_step
				continue
			}
			# The newest sibling when it was rotated within the day.
			rot="" rt=0
			if [[ -n ${S_ROT[$i]} ]]; then
				while IFS=$US read -r a b c d; do
					[[ -n $d ]] && ((b > rt)) && rt=$b rot=$d
				done <<EOF
${S_ROT[$i]}
EOF
				((rt < NOWL - 86400)) && rot=""
			fi
			if [[ -n $rot ]] && { [[ -r $rot ]] || ((SUDO_SCAN)); }; then
				lg_mark "$i" "${S_NAME[$i]}" t 1 ""
				lg_catv "$rot"
				lg_el "${CATV[@]}" 2>/dev/null | tail -c "$SCAN_MAX"
			fi
			cut=0
			((S_BY[i] > SCAN_MAX)) && cut=1
			if ((! cut)) && [[ -r ${S_ID[$i]} ]]; then
				# Small readable files go through one process for all of them
				# (a fork per file is about a second on a busy Windows host).
				printf -v a '\001%s\037%s\037%s\037t\0370\037' "$LG_NONCE" "$i" "${S_NAME[$i]}"
				if ((S_BY[i] == 0)); then
					printf '\n%s\n' "$a"
					prog_step
					continue
				fi
				bf+=("${S_ID[$i]}")
				bm+="$a"$'\n'
				if ((${#bf[@]} >= 150)); then
					LG_BM=$bm LC_ALL=C awk "$LG_CAT_AWK" "${bf[@]}"
					bf=() bm=""
				fi
				prog_step
				continue
			fi
			lg_mark "$i" "${S_NAME[$i]}" t "$cut" ""
			lg_el tail -c "$SCAN_MAX" "${S_ID[$i]}"
			prog_step
		done
		((${#bf[@]})) && LG_BM=$bm LC_ALL=C awk "$LG_CAT_AWK" "${bf[@]}"
	} 2>/dev/null | LG_NONCE=$LG_NONCE LG_PAT="" LG_MAP=$map LC_ALL=C awk -v op=scan -v now="$NOWL" -v tzm="$TZOFF" \
		-v cy="$CY" -v cm="$CM" -v cd="$CD" "$LG_AWK" | LC_ALL=C sort -t "$US" -k1,1 -k2,2nr
	rm -rf -- "$T" 2>/dev/null
	return 0
}

errs_apply() { # stdin: errs_job output -> S_E1 … S_HW and T_*
	local tag a b c d e f g h i j n=0 k
	T_CNT=() T_SRC=() T_LVL=() T_C1=() T_FIRST=() T_LAST=() T_MSG=() T_EX1=() T_EX2=()
	for ((k = 0; k < NSRC; k++)); do S_E1[k]="" S_W1[k]="" S_E24[k]="" S_W24[k]="" S_EFL[k]="" S_LN[k]="" S_L24[k]="" S_HE[k]="" S_HW[k]=""; done
	while IFS=$US read -r tag a b c d e f g h i j; do
		case $tag in
		C)
			case $a in "" | *[!0-9]*) continue ;; esac
			((a < NSRC)) || continue
			S_E1[a]=$b S_W1[a]=$c S_E24[a]=$d S_W24[a]=$e S_EFL[a]=$f S_LN[a]=$g
			S_L24[a]=$h S_HE[a]=$i S_HW[a]=$j
			;;
		T)
			((n < 300)) || continue
			case $b in "" | *[!0-9]*) continue ;; esac
			((b < NSRC)) || continue
			T_CNT+=("$a")
			T_SRC+=("$b")
			T_LVL+=("$c")
			T_C1+=("$d")
			T_FIRST+=("$e")
			T_LAST+=("$f")
			T_MSG+=("$g")
			T_EX1+=("$h")
			T_EX2+=("$i")
			n=$((n + 1))
			;;
		esac
	done
	return 0
}

# --- Non-interactive tables (work without lib/tui.sh) ---------------------------
lg_cell() { # var text width : left-aligned, cut to width (ASCII tables only)
	local _t=${2//[[:cntrl:]]/?}
	((${#_t} > $3)) && _t="${_t:0:$(($3 - 1))}~"
	printf -v "$1" '%-*s' "$3" "$_t"
}

print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i ok=0 lv
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'logs: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	lg_bk
	lg_roots
	load_watch
	load_searches
	scan_apply <<EOF
$(scan_job)
EOF
	((NSRC)) && errs_apply <<EOF
$(errs_job)
EOF
	js_open logs
	js_val journald "$J_STATE" docker "$D_STATE"
	js_table sources
	for ((i = 0; i < NSRC; i++)); do
		((S_RD[i])) && ok=$((ok + 1))
		js_row name "${S_NAME[$i]}" kind "${S_KIND[$i]}" readable? "$((S_RD[i] ? 1 : 0))" size_bytes# "${S_BY[$i]}" \
			rotated# "${S_RN[$i]}" rotated_bytes# "${S_RBY[$i]}" errors_1h# "${S_E1[$i]:-}" warnings_1h# "${S_W1[$i]:-}" \
			errors_24h# "${S_E24[$i]:-}"
	done
	js_table top_messages
	for ((i = 0; i < ${#T_CNT[@]}; i++)); do
		lv=warning
		[[ ${T_LVL[$i]} == e ]] && lv=error
		js_row count# "${T_CNT[$i]}" level "$lv" source "${S_NAME[${T_SRC[$i]}]}" message "${T_MSG[$i]}"
	done
	js_table searches
	for ((i = 0; i < ${#Q_NAME[@]}; i++)); do
		js_row name "${Q_NAME[$i]}" window "${Q_WIN[$i]}" severity "${Q_SEV[$i]}" threshold# "${Q_THR[$i]}" \
			pattern "${Q_PAT[$i]}" problem "${Q_BAD[$i]}"
	done
	js_close
}

print_plain() {
	local i n sz rot lw e1 w1 e24 nm kd ok=0 t ag
	lg_bk
	lg_roots
	load_watch
	load_searches
	scan_apply <<EOF
$(scan_job)
EOF
	printf '\n  %s %s\n' "LOGS MANAGER" "$TOOLBOX_VERSION"
	if ((NSRC == 0)); then
		printf '  no log source found (folders: %s)\n\n' "${ROOTS[*]:-none}"
		return 1
	fi
	errs_apply <<EOF
$(errs_job)
EOF
	printf '  %s sources · journald %s · docker %s\n' "$NSRC" "$J_STATE" "$D_STATE"
	printf '\n  SOURCES (%s)\n' "$NSRC"
	printf '  %-7s %-40s %8s %-10s %-13s %6s %6s %7s\n' KIND NAME SIZE ROTATED LAST_WRITE ERR_1H WARN_1H ERR_24H
	for ((i = 0; i < NSRC; i++)); do
		lg_cell nm "${S_NAME[$i]}" 40
		lg_hum sz "${S_BY[$i]}"
		rot="-"
		if ((S_RN[i] > 0)); then
			lg_hum rot "${S_RBY[$i]}"
			rot="${S_RN[$i]}x $rot"
		fi
		lw=${S_MTS[$i]:--}
		if [[ ${S_KIND[$i]} == event ]] && ((S_MT[i] > 0)); then
			lg_age ag $((SCAN_NOW - S_MT[i]))
			lw="$ag ago"
		fi
		e1=${S_E1[$i]:--} w1=${S_W1[$i]:--} e24=${S_E24[$i]:--}
		if ((! S_RD[i])); then
			e1="no access" w1="" e24=""
		else
			ok=$((ok + 1))
		fi
		printf '  %-7s %s %8s %-10s %-13s %6s %6s %7s\n' "${S_KIND[$i]}" "$nm" "$sz" "$rot" "$lw" "$e1" "$w1" "$e24"
	done
	if ((${#T_CNT[@]})); then
		printf '\n  TOP MESSAGES (errors and warnings of the last 24 h, numbers collapsed)\n'
		printf '  %7s %-4s %-24s %s\n' COUNT LVL SOURCE MESSAGE
		for ((i = 0; i < ${#T_CNT[@]} && i < 15; i++)); do
			lg_cell nm "${S_NAME[${T_SRC[$i]}]}" 24
			kd=warn
			[[ ${T_LVL[$i]} == e ]] && kd=err
			t=${T_MSG[$i]}
			((${#t} > 100)) && t="${t:0:99}~"
			printf '  %7s %-4s %s %s\n' "${T_CNT[$i]}" "$kd" "$nm" "$t"
		done
	fi
	if ((${#G_FILE[@]})); then
		printf '\n  LOGROTATE (%s stanzas)\n' "${#G_FILE[@]}"
		printf '  %-9s %-6s %-8s %s\n' FREQ KEEP COMPRESS PATTERNS
		for ((i = 0; i < ${#G_FILE[@]}; i++)); do
			kd=no
			((G_COMP[i])) && kd=yes
			printf '  %-9s %-6s %-8s %s\n' "${G_FREQ[$i]:--}" "${G_ROT[$i]:--}" "$kd" "${G_PATS[$i]//$PS/ }"
		done
	fi
	if [[ $J_STATE == ok ]]; then
		lg_hum sz "$J_USE"
		printf '\n  JOURNALD  usage %s · SystemMaxUse %s · MaxRetentionSec %s\n' "$sz" "${J_MAXUSE:-default}" "${J_RET:-default}"
	fi
	if ((${#Q_NAME[@]})); then
		printf '\n  SAVED SEARCHES (%s) — run with --check NAME\n' "${#Q_NAME[@]}"
		printf '  %-24s %-8s %-8s %-9s %s\n' NAME WINDOW SEVERITY THRESHOLD PATTERN
		for ((i = 0; i < ${#Q_NAME[@]}; i++)); do
			lg_cell nm "${Q_NAME[$i]}" 24
			if [[ -n ${Q_BAD[$i]} ]]; then
				printf '  %s bad line, never run: %s\n' "$nm" "${Q_BAD[$i]}"
			else
				printf '  %s %-8s %-8s %-9s %s\n' "$nm" "${Q_WIN[$i]}" "${Q_SEV[$i]}" "${Q_THR[$i]}" "${Q_PAT[$i]//[[:cntrl:]]/?}"
			fi
		done
	fi
	for t in ${W_BAD[@]+"${W_BAD[@]}"}; do printf '\n  watch.conf %s (skipped)' "$t"; done
	((${#W_BAD[@]})) && printf '\n'
	printf '\n  %s\n\n' "Run ./cli.sh logs in a terminal for the interactive UI."
	((ok > 0)) || return 1
	return 0
}

usage() { # header lines 5-20 without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		((n > 20)) && break
		[[ $l == \#* ]] && l=${l#\#} l=${l# }
		printf '%s\n' "$l"
	done <"$SELF"
}

# ============================================================================
#  The TUI (needs lib/tui.sh; everything above works without it)
# ============================================================================
# --- Job control ----------------------------------------------------------------
SG_WATCH=() SG_FILE=() SG_JOUR=() SG_DOCK=() SG_EVT=() SG_OS=()
src_groups() { # the sources of each kind, for the grouped SOURCES list
	local i
	SG_WATCH=() SG_FILE=() SG_JOUR=() SG_DOCK=() SG_EVT=() SG_OS=()
	for ((i = 0; i < NSRC; i++)); do
		case ${S_KIND[$i]} in
		file) if [[ ${S_ORG[$i]} == watch* ]]; then SG_WATCH+=("$i"); else SG_FILE+=("$i"); fi ;;
		journal) SG_JOUR+=("$i") ;;
		docker) SG_DOCK+=("$i") ;;
		event) SG_EVT+=("$i") ;;
		oslog) SG_OS+=("$i") ;;
		esac
	done
}

start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="finding log sources…"
	JOB=scan
	DIRTY=0
	RESUME=""
	load_watch
	load_searches
	prog_end
	prog_begin
	((UI_ACTIVE)) && render # paint before forking: a fork alone is ~250 ms on Windows
	bg_start scan_job && return 0
	JOB=""
	scan_apply <<EOF
$(scan_job)
EOF
	prog_end
	LOADED=1
	src_groups
	build_list
}

start_errs() { # count errors and warnings of every source (background)
	if ((NSRC == 0)); then
		ERR_STATE=done
		return 0
	fi
	BUSY_MSG="counting errors…"
	JOB=errs
	ERR_STATE=pending
	prog_end
	prog_begin "$NSRC"
	bg_start errs_job && return 0
	JOB=""
	ERR_STATE=""
	prog_end
}

count_job() { # saved search index : its match count ("count undated sources")
	local q=$1
	lg_now
	lg_window "${Q_WIN[$q]}" || return 1
	F_SINCE=$W_SINCE F_UNTIL=$W_UNTIL
	lg_floor "${Q_SEV[$q]}" || return 1
	F_FLOOR=$FL
	F_PAT=${Q_PAT[$q]}
	lg_mode_set "${Q_MODE[$q]}"
	lg_keys_split "${Q_SRC[$q]}"
	lg_find_run count /dev/stdout ""
}

count_apply() { # BG_OUT of count_job -> the row's count and a toast
	local cnt="" und ns q=$COUNT_QI
	read -r cnt und ns <"$BG_OUT"
	case $cnt in "" | *[!0-9]*)
		toast "✖ ${Q_NAME[$q]:-search}: the count failed" "$RE"
		return
		;;
	esac
	Q_LAST[q]=$cnt
	if ((cnt > ${Q_THR[$q]:-0})); then
		toast "✖ ${Q_NAME[$q]}: $cnt matches in ${Q_WIN[$q]} — over the threshold of ${Q_THR[$q]}" "$RE"
	else
		toast "✔ ${Q_NAME[$q]}: $cnt matches in ${Q_WIN[$q]} (threshold ${Q_THR[$q]})" "$GR"
	fi
}

job_collect() { # apply a finished job's result; 0 when the screen changed
	bg_busy || return 1
	local rc=0 j
	bg_poll || rc=$?
	((rc == 1)) && return 1
	j=$JOB
	JOB=""
	prog_end
	case $j in
	scan)
		LOADED=1
		if ((rc == 0)) && scan_apply <"$BG_OUT"; then
			src_groups
			build_list
			[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
			start_errs
		else
			src_groups
			build_list
			toast "could not read the log sources — press r to retry" "$RE"
		fi
		;;
	errs)
		if ((rc == 0)); then
			errs_apply <"$BG_OUT"
			ERR_STATE=done
		else
			ERR_STATE=""
			toast "the error count failed — r on ERRORS tries again" "$RE"
		fi
		build_list
		;;
	count)
		if ((rc == 0)); then count_apply; else toast "✖ the count failed" "$RE"; fi
		build_list
		;;
	act)
		if ((rc == 0)); then act_apply; else toast "✖ action failed" "$RE"; fi
		start_scan
		;;
	esac
	return 0
}

# --- Lists ------------------------------------------------------------------
cnt_short() { # var n : 999, 1.2k, 15k, 1.2M
	local _n=$2
	if ((_n < 1000)); then
		printf -v "$1" '%s' "$_n"
	elif ((_n < 10000)); then
		printf -v "$1" '%s.%sk' "$((_n / 1000))" "$(((_n % 1000) / 100))"
	elif ((_n < 1000000)); then
		printf -v "$1" '%sk' "$((_n / 1000))"
	else
		printf -v "$1" '%s.%sM' "$((_n / 1000000))" "$(((_n % 1000000) / 100000))"
	fi
}

lg_n() { # var n word : "1 error", "3 errors"
	if [[ $2 == 1 ]]; then printf -v "$1" '%s %s' "$2" "$3"; else printf -v "$1" '%s %ss' "$2" "$3"; fi
}

src_code() { # source index -> SC (dot code) and SW (the state in words)
	local i=$1 e1=${S_E1[$1]:-0} w1=${S_W1[$1]:-0} e24=${S_E24[$1]:-0} w24=${S_W24[$1]:-0}
	SC=g SW="quiet"
	if ((! S_RD[i])); then
		SC=d SW="no access"
		[[ ${S_KIND[$i]} == file && ${S_BY[$i]} == -1 ]] && SW="missing"
		return
	fi
	if [[ ${S_KIND[$i]} == docker && ${S_ST[$i]} != running ]]; then
		SC=d SW=${S_ST[$i]:-stopped}
		return
	fi
	if [[ -z ${S_E1[$i]} ]]; then
		SW="not counted"
		[[ $ERR_STATE == pending ]] && SW="counting…"
		[[ ${S_KIND[$i]} == file && ${S_BY[$i]} == -1 ]] && SC=d SW="rotated files only"
		return
	fi
	if ((e1 > 0)); then
		lg_n SW "$e1" error
		SC=r SW+=" in the last hour"
	elif ((w1 > 0)); then
		lg_n SW "$w1" warning
		SC=y SW+=" in the last hour"
	elif ((e24 > 0)); then
		lg_n SW "$e24" error
		SC=y SW+=" in the last 24 h"
	elif ((w24 > 0)); then
		lg_n SW "$w24" warning
		SW+=" in the last 24 h"
	fi
}

src_row() { # source index : its SOURCES row
	local i=$1 st aux="" n
	case ${S_KIND[$i]} in
	file)
		if [[ ${S_BY[$i]} == -1 ]]; then
			st=missing
			((S_RN[i] > 0)) && st="rotated"
		elif ((! S_RD[i])); then
			st="no access"
		else
			lg_hum st "${S_BY[$i]}"
		fi
		;;
	journal)
		st=unit
		[[ -z ${S_ID[$i]} ]] && lg_hum st "${S_BY[$i]}"
		;;
	docker) st=${S_ST[$i]:--} ;;
	event)
		if ((S_RD[i])); then lg_hum st "${S_BY[$i]}"; else st="no access"; fi
		;;
	*) st=live ;;
	esac
	src_code "$i"
	if [[ -n ${S_E1[$i]} ]]; then
		if ((S_E1[i] > 0)); then
			cnt_short n "${S_E1[$i]}"
			aux="$n err"
			((${#aux} > 7)) && aux="${n} e"
		elif ((S_W1[i] > 0)); then
			cnt_short n "${S_W1[$i]}"
			aux="$n wrn"
			((${#aux} > 7)) && aux="${n} w"
		else
			aux="-"
		fi
	elif [[ $ERR_STATE == pending ]] && ((S_RD[i])); then
		aux="…"
	fi
	add_row "$i" "${S_NAME[$i]}" "$st" "$SC" "$aux" "${S_NAME[$i]} ${S_ID[$i]} ${S_KIND[$i]} ${S_LABEL[$i]} ${S_ST[$i]}"
}

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(SOURCE SIZE "LAST 1H" "ERR 24H:7:r" "WARN 24H:8:r" WRITTEN:7:r OLD:4:r LABEL:14 PATH:50) ;;
	1) COLH=("SOURCE / MESSAGE" COUNT LAST SOURCE:20 "FIRST SEEN:10:r" "ERR 1H:6:r" "WARN 1H:7:r") ;;
	2) COLH=(SOURCE TOTAL KIND "LIVE LOG:8:r" ROTATED:7:r "OLD FILES:9:r" LIMIT:12 PATH:50) ;;
	3) COLH=(CHECK RESULT WINDOW LIMIT:6:r MODE:8 SEVERITY:8 PATTERN:36 SOURCES:36) ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1 a="" b="" c="" d=""
	case $SHEET in
	0)
		[[ -n ${S_E24[i]} ]] && cnt_short a "${S_E24[i]}" && cnt_short b "${S_W24[i]}"
		[[ $a == 0 ]] && a=-
		[[ $b == 0 ]] && b=-
		((${S_MT[i]:-0} > 0 && SCAN_NOW >= S_MT[i])) && lg_age c $((SCAN_NOW - S_MT[i]))
		((S_RN[i] > 0)) && d=${S_RN[i]}
		ROWC=("$a" "$b" "$c" "$d" "${S_LABEL[i]}" "${S_ID[i]}")
		;;
	1)
		if ((i < 100000)); then
			cnt_short a "${S_E1[i]}"
			cnt_short b "${S_W1[i]}"
			ROWC=("" "" "$a" "$b")
		else
			i=$((i - 100000))
			((T_FIRST[i] > 0 && SCAN_NOW >= T_FIRST[i])) && lg_age a $((SCAN_NOW - T_FIRST[i])) && a+=" ago"
			ROWC=("${S_NAME[${T_SRC[i]}]}" "$a" "" "")
		fi
		;;
	2)
		[[ ${S_BY[i]} == -1 ]] || lg_hum a "${S_BY[i]}"
		((S_RBY[i] > 0)) && lg_hum b "${S_RBY[i]}"
		[[ ${S_KIND[i]} == docker ]] && c=${S_P3[i]:-none}
		[[ ${S_KIND[i]} == journal ]] && c=$J_MAXUSE
		ROWA=${S_KIND[i]}
		((S_RN[i] > 0)) && d=${S_RN[i]}
		ROWC=("$a" "$b" "$d" "$c" "${S_ID[i]}")
		;;
	3)
		[[ -z ${Q_BAD[i]} ]] || return 0
		ROWC=("${Q_THR[i]}" "${Q_MODE[i]}" "${Q_SEV[i]}" "${Q_PAT[i]}" "${Q_SRC[i]//;/, }")
		;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	NHEAD=0
	local i k t st code aux n tot nocase=0
	CNT=("$NSRC" "${#T_CNT[@]}" "" "${#Q_NAME[@]}")
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	case $SHEET in
	0)
		add_head WATCHED
		for i in ${SG_WATCH[@]+"${SG_WATCH[@]}"}; do src_row "$i"; done
		add_head_end
		add_head FILES
		for i in ${SG_FILE[@]+"${SG_FILE[@]}"}; do src_row "$i"; done
		add_head_end
		add_head JOURNAL
		for i in ${SG_JOUR[@]+"${SG_JOUR[@]}"}; do src_row "$i"; done
		add_head_end
		add_head DOCKER
		for i in ${SG_DOCK[@]+"${SG_DOCK[@]}"}; do src_row "$i"; done
		add_head_end
		add_head "EVENT LOG"
		for i in ${SG_EVT[@]+"${SG_EVT[@]}"}; do src_row "$i"; done
		add_head_end
		add_head "UNIFIED LOG"
		for i in ${SG_OS[@]+"${SG_OS[@]}"}; do src_row "$i"; done
		add_head_end
		;;
	1)
		add_head "BY SOURCE"
		for ((i = 0; i < NSRC; i++)); do
			[[ -n ${S_E24[$i]} ]] || continue
			((S_E24[i] + S_W24[i] > 0)) || continue
			if ((S_E24[i] > 0)); then
				cnt_short n "${S_E24[$i]}"
				st="$n err" code=y
				((S_E1[i] > 0)) && code=r
			else
				cnt_short n "${S_W24[$i]}"
				st="$n warn" code=y
			fi
			aux="-"
			if ((S_E1[i] + S_W1[i] > 0)); then
				cnt_short n $((S_E1[i] + S_W1[i]))
				aux="1h $n"
			fi
			add_row "$i" "${S_NAME[$i]}" "$st" "$code" "$aux" "${S_NAME[$i]} ${S_KIND[$i]}"
		done
		add_head_end
		add_head "TOP MESSAGES"
		for ((t = 0; t < ${#T_CNT[@]}; t++)); do
			cnt_short n "${T_CNT[$t]}"
			code=y
			[[ ${T_LVL[$t]} == e ]] && code=r
			aux="-"
			((T_LAST[t] > 0)) && lg_age aux $((SCAN_NOW - T_LAST[t]))
			add_row $((100000 + t)) "${T_MSG[$t]}" "${n}x" "$code" "$aux" "${T_MSG[$t]} ${S_NAME[${T_SRC[$t]}]}"
		done
		add_head_end
		;;
	2)
		for i in ${SP_ORD[@]+"${SP_ORD[@]}"}; do
			((i < NSRC)) || continue
			tot=${S_BY[$i]}
			((tot < 0)) && tot=0
			tot=$((tot + S_RBY[i]))
			aux=""
			case ${S_KIND[$i]} in
			file) ((S_RN[i] > 0)) && aux="x${S_RN[$i]}" ;;
			journal)
				[[ -n ${S_ID[$i]} ]] && continue
				aux=jrnl
				;;
			docker) aux=${S_P2[$i]%%-*} ;;
			event) aux=evtx ;;
			*) continue ;;
			esac
			lg_hum st "$tot"
			code=g
			((tot == 0)) && code=d
			((tot >= LOGS_BIG_MB * 1048576)) && code=y
			((tot >= 1073741824)) && code=r
			if [[ ${S_KIND[$i]} == docker ]]; then
				[[ ${S_BY[$i]} == -1 ]] && st="?" code=d
				[[ ${S_P2[$i]} == json-file && -z ${S_P3[$i]} ]] && code=y
			fi
			add_row "$i" "${S_NAME[$i]}" "$st" "$code" "$aux" "${S_NAME[$i]} ${S_ID[$i]} ${S_KIND[$i]}"
		done
		;;
	3)
		for ((i = 0; i < ${#Q_NAME[@]}; i++)); do
			if [[ -n ${Q_BAD[$i]} ]]; then
				st="bad line" code=r
			elif [[ -n ${Q_LAST[$i]} ]]; then
				cnt_short n "${Q_LAST[$i]}"
				st="$n hits" code=g
				((Q_LAST[i] == 1)) && st="1 hit"
				((Q_LAST[i] > Q_THR[i])) && code=r
			else
				st="-" code=d
			fi
			add_row "$i" "${Q_NAME[$i]}" "$st" "$code" "${Q_WIN[$i]}" "${Q_NAME[$i]} ${Q_PAT[$i]} ${Q_SRC[$i]}"
		done
		;;
	esac
	((nocase)) && shopt -u nocasematch
	COUNT=${#F_IDX[@]}
	list_sort
	if ((COUNT == 0)); then
		SEL=0
		OFF=0
	else
		((SEL >= COUNT)) && SEL=$((COUNT - 1))
		((SEL < 0)) && SEL=0
	fi
	return 0
}

item_key() { # sheet index -> IK (marks: sources only)
	IK=""
	[[ $1 == 0 ]] && IK=${S_KEY[$2]:-}
	IK=${IK// /$'\035'}
}

# --- Rendering (fork-free) --------------------------------------------------
prim_label() { # -> PRIM, what Enter does for the selection
	PRIM=view
	if ! sel_gi; then
		PRIM=refresh
		((SHEET == 3)) && PRIM="new search"
		return
	fi
	case $SHEET in
	1) if ((GI >= 100000)); then PRIM=examples; else PRIM="its errors"; fi ;;
	2) PRIM=details ;;
	3) PRIM=run ;;
	esac
}

lr_of() { # source index -> LRI, the logrotate stanza covering it; 1 when none
	local p=${S_ID[$1]} g rest pat
	LRI=-1
	[[ ${S_KIND[$1]} == file ]] || return 1
	for ((g = 0; g < ${#G_FILE[@]}; g++)); do
		rest=${G_PATS[$g]}
		while [[ -n $rest ]]; do
			pat=${rest%%"$PS"*}
			if [[ $pat == "$rest" ]]; then rest=""; else rest=${rest#*"$PS"}; fi
			# shellcheck disable=SC2053
			if [[ $p == $pat ]]; then
				LRI=$g
				return 0
			fi
		done
	done
	return 1
}

lr_text() { # stanza index -> LRT, e.g. "weekly · keep 4 · compress"
	local g=$1
	LRT=${G_FREQ[$g]:-as run}
	[[ -n ${G_ROT[$g]} ]] && LRT+=" · keep ${G_ROT[$g]}"
	((G_COMP[g])) && LRT+=" · compress"
	[[ -n ${G_SIZE[$g]} ]] && LRT+=" · ${G_SIZE[$g]}"
	[[ -n ${G_AGE[$g]} ]] && LRT+=" · maxage ${G_AGE[$g]}"
}

det_when() { # label local-seconds text : "text · 3h ago"
	local ag
	if ((${2:-0} > 0 && SCAN_NOW >= $2)); then
		lg_age ag $((SCAN_NOW - $2))
		det_field "$1" "${3:+$3 · }$ag ago"
	else
		det_field "$1" "${3:--}"
	fi
}

lg_rot_bars() { # source index : the live file and its rotated copies on one scale (accent = live)
	local i=$1 r=${S_ROT[$1]} ln by c p n=0 more=0 hm
	local -a bars=()
	lg_hum hm "${S_BY[$i]}"
	by=${S_BY[$i]}
	((by < 0)) && by=0
	bars+=("${S_NAME[$i]//|//}|$by|$hm|a")
	while [[ -n $r ]]; do
		ln=${r%%$'\n'*}
		if [[ $ln == "$r" ]]; then r=""; else r=${r#*$'\n'}; fi
		[[ -n $ln ]] || continue
		by=${ln%%"$US"*}
		p=${ln##*"$US"}
		c=${ln#*"$US"}
		c=${c#*"$US"}
		c=${c%%"$US"*}
		[[ $by =~ ^[0-9]+$ ]] || by=0
		if ((n >= 11)); then
			more=$((more + 1))
			continue
		fi
		lg_hum hm "$by"
		[[ $c == 1 ]] && hm+=" gz"
		p=${p##*/}
		bars+=("${p//|//}|$by|$hm|c")
		n=$((n + 1))
	done
	((n)) || return 0
	det_sub "live and rotated"
	det_bars 0 "${bars[@]}"
	((more)) && det_field "" "(+$more more)"
	return 0
}

lg_space_bars() { # source index : the largest sources (live + rotated), the selection in accent
	local i=$1 k n=0 in=0 tot hm code
	local -a ord=() bars=()
	for k in ${SP_ORD[@]+"${SP_ORD[@]}"}; do
		((k < NSRC)) || continue
		((n < 6)) || break
		ord+=("$k")
		((k == i)) && in=1
		n=$((n + 1))
	done
	((n > 1)) || return 0
	((in)) || ord[n - 1]=$i
	for k in "${ord[@]}"; do
		tot=${S_BY[$k]}
		((tot < 0)) && tot=0
		tot=$((tot + S_RBY[k]))
		lg_hum hm "$tot"
		code=c
		((k == i)) && code=a
		bars+=("${S_NAME[$k]//|//}|$tot|$hm|$code")
	done
	det_sub "largest sources"
	det_bars 0 "${bars[@]}"
}

det_errs() { # source index : the error rows of a detail pane
	local i=$1 hm hw
	if [[ -n ${S_E1[$i]} ]]; then
		det_sub "errors and warnings"
		lg_n hm "${S_E1[$i]}" error
		lg_n hw "${S_W1[$i]}" warning
		det_field "last 1h" "$hm · $hw"
		lg_n hm "${S_E24[$i]}" error
		lg_n hw "${S_W24[$i]}" warning
		det_field "last 24h" "$hm · $hw"
		if [[ ${S_KIND[$i]} == file ]] && ((S_BY[i] > SCAN_MAX)); then
			lg_hum hm "$SCAN_MAX"
			det_field "" "(the last $hm were read)"
		fi
		[[ ${S_EFL[$i]} == *u* ]] && det_field "" "(lines without a time count as 24h)"
		# Per hour of the last day (oldest left), each on its own scale.
		if [[ -n ${S_HE[$i]} ]]; then
			det_spark_row "errors/h" "S_HE[$i]" "${S_E1[$i]}" 0
			det_spark_row "warn/h" "S_HW[$i]" "${S_W1[$i]}" 0
		fi
		# The day's lines by level, when the source sends more than problems.
		local o=$((${S_L24[$i]:-0} - S_E24[i] - S_W24[i]))
		if ((o > 0)); then
			det_stack "by level" "error|${S_E24[$i]}|r" "warning|${S_W24[$i]}|y" "other|$o|d"
		fi
	elif ((S_RD[i])); then
		if [[ $ERR_STATE == pending ]]; then det_field errors "counting…"; else det_field errors "not counted"; fi
	fi
}

det_source() { # source index [space-sheet view]
	local i=$1 sp=${2:-0} hm tot k act=""
	((SHEET == 1)) && act="its errors and warnings (24 h)"
	((sp)) && act="details"
	det_head "${S_NAME[$i]}"
	src_code "$i"
	det_state "$SC" "$SW"
	case ${S_KIND[$i]} in
	file)
		case ${S_ORG[$i]} in
		watchfile) det_field kind "log file · watched${S_LABEL[$i]:+ as ${S_LABEL[$i]}}" ;;
		watch) det_field kind "log file · in a watched folder${S_LABEL[$i]:+ (${S_LABEL[$i]})}" ;;
		*) det_field kind "log file" ;;
		esac
		det_long path "${S_ID[$i]}" 2
		lg_hum hm "${S_BY[$i]}"
		det_field size "$hm"
		if ((S_RN[i] > 0)); then
			lg_hum hm "${S_RBY[$i]}"
			lg_n k "${S_RN[$i]}" file
			det_field rotated "$k · $hm"
		else
			det_field rotated "none"
		fi
		det_when written "${S_MT[$i]}" "${S_MTS[$i]}"
		((S_RN[i] > 0)) && lg_rot_bars "$i"
		if lr_of "$i"; then
			lr_text "$LRI"
			det_field rotation "$LRT"
			det_field "" "${G_FILE[$LRI]}"
		elif [[ $BK != windows ]]; then
			det_field rotation "no logrotate rule covers it"
		fi
		if ((sp)); then lg_space_bars "$i"; else det_errs "$i"; fi
		tot=${S_BY[$i]}
		((tot < 0)) && tot=0
		if ((sp && tot + S_RBY[i] >= LOGS_BIG_MB * 1048576)); then
			if ((LRI < 0)); then
				dl_wrap "$YE" "Large and not rotated: x empties the live file in place, d deletes old rotated files."
			else
				dl_wrap "$DI" "Large: R forces a rotation now, d deletes old rotated files."
			fi
		fi
		cta_mark
		if ((sp)); then
			dl_cta "$SC" "$SW" "the file list"
			dl_keys "x|empty the file" "d|delete old rotated" "z|compress one" "R|force logrotate" "y|copy path"
		else
			dl_cta "$SC" "$SW" "${act:-view (opens at the end)}"
			dl_keys "L|follow" "F|search" "D|export" "v|details" "x|empty" "y|copy path"
		fi
		;;
	journal)
		if [[ -z ${S_ID[$i]} ]]; then
			det_field kind "systemd journal · every unit"
			lg_hum hm "$J_USE"
			det_field "disk use" "$hm"
			det_field "max use" "${J_MAXUSE:-default (10 % of the disk)}"
			[[ -n $J_KEEP ]] && det_field "keep free" "$J_KEEP"
			det_field retention "${J_RET:-not limited by age}"
			[[ -n $J_STORE ]] && det_field storage "$J_STORE"
			[[ $J_NOTE == limited ]] && dl_wrap "$YE" "Only your own entries are visible; S reads the journal as root."
		else
			det_field kind "systemd journal · one unit"
			det_long unit "${S_ID[$i]}" 2
		fi
		if ((sp)); then lg_space_bars "$i"; else det_errs "$i"; fi
		cta_mark
		if ((sp)); then
			dl_cta "$SC" "$SW" "details"
			dl_keys "c|vacuum (time or size)"
		else
			dl_cta "$SC" "$SW" "${act:-view the log, newest lines first}"
			dl_keys "L|follow" "F|search" "D|export" "c|vacuum"
		fi
		;;
	docker)
		det_field kind "docker container · ${S_ST[$i]:-?}"
		det_long image "${S_P1[$i]:--}" 2
		det_field driver "${S_P2[$i]:--}"
		if [[ -n ${S_P3[$i]} ]]; then
			det_field limits "max-size ${S_P3[$i]}${S_P4[$i]:+ · max-file ${S_P4[$i]}}"
		elif [[ ${S_P2[$i]} == json-file ]]; then
			det_field limits "none — the log grows without bound"
		else
			det_field limits "-"
		fi
		if [[ ${S_BY[$i]} == -1 ]]; then
			det_field size "unknown (inside the engine)"
		else
			lg_hum hm "${S_BY[$i]}"
			det_field size "$hm"
		fi
		if ((sp)); then lg_space_bars "$i"; else det_errs "$i"; fi
		((sp)) && [[ ${S_P2[$i]} == json-file && -z ${S_P3[$i]} ]] &&
			dl_wrap "$YE" "Set max-size / max-file in daemon.json or the compose file; the docker tool's x empties container logs."
		cta_mark
		dl_cta "$SC" "$SW" "${act:-view the log, newest lines first}"
		dl_keys "L|follow" "F|search" "D|export" "v|log config"
		;;
	event)
		det_field kind "Windows event log channel"
		det_field enabled "${S_P1[$i]:--}"
		if ((S_RD[i])); then
			lg_hum hm "${S_BY[$i]}"
			k=$hm
			lg_hum hm "${S_P2[$i]}"
			det_field size "$k of $hm"
			det_field records "${S_P4[$i]:--}"
			det_when written "${S_MT[$i]}" ""
		else
			dl_wrap "$YE" "Reading this channel needs an elevated shell (Run as administrator)."
		fi
		det_field "when full" "${S_P3[$i]:--}"
		if ((sp)); then lg_space_bars "$i"; else det_errs "$i"; fi
		cta_mark
		dl_cta "$SC" "$SW" "${act:-view the events, newest first}"
		dl_keys "L|follow" "F|search" "D|export" "v|channel config"
		;;
	*)
		det_field kind "macOS unified log"
		dl_wrap "$TX" "Read with log show; without a window a search covers the last hour."
		if ((sp)); then lg_space_bars "$i"; else det_errs "$i"; fi
		cta_mark
		dl_cta "$SC" "$SW" "${act:-view the log, newest lines first}"
		dl_keys "L|stream" "F|search" "D|export"
		;;
	esac
}

det_msg() { # top-message index
	local t=$1 s=${T_SRC[$1]} code=y lv=warning ag
	[[ ${T_LVL[$t]} == e ]] && code=r lv=error
	det_head "$lv ×${T_CNT[$t]}"
	det_state "$code" "${T_CNT[$t]} times in 24 h · ${T_C1[$t]} in the last hour"
	det_field source "${S_NAME[$s]:-?}"
	if ((T_FIRST[t] > 0)); then
		lg_age ag $((SCAN_NOW - T_FIRST[t]))
		det_field first "$ag ago"
	fi
	if ((T_LAST[t] > 0)); then
		lg_age ag $((SCAN_NOW - T_LAST[t]))
		det_field last "$ag ago"
	fi
	# Its part of the source's errors (or warnings) of the day.
	local all=${S_W24[$s]:-0}
	[[ $code == r ]] && all=${S_E24[$s]:-0}
	if [[ $all =~ ^[0-9]+$ ]] && ((all > 0 && T_CNT[t] <= all)); then
		det_meter_row share $((T_CNT[t] * 100 / all)) "$((T_CNT[t] * 100 / all))% of ${all} ${lv}s" "$code"
	fi
	det_sub "message"
	dl_wrap "$TX" "${T_MSG[$t]}"
	if [[ -n ${T_EX1[$t]} && ${T_EX1[$t]} != "${T_EX2[$t]}" ]]; then
		det_sub "first example"
		det_long "" "${T_EX1[$t]}" 4
	fi
	det_sub "newest example"
	det_long "" "${T_EX2[$t]}" 4
	cta_mark
	dl_cta "$code" "$lv" "examples"
	dl_keys "F|search the source" "L|follow it" "y|copy the message"
}

det_search() { # saved-search index
	local q=$1 code=d st="not run yet"
	det_head "${Q_NAME[$q]}"
	if [[ -n ${Q_BAD[$q]} ]]; then
		det_state r "bad line — never run"
		dl_wrap "$RE" "${Q_BAD[$q]}"
		det_long line "${Q_LINE[$q]}" 3
		cta_mark
		dl_keys "E|edit searches.conf" "d|delete the line"
		return
	fi
	if [[ -n ${Q_LAST[$q]} ]]; then
		code=g st="${Q_LAST[$q]} matches"
		((Q_LAST[q] > Q_THR[q])) && code=r st+=" — over the threshold"
	fi
	det_state "$code" "$st"
	det_long pattern "${Q_PAT[$q]:-(every line)}" 2
	det_field mode "${Q_MODE[$q]}"
	det_field window "${Q_WIN[$q]}"
	det_field severity "${Q_SEV[$q]} or worse"
	det_field threshold "${Q_THR[$q]}"
	# The last count against the threshold (over it from the second mark).
	if [[ ${Q_LAST[$q]} =~ ^[0-9]+$ && ${Q_THR[$q]} =~ ^[0-9]+$ ]] && ((Q_THR[q] > 0)); then
		local qc=g qm=$((Q_THR[q] * 2))
		((Q_LAST[q] > Q_THR[q])) && qc=r
		((Q_LAST[q] > qm)) && qm=${Q_LAST[$q]}
		det_ruler_row "last run" "${Q_LAST[$q]}" $((Q_THR[q] * 8 / 10)) "${Q_THR[$q]}" "$qm" "${Q_LAST[$q]} of ${Q_THR[$q]}" "$qc"
	fi
	det_list sources "${Q_SRC[$q]}" ";"
	det_long check "logs --check ${Q_NAME[$q]}" 2
	cta_mark
	dl_cta "$code" "$st" "run and page the result"
	dl_keys "T|count" "e|edit" "d|delete" "i|new" "E|edit the file"
}

det_empty() {
	if ((! LOADED)); then
		det_head "logs"
		DL+=("${TX}Finding log sources…${R}")
		return
	fi
	if [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		DL+=("${TX}to clear the search.${R}")
		return
	fi
	case $SHEET in
	0)
		DL+=("${DI}no log sources${R}")
		DL+=("")
		dl_wrap "$TX" "Nothing readable in ${ROOTS[*]:-the usual log folders}, no journal, no containers. Add a file or folder of your own."
		DL+=("")
		dl_keys "i|watch a path" "S|scan as root"
		;;
	1)
		if [[ $ERR_STATE == pending ]]; then
			DL+=("${TX}Counting errors and warnings…${R}")
		elif [[ $ERR_STATE == done ]]; then
			DL+=("${GR}●${R}${TX} no errors or warnings in the last 24 h${R}")
		else
			DL+=("${DI}not counted yet${R}")
			DL+=("")
			dl_keys "r|count now"
		fi
		;;
	2) DL+=("${DI}nothing to measure${R}") ;;
	3)
		DL+=("${DI}no saved searches${R}")
		DL+=("")
		dl_wrap "$TX" "A saved search has a name, sources, a pattern, a window and a threshold. logs --check NAME prints the count and exits 1 above the threshold, for cron or monitoring."
		DL+=("")
		dl_keys "i|new search" "F|search first (SOURCES)"
		;;
	esac
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if ! sel_gi; then
		det_empty
		return
	fi
	case $SHEET in
	0) det_source "$GI" ;;
	1) if ((GI >= 100000)); then det_msg $((GI - 100000)); else det_source "$GI"; fi ;;
	2) det_source "$GI" 1 ;;
	3) det_search "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("L|follow" "F|search" "Space|mark" "i|watch" "D|export" "v|details" "x|empty" "d|unwatch" "S|root" "y|copy") ;;
	1) KK=("F|search" "L|follow" "v|details" "y|copy") ;;
	2) KK=("x|empty" "d|del rotated" "c|vacuum" "R|logrotate" "z|compress" "v|details") ;;
	3) KK=("T|count" "i|new" "e|edit" "d|delete" "E|file") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0)
		ST_C="  ${RE}●${R}${DI} errors 1h  ${R}${YE}●${R}${DI} warn / errors 24h  ${R}${GR}●${R}${DI} quiet  ${R}${DI}○ unread${R}"
		ST_P="  ● errors 1h  ● warn / errors 24h  ● quiet  ○ unread"
		;;
	1)
		ST_C="  ${RE}●${R}${DI} error  ${R}${YE}●${R}${DI} warning  ${R}${DI}· 24 h, repeats counted once${R}"
		ST_P="  ● error  ● warning  · 24 h, repeats counted once"
		;;
	2)
		ST_C="  ${RE}●${R}${DI} over 1G  ${R}${YE}●${R}${DI} over ${LOGS_BIG_MB}M / no limit  ${R}${GR}●${R}${DI} fine  ${R}${DI}○ empty${R}"
		ST_P="  ● over 1G  ● over ${LOGS_BIG_MB}M / no limit  ● fine  ○ empty"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} within threshold  ${R}${RE}●${R}${DI} over / bad line  ${R}${DI}○ not run${R}"
		ST_P="  ● within threshold  ● over / bad line  ○ not run"
		;;
	esac
}

sheet_counts() {
	local n=0 i
	for ((i = 0; i < NSRC; i++)); do ((${S_E1[$i]:-0} > 0)) && n=$((n + 1)); done
	CNP="$((COUNT - NHEAD)) shown  ·  ${n} with errors"
}

header_right2() { # cols -> H2 / H2P
	local n=0 i
	if ((! LOADED)); then
		H2P="sources …"
		H2="${DI}${H2P}${R}"
		return
	fi
	for ((i = 0; i < NSRC; i++)); do n=$((n + ${S_E1[$i]:-0})); done
	H2P="${NSRC} sources  ·  "
	H2="${DI}${H2P}${R}"
	if [[ $ERR_STATE != done ]]; then
		H2P+="errors …"
		H2+="${DI}errors …${R}"
	elif ((n > 0)); then
		H2P+="${n} errors / 1h"
		H2+="${RE}${n} errors / 1h${R}"
	else
		H2P+="no errors / 1h"
		H2+="${GR}no errors / 1h${R}"
	fi
	if ((SUDO_SCAN)); then
		H2P+="  ·  as root"
		H2+="${DI}  ·  ${R}${YE}as root${R}"
	fi
}

empty_msg() {
	if ((! LOADED)); then
		EMSG="finding log sources…"
	elif [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	else
		case $SHEET in
		0) EMSG="no log sources — i watches a file or folder" ;;
		1) if [[ $ERR_STATE == done ]]; then EMSG="no errors or warnings in the last 24 h"; elif [[ $ERR_STATE == pending ]]; then EMSG="counting errors…"; else EMSG="not counted yet — r counts"; fi ;;
		3) EMSG="no saved searches — i adds one" ;;
		*) EMSG="nothing here" ;;
		esac
	fi
}

on_return() { # after term_close: pick up changes, restart what was interrupted
	load_searches
	if ((DIRTY)) || [[ $RESUME == scan ]] || ((! LOADED)); then
		start_scan
		return
	fi
	if [[ $RESUME == errs || $ERR_STATE == pending ]]; then
		RESUME=""
		start_errs
	fi
	RESUME=""
	build_list
}

cmd_label() { # cmd... -> SHOWN, as the user would type it (sudo when it applies)
	local pre="" w
	case $1 in
	as_root)
		pre=${SUDO:+sudo }
		shift
		;;
	w_root | r_root)
		if [[ $1 == w_root ]] && writable "$2"; then
			:
		elif [[ $1 == r_root && -r $2 ]]; then
			:
		else
			pre=${SUDO:+sudo }
		fi
		shift 2
		;;
	nt_nopc) shift ;;
	dk)
		pre="docker "
		shift
		;;
	esac
	SHOWN=$pre
	for w in "$@"; do
		case $w in
		*[[:space:]\"\'\$\>\<\|\;\&\*\(\)\[]* | "") SHOWN+="'${w//\'/\'\\\'\'}' " ;;
		*) SHOWN+="$w " ;;
		esac
	done
	SHOWN=${SHOWN% }
}

render() { sheet_render; }

draw_help() {
	local -a leave
	if ((HOSTED)); then
		leave=("${B}q${R} / ${B}b${R}          back to the toolbox list"
			"${B}Q${R} / ${B}Ctrl-C${R}     quit the toolbox")
	else
		leave=("${B}q${R}              quit")
	fi
	BOX=(
		""
		"${B}↑ ↓${R}${DI} / ${R}${B}j k${R}      move selection"
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}4${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      view in the pager (footer shows it)"
		"${B}/${R}  ${B}r${R}           search this list · refresh"
		""
		"${A}read${R}           ${B}L${R} ${DI}/${R} ${B}f${R} follow live (Ctrl-C returns)"
		"               ${B}F${R} search in the logs: text or regex,"
		"               time window, severity floor"
		"               ${B}D${R} export a window to a file ${DI}·${R} ${B}v${R} details"
		"${A}marks${R}          ${B}Space${R} mark ${DI}·${R} ${B}a${R} all/none ${DI}·${R} ${B}Esc${R} drop:"
		"               ${B}F${R} ${B}D${R} ${B}L${R} then cover every marked source"
		"${A}errors${R}         same message counted once; ${B}Enter${R} examples"
		"${A}space${R}          ${B}x${R} empty a file in place ${DI}·${R} ${B}z${R} compress"
		"               ${B}d${R} delete old rotated files ${DI}·${R} ${B}c${R} journal"
		"               vacuum ${DI}·${R} ${B}R${R} force logrotate"
		"${A}saved${R}          ${B}Enter${R} run ${DI}·${R} ${B}T${R} count ${DI}·${R} ${B}i${R} new ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}d${R} del"
		"${A}sources${R}        ${B}i${R} watch a path ${DI}·${R} ${B}d${R} unwatch ${DI}·${R} ${B}E${R} conf file"
		"               ${B}S${R} scan as root ${DI}·${R} ${B}y${R} copy the path"
		"${A}safety${R}         every change shows its command and asks"
		""
		"${B}s${R}  ${B}?${R}           settings · toggle this help"
		"${leave[@]}"
		""
		"${DI}mouse${R}          click to select · click again for Enter"
		"${DI}               wheel to scroll · click a tab to switch"
		""
	)
	help_box
}

# --- Actions ----------------------------------------------------------------
need_loaded() { # 0 once the first scan is in
	((LOADED)) && return 0
	toast "still finding log sources…" "$YE"
	return 1
}

t_open() { # title : term_open that remembers the job it interrupts
	RESUME=$JOB
	term_open "$1"
}

sel_src() { # -> SI, the source behind the selection; 1 (and a toast) when there is none
	sel_gi || {
		toast "nothing selected" "$YE"
		return 1
	}
	case $SHEET in
	0 | 2) SI=$GI ;;
	1) if ((GI >= 100000)); then SI=${T_SRC[GI - 100000]}; else SI=$GI; fi ;;
	*)
		toast "pick a source on SOURCES, ERRORS or SPACE first" "$YE"
		return 1
		;;
	esac
	return 0
}

targets() { # -> TG, the marked sources (SOURCES sheet), else the selected one
	local i
	TG=()
	if ((SHEET == 0)) && [[ $MARKS != " " ]]; then
		for ((i = 0; i < NSRC; i++)); do
			item_key 0 "$i"
			[[ -n $IK && $MARKS == *" $IK "* ]] && TG+=("$i")
		done
	fi
	((${#TG[@]})) && return 0
	sel_src || return 1
	TG=("$SI")
}

clear_marks() {
	MARKS=" "
	build_list
}

toggle_mark() { # Space: mark / unmark the selected source, then move down
	((SHEET == 0)) || {
		not_here Space "marking works on SOURCES"
		return
	}
	sel_gi || return
	item_key 0 "$GI"
	[[ -n $IK ]] || return
	if [[ $MARKS == *" $IK "* ]]; then MARKS=${MARKS/ $IK / }; else MARKS+="$IK "; fi
	move_sel 1
	build_list
}

mark_all() { # a: mark every shown source, or none when all are marked
	((SHEET == 0)) || {
		not_here a "marking works on SOURCES"
		return
	}
	local k all=1
	for ((k = 0; k < COUNT; k++)); do
		[[ ${F_DC[$k]} == h ]] && continue
		item_key 0 "${F_IDX[$k]}"
		[[ $MARKS == *" $IK "* ]] || {
			all=0
			break
		}
	done
	if ((all)); then
		MARKS=" "
	else
		for ((k = 0; k < COUNT; k++)); do
			[[ ${F_DC[$k]} == h ]] && continue
			item_key 0 "${F_IDX[$k]}"
			[[ $MARKS == *" $IK "* ]] || MARKS+="$IK "
		done
	fi
	build_list
}

lg_clean() { # stdin -> stdout: a log line is untrusted text, so CR goes and control characters show as "?"
	LC_ALL=C tr -d '\015' | LC_ALL=C tr '\000-\010\013\014\016-\037\177' '?'
}

lg_stamp() { # var local-seconds : 2026-12-10 10:00
	local _s=$2 _d
	_d=$((_s / 86400))
	dt_to_iso "$_d"
	_s=$((_s - _d * 86400))
	printf -v "$1" '%s %02d:%02d' "$DT" "$((_s / 3600))" "$(((_s % 3600) / 60))"
}

typed_word() { # word prompt : 0 when the user typed exactly that word
	local a
	ask a "$2"
	[[ $a == "$1" ]]
}

elev_setup() { # before a read in the open terminal: sudo for unreadable files, when there is one
	local i need=0
	LG_ELEV=""
	((SUDO_SCAN)) && LG_ELEV=n
	[[ -n $SUDO ]] || return 0
	for i in "${TG[@]}"; do
		[[ ${S_KIND[$i]} == file && -e ${S_ID[$i]} && ! -r ${S_ID[$i]} ]] && need=1
	done
	((need)) || return 0
	printf '  %sSome of these files are readable by root only.%s\n' "$DI" "$R"
	if run_read sudo -v; then LG_ELEV=n; else printf '  %sunreadable files are skipped.%s\n' "$YE" "$R"; fi
	printf '\n'
}

# Two block sources for the viewer (lib/tui.sh "The viewer"), next to the
# file, journal and docker ones of the libraries.
EV_CH=""
lg_event_blocks() { # op cursor : the event log of EV_CH, by record number
	local f="$BG_DIR/ev" n=0 hi="" lo="" a="" z="" EV_AFTER="" EV_BEFORE="" EV_NEWEST=true
	case $1 in
	first) EV_NEWEST=false ;;
	next) EV_NEWEST=false EV_AFTER=$2 ;;
	prev) EV_BEFORE=$2 ;;
	esac
	F_SINCE=0 F_UNTIL=0 F_FLOOR=9 F_PAT="" F_RE=0 F_CI=1
	FS_KEYS=("event:$EV_CH") FS_NAMES=("$EV_CH")
	: >"$f.id"
	LG_RIDF="$f.id" LOGS_EVENT_MAX=$LOGS_TAIL lg_find_run find "$f" ""
	read -r hi lo <"$f.id"
	[[ $hi =~ ^[0-9]+$ ]] || hi="" lo=""
	PB_A=$lo PB_Z=$hi
	# The parser turns its input around, so what was read oldest first is put
	# right here: the screen always shows the oldest line first.
	PB_M="$f.m" LC_ALL=C awk -v rev="$EV_NEWEST" '
		{ r[NR] = $0 }
		END {
			m = ENVIRON["PB_M"]
			for (i = 1; i <= NR; i++) print r[rev == "true" ? i : NR + 1 - i]
			a = substr(r[1], 1, 19); z = substr(r[NR], 1, 19)
			print NR > m
			if (rev == "true") print a "\n" z > m
			else print z "\n" a > m
		}' <"$f"
	{
		read -r n
		IFS= read -r a
		IFS= read -r z
	} <"$f.m"
	PB_H=0 PB_T=0
	if [[ $EV_NEWEST == true ]]; then
		PB_H=$((n < LOGS_TAIL))
		[[ $1 == last ]] && PB_T=1
	else
		PB_T=$((n < LOGS_TAIL))
		[[ $1 == first ]] && PB_H=1
	fi
	((n)) && pb_span "$a" "$z"
	return 0
}

# The macOS unified log has no line numbers and no limit switch, only times:
# a block is a window, wider after a quiet one.
lg_os_blocks() { # op cursor(epoch) : ten minutes of the unified log
	local now w=600 a z f="$BG_DIR/os"
	now=${EPOCHSECONDS:-$(date +%s)}
	case $1 in
	first)
		echo "the unified log can only be read back from now — F searches a time window"
		return 1
		;;
	next) a=$2 ;;
	prev) z=$2 ;;
	last) z=$now ;;
	esac
	while :; do
		if [[ $1 == next ]]; then z=$((a + w)); else a=$((z - w)); fi
		ut_tmo 120 log show --style compact --start "@$a" --end "@$z" 2>&1 | grep -v '^Timestamp ' >"$f"
		[[ -s $f ]] && break
		((w >= 604800)) && break # nothing in a week
		[[ $1 == next ]] && ((z >= now)) && break
		w=$((w * 4))
	done
	cat -- "$f"
	PB_A=$a PB_Z=$z PB_T=$((z >= now))
	PB_LAB="$((w / 60)) minutes of the log"
	return 0
}

lg_follow_one() { # source index : its new lines until Ctrl-C
	local f=${S_ID[$1]}
	local -a cmd
	case ${S_KIND[$1]} in
	file) r_root "$f" tail -n 50 -F -- "$f" 2>&1 | lg_clean ;;
	journal)
		cmd=(journalctl -f -n 50 -o short-iso)
		[[ -n $f ]] && cmd+=(-u "$f")
		((SUDO_SCAN)) && cmd=(sudo -n "${cmd[@]}")
		"${cmd[@]}" 2>&1 | lg_clean
		;;
	docker) dk logs -f --tail 50 --timestamps "$f" 2>&1 | lg_clean ;;
	event) follow_events "$f" ;;
	*) log stream --style compact 2>&1 | lg_clean ;;
	esac
}

do_view() { # Enter on a source : the whole log, opened at its newest lines
	need_loaded || return
	action_busy && return
	sel_src || return
	local i=$SI f=${S_ID[$SI]}
	local -a cmd
	if [[ ${S_KIND[$i]} == file && ! -e $f ]]; then
		toast "${S_NAME[$i]} has no live file — v opens its rotated copies" "$YE"
		return
	fi
	t_open "View — ${S_NAME[$i]}"
	PB_FOLLOW=(lg_follow_one "$i")
	case ${S_KIND[$i]} in
	file) page_file "$f" end ;;
	journal)
		cmd=(journalctl --no-pager -q -o short-iso)
		[[ -n $f ]] && cmd+=(-u "$f")
		((SUDO_SCAN)) && cmd=(sudo -n "${cmd[@]}")
		page_journal "${cmd[@]}"
		;;
	docker)
		DK_LOG=$f
		page_blocks dk_log_blocks end
		;;
	event)
		lg_now
		EV_CH=$f
		page_blocks lg_event_blocks end
		;;
	*) page_blocks lg_os_blocks end ;;
	esac
	term_close
}

EV_AFTER=""
follow_events() { # channel : print new events every 2 s until Ctrl-C (wevtutil has no follow)
	local ch=$1 last=0 n stop=0 tf
	tf=$(mktemp "${TMPDIR:-/tmp}/logs-rid.XXXXXX" 2>/dev/null) || return 1
	lg_now
	F_SINCE=0 F_UNTIL=0 F_FLOOR=9 F_PAT="" F_RE=0 F_CI=1
	FS_KEYS=("event:$ch") FS_NAMES=("$ch")
	LG_RIDF=$tf LOGS_EVENT_MAX=20 lg_find_run find /dev/stdout ""
	read -r last _ <"$tf"
	trap 'stop=1' INT
	while ((! stop)); do
		sleep 2
		((stop)) && break
		EV_AFTER=${last:-0}
		LG_RIDF=$tf lg_find_run find /dev/stdout ""
		n=0
		read -r n _ <"$tf"
		case $n in "" | *[!0-9]*) n=0 ;; esac
		((n > last)) && last=$n
	done
	EV_AFTER=""
	trap ':' INT
	rm -f -- "$tf"
}

do_follow() { # f / L : follow live; Ctrl-C comes back to the TUI
	need_loaded || return
	action_busy && return
	targets || return
	local i=${TG[0]} f k allfiles=1
	local -a files=() cmd
	for k in "${TG[@]}"; do
		[[ ${S_KIND[$k]} == file && -e ${S_ID[$k]} ]] || allfiles=0
		files+=("${S_ID[$k]}")
	done
	if ((${#TG[@]} > 1 && ! allfiles)); then
		toast "following several sources at once works for log files only" "$YE"
		return
	fi
	f=${S_ID[$i]}
	if [[ ${S_KIND[$i]} == file && ! -e $f ]]; then
		toast "${S_NAME[$i]} has no live file to follow" "$YE"
		return
	fi
	k=""
	((${#TG[@]} > 1)) && k=" + $((${#TG[@]} - 1)) more"
	t_open "Follow — ${S_NAME[$i]}$k"
	printf '  %sthe last lines, then live · Ctrl-C stops and returns%s\n\n' "$DI" "$R"
	if ((${#files[@]} > 1)); then
		r_root "$f" tail -n 50 -F -- "${files[@]}" 2>&1 | lg_clean
	else
		lg_follow_one "$i"
	fi
	printf '\n'
	term_close
}

# --- Searching and exporting --------------------------------------------------
lg_safe_name() { # var text : a file-name-safe form
	local _t=${2//[!A-Za-z0-9._-]/-}
	_t=${_t#-}
	printf -v "$1" '%s' "${_t:0:40}"
}

save_result() { # tmp-file target : copy through target.part, never over an existing file
	local src=$1 dst=$2 d hm
	lg_unwin "$dst"
	dst=$UW
	if [[ $dst != /* ]]; then
		printf '  %snot an absolute path — not saved.%s\n' "$RE" "$R"
		return 1
	fi
	if [[ -e $dst || -e $dst.part ]]; then
		printf '  %s%s exists — not overwritten.%s\n' "$RE" "$dst" "$R"
		return 1
	fi
	d=${dst%/*}
	gate "write $dst" || return 1
	[[ -d $d ]] || mkdir -p -- "$d" 2>/dev/null || {
		printf '  %scannot create %s%s\n' "$RE" "$d" "$R"
		return 1
	}
	if cp -- "$src" "$dst.part" 2>/dev/null && mv -- "$dst.part" "$dst" 2>/dev/null; then
		lg_hum hm "$(wc -c <"$dst" 2>/dev/null | tr -d ' ')"
		printf '  %s✔ saved %s (%s)%s\n' "$GR" "$dst" "$hm" "$R"
		return 0
	fi
	rm -f -- "$dst.part" 2>/dev/null
	printf '  %scould not write %s%s\n' "$RE" "$dst" "$R"
	return 1
}

sq_header() {
	printf '%s\n' "# Saved searches of the logs tool — one per line, parsed (never run as code):" \
		"#   name|sources|mode|window|severity|threshold|pattern" \
		"# sources: ;-separated  file:/path  journal:  journal:UNIT  docker:NAME  event:CHANNEL" \
		"# mode: text | text-cs | regex | regex-cs    window: 30m 1h 7d 1w today all" \
		"# severity: any debug info notice warn err crit    threshold: --check exits 1 above it"
}

conf_put() { # file new-line [old-line] : append, or replace / delete (new-line "") the old line
	local file=$1 new=$2 old=${3:-} line tmp found=0
	gate "write $file" || return 1
	if [[ -z $old ]]; then
		if [[ ! -e $file ]]; then
			if [[ $file == "$SEARCH_FILE" ]]; then
				sq_header >"$file" 2>/dev/null
			else
				printf '%s\n' "# Watched logs of the logs tool: path|label per line (a file or a folder; label optional)." >"$file" 2>/dev/null
			fi
		elif [[ -s $file && -n $(tail -c 1 "$file" 2>/dev/null) ]]; then
			printf '\n' >>"$file"
		fi
		printf '%s\n' "$new" >>"$file" 2>/dev/null
		return
	fi
	tmp="$file.tmp.$$"
	: >"$tmp" 2>/dev/null || return 1
	while IFS= read -r line || [[ -n $line ]]; do
		if ((! found)) && [[ ${line%$'\r'} == "$old" ]]; then
			found=1
			[[ -n $new ]] && printf '%s\n' "$new" >>"$tmp"
			continue
		fi
		printf '%s\n' "$line" >>"$tmp"
	done <"$file"
	if ((! found)); then
		rm -f -- "$tmp"
		return 2
	fi
	mv -- "$tmp" "$file"
}

sq_name_ok() { # line old-index : 0 when the one parser takes it and the name is free ; 1 after form_bad
	local i
	lg_sq_parse "$1" || {
		case $P_BAD in *name*) form_bad sq_n "$P_BAD" ;; *thresh*) form_bad sq_t "$P_BAD" ;; *) form_bad FORM_WIN "$P_BAD" ;; esac
		return 1
	}
	for ((i = 0; i < ${#Q_NAME[@]}; i++)); do
		[[ ${Q_NAME[$i]} == "$sq_n" && $i != "$2" && -z ${Q_BAD[$i]} ]] && {
			form_bad sq_n "the name \"$sq_n\" is taken"
			return 1
		}
	done
	return 0
}

sq_rel_win() { # window : 0 when a saved search can use it
	local re_w='^[0-9]{1,6}[mhdw]$'
	[[ $1 == all || $1 == today || $1 =~ $re_w ]]
}

sq_save_check() {
	sq_rel_win "$FORM_WIN" || {
		form_bad FORM_WIN "a relative window (30m, 1h, 7d), today or all"
		return 1
	}
	sq_name_ok "$sq_n|$keys|$FORM_MODE|$FORM_WIN|$FORM_SEV|$sq_t|$FORM_PAT" ""
}

sq_save_form() { # keys : the search just run (FORM_*) as a saved one: ask the rest, write
	local keys=$1 sq_n sq_t
	sq_rel_win "$FORM_WIN" || FORM_WIN=24h
	form_new
	form_note "Text, severity and sources stay as you searched."
	form_add sq_n name text "" "letters, digits, . _ -"
	form_add FORM_WIN window text "$FORM_WIN" "30m · 1h · 7d · today · all"
	form_add sq_t threshold text 0 "--check exits 1 above this count"
	form_run Save sq_save_check || return 1
	sq_write "$sq_n|$keys|$FORM_MODE|$FORM_WIN|$FORM_SEV|$sq_t|$FORM_PAT"
}

sq_write() { # line [old index] : into searches.conf
	local old=${2:-} name=${1%%|*}
	if [[ -n $old ]]; then
		conf_put "$SEARCH_FILE" "$1" "${Q_LINE[$old]}"
		case $? in
		0) ;;
		2)
			printf '  %ssearches.conf changed since it was read — press r, then try again.%s\n' "$RE" "$R"
			return 1
			;;
		*)
			printf '  %scould not write %s%s\n' "$RE" "$SEARCH_FILE" "$R"
			return 1
			;;
		esac
	else
		conf_put "$SEARCH_FILE" "$1" || {
			printf '  %scould not write %s%s\n' "$RE" "$SEARCH_FILE" "$R"
			return 1
		}
	fi
	printf '  %s✔ saved as "%s" — logs --check %s%s\n' "$GR" "$name" "$name" "$R"
	return 0
}

FORM_PAT="" FORM_MODE="" FORM_WIN="" FORM_SEV=""
find_fields() { # [pattern mode window severity] : the search part of a form; the caller owns f_re f_cs
	local dre=n dcs=n
	case ${2:-} in regex*) dre=y ;; esac
	case ${2:-} in *-cs) dcs=y ;; esac
	form_add FORM_PAT "text to find" text "${1:-}" "empty = every line"
	form_add f_re "regular expr." yn "$dre"
	form_add f_cs "case-sensitive" yn "$dcs"
	form_add FORM_WIN window text "${3:-24h}" "30m 1h 2d 1w · today · yesterday · 2026-12-10 · 2026-12-10 10:00..11:00 · all"
	form_add FORM_SEV "from severity" pick "${4:-any}" "" "any|info|notice|warn|err|crit"
}

find_live() { # form hook
	local x=0
	[[ -n $FORM_PAT ]] || x=1
	form_off f_re "$x"
	form_off f_cs "$x"
}

find_check() { # form check -> F_*, FORM_MODE
	if [[ $FORM_PAT == *[[:cntrl:]]* ]]; then
		form_bad FORM_PAT "control characters cannot be searched for"
		return 1
	fi
	F_RE=0 F_CI=1 FORM_MODE=text
	if [[ -n $FORM_PAT ]]; then
		[[ $f_re == y ]] && F_RE=1 FORM_MODE=regex
		[[ $f_cs == y ]] && F_CI=0 FORM_MODE+=-cs
		if ((F_RE)); then
			[[ "" =~ $FORM_PAT ]] 2>/dev/null
			if (($? == 2)); then
				form_bad FORM_PAT "not a valid regular expression"
				return 1
			fi
		fi
	fi
	lg_now
	lg_window "$FORM_WIN" || {
		form_bad FORM_WIN "\"$FORM_WIN\" is not a time window"
		return 1
	}
	F_SINCE=$W_SINCE F_UNTIL=$W_UNTIL
	lg_floor "$FORM_SEV" || {
		form_bad FORM_SEV "\"$FORM_SEV\" is not a severity"
		return 1
	}
	F_FLOOR=$FL
	F_PAT=$FORM_PAT
	return 0
}

find_form() { # [note] : ask the search fields -> F_* and FORM_*; 1 = cancelled
	local a f_re f_cs
	form_new
	[[ -n ${1:-} ]] && form_note "$1"
	find_fields
	form_run Search find_check find_live || return 1
	if ((F_SINCE > 0)); then
		lg_stamp a "$F_SINCE"
		printf '  %sfrom %s' "$DI" "$a"
		if ((F_UNTIL > 0)); then
			lg_stamp a "$F_UNTIL"
			printf ' to %s' "$a"
		fi
		printf '%s\n' "$R"
	fi
	return 0
}

find_run_show() { # export(0/1) default-name : run the search of FS_KEYS, page or save it -> FOUND
	local exp=$1 dname=$2 out sum cnt=0 und=0 ns=0 path a stamp
	FOUND=0
	out=$(mktemp "${TMPDIR:-/tmp}/logs-find.XXXXXX" 2>/dev/null) || {
		printf '  %sno temp file%s\n' "$RE" "$R"
		return 1
	}
	sum="$out.sum"
	printf '\n  %sreading %s source(s)…%s\n' "$DI" "${#FS_KEYS[@]}" "$R"
	lg_find_run find "$out" "$sum"
	[[ -r $sum ]] && read -r cnt und ns <"$sum"
	case $cnt in "" | *[!0-9]*) cnt=0 ;; esac
	FOUND=$cnt
	if ((cnt == 0)); then
		printf '  %sno matching lines.%s\n' "$YE" "$R"
		rm -f -- "$out" "$sum"
		return 0
	fi
	printf '  %s%s matching lines%s' "$GR" "$cnt" "$R"
	((${und:-0} > 0)) && printf '%s  (%s without a time stamp, kept)%s' "$DI" "$und" "$R"
	printf '\n'
	lg_stamp stamp "$NOWL"
	stamp=${stamp//[-:]/}
	stamp=${stamp/ /-}
	path="$EXPORT_DIR/${dname}-${stamp}.log"
	if ((exp)); then
		ask a "  export to: " "$path"
		[[ -n $a ]] && save_result "$out" "$a"
	else
		page cat -- "$out"
		ask a "  save the result to a file? a path, y = $path, Enter = no: "
		[[ $a == [yY] ]] && a=$path
		[[ -n $a ]] && save_result "$out" "$a"
	fi
	rm -f -- "$out" "$sum"
	return 0
}

do_find() { # F (search) / D (export) : over the marked sources, else the selected one
	local exp=${1:-0} i k keys="" dname a title="Search"
	need_loaded || return
	action_busy && return
	targets || return
	((exp)) && title="Export"
	t_open "$title — ${#TG[@]} source(s)"
	FS_KEYS=() FS_NAMES=()
	for i in "${TG[@]}"; do
		FS_KEYS+=("${S_KEY[$i]}")
		FS_NAMES+=("${S_NAME[$i]}")
		keys+="${keys:+;}${S_KEY[$i]}"
	done
	printf -v a '%s · ' "${FS_NAMES[@]}"
	if ! find_form "in: ${a% · }"; then
		term_close "cancelled"
		return
	fi
	elev_setup
	lg_safe_name dname "${S_NAME[${TG[0]}]##*/}"
	((${#TG[@]} > 1)) && dname="logs-${#TG[@]}-sources"
	find_run_show "$exp" "${dname:-logs}"
	if ((! exp)); then
		k=1
		for i in "${FS_KEYS[@]}"; do lg_key_ok "$i" || k=0; done
		if ((k)); then
			ask a "  keep this as a saved search (for --check)? [y/N] "
			[[ $a == [yY]* ]] && sq_save_form "$keys"
		fi
	fi
	LG_ELEV=""
	((SHEET == 0)) && [[ $MARKS != " " ]] && MARKS=" "
	term_close "$FOUND matching lines"
}

sq_run() { # Enter on a saved search: run it, page the result
	local q=$1
	action_busy && return
	if [[ -n ${Q_BAD[$q]} ]]; then
		toast "a bad line is never run — E edits searches.conf" "$RE"
		return
	fi
	t_open "Saved search — ${Q_NAME[$q]}"
	lg_now
	lg_window "${Q_WIN[$q]}"
	F_SINCE=$W_SINCE F_UNTIL=$W_UNTIL
	lg_floor "${Q_SEV[$q]}"
	F_FLOOR=$FL
	F_PAT=${Q_PAT[$q]}
	lg_mode_set "${Q_MODE[$q]}"
	lg_keys_split "${Q_SRC[$q]}"
	printf '  pattern  : %s\n  window   : %s · %s or worse · threshold %s\n  sources  : %s\n' \
		"${Q_PAT[$q]:-(every line)}" "${Q_WIN[$q]}" "${Q_SEV[$q]}" "${Q_THR[$q]}" "${Q_SRC[$q]//;/  }"
	LG_ELEV=""
	((SUDO_SCAN)) && LG_ELEV=n
	find_run_show 0 "${Q_NAME[$q]}"
	Q_LAST[q]=$FOUND
	LG_ELEV=""
	if ((FOUND > Q_THR[q])); then
		term_close "${Q_NAME[$q]}: $FOUND matches — over the threshold of ${Q_THR[$q]}" "$RE"
	else
		term_close "${Q_NAME[$q]}: $FOUND matches (threshold ${Q_THR[$q]})" "$GR"
	fi
}

sq_count() { # T : count a saved search in the background
	((SHEET == 3)) || {
		not_here T "counting works on SEARCHES"
		return
	}
	sel_gi || return
	action_busy && return
	if bg_busy; then
		toast "wait — ${BUSY_MSG}" "$YE"
		return
	fi
	if [[ -n ${Q_BAD[$GI]} ]]; then
		toast "a bad line is never run — E edits searches.conf" "$RE"
		return
	fi
	COUNT_QI=$GI
	BUSY_MSG="counting ${Q_NAME[$GI]}…"
	JOB=count
	LG_ELEV=""
	((SUDO_SCAN)) && LG_ELEV=n
	toast "" ""
	bg_start count_job "$GI" || {
		JOB=""
		toast "cannot start a background job" "$RE"
	}
}

sq_check() { # form check of sq_new
	local k rest=$keys
	[[ -n $rest ]] || {
		form_bad keys "at least one source"
		return 1
	}
	while [[ -n $rest ]]; do
		k=${rest%%;*}
		if [[ $k == "$rest" ]]; then rest=""; else rest=${rest#*;}; fi
		lg_key_ok "$k" || {
			form_bad keys "\"$k\" is not a source key"
			return 1
		}
	done
	find_check || return 1
	sq_rel_win "$FORM_WIN" || {
		form_bad FORM_WIN "a saved search needs a relative window (30m, 1h, 7d), today or all"
		return 1
	}
	sq_name_ok "$sq_n|$keys|$FORM_MODE|$FORM_WIN|$FORM_SEV|$sq_t|$FORM_PAT" "$old"
}

sq_new() { # i / e on SEARCHES : the whole form (e: the selected search as defaults)
	local old=${1:-} keys dk="" sq_n="" sq_t=0 f_re f_cs
	action_busy && return
	if [[ -n $old && -n ${Q_BAD[$old]} ]]; then
		toast "a bad line has no fields to edit — E edits searches.conf" "$RE"
		return
	fi
	if [[ -n $old ]]; then
		dk=${Q_SRC[$old]} sq_n=${Q_NAME[$old]} sq_t=${Q_THR[$old]}
		t_open "Edit saved search — $sq_n"
	else
		((NSRC > 0)) && [[ -n ${S_KEY[${SEL_SRC:-0}]:-} ]] && dk=${S_KEY[${SEL_SRC:-0}]}
		t_open "New saved search"
	fi
	form_new
	form_note "sources: file:/path · journal: · journal:UNIT · docker:NAME · event:CHANNEL"
	[[ -n $old ]] || form_note "Tip: F on SOURCES searches the marked sources and offers to save that search."
	form_add sq_n name text "$sq_n" "letters, digits, . _ -"
	form_add keys sources text "$dk" "keys separated by ;"
	if [[ -n $old ]]; then
		find_fields "${Q_PAT[$old]}" "${Q_MODE[$old]}" "${Q_WIN[$old]}" "${Q_SEV[$old]}"
	else
		find_fields
	fi
	form_add sq_t threshold text "$sq_t" "--check exits 1 above this count"
	form_run Save sq_check find_live || {
		term_close "cancelled"
		return
	}
	if sq_write "$sq_n|$keys|$FORM_MODE|$FORM_WIN|$FORM_SEV|$sq_t|$FORM_PAT" "$old"; then
		term_close "saved" "$GR"
	else
		term_close "not saved" "$RE"
	fi
}

sq_delete() { # d on SEARCHES
	local q
	sel_gi || return
	action_busy && return
	q=$GI
	t_open "Delete saved search — ${Q_NAME[$q]}"
	printf '  %s\n\n' "${Q_LINE[$q]//[[:cntrl:]]/?}"
	if confirm_yes "  Remove this line from searches.conf? [y/N] "; then
		conf_put "$SEARCH_FILE" "" "${Q_LINE[$q]}"
		case $? in
		0) term_close "${Q_NAME[$q]} deleted" "$GR" ;;
		2) term_close "searches.conf changed since it was read — press r" "$RE" ;;
		*) term_close "could not write searches.conf" "$RE" ;;
		esac
	else
		printf '  cancelled — nothing changed.\n'
		term_close "cancelled"
	fi
}

# --- Guards for anything that changes a file ------------------------------------
lg_physdir() { # folder -> PD, its physical path; 1 when it cannot be entered
	local o=$PWD
	CDPATH='' cd -P -- "$1" 2>/dev/null || return 1
	PD=$PWD
	CDPATH='' cd -- "$o" 2>/dev/null
	return 0
}

# A destructive action only touches a regular file (never a symlink: container
# images link logs to /dev/stdout) whose physically resolved folder lies inside
# a configured log folder: a scanned root, a watched folder, or — for a watched
# file — that file and its rotated siblings. GW says why not.
lg_guard() { # path : 0 when it may be emptied / deleted / compressed
	local p=$1 d b r rp nc=0 ok=1 i
	GW=""
	if [[ -L $p ]]; then
		GW="is a symlink — act on its target"
		return 1
	fi
	if [[ ! -f $p ]]; then
		GW="is not a regular file"
		return 1
	fi
	d=${p%/*} b=${p##*/}
	[[ -n $d ]] || d=/
	if ! lg_physdir "$d"; then
		GW="its folder cannot be resolved"
		return 1
	fi
	p="${PD%/}/$b"
	if [[ $BK != linux ]]; then
		shopt -q nocasematch || {
			shopt -s nocasematch
			nc=1
		}
	fi
	for r in ${ROOTS[@]+"${ROOTS[@]}"} ${W_PATH[@]+"${W_PATH[@]}"}; do
		if [[ -d $r ]]; then
			lg_physdir "$r" || continue
			rp=${PD%/}
			[[ -n $rp && $p == "$rp"/* ]] && ok=0
		elif [[ $r == */* ]]; then
			lg_physdir "${r%/*}" || continue
			rp="${PD%/}/${r##*/}"
			[[ $p == "$rp" || $p == "$rp".* || $p == "$rp"-* ]] && ok=0
		fi
		((ok == 0)) && break
	done
	((nc)) && shopt -u nocasematch
	((ok == 0)) && return 0
	GW="is outside the configured log folders"
	return 1
}

need_file() { # key what : the selected source must be a log file -> SI
	sel_src || return 1
	[[ ${S_KIND[$SI]} == file ]] && return 0
	not_here "$1" "$2"
	return 1
}

do_empty() { # x : truncate a live log in place (the writer keeps its file handle)
	need_loaded || return
	action_busy && return
	need_file x "only a log file can be emptied (journal: c · containers: the docker tool's x)" || return
	local f=${S_ID[$SI]} hm by
	if [[ ${S_BY[$SI]} == -1 || ! -e $f ]]; then
		toast "${S_NAME[$SI]} has no live file" "$YE"
		return
	fi
	t_open "Empty log — $f"
	if ! lg_guard "$f"; then
		printf '  %srefused: %s %s.%s\n' "$RE" "$f" "$GW" "$R"
		term_close "refused — ${f##*/} $GW" "$RE"
		return
	fi
	by=$(wc -c <"$f" 2>/dev/null | tr -d ' ')
	case $by in "" | *[!0-9]*) by=${S_BY[$SI]} ;; esac
	lg_hum hm "$by"
	printf '  size : %s\n\n  The file is truncated in place: the program writing it keeps its handle,\n  the old lines are gone for good. Rotated copies are not touched.\n\n' "$hm"
	if ((by >= LOGS_BIG_MB * 1048576)); then
		typed_word empty "  ${hm} will be lost. Type empty to go on: " || {
			printf '  cancelled — nothing changed.\n'
			term_close "cancelled"
			return
		}
	elif ! confirm_yes "  Empty ${f##*/}? [y/N] "; then
		printf '  cancelled — nothing changed.\n'
		term_close "cancelled"
		return
	fi
	printf '\n'
	DIRTY=1
	if run_shown w_root "$f" sh -c ': > "$1"' sh "$f"; then
		term_close "${f##*/} emptied — $hm freed" "$GR"
	else
		term_close "could not empty ${f##*/}" "$RE"
	fi
}

sibs_table() { # print SIB_* as a numbered table
	local i hm st
	printf '  %s%4s  %-16s %8s  %s%s\n' "$DI" "#" "LAST WRITE" SIZE FILE "$R"
	for ((i = 0; i < ${#SIB_P[@]}; i++)); do
		lg_hum hm "${SIB_BY[$i]}"
		lg_stamp st "${SIB_T[$i]}"
		printf '  %4s  %-16s %8s  %s\n' "$((i + 1))" "$st" "$hm" "${SIB_P[$i]//[[:cntrl:]]/?}"
	done
}

do_del_rot() { # d on SPACE : delete rotated siblings older than N days
	need_loaded || return
	action_busy && return
	need_file d "only log files have rotated copies to delete" || return
	local f=${S_ID[$SI]} days i tot=0 hm lim re='^[0-9]{1,4}$'
	local -a del=()
	t_open "Delete rotated files — ${S_NAME[$SI]}"
	lg_now
	lg_sibs "$f"
	if ((${#SIB_P[@]} == 0)); then
		printf '  %s has no rotated files.\n' "$f"
		term_close "no rotated files"
		return
	fi
	sibs_table
	printf '\n  %sThe live file %s is never deleted here.%s\n' "$DI" "${f##*/}" "$R"
	ask days "  delete the ones last written more than how many days ago? (0 = all, Enter cancels): "
	if [[ ! $days =~ $re ]]; then
		printf '  cancelled — nothing changed.\n'
		term_close "cancelled"
		return
	fi
	lim=$((NOWL - 10#$days * 86400))
	printf '\n'
	for ((i = 0; i < ${#SIB_P[@]}; i++)); do
		((10#$days > 0 && SIB_T[i] > lim)) && continue
		if [[ ${SIB_P[$i]} == "$f" ]] || ! lg_guard "${SIB_P[$i]}"; then
			printf '  %sskipped: %s %s%s\n' "$YE" "${SIB_P[$i]}" "${GW:-is the live file}" "$R"
			continue
		fi
		del+=("${SIB_P[$i]}")
		tot=$((tot + SIB_BY[i]))
		printf '  %s-%s %s\n' "$RE" "$R" "${SIB_P[$i]//[[:cntrl:]]/?}"
	done
	if ((${#del[@]} == 0)); then
		printf '  nothing is that old.\n'
		term_close "nothing to delete"
		return
	fi
	lg_hum hm "$tot"
	printf '\n  %s files, %s — deleted for good.\n' "${#del[@]}" "$hm"
	if ((tot >= 1073741824 || ${#del[@]} > 20)); then
		typed_word delete "  Type delete to go on: " || {
			printf '  cancelled — nothing changed.\n'
			term_close "cancelled"
			return
		}
	elif ! confirm_yes "  Delete them? [y/N] "; then
		printf '  cancelled — nothing changed.\n'
		term_close "cancelled"
		return
	fi
	printf '\n'
	DIRTY=1
	if run_shown w_root "${f%/*}/.cli-toolbox-probe" rm -f -- "${del[@]}"; then
		term_close "${#del[@]} rotated files deleted — $hm freed" "$GR"
	else
		term_close "could not delete every file" "$RE"
	fi
}

do_compress() { # z : gzip one uncompressed rotated sibling
	need_loaded || return
	action_busy && return
	need_file z "only log files have rotated copies to compress" || return
	local f=${S_ID[$SI]} i n=0 pick g re='^[0-9]{1,4}$'
	command -v gzip >/dev/null 2>&1 || {
		toast "gzip is not installed" "$RE"
		return
	}
	t_open "Compress a rotated file — ${S_NAME[$SI]}"
	lg_now
	lg_sibs "$f"
	for ((i = 0; i < ${#SIB_P[@]}; i++)); do ((SIB_C[i])) || n=$((n + 1)); done
	if ((n == 0)); then
		printf '  no uncompressed rotated file next to %s.\n' "$f"
		term_close "nothing to compress"
		return
	fi
	sibs_table
	ask pick "  compress which number? (Enter cancels): "
	if [[ ! $pick =~ $re ]] || ((10#$pick < 1 || 10#$pick > ${#SIB_P[@]})); then
		printf '  cancelled — nothing changed.\n'
		term_close "cancelled"
		return
	fi
	i=$((10#$pick - 1))
	g=${SIB_P[$i]}
	if ((SIB_C[i])); then
		printf '  %s is compressed already.\n' "$g"
		term_close "already compressed"
		return
	fi
	if [[ $g == "$f" ]] || ! lg_guard "$g"; then
		printf '  %srefused: %s %s.%s\n' "$RE" "$g" "${GW:-is the live file}" "$R"
		term_close "refused — ${g##*/} $GW" "$RE"
		return
	fi
	((SIB_T[i] > NOWL - 3600)) && printf '  %sWritten within the last hour: a program may still have it open (logrotate'"'"'s\n  delaycompress exists for this). Its late lines would be lost.%s\n' "$YE" "$R"
	if ! confirm_yes "  gzip ${g##*/}? [y/N] "; then
		printf '  cancelled — nothing changed.\n'
		term_close "cancelled"
		return
	fi
	printf '\n'
	DIRTY=1
	if run_shown w_root "${g%/*}/.cli-toolbox-probe" gzip -- "$g"; then
		term_close "${g##*/} compressed" "$GR"
	else
		term_close "could not compress ${g##*/}" "$RE"
	fi
}

do_vacuum() { # c : journalctl --vacuum-time / --vacuum-size
	need_loaded || return
	action_busy && return
	if [[ $J_STATE != ok ]]; then
		not_here c "the journal vacuum needs journald (not in use here)"
		return
	fi
	local span arg re_t='^[1-9][0-9]{0,4}[mhdw]$' re_s='^[1-9][0-9]{0,5}[KMG]$'
	t_open "Journal vacuum"
	journalctl --disk-usage 2>&1 | lg_clean
	printf '\n  Archived journal files beyond what you keep are deleted for every unit.\n'
	printf '  %skeep by age: 12h 7d 2w (m = minutes) · keep by size: 500M 2G%s\n' "$DI" "$R"
	ask span "  keep how much? (Enter cancels): "
	if [[ $span =~ $re_t ]]; then
		arg="--vacuum-time=$span"
	elif [[ $span =~ $re_s ]]; then
		arg="--vacuum-size=$span"
	else
		printf '  %snot a span or a size — cancelled, nothing changed.%s\n' "$YE" "$R"
		term_close "cancelled"
		return
	fi
	typed_word vacuum "  This cannot be undone. Type vacuum to go on: " || {
		printf '  cancelled — nothing changed.\n'
		term_close "cancelled"
		return
	}
	printf '\n'
	DIRTY=1
	if run_shown as_root journalctl "$arg"; then
		term_close "journal vacuumed ($span kept)" "$GR"
	else
		term_close "the vacuum failed" "$RE"
	fi
}

do_rotate() { # R : logrotate -f for the config file that covers the selection
	need_loaded || return
	action_busy && return
	need_file R "logrotate works on log files" || return
	lr_of "$SI" || {
		toast "no logrotate rule covers ${S_NAME[$SI]}" "$YE"
		return
	}
	command -v logrotate >/dev/null 2>&1 || {
		toast "logrotate is not installed" "$RE"
		return
	}
	local cfg=${G_FILE[$LRI]} g
	t_open "Force a rotation — $cfg"
	printf '  logrotate -f rotates everything this file covers, now, whatever the schedule:\n\n'
	for ((g = 0; g < ${#G_FILE[@]}; g++)); do
		[[ ${G_FILE[$g]} == "$cfg" ]] || continue
		lr_text "$g"
		printf '    %s  %s(%s)%s\n' "${G_PATS[$g]//$PS/  }" "$DI" "$LRT" "$R"
	done
	[[ $cfg == "${LOGS_ROTATE_CONF:-/etc/logrotate.conf}" ]] ||
		printf '\n  %sThe file runs alone: defaults set in logrotate.conf do not apply to this run.%s\n' "$DI" "$R"
	printf '\n'
	if ! confirm_yes "  Rotate now? [y/N] "; then
		printf '  cancelled — nothing changed.\n'
		term_close "cancelled"
		return
	fi
	printf '\n'
	DIRTY=1
	if run_shown as_root logrotate -f "$cfg"; then
		term_close "rotated (${cfg##*/})" "$GR"
	else
		term_close "logrotate failed" "$RE"
	fi
}

do_info() { # v : everything about the source, in the open terminal
	need_loaded || return
	action_busy && return
	sel_src || return
	local i=$SI f=${S_ID[$SI]} hm st
	t_open "Details — ${S_NAME[$i]}"
	case ${S_KIND[$i]} in
	file)
		lg_now
		lg_hum hm "${S_BY[$i]}"
		printf '  live file : %s  (%s, written %s)\n\n' "${f//[[:cntrl:]]/?}" "$hm" "${S_MTS[$i]:--}"
		lg_sibs "$f"
		if ((${#SIB_P[@]})); then sibs_table; else printf '  no rotated files.\n'; fi
		printf '\n'
		if lr_of "$i"; then
			lr_text "$LRI"
			printf '  logrotate : %s\n              %s\n              %s\n' "$LRT" "${G_PATS[$LRI]//$PS/  }" "${G_FILE[$LRI]}"
		elif [[ $BK != windows ]]; then
			printf '  logrotate : no rule covers this file.\n'
		fi
		if lg_guard "$f"; then
			printf '  changes   : allowed (inside a configured log folder)\n'
		else
			printf '  changes   : refused — it %s\n' "$GW"
		fi
		if ((${#SIB_P[@]})); then
			printf '\n'
			ask st "  open a rotated file: its number (empty: none) "
			if [[ $st =~ ^[0-9]{1,4}$ ]] && ((10#$st >= 1 && 10#$st <= ${#SIB_P[@]})); then
				f=${SIB_P[10#$st - 1]}
				lg_catv "$f"
				LG_ELEV=""
				[[ -r $f ]] || LG_ELEV=p
				if [[ ${CATV[0]} == cat ]]; then page_file "$f" end; else PAGE_END=1 page lg_rd "$f" "${CATV[@]}"; fi
			elif [[ -n $st ]]; then
				printf '  %sno file with that number.%s\n' "$YE" "$R"
			fi
		fi
		;;
	journal)
		run_read journalctl --disk-usage
		if [[ -n $f ]] && command -v systemctl >/dev/null 2>&1; then
			run_read systemctl status --no-pager -n 0 "$f" | lg_clean
		fi
		;;
	docker) run_read dk inspect --format 'driver {{.HostConfig.LogConfig.Type}}  options {{.HostConfig.LogConfig.Config}}  file {{.LogPath}}' "$f" ;;
	event)
		run_read nt_nopc wevtutil gl "$f" | lg_clean
		run_read nt_nopc wevtutil gli "$f" | lg_clean
		;;
	*) printf '  The macOS unified log: log show / log stream.\n' ;;
	esac
	term_close
}

do_examples() { # Enter on a top message
	local t=$1 s=${T_SRC[$1]} st
	action_busy && return
	t_open "Examples — ${S_NAME[$s]}"
	printf '  %s×%s in 24 h, %s in the last hour%s\n' "$B" "${T_CNT[$t]}" "${T_C1[$t]}" "$R"
	if ((T_FIRST[t] > 0)); then
		lg_stamp st "${T_FIRST[$t]}"
		printf '  first %s' "$st"
		lg_stamp st "${T_LAST[$t]}"
		printf ' · last %s\n' "$st"
	fi
	printf '\n  %smessage (numbers, ids and addresses collapsed)%s\n  %s\n' "$DI" "$R" "${T_MSG[$t]}"
	printf '\n  %sfirst seen%s\n  %s\n' "$DI" "$R" "${T_EX1[$t]}"
	printf '\n  %snewest%s\n  %s\n' "$DI" "$R" "${T_EX2[$t]}"
	printf '\n  %sF searches the source for it; L follows the source.%s\n' "$DI" "$R"
	term_close
}

do_src_errors() { # Enter on a BY SOURCE row: its warnings and errors of the last 24 h
	local i=$1 st
	action_busy && return
	t_open "Errors and warnings, last 24 h — ${S_NAME[$i]}"
	lg_now
	F_SINCE=$((NOWL - 86400)) F_UNTIL=0 F_FLOOR=4 F_PAT="" F_RE=0 F_CI=1
	FS_KEYS=("${S_KEY[$i]}") FS_NAMES=("${S_NAME[$i]}")
	TG=("$i")
	elev_setup
	lg_safe_name st "${S_NAME[$i]##*/}"
	find_run_show 0 "${st:-logs}-errors"
	LG_ELEV=""
	term_close "$FOUND lines"
}

do_copy() { # y : the path / unit / message to the clipboard
	sel_gi || return
	local t
	case $SHEET in
	1) if ((GI >= 100000)); then t=${T_MSG[GI - 100000]}; else t=${S_ID[$GI]:-${S_NAME[$GI]}}; fi ;;
	3) t="logs --check ${Q_NAME[$GI]}" ;;
	*) t=${S_ID[$GI]:-${S_NAME[$GI]}} ;;
	esac
	if ! declare -F ut_clip >/dev/null; then
		toast "copying needs lib/util.sh from the toolbox" "$YE"
		return
	fi
	busy_note "copying…"
	if ut_clip "$t"; then
		toast "copied to the $UT_CLIPW" "$GR"
	else
		toast "no clipboard tool found" "$YE"
	fi
}

do_add_watch() { # i on SOURCES
	action_busy && return
	local p lab i
	t_open "Watch a log file or a folder of logs"
	printf '  %sA file is listed with its rotated copies; a folder with every log below it.%s\n' "$DI" "$R"
	ask p "  path (Enter = browse for a file): "
	if [[ -z $p ]]; then
		pick_file p "" '*.log' || {
			term_close "cancelled"
			return
		}
	fi
	p=${p#[\"\']}
	p=${p%[\"\']}
	lg_unwin "$p"
	p=$UW
	[[ $p == */ && $p != / ]] && p=${p%/}
	if [[ $p != /* || $p == *"|"* || $p == *[[:cntrl:]]* ]]; then
		printf '  %sneeds an absolute path without | or control characters — not added.%s\n' "$RE" "$R"
		term_close "not added" "$RE"
		return
	fi
	for ((i = 0; i < ${#W_PATH[@]}; i++)); do
		[[ ${W_PATH[$i]} == "$p" ]] && {
			printf '  %s is watched already.\n' "$p"
			term_close "already watched"
			return
		}
	done
	if [[ ! -e $p ]] && ! confirm_yes "  $p does not exist (yet). Watch it anyway? [y/N] "; then
		term_close "cancelled"
		return
	fi
	ask lab "  label (optional, shown instead of the file name): "
	if ((${#lab} > 40)) || [[ $lab == *"|"* || $lab == *[[:cntrl:]]* ]]; then
		printf '  %sthe label is too long or holds a | — not added.%s\n' "$RE" "$R"
		term_close "not added" "$RE"
		return
	fi
	if conf_put "$WATCH_FILE" "$p${lab:+|$lab}"; then
		DIRTY=1
		term_close "watching ${p##*/}" "$GR"
	else
		printf '  %scould not write %s%s\n' "$RE" "$WATCH_FILE" "$R"
		term_close "could not write watch.conf" "$RE"
	fi
}

do_unwatch() { # d on SOURCES : remove the watch.conf line behind the selection
	sel_src || return
	action_busy && return
	local i=$SI want="" k
	case ${S_ORG[$i]} in
	watchfile) want=${S_ID[$i]} ;;
	watch) want=${S_ROOT[$i]} ;;
	*)
		toast "d removes a watched entry — ${S_NAME[$i]} was found on its own (SPACE: d deletes rotated files)" "$YE"
		return
		;;
	esac
	for ((k = 0; k < ${#W_PATH[@]}; k++)); do [[ ${W_PATH[$k]} == "$want" ]] && break; done
	((k < ${#W_PATH[@]})) || {
		toast "that entry is no longer in watch.conf — press r" "$YE"
		return
	}
	t_open "Stop watching — $want"
	printf '  %s\n\n  Only the line in watch.conf goes; the logs stay where they are.\n\n' "${W_LINE[$k]}"
	if confirm_yes "  Remove it? [y/N] "; then
		conf_put "$WATCH_FILE" "" "${W_LINE[$k]}"
		case $? in
		0)
			DIRTY=1
			term_close "no longer watching ${want##*/}" "$GR"
			;;
		2) term_close "watch.conf changed since it was read — press r" "$RE" ;;
		*) term_close "could not write watch.conf" "$RE" ;;
		esac
	else
		printf '  cancelled — nothing changed.\n'
		term_close "cancelled"
	fi
}

do_edit_conf() { # E : watch.conf (SOURCES) or searches.conf (SEARCHES) in the editor
	action_busy && return
	local f=$WATCH_FILE
	((SHEET == 3)) && f=$SEARCH_FILE
	((SHEET == 0 || SHEET == 3)) || {
		not_here E "the conf files belong to SOURCES (watch.conf) and SEARCHES (searches.conf)"
		return
	}
	t_open "Edit — $f"
	gate "edit $f" || {
		term_close
		return
	}
	if [[ ! -e $f ]]; then
		if [[ $f == "$SEARCH_FILE" ]]; then
			sq_header >"$f" 2>/dev/null
		else
			printf '%s\n' "# Watched logs of the logs tool: path|label per line (a file or a folder; label optional)." >"$f" 2>/dev/null
		fi
	fi
	TERM_NOWAIT=1
	edit_file "$f"
	case $? in
	0)
		DIRTY=1
		term_close "${f##*/} saved — lines are checked, bad ones are listed" "$GR"
		;;
	1) term_close "${f##*/} unchanged" ;;
	*)
		TERM_NOWAIT=0
		term_close "could not open ${f##*/}" "$RE"
		;;
	esac
}

do_sudo() { # S : read through sudo -n (root-only files, the whole journal)
	action_busy && return
	if [[ $BK == windows ]]; then
		toast "on Windows start Git Bash as administrator to read the Security log" "$DI"
		return
	fi
	if [[ ${EUID:-1} == 0 ]]; then
		toast "already root — everything is readable" "$DI"
		return
	fi
	if ((SUDO_SCAN)); then
		SUDO_SCAN=0
		start_scan "back to your own view (no sudo)"
		return
	fi
	command -v sudo >/dev/null 2>&1 || {
		toast "sudo is not installed" "$RE"
		return
	}
	t_open "Scan as root"
	printf '  %sThe scans then read through sudo -n: root-only folders and files, every unit'"'"'s journal.%s\n\n' "$DI" "$R"
	if run_read sudo -v; then
		SUDO_SCAN=1
		DIRTY=1
		term_close "scanning as root — S again goes back" "$GR"
	else
		term_close "sudo failed — still your own view" "$RE"
	fi
}

do_remove() { # d : by sheet
	need_loaded || return
	case $SHEET in
	0) do_unwatch ;;
	2) do_del_rot ;;
	3) sq_delete ;;
	*) not_here d "nothing to remove on ERRORS" ;;
	esac
}

do_new() { # i : by sheet
	case $SHEET in
	3) sq_new ;;
	*) do_add_watch ;;
	esac
}

activate() { # Enter / o / second click
	if ! sel_gi; then
		if ((SHEET == 3)) && ((LOADED)); then
			sq_new
		else
			action_busy || start_scan "refreshed"
		fi
		return
	fi
	case $SHEET in
	0) do_view ;;
	1) if ((GI >= 100000)); then do_examples $((GI - 100000)); else do_src_errors "$GI"; fi ;;
	2) do_info ;;
	3) sq_run "$GI" ;;
	esac
}

handle_ev() {
	EV="${1:-$EV}"
	((SHEET == 0)) && sel_gi && SEL_SRC=$GI
	sheet_ev
	case $? in
	0) return 0 ;;
	1) return 1 ;;
	esac
	case "$EV" in
	KEY:f | KEY:L) do_follow ;;
	KEY:F) do_find 0 ;;
	KEY:D) do_find 1 ;;
	KEY:v) do_info ;;
	KEY:x) do_empty ;;
	KEY:d) do_remove ;;
	KEY:c) do_vacuum ;;
	KEY:R) do_rotate ;;
	KEY:z) do_compress ;;
	KEY:y) do_copy ;;
	KEY:i) do_new ;;
	KEY:e)
		if ((SHEET == 3)); then
			sel_gi && sq_new "$GI"
		else
			not_here e "editing works on SEARCHES (E opens the conf file)"
		fi
		;;
	KEY:E) do_edit_conf ;;
	KEY:T) sq_count ;;
	KEY:S) do_sudo ;;
	"KEY: ") toggle_mark ;;
	KEY:a) mark_all ;;
	KEY:r)
		action_busy || {
			toast "" ""
			if ((SHEET == 1 && LOADED)) && [[ $JOB != scan ]]; then
				start_errs
			else
				start_scan "refreshed"
			fi
		}
		;;
	esac
	return 0
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'logs: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'logs: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'logs: --list and --check still work without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="LOGS MANAGER"
	TUI_DWG="LOG-019"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	pick_sudo
	lg_bk
	lg_roots

	init_term
	refresh_size
	trap 'bg_cleanup; restore_term' EXIT
	trap on_signal INT TERM HUP
	printf '\e[2J\e[H'
	build_list
	start_scan

	sheet_loop

	bg_cleanup
	leave_term
	((HOSTED)) || printf '\n  %sBye.%s\n\n' "$A" "$R"
	exit "$EXIT_RC"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	case "${1:-}" in
	-h | --help)
		usage
		exit 0
		;;
	-l | --list | --json)
		if [[ $1 == --json || ${2:-} == --json ]]; then print_json; else print_plain; fi
		exit $?
		;;
	--check)
		lg_check "${2:-}"
		exit $?
		;;
	"") ;;
	*)
		printf 'logs: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
