#!/usr/bin/env bash
# ============================================================================
#  lib/sched.sh — tagged scheduled jobs (crontab line / Task Scheduler task)
#  shared by the ssl, cron and backup tools
#
#  A data library (no UI): sourcing it only defines `sc_*` functions and a
#  few globals. It never draws or reads input, and it does not need
#  lib/tui.sh — `ssl --renew-due` and other scheduler-run paths may source it
#  on their own. Callers print the commands (run_shown) and handle errors.
#
#  A job is identified by a TAG (e.g. cli-toolbox-ssl-autorenew):
#    crontab       one line ending in " # TAG" (exact match, so tag-1 never
#                  matches tag-10); every other line of the crontab is kept
#    Task Sched.   a task named TAG (schtasks /TN TAG)
#
#    sc_backend          -> SC_BE: schtasks | crontab | none
#    sc_state TAG        -> SC_ST: on | off | na
#    sc_cmd SCRIPT ARGS… -> SC_CRON (a `bash 'script' 'arg'…` line for sh)
#                           SC_WIN  (the matching /TR string: Git's bash.exe
#                           and cygpath -m paths; set on Windows only)
#    sc_cron_put TAG SCHED CMD   add or replace the tagged crontab line
#                                (SCHED = 5 cron fields or an @keyword)
#    sc_win_put TAG TR SCHTASKS-SCHEDULE-ARGS…  /Create /F the task
#    sc_daily TAG HH MM SCRIPT ARGS…  a daily job on whichever backend exists
#    sc_remove TAG       remove the tagged line / task (0 when it is gone)
#    sc_where TAG        -> SC_WHERE, where the job lives, in words
#
#  Also shared (cron and backup; documented above each block below):
#    ce_*                the pure-bash cron expression evaluator: parse,
#                        next runs, words, gaps (no forks, no `date`)
#    sc_win_sched EXPR   -> SC_WARGS, the schtasks /SC … arguments
#    sc_win_tr FILE NOTE SCRIPT ARGS…  -> SC_WIN, via a launcher script when
#                        the /TR would be longer than Task Scheduler takes
#    sc_unwin PATH       -> SC_UW, C:\x or C:/x as /c/x on Windows
#  A tool copied out of the toolbox has none of these: its callers check
#  `declare -F ce_parse` / `sc_cmd` and degrade (see AGENTS.md §5j / §5p).
#
#  Bash 3.2-safe; BSD and busybox userland.
# ============================================================================

if [[ -n ${_SC_LIB_LOADED:-} ]]; then return 0; fi
_SC_LIB_LOADED=1

SC_BE="" SC_ST="" SC_CRON="" SC_WIN="" SC_WHERE="" SC_SQ=""

sc_on_win() {
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}

sc_sq() { # text -> SC_SQ, single-quoted for sh
	SC_SQ=\'${1//\'/\'\\\'\'}\'
}

sc_backend() { # -> SC_BE
	if sc_on_win; then
		if command -v schtasks.exe >/dev/null 2>&1; then SC_BE=schtasks; else SC_BE=none; fi
	elif command -v crontab >/dev/null 2>&1; then
		SC_BE=crontab
	else
		SC_BE=none
	fi
}

sc_tagged() { # line tag : 0 when the crontab line carries this exact tag
	[[ $1 == *" # $2" || $1 == "# $2" ]]
}

sc_cron_without() { # tag -> stdout: the crontab minus the tagged line(s)
	local line
	crontab -l 2>/dev/null | while IFS= read -r line || [[ -n $line ]]; do
		sc_tagged "$line" "$1" && continue
		printf '%s\n' "$line"
	done
}

sc_state() { # tag -> SC_ST
	local line
	sc_backend
	case $SC_BE in
	schtasks)
		if MSYS_NO_PATHCONV=1 schtasks.exe /Query /TN "$1" >/dev/null 2>&1; then SC_ST=on; else SC_ST=off; fi
		;;
	crontab)
		SC_ST=off
		while IFS= read -r line || [[ -n $line ]]; do
			sc_tagged "$line" "$1" && SC_ST=on && break
		done <<EOF
$(crontab -l 2>/dev/null)
EOF
		;;
	*) SC_ST=na ;;
	esac
	return 0
}

