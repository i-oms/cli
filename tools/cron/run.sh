#!/usr/bin/env bash
# ============================================================================
#  CRON MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Scheduled jobs: your crontab, system cron, timers and Task Scheduler.
#  Sheets 01 crontab  02 system  03 timers (systemd/launchd)  04 windows
#  Keys   ↑↓ / j k  move     ←→ / Tab / h l  switch sheet     1–4  a sheet
#         Enter  edit a job · view a system job, timer or task
#         i new job / timer / task (presets, next runs shown)  e edit
#         E edit the whole crontab  t pause/resume  d remove  C duplicate
#         R run now (cron-like env)  L log  v view  N next-run calculator
#         U restore a backup  H record runs, lock, timeout, output, ping  V setting line
#         W busy hours  m job to timer  S another user's crontab  p Microsoft tasks
#         r refresh  / find  ? help  s settings  q quit (from the toolbox: q / b, Q)
#  Mouse  click row = select · click again = Enter · wheel = scroll
#         click a sheet tab = switch
#  Flags  -l / --list   plain tables (also without a TTY); --list --json: JSON
#         --check [NAME]  problems, exit 0-3 (docs/guide.md)  -h / --help  this
#  Env    CRON_ETC (default /etc), CRON_TOOL_STATE (backups and job logs)
#  Needs  crontab (Linux/macOS) or schtasks (Windows); systemctl for timers
#  Config settings.conf next to this script (saved by s)
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Cron Manager needs bash."
	exit 1
}

SELF="${BASH_SOURCE[0]}"
# This script's folder without forking (a `$(cd "$(dirname …)" && pwd)` costs
# two forks on every start, about a second each on a busy Windows host).
SCRIPT_DIR=${BASH_SOURCE[0]%/*}
[[ $SCRIPT_DIR == "${BASH_SOURCE[0]}" ]] && SCRIPT_DIR=.
[[ -n $SCRIPT_DIR ]] || SCRIPT_DIR=/
# Only when the way back exists: from a deleted or closed starting folder the
# shell could not return, so the path is then used as written.
if [[ -d $PWD && -x $PWD ]] && CDPATH='' cd -- "$SCRIPT_DIR" 2>/dev/null; then
	SCRIPT_DIR=$PWD
	CDPATH='' cd -- "$OLDPWD" 2>/dev/null
elif [[ $SCRIPT_DIR != /* ]]; then
	SCRIPT_DIR=$PWD/$SCRIPT_DIR
fi
SETTINGS_FILE="${SCRIPT_DIR}/settings.conf"

# Shared TUI runtime, resolved from this script (never $PWD).
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"
CK_LIB="${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/check.sh
[[ -r $CK_LIB ]] && . "$CK_LIB"

# The cron evaluator (ce_*: parse, next runs, words) lives in lib/sched.sh, a
# data library that needs no lib/tui.sh (shared with the backup tool). A lone
# copy of this folder has no lib: --list still prints every table, with
# schedules as written and no next runs or validation (CE_OK=0).
SC_LIB="${SCRIPT_DIR}/../../lib/sched.sh"
# shellcheck source=../../lib/sched.sh
[[ -r $SC_LIB ]] && . "$SC_LIB"
CE_OK=0
declare -F ce_parse >/dev/null && CE_OK=1
DT_LIB="${SCRIPT_DIR}/../../lib/dates.sh"
# shellcheck source=../../lib/dates.sh
[[ -r $DT_LIB ]] && . "$DT_LIB"

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."

# --- State ------------------------------------------------------------------
SHEETS=4 # 0 crontab  1 system  2 timers  3 windows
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
TUI_NAME="Cron Manager"
SUBTITLE="crontab, system cron, timers, Task Scheduler"
SHEET_FULL=(CRONTAB SYSTEM TIMERS WINDOWS)
SHEET_ABBR=(CRON SYS TIMR WIN)
SHEET_COUNTED=(1 1 1 1)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="edit"
MARKS=" " # no multi-select in this tool
NMARK=0
F_MK=()

LOADED=0
JOB="" # scan | act
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
CNT=(0 0 0 0)
SHOW_MS=0 # 1 = list the \Microsoft\ tasks too (p)

CRON_ETC=${CRON_ETC:-/etc}
STATE_DIR=${CRON_TOOL_STATE:-"${XDG_STATE_HOME:-${HOME:-/tmp}/.local/state}/cli-toolbox-cron"}
LOG_DIR="$STATE_DIR/logs"
JOBS_DIR="$STATE_DIR/jobs-${EUID:-0}" # what wrapped jobs write (runner.sh)
BACKUP_KEEP=10
US=$'\x1f' # field separator of the scan lines (commands contain |)

# What the scan found (scan_apply)
NOW_YMDHM="" # "2026 12 02 14 37"
NOW_MIN=0
NOW_S=0
CT_USER="" # S: whose crontab sheet 01 shows, "" = ours
CT_STATE=pending # pending | ok | none | denied | win
CT_MSG=""
CROND=""                                # running | stopped | "" (unknown / not applicable)
TM_BE=""                                # systemd | launchd | ""
WIN=0                                   # Task Scheduler available
AT_OK=0                                 # at(1) available
CT_RAW=()                               # the user crontab, line by line (writes start from this)
CT_ENV=()                               # "line<TAB>NAME=value" for every environment line
CN_G=0 CN_Y=0 CN_R=0 CN_D=0             # states of the sheet's items (build_list)
CM_KEY="" CM_HRS="" CM_DOW="" CM_MON="" # det_map's cache: one parsed schedule
J_LN=() J_ST=() J_KIND=() J_SCHED=() J_CMD=() J_TAG=() J_DESC=() J_WORDS=()
J_NEXT=() J_FREQ=() J_WARN=() J_CODE=() J_LOG=() J_REC=() J_RC=() J_RUN=() J_END=()
J_PRE=() J_OPT=() J_DUR=() J_STRIP=() J_MISS=() J_MAT=() J_OLDMISS=() J_SKIP=() J_TOOK=() J_TZ=()
CAL_L=() CAL_C=() CAL_T=() CAL_P=() # jobs by hour, the next 7 days: label, codes, counts; the fullest minutes
S_FILE=() S_LN=() S_USER=() S_SCHED=() S_CMD=() S_ST=() S_KIND=() S_WORDS=()
S_NEXT=() S_FREQ=() S_WARN=() S_CODE=()
T_UNIT=() T_ACT=() T_NEXT=() T_LEFT=() T_LAST=() T_SCOPE=() T_CAL=() T_ST=()
T_FILE=() T_RES=() T_BOOT=()
W_NAME=() W_NEXT=() W_STATUS=() W_LAST=() W_RES=() W_AUTHOR=() W_RUN=()
W_DIR=() W_CMT=() W_STATE=() W_USER=() W_SCHED=() W_START=() W_DAYS=()
W_REPEAT=() W_SYS=() W_LOGON=()

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

on_win() {
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}
on_mac() {
	case ${OSTYPE:-} in darwin*) return 0 ;; esac
	return 1
}

# --- Crontab lines -------------------------------------------------------------
# cl_parse LINE HASUSER -> PL_KIND: blank | comment | env | job | disabled
# (the tool's "#~ " marker) | commented (a valid job behind a plain "#") |
# bad, plus PL_SCHED PL_USER PL_CMD PL_TAG PL_ERR, PL_EN / PL_EV for env.
PL_KIND="" PL_SCHED="" PL_USER="" PL_CMD="" PL_TAG="" PL_ERR="" PL_EN="" PL_EV=""

cl_word() { # text -> CW (first word), CR (the rest, leading blanks dropped)
	local t=${1#"${1%%[![:space:]]*}"}
	CW=${t%%[[:space:]]*}
	CR=${t#"$CW"}
	CR=${CR#"${CR%%[![:space:]]*}"}
}

cl_job() { # text hasuser -> PL_SCHED PL_USER PL_CMD PL_TAG ; 1 + PL_ERR
	local t=$1 k sched=""
	cl_word "$t"
	if [[ $CW == @* ]]; then
		sched=$CW
		t=$CR
	else
		for ((k = 0; k < 5; k++)); do
			cl_word "$t"
			[[ -n $CW ]] || {
				PL_ERR="needs 5 schedule fields and a command"
				return 1
			}
			sched+="${sched:+ }$CW"
			t=$CR
		done
	fi
	if (($2)); then
		cl_word "$t"
		PL_USER=$CW
		t=$CR
	fi
	PL_SCHED=$sched
	t=${t%"${t##*[![:space:]]}"}
	[[ -n $t ]] || {
		PL_ERR="no command"
		return 1
	}
	if ((CE_OK)); then
		ce_parse "$sched" || {
			PL_ERR=$CE_ERR
			return 1
		}
	fi
	PL_CMD=$t
	if [[ $t == *" # "* ]]; then
		PL_TAG=${t##* # }
		PL_CMD=${t% # *}
		PL_CMD=${PL_CMD%"${PL_CMD##*[![:space:]]}"}
	fi
	return 0
}

cl_parse() { # line hasuser
	local t off=""
	PL_KIND="" PL_SCHED="" PL_USER="" PL_CMD="" PL_TAG="" PL_ERR="" PL_EN="" PL_EV=""
	t=${1%$'\r'}
	t=${t#"${t%%[![:space:]]*}"}
	if [[ -z $t ]]; then
		PL_KIND=blank
		return 0
	fi
	case $t in
	"#~"*)
		off=disabled
		t=${t#\#\~}
		;;
	"#"*)
		off=commented
		t=${t#\#}
		;;
	esac
	t=${t#"${t%%[![:space:]]*}"}
	if [[ -z $off && $t =~ ^[A-Za-z_][A-Za-z0-9_]*[[:space:]]*= ]]; then
		PL_KIND=env
		PL_EN=${t%%=*}
		PL_EN=${PL_EN%"${PL_EN##*[![:space:]]}"}
		PL_EV=${t#*=}
		PL_EV=${PL_EV#"${PL_EV%%[![:space:]]*}"}
		PL_EV=${PL_EV%"${PL_EV##*[![:space:]]}"}
		case $PL_EV in
		\"*\") PL_EV=${PL_EV:1:${#PL_EV}-2} ;;
		\'*\') PL_EV=${PL_EV:1:${#PL_EV}-2} ;;
		esac
		return 0
	fi
	if cl_job "$t" "$2"; then
		PL_KIND=${off:-job}
	elif [[ $off == disabled ]]; then
		PL_KIND=bad # the tool paused it, so it was a job: show why it is broken
		PL_CMD=$t
	elif [[ -n $off ]]; then
		PL_KIND=comment
		PL_EV=$t
	else
		PL_KIND=bad
		PL_CMD=$t
	fi
	return 0
}

cl_log() { # command -> CL_LOG, the file its output is appended / written to
	local c=$1 f
	CL_LOG=""
	while [[ $c =~ \>\>?[[:space:]]*([^[:space:]\;\&\|\<\>]+)(.*)$ ]]; do
		f=${BASH_REMATCH[1]}
		c=${BASH_REMATCH[2]}
		case $f in /dev/null | \&*) continue ;; esac
		f=${f#\"}
		f=${f%\"}
		f=${f#\'}
		f=${f%\'}
		case $f in "~/"*) f="$HOME/${f#\~/}" ;; '$HOME/'*) f="$HOME/${f#\$HOME/}" ;; esac
		CL_LOG=$f
		return 0
	done
}

cl_warn() { # sched command has-PATH-line -> CL_WARN ("a;b"), CL_CODE g|y|r
	local s=$1 c=$2 w f1 f2 f3 f4 f5
	CL_WARN="" CL_CODE=g
	w=${c//\\%/}
	if [[ $w == *%* ]]; then
		CL_WARN+="unescaped % ends the command (cron turns it into a newline) — write \\%;"
		CL_CODE=y
	fi
	cl_word "$c"
	w=$CW
	while [[ $w =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; do # VAR=x cmd
		cl_word "$CR"
		w=$CW
	done
	case $w in
	"" | cd | test | "[" | "[[" | echo | printf | true | false | exec | export | . | source | if | for | while | case | "(" | "{" | : | set | umask | ulimit | nice | nohup | env | sh | bash | /bin/sh | /bin/bash) ;;
	/*)
		if [[ ! -e $w ]]; then
			CL_WARN+="not found: $w;"
			CL_CODE=r
		elif [[ ! -x $w ]]; then
			CL_WARN+="not executable: $w (chmod +x);"
			CL_CODE=r
		fi
		;;
	~/* | '$HOME/'*) ;;
	*/*)
		CL_WARN+="relative path \"$w\" — cron starts in your home folder;"
		[[ $CL_CODE == g ]] && CL_CODE=y
		;;
	*)
		if (($3 == 0)) && ! PATH=/usr/bin:/bin command -v "$w" >/dev/null 2>&1; then
			CL_WARN+="\"$w\" is not on cron's default PATH (/usr/bin:/bin) — use a full path or add a PATH= line;"
			[[ $CL_CODE == g ]] && CL_CODE=y
		fi
		;;
	esac
	if [[ $s != @* ]]; then
		set -f
		read -r f1 f2 f3 f4 f5 <<<"$s"
		set +f
		if [[ $f3 != \** && $f5 != \** ]]; then
			CL_WARN+="day-of-month and weekday both set: it runs when EITHER matches;"
			[[ $CL_CODE == g ]] && CL_CODE=y
		fi
	fi
	[[ $s == @reboot ]] && CL_WARN+="runs once when the cron daemon starts (boot), not on a clock;"
	CL_WARN=${CL_WARN%;}
}

