#!/usr/bin/env bash
# ============================================================================
#  LOGS MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Every log in one place: read, follow, search, count errors, free space.
#  Sheets 01 sources  02 errors  03 space  04 searches  05 access  06 shipping
#  Keys   ↑↓ / j k  move   ←→ / Tab / h l  sheet   Space / a  mark sources
#         Enter  view (pager)   L / f  follow live   F  search   m  rate chart
#         D export a range / incident   v details   y copy   S scan as root
#         x empty a file   d remove   c journal vacuum   z compress a rotated file
#         R force logrotate   B bookmark an incident   A schedule a saved search
#         i add (watched path · search)   e edit (search · rule, limits)
#         E edit the conf file   T count   r refresh   / find   ? help   s settings
#         q quit;  from the toolbox: q / b back,  Q / Ctrl-C quit all
#  Flags  -l / --list [--json]  plain tables, or JSON; exit 1: no source
#         --check [NAME…] [--quiet] [--json] [--notify CHANNEL]  count the saved
#         searches; exit 1 when one is over its threshold     -h / --help
#  Env    LOGS_DIRS (a:b folders), LOGS_WATCH, LOGS_SEARCHES, LOGS_INCIDENTS,
#         LOGS_STATE, LOGS_TAIL (500), LOGS_SCAN_MB (16), LOGS_EXPORT_DIR,
#         LOGS_NO_DOCKER, LOGS_BACKEND
#  Needs  tail, awk, find; optional journalctl, docker, logrotate, wevtutil
#  Config settings.conf, watch.conf, searches.conf, incidents.conf next to this script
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
INC_FILE=${LOGS_INCIDENTS:-${SCRIPT_DIR}/incidents.conf}
STATE_DIR=${LOGS_STATE:-${SCRIPT_DIR}/state}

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
for _lg_l in dates docker util net check notify sched files access; do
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
# --check's flags: a lone copy takes one search name and nothing else.
[[ -n ${_CHECK_LIB_LOADED:-} ]] || ck_begin() { CK_QUIET=0 CK_JSON=0 CK_CH="" CK_ONLY=(${2:+"$2"}) CK_HIT=(0) && [[ ${2:-} != -* ]]; }
[[ -n ${_CHECK_LIB_LOADED:-} ]] || ck_want() { [[ -z ${CK_ONLY[0]:-} || ${CK_ONLY[0]} == "$1" ]]; }
[[ -n ${_CHECK_LIB_LOADED:-} ]] || ck_add() { :; }

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."

# --- State ------------------------------------------------------------------
SHEETS=6 # 0 sources  1 errors  2 space  3 saved searches  4 web access  5 shipping
SHEET=0
SEL_MEM=(0 0 0 0 0 0)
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
SHEET_FULL=(SOURCES ERRORS SPACE SEARCHES ACCESS SHIPPING)
SHEET_ABBR=(SRC ERR SPC SAVED WEB SHIP)
SHEET_COUNTED=(1 1 0 1 1 1)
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
CNT=(0 0 0 0 0 0)

LOADED=0     # 1 after the first scan
ERR_STATE="" # "" not run · pending · done
JOB=""       # scan | errs | count | access | act
AC_STATE=""  # the ACCESS sheet: "" not read · done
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
#   kernel  the kernel log; P1 journal | dmesg (where it is read from)
#   event   id = channel; P1 enabled, P2 max bytes, P3 mode, P4 records,
#           P5 ok|denied, BY file size, MT last write
S_KIND=() S_ID=() S_NAME=() S_KEY=() S_ORG=() S_ROOT=() S_LABEL=() S_BY=() S_MT=() S_MTS=()
S_RN=() S_RBY=() S_ROT=() S_RD=() S_ST=() S_P1=() S_P2=() S_P3=() S_P4=() S_P5=() S_LR=()
S_E1=() S_W1=() S_E24=() S_W24=() S_EFL=() S_LN=()
# The last hour in 20 steps: lines and errors per minute; a spike "l|e minutes-ago
# value usual"; the field names of a JSON log.
S_ML=() S_ME=() S_SP=() S_JK=()
S_L24=() S_HE=() S_HW=() # lines in 24 h, and errors / warnings per hour of it ("n n …", oldest first)
SP_ORD=()                # source indices by size, largest first (SPACE sheet)
NSRC=0
# Top repeated error / warning messages (errs_apply), most frequent first.
T_CNT=() T_SRC=() T_LVL=() T_C1=() T_FIRST=() T_LAST=() T_MSG=() T_EX1=() T_EX2=() T_HW=() # T_HW 1 = hardware
# logrotate stanzas and journald limits.
G_FILE=() G_PATS=() G_FREQ=() G_ROT=() G_COMP=() G_SIZE=() G_AGE=() G_DEXT=()
J_STATE=none J_NOTE="" J_USE=-1 J_MAXUSE="" J_KEEP="" J_RET="" J_STORE=""
D_STATE=none
# Log shippers found here: name, running | stopped, config file, targets (PS between), last error.
V_NAME=() V_ST=() V_CONF=() V_TGT=() V_ERR=()
J_FWD=""
# watch.conf and searches.conf (parsed, never sourced).
W_PATH=() W_LABEL=() W_LINE=() W_BADN=0 W_BAD=()
Q_NAME=() Q_SRC=() Q_MODE=() Q_WIN=() Q_SEV=() Q_THR=() Q_PAT=() Q_BAD=() Q_LINE=() Q_LAST=()
Q_CH=() Q_QM=() Q_SCH=() # alert channel, quiet minutes, schedule ("" = none)
C_NAME=() C_EXPR=()      # the scheduled searches (scan)
# incidents.conf: a time range of some sources, with a note.
I_NAME=() I_FROM=() I_TO=() I_SRC=() I_NOTE=() I_BAD=() I_LINE=()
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
# More modes: k = `dmesg -r` (needs boot, local seconds of the start).
#   op=rate   R|bucket|lines|errors, bn buckets of bw seconds from `since` on
#   op=key    time|name|line of every line, at once (the merged follow)
#   tkey=1    op=find prints time|sequence|… in front, for sort
# op=find also: ctx = lines shown around a match ("name: " a match, "name- "
# its context; with one source "> " and "  "), jf = 1 the pattern is a list
# of conditions on JSON fields, LG_SHOW = the fields to print ("*" = each on
# its own line). Hardware errors in kernel lines are H instead of T in scan
# (kidx = the kernel log's own index: its copies elsewhere are not counted).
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
	if (match(l, /msg=audit\(1[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]/))
		return substr(l, RSTART + RLENGTH - 10, 10) + tzm * 60
	return -1
}
function jat(l) { # the JSON object of a line: all of it, or what follows the time stamp ("" = none)
	if (substr(l, 1, 1) == "{") return l
	if (TSE > 0 && substr(l, TSE + 1, 2) == " {") return substr(l, TSE + 2)
	return ""
}
function jstr(s,    v) { # the string at the start of s -> JSV (new lines as \002) and JSR, the rest
	if (!match(s, /^"([^"\\]|\\.)*"/)) return 0
	v = substr(s, 2, RLENGTH - 2)
	JSR = substr(s, RLENGTH + 1)
	if (index(v, "\\")) {
		gsub(/\\\\/, "\001", v)
		gsub(/\\n/, "\002", v)
		gsub(/\\[rt]/, " ", v)
		gsub(/\\"/, "\"", v)
		gsub(/\\\//, "/", v)
		gsub(/\001/, "\\", v)
	}
	JSV = v
	return 1
}
function jflat(s,    d, c, cur, st, n) { # a JSON object -> JK[1..JN] and JV[path] ("a.b.0"); 0 = it is not one
	split("", JV)
	JN = d = 0
	cur = ""
	st = "v"
	while (n++ < 4000) {
		sub(/^[ \t]+/, "", s)
		c = substr(s, 1, 1)
		if (c == "") return 0
		if (c == "}" || c == "]") {
			if (!d || st == "v" && T[d] != "[") return 0
			s = substr(s, 2)
			if (!--d) return (s ~ /^[ \t]*$/)
			st = ","
		} else if (st == ",") {
			if (c != ",") return 0
			s = substr(s, 2)
			st = "k"
			if (T[d] == "[") {
				cur = PX[d] (++I[d])
				st = "v"
			}
		} else if (st == "k") {
			if (!jstr(s)) return 0
			cur = PX[d] JSV
			s = JSR
			if (!sub(/^[ \t]*:/, "", s)) return 0
			st = "v"
		} else if (c == "{" || c == "[") {
			T[++d] = c
			I[d] = 0
			PX[d] = (d > 1 ? cur "." : "")
			s = substr(s, 2)
			st = "k"
			if (c == "[") {
				if (d == 1) return 0
				cur = PX[d] "0"
				st = "v"
			}
		} else {
			if (!d) return 0
			if (c == "\"") {
				if (!jstr(s)) return 0
				s = JSR
			} else {
				if (!match(s, /^[-+.0-9A-Za-z]+/)) return 0
				JSV = substr(s, 1, RLENGTH)
				s = substr(s, RLENGTH + 1)
			}
			if (!(cur in JV)) JK[++JN] = cur
			JV[cur] = JSV
			st = ","
		}
	}
	return 0
}
function jpart(line,    p) { # a JSON object anywhere near the start -> JV, JHEAD (what stood before it)
	p = index(line, "{")
	if (!p || p > 200) return 0
	JHEAD = substr(line, 1, p - 1)
	return jflat(substr(line, p))
}
function jconds(s,    w, o) { # k=v k!=v k~v k>=v … -> CN, CK, CO, CV
	CN = 0
	while (match(s, /^ *[^ =!~<>]+(!=|>=|<=|=|~|<|>)("[^"]*"|[^ "]*)/)) {
		w = substr(s, 1, RLENGTH)
		s = substr(s, RLENGTH + 1)
		sub(/^ +/, "", w)
		match(w, /(!=|>=|<=|=|~|<|>)/)
		CN++
		CK[CN] = substr(w, 1, RSTART - 1)
		CO[CN] = substr(w, RSTART, RLENGTH)
		o = substr(w, RSTART + RLENGTH)
		gsub(/^"|"$/, "", o)
		CV[CN] = o
	}
}
function jmatch(line,    i, k, v, o, w, ok) { # every condition holds
	if (!jpart(line)) return 0
	for (i = 1; i <= CN; i++) {
		k = CK[i]
		o = CO[i]
		w = CV[i]
		if (!(k in JV)) {
			if (o == "!=") continue
			return 0
		}
		v = JV[k]
		gsub(/\002/, " ", v)
		if (ci) v = tolower(v)
		if (o == "=") ok = (v "" == w "")
		else if (o == "!=") ok = (v "" != w "")
		else if (o == "~") ok = (index(v, w) > 0)
		else if (v !~ /^-?[0-9.]+$/) ok = 0
		else if (o == ">=") ok = (v + 0 >= w + 0)
		else if (o == "<=") ok = (v + 0 <= w + 0)
		else if (o == "<") ok = (v + 0 < w + 0)
		else ok = (v + 0 > w + 0)
		if (!ok) return 0
	}
	return 1
}
function shown(line,    i, o, k, v, n, p) { # the line with only the wanted fields (LG_SHOW)
	if (!jpart(line)) return clean(line)
	o = clean(JHEAD)
	if (show == "*") {
		for (i = 1; i <= JN; i++) {
			v = JV[JK[i]]
			n = split(v, p, "\002")
			o = o "\n    " clean(JK[i]) ": " clean(p[1])
			for (k = 2; k <= n; k++) o = o "\n        " clean(p[k])
		}
		return o
	}
	for (i = 1; i <= SN; i++) {
		if (!(SF[i] in JV)) continue
		v = JV[SF[i]]
		gsub(/\002/, " ", v)
		if (v ~ /[ ="]/ || v == "") v = "\"" v "\""
		o = o SF[i] "=" v "  "
	}
	sub(/ +$/, "", o)
	return clean(o)
}
function emit(line, t, nm, hit,    p) {
	p = (multi ? nm (hit ? ": " : "- ") : (ctx ? (hit ? "> " : "  ") : ""))
	if (tkey) p = t "\037" NR "\037" p
	print p (show == "" ? clean(line) : shown(line))
}
function hwerr(low) { # a kernel message that means failing hardware
	if (low ~ /machine check|hardware error|mce: .*(error|corrected)|edac .*(ce|ue|error)|uncorrect(ed|able)|i\/o error|medium error|critical (medium|target|nvme) error/) return 1
	if (low ~ /ata[0-9.]+: .*(exception|failed command|hard resetting|link is slow|sata link down|error)|nvme[0-9n]*.*(timeout|resetting controller|controller is down|abort)|reset (high|super)-?speed usb/) return 1
	return (low ~ /(link is|nic link is|link) down|temperature above threshold|cpu clock throttled|pcie bus error|aer: .*error|nmi: .*(parity|memory)|rejecting i\/o to offline device/)
}
function spike(v, least,    i, j, x, s, m, b) { # v[0..59], newest first -> "minute value usual" ("" = none)
	for (i = 0; i < 60; i++) {
		x = v[i] + 0
		for (j = i; j > 0 && s[j - 1] > x; j--) s[j] = s[j - 1]
		s[j] = x
	}
	m = s[30]
	b = -1
	for (i = 0; i < 60; i++) if (v[i] + 0 >= least && v[i] + 0 >= 4 * (m + 1) && (b < 0 || v[i] + 0 > v[b] + 0)) b = i
	return (b < 0 ? "" : b " " v[b] + 0 " " m)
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
	v = jat(l)
	if (v != "") {
		l = v
		low = tolower(l)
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
	# The audit log: what was denied or failed.
	if (substr(l, 1, 5) == "type=" && index(l, " msg=audit("))
		return (low ~ /^type=anom_|denied|res=failed|res=0( |$)|success=no/ ? 4 : 6)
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
	if (jat(l) != "") {
		l = jat(l)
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
function handle(line, low, t, lv, i, nm, notop,    k, key, msg, hh, hw, ok) {
	if (op == "scan") {
		lines[i]++
		if (t < 0 || t >= now - 86400) l24[i]++
		if (t >= now - 3600 && t <= now + 300) {
			hh = (t > now ? 0 : int((now - t) / 60))
			if (hh > 59) hh = 59
			if (mode == "t" || mode == "k") ml[i, hh]++
			if (lv <= 3) me[i, hh]++
			hot[i] = 1
		}
		if (mode == "t") {
			if (jat(line) != "") {
				njs[i]++
				lastj[i] = jat(line)
			}
			if (line ~ /" [1-5][0-9][0-9] [0-9-]+( |$)/ || index(line, "http.log.access") || index(line, "\"DownstreamStatus\"") || line ~ /"status": ?"?[1-5][0-9][0-9]"?[,}]/ && line ~ /"(request|request_uri|uri|path)":/) nac[i]++
		}
		hw = 0
		if (i == kidx || index(low, " kernel:") && kidx == "") hw = hwerr(low)
		if (hw && lv > 4) lv = 4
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
		if (hw) mhw[key] = 1
		return
	}
	if (op == "key") {
		print t "\037" nm "\037" clean(substr(line, 1, 3900))
		fflush()
		return
	}
	if (op == "rate") {
		if (t < since || t >= since + bn * bw) return
		k = int((t - since) / bw)
		rl[k]++
		if (lv <= 3) re_[k]++
		return
	}
	ok = passes(line, low, t, lv)
	if (ok) {
		cnt++
		per[i]++
	}
	if (op != "find") return
	if (!ctx) {
		if (ok) emit(line, t, nm, 1)
		return
	}
	if (ok) {
		if (gap && shownany) print "--"
		for (k = hn - 1; k >= 0; k--) emit(hl[(hp - k + ctx) % ctx], ht[(hp - k + ctx) % ctx], nm, 0)
		hn = gap = 0
		shownany = 1
		emit(line, t, nm, 1)
		after = ctx
	} else if (after > 0) {
		after--
		emit(line, t, nm, 0)
	} else {
		hp = (hp + 1) % ctx
		hl[hp] = line
		ht[hp] = t
		if (hn < ctx) hn++
		else gap = 1
	}
}
function passes(line, low, t, lv) {
	if (t >= 0) {
		if (since && t < since) return 0
		if (until && t > until) return 0
	} else if (since || until) undated++
	if (force != "p" && lv > floor) return 0
	if (jf) return jmatch(line)
	if (pat != "") {
		if (re) return ((ci ? low : line) ~ pat)
		return (index((ci ? low : line), pat) > 0)
	}
	return 1
}
function kline(l,    lv, t, line) { # <6>[  123.456789] text
	lv = 6
	if (match(l, /^<[0-9]+>/)) {
		lv = substr(l, 2, RLENGTH - 2) % 8
		if (lv < 2) lv = 2
		l = substr(l, RLENGTH + 1)
	}
	t = last
	if (match(l, /^\[ *[0-9]+\.[0-9]+\] ?/)) {
		t = substr(l, 2, RLENGTH - 2)
		sub(/^ +/, "", t)
		t = boot + int(t + 0)
		l = substr(l, RLENGTH + 1)
	}
	last = t
	line = fmt(t) " kernel: " l
	TSE = 19
	TSF = 0
	handle(line, tolower(line), t, lv, idx, name, 0)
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
	} else handle(line, tolower(line), t, lv, idx, name, (id == "kernel" && kidx != "" && idx != kidx))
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
	ctx += 0
	show = ENVIRON["LG_SHOW"]
	if (show != "" && show != "*") SN = split(show, SF, /[ ,]+/)
	if (jf) jconds(pat)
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
		if (idx != wasidx) {
			hn = after = 0
			gap = 1
		}
		wasidx = idx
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
	if (mode == "k") {
		kline($0)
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
			# The last hour: lines and errors per minute, as 20 steps of 3 minutes.
			mls = mes = sp = keys = ""
			if (i in hot) {
				lsum = 0
				for (hh = 0; hh < 60; hh++) {
					va[hh] = ml[i, hh] + 0
					vb[hh] = me[i, hh] + 0
					lsum += va[hh]
				}
				for (hh = 57; hh >= 0; hh -= 3) {
					if (lsum) mls = mls (hh < 57 ? " " : "") int((va[hh] + va[hh + 1] + va[hh + 2] + 2) / 3)
					mes = mes (hh < 57 ? " " : "") int((vb[hh] + vb[hh + 1] + vb[hh + 2] + 2) / 3)
				}
				sp = spike(vb, 5)
				if (sp != "") sp = "e " sp
				else {
					sp = spike(va, 20)
					if (sp != "") sp = "l " sp
				}
			}
			fl = (und[i] ? "u" : "")
			if (njs[i] * 2 > lines[i]) {
				fl = fl "j"
				if (jflat(lastj[i])) for (k = 1; k <= JN && k <= 16; k++) keys = keys (k > 1 ? " " : "") clean(JK[k])
			}
			if (nac[i] * 2 > lines[i]) fl = fl "a"
			printf "C%s%s%s%d%s%d%s%d%s%d%s%s%s%d%s%d%s%s%s%s", US, i, US, c1[i, "e"], US, c1[i, "w"], US, c24[i, "e"], US, c24[i, "w"], US, fl, US, lines[i], US, l24[i], US, he, US, hw
			printf "%s%s%s%s%s%s%s%s\n", US, mls, US, mes, US, sp, US, keys
		}
		for (key in mc) {
			split(key, kp, SUBSEP)
			printf "%s%s%d%s%s%s%s%s%d%s%d%s%d%s%s%s%s%s%s\n", (key in mhw ? "H" : "T"), US, mc[key], US, kp[1], US, kp[2], US, m1[key], US, mfirst[key], US, mlast[key], US, kp[3], US, mex1[key], US, clean(substr(mex2[key], 1, 300))
		}
	} else if (op == "rate") {
		for (k = 0; k < bn; k++) printf "R%s%d%s%d%s%d\n", US, k, US, rl[k], US, re_[k]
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
	journal: | oslog: | kernel:) return 0 ;;
	journal:*) [[ $id =~ $re_u ]] ;;
	docker:*) [[ $id =~ $re_d ]] ;;
	event:*) [[ $id =~ $re_e ]] ;;
	*) return 1 ;;
	esac
}

