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
SURV=""   # pids still running after pk_alive_many / pk_wait_gone
PK_RES="" # pk_escalate: ended | kept | forced | survived
PKC=()    # pk_signal_argv: the command line

# Processes whose loss takes the machine or the user's session down: acting
# on one needs its pid typed back. One list for every tool (Linux, macOS,
# Windows names together; a name only matches on its own system).
PK_CRITICAL=" init systemd launchd kernel_task sshd dockerd containerd dbus-daemon systemd-journald systemd-logind WindowServer loginwindow System Registry smss.exe csrss.exe wininit.exe winlogon.exe services.exe lsass.exe svchost.exe explorer.exe dwm.exe com.docker.backend.exe "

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
	local fn=$1 pids=$2 n
	# shellcheck disable=SC2086
	if "$fn" TERM $pids || ! pk_on_win; then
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
	# shellcheck disable=SC2086
	"$fn" KILL $SURV
	if pk_wait_gone "$SURV" 3; then
		PK_RES=forced
		return 0
	fi
	PK_RES=survived
	return 1
}