# CRON_TZ: cronie reads the schedules below that line in its zone; Debian's cron
# and busybox take the line as any other variable (scan_crond sees which).
CZ="" CZ_NOW="" CZ_OFF=0
CZ_KNOWN=0
cl_zone() { # zone ("" = ours) -> CZ, CZ_NOW (the time there), CZ_OFF (minutes ahead of us)
	local y mo d h mi
	CZ="" CZ_NOW="" CZ_OFF=0
	[[ -n $1 && $CZ_KNOWN == 1 && $CE_OK == 1 && -n ${_DT_LIB_LOADED:-} ]] || return 0
	CZ=$1
	CZ_NOW=$(TZ=$1 date '+%Y %m %d %H %M')
	read -r y mo d h mi <<<"$CZ_NOW"
	ce_days "$y" "$mo" "$d"
	CZ_OFF=$((CE_DAYS * 1440 + 10#$h * 60 + 10#$mi))
	read -r y mo d h mi <<<"$NOW_YMDHM"
	ce_days "$y" "$mo" "$d"
	CZ_OFF=$((CZ_OFF - CE_DAYS * 1440 - 10#$h * 60 - 10#$mi))
}

zone_ok() { # zone : 0 when this system has it ("UTC0"-like forms are taken as they are)
	[[ $1 =~ ^[A-Za-z]+[+-]?[0-9]+$ || ! -d /usr/share/zoneinfo || ($1 != *..* && -f /usr/share/zoneinfo/$1) ]]
}

cl_sched_info() { # sched -> CI_WORDS CI_NEXT ("a;b;c;d;e", 5 runs) CI_FREQ (needs NOW_YMDHM; CZ / CZ_OFF: cl_zone)
	local k m
	CI_WORDS="" CI_NEXT="" CI_FREQ=""
	if ((! CE_OK)); then
		CI_WORDS=$1 # a lone copy: no evaluator
		return 0
	fi
	ce_words "$1"
	CI_WORDS=$CE_WORDS
	[[ -n $CZ ]] && CI_WORDS+=" ($CZ)"
	if ce_runs "$1" "${CI_N:-5}" "${CZ_NOW:-$NOW_YMDHM}"; then
		if ((CZ_OFF)); then # shown in our own time, like every other job
			for ((k = 0; k < ${#CE_RUNS[@]}; k++)); do
				ce_mins "${CE_RUNS[$k]}"
				m=$((CE_N - CZ_OFF))
				dt_to_iso $((m / 1440))
				printf -v CE_ST '%s %02d:%02d' "$DT" $((m % 1440 / 60)) $((m % 60))
				CE_RUNS[k]=$CE_ST
			done
		fi
		local IFS=';'
		# @reboot "runs" zero times: CE_RUNS is empty (and expanding an
		# empty array is fatal under set -u on bash 3.2).
		CI_NEXT=""
		((${#CE_RUNS[@]})) && CI_NEXT="${CE_RUNS[*]}"
		ce_freq
		CI_FREQ=$CE_FREQ
		[[ $1 == @reboot ]] && CI_FREQ=boot
	else
		CI_NEXT="" CI_FREQ="never"
	fi
}

# --- Wrapped jobs -----------------------------------------------------------------
# Cron keeps no result, no lock and no time limit, so a job can bring them along:
# `H` puts one fixed prefix before the command and the rest of the line stays as
# it was. The prefix loads runner.sh from our state folder (see there), and only
# when that file is ours: without it the command runs as it is. J_CMD never holds
# the prefix, J_PRE does. Lines of an earlier release have another prefix that
# only notes the last run (wr_old): read, replaced and taken out, never written.
wr_prefix() { # folder "ID option…" -> RP
	RP="_cw='$1/run.sh' _cj='$2'; [ -O \"\$_cw\" ] && . \"\$_cw\"; "
}

wr_old() { # file -> RP, as written in a crontab (% escaped)
	RP="_cr='$1'; _cs=\$(date +\\%s); echo \"run \$_cs\" >\"\$_cr\"; trap 'echo \"\$? \$_cs \$(date +\\%s)\" >\"\$_cr\"' 0; "
}

rec_split() { # command -> RCMD (the command itself), RP (the prefix, "" = none), RF (its record), RO ("ID option…" | old)
	local old="^_cr='([^']+/runs/[A-Za-z0-9-]+)'; " new="^_cw='(/[^']+)/run\.sh' _cj='([0-9]{14}-[0-9]+[a-z0-9= ]*)'; "
	RF="" RP="" RO="" RCMD=$1
	if [[ $1 =~ $new ]]; then
		RO=${BASH_REMATCH[2]} RF="${BASH_REMATCH[1]}/${RO%% *}"
		wr_prefix "${BASH_REMATCH[1]}" "$RO"
	elif [[ $1 =~ $old ]]; then
		RO=old RF=${BASH_REMATCH[1]}
		wr_old "$RF"
	fi
	if [[ -n $RP && $1 == "$RP"* ]]; then
		RCMD=${1#"$RP"}
	else RF="" RP="" RO=""; fi
}

wr_opt() { # "ID option…" name -> WO: its value, "y" when it has none, "" when it is not there
	WO=""
	case " $1 " in
	*" $2="*)
		WO=${1#* "$2"=}
		WO=${WO%% *}
		;;
	*" $2 "*) WO=y ;;
	esac
}

rec_ago() { # seconds -> RA
	local s=$1
	((s < 0)) && s=0
	if ((s < 60)); then RA="${s}s"; elif ((s < 3600)); then RA="$((s / 60))m"; elif ((s < 172800)); then RA="$((s / 3600))h"; else RA="$((s / 86400))d"; fi
}

rec_read() { # file of an old prefix (needs NOW_S) -> RR ok | failed | running | none, RT (in words), RE_T (when it ended)
	local c="" b="" e="" x=""
	RR=none RT="no run yet" RE_T=""
	[[ -f $1 && -r $1 ]] || return 0
	read -r c b e x <"$1" || return 0
	[[ $b =~ ^[0-9]{1,12}$ ]] || return 0
	if [[ $c == run ]]; then
		rec_ago $((NOW_S - b))
		RR=running RT="started $RA ago, no end recorded"
		return 0
	fi
	[[ $c =~ ^[0-9]{1,3}$ && $e =~ ^[0-9]{1,12}$ && -z $x ]] || return 0
	RE_T=$e RTOOK=$((e - b))
	rec_ago $RTOOK
	x=$RA
	rec_ago $((NOW_S - e))
	RR=ok
	((c)) && RR=failed
	RT="exit $c · took $x · $RA ago"
}

HIST_MAX=40 # runs read back: the strip, the sparkline and the gaps
scan_hist() { # ID.hist (needs NOW_S) -> RR ok | failed | late | running | lost | none, RT, RE_T, RTOOK, RDUR, RSTRIP, RSKIP, RPING, H_L (times cron started it)
	local t a b c d x i n=0 from=0
	local -a hs=() hp=() hz=() he=() hc=() hx=()
	RR=none RT="no run yet" RE_T="" RTOOK="" RDUR="" RSTRIP="" RSKIP=0 RPING="" H_L=()
	[[ -f $1 && -r $1 ]] || return 0
	while read -r t a b c d x; do
		[[ $a =~ ^[0-9]{1,12}$ && ($b =~ ^[0-9]{1,12}$ || $t == p) ]] || continue
		case $t in
		s | k)
			[[ $b =~ ^[0-9]{12}$ && $c =~ ^[0-9]{1,10}$ ]] || continue
			[[ -n $CZ && $d =~ ^[0-9]{12}$ ]] && b=$d
			H_L+=("$b")
			if [[ $t == k ]]; then
				RSKIP=$((RSKIP + 1))
				continue
			fi
			hs[n]=$a hp[n]=$c he[n]="" hc[n]="" hx[n]=""
			RPING=""
			n=$((n + 1))
			;;
		e)
			for ((i = n - 1; i >= 0 && i > n - 50; i--)); do
				[[ ${hp[$i]} == "$d" && ${hs[$i]} == "$b" && -z ${he[$i]} && $c =~ ^[0-9]{1,12}$ ]] || continue
				he[i]=$c hc[i]=$a hx[i]=$x
				break
			done
			;;
		p) RPING=$a ;;
		esac
	done <"$1"
	((n)) || return 0
	((n > HIST_MAX)) && from=$((n - HIST_MAX))
	for ((i = from; i < n; i++)); do
		if [[ -z ${he[$i]} ]]; then
			# The last one may still run; an earlier one without an end was cut off.
			((i == n - 1)) && kill -0 "${hp[$i]}" 2>/dev/null && continue
			RSTRIP+=y RDUR+="- "
		else
			if ((hc[i])); then RSTRIP+=r; else RSTRIP+=g; fi
			RDUR+="$((he[i] - hs[i])) "
		fi
	done
	RDUR=${RDUR% }
	i=$((n - 1))
	if [[ -z ${he[$i]} ]]; then
		rec_ago $((NOW_S - hs[i]))
		if kill -0 "${hp[$i]}" 2>/dev/null; then
			RR=running RT="running for $RA"
		else RR=lost RT="started $RA ago and never ended (killed, or the machine went down)"; fi
		return 0
	fi
	RE_T=${he[$i]} RTOOK=$((he[i] - hs[i]))
	rec_ago "$RTOOK"
	t=$RA
	rec_ago $((NOW_S - he[i]))
	RR=ok
	((hc[i])) && RR=failed
	RT="exit ${hc[$i]} · took $t · $RA ago"
	[[ ${hx[$i]} == t ]] && RR=late RT="stopped at its time limit after $t · $RA ago"
	return 0
}

scan_since() { # ID file, on|off, schedule -> SINCE, the minute this schedule was first seen ("" = not now)
	# Times before a job was wrapped, edited or resumed are no missed runs.
	local f=$1.since a="" b="" now=${CZ_NOW:-$NOW_YMDHM}
	now=${now// /}
	SINCE=""
	[[ -r $f ]] && { read -r a b <"$f" || :; }
	if [[ $a =~ ^[0-9]{12}$ && $b == "$2 $CZ $3" ]]; then
		[[ $2 == on ]] && SINCE=$a
		return 0
	fi
	[[ -d ${f%/*} && -O ${f%/*} ]] && (umask 077 && printf '%s %s\n' "$now" "$2 $CZ $3" >"$f") 2>/dev/null
}

stamp_mins() { # YYYYmmddHHMM -> CE_N
	ce_mins "${1:0:4}-${1:4:2}-${1:6:2} ${1:8:2}:${1:10:2}"
}

MISS_MAX=99
miss_gap() { # from-stamp to-minute -> MG_N, MG_AT : times the parsed schedule had between them (2 minutes of grace)
	local y=${1:0:4} mo=${1:4:2} d=${1:6:2} h=${1:8:2} mi=${1:10:2} at
	MG_N=0 MG_AT=""
	while ((MG_N < MISS_MAX)) && ce_next "$y" "$mo" "$d" "$h" "$mi"; do
		y=$CE_Y mo=$CE_MO d=$CE_D h=$CE_H mi=$CE_MI
		printf -v at '%04d-%02d-%02d %02d:%02d' "$y" "$mo" "$d" "$h" "$mi"
		ce_mins "$at"
		((CE_N + 2 < $2)) || break
		MG_N=$((MG_N + 1)) MG_AT=$at
	done
}

miss_find() { # schedule (after scan_hist, scan_since) -> MS_N times missed since the last start, MS_AT the last one, MS_OLD earlier ones
	local i n=${#H_L[@]} prev=$SINCE now=${CZ_NOW:-$NOW_YMDHM}
	MS_N=0 MS_AT="" MS_OLD=0
	[[ -n $SINCE && $1 != @reboot ]] && ((CE_OK)) && ce_parse "$1" || return 0
	for ((i = n > HIST_MAX ? n - HIST_MAX : 0; i < n; i++)); do
		((H_L[i] >= SINCE)) || continue
		stamp_mins "${H_L[$i]}"
		if ((MS_OLD < MISS_MAX)); then
			((H_L[i] > prev)) && miss_gap "$prev" "$CE_N" && MS_OLD=$((MS_OLD + MG_N))
		fi
		prev=${H_L[$i]}
	done
	stamp_mins "${now// /}"
	miss_gap "$prev" "$CE_N"
	MS_N=$MG_N MS_AT=$MG_AT
}

rec_insert() { # crontab line prefix -> RL ; the prefix goes between schedule and command
	local t=$1 n=5 k
	cl_word "$t"
	[[ $CW == @* ]] && n=1
	for ((k = 0; k < n; k++)); do
		cl_word "$t"
		t=$CR
	done
	RL="${1:0:${#1}-${#t}}$2$t"
}

# --- Scan (background) ----------------------------------------------------------
jl() { # fields... -> one US-separated scan line
	local IFS=$US
	printf '%s\n' "$*"
}

scan_tab() { # the text of the crontab sheet 01 shows
	if [[ -z $CT_USER ]]; then
		crontab -l
	else # S asked for the password; a job in the background cannot
		${SUDO:+sudo -n} crontab -u "$CT_USER" -l
	fi
}

CAL_IN=""
cal_add() { # name : the schedule just parsed (CE_*) goes into the busy-hours map
	((CE_OK && ! CE_REBOOT)) || return 0
	CAL_IN+="$CE_MIN|$CE_HOUR|$CE_DOM|$CE_MON|$CE_DOW|$((CE_DOMSTAR || CE_DOWSTAR))|$CZ_OFF|$1"$'\n'
}

cal_scan() { # CAL_IN -> M (a day: its jobs per hour) and P (the fullest minutes) lines
	local y mo d k days="" x
	[[ -n $CAL_IN && -n ${_DT_LIB_LOADED:-} ]] || return 0
	read -r y mo d x <<<"$NOW_YMDHM"
	ce_days "$y" "$mo" "$d"
	d=$CE_DAYS
	for ((k = -1; k < 9; k++)); do # a day more on both sides: other time zones
		dt_to_iso $((d + k))
		days+="$((10#${DT:5:2})) $((10#${DT:8:2})) $((((d + k) % 7 + 11) % 7));"
	done
	printf '%s' "$CAL_IN" | awk -F'|' -v days="$days" -v us="$US" '
		BEGIN { split("Sun Mon Tue Wed Thu Fri Sat", nm, " "); n = split(days, dl, ";") - 1 }
		{
			name = $8
			for (i = 9; i <= NF; i++) name = name "|" $i
			for (k = 1; k <= n; k++) {
				split(dl[k], f, " ")
				if (substr($4, f[1] + 1, 1) != "1") continue
				a = substr($3, f[2] + 1, 1) == "1"; b = substr($5, f[3] + 1, 1) == "1"
				if ($6 ? !(a && b) : !(a || b)) continue
				for (h = 0; h < 24; h++) {
					if (substr($2, h + 1, 1) != "1") continue
					for (m = 0; m < 60; m++) {
						if (substr($1, m + 1, 1) != "1") continue
						t = (k - 2) * 1440 + h * 60 + m - $7
						if (t < 0 || t >= 10080) continue
						s = int(t / 60)
						if (last[s] != NR) { last[s] = NR; c[s]++ }
						q[t]++
						if (q[t] <= 6) who[t] = who[t] (who[t] == "" ? "" : ", ") name
						else if (q[t] == 7) who[t] = who[t] ", …"
					}
				}
			}
		}
		END {
			for (d = 0; d < 7; d++) {
				split(dl[d + 2], f, " ")
				o = sprintf("M%s%s %02d%s", us, nm[f[3] + 1], f[2], us)
				for (h = 0; h < 24; h++) o = o (h ? " " : "") (c[d * 24 + h] + 0)
				print o
			}
			for (k = 0; k < 12; k++) { # the minutes most jobs share
				best = -1
				for (t = 0; t < 10080; t++) if (q[t] > 1 && !(t in done) && (best < 0 || q[t] > q[best])) best = t
				if (best < 0) break
				done[best] = 1
				# The same jobs every day at that time are one line.
				days = ""; x = best % 1440
				for (d = 0; d < 7; d++) if (who[d * 1440 + x] == who[best]) {
					done[d * 1440 + x] = 1
					split(dl[d + 2], f, " "); days = days (days == "" ? "" : " ") nm[f[3] + 1]
				}
				printf "P%s%d%s%02d:%02d%s%s%s%s\n", us, q[best], us, int(x / 60), x % 60, us, days, us, who[best]
			}
		}'
}

ping_ok() { [[ -r $RF.ping ]]; }

scan_crontab() {
	local out rc line i=0 desc="" haspath=0 st code haslock m
	local RF="" RP="" RO="" WO RR RT RE_T RTOOK RDUR RSTRIP RSKIP RPING SINCE MS_N MS_AT MS_OLD
	if ! command -v crontab >/dev/null 2>&1; then
		if on_win; then jl K win "Windows has no crontab — see sheet 04"; else jl K none "crontab is not installed"; fi
		return 0
	fi
	out=$(scan_tab 2>&1)
	rc=$?
	if ((rc != 0)); then
		case $out in
		*"no crontab"* | *"No crontab"* | *"can't open"* | "")
			jl K ok ""
			return 0
			;;
		*)
			jl K denied "${out%%$'\n'*}"
			return 0
			;;
		esac
	fi
	jl K ok ""
	[[ -n $out ]] || return 0
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		jl X "$line"
		RF="" RP="" RO="" RR="" RT="" RE_T="" RTOOK="" RDUR="" RSTRIP="" RSKIP=0 RPING="" MS_N=0 MS_AT="" MS_OLD=0
		cl_parse "$line" 0
		case $PL_KIND in
		blank) desc="" ;;
		comment)
			desc=${PL_EV#"${PL_EV%%[![:space:]]*}"}
			;;
		env)
			jl V "$i" "$PL_EN=$PL_EV"
			[[ $PL_EN == PATH ]] && haspath=1
			if [[ $PL_EN == CRON_TZ ]] && zone_ok "$PL_EV"; then cl_zone "$PL_EV"; fi
			;;
		job | disabled | commented | bad)
			if [[ $PL_KIND == bad ]]; then
				st=bad code=r CL_WARN=$PL_ERR CI_WORDS="invalid: $PL_ERR" CI_NEXT="" CI_FREQ="-"
			else
				rec_split "$PL_CMD"
				PL_CMD=$RCMD
				cl_warn "$PL_SCHED" "$PL_CMD" "$haspath"
				code=$CL_CODE
				cl_sched_info "$PL_SCHED"
				st=on
				if [[ $PL_KIND != job ]]; then
					st=off code=d
				else
					job_name "$PL_TAG" "$desc" "$PL_CMD"
					cal_add "$JN"
				fi
			fi
			cl_log "$PL_CMD"
			if [[ -n $RF && -z $CT_USER ]]; then scan_runs; fi
			[[ $st == on && ($RR == failed || $RR == late) ]] && code=r
			[[ $st == on && $code == g ]] && ((MS_N)) || [[ $st == on && $code == g && $RR == lost ]] && code=y
			jl J "$i" "$st" "$PL_KIND" "$PL_SCHED" "$PL_CMD" "$PL_TAG" "$desc" "$CI_WORDS" \
				"$CI_NEXT" "$CI_FREQ" "$CL_WARN" "$code" "$CL_LOG" "$RF" "$RR" "$RT" "$RE_T"
			jl R "$RP" "$RO" "$RDUR" "$RSTRIP" "$MS_N" "$MS_AT" "$MS_OLD" "$RSKIP" "$RTOOK" "$CZ"
			desc=""
			;;
		esac
		i=$((i + 1))
	done <<<"$out"
}

scan_runs() { # the record of a wrapped job (rec_split) -> RR…, MS_*, CL_LOG, more in CL_WARN (locals of scan_crontab)
	local w="" d m=0 max=0
	if [[ $RO == old ]]; then
		rec_read "$RF"
		return 0
	fi
	scan_hist "$RF.hist"
	scan_since "$RF" "$st" "$PL_SCHED"
	[[ $st == on ]] && miss_find "$PL_SCHED"
	wr_opt "$RO" log
	[[ -n $WO ]] && CL_LOG=$RF.log
	wr_opt "$RO" ping
	if [[ -n $WO ]]; then
		ping_ok || w+="its ping address is gone: nothing is pinged (H sets it again);"
		[[ -n $RPING ]] && w+="the last ping failed (curl error $RPING);"
	fi
	[[ -O ${RF%/*} && -O ${RF%/*}/run.sh ]] || w+="its runner file is gone: the command runs without record, lock or limit (H puts it back);"
	# Longer than the time between two runs: they pile up, or are left out.
	if [[ $CI_NEXT == *";"* ]]; then
		ce_mins "${CI_NEXT%%;*}"
		d=$CE_N m=${CI_NEXT#*;}
		ce_mins "${m%%;*}"
		m=$(((CE_N - d) * 60))
		for d in $RDUR; do [[ $d != - ]] && ((d > max)) && max=$d; done
		if ((m > 0 && max >= m)); then
			rec_ago "$max"
			w+="a run took $RA, longer than the $CI_FREQ between two runs"
			wr_opt "$RO" lock
			if [[ -n $WO ]]; then w+=" (the next one is left out);"; else w+=": they overlap (H allows one at a time);"; fi
		fi
	fi
	[[ -n $w ]] || return 0
	CL_WARN+="${CL_WARN:+;}${w%;}"
	[[ $code == g ]] && code=y
	return 0
}

scan_crond() {
	local p line
	on_win && return 0
	if command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
		for p in cron crond cronie; do
			if systemctl is-active --quiet "$p" 2>/dev/null; then
				jl D running
				return 0
			fi
		done
	fi
	if on_mac; then
		jl D running # launchd starts cron on demand
		return 0
	fi
	if command -v ps >/dev/null 2>&1; then
		p=$(ps -A -o comm= 2>/dev/null || ps 2>/dev/null)
	else # a minimal system without procps
		p=$(cat /proc/[0-9]*/comm 2>/dev/null)
	fi
	[[ -n $p ]] || return 0 # cannot tell: not the same as stopped
	while IFS= read -r line; do
		line=${line%"${line##*[![:space:]]}"} # trailing blanks / CR
		line=${line##*[[:space:]]}
		line=${line##*/}
		case $line in cron | crond | cronie | "{crond}") jl D running && return 0 ;; esac
	done <<<"$p"
	jl D stopped
}

scan_sysfile() { # file : the jobs of /etc/crontab or a cron.d file
	local f=$1 line i=0 st code w nl=1 base=${1##*/} kind
	if [[ ! -r $f ]]; then
		jl S "$f" "" "" "" "(needs root to read)" noread file "" "" "" "" d
		return 0
	fi
	w=""
	[[ $f == */cron.d/* && $base == *.* ]] && w="Debian cron ignores cron.d files with a dot in the name;"
	cl_zone ""
	while IFS= read -r line || {
		[[ -n $line ]] && nl=0
	}; do
		line=${line%$'\r'}
		cl_parse "$line" 1
		case $PL_KIND in
		env) if [[ $PL_EN == CRON_TZ ]] && zone_ok "$PL_EV"; then cl_zone "$PL_EV"; fi ;;
		job | disabled | commented | bad)
			if [[ $PL_KIND == bad ]]; then
				st=bad code=r CL_WARN=$PL_ERR CI_WORDS="invalid: $PL_ERR" CI_NEXT="" CI_FREQ="-"
			else
				cl_warn "$PL_SCHED" "$PL_CMD" 1
				code=$CL_CODE
				cl_sched_info "$PL_SCHED"
				st=on
				if [[ $PL_KIND != job ]]; then
					st=off code=d
				else
					job_name "" "" "$PL_CMD"
					cal_add "$JN"
				fi
			fi
			CL_WARN="$w$CL_WARN"
			[[ -n $w && $code == g ]] && code=y
			kind=line
			jl S "$f" "$i" "$PL_USER" "$PL_SCHED" "$PL_CMD" "$st" "$kind" "$CI_WORDS" "$CI_NEXT" "$CI_FREQ" "$CL_WARN" "$code"
			;;
		esac
		i=$((i + 1))
	done <"$f"
	cl_zone ""
	((nl == 0)) && jl S "$f" "-1" "" "" "(no final newline: cron ignores the last line)" warn file "" "" "" "" y
	return 0
}

scan_system() {
	local f p sched dir words base st code w line
	on_win && return 0
	[[ -e $CRON_ETC/crontab ]] && scan_sysfile "$CRON_ETC/crontab"
	for f in "$CRON_ETC"/cron.d/*; do
		[[ -f $f ]] || continue
		scan_sysfile "$f"
	done
	for p in hourly daily weekly monthly; do
		dir="$CRON_ETC/cron.$p"
		[[ -d $dir ]] || continue
		# The schedule comes from the run-parts line that runs this folder.
		sched=""
		if [[ -r $CRON_ETC/crontab ]]; then
			while IFS= read -r line || [[ -n $line ]]; do
				cl_parse "$line" 1
				[[ $PL_KIND == job && $PL_CMD == *"cron.$p"* ]] && sched=$PL_SCHED && break
			done <"$CRON_ETC/crontab"
		fi
		for f in "$dir"/*; do
			[[ -f $f ]] || continue
			base=${f##*/}
			[[ $base == .placeholder ]] && continue
			st=on code=g w=""
			[[ -x $f ]] || st=off code=d
			case $base in *.*) w="run-parts skips names with a dot on Debian;" && [[ $code == g ]] && code=y ;; esac
			if [[ -n $sched ]]; then
				cl_sched_info "$sched"
			else
				CI_WORDS="$p (run-parts / anacron)" CI_NEXT="" CI_FREQ=$p
				case $p in hourly) CI_FREQ=1h ;; daily) CI_FREQ=1d ;; weekly) CI_FREQ=1w ;; monthly) CI_FREQ=1mo ;; esac
			fi
			jl S "$f" "" root "${sched:-@$p}" "$f" "$st" script "$CI_WORDS" "$CI_NEXT" "$CI_FREQ" "${w%;}" "$code"
		done
	done
	return 0
}

scan_timers_systemd() { # scope (system | user)
	local -a sc=() units=()
	local out line tok n k unit act next left last tsec u id cal mono ast res frag
	[[ $1 == user ]] && sc=(--user)
	out=$(systemctl ${sc[@]+"${sc[@]}"} list-timers --all --no-legend --no-pager 2>/dev/null) || return 0
	local -a L_UNIT=() L_ACT=() L_NEXT=() L_LEFT=() L_LAST=()
	while IFS= read -r line; do
		line=${line%$'\r'}
		set -f
		# shellcheck disable=SC2206
		tok=($line)
		set +f
		n=${#tok[@]}
		unit="" act=""
		for ((k = 0; k < n; k++)); do
			if [[ ${tok[$k]} == *.timer ]]; then
				unit=${tok[$k]}
				act=${tok[$((k + 1))]:-}
				break
			fi
		done
		[[ -n $unit && $unit != *@.timer ]] || continue
		next="" left="" last=""
		k=0
		case ${tok[0]} in
		Mon | Tue | Wed | Thu | Fri | Sat | Sun)
			next="${tok[1]} ${tok[2]:0:5}"
			k=4
			;;
		*) k=1 ;;
		esac
		# LEFT runs to "left" (or is "-"/"n/a"), then LAST like NEXT.
		while ((k < n)) && [[ ${tok[$k]} != *.timer ]]; do
			case ${tok[$k]} in
			Mon | Tue | Wed | Thu | Fri | Sat | Sun)
				last="${tok[$((k + 1))]} ${tok[$((k + 2))]:0:5}"
				break
				;;
			left)
				left+=" left"
				k=$((k + 1))
				break
				;;
			*) left+="${left:+ }${tok[$k]}" ;;
			esac
			k=$((k + 1))
		done
		if [[ -z $last ]]; then
			while ((k < n)) && [[ ${tok[$k]} != *.timer ]]; do
				case ${tok[$k]} in
				Mon | Tue | Wed | Thu | Fri | Sat | Sun)
					last="${tok[$((k + 1))]} ${tok[$((k + 2))]:0:5}"
					break
					;;
				esac
				k=$((k + 1))
			done
		fi
		[[ $left == "n/a" || $left == "-" ]] && left=""
		L_UNIT+=("$unit")
		L_ACT+=("$act")
		L_NEXT+=("$next")
		L_LEFT+=("$left")
		L_LAST+=("$last")
		units+=("$unit")
		[[ -n $act && $act != "-" ]] && units+=("$act")
	done <<<"$out"
	# A disabled timer is unloaded and drops out of list-timers: the unit
	# files list it, so it can be turned back on.
	local u2 s2 r2 seen=" ${L_UNIT[*]-} "
	while read -r u2 s2 r2; do
		[[ $u2 == *.timer && $u2 != *@.timer ]] || continue
		case $seen in *" $u2 "*) continue ;; esac
		seen+="$u2 "
		L_UNIT+=("$u2") L_ACT+=("") L_NEXT+=("") L_LEFT+=("") L_LAST+=("")
		units+=("$u2")
	done <<UNITS
$(systemctl ${sc[@]+"${sc[@]}"} list-unit-files --type=timer --no-legend --no-pager 2>/dev/null)
UNITS
	((${#L_UNIT[@]})) || return 0
	# One show for every timer and its service: calendar, state, result, file,
	# the unit it starts and whether it is enabled at boot.
	local -a S_ID=() S_CAL=() S_AST=() S_RES=() S_FRAG=() S_UNIT=() S_UFS=()
	local tunit="" ufs=""
	id="" cal="" mono="" ast="" res="" frag=""
	while IFS= read -r line || [[ -n $id ]]; do
		line=${line%$'\r'}
		if [[ -z $line ]]; then
			if [[ -n $id ]]; then
				[[ -z $cal && -n $mono ]] && cal=$mono
				S_ID+=("$id") S_CAL+=("$cal") S_AST+=("$ast") S_RES+=("$res") S_FRAG+=("$frag")
				S_UNIT+=("$tunit") S_UFS+=("$ufs")
			fi
			id="" cal="" mono="" ast="" res="" frag="" tunit="" ufs=""
			continue
		fi
		case $line in
		Id=*) id=${line#Id=} ;;
		TimersCalendar=*)
			cal=${line#*OnCalendar=}
			cal=${cal%% ;*}
			[[ $line == *OnCalendar=* ]] || cal=""
			;;
		TimersMonotonic=*)
			mono=${line#*\{ }
			mono=${mono%% ;*}
			[[ $line == *=\{* ]] || mono=""
			;;
		ActiveState=*) ast=${line#ActiveState=} ;;
		Result=*) res=${line#Result=} ;;
		FragmentPath=*) frag=${line#FragmentPath=} ;;
		Unit=*) tunit=${line#Unit=} ;;
		UnitFileState=*) ufs=${line#UnitFileState=} ;;
		esac
	done <<EOF
$(systemctl ${sc[@]+"${sc[@]}"} show -p Id,Unit,UnitFileState,TimersCalendar,TimersMonotonic,ActiveState,Result,FragmentPath "${units[@]}" 2>/dev/null)

EOF
	local i j tst tcal tfile sres tufs
	for ((i = 0; i < ${#L_UNIT[@]}; i++)); do
		tst="" tcal="" tfile="" sres="" tufs=""
		for ((j = 0; j < ${#S_ID[@]}; j++)); do
			if [[ ${S_ID[$j]} == "${L_UNIT[$i]}" ]]; then
				tst=${S_AST[$j]} tcal=${S_CAL[$j]} tfile=${S_FRAG[$j]} tufs=${S_UFS[$j]}
				[[ -z ${L_ACT[$i]} || ${L_ACT[$i]} == "-" ]] && L_ACT[i]=${S_UNIT[$j]}
			elif [[ ${S_ID[$j]} == "${L_ACT[$i]}" ]]; then
				sres=${S_RES[$j]}
				[[ ${S_AST[$j]} == failed ]] && sres=failed
			fi
		done
		jl T "${L_UNIT[$i]}" "${L_ACT[$i]}" "${L_NEXT[$i]}" "${L_LEFT[$i]}" "${L_LAST[$i]}" \
			"$1" "$tcal" "${tst:-unknown}" "$tfile" "$sres" "$tufs"
	done
}

scan_timers_launchd() {
	local f label cal st loaded line
	loaded=$(launchctl list 2>/dev/null)
	for f in "$HOME"/Library/LaunchAgents/*.plist; do
		[[ -f $f ]] || continue
		cal=""
		while IFS= read -r line; do
			case $line in
			*StartCalendarInterval*) cal="calendar" ;;
			*StartInterval*) cal="interval" ;;
			esac
		done <"$f"
		[[ -n $cal ]] || continue
		label=${f##*/}
		label=${label%.plist}
		st=inactive
		case $'\n'"$loaded" in *[[:space:]]"$label"$'\n'* | *[[:space:]]"$label") st=active ;; esac
		jl T "$label" "$label" "" "" "" launchd "$cal" "$st" "$f" ""
	done
}

scan_at() { # jobs of at(1), ours or (as root) everybody's
	local n wd mon d t y q u x mo line
	command -v atq >/dev/null 2>&1 || return 0
	jl A at
	while read -r n wd mon d t y q u x; do
		[[ $n =~ ^[0-9]+$ && $d =~ ^[0-9]+$ && $y =~ ^[0-9]{4}$ ]] || continue
		ce_num "$mon" mon 2>/dev/null || continue
		mo=$CE_N
		printf -v line '%s-%02d-%02d %s' "$y" "$mo" "$((10#$d))" "${t:0:5}"
		x=active
		[[ $q == "=" ]] && x=running
		jl T "at $n" "${u:-${USER:-}}" "$line" "" "" at once "$x" "" "" ""
	done <<EOF
$(LC_ALL=C atq 2>/dev/null)
EOF
}

scan_anacron() { # the jobs of anacrontab: every N days, caught up when the machine was off
	local f=$CRON_ETC/anacrontab per del id cmd cal last next left n
	[[ -r $f ]] || return 0
	while read -r per del id cmd || [[ -n $per ]]; do
		cmd=${cmd%$'\r'}
		[[ $del =~ ^[0-9]+$ && -n $cmd ]] || continue
		case $per in
		@daily) n=1 ;; @weekly) n=7 ;; @monthly) n=31 ;;
		*)
			[[ $per =~ ^[0-9]{1,5}$ ]] || continue
			n=$((10#$per))
			;;
		esac
		cal="every $n days"
		((n == 1)) && cal="every day"
		((n == 31)) && cal="every month"
		cal+=", $del min after start"
		last="" next="" left=""
		{ read -r last <"${CRON_SPOOL:-/var/spool/anacron}/$id"; } 2>/dev/null || :
		if [[ $last =~ ^[0-9]{8}$ ]]; then
			last="${last:0:4}-${last:4:2}-${last:6:2}"
			if ((CE_OK)) && [[ -n ${_DT_LIB_LOADED:-} ]]; then
				ce_days "${last:0:4}" "${last:5:2}" "${last:8:2}"
				dt_to_iso $((CE_DAYS + n))
				next=$DT
				[[ ${next//-/} -lt ${NOW_S_DAY:-0} ]] && left="overdue"
			fi
		else last=""; fi
		jl T "anacron $id" "$cmd" "$next" "$left" "$last" anacron "$cal" active "$f" "" ""
	done <"$f"
}

scan_timers() {
	((CE_OK)) && scan_at
	scan_anacron
	if command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
		jl E systemd
		scan_timers_systemd system
		[[ -n ${XDG_RUNTIME_DIR:-} || $EUID != 0 ]] && scan_timers_systemd user
	elif on_mac; then
		jl E launchd
		scan_timers_launchd
	else
		jl E ""
	fi
}

wt_split() { # csv line -> WF (array of fields); schtasks quotes every field
	local l=${1%$'\r'} f
	WF=()
	l=${l#\"}
	l=${l%\"}
	while [[ $l == *'","'* ]]; do
		f=${l%%'","'*}
		WF+=("$f")
		l=${l#*'","'}
	done
	WF+=("$l")
}

scan_windows() {
	local out line i j name seen=" " sys t
	on_win || return 0
	command -v schtasks.exe >/dev/null 2>&1 || return 0
	jl E win
	out=$(MSYS_NO_PATHCONV=1 schtasks.exe /Query /FO CSV /V /NH 2>/dev/null) || return 0
	local -a N=() R=() G=() # names, merged trigger types, logon modes
	# A task with several triggers prints one line per trigger: merge them.
	while IFS= read -r line; do
		[[ $line == \"* ]] || continue
		wt_split "$line"
		((${#WF[@]} >= 19)) || continue
		name=${WF[1]}
		[[ $name == TaskName ]] && continue
		t=${WF[18]%"${WF[18]##*[![:space:]]}"}
		case $seen in
		*" $name "*)
			for ((j = ${#N[@]} - 1; j >= 0; j--)); do
				if [[ ${N[$j]} == "$name" ]]; then
					case ", ${R[$j]}, " in *", $t, "*) ;; *) R[j]="${R[$j]}, $t" ;; esac
					break
				fi
			done
			continue
			;;
		esac
		seen+="$name "
		N+=("$name")
		R+=("$t")
		G+=("${WF[4]}")
		sys=0
		[[ $name == '\Microsoft\'* ]] && sys=1
		jl W "$name" "${WF[2]}" "${WF[3]}" "${WF[5]}" "${WF[6]}" "${WF[7]}" "${WF[8]}" "${WF[9]}" \
			"${WF[10]}" "${WF[11]}" "${WF[14]}" "@SCHED${#N[@]}" "${WF[19]:-}" "${WF[22]:-}" "${WF[24]:-}" "$sys"
	done <<<"$out"
	for ((i = 0; i < ${#N[@]}; i++)); do jl Y "$((i + 1))" "${R[$i]}"; done
	for ((i = 0; i < ${#N[@]}; i++)); do jl Z "$((i + 1))" "${G[$i]}"; done
}

# A lone copy of the folder has no lib/tui.sh to count the steps for.
[[ -n ${_TUI_LIB_LOADED:-} ]] || { prog_total() { :; }; prog_step() { :; }; }

scan_job() {
	local now d
	now=$(date '+%Y %m %d %H %M' 2>/dev/null)
	NOW_YMDHM=$now
	NOW_S=$(date +%s)
	jl N "$now" "$NOW_S"
	now=${now// /}
	NOW_S_DAY=${now:0:8}
	CAL_IN=""
	CZ_KNOWN=0
	if ! on_win; then
		for d in crond cron; do
			d=$(command -v "$d" 2>/dev/null || command -v "/usr/sbin/$d" 2>/dev/null) || continue
			grep -q CRON_TZ "$d" 2>/dev/null && CZ_KNOWN=1
		done
		jl Q "$CZ_KNOWN"
	fi
	prog_total 5
	scan_crontab
	prog_step
	scan_crond
	prog_step
	scan_system
	cal_scan
	prog_step
	scan_timers
	prog_step
	scan_windows
	prog_step
	return 0
}

# --- Applying the scan (fork-free) ----------------------------------------------
scan_apply() { # stdin: scan_job output
	local tag a b c d e f g h i j k l m n o p q got=0 y mo dd hh mi
	CT_RAW=() CT_ENV=()
	J_LN=() J_ST=() J_KIND=() J_SCHED=() J_CMD=() J_TAG=() J_DESC=() J_WORDS=()
	J_NEXT=() J_FREQ=() J_WARN=() J_CODE=() J_LOG=() J_REC=() J_RC=() J_RUN=() J_END=()
J_PRE=() J_OPT=() J_DUR=() J_STRIP=() J_MISS=() J_MAT=() J_OLDMISS=() J_SKIP=() J_TOOK=() J_TZ=()
CAL_L=() CAL_C=() CAL_T=() CAL_P=() # jobs by hour, the next 7 days: label, codes, counts; the fullest minutes
	S_FILE=() S_LN=() S_USER=() S_SCHED=() S_CMD=() S_ST=() S_KIND=() S_WORDS=()
	S_NEXT=() S_FREQ=() S_WARN=() S_CODE=()
	T_UNIT=() T_ACT=() T_NEXT=() T_LEFT=() T_LAST=() T_SCOPE=() T_CAL=() T_ST=()
	T_FILE=() T_RES=() T_BOOT=()
	W_NAME=() W_NEXT=() W_STATUS=() W_LAST=() W_RES=() W_AUTHOR=() W_RUN=()
	W_DIR=() W_CMT=() W_STATE=() W_USER=() W_SCHED=() W_START=() W_DAYS=()
	W_REPEAT=() W_SYS=() W_LOGON=()
	CT_STATE=none CT_MSG="" CROND="" TM_BE="" WIN=0 AT_OK=0
	while IFS=$US read -r tag a b c d e f g h i j k l m n o p q; do
		case $tag in
		N)
			NOW_YMDHM=$a NOW_S=${b:-0}
			got=1
			read -r y mo dd hh mi <<<"$a"
			if [[ -n $mi ]] && ((CE_OK)); then
				ce_days "$y" "$mo" "$dd"
				NOW_MIN=$((CE_DAYS * 1440 + 10#$hh * 60 + 10#$mi))
			fi
			;;
		K) CT_STATE=$a CT_MSG=$b ;;
		D) CROND=$a ;;
		Q) CZ_KNOWN=$a ;;
		A) AT_OK=1 ;;
		M)
			CAL_L+=("$a") CAL_T+=("$b")
			c=""
			for d in $b; do
				if ((d > 3)); then c+=r; elif ((d > 1)); then c+=y; elif ((d)); then c+=g; else c+=d; fi
			done
			CAL_C+=("$c")
			;;
		P) CAL_P+=("$a$US$b$US$c$US$d") ;;
		E)
			case $a in systemd | launchd) TM_BE=$a ;; win) WIN=1 ;; esac
			;;
		X) CT_RAW+=("$a") ;;
		V) CT_ENV+=("$a	$b") ;;
		J)
			J_LN+=("$a") J_ST+=("$b") J_KIND+=("$c") J_SCHED+=("$d") J_CMD+=("$e")
			J_TAG+=("$f") J_DESC+=("$g") J_WORDS+=("$h") J_NEXT+=("$i") J_FREQ+=("$j")
			J_WARN+=("$k") J_CODE+=("$l") J_LOG+=("$m")
			J_REC+=("$n") J_RC+=("$o") J_RUN+=("$p") J_END+=("$q")
			J_PRE+=("") J_OPT+=("") J_DUR+=("") J_STRIP+=("") J_MISS+=(0) J_MAT+=("") J_OLDMISS+=(0) J_SKIP+=(0) J_TOOK+=("") J_TZ+=("")
			;;
		R) # more about the job just read
			k=$((${#J_LN[@]} - 1))
			((k >= 0)) || continue
			J_PRE[k]=$a J_OPT[k]=$b J_DUR[k]=$c J_STRIP[k]=$d J_MISS[k]=${e:-0} J_MAT[k]=$f
			J_OLDMISS[k]=${g:-0} J_SKIP[k]=${h:-0} J_TOOK[k]=$i J_TZ[k]=$j
			;;
		S)
			S_FILE+=("$a") S_LN+=("$b") S_USER+=("$c") S_SCHED+=("$d") S_CMD+=("$e")
			S_ST+=("$f") S_KIND+=("$g") S_WORDS+=("$h") S_NEXT+=("$i") S_FREQ+=("$j")
			S_WARN+=("$k") S_CODE+=("$l")
			;;
		T)
			T_UNIT+=("$a") T_ACT+=("$b") T_NEXT+=("$c") T_LEFT+=("$d") T_LAST+=("$e")
			T_SCOPE+=("$f") T_CAL+=("$g") T_ST+=("$h") T_FILE+=("$i") T_RES+=("$j") T_BOOT+=("$k")
			;;
		W)
			W_NAME+=("$a") W_NEXT+=("$b") W_STATUS+=("$c") W_LAST+=("$d") W_RES+=("$e")
			W_AUTHOR+=("$f") W_RUN+=("$g") W_DIR+=("$h") W_CMT+=("$i") W_STATE+=("$j")
			W_USER+=("$k") W_SCHED+=("$l") W_START+=("$m") W_DAYS+=("$n") W_REPEAT+=("$o")
			W_SYS+=("${p:-0}")
			;;
		Y)
			# merged trigger types of task number a (1-based)
			W_SCHED[a - 1]=$b
			;;
		Z) W_LOGON[a - 1]=$b ;;
		esac
	done
	((got)) || return 1
	return 0
}

# --- Job control ----------------------------------------------------------------
start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="reading schedules…"
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking: a fork alone is ~250 ms on Windows
	bg_start scan_job && return 0
	JOB=""
	scan_apply <<EOF
$(scan_job)
EOF
	LOADED=1
	build_list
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
			build_list
			[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
		else
			build_list
			toast "could not read the schedules — press r to retry" "$RE"
		fi
		;;
	act)
		if ((rc == 0)); then act_apply; else toast "✖ action failed" "$RE"; fi
		start_scan
		;;
	esac
	return 0
}

# --- Lists ------------------------------------------------------------------
when_short() { # "YYYY-MM-DD HH:MM" -> WS: "14:05" today, "Thu 03:17" this week, "31 Dec" later
	local s=$1 dd
	WS=""
	[[ ${#s} -ge 16 ]] || return 0
	ce_days "${s:0:4}" "${s:5:2}" "${s:8:2}"
	dd=$((CE_DAYS - NOW_MIN / 1440))
	if ((dd == 0)); then
		WS=${s:11:5}
	elif ((dd > 0 && dd < 7)); then
		WS="${CE_DNAME[$(((CE_DAYS % 7 + 11) % 7))]} ${s:11:5}"
	else
		WS="$((10#${s:8:2})) ${CE_MNAME[$((10#${s:5:2}))]}"
	fi
}

job_name() { # tag desc command -> JN, how a job is listed
	JN=$1
	[[ -n $JN ]] && return 0
	JN=$3
	# Drop a leading "cd dir &&" and the redirections: the program is what matters.
	[[ $JN == "cd "*"&& "* ]] && JN=${JN#*&& }
	JN=${JN%%>*}
	JN=${JN%"${JN##*[![:space:]]}"}
	[[ -n $JN ]] || JN=$3
}

win_short() { # schtasks trigger types -> WSH (7 cells)
	case $1 in
	Daily*) WSH=daily ;; Weekly*) WSH=weekly ;; Monthly*) WSH=monthly ;;
	"At logon"*) WSH=logon ;; "At system start"*) WSH=boot ;; "One Time"*) WSH=once ;;
	"On demand"*) WSH=manual ;; "When an event"*) WSH=event ;; "At idle"*) WSH=idle ;;
	Hourly* | Minute*) WSH=repeat ;;
	*) WSH=other ;;
	esac
	[[ $1 == *,* ]] && WSH="${WSH}+"
}

win_ok_res() { # last-result code -> 0 when it is not a failure
	case $1 in 0 | 267008 | 267009 | 267011 | 267012 | 267014 | "" | N/A) return 0 ;; esac
	return 1
}

cn_count() { # code : one more item in that state (build_list)
	case $1 in
	g) CN_G=$((CN_G + 1)) ;;
	y) CN_Y=$((CN_Y + 1)) ;;
	r) CN_R=$((CN_R + 1)) ;;
	*) CN_D=$((CN_D + 1)) ;;
	esac
}

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(JOB NEXT EVERY "LAST RUN:9:r" RESULT:9 TOOK:5:r WHEN:34 SCHEDULE:16 COMMAND:60) ;;
	1) COLH=(JOB NEXT EVERY USER:12 WHEN:34 FILE:34 SCHEDULE:16) ;;
	2) COLH=(TIMER NEXT SCOPE LEFT:12 LAST:16 SCHEDULE:26 RUNS:28) ;;
	# schtasks prints dates in the system's own format: shown, not sorted.
	3) COLH=(TASK STATE TRIGGER "NEXT RUN:22:n" "LAST RUN:22:n" RESULT:24 "RUN AS:16" RUNS:50) ;;
	esac
}

