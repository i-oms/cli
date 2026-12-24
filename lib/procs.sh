#!/usr/bin/env bash
# ============================================================================
#  lib/procs.sh — ending processes safely, shared by the proc and ports tools
#
#  What both tools need when they end a process: is it still running, wait
#  for it to go, the signal command line for this OS, the guard lists (the
#  system's own pids, processes that take the machine or the session down),
#  the typed-pid confirmation and the TERM → wait → KILL escalation.
#
#  Contract (AGENTS.md §2/§8): sourcing is inert (functions and defaults
#  only). The tool sets PK_WIN_FN to the name of a predicate that says
#  whether the Windows process table is in use (proc: its backend; ports:
#  the host), and defines `wcmd` (MSYS argument conversion off), which the
#  Windows command lines start with so its cmd_label can drop it. Only
#  pk_escalate and pk_typed talk to the user; they run in the open terminal
#  (between term_open and term_close) and use ask / confirm_yes from
#  lib/tui.sh. No forks except the liveness checks and the commands
#  themselves; never on the render path.
# ============================================================================

[[ -n ${_PK_LIB_LOADED:-} ]] && return 0
_PK_LIB_LOADED=1

PK_WIN_FN=${PK_WIN_FN:-}
SURV=""                                      # pids still running after pk_alive_many / pk_wait_gone
PK_RES=""                                    # pk_escalate: ended | kept | forced | survived
PKC=()                                       # pk_signal_argv: the command line
PK_ST="" PK_OK="" PK_GONE="" PK_TL="" PKN="" # pk_stamp / pk_keep_same / pk_win_name

# Processes whose loss takes the machine or the user's session down: acting
# on one needs its pid typed back. One list for every tool (Linux, macOS,
# Windows names together; a name only matches on its own system).
PK_CRITICAL=" init systemd launchd kernel_task sshd dockerd containerd dbus-daemon systemd-journald systemd-journal systemd-logind WindowServer loginwindow System Registry smss.exe csrss.exe wininit.exe winlogon.exe services.exe lsass.exe svchost.exe explorer.exe dwm.exe com.docker.backend.exe "

pk_on_win() { # 0 when the Windows process table is in use
	if [[ -n $PK_WIN_FN ]]; then
		"$PK_WIN_FN"
		return
	fi
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}

pk_sys_pid() { # pid mode : 0 when the pid is the system itself
	# mode: linux (0 1 2), bsd (0 1), win (0 4), any (0 1 4)
	case ${2:-any} in
	linux) [[ $1 == 0 || $1 == 1 || $1 == 2 ]] ;;
	bsd) [[ $1 == 0 || $1 == 1 ]] ;;
	win) [[ $1 == 0 || $1 == 4 ]] ;;
	*) [[ $1 == 0 || $1 == 1 || $1 == 4 ]] ;;
	esac
}

pk_critical() { # name : 0 when it is on PK_CRITICAL
	[[ $PK_CRITICAL == *" $1 "* ]]
}