sc_cmd() { # script args... -> SC_CRON (and SC_WIN on Windows)
	local a b root bw
	b=$(command -v bash 2>/dev/null)
	[[ -n $b ]] || b=/bin/bash
	sc_sq "$b"
	SC_CRON=$SC_SQ
	for a in "$@"; do
		sc_sq "$a"
		SC_CRON+=" $SC_SQ"
	done
	SC_WIN=""
	if sc_on_win; then
		root=$(cygpath -m / 2>/dev/null)
		bw="${root%/}/bin/bash.exe"
		[[ -f $bw ]] || bw=$BASH
		bw=$(cygpath -w "$bw" 2>/dev/null || printf '%s' "$bw")
		SC_WIN="\"$bw\""
		for a in "$@"; do
			# Paths go through cygpath -m (C:/...), which bash.exe accepts and
			# Task Scheduler does not mangle; other words are passed quoted.
			if [[ $a == /* && -e $a ]]; then a=$(cygpath -m "$a" 2>/dev/null || printf '%s' "$a"); fi
			SC_WIN+=" \"$a\""
		done
	fi
}

sc_gate() { # 1 in a dry run or read-only mode (lib/tui.sh "The gate"); works without that library
	local v on=${GATE:-}
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		for v in "${TOOLBOX_DRY:-}" "${TOOLBOX_READONLY:-}"; do
			case $v in "" | 0 | no | off | false) ;; *) on=1 ;; esac
		done
	fi
	[[ -n $on ]] || return 0
	printf 'nothing was changed: dry run or read-only mode\n' >&2
	return 1
}

sc_cron_put() { # tag schedule command : add or replace the tagged line
	local cur
	sc_gate || return 1
	cur=$(sc_cron_without "$1")
	{
		[[ -n $cur ]] && printf '%s\n' "$cur"
		printf '%s %s # %s\n' "$2" "$3" "$1"
	} | crontab -
}

sc_win_put() { # tag tr schedule-args... : create (or replace) the task
	local tag=$1 tr=$2
	shift 2
	sc_gate || return 1
	MSYS_NO_PATHCONV=1 schtasks.exe /Create /F "$@" /TN "$tag" /TR "$tr"
}

sc_daily() { # tag HH MM script args... : one daily run at HH:MM local time
	local tag=$1 hh=$2 mm=$3
	shift 3
	sc_backend
	sc_cmd "$@"
	case $SC_BE in
	schtasks) sc_win_put "$tag" "$SC_WIN" /SC DAILY /ST "$hh:$mm" ;;
	crontab) sc_cron_put "$tag" "$((10#$mm)) $((10#$hh)) * * *" "$SC_CRON >/dev/null 2>&1" ;;
	*) return 1 ;;
	esac
}

sc_remove() { # tag
	sc_gate || return 1
	sc_backend
	case $SC_BE in
	schtasks)
		MSYS_NO_PATHCONV=1 schtasks.exe /Query /TN "$1" >/dev/null 2>&1 || return 0
		MSYS_NO_PATHCONV=1 schtasks.exe /Delete /F /TN "$1"
		;;
	crontab)
		local cur
		cur=$(sc_cron_without "$1")
		# Never `crontab -r`: an empty crontab is installed instead.
		if [[ -n $cur ]]; then printf '%s\n' "$cur" | crontab -; else printf '' | crontab -; fi
		;;
	*) return 1 ;;
	esac
}

sc_where() { # tag -> SC_WHERE
	sc_backend
	case $SC_BE in
	schtasks) SC_WHERE="Task Scheduler task $1" ;;
	crontab) SC_WHERE="your crontab (line marked # $1)" ;;
	*) SC_WHERE="no scheduler (no crontab / schtasks here)" ;;
	esac
}

# --- Cron expressions (pure bash, no forks; cron and backup, also their --list) -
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

# --- Task Scheduler helpers (cron expression -> schtasks, long /TR, paths) ----
# sc_win_sched EXPR -> SC_WARGS (the /SC … schedule arguments) ; 1 + SC_WERR
#                      when Task Scheduler cannot express it (no month limits;
#                      every N minutes, hourly at :MM, daily, weekly on single
#                      days, or monthly on one day)
# sc_win_tr FILE NOTE SCRIPT ARGS… -> SC_WIN for `bash SCRIPT ARGS…`; when that
#                      /TR is longer than Task Scheduler takes (261, kept under
#                      256), writes FILE as a launcher (`exec bash 'SCRIPT'
#                      'ARG'…`, NOTE as its comment) and points SC_WIN at it.
#                      SC_LAUNCHER = FILE when used ; 1 when even that is too long
# sc_unwin PATH     -> SC_UW: on Windows C:\x or C:/x becomes /c/x (fork-free);
#                      unchanged elsewhere
SC_WARGS=() SC_WERR="" SC_LAUNCHER="" SC_UW=""

sc_win_sched() { # expr -> SC_WARGS ; 1 + SC_WERR when Task Scheduler cannot express it
	local e=$1 m h dom mon dow x out=""
	local -a ds=()
	SC_WARGS=() SC_WERR=""
	case $e in
	@hourly) e="0 * * * *" ;;
	@daily | @midnight) e="0 0 * * *" ;;
	@weekly) e="0 0 * * 0" ;;
	@monthly) e="0 0 1 * *" ;;
	esac
	read -r m h dom mon dow <<<"$e"
	if [[ $mon != "*" ]]; then
		SC_WERR="Task Scheduler cannot limit months here — use * for the month"
		return 1
	fi
	if [[ $h == "*" && $dom == "*" && $dow == "*" ]]; then
		if [[ $m =~ ^\*/([0-9]+)$ ]]; then
			SC_WARGS=(/SC MINUTE /MO "${BASH_REMATCH[1]}")
			return 0
		elif [[ $m =~ ^[0-9]+$ ]]; then
			printf -v x '00:%02d' "$((10#$m))"
			SC_WARGS=(/SC HOURLY /MO 1 /ST "$x")
			return 0
		fi
	fi
	if [[ $m =~ ^[0-9]+$ && $h =~ ^[0-9]+$ ]]; then
		printf -v x '%02d:%02d' "$((10#$h))" "$((10#$m))"
		if [[ $dom == "*" && $dow == "*" ]]; then
			SC_WARGS=(/SC DAILY /ST "$x")
			return 0
		elif [[ $dom == "*" ]]; then
			[[ $dow == 1-5 ]] && dow=1,2,3,4,5
			IFS=, read -r -a ds <<<"$dow"
			for e in "${ds[@]}"; do
				if ce_num "$e" dow; then
					case $((CE_N % 7)) in 0) out+="${out:+,}SUN" ;; 1) out+="${out:+,}MON" ;; 2) out+="${out:+,}TUE" ;;
					3) out+="${out:+,}WED" ;; 4) out+="${out:+,}THU" ;; 5) out+="${out:+,}FRI" ;; 6) out+="${out:+,}SAT" ;; esac
				else
					SC_WERR="weekday \"$e\" is not a single day"
					return 1
				fi
			done
			SC_WARGS=(/SC WEEKLY /D "$out" /ST "$x")
			return 0
		elif [[ $dow == "*" && $dom =~ ^[0-9]+$ ]]; then
			SC_WARGS=(/SC MONTHLY /D "$((10#$dom))" /ST "$x")
			return 0
		fi
	fi
	SC_WERR="Task Scheduler takes every N minutes, hourly, daily, weekly on days, or monthly on a day"
	return 1
}