sort_key() { # NEXT shows "Mon 02:30": sort by the full date (list_sort)
	if ((SHEET == 0 && $2 >= ENV0)); then
		SKEY=""
		return 0
	fi
	if ((SHEET == 0)); then # ages and durations are shown short: sort by the number
		case $1 in
		4) SKEY=${J_END[$2]:+$((NOW_S - J_END[$2]))} ;;
		6) SKEY=${J_TOOK[$2]} ;;
		esac
	fi
	(($1 == 2)) || return 0
	case $SHEET in
	0) [[ ${J_ST[$2]} != off && ${J_ST[$2]} != bad && -n ${J_NEXT[$2]} ]] && SKEY=${J_NEXT[$2]%%;*} ;;
	1)
		case ${S_ST[$2]} in off | bad | noread | warn) return 0 ;; esac # a word, no date
		[[ -n ${S_NEXT[$2]} ]] && SKEY=${S_NEXT[$2]%%;*}
		;;
	2) [[ -n ${T_NEXT[$2]} ]] && SKEY=${T_NEXT[$2]} ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1 n l
	case $SHEET in
	0)
		if ((i >= ENV0)); then
			ROWC=("" "" "" "line $((${CT_ENV[i - ENV0]%%	*} + 1))")
			return 0
		fi
		n="" l="" RA=""
		[[ -n ${J_END[i]} ]] && rec_ago $((NOW_S - J_END[i])) && n=$RA
		case ${J_RC[i]} in
		ok) l="exit 0" ;;
		failed) l=${J_RUN[i]%% ·*} ;;
		late) l="timed out" ;;
		running) l=running ;;
		lost) l="no end" ;;
		esac
		((J_MISS[i])) && l=missed
		RA=""
		[[ -n ${J_TOOK[i]} ]] && rec_ago "${J_TOOK[i]}"
		ROWC=("$n" "$l" "$RA" "${J_WORDS[i]}" "${J_SCHED[i]}" "${J_CMD[i]}")
		;;
	1)
		[[ -n ${S_SCHED[i]} ]] && n=${S_WORDS[i]} || n=""
		ROWC=("${S_USER[i]}" "$n" "${S_FILE[i]}" "${S_SCHED[i]}")
		;;
	2)
		n=${T_ACT[i]}
		[[ $n == "${T_UNIT[i]}" ]] && n=""
		ROWC=("${T_LEFT[i]% left}" "${T_LAST[i]:0:16}" "${T_CAL[i]}" "$n")
		;;
	3)
		n=${W_NEXT[i]} l=${W_LAST[i]}
		[[ $n == N/A ]] && n=""
		[[ $l == N/A ]] && l=""
		[[ $l == *1999* ]] && l=never # the Task Scheduler's "has not run yet" date
		win_res_text "${W_RES[i]}"
		ROWC=("$n" "$l" "${WRT#*· }" "${W_USER[i]}" "${W_RUN[i]}")
		;;
	esac
}

ENV0=100000 # list indexes from here on are environment lines (CT_ENV), not jobs
env_warn() { # name value -> EW, what is wrong with that line ("" = nothing)
	EW=""
	case $1 in
	CRON_TZ)
		if [[ -z $CT_USER && $CZ_KNOWN == 0 ]]; then
			EW="the cron of this machine does not know CRON_TZ: schedules stay in local time"
		elif ! zone_ok "$2"; then EW="no time zone \"$2\" on this machine"; fi
		;;
	SHELL) [[ -x $2 ]] || EW="$2 is not a program here: no job below can start" ;;
	PATH) [[ $2 == *'$'* || $2 == *'~'* ]] && EW="cron does not expand \$ or ~ in this line" ;;
	esac
	return 0
}

env_sel() { ((SHEET == 0 && GI >= ENV0)); }

env_mask() { # NAME=value -> EM, the value as it may be shown
	EM=${1#*=}
	[[ -n $EM ]] || return 0
	case ${1%%=*} in *[Kk][Ee][Yy]* | *[Tt][Oo][Kk][Ee][Nn]* | *[Ss][Ee][Cc][Rr][Ee][Tt]* | *[Pp][Aa][Ss][Ss]* | *[Aa][Uu][Tt][Hh]* | *[Cc][Rr][Ee][Dd]* | *[Pp][Rr][Ii][Vv][Aa][Tt]* | *PWD*) EM="********" ;; esac
	[[ $EM == *://*@* ]] && EM="${EM%%://*}://***@${EM##*@}"
	return 0
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i st code aux nocase=0 nw=0
	for ((i = 0; i < ${#W_NAME[@]}; i++)); do
		((SHOW_MS || ! W_SYS[i])) && nw=$((nw + 1))
	done
	CNT=("${#J_LN[@]}" "${#S_FILE[@]}" "${#T_UNIT[@]}" "$nw")
	CN_G=0 CN_Y=0 CN_R=0 CN_D=0 # the sheet's states, for the pane's stack
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	set -f
	case $SHEET in
	0)
		for ((i = 0; i < ${#J_LN[@]}; i++)); do
			code=${J_CODE[$i]}
			case ${J_ST[$i]} in
			off) st=paused ;;
			bad) st=invalid ;;
			*)
				if [[ ${J_SCHED[$i]} == @reboot ]]; then
					st="at boot"
				else
					when_short "${J_NEXT[$i]%%;*}"
					st=${WS:-never}
				fi
				;;
			esac
			case ${J_ST[$i]} in off) cn_count d ;; bad) cn_count r ;; *) cn_count "$code" ;; esac
			job_name "${J_TAG[$i]}" "${J_DESC[$i]}" "${J_CMD[$i]}"
			add_row "$i" "$JN" "$st" "$code" "${J_FREQ[$i]}" \
				"$JN ${J_CMD[$i]} ${J_TAG[$i]} ${J_DESC[$i]} ${J_SCHED[$i]} ${J_WORDS[$i]} $st"
		done
		if ((${#CT_ENV[@]})) && [[ -z $QUERY ]]; then add_row -1 SETTINGS "for the lines below each" h "" ""; fi
		for ((i = 0; i < ${#CT_ENV[@]}; i++)); do
			st=${CT_ENV[$i]#*	}
			env_mask "$st"
			st=${st%%=*}
			code=g
			env_warn "$st" "${CT_ENV[$i]#*=}"
			[[ -n $EW ]] && code=y
			add_row "$((ENV0 + i))" "$st" "${EM:-(empty)}" "$code" "" "$st $EM"
		done
		;;
	1)
		for ((i = 0; i < ${#S_FILE[@]}; i++)); do
			code=${S_CODE[$i]}
			case ${S_ST[$i]} in
			off) if [[ ${S_KIND[$i]} == script ]]; then st="no exec"; else st=paused; fi ;;
			bad) st=invalid ;;
			noread) st="root only" ;;
			warn) st=warning ;;
			*)
				when_short "${S_NEXT[$i]%%;*}"
				st=${WS:-${S_FREQ[$i]:-?}}
				[[ ${S_SCHED[$i]} == @reboot ]] && st="at boot"
				;;
			esac
			case ${S_ST[$i]} in off) cn_count d ;; bad | noread) cn_count r ;; *) cn_count "$code" ;; esac
			if [[ ${S_KIND[$i]} == script ]]; then
				job_name "" "" "${S_FILE[$i]#"$CRON_ETC"/}"
			else
				job_name "" "" "${S_CMD[$i]}"
			fi
			add_row "$i" "$JN" "$st" "$code" "${S_FREQ[$i]}" \
				"$JN ${S_FILE[$i]} ${S_USER[$i]} ${S_CMD[$i]} ${S_WORDS[$i]} $st"
		done
		;;
	2)
		for ((i = 0; i < ${#T_UNIT[@]}; i++)); do
			code=d st=${T_ST[$i]}
			case ${T_ST[$i]} in active) code=g ;; failed) code=r ;; esac
			[[ ${T_RES[$i]} == failed || (${T_RES[$i]} != success && -n ${T_RES[$i]} && ${T_SCOPE[$i]} != launchd) ]] && code=r
			if [[ $st == active && -n ${T_NEXT[$i]} ]]; then
				when_short "${T_NEXT[$i]}"
				st=${WS:-$st}
			fi
			cn_count "$code"
			aux=${T_SCOPE[$i]}
			[[ $aux == system ]] && aux=sys
			add_row "$i" "${T_UNIT[$i]%.timer}" "$st" "$code" "$aux" \
				"${T_UNIT[$i]} ${T_ACT[$i]} ${T_CAL[$i]} ${T_SCOPE[$i]} ${T_ST[$i]}"
		done
		;;
	3)
		for ((i = 0; i < ${#W_NAME[@]}; i++)); do
			((SHOW_MS || ! W_SYS[i])) || continue
			code=g st=ready
			case ${W_STATUS[$i]} in Running) st=running ;; esac
			if [[ ${W_STATE[$i]} == Disabled ]]; then
				st=disabled code=d
			elif ! win_ok_res "${W_RES[$i]}"; then
				code=y st="last fail"
			fi
			cn_count "$code"
			win_short "${W_SCHED[$i]}"
			add_row "$i" "${W_NAME[$i]#\\}" "$st" "$code" "$WSH" \
				"${W_NAME[$i]} ${W_RUN[$i]} ${W_AUTHOR[$i]} ${W_SCHED[$i]} $st"
		done
		;;
	esac
	set +f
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

prim_label() { # -> PRIM, what Enter does for the selection
	PRIM=view
	if ! sel_gi; then
		PRIM=refresh
		case $SHEET in
		0) [[ $CT_STATE == ok ]] && PRIM="new job" ;;
		2) { [[ $TM_BE == systemd ]] || ((AT_OK)); } && PRIM="new timer" ;;
		3) ((WIN)) && PRIM="new task" ;;
		esac
		return
	fi
	case $SHEET in
	0) PRIM=edit ;;
	esac
}

# --- Details ----------------------------------------------------------------
det_runs() { # "a;b;c" : the next runs as a timeline, one bar per run
	# Each bar is the time from now to that run, on the scale of the last
	# one, so gaps in the cadence (weekends, month ends) show as jumps; the
	# soonest run is accented.
	local s=$1 r g d c=a
	local -a bars=()
	[[ -n $s ]] || {
		det_field next "-"
		return
	}
	det_sub "next runs"
	while [[ -n $s ]]; do
		r=${s%%;*}
		if [[ $r == "$s" ]]; then s=""; else s=${s#*;}; fi
		ce_rel "$r" "$NOW_MIN"
		g=$((CE_N - NOW_MIN))
		((g < 0)) && g=0
		d=$(((CE_N / 1440 + 4) % 7)) # 1970-01-01 was a Thursday
		bars+=("${CE_DNAME[d]} ${r:5:5}|$g|${r:11:5} · $CE_REL|$c")
		c=""
	done
	det_bars 0 "${bars[@]}"
}

det_cn_stack() { # title : the sheet's items by state (counted in build_list)
	local t=$((CN_G + CN_Y + CN_R + CN_D))
	((t > 1)) || return 0
	det_sub "$1"
	case $SHEET in
	0 | 1) det_stack jobs "active|$CN_G|g|$CN_G" "warning|$CN_Y|y|$CN_Y" "problem|$CN_R|r|$CN_R" "off|$CN_D|d|$CN_D" ;;
	2) det_stack timers "active|$CN_G|g|$CN_G" "failed|$CN_R|r|$CN_R" "inactive|$CN_D|d|$CN_D" ;;
	3) det_stack tasks "ready|$CN_G|g|$CN_G" "last fail|$CN_Y|y|$CN_Y" "disabled|$CN_D|d|$CN_D" ;;
	esac
}

det_warns() { # "a;b" : warnings, one wrapped paragraph each
	local s=$1 w c=$YE
	[[ $2 == r ]] && c=$RE
	while [[ -n $s ]]; do
		w=${s%%;*}
		if [[ $w == "$s" ]]; then s=""; else s=${s#*;}; fi
		[[ -n $w ]] && dl_wrap "$c" "▲ $w"
	done
}

det_days() { # the next 7 days by hour: how many cron jobs start (crontab and system)
	local i w=$((DET_W - 10)) c k j a b
	((${#CAL_L[@]} == 7 && w >= 12)) || return 0
	det_sub "busy hours"
	if ((w >= 24)); then det_field "" "0     6     12    18"; else det_field "" "0  6  12 18"; fi
	for ((i = 0; i < 7; i++)); do
		c=${CAL_C[$i]}
		if ((w < 24)); then # two hours a cell: the fuller one
			k=""
			for ((j = 0; j < 24; j += 2)); do
				a=${c:j:1} b=${c:j+1:1}
				case $a$b in *r*) k+=r ;; *y*) k+=y ;; *g*) k+=g ;; *) k+=d ;; esac
			done
			c=$k
		fi
		det_strip "${CAL_L[$i]}" "$c" "" nopad
	done
	DL+=("${GR}▌${R}${DI} 1  ${R}${YE}▌${R}${DI} 2-3  ${R}${RE}▌${R}${DI} 4+ jobs${R}")
}

det_env() { # index in CT_ENV
	local e=${CT_ENV[$1]} n k=0 i
	n=${e#*	}
	env_mask "$n"
	env_warn "${n%%=*}" "${n#*=}"
	for ((i = 0; i < ${#J_LN[@]}; i++)); do ((J_LN[i] > ${e%%	*})) && k=$((k + 1)); done
	det_head "${n%%=*}"
	if [[ -n $EW ]]; then det_state y "check"; else det_state g "set"; fi
	DL+=("${DI}value${R}")
	dl_wrap "$TX" "${EM:-(empty)}"
	det_field line "crontab line $((${e%%	*} + 1))"
	det_field jobs "$k below it"
	[[ -n $EW ]] && dl_wrap "$YE" "▲ $EW"
	case ${n%%=*} in
	MAILTO) dl_wrap "$DI" "What a job prints is mailed to this address; empty sends nothing. Without the line it goes to the crontab's owner. It needs a mail program on the machine." ;;
	CRON_TZ) dl_wrap "$DI" "The schedules below this line are read in that time zone. The next runs in the list are in your own time." ;;
	PATH) dl_wrap "$DI" "Where the jobs below look for programs. Without it cron uses /usr/bin:/bin." ;;
	SHELL) dl_wrap "$DI" "The shell that runs the command lines below." ;;
	esac
	cta_mark
	dl_cta g "${n%%=*}" "edit"
	dl_keys "e|edit" "V|new setting" "d|remove"
}

det_cmd() { # command : label + wrapped text
	DL+=("${DI}command${R}")
	dl_wrap "$TX" "$1"
}

det_wrap_job() { # job index : what its record holds
	local i=$1 dur=${J_DUR[$1]} n ok t m=0 o
	case ${J_RC[$i]} in failed | late) o=$RE ;; lost) o=$YE ;; *) o=$MU ;; esac
	dl_wrap "$o" "last run: ${J_RUN[$i]}"
	n=${#J_STRIP[i]}
	if ((n > 1)); then
		ok=${J_STRIP[$i]//[!g]/}
		det_strip runs "${J_STRIP[$i]}" "${#ok}/$n ok"
		for t in $dur; do [[ $t != - ]] && ((t > m)) && m=$t; done
		rec_ago "$m"
		det_spark_row took dur "max $RA" "$m"
	fi
	if ((J_MISS[i])); then
		dl_wrap "$YE" "▲ missed ${J_MISS[$i]} run(s), the last one due ${J_MAT[$i]}: cron or the machine was off"
	fi
	((J_OLDMISS[i])) && det_field gaps "${J_OLDMISS[$i]} missed before the last run"
	((J_SKIP[i])) && det_field "left out" "${J_SKIP[$i]} (the run before still worked)"
	wr_words "${J_OPT[$i]}"
	det_list wrapped "$WW" ", "
}

wr_words() { # options -> WW, in words
	local m
	WW=recorded
	wr_opt "$1" lock && [[ -n $WO ]] && WW+=", one at a time"
	wr_opt "$1" tmo && [[ -n $WO ]] && {
		secs_words "$WO"
		WW+=", ends after $SX"
	}
	wr_opt "$1" log && [[ -n $WO ]] && WW+=", output kept ($WO KB)"
	wr_opt "$1" ping && [[ -n $WO ]] && WW+=", pings after success"
	[[ $1 == old ]] && WW="last run only, H renews"
	return 0
}

secs_words() { # seconds -> SX ("90s", "10m", "2h")
	if (($1 % 3600 == 0)); then SX="$(($1 / 3600))h"; elif (($1 % 60 == 0)); then SX="$(($1 / 60))m"; else SX="$1s"; fi
}

det_job() {
	local i=$1 st code=${J_CODE[$1]} e n v k
	job_name "${J_TAG[$i]}" "${J_DESC[$i]}" "${J_CMD[$i]}"
	det_head "$JN"
	case ${J_ST[$i]} in
	off)
		if [[ ${J_KIND[$i]} == disabled ]]; then st="paused (#~ in crontab)"; else st="commented out"; fi
		;;
	bad) st="invalid line" ;;
	*) st=active ;;
	esac
	det_state "$code" "$st"
	det_field schedule "${J_SCHED[$i]:--}"
	det_field when "${J_WORDS[$i]}"
	det_cmd "${J_CMD[$i]}"
	[[ -n ${J_TAG[$i]} ]] && det_field tag "${J_TAG[$i]}"
	[[ -n ${J_DESC[$i]} ]] && det_field note "${J_DESC[$i]}"
	[[ -n ${J_LOG[$i]} ]] && det_field log "${J_LOG[$i]}"
	[[ -n ${J_TZ[$i]-} ]] && det_field zone "${J_TZ[$i]} (next runs: your time)"
	if [[ -n ${J_REC[$i]-} && -n $CT_USER ]]; then
		det_field "last run" "in the record of $CT_USER"
	elif [[ -n ${J_REC[$i]-} ]]; then
		det_wrap_job "$i"
	elif [[ ${J_ST[$i]} == on ]]; then
		det_field "last run" "not recorded (H records it)"
	fi
	# The environment lines above this job (cron applies them to later lines).
	n=0
	for e in ${CT_ENV[@]+"${CT_ENV[@]}"}; do
		k=${e%%	*}
		v=${e#*	}
		((k < J_LN[i])) || continue
		env_mask "$v"
		v="${v%%=*}=$EM"
		if ((n == 0)); then det_field env "$v"; else det_field "" "$v"; fi
		n=$((n + 1))
	done
	det_field line "crontab line $((J_LN[i] + 1))"
	[[ -n ${J_WARN[$i]} ]] && det_warns "${J_WARN[$i]}" "$code"
	[[ ${J_ST[$i]} == bad ]] || det_runs "${J_NEXT[$i]}"
	det_cn_stack crontab
	det_days
	cta_mark
	case ${J_ST[$i]} in
	off)
		dl_cta d paused "edit"
		dl_keys "t|resume" "R|run now" "d|remove" "v|view"
		;;
	bad)
		dl_cta r invalid "fix it"
		dl_keys "e|edit" "E|crontab" "d|remove"
		;;
	*)
		dl_cta "$code" active "edit"
		dl_keys "t|pause" "R|run now" "L|log" "H|record, lock, limit" "m|to a timer" "d|remove"
		;;
	esac
}

