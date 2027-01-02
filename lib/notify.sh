#!/usr/bin/env bash
# ============================================================================
#  lib/notify.sh — send a message to a chat, a phone, a mailbox or a command
#
#  A data library (no UI, no lib/tui.sh). It needs lib/util.sh (ut_json,
#  ut_tmo) and, for the web kinds, curl.
#
#    nt_init ROOT       where notify.conf and notify.state live (NOTIFY_CONF
#                       and NOTIFY_STATE override them)
#    nt_load            read the channels: NT_NAME NT_KIND NT_OPT NT_TGT;
#                       1 and NT_ERR when the file is refused or damaged
#    nt_find NAME       -> NT_I, 1 when there is no such channel
#    nt_check KIND TGT OPT   1 and NT_ERR when a channel is not usable
#    nt_save            write the arrays back (0600)
#    nt_send NAME TITLE BODY LEVEL [force]   LEVEL: ok | info | warn | crit
#                       0 sent, 1 failed (NT_ERR), 2 no such channel,
#                       3 held back (below min=, or the same title was sent
#                       less than quiet= minutes ago; "force" skips both)
#    nt_show I          -> NT_SH: the target without its secret part
#
#  notify.conf, one channel per line:   name|kind|options|target
#    kind     ntfy | slack | discord | teams | webhook | mail | command
#    options  words: min=warn  quiet=15 (minutes)  token=… (ntfy, webhook)
#    target   the rest of the line: a URL, a mail address or a command
#
#  A webhook URL is a password: whoever has it can post. So the file must be
#  the user's own and closed to others, URL and body reach curl on stdin
#  (never in argv, where `ps` shows them), and nothing prints a target whole.
#  TLS is always verified, redirects are not followed, ~/.curlrc is not read.
# ============================================================================
[[ -n ${_NOTIFY_LIB_LOADED:-} ]] && return 0
_NOTIFY_LIB_LOADED=1

NT_KINDS="ntfy slack discord teams webhook mail command"
NT_TMO=10 # seconds for one send
NT_NAME=() NT_KIND=() NT_OPT=() NT_TGT=()
NT_CONF="" NT_STATE="" NT_ERR="" NT_I=-1

nt_init() { # root
	NT_CONF=${NOTIFY_CONF:-$1/notify.conf}
	NT_STATE=${NOTIFY_STATE:-$1/notify.state}
}

nt_opt() { # options key default -> NT_OV
	local w IFS=' '
	NT_OV=$3
	set -f
	for w in $1; do [[ $w == "$2="* ]] && NT_OV=${w#*=}; done
	set +f
}

nt_closed() { # file : the user's own regular file, no access for others
	local m
	NT_ERR=""
	if [[ -L $1 || ! -f $1 ]]; then
		NT_ERR="$1 is not a regular file"
		return 1
	fi
	# Git Bash cannot show NTFS rights as a mode: the profile folder guards it.
	case ${OSTYPE:-} in msys* | cygwin*) return 0 ;; esac
	if [[ ! -O $1 ]]; then
		NT_ERR="$1 belongs to another user"
		return 1
	fi
	m=$(LC_ALL=C ls -ld "$1" 2>/dev/null)
	case $m in
	-???------*) return 0 ;;
	esac
	NT_ERR="$1 is open to other users: chmod 600 it (it holds secrets)"
	return 1
}