# searches.conf: name|sources|mode|window|severity|threshold|pattern
#   name       letters, digits, . _ - (at most 40)
#   sources    ;-separated keys: file:/path  journal:  journal:UNIT
#              docker:NAME  event:CHANNEL  kernel:  oslog:
#   mode       text | text-cs | regex | regex-cs | json | json-cs
#              (-cs = case-sensitive; json: the pattern is conditions on fields)
#   window     30m 1h 7d 1w | today | all | new (what came since the last --check)
#   severity   any debug info notice warn err crit   (this level or worse)
#   threshold  --check exits 1 when the count is above it; options may follow:
#              5,notify=CHANNEL,quiet=60  (alert there, at most once in 60 minutes)
#   pattern    the rest of the line (may hold |); empty = every line
lg_json_ok() { # text : 0 when it is a list of conditions ("status>=500 level=error")
	local t=$1 re='^ *[^ =!~<>"]+(!=|>=|<=|=|~|<|>)("[^"]*"|[^ "]*)( +|$)'
	[[ -n $t ]] || return 1
	while [[ -n $t ]]; do
		[[ $t =~ $re ]] || return 1
		t=${t:${#BASH_REMATCH[0]}}
	done
	return 0
}

lg_sq_parse() { # line -> P_NAME P_SRC P_MODE P_WIN P_SEV P_THR P_CH P_QM P_PAT; 1 + P_BAD when invalid
	local rest k re_n='^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$' re_w='^[0-9]{1,6}[mhdw]$' re_t='^[0-9]{1,9}$'
	P_BAD="" P_NAME="" P_SRC="" P_MODE="" P_WIN="" P_SEV="" P_THR="" P_PAT="" P_CH="" P_QM=""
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
	case $P_MODE in text | text-cs | regex | regex-cs | json | json-cs) ;; *)
		P_BAD="mode must be text, regex or json, or one of them with -cs"
		return 1
		;;
	esac
	case $P_WIN in all | today | new) ;; *)
		[[ $P_WIN =~ $re_w ]] || {
			P_BAD="window must be like 30m, 1h, 7d, today, all or new"
			return 1
		}
		;;
	esac
	[[ -n $P_SEV ]] && lg_floor "$P_SEV" || {
		P_BAD="severity must be any, debug, info, notice, warn, err or crit"
		return 1
	}
	rest=""
	[[ $P_THR == *,* ]] && rest=${P_THR#*,} P_THR=${P_THR%%,*}
	[[ $P_THR =~ $re_t ]] || {
		P_BAD="threshold must be a number"
		return 1
	}
	while [[ -n $rest ]]; do
		k=${rest%%,*}
		if [[ $k == "$rest" ]]; then rest=""; else rest=${rest#*,}; fi
		case $k in
		notify=*) P_CH=${k#*=} ;;
		quiet=*) P_QM=${k#*=} ;;
		*) P_CH="?" ;;
		esac
	done
	if [[ -n $P_CH && ! $P_CH =~ $re_n || -n $P_QM && ! $P_QM =~ ^[0-9]{1,5}$ ]]; then
		P_BAD="threshold options are notify=CHANNEL and quiet=MINUTES"
		return 1
	fi
	if [[ $P_MODE == regex* && -n $P_PAT ]]; then
		[[ "" =~ $P_PAT ]] 2>/dev/null
		if (($? == 2)); then
			P_BAD="the pattern is not a valid regular expression"
			return 1
		fi
	fi
	if [[ $P_MODE == json* ]] && ! lg_json_ok "$P_PAT"; then
		P_BAD="a json pattern is conditions like status>=500 level=error"
		return 1
	fi
	return 0
}

load_searches() { # searches.conf -> Q_*; a bad line stays listed (Q_BAD), never run
	local line t n=0 i dup
	local -a old_n=("${Q_NAME[@]}") old_l=("${Q_LAST[@]}")
	Q_NAME=() Q_SRC=() Q_MODE=() Q_WIN=() Q_SEV=() Q_THR=() Q_PAT=() Q_BAD=() Q_LINE=() Q_LAST=() Q_CH=() Q_QM=() Q_SCH=()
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
		Q_CH+=("$P_CH")
		Q_QM+=("$P_QM")
	done <"$SEARCH_FILE"
	lg_q_sched
	return 0
}

