#!/usr/bin/env bash
# ============================================================================
#  CRON MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Scheduled jobs: your crontab, system cron, timers and Task Scheduler.
#  Sheets 01 crontab  02 system  03 timers (systemd/launchd)  04 windows
#  Keys   ↑↓ / j k  move     ←→ / Tab / h l  switch sheet     1–4  a sheet
#         Enter  edit a job · view a system job, timer or task
#         i new job / timer / task (presets, next runs shown)  e edit
#         E edit the whole crontab  t pause/resume  d remove  C duplicate
#         x run now (cron-like env)  L log  v view  N next-run calculator
#         U restore a crontab backup  p show Microsoft tasks (Windows)
#         r refresh  / find  ? help  s settings  q quit
#         from the toolbox: q / b back,  Q / Ctrl-C quit all
#  Mouse  click row = select · click again = Enter · wheel = scroll
#         click a sheet tab = switch
#  Flags  -l / --list   plain tables of every sheet (also without a TTY)
#         -h / --help   this text
#  Env    CRON_ETC (default /etc), CRON_TOOL_STATE (backups and job logs)
#  Needs  crontab (Linux/macOS) or schtasks (Windows); systemctl for timers
#  Config settings.conf next to this script (saved by s)
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Cron Manager needs bash."
	exit 1
}

SELF="${BASH_SOURCE[0]}"
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)
SETTINGS_FILE="${SCRIPT_DIR}/settings.conf"

# Shared TUI runtime, resolved from this script (never $PWD). A lone copy of
# this folder still prints its tables with --list: the cron evaluator and
# parsers below are tool-local and need no library.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"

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
BACKUP_KEEP=10
US=$'\x1f' # field separator of the scan lines (commands contain |)

# What the scan found (scan_apply)
NOW_YMDHM="" # "2026 12 02 14 37"
NOW_MIN=0
CT_STATE=pending # pending | ok | none | denied | win
CT_MSG=""
CROND="" # running | stopped | "" (unknown / not applicable)
TM_BE="" # systemd | launchd | ""
WIN=0    # Task Scheduler available
CT_RAW=() # the user crontab, line by line (writes start from this)
CT_ENV=() # "line<TAB>NAME=value" for every environment line
J_LN=() J_ST=() J_KIND=() J_SCHED=() J_CMD=() J_TAG=() J_DESC=() J_WORDS=()
J_NEXT=() J_FREQ=() J_WARN=() J_CODE=() J_LOG=()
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

on_win() { case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac; return 1; }
on_mac() { case ${OSTYPE:-} in darwin*) return 0 ;; esac; return 1; }

# --- Cron expressions (pure bash, no forks; also used by --list) -------------
# ce_parse EXPR     -> CE_MIN CE_HOUR CE_DOM CE_MON CE_DOW (0/1 strings indexed
#                      by value), CE_DOMSTAR / CE_DOWSTAR, CE_REBOOT, CE_ERR
# ce_next Y M D h m -> CE_Y CE_MO CE_D CE_H CE_MI: the first run after that
#                      minute (local time; 1 when none within 8 years)
# ce_runs EXPR N "Y M D h m" -> CE_RUNS ("YYYY-MM-DD HH:MM" each)
# ce_words EXPR     -> CE_WORDS, the schedule in plain words
# ce_freq           -> CE_FREQ, the gap between CE_RUNS[0] and [1] ("15m", "1d")
CE_ERR="" CE_REBOOT=0 CE_DOMSTAR=1 CE_DOWSTAR=1 CE_SET="" CE_N=0 CE_DAYS=0
CE_MIN="" CE_HOUR="" CE_DOM="" CE_MON="" CE_DOW="" CE_WORDS="" CE_FREQ=""
CE_Y=0 CE_MO=0 CE_D=0 CE_H=0 CE_MI=0
CE_RUNS=()
CE_DNAME=(Sun Mon Tue Wed Thu Fri Sat Sun)
CE_MNAME=("" Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)

ce_days() { # y m d -> CE_DAYS since 1970-01-01 (days-from-civil)
	local y=$1 m=$((10#$2)) d=$((10#$3)) era yoe doy doe
	((m <= 2)) && y=$((y - 1))
	era=$(((y >= 0 ? y : y - 399) / 400))
	yoe=$((y - era * 400))
	doy=$(((153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1))
	doe=$((yoe * 365 + yoe / 4 - yoe / 100 + doy))
	CE_DAYS=$((era * 146097 + doe - 719468))
}

ce_dim() { # y m -> CE_N, days in that month
	case $2 in
	2) if (($1 % 4 == 0 && ($1 % 100 != 0 || $1 % 400 == 0))); then CE_N=29; else CE_N=28; fi ;;
	4 | 6 | 9 | 11) CE_N=30 ;;
	*) CE_N=31 ;;
	esac
}

ce_num() { # token kind(min|hour|dom|mon|dow) -> CE_N ; 1 when not a value
	local t=$1
	if [[ $t =~ ^[0-9]+$ ]]; then
		CE_N=$((10#$t))
		return 0
	fi
	case $2 in
	mon)
		case $t in
		[Jj][Aa][Nn]) CE_N=1 ;; [Ff][Ee][Bb]) CE_N=2 ;; [Mm][Aa][Rr]) CE_N=3 ;;
		[Aa][Pp][Rr]) CE_N=4 ;; [Mm][Aa][Yy]) CE_N=5 ;; [Jj][Uu][Nn]) CE_N=6 ;;
		[Jj][Uu][Ll]) CE_N=7 ;; [Aa][Uu][Gg]) CE_N=8 ;; [Ss][Ee][Pp]) CE_N=9 ;;
		[Oo][Cc][Tt]) CE_N=10 ;; [Nn][Oo][Vv]) CE_N=11 ;; [Dd][Ee][Cc]) CE_N=12 ;;
		*) return 1 ;;
		esac
		;;
	dow)
		case $t in
		[Ss][Uu][Nn]) CE_N=0 ;; [Mm][Oo][Nn]) CE_N=1 ;; [Tt][Uu][Ee]) CE_N=2 ;;
		[Ww][Ee][Dd]) CE_N=3 ;; [Tt][Hh][Uu]) CE_N=4 ;; [Ff][Rr][Ii]) CE_N=5 ;;
		[Ss][Aa][Tt]) CE_N=6 ;;
		*) return 1 ;;
		esac
		;;
	*) return 1 ;;
	esac
}