det_sys() {
	local i=$1 code=${S_CODE[$1]} st=active
	if [[ ${S_KIND[$i]} == script ]]; then det_head "${S_FILE[$i]#"$CRON_ETC"/}"; else
		job_name "" "" "${S_CMD[$i]}"
		det_head "$JN"
	fi
	case ${S_ST[$i]} in
	off) if [[ ${S_KIND[$i]} == script ]]; then st="not executable (run-parts skips it)"; else st=paused; fi ;;
	bad) st="invalid line" ;;
	noread) st="needs root to read" ;;
	warn) st="file problem" ;;
	esac
	det_state "$code" "$st"
	det_field file "${S_FILE[$i]}"
	[[ -n ${S_LN[$i]} && ${S_LN[$i]} != -1 ]] && det_field line "$((S_LN[i] + 1))"
	[[ -n ${S_USER[$i]} ]] && det_field user "${S_USER[$i]}"
	[[ -n ${S_SCHED[$i]} ]] && det_field schedule "${S_SCHED[$i]}"
	[[ -n ${S_WORDS[$i]} ]] && det_field when "${S_WORDS[$i]}"
	[[ ${S_KIND[$i]} == line ]] && det_cmd "${S_CMD[$i]}"
	[[ ${S_ST[$i]} == warn ]] && dl_wrap "$YE" "${S_CMD[$i]}"
	[[ -n ${S_WARN[$i]} ]] && det_warns "${S_WARN[$i]}" "$code"
	[[ -n ${S_NEXT[$i]} ]] && det_runs "${S_NEXT[$i]}"
	det_cn_stack "system cron"
	det_days
	cta_mark
	dl_cta "$code" "${S_ST[$i]:-active}" "view"
	if [[ ${S_KIND[$i]} == script ]]; then
		dl_keys "t|exec on/off" "R|run" "e|edit" "v|view"
	else
		dl_keys "e|edit file" "t|on/off" "R|run" "d|remove" "v|view"
	fi
}

det_timer() {
	local i=$1 code=d
	case ${T_ST[$i]} in active) code=g ;; failed) code=r ;; esac
	[[ ${T_RES[$i]} == failed ]] && code=r
	det_head "${T_UNIT[$i]}"
	det_state "$code" "${T_ST[$i]}"
	det_field scope "${T_SCOPE[$i]}"
	case ${T_SCOPE[$i]} in
	at) det_field user "${T_ACT[$i]}" ;;
	anacron) det_cmd "${T_ACT[$i]}" ;;
	*) [[ -n ${T_ACT[$i]} && ${T_ACT[$i]} != "${T_UNIT[$i]}" ]] && det_field runs "${T_ACT[$i]}" ;;
	esac
	[[ -n ${T_CAL[$i]} ]] && det_field schedule "${T_CAL[$i]}"
	if [[ -n ${T_NEXT[$i]} ]]; then
		det_field next "${T_NEXT[$i]}${T_LEFT[$i]:+ (${T_LEFT[$i]})}"
	else
		det_field next "-"
	fi
	[[ -n ${T_LAST[$i]} ]] && det_field last "${T_LAST[$i]}"
	[[ -n ${T_BOOT[$i]:-} ]] && det_field boot "${T_BOOT[$i]}"
	[[ -n ${T_RES[$i]} ]] && det_field result "${T_RES[$i]}"
	[[ -n ${T_FILE[$i]} ]] && det_field file "${T_FILE[$i]}"
	det_cn_stack "all timers"
	cta_mark
	dl_cta "$code" "${T_ST[$i]}" "view"
	if [[ ${T_SCOPE[$i]} == launchd ]]; then
		dl_keys "R|run now" "t|load/unload" "e|edit" "v|view"
	elif [[ ${T_SCOPE[$i]} == at ]]; then
		dl_keys "v|view" "d|remove" "i|new"
	elif [[ ${T_SCOPE[$i]} == anacron ]]; then
		dl_keys "R|run now" "e|edit file" "d|remove" "L|log" "v|view"
	else
		dl_keys "R|run now" "t|on/off" "L|logs" "d|remove" "v|view"
	fi
}

win_res_text() { # code -> WRT, the last result in words
	local c=$1 h
	case $c in
	"" | N/A) WRT="-" ;;
	0) WRT="0 · success" ;;
	1) WRT="1 · exit code 1 (incorrect function)" ;;
	2) WRT="2 · file not found" ;;
	267008) WRT="0x41300 · ready" ;;
	267009) WRT="0x41301 · running now" ;;
	267011) WRT="0x41303 · has not run yet" ;;
	267012) WRT="0x41304 · no more runs scheduled" ;;
	267014) WRT="0x41306 · stopped by a user" ;;
	*)
		if [[ $c =~ ^-?[0-9]+$ ]]; then
			printf -v h '0x%X' "$((c & 0xFFFFFFFF))"
			case $h in
			0x8004131F) WRT="$h · already running" ;;
			0x800710E0) WRT="$h · refused (account / policy)" ;;
			0x80070002) WRT="$h · file not found" ;;
			0x80070005) WRT="$h · access denied" ;;
			0x8007010B) WRT="$h · start-in folder not found" ;;
			0xC000013A) WRT="$h · stopped (Ctrl-C)" ;;
			*) WRT="$c ($h) · exit code" ;;
			esac
		else
			WRT=$c
		fi
		;;
	esac
}

det_win() {
	local i=$1 code=g st=${W_STATUS[$1]}
	[[ ${W_STATE[$i]} == Disabled ]] && code=d st=disabled
	win_ok_res "${W_RES[$i]}" || { [[ $code == g ]] && code=y; }
	det_head "${W_NAME[$i]##*\\}"
	det_state "$code" "$st"
	det_field folder "${W_NAME[$i]%\\*}\\"
	det_field trigger "${W_SCHED[$i]:--}"
	[[ -n ${W_START[$i]} && ${W_START[$i]} != N/A ]] && det_field start "${W_START[$i]}"
	[[ -n ${W_DAYS[$i]} && ${W_DAYS[$i]} != N/A ]] && det_field days "${W_DAYS[$i]}"
	[[ -n ${W_REPEAT[$i]} && ${W_REPEAT[$i]} != N/A && ${W_REPEAT[$i]} != Disabled ]] && det_field repeat "${W_REPEAT[$i]}"
	det_field next "${W_NEXT[$i]:--}"
	det_field last "${W_LAST[$i]:--}"
	win_res_text "${W_RES[$i]}"
	det_field result "$WRT"
	det_cmd "${W_RUN[$i]}"
	[[ -n ${W_DIR[$i]} && ${W_DIR[$i]} != N/A ]] && det_field "start in" "${W_DIR[$i]}"
	[[ -n ${W_USER[$i]} ]] && det_field "run as" "${W_USER[$i]}"
	[[ -n ${W_LOGON[$i]:-} ]] && det_field logon "${W_LOGON[$i]}"
	[[ -n ${W_AUTHOR[$i]} && ${W_AUTHOR[$i]} != N/A ]] && det_field author "${W_AUTHOR[$i]}"
	[[ -n ${W_CMT[$i]} && ${W_CMT[$i]} != N/A ]] && dl_wrap "$MU" "${W_CMT[$i]}"
	((W_SYS[i])) && dl_wrap "$YE" "▲ a Windows system task — changes usually need an elevated shell"
	det_cn_stack "all tasks"
	cta_mark
	dl_cta "$code" "$st" "view"
	if [[ ${W_STATE[$i]} == Disabled ]]; then
		dl_keys "t|enable" "R|run now" "e|change" "d|delete" "v|view"
	else
		dl_keys "R|run now" "t|disable" "e|change" "d|delete" "v|view"
	fi
}

det_empty() {
	if [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		DL+=("${TX}to clear the search.${R}")
		return
	fi
	if ((! LOADED)); then
		DL+=("${DI}reading schedules…${R}")
		return
	fi
	case $SHEET in
	0)
		case $CT_STATE in
		ok)
			DL+=("${DI}your crontab is empty${R}")
			DL+=("")
			dl_wrap "$TX" "Press i to add a job: a preset (every N minutes, daily, weekdays, …) or any cron expression, with the next runs shown before it is saved."
			DL+=("")
			dl_keys "i|new job" "N|next runs" "U|restore"
			;;
		win)
			DL+=("${DI}no crontab on Windows${R}")
			DL+=("")
			dl_wrap "$TX" "Windows schedules jobs with Task Scheduler — see sheet 04. N still works as a cron expression calculator."
			;;
		denied)
			DL+=("${RE}crontab refused${R}")
			DL+=("")
			dl_wrap "$TX" "${CT_MSG:-crontab -l failed}"
			dl_wrap "$DI" "Check /etc/cron.allow and /etc/cron.deny. On macOS give your terminal Full Disk Access."
			;;
		*)
			DL+=("${DI}crontab is not installed${R}")
			DL+=("")
			dl_wrap "$TX" "Install cron (cronie, cron or busybox crond) to use your crontab, or use systemd timers on sheet 03."
			;;
		esac
		;;
	1)
		DL+=("${DI}no system cron jobs${R}")
		DL+=("")
		dl_wrap "$TX" "Jobs in ${CRON_ETC}/crontab, ${CRON_ETC}/cron.d and the cron.hourly/daily/weekly/monthly folders appear here."
		;;
	2)
		if [[ -n $TM_BE ]]; then
			DL+=("${DI}no timers${R}")
			[[ $TM_BE == systemd ]] && {
				DL+=("")
				dl_keys "i|new timer"
			}
		else
			DL+=("${DI}no timer system${R}")
			DL+=("")
			dl_wrap "$TX" "systemd timers (Linux), launchd agents (macOS), at jobs and anacron jobs appear here."
			((AT_OK)) && {
				DL+=("")
				dl_keys "i|new at job"
			}
		fi
		;;
	3)
		if ((WIN)); then
			DL+=("${DI}no tasks of your own${R}")
			DL+=("")
			dl_wrap "$TX" "p shows the Windows system tasks (\\Microsoft\\…). i creates a task."
			DL+=("")
			dl_keys "i|new task" "p|show system"
		else
			DL+=("${DI}Windows only${R}")
			DL+=("")
			dl_wrap "$TX" "Task Scheduler tasks appear here on Windows."
		fi
		;;
	esac
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	set -f # commands carry * and ?: dl_wrap splits words unquoted
	if ! sel_gi; then
		det_empty
	else
		case $SHEET in
		0) if env_sel; then det_env $((GI - ENV0)); else det_job "$GI"; fi ;;
		1) det_sys "$GI" ;;
		2) det_timer "$GI" ;;
		3) det_win "$GI" ;;
		esac
	fi
	set +f
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("i|new" "t|pause" "R|run" "H|record" "d|remove" "L|log" "E|crontab" "V|setting" "C|copy" "N|next" "W|busy hours" "m|timer" "S|user" "U|restore" "v|view") ;;
	1) KK=("e|edit" "t|on/off" "R|run" "d|remove" "v|view" "N|next" "W|busy hours") ;;
	2) KK=("R|run" "t|on/off" "L|logs" "i|new" "d|remove" "v|view") ;;
	3) KK=("R|run" "t|on/off" "i|new" "e|change" "d|delete" "p|system" "v|view") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0 | 1)
		ST_C="  ${GR}●${R}${DI} active  ${R}${YE}●${R}${DI} check  ${R}${DI}○ paused  ${R}${RE}●${R}${DI} broken${R}"
		ST_P="  ● active  ● check  ○ paused  ● broken"
		;;
	2)
		ST_C="  ${GR}●${R}${DI} active  ${R}${DI}○ inactive  ${R}${RE}●${R}${DI} failed${R}"
		ST_P="  ● active  ○ inactive  ● failed"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} ready  ${R}${YE}●${R}${DI} last run failed  ${R}${DI}○ disabled${R}"
		ST_P="  ● ready  ● last run failed  ○ disabled"
		;;
	esac
}

sheet_counts() {
	local n=0 i
	case $SHEET in
	0)
		for ((i = 0; i < ${#J_ST[@]}; i++)); do [[ ${J_ST[$i]} == on ]] && n=$((n + 1)); done
		CNP=$COUNT
		((${#CT_ENV[@]})) && [[ -z $QUERY ]] && CNP=$((COUNT - ${#CT_ENV[@]} - 1))
		CNP+=" shown  ·  ${n} active"
		;;
	1) CNP="${COUNT} shown" ;;
	2) for ((i = 0; i < ${#T_ST[@]}; i++)); do [[ ${T_ST[$i]} == active ]] && n=$((n + 1)); done && CNP="${COUNT} shown  ·  ${n} active" ;;
	3) if ((SHOW_MS)); then CNP="${COUNT} shown  ·  with system"; else CNP="${COUNT} shown"; fi ;;
	esac
}

header_right2() { # cols -> H2 / H2P
	if ((! LOADED)); then
		H2P="reading…"
		H2="${DI}${H2P}${R}"
		return
	fi
	case $CT_STATE in
	ok)
		local who="crontab"
		[[ -n $CT_USER ]] && who="crontab of ${CT_USER:0:16}"
		case $CROND in
		running)
			H2P="$who  ·  cron running"
			H2="${DI}$who  ·  ${R}${GR}cron running${R}"
			;;
		stopped)
			H2P="$who  ·  cron not running"
			H2="${DI}$who  ·  ${R}${YE}cron not running${R}"
			;;
		*)
			H2P=$who
			H2="${DI}${H2P}${R}"
			;;
		esac
		;;
	win)
		H2P="Task Scheduler"
		H2="${DI}${H2P}${R}"
		;;
	denied)
		H2P="crontab refused"
		H2="${RE}${H2P}${R}"
		;;
	*)
		H2P="no crontab${TM_BE:+  ·  $TM_BE}"
		H2="${YE}${H2P}${R}"
		;;
	esac
}

empty_msg() {
	if [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	elif ((! LOADED)); then
		EMSG="reading schedules…"
	else
		case $SHEET in
		0) case $CT_STATE in ok) EMSG="crontab empty — i adds a job" ;; win) EMSG="no crontab on Windows — sheet 04" ;; *) EMSG="crontab not available" ;; esac ;;
		1) EMSG="no system cron jobs" ;;
		2) EMSG="no timers" ;;
		3) if ((WIN)); then EMSG="no tasks of your own — p shows system ones"; else EMSG="Windows only"; fi ;;
		esac
	fi
}

on_return() { start_scan; }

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
	ct_install)
		SHOWN="crontab $2"
		[[ -n $CT_USER ]] && SHOWN="${SUDO:+sudo }crontab -u $CT_USER $2"
		return
		;;
	tm_ctl)
		if [[ $2 == user ]]; then pre="systemctl --user "; else pre="${SUDO:+sudo }systemctl "; fi
		shift 2
		set -- "$@"
		;;
	wt)
		shift
		pre=""
		set -- schtasks "$@"
		;;
	esac
	SHOWN=$pre
	for w in "$@"; do
		case $w in
		*[[:space:]\"\'\$\>\<\|\;\&\*]* | "") SHOWN+=\'${w//\'/\'\\\'\'}"' " ;;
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
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet ${DI}·${R} ${B}r${R} refresh"
		""
		"${A}crontab${R}        ${B}i${R} new ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}E${R} edit the whole crontab"
		"               ${B}t${R} pause/resume ${DI}·${R} ${B}d${R} remove ${DI}·${R} ${B}C${R} duplicate"
		"               ${B}R${R} run now ${DI}·${R} ${B}L${R} log ${DI}·${R} ${B}U${R} restore a backup"
		"               ${B}H${R} record, lock, time limit, output, ping"
		"               ${B}V${R} new setting ${DI}·${R} ${B}m${R} job to timer ${DI}·${R} ${B}S${R} other user"
		"${A}system${R}         ${B}e${R} edit the file ${DI}·${R} ${B}t${R} on/off ${DI}·${R} ${B}R${R} run"
		"${A}timers${R}         ${B}R${R} run now ${DI}·${R} ${B}t${R} on/off ${DI}·${R} ${B}L${R} logs ${DI}·${R} ${B}i${R} new"
		"${A}windows${R}        ${B}R${R} run ${DI}·${R} ${B}t${R} on/off ${DI}·${R} ${B}e${R} change ${DI}·${R} ${B}p${R} system tasks"
		"${A}any sheet${R}      ${B}v${R} view ${DI}·${R} ${B}N${R} next-run calculator ${DI}·${R} ${B}W${R} busy hours"
		"${A}writes${R}         are previewed and backed up (newest ${BACKUP_KEEP} kept)"
		""
		"${B}s${R}              settings (accent, colors, layout)"
		"${B}?${R}              toggle this help"
		"${leave[@]}"
		""
		"${DI}mouse${R}          click to select · click again for Enter"
		"${DI}               wheel to scroll · click a tab to switch"
		""
	)
	help_box
}

# --- Actions: shared pieces -----------------------------------------------------
wt() { MSYS_NO_PATHCONV=1 schtasks.exe "$@"; } # Task Scheduler (no path mangling)

ct_install() { # file : install it as the user's crontab
	local out rc
	if [[ -z $CT_USER ]]; then out=$(crontab "$1" 2>&1); else out=$(as_root crontab -u "$CT_USER" "$1" 2>&1); fi
	rc=$?
	[[ -n $out ]] && printf '%s\n' "$out"
	if ((rc != 0)) && on_mac && [[ $out == *"not permitted"* ]]; then
		printf '  %smacOS blocked crontab: give your terminal Full Disk Access (System Settings › Privacy & Security), then retry.%s\n' "$YE" "$R"
	fi
	return "$rc"
}

need_ct() { # 0 when the user crontab can be read and written
	case $CT_STATE in
	ok) return 0 ;;
	win) toast "no crontab on Windows — sheet 04 has Task Scheduler" "$YE" ;;
	denied) toast "crontab refused: ${CT_MSG:-not allowed}" "$RE" ;;
	pending) toast "still reading — try again in a moment" "$YE" ;;
	*) toast "crontab is not installed" "$YE" ;;
	esac
	return 1
}

ct_tmp() { # -> TMPF, a new private temp file
	TMPF="${TMPDIR:-/tmp}/cron-tool.$$.$RANDOM"
	(umask 077 && : >"$TMPF")
}