nt_url() { # url : https, or http to this machine only
	local h
	[[ $1 == *[[:space:][:cntrl:]]* ]] && return 1
	case $1 in
	https://?*) return 0 ;;
	http://*)
		h=${1#http://}
		h=${h%%[/?#]*}
		case $h in *@*) return 1 ;; esac
		case $h in
		localhost | 127.0.0.1 | '[::1]') return 0 ;;
		localhost:* | 127.0.0.1:* | '[::1]:'*)
			h=${h##*:}
			[[ -n $h && $h != *[!0-9]* ]] && return 0 # a bare return in a trap gives an older status
			;;
		esac
		;;
	esac
	return 1
}

nt_check() { # kind target options
	local w IFS=' '
	NT_ERR=""
	case $1 in
	ntfy | slack | discord | teams | webhook)
		if ! nt_url "$2"; then
			NT_ERR="needs an https:// address (http:// only for localhost)"
			return 1
		fi
		if [[ $1 == ntfy ]]; then
			w=${2#*://}
			case ${w#*/} in "$w" | "" | *[/?#]*)
				NT_ERR="needs the topic address, like https://ntfy.sh/my-topic"
				return 1
				;;
			esac
		fi
		;;
	mail)
		if [[ ! $2 =~ ^[A-Za-z0-9._%+][A-Za-z0-9._%+-]*(@[A-Za-z0-9][A-Za-z0-9.-]*)?$ ]]; then
			NT_ERR="needs one mail address"
			return 1
		fi
		;;
	command)
		if [[ -z ${2//[[:space:]]/} || $2 == *[[:cntrl:]]* ]]; then
			NT_ERR="needs a command on one line"
			return 1
		fi
		;;
	*)
		NT_ERR="unknown kind; one of: $NT_KINDS"
		return 1
		;;
	esac
	set -f
	for w in $3; do
		case $w in
		min=ok | min=info | min=warn | min=crit) ;;
		quiet=*) [[ $w =~ ^quiet=[0-9]{1,5}$ ]] || NT_ERR="quiet= needs minutes" ;;
		token=*) [[ $w =~ ^token=[A-Za-z0-9._~+/=-]+$ ]] || NT_ERR="token= has a character a token cannot have" ;;
		*) NT_ERR="unknown option: ${w%%=*}" ;;
		esac
	done
	set +f
	[[ -z $NT_ERR ]]
}