ce_field() { # text kind min max -> CE_SET (index = value), CE_STAR ; 1 + CE_ERR
	local txt=$1 kind=$2 lo=$3 hi=$4 item base step a b v set="" i
	for ((i = 0; i <= hi; i++)); do set+=0; done
	CE_STAR=0
	[[ $txt == \** ]] && CE_STAR=1
	[[ -n $txt ]] || {
		CE_ERR="empty $kind field"
		return 1
	}
	while [[ -n $txt ]]; do
		item=${txt%%,*}
		if [[ $item == "$txt" ]]; then txt=""; else txt=${txt#*,}; fi
		[[ -n $item ]] || {
			CE_ERR="empty item in the $kind field"
			return 1
		}
		step=1
		base=$item
		if [[ $item == */* ]]; then
			base=${item%%/*}
			step=${item#*/}
			[[ $step =~ ^[0-9]+$ ]] && ((10#$step > 0)) || {
				CE_ERR="bad step \"/$step\" in the $kind field"
				return 1
			}
			step=$((10#$step))
		fi
		if [[ $base == "*" ]]; then
			a=$lo b=$hi
		elif [[ $base == *-* ]]; then
			ce_num "${base%%-*}" "$kind" || {
				CE_ERR="\"${base%%-*}\" is not a $kind value"
				return 1
			}
			a=$CE_N
			ce_num "${base#*-}" "$kind" || {
				CE_ERR="\"${base#*-}\" is not a $kind value"
				return 1
			}
			b=$CE_N
		else
			ce_num "$base" "$kind" || {
				CE_ERR="\"$base\" is not a $kind value"
				return 1
			}
			a=$CE_N b=$CE_N
			# "5/15" means 5-max/15 (Vixie cron)
			[[ $item == */* ]] && b=$hi
		fi
		if ((a < lo || b > hi || a > b)); then
			CE_ERR="$kind value out of range ($base; allowed $lo-$hi)"
			return 1
		fi
		for ((v = a; v <= b; v += step)); do
			set="${set:0:v}1${set:v+1}"
		done
	done
	CE_SET=$set
}

ce_parse() { # expr -> CE_* ; 1 + CE_ERR when invalid
	local e=$1 f1 f2 f3 f4 f5 extra
	CE_ERR="" CE_REBOOT=0
	case $e in
	@yearly | @annually) e="0 0 1 1 *" ;;
	@monthly) e="0 0 1 * *" ;;
	@weekly) e="0 0 * * 0" ;;
	@daily | @midnight) e="0 0 * * *" ;;
	@hourly) e="0 * * * *" ;;
	@reboot)
		CE_REBOOT=1
		return 0
		;;
	@*)
		CE_ERR="unknown keyword $e"
		return 1
		;;
	esac
	set -f
	# shellcheck disable=SC2086
	read -r f1 f2 f3 f4 f5 extra <<<"$e"
	set +f
	if [[ -z $f5 || -n $extra ]]; then
		CE_ERR="needs 5 fields: minute hour day-of-month month weekday"
		return 1
	fi
	ce_field "$f1" minute 0 59 || return 1
	CE_MIN=$CE_SET
	ce_field "$f2" hour 0 23 || return 1
	CE_HOUR=$CE_SET
	ce_field "$f3" dom 1 31 || return 1
	CE_DOM=$CE_SET
	CE_DOMSTAR=$CE_STAR
	ce_field "$f4" mon 1 12 || return 1
	CE_MON=$CE_SET
	ce_field "$f5" dow 0 7 || return 1
	CE_DOW=$CE_SET
	CE_DOWSTAR=$CE_STAR
	# 7 is Sunday too
	[[ ${CE_DOW:7:1} == 1 ]] && CE_DOW="1${CE_DOW:1}"
	return 0
}

ce_dayok() { # dom dow -> 0 when the day matches (Vixie: OR when both restricted)
	local a=${CE_DOM:$1:1} b=${CE_DOW:$2:1}
	if ((CE_DOMSTAR || CE_DOWSTAR)); then
		[[ $a == 1 && $b == 1 ]]
	else
		[[ $a == 1 || $b == 1 ]]
	fi
}

ce_next() { # Y M D h m -> CE_Y CE_MO CE_D CE_H CE_MI (strictly after) ; 1 = none
	local y=$1 mo=$((10#$2)) d=$((10#$3)) h=$((10#$4)) mi=$((10#$5)) dow n hh mm first=1 sh sm
	((CE_REBOOT)) && return 1
	mi=$((mi + 1))
	if ((mi > 59)); then
		mi=0
		h=$((h + 1))
	fi
	if ((h > 23)); then
		h=0 mi=0
		d=$((d + 1))
		ce_dim "$y" "$mo"
		if ((d > CE_N)); then
			d=1
			mo=$((mo + 1))
			((mo > 12)) && mo=1 && y=$((y + 1))
		fi
	fi
	ce_days "$y" "$mo" "$d"
	dow=$(((CE_DAYS % 7 + 11) % 7))
	for ((n = 0; n < 3000; n++)); do
		if [[ ${CE_MON:mo:1} != 1 ]]; then
			# jump to the 1st of the next month
			d=1 first=0
			mo=$((mo + 1))
			((mo > 12)) && mo=1 && y=$((y + 1))
			ce_days "$y" "$mo" 1
			dow=$(((CE_DAYS % 7 + 11) % 7))
			continue
		fi
		if ce_dayok "$d" "$dow"; then
			sh=0 sm=0
			((first)) && sh=$h
			for ((hh = sh; hh < 24; hh++)); do
				[[ ${CE_HOUR:hh:1} == 1 ]] || continue
				sm=0
				((first && hh == h)) && sm=$mi
				for ((mm = sm; mm < 60; mm++)); do
					if [[ ${CE_MIN:mm:1} == 1 ]]; then
						CE_Y=$y CE_MO=$mo CE_D=$d CE_H=$hh CE_MI=$mm
						return 0
					fi
				done
			done
		fi
		first=0
		d=$((d + 1))
		dow=$(((dow + 1) % 7))
		ce_dim "$y" "$mo"
		if ((d > CE_N)); then
			d=1
			mo=$((mo + 1))
			((mo > 12)) && mo=1 && y=$((y + 1))
		fi
	done
	return 1
}

ce_runs() { # expr count "Y M D h m" -> CE_RUNS ; 1 when invalid / none
	local y mo d h mi k
	CE_RUNS=()
	ce_parse "$1" || return 1
	((CE_REBOOT)) && return 0
	read -r y mo d h mi <<<"$3"
	for ((k = 0; k < $2; k++)); do
		ce_next "$y" "$mo" "$d" "$h" "$mi" || break
		y=$CE_Y mo=$CE_MO d=$CE_D h=$CE_H mi=$CE_MI
		printf -v CE_ST '%04d-%02d-%02d %02d:%02d' "$y" "$mo" "$d" "$h" "$mi"
		CE_RUNS+=("$CE_ST")
	done
	((${#CE_RUNS[@]})) || {
		CE_ERR="never runs (no such date)"
		return 1
	}
}

ce_mins() { # "YYYY-MM-DD HH:MM" -> CE_N, minutes since 1970
	local s=$1
	ce_days "${s:0:4}" "${s:5:2}" "${s:8:2}"
	CE_N=$((CE_DAYS * 1440 + 10#${s:11:2} * 60 + 10#${s:14:2}))
}

ce_freq() { # CE_RUNS -> CE_FREQ, the gap between the first two runs
	local a g
	CE_FREQ=""
	((${#CE_RUNS[@]} >= 2)) || return 0
	ce_mins "${CE_RUNS[0]}"
	a=$CE_N
	ce_mins "${CE_RUNS[1]}"
	g=$((CE_N - a))
	if ((g < 60)); then
		CE_FREQ="${g}m"
	elif ((g < 1440)); then
		if ((g % 60)); then CE_FREQ="$((g / 60))h$((g % 60))"; else CE_FREQ="$((g / 60))h"; fi
	elif ((g == 10080)); then
		CE_FREQ="1w"
	elif ((g >= 40320 && g <= 44640)); then
		CE_FREQ="1mo"
	elif ((g >= 525600 && g <= 527040)); then
		CE_FREQ="1y"
	else
		CE_FREQ="$((g / 1440))d"
	fi
}

ce_rel() { # "YYYY-MM-DD HH:MM" now-minutes -> CE_REL ("in 3h 12m")
	local g
	ce_mins "$1"
	g=$((CE_N - $2))
	if ((g < 0)); then
		CE_REL="due"
	elif ((g < 60)); then
		CE_REL="in ${g}m"
	elif ((g < 1440)); then
		CE_REL="in $((g / 60))h $((g % 60))m"
	else
		CE_REL="in $((g / 1440))d $((g % 1440 / 60))h"
	fi
}

ce_list_words() { # field kind -> CE_LW ("Mon-Fri", "Jan, Jul", "1,15")
	local f=$1 item out="" a b
	while [[ -n $f ]]; do
		item=${f%%,*}
		if [[ $item == "$f" ]]; then f=""; else f=${f#*,}; fi
		if [[ $item == */* ]]; then
			out+="${out:+, }$item"
			continue
		fi
		a=${item%%-*} b=${item#*-}
		if [[ $2 == dow || $2 == mon ]]; then
			if ce_num "$a" "$2"; then
				if [[ $2 == dow ]]; then a=${CE_DNAME[$CE_N]}; else a=${CE_MNAME[$CE_N]}; fi
			fi
			if [[ $item == *-* ]] && ce_num "$b" "$2"; then
				if [[ $2 == dow ]]; then b=${CE_DNAME[$CE_N]}; else b=${CE_MNAME[$CE_N]}; fi
			fi
		fi
		if [[ $item == *-* ]]; then out+="${out:+, }$a-$b"; else out+="${out:+, }$a"; fi
	done
	CE_LW=$out
}

ce_words() { # expr -> CE_WORDS
	local e=$1 f1 f2 f3 f4 f5 t="" day="" h
	case $e in
	@reboot) CE_WORDS="at every boot" && return ;;
	@yearly | @annually) CE_WORDS="every year on 1 Jan at 00:00" && return ;;
	@monthly) CE_WORDS="every month on day 1 at 00:00" && return ;;
	@weekly) CE_WORDS="every Sunday at 00:00" && return ;;
	@daily | @midnight) CE_WORDS="every day at 00:00" && return ;;
	@hourly) CE_WORDS="every hour at :00" && return ;;
	esac
	set -f
	read -r f1 f2 f3 f4 f5 <<<"$e"
	set +f
	# The day part.
	if [[ $f3 == "*" && $f5 != "*" ]]; then
		if [[ $f5 == 1-5 ]]; then
			day="on weekdays"
		elif [[ $f5 == 0,6 || $f5 == 6,0 || $f5 == 6,7 ]]; then
			day="on weekends"
		else
			ce_list_words "$f5" dow
			day="on $CE_LW"
		fi
	elif [[ $f3 != "*" && $f5 == "*" ]]; then
		ce_list_words "$f3" dom
		day="on day $CE_LW"
	elif [[ $f3 != "*" && $f5 != "*" ]]; then
		ce_list_words "$f5" dow
		day="on day $f3 or $CE_LW"
	fi
	if [[ $f4 != "*" ]]; then
		ce_list_words "$f4" mon
		if [[ -n $day ]]; then day+=" in $CE_LW"; else day="in $CE_LW"; fi
	fi
	# The time part.
	if [[ $f1 == "*" && $f2 == "*" ]]; then
		t="every minute"
	elif [[ $f1 == \*/* && $f2 == "*" ]]; then
		t="every ${f1#*/} minutes"
	elif [[ $f1 =~ ^[0-9]+$ && $f2 == "*" ]]; then
		printf -v t 'every hour at :%02d' "$((10#$f1))"
	elif [[ $f1 =~ ^[0-9]+$ && $f2 == \*/* ]]; then
		printf -v t 'every %s hours at :%02d' "${f2#*/}" "$((10#$f1))"
	elif [[ $f1 =~ ^[0-9]+$ && $f2 =~ ^[0-9]+(,[0-9]+)*$ ]]; then
		h=$f2
		t="at"
		while [[ -n $h ]]; do
			printf -v t '%s %02d:%02d,' "$t" "$((10#${h%%,*}))" "$((10#$f1))"
			if [[ $h == *,* ]]; then h=${h#*,}; else h=""; fi
		done
		t=${t%,}
		[[ -z $day ]] && t="every day $t"
	elif [[ $f1 =~ ^[0-9]+$ && $f2 =~ ^[0-9]+-[0-9]+$ ]]; then
		printf -v t 'hourly at :%02d from %02d:00 to %02d:00' "$((10#$f1))" "$((10#${f2%-*}))" "$((10#${f2#*-}))"
	else
		t="minute $f1"
		[[ $f2 != "*" ]] && t+=", hour $f2"
	fi
	CE_WORDS="$t${day:+ $day}"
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
	ce_parse "$sched" || {
		PL_ERR=$CE_ERR
		return 1
	}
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

cl_sched_info() { # sched -> CI_WORDS CI_NEXT ("a;b;c") CI_FREQ (needs NOW_YMDHM)
	CI_WORDS="" CI_NEXT="" CI_FREQ=""
	ce_words "$1"
	CI_WORDS=$CE_WORDS
	if ce_runs "$1" 3 "$NOW_YMDHM"; then
		local IFS=';'
		CI_NEXT="${CE_RUNS[*]}"
		ce_freq
		CI_FREQ=$CE_FREQ
		[[ $1 == @reboot ]] && CI_FREQ=boot
	else
		CI_NEXT="" CI_FREQ="never"
	fi
}

# --- Scan (background) ----------------------------------------------------------
jl() { # fields... -> one US-separated scan line
	local IFS=$US
	printf '%s\n' "$*"
}

scan_crontab() {
	local out rc line i=0 desc="" haspath=0 st code lnno
	if ! command -v crontab >/dev/null 2>&1; then
		if on_win; then jl K win "Windows has no crontab — see sheet 04"; else jl K none "crontab is not installed"; fi
		return 0
	fi
	out=$(crontab -l 2>&1)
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
		cl_parse "$line" 0
		case $PL_KIND in
		blank) desc="" ;;
		comment)
			desc=${PL_EV#"${PL_EV%%[![:space:]]*}"}
			;;
		env)
			jl V "$i" "$PL_EN=$PL_EV"
			[[ $PL_EN == PATH ]] && haspath=1
			;;
		job | disabled | commented | bad)
			if [[ $PL_KIND == bad ]]; then
				st=bad code=r CL_WARN=$PL_ERR CI_WORDS="invalid: $PL_ERR" CI_NEXT="" CI_FREQ="-"
			else
				cl_warn "$PL_SCHED" "$PL_CMD" "$haspath"
				code=$CL_CODE
				cl_sched_info "$PL_SCHED"
				st=on
				if [[ $PL_KIND != job ]]; then
					st=off code=d
				fi
			fi
			cl_log "$PL_CMD"
			jl J "$i" "$st" "$PL_KIND" "$PL_SCHED" "$PL_CMD" "$PL_TAG" "$desc" "$CI_WORDS" \
				"$CI_NEXT" "$CI_FREQ" "$CL_WARN" "$code" "$CL_LOG"
			desc=""
			;;
		esac
		i=$((i + 1))
	done <<<"$out"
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
	p=$(ps -A -o comm= 2>/dev/null || ps 2>/dev/null)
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
	while IFS= read -r line || {
		[[ -n $line ]] && nl=0
	}; do
		line=${line%$'\r'}
		cl_parse "$line" 1
		case $PL_KIND in
		job | disabled | commented | bad)
			if [[ $PL_KIND == bad ]]; then
				st=bad code=r CL_WARN=$PL_ERR CI_WORDS="invalid: $PL_ERR" CI_NEXT="" CI_FREQ="-"
			else
				cl_warn "$PL_SCHED" "$PL_CMD" 1
				code=$CL_CODE
				cl_sched_info "$PL_SCHED"
				st=on
				[[ $PL_KIND != job ]] && st=off code=d
			fi
			CL_WARN="$w$CL_WARN"
			[[ -n $w && $code == g ]] && code=y
			kind=line
			jl S "$f" "$i" "$PL_USER" "$PL_SCHED" "$PL_CMD" "$st" "$kind" "$CI_WORDS" "$CI_NEXT" "$CI_FREQ" "$CL_WARN" "$code"
			;;
		esac
		i=$((i + 1))
	done <"$f"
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

scan_timers() {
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

scan_job() {
	local now
	now=$(date '+%Y %m %d %H %M' 2>/dev/null)
	jl N "$now"
	NOW_YMDHM=$now
	scan_crontab
	scan_crond
	scan_system
	scan_timers
	scan_windows
	return 0
}

# --- Applying the scan (fork-free) ----------------------------------------------
scan_apply() { # stdin: scan_job output
	local tag a b c d e f g h i j k l m n o p got=0 y mo dd hh mi
	CT_RAW=() CT_ENV=()
	J_LN=() J_ST=() J_KIND=() J_SCHED=() J_CMD=() J_TAG=() J_DESC=() J_WORDS=()
	J_NEXT=() J_FREQ=() J_WARN=() J_CODE=() J_LOG=()
	S_FILE=() S_LN=() S_USER=() S_SCHED=() S_CMD=() S_ST=() S_KIND=() S_WORDS=()
	S_NEXT=() S_FREQ=() S_WARN=() S_CODE=()
	T_UNIT=() T_ACT=() T_NEXT=() T_LEFT=() T_LAST=() T_SCOPE=() T_CAL=() T_ST=()
	T_FILE=() T_RES=() T_BOOT=()
	W_NAME=() W_NEXT=() W_STATUS=() W_LAST=() W_RES=() W_AUTHOR=() W_RUN=()
	W_DIR=() W_CMT=() W_STATE=() W_USER=() W_SCHED=() W_START=() W_DAYS=()
	W_REPEAT=() W_SYS=() W_LOGON=()
	CT_STATE=none CT_MSG="" CROND="" TM_BE="" WIN=0
	while IFS=$US read -r tag a b c d e f g h i j k l m n o p; do
		case $tag in
		N)
			NOW_YMDHM=$a
			got=1
			read -r y mo dd hh mi <<<"$a"
			if [[ -n $mi ]]; then
				ce_days "$y" "$mo" "$dd"
				NOW_MIN=$((CE_DAYS * 1440 + 10#$hh * 60 + 10#$mi))
			fi
			;;
		K) CT_STATE=$a CT_MSG=$b ;;
		D) CROND=$a ;;
		E)
			case $a in systemd | launchd) TM_BE=$a ;; win) WIN=1 ;; esac
			;;
		X) CT_RAW+=("$a") ;;
		V) CT_ENV+=("$a	$b") ;;
		J)
			J_LN+=("$a") J_ST+=("$b") J_KIND+=("$c") J_SCHED+=("$d") J_CMD+=("$e")
			J_TAG+=("$f") J_DESC+=("$g") J_WORDS+=("$h") J_NEXT+=("$i") J_FREQ+=("$j")
			J_WARN+=("$k") J_CODE+=("$l") J_LOG+=("$m")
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

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i st code aux nocase=0 nw=0
	for ((i = 0; i < ${#W_NAME[@]}; i++)); do
		((SHOW_MS || !W_SYS[i])) && nw=$((nw + 1))
	done
	CNT=("${#J_LN[@]}" "${#S_FILE[@]}" "${#T_UNIT[@]}" "$nw")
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
			job_name "${J_TAG[$i]}" "${J_DESC[$i]}" "${J_CMD[$i]}"
			add_row "$i" "$JN" "$st" "$code" "${J_FREQ[$i]}" \
				"$JN ${J_CMD[$i]} ${J_TAG[$i]} ${J_DESC[$i]} ${J_SCHED[$i]} ${J_WORDS[$i]} $st"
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
			aux=${T_SCOPE[$i]}
			[[ $aux == system ]] && aux=sys
			add_row "$i" "${T_UNIT[$i]%.timer}" "$st" "$code" "$aux" \
				"${T_UNIT[$i]} ${T_ACT[$i]} ${T_CAL[$i]} ${T_SCOPE[$i]} ${T_ST[$i]}"
		done
		;;
	3)
		for ((i = 0; i < ${#W_NAME[@]}; i++)); do
			((SHOW_MS || !W_SYS[i])) || continue
			code=g st=ready
			case ${W_STATUS[$i]} in Running) st=running ;; esac
			if [[ ${W_STATE[$i]} == Disabled ]]; then
				st=disabled code=d
			elif ! win_ok_res "${W_RES[$i]}"; then
				code=y st="last fail"
			fi
			win_short "${W_SCHED[$i]}"
			add_row "$i" "${W_NAME[$i]#\\}" "$st" "$code" "$WSH" \
				"${W_NAME[$i]} ${W_RUN[$i]} ${W_AUTHOR[$i]} ${W_SCHED[$i]} $st"
		done
		;;
	esac
	set +f
	((nocase)) && shopt -u nocasematch
	COUNT=${#F_IDX[@]}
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
		3) ((WIN)) && PRIM="new task" ;;
		esac
		return
	fi
	case $SHEET in
	0) PRIM=edit ;;
	esac
}

# --- Details ----------------------------------------------------------------
det_runs() { # "a;b;c" : next runs, the first with "in 3h 12m"
	local s=$1 r lbl=next
	[[ -n $s ]] || {
		det_field next "-"
		return
	}
	while [[ -n $s ]]; do
		r=${s%%;*}
		if [[ $r == "$s" ]]; then s=""; else s=${s#*;}; fi
		if [[ $lbl == next ]]; then
			ce_rel "$r" "$NOW_MIN"
			det_field "$lbl" "$r ($CE_REL)"
		else
			det_field "$lbl" "$r"
		fi
		lbl=""
	done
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

det_cmd() { # command : label + wrapped text
	DL+=("${DI}command${R}")
	dl_wrap "$TX" "$1"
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
	[[ ${J_ST[$i]} == bad ]] || det_runs "${J_NEXT[$i]}"
	det_cmd "${J_CMD[$i]}"
	[[ -n ${J_TAG[$i]} ]] && det_field tag "${J_TAG[$i]}"
	[[ -n ${J_DESC[$i]} ]] && det_field note "${J_DESC[$i]}"
	[[ -n ${J_LOG[$i]} ]] && det_field log "${J_LOG[$i]}"
	# The environment lines above this job (cron applies them to later lines).
	n=0
	for e in ${CT_ENV[@]+"${CT_ENV[@]}"}; do
		k=${e%%	*}
		v=${e#*	}
		((k < J_LN[i])) || continue
		if ((n == 0)); then det_field env "$v"; else det_field "" "$v"; fi
		n=$((n + 1))
	done
	det_field line "crontab line $((J_LN[i] + 1))"
	[[ -n ${J_WARN[$i]} ]] && det_warns "${J_WARN[$i]}" "$code"
	cta_mark
	case ${J_ST[$i]} in
	off)
		dl_cta d paused "edit"
		dl_keys "t|resume" "x|run now" "d|remove" "v|view"
		;;
	bad)
		dl_cta r invalid "fix it"
		dl_keys "e|edit" "E|crontab" "d|remove"
		;;
	*)
		dl_cta "$code" active "edit"
		dl_keys "t|pause" "x|run now" "L|log" "C|copy" "d|remove"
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
	[[ -n ${S_NEXT[$i]} ]] && det_runs "${S_NEXT[$i]}"
	[[ ${S_KIND[$i]} == line ]] && det_cmd "${S_CMD[$i]}"
	[[ ${S_ST[$i]} == warn ]] && dl_wrap "$YE" "${S_CMD[$i]}"
	[[ -n ${S_WARN[$i]} ]] && det_warns "${S_WARN[$i]}" "$code"
	cta_mark
	dl_cta "$code" "${S_ST[$i]}" "view"
	if [[ ${S_KIND[$i]} == script ]]; then
		dl_keys "t|exec on/off" "x|run" "e|edit" "v|view"
	else
		dl_keys "e|edit file" "t|on/off" "x|run" "d|remove" "v|view"
	fi
}

det_timer() {
	local i=$1 code=d
	case ${T_ST[$i]} in active) code=g ;; failed) code=r ;; esac
	[[ ${T_RES[$i]} == failed ]] && code=r
	det_head "${T_UNIT[$i]}"
	det_state "$code" "${T_ST[$i]}"
	det_field scope "${T_SCOPE[$i]}"
	[[ -n ${T_ACT[$i]} && ${T_ACT[$i]} != "${T_UNIT[$i]}" ]] && det_field runs "${T_ACT[$i]}"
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
	cta_mark
	dl_cta "$code" "${T_ST[$i]}" "view"
	if [[ ${T_SCOPE[$i]} == launchd ]]; then
		dl_keys "x|run now" "t|load/unload" "e|edit" "v|view"
	else
		dl_keys "x|run now" "t|on/off" "L|logs" "d|remove" "v|view"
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
	cta_mark
	dl_cta "$code" "$st" "view"
	if [[ ${W_STATE[$i]} == Disabled ]]; then
		dl_keys "t|enable" "x|run now" "e|change" "d|delete" "v|view"
	else
		dl_keys "x|run now" "t|disable" "e|change" "d|delete" "v|view"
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
	if ((!LOADED)); then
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
			dl_wrap "$TX" "systemd timers (Linux) and launchd agents (macOS) appear here."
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
		0) det_job "$GI" ;;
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
	0) KK=("i|new" "t|pause" "x|run" "d|remove" "L|log" "E|crontab" "C|copy" "N|next" "U|restore" "v|view") ;;
	1) KK=("e|edit" "t|on/off" "x|run" "d|remove" "v|view" "N|next") ;;
	2) KK=("x|run" "t|on/off" "L|logs" "i|new" "d|remove" "v|view") ;;
	3) KK=("x|run" "t|on/off" "i|new" "e|change" "d|delete" "p|system" "v|view") ;;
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
	0) for ((i = 0; i < ${#J_ST[@]}; i++)); do [[ ${J_ST[$i]} == on ]] && n=$((n + 1)); done && CNP="${COUNT} shown  ·  ${n} active" ;;
	1) CNP="${COUNT} shown" ;;
	2) for ((i = 0; i < ${#T_ST[@]}; i++)); do [[ ${T_ST[$i]} == active ]] && n=$((n + 1)); done && CNP="${COUNT} shown  ·  ${n} active" ;;
	3) if ((SHOW_MS)); then CNP="${COUNT} shown  ·  with system"; else CNP="${COUNT} shown"; fi ;;
	esac
}

header_right2() { # cols -> H2 / H2P
	if ((!LOADED)); then
		H2P="reading…"
		H2="${DI}${H2P}${R}"
		return
	fi
	case $CT_STATE in
	ok)
		case $CROND in
		running)
			H2P="crontab  ·  cron running"
			H2="${DI}crontab  ·  ${R}${GR}cron running${R}"
			;;
		stopped)
			H2P="crontab  ·  cron not running"
			H2="${DI}crontab  ·  ${R}${YE}cron not running${R}"
			;;
		*)
			H2P="crontab"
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
	elif ((!LOADED)); then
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
		*[[:space:]\"\'\$\>\<\|\;\&\*]* | "") SHOWN+="'${w//\'/\'\\\'\'}' " ;;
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
		"               ${B}x${R} run now ${DI}·${R} ${B}L${R} log ${DI}·${R} ${B}U${R} restore a backup"
		"${A}system${R}         ${B}e${R} edit the file ${DI}·${R} ${B}t${R} on/off ${DI}·${R} ${B}x${R} run"
		"${A}timers${R}         ${B}x${R} run now ${DI}·${R} ${B}t${R} on/off ${DI}·${R} ${B}L${R} logs ${DI}·${R} ${B}i${R} new"
		"${A}windows${R}        ${B}x${R} run ${DI}·${R} ${B}t${R} on/off ${DI}·${R} ${B}e${R} change ${DI}·${R} ${B}p${R} system tasks"
		"${A}any sheet${R}      ${B}v${R} view ${DI}·${R} ${B}N${R} next-run calculator"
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
	out=$(crontab "$1" 2>&1)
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
	local ts f n=0
	mkdir -p "$STATE_DIR" 2>/dev/null || return 0
	ts=$(date '+%Y%m%d-%H%M%S')
	if (($#)); then printf '%s\n' "$@" >"$STATE_DIR/crontab-$ts.new"; else : >"$STATE_DIR/crontab-$ts.new"; fi
	local -a all=()
	for f in "$STATE_DIR"/crontab-*.bak; do [[ -f $f ]] && all+=("$f"); done
	# The same text as the newest backup (a write that failed): keep just one.
	if ((${#all[@]})) && cmp -s "${all[${#all[@]} - 1]}" "$STATE_DIR/crontab-$ts.new"; then
		rm -f -- "$STATE_DIR/crontab-$ts.new"
		return 0
	fi
	mv -f -- "$STATE_DIR/crontab-$ts.new" "$STATE_DIR/crontab-$ts.bak"
	all=()
	for f in "$STATE_DIR"/crontab-*.bak; do [[ -f $f ]] && all+=("$f"); done
	n=${#all[@]}
	for f in ${all[@]+"${all[@]}"}; do
		((n > BACKUP_KEEP)) || break
		rm -f -- "$f"
		n=$((n - 1))
	done
}

ct_same() { # 0 when the crontab still is what the scan read
	local cur joined
	cur=$(crontab -l 2>/dev/null)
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
	ct_backup ${CT_RAW[@]+"${CT_RAW[@]}"}
	printf '\n'
	if run_shown ct_install "$TMPF"; then
		rm -f -- "$TMPF"
		term_close "$1" "$GR"
		return 0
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

now_refresh() { # NOW_YMDHM / NOW_MIN from the clock (actions only; one fork)
	local y mo d h mi
	NOW_YMDHM=$(date '+%Y %m %d %H %M')
	read -r y mo d h mi <<<"$NOW_YMDHM"
	ce_days "$y" "$mo" "$d"
	NOW_MIN=$((CE_DAYS * 1440 + 10#$h * 60 + 10#$mi))
}

ask_time() { # var prompt default : HH:MM -> var "M H" ; 1 when invalid
	local t
	ask t "$2" "$3"
	if [[ $t =~ ^([01]?[0-9]|2[0-3]):([0-5][0-9])$ ]]; then
		printf -v "$1" '%s %s' "$((10#${BASH_REMATCH[2]}))" "$((10#${BASH_REMATCH[1]}))"
		return 0
	fi
	printf '  %s"%s" is not a time (HH:MM).%s\n' "$YE" "$t" "$R"
	return 1
}

ask_sched() { # [current] -> SCHED ; 1 when cancelled. Presets or any expression.
	local cur=${1:-} c n mh d a
	while :; do
		printf '\n  %sSchedule%s\n' "$B" "$R"
		printf '   %s1%s every N minutes   %s2%s hourly at :MM      %s3%s daily at HH:MM\n' "$A" "$R" "$A" "$R" "$A" "$R"
		printf '   %s4%s weekdays HH:MM    %s5%s weekly on a day    %s6%s monthly on a day\n' "$A" "$R" "$A" "$R" "$A" "$R"
		printf '   %s7%s at every boot     %s8%s a cron expression or @keyword\n' "$A" "$R" "$A" "$R"
		if [[ -n $cur ]]; then
			ask c "  choice (Enter keeps \"$cur\") "
			[[ -z $c ]] && SCHED=$cur && return 0
		else
			ask c "  choice (empty cancels) "
			[[ -z $c ]] && return 1
		fi
		SCHED=""
		case $c in
		1)
			ask n "  every how many minutes (1-59) " 15
			[[ $n =~ ^[0-9]+$ ]] && ((n >= 1 && n <= 59)) && SCHED="*/$n * * * *"
			((n == 1)) && SCHED="* * * * *"
			;;
		2)
			ask n "  at minute (0-59) " 0
			[[ $n =~ ^[0-9]+$ ]] && ((n <= 59)) && SCHED="$((10#$n)) * * * *"
			;;
		3) ask_time mh "  at (HH:MM) " "03:00" && SCHED="$mh * * *" ;;
		4) ask_time mh "  at (HH:MM) " "09:00" && SCHED="$mh * * 1-5" ;;
		5)
			ask d "  day (mon … sun) " mon
			ce_num "$d" dow && d=$CE_N && ask_time mh "  at (HH:MM) " "09:00" && SCHED="$mh * * $d"
			;;
		6)
			ask d "  day of the month (1-31) " 1
			[[ $d =~ ^[0-9]+$ ]] && ((d >= 1 && d <= 31)) && ask_time mh "  at (HH:MM) " "00:00" &&
				SCHED="$mh $((10#$d)) * *"
			((d > 28)) && printf '  %smonths without day %s are skipped%s\n' "$YE" "$d" "$R"
			;;
		7) SCHED=@reboot ;;
		8 | *)
			if [[ $c == 8 ]]; then ask SCHED "  expression (m h dom mon dow) " "${cur:-*/15 * * * *}"; else SCHED=$c; fi
			;;
		esac
		if [[ -z $SCHED ]]; then
			printf '  %snot a valid answer — try again.%s\n' "$YE" "$R"
			continue
		fi
		if ! ce_parse "$SCHED"; then
			printf '  %s%s: %s%s\n' "$YE" "$SCHED" "$CE_ERR" "$R"
			continue
		fi
		printf '\n  %s%s%s\n' "$B" "$SCHED" "$R"
		preview_sched "$SCHED" 5 || continue
		ask a "  Use this schedule? [Y/n] "
		[[ $a == [nN]* ]] || return 0
	done
}

has_path_env() { # 0 when the crontab sets PATH
	local e
	for e in ${CT_ENV[@]+"${CT_ENV[@]}"}; do [[ ${e#*	} == PATH=* ]] && return 0; done
	return 1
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
	SQV="'${1//\'/\'\\\'\'}'"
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

job_wizard() { # title [sched cmd tag] -> JW_LINE (the crontab line), JW_PATH (1 = add PATH); 1 = cancelled
	local cmd tag dir="" a lg="" def
	JW_PATH=0
	ask_sched "${2:-}" || return 1
	ask cmd "  command      " "${3:-}"
	[[ -n $cmd ]] || return 1
	if [[ -z ${3:-} ]]; then
		ask dir "  run in folder (empty = your home) "
		[[ $dir == "~/"* ]] && dir="$HOME/${dir#\~/}"
		[[ -z $dir || -d $dir ]] || printf '  %s%s does not exist (yet)%s\n' "$YE" "$dir" "$R"
	fi
	def=${4:-}
	if [[ -z $def ]]; then
		cl_word "$cmd"
		def=${CW##*/}
		def=${def//[^A-Za-z0-9._-]/}
	fi
	while :; do
		ask tag "  name (tag, - for none) " "${def:-job}"
		[[ $tag == - ]] && tag="" && break
		ok_tag "$tag" && break
		printf '  %sletters, digits, . _ - only%s\n' "$YE" "$R"
	done
	if [[ -z ${3:-} && -n $tag ]]; then
		ask a "  append the output to $LOG_DIR/$tag.log? [Y/n] "
		[[ $a == [nN]* ]] || lg="$LOG_DIR/$tag.log"
	fi
	esc_pct "$cmd"
	if [[ $EP != "$cmd" ]]; then
		printf '  %s%% ends a crontab command (cron turns it into a newline).%s\n' "$YE" "$R"
		ask a "  write it as \\%? [Y/n] "
		[[ $a == [nN]* ]] || cmd=$EP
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
	[[ -n $lg ]] && mkdir -p "$LOG_DIR" 2>/dev/null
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
	now_refresh
	term_open "New cron job"
	printf '  %sAdded to your crontab (%s). Every write is backed up first.%s\n' "$DI" "${USER:-you}" "$R"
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
	local i=$GI old new pre="" a
	now_refresh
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
		new="$pre$JW_LINE"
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
	local i=$GI a line tag=${J_TAG[$GI]}
	[[ ${J_ST[$i]} == bad ]] && {
		toast "fix the line first (e)" "$YE"
		return
	}
	now_refresh
	term_open "Duplicate cron job"
	if ! job_wizard "Duplicate" "${J_SCHED[$i]}" "${J_CMD[$i]}" "${tag:+$tag-copy}"; then
		term_close "duplicate cancelled"
		return
	fi
	line=$JW_LINE
	ask a "  start it paused (#~)? [Y/n] "
	[[ $a == [nN]* ]] || line="#~ $line"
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
	term_open "$([[ ${J_ST[$i]} == on ]] && printf Pause || printf Resume) cron job"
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
	local i=$1 a ln=${J_LN[$1]} k
	need_ct || return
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
	ct_commit "job removed"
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
	if [[ -n $CS_IN ]]; then
		(cd "$HOME" 2>/dev/null; printf '%s' "$CS_IN" | env -i HOME="$HOME" LOGNAME="${USER:-${LOGNAME:-}}" USER="${USER:-}" \
			PATH="$p" SHELL="$sh" ${env[@]+"${env[@]}"} "$sh" -c "$CS_CMD")
	else
		(cd "$HOME" 2>/dev/null; env -i HOME="$HOME" LOGNAME="${USER:-${LOGNAME:-}}" USER="${USER:-}" \
			PATH="$p" SHELL="$sh" ${env[@]+"${env[@]}"} "$sh" -c "$CS_CMD" </dev/null)
	fi
	rc=$?
	printf '\n  %sexit %s · %ss%s\n' "$([[ $rc == 0 ]] && printf '%s' "$GR" || printf '%s' "$RE")" "$rc" "$((SECONDS - t0))" "$R"
	return "$rc"
}

do_run() { # x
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
	[[ ${J_ST[$i]} == bad ]] && {
		toast "fix the line first (e)" "$YE"
		return
	}
	term_open "Run now — ${J_TAG[$i]:-job}"
	printf '  %sRuns in this terminal until it ends (Ctrl-C stops it).%s\n' "$DI" "$R"
	ask a "  environment: (c)ron-like (finds PATH problems) or (y)our shell? " c
	printf '\n'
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
	if ((rc == 0)); then term_close "ran: exit 0" "$GR"; else term_close "ran: exit $rc" "$RE"; fi
}

cron_log_cmd() { # -> CLC (array): how to read cron's own log here; 1 when none
	CLC=()
	if command -v journalctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
		CLC=(journalctl --no-pager -n 200 -t CRON -t crond -t cron -t anacron)
	elif [[ -e /var/log/cron ]]; then
		CLC=(r_root /var/log/cron tail -n 200 /var/log/cron)
	elif [[ -e /var/log/cron.log ]]; then
		CLC=(r_root /var/log/cron.log tail -n 200 /var/log/cron.log)
	elif [[ -e /var/log/syslog ]]; then
		CLC=(r_root /var/log/syslog grep -i cron /var/log/syslog)
	elif [[ -e /var/log/messages ]]; then
		CLC=(r_root /var/log/messages grep -i cron /var/log/messages)
	else
		return 1
	fi
}

do_log() { # L
	action_busy && return
	local f u
	case $SHEET in
	0 | 1)
		if ((SHEET == 0)) && sel_gi && [[ -n ${J_LOG[$GI]} ]]; then
			f=${J_LOG[$GI]}
			if [[ ! -e $f ]]; then
				toast "no log yet: $f (it appears after the first run)" "$YE"
				return
			fi
			term_open "Log — $f"
			printf '  %s$ tail -n 50 -f %s   (Ctrl-C returns)%s\n\n' "$DI" "$f" "$R"
			tail -n 50 -f "$f"
			term_close
			return
		fi
		if ! cron_log_cmd; then
			toast "no cron log found on this system" "$YE"
			return
		fi
		term_open "Cron's log"
		page "${CLC[@]}"
		term_close
		;;
	2)
		sel_gi || return
		[[ ${T_SCOPE[$GI]} == launchd ]] && {
			not_here L "launchd jobs log where their plist says (v shows it)"
			return
		}
		u=${T_ACT[$GI]}
		term_open "Logs — $u   (Ctrl-C returns)"
		if [[ ${T_SCOPE[$GI]} == user ]]; then
			journalctl --user -n 50 -f -u "$u"
		else
			journalctl -n 50 -f -u "$u"
		fi
		term_close
		;;
	*) not_here L "Task Scheduler keeps no output — v shows the last result" ;;
	esac
}

job_report() { # job index : the text v shows
	local i=$1 e k v r
	printf 'JOB\n  line %s of your crontab\n  %s\n\n' "$((J_LN[i] + 1))" "${CT_RAW[${J_LN[$i]}]}"
	printf 'SCHEDULE\n  %s\n  %s\n' "${J_SCHED[$i]}" "${J_WORDS[$i]}"
	if ce_runs "${J_SCHED[$i]}" 10 "$NOW_YMDHM" && [[ ${J_SCHED[$i]} != @reboot ]]; then
		printf '\nNEXT 10 RUNS\n'
		for r in "${CE_RUNS[@]}"; do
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
		((k < J_LN[i])) && printf '  %s\n' "$v"
	done
	[[ -n ${J_LOG[$i]} ]] && printf '\nLOG\n  %s\n' "${J_LOG[$i]}"
	if [[ -n ${J_WARN[$i]} ]]; then
		printf '\nCHECKS\n'
		v=${J_WARN[$i]}
		while [[ -n $v ]]; do
			printf '  ! %s\n' "${v%%;*}"
			if [[ $v == *";"* ]]; then v=${v#*;}; else v=""; fi
		done
	fi
}

do_view() { # v
	action_busy && return
	sel_gi || return
	local i=$GI
	case $SHEET in
	0)
		now_refresh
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
		if [[ ${T_SCOPE[$i]} == launchd ]]; then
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
	local f k n a cur
	for f in "$STATE_DIR"/crontab-*.bak; do [[ -f $f ]] && all+=("$f"); done
	if ((${#all[@]} == 0)); then
		toast "no backups yet — they are made before every write" "$YE"
		return
	fi
	term_open "Restore a crontab backup"
	n=${#all[@]}
	for ((k = n - 1; k >= 0; k--)); do
		f=${all[$k]##*/}
		printf '   %s%s%s  %s\n' "$A" "$((n - k))" "$R" "${f#crontab-}"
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
		term_open "$([[ ${S_ST[$i]} == on ]] && printf 'Turn off' || printf 'Turn on') — ${f#"$CRON_ETC"/}"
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

sys_new_job() { # a new file in cron.d
	local d="$CRON_ETC/cron.d" name u f a
	[[ -d $d ]] || {
		toast "no $d on this system" "$YE"
		return
	}
	now_refresh
	term_open "New system job (${d})"
	ask name "  file name (letters, digits, - and _ ; no dots) "
	if ! [[ $name =~ ^[A-Za-z0-9_-]+$ ]]; then
		term_close "cancelled — bad or empty name" "$YE"
		return
	fi
	f="$d/$name"
	if [[ -e $f ]]; then
		term_close "$name exists — e edits it" "$YE"
		return
	fi
	ask u "  run as user " root
	ask_sched "" || {
		term_close "cancelled"
		return
	}
	ask a "  command      "
	[[ -n $a ]] || {
		term_close "cancelled"
		return
	}
	esc_pct "$a"
	a=$EP
	SL=("# $name — added by the toolbox cron tool" "SHELL=/bin/sh" "PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin" "$SCHED $u $a")
	printf '\n'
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
	if [[ $s == launchd ]]; then
		if [[ ${T_ST[$i]} == active ]]; then
			quick "unloading $u…" "$u unloaded" launchctl unload -w "${T_FILE[$i]}"
		else
			quick "loading $u…" "$u loaded" launchctl load -w "${T_FILE[$i]}"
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
			quick "stopping $u…" "$u off${what:+ (this boot)}" tm_ctl "$s" "${cmd[@]}" "$u"
		else
			quick "starting $u…" "$u on${what:+ (this boot)}" tm_ctl "$s" "${cmd[@]}" "$u"
		fi
		return
	fi
	term_open "Timer on/off — $u"
	[[ -n $what ]] && printf '  %s%s%s\n\n' "$DI" "$what" "$R"
	if run_shown as_root systemctl "${cmd[@]}" "$u"; then term_close "$u ${cmd[0]}" "$GR"; else term_close "could not ${cmd[0]} $u" "$RE"; fi
}

tm_run() {
	local i=$1 s=${T_SCOPE[$1]} a=${T_ACT[$1]}
	if [[ $s == launchd ]]; then
		quick "starting $a…" "started $a" launchctl start "$a"
	elif [[ $s == user || -z $SUDO ]]; then
		quick "starting $a…" "started $a" tm_ctl "$s" start "$a"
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

tm_remove() {
	local i=$1 u=${T_UNIT[$1]} s=${T_SCOPE[$1]} f=${T_FILE[$1]} svc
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
	confirm_yes "  Stop, disable and delete these unit files? [y/N] " || {
		term_close "remove cancelled"
		return
	}
	tm_ctl "$s" disable --now "$u" 2>&1 | sed 's/^/  /'
	run_shown w_root "$f" rm -f -- "$f"
	[[ -f $svc ]] && run_shown w_root "$svc" rm -f -- "$svc"
	tm_ctl "$s" daemon-reload
	term_close "$u removed" "$GR"
}

tm_edit() {
	sel_gi || return
	local i=$GI f=${T_FILE[$GI]}
	term_open "Edit — ${T_UNIT[$i]}"
	if [[ ${T_SCOPE[$i]} == launchd ]]; then
		edit_file "$f"
		[[ $? == 0 ]] && command -v plutil >/dev/null 2>&1 && run_shown plutil -lint "$f"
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

tm_new() {
	[[ $TM_BE == systemd ]] || {
		toast "new timers need systemd (macOS: write a launchd agent)" "$YE"
		return
	}
	local name scope=system dir cal cmd prog a pers=1 ok=1
	[[ $EUID != 0 ]] && scope=user
	term_open "New systemd timer"
	ask name "  name (letters, digits, - _ .) "
	if ! [[ $name =~ ^[A-Za-z0-9_.-]+$ ]]; then
		term_close "cancelled — bad or empty name" "$YE"
		return
	fi
	ask a "  scope: (u)ser or (s)ystem " "${scope:0:1}"
	case $a in [sS]*) scope=system ;; *) scope=user ;; esac
	if [[ $scope == user ]]; then dir="$HOME/.config/systemd/user"; else dir=/etc/systemd/system; fi
	if [[ -e $dir/$name.timer || -e $dir/$name.service ]]; then
		term_close "$name exists in $dir" "$YE"
		return
	fi
	printf '  %sOnCalendar examples: hourly · daily · weekly · Mon..Fri 09:00 · *-*-* 03:17 · *:0/15%s\n' "$DI" "$R"
	ask cal "  OnCalendar   " daily
	if command -v systemd-analyze >/dev/null 2>&1; then
		systemd-analyze calendar "$cal" 2>&1 | sed 's/^/  /' || ok=0
		((ok)) || {
			term_close "not a valid OnCalendar" "$YE"
			return
		}
	fi
	ask cmd "  command      "
	[[ -n $cmd ]] || {
		term_close "cancelled"
		return
	}
	cl_word "$cmd"
	prog=$CW
	if [[ $prog != /* ]]; then
		prog=$(command -v "$CW" 2>/dev/null)
		[[ $prog == /* ]] && cmd="$prog${CR:+ $CR}"
	fi
	# Anything beyond a plain program + args goes through sh -c.
	case $cmd in *['|&;<>$`']*) sq "$cmd" && cmd="/bin/sh -c $SQV" ;; esac
	ask a "  catch up runs missed while off (Persistent=true)? [Y/n] "
	[[ $a == [nN]* ]] && pers=0
	ct_tmp
	local t=$TMPF
	printf '[Unit]\nDescription=%s (toolbox cron tool)\n\n[Service]\nType=oneshot\nExecStart=%s\n' "$name" "$cmd" >"$t.service"
	{
		printf '[Unit]\nDescription=Run %s.service on a schedule\n\n[Timer]\nOnCalendar=%s\n' "$name" "$cal"
		((pers)) && printf 'Persistent=true\n'
		printf '\n[Install]\nWantedBy=timers.target\n'
	} >"$t.timer"
	printf '\n  %s%s.service%s\n' "$B" "$name" "$R"
	sed 's/^/    /' "$t.service"
	printf '  %s%s.timer%s\n' "$B" "$name" "$R"
	sed 's/^/    /' "$t.timer"
	if ! confirm_yes "  Install, enable and start it? [y/N] "; then
		rm -f -- "$t" "$t.service" "$t.timer"
		term_close "cancelled"
		return
	fi
	[[ $scope == user ]] && mkdir -p "$dir"
	chmod 644 "$t.service" "$t.timer"
	if run_shown w_root "$dir/$name.service" cp -- "$t.service" "$dir/$name.service" &&
		run_shown w_root "$dir/$name.timer" cp -- "$t.timer" "$dir/$name.timer"; then
		tm_ctl "$scope" daemon-reload
		run_shown tm_ctl "$scope" enable --now "$name.timer"
		rm -f -- "$t" "$t.service" "$t.timer"
		term_close "$name.timer installed" "$GR"
		return
	fi
	rm -f -- "$t" "$t.service" "$t.timer"
	term_close "could not install $name" "$RE"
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

win_change() {
	sel_gi || return
	local i=$GI n=${W_NAME[$GI]} tr st
	local -a args=(/Change /TN "$n")
	term_open "Change task — $n"
	printf '  %sEmpty keeps the current value. Tasks of other accounts may ask for a password.%s\n\n' "$DI" "$R"
	ask tr "  command (/TR) " "${W_RUN[$i]}"
	[[ -n $tr && $tr != "${W_RUN[$i]}" ]] && args+=(/TR "$tr")
	ask st "  start time HH:MM (/ST) "
	if [[ -n $st ]]; then
		[[ $st =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || {
			term_close "not a time: $st" "$YE"
			return
		}
		args+=(/ST "$st")
	fi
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

win_new() {
	((WIN)) || {
		toast "Task Scheduler is Windows only" "$YE"
		return
	}
	local name kind cmd tr c n mh hh mm d
	local -a sc=()
	term_open "New scheduled task"
	ask name "  task name (a \\Folder\\Name path is fine) "
	if [[ -z $name || $name == *[\"\<\>\|]* ]]; then
		term_close "cancelled — bad or empty name" "$YE"
		return
	fi
	[[ $name == \\* ]] || name="\\$name"
	if wt /Query /TN "$name" >/dev/null 2>&1; then
		term_close "$name exists — e changes it" "$YE"
		return
	fi
	ask kind "  runs: (b)ash command through Git Bash, or a (p)rogram " b
	ask cmd "  command      "
	[[ -n $cmd ]] || {
		term_close "cancelled"
		return
	}
	if [[ $kind == [pP]* ]]; then
		tr=$cmd
	else
		win_bash
		tr="\"$WB\" -lc \"${cmd//\"/\\\"}\""
	fi
	printf '\n  %sSchedule%s\n' "$B" "$R"
	printf '   %s1%s every N minutes  %s2%s every N hours  %s3%s daily at HH:MM\n' "$A" "$R" "$A" "$R" "$A" "$R"
	printf '   %s4%s weekly on days    %s5%s monthly on a day  %s6%s at logon\n' "$A" "$R" "$A" "$R" "$A" "$R"
	ask c "  choice " 3
	case $c in
	1)
		ask n "  every how many minutes (1-1439) " 15
		[[ $n =~ ^[0-9]+$ ]] && sc=(/SC MINUTE /MO "$n")
		;;
	2)
		ask n "  every how many hours (1-23) " 1
		[[ $n =~ ^[0-9]+$ ]] && sc=(/SC HOURLY /MO "$n")
		;;
	3) ask_time mh "  at (HH:MM) " "09:00" && printf -v hh '%02d:%02d' "${mh#* }" "${mh% *}" && sc=(/SC DAILY /ST "$hh") ;;
	4)
		ask d "  days (MON,TUE,…) " MON,TUE,WED,THU,FRI
		ask_time mh "  at (HH:MM) " "09:00" && printf -v hh '%02d:%02d' "${mh#* }" "${mh% *}" && sc=(/SC WEEKLY /D "$d" /ST "$hh")
		;;
	5)
		ask d "  day of the month (1-31) " 1
		ask_time mh "  at (HH:MM) " "09:00" && printf -v hh '%02d:%02d' "${mh#* }" "${mh% *}" && sc=(/SC MONTHLY /D "$d" /ST "$hh")
		;;
	6) sc=(/SC ONLOGON) ;;
	esac
	if ((${#sc[@]} == 0)); then
		term_close "cancelled — no valid schedule" "$YE"
		return
	fi
	printf '\n'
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
	KEY:x) do_run ;;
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

print_plain() {
	local i st nx n=0
	scan_apply <<EOF
$(scan_job)
EOF
	printf '\n  %s %s\n' "CRON MANAGER" "$TOOLBOX_VERSION"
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

usage() {
	sed -n '5,20p' "$SELF" | sed 's/^# \{0,1\}//'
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
	refresh_size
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
	-l | --list)
		print_plain
		exit $?
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