ct_backup() { # lines... : save the current crontab text (newest BACKUP_KEEP kept)
	local ts f n=0 pre="$STATE_DIR/crontab-${CT_USER:+u-$CT_USER@}" # no user name holds an @
	mkdir -p "$STATE_DIR" 2>/dev/null || return 0
	ts=$(date '+%Y%m%d-%H%M%S')
	# A crontab may hold secrets in its lines: nobody else reads the copies.
	(
		umask 077
		if (($#)); then printf '%s\n' "$@" >"$pre$ts.new"; else : >"$pre$ts.new"; fi
	)
	local -a all=()
	for f in "$pre"[0-9]*.bak; do [[ -f $f ]] && all+=("$f"); done
	# The same text as the newest backup (a write that failed): keep just one.
	if ((${#all[@]})) && [[ $(<"${all[${#all[@]} - 1]}") == "$(<"$pre$ts.new")" ]]; then
		rm -f -- "$pre$ts.new"
		return 0
	fi
	mv -f -- "$pre$ts.new" "$pre$ts.bak"
	all=()
	for f in "$pre"[0-9]*.bak; do [[ -f $f ]] && all+=("$f"); done
	n=${#all[@]}
	for f in ${all[@]+"${all[@]}"}; do
		((n > BACKUP_KEEP)) || break
		rm -f -- "$f"
		n=$((n - 1))
	done
}

ct_same() { # 0 when the crontab still is what the scan read
	local cur joined
	[[ -z $CT_USER || -z $SUDO ]] || sudo -v || return 1
	cur=$(scan_tab 2>/dev/null)
	local IFS=$'\n'
	joined="${CT_RAW[*]}"
	[[ ${cur//$'\r'/} == "${joined//$'\r'/}" ]]
}

ct_commit() { # summary : install CT_NEW (after a freshness check and a backup)
	if ! ct_same; then
		printf '  %sThe crontab changed since it was read — nothing written. Press r and try again.%s\n' "$YE" "$R"
		term_close "crontab changed meanwhile — not written" "$YE"
		return 1
	fi
	ct_tmp
	if ((${#CT_NEW[@]})); then printf '%s\n' "${CT_NEW[@]}" >"$TMPF"; fi
	[[ -n $GATE ]] || ct_backup ${CT_RAW[@]+"${CT_RAW[@]}"}
	printf '\n'
	if run_shown ct_install "$TMPF"; then
		rm -f -- "$TMPF"
		term_close "$1" "$GR"
		[[ -z $GATE ]] # a dry run is no success: nothing may follow from it
		return
	fi
	rm -f -- "$TMPF"
	term_close "crontab not written" "$RE"
	return 1
}

ct_new_from() { # op line [text] : CT_NEW = CT_RAW with one change (set | del | after | top | end)
	local op=$1 ln=$2 k
	CT_NEW=()
	[[ $op == top ]] && CT_NEW+=("$3")
	for ((k = 0; k < ${#CT_RAW[@]}; k++)); do
		if ((k == ln)); then
			case $op in
			set) CT_NEW+=("$3") ;;
			del) ;;
			after) CT_NEW+=("${CT_RAW[$k]}" "$3") ;;
			*) CT_NEW+=("${CT_RAW[$k]}") ;;
			esac
		else
			CT_NEW+=("${CT_RAW[$k]}")
		fi
	done
	[[ $op == end ]] && CT_NEW+=("$3")
	return 0
}

show_change() { # old new : the line before and after
	[[ -n $1 ]] && printf '  %s- %s%s\n' "$RE" "$1" "$R"
	[[ -n $2 ]] && printf '  %s+ %s%s\n' "$GR" "$2" "$R"
	printf '\n'
}

now_refresh() { # [zone] : NOW_YMDHM / NOW_MIN from the clock (builtin on bash 4.2+, else one fork)
	local y mo d h mi
	CZ="" CZ_NOW="" CZ_OFF=0 JF_TZ=${1:-}
	if [[ -n ${1:-} ]]; then # a job below a CRON_TZ line: the whole form is in that zone
		NOW_YMDHM=$(TZ=$1 date '+%Y %m %d %H %M')
	elif ((BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 2))); then
		printf -v NOW_YMDHM '%(%Y %m %d %H %M)T' -1
	else
		NOW_YMDHM=$(date '+%Y %m %d %H %M')
	fi
	read -r y mo d h mi <<<"$NOW_YMDHM"
	ce_days "$y" "$mo" "$d"
	NOW_MIN=$((CE_DAYS * 1440 + 10#$h * 60 + 10#$mi))
}

line_tz() { # crontab line number -> LTZ, the CRON_TZ that applies there ("" = none, or this cron ignores it)
	local e k v
	LTZ=""
	((CZ_KNOWN)) || return 0
	for e in ${CT_ENV[@]+"${CT_ENV[@]}"}; do
		k=${e%%	*} v=${e#*	}
		[[ $v == CRON_TZ=* ]] && ((k < $1)) && zone_ok "${v#CRON_TZ=}" && LTZ=${v#CRON_TZ=}
	done
	return 0
}

has_path_env() { # 0 when the crontab sets PATH
	local e
	for e in ${CT_ENV[@]+"${CT_ENV[@]}"}; do [[ ${e#*	} == PATH=* ]] && return 0; done
	return 1
}

preview_sched() { # expr [count] : words + next runs, printed
	local n=${2:-5} r
	ce_words "$1"
	printf '  %s%s%s\n' "$TX" "$CE_WORDS" "$R"
	if [[ $1 == @reboot ]]; then
		printf '  %sruns once each time the cron daemon starts%s\n' "$DI" "$R"
		return 0
	fi
	ce_runs "$1" "$n" "$NOW_YMDHM" || {
		printf '  %s%s%s\n' "$RE" "$CE_ERR" "$R"
		return 1
	}
	for r in "${CE_RUNS[@]}"; do
		ce_rel "$r" "$NOW_MIN"
		printf '  %s→ %s  (%s)%s\n' "$DI" "$r" "$CE_REL" "$R"
	done
}

esc_pct() { # text -> EP, every unescaped % written as \%
	local s=$1 out="" ch prev=""
	while [[ -n $s ]]; do
		ch=${s:0:1}
		s=${s:1}
		if [[ $ch == % && $prev != "\\" ]]; then out+='\%'; else out+=$ch; fi
		prev=$ch
	done
	EP=$out
}

ok_tag() { [[ $1 =~ ^[A-Za-z0-9._-]+$ ]]; }

sq() { # text -> SQV, single-quoted for sh
	SQV=\'${1//\'/\'\\\'\'}\'
}

# --- Crontab: new / edit / duplicate ---------------------------------------------
build_cmd() { # -> CMDL from the wizard answers (prog, dir, log)
	CMDL=$1
	if [[ -n $2 ]]; then
		sq "$2"
		CMDL="cd $SQV && $CMDL"
	fi
	if [[ -n $3 ]]; then
		sq "$3"
		CMDL+=" >> $SQV 2>&1"
	fi
}

job_live() { # form hook: only the fields the chosen schedule uses, and its next runs
	local f r
	for f in jn jm jt jw jd jx; do form_off "$f" 1; done
	case $jk in
	"every N minutes") form_off jn 0 ;;
	hourly) form_off jm 0 ;;
	daily | weekdays) form_off jt 0 ;;
	weekly) form_off jt 0 && form_off jw 0 ;;
	monthly) form_off jt 0 && form_off jd 0 ;;
	"cron expression") form_off jx 0 ;;
	esac
	job_sched
	[[ $SCHED == "$JF_LAST" ]] && return 0
	JF_LAST=$SCHED
	FORM_NOTES=()
	[[ -n $JF_TZ ]] && FORM_NOTES=("times are in $JF_TZ (CRON_TZ)")
	[[ -n $SCHED ]] && ce_parse "$SCHED" || return 0
	ce_words "$SCHED"
	FORM_NOTES+=("$SCHED   $CE_WORDS")
	[[ $SCHED == @reboot ]] && return 0
	if ce_runs "$SCHED" 3 "$NOW_YMDHM"; then
		for r in "${CE_RUNS[@]}"; do
			ce_rel "$r" "$NOW_MIN"
			FORM_NOTES+=("next: $r  ($CE_REL)")
		done
	else
		FORM_NOTES+=("$CE_ERR")
	fi
}

job_sched() { # the schedule fields -> SCHED ("" = not valid yet), JF_BAD / JF_WHY the field to blame
	local mh=""
	SCHED="" JF_BAD="" JF_WHY=""
	case $jk in daily | weekdays | weekly | monthly)
		if [[ $jt =~ ^([01]?[0-9]|2[0-3]):([0-5][0-9])$ ]]; then
			mh="$((10#${BASH_REMATCH[2]})) $((10#${BASH_REMATCH[1]}))"
		else
			JF_BAD=jt JF_WHY="\"$jt\" is not a time (HH:MM)"
			return 0
		fi
		;;
	esac
	case $jk in
	"every N minutes")
		if [[ $jn =~ ^[0-9]{1,2}$ ]] && ((10#$jn >= 1 && 10#$jn <= 59)); then
			SCHED="*/$((10#$jn)) * * * *"
			((10#$jn == 1)) && SCHED="* * * * *"
		else JF_BAD=jn JF_WHY="a number of minutes from 1 to 59"; fi
		;;
	hourly)
		if [[ $jm =~ ^[0-9]{1,2}$ ]] && ((10#$jm <= 59)); then
			SCHED="$((10#$jm)) * * * *"
		else JF_BAD=jm JF_WHY="a minute from 0 to 59"; fi
		;;
	daily) SCHED="$mh * * *" ;;
	weekdays) SCHED="$mh * * 1-5" ;;
	weekly) ce_num "$jw" dow && SCHED="$mh * * $CE_N" ;;
	monthly)
		if [[ $jd =~ ^[0-9]{1,2}$ ]] && ((10#$jd >= 1 && 10#$jd <= 31)); then
			SCHED="$mh $((10#$jd)) * *"
		else JF_BAD=jd JF_WHY="a day from 1 to 31"; fi
		;;
	"at every boot") SCHED=@reboot ;;
	*) SCHED=$jx ;;
	esac
	return 0
}

sched_fields() { # [current expression] : the schedule part of a form; the caller owns jk jn jm jt jw jd jx
	local a="every N minutes|hourly|daily|weekdays|weekly|monthly|at every boot|cron expression"
	form_add jk schedule pick "${1:+cron expression}" "" "$a"
	form_add jn minutes text 15 "every how many minutes (1-59)"
	form_add jm "at minute" text 0 "0-59"
	form_add jw day pick mon "" "mon|tue|wed|thu|fri|sat|sun"
	form_add jd "day of month" text 1 "1-31; months without that day are skipped"
	form_add jt time text 03:00 "HH:MM"
	form_add jx expression text "${1:-*/15 * * * *}" "minute hour day-of-month month day-of-week, or @keyword"
}

sched_ok() { # the schedule fields are usable -> SCHED ; 1 after form_bad
	job_sched
	[[ -z $JF_BAD ]] || {
		form_bad "$JF_BAD" "$JF_WHY"
		return 1
	}
	ce_parse "$SCHED" || {
		form_bad jx "$CE_ERR"
		return 1
	}
	[[ $SCHED == @reboot ]] || ce_runs "$SCHED" 1 "$NOW_YMDHM" || {
		form_bad jx "$CE_ERR"
		return 1
	}
}

job_check() { # form check of job_wizard
	sched_ok || return 1
	[[ -n $cmd ]] || {
		form_bad cmd "a command is needed"
		return 1
	}
	[[ -z $tag || $tag == - ]] || ok_tag "$tag" || {
		form_bad tag "letters, digits, . _ - only"
		return 1
	}
}

JF_LAST=""
JF_TZ=""
JF_BAD=""
JF_WHY=""
job_wizard() { # title [sched cmd tag] -> JW_LINE (the crontab line), JW_PATH (1 = add PATH); 1 = cancelled
	local cmd tag dir="" a lg="" def jk jn jm jt jw jd jx log=n
	JW_PATH=0 JF_LAST="-"
	form_new
	sched_fields "${2:-}"
	form_add cmd command text "${3:-}"
	[[ -z ${3:-} ]] && form_add dir folder text "" "run in this folder; empty = your home"
	def=${4:-}
	[[ -n ${3:-} && -z $def ]] && def=-
	form_add tag name text "$def" "a tag for this list; empty = from the command, - = none"
	[[ -z ${3:-} ]] && form_add log "keep output" yn y "append it to $LOG_DIR/<name>.log"
	form_run Continue job_check job_live || return 1
	job_sched
	[[ $dir == "~/"* ]] && dir="$HOME/${dir#\~/}"
	[[ -z $dir || -d $dir ]] || printf '  %s%s does not exist (yet)%s\n' "$YE" "$dir" "$R"
	if [[ -z $tag ]]; then
		cl_word "$cmd"
		tag=${CW##*/}
		tag=${tag//[^A-Za-z0-9._-]/}
		tag=${tag:-job}
	fi
	[[ $tag == - ]] && tag=""
	[[ $log == y && -n $tag ]] && lg="$LOG_DIR/$tag.log"
	esc_pct "$cmd"
	if [[ $EP != "$cmd" ]]; then
		printf '  %s%% ends a crontab command (cron turns it into a newline).%s\n' "$YE" "$R"
		confirm_yes "  Leave it as it is (No writes \\%)? [y/N] " || cmd=$EP
	fi
	build_cmd "$cmd" "$dir" "$lg"
	JW_LINE="$SCHED $CMDL${tag:+ # $tag}"
	if ! has_path_env; then
		cl_warn "$SCHED" "$cmd" 0
		if [[ $CL_WARN == *"default PATH"* ]]; then
			printf '  %s%s%s\n' "$YE" "${CL_WARN%%;*}" "$R"
			ask a "  add PATH=<your current PATH> at the top of the crontab? [y/N] "
			[[ $a == [yY]* ]] && JW_PATH=1
		fi
	fi
	[[ -n $lg && -z $GATE ]] && mkdir -p "$LOG_DIR" 2>/dev/null
	return 0
}

do_new() { # i
	action_busy && return
	case $SHEET in
	0) ct_new_job ;;
	1) sys_new_job ;;
	2) tm_new ;;
	3) win_new ;;
	esac
}

ct_new_job() {
	need_ct || return
	line_tz ${#CT_RAW[@]}
	now_refresh "$LTZ"
	term_open "New cron job"
	printf '  %sAdded to the crontab of %s. Every write is backed up first.%s\n' "$DI" "${CT_USER:-${USER:-you}}" "$R"
	if ! job_wizard "New cron job"; then
		printf '\n  cancelled.\n'
		term_close "new job cancelled"
		return
	fi
	printf '\n'
	show_change "" "$JW_LINE"
	((JW_PATH)) && show_change "" "PATH=$PATH"
	if ! confirm_yes "  Add it? [y/N] "; then
		term_close "new job cancelled"
		return
	fi
	ct_new_from end -1 "$JW_LINE"
	if ((JW_PATH)); then
		local -a keep=("${CT_NEW[@]}")
		CT_NEW=("PATH=$PATH" "${keep[@]}")
	fi
	ct_commit "job added"
}

job_raw_line() { # job index -> JRL, its crontab line
	JRL=${CT_RAW[${J_LN[$1]}]}
}

do_edit() { # e / Enter on sheet 0
	action_busy && return
	case $SHEET in
	0) ct_edit_job ;;
	1) sys_edit ;;
	2) tm_edit ;;
	3) win_change ;;
	esac
}

ct_edit_job() {
	need_ct || return
	sel_gi || {
		ct_new_job
		return
	}
	env_sel && {
		ct_edit_env "$((GI - ENV0))"
		return
	}
	local i=$GI old new pre="" a
	line_tz "${J_LN[$i]}"
	now_refresh "$LTZ"
	job_raw_line "$i"
	old=$JRL
	term_open "Edit cron job"
	show_change "$old" ""
	if [[ ${J_ST[$i]} == bad ]]; then
		printf '  %sThis line is not valid: %s%s\n' "$YE" "${J_WARN[$i]}" "$R"
		ask new "  line " "$old"
		cl_parse "$new" 0
		if [[ $PL_KIND == bad ]]; then
			printf '  %sstill invalid: %s%s\n' "$YE" "$PL_ERR" "$R"
			confirm_yes "  Save it anyway? [y/N] " || {
				term_close "edit cancelled"
				return
			}
		fi
	else
		[[ ${J_KIND[$i]} == disabled ]] && pre="#~ "
		[[ ${J_KIND[$i]} == commented ]] && pre="# "
		if ! job_wizard "Edit" "${J_SCHED[$i]}" "${J_CMD[$i]}" "${J_TAG[$i]}"; then
			term_close "edit cancelled"
			return
		fi
		new=$JW_LINE
		if [[ -n ${J_REC[$i]} ]]; then # the edited line keeps its record
			rec_insert "$new" "${J_PRE[$i]}"
			new=$RL
		fi
		new="$pre$new"
	fi
	if [[ $new == "$old" ]]; then
		printf '\n  unchanged.\n'
		term_close "job unchanged"
		return
	fi
	printf '\n'
	show_change "$old" "$new"
	confirm_yes "  Save? [y/N] " || {
		term_close "edit cancelled"
		return
	}
	ct_new_from set "${J_LN[$i]}" "$new"
	ct_commit "job saved"
}

do_dup() { # C : a copy of the job right below it, paused unless asked
	action_busy && return
	((SHEET == 0)) || {
		not_here C "duplicate works on your crontab jobs"
		return
	}
	need_ct || return
	sel_gi || return
	env_sel && {
		not_here C "a setting line stands once (V adds another name)"
		return
	}
	local i=$GI a line tag=${J_TAG[$GI]}
	[[ ${J_ST[$i]} == bad ]] && {
		toast "fix the line first (e)" "$YE"
		return
	}
	line_tz "${J_LN[$i]}"
	now_refresh "$LTZ"
	term_open "Duplicate cron job"
	if ! job_wizard "Duplicate" "${J_SCHED[$i]}" "${J_CMD[$i]}" "${tag:+$tag-copy}"; then
		term_close "duplicate cancelled"
		return
	fi
	line=$JW_LINE
	confirm_yes "  Start it active (No adds it paused, #~)? [y/N] " || line="#~ $line"
	printf '\n'
	show_change "" "$line"
	confirm_yes "  Add it below the original? [y/N] " || {
		term_close "duplicate cancelled"
		return
	}
	ct_new_from after "${J_LN[$i]}" "$line"
	ct_commit "job duplicated"
}

do_raw() { # E : the whole crontab in the editor, validated before it is installed
	action_busy && return
	((SHEET == 0)) || {
		not_here E "E edits your whole crontab (sheet 01)"
		return
	}
	need_ct || return
	local a k bad n
	term_open "Edit the whole crontab"
	ct_tmp
	if ((${#CT_RAW[@]})); then printf '%s\n' "${CT_RAW[@]}" >"$TMPF"; fi
	while :; do
		edit_file "$TMPF"
		case $? in
		1)
			printf '\n  unchanged.\n'
			rm -f -- "$TMPF"
			term_close "crontab unchanged"
			return
			;;
		2)
			rm -f -- "$TMPF"
			term_close "no editor" "$RE"
			return
			;;
		esac
		bad=0 n=0
		while IFS= read -r a || [[ -n $a ]]; do
			n=$((n + 1))
			cl_parse "$a" 0
			if [[ $PL_KIND == bad ]]; then
				bad=$((bad + 1))
				printf '  %sline %s: %s%s\n     %s\n' "$YE" "$n" "${PL_ERR:-invalid}" "$R" "$a"
			fi
		done <"$TMPF"
		((bad == 0)) && break
		ask a "  (e)dit again, (s)ave anyway, (d)iscard? " e
		case $a in
		[sS]*) break ;;
		[dD]*)
			rm -f -- "$TMPF"
			term_close "changes discarded"
			return
			;;
		esac
	done
	CT_NEW=()
	while IFS= read -r a || [[ -n $a ]]; do CT_NEW+=("$a"); done <"$TMPF"
	rm -f -- "$TMPF"
	ct_commit "crontab saved"
}

wr_shell() { # job index -> WSH_BAD: why this job cannot be wrapped ("" = it can), WSH its shell
	local i=$1 e k v
	WSH=/bin/sh WSH_BAD=""
	for e in ${CT_ENV[@]+"${CT_ENV[@]}"}; do
		k=${e%%	*} v=${e#*	}
		((k < J_LN[i])) && [[ $v == SHELL=* ]] && WSH=${v#SHELL=}
	done
	case ${WSH##*/} in sh | bash | dash | ash | ksh | mksh | zsh) ;; *) WSH_BAD="its shell is $WSH; this needs an sh-like one" ;; esac
	case " ${J_CMD[$i]}" in *[\ \;\&\(]exec\ * | *[\ \;\&\(]trap\ *) WSH_BAD="the command uses exec or trap itself" ;; esac
	[[ $JOBS_DIR =~ ^/[A-Za-z0-9_./\ -]+$ ]] || WSH_BAD="the state folder's name has characters cron may not take"
}

wr_secs() { # "90", "90s", "10m", "2h" (a bare number: minutes) -> WS_N seconds ; 1 when it is none
	local t=${1//[[:space:]]/} n
	[[ $t =~ ^([0-9]{1,5})([smh]?)$ ]] || return 1
	n=$((10#${BASH_REMATCH[1]}))
	case ${BASH_REMATCH[2]} in s) WS_N=$n ;; h) WS_N=$((n * 3600)) ;; *) WS_N=$((n * 60)) ;; esac
	((WS_N > 0 && WS_N <= 2592000))
}

wr_url_ok() { # an address curl takes as it is, and nothing that could end its quotes
	[[ $1 =~ ^https?://[A-Za-z0-9._~:/?\#@!\$\&\(\)*+,\;=%-]+$ ]]
}

wr_live() {
	local f
	for f in lk tm cp png; do form_off "$f" "$([[ $rc == y ]] && printf 0 || printf 1)"; done
	form_off kb 1
	[[ $rc == y && $cp == y ]] && form_off kb 0
	return 0
}

wr_check() {
	[[ $rc == y ]] || return 0
	[[ -z $tm ]] || wr_secs "$tm" || {
		form_bad tm "like 90s, 10m or 2h; empty = no limit"
		return 1
	}
	[[ $cp == n || ($kb =~ ^[0-9]{1,6}$ && 10#$kb -ge 1) ]] || {
		form_bad kb "a number of kilobytes, 1 or more"
		return 1
	}
	[[ -z $png || $png == - ]] || wr_url_ok "$png" || {
		form_bad png "an http:// or https:// address without spaces or quotes"
		return 1
	}
	[[ -z $png || $png == - ]] || command -v curl >/dev/null 2>&1 || {
		form_bad png "curl is not installed"
		return 1
	}
}

wr_setup() { # the folder and runner.sh in it, ours alone ; 1 + a message
	local t
	[[ -z $GATE ]] || return 0
	(umask 077 && mkdir -p "$JOBS_DIR") 2>/dev/null
	if [[ ! -d $JOBS_DIR || ! -O $JOBS_DIR || ! -w $JOBS_DIR ]]; then
		printf '  %scannot use %s (it must be a folder of your own)%s\n' "$RE" "$JOBS_DIR" "$R"
		return 1
	fi
	chmod 700 "$JOBS_DIR" 2>/dev/null
	[[ -O $JOBS_DIR/run.sh ]] && [[ $(<"$JOBS_DIR/run.sh") == "$(<"$SCRIPT_DIR/runner.sh")" ]] && return 0
	# Whole or not at all: every wrapped job loads this file.
	t="$JOBS_DIR/run.sh.$$"
	if (umask 077 && cat -- "$SCRIPT_DIR/runner.sh" >"$t") && [[ $(<"$t") == "$(<"$SCRIPT_DIR/runner.sh")" ]] &&
		/bin/sh -n "$t" && mv -f -- "$t" "$JOBS_DIR/run.sh"; then
		return 0
	fi
	rm -f -- "$t"
	printf '  %scannot write %s/run.sh%s\n' "$RE" "$JOBS_DIR" "$R"
	return 1
}

wr_forget() { # job file without ending : its record, lock, ping address and time marks (the log stays)
	[[ -z $GATE && $1 == "$JOBS_DIR/"* ]] || return 0
	rm -f -- "$1.hist" "$1.since" "$1.ping" "$1.ping.new" "$1.lock" "$1.take"
	[[ ! -s $1.log && ! -s $1.log.1 ]] || printf '  its output stays in %s\n' "$1.log"
}

do_record() { # H : wrap a job (record, lock, time limit, output, ping), or take the wrapper off
	action_busy && return
	((SHEET == 0)) || {
		not_here H "recording works on your crontab jobs; timers and tasks keep their last result"
		return
	}
	need_ct || return
	sel_gi || return
	env_sel && {
		not_here H "a setting line does not run"
		return
	}
	[[ -z $CT_USER ]] || {
		toast "only for your own jobs: open the tool as $CT_USER (the record belongs to that user)" "$YE"
		return
	}
	local i=$GI f id="" o had="" bare new rc=y lk=n tm="" cp=n kb=512 png="" opt=${J_OPT[$GI]}
	[[ ${J_ST[$i]} == on ]] || {
		toast "only an active job can be changed here (t resumes, e fixes)" "$YE"
		return
	}
	job_raw_line "$i"
	bare=$JRL
	[[ -n ${J_PRE[$i]} ]] && bare="${JRL%%"${J_PRE[$i]}"*}${JRL#*"${J_PRE[$i]}"}"
	wr_shell "$i"
	[[ -z $WSH_BAD || -n ${J_PRE[$i]} ]] || {
		toast "cannot record: $WSH_BAD" "$YE"
		return
	}
	if [[ -n $opt && $opt != old ]]; then
		[[ ${J_REC[$i]%/*} == "$JOBS_DIR" ]] && id=${opt%% *}
		wr_opt "$opt" lock
		[[ -n $WO ]] && lk=y
		wr_opt "$opt" tmo
		[[ -n $WO ]] && secs_words "$WO" && tm=$SX
		wr_opt "$opt" log
		[[ -n $WO ]] && cp=y kb=$WO
		wr_opt "$opt" ping
		had=$WO
	fi
	[[ -n $id ]] || id="$(date +%Y%m%d%H%M%S)-$RANDOM"
	f="$JOBS_DIR/$id"
	term_open "Record and guard — ${J_TAG[$i]:-line $((J_LN[i] + 1))}"
	form_new
	form_add rc "record runs" yn y "start, end and exit code of every run; n takes everything off this job"
	form_add lk "one at a time" yn "$lk" "leave a run out while the one before still works"
	form_add tm "time limit" text "$tm" "like 90s, 10m, 2h; then it is ended, exit code 124; empty = none"
	form_add cp "keep output" yn "$cp" "in a file of its own (L shows it); cron then mails nothing"
	form_add kb "keep KB" text "$kb" "checked after each run: one run can write more"
	o="called after each successful run (a dead man's switch)"
	[[ -n $had ]] && o="one is set; empty keeps it, - takes it out"
	form_add png "ping address" secret "" "$o"
	form_note "The command itself does not change, nor does its exit code."
	form_run Continue wr_check wr_live || {
		term_close "unchanged"
		return
	}
	if [[ $rc == n ]]; then
		new=$bare
	else
		[[ -z $WSH_BAD ]] || {
			printf '  %s%s%s\n' "$YE" "$WSH_BAD" "$R"
			term_close "cannot record this job" "$YE"
			return
		}
		o=$id
		[[ $lk == y ]] && o+=" lock"
		[[ -n $tm ]] && wr_secs "$tm" && o+=" tmo=$WS_N"
		[[ $cp == y ]] && o+=" log=$((10#$kb))"
		[[ $png == - ]] && had=""
		[[ -n $had || (-n $png && $png != -) ]] && o+=" ping"
		wr_prefix "$JOBS_DIR" "$o"
		rec_insert "$bare" "$RP"
		new=$RL
		if ((${#new} > 900)); then # vixie-cron: 1000
			term_close "cannot record: the line would be too long for some cron versions" "$YE"
			return
		fi
	fi
	if [[ $new == "$JRL" && (-z $png || $png == -) ]]; then
		if [[ $rc == n ]] || wr_setup; then term_close "unchanged"; else term_close "the job cannot be recorded" "$RE"; fi
		return
	fi
	show_change "$JRL" "$new"
	[[ $rc == n ]] || printf '  Written to %s.*\n  If that folder is ever missing, the command still runs, without the rest.\n' "$f"
	[[ -n $png && $png != - ]] && printf '  The ping address is kept in a file only you can read, not in the line.\n'
	confirm_yes "  Save? [y/N] " || {
		term_close "unchanged"
		return
	}
	if [[ $rc == n ]]; then
		ct_new_from set "${J_LN[$i]}" "$new"
		if ct_commit "the job runs plainly again, nothing is recorded"; then
			if [[ $opt == old ]]; then
				[[ ${J_REC[$i]} == "$STATE_DIR/runs/"* ]] && rm -f -- "${J_REC[$i]}"
			else wr_forget "${J_REC[$i]}"; fi
		fi
		return
	fi
	wr_setup || {
		term_close "the job was not changed" "$RE"
		return
	}
	if [[ -n $png && $png != - ]] && gate "keep a ping address in $f.ping"; then
		# curl reads it from there: an address in the line would show in ps.
		(umask 077 && printf 'url = "%s"\ngloboff\nsilent\nfail\nlocation\nmax-time = 10\nretry = 2\noutput = "/dev/null"\n' "$png" >"$f.ping.new") || {
			term_close "cannot write $f.ping" "$RE"
			return
		}
	fi
	if [[ $new == "$JRL" ]]; then
		[[ -z $GATE ]] && mv -f -- "$f.ping.new" "$f.ping"
		term_close "ping address changed" "$GR"
		return
	fi
	ct_new_from set "${J_LN[$i]}" "$new"
	if ct_commit "the next run is recorded"; then
		[[ -f $f.ping.new ]] && mv -f -- "$f.ping.new" "$f.ping"
		[[ $o == *" ping" ]] || rm -f -- "$f.ping"
		[[ $opt == old && ${J_REC[$i]} == "$STATE_DIR/runs/"* ]] && rm -f -- "${J_REC[$i]}"
	else rm -f -- "$f.ping.new"; fi
	return 0
}

# --- Environment lines: MAILTO, CRON_TZ, PATH, SHELL … ----------------------------
env_check() { # form check: nm, val
	[[ $nm =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || {
		form_bad nm "a name of letters, digits and _"
		return 1
	}
	if [[ -n $EV_NEW ]]; then
		local e
		for e in ${CT_ENV[@]+"${CT_ENV[@]}"}; do
			e=${e#*	}
			[[ ${e%%=*} != "$nm" ]] || {
				form_bad nm "$nm is there already: select its row and press e"
				return 1
			}
		done
	fi
	local v=$val
	case $v in \"*\" | \'*\') ((${#v} > 1)) && v=${v:1:${#v}-2} ;; esac
	case $nm in
	CRON_TZ) zone_ok "$v" || {
		form_bad val "no such time zone, like Europe/Berlin"
		return 1
	} ;;
	SHELL) [[ $v == /* && -x $v ]] || {
		form_bad val "the full path of a shell on this machine"
		return 1
	} ;;
	PATH) [[ $v != *'$'* && $v != *'~'* && $v == /* ]] || {
		form_bad val "full folder names separated by : (cron expands no \$ or ~)"
		return 1
	} ;;
	MAILTO) [[ $v != *[[:space:]]* ]] || {
		form_bad val "addresses separated by commas, no blanks"
		return 1
	} ;;
	esac
	return 0
}

env_live() {
	env_warn "$nm" "$val"
	FORM_NOTES=()
	[[ $nm == CRON_TZ && -n $EW ]] && form_note "$EW"
	return 0
}

env_form() { # title name value : -> nm val (the caller's) ; 1 = cancelled
	form_new
	if [[ -n $EV_NEW ]]; then
		form_note "The line goes to the top of the crontab: it applies to every job."
		form_add nm name text "MAILTO" "MAILTO, CRON_TZ, PATH, SHELL or a variable of your own"
	fi
	env_mask "$2=$3"
	if [[ -n $3 && $EM == "********" ]]; then
		form_add val value secret "" "empty keeps the value"
	else form_add val value text "$3" "as it stands after the ="; fi
	form_run Continue env_check env_live
}

ct_new_env() { # V
	need_ct || return
	local nm="" val="" EV_NEW=1
	term_open "New setting line"
	if ! env_form "New setting" "" ""; then
		term_close "cancelled"
		return
	fi
	env_mask "$nm=$val"
	show_change "" "$nm=$EM"
	confirm_yes "  Add it? [y/N] " || {
		term_close "cancelled"
		return
	}
	ct_new_from top -1 "$nm=$val"
	ct_commit "$nm added"
}

ct_edit_env() { # index in CT_ENV
	local e=${CT_ENV[$1]} ln raw nm="" val="" old EV_NEW=""
	ln=${e%%	*}
	e=${e#*	}
	nm=${e%%=*}
	raw=${CT_RAW[$ln]#*=} # as written, quotes included
	raw=${raw#"${raw%%[![:space:]]*}"}
	term_open "Edit setting — $nm"
	if ! env_form "Edit" "$nm" "$raw"; then
		term_close "unchanged"
		return
	fi
	env_mask "$nm=$raw"
	old=$EM
	[[ $old == "********" && -z $val ]] && val=$raw
	if [[ $val == "$raw" ]]; then
		term_close "unchanged"
		return
	fi
	env_mask "$nm=$val"
	show_change "$nm=$old" "$nm=$EM"
	confirm_yes "  Save? [y/N] " || {
		term_close "unchanged"
		return
	}
	ct_new_from set "$ln" "$nm=$val"
	ct_commit "$nm saved"
}

do_env() { # V
	action_busy && return
	((SHEET == 0)) || {
		not_here V "setting lines belong to the crontab (sheet 01)"
		return
	}
	ct_new_env
}

# --- Another user's crontab ---------------------------------------------------------
do_user() { # S : sheet 01 shows the crontab of another user, through root
	action_busy && return
	((SHEET == 0)) || {
		not_here S "S shows another user's crontab (sheet 01)"
		return
	}
	on_win && {
		need_ct
		return
	}
	command -v crontab >/dev/null 2>&1 || {
		toast "crontab is not installed" "$YE"
		return
	}
	[[ ${EUID:-1} == 0 || -n $SUDO ]] || {
		toast "needs root, and sudo is not installed" "$RE"
		return
	}
	local u pick="" list="" me="(your own)" other="" def=""
	term_open "Another user's crontab"
	if [[ -n $SUDO ]] && ! run_read sudo -v; then
		term_close "sudo failed: still the same crontab" "$RE"
		return
	fi
	[[ ${EUID:-1} == 0 ]] || list=root
	while IFS= read -r u; do
		[[ $u =~ ^[A-Za-z_][A-Za-z0-9_.-]*$ && $u != root && $u != "${USER:-}" && "|$list|" != *"|$u|"* ]] || continue
		id "$u" >/dev/null 2>&1 && list+="${list:+|}$u"
	done <<EOF
$(as_root ls /var/spool/cron/crontabs /var/spool/cron /var/at/tabs /var/cron/tabs /etc/crontabs 2>/dev/null)
EOF
	def=${list%%|*}
	[[ -n $CT_USER ]] && def=$me
	form_new
	form_add pick user pick "${def:-$me}" "users that have a crontab, root first" "${list:+$list|}$me"
	form_add other "or a name" text "" "any account, also one without a crontab yet"
	form_run Show user_check || {
		term_close "still the same crontab"
		return
	}
	[[ -n $other ]] && pick=$other
	[[ $pick == "$me" || $pick == "${USER:-}" ]] && pick=""
	CT_USER=$pick
	term_close "crontab of ${CT_USER:-your own account}" "$GR"
}

user_check() {
	[[ -z $other ]] && return 0
	[[ $other =~ ^[A-Za-z_][A-Za-z0-9_.-]*$ ]] && id "$other" >/dev/null 2>&1 && return 0
	form_bad other "no such account here"
	return 1
}

# --- Busy hours -----------------------------------------------------------------------
cal_report() {
	local i h c n who days a b
	printf 'CRON JOBS BY HOUR, THE NEXT 7 DAYS\n  the crontab shown on sheet 01 and the system files; paused jobs and @reboot are left out\n\n'
	printf '           '
	for ((h = 0; h < 24; h++)); do printf '%3d' "$h"; done
	printf '\n'
	for ((i = 0; i < ${#CAL_L[@]}; i++)); do
		printf '  %-9s' "${CAL_L[$i]}"
		for c in ${CAL_T[$i]}; do
			((c)) || c="."
			printf '%3s' "$c"
		done
		printf '\n'
	done
	printf '\nMINUTES SEVERAL JOBS SHARE\n'
	((${#CAL_P[@]})) || printf '  none: no two jobs start in the same minute\n'
	for i in ${CAL_P[@]+"${CAL_P[@]}"}; do
		IFS=$US read -r n a days who <<<"$i"
		[[ $days == "Sun Mon Tue Wed Thu Fri Sat" || ${#days} == 27 ]] && days="every day"
		ctl_clean b "$who"
		printf '  %s  %s jobs  %s\n         %s\n' "$a" "$n" "$days" "$b"
	done
}

do_cal() { # W
	action_busy && return
	((${#CAL_L[@]})) || {
		toast "no cron jobs to show by hour" "$YE"
		return
	}
	term_open "Busy hours"
	page cal_report
	term_close
}

# --- On/off, remove ------------------------------------------------------------------
do_toggle() { # t
	action_busy && return
	sel_gi || return
	case $SHEET in
	0) ct_toggle "$GI" ;;
	1) sys_toggle "$GI" ;;
	2) tm_toggle "$GI" ;;
	3) win_toggle "$GI" ;;
	esac
}

ct_toggle() {
	local i=$1 old new t
	need_ct || return
	env_sel && {
		not_here t "a setting line has no pause (e edits, d removes it)"
		return
	}
	job_raw_line "$i"
	old=$JRL
	case ${J_ST[$i]} in
	bad)
		toast "an invalid line cannot be paused — e fixes it, d removes it" "$YE"
		return
		;;
	on) new="#~ $old" ;;
	*)
		t=${old#"${old%%[![:space:]]*}"}
		if [[ ${J_KIND[$i]} == disabled ]]; then t=${t#\#\~}; else t=${t#\#}; fi
		new=${t#"${t%%[![:space:]]*}"}
		;;
	esac
	local verb=Resume
	[[ ${J_ST[$i]} == on ]] && verb=Pause
	term_open "$verb cron job"
	show_change "$old" "$new"
	ct_new_from set "${J_LN[$i]}" "$new"
	if [[ ${J_ST[$i]} == on ]]; then ct_commit "job paused"; else ct_commit "job resumed"; fi
}

do_remove() { # d
	action_busy && return
	sel_gi || return
	case $SHEET in
	0) ct_remove "$GI" ;;
	1) sys_remove "$GI" ;;
	2) tm_remove "$GI" ;;
	3) win_remove "$GI" ;;
	esac
}

ct_remove() {
	local i=$1 a ln k
	need_ct || return
	env_sel && {
		i=$((i - ENV0))
		ln=${CT_ENV[$i]%%	*}
		a=${CT_ENV[$i]#*	}
		term_open "Remove setting line"
		env_mask "$a"
		show_change "${a%%=*}=$EM" ""
		confirm_yes "  Remove this line? The jobs below it lose it. [y/N] " || {
			term_close "remove cancelled"
			return
		}
		ct_new_from del "$ln"
		ct_commit "${a%%=*} removed"
		return
	}
	ln=${J_LN[$i]}
	job_raw_line "$i"
	term_open "Remove cron job"
	show_change "$JRL" ""
	confirm_yes "  Remove this line from your crontab? [y/N] " || {
		term_close "remove cancelled"
		return
	}
	ct_new_from del "$ln"
	if [[ -n ${J_DESC[$i]} ]] && ((ln > 0)) && [[ ${CT_RAW[$((ln - 1))]} == \#* ]]; then
		ask a "  also remove the comment above it (\"${CT_RAW[$((ln - 1))]}\")? [Y/n] "
		if [[ $a != [nN]* ]]; then
			CT_NEW=()
			for ((k = 0; k < ${#CT_RAW[@]}; k++)); do
				((k == ln || k == ln - 1)) && continue
				CT_NEW+=("${CT_RAW[$k]}")
			done
		fi
	fi
	ct_commit "job removed" && [[ -z $CT_USER && -n ${J_PRE[$i]} && ${J_OPT[$i]} != old ]] && wr_forget "${J_REC[$i]}"
	return 0
}

# --- Run now, logs, view ------------------------------------------------------------
cron_split() { # command -> CS_CMD (up to the first unescaped %), CS_IN (stdin)
	local s=$1 ch prev="" out="" inp="" in=0
	while [[ -n $s ]]; do
		ch=${s:0:1}
		s=${s:1}
		if ((in)); then
			if [[ $ch == % && $prev != "\\" ]]; then inp+=$'\n'; elif [[ $ch == % ]]; then inp=${inp%\\}%; else inp+=$ch; fi
		elif [[ $ch == % && $prev == "\\" ]]; then
			out=${out%\\}%
		elif [[ $ch == % ]]; then
			in=1
		else
			out+=$ch
		fi
		prev=$ch
	done
	CS_CMD=$out
	CS_IN=$inp
}

run_as() { # user command shell path [NAME=value…] : in that user's home and name, as cron would
	local u=$1 c=$2 sh=$3 p=$4 e x
	shift 4
	sq "$p"
	x="PATH=$SQV"
	for e in "$@"; do
		sq "${e#*=}"
		x+=" ${e%%=*}=$SQV"
	done
	sq "$sh"
	x+=" SHELL=$SQV $SQV"
	sq "$c"
	as_root su -s /bin/sh - "$u" -c "env -i HOME=\"\$HOME\" LOGNAME='$u' USER='$u' $x -c $SQV"
}

run_cronlike() { # command env-before-line : run it the way cron would
	local -a env=() e
	local p="/usr/bin:/bin" sh=/bin/sh k v rc t0
	for e in ${CT_ENV[@]+"${CT_ENV[@]}"}; do
		k=${e%%	*}
		v=${e#*	}
		((k < $2)) || continue
		case $v in
		PATH=*) p=${v#PATH=} ;;
		SHELL=*) sh=${v#SHELL=} ;;
		*) env+=("$v") ;;
		esac
	done
	cron_split "$1"
	printf '  %scron-like: env -i HOME LOGNAME PATH=%s SHELL=%s, cd ~%s\n' "$DI" "$p" "$sh" "$R"
	printf '  %s$ %s%s\n\n' "$DI" "$CS_CMD" "$R"
	t0=$SECONDS
	if [[ -n $CT_USER ]]; then
		if [[ -n $CS_IN ]]; then
			printf '%s' "$CS_IN" | run_as "$CT_USER" "$CS_CMD" "$sh" "$p" ${env[@]+"${env[@]}"}
		else run_as "$CT_USER" "$CS_CMD" "$sh" "$p" ${env[@]+"${env[@]}"} </dev/null; fi
	elif [[ -n $CS_IN ]]; then
		(
			cd "$HOME" 2>/dev/null
			printf '%s' "$CS_IN" | env -i HOME="$HOME" LOGNAME="${USER:-${LOGNAME:-}}" USER="${USER:-}" \
				PATH="$p" SHELL="$sh" ${env[@]+"${env[@]}"} "$sh" -c "$CS_CMD"
		)
	else
		(
			cd "$HOME" 2>/dev/null
			env -i HOME="$HOME" LOGNAME="${USER:-${LOGNAME:-}}" USER="${USER:-}" \
				PATH="$p" SHELL="$sh" ${env[@]+"${env[@]}"} "$sh" -c "$CS_CMD" </dev/null
		)
	fi
	rc=$?
	printf '\n  %sexit %s · %ss%s\n' "$([[ $rc == 0 ]] && printf '%s' "$GR" || printf '%s' "$RE")" "$rc" "$((SECONDS - t0))" "$R"
	return "$rc"
}

do_run() { # R
	action_busy && return
	sel_gi || return
	case $SHEET in
	0) ct_run "$GI" ;;
	1) sys_run "$GI" ;;
	2) tm_run "$GI" ;;
	3) quick "starting ${W_NAME[$GI]##*\\}…" "started ${W_NAME[$GI]##*\\}" wt /Run /TN "${W_NAME[$GI]}" ;;
	esac
}

ct_run() {
	local i=$1 a rc t0
	env_sel && {
		not_here R "a setting line does not run"
		return
	}
	[[ ${J_ST[$i]} == bad ]] && {
		toast "fix the line first (e)" "$YE"
		return
	}
	term_open "Run now — ${J_TAG[$i]:-job}"
	printf '  %sRuns in this terminal until it ends (Ctrl-C stops it).%s\n' "$DI" "$R"
	a=c
	[[ -n $CT_USER ]] || ask_opt a "  environment: (c)ron-like (finds PATH problems) or (y)our shell? " c
	printf '\n'
	gate "run ${J_CMD[$i]}" || {
		term_close
		return
	}
	if [[ $a == [yY]* ]]; then
		cron_split "${J_CMD[$i]}"
		printf '  %s$ %s%s\n\n' "$DI" "$CS_CMD" "$R"
		t0=$SECONDS
		if [[ -n $CS_IN ]]; then printf '%s' "$CS_IN" | sh -c "$CS_CMD"; else sh -c "$CS_CMD" </dev/null; fi
		rc=$?
		printf '\n  exit %s · %ss\n' "$rc" "$((SECONDS - t0))"
	else
		run_cronlike "${J_CMD[$i]}" "${J_LN[$i]}"
		rc=$?
	fi
	cli_done "$rc"
	if ((rc == 0)); then term_close "ran: exit 0" "$GR"; else term_close "ran: exit $rc" "$RE"; fi
}

cron_log() { # cron's own log in the viewer; 1 when this system has none
	local f
	if command -v journalctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
		term_open "Cron's log"
		f="-t CRON -t crond -t cron -t anacron"
		# shellcheck disable=SC2086
		PB_FOLLOW=(as_root journalctl --no-pager -n 50 -f $f)
		# shellcheck disable=SC2086
		page_journal as_root journalctl --no-pager -q -o short-iso $f
		term_close
		return 0
	fi
	for f in /var/log/cron /var/log/cron.log; do
		[[ -e $f ]] || continue
		term_open "Cron's log — $f"
		PB_FOLLOW=(r_root "$f" tail -n 50 -f "$f")
		page_file "$f" end
		term_close
		return 0
	done
	for f in /var/log/syslog /var/log/messages; do
		[[ -e $f ]] || continue
		term_open "Cron's log — $f"
		PAGE_END=1 page r_root "$f" grep -i cron "$f"
		term_close
		return 0
	done
	return 1
}

do_log() { # L : the whole log, opened at its newest lines; f follows live
	action_busy && return
	local f
	local -a u
	case $SHEET in
	0 | 1)
		if ((SHEET == 0)) && sel_gi && [[ -n ${J_LOG[$GI]-} ]]; then
			f=${J_LOG[$GI]}
			if [[ -z $CT_USER && ! -e $f ]]; then
				toast "no log yet: $f (it appears after the first run)" "$YE"
				return
			fi
			term_open "Log — $f"
			PB_FOLLOW=(tail -n 50 -f "$f")
			page_file "$f" end
			term_close
			return
		fi
		cron_log || toast "no cron log found on this system" "$YE"
		;;
	2)
		sel_gi || return
		case ${T_SCOPE[$GI]} in
		at)
			not_here L "at mails what a job prints; there is no log"
			return
			;;
		anacron)
			cron_log || toast "no cron log found on this system" "$YE"
			return
			;;
		esac
		[[ ${T_SCOPE[$GI]} == launchd ]] && {
			not_here L "launchd jobs log where their plist says (v shows it)"
			return
		}
		u=(as_root journalctl)
		[[ ${T_SCOPE[$GI]} == user ]] && u=(journalctl --user)
		term_open "Logs — ${T_ACT[$GI]}"
		u+=(--no-pager -u "${T_ACT[$GI]}")
		PB_FOLLOW=("${u[@]}" -n 50 -f)
		page_journal "${u[@]}" -q -o short-iso
		term_close
		;;
	*) not_here L "Task Scheduler keeps no output — v shows the last result" ;;
	esac
}

env_report() { # index in CT_ENV
	local e=${CT_ENV[$1]}
	env_mask "${e#*	}"
	printf 'SETTING\n  line %s of the crontab\n  ' "$((${e%%	*} + 1))"
	e=${e#*	}
	printf '%s=%s\n' "${e%%=*}" "$EM"
	env_warn "${e%%=*}" "${e#*=}"
	[[ -n $EW ]] && printf '\nCHECKS\n  ! %s\n' "$EW"
	return 0
}

hist_report() { # ID.hist : every run in it, newest first
	[[ -r $1 ]] || return 0
	awk '
		$1 == "s" { n++; at[n] = $3; k[n] = $4 " " $2; r[n] = "no end recorded" }
		$1 == "k" { n++; at[n] = $3; r[n] = "left out, the run before still worked" }
		$1 == "e" { for (i = n; i > 0 && i > n - 50; i--) if (k[i] == $5 " " $3) { r[i] = "exit " $2 ", " ($4 - $3) "s" ($6 == "t" ? ", stopped at its time limit" : ""); break } }
		$1 == "p" && n { r[n] = r[n] ", the ping failed (curl error " $2 ")" }
		END { for (i = n; i > 0; i--) printf "  %s-%s-%s %s:%s  %s\n", substr(at[i], 1, 4), substr(at[i], 5, 2), substr(at[i], 7, 2), substr(at[i], 9, 2), substr(at[i], 11, 2), r[i] }' "$1"
}

job_report() { # job index : the text v shows
	local i=$1 e k v r
	printf 'JOB\n  line %s of your crontab\n  %s\n\n' "$((J_LN[i] + 1))" "${CT_RAW[${J_LN[$i]}]}"
	printf 'SCHEDULE\n  %s\n  %s\n' "${J_SCHED[$i]}" "${J_WORDS[$i]}"
	cl_zone "${J_TZ[$i]}"
	CI_N=10 cl_sched_info "${J_SCHED[$i]}"
	cl_zone ""
	if [[ -n $CI_NEXT ]]; then
		printf '\nNEXT 10 RUNS%s\n' "${J_TZ[$i]:+ (your time; the schedule is in ${J_TZ[$i]})}"
		v="$CI_NEXT;"
		while [[ -n $v ]]; do
			r=${v%%;*} v=${v#*;}
			ce_rel "$r" "$NOW_MIN"
			printf '  %s  %s\n' "$r" "$CE_REL"
		done
	fi
	printf '\nCOMMAND\n  %s\n' "${J_CMD[$i]}"
	cron_split "${J_CMD[$i]}"
	[[ -n $CS_IN ]] && printf '  (cron sends this on stdin: %s)\n' "${CS_IN//$'\n'/\\n}"
	printf '\nENVIRONMENT (lines above it)\n'
	for e in ${CT_ENV[@]+"${CT_ENV[@]}"}; do
		k=${e%%	*}
		v=${e#*	}
		env_mask "$v"
		((k < J_LN[i])) && printf '  %s=%s\n' "${v%%=*}" "$EM"
	done
	[[ -n ${J_LOG[$i]} ]] && printf '\nLOG\n  %s\n' "${J_LOG[$i]}"
	if [[ -n ${J_REC[$i]} ]]; then
		wr_words "${J_OPT[$i]}"
		printf '\nRECORD\n  last run: %s\n  %s\n  %s\n' "${J_RUN[$i]:-not read}" "$WW" "${J_REC[$i]}${J_DUR[$i]:+.hist}"
		((J_MISS[i])) && printf '  missed %s, the last one due %s\n' "${J_MISS[$i]}" "${J_MAT[$i]}"
		if [[ -z $CT_USER && ${J_OPT[$i]} != old ]]; then
			printf '\nRUNS (newest first)\n'
			hist_report "${J_REC[$i]}.hist"
		fi
	fi
	if [[ -n ${J_WARN[$i]} ]]; then
		printf '\nCHECKS\n'
		v=${J_WARN[$i]}
		while [[ -n $v ]]; do
			printf '  ! %s\n' "${v%%;*}"
			if [[ $v == *";"* ]]; then v=${v#*;}; else v=""; fi
		done
	fi
}

at_show() { # number : the commands of an at job, without the environment at saves above them
	at -c "$1" 2>&1 | awk '
		{ l[NR] = $0 }
		/^}$/ { b = NR }
		END {
			if (b) print "(the environment it was made in is left out: at -c shows it)\n"
			for (i = b + 1; i <= NR; i++) print l[i]
		}'
}

do_view() { # v
	action_busy && return
	sel_gi || return
	local i=$GI
	case $SHEET in
	0)
		now_refresh
		if env_sel; then
			term_open "View — setting"
			page env_report "$((i - ENV0))"
			term_close
			return
		fi
		term_open "View — job"
		page job_report "$i"
		term_close
		;;
	1)
		term_open "View — ${S_FILE[$i]}"
		page r_root "${S_FILE[$i]}" cat -- "${S_FILE[$i]}"
		term_close
		;;
	2)
		term_open "View — ${T_UNIT[$i]}"
		if [[ ${T_SCOPE[$i]} == at ]]; then
			page at_show "${T_UNIT[$i]#at }"
		elif [[ ${T_SCOPE[$i]} == launchd || ${T_SCOPE[$i]} == anacron ]]; then
			page cat -- "${T_FILE[$i]}"
		elif [[ ${T_SCOPE[$i]} == user ]]; then
			page systemctl --user cat "${T_UNIT[$i]}" "${T_ACT[$i]}"
		else
			page systemctl cat "${T_UNIT[$i]}" "${T_ACT[$i]}"
		fi
		term_close
		;;
	3)
		term_open "View — ${W_NAME[$i]}"
		page wt /Query /TN "${W_NAME[$i]}" /V /FO LIST
		term_close
		;;
	esac
}

do_next() { # N : the cron expression calculator
	local e
	now_refresh
	term_open "Next-run calculator"
	printf '  %sType a cron expression (or @daily, @hourly…); empty returns.%s\n' "$DI" "$R"
	while :; do
		printf '\n'
		ask e "  expression "
		[[ -n $e ]] || break
		if ce_parse "$e"; then
			preview_sched "$e" 10
		else
			printf '  %s%s%s\n' "$RE" "$CE_ERR" "$R"
		fi
	done
	term_close
}

do_restore() { # U : put back a saved crontab
	action_busy && return
	((SHEET == 0)) || {
		not_here U "restore works on your crontab (sheet 01)"
		return
	}
	need_ct || return
	local -a all=()
	local f k n a cur pre="$STATE_DIR/crontab-${CT_USER:+u-$CT_USER@}"
	for f in "$pre"[0-9]*.bak; do [[ -f $f ]] && all+=("$f"); done
	if ((${#all[@]} == 0)); then
		toast "no backups yet — they are made before every write" "$YE"
		return
	fi
	term_open "Restore a crontab backup"
	n=${#all[@]}
	for ((k = n - 1; k >= 0; k--)); do
		f=${all[$k]##*/}
		printf '   %s%s%s  %s\n' "$A" "$((n - k))" "$R" "${f#"${pre##*/}"}"
	done
	ask a "  which one (1 = newest, empty cancels) "
	if ! [[ $a =~ ^[0-9]+$ ]] || ((a < 1 || a > n)); then
		term_close "restore cancelled"
		return
	fi
	f=${all[$((n - a))]}
	cur="${TMPDIR:-/tmp}/cron-tool.cur.$$"
	if ((${#CT_RAW[@]})); then printf '%s\n' "${CT_RAW[@]}" >"$cur"; else : >"$cur"; fi
	printf '\n  %sdiff: current → backup%s\n' "$DI" "$R"
	diff -u "$cur" "$f" | sed 's/^/  /'
	rm -f -- "$cur"
	confirm_yes "  Restore it? [y/N] " || {
		term_close "restore cancelled"
		return
	}
	CT_NEW=()
	while IFS= read -r a || [[ -n $a ]]; do CT_NEW+=("$a"); done <"$f"
	ct_commit "backup restored"
}

# --- System cron (sheet 02) ---------------------------------------------------------
sys_lines() { # file -> SL (array of its lines) ; 1 when unreadable
	local out a
	SL=()
	out=$(r_root "$1" cat -- "$1") || return 1
	while IFS= read -r a || [[ -n $a ]]; do SL+=("$a"); done <<<"$out"
}

sys_write() { # file : install SL as the file (root when needed), backup first
	local f=$1 ts
	gate "write $f" || return 1
	ct_tmp
	printf '%s\n' "${SL[@]}" >"$TMPF"
	mkdir -p "$STATE_DIR" 2>/dev/null
	ts=$(date '+%Y%m%d-%H%M%S')
	r_root "$f" cat -- "$f" >"$STATE_DIR/system-${f##*/}-$ts.bak" 2>/dev/null
	chmod 644 "$TMPF"
	run_shown w_root "$f" cp -- "$TMPF" "$f"
	local rc=$?
	rm -f -- "$TMPF"
	return "$rc"
}

sys_line_ok() { # index : 0 when SL still holds that job at its line
	local i=$1
	sys_lines "${S_FILE[$i]}" || return 1
	cl_parse "${SL[${S_LN[$i]}]:-}" 1
	[[ $PL_CMD == "${S_CMD[$i]}" && $PL_SCHED == "${S_SCHED[$i]}" ]]
}

sys_edit() {
	sel_gi || return
	local f=${S_FILE[$GI]} n=0 bad=0 a
	[[ ${S_ST[$GI]} == noread ]] && [[ -z $SUDO && $EUID != 0 ]] && {
		toast "needs root and sudo is missing" "$RE"
		return
	}
	term_open "Edit — $f"
	edit_file "$f"
	case $? in
	1)
		printf '\n  unchanged.\n'
		term_close "${f##*/} unchanged"
		return
		;;
	2)
		term_close "not writable: ${f##*/}" "$RE"
		return
		;;
	esac
	if [[ ${S_KIND[$GI]} == line ]]; then
		sys_lines "$f"
		for a in ${SL[@]+"${SL[@]}"}; do
			n=$((n + 1))
			cl_parse "$a" 1
			[[ $PL_KIND == bad ]] && bad=$((bad + 1)) && printf '  %sline %s: %s%s\n' "$YE" "$n" "$PL_ERR" "$R"
		done
	fi
	if ((bad)); then term_close "${f##*/} saved — $bad invalid line(s)" "$YE"; else term_close "${f##*/} saved" "$GR"; fi
}

sys_toggle() {
	local i=$1 f=${S_FILE[$1]} old new t
	case ${S_KIND[$i]} in
	script)
		local verb="Turn on"
		[[ ${S_ST[$i]} == on ]] && verb="Turn off"
		term_open "$verb — ${f#"$CRON_ETC"/}"
		printf '  %srun-parts only runs executable files.%s\n\n' "$DI" "$R"
		if [[ ${S_ST[$i]} == on ]]; then
			run_shown w_root "$f" chmod a-x "$f" && term_close "${f##*/} off" "$GR" || term_close "could not change ${f##*/}" "$RE"
		else
			run_shown w_root "$f" chmod a+x "$f" && term_close "${f##*/} on" "$GR" || term_close "could not change ${f##*/}" "$RE"
		fi
		return
		;;
	line) ;;
	*)
		toast "nothing to switch here" "$YE"
		return
		;;
	esac
	[[ ${S_ST[$i]} == bad ]] && {
		toast "an invalid line cannot be switched — e edits the file" "$YE"
		return
	}
	term_open "System job on/off — ${f##*/}"
	if ! sys_line_ok "$i"; then
		term_close "${f##*/} changed since the scan — press r" "$YE"
		return
	fi
	old=${SL[${S_LN[$i]}]}
	if [[ ${S_ST[$i]} == on ]]; then
		new="#~ $old"
	else
		t=${old#"${old%%[![:space:]]*}"}
		case $t in "#~"*) t=${t#\#\~} ;; *) t=${t#\#} ;; esac
		new=${t#"${t%%[![:space:]]*}"}
	fi
	show_change "$old" "$new"
	confirm_yes "  Write ${f}? [y/N] " || {
		term_close "cancelled"
		return
	}
	SL[S_LN[i]]=$new
	if sys_write "$f"; then term_close "${f##*/} updated" "$GR"; else term_close "could not write ${f##*/}" "$RE"; fi
}

sys_remove() {
	local i=$1 f=${S_FILE[$1]} k
	[[ ${S_KIND[$i]} == script ]] && {
		toast "scripts belong to packages — t turns one off instead" "$YE"
		return
	}
	[[ ${S_KIND[$i]} == line ]] || return
	term_open "Remove system job — ${f##*/}"
	if ! sys_line_ok "$i"; then
		term_close "${f##*/} changed since the scan — press r" "$YE"
		return
	fi
	show_change "${SL[${S_LN[$i]}]}" ""
	confirm_yes "  Remove this line from ${f}? [y/N] " || {
		term_close "remove cancelled"
		return
	}
	local -a keep=()
	for ((k = 0; k < ${#SL[@]}; k++)); do ((k == S_LN[i])) || keep+=("${SL[$k]}"); done
	SL=(${keep[@]+"${keep[@]}"})
	if sys_write "$f"; then term_close "line removed" "$GR"; else term_close "could not write ${f##*/}" "$RE"; fi
}

sys_run() {
	local i=$1 u=${S_USER[$1]} rc
	[[ ${S_KIND[$i]} == file || ${S_ST[$i]} == bad ]] && return
	term_open "Run now — ${S_FILE[$i]##*/}"
	if [[ ${S_KIND[$i]} == script ]]; then
		run_shown as_root "${S_FILE[$i]}"
		rc=$RC
	elif [[ -z $u || $u == "${USER:-}" ]]; then
		cron_split "${S_CMD[$i]}"
		run_shown sh -c "$CS_CMD"
		rc=$RC
	else
		cron_split "${S_CMD[$i]}"
		run_shown as_root su -s /bin/sh "$u" -c "$CS_CMD"
		rc=$RC
	fi
	if ((rc == 0)); then term_close "ran: exit 0" "$GR"; else term_close "ran: exit $rc" "$RE"; fi
}

sys_job_check() {
	[[ $name =~ ^[A-Za-z0-9_-]+$ ]] || {
		form_bad name "letters, digits, - and _ ; cron skips names with dots"
		return 1
	}
	[[ ! -e $d/$name ]] || {
		form_bad name "$name exists — e edits it"
		return 1
	}
	[[ $u =~ ^[A-Za-z_][A-Za-z0-9_.-]*\$?$ ]] || {
		form_bad u "an account name"
		return 1
	}
	sched_ok || return 1
	[[ -n $cmd ]] || {
		form_bad cmd "a command is needed"
		return 1
	}
}

sys_new_job() { # a new file in cron.d
	local d="$CRON_ETC/cron.d" name u f a cmd jk jn jm jt jw jd jx
	[[ -d $d ]] || {
		toast "no $d on this system" "$YE"
		return
	}
	now_refresh
	term_open "New system job (${d})"
	JF_LAST="-"
	form_new
	form_add name "file name" text "" "letters, digits, - and _ ; no dots"
	form_add u "run as user" text root
	sched_fields
	form_add cmd command text
	form_run Continue sys_job_check job_live || {
		term_close "cancelled"
		return
	}
	f="$d/$name"
	esc_pct "$cmd"
	a=$EP
	SL=("# $name — added by the toolbox cron tool" "SHELL=/bin/sh" "PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin" "$SCHED $u $a")
	for a in "${SL[@]}"; do printf '  %s+ %s%s\n' "$GR" "$a" "$R"; done
	printf '\n'
	confirm_yes "  Write $f? [y/N] " || {
		term_close "cancelled"
		return
	}
	ct_tmp
	printf '%s\n' "${SL[@]}" >"$TMPF"
	chmod 644 "$TMPF"
	if run_shown w_root "$f" cp -- "$TMPF" "$f"; then
		rm -f -- "$TMPF"
		term_close "$name added" "$GR"
	else
		rm -f -- "$TMPF"
		term_close "could not write $f" "$RE"
	fi
}

# --- Timers (sheet 03) -----------------------------------------------------------------
tm_ctl() { # scope systemctl-args... : user scope without sudo, system with
	local s=$1
	shift
	if [[ $s == user ]]; then systemctl --user "$@"; else as_root systemctl "$@"; fi
}

tm_toggle() {
	local i=$1 u=${T_UNIT[$1]} s=${T_SCOPE[$1]} off on what
	case $s in at | anacron)
		not_here t "$s jobs have no pause (d removes one)"
		return
		;;
	esac
	if [[ $s == launchd ]]; then
		if [[ ${T_ST[$i]} == active ]]; then
			quick "unloading ${u}…" "$u unloaded" launchctl unload -w "${T_FILE[$i]}"
		else
			quick "loading ${u}…" "$u loaded" launchctl load -w "${T_FILE[$i]}"
		fi
		return
	fi
	# A timer without an [Install] section (static, or pulled in by another
	# unit) cannot be enabled: start/stop it for this boot instead.
	case ${T_BOOT[$i]:-} in
	static | indirect | generated | transient | "")
		off="stop" on="start" what="(this boot only — it has no [Install] section)"
		;;
	*) off="disable --now" on="enable --now" what="" ;;
	esac
	local -a cmd
	if [[ ${T_ST[$i]} == active ]]; then
		# shellcheck disable=SC2206
		cmd=($off)
	else
		# shellcheck disable=SC2206
		cmd=($on)
	fi
	if [[ $s == user || -z $SUDO ]]; then
		if [[ ${T_ST[$i]} == active ]]; then
			quick "stopping ${u}…" "$u off${what:+ (this boot)}" tm_ctl "$s" "${cmd[@]}" "$u"
		else
			quick "starting ${u}…" "$u on${what:+ (this boot)}" tm_ctl "$s" "${cmd[@]}" "$u"
		fi
		return
	fi
	term_open "Timer on/off — $u"
	[[ -n $what ]] && printf '  %s%s%s\n\n' "$DI" "$what" "$R"
	if run_shown as_root systemctl "${cmd[@]}" "$u"; then term_close "$u ${cmd[0]}" "$GR"; else term_close "could not ${cmd[0]} $u" "$RE"; fi
}

tm_run() {
	local i=$1 s=${T_SCOPE[$1]} a=${T_ACT[$1]}
	if [[ $s == at ]]; then
		not_here R "an at job runs once, at its time (v shows what it runs)"
		return
	elif [[ $s == anacron ]]; then
		a=${T_UNIT[$i]#anacron }
		term_open "Run now — $a"
		printf '  %sIn the background, as root; its last-run date changes.%s\n\n' "$DI" "$R"
		if run_shown as_root anacron -f -n -t "${T_FILE[$i]}" "$a"; then term_close "started $a" "$GR"; else term_close "could not start $a" "$RE"; fi
		return
	fi
	if [[ $s == launchd ]]; then
		quick "starting ${a}…" "started $a" launchctl start "$a"
	elif [[ $s == user || -z $SUDO ]]; then
		quick "starting ${a}…" "started $a" tm_ctl "$s" start "$a"
	else
		term_open "Run now — $a"
		run_shown as_root systemctl start "$a"
		systemctl status --no-pager -n 10 "$a" 2>&1 | sed 's/^/  /'
		term_close "started $a" "$GR"
	fi
}

tm_own() { # file : 0 when it is a unit an admin/user wrote (removable)
	case $1 in /etc/systemd/system/* | "$HOME"/.config/systemd/user/*) return 0 ;; esac
	return 1
}

an_line() { # timer index -> SL (anacrontab), AN_K its line ; 1 when it is not there as scanned
	local per del id cmd
	AN_K=0
	sys_lines "${T_FILE[$1]}" || return 1
	for ((AN_K = 0; AN_K < ${#SL[@]}; AN_K++)); do
		read -r per del id cmd <<<"${SL[$AN_K]}"
		[[ $id == "${T_UNIT[$1]#anacron }" && $cmd == "${T_ACT[$1]}" ]] && return 0
	done
	return 1
}

tm_remove() {
	local i=$1 u=${T_UNIT[$1]} s=${T_SCOPE[$1]} f=${T_FILE[$1]} svc k
	if [[ $s == at ]]; then
		term_open "Remove at job — ${u#at }"
		printf '  due %s, user %s\n\n' "${T_NEXT[$i]}" "${T_ACT[$i]}"
		confirm_yes "  Remove it? It will not run. [y/N] " || {
			term_close "remove cancelled"
			return
		}
		if run_shown atrm "${u#at }"; then term_close "$u removed" "$GR"; else term_close "could not remove $u" "$RE"; fi
		return
	elif [[ $s == anacron ]]; then
		term_open "Remove anacron job — ${u#anacron }"
		an_line "$i" || {
			term_close "${f##*/} changed since the scan — press r" "$YE"
			return
		}
		k=$AN_K
		show_change "${SL[$k]}" ""
		confirm_yes "  Remove this line from ${f}? [y/N] " || {
			term_close "remove cancelled"
			return
		}
		SL=(${SL[@]+"${SL[@]:0:k}"} ${SL[@]+"${SL[@]:k+1}"})
		if sys_write "$f"; then term_close "line removed" "$GR"; else term_close "could not write ${f##*/}" "$RE"; fi
		return
	fi
	[[ $s == launchd ]] && {
		toast "remove launchd agents by hand (t unloads it)" "$YE"
		return
	}
	tm_own "$f" || {
		toast "$u comes from a package — t turns it off instead" "$YE"
		return
	}
	svc="${f%/*}/${T_ACT[$i]}"
	term_open "Remove timer — $u"
	printf '  %s\n' "$f"
	[[ -f $svc ]] && printf '  %s\n' "$svc"
	printf '\n'
	confirm_yes "  Stop, disable and delete these unit files? [y/N] " && gate "disable $u, delete $f" || {
		term_close "remove cancelled"
		return
	}
	tm_ctl "$s" disable --now "$u" 2>&1 | sed 's/^/  /'
	run_shown w_root "$f" rm -f -- "$f"
	[[ -f $svc ]] && run_shown w_root "$svc" rm -f -- "$svc"
	[[ -z $GATE ]] && rm -f -- "$JOBS_DIR/timer-${u%.timer}.ping"
	tm_ctl "$s" daemon-reload
	term_close "$u removed" "$GR"
}

tm_edit() {
	sel_gi || return
	local i=$GI f=${T_FILE[$GI]}
	case ${T_SCOPE[$i]} in
	at)
		not_here e "at keeps no form to edit: remove it (d) and add it again (i)"
		return
		;;
	anacron)
		term_open "Edit — $f"
		edit_file "$f"
		case $? in 0) term_close "${f##*/} saved" "$GR" ;; 1) term_close "${f##*/} unchanged" ;; *) term_close "could not open ${f##*/}" "$RE" ;; esac
		return
		;;
	esac
	term_open "Edit — ${T_UNIT[$i]}"
	if [[ ${T_SCOPE[$i]} == launchd ]]; then
		edit_file "$f"
		[[ $? == 0 ]] && command -v plutil >/dev/null 2>&1 && run_read plutil -lint "$f"
		term_close "${f##*/} — t twice reloads it"
		return
	fi
	if [[ ${T_SCOPE[$i]} == user ]]; then
		run_shown systemctl --user edit --full "${T_UNIT[$i]}"
	else
		run_shown as_root systemctl edit --full "${T_UNIT[$i]}"
	fi
	term_close "edited ${T_UNIT[$i]}"
}

at_live() {
	local f
	for f in name scope cal pers rnd onf; do form_off "$f" "$([[ $kind == once* ]] && printf 1 || printf 0)"; done
	form_off when "$([[ $kind == once* ]] && printf 0 || printf 1)"
}

at_add() { # when command
	printf '%s\n' "$2" | LC_ALL=C at "$1"
}

tm_opts_check() { # the options of a timer: rnd, onf
	[[ -z $rnd || $rnd =~ ^[0-9]{1,6}(s|sec|m|min|h|d)?$ ]] || {
		form_bad rnd "like 30s, 5m or 1h; empty = none"
		return 1
	}
	[[ -z $onf || $onf =~ ^[A-Za-z0-9_@:.-]+\.(service|target)$ ]] || {
		form_bad onf "the name of a unit, like notify-me.service"
		return 1
	}
}

tm_name_check() { # name, scope -> dir ; form_bad and 1 when that timer cannot be made
	[[ $name =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]] || {
		form_bad name "letters, digits, - _ . only"
		return 1
	}
	if [[ $scope == user ]]; then dir="$HOME/.config/systemd/user"; else dir=/etc/systemd/system; fi
	if [[ -e $dir/$name.timer || -e $dir/$name.service ]]; then
		form_bad name "$name exists in $dir"
		return 1
	fi
}

tm_new_check() { # -> dir
	if [[ $kind == once* ]]; then
		[[ $when =~ ^[A-Za-z0-9][A-Za-z0-9\ :.,+/-]*$ ]] || {
			form_bad when "like now + 2 hours, 22:30, or 10:00 2027-03-01"
			return 1
		}
	else
		tm_name_check || return 1
		[[ -n $cal ]] || {
			form_bad cal "when should it run?"
			return 1
		}
		if command -v systemd-analyze >/dev/null 2>&1 && ! systemd-analyze calendar "$cal" >/dev/null 2>&1; then
			form_bad cal "\"$cal\" is not a valid OnCalendar"
			return 1
		fi
		tm_opts_check || return 1
	fi
	[[ -n $cmd ]] || {
		form_bad cmd "a command is needed"
		return 1
	}
}

sd_esc() { # text -> SDE, for a double-quoted word of a unit file
	SDE=${1//\\/\\\\}
	SDE=${SDE//\"/\\\"}
	SDE=${SDE//%/%%}
}

sd_sh() { # shell command -> SDC, the ExecStart value that runs exactly this text
	sd_esc "$2"
	SDC="$1 -c \"${SDE//\$/\$\$}\""
}

tm_files() { # -> $TMPF.service, $TMPF.timer, shown; from name, SDC, OC (OnCalendar…), SD_X (more [Service] lines), pers rnd onf
	local l
	{
		printf '[Unit]\nDescription=%s (toolbox cron tool)\n' "$name"
		[[ -n $onf ]] && printf 'OnFailure=%s\n' "$onf"
		printf '\n[Service]\nType=oneshot\n'
		for l in ${SD_X[@]+"${SD_X[@]}"}; do printf '%s\n' "$l"; done
		printf 'ExecStart=%s\n' "$SDC"
	} >"$TMPF.service"
	{
		printf '[Unit]\nDescription=Run %s.service on a schedule\n\n[Timer]\n' "$name"
		for l in "${OC[@]}"; do printf '%s\n' "$l"; done
		[[ $pers == y ]] && printf 'Persistent=true\n'
		[[ -n $rnd ]] && printf 'RandomizedDelaySec=%s\n' "$rnd"
		printf '\n[Install]\nWantedBy=timers.target\n'
	} >"$TMPF.timer"
	printf '\n  %s%s.service%s\n' "$B" "$name" "$R"
	if ((SD_SECRET)); then sed 's/^\(Environment="[^=]*=\).*/\1********"/; s/^/    /' "$TMPF.service"; else sed 's/^/    /' "$TMPF.service"; fi
	printf '  %s%s.timer%s\n' "$B" "$name" "$R"
	sed 's/^/    /' "$TMPF.timer"
}

tm_install() { # temp-file : copy both units to dir, load and enable them (after the yes)
	local m=644
	gate "install and enable $dir/$name.timer" || return 1
	((SD_SECRET)) && m=600
	[[ $scope == user ]] && mkdir -p "$dir"
	chmod 644 "$1.timer" && chmod "$m" "$1.service"
	run_shown w_root "$dir/$name.service" cp -- "$1.service" "$dir/$name.service" &&
		run_shown w_root "$dir/$name.timer" cp -- "$1.timer" "$dir/$name.timer" || return 1
	((SD_SECRET)) && w_root "$dir/$name.service" chmod 600 "$dir/$name.service"
	tm_ctl "$scope" daemon-reload
	run_shown tm_ctl "$scope" enable --now "$name.timer"
}

tm_linger() { # a user timer only runs while that user is logged in, unless it "lingers"
	[[ $scope == user ]] || return 0
	[[ $(loginctl show-user "${USER:-}" -p Linger 2>/dev/null) == Linger=yes ]] && return 0
	printf '  %sA user timer runs only while you are logged in, unless an admin runs: loginctl enable-linger %s%s\n' "$YE" "${USER:-}" "$R"
}

tm_new() {
	local kinds=""
	[[ $TM_BE == systemd ]] && kinds="systemd timer"
	((AT_OK)) && kinds+="${kinds:+|}once, with at"
	[[ -n $kinds ]] || {
		toast "new timers need systemd or at (macOS: write a launchd agent)" "$YE"
		return
	}
	local name scope=system dir cal cmd prog pers kind when rnd onf SD_SECRET=0
	local -a OC=() SD_X=()
	[[ $EUID != 0 ]] && scope=user
	term_open "New timer"
	form_new
	form_add kind kind pick "" "" "$kinds"
	form_add name name text "" "letters, digits, - _ ."
	form_add scope scope pick "$scope" "" "user|system"
	form_add cal OnCalendar text daily "hourly · daily · weekly · Mon..Fri 09:00 · *-*-* 03:17 · *:0/15"
	form_add when when text "now + 1 hour" "now + 2 hours · 22:30 · 10:00 tomorrow · 10:00 2027-03-01"
	form_add cmd command text
	form_add pers "catch up" yn y "run once after a missed time (Persistent=true)"
	form_add rnd "random delay" text "" "start up to this much later, like 5m (RandomizedDelaySec)"
	form_add onf "on failure" text "" "a unit to start when it fails, like notify-me.service (OnFailure)"
	form_run Continue tm_new_check at_live || {
		term_close "cancelled"
		return
	}
	if [[ $kind == once* ]]; then
		printf '  %s+ at %s%s\n    %s\n\n' "$GR" "$when" "$R" "$cmd"
		[[ -n $(ps -A -o comm= 2>/dev/null | grep -x '.*atd') || -d /run/systemd/system || ! -d /proc ]] ||
			printf '  %satd does not seem to run: the job would wait%s\n' "$YE" "$R"
		confirm_yes "  Add it? [y/N] " || {
			term_close "cancelled"
			return
		}
		if run_shown at_add "$when" "$cmd"; then term_close "at job added" "$GR"; else term_close "at did not take it" "$RE"; fi
		return
	fi
	if command -v systemd-analyze >/dev/null 2>&1; then
		systemd-analyze calendar "$cal" 2>&1 | sed 's/^/  /'
	fi
	OC=("OnCalendar=$cal")
	cl_word "$cmd"
	prog=$CW
	if [[ $prog != /* ]]; then
		prog=$(command -v "$CW" 2>/dev/null)
		[[ $prog == /* ]] && cmd="$prog${CR:+ $CR}"
	fi
	# Anything beyond a plain program + args goes through sh -c.
	case $cmd in *['|&;<>$`"%\*?~#()']* | *"'"*) sd_sh /bin/sh "$cmd" ;; *) SDC=$cmd ;; esac
	ct_tmp
	tm_files
	tm_linger
	if confirm_yes "  Install, enable and start it? [y/N] "; then
		if tm_install "$TMPF"; then term_close "$name.timer installed" "$GR"; else term_close "could not install $name" "$RE"; fi
	else term_close "cancelled"; fi
	rm -f -- "$TMPF" "$TMPF.service" "$TMPF.timer"
}

# --- A crontab job becomes a systemd timer ------------------------------------------
oc_list() { # 0/1 string low high -> OL: "*", or the values as 1,2,5..9
	local set=$1 lo=$2 hi=$3 v a out=""
	for ((v = lo; v <= hi; v++)); do [[ ${set:v:1} == 1 ]] || break; done
	((v > hi)) && OL="*" && return 0
	for ((v = lo; v <= hi; v++)); do
		[[ ${set:v:1} == 1 ]] || continue
		a=$v
		while ((v < hi)) && [[ ${set:v+1:1} == 1 ]]; do v=$((v + 1)); done
		if ((v > a + 1)); then out+=",$a..$v"; elif ((v > a)); then out+=",$a,$v"; else out+=",$a"; fi
	done
	OL=${out#,}
}

oc_from() { # cron expression [zone] -> OC, its [Timer] lines ; 1 when it is no valid expression
	local mi ho mo dom dow="" k tz=${2:+ $2}
	OC=()
	ce_parse "$1" || return 1
	if ((CE_REBOOT)); then
		OC=("OnBootSec=1min")
		return 0
	fi
	oc_list "$CE_MIN" 0 59 && mi=$OL
	oc_list "$CE_HOUR" 0 23 && ho=$OL
	oc_list "$CE_MON" 1 12 && mo=$OL
	oc_list "$CE_DOM" 1 31 && dom=$OL
	if [[ ${CE_DOW:0:7} != 1111111 ]]; then
		for ((k = 0; k < 7; k++)); do [[ ${CE_DOW:k:1} == 1 ]] && dow+="${dow:+,}${CE_DNAME[$k]}"; done
		dow+=" "
	fi
	if ((CE_DOMSTAR || CE_DOWSTAR)); then
		OC=("OnCalendar=$dow*-$mo-$dom $ho:$mi:00$tz")
	else # cron: either of the two is enough
		OC=("OnCalendar=$dow*-$mo-* $ho:$mi:00$tz" "OnCalendar=*-$mo-$dom $ho:$mi:00$tz")
	fi
}

tt_check() {
	tm_name_check && tm_opts_check
}

tt_next() { # -> TT_NEXT ("YYYY-MM-DD HH:MM") when the timer is on and has a next time ; 1 = not
	local l on=0
	TT_NEXT=""
	while IFS= read -r l; do
		case $l in
		ActiveState=active) on=1 ;;
		NextElapseUSecRealtime=*) [[ $l =~ ([0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9]{2}:[0-9]{2}) ]] && TT_NEXT=${BASH_REMATCH[1]} ;;
		esac
	done <<EOF
$(tm_ctl "$scope" show -p ActiveState -p NextElapseUSecRealtime "$name.timer" 2>/dev/null)
EOF
	((on)) && [[ -n $TT_NEXT || ${OC[0]} == OnBootSec* ]]
}

do_to_timer() { # m : the selected crontab job as a timer; the line is paused once the timer is on
	action_busy && return
	((SHEET == 0)) || {
		not_here m "m makes a systemd timer of a crontab job (sheet 01)"
		return
	}
	need_ct || return
	sel_gi || return
	env_sel && {
		not_here m "a setting line does not run"
		return
	}
	local i=$GI e k v p=/usr/bin:/bin sh=/bin/sh u=${CT_USER:-${USER:-root}} SD_SECRET=0 why="" t
	local name scope=user dir pers rnd onf ping="" own=""
	local -a OC=() SD_X=()
	if [[ $TM_BE != systemd ]]; then
		why="this needs systemd"
	elif [[ ${J_ST[$i]} != on ]]; then
		why="only an active job can be converted (t resumes, e fixes)"
	fi
	cron_split "${J_CMD[$i]}"
	[[ -z $CS_IN ]] || why="cron feeds this command text after the %: a timer cannot"
	[[ -z $why ]] || {
		toast "$why" "$YE"
		return
	}
	line_tz "${J_LN[$i]}"
	oc_from "${J_SCHED[$i]}" "$LTZ" || {
		toast "$CE_ERR" "$YE"
		return
	}
	[[ $EUID == 0 || -n $CT_USER ]] && scope=system
	term_open "Crontab job to timer"
	job_raw_line "$i"
	show_change "$JRL" ""
	name=${J_TAG[$i]}
	if [[ -z $name ]]; then
		cl_word "${J_CMD[$i]}"
		name=${CW##*/}
	fi
	name=${name//[^A-Za-z0-9_.-]/}
	form_new
	form_add name name text "${name:-job}" "letters, digits, - _ ."
	if [[ $EUID == 0 || -n $CT_USER ]]; then
		form_add scope scope pick system "a system timer that runs as $u" "system"
	else form_add scope scope pick user "user: your own; system: runs as $u, also when nobody is logged in" "user|system"; fi
	form_add pers "catch up" yn n "run once after a missed time (Persistent=true); cron does not"
	form_add rnd "random delay" text "" "start up to this much later, like 5m (RandomizedDelaySec)"
	form_add onf "on failure" text "" "a unit to start when it fails, like notify-me.service (OnFailure)"
	form_note "The old line is paused, not removed, and only once the timer is on."
	form_run Continue tt_check || {
		term_close "cancelled"
		return
	}
	[[ $scope == system ]] && SD_X+=("User=$u")
	SD_X+=("WorkingDirectory=~")
	for e in ${CT_ENV[@]+"${CT_ENV[@]}"}; do
		k=${e%%	*} v=${e#*	}
		((k < J_LN[i])) || continue
		case $v in
		PATH=*) p=${v#PATH=} ;;
		SHELL=*) sh=${v#SHELL=} ;;
		MAILTO=* | MAILFROM=* | CRON_TZ=* | RANDOM_DELAY=* | LOGNAME=* | USER=*) ;;
		*)
			env_mask "$v"
			[[ $EM == "${v#*=}" ]] || SD_SECRET=1
			sd_esc "$v"
			SD_X+=("Environment=\"$SDE\"")
			;;
		esac
	done
	sd_esc "$p"
	SD_X+=("Environment=\"PATH=$SDE\"")
	sd_sh "$sh" "$CS_CMD"
	wr_opt "${J_OPT[$i]}" tmo
	# cron leaves what a job started alone; a time limit has to end all of it.
	if [[ -n $WO ]]; then SD_X+=("TimeoutStartSec=$WO"); else SD_X+=("TimeoutStartSec=infinity" "KillMode=process"); fi
	wr_opt "${J_OPT[$i]}" ping
	if [[ -n $WO ]]; then
		k=$(command -v curl 2>/dev/null)
		ping=${J_REC[$i]}.ping
		# A copy of its own: removing the paused line also removes the job's files.
		[[ -n $CT_USER ]] || own="$JOBS_DIR/timer-$name.ping"
		sd_esc "${own:-$ping}"
		[[ -n $k ]] && SD_X+=("ExecStartPost=-$k -q -K \"$SDE\"")
	fi
	ct_tmp
	t=$TMPF
	tm_files
	printf '\n'
	[[ -n ${J_OPT[$i]} ]] && printf '  %sThe journal keeps its output and results (L on sheet 03); systemd never starts it twice at once.%s\n' "$DI" "$R"
	printf '  %sWhat it prints is not mailed any more.%s\n' "$DI" "$R"
	tm_linger
	if ! confirm_yes "  Install the timer, and pause the crontab line once it is on? [y/N] "; then
		rm -f -- "$t" "$t.service" "$t.timer"
		term_close "cancelled"
		return
	fi
	k=0
	if [[ -n $own ]] && gate "copy the ping address to $own"; then
		(umask 077 && cat -- "$ping" >"$own") || k=1
	fi
	((k)) || tm_install "$t" || k=1
	rm -f -- "$t" "$t.service" "$t.timer"
	[[ -z $GATE ]] || {
		term_close "nothing was changed"
		return
	}
	# On, and due when cron would have started it: then, and only then, the old line rests.
	why=""
	if ((k)) || ! tt_next; then
		why="the timer did not start"
	elif [[ -z $rnd && ${J_SCHED[$i]} != @reboot ]]; then
		now_refresh
		cl_zone "$LTZ"
		cl_sched_info "${J_SCHED[$i]}"
		cl_zone ""
		[[ ";$CI_NEXT;" == *";$TT_NEXT;"* ]] || why="its next run would be $TT_NEXT, cron's is ${CI_NEXT%%;*}"
	fi
	if [[ -n $why ]]; then
		tt_undo
		term_close "$why: timer taken back, the crontab line still runs" "$RE"
		return
	fi
	printf '  %s%s.timer is on%s, next run %s\n\n' "$GR" "$name" "$R" "${TT_NEXT:-at the next start}"
	show_change "$JRL" "#~ $JRL"
	ct_new_from set "${J_LN[$i]}" "#~ $JRL"
	ct_same || {
		tt_undo
		term_close "the crontab changed meanwhile: timer taken back" "$YE"
		return
	}
	ct_commit "$name.timer runs it now, the crontab line is paused" || tt_undo
	return 0
}

tt_undo() { # the timer just made goes again: two schedules for one job are worse than one
	gate "remove $dir/$name.timer" || return 1
	rm -f -- "$JOBS_DIR/timer-$name.ping"
	tm_ctl "$scope" disable --now "$name.timer" >/dev/null 2>&1
	w_root "$dir/$name.timer" rm -f -- "$dir/$name.timer"
	w_root "$dir/$name.service" rm -f -- "$dir/$name.service"
	tm_ctl "$scope" daemon-reload
}

# --- Task Scheduler (sheet 04) ---------------------------------------------------------
win_toggle() {
	local i=$1 n=${W_NAME[$1]}
	if [[ ${W_STATE[$i]} == Disabled ]]; then
		quick "enabling ${n##*\\}…" "${n##*\\} enabled" wt /Change /TN "$n" /ENABLE
	else
		quick "disabling ${n##*\\}…" "${n##*\\} disabled" wt /Change /TN "$n" /DISABLE
	fi
}

win_remove() {
	local i=$1 n=${W_NAME[$1]}
	((W_SYS[i])) && {
		toast "Windows system tasks are not deleted here — t disables one" "$YE"
		return
	}
	term_open "Delete task — $n"
	printf '  runs: %s\n  trigger: %s\n\n' "${W_RUN[$i]}" "${W_SCHED[$i]}"
	confirm_yes "  Delete this task? [y/N] " || {
		term_close "delete cancelled"
		return
	}
	if run_shown wt /Delete /F /TN "$n"; then term_close "${n##*\\} deleted" "$GR"; else term_close "could not delete ${n##*\\}" "$RE"; fi
}

win_change_check() {
	[[ -z $st || $st =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] && return 0
	form_bad st "\"$st\" is not a time (HH:MM)"
	return 1
}

win_change() {
	sel_gi || return
	local i=$GI n=${W_NAME[$GI]} tr st
	local -a args=(/Change /TN "$n")
	term_open "Change task — $n"
	form_new
	form_note "Tasks of other accounts may ask for a password."
	form_add tr command text "${W_RUN[$i]}"
	form_add st "start time" text "" "HH:MM, empty keeps the current one"
	form_run Change win_change_check || {
		term_close "unchanged"
		return
	}
	[[ -n $tr && $tr != "${W_RUN[$i]}" ]] && args+=(/TR "$tr")
	[[ -n $st ]] && args+=(/ST "$st")
	if ((${#args[@]} == 3)); then
		term_close "unchanged"
		return
	fi
	printf '\n'
	# schtasks /Change asks for the account password. An "Interactive only"
	# task runs with the logged-on user's token and needs none: /IT keeps it
	# interactive and the prompt gets an empty answer.
	if [[ ${W_LOGON[$i]:-} == "Interactive only" ]]; then
		args+=(/IT)
		printf '  %sinteractive-only task: no password needed%s\n' "$DI" "$R"
		if run_shown wt "${args[@]}" </dev/null; then term_close "${n##*\\} changed" "$GR"; else term_close "could not change ${n##*\\}" "$RE"; fi
		return
	fi
	if run_shown wt "${args[@]}"; then term_close "${n##*\\} changed" "$GR"; else term_close "could not change ${n##*\\}" "$RE"; fi
}

win_bash() { # -> WB, Git's bash.exe as a Windows path
	local root
	root=$(cygpath -m / 2>/dev/null)
	WB="${root%/}/bin/bash.exe"
	[[ -f $WB ]] || WB=$BASH
	WB=$(cygpath -w "$WB" 2>/dev/null || printf '%s' "$WB")
}

win_new_live() {
	local f
	for f in wm wh wd wo wt; do form_off "$f" 1; done
	case $c in
	"every N minutes") form_off wm 0 ;;
	"every N hours") form_off wh 0 ;;
	daily) form_off wt 0 ;;
	weekly) form_off wd 0 && form_off wt 0 ;;
	monthly) form_off wo 0 && form_off wt 0 ;;
	esac
}

win_new_check() { # -> name with its leading backslash, sc (the schedule arguments)
	local hh re='^(MON|TUE|WED|THU|FRI|SAT|SUN)(,(MON|TUE|WED|THU|FRI|SAT|SUN))*$'
	[[ -n $name && $name != *[\"\<\>\|]* ]] || {
		form_bad name "a name without \" < > |"
		return 1
	}
	[[ $name == \\* ]] || name="\\$name"
	[[ -n $cmd ]] || {
		form_bad cmd "a command is needed"
		return 1
	}
	case $c in daily | weekly | monthly)
		[[ $wt =~ ^([01]?[0-9]|2[0-3]):([0-5][0-9])$ ]] || {
			form_bad wt "\"$wt\" is not a time (HH:MM)"
			return 1
		}
		printf -v hh '%02d:%02d' "$((10#${BASH_REMATCH[1]}))" "$((10#${BASH_REMATCH[2]}))"
		;;
	esac
	case $c in
	"every N minutes")
		[[ $wm =~ ^[0-9]{1,4}$ ]] && ((10#$wm >= 1 && 10#$wm <= 1439)) || {
			form_bad wm "a number from 1 to 1439"
			return 1
		}
		sc=(/SC MINUTE /MO "$((10#$wm))")
		;;
	"every N hours")
		[[ $wh =~ ^[0-9]{1,2}$ ]] && ((10#$wh >= 1 && 10#$wh <= 23)) || {
			form_bad wh "a number from 1 to 23"
			return 1
		}
		sc=(/SC HOURLY /MO "$((10#$wh))")
		;;
	daily) sc=(/SC DAILY /ST "$hh") ;;
	weekly)
		shopt -s nocasematch
		[[ $wd =~ $re ]]
		local ok=$?
		shopt -u nocasematch
		((ok == 0)) || {
			form_bad wd "day names separated by commas: MON,WED,FRI"
			return 1
		}
		sc=(/SC WEEKLY /D "$wd" /ST "$hh")
		;;
	monthly)
		[[ $wo =~ ^[0-9]{1,2}$ ]] && ((10#$wo >= 1 && 10#$wo <= 31)) || {
			form_bad wo "a day from 1 to 31"
			return 1
		}
		sc=(/SC MONTHLY /D "$((10#$wo))" /ST "$hh")
		;;
	*) sc=(/SC ONLOGON) ;;
	esac
	if wt /Query /TN "$name" >/dev/null 2>&1; then
		form_bad name "$name exists — e changes it"
		return 1
	fi
	return 0
}

win_new() {
	((WIN)) || {
		toast "Task Scheduler is Windows only" "$YE"
		return
	}
	local name kind cmd tr c wm wh wd wo wt
	local -a sc=()
	term_open "New scheduled task"
	form_new
	form_add name "task name" text "" "a \\Folder\\Name path is fine"
	form_add kind runs pick "Git Bash command" "" "Git Bash command|program"
	form_add cmd command text
	form_add c schedule pick daily "" "every N minutes|every N hours|daily|weekly|monthly|at logon"
	form_add wm minutes text 15 "1-1439"
	form_add wh hours text 1 "1-23"
	form_add wd days text MON,TUE,WED,THU,FRI "MON,TUE,WED,THU,FRI,SAT,SUN"
	form_add wo "day of month" text 1 "1-31"
	form_add wt at text 09:00 "HH:MM"
	form_run Continue win_new_check win_new_live || {
		term_close "cancelled"
		return
	}
	if [[ $kind == program ]]; then
		tr=$cmd
	else
		win_bash
		tr="\"$WB\" -lc \"${cmd//\"/\\\"}\""
	fi
	cmd_label wt /Create /TN "$name" /TR "$tr" "${sc[@]}"
	printf '  %s\n\n' "$SHOWN"
	confirm_yes "  Create it? [y/N] " || {
		term_close "cancelled"
		return
	}
	if run_shown wt /Create /TN "$name" /TR "$tr" "${sc[@]}"; then term_close "${name##*\\} created" "$GR"; else term_close "could not create ${name##*\\}" "$RE"; fi
}

activate() { # Enter / o / second click
	if ! sel_gi; then
		case $SHEET in
		0) [[ $CT_STATE == ok ]] && ct_new_job && return ;;
		2) { [[ $TM_BE == systemd ]] || ((AT_OK)); } && tm_new && return ;;
		3) ((WIN)) && win_new && return ;;
		esac
		start_scan "refreshed"
		return
	fi
	case $SHEET in
	0) do_edit ;;
	*) do_view ;;
	esac
}

handle_ev() {
	EV="${1:-$EV}"
	sheet_ev
	case $? in
	0) return 0 ;;
	1) return 1 ;;
	esac
	case "$EV" in
	KEY:i) do_new ;;
	KEY:e) do_edit ;;
	KEY:E) do_raw ;;
	KEY:t) do_toggle ;;
	KEY:d) do_remove ;;
	KEY:C) do_dup ;;
	KEY:H) do_record ;;
	KEY:V) do_env ;;
	KEY:W) do_cal ;;
	KEY:S) do_user ;;
	KEY:m) do_to_timer ;;
	KEY:R) do_run ;;
	KEY:L) do_log ;;
	KEY:v) do_view ;;
	KEY:N) do_next ;;
	KEY:U) do_restore ;;
	KEY:p)
		if ((SHEET == 3)); then
			SHOW_MS=$((1 - SHOW_MS))
			build_list
			if ((SHOW_MS)); then toast "showing Windows system tasks too"; else toast "your tasks only"; fi
		else
			not_here p "p shows Windows system tasks (sheet 04)"
		fi
		;;
	KEY:r)
		action_busy || {
			toast "" ""
			start_scan "refreshed"
		}
		;;
	esac
	return 0
}