lg_q_sched() { # the schedules the scan found -> Q_SCH
	local i k
	Q_SCH=()
	for ((i = 0; i < ${#Q_NAME[@]}; i++)); do
		Q_SCH[i]=""
		for ((k = 0; k < ${#C_NAME[@]}; k++)); do [[ ${C_NAME[$k]} == "${Q_NAME[$i]}" ]] && Q_SCH[i]=${C_EXPR[$k]}; done
	done
	return 0
}

# incidents.conf: name|from|to|sources|note, one per line, parsed like the others.
#   from, to   YYYY-MM-DD HH:MM (local time)
lg_inc_parse() { # line -> P_NAME P_FROM P_TO P_SRC P_PAT (the note); 1 + P_BAD when invalid
	local rest k a re_n='^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$' re_d='^[0-9]{4}-'
	P_BAD="" P_NAME="" P_FROM="" P_TO="" P_SRC="" P_PAT=""
	if [[ $1 == *[[:cntrl:]]* ]]; then
		P_BAD="control characters"
		return 1
	fi
	IFS='|' read -r P_NAME P_FROM P_TO P_SRC P_PAT <<EOF
$1
EOF
	[[ $P_NAME =~ $re_n ]] || {
		P_BAD="bad name"
		P_NAME=${P_NAME:0:40}
		return 1
	}
	if [[ $P_FROM =~ $re_d && $P_TO =~ $re_d ]] && lg_tpoint "$P_FROM" && a=$TP && lg_tpoint "$P_TO" && ((TP >= a)); then
		:
	else
		P_BAD="from and to must be YYYY-MM-DD HH:MM, in that order"
		return 1
	fi
	rest=$P_SRC
	[[ -n $rest ]] || P_BAD="no sources"
	while [[ -n $rest ]]; do
		k=${rest%%;*}
		if [[ $k == "$rest" ]]; then rest=""; else rest=${rest#*;}; fi
		lg_key_ok "$k" || P_BAD="bad source \"$k\""
	done
	[[ -z $P_BAD ]]
}

load_incidents() { # incidents.conf -> I_*; a bad line stays listed
	local line t n=0
	I_NAME=() I_FROM=() I_TO=() I_SRC=() I_NOTE=() I_BAD=() I_LINE=()
	[[ -r $INC_FILE ]] || return 0
	while IFS= read -r line || [[ -n $line ]]; do
		n=$((n + 1))
		line=${line%$'\r'}
		lg_trim t "$line"
		[[ -z $t || $t == \#* ]] && continue
		lg_inc_parse "$line"
		[[ -n $P_BAD && -z $P_NAME ]] && P_NAME="line $n"
		I_NAME+=("$P_NAME") I_FROM+=("$P_FROM") I_TO+=("$P_TO") I_SRC+=("$P_SRC") I_NOTE+=("$P_PAT")
		I_BAD+=("${P_BAD:+line $n: $P_BAD}") I_LINE+=("$line")
	done <"$INC_FILE"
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

# The kernel log: from the journal when there is one, else the ring buffer.
KERN="" BOOT=0
lg_kern() { # -> KERN (journal | dmesg), BOOT (local seconds of the start, for dmesg)
	local up=0 f=/proc/uptime
	KERN=dmesg
	[[ -n ${LOGS_FIXTURES:-} ]] && f=$LOGS_FIXTURES/uptime
	if [[ -z ${LOGS_NO_JOURNAL:-} ]] && lg_has journalctl && [[ -n ${LOGS_FIXTURES:-} || -d /run/log/journal || -d /var/log/journal ]]; then
		KERN=journal
	elif [[ -r $f ]]; then
		read -r up _ <"$f"
		up=${up%%.*}
		[[ $up =~ ^[0-9]+$ ]] && BOOT=$((NOWL - up))
	fi
}

# What a search looks for. lg_f_reset before every use: no filter of the last one stays.
FS_KEYS=() FS_NAMES=()
lg_f_reset() {
	F_SINCE=0 F_UNTIL=0 F_FLOOR=9 F_PAT="" F_RE=0 F_CI=1
	F_JSON=0 F_CTX=0 F_SHOW="" F_SORT=0 F_NEW=0
}
lg_f_reset

# --- "New since the last check" --------------------------------------------------
# --check keeps a position per source of a search in STATE_DIR/NAME.pos and reads
# on from there. A file is known by its first and last 256 bytes before the
# position, not by size or name: renamed by logrotate, compressed, copied and
# truncated or emptied, its unread rest is found, then every copy made since, then
# the live file. The position moves only after the count is finished, so a run that
# is stopped loses nothing. A last line without its end waits for the next check.
#   NW_T/p.N   the new position of source N (absent: the old one stays)
#   NW_T/gap.N retry.N fail.N first.N   what happened, for the caller
NW_T="" NW_KEY=() NW_POS=() NW_AT=0 NW_HELD=0

lg_pos_file() { # search name -> NF: capitals marked, since a disk may not tell them apart
	local i c
	NF=""
	for ((i = 0; i < ${#1}; i++)); do
		c=${1:i:1}
		case $c in [[:upper:]]) c+="=" ;; esac
		NF+=$c
	done
	NF="$STATE_DIR/$NF.pos"
}

lg_pos_load() { # search name -> NW_KEY / NW_POS, NW_AT (last alert), NW_HELD (matches not told yet)
	local a b
	NW_KEY=() NW_POS=() NW_AT=0 NW_HELD=0
	lg_pos_file "$1"
	[[ -r $NF ]] || return 0
	while IFS= read -r a; do
		b=${a#* }
		case $a in
		"at "*) [[ $b =~ ^[1-9][0-9]{0,11}$ ]] && NW_AT=$b ;;
		"held "*) [[ $b =~ ^[1-9][0-9]{0,11}$ ]] && NW_HELD=$b ;;
		"pos "*)
			NW_KEY+=("${b%%"$US"*}")
			NW_POS+=("${b#*"$US"}")
			;;
		esac
	done <"$NF"
	return 0
}

lg_pos_of() { # key -> NWP, its saved position; 1 when there is none
	local k
	NWP=""
	for ((k = 0; k < ${#NW_KEY[@]}; k++)); do
		[[ ${NW_KEY[$k]} == "$1" ]] && NWP=${NW_POS[$k]} && return 0
	done
	return 1
}

lg_pos_save() { # search name : NW_AT, NW_HELD and the new positions, in one step
	local i p t NWP
	[[ -n ${GATE:-} ]] && return 0 # a dry run or read-only: the position stays
	lg_pos_file "$1"
	t="$NF.tmp.$$"
	(
		umask 077
		mkdir -p -- "$STATE_DIR" && {
			printf 'at %s\nheld %s\n' "$NW_AT" "$NW_HELD"
			for ((i = 0; i < ${#FS_KEYS[@]}; i++)); do
				p=""
				if [[ -n $NW_T && -s $NW_T/p.$i ]]; then
					p=$(<"$NW_T/p.$i")
				elif lg_pos_of "${FS_KEYS[$i]}"; then
					p=$NWP
				fi
				[[ -n $p ]] && printf 'pos %s%s%s\n' "${FS_KEYS[$i]}" "$US" "$p"
			done
			true
		} >"$t"
	) 2>/dev/null && mv -f -- "$t" "$NF" 2>/dev/null && return 0
	rm -f -- "$t" 2>/dev/null
	return 1
}

lg_pos_lock() { # search name -> LOCK ("" = none needed); 1 = another check of it runs, or no folder
	LOCK=""
	[[ -n ${GATE:-} ]] || lg_mode_on && return 0
	declare -F ut_lock >/dev/null || return 0
	lg_pos_file "$1"
	mkdir -p -- "$STATE_DIR" 2>/dev/null
	ut_lock "$NF.lock" 30 || return 1
	LOCK=$NF.lock
}

lg_stat() { # file -> ST_I (inode), ST_S (bytes); 1 when it is not there
	ST_I="" ST_S=""
	read -r ST_I _ _ _ _ ST_S _ < <(lg_rd "$1" env LC_ALL=C ls -dlniL -- "$1" 2>/dev/null)
	[[ $ST_I =~ ^[0-9]+$ && $ST_S =~ ^[0-9]+$ ]]
}

lg_range() { # file start count(- = to the end) : these bytes of it, unpacked when it is compressed
	local -a cut=(head -c "$3")
	[[ $3 == - ]] && cut=(cat)
	lg_catv "$1"
	if [[ ${CATV[0]} == cat ]]; then
		lg_rd "$1" tail -c "+$(($2 + 1))" -- "$1" | "${cut[@]}"
	else
		lg_rd "$1" "${CATV[@]}" | tail -c "+$(($2 + 1))" | "${cut[@]}"
	fi
}

lg_print_of() { # file bytes -> FP, the sums of the first and the last 256 of its first BYTES bytes
	local n=$(($2 < 256 ? $2 : 256))
	FP=$({
		lg_range "$1" 0 "$n" | cksum
		lg_range "$1" $(($2 - n)) "$n" | cksum
	} 2>/dev/null)
	FP=${FP//[$'\n\t ']/-}
}

lg_line_end() { # file start size -> LE, where the last complete line of that part ends
	local a=$(($2 > $3 - 65536 ? $2 : $3 - 65536)) l=0 n=0
	LE=$3
	((LE > $2)) || return 0
	read -r l n < <({
		lg_range "$1" "$a" $(($3 - a)) | LC_ALL=C tr '\000' '?'
		printf x
	} 2>/dev/null | LC_ALL=C awk -v BINMODE=3 '{ l = length($0) } END { print l - 1, NR }')
	# A line longer than 64 KB is taken in pieces: it must not stop the log.
	((n <= 1 && a > $2)) || LE=$(($3 - l))
}

lg_new_part() { # file start count : that part behind a marker
	[[ $3 == 0 ]] && return 0
	lg_mark "$NWN" "$NWM" t 0 ""
	lg_range "$1" "$2" "$3"
}

lg_new_file() { # path : its new lines
	local f=$1 ino="" off=0 fp="" i base=-1 st=0 live=1 q lastp=""
	local -a sp=()
	lg_stat "$f" || live=0
	LE=0
	if [[ -z $NWP ]]; then # the first time: from here on
		: >"$TD/first.$NWN"
		((live)) && lg_line_end "$f" 0 "$ST_S"
	else
		IFS=$US read -r ino off fp <<<"$NWP"
		[[ $off =~ ^[0-9]{1,18}$ ]] || off=0
		FP=""
		((live && ST_S >= off)) && lg_print_of "$f" "$off"
		if ((live && ST_S >= off)) && [[ $ST_I == "$ino" && $FP == "$fp" ]]; then
			st=$off
		else
			# Rotated or emptied. A copy that is being compressed has a twin: one is enough.
			lg_sibs "$f"
			for ((i = 0; i < ${#SIB_P[@]}; i++)); do
				q=${SIB_P[$i]%.*}
				((SIB_C[i])) && [[ $q != "$f" && -e $q ]] && continue
				sp+=("${SIB_P[$i]}")
			done
			for ((i = ${#sp[@]} - 1; i >= 0 && base < 0; i--)); do
				if ((off == 0)); then
					lg_stat "${sp[$i]}" && [[ $ST_I == "$ino" ]] && base=$i
				else
					lg_print_of "${sp[$i]}" "$off"
					[[ $FP == "$fp" ]] && base=$i
				fi
			done
			live=1
			lg_stat "$f" || live=0
			if ((base < 0 && live && off > 0 && ST_S >= off)); then
				lg_print_of "$f" "$off"
				[[ $FP == "$fp" ]] && st=$off base=-2 # the same text in a new file
			fi
			if ((base >= 0)); then
				lg_new_part "${sp[$base]}" "$off" -
				lastp=${sp[$base]}
			elif ((base == -1 && off > 0)); then
				: >"$TD/gap.$NWN" # what was unread of the old file is gone
			fi
			for ((i = (base < 0 ? 0 : base + 1); i < ${#sp[@]} && base != -2; i++)); do
				# Nothing matched: what was written since the last check is new.
				((base < 0)) && [[ $NF -nt ${sp[$i]} ]] && continue
				lg_new_part "${sp[$i]}" 0 -
				lastp=${sp[$i]}
			done
		fi
		LE=$st
		if ((live)); then
			lg_line_end "$f" "$st" "$ST_S"
			lg_new_part "$f" "$st" $((LE - st))
		fi
	fi
	FP=""
	if ((live)); then
		ino=$ST_I
		lg_print_of "$f" "$LE"
		# Rotated or emptied while it was read: this count is not trusted.
		if ! lg_stat "$f" || [[ $ST_I != "$ino" ]] || ((ST_S < LE)); then
			: >"$TD/retry.$NWN"
			return 0
		fi
	elif lg_stat "$f"; then
		: >"$TD/retry.$NWN"
		return 0
	elif [[ -n $lastp ]]; then # no live file yet: the position is the end of the newest copy
		LE=$(lg_range "$lastp" 0 - 2>/dev/null | wc -c)
		LE=${LE//[!0-9]/}
		lg_print_of "$lastp" "$LE"
		lg_stat "$lastp"
		ino=$ST_I
	elif [[ -n $NWP ]]; then
		return 0 # nothing there, nothing to move
	fi
	printf '%s%s%s%s%s\n' "$ino" "$US" "$LE" "$US" "$FP" >"$TD/p.$NWN"
}

lg_new_journal() { # kind unit : by cursor
	local tf="$TD/c.$NWN" lv=""
	local -a cmd=(journalctl --no-pager -q -o short-iso --show-cursor)
	if [[ $1 == kernel ]]; then cmd+=(_TRANSPORT=kernel); elif [[ -n $2 ]]; then cmd+=(-u "$2"); fi
	((F_FLOOR <= 7)) && cmd+=(-p "$F_FLOOR") lv=p
	[[ $LG_ELEV == n ]] && cmd=(sudo -n "${cmd[@]}")
	: >"$tf"
	if [[ -z $NWP ]]; then
		: >"$TD/first.$NWN"
		"${cmd[@]}" -n 1 >"$tf.1" 2>"$tf.e"
		[[ -s $tf.e ]] && : >"$TD/fail.$NWN"
		LC_ALL=C awk '/^-- cursor: / { c = substr($0, 12) } END { print (c == "" ? "-" : c) }' "$tf.1" >"$tf"
	else
		[[ $NWP != - ]] && cmd+=(--after-cursor "$NWP")
		lg_mark "$NWN" "$NWM" t 0 "$lv"
		"${cmd[@]}" 2>"$tf.e" | LC_ALL=C awk -v f="$tf" '/^-- cursor: / { print substr($0, 12) >f; next } { print }'
		[[ -s $tf.e ]] && : >"$TD/fail.$NWN"
	fi
	[[ -s $tf && ! -e $TD/fail.$NWN ]] && cat -- "$tf" >"$TD/p.$NWN"
	return 0
}

lg_new_docker() { # container : by the time stamp of its last line and how many lines had it
	local tf="$TD/d.$NWN" at n
	if [[ -z $NWP ]]; then
		: >"$TD/first.$NWN"
		ut_tmo 60 dk logs --timestamps --tail 1 "$1" >"$tf" 2>&1 || {
			: >"$TD/fail.$NWN"
			return 0
		}
		LC_ALL=C awk '/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T/ { t = $1 } END { print (t == "" ? "-" : t " 1") }' "$tf" >"$TD/p.$NWN"
		return 0
	fi
	read -r at n <<<"$NWP"
	local -a cmd=(logs --timestamps)
	[[ $at == - ]] || cmd+=(--since "$at")
	lg_mark "$NWN" "$NWM" t 0 ""
	{ ut_tmo 120 dk "${cmd[@]}" "$1" 2>&1 || : >"$TD/fail.$NWN"; } | LC_ALL=C awk -v at="$at" -v n="${n:-0}" -v f="$tf" '
		!/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T/ { print; next }
		at != "-" && $1 "" < at "" { next }
		at != "-" && $1 == at && s < n { s++; next }
		{ if ($1 == l) c++; else { l = $1; c = ($1 == at ? n + 1 : 1) }; print }
		END { if (l != "") print l, c >f }'
	[[ -s $tf && ! -e $TD/fail.$NWN ]] && cat -- "$tf" >"$TD/p.$NWN"
	return 0
}

lg_new_dmesg() { # the ring buffer: by the time in front of its last line and how many had it
	local at n b boot=-
	[[ -r /proc/sys/kernel/random/boot_id ]] && read -r boot </proc/sys/kernel/random/boot_id
	lg_cap dmesg lg_el dmesg -r >"$TD/k.$NWN" 2>/dev/null || {
		: >"$TD/fail.$NWN"
		return 0
	}
	read -r at n b <<<"$NWP"
	[[ -z $at ]] && : >"$TD/first.$NWN"
	lg_mark "$NWN" "$NWM" k 0 ""
	[[ -n $at && $b != "$boot" ]] && at=0 n=0 # a restart: the times start over, everything is new
	LC_ALL=C awk -v id="$boot" -v at="${at:-0}" -v n="${n:-0}" -v first="$((${#at} == 0))" -v f="$TD/p.$NWN" '
		{
			r[NR] = $0
			x = $0
			sub(/^<[0-9]+>/, "", x)
			sub(/^\[ */, "", x)
			sub(/\].*$/, "", x)
			t[NR] = p = (x ~ /^[0-9]+\.[0-9]+$/ ? x : p)
		}
		END {
			if (NR && t[NR] + 0 < at + 0) at = n = 0
			for (i = 1; i <= NR; i++) {
				if (!first && (t[i] + 0 > at + 0 || t[i] + 0 == at + 0 && ++s > n)) print r[i]
				if (i > 1 && t[i] == t[i - 1]) c++
				else c = 1
			}
			print (NR ? t[NR] : 0), c + 0, id >f
		}' "$TD/k.$NWN"
}

lg_new_event() { # channel : by record number
	local a last=0
	# The newest record first: in a log that was cleared the numbers may start over.
	nt_nopc wevtutil qe "$1" /f:RenderedXml /c:1 /rd:true >"$TD/e.$NWN" 2>/dev/null || {
		: >"$TD/fail.$NWN"
		return 0
	}
	a=$(LC_ALL=C awk 'match($0, /<EventRecordID>[0-9]+/) { print substr($0, RSTART + 15, RLENGTH - 15); exit }' "$TD/e.$NWN")
	[[ $a =~ ^[0-9]{1,18}$ ]] || a=0
	if [[ -z $NWP ]]; then
		: >"$TD/first.$NWN"
	else
		[[ $NWP =~ ^[0-9]{1,18}$ ]] && ((NWP <= a)) && last=$NWP
		# One block at most, the oldest first; the next check goes on from there.
		((last > 0 && a - last > ${LOGS_EVENT_MAX:-5000})) && a=$((last + ${LOGS_EVENT_MAX:-5000}))
		lg_mark "$NWN" "$NWM" w 0 ""
		((a > last)) && nt_nopc wevtutil qe "$1" /f:RenderedXml /rd:true "/c:${LOGS_EVENT_MAX:-5000}" \
			"/q:*[System[EventRecordID>$last and EventRecordID<=$a]]" 2>/dev/null
	fi
	printf '%s\n' "$a" >"$TD/p.$NWN"
}

lg_new() { # key ord name : lg_feed for the window "new"
	local key=$1 id=${1#*:} NWN=$2 NWM=$3 NWP="" a TD=$NW_T
	lg_pos_of "$key"
	case $key in
	file:*) lg_new_file "$id" ;;
	journal:*) lg_new_journal journal "$id" ;;
	kernel:) if [[ $KERN == journal ]]; then lg_new_journal kernel ""; else lg_new_dmesg; fi ;;
	docker:*) lg_new_docker "$id" ;;
	event:*) lg_new_event "$id" ;;
	oslog:)
		a=$((NOWL - TZOFF * 60 - 5)) # the log is written with a short delay
		if [[ $NWP =~ ^[0-9]{1,12}$ ]]; then
			lg_mark "$NWN" "$NWM" t 0 ""
			ut_tmo 180 log show --style compact --start "@$NWP" --end "@$a" || {
				: >"$TD/fail.$NWN"
				return 0
			}
		else
			: >"$TD/first.$NWN"
		fi
		printf '%s\n' "$a" >"$TD/p.$NWN"
		;;
	esac
	return 0
}

lg_feed() { # key ord name : one source's lines behind a marker (find / count / export)
	local key=$1 n=$2 nm=$3 kind=${1%%:*} id=${1#*:} i e1 e2 force="" q="" lv="" md=t
	local -a cmd
	if ((F_NEW)); then
		lg_new "$key" "$n" "$nm"
		return
	fi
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
	journal | kernel)
		if [[ $kind == kernel && $KERN == dmesg ]]; then
			lg_mark "$n" "$nm" k 0 ""
			lg_cap dmesg lg_el dmesg -r
			return 0
		fi
		# Lines around a match need every level, so its JSON with the level of each.
		((F_CTX && F_FLOOR <= 7)) && md=j
		cmd=(journalctl --no-pager -q -o short-iso)
		[[ $md == j ]] && cmd=(journalctl --no-pager -q -o json)
		[[ -n $id ]] && cmd+=(-u "$id")
		[[ $kind == kernel ]] && cmd+=(_TRANSPORT=kernel)
		((F_SINCE > 0)) && cmd+=(--since "@$e1")
		((F_UNTIL > 0)) && cmd+=(--until "@$e2")
		if ((F_FLOOR <= 7)) && [[ $md == t ]]; then
			cmd+=(-p "$F_FLOOR")
			force=p
		fi
		lg_mark "$n" "$nm" "$md" 0 "$force"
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
		[[ -n $lv ]] && ((! F_CTX)) && q="${q:+$q and }$lv"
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
		if ((F_FLOOR <= 3 && ! F_CTX)); then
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
	for i in "${FS_KEYS[@]}"; do [[ $i == kernel: ]] && lg_kern; done
	{
		for ((i = 0; i < ${#FS_KEYS[@]}; i++)); do lg_feed "${FS_KEYS[$i]}" "$i" "${FS_NAMES[$i]}"; done
	} 2>/dev/null | LG_NONCE=$LG_NONCE LG_PAT=$F_PAT LG_SHOW=$F_SHOW LG_MAP="" LC_ALL=C awk -v op="$op" -v now="$NOWL" -v tzm="$TZOFF" \
		-v jf="$F_JSON" -v ctx="$F_CTX" -v tkey="$F_SORT" -v boot="$BOOT" -v kidx="" -v bn="${F_BN:-0}" -v bw="${F_BW:-0}" -v cy="$CY" -v cm="$CM" -v cd="$CD" -v since="$F_SINCE" -v until="$F_UNTIL" -v floor="$F_FLOOR" \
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
		kernel:) FS_NAMES+=("kernel") ;;
		*) FS_NAMES+=("${k#*:}") ;;
		esac
	done
}

lg_key_usable() { # key : 0 when its lines can be fetched here and now
	case $1 in
	file:*) [[ -r ${1#file:} ]] || { [[ $LG_ELEV == n ]] && sudo -n true 2>/dev/null; } ;;
	journal:*) lg_has journalctl ;;
	kernel:) lg_has dmesg || lg_has journalctl ;;
	docker:*) lg_has docker ;;
	event:*) lg_has wevtutil ;;
	oslog:) lg_has log ;;
	*) return 1 ;;
	esac
}

lg_mode_set() { # saved-search mode -> F_RE / F_CI
	F_RE=0 F_CI=1 F_JSON=0
	case $1 in regex*) F_RE=1 ;; json*) F_JSON=1 ;; esac
	case $1 in *-cs) F_CI=0 ;; esac
}

lg_q_set() { # saved-search index : its filters -> F_*, FS_*; 1 when the window is bad
	lg_f_reset
	if [[ ${Q_WIN[$1]} == new ]]; then
		F_NEW=1
	else
		lg_window "${Q_WIN[$1]}" || return 1
		F_SINCE=$W_SINCE F_UNTIL=$W_UNTIL
	fi
	lg_floor "${Q_SEV[$1]}" || return 1
	F_FLOOR=$FL
	F_PAT=${Q_PAT[$1]}
	lg_mode_set "${Q_MODE[$1]}"
	lg_keys_split "${Q_SRC[$1]}"
}

lg_new_open() { # search name : its positions, and a folder for the new ones
	lg_pos_load "$1"
	NW_T=""
	lg_tmpdir || return 1
	NW_T=$TMPJ
}

lg_new_close() {
	local TD=$NW_T
	[[ -n $TD ]] && rm -rf -- "${TD:?}" 2>/dev/null
	NW_T="" F_NEW=0
}

lg_q_count() { # the search of lg_q_set -> QCNT ("" = failed); QFIRST 1 = every source is seen for the first time; QNOTE
	local und ns i try f=0 n=0 TD=$NW_T
	QCNT="" QFIRST=0 QNOTE=""
	for try in 1 2 3; do
		if ((F_NEW)); then # each try has its own folder
			NW_T="$TD/$try"
			mkdir -- "$TD/$try" 2>/dev/null || return 1
		fi
		read -r QCNT und ns <<EOF
$(lg_find_run count /dev/stdout "")
EOF
		((F_NEW)) || break
		# A log was rotated while it was read: count again, nothing was kept yet.
		f=0
		for i in "$NW_T"/retry.*; do [[ -e $i ]] && f=1; done
		((f)) || break
	done
	case $QCNT in "" | *[!0-9]*) QCNT="" ;; esac
	((F_NEW)) || return 0
	((f)) && QCNT="" QNOTE="a log keeps changing while it is read"
	for ((i = 0; i < ${#FS_KEYS[@]}; i++)); do
		[[ -e $NW_T/first.$i ]] && n=$((n + 1))
		[[ -e $NW_T/gap.$i ]] && QNOTE+="${QNOTE:+; }${FS_NAMES[$i]} was emptied or its old copy is gone, unread lines may be lost"
		[[ -e $NW_T/fail.$i ]] && QNOTE+="${QNOTE:+; }${FS_NAMES[$i]} could not be read"
	done
	((n == ${#FS_KEYS[@]})) && QFIRST=1
	return 0
}

# Tell the channel of a search. In the quiet time after an alert, or when the
# sending failed, the matches of a "new" search are kept (NW_HELD) and told with
# the next alert. The lines themselves are never sent: they can hold secrets.
lg_alert() { # saved-search index count over(0/1) -> QALERT, what to say about it
	local q=$1 n=$2 ch=${CK_CH:-${Q_CH[$1]}} qm=$((10#${Q_QM[$1]:-0})) rc=1 tot=$2 b
	QALERT="" UT_AT=0
	[[ -n $ch ]] || return 0
	[[ ${Q_WIN[$q]} == new ]] && tot=$((n + NW_HELD))
	(($3 || tot > n)) || return 0
	if [[ -n ${GATE:-} ]] || lg_mode_on; then
		QALERT="dry run or read-only, not sent to $ch"
		return 0
	fi
	declare -F ut_now >/dev/null && ut_now
	NT_ERR="needs lib/notify.sh from the toolbox"
	if ((qm > 0 && UT_AT >= NW_AT && UT_AT - NW_AT < qm * 60)); then
		rc=3
	elif [[ -n ${_NOTIFY_LIB_LOADED:-} ]]; then
		b="$tot matches in ${Q_WIN[$q]} (threshold ${Q_THR[$q]})"
		[[ ${Q_WIN[$q]} == new ]] && b="$tot new matches (threshold ${Q_THR[$q]})"
		((tot > n)) && b+=", $NW_HELD of them from earlier checks"
		b+=$'\n'"in: ${Q_SRC[$q]//;/, }"$'\n'"See them: logs, sheet SEARCHES, Enter on ${Q_NAME[$q]}"
		nt_init "$SCRIPT_DIR/../.."
		if nt_load; then
			nt_send "$ch" "${HOSTNAME:-host}: logs: ${Q_NAME[$q]}" "$b" warn
			rc=$?
		fi
	fi
	NW_HELD=$tot
	case $rc in
	0)
		NW_AT=$UT_AT NW_HELD=0
		QALERT="sent to $ch"
		;;
	3) QALERT="held back for $ch (quiet time)" ;;
	*) QALERT="not sent to $ch: $NT_ERR" ;;
	esac
}

lg_mode_on() { # 0 in a dry run or in read-only mode: nothing is written then
	local v
	[[ -n ${GATE:-} ]] && return 0
	for v in "${TOOLBOX_DRY:-}" "${TOOLBOX_READONLY:-}"; do
		case $v in "" | 0 | no | off | false) ;; *) return 0 ;; esac
	done
	return 1
}

lg_say_q() { # level name text : a line of the plain form (only problems with --quiet) and a finding
	((CK_JSON)) || { ((CK_QUIET)) && [[ $1 == ok ]]; } || printf '%s: %s\n' "$2" "$3"
	ck_add "$1" "$2" "$3"
}

# --check [NAME…] [--quiet] [--json] [--notify CHANNEL]: count the saved searches
# without a terminal. One line each:
#   NAME: N matches in WINDOW (threshold T) ok|OVER
# Exit 1 when a count is over its threshold; else 2 for an unknown name or a
# bad line, 3 when a search could not be counted, 0 when all is well (older than
# the codes of lib/check.sh, and scripts use them).
lg_check() { # args -> the exit status
	local i k o over=0 bad=0 nosrc=0 hit=0 ok w LOCK=""
	ck_begin logs "$@" || return 2
	# cron starts with a short PATH; docker and dmesg often live outside it.
	PATH="$PATH:/usr/local/bin:/usr/sbin:/sbin"
	lg_bk
	load_searches
	if ((${#Q_NAME[@]} == 0)); then
		printf 'logs: no saved searches in %s\n' "$SEARCH_FILE" >&2
		return 2
	fi
	lg_now
	for ((i = 0; i < ${#Q_NAME[@]}; i++)); do
		ck_want "${Q_NAME[$i]}" || continue
		hit=1
		if [[ -n ${Q_BAD[$i]} ]]; then
			lg_say_q unknown "${Q_NAME[$i]}" "bad line, not run (${Q_BAD[$i]})"
			bad=1
			continue
		fi
		lg_q_set "$i" || {
			lg_say_q unknown "${Q_NAME[$i]}" "bad window"
			bad=1
			continue
		}
		ok=0
		for k in "${FS_KEYS[@]}"; do lg_key_usable "$k" && ok=1; done
		if ((! ok)) && { ((! F_NEW)) || [[ ${Q_SRC[$i]} != *file:* ]]; }; then
			lg_say_q unknown "${Q_NAME[$i]}" "no usable source (${Q_SRC[$i]})"
			nosrc=1
			continue
		fi
		LOCK="" NW_AT=0 NW_HELD=0 NW_T=""
		if ((F_NEW)) || [[ -n ${CK_CH:-${Q_CH[$i]}} ]]; then
			lg_pos_lock "${Q_NAME[$i]}" || {
				lg_say_q unknown "${Q_NAME[$i]}" "not checked: another check of it is running, or $STATE_DIR cannot be written"
				nosrc=1
				continue
			}
			lg_new_open "${Q_NAME[$i]}"
		fi
		k=$NW_T
		lg_q_count
		if [[ -z $QCNT ]]; then
			lg_say_q unknown "${Q_NAME[$i]}" "could not be counted${QNOTE:+ ($QNOTE)}"
			nosrc=1
		else
			o=0
			((QCNT > Q_THR[i])) && o=1 over=1
			w="$QCNT matches in ${Q_WIN[$i]}"
			((F_NEW)) && w="$QCNT new matches"
			((QFIRST)) && w="first check, counting from now on"
			w+=" (threshold ${Q_THR[$i]}) "
			if ((o)); then w+=OVER; else w+=ok; fi
			lg_alert "$i" "$QCNT" "$o"
			w+="${QNOTE:+ · $QNOTE}${QALERT:+ · $QALERT}"
			if [[ -n $k ]] && ! lg_mode_on && ! lg_pos_save "${Q_NAME[$i]}"; then
				w+=" · the position could not be saved in $STATE_DIR"
				nosrc=1
			fi
			if ((o)); then
				lg_say_q warn "${Q_NAME[$i]}" "$w"
			elif [[ $QNOTE == *"could not be read"* ]]; then
				lg_say_q unknown "${Q_NAME[$i]}" "$w"
				nosrc=1
			else
				lg_say_q ok "${Q_NAME[$i]}" "$w"
			fi
		fi
		NW_T=$k
		lg_new_close
		[[ -n $LOCK ]] && ut_unlock "$LOCK"
	done
	for ((i = 0; i < ${#CK_ONLY[@]}; i++)); do
		((CK_HIT[i] || (hit && ${#CK_ONLY[@]} == 1))) && continue
		printf 'logs: no saved search named "%s" in %s\n' "${CK_ONLY[$i]}" "$SEARCH_FILE" >&2
		bad=1
	done
	if ((CK_JSON)); then
		CK_CH=""
		ck_end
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
#   k|journal or dmesg|ok/denied     the kernel log
#   c|name|cron expression           a scheduled saved search
#   v|name|state|config file|targets|last error   a log shipper
#   u|usage|SystemMaxUse|SystemKeepFree|MaxRetentionSec|Storage|ForwardToSyslog   journald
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
	JC_MU="" JC_KF="" JC_RET="" JC_ST="" JC_FW=""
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
			ForwardToSyslog) JC_FW=$v ;;
			esac
		done <"$f"
	done
}

# --- Log shippers (read only) ----------------------------------------------------
# Where the logs of this machine are sent: the targets of a shipper's config on
# stdin, one "target" per line. k = rsyslog | syslog-ng | url (promtail, alloy,
# vector, filebeat: YAML, TOML or River, by key) | fluent-bit. Comments are
# skipped; a user and password or a query in a URL never leave this awk.
IFS= read -r -d '' LG_SHIP_AWK <<'AWK'
function val(s, k) { # k="v" or k(v) in s
	if (!match(s, k "[ \t]*[=(][ \t]*\"?[^\" \t);]+")) return ""
	s = substr(s, RSTART, RLENGTH)
	sub("^" k "[ \t]*[=(][ \t]*\"?", "", s)
	return s
}
function put(t) {
	gsub(/[]["\047,]/, "", t) # "]" first: busybox knows no escape in a set
	sub(/^[ \t]+/, "", t)
	sub(/[ \t]+$/, "", t)
	if (match(t, /:\/\/[^\/@]*@/)) t = substr(t, 1, RSTART + 2) substr(t, RSTART + RLENGTH)
	sub(/^[^ \/@]*@/, "", t)
	sub(/[?#].*$/, "", t)
	gsub(/[\001-\037\177|]/, "?", t)
	if (t != "" && !(t in had)) { had[t] = 1; print substr(t, 1, 120) }
}
function action(s,    t, p) { # rsyslog action(type="omfwd" …)
	t = val(s, "type")
	p = val(s, "port")
	if (t == "omfwd" || t == "omrelp") put(val(s, "target") (p != "" ? ":" p : "") " " (t == "omrelp" ? "relp" : (tolower(val(s, "protocol")) == "tcp" ? "tcp" : "udp")))
	else if (t == "omelasticsearch" || t == "omhttp") put(val(s, "server") " " substr(t, 3))
	else if (t == "omkafka") put(val(s, "broker") " kafka")
}
function flushout() {
	if (nm != "" && nm !~ /^(null|stdout|file|counter)$/) put(nm (host != "" ? " " host (port != "" ? ":" port : "") : ""))
	nm = host = port = ""
}
{ sub(/\r$/, "") }
k != "syslog-ng" && /^[ \t]*[#;]/ { next }
k == "rsyslog" {
	l = $0
	sub(/[ \t]#.*$/, "", l)
	if (acc != "" || l ~ /action[ \t]*\(/) {
		acc = acc " " l
		if (index(l, ")")) { action(acc); acc = "" }
		next
	}
	if (match(l, /(^|[ \t-])@@?[^ \t;]+/)) {
		t = substr(l, RSTART, RLENGTH)
		sub(/^[ \t-]/, "", t)
		p = (t ~ /^@@/ ? "tcp" : "udp")
		sub(/^@@?(\([^)]*\))?/, "", t)
		put(t " " p)
	}
	next
}
k == "syslog-ng" {
	l = $0
	sub(/#.*$/, "", l)
	all = all " " l
	next
}
k == "fluent-bit" {
	l = $0
	if (l ~ /^\[/) { flushout(); sec = (tolower(l) ~ /^\[output\]/) }
	else if (l ~ /^[a-z]/ || l ~ /^ *(inputs|filters|outputs):/) { flushout(); sec = (l ~ /outputs:/) ; if (l ~ /outputs:/) next }
	if (!sec) next
	gsub(/[:"]/, " ", l)
	sub(/^[ \t]*-?[ \t]*/, "", l)
	split(l, w, /[ \t]+/)
	w[1] = tolower(w[1])
	if (w[1] == "name") { if (nm != "") flushout(); nm = w[2] }
	else if (w[1] == "host") host = w[2]
	else if (w[1] == "port") port = w[2]
	next
}
{ # keys that hold an address; only below "outputs", "sinks" or "clients" where a format has sources too
	l = $0
	if (l ~ /^\[/) toml = 1
	if (l ~ /^\[/ || (!toml && l ~ /^[A-Za-z_]/)) {
		top = l
		want = (l ~ /^(output\.|output:|clients:|sinks:|\[sinks\.|loki\.write|otelcol\.exporter|prometheus\.remote)/)
		if (l ~ /^(server|positions|scrape_configs|sources|transforms|filebeat|setup|\[sources|\[transforms|loki\.source|local\.)/) want = 0
		list = 0
	}
	if (!want) next
	if (list && l ~ /^[ \t]*-/) { t = l; sub(/^[ \t]*-[ \t]*/, "", t); if (t !~ /^[a-z_]+:/) { put(t); next } }
	list = 0
	if (match(l, /(^|[ \t{.-])"?(url|endpoint|endpoints|address|hosts|uri|bootstrap_servers)"?[ \t]*[:=]/)) {
		t = substr(l, RSTART + RLENGTH)
		if (t ~ /^[ \t]*\[?[ \t]*$/) { list = 1; next }
		sub(/[ \t]#.*$/, "", t)
		n = split(t, w, ",")
		for (i = 1; i <= n; i++) put(w[i])
	}
}
END {
	if (k == "fluent-bit") flushout()
	if (k != "syslog-ng") exit
	n = split(all, d, /destination[ \t]+/)
	for (i = 2; i <= n; i++) {
		s = d[i]
		sub(/}[ \t]*;.*$/, "}", s)
		while (match(s, /(network|syslog|tcp6?|udp6?)[ \t]*\([ \t]*"[^"]+"/)) {
			t = substr(s, RSTART, RLENGTH)
			s = substr(s, RSTART + RLENGTH)
			p = t
			sub(/[ \t]*\(.*$/, "", p)
			sub(/^[^"]*"/, "", t)
			if (p !~ /^(tcp|udp)/) p = (val(s, "transport") != "" ? val(s, "transport") : "tcp")
			put(t (val(s, "port") != "" ? ":" val(s, "port") : "") " " p)
		}
		while (match(s, /url[ \t]*\([ \t]*"[^"]+"/)) {
			t = substr(s, RSTART, RLENGTH)
			s = substr(s, RSTART + RLENGTH)
			sub(/^[^"]*"/, "", t)
			put(t)
		}
	}
}
AWK

lg_ship_one() { # name parser conf-glob… : its v line, when it is installed
	local n=$1 k=$2 f conf="" st=stopped tg="" err="" l
	local -a fs=()
	shift 2
	for f in "$@"; do
		f=${LOGS_SHIP_ROOT:-}$f
		[[ -f $f ]] || continue
		fs+=("$f")
		[[ -n $conf ]] || conf=$f
	done
	case $SHIP_PS in *" $n "*) st=running ;; esac
	[[ -n $conf || $st == running ]] || return 0
	if ((${#fs[@]})); then
		while IFS= read -r l; do tg+="${tg:+$PS}$l"; done < <(
			for f in "${fs[@]}"; do [[ -r $f ]] && cat -- "$f" && printf '\n'; done | LC_ALL=C awk -v k="$k" "$LG_SHIP_AWK"
		)
		for f in "${fs[@]}"; do [[ -r $f ]] || tg+="${tg:+$PS}(${f##*/}: no access)"; done
	fi
	# Its last warning or error of the week.
	if [[ $KERN == journal ]]; then
		err=$(lg_cap "ship-err-$n" lg_el journalctl --no-pager -q -u "$n" -p warning --since "7 days ago" -n 1 -o short-iso 2>/dev/null)
	else
		for f in /var/log/syslog /var/log/messages; do
			f=${LOGS_SHIP_ROOT:-}$f
			[[ -r $f ]] || continue
			err=$(tail -c 262144 "$f" | LC_ALL=C grep -E " ${n}d?(\\[[0-9]+\\])?: " | LC_ALL=C grep -iE 'error|fail|suspend|cannot|could not|refused|timeout' | tail -n 1)
			break
		done
	fi
	err=${err##*$'\n'}
	err=${err//[[:cntrl:]]/?}
	printf 'v%s%s%s%s%s%s%s%s%s%s\n' "$US" "$n" "$US" "$st" "$US" "$conf" "$US" "$tg" "$US" "${err:0:300}"
}

ship_scan() { # v lines of every shipper
	local a
	SHIP_PS=" "
	while read -r a _; do
		a=${a##*/}
		a=${a%:}
		[[ $a == rsyslogd ]] && a=rsyslog
		SHIP_PS+="$a "
	done < <(lg_cap ship-ps ps -A -o args= 2>/dev/null || ps -o args 2>/dev/null)
	lg_ship_one rsyslog rsyslog /etc/rsyslog.conf /etc/rsyslog.d/*.conf
	lg_ship_one syslog-ng syslog-ng /etc/syslog-ng/syslog-ng.conf /etc/syslog-ng/conf.d/*.conf
	lg_ship_one promtail url /etc/promtail/config.yml /etc/promtail/config.yaml /etc/promtail/promtail.yaml /etc/promtail/promtail-config.yaml
	lg_ship_one alloy url /etc/alloy/config.alloy
	lg_ship_one vector url /etc/vector/vector.yaml /etc/vector/vector.toml
	lg_ship_one fluent-bit fluent-bit /etc/fluent-bit/fluent-bit.conf /etc/fluent-bit/fluent-bit.yaml
	lg_ship_one filebeat url /etc/filebeat/filebeat.yml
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
	# The kernel log, the schedules of saved searches, the log shippers.
	lg_kern
	if [[ $BK == linux && $KERN == dmesg ]] && lg_has dmesg; then
		if lg_cap dmesg lg_el dmesg -r >/dev/null 2>&1; then a=ok; else a=denied; fi
		printf 'k%sdmesg%s%s\n' "$US" "$US" "$a" >"$T/kern"
	elif [[ $BK == linux && $KERN == journal ]]; then
		printf 'k%sjournal%sok\n' "$US" "$US" >"$T/kern"
	fi
	if [[ -s $SEARCH_FILE ]] && declare -F sc_backend >/dev/null; then
		sc_backend
		if [[ $SC_BE == schtasks ]]; then
			lg_cap schtasks nt_nopc schtasks.exe /Query /FO CSV /NH 2>/dev/null |
				LC_ALL=C awk -F '"' '$2 ~ /^\\cli-toolbox-logs-/ { print "c\037" substr($2, 19) "\037on" }' >"$T/sched" &
		elif [[ $SC_BE == crontab ]]; then
			lg_cap crontab crontab -l 2>/dev/null | LC_ALL=C awk '/^[^#].* # cli-toolbox-logs-[A-Za-z0-9._-]+$/ {
				print "c\037" substr($NF, 18) "\037" ($1 ~ /^@/ ? $1 : $1 " " $2 " " $3 " " $4 " " $5) }' >"$T/sched" &
		fi
	fi
	[[ $BK == windows ]] || ship_scan >"$T/ship" 2>/dev/null &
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

	# The kernel log, and an audit log this user cannot even list.
	[[ -s $T/kern ]] && cat "$T/kern" >>"$T/src"
	if [[ $BK == linux && -z ${LOGS_DIRS+x} && -d /var/log/audit && ! -x /var/log/audit ]] && ((! SUDO_SCAN)); then
		printf 'f%s1%s/var/log/audit/audit.log%s0%sdir%s/var/log%s%s0%s0%s%s0%s0\n' "$US" "$US" "$US" "$US" "$US" "$US" "$US" "$US" "$US" "$US" "$US" "$US" >>"$T/src"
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
	cat "$T/sched" "$T/ship" 2>/dev/null
	printf 'o%s%s\n' "$US" "$line"
	if [[ $BK != windows ]]; then
		lg_lr_scan
		if [[ $jst == ok ]]; then
			lg_jconf
			printf 'u%s%s%s%s%s%s%s%s%s%s%s%s\n' "$US" "$use" "$US" "$JC_MU" "$US" "$JC_KF" "$US" "$JC_RET" "$US" "$JC_ST" "$US" "$JC_FW"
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
	S_ML[n]="" S_ME[n]="" S_SP[n]="" S_JK[n]=""
	NSRC=$((n + 1))
}

scan_apply() { # stdin: scan_job output -> S_*, G_*, J_*; 1 when the job said nothing
	local tag a b c d e f g h i j k l got=0 n nm
	S_KIND=() S_ID=() S_NAME=() S_KEY=() S_ORG=() S_ROOT=() S_LABEL=() S_BY=() S_MT=() S_MTS=()
	S_RN=() S_RBY=() S_ROT=() S_RD=() S_ST=() S_P1=() S_P2=() S_P3=() S_P4=() S_P5=() S_LR=()
	S_E1=() S_W1=() S_E24=() S_W24=() S_EFL=() S_LN=() S_L24=() S_HE=() S_HW=()
	S_ML=() S_ME=() S_SP=() S_JK=()
	SP_ORD=() NSRC=0
	C_NAME=() C_EXPR=() V_NAME=() V_ST=() V_CONF=() V_TGT=() V_ERR=() J_FWD=""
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
		k)
			n=$NSRC
			src_add kernel "" "kernel log"
			S_P1[n]=$a
			[[ $b == ok ]] || S_RD[n]=0
			;;
		c) C_NAME+=("$a") C_EXPR+=("$b") ;;
		v) V_NAME+=("$a") V_ST+=("$b") V_CONF+=("$c") V_TGT+=("$d") V_ERR+=("$e") ;;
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
		u) J_USE=${a:--1} J_MAXUSE=$b J_KEEP=$c J_RET=$d J_STORE=$e J_FWD=$f ;;
		b)
			BK=$a SCAN_NOW=${b:-0} TZOFF=${c:-0} J_STATE=$d J_NOTE=$e D_STATE=$f
			got=1
			;;
		esac
	done
	((got)) || return 1
	lg_q_sched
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
	local i n=0 pgd=0 T map="" cut rot rt line a b c d bm="" kidx=""
	local -a bf=()
	lg_now
	lg_kern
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
		kernel)
			((S_RD[i])) || {
				prog_step
				continue
			}
			kidx=$i pgd=$((pgd + 1))
			if [[ ${S_P1[$i]} == journal ]]; then
				{
					lg_mark "$i" kernel j 0 ""
					lg_cap kernel-json lg_el journalctl _TRANSPORT=kernel --since "24 hours ago" -o json --no-pager -q -n "${LOGS_JOURNAL_MAX:-20000}"
				} >"$T/s.$i" 2>/dev/null &
			else
				{
					lg_mark "$i" kernel k 0 ""
					lg_cap dmesg lg_el dmesg -r
				} >"$T/s.$i" 2>/dev/null &
			fi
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
		-v cy="$CY" -v cm="$CM" -v cd="$CD" -v boot="$BOOT" -v kidx="$kidx" "$LG_AWK" | LC_ALL=C sort -t "$US" -k1,1 -k2,2nr
	rm -rf -- "$T" 2>/dev/null
	return 0
}

errs_apply() { # stdin: errs_job output -> S_E1 … S_HW and T_*
	local tag a b c d e f g h i j l m o p n=0 k
	T_HW=()
	T_CNT=() T_SRC=() T_LVL=() T_C1=() T_FIRST=() T_LAST=() T_MSG=() T_EX1=() T_EX2=()
	for ((k = 0; k < NSRC; k++)); do S_E1[k]="" S_W1[k]="" S_E24[k]="" S_W24[k]="" S_EFL[k]="" S_LN[k]="" S_L24[k]="" S_HE[k]="" S_HW[k]="" S_ML[k]="" S_ME[k]="" S_SP[k]="" S_JK[k]=""; done
	while IFS=$US read -r tag a b c d e f g h i j l m o p; do
		case $tag in
		C)
			case $a in "" | *[!0-9]*) continue ;; esac
			((a < NSRC)) || continue
			S_E1[a]=$b S_W1[a]=$c S_E24[a]=$d S_W24[a]=$e S_EFL[a]=$f S_LN[a]=$g
			S_L24[a]=$h S_HE[a]=$i S_HW[a]=$j
			S_ML[a]=$l S_ME[a]=$m S_SP[a]=$o S_JK[a]=$p
			;;
		H | T) # H: a hardware error in the kernel log; sort puts these first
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
			if [[ $tag == H ]]; then T_HW+=(1); else T_HW+=(0); fi
			n=$((n + 1))
			;;
		esac
	done
	return 0
}

# --- Non-interactive tables (work without lib/tui.sh) ---------------------------
# --- Web access logs (lib/access.sh reads them) ---------------------------------
# The last 24 h of every source that looks like an access log, for sheet ACCESS.
AX_N=() AX_UN=() AX_BY=() AX_A=() AX_B=() AX_H=() AX_HE=() AX_C=() AX_TOP=()
ax_is() { # source index : does it look like an access log?
	((S_RD[$1])) || return 1
	case ${S_KIND[$1]} in
	file) ((S_BY[$1] > 0)) || return 1 ;;
	docker) [[ ${S_ST[$1]} == running ]] || return 1 ;;
	*) return 1 ;;
	esac
	[[ ${S_EFL[$1]} == *a* || ${S_KIND[$1]} == file && ${S_NAME[$1]} == *access* ]]
}

ax_feed() { # source index since : its lines behind a marker, the rotated copies first
	local i=$1 f=${S_ID[$1]} k max=$SCAN_MAX
	printf '\001%s\037%s\n' "$AL_NONCE" "$i"
	if [[ ${S_KIND[$i]} == docker ]]; then
		ut_tmo 30 dk logs --tail 50000 "$f" 2>&1
		return
	fi
	lg_sibs "$f"
	for ((k = 0; k < ${#SIB_P[@]}; k++)); do
		((SIB_T[k] >= $2)) || continue
		lg_catv "${SIB_P[$k]}"
		lg_rd "${SIB_P[$k]}" "${CATV[@]}" 2>/dev/null | tail -c "$max"
	done
	if ((S_BY[i] > max)); then
		lg_rd "$f" tail -c "$max" -- "$f" 2>/dev/null | sed 1d
	else
		lg_rd "$f" cat -- "$f" 2>/dev/null
	fi
}

access_job() {
	local i
	lg_now
	AL_NONCE="$RANDOM$RANDOM$RANDOM"
	export AL_NONCE
	for ((i = 0; i < NSRC; i++)); do ax_is "$i" && ax_feed "$i" $((NOWL - 86400)); done |
		al_scan "$NOWL" "$TZOFF" $((NOWL - 86400)) 0 8
}

access_apply() { # stdin: the records of lib/access.sh -> AX_*, by source index
	local t i a b c d e f got=0 c1 c2 c3 c4 c5
	AX_N=() AX_UN=() AX_BY=() AX_A=() AX_B=() AX_H=() AX_HE=() AX_C=() AX_TOP=()
	while IFS=$US read -r t i a b c d e f; do
		[[ $i =~ ^[0-9]{1,6}$ ]] || continue
		case $t in
		A)
			got=1
			AX_N[i]=$a AX_UN[i]=$b AX_BY[i]=$c AX_A[i]=$d AX_B[i]=$e AX_C[i]="0 0 0 0 0"
			;;
		H) # one step of 24: classes a … f are step 1xx 2xx 3xx 4xx 5xx
			AX_H[i]+="${AX_H[i]:+ }$((b + c + d + e + f))"
			AX_HE[i]+="${AX_HE[i]:+ }$((e + f))"
			read -r c1 c2 c3 c4 c5 <<<"${AX_C[i]:-0 0 0 0 0}"
			AX_C[i]="$((c1 + b)) $((c2 + c)) $((c3 + d)) $((c4 + e)) $((c5 + f))"
			;;
		*) AX_TOP[i]+="$t$US$a$US$b$US$c$US$d"$'\n' ;;
		esac
	done
	((got))
}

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
		js_row count# "${T_CNT[$i]}" level "$lv" hardware? "${T_HW[$i]:-0}" source "${S_NAME[${T_SRC[$i]}]}" message "${T_MSG[$i]}"
	done
	js_table searches
	for ((i = 0; i < ${#Q_NAME[@]}; i++)); do
		js_row name "${Q_NAME[$i]}" window "${Q_WIN[$i]}" severity "${Q_SEV[$i]}" threshold# "${Q_THR[$i]}" \
			pattern "${Q_PAT[$i]}" notify "${Q_CH[$i]}" quiet_minutes# "${Q_QM[$i]}" schedule "${Q_SCH[$i]}" problem "${Q_BAD[$i]}"
	done
	js_table shippers
	for ((i = 0; i < ${#V_NAME[@]}; i++)); do
		js_row name "${V_NAME[$i]}" state "${V_ST[$i]}" config "${V_CONF[$i]}" targets "${V_TGT[$i]//$PS/, }" last_error "${V_ERR[$i]}"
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
	if ((${#V_NAME[@]})); then
		printf '\n  LOG SHIPPING\n'
		for ((i = 0; i < ${#V_NAME[@]}; i++)); do
			printf '  %-12s %-8s %s\n' "${V_NAME[$i]}" "${V_ST[$i]}" "${V_TGT[$i]:+to ${V_TGT[$i]//$PS/, }}"
		done
	fi
	for t in ${W_BAD[@]+"${W_BAD[@]}"}; do printf '\n  watch.conf %s (skipped)' "$t"; done
	((${#W_BAD[@]})) && printf '\n'
	printf '\n  %s\n\n' "Run ./cli.sh logs in a terminal for the interactive UI."
	((ok > 0)) || return 1
	return 0
}

usage() { # header lines 5-21 without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		((n > 21)) && break
		[[ $l == \#* ]] && l=${l#\#} l=${l# }
		printf '%s\n' "$l"
	done <"$SELF"
}

# ============================================================================
#  The TUI (needs lib/tui.sh; everything above works without it)
# ============================================================================
# --- Job control ----------------------------------------------------------------
SG_WATCH=() SG_FILE=() SG_JOUR=() SG_DOCK=() SG_EVT=() SG_OS=() SG_KERN=() S_RULE=()
src_groups() { # the sources of each kind, for the grouped SOURCES list
	local i LRI
	SG_WATCH=() SG_FILE=() SG_JOUR=() SG_DOCK=() SG_EVT=() SG_OS=() SG_KERN=() S_RULE=()
	for ((i = 0; i < NSRC; i++)); do
		case ${S_KIND[$i]} in
		file) if [[ ${S_ORG[$i]} == watch* ]]; then SG_WATCH+=("$i"); else SG_FILE+=("$i"); fi ;;
		journal) SG_JOUR+=("$i") ;;
		docker) SG_DOCK+=("$i") ;;
		event) SG_EVT+=("$i") ;;
		oslog) SG_OS+=("$i") ;;
		kernel) SG_KERN+=("$i") ;;
		esac
		# Who rotates it: a rule written here (own), another one, nobody.
		S_RULE[i]=""
		if [[ ${S_KIND[$i]} == file && $BK == linux ]]; then
			S_RULE[i]=none
			if lr_of "$i"; then
				S_RULE[i]=${G_FREQ[$LRI]:-rule}
				[[ ${G_FILE[$LRI]} == */cli-toolbox-* ]] && S_RULE[i]+=" own"
			fi
		fi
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
	load_incidents
	AC_STATE=""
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

start_access() { # read the access logs (background); once per scan, when the sheet is opened
	local i n=0
	((LOADED)) && [[ $ERR_STATE == done && -z $AC_STATE ]] || return 0
	bg_busy && return 0
	for ((i = 0; i < NSRC; i++)); do ax_is "$i" && n=$((n + 1)); done
	if ((n == 0)) || ! declare -F al_scan >/dev/null; then
		AC_STATE=done
		return 0
	fi
	BUSY_MSG="reading access logs…"
	JOB=access
	AC_STATE=pending
	bg_start access_job && return 0
	JOB=""
	AC_STATE=""
}

count_job() { # saved search index : "count undated sources first" ("new" searches look, and keep their position)
	lg_now
	lg_q_set "$1" || return 1
	if ((F_NEW)); then
		lg_new_open "${Q_NAME[$1]}" || return 1
		local base=$NW_T
		lg_q_count
		NW_T=$base
		lg_new_close
		printf '%s 0 0 %s\n' "$QCNT" "$QFIRST"
	else
		lg_find_run count /dev/stdout ""
	fi
}

count_apply() { # BG_OUT of count_job -> the row's count and a toast
	local cnt="" und ns first=0 q=$COUNT_QI w
	read -r cnt und ns first <"$BG_OUT"
	case $cnt in "" | *[!0-9]*)
		toast "✖ ${Q_NAME[$q]:-search}: the count failed" "$RE"
		return
		;;
	esac
	if ((${first:-0})); then
		toast "${Q_NAME[$q]}: no --check has run yet — the first one starts the count" "$YE"
		return
	fi
	Q_LAST[q]=$cnt
	w="matches in ${Q_WIN[$q]}"
	[[ ${Q_WIN[$q]} == new ]] && w="matches since the last check"
	if ((cnt > ${Q_THR[$q]:-0})); then
		toast "✖ ${Q_NAME[$q]}: $cnt $w — over the threshold of ${Q_THR[$q]}" "$RE"
	else
		toast "✔ ${Q_NAME[$q]}: $cnt $w (threshold ${Q_THR[$q]})" "$GR"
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
		((SHEET == 4)) && start_access
		;;
	access)
		if ((rc == 0)); then access_apply <"$BG_OUT"; else toast "the access logs could not be read" "$RE"; fi
		AC_STATE=done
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
	if [[ -n ${S_SP[$i]:-} ]]; then
		[[ $SC == g ]] && SC=y
		SW+=" · spike"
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
	kernel)
		st=live
		((S_RD[i])) || st="no access"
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
	2) COLH=(SOURCE TOTAL KIND RULE:11 "LIVE LOG:8:r" ROTATED:7:r "OLD FILES:9:r" LIMIT:12 PATH:50) ;;
	3) COLH=(CHECK RESULT WINDOW LIMIT:6:r ALERT:12 SCHEDULE:14 MODE:8 SEVERITY:8 PATTERN:36 SOURCES:36) ;;
	4) COLH=("ACCESS LOG" REQUESTS FAILED 2XX:7:r 3XX:7:r 4XX:7:r 5XX:7:r BYTES:7:r PATH:50) ;;
	5) COLH=(SHIPPER STATE TARGETS "SENT TO:50" CONFIG:40) ;;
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
		ROWC=("${S_RULE[i]}" "$a" "$b" "$d" "$c" "${S_ID[i]}")
		;;
	3)
		if ((i >= 100000)); then
			ROWC=("" "" "" "" "" "${I_NOTE[i - 100000]}" "${I_SRC[i - 100000]//;/, }")
			return 0
		fi
		[[ -z ${Q_BAD[i]} ]] || return 0
		ROWC=("${Q_THR[i]}" "${Q_CH[i]}" "${Q_SCH[i]}" "${Q_MODE[i]}" "${Q_SEV[i]}" "${Q_PAT[i]}" "${Q_SRC[i]//;/, }")
		;;
	4)
		[[ -n ${AX_C[i]:-} ]] || return 0
		local -a x
		read -r -a x <<<"${AX_C[i]}"
		lg_hum d "${AX_BY[i]}"
		ROWC=("${x[1]}" "${x[2]}" "${x[3]}" "${x[4]}" "$d" "${S_ID[i]}")
		;;
	5) ROWC=("${V_TGT[i]//$PS/, }" "${V_CONF[i]}") ;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	NHEAD=0
	local i k t st code aux n tot nocase=0
	CNT=("$NSRC" "${#T_CNT[@]}" "" "$((${#Q_NAME[@]} + ${#I_NAME[@]}))" "" "${#V_NAME[@]}")
	for ((i = n = 0; i < NSRC; i++)); do ax_is "$i" && n=$((n + 1)); done
	CNT[4]=$n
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
		add_head KERNEL
		for i in ${SG_KERN[@]+"${SG_KERN[@]}"}; do src_row "$i"; done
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
		for k in 1 0; do
			if ((k)); then add_head HARDWARE; else add_head "TOP MESSAGES"; fi
			for ((t = 0; t < ${#T_CNT[@]}; t++)); do
				((${T_HW[t]:-0} == k)) || continue
				cnt_short n "${T_CNT[$t]}"
				code=y
				[[ ${T_LVL[$t]} == e ]] && code=r
				aux="-"
				((T_LAST[t] > 0)) && lg_age aux $((SCAN_NOW - T_LAST[t]))
				add_row $((100000 + t)) "${T_MSG[$t]}" "${n}x" "$code" "$aux" "${T_MSG[$t]} ${S_NAME[${T_SRC[$t]}]}"
			done
			add_head_end
		done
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
			add_row "$i" "${S_NAME[$i]}" "$st" "$code" "$aux" "${S_NAME[$i]} ${S_ID[$i]} ${S_KIND[$i]} rule:${S_RULE[$i]}"
		done
		;;
	4)
		for ((i = 0; i < NSRC; i++)); do
			ax_is "$i" || continue
			st="-" code=d aux="-"
			[[ $AC_STATE == pending ]] && st="…"
			if [[ -n ${AX_N[i]:-} ]]; then
				cnt_short st "${AX_N[i]}"
				if ((AX_N[i] > 0)); then
					read -r _ _ _ k t <<<"${AX_C[i]}"
					code=g
					((t > 0 || (k + t) * 5 > AX_N[i])) && code=y
					((t * 20 > AX_N[i])) && code=r
					aux="$(((k + t) * 100 / AX_N[i]))%"
					[[ $aux == 0% ]] && ((k + t > 0)) && aux="<1%"
				fi
			fi
			add_row "$i" "${S_NAME[$i]}" "$st" "$code" "$aux" "${S_NAME[$i]} ${S_ID[$i]}"
		done
		;;
	5)
		for ((i = 0; i < ${#V_NAME[@]}; i++)); do
			ship_code "$i"
			add_row "$i" "${V_NAME[$i]}" "${V_ST[$i]}" "$SC" "$VN" "${V_NAME[$i]} ${V_TGT[$i]} ${V_CONF[$i]}"
		done
		;;
	3)
		add_head SEARCHES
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
		add_head_end
		add_head INCIDENTS
		for ((i = 0; i < ${#I_NAME[@]}; i++)); do
			st=${I_FROM[$i]#*-} code=d
			st=${st%% *}
			aux=${I_FROM[$i]##* }
			[[ -n ${I_BAD[$i]} ]] && st="bad line" aux="" code=r
			add_row $((100000 + i)) "${I_NAME[$i]}" "$st" "$code" "$aux" "${I_NAME[$i]} ${I_NOTE[$i]} ${I_SRC[$i]} ${I_FROM[$i]}"
		done
		add_head_end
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
		((SHEET == 4 || SHEET == 5)) && PRIM=refresh
		return
	fi
	case $SHEET in
	1) if ((GI >= 100000)); then PRIM=examples; else PRIM="its errors"; fi ;;
	2) PRIM=details ;;
	3) if ((GI >= 100000)); then PRIM=view; else PRIM=run; fi ;;
	4) PRIM=report ;;
	5) PRIM=details ;;
	esac
}

ship_code() { # shipper index -> SC (dot code), SW (words), VN (number of targets)
	local t=${V_TGT[$1]}
	VN=0
	while [[ -n $t ]]; do
		VN=$((VN + 1))
		if [[ $t == *"$PS"* ]]; then t=${t#*"$PS"}; else t=""; fi
	done
	SC=g SW="running"
	if ((VN == 0)); then
		SC=d SW="${V_ST[$1]}, sends nothing away"
	elif [[ ${V_ST[$1]} != running ]]; then
		SC=r SW="stopped: nothing is sent"
	elif [[ -n ${V_ERR[$1]} ]]; then
		SC=y SW="running, with errors this week"
	fi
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

det_rate() { # source index : the last hour, per minute, and a spike in it
	local i=$1 a b c d t
	[[ -n ${S_ML[$i]:-}${S_ME[$i]:-} ]] || return 0
	det_sub "last hour, per minute"
	[[ -n ${S_ML[$i]} ]] && det_spark_row lines "S_ML[$i]" "${S_ML[$i]##* }" 0
	[[ -n ${S_ME[$i]} ]] && det_spark_row errors "S_ME[$i]" "${S_ME[$i]##* }" 0 r
	if [[ -n ${S_SP[$i]} ]]; then
		read -r a b c d <<<"${S_SP[$i]}"
		t=$((SCAN_NOW - b * 60))
		t=$((t % 86400))
		[[ $a == e ]] && a=errors || a=lines
		printf -v t '%02d:%02d' $((t / 3600)) $((t % 3600 / 60))
		dl_wrap "$YE" "spike at $t: $c $a in a minute, usually $d"
	fi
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
		det_rate "$i"
		if [[ -n ${S_JK[$i]:-} ]]; then
			det_sub "JSON fields (F searches them)"
			dl_wrap "$TX" "${S_JK[$i]}" 4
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
			((sp)) && [[ $BK == linux ]] && dl_wrap "$YE" "Nothing rotates this file: it grows until the disk is full. e makes a rule."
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
			dl_keys "x|empty the file" "d|delete old rotated" "z|compress one" "e|rotation rule" "R|force logrotate" "y|copy path"
		else
			dl_cta "$SC" "$SW" "${act:-view (opens at the end)}"
			dl_keys "L|follow" "F|search" "D|export" "m|rate chart" "B|bookmark" "v|details" "x|empty" "y|copy path"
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
			[[ -n $J_FWD ]] && det_field "to syslog" "$J_FWD"
			[[ $J_NOTE == limited ]] && dl_wrap "$YE" "Only your own entries are visible; S reads the journal as root."
		else
			det_field kind "systemd journal · one unit"
			det_long unit "${S_ID[$i]}" 2
		fi
		if ((sp)); then lg_space_bars "$i"; else det_errs "$i"; fi
		cta_mark
		if ((sp)); then
			dl_cta "$SC" "$SW" "details"
			dl_keys "c|vacuum (time or size)" "e|limits"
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
			dl_wrap "$YE" "e sets max-size / max-file for new containers (daemon.json); the docker tool's x empties container logs."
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
	kernel)
		det_field kind "kernel log"
		if [[ ${S_P1[$i]} == journal ]]; then det_field read "from the journal"; else det_field read "the ring buffer (dmesg), since the start"; fi
		if ((S_RD[i])); then
			dl_wrap "$TX" "Disks, memory, network links, the OOM killer. Hardware errors have their own group on ERRORS."
			det_errs "$i"
		else
			dl_wrap "$YE" "Only root may read it here; S reads as root."
		fi
		cta_mark
		dl_cta "$SC" "$SW" "${act:-view the log, newest lines last}"
		dl_keys "L|follow" "F|search" "D|export" "m|rate chart"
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
	((${T_HW[t]:-0})) && dl_wrap "$YE" "Points at failing or overloaded hardware: check the disk (storage), the cable or the memory."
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
	dl_keys "F|search the source" "L|follow it" "B|bookmark its time" "y|copy the message"
}

det_incident() { # incident index
	local i=$1
	det_head "${I_NAME[$i]}"
	if [[ -n ${I_BAD[$i]} ]]; then
		det_state r "bad line"
		dl_wrap "$RE" "${I_BAD[$i]}"
		det_long line "${I_LINE[$i]}" 3
		cta_mark
		dl_keys "E|edit incidents.conf" "d|delete the line"
		return
	fi
	det_field kind "bookmarked time range"
	det_field from "${I_FROM[$i]}"
	det_field to "${I_TO[$i]}"
	det_list sources "${I_SRC[$i]}" ";"
	if [[ -n ${I_NOTE[$i]} ]]; then
		det_sub note
		dl_wrap "$TX" "${I_NOTE[$i]}"
	fi
	cta_mark
	dl_cta d "incident" "read all its sources, in time order"
	dl_keys "D|one archive of it" "e|edit" "d|delete" "E|edit the file"
}

det_access() { # source index (sheet ACCESS)
	local i=$1 c1 c2 c3 c4 c5 hm t a b c d list k
	local -a bars
	det_head "${S_NAME[$i]}"
	det_long path "${S_ID[$i]}" 2
	if [[ -z ${AX_N[i]:-} ]]; then
		if [[ $AC_STATE == done ]]; then det_state d "not read"; else det_state d "reading…"; fi
		return
	fi
	read -r c1 c2 c3 c4 c5 <<<"${AX_C[i]}"
	SC=g
	((c5 > 0 || (c4 + c5) * 5 > AX_N[i])) && SC=y
	((c5 * 20 > AX_N[i])) && SC=r
	((AX_N[i])) || SC=d
	det_state "$SC" "${AX_N[i]} requests in 24 h · $c5 server errors"
	lg_hum hm "${AX_BY[i]}"
	det_field sent "$hm"
	((AX_UN[i] > 0)) && det_field unread "${AX_UN[i]} lines in another format"
	if ((AX_N[i] > 0)); then
		det_spark_row "per hour" "AX_H[$i]" "${AX_H[i]##* }" 0
		det_spark_row "4xx+5xx" "AX_HE[$i]" "${AX_HE[i]##* }" 0 r
		det_stack status "2xx|$c2|g" "3xx|$c3|c" "4xx|$c4|y" "5xx|$c5|r" "1xx|$c1|d"
		for k in "P:busiest paths" "F:failed answers" "S:slowest (ms)" "I:addresses" "E:addresses with errors" "G:programs"; do
			bars=() list=${AX_TOP[i]}
			while [[ -n $list ]]; do
				IFS=$US read -r t a b c d <<<"${list%%$'\n'*}"
				list=${list#*$'\n'}
				[[ $t == "${k%%:*}" ]] && ((${#bars[@]} < 5)) || continue
				hm=$a
				case $t in
				P) c=$d ;;
				F) c="$b $c" ;;
				S) c=$d ;;
				G) c=$b ;;
				E) hm=$((a + b)) ;;
				esac
				ctl_clean c "$c"
				bars+=("${c//|//}|$hm|$hm|c")
			done
			((${#bars[@]})) || continue
			det_sub "${k#*:}"
			det_bars 0 "${bars[@]}"
		done
	fi
	cta_mark
	dl_cta "$SC" "access log" "the report of a time range"
	dl_keys "F|search" "L|follow" "y|copy path"
}

det_ship() { # shipper index
	local i=$1
	det_head "${V_NAME[$i]}"
	ship_code "$i"
	det_state "$SC" "$SW"
	det_field process "${V_ST[$i]}"
	det_long config "${V_CONF[$i]:--}" 2
	det_list "sends to" "${V_TGT[$i]}" "$PS"
	if [[ -n ${V_ERR[$i]} ]]; then
		det_sub "last error"
		det_long "" "${V_ERR[$i]}" 5
	fi
	dl_wrap "$DI" "Read from its config files; passwords in an address are never shown. Nothing is changed here."
	cta_mark
	dl_cta "$SC" "$SW" "details and its last lines"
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
	if [[ ${Q_WIN[$q]} == new ]]; then det_field window "new since the last check"; else det_field window "${Q_WIN[$q]}"; fi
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
	det_field schedule "${Q_SCH[$q]:-none (A sets one)}"
	det_field alert "${Q_CH[$q]:-nobody}${Q_QM[$q]:+ · at most every ${Q_QM[$q]} min}"
	det_long check "logs --check ${Q_NAME[$q]}" 2
	cta_mark
	dl_cta "$code" "$st" "run and page the result"
	dl_keys "T|count" "A|schedule" "e|edit" "d|delete" "i|new" "E|edit the file"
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
		DL+=("")
		dl_wrap "$TX" "B on SOURCES or ERRORS bookmarks a time range with a note: an incident."
		;;
	4)
		DL+=("${DI}no web access logs found${R}")
		DL+=("")
		dl_wrap "$TX" "Logs of nginx, Apache, Caddy or Traefik show here: requests per hour, status codes, busiest and slowest paths. i on SOURCES adds a folder."
		;;
	5)
		DL+=("${DI}no log shipper found${R}")
		DL+=("")
		dl_wrap "$TX" "rsyslog, syslog-ng, promtail, alloy, vector, fluent-bit and filebeat are looked for. The logs of this machine stay on it."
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
	3) if ((GI >= 100000)); then det_incident $((GI - 100000)); else det_search "$GI"; fi ;;
	4) det_access "$GI" ;;
	5) det_ship "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("L|follow" "F|search" "Space|mark" "i|watch" "D|export" "m|rate" "B|bookmark" "v|details" "x|empty" "d|unwatch" "S|root" "y|copy") ;;
	1) KK=("F|search" "L|follow" "m|rate" "B|bookmark" "v|details" "y|copy") ;;
	2) KK=("e|rule / limits" "x|empty" "d|del rotated" "c|vacuum" "R|logrotate" "z|compress" "v|details") ;;
	3) KK=("T|count" "A|schedule" "i|new" "e|edit" "d|delete" "D|archive" "E|file") ;;
	4) KK=("F|search" "L|follow" "y|copy") ;;
	5) KK=("y|copy") ;;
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
	4)
		ST_C="  ${RE}●${R}${DI} over 5% 5xx  ${R}${YE}●${R}${DI} some 5xx or many 4xx  ${R}${GR}●${R}${DI} fine  · 24 h${R}"
		ST_P="  ● over 5% 5xx  ● some 5xx or many 4xx  ● fine  · 24 h"
		;;
	5)
		ST_C="  ${GR}●${R}${DI} sending  ${R}${YE}●${R}${DI} with errors  ${R}${RE}●${R}${DI} stopped  ${R}${DI}○ sends nothing${R}"
		ST_P="  ● sending  ● with errors  ● stopped  ○ sends nothing"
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
		4) EMSG="no web access logs found" ;;
		5) EMSG="no log shipper found" ;;
		*) EMSG="nothing here" ;;
		esac
	fi
}

on_return() { # after term_close: pick up changes, restart what was interrupted
	load_searches
	load_incidents
	[[ $AC_STATE == pending ]] && AC_STATE=""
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
	((SHEET == 4)) && start_access
}

cmd_label() { # cmd... -> SHOWN, as the user would type it (sudo when it applies)
	local pre="" w
	case $1 in
	sc_cron_put) # tag schedule command
		SHOWN="crontab: add the line  $3 $4 # $2"
		return
		;;
	sc_win_put) # tag tr args...
		w=$2 pre=$3
		shift 3
		SHOWN="schtasks /Create /F $* /TN $w /TR $pre"
		return
		;;
	sc_remove)
		sc_backend
		if [[ $SC_BE == schtasks ]]; then SHOWN="schtasks /Delete /F /TN $2"; else SHOWN="crontab: remove the line ending in  # $2"; fi
		return
		;;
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
		*[[:space:]\"\'\$\>\<\|\;\&\*\(\)\[]* | "") SHOWN+=\'${w//\'/\'\\\'\'}"' " ;;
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
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}6${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      view in the pager (footer shows it)"
		"${B}/${R}  ${B}r${R}           search this list · refresh"
		""
		"${A}read${R}           ${B}L${R} ${DI}/${R} ${B}f${R} follow live (Ctrl-C returns)"
		"               ${B}F${R} search: text, regex or JSON fields, a"
		"               window, a level, lines around a match"
		"               ${B}D${R} export a window to a file ${DI}·${R} ${B}v${R} details"
		"               ${B}m${R} lines and errors per minute ${DI}·${R} ${B}B${R} bookmark"
		"${A}marks${R}          ${B}Space${R} mark ${DI}·${R} ${B}a${R} all/none ${DI}·${R} ${B}Esc${R} drop:"
		"               ${B}F${R} ${B}D${R} ${B}L${R} then cover every marked source"
		"${A}errors${R}         same message counted once; ${B}Enter${R} examples"
		"${A}space${R}          ${B}x${R} empty a file in place ${DI}·${R} ${B}z${R} compress"
		"               ${B}d${R} delete old rotated files ${DI}·${R} ${B}c${R} journal"
		"               vacuum ${DI}·${R} ${B}R${R} force logrotate ${DI}·${R} ${B}e${R} rule"
		"${A}saved${R}          ${B}Enter${R} run ${DI}·${R} ${B}T${R} count ${DI}·${R} ${B}i${R} new ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}d${R} del"
		"               ${B}A${R} schedule with alerts ${DI}·${R} ${B}D${R} archive (incident)"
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
	0 | 2 | 4) SI=$GI ;;
	1) if ((GI >= 100000)); then SI=${T_SRC[GI - 100000]}; else SI=$GI; fi ;;
	*)
		toast "pick a source on SOURCES, ERRORS, SPACE or ACCESS first" "$YE"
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
	lg_f_reset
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

# Live output line by line: tr and mawk keep what comes through a pipe until
# their buffer is full, so awk flushes and mawk gets its switch.
LG_LIVE=()
lg_live() { # -> LG_LIVE, the awk for live output
	((${#LG_LIVE[@]})) && return 0
	LG_LIVE=(awk)
	case $(awk -W version 2>&1 </dev/null) in mawk*) LG_LIVE=(awk -W interactive) ;; esac
}

lg_fclean() { # stdin -> stdout, at once : lg_clean for a live log
	lg_live
	LC_ALL=C "${LG_LIVE[@]}" '{ gsub(/\r/, ""); gsub(/[\001-\010\013\014\016-\037\177]/, "?"); print; fflush() }'
}

lg_raw_follow() { # source index [1 = as the line parser reads it] : its new lines until it is stopped
	local f=${S_ID[$1]}
	local -a cmd
	case ${S_KIND[$1]} in
	file) r_root "$f" tail -n 50 -F -- "$f" 2>&1 ;;
	journal | kernel)
		if [[ ${S_KIND[$1]} == kernel && ${S_P1[$1]} != journal ]]; then
			cmd=(dmesg -w)
			((${2:-0})) && cmd=(dmesg -r -w)
			((SUDO_SCAN)) && cmd=(sudo -n "${cmd[@]}")
			"${cmd[@]}" 2>&1
			return
		fi
		cmd=(journalctl -f -n 50 -o short-iso)
		[[ -n $f ]] && cmd+=(-u "$f")
		[[ ${S_KIND[$1]} == kernel ]] && cmd+=(_TRANSPORT=kernel)
		((SUDO_SCAN)) && cmd=(sudo -n "${cmd[@]}")
		"${cmd[@]}" 2>&1
		;;
	docker) dk logs -f --tail 50 --timestamps "$f" 2>&1 ;;
	event) follow_events "$f" ;;
	*) log stream --style compact 2>&1 ;;
	esac
}

lg_follow_one() { # source index : its new lines until Ctrl-C
	if [[ ${S_KIND[$1]} == event ]]; then follow_events "${S_ID[$1]}"; else lg_raw_follow "$1" | lg_fclean; fi
}

# Several sources in one view: each one's lines get their time from the line
# parser and go into one pipe; once a second what came in is put in time order.
lg_follow_many() { # source index…
	local i p tf="$BG_DIR/follow.$RANDOM" m w=0
	local -a pids=()
	lg_now
	lg_live
	for i in "$@"; do
		[[ ${S_KIND[$i]} == kernel ]] && lg_kern
		((${#S_NAME[i]} > w)) && w=${#S_NAME[$i]}
	done
	((w > 20)) && w=20
	mkfifo -m 600 "$tf" 2>/dev/null || {
		printf '  %sno pipe could be made in %s%s\n' "$RE" "$BG_DIR" "$R"
		return 1
	}
	LG_NONCE="$RANDOM$RANDOM$RANDOM"
	for i in "$@"; do
		m=t
		[[ ${S_KIND[$i]} == kernel && ${S_P1[$i]} != journal ]] && m=k
		{
			{
				lg_mark "$i" "${S_NAME[$i]}" "$m" 0 ""
				lg_raw_follow "$i" 1
			} | LG_NONCE=$LG_NONCE LC_ALL=C "${LG_LIVE[@]}" -v op=key -v now="$NOWL" -v tzm="$TZOFF" -v boot="$BOOT" -v kidx="" \
				-v cy="$CY" -v cm="$CM" -v cd="$CD" "$LG_AWK"
		} >"$tf" 2>/dev/null &
		pids+=("$!")
	done
	while sleep 1; do printf '\001\n'; done >"$tf" 2>/dev/null &
	pids+=("$!")
	LC_ALL=C "${LG_LIVE[@]}" -v w="$w" -v c="$A" -v r="$R" '
		function put(    i, j, t, l) {
			for (i = 2; i <= n; i++) {
				t = T[i]; l = L[i]
				for (j = i - 1; j > 0 && T[j] > t; j--) { T[j + 1] = T[j]; L[j + 1] = L[j] }
				T[j + 1] = t; L[j + 1] = l
			}
			for (i = 1; i <= n; i++) print L[i]
			if (n) fflush()
			n = 0
		}
		$0 == "\001" { put(); next }
		{
			a = index($0, "\037"); b = index(substr($0, a + 1), "\037")
			t = substr($0, 1, a - 1) + 0
			nm = substr($0, a + 1, b - 1)
			gsub(/[\001-\037\177]/, "?", nm)
			if (t < 0) t = last[nm] + 0
			last[nm] = t
			n++
			T[n] = t
			L[n] = c sprintf("%-" w "s", substr(nm, 1, w)) r "  " substr($0, a + b + 1)
			if (n >= 2000) put()
		}' <"$tf"
	for p in "${pids[@]}"; do
		ut_kids "$p"
		# shellcheck disable=SC2086 # a list of numbers
		kill "$p" $KIDS 2>/dev/null
	done
	wait "${pids[@]}" 2>/dev/null
	rm -f -- "$tf"
	return 0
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
	kernel)
		if [[ ${S_P1[$i]} == journal ]]; then
			cmd=(journalctl --no-pager -q -o short-iso _TRANSPORT=kernel)
			((SUDO_SCAN)) && cmd=(sudo -n "${cmd[@]}")
			page_journal "${cmd[@]}"
		else
			lg_now
			lg_f_reset
			((SUDO_SCAN)) && LG_ELEV=n
			FS_KEYS=(kernel:) FS_NAMES=(kernel)
			lg_find_run find "$BG_DIR/kern" ""
			LG_ELEV=""
			PAGE_END=1 page cat -- "$BG_DIR/kern"
		fi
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
	lg_f_reset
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
	local i=${TG[0]} f k
	if ((${#TG[@]} > 12)); then
		toast "at most 12 sources can be followed at once" "$YE"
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
	if ((${#TG[@]} > 1)); then
		lg_follow_many "${TG[@]}"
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
		"# mode: text | regex | json, or one of them with -cs    window: 30m 1h 7d 1w today all new" \
		"# severity: any debug info notice warn err crit    threshold: --check exits 1 above it" \
		"#   options after the threshold: 5,notify=CHANNEL,quiet=60 (minutes)"
}

conf_put() { # file new-line [old-line] : append, or replace / delete (new-line "") the old line
	local file=$1 new=$2 old=${3:-} line tmp found=0
	gate "write $file" || return 1
	if [[ -z $old ]]; then
		if [[ ! -e $file ]]; then
			if [[ $file == "$SEARCH_FILE" ]]; then
				sq_header >"$file" 2>/dev/null
			elif [[ $file == "$INC_FILE" ]]; then
				printf '%s\n' "# Incidents of the logs tool: name|from|to|sources|note (times: YYYY-MM-DD HH:MM)" >"$file" 2>/dev/null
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
		case $P_BAD in *name*) form_bad sq_n "$P_BAD" ;; *thresh*) form_bad sq_t "$P_BAD" ;; *json*) form_bad FORM_PAT "$P_BAD" ;; *) form_bad FORM_WIN "$P_BAD" ;; esac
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
	[[ $1 == all || $1 == today || $1 == new || $1 =~ $re_w ]]
}

sq_save_check() {
	sq_rel_win "$FORM_WIN" || {
		form_bad FORM_WIN "a relative window (30m, 1h, 7d), today, all or new"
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
	form_add FORM_WIN window text "$FORM_WIN" "30m · 1h · 7d · today · all · new (since the last check)"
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
find_fields() { # [pattern mode window severity] : the search part of a form; the caller owns f_kind f_cs
	local k=text dcs=n
	case ${2:-} in regex*) k=regex ;; json*) k="json fields" ;; esac
	case ${2:-} in *-cs) dcs=y ;; esac
	form_add f_kind "search for" pick "$k" "json fields: status>=500 level=error msg~timeout" "text|regex|json fields"
	form_add FORM_PAT "text to find" text "${1:-}" "empty = every line"
	form_add f_cs "case-sensitive" yn "$dcs"
	form_add FORM_WIN window text "${3:-24h}" "30m 1h 2d 1w · today · yesterday · 2026-12-10 · 2026-12-10 10:00..11:00 · all"
	form_add FORM_SEV "from severity" pick "${4:-any}" "" "any|info|notice|warn|err|crit"
}

find_live() { # form hook
	local x=0
	[[ -n $FORM_PAT ]] || x=1
	form_off f_cs "$x"
	x=1
	[[ $f_kind == json* ]] && x=0
	form_off f_show "$x"
}

find_check() { # form check -> F_*, FORM_MODE
	if [[ $FORM_PAT == *[[:cntrl:]]* ]]; then
		form_bad FORM_PAT "control characters cannot be searched for"
		return 1
	fi
	lg_f_reset
	FORM_MODE=text
	if [[ -n $FORM_PAT ]]; then
		case $f_kind in regex) F_RE=1 FORM_MODE=regex ;; json*) F_JSON=1 FORM_MODE=json ;; esac
		[[ $f_cs == y ]] && F_CI=0 FORM_MODE+=-cs
		if ((F_RE)); then
			[[ "" =~ $FORM_PAT ]] 2>/dev/null
			if (($? == 2)); then
				form_bad FORM_PAT "not a valid regular expression"
				return 1
			fi
		fi
		if ((F_JSON)) && ! lg_json_ok "$FORM_PAT"; then
			form_bad FORM_PAT "conditions like  status>=500 level=error msg~\"timed out\""
			return 1
		fi
	fi
	lg_now
	if [[ $FORM_WIN != new || -z ${sq_n+x} ]]; then
		lg_window "$FORM_WIN" || {
			form_bad FORM_WIN "\"$FORM_WIN\" is not a time window"
			return 1
		}
		F_SINCE=$W_SINCE F_UNTIL=$W_UNTIL
	fi
	lg_floor "$FORM_SEV" || {
		form_bad FORM_SEV "\"$FORM_SEV\" is not a severity"
		return 1
	}
	F_FLOOR=$FL
	F_PAT=$FORM_PAT
	if [[ -n ${f_ctx:-} ]]; then
		[[ $f_ctx =~ ^[0-9]{1,2}$ ]] && ((10#$f_ctx <= 50)) || {
			form_bad f_ctx "a number from 0 to 50"
			return 1
		}
		F_CTX=$((10#$f_ctx))
	fi
	[[ $f_kind == json* ]] && F_SHOW=${f_show:-}
	return 0
}

find_form() { # [note] : ask the search fields -> F_* and FORM_*; 1 = cancelled
	local a f_kind f_cs f_ctx="" f_show=""
	form_new
	[[ -n ${1:-} ]] && form_note "$1"
	find_fields
	form_add f_ctx "lines around" text 0 "that many lines before and after each match, 0-50"
	form_add f_show "fields shown" text "" "time level msg · * = every field on its own line · empty = the whole line"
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
	lg_q_set "$q"
	printf '  pattern  : %s\n  window   : %s · %s or worse · threshold %s\n  sources  : %s\n' \
		"${Q_PAT[$q]:-(every line)}" "${Q_WIN[$q]}" "${Q_SEV[$q]}" "${Q_THR[$q]}" "${Q_SRC[$q]//;/  }"
	LG_ELEV=""
	((SUDO_SCAN)) && LG_ELEV=n
	if ((F_NEW)); then
		lg_new_open "${Q_NAME[$q]}"
		if ((${#NW_KEY[@]})); then
			printf '  %snew since the last check; looking here does not move its position.%s\n' "$DI" "$R"
		else
			lg_new_close
			LG_ELEV=""
			printf '\n  %sNo --check has run yet: the first one only notes where each log ends.%s\n' "$YE" "$R"
			term_close "${Q_NAME[$q]}: not checked yet"
			return
		fi
	fi
	find_run_show 0 "${Q_NAME[$q]}"
	lg_new_close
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
	if ((GI >= 100000)); then
		toast "counting works on a saved search" "$YE"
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
	sq_opt=""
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
		form_bad FORM_WIN "a saved search needs a relative window (30m, 1h, 7d), today, all or new"
		return 1
	}
	sq_opt=""
	[[ $sq_ch == none ]] || sq_opt+=",notify=$sq_ch"
	if [[ -n $sq_qm ]]; then
		[[ $sq_qm =~ ^[0-9]{1,5}$ ]] || {
			form_bad sq_qm "minutes, a whole number"
			return 1
		}
		sq_opt+=",quiet=$sq_qm"
	fi
	if [[ -n $old && -n ${Q_SCH[$old]} && $sq_n != "${Q_NAME[$old]}" ]]; then
		form_bad sq_n "it is scheduled under this name: A removes the schedule first"
		return 1
	fi
	sq_name_ok "$sq_n|$keys|$FORM_MODE|$FORM_WIN|$FORM_SEV|$sq_t$sq_opt|$FORM_PAT" "$old"
}

sq_forget() { # search name : its position file goes with it
	lg_pos_file "$1"
	[[ -e $NF ]] || return 0
	gate "remove $NF" || return 0
	rm -f -- "$NF"
}

# --- The schedule of a saved search (lib/sched.sh) -------------------------------
LG_TAG=cli-toolbox-logs-
sq_sched_check() { # form check
	[[ $sq_act == remove ]] && return 0
	ce_parse "$sq_cron" || {
		form_bad sq_cron "$CE_ERR"
		return 1
	}
	sc_backend
	if [[ $SC_BE == schtasks ]] && ! sc_win_sched "$sq_cron"; then
		form_bad sq_cron "$SC_WERR"
		return 1
	fi
	return 0
}

sq_sched() { # A : run --check of this search at set times
	local q sq_cron sq_act="" tag
	((SHEET == 3)) || {
		not_here A "a schedule belongs to a saved search (SEARCHES)"
		return
	}
	sel_gi || return
	action_busy && return
	q=$GI
	if ((q >= 100000)) || [[ -n ${Q_BAD[$q]} ]]; then
		toast "only a valid saved search can be scheduled" "$YE"
		return
	fi
	if ! declare -F sc_cmd >/dev/null; then
		toast "scheduling needs lib/sched.sh — run logs from the toolbox" "$YE"
		return
	fi
	if [[ -n ${LOGS_SEARCHES:-}${LOGS_STATE:-} ]]; then
		toast "the searches come from LOGS_SEARCHES: a scheduled run would not see them" "$YE"
		return
	fi
	tag=$LG_TAG${Q_NAME[$q]}
	sc_backend
	if [[ $SC_BE == none ]]; then
		toast "no crontab and no Task Scheduler here" "$YE"
		return
	fi
	t_open "Schedule — ${Q_NAME[$q]}"
	sc_where "$tag"
	form_new
	form_note "Runs  logs --check --quiet ${Q_NAME[$q]}  from $SC_WHERE."
	[[ -n ${Q_CH[$q]} ]] || form_note "No alert channel is set for this search: a scheduled run would tell nobody. e sets one."
	[[ ${Q_WIN[$q]} == new ]] || form_note "Tip: with the window \"new\" each line is counted once."
	[[ -n ${Q_SCH[$q]} ]] && form_add sq_act "do what" pick change "" "change|remove"
	sq_cron=${Q_SCH[$q]}
	[[ $sq_cron == on ]] && sq_cron="" # Task Scheduler does not keep the expression
	form_add sq_cron when text "${sq_cron:-*/15 * * * *}" "minute hour day month weekday · */15 * * * * = every 15 minutes"
	form_run Save sq_sched_check || {
		term_close "cancelled"
		return
	}
	if [[ $sq_act == remove ]]; then
		if run_shown sc_remove "$tag"; then
			DIRTY=1
			term_close "schedule removed" "$GR"
		else
			term_close "could not remove the schedule" "$RE"
		fi
		return
	fi
	ce_words "$sq_cron"
	printf '  %s\n\n' "$CE_WORDS"
	if [[ $SC_BE == crontab ]]; then
		sc_cmd "$SCRIPT_DIR/run.sh" --check --quiet "${Q_NAME[$q]}"
		if confirm_yes "  Add it to your crontab? [y/N] " && run_shown sc_cron_put "$tag" "$sq_cron" "$SC_CRON >/dev/null 2>&1"; then
			DIRTY=1
			term_close "scheduled: $CE_WORDS" "$GR"
			return
		fi
	elif confirm_yes "  Add the task? [y/N] " && gate "schedule ${Q_NAME[$q]}"; then
		mkdir -p -- "$STATE_DIR" 2>/dev/null
		if sc_win_tr "$STATE_DIR/sched-${Q_NAME[$q]}.sh" "written by the logs tool for its Task Scheduler entry" \
			"$SCRIPT_DIR/run.sh" --check --quiet "${Q_NAME[$q]}" && run_shown sc_win_put "$tag" "$SC_WIN" "${SC_WARGS[@]}"; then
			DIRTY=1
			term_close "scheduled: $CE_WORDS" "$GR"
			return
		fi
	fi
	term_close "not scheduled"
}

sq_new() { # i / e on SEARCHES : the whole form (e: the selected search as defaults)
	local old=${1:-} keys dk="" sq_n="" sq_t=0 f_kind f_cs sq_ch=none sq_qm="" chans=none f_ctx="" k sq_opt=""
	action_busy && return
	if [[ -n $old && -n ${Q_BAD[$old]} ]]; then
		toast "a bad line has no fields to edit — E edits searches.conf" "$RE"
		return
	fi
	if [[ -n $old ]]; then
		dk=${Q_SRC[$old]} sq_n=${Q_NAME[$old]} sq_t=${Q_THR[$old]} sq_ch=${Q_CH[$old]:-none} sq_qm=${Q_QM[$old]}
		t_open "Edit saved search — $sq_n"
	else
		((NSRC > 0)) && [[ -n ${S_KEY[${SEL_SRC:-0}]:-} ]] && dk=${S_KEY[${SEL_SRC:-0}]}
		t_open "New saved search"
	fi
	form_new
	form_note "sources: file:/path · journal: · journal:UNIT · kernel: · docker:NAME · event:CHANNEL"
	if [[ -n ${_NOTIFY_LIB_LOADED:-} ]]; then
		nt_init "$SCRIPT_DIR/../.."
		if nt_load; then
			for k in ${NT_NAME[@]+"${NT_NAME[@]}"}; do chans+="|$k"; done
		fi
	fi
	[[ "|$chans|" == *"|$sq_ch|"* ]] || chans+="|$sq_ch"
	[[ -n $old ]] || form_note "Tip: F on SOURCES searches the marked sources and offers to save that search."
	form_add sq_n name text "$sq_n" "letters, digits, . _ -"
	form_add keys sources text "$dk" "keys separated by ;"
	if [[ -n $old ]]; then
		find_fields "${Q_PAT[$old]}" "${Q_MODE[$old]}" "${Q_WIN[$old]}" "${Q_SEV[$old]}"
	else
		find_fields
	fi
	form_add sq_t threshold text "$sq_t" "--check exits 1 above this count"
	form_add sq_ch "alert to" pick "$sq_ch" "channels come from: toolbox notify" "$chans"
	form_add sq_qm "quiet minutes" text "$sq_qm" "after an alert, none for so long (empty = the channel's own)"
	form_run Save sq_check find_live || {
		term_close "cancelled"
		return
	}
	if sq_write "$sq_n|$keys|$FORM_MODE|$FORM_WIN|$FORM_SEV|$sq_t$sq_opt|$FORM_PAT" "$old"; then
		if [[ -n $old && $sq_n != "${Q_NAME[$old]}" ]]; then sq_forget "${Q_NAME[$old]}"; fi
		term_close "saved" "$GR"
	else
		term_close "not saved" "$RE"
	fi
}

sq_delete() { # d on SEARCHES : a saved search or an incident
	local q f=$SEARCH_FILE nm line
	sel_gi || return
	action_busy && return
	q=$GI
	if ((q >= 100000)); then
		q=$((q - 100000)) f=$INC_FILE
		nm=${I_NAME[$q]} line=${I_LINE[$q]}
		t_open "Delete incident — $nm"
	else
		nm=${Q_NAME[$q]} line=${Q_LINE[$q]}
		t_open "Delete saved search — $nm"
	fi
	printf '  %s\n\n' "${line//[[:cntrl:]]/?}"
	if ! confirm_yes "  Remove this line from ${f##*/}? [y/N] "; then
		printf '  cancelled — nothing changed.\n'
		term_close "cancelled"
		return
	fi
	if [[ $f == "$SEARCH_FILE" && -n ${Q_SCH[$q]} ]]; then
		if ! run_shown sc_remove "$LG_TAG$nm"; then
			term_close "its schedule could not be removed — nothing deleted" "$RE"
			return
		fi
		DIRTY=1
	fi
	conf_put "$f" "" "$line"
	case $? in
	0)
		[[ $f == "$SEARCH_FILE" ]] && sq_forget "$nm"
		term_close "$nm deleted" "$GR"
		;;
	2) term_close "${f##*/} changed since it was read — press r" "$RE" ;;
	*) term_close "could not write ${f##*/}" "$RE" ;;
	esac
}

# --- The rate chart (m) ------------------------------------------------------------
do_rate() { # m : lines and errors over a window, in 60 steps
	need_loaded || return
	action_busy && return
	sel_src || return
	local i=$SI rw f k a b c n=0 max=0 emax=0 tl=0 te=0 med s1 s2 w lab j x ls="" es=""
	local -a vl=() ve=() so=()
	t_open "Rate — ${S_NAME[$i]}"
	form_new
	form_add rw window pick 1h "the chart has 60 steps" "1h|6h|24h|7d|30d"
	form_run Show || {
		term_close "cancelled"
		return
	}
	TG=("$i")
	elev_setup
	lg_now
	lg_f_reset
	case $rw in 1h) F_BW=60 lab="1 minute" ;; 6h) F_BW=360 lab="6 minutes" ;; 24h) F_BW=1440 lab="24 minutes" ;;
	7d) F_BW=10080 lab="2.8 hours" ;; *) F_BW=43200 lab="12 hours" ;; esac
	F_BN=60
	F_SINCE=$((NOWL - 60 * F_BW))
	FS_KEYS=("${S_KEY[$i]}") FS_NAMES=("${S_NAME[$i]}")
	f="$BG_DIR/rate"
	printf '  %sreading…%s\n\n' "$DI" "$R"
	lg_find_run rate "$f" ""
	x=$F_BW F_BN=0 F_BW=0 LG_ELEV=""
	while IFS=$US read -r a k b c; do
		[[ $a == R ]] || continue
		vl+=("$b") ve+=("$c")
		ls+="$b " es+="$c "
		tl=$((tl + b)) te=$((te + c)) n=$((n + 1))
		((b > max)) && max=$b
		((c > emax)) && emax=$c
		for ((j = ${#so[@]}; j > 0 && so[j - 1] > b; j--)); do so[j]=${so[j - 1]}; done
		so[j]=$b
	done <"$f"
	if ((n == 0 || tl == 0)); then
		printf '  no dated lines in this window.\n'
		term_close "nothing in $rw"
		return
	fi
	med=${so[n / 2]}
	w=$((COLS - 30))
	((w > 60)) && w=60
	((w < 10)) && w=10
	spark_to s1 "$w" "$ls" 0
	spark_to s2 "$w" "$es" 0 r
	printf '  lines   %s  peak %s\n' "$s1" "$max"
	printf '  errors  %s  peak %s\n' "$s2" "$emax"
	printf '\n  %sone step = %s, the newest on the right · %s lines, %s errors · a usual step: %s lines%s\n' \
		"$DI" "$lab" "$tl" "$te" "$med" "$R"
	a=0
	for ((k = 0; k < n; k++)); do
		((vl[k] >= 20 && vl[k] >= 4 * (med + 1))) || ((ve[k] >= 5 && ve[k] * 2 > emax && ve[k] * n > te * 4)) || continue
		((a++)) || printf '\n  %sspikes%s\n' "$YE" "$R"
		((a > 15)) && break
		lg_stamp b $((NOWL - (n - k) * x))
		printf '  %s  %8s lines  %6s errors\n' "$b" "${vl[$k]}" "${ve[$k]}"
	done
	((a)) || printf '\n  no spike: no step stands out.\n'
	term_close
}

# --- Incidents: a time range of some sources, with a note --------------------------
inc_check() { # form check
	local i
	in_note=${in_note//[[:cntrl:]]/ }
	lg_inc_parse "$in_n|$in_from|$in_to|$keys|$in_note" || {
		case $P_BAD in *name*) form_bad in_n "letters, digits, . _ - (40 at most)" ;; *from*) form_bad in_from "$P_BAD" ;; *) form_bad keys "$P_BAD" ;; esac
		return 1
	}
	for ((i = 0; i < ${#I_NAME[@]}; i++)); do
		[[ ${I_NAME[$i]} == "$in_n" && $i != "$old" ]] && {
			form_bad in_n "the name \"$in_n\" is taken"
			return 1
		}
	done
	return 0
}

inc_form() { # [incident index] : B on SOURCES / ERRORS makes one, e on SEARCHES edits it
	local old=${1:-} keys="" in_n="" in_from="" in_to="" in_note="" i t
	need_loaded || return
	action_busy && return
	lg_now
	if [[ -n $old ]]; then
		if [[ -n ${I_BAD[$old]} ]]; then
			toast "a bad line has no fields to edit — E edits incidents.conf" "$RE"
			return
		fi
		in_n=${I_NAME[$old]} in_from=${I_FROM[$old]} in_to=${I_TO[$old]} keys=${I_SRC[$old]} in_note=${I_NOTE[$old]}
		t_open "Edit incident — $in_n"
	else
		if ((SHEET > 1)); then
			not_here B "bookmark a time range on SOURCES or ERRORS"
			return
		fi
		targets || return
		for i in "${TG[@]}"; do
			lg_key_ok "${S_KEY[$i]}" && keys+="${keys:+;}${S_KEY[$i]}"
		done
		lg_stamp in_from $((NOWL - 3600))
		lg_stamp in_to "$NOWL"
		if ((SHEET == 1 && GI >= 100000)); then # a message: from its first to its last time
			t=$((GI - 100000))
			((T_FIRST[t] > 0)) && lg_stamp in_from "${T_FIRST[$t]}"
			((T_LAST[t] > 0)) && lg_stamp in_to $((T_LAST[t] + 60))
		fi
		t_open "Bookmark a time range"
	fi
	form_new
	form_add in_n name text "$in_n" "like db-outage-12-20"
	form_add in_from from text "$in_from" "YYYY-MM-DD HH:MM"
	form_add in_to to text "$in_to" "YYYY-MM-DD HH:MM"
	form_add keys sources text "$keys" "keys separated by ;"
	form_add in_note note text "$in_note" "what happened, what helped"
	form_run Save inc_check || {
		term_close "cancelled"
		return
	}
	if conf_put "$INC_FILE" "$in_n|$in_from|$in_to|$keys|$in_note" "${old:+${I_LINE[$old]}}"; then
		MARKS=" "
		term_close "incident $in_n saved (sheet SEARCHES)" "$GR"
	else
		term_close "not saved: ${INC_FILE##*/} changed or cannot be written" "$RE"
	fi
}

inc_read() { # incident index out-file : every line of its range, in time order, each with its source
	local i=$1 tf=$2
	lg_f_reset
	lg_tpoint "${I_FROM[$i]}"
	F_SINCE=$TP
	lg_tpoint "${I_TO[$i]}"
	F_UNTIL=$((TP + 59))
	lg_keys_split "${I_SRC[$i]}"
	((SUDO_SCAN)) && LG_ELEV=n
	F_SORT=1
	lg_find_run find "$tf.raw" "$tf.sum"
	LC_ALL=C sort -t "$US" -k1,1n -k2,2n "$tf.raw" | LC_ALL=C cut -d "$US" -f 3- >"$tf"
	LG_ELEV="" F_SORT=0
}

inc_view() { # incident index : Enter
	local i=$1 f n
	if [[ -n ${I_BAD[$i]} ]]; then
		toast "a bad line is never read — E edits incidents.conf" "$RE"
		return
	fi
	action_busy && return
	t_open "Incident — ${I_NAME[$i]}"
	printf '  %s to %s\n  %s\n\n  %sreading…%s\n' "${I_FROM[$i]}" "${I_TO[$i]}" "${I_NOTE[$i]}" "$DI" "$R"
	lg_now
	f="$BG_DIR/inc"
	inc_read "$i" "$f"
	n=0
	read -r n _ <"$f.sum"
	if ((${n:-0})); then page cat -- "$f"; else printf '  no lines in that range (rotated files that are gone cannot be read).\n'; fi
	term_close "$n lines"
}

inc_bundle() { # incident index : D, one archive with every source of the range
	local i=$1 tmp f k n=0 path a nm c
	local -a keys names
	if [[ -n ${I_BAD[$i]} ]]; then
		toast "a bad line is never read — E edits incidents.conf" "$RE"
		return
	fi
	action_busy && return
	command -v tar >/dev/null 2>&1 || {
		toast "tar is not installed" "$RE"
		return
	}
	t_open "Archive — ${I_NAME[$i]}"
	lg_now
	path="$EXPORT_DIR/incident-${I_NAME[$i]}.tar.gz"
	printf '  One archive: the note, all lines in time order, one file per source.\n  %sLogs can hold addresses, names and tokens: look at it before you send it on.%s\n\n' "$YE" "$R"
	ask a "  write it to: " "$path"
	[[ -n $a ]] || {
		term_close "cancelled"
		return
	}
	tmp=$(mktemp -d "${TMPDIR:-/tmp}/logs-inc.XXXXXX" 2>/dev/null) || {
		term_close "no temporary folder" "$RE"
		return
	}
	nm="incident-${I_NAME[$i]}"
	(umask 077 && mkdir -- "$tmp/$nm") || {
		rm -rf -- "${tmp:?}"
		term_close "no temporary folder" "$RE"
		return
	}
	printf '  %sreading…%s\n' "$DI" "$R"
	f="$tmp/merged"
	inc_read "$i" "$f"
	read -r n _ <"$f.sum"
	(
		umask 077
		printf 'incident: %s\nhost:     %s\nfrom:     %s\nto:       %s\nsources:  %s\nlines:    %s\nnote:     %s\n' \
			"${I_NAME[$i]}" "${HOSTNAME:-}" "${I_FROM[$i]}" "${I_TO[$i]}" "${I_SRC[$i]//;/, }" "${n:-0}" "${I_NOTE[$i]}" >"$tmp/$nm/incident.txt"
		cat -- "$f" >"$tmp/$nm/merged.log"
	)
	keys=("${FS_KEYS[@]}") names=("${FS_NAMES[@]}")
	for ((k = 0; k < ${#keys[@]}; k++)); do
		FS_KEYS=("${keys[$k]}") FS_NAMES=("${names[$k]}")
		lg_safe_name c "${names[$k]##*/}"
		F_SORT=0
		((SUDO_SCAN)) && LG_ELEV=n
		(umask 077 && lg_find_run find "$tmp/$nm/$((k + 1))-${c%.log}.log" "")
		LG_ELEV=""
	done
	if (umask 077 && cd -- "$tmp" && tar -czf out.tar.gz "$nm") && save_result "$tmp/out.tar.gz" "$a"; then
		rm -rf -- "${tmp:?}"
		term_close "archive written, ${n:-0} lines" "$GR"
	else
		rm -rf -- "${tmp:?}"
		term_close "no archive written" "$RE"
	fi
}

# --- Reports of the ACCESS and SHIPPING sheets -------------------------------------
ax_print() { # source index : AX_* as tables
	local i=$1 c1 c2 c3 c4 c5 hm k t a b c d list
	read -r c1 c2 c3 c4 c5 <<<"${AX_C[i]:-0 0 0 0 0}"
	lg_hum hm "${AX_BY[i]:-0}"
	printf '  %s requests · %s sent · %s lines in another format\n' "${AX_N[i]:-0}" "$hm" "${AX_UN[i]:-0}"
	printf '  2xx %s · 3xx %s · 4xx %s · 5xx %s · 1xx %s\n' "$c2" "$c3" "$c4" "$c5" "$c1"
	for k in "P:REQUESTS     4XX     5XX  PATH" "F:   COUNT  STATUS          PATH" "S: SLOW MS  AVG MS   COUNT  PATH" \
		"I:REQUESTS  FAILED          ADDRESS" "E:     4XX     5XX          ADDRESS" "G:REQUESTS                  PROGRAM"; do
		list=${AX_TOP[i]:-} t=""
		[[ $'\n'$list == *$'\n'"${k%%:*}$US"* ]] || continue
		printf '\n  %s%s%s\n' "$A" "${k#*:}" "$R"
		while [[ -n $list ]]; do
			IFS=$US read -r t a b c d <<<"${list%%$'\n'*}"
			list=${list#*$'\n'}
			[[ $t == "${k%%:*}" ]] || continue
			case $t in
			P | S) printf '  %8s %7s %7s  %s\n' "$a" "$b" "$c" "$d" ;;
			G) printf '  %8s %7s %7s  %s\n' "$a" "" "" "$b" ;;
			*) printf '  %8s %7s %7s  %s\n' "$a" "$b" "" "$c" ;;
			esac
		done
	done
}

ax_page() { (access_apply <"$1" && ax_print "$2"); } # records source-index

ax_report() { # source index : Enter on ACCESS
	local i=$1 aw tf
	action_busy && return
	t_open "Access report — ${S_NAME[$i]}"
	form_new
	form_add aw window text 24h "30m 1h 2d 1w · today · yesterday · 2026-12-10 10:00..11:00 · all"
	form_run Show ax_check || {
		term_close "cancelled"
		return
	}
	TG=("$i")
	elev_setup
	tf="$BG_DIR/access"
	printf '  %sreading…%s\n' "$DI" "$R"
	AL_NONCE="$RANDOM$RANDOM$RANDOM"
	export AL_NONCE
	ax_feed "$i" "$W_SINCE" | al_scan "$NOWL" "$TZOFF" "$((W_SINCE > 0 ? W_SINCE : 1))" "$W_UNTIL" 25 >"$tf"
	LG_ELEV=""
	page ax_page "$tf" "$i"
	term_close
}

ax_check() { # form check -> W_*
	lg_now
	lg_window "$aw" && return 0
	form_bad aw "\"$aw\" is not a time window"
	return 1
}

ship_info() { # shipper index : Enter on SHIPPING
	local i=$1 t
	action_busy && return
	t_open "Log shipping — ${V_NAME[$i]}"
	ship_code "$i"
	printf '  state     : %s\n  config    : %s\n' "$SW" "${V_CONF[$i]:--}"
	t=${V_TGT[$i]}
	while [[ -n $t ]]; do
		printf '  sends to  : %s\n' "${t%%"$PS"*}"
		if [[ $t == *"$PS"* ]]; then t=${t#*"$PS"}; else t=""; fi
	done
	[[ -n ${V_ERR[$i]} ]] && printf '\n  last error of the week\n  %s\n' "${V_ERR[$i]}"
	printf '\n'
	if [[ $J_STATE == ok ]]; then
		run_read journalctl --no-pager -q -u "${V_NAME[$i]}" -n 20 -o short-iso | lg_clean
	fi
	term_close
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

# --- Limits (e on SPACE): a logrotate rule, journald's size, docker's defaults -----
LR_DIR=/etc/logrotate.d
LG_HEAD="# written by the logs tool of cli-toolbox"

lr_word() { # directive text : its value in a rule text -> LW; 1 = it is not there
	local l k v
	LW=""
	while IFS= read -r l; do
		read -r k v <<<"$l"
		if [[ $k == "$1" ]]; then
			LW=$v
			return 0
		fi
	done <<<"$2"
	return 1
}

lr_rule() { # path : the rule of the form's fields -> RULE
	local o g d=${1%/*} m=""
	RULE="$LG_HEAD"$'\n'"\"$1\" {"$'\n'
	case $lr_when in
	size) RULE+=$'\t'"size $lr_size"$'\n' ;;
	*)
		RULE+=$'\t'"$lr_when"$'\n'
		[[ -n $lr_size ]] && RULE+=$'\t'"maxsize $lr_size"$'\n'
		;;
	esac
	RULE+=$'\t'"rotate $lr_keep"$'\n'$'\t'"missingok"$'\n'$'\t'"notifempty"$'\n'
	[[ $lr_comp == y ]] && RULE+=$'\t'"compress"$'\n'$'\t'"delaycompress"$'\n'
	if [[ $lr_how == copytruncate ]]; then
		RULE+=$'\t'"copytruncate"$'\n'
	elif [[ -n $lr_cmd ]]; then
		RULE+=$'\t'"sharedscripts"$'\n'$'\t'"postrotate"$'\n'$'\t\t'"$lr_cmd"$'\n'$'\t'"endscript"$'\n'
	fi
	# A folder that is not root's alone: logrotate works there as its owner,
	# else whoever owns it could lead root to another file.
	read -r m _ o g _ < <(LC_ALL=C ls -ldL -- "${d:-/}" 2>/dev/null)
	if [[ $o != root || ${m:5:1} == w || ${m:8:1} == w ]]; then
		[[ $o =~ ^[a-zA-Z_][a-zA-Z0-9._-]*$ && $g =~ ^[a-zA-Z_][a-zA-Z0-9._-]*$ ]] && RULE+=$'\t'"su $o $g"$'\n'
	fi
	RULE+="}"$'\n'
}

lr_test() { # rule-text : logrotate -d on a copy of root's own; 1 = it found a mistake. Nothing is rotated
	local out rc=0
	printf '  %s$ logrotate -d (the new text)%s\n\n' "$DI" "$R"
	# shellcheck disable=SC2016
	out=$(as_root sh -c 'umask 077; t=$(mktemp) || exit 1; printf %s "$1" >"$t"; logrotate -d "$t" 2>&1; r=$?; rm -f "$t"; exit $r' sh "$1") || rc=$?
	printf '%s\n' "$out" | lg_clean | LC_ALL=C awk 'NR <= 40 { print "    " $0 }'
	if ((rc)) || [[ $out == *error:* ]]; then
		printf '\n  %s✖ logrotate does not accept it: nothing is written.%s\n' "$RE" "$R"
		return 1
	fi
	printf '\n  %s✔ logrotate accepts it%s\n' "$GR" "$R"
	return 0
}

sys_put() { # new-text target old-text question : show the difference, ask, write with a backup
	local tf rc=1 tmp
	WF_DIR="$SCRIPT_DIR/backups"
	tmp=$(mktemp "${TMPDIR:-/tmp}/logs-old.XXXXXX" 2>/dev/null) || return 1
	printf '%s' "$3" >"$tmp"
	if wf_new < <(printf '%s' "$1"); then
		tf=$TMPF
		printf '\n  %s%s%s' "$B" "$2" "$R"
		wf_diff "$tmp" "$tf"
		if ! confirm_yes "  $4 [y/N] "; then
			printf '  cancelled — nothing changed.\n'
			rc=2
		elif ! wf_get "$2"; then
			:
		elif [[ $WF_OLD != "$3" ]]; then
			printf '  %s%s changed meanwhile: nothing is written. Press r and try again.%s\n' "$RE" "$2" "$R"
		else
			rc=0
			if [[ ! -d ${2%/*} ]]; then run_shown as_root mkdir -p -m 755 -- "${2%/*}" || rc=1; fi
			((rc)) || wf_put "$tf" "$2" || rc=1
		fi
		rm -f -- "$tf"
	fi
	rm -f -- "$tmp"
	return $rc
}

lr_check() { # form check of a rule
	local re_s='^[1-9][0-9]{0,8}[kMG]?$'
	if [[ $lr_when == size && -z $lr_size || -n $lr_size && ! $lr_size =~ $re_s ]]; then
		form_bad lr_size "a size like 100M or 1G"
		return 1
	fi
	[[ $lr_keep =~ ^[0-9]{1,4}$ ]] || {
		form_bad lr_keep "how many old files stay, a number"
		return 1
	}
	if [[ $lr_cmd == *[[:cntrl:]]* || $lr_cmd == *endscript* ]]; then
		form_bad lr_cmd "one command line"
		return 1
	fi
	return 0
}

lr_live() { # form hook
	local x=0
	[[ $lr_how == copytruncate ]] && x=1
	form_off lr_cmd "$x"
}

do_rule() { # the rule of the selected log file: made or changed by a form, a rule of others in the editor
	local f=${S_ID[$SI]} t nm tf rc old="" LRI lr_when=weekly lr_size="" lr_keep=4 lr_comp=y lr_how=copytruncate lr_cmd="" RULE=""
	command -v logrotate >/dev/null 2>&1 || {
		toast "logrotate is not installed" "$RE"
		return
	}
	if [[ $f == *[[:cntrl:]\"\\*?\[\]{}]* || $f != /* ]]; then
		toast "a path with quotes or wildcards cannot be put into a rule" "$YE"
		return
	fi
	t_open "Rotation rule — $f"
	[[ -n $SUDO ]] && { run_read sudo -v || {
		term_close "needs root" "$RE"
		return
	}; }
	if lr_of "$SI"; then
		t=${G_FILE[$LRI]}
		wf_get "$t" || {
			term_close "$t cannot be read" "$RE"
			return
		}
		old=$WF_OLD
	else
		nm=${f#/}
		nm=${nm//[!A-Za-z0-9]/_}
		t="$LR_DIR/cli-toolbox-${nm:0:120}"
		wf_get "$t" || {
			term_close "$t cannot be read" "$RE"
			return
		}
		if [[ -n $WF_OLD ]]; then
			printf '  %s%s exists, but the last scan did not find it. Press r first.%s\n' "$YE" "$t" "$R"
			term_close "nothing changed"
			return
		fi
	fi
	if [[ -n $old && $old != "$LG_HEAD"* ]]; then
		# Written by a package or by hand: all of it, in the editor, on a copy.
		printf '  The rule is in %s, which was not written here.\n  A copy opens in your editor; it is tested before anything is written.\n\n' "$t"
		GATE_READ=1
		confirm_yes "  Open it? [y/N] " || {
			GATE_READ=0
			term_close "cancelled"
			return
		}
		wf_new < <(printf '%s' "$old") || {
			term_close "nothing changed" "$RE"
			return
		}
		tf=$TMPF
		GATE_READ=1
		edit_file "$tf"
		RULE=$(cat -- "$tf" && printf x)
		RULE=${RULE%x}
		rm -f -- "$tf"
		if [[ $RULE == "$old" ]]; then
			term_close "unchanged"
			return
		fi
	else
		if [[ -n $old ]]; then
			lr_size=""
			for lr_when in daily weekly monthly size; do lr_word "$lr_when" "$old" && break; done
			lr_word size "$old" && lr_size=$LW
			lr_word maxsize "$old" && lr_size=$LW
			lr_word rotate "$old" && lr_keep=$LW
			lr_word compress "$old" || lr_comp=n
			if ! lr_word copytruncate "$old"; then
				lr_how="new file"
				[[ $old == *postrotate$'\n'* ]] && lr_cmd=${old#*postrotate$'\n'} && lr_cmd=${lr_cmd%%$'\n'*} && lg_trim lr_cmd "$lr_cmd"
			fi
		fi
		form_new
		form_note "copytruncate works with every program, but lines written in that moment are lost. \"new file\" loses nothing when the command tells the program to open its log again."
		form_add lr_when rotate pick "$lr_when" "" "daily|weekly|monthly|size"
		form_add lr_size "at this size" text "$lr_size" "100M, 1G · with daily, weekly or monthly: also when it is larger"
		form_add lr_keep "keep old files" text "$lr_keep"
		form_add lr_comp compress yn "$lr_comp"
		form_add lr_how method pick "$lr_how" "" "copytruncate|new file"
		form_add lr_cmd "then run (root)" text "$lr_cmd" "systemctl reload nginx"
		form_run Next lr_check lr_live || {
			term_close "cancelled"
			return
		}
		lr_rule "$f"
	fi
	lr_test "$RULE" || {
		term_close "the rule has a mistake — nothing written" "$RE"
		return
	}
	sys_put "$RULE" "$t" "$old" "Write this rule?"
	rc=$?
	case $rc in
	0)
		DIRTY=1
		term_close "rule written: ${t##*/}" "$GR"
		;;
	2) term_close "cancelled" ;;
	*) term_close "the rule was not written" "$RE" ;;
	esac
}

JD_FILE=/etc/systemd/journald.conf.d/50-cli-toolbox.conf
jd_check() { # form check
	local re_s='^[1-9][0-9]{0,8}[KMGT]?$' re_t='^[1-9][0-9]{0,5}(s|m|min|h|day|days|d|week|weeks|w|month|months|year|years)?$'
	if [[ -n $jd_max && ! $jd_max =~ $re_s ]]; then
		form_bad jd_max "a size like 500M or 2G, or empty"
		return 1
	fi
	if [[ -n $jd_ret && ! $jd_ret =~ $re_t ]]; then
		form_bad jd_ret "a time like 2weeks or 30day, or empty"
		return 1
	fi
	return 0
}

do_journal_limits() { # a drop-in of its own; the restart is a question of its own
	local old new jd_max jd_ret jd_fwd=default k
	t_open "Journal limits"
	wf_get "$JD_FILE" || {
		term_close "$JD_FILE cannot be read" "$RE"
		return
	}
	old=$WF_OLD
	if [[ -n $old && $old != "$LG_HEAD"* ]]; then
		printf '  %s%s was not written here: it is left alone.%s\n' "$YE" "$JD_FILE" "$R"
		term_close "nothing changed"
		return
	fi
	jd_max=$J_MAXUSE jd_ret=$J_RET
	case $J_FWD in yes | true | 1 | on) jd_fwd=yes ;; no | false | 0 | off) jd_fwd=no ;; esac
	form_new
	form_note "Empty = the system's own default: 10 % of the disk (4G at most), no age limit."
	form_add jd_max "size at most" text "$jd_max" "500M, 2G"
	form_add jd_ret "keep at most" text "$jd_ret" "2weeks, 30day"
	form_add jd_fwd "send to syslog" pick "$jd_fwd" "also to rsyslog or syslog-ng" "default|yes|no"
	form_run Next jd_check || {
		term_close "cancelled"
		return
	}
	new="$LG_HEAD"$'\n'"[Journal]"$'\n'
	[[ -n $jd_max ]] && new+="SystemMaxUse=$jd_max"$'\n'
	[[ -n $jd_ret ]] && new+="MaxRetentionSec=$jd_ret"$'\n'
	[[ $jd_fwd == default ]] || new+="ForwardToSyslog=$jd_fwd"$'\n'
	if [[ $new == "$old" ]]; then
		term_close "unchanged"
		return
	fi
	sys_put "$new" "$JD_FILE" "$old" "Write these limits?"
	k=$?
	if ((k)); then
		((k == 2)) && term_close "cancelled" || term_close "not written" "$RE"
		return
	fi
	DIRTY=1
	printf '\n  journald reads the file when it starts. Entries over the new limit are deleted then.\n'
	if confirm_extra "  Restart systemd-journald now? [y/N] "; then
		if run_shown as_root systemctl restart systemd-journald; then
			term_close "limits written, journald restarted" "$GR"
		else
			term_close "limits written, but journald did not restart" "$RE"
		fi
	else
		term_close "limits written; they count from journald's next start" "$YE"
	fi
}

# daemon.json without a JSON tool: checks the whole text, then prints it with the
# log settings changed and every other member as it was written.
#   op=get  driver, max-size, max-file, one per line     op=set  the new text
# Exit 1: not valid JSON, or not an object.
IFS= read -r -d '' LG_DJ_AWK <<'AWK'
function ws() { while (p <= n && index(" \t\r\n", substr(s, p, 1))) p++ }
function bad() { er = 1; p = n + 1 }
function str(    a, c) {
	a = p
	if (substr(s, p, 1) != "\"") { bad(); return "" }
	for (p++; p <= n; p++) {
		c = substr(s, p, 1)
		if (c == "\\") p++
		else if (c == "\"") { p++; return substr(s, a, p - a) }
		else if (c < " ") break
	}
	bad()
	return ""
}
function val(    a, c, r) {
	ws()
	a = p
	c = substr(s, p, 1)
	if (c == "\"") return str()
	if (c == "{" || c == "[") {
		p++
		ws()
		if (substr(s, p, 1) == (c == "{" ? "}" : "]")) { p++; return substr(s, a, p - a) }
		while (!er) {
			if (c == "{") { ws(); str(); ws(); if (substr(s, p, 1) != ":") { bad(); break }; p++ }
			val()
			ws()
			r = substr(s, p, 1)
			p++
			if (r == (c == "{" ? "}" : "]")) return substr(s, a, p - a)
			if (r != ",") bad()
		}
		return ""
	}
	if (match(substr(s, p, 400), /^(true|false|null|-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][-+]?[0-9]+)?)/)) { p += RLENGTH; return substr(s, a, p - a) }
	bad()
	return ""
}
function members(text, K, V,    m, k) { # the members of an object that was checked already
	s = text; n = length(s); p = 2; m = 0
	while (!er) {
		ws()
		if (substr(s, p, 1) == "}") break
		k = str()
		ws(); p++
		m++
		K[m] = k
		V[m] = val()
		ws()
		if (substr(s, p, 1) == ",") p++
	}
	return m
}
function put(K, V, m, k, v,    i) { # set (v "" = remove) -> the new count
	for (i = 1; i <= m; i++) if (K[i] == k) { V[i] = v; return m }
	if (v == "") return m
	K[m + 1] = k; V[m + 1] = v
	return m + 1
}
function plain(v) { gsub(/"/, "", v); return v }
{ all = all $0 "\n" }
END {
	if (all ~ /^[ \t\r\n]*$/) all = "{}"
	s = all; n = length(s); p = 1
	ws(); a = p
	if (substr(s, p, 1) != "{") exit 1
	top = val()
	ws()
	if (er || p <= n) exit 1
	N = members(top, K, V)
	for (i = 1; i <= N; i++) {
		if (seen[K[i]]++) exit 1
		if (K[i] == "\"log-driver\"") drv = plain(V[i])
		if (K[i] == "\"log-opts\"") { if (substr(V[i], 1, 1) != "{") exit 1; opts = V[i] }
	}
	M = (opts == "" ? 0 : members(opts, OK, OV))
	if (op == "get") {
		for (i = 1; i <= M; i++) { if (OK[i] == "\"max-size\"") a1 = plain(OV[i]); if (OK[i] == "\"max-file\"") a2 = plain(OV[i]) }
		print drv; print a1; print a2
		exit 0
	}
	M = put(OK, OV, M, "\"max-size\"", size == "" ? "" : "\"" size "\"")
	M = put(OK, OV, M, "\"max-file\"", files == "" ? "" : "\"" files "\"")
	o = ""
	for (i = 1; i <= M; i++) if (OV[i] != "") o = o (o == "" ? "" : ",") "\n    " OK[i] ": " OV[i]
	N = put(K, V, N, "\"log-driver\"", "\"" driver "\"")
	N = put(K, V, N, "\"log-opts\"", o == "" ? "" : "{" o "\n  }")
	o = ""
	for (i = 1; i <= N; i++) if (V[i] != "") o = o (o == "" ? "" : ",") "\n  " K[i] ": " V[i]
	print "{" o "\n}"
}
AWK

DJ_FILE=/etc/docker/daemon.json
dj_check() { # form check
	[[ $dj_size =~ ^[1-9][0-9]{0,8}[kmg]$ ]] || {
		form_bad dj_size "a size like 10m or 1g"
		return 1
	}
	[[ $dj_num =~ ^[1-9][0-9]{0,2}$ ]] || {
		form_bad dj_num "a number from 1 on"
		return 1
	}
}

do_docker_limits() { # the engine's log defaults in daemon.json; its restart is a question of its own
	local old new dj_drv dj_size dj_num cur k tf
	if [[ ! -d /etc/docker ]] && ! command -v dockerd >/dev/null 2>&1; then
		toast "the docker engine does not run on this system itself: set its log limits where it runs" "$YE"
		return
	fi
	t_open "Docker log defaults — $DJ_FILE"
	wf_get "$DJ_FILE" || {
		term_close "$DJ_FILE cannot be read" "$RE"
		return
	}
	old=$WF_OLD
	cur=$(printf '%s' "$old" | LC_ALL=C awk -v op=get "$LG_DJ_AWK") || {
		printf '  %s%s is not valid JSON: it is left alone. Docker would not start with it either.%s\n' "$RE" "$DJ_FILE" "$R"
		term_close "daemon.json is not valid JSON" "$RE"
		return
	}
	{
		IFS= read -r dj_drv
		IFS= read -r dj_size
		IFS= read -r dj_num
	} <<<"$cur"
	form_new
	[[ -n $dj_drv && $dj_drv != json-file && $dj_drv != local ]] &&
		form_note "The default driver is \"$dj_drv\" now. These limits need json-file or local."
	case $dj_drv in json-file | local) ;; *) dj_drv=json-file ;; esac
	form_note "For containers made from now on; the ones that exist keep their settings until they are created again."
	form_add dj_drv driver pick "$dj_drv" "local is smaller and faster; some log shippers read json-file only" "json-file|local"
	form_add dj_size "file size" text "${dj_size:-10m}" "10m, 1g"
	form_add dj_num "files kept" text "${dj_num:-3}"
	form_run Next dj_check || {
		term_close "cancelled"
		return
	}
	new=$(printf '%s' "$old" | LC_ALL=C awk -v op=set -v driver="$dj_drv" -v size="$dj_size" -v files="$dj_num" "$LG_DJ_AWK") &&
		printf '%s' "$new" | LC_ALL=C awk -v op=get "$LG_DJ_AWK" >/dev/null || {
		term_close "the new text is not valid JSON — nothing written" "$RE"
		return
	}
	new+=$'\n'
	if [[ $new == "$old" ]]; then
		term_close "unchanged"
		return
	fi
	if command -v dockerd >/dev/null 2>&1; then
		tf=$(mktemp "${TMPDIR:-/tmp}/logs-dj.XXXXXX" 2>/dev/null) || {
			term_close "no temporary file" "$RE"
			return
		}
		printf '%s' "$new" >"$tf"
		if ! run_read dockerd --validate --config-file "$tf"; then
			rm -f -- "$tf"
			term_close "dockerd does not accept it — nothing written" "$RE"
			return
		fi
		rm -f -- "$tf"
	fi
	sys_put "$new" "$DJ_FILE" "$old" "Write daemon.json?"
	k=$?
	if ((k)); then
		((k == 2)) && term_close "cancelled" || term_close "not written" "$RE"
		return
	fi
	DIRTY=1
	printf '\n  The engine reads the file when it starts. %sA restart stops every running container,\n  unless live-restore is on; only those with a restart policy come back.%s\n' "$YE" "$R"
	if confirm_extra "  Restart the docker engine now? [y/N] "; then
		if command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
			run_shown as_root systemctl restart docker
		else
			run_shown as_root service docker restart
		fi
		if ((RC == 0)); then term_close "written, docker restarted" "$GR"; else term_close "written, but docker did not restart" "$RE"; fi
	else
		term_close "written; it counts from the engine's next start" "$YE"
	fi
}

do_limits() { # e on SPACE : by what the selection is
	need_loaded || return
	action_busy && return
	sel_src || return
	if [[ $BK != linux || -z ${_FILES_LIB_LOADED:-} ]]; then
		not_here e "rules and limits are for Linux (logrotate, journald, docker)"
		return
	fi
	case ${S_KIND[$SI]} in
	file) do_rule ;;
	journal) do_journal_limits ;;
	docker) do_docker_limits ;;
	*) not_here e "nothing limits this log here" ;;
	esac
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
	kernel) printf '  The kernel log, read from the %s. F searches it, L follows it.\n' "${S_P1[$i]}" ;;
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
	lg_f_reset
	F_SINCE=$((NOWL - 86400)) F_FLOOR=4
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
	3) if ((GI >= 100000)); then t="${I_FROM[GI - 100000]} .. ${I_TO[GI - 100000]}"; else t="logs --check ${Q_NAME[$GI]}"; fi ;;
	5) t=${V_CONF[$GI]:-${V_NAME[$GI]}} ;;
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
	((SHEET == 3)) && sel_gi && ((GI >= 100000)) && f=$INC_FILE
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
	*) not_here d "nothing to remove on this sheet" ;;
	esac
}

do_new() { # i : by sheet
	case $SHEET in
	3) sq_new ;;
	5) not_here i "shippers are shown only" ;;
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
	3) if ((GI >= 100000)); then inc_view $((GI - 100000)); else sq_run "$GI"; fi ;;
	4) ax_report "$GI" ;;
	5) ship_info "$GI" ;;
	esac
}

handle_ev() {
	EV="${1:-$EV}"
	((SHEET == 0)) && sel_gi && SEL_SRC=$GI
	sheet_ev
	case $? in
	0)
		((SHEET == 4)) && start_access
		return 0
		;;
	1) return 1 ;;
	esac
	case "$EV" in
	KEY:f | KEY:L) do_follow ;;
	KEY:F) do_find 0 ;;
	KEY:D) if ((SHEET == 3)) && sel_gi && ((GI >= 100000)); then inc_bundle $((GI - 100000)); else do_find 1; fi ;;
	KEY:m) do_rate ;;
	KEY:B) inc_form ;;
	KEY:A) sq_sched ;;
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
			sel_gi && if ((GI >= 100000)); then inc_form $((GI - 100000)); else sq_new "$GI"; fi
		elif ((SHEET == 2)); then
			do_limits
		else
			not_here e "editing works on SPACE and SEARCHES (E opens the conf file)"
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
	# shellcheck disable=SC2034 # the viewer of lib/tui.sh colors lines by severity
	VW_SEV=1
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
		lg_check "${@:2}"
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
