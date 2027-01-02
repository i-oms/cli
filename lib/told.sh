#!/usr/bin/env bash
# ============================================================================
#  lib/told.sh — what somebody was told last, so that a change is told once
#
#  A data library (no UI, no lib/tui.sh). td_send needs lib/notify.sh, loaded
#  and read by the caller (nt_init, nt_load); td_ping needs curl.
#
#    td_load FILE         read the records: TD_KEY TD_SAID TD_AT TD_WAIT …
#    td_save              write them back, for this account only; 1 = it could not
#    td_step KEY STATE NOW [HOLD] [REMIND]   one more look at KEY:
#                           STATE  o fine, w warning, c critical; anything else
#                                  is "not known" and changes nothing
#                           HOLD   a state counts after that many looks in a row (1)
#                           REMIND seconds until a standing problem is told again (0: never)
#                         -> TD_ACT: "" nothing to say, new (worse than what was
#                            told), up (fine again), again (still bad);
#                            TD_WANT: the state to tell; TD_I: the record
#    td_done I STATE NOW  it was told. Without this the next look says the same
#                         again, so what could not be sent is never lost.
#    td_wait I TEXT       why it was not told: shown to the user, kept in the file
#    td_drop KEY          forget it (switched off, muted, gone)
#    td_send CHANNEL TITLE BODY LEVEL   0 = sent, or below the channel's min= and
#                         so never wanted; 1 = due again (NT_ERR; empty when only
#                         the channel's quiet= or a dry run held it back)
#    td_ping_ok URL       0 when it can be pinged (https, no blanks or quotes)
#    td_ping_set URL FILE keep it, closed to others
#    td_ping FILE         ask it -> TD_RC (curl's code); 0 = a 2xx answer
#    td_ping_show FILE    -> TD_SH, the address without its secret part
#
#  A tool with two states (up, down) uses o and c; one with several channels puts
#  the channel in front of the key. Keys hold no "|" and no line break.
#
#  Bash 3.2-safe; no fork except in td_save, td_send and td_ping.
# ============================================================================
[[ -n ${_TOLD_LIB_LOADED:-} ]] && return 0
_TOLD_LIB_LOADED=1

TD_FILE="" TD_ACT="" TD_WANT=o TD_I=-1 TD_RC=0 TD_SH=""
# key, state told, state now, looks in a row in it, bad looks in a row, when told, why not told
TD_KEY=() TD_SAID=() TD_ST=() TD_N=() TD_BAD=() TD_AT=() TD_WAIT=()

td_load() { # file ; 1 when there is none yet
	local k a b n m t w
	TD_FILE=$1
	TD_KEY=() TD_SAID=() TD_ST=() TD_N=() TD_BAD=() TD_AT=() TD_WAIT=()
	[[ -r $1 && ! -L $1 ]] || return 1
	while IFS='|' read -r k a b n m t w; do
		[[ -n $k && $a == [owc] && $b == [owc] && $n$m =~ ^[0-9]+$ && $t =~ ^[0-9]{1,12}$ ]] || continue
		TD_KEY+=("$k") TD_SAID+=("$a") TD_ST+=("$b") TD_N+=("$((10#$n))") TD_BAD+=("$((10#${m:-0}))") TD_AT+=("$((10#$t))") TD_WAIT+=("$w")
	done <"$1"
	return 0
}

