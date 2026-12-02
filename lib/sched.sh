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
#  Bash 3.2-safe; BSD and busybox userland.
# ============================================================================

if [[ -n ${_SC_LIB_LOADED:-} ]]; then return 0; fi
_SC_LIB_LOADED=1

SC_BE="" SC_ST="" SC_CRON="" SC_WIN="" SC_WHERE="" SC_SQ=""

sc_on_win() { case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac; return 1; }

sc_sq() { # text -> SC_SQ, single-quoted for sh
	SC_SQ="'${1//\'/\'\\\'\'}'"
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

sc_cron_put() { # tag schedule command : add or replace the tagged line
	local cur
	cur=$(sc_cron_without "$1")
	{
		[[ -n $cur ]] && printf '%s\n' "$cur"
		printf '%s %s # %s\n' "$2" "$3" "$1"
	} | crontab -
}

sc_win_put() { # tag tr schedule-args... : create (or replace) the task
	local tag=$1 tr=$2
	shift 2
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