# --- Non-interactive tables (work without lib/tui.sh) ---------------------------
plain_cut() { # text width -> PC, cut with "~"
	PC=$1
	((${#PC} > $2)) && PC="${PC:0:$(($2 - 1))}~"
}

cli_verb() { # verb job : (act_cli, lib/tui.sh) ; the names --check uses
	local v=$1 n=$2 i gi=-1 sh=0 hits=0 on=0 bad=0
	scan_apply <<EOF
$(scan_job)
EOF
	for ((i = 0; i < ${#J_LN[@]}; i++)); do
		[[ $n == "line $((J_LN[i] + 1))" || (-n ${J_TAG[$i]} && $n == "${J_TAG[$i]}") ]] || continue
		gi=$i hits=$((hits + 1))
		case ${J_ST[$i]} in on) on=1 ;; bad) bad=1 ;; esac
	done
	for ((i = 0; i < ${#T_UNIT[@]}; i++)); do
		[[ $n == "${T_UNIT[$i]}" || $n == "${T_UNIT[$i]%.timer}" ]] || continue
		sh=2 gi=$i hits=$((hits + 1))
		[[ ${T_ST[$i]} == active ]] && on=1
	done
	for ((i = 0; i < ${#W_NAME[@]}; i++)); do
		[[ $n == "${W_NAME[$i]}" || "\\$n" == "${W_NAME[$i]}" ]] || continue
		sh=3 gi=$i hits=$((hits + 1))
		[[ ${W_STATE[$i]} == Disabled ]] || on=1
	done
	SHEET=$sh SHOW_MS=1
	build_list
	if ((hits > 1)); then
		cli_bad "$hits jobs are named \"$n\": use the tool"
	elif ((gi < 0)) || ! cli_sel "$gi"; then
		cli_bad "no job named \"$n\" (a tag, \"line N\", a timer or a task; see --list)"
	elif ((bad)); then
		cli_bad "$n is not a valid crontab line: edit it in the tool"
	elif [[ $v == run ]]; then
		do_run
	elif [[ $v == pause ]] && ((! on)); then
		cli_same "$n is already paused"
	elif [[ $v == resume ]] && ((on)); then
		cli_same "$n is not paused"
	else do_toggle; fi
}

tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local i n
	if [[ -z ${_CHECK_LIB_LOADED:-} ]]; then
		printf 'cron: --check needs lib/check.sh from the toolbox\n' >&2
		return 3
	fi
	ck_begin cron "$@" || return "$CK_RC"
	scan_apply <<EOF
$(scan_job)
EOF
	case $CT_STATE in denied) ck_add unknown crontab "${CT_MSG:-cannot be read}" ;; esac
	if [[ $CROND == stopped ]] && ((${#J_LN[@]} + ${#S_FILE[@]})); then
		ck_add crit daemon "the cron daemon is stopped: no job runs"
	elif [[ -n $CROND ]]; then
		ck_add ok daemon "$CROND"
	fi
	for ((i = 0; i < ${#J_LN[@]}; i++)); do
		n=${J_TAG[$i]:-line $((J_LN[i] + 1))}
		if [[ ${J_ST[$i]} == on ]]; then
			case ${J_RC[$i]} in
			failed | late)
				ck_add crit "$n" "the last run failed: ${J_RUN[$i]}"
				continue
				;;
			esac
			if ((J_MISS[i])); then
				ck_add warn "$n" "missed ${J_MISS[$i]} run(s), the last one due ${J_MAT[$i]}"
				continue
			elif [[ ${J_RC[$i]} == lost ]]; then
				ck_add warn "$n" "${J_RUN[$i]}"
				continue
			fi
		fi
		[[ ${J_ST[$i]} == on && ${J_CODE[$i]} == [yr] ]] && ck_add warn "$n" "${J_WARN[$i]:-${J_CMD[$i]}}" && continue
		ck_add ok "$n" "${J_ST[$i]}"
	done
	for ((i = 0; i < ${#T_UNIT[@]}; i++)); do
		if [[ ${T_ST[$i]} == failed ]]; then ck_add crit "${T_UNIT[$i]}" "the timer failed"; elif [[ ${T_SCOPE[$i]} != launchd && -n ${T_RES[$i]} && ${T_RES[$i]} != success ]]; then
			ck_add crit "${T_UNIT[$i]}" "the last run failed (${T_RES[$i]})"
		else ck_add ok "${T_UNIT[$i]}" "${T_ST[$i]}"; fi
	done
	for ((i = 0; i < ${#W_NAME[@]}; i++)); do
		((W_SYS[i])) && ! { ((${#CK_ONLY[@]})) && ck_want "${W_NAME[$i]}"; } && continue # Microsoft's own: by name only
		if [[ ${W_STATE[$i]} != Disabled ]] && ! win_ok_res "${W_RES[$i]}"; then
			win_res_text "${W_RES[$i]}"
			ck_add warn "${W_NAME[$i]}" "last result: $WRT"
		else
			ck_add ok "${W_NAME[$i]}" "${W_STATUS[$i]}"
		fi
	done
	ck_end
}

print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i w
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'cron: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	scan_apply <<EOF
$(scan_job)
EOF
	js_open cron
	js_val crontab "$CT_STATE" message "$CT_MSG" daemon "$CROND"
	js_table crontab_jobs
	for ((i = 0; i < ${#J_LN[@]}; i++)); do
		w=0
		[[ ${J_CODE[$i]} == y ]] && w=1
		js_row line# "$((J_LN[i] + 1))" state "${J_ST[$i]}" warning? "$w" \
			schedule "${J_SCHED[$i]}" next "${J_NEXT[$i]%%;*}" command "${J_CMD[$i]}" tag "${J_TAG[$i]}" \
			last_run "${J_RC[$i]}" last_end# "${J_END[$i]}" last_seconds# "${J_TOOK[$i]}" missed# "${J_MISS[$i]}" \
			wrapped "${J_OPT[$i]#* }"
	done
	js_table system_jobs
	for ((i = 0; i < ${#S_FILE[@]}; i++)); do
		js_row kind "${S_KIND[$i]}" file "${S_FILE[$i]}" state "${S_ST[$i]}" user "${S_USER[$i]}" \
			schedule "${S_SCHED[$i]}" next "${S_NEXT[$i]%%;*}" command "${S_CMD[$i]}"
	done
	js_table timers
	for ((i = 0; i < ${#T_UNIT[@]}; i++)); do
		js_row unit "${T_UNIT[$i]}" state "${T_ST[$i]}" scope "${T_SCOPE[$i]}" next "${T_NEXT[$i]}" schedule "${T_CAL[$i]}"
	done
	js_table windows_tasks
	for ((i = 0; i < ${#W_NAME[@]}; i++)); do
		js_row name "${W_NAME[$i]}" state "${W_STATE[$i]}" status "${W_STATUS[$i]}" next "${W_NEXT[$i]}" \
			trigger "${W_SCHED[$i]}" system? "$((W_SYS[i] ? 1 : 0))"
	done
	js_close
}

print_plain() {
	local i st nx n=0
	scan_apply <<EOF
$(scan_job)
EOF
	printf '\n  %s %s\n' "CRON MANAGER" "$TOOLBOX_VERSION"
	((CE_OK)) || printf '  (lib/sched.sh not found: schedules as written, no next runs)\n'
	case $CT_STATE in
	ok) printf '  crontab of %s · cron daemon %s\n' "${USER:-you}" "${CROND:-unknown}" ;;
	win) printf '  Windows: no crontab (Task Scheduler below)\n' ;;
	denied) printf '  crontab refused: %s\n' "$CT_MSG" ;;
	*) printf '  crontab is not installed\n' ;;
	esac

	printf '\n  CRONTAB (%s)\n' "${#J_LN[@]}"
	printf '  %-7s %-16s %-6s %-22s %s\n' STATE NEXT EVERY SCHEDULE COMMAND
	for ((i = 0; i < ${#J_LN[@]}; i++)); do
		nx=${J_NEXT[$i]%%;*}
		[[ ${J_SCHED[$i]} == @reboot ]] && nx="at boot"
		plain_cut "${J_SCHED[$i]}" 22
		st=${J_ST[$i]}
		[[ ${J_CODE[$i]} == y && $st == on ]] && st="on!"
		printf '  %-7s %-16s %-6s %-22s %s\n' "$st" "${nx:--}" "${J_FREQ[$i]:--}" "$PC" "${J_CMD[$i]}${J_TAG[$i]:+  # ${J_TAG[$i]}}"
	done

	if ((${#S_FILE[@]})); then
		printf '\n  SYSTEM (%s)\n' "${#S_FILE[@]}"
		printf '  %-7s %-16s %-6s %-8s %-22s %s\n' STATE NEXT EVERY USER SCHEDULE COMMAND/FILE
		for ((i = 0; i < ${#S_FILE[@]}; i++)); do
			nx=${S_NEXT[$i]%%;*}
			plain_cut "${S_SCHED[$i]:--}" 22
			if [[ ${S_KIND[$i]} == line ]]; then st=${S_CMD[$i]}; else st=${S_FILE[$i]}; fi
			[[ ${S_KIND[$i]} == file ]] && st="${S_FILE[$i]}: ${S_CMD[$i]}"
			printf '  %-7s %-16s %-6s %-8s %-22s %s\n' "${S_ST[$i]}" "${nx:--}" "${S_FREQ[$i]:--}" "${S_USER[$i]:--}" "$PC" "$st"
		done
	fi

	if ((${#T_UNIT[@]})); then
		printf '\n  TIMERS (%s, %s)\n' "${#T_UNIT[@]}" "$TM_BE"
		printf '  %-9s %-7s %-17s %-30s %s\n' STATE SCOPE NEXT TIMER SCHEDULE
		for ((i = 0; i < ${#T_UNIT[@]}; i++)); do
			printf '  %-9s %-7s %-17s %-30s %s\n' "${T_ST[$i]}" "${T_SCOPE[$i]}" "${T_NEXT[$i]:--}" "${T_UNIT[$i]}" "${T_CAL[$i]:--}"
		done
	fi

	if ((WIN)); then
		for ((i = 0; i < ${#W_NAME[@]}; i++)); do ((W_SYS[i])) || n=$((n + 1)); done
		printf '\n  TASK SCHEDULER (%s of yours, %s in all)\n' "$n" "${#W_NAME[@]}"
		printf '  %-9s %-24s %-14s %s\n' STATE NEXT TRIGGER TASK
		for ((i = 0; i < ${#W_NAME[@]}; i++)); do
			((W_SYS[i])) && continue
			st=${W_STATUS[$i]}
			[[ ${W_STATE[$i]} == Disabled ]] && st=Disabled
			plain_cut "${W_SCHED[$i]}" 14
			printf '  %-9s %-24s %-14s %s\n' "$st" "${W_NEXT[$i]:--}" "$PC" "${W_NAME[$i]}"
		done
	fi
	printf '\n  %s\n\n' "Run ./cli.sh cron in a terminal for the interactive UI."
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
	if declare -F cli_help >/dev/null; then cli_help; fi
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'cron: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'cron: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'cron: ./cli.sh cron --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="CRON MANAGER"
	TUI_DWG="CRN-010"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	pick_sudo
	on_win && SHEET=3 # Windows has Task Scheduler, not crontab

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
	--check)
		shift
		tool_check "$@"
		exit $?
		;;
	-l | --list | --json)
		if [[ $1 == --json || ${2:-} == --json ]]; then print_json; else print_plain; fi
		exit $?
		;;
	"") ;;
	*)
		if [[ -n ${_TUI_LIB_LOADED:-} ]]; then
			act_cli cron "$@"
			exit $?
		fi
		printf 'cron: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