nt_load() {
	local n k o t ln=0
	NT_NAME=() NT_KIND=() NT_OPT=() NT_TGT=() NT_ERR=""
	[[ -e $NT_CONF || -L $NT_CONF ]] || return 0
	nt_closed "$NT_CONF" || return 1
	while IFS='|' read -r n k o t || [[ -n $n ]]; do
		ln=$((ln + 1))
		n=${n%$'\r'} t=${t%$'\r'}
		[[ -z $n || $n == \#* ]] && continue
		if [[ ! $n =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || ! nt_check "$k" "$t" "$o"; then
			NT_ERR="notify.conf line $ln: ${NT_ERR:-bad channel name}"
			NT_NAME=() NT_KIND=() NT_OPT=() NT_TGT=()
			return 1
		fi
		NT_NAME+=("$n") NT_KIND+=("$k") NT_OPT+=("$o") NT_TGT+=("$t")
	done <"$NT_CONF"
	return 0
}

nt_find() { # name
	for ((NT_I = 0; NT_I < ${#NT_NAME[@]}; NT_I++)); do
		[[ ${NT_NAME[$NT_I]} == "$1" ]] && return 0
	done
	NT_I=-1
	return 1
}

nt_put() { # file : stdin replaces it, closed to others from the first byte
	local tmp="$1.tmp.$$"
	rm -f -- "$tmp"
	if (umask 077 && set -C && cat >"$tmp") 2>/dev/null && mv -f -- "$tmp" "$1" 2>/dev/null; then return 0; fi
	rm -f -- "$tmp"
	NT_ERR="cannot write $1"
	return 1
}

nt_save() {
	local i
	{
		printf '# Notification channels: name|kind|options|target   (toolbox notify)\n'
		printf '# Secrets inside. Keep it closed to others (chmod 600).\n'
		for ((i = 0; i < ${#NT_NAME[@]}; i++)); do
			[[ -n ${NT_NAME[$i]} ]] || continue # removed
			printf '%s|%s|%s|%s\n' "${NT_NAME[$i]}" "${NT_KIND[$i]}" "${NT_OPT[$i]}" "${NT_TGT[$i]}"
		done
	} | nt_put "$NT_CONF"
}

nt_show() { # index -> NT_SH
	local t=${NT_TGT[$1]} h
	case ${NT_KIND[$1]} in
	mail) NT_SH=$t ;;
	command)
		h=${t%%[[:space:]]*}
		NT_SH=$h
		[[ $h == *=* ]] && NT_SH="***"
		[[ $t != "$h" ]] && NT_SH+=" ***"
		;;
	*)
		h=${t#*://}
		h=${h%%[/?#]*}
		NT_SH="${t%%://*}://${h##*@}/***"
		;;
	esac
}

nt_rank() { # level -> NT_RK
	case $1 in crit) NT_RK=3 ;; warn) NT_RK=2 ;; info) NT_RK=1 ;; *) NT_RK=0 ;; esac
}

nt_key() { # name title -> NT_KY: what the state file knows a message by
	NT_KY=$(printf '%s|%s' "$1" "$2" | cksum)
	NT_KY="$1 ${NT_KY%% *}"
}

nt_recent() { # minutes : 0 when NT_KY was sent less than that ago
	local at key now
	[[ -f $NT_STATE && ! -L $NT_STATE && $1 -gt 0 ]] || return 1
	now=$(date +%s)
	while read -r at key; do
		[[ $key == "$NT_KY" && $at =~ ^[0-9]{1,12}$ ]] || continue
		((now >= at && now - at < 10#$1 * 60)) && return 0
	done <"$NT_STATE"
	return 1
}

nt_mark() { # remember NT_KY as sent now; entries older than the longest quiet= go
	local at key now
	now=$(date +%s)
	{
		if [[ -f $NT_STATE && ! -L $NT_STATE ]]; then
			while read -r at key; do
				[[ $key != "$NT_KY" && $at =~ ^[0-9]{1,12}$ ]] || continue
				((now - at < 6000000)) && printf '%s %s\n' "$at" "$key"
			done <"$NT_STATE"
		fi
		printf '%s %s\n' "$now" "$NT_KY"
	} | nt_put "$NT_STATE"
}

nt_cq() { # text -> NT_CQ: a quoted value of a curl config file
	local s=$1 bs='\' qt='"'
	s=${s//"$bs"/"$bs$bs"}
	s=${s//"$qt"/"$bs$qt"}
	NT_CQ=$qt$s$qt
}

nt_post() { # url json token : 0 on a 2xx answer
	local code rc
	local -a np=()
	[[ $1 != http:* ]] || np=(--noproxy '*') # to this machine only (nt_url): no proxy has to read it
	if ! command -v curl >/dev/null 2>&1; then
		NT_ERR="curl not found"
		return 1
	fi
	code=$(
		{
			nt_cq "$1"
			printf 'url = %s\n' "$NT_CQ"
			# ut_json left no raw control character in the body: one line.
			nt_cq "$2"
			printf 'data = %s\n' "$NT_CQ"
			printf 'header = "Content-Type: application/json"\n'
			if [[ -n $3 ]]; then
				nt_cq "Authorization: Bearer $3"
				printf 'header = %s\n' "$NT_CQ"
			fi
		} | curl -q -s ${np[@]+"${np[@]}"} --globoff --proto '=http,https' --connect-timeout 5 --max-time "$NT_TMO" \
			-o /dev/null -w '%{http_code}' -K - 2>/dev/null
	)
	rc=$?
	if ((rc != 0)); then
		case $rc in
		6) NT_ERR="the server name does not resolve" ;;
		7) NT_ERR="could not connect" ;;
		28) NT_ERR="no answer within ${NT_TMO}s" ;;
		35 | 51 | 58 | 60 | 77) NT_ERR="the TLS connection or certificate was refused (curl $rc)" ;;
		*) NT_ERR="curl failed ($rc)" ;;
		esac
		return 1
	fi
	[[ $code == 2[0-9][0-9] ]] && return 0
	NT_ERR="the server answered $code"
	return 1
}

nt_mail() { # address title body
	if command -v mail >/dev/null 2>&1; then
		printf '%s\n' "$3" | ut_tmo "$NT_TMO" mail -s "$2" "$1" >/dev/null 2>&1 && return 0
		NT_ERR="mail failed"
	elif command -v sendmail >/dev/null 2>&1; then
		printf 'To: %s\nSubject: %s\nContent-Type: text/plain; charset=UTF-8\n\n%s\n' "$1" "$2" "$3" |
			ut_tmo "$NT_TMO" sendmail -t >/dev/null 2>&1 && return 0
		NT_ERR="sendmail failed"
	else
		NT_ERR="neither mail nor sendmail found"
	fi
	return 1
}

nt_send() { # name title body level [force]
	local kind tgt opt tok title=$2 body=$3 lv=${4:-info} t j rc
	NT_ERR=""
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		NT_ERR="needs lib/util.sh from the toolbox"
		return 1
	fi
	if ! nt_find "$1"; then
		NT_ERR="no channel named $1"
		return 2
	fi
	[[ ${GATE:-} == dry ]] && return 3 # held back; read-only mode sends (nothing changes here)
	kind=${NT_KIND[$NT_I]} tgt=${NT_TGT[$NT_I]} opt=${NT_OPT[$NT_I]}
	title=${title//[[:cntrl:]]/ }
	((${#title} > 200)) && title="${title:0:199}…"
	((${#body} > 3500)) && body="${body:0:3500}"$'\n…'
	nt_key "$1" "$title"
	if [[ ${5:-} != force ]]; then
		nt_opt "$opt" min ok
		nt_rank "$NT_OV"
		j=$NT_RK
		nt_rank "$lv"
		((NT_RK < j)) && return 3
		nt_opt "$opt" quiet 15
		nt_recent "$NT_OV" && return 3
	fi
	nt_opt "$opt" token ""
	tok=$NT_OV
	case $kind in
	ntfy) # JSON goes to the server's root, the topic inside
		ut_json "${tgt##*/}"
		j="{\"topic\":$UT_JS"
		ut_json "$title"
		j+=",\"title\":$UT_JS"
		ut_json "$body"
		j+=",\"message\":$UT_JS"
		case $lv in crit) t=5 ;; warn) t=4 ;; *) t=3 ;; esac
		nt_post "${tgt%/*}/" "$j,\"priority\":$t}" "$tok"
		;;
	slack) # & < > are Slack's control characters: "<!channel>" would page everyone
		t="$title"$'\n'"$body"
		t=${t//"&"/"&amp;"}
		t=${t//"<"/"&lt;"}
		t=${t//">"/"&gt;"}
		ut_json "$t"
		nt_post "$tgt" "{\"text\":$UT_JS}" ""
		;;
	discord)
		t="**$title**"$'\n'"$body"
		((${#t} > 1900)) && t="${t:0:1900}…"
		ut_json "$t"
		nt_post "$tgt" "{\"content\":$UT_JS,\"allowed_mentions\":{\"parse\":[]}}" ""
		;;
	teams) # a Workflows webhook: one Adaptive Card
		ut_json "$title"
		j="{\"type\":\"TextBlock\",\"weight\":\"Bolder\",\"wrap\":true,\"text\":$UT_JS}"
		ut_json "${body//$'\n'/$'\n\n'}"
		j+=",{\"type\":\"TextBlock\",\"wrap\":true,\"text\":$UT_JS}"
		nt_post "$tgt" "{\"type\":\"message\",\"attachments\":[{\"contentType\":\"application/vnd.microsoft.card.adaptive\",\"contentUrl\":null,\"content\":{\"type\":\"AdaptiveCard\",\"version\":\"1.2\",\"body\":[$j]}}]}" ""
		;;
	webhook)
		ut_json "$title"
		j="{\"title\":$UT_JS"
		ut_json "$body"
		j+=",\"body\":$UT_JS"
		ut_json "$lv"
		j+=",\"level\":$UT_JS"
		ut_json "${HOSTNAME:-}"
		nt_post "$tgt" "$j,\"host\":$UT_JS}" "$tok"
		;;
	mail) nt_mail "$tgt" "$title" "$body" ;;
	command) # the user's own line, run as them; the message on stdin
		printf '%s\n' "$body" | NOTIFY_TITLE=$title NOTIFY_LEVEL=$lv ut_tmo "$NT_TMO" bash -c "$tgt" >/dev/null 2>&1
		rc=${PIPESTATUS[1]}
		((rc == 0)) || NT_ERR="the command exited with $rc"
		((rc == 0))
		;;
	esac
	rc=$?
	if declare -F act_log >/dev/null 2>&1; then act_log "$rc" "notify $1 ($kind)"; fi
	((rc == 0)) || return 1
	nt_mark
	return 0
}