td_save() {
	local i tmp="$TD_FILE.$$"
	(
		umask 077
		set -C
		for ((i = 0; i < ${#TD_KEY[@]}; i++)); do
			[[ -n ${TD_KEY[i]} ]] || continue
			printf '%s|%s|%s|%s|%s|%s|%s\n' "${TD_KEY[i]}" "${TD_SAID[i]}" "${TD_ST[i]}" "${TD_N[i]}" "${TD_BAD[i]}" "${TD_AT[i]}" "${TD_WAIT[i]}"
		done >"$tmp"
	) 2>/dev/null && mv -f -- "$tmp" "$TD_FILE" 2>/dev/null && return 0
	rm -f -- "$tmp" 2>/dev/null
	return 1
}

td_find() { # key -> TD_I, 1 when it has no record
	for ((TD_I = 0; TD_I < ${#TD_KEY[@]}; TD_I++)); do
		[[ ${TD_KEY[TD_I]} == "$1" ]] && return 0
	done
	return 1
}

td_step() { # key state now [hold] [remind]
	local s=$2 now=$3 h=${4:-1} r=${5:-0} said n
	TD_ACT="" TD_WANT=o
	if ! td_find "$1"; then
		TD_KEY+=("$1") TD_SAID+=(o) TD_ST+=(o) TD_N+=(0) TD_BAD+=(0) TD_AT+=("$now") TD_WAIT+=("")
	fi
	said=${TD_SAID[TD_I]}
	TD_WANT=$said
	case $s in o | w | c) ;; *) return 0 ;; esac
	if [[ ${TD_ST[TD_I]} == "$s" ]]; then TD_N[TD_I]=$((TD_N[TD_I] + 1)); else TD_ST[TD_I]=$s TD_N[TD_I]=1; fi
	if [[ $s == o ]]; then TD_BAD[TD_I]=0; else TD_BAD[TD_I]=$((TD_BAD[TD_I] + 1)); fi
	n=${TD_N[TD_I]}
	TD_WAIT[TD_I]=""
	# The clock went back: count from now, or a reminder would wait for the old time.
	((TD_AT[TD_I] > now)) && TD_AT[TD_I]=$now
	if ((n >= h)); then
		TD_WANT=$s
	elif [[ $said == o ]] && ((TD_BAD[TD_I] >= h)); then
		TD_WANT=w # it moves between warning and critical, but it is never fine
	fi
	case $said$TD_WANT in
	ow | oc | wc) TD_ACT=new ;;
	wo | co) TD_ACT=up ;;
	cw) TD_SAID[TD_I]=w ;; # better, not fine: no message
	oo) ;;
	*) [[ $s != o ]] && ((r > 0 && now - TD_AT[TD_I] >= r)) && TD_ACT=again ;;
	esac
	[[ -z $TD_ACT && $s != "$TD_WANT" ]] && TD_WAIT[TD_I]="seen $n of $h times in a row"
	return 0
}

td_done() { # index state now
	TD_SAID[$1]=$2 TD_AT[$1]=$3 TD_WAIT[$1]=""
}

td_wait() { # index text
	local t=${2//|//}
	TD_WAIT[$1]=${t//[[:cntrl:]]/ }
}

td_drop() { # key
	td_find "$1" && TD_KEY[TD_I]=""
	return 0
}

td_send() { # channel title body level
	local i
	NT_ERR=""
	if nt_find "$1"; then
		nt_opt "${NT_OPT[$NT_I]}" min ok
		nt_rank "$NT_OV"
		i=$NT_RK
		nt_rank "$4"
		((NT_RK < i)) && return 0
	fi
	nt_send "$1" "$2" "$3" "$4"
}

# --- The ping: a monitor elsewhere notices when it stops ------------------------
td_ping_ok() { # url
	[[ $1 =~ ^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[^[:space:][:cntrl:]\"\\]*)?$ ]]
}

td_ping_set() { # url file
	td_ping_ok "$1" || return 1
	rm -f -- "$2.$$" 2>/dev/null
	# The address is the password: curl reads it from the file, never from argv.
	(umask 077 && set -C && printf 'url = "%s"\n' "$1" >"$2.$$") 2>/dev/null && mv -f -- "$2.$$" "$2" 2>/dev/null && return 0
	rm -f -- "$2.$$" 2>/dev/null
	return 1
}

td_ping_show() { # file
	local l=""
	TD_SH=""
	[[ -r $1 ]] && IFS= read -r l <"$1"
	l=${l#*://}
	l=${l%%[/\"]*}
	[[ -n $l ]] && TD_SH="https://$l/***"
	return 0
}

td_ping() { # file
	command -v curl >/dev/null 2>&1 || {
		TD_RC=127
		return 1
	}
	curl -q -s -f --globoff --proto '=https' --connect-timeout 5 --max-time 10 --retry 2 --retry-max-time 20 -o /dev/null -K "$1" </dev/null >/dev/null 2>&1
	TD_RC=$?
	((TD_RC == 0))
}