sc_win_tr() { # file note script args... -> SC_WIN (+ SC_LAUNCHER) ; 1 when too long even so (SC_WIN_MAX, for a caller that adds to it)
	local f=$1 note=$2 a
	shift 2
	SC_LAUNCHER=""
	sc_cmd "$@"
	((${#SC_WIN} > ${SC_WIN_MAX:-255})) || return 0
	mkdir -p -- "${f%/*}" || return 1
	{
		printf '#!/usr/bin/env bash\n# %s\n' "$note"
		sc_sq "$1"
		printf 'exec bash %s' "$SC_SQ"
		shift
		for a in "$@"; do
			sc_sq "$a"
			printf ' %s' "$SC_SQ"
		done
		printf '\n'
	} >"$f" || return 1
	SC_LAUNCHER=$f
	sc_cmd "$f"
	((${#SC_WIN} <= ${SC_WIN_MAX:-255}))
}

sc_unwin() { # path -> SC_UW ; on Windows C:\x or C:/x becomes /c/x (fork-free)
	local p=$1 d up=ABCDEFGHIJKLMNOPQRSTUVWXYZ lo=abcdefghijklmnopqrstuvwxyz pre
	SC_UW=$p
	sc_on_win || return 0
	[[ $p == [A-Za-z]:[\\/]* || $p == [A-Za-z]: ]] || return 0
	d=${p:0:1}
	pre=${up%%"$d"*}
	[[ $pre != "$up" ]] && d=${lo:${#pre}:1}
	p=${p:2}
	SC_UW="/$d${p//\\//}"
}