pk_alive_many() { # "pid pid" -> SURV (still running; zombies count as gone)
	local p o l
	SURV=""
	if pk_on_win; then
		o=$(MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' tasklist.exe /FO CSV /NH 2>/dev/null)
		for p in $1; do [[ $o == *"\",\"$p\",\""* ]] && SURV+="$p "; done
		return 0
	fi
	for p in $1; do
		if [[ -d /proc/self ]]; then
			[[ -r /proc/$p/stat ]] || continue
			read -r l <"/proc/$p/stat" 2>/dev/null || continue
			l=${l##*) }
			[[ ${l:0:1} == Z ]] && continue
			SURV+="$p "
		else
			o=$(ps -o state= -p "$p" 2>/dev/null)
			[[ -n $o && $o != Z* ]] && SURV+="$p "
		fi
	done
	return 0
}

# A pid is only a number: between the scan that listed a process and the
# signal, the process can end and the system can hand its pid to another
# one. So a signal is sent only to a pid that is still the process the user
# saw (pk_keep_same, by name) and, across the KILL question, still the same
# process that got TERM (pk_stamp, by start time).
pk_win_name() { # pid (PK_TL: tasklist /FO CSV /NH) -> PKN, its image name; 1 when not running
	# The pid is the second cell of a row; the same number in a later cell
	# (the session number) is skipped.
	local rest=$'\n'$PK_TL pre
	PKN=""
	while [[ $rest == *"\",\"$1\",\""* ]]; do
		pre=${rest%%"\",\"$1\",\""*}
		rest=${rest#*"\",\"$1\",\""}
		pre=${pre##*$'\n'}
		if [[ $pre == \"* && ${pre#\"} != *\"* ]]; then
			PKN=${pre#\"}
			return 0
		fi
	done
	return 1
}

pk_stamp() { # "pid pid" -> PK_ST ("pid:id pid:id"): what tells a process from its pid's next owner
	local p o l
	PK_ST=""
	if pk_on_win; then
		# tasklist has no start time: the image name is the identity here.
		PK_TL=$(MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' tasklist.exe /FO CSV /NH 2>/dev/null)
		for p in $1; do
			pk_win_name "$p" && PK_ST+="$p:${PKN// /_} "
		done
		return 0
	fi
	for p in $1; do
		if [[ -d /proc/self ]]; then
			[[ -r /proc/$p/stat ]] || continue
			read -r l <"/proc/$p/stat" 2>/dev/null || continue
			l=${l##*) }
			set -f
			# shellcheck disable=SC2086
			set -- "$1" $l
			set +f
			PK_ST+="$p:${21:-} " # field 22 of stat: the start time in clock ticks
		else
			o=$(ps -o lstart= -p "$p" 2>/dev/null) || continue
			[[ -n $o ]] && PK_ST+="$p:${o// /_} "
		fi
	done
	return 0
}

pk_keep_same() { # pid name [pid name]... -> PK_OK ("pid pid": still that process), PK_GONE (the rest)
	# A name the scan cut short (15 characters on Linux, 9 in lsof) matches
	# as a prefix; an unknown name ("") cannot be checked and passes.
	local p n c l nc=0
	PK_OK="" PK_GONE=""
	if pk_on_win; then
		PK_TL=$(MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' tasklist.exe /FO CSV /NH 2>/dev/null)
		shopt -q nocasematch || nc=1
		shopt -s nocasematch
	fi
	while (($# >= 2)); do
		p=$1 n=$2 c=""
		shift 2
		if [[ -z $n ]]; then
			PK_OK+="$p "
			continue
		fi
		if pk_on_win; then
			pk_win_name "$p" && c=$PKN
		elif [[ -d /proc/self ]]; then
			if [[ -r /proc/$p/stat ]] && read -r l <"/proc/$p/stat" 2>/dev/null; then
				c=${l#*\(}
				c=${c%)*}
			fi
		else
			c=$(ps -o ucomm= -p "$p" 2>/dev/null)
			c=${c%"${c##*[! ]}"}
		fi
		if [[ -n $c && ($c == "$n"* || $n == "$c"*) ]]; then PK_OK+="$p "; else PK_GONE+="$p "; fi
	done
	((nc)) && shopt -u nocasematch
	return 0
}

pk_wait_gone() { # "pids" seconds -> 0 once all are gone; SURV = the rest
	local t0=$SECONDS
	while :; do
		pk_alive_many "$1"
		[[ -z $SURV ]] && return 0
		((SECONDS - t0 >= $2)) && return 1
		sleep 0.3
	done
}

pk_signal_argv() { # SIGNAL pid... -> PKC, the command that sends it
	# SIGNAL: a signal name; on Windows TERM (close), KILL (/F), TREE (/T)
	# and TREEKILL (/T /F) map to taskkill.
	local sig=$1 p
	shift
	if pk_on_win; then
		PKC=(wcmd taskkill.exe)
		[[ $sig == KILL ]] && PKC+=(/F)
		[[ $sig == TREE || $sig == TREEKILL ]] && PKC+=(/T)
		[[ $sig == TREEKILL ]] && PKC+=(/F)
		for p in "$@"; do PKC+=(/PID "$p"); done
	else
		PKC=(kill -s "$sig" "$@")
	fi
}

pk_typed() { # want prompt : the typed confirmation -> 0 when the answer matches
	local a
	ask a "$2"
	[[ $a == "$1" ]]
}

pk_escalate() { # sendfn "pids" : TERM, wait 3 s, offer KILL, wait 3 s
	# sendfn SIGNAL pid... sends a signal (the tool decides about sudo and
	# shows the command). -> PK_RES (ended | kept | forced | survived), SURV.
	local fn=$1 pids=$2 n st p keep=""
	# shellcheck disable=SC2086
	"$fn" TERM $pids
	st=$?
	if [[ -n ${GATE:-} ]]; then # nothing was sent: nothing to wait for or force
		SURV=$pids PK_RES=kept
		return 1
	fi
	if ((st == 0)) || ! pk_on_win; then
		if pk_wait_gone "$pids" 3; then
			PK_RES=ended
			return 0
		fi
		printf '  %sStill running after 3 s: %s%s\n' "$YE" "${SURV% }" "$R"
	else
		# taskkill without /F refuses console programs at once: no point waiting.
		printf '  %sIt did not accept a graceful close.%s\n' "$YE" "$R"
		pk_alive_many "$pids"
		[[ -z $SURV ]] && SURV=$pids
	fi
	pk_stamp "$SURV"
	st=" $PK_ST"
	set -- $SURV
	n=$#
	if ((n == 1)); then
		confirm_yes "  Force it (KILL — no cleanup)? [y/N] "
	else
		confirm_yes "  Force them (KILL — no cleanup)? [y/N] "
	fi || {
		PK_RES=kept
		return 1
	}
	# The question can wait for any length of time: KILL only what is still
	# the process that got TERM.
	pk_stamp "$SURV"
	for p in $PK_ST; do
		if [[ $st == *" $p "* ]]; then
			keep+="${p%%:*} "
		else
			printf '  %spid %s is another process now — left alone.%s\n' "$YE" "${p%%:*}" "$R"
		fi
	done
	SURV=$keep
	if [[ -z $SURV ]]; then
		PK_RES=ended
		return 0
	fi
	# shellcheck disable=SC2086
	"$fn" KILL $SURV
	if pk_wait_gone "$SURV" 3; then
		PK_RES=forced
		return 0
	fi
	PK_RES=survived
	return 1
}
