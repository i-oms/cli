#!/usr/bin/env bash
# ============================================================================
#  lib/check.sh — the --check contract, for cron, CI and monitoring
#
#  A data library (no UI, no lib/tui.sh); it needs lib/util.sh for --json and
#  lib/notify.sh for --notify. A tool's tool_check scans once and reports:
#
#    ck_begin TOOL ARGS…    parse the flags; 1 = stop, return $CK_RC
#    ck_want NAME           0 when NAME was asked for, or nothing was named
#    ck_add LEVEL NAME TEXT LEVEL: ok | warn | crit | unknown | na. A finding whose
#                           NAME was not asked for is dropped. na = this system can
#                           never tell: unknown when asked for by name, else dropped.
#    ck_end                 print the findings; the exit code is its status
#    ck_level N WARN CRIT   -> CK_LV for a value that is bad when high
#    ck_num VAR DEFAULT     a threshold from the environment -> CK_N
#
#  Usage of every tool:  --check [NAME…] [--quiet] [--json] [--notify CHANNEL]
#  Exit: 0 ok · 1 warning · 2 critical · 3 unknown (could not look, a name that
#  does not exist, or a wrong flag). Critical wins, then warning, then unknown:
#  a check that could not run never hides a problem, and never says ok.
#  Only problems are printed, then one summary line (not with --quiet).
#  Nothing is ever asked, and no terminal is needed.
# ============================================================================
[[ -n ${_CHECK_LIB_LOADED:-} ]] && return 0
_CHECK_LIB_LOADED=1

ck_begin() { # tool args...
	local a
	CK_TOOL=$1 CK_RC=3 CK_QUIET=0 CK_JSON=0 CK_CH=""
	CK_ONLY=() CK_HIT=() CK_L=() CK_N_=() CK_T=()
	shift
	while (($#)); do
		a=$1
		shift
		case $a in
		--quiet | -q) CK_QUIET=1 ;;
		--json) CK_JSON=1 ;;
		--notify)
			CK_CH=${1:-}
			if [[ -z $CK_CH || $CK_CH == -* ]]; then
				printf '%s: --notify needs a channel (./cli.sh notify)\n' "$CK_TOOL" >&2
				return 1
			fi
			shift
			;;
		-*)
			printf '%s: --check does not know %s\n' "$CK_TOOL" "$a" >&2
			return 1
			;;
		*) CK_ONLY+=("$a") CK_HIT+=(0) ;;
		esac
	done
	if ((CK_JSON)) && [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf '%s: --json needs lib/util.sh from the toolbox\n' "$CK_TOOL" >&2
		return 1
	fi
	return 0
}

ck_want() { # name
	local i
	((${#CK_ONLY[@]})) || return 0
	for ((i = 0; i < ${#CK_ONLY[@]}; i++)); do
		[[ ${CK_ONLY[$i]} == "$1" ]] || continue
		CK_HIT[i]=1
		return 0
	done
	return 1
}

ck_add() { # level name text
	# "-" is the tool itself: said whatever was asked for.
	[[ $2 == - ]] || ck_want "$2" || return 0
	if [[ $1 == na ]]; then
		((${#CK_ONLY[@]})) || return 0
		shift
		set -- unknown "$@"
	fi
	CK_L+=("$1") CK_N_+=("${2//[[:cntrl:]]/ }") CK_T+=("${3//[[:cntrl:]]/ }")
}

ck_num() { # variable default -> CK_N
	CK_N=${!1:-}
	[[ $CK_N =~ ^[0-9]{1,9}$ ]] || CK_N=$2
	CK_N=$((10#$CK_N))
}

ck_level() { # value warn crit -> CK_LV
	CK_LV=ok
	(($1 >= $2)) && CK_LV=warn
	(($1 >= $3)) && CK_LV=crit
	return 0
}

ck_end() {
	local i a l nc=0 nw=0 nu=0 w names="" body="" root=${BASH_SOURCE[0]%/*}/..
	for ((i = 0; i < ${#CK_ONLY[@]}; i++)); do
		((CK_HIT[i])) && continue
		CK_L+=(unknown) CK_N_+=("${CK_ONLY[$i]//[[:cntrl:]]/ }") CK_T+=("nothing has this name")
	done
	for ((i = 0; i < ${#CK_L[@]}; i++)); do
		case ${CK_L[$i]} in crit) nc=$((nc + 1)) ;; warn) nw=$((nw + 1)) ;; unknown) nu=$((nu + 1)) ;; *) continue ;; esac
		names+="${names:+, }${CK_N_[$i]}"
	done
	if ((nc)); then
		CK_RC=2 w=critical
	elif ((nw)); then
		CK_RC=1 w=warning
	elif ((nu)); then
		CK_RC=3 w=unknown
	else CK_RC=0 w=ok; fi
	for a in crit warn unknown; do # worst first
		for ((i = 0; i < ${#CK_L[@]}; i++)); do
			[[ ${CK_L[$i]} == "$a" ]] || continue
			printf -v l '%-8s %-28s %s' "$a" "${CK_N_[$i]}" "${CK_T[$i]}"
			body+="$l"$'\n'
		done
	done
	if ((CK_JSON)); then
		js_open "$CK_TOOL"
		js_val status "$w" critical# "$nc" warning# "$nw" unknown# "$nu"
		js_table findings
		for ((i = 0; i < ${#CK_L[@]}; i++)); do
			((CK_QUIET)) && [[ ${CK_L[$i]} == ok ]] && continue
			js_row level "${CK_L[$i]}" name "${CK_N_[$i]}" text "${CK_T[$i]}"
		done
		js_close
	else
		printf '%s' "$body"
		((CK_QUIET)) || printf '%s: %s (%s critical, %s warning, %s unknown, %s checked)\n' \
			"$CK_TOOL" "$w" "$nc" "$nw" "$nu" "${#CK_L[@]}"
	fi
	if [[ -n $CK_CH ]] && ((CK_RC)); then
		w=warn
		((nc)) && w=crit
		NT_ERR="needs lib/notify.sh from the toolbox"
		# shellcheck source=lib/notify.sh
		[[ -r $root/lib/notify.sh ]] && . "$root/lib/notify.sh"
		if [[ -z ${_NOTIFY_LIB_LOADED:-} ]] || ! { nt_init "$root" && nt_load; }; then
			i=1
		else
			nt_send "$CK_CH" "${HOSTNAME:-host}: $CK_TOOL $([[ $w == crit ]] && echo critical || echo warning) ($names)" "$body" "$w"
			i=$?
		fi
		# The message failed, the check did not: its own code stays.
		case $i in 0 | 3) ;; *) printf '%s: not sent to %s: %s\n' "$CK_TOOL" "$CK_CH" "$NT_ERR" >&2 ;; esac
	fi
	return "$CK_RC"
}
