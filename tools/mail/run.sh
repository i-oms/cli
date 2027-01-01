#!/usr/bin/env bash
# ============================================================================
#  MAIL  (part of CLI TOOLBOX; shows the toolbox release version)
#  The mail queue, settings, sending domains and log of Postfix or Exim
#  Sheets 01 queue  02 settings  03 sending domains  04 log per hour
#  Keys   ↑↓ / j k  move   ←→ / Tab / h l  switch sheet   Enter  main action
#         R deliver now (one, marked, all)   t hold / release   d delete (one,
#         marked, all of a sender)   v view a mail   Space / a  mark   w group by
#         T send a test mail and follow it   L log   y copy   S read as root
#         x ask the blacklists, removal pages   O the dns tool
#         r refresh  / find  ? help  s settings  q quit (b / Q in the toolbox)
#  Flags  -l / --list [--json]  the sheets as text: no mail's text, asks no DNS
#         --check [NAME]  service queue deferred relay, and only when named or
#         switched on: spf dkim dmarc mx ptr blacklist; exit 0-3  -h / --help  this
#  Env    MAIL_MTA=postfix|exim  MAIL_LOG=FILE  MAIL_IP (public address)
#         MAIL_DOMAINS="a.com b.com" (--check asks DNS about them)
#         MAIL_SELECTORS="mail …" (DKIM, beside those of OpenDKIM)
#         MAIL_BLACKLIST=1  MAIL_BLACKLISTS="zone …"  MAIL_QUEUE_WARN=100
#         MAIL_QUEUE_CRIT=1000  MAIL_DEFERRED_WARN=50  MAIL_DEFERRED_CRIT=500
#  Needs  Postfix or Exim; root (sudo) to change the queue and read the log
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Mail needs bash."
	exit 1
}

SELF="${BASH_SOURCE[0]}"
SCRIPT_DIR=${BASH_SOURCE[0]%/*}
[[ $SCRIPT_DIR == "${BASH_SOURCE[0]}" ]] && SCRIPT_DIR=.
[[ -n $SCRIPT_DIR ]] || SCRIPT_DIR=/
# Only when the way back exists (see tools/nginx/run.sh).
if [[ -d $PWD && -x $PWD ]] && CDPATH='' cd -- "$SCRIPT_DIR" 2>/dev/null; then
	SCRIPT_DIR=$PWD
	CDPATH='' cd -- "$OLDPWD" 2>/dev/null
elif [[ $SCRIPT_DIR != /* ]]; then
	SCRIPT_DIR=$PWD/$SCRIPT_DIR
fi
SETTINGS_FILE="${SCRIPT_DIR}/settings.conf"

# Shared libraries, resolved from this script (never $PWD).
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
# shellcheck source=../../lib/util.sh
[[ -r ${SCRIPT_DIR}/../../lib/util.sh ]] && . "${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/check.sh
[[ -r ${SCRIPT_DIR}/../../lib/check.sh ]] && . "${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/rows.sh
[[ -r ${SCRIPT_DIR}/../../lib/rows.sh ]] && . "${SCRIPT_DIR}/../../lib/rows.sh"
# shellcheck source=../../lib/net.sh
[[ -r ${SCRIPT_DIR}/../../lib/net.sh ]] && . "${SCRIPT_DIR}/../../lib/net.sh"

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."

# --- State ------------------------------------------------------------------
SHEETS=4 # 0 queue  1 settings  2 domains  3 log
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
TUI_NAME="Mail"
SUBTITLE="queue, settings, sending domains and log"
SHEET_FULL=(QUEUE SETTINGS DOMAINS LOG)
SHEET_ABBR=(QUE SET DOM LOG)
SHEET_COUNTED=(1 0 0 0)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="view"
MARKS=" "
NMARK=0
MARK_ACT="d delete all"
F_MK=()

LOADED=0
JOB="" # scan | auth | bl
BUSY_MSG=""
CNT=(0 0 0 0)
FACTS="mta ver down total held active deferred oldest qerr relay relaytxt log logerr logfrom doms sels ip host cut"
F_mta="" F_ver="" F_down="" F_total="" F_held="" F_active="" F_deferred="" F_oldest="" F_qerr=""
F_relay="" F_relaytxt="" F_log="" F_logerr="" F_logfrom="" F_doms="" F_sels="" F_ip="" F_host="" F_cut=""

ROW_MAX=2000 # mails on the screen; --list has them all
LOG_MAX=${MAIL_LOG_BYTES:-20971520}
[[ $LOG_MAX =~ ^[1-9][0-9]{3,8}$ ]] || LOG_MAX=20971520
GROUP=reason # the queue's headings: reason | domain | sender | none
ROOT_ON=0    # S: the scans read through sudo -n
PRIV=()
P_SCAN=""  # rows of the scan
P_DNS=""   # rows of the DNS questions
P_BL=""    # rows of the blacklists
AUTH_ON=0  # the DNS questions were asked
NO_SCAN=0
# zone|page where an address is looked up and taken off
BL_PAGES="zen.spamhaus.org|https://check.spamhaus.org/
bl.spamcop.net|https://www.spamcop.net/bl.shtml
b.barracudacentral.org|https://www.barracudacentral.org/rbl/removal-request
psbl.surriel.com|https://psbl.org/remove"
BL_ZONES=${MAIL_BLACKLISTS:-zen.spamhaus.org bl.spamcop.net b.barracudacentral.org psbl.surriel.com}

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
X=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21
U=$'\037'

# The programs are in sbin, which a login without root often has not in PATH.
case ":$PATH:" in *:/usr/sbin:*) ;; *) PATH=$PATH:/usr/sbin:/sbin:/usr/local/sbin ;; esac

have() { command -v "$1" >/dev/null 2>&1; }

MTA="" EX=""
pick_mta() { # -> MTA (postfix | exim | ""), EX the name of the Exim program
	MTA="" EX=""
	if have exim4; then EX=exim4; elif have exim; then EX=exim; fi
	case ${MAIL_MTA:-} in
	exim) [[ -z $EX ]] || MTA=exim ;;
	postfix) have postqueue && have postconf && MTA=postfix ;;
	*) if have postqueue && have postconf; then MTA=postfix; elif [[ -n $EX ]]; then MTA=exim; fi ;;
	esac
	return 0
}

# A queue id goes into a command only in the form its program writes: short and
# long ids of Postfix, 6-6-2 or (from 4.97) 6-11-4 of Exim. "ALL" is none.
id_ok() {
	if [[ $MTA == exim ]]; then
		[[ $1 =~ ^[0-9A-Za-z]{6}-([0-9A-Za-z]{6}-[0-9A-Za-z]{2}|[0-9A-Za-z]{11}-[0-9A-Za-z]{4})$ ]]
	else
		[[ $1 =~ ^[0-9A-F]{6,24}$ || ($1 =~ ^[0-9BCDFGHJKLMNPQRSTVWXYZbcdfghjklmnpqrstvwxyz]{11,32}$ && $1 == *[0-9]*) ]]
	fi
}
addr_ok() { [[ ${#1} -le 254 && $1 =~ ^[A-Za-z0-9_][A-Za-z0-9._%+=-]*@[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ && $1 != *..* ]]; }
host_ok() { [[ ${#1} -le 253 && $1 =~ ^[A-Za-z0-9]([A-Za-z0-9._-]*[A-Za-z0-9])?$ && $1 == *.* && $1 != *..* && ! $1 =~ ^[0-9.]+$ ]]; }

xsplit() { # fields -> X
	local IFS=$U g=1
	[[ $- == *f* ]] && g=0
	set -f
	# shellcheck disable=SC2206
	X=($1)
	((g)) && set +f
	return 0
}

# --- The queue ----------------------------------------------------------------
# Every mail becomes one line, fields split by \037:
#   id, state, arrival (epoch), size, sender, 1 = the sender is not shown exactly,
#   recipients, the first of them, their domain, reason, group label of the reason
# All of it was written by strangers: control characters become "?" and "|" "!".
AWK_LIB='
function clean(s) { gsub(/[\001-\037\177]/, "?", s); gsub(/\302[\200-\237]/, "?", s); gsub(/\|/, "!", s); return s }
function num(s) { return s ~ /^[0-9]+$/ && length(s) < 13 ? s + 0 : 0 }
function days(y, m, d,   era, yoe, doy) {
	if (m <= 2) y--
	era = int(y / 400); yoe = y - era * 400
	doy = int((153 * (m > 2 ? m - 3 : m + 9) + 2) / 5) + d - 1
	return era * 146097 + yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy - 719468
}
function mon(s) { return (index("JanFebMarAprMayJunJulAugSepOctNovDec", s) + 2) / 3 }
function why(r,   c) { # the same trouble with other names, addresses and numbers: one group
	if (r == "") return "no reason given"
	sub(/^delivery temporarily suspended: /, "", r); sub(/ \(in reply to [A-Za-z ]* command\)$/, "", r)
	sub(/^host [^ ]* said: /, "", r); sub(/^.*SMTP error from remote mail server after [^:]*:(<[^>]*>)?:? */, "", r)
	gsub(/<[^>]*>/, "<>", r); gsub(/\[[0-9a-fA-F.:]+\]/, "", r)
	gsub(/[^ ]+@[^ ]+/, "<>", r); gsub(/[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/, "N.N.N.N", r); gsub(/[0-9][0-9][0-9][0-9][0-9]*/, "N", r)
	gsub(/  +/, " ", r)
	return substr(r, 1, 90)
}
function dom(a) { sub(/^.*@/, "", a); gsub(/[>" ]/, "", a); return a == "" ? "(local)" : tolower(a) }
function out(id, st, arr, size, from, odd, n, to, first, r) {
	print id U st U sprintf("%d", arr) U sprintf("%d", size) U from U odd U n U to U dom(first) U r U why(r)
}
'
AWK_JSON='
function jstr(s,   o, i, c) { # the inside of a JSON string; an escaped control character is \001
	if (!index(s, "\\")) return s
	o = ""
	while ((i = index(s, "\\"))) {
		o = o substr(s, 1, i - 1); c = substr(s, i + 1, 1); s = substr(s, i + 2)
		if (c == "u") { s = substr(s, 5); c = "\001" } else if (c ~ /[bfnrt]/) c = "\001"
		o = o c
	}
	return o s
}
function set(k, v) {
	if (k == "queue_name") qn = v
	else if (k == "queue_id") id = v
	else if (k == "arrival_time") arr = num(v)
	else if (k == "message_size") size = num(v)
	else if (k == "sender") from = v
	else if (k == "address") { n++; if (n == 1) first = clean(v); if (n <= 20) to = to (to == "" ? "" : ", ") clean(v) }
	else if (k == "delay_reason" && r == "") r = clean(v)
}
/^[ \t]*$/ { next }
!/^\{.*\}$/ { bad = 1; next }
{
	qn = id = from = first = to = r = k = ""; arr = size = n = 0
	all = $0; many = gsub(/\{"address": /, "", all)
	s = substr($0, 1, 60000) # a thousand recipients are enough to show one
	while (s != "") {
		if (match(s, /^"([^"\\]|\\.)*"/)) {
			t = jstr(substr(s, 2, RLENGTH - 2)); s = substr(s, RLENGTH + 1)
			if (k != "") { set(k, t); k = "" } else if (match(s, /^ *: */)) { k = t; s = substr(s, RLENGTH + 1) }
		} else if (k != "" && match(s, /^[0-9]+/)) { set(k, substr(s, 1, RLENGTH)); k = ""; s = substr(s, RLENGTH + 1) }
		else { k = ""; s = substr(s, 2) }
	}
	if (many > n) n = many
	c = clean(from); if (c == "MAILER-DAEMON" || c == "") c = "<>"
	out(clean(id), clean(qn), arr, size, c, c != from && from != "MAILER-DAEMON" && from != "", n, to, first, r)
}
END { print bad ? "CUT" : "END" }
'
# postqueue -p, for Postfix before 3.1. A recipient starts in column 42 exactly;
# a reason stands in brackets before the recipients it is for.
AWK_PQ='
function flush() { if (id != "") { out(id, st, arr, size, from, odd, n, to, first, r); got++ }; id = "" }
NR == 1 && /^Mail queue is empty/ { whole = 1; next }
/^-Queue ID-/ { next }
/^-- [0-9]+ .*bytes in [0-9]+ Request/ { flush(); whole = got == $5; next }
/^[0-9A-Za-z]+[*!#]? +[0-9]+ [A-Z][a-z][a-z] [A-Z][a-z][a-z] [ 0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9]  / {
	flush()
	id = $1; st = "deferred"
	if (id ~ /\*$/) st = "active"; else if (id ~ /!$/) st = "hold"
	sub(/[*!#]$/, "", id); size = num($2)
	arr = (days(yr, mon($4), $5) * 86400) + substr($6, 1, 2) * 3600 + substr($6, 4, 2) * 60 + substr($6, 7, 2) - tz
	if (arr > now + 86400) arr = (days(yr - 1, mon($4), $5) * 86400) + substr($6, 1, 2) * 3600 + substr($6, 4, 2) * 60 + substr($6, 7, 2) - tz
	match($0, /[0-9][0-9]:[0-9][0-9]:[0-9][0-9]  /); raw = substr($0, RSTART + RLENGTH); from = clean(raw); odd = from != raw
	if (from == "MAILER-DAEMON" || from == "") from = "<>"
	n = 0; to = first = r = ""
	next
}
/^ *\(.*\)$/ { if (r == "") { r = $0; sub(/^ *\(/, "", r); sub(/\)$/, "", r); r = clean(r) } next }
/^                                         [^ ]/ { a = clean(substr($0, 42)); n++; if (n == 1) first = a; if (n <= 20) to = to (to == "" ? "" : ", ") a; next }
END { flush(); print whole ? "END" : "CUT" }
'
# exim -bp: "age size id <sender> [(user)] [*** frozen ***]", its recipients
# (D = has it already), a blank line. The id holds the time in base 62.
AWK_EX='
function b62(s,   i, v, c) { v = 0; for (i = 1; i <= 6; i++) { c = index("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz", substr(s, i, 1)); if (!c) return 0; v = v * 62 + c - 1 } return v }
function isid(s,   p, k) { k = split(s, p, "-"); return k == 3 && s !~ /[^0-9A-Za-z-]/ && length(p[1]) == 6 && ((length(p[2]) == 6 && length(p[3]) == 2) || (length(p[2]) == 11 && length(p[3]) == 4)) }
function bytes(s,   v) { v = s + 0; if (s ~ /K$/) v *= 1024; if (s ~ /M$/) v *= 1048576; if (s ~ /G$/) v *= 1073741824; return v }
function flush() {
	if (id == "") return
	if (st == "queued") st = ((id in why_) || now - arr > 300) ? "deferred" : "active"
	out(id, st, arr, size, from, odd, n, to, first, why_[id]); id = ""
}
FILENAME == "reasons" { i = index($0, U); why_[substr($0, 1, i - 1)] = substr($0, i + 1); next }
/^[ \t]*$/ { flush(); next }
id == "" {
	flush(); i = 0
	for (j = 1; j <= 4 && j <= NF; j++) if (isid($j)) { i = j; break }
	if (!i) { bad = 1; next }
	id = $i; size = i > 1 && $(i - 1) ~ /^[0-9.]+[KMG]?$/ ? bytes($(i - 1)) : 0
	a = i > 2 ? $(i - 2) : "0m"; v = num(substr(a, 1, length(a) - 1))
	v *= a ~ /w$/ ? 604800 : a ~ /d$/ ? 86400 : a ~ /h$/ ? 3600 : 60
	arr = b62(id); if (arr < now - v - 180000 || arr > now - v + 90000) arr = 0
	s = substr($0, index($0, id) + length(id) + 1); st = "queued"
	if (s ~ / \*\*\* frozen \*\*\*$/) { st = "frozen"; sub(/ +\*\*\* frozen \*\*\*$/, "", s) }
	if (s ~ /> \([^()<>]*\)$/) sub(/ \([^()<>]*\)$/, "", s)
	if (s ~ /^<.*>$/) raw = substr(s, 2, length(s) - 2); else { raw = ""; st = "unreadable" }
	from = clean(raw); odd = from != raw || st == "unreadable"; if (from == "") from = "<>"
	n = 0; to = first = ""
	next
}
/^ +\+?D [^ ]/ { next }
/^          [^ ]/ { a = clean(substr($0, 11)); n++; if (n == 1) first = a; if (n <= 20) to = to (to == "" ? "" : ", ") a; next }
END { flush(); print bad ? "CUT" : "END" }
'

mta_err() { # file of stderr, exit code -> ET, its last useful line
	local l
	ET=""
	if [[ -r $1 ]]; then
		while IFS= read -r l || [[ -n $l ]]; do [[ -n ${l//[[:space:]]/} ]] && ET=$l; done <"$1"
	fi
	act_mask "${ET:-it ended with code $2}"
	ET=${ACT_AM//|/!}
}

q_read() { # dir : the queue -> dir/q ; QE "" or why it could not be read, QDOWN=1 when Postfix is not running
	local tmpd=$1 rc=0 raw=$1/q.raw at yr tz prog="$AWK_JSON"
	QE="" QDOWN=0
	ut_now
	if [[ $MTA == exim ]]; then
		ut_tmo 60 ${PRIV[@]+"${PRIV[@]}"} "$EX" -bp </dev/null >"$raw" 2>"$raw.err" || rc=$?
		prog=$AWK_EX
		[[ -e $tmpd/reasons ]] || : >"$tmpd/reasons"
	else
		ut_tmo 60 ${PRIV[@]+"${PRIV[@]}"} postqueue -j </dev/null >"$raw" 2>"$raw.err" || rc=$?
		if ((rc)) && grep -qi 'usage:\|invalid option\|illegal option' "$raw.err"; then
			rc=0 prog=$AWK_PQ
			LC_ALL=C ut_tmo 60 ${PRIV[@]+"${PRIV[@]}"} postqueue -p </dev/null >"$raw" 2>"$raw.err" || rc=$?
		fi
		grep -qi 'mail system is down' "$raw.err" && QDOWN=1
	fi
	if ((rc)); then
		mta_err "$raw.err" "$rc"
		QE=$ET
		return 1
	fi
	read -r yr tz < <(date '+%Y %z')
	at=$((10#${tz:1:2} * 3600 + 10#${tz:3:2} * 60))
	[[ $tz == -* ]] && at=-$at
	# "reasons" is a file name the program knows; the rest comes on stdin.
	(cd "$tmpd" && LC_ALL=C awk -v U="$U" -v now="$UT_AT" -v yr="$yr" -v tz="$at" "$AWK_LIB$prog" $([[ $MTA == exim ]] && printf 'reasons') - <q.raw >q) 2>/dev/null
	: >"$raw"
	[[ $(tail -n 1 "$tmpd/q" 2>/dev/null) == END ]] && return 0
	QE="the answer was cut short"
	return 1
}

# dir/q -> facts and the rows of sheet 0, the biggest group first, its oldest mail first
AWK_ROWS='
BEGIN { FS = U }
NF < 11 { next }
{
	g = group == "domain" ? $9 : group == "sender" ? $5 : group == "none" ? "" : $11
	if (group == "reason" && $10 == "") g = $2 == "active" ? "ON ITS WAY" : $2 == "hold" ? "ON HOLD" : g
	if (!(g in at)) { at[g] = ++ng; name[ng] = g }
	cnt[at[g]]++; total++
	if ($2 == "hold" || $2 == "frozen") held++; else if ($2 == "deferred") def++; else act++
	if ($3 + 0 > 0 && (old == 0 || $3 + 0 < old)) old = $3 + 0
	c = $2 == "hold" || $2 == "frozen" ? "d" : $2 == "deferred" ? "y" : $2 == "unreadable" || $2 == "corrupt" ? "r" : "g"
	age = $3 > 0 ? now - $3 : 0; if (age < 0) age = 0
	line[++n] = at[g] U sprintf("%012d", $3) U "Y|0|msg|" $5 "|" $1 "|" $2 "|" c "|" $3 U sprintf("%d", age) U $4 U $7 U $8 U $9 U $6 "|" $10
}
END {
	print "F|total|" total + 0; print "F|held|" held + 0; print "F|active|" act + 0; print "F|deferred|" def + 0
	print "F|oldest|" (old ? sprintf("%d", now - old) : "")
	for (i = 1; i <= ng; i++) if (group != "none") printf "%09d%s%07d%s0%sY|0|group|%s|||h||\n", 999999999 - cnt[i], U, i, U, U, name[i] >"q.s"
	for (i = 1; i <= n; i++) { k = line[i]; g = substr(k, 1, index(k, U) - 1); printf "%09d%s%07d%s\n", 999999999 - cnt[g], U, g, substr(k, length(g) + 1) >"q.s" }
}'
q_rows() { # dir max
	ut_now
	(cd "$1" && : >q.s && LC_ALL=C awk -v U="$U" -v now="$UT_AT" -v group="$GROUP" "$AWK_ROWS" q)
	LC_ALL=C sort "$1/q.s" | LC_ALL=C awk -v U="$U" -v max="$2" '
		{ sub("^[^" U "]*" U "[^" U "]*" U "[^" U "]*" U, "") }
		/^Y\|0\|msg\|/ { if (max && ++n > max) next }
		max && n >= max && /^Y\|0\|group/ { next }
		{ print }
		END { if (max && n > max) { print "Y|0|group|NOT SHOWN|||h||"; print "Y|0|more|" n - max " more mails|||d||--list shows every one" } }'
}

# --- The log ------------------------------------------------------------------
LOGK="" LOGP="" LOGE=""
log_find() { # -> LOGK (file | journal | ""), LOGP its path, LOGE why there is none
	local f c l="" v
	LOGK="" LOGP="" LOGE=""
	if [[ $MTA == exim ]]; then
		v=$(ut_tmo 10 "$EX" -bP log_file_path 2>/dev/null </dev/null)
		v=${v#*= }
		for f in ${v//:/ }; do [[ $f == /* ]] && l=${f//%s/main} && break; done
		if [[ -z $l && $v != *syslog* ]]; then
			v=$(ut_tmo 10 "$EX" -bP spool_directory 2>/dev/null </dev/null)
			l=${v#*= }/log/mainlog
		fi
		c=$l
	else
		l=$(ut_tmo 10 postconf -h maillog_file 2>/dev/null </dev/null)
		c="$l /var/log/mail.log /var/log/maillog /var/log/mail /var/log/messages"
	fi
	[[ -z ${MAIL_LOG:-} ]] || c=""
	for f in ${MAIL_LOG:+"$MAIL_LOG"} $c; do
		if [[ $f == /* && $f == "$l" && ! -e $f && ! -x ${f%/*} ]]; then # its folder is closed to this user
			LOGK=file LOGP=$f
			return 0
		fi
		[[ -f $f && $f == /* ]] || continue
		[[ $f != */messages ]] || { [[ -r $f ]] && grep -q ' postfix/' "$f"; } || continue
		# A file left over from a syslog that is gone must not hide the journal.
		[[ -n $(find "$f" -prune -size +0 2>/dev/null) ]] || [[ -n ${MAIL_LOG:-} ]] || continue
		[[ -z ${MAIL_LOG:-} && -n $(find "$f" -prune -mtime +2 2>/dev/null) ]] && have journalctl && [[ -d /run/systemd/system && $MTA == postfix ]] && continue
		LOGK=file LOGP=$f
		return 0
	done
	if [[ -n ${MAIL_LOG:-} ]]; then LOGE="MAIL_LOG is not a file with its full path"; elif [[ $MTA == postfix && -d /run/systemd/system ]] && have journalctl; then
		LOGK=journal LOGP="the systemd journal"
	elif [[ ${OSTYPE:-} == darwin* ]]; then LOGE="macOS keeps it in its own log: see the logs tool"; else LOGE="no mail log was found (name it in MAIL_LOG)"; fi
}
log_cat() { # [since epoch | +offset] : the end of the log on stdout, for the scan and for the lines of one mail
	if [[ $LOGK == journal ]]; then
		${PRIV[@]+"${PRIV[@]}"} journalctl --no-pager -q -o short-iso SYSLOG_FACILITY=2 "--since=${1:--24h}" | tail -c "$LOG_MAX"
	elif [[ ${1:-} == +* ]]; then
		${PRIV[@]+"${PRIV[@]}"} tail -c "$1" -- "$LOGP"
	else ${PRIV[@]+"${PRIV[@]}"} tail -c "$LOG_MAX" -- "$LOGP"; fi
}

AWK_LOG='
function hour(s) {
	if (s ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9][T ][0-9][0-9]:/) return substr(s, 1, 10) " " substr(s, 12, 2) "h"
	if (s ~ /^[A-Z][a-z][a-z] [ 0-9][0-9] [0-9][0-9]:/) return substr(s, 1, 3) " " sprintf("%02d", substr(s, 5, 2)) " " substr(s, 8, 2) "h"
	return ""
}
function add(k) { if (!(h in seen)) { seen[h] = 1; H[++nh] = h }; c[h, k]++; all[k]++ }
function sender(id, a) { a = clean(a); if (a == "") a = "<>"; if ((id, a) in had) return; had[id, a] = 1; if (!(a in S)) N[++ns] = a; S[a]++ }
{ sub(/\r$/, "") }
mta == "postfix" {
	if (!match($0, / postfix[^ ]*\[[0-9]+\]: /)) next
	h = hour($0); if (h == "") next
	if (first == "") first = h
	m = substr($0, RSTART + RLENGTH); p = substr($0, RSTART, RLENGTH)
	id = m; sub(/:.*/, "", id)
	if (p ~ /qmgr\[/ && match(m, /: from=<.*>, size=[0-9]+, nrcpt=/)) { a = substr(m, RSTART + 8, RLENGTH - 8); sub(/>, size=[0-9]+, nrcpt=$/, "", a); sender(id, a) }
	else if (match(m, /, dsn=[0-9.]+, status=[a-z]+ ?/)) {
		st = substr(m, RSTART, RLENGTH); sub(/^.*status=/, "", st); sub(/ $/, "", st)
		if (st == "sent" || st == "deferred") add(st); else if (st == "bounced" || st == "expired") add("bounced")
	} else if (m ~ /^[0-9A-Za-z]+: (milter-)?reject: /) add("rejected")
	next
}
{ # Exim: "date time [zone] [[pid]] id flag address …"
	h = hour($0); if (h == "") next
	if (first == "") first = h
	i = 3; if ($i ~ /^[+-][0-9][0-9][0-9][0-9]$/) i++; if ($i ~ /^\[[0-9]+\]$/) i++
	id = $i; f = $(i + 1)
	if (split(id, q, "-") == 3 && f == "<=") { a = $(i + 2); if (a == "<>") a = ""; sender(id, a) }
	else if (split(id, q, "-") == 3 && (f == "=>" || f == "->")) add("sent")
	else if (split(id, q, "-") == 3 && f == "**") add("bounced")
	else if (split(id, q, "-") == 3 && f == "==") {
		add("deferred"); r = $0
		if (match(r, / defer \([-0-9]+\)/)) { r = substr(r, RSTART + RLENGTH); sub(/^:? */, "", r); sub(/^H=[^ ]* \[[^]]*\]: /, "", r); why_[id] = clean(r) }
	} else if ($0 ~ / (temporarily )?rejected (RCPT|MAIL|EHLO|HELO|AUTH|DATA|after DATA|connection|VRFY|ETRN)/ && f !~ /^(<=|=>)$/) add("rejected")
}
END {
	print "F|logfrom|" first
	if (nh) print "Y|3|group|PER HOUR|||h||"
	else print "F|logerr|no line of the mail server is in the part that was read"
	for (i = nh; i > 0 && i > nh - 48; i--) {
		h = H[i]; b = c[h, "deferred"] + c[h, "bounced"] + c[h, "rejected"]
		print "Y|3|hour|" h "||" (b ? b " not sent" : "fine") "|" (b ? "y" : "g") "|" c[h, "sent"] + 0 U c[h, "deferred"] + 0 U c[h, "bounced"] + 0 U c[h, "rejected"] + 0 "|"
	}
	if (ns) print "Y|3|group|TOP SENDERS|||h||"
	for (k = 1; k <= 20; k++) {
		m = 0
		for (i = 1; i <= ns; i++) if (S[N[i]] > m) { m = S[N[i]]; b = i }
		if (!m) break
		print "Y|3|from|" N[b] "||" m (m == 1 ? " mail" : " mails") "|d|" m "|"; S[N[b]] = 0
	}
	if (rf != "") for (id in why_) print id U why_[id] >rf
}'

log_rows() { # dir : sheet 3; also dir/reasons for Exim
	local tmpd=$1 rc=0 sz
	: >"$tmpd/reasons"
	log_find
	rw_fact log "$LOGP"
	if [[ -z $LOGK ]]; then
		rw_fact logerr "$LOGE"
		return 0
	fi
	if [[ $LOGK == file && ! -r $LOGP && -z ${PRIV[*]:-} ]]; then
		rw_fact logerr "it can only be read as root"
		return 0
	fi
	ut_tmo 60 log_cat </dev/null >"$tmpd/log" 2>"$tmpd/log.err" || rc=$?
	if ((rc)); then
		mta_err "$tmpd/log.err" "$rc"
		rw_fact logerr "$ET"
		return 0
	fi
	if [[ ! -s $tmpd/log ]]; then
		rw_fact logerr "nothing could be read$([[ ${EUID:-1} == 0 || -n ${PRIV[*]:-} ]] || printf ' (S reads as root)')"
		return 0
	fi
	sz=$(wc -c <"$tmpd/log")
	((sz >= LOG_MAX)) && rw_fact cut "$((LOG_MAX / 1048576))"
	(cd "$tmpd" && LC_ALL=C awk -v U="$U" -v mta="$MTA" -v rf="$([[ $MTA == exim ]] && printf reasons)" "$AWK_LIB$AWK_LOG" log)
	: >"$tmpd/log"
}

# --- Settings -------------------------------------------------------------------
PRIV_NETS="127.0.0.0/8 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 169.254.0.0/16 100.64.0.0/10 ::1/128 fc00::/7 fe80::/10 ::ffff:127.0.0.0/104"
net_class() { # entry -> NC: 0 fine, 1 a wide public range, 2 (nearly) everybody, 3 cannot tell
	local e=$1 p n
	NC=3
	case $e in "*" | all) NC=2 && return ;; "!"* | "" | localhost | @ | @\[\]) NC=0 && return ;; esac
	e=${e//[\[\]]/}
	case $e in */*/* | /* | *:/[!0-9]* | *lookup* | *'$'* | +*) return ;; esac # a file or a table
	if nt_ip4 "${e%%/*}"; then p=32; elif nt_ip6 "${e%%/*}"; then p=128; else
		[[ $e =~ ^[A-Za-z0-9.-]+$ ]] && NC=0 # the name of one host
		[[ $e == \** ]] && NC=1
		return
	fi
	n=$p
	if [[ $e == */* ]]; then
		[[ ${e#*/} =~ ^[0-9]{1,3}$ ]] || return
		p=$((10#${e#*/}))
	fi
	NC=0
	for e in $PRIV_NETS; do nt_in_net "${1//[\[\]]/}" "$e" && return; done
	if ((n == 32)); then
		((p < 24)) && NC=1
		((p < 8)) && NC=2
	else
		((p < 48)) && NC=1
		((p < 16)) && NC=2
		nt_in_net "${1//[\[\]]/}" ::ffff:0:0/96 && { NC=1 && ((p < 104)) && NC=2; }
	fi
	return 0
}
nets_class() { # "net, net …" -> NW the worst class (0-2), NWT the net it is for, NU=1 when some cannot be told
	local e g=1
	NW=0 NWT="" NU=0
	[[ $- == *f* ]] && g=0
	set -f
	for e in ${1//,/ }; do
		net_class "$e"
		if ((NC == 3)); then NU=1; elif ((NC > NW)); then NW=$NC NWT=$e; fi
	done
	((g)) && set +f
	return 0
}

judge_list() { # restrictions : what a stranger with a recipient elsewhere meets -> JL pass | stop, JB what lets him pass, JM=1 a table or service has a say before that
	local w skip=0 g=1
	JL=pass JB="" JM=0
	[[ $- == *f* ]] && g=0
	set -f
	for w in ${1//[,\{\}]/ }; do
		if ((skip)); then
			skip=0
			continue
		fi
		case $w in
		warn_if_reject) skip=1 ;;
		permit)
			JB=$w
			break
			;;
		permit_mynetworks)
			if ((NW)); then
				JB=$w
				break
			fi
			((NU)) && JM=1
			;;
		reject | defer | defer_if_permit | reject_unauth_destination | defer_unauth_destination)
			JL=stop
			break
			;;
		permit_sasl_authenticated | permit_auth_destination | permit_tls_clientcerts | reject_* | defer_* | sleep) ;;
		check_* | permit_* | *:*) JM=1 ;;
		*.* | [0-9]*) ;; # the argument of a list test
		*) JM=1 ;; # a class of its own
		esac
	done
	((g)) && set +f
	return 0
}

relay_judge() { # mynetworks relay recipient client helo sender interfaces -> RJ ok|warn|crit|unknown, RT
	local l maps=0 by="" n=0 w=""
	nets_class "$1"
	RJ=ok RT=""
	for l in "$2" "$3" "$4" "$5" "$6"; do
		n=$((n + 1))
		judge_list "$l"
		if [[ $JL == stop ]]; then
			((JM)) && w=", but a table or service decides before that and was not read"
			RT="recipients elsewhere are refused for strangers$w"
			((NW == 2)) && RT+="; mynetworks is very wide: $NWT"
			return 0
		fi
		((JM)) && maps=1
		[[ -n $JB ]] && by=$JB
	done
	RJ=crit
	case $by in
	permit_mynetworks) RT="mynetworks holds $NWT, and permit_mynetworks lets it send anywhere" ;;
	permit) RT="a \"permit\" comes before anything that refuses strangers" ;;
	*) RT="no restriction refuses recipients elsewhere" ;;
	esac
	((NW == 1)) && [[ $by == permit_mynetworks ]] && RJ=warn
	((maps)) && RT+=" (unless a table or service that was not read refuses)"
	if [[ -n $7 ]]; then
		for l in ${7//[,;]/ }; do case $l in loopback-only | 127.* | ::1 | \[::1\] | localhost | "<") ;; *) return 0 ;; esac done
		RJ=warn RT+="; it listens on this machine only"
	fi
}

set_row() { # name value state code note
	local v=$2 w path='^([a-z_]+:)*/[A-Za-z0-9._/@+-]+$'
	# Where a password can stand, only the kind and path of a table are shown.
	case $1 in
	*passw* | *_pw | *_pass | *secret* | *credential* | *sasl*maps*)
		v=""
		set -f
		for w in ${2//,/ }; do [[ $w =~ $path || $w == "(empty)" ]] && v+="${v:+, }$w" || { v+="${v:+, }***" && break; }; done
		set +f
		;;
	*)
		if [[ $v =~ (static|inline): && ! $v =~ ^static:[0-9a-z]+$ ]]; then v="${v%%"${BASH_REMATCH[0]}"*}${BASH_REMATCH[0]}***"; fi
		if [[ ! $v =~ $path && $v != "(empty)" && $v != "(none)" ]]; then
			act_mask " $1=$v"
			v=${ACT_AM# }
			v=${v#*=}
		fi
		;;
	esac
	rw_row 1 set "$1" "" "$3" "$4" "$v" "${5:-}"
}

pf_conf() { # dir : Postfix
	local d=$1 rc=0 n v s p svc="" seen="" e i k l
	local -a EN=(mynetworks smtpd_relay_restrictions smtpd_recipient_restrictions smtpd_client_restrictions smtpd_helo_restrictions smtpd_sender_restrictions inet_interfaces
		relayhost relay_domains smtpd_tls_security_level smtp_tls_security_level smtpd_sasl_auth_enable smtpd_tls_auth_only
		myhostname mydomain myorigin mydestination virtual_mailbox_domains virtual_alias_domains smtpd_milters non_smtpd_milters mail_version smtp_bind_address smtpd_use_tls smtp_use_tls)
	local -a EV=() SV=()
	LC_ALL=C ut_tmo 20 postconf -x "${EN[@]}" </dev/null >"$d/eff" 2>"$d/eff.err"
	grep -q '^mynetworks = ' "$d/eff" || LC_ALL=C ut_tmo 20 postconf "${EN[@]}" </dev/null >"$d/eff" 2>"$d/eff.err" # before 2.10
	ut_tmo 20 postconf -n </dev/null >"$d/conf" 2>"$d/conf.err" || rc=$?
	if ((rc)) || ! grep -q '^mynetworks = ' "$d/eff"; then
		mta_err "$d/conf.err" "$rc"
		rw_grp 1 "NOT READ"
		rw_row 1 err postconf "" "not read" r "" "$ET"
		rw_fact relay unknown
		rw_fact relaytxt "the settings could not be read: $ET"
		return 0
	fi
	for ((i = 0; i < ${#EN[@]}; i++)); do EV[i]=""; done
	while IFS= read -r l; do
		n=${l%% =*} v=${l#*=}
		for ((i = 0; i < ${#EN[@]}; i++)); do [[ ${EN[$i]} == "$n" ]] && EV[i]=${v# }; done
	done <"$d/eff"
	if [[ ${EV[11]} == yes && ${EV[12]} != yes && -n ${EV[9]}${EV[23]} ]]; then k="a login is also taken without TLS"; else k=""; fi
	relay_judge "${EV[0]}" "${EV[1]}" "${EV[2]}" "${EV[3]}" "${EV[4]}" "${EV[5]}" "${EV[6]}"
	# master.cf can set them differently for one port.
	ut_tmo 20 postconf -P </dev/null >"$d/mas" 2>/dev/null
	local bj=$RJ bt=$RT
	while IFS= read -r l; do
		[[ $l =~ ^([^/ ]+/inet)/([a-z_]+)\ =\ ?(.*)$ ]] || continue
		s=${BASH_REMATCH[1]} n=${BASH_REMATCH[2]} v=${BASH_REMATCH[3]}
		for ((i = 0; i < 6; i++)); do [[ ${EN[$i]} == "$n" ]] && svc+=" $s "; done
	done <"$d/mas"
	for s in $svc; do
		[[ $seen == *" $s "* ]] && continue
		seen+=" $s "
		SV=("${EV[@]:0:7}")
		while IFS= read -r l; do
			[[ $l == "$s/"*" ="* ]] || continue
			n=${l#"$s/"} v=${l#*=}
			n=${n%% =*} v=${v# }
			for ((i = 0; i < 6; i++)); do
				[[ ${EN[$i]} == "$n" ]] || continue
				if [[ $v =~ ^\$([a-z_]+)$ ]]; then
					for ((e = 0; e < 6; e++)); do [[ ${EN[$e]} == "${BASH_REMATCH[1]}" ]] && v=${EV[$e]}; done
				fi
				SV[i]=$v
			done
		done <"$d/mas"
		relay_judge "${SV[@]}"
		if [[ $RJ == crit && $bj != crit ]] || [[ $RJ == warn && $bj == ok ]]; then bj=$RJ bt="port ${s%/inet} (master.cf): $RT"; fi
	done
	relay_rows "$bj" "$bt"
	p=default
	grep -q '^mynetworks = ' "$d/conf" && p=set
	nets_class "${EV[0]}"
	e=g
	((NW)) && e=y
	set_row mynetworks "${EV[0]}" "$p" "$e" "may send anywhere through this server$( ((NU)) && printf '; part of it is in a file or table that was not read')"
	set_row smtpd_relay_restrictions "${EV[1]:-(none)}" "effective" d
	set_row smtpd_recipient_restrictions "${EV[2]:-(none)}" "effective" d
	set_row inet_interfaces "${EV[6]}" "effective" d "where it listens"
	set_row relayhost "${EV[7]:-(none)}" "effective" d "$([[ -n ${EV[7]} ]] && printf 'all mail to elsewhere goes through it' || printf 'mail goes straight to the MX of each domain')"
	set_row relay_domains "${EV[8]:-(none)}" "effective" d
	rw_grp 1 TLS
	v=${EV[9]}
	[[ -z $v && ${EV[23]} == yes ]] && v=may
	case $v in "" | none) set_row smtpd_tls_security_level "${v:-(empty)}" off y "others cannot send to this server encrypted" ;; *) set_row smtpd_tls_security_level "$v" on g "mail that comes in" ;; esac
	v=${EV[10]}
	[[ -z $v && ${EV[24]} == yes ]] && v=may
	case $v in "" | none) set_row smtp_tls_security_level "${v:-(empty)}" off y "this server sends without encryption" ;; *) set_row smtp_tls_security_level "$v" on g "mail that goes out" ;; esac
	[[ -z $k ]] || set_row smtpd_tls_auth_only "${EV[12]:-no}" risk y "$k"
	while IFS= read -r l; do
		n=${l%% =*} v=${l#*=}
		[[ $n == *tls* && $n != smtp_tls_security_level && $n != smtpd_tls_security_level && $n != smtpd_tls_auth_only ]] && set_row "$n" "${v# }" set d
	done <"$d/conf"
	rw_grp 1 "OTHER SETTINGS THAT DIFFER FROM THE DEFAULT"
	while IFS= read -r l; do
		n=${l%% =*} v=${l#*=}
		case $n in mynetworks | smtpd_relay_restrictions | smtpd_recipient_restrictions | inet_interfaces | relayhost | relay_domains | *tls*) continue ;; esac
		set_row "$n" "${v# }" set d
	done <"$d/conf"
	rw_fact ver "Postfix ${EV[21]}"
	rw_fact host "${EV[13]}"
	MILTERS="${EV[19]} ${EV[20]}"
	BINDIP=${EV[22]}
	v=${EV[15]}
	[[ $v == /* ]] && { rw_rd "$v" && v=$V; }
	DOMS="$v $(grep -q '^mydomain = ' "$d/conf" && printf '%s' "${EV[14]}") ${EV[16]} ${EV[17]} ${EV[18]} ${EV[8]}"
}
relay_rows() { # level text
	local c=g v=refused
	case $1 in crit) c=r v="looks open" ;; warn) c=y v="looks wide" ;; unknown) c=y v="not known" ;; esac
	rw_grp 1 "WHO MAY SEND THROUGH IT"
	rw_row 1 relay "open relay" "" "$v" "$c" "" "$2"
	rw_fact relay "$1"
	rw_fact relaytxt "$2"
}

# Exim's configuration as it was parsed: the lists, and who the RCPT ACL accepts
# before something refuses recipients elsewhere. Lines: L name kind nets · A kind nets · S
AWK_EXCONF='
function items(s,   sep, a, k, i, o) { # an Exim list -> words; ":" or what "<x" names; doubled = itself
	sep = ":"; if (match(s, /^ *<[^ A-Za-z0-9]/)) { sep = substr(s, RSTART + RLENGTH - 1, 1); s = substr(s, RSTART + RLENGTH) }
	if (sep == ":") gsub(/::/, "\002", s)
	k = split(s, a, sep == "|" ? "[|]" : sep); o = ""
	for (i = 1; i <= k; i++) { gsub(/\002/, ":", a[i]); gsub(/^ +| +$/, "", a[i]); if (a[i] != "") o = o (o == "" ? "" : " ") (a[i] ~ / / ? "$odd" : a[i]) }
	return o
}
function stmt(   v, h, other, more, k, i, l, m) {
	if (verb == "" || stop) return
	h = ""; other = 0; k = split(body, l, "\n")
	for (i = 1; i <= k; i++) {
		if (l[i] ~ /^ *!? *(hosts)( |=)/) { m = l[i]; h = h (h == "" ? "" : " ") (m ~ /^ *!/ ? "!" : items(substr(m, index(m, "=") + 1))); if (items(substr(m, index(m, "=") + 1)) == "") h = h " $local" }
		else if (l[i] ~ /^ *!? *(domains|authenticated|condition|recipients|local_parts|senders|sender_domains|encrypted|verify|acl|dnslists|malware|spam|ratelimit)( |=|$)/) { other = 1; if (l[i] ~ /^ *!? *domains/) v = l[i]; else more = 1 }
	}
	if (verb == "accept" && !other) { if (h == "") { print "A" U "all" U "*"; stop = 1 } else if (h !~ /\$local/) print "A" U "hosts" U h }
	else if (verb == "require" && v != "") { print "S"; stop = 1 }
	else if ((verb == "deny" || verb == "drop") && h == "" && !more && (!other || v ~ /= *!/ || v ~ /! *domains/)) { print "S"; stop = 1 }
	verb = ""
}
{ line = $0; sub(/^[ \t]+/, "", line) }
/^# / { next }
line ~ /^(hostlist|domainlist|addresslist|localpartlist)(_cache)? / {
	s = line; kind = s; sub(/ .*/, "", kind); sub(/^[a-z_]+ +/, "", s); n = s; sub(/[ =].*/, "", n); sub(/^[^=]*= */, "", s)
	print "L" U n U kind U clean(items(s)); next
}
line == acl ":" { in_ = 1; next }
in_ && (line ~ /^[A-Za-z0-9_]+:$/ || line ~ /^begin /) { stmt(); in_ = 0; seen = 1 }
in_ {
	if (match(line, /^(accept|deny|require|warn|defer|discard|drop)([ \t]|$)/)) { stmt(); verb = substr(line, 1, RLENGTH); sub(/[ \t]$/, "", verb); body = substr(line, RLENGTH + 1) }
	else body = body "\n" line
}
END { stmt(); print "END" }'

ex_conf() { # dir : Exim
	local d=$1 rc=0 l n k v p acl="" ifc="" nets="" t
	ut_tmo 20 ${PRIV[@]+"${PRIV[@]}"} "$EX" -bP primary_hostname qualify_domain local_interfaces daemon_smtp_ports tls_advertise_hosts tls_certificate tls_privatekey \
		message_size_limit queue_only queue_run_max smtp_accept_max spool_directory log_file_path acl_smtp_rcpt acl_smtp_data never_users </dev/null >"$d/conf" 2>"$d/conf.err" || rc=$?
	if ((rc)) || ! grep -q '^primary_hostname' "$d/conf"; then
		mta_err "$d/conf.err" "$rc"
		rw_grp 1 "NOT READ"
		rw_row 1 err "exim -bP" "" "not read" r "" "$ET"
		rw_fact relay unknown
		rw_fact relaytxt "the settings could not be read: $ET"
		return 0
	fi
	while IFS= read -r l; do
		n=${l%% =*} v=${l#*=}
		v=${v# }
		case $n in acl_smtp_rcpt) acl=$v ;; local_interfaces) ifc=$v ;; primary_hostname) rw_fact host "$v" && DOMS+=" $v" ;; qualify_domain) DOMS+=" $v" ;; esac
	done <"$d/conf"
	ut_tmo 20 ${PRIV[@]+"${PRIV[@]}"} "$EX" -bP config </dev/null 2>/dev/null | LC_ALL=C awk -v U="$U" -v acl="$acl" "$AWK_LIB$AWK_EXCONF" >"$d/lists"
	RJ=ok RT="" NW=0
	if [[ $(tail -n 1 "$d/lists") != END || ! $acl =~ ^[A-Za-z0-9_]+$ ]]; then
		RJ=unknown RT="the access rules (acl_smtp_rcpt) could not be read"
	else
		while IFS=$U read -r k n v; do
			[[ $k == A ]] || continue
			if [[ $n == all ]]; then
				RJ=crit RT="the recipient rules accept everything before they refuse recipients elsewhere"
				continue
			fi
			nets=""
			set -f
			for t in $v; do
				if [[ $t == +* ]]; then nets+=" $(LC_ALL=C awk -v FS="$U" -v n="${t#+}" '$1 == "L" && $2 == n { print $4 }' "$d/lists")"; else nets+=" $t"; fi
			done
			set +f
			nets_class "$nets"
			((NW)) && [[ $RJ != crit ]] && {
				RJ=crit
				((NW == 1)) && RJ=warn
				RT="the recipient rules accept $NWT for any recipient ($v)"
			}
		done <"$d/lists"
		if [[ $RJ != ok && -n $ifc ]]; then
			p=1
			set -f
			for t in ${ifc#<?}; do case $t in 127.* | ::1 | ::::1 | \[::1\]* | ";" | ":") ;; *) p=0 ;; esac done
			set +f
			((p)) && RJ=warn RT+="; it listens on this machine only"
		fi
		[[ -n $RT ]] || RT="only the hosts below may send anywhere"
	fi
	relay_rows "$RJ" "$RT"
	while IFS=$U read -r k n l v; do
		[[ $k == L ]] || continue
		t=d
		if [[ $l == hostlist ]]; then
			nets_class "$v"
			((NW)) && t=y
		fi
		[[ $v == *'${'* ]] && v="${v%%'${'*}(looked up)"
		set_row "$n" "${v:-(none)}" "${l%list} list" "$t"
	done <"$d/lists"
	rw_grp 1 "MAIN SETTINGS"
	while IFS= read -r l; do
		n=${l%% =*} v=${l#*=}
		if [[ $l != *=* ]]; then # a switch: "queue_only" or "no_queue_only"
			n=${l#no_} v=yes
			[[ $l == no_* ]] && v=no
		fi
		v=${v# }
		set_row "$n" "${v:-(empty)}" "" d
	done <"$d/conf"
	v=$(ut_tmo 10 "$EX" --version 2>/dev/null </dev/null | head -n 1)
	[[ $v =~ version\ ([0-9][0-9.]*) ]] && rw_fact ver "Exim ${BASH_REMATCH[1]}"
}

running() { # program : 0 when a process has this name
	{ ps -A -o comm= 2>/dev/null || ps -o comm= 2>/dev/null; } | LC_ALL=C awk -v n="$1" '{ sub(/^.*\//, "") } $0 == n { f = 1 } END { exit !f }'
}

# --- Sending domains --------------------------------------------------------------
AWK_DKCONF='
/^[ \t]*(#|$)/ { next }
{ k = tolower($1); v = $0; sub(/^[ \t]*[^ \t]+[ \t]+/, "", v); sub(/[ \t]+#.*$/, "", v); sub(/[ \t]+$/, "", v)
  if (k ~ /^(domain|selector|keyfile|keytable|signingtable|socket|mode)$/) print k U clean(v) }'
dk_rows() { # dir : what OpenDKIM signs, from its configuration; no key is read
	local tmpd=$1 f="" c k v dom="" sel="" key="" tab="" sock="" l q
	for c in ${MAIL_OPENDKIM_CONF:+"$MAIL_OPENDKIM_CONF"} /etc/opendkim.conf /etc/opendkim/opendkim.conf /usr/local/etc/opendkim.conf /opt/homebrew/etc/opendkim.conf; do
		[[ -f $c ]] && f=$c && break
	done
	rw_grp 2 "SIGNING (DKIM)"
	if [[ -z $f ]]; then
		rw_row 2 dk OpenDKIM "" "not installed" d "" "another program may sign (rspamd, Exim itself): this tool does not read those"
		return 0
	fi
	if [[ ! -r $f && -z ${PRIV[*]:-} ]]; then
		rw_row 2 dk OpenDKIM "" "not read" y "" "$f can only be read as root"
		return 0
	fi
	while IFS=$U read -r k v; do
		case $k in domain) dom=$v ;; selector) sel=$v ;; keyfile) key=$v ;; keytable) tab=$v ;; socket) sock=$v ;; esac
	done < <(${PRIV[@]+"${PRIV[@]}"} cat -- "$f" 2>/dev/null | LC_ALL=C awk -v U="$U" "$AWK_LIB$AWK_DKCONF")
	l=running k=g v=""
	running opendkim || l="not running" k=y
	if [[ $MTA == postfix && -n $sock ]]; then
		q=${sock#*:}
		q=${q%%@*}
		[[ $MILTERS == *"${q##*/}"* ]] || { k=y v="Postfix does not use it: its socket $sock is not in smtpd_milters or non_smtpd_milters"; }
	fi
	rw_row 2 dk OpenDKIM "" "$l" "$k" "" "${v:-$f, socket ${sock:-(none)}}"
	: >"$tmpd/keys"
	[[ -n $dom && -n $key ]] && for c in ${dom//,/ }; do printf '%s%s%s%s%s\n' "$c" "$U" "$sel" "$U" "$key" >>"$tmpd/keys"; done
	tab=${tab#refile:} tab=${tab#file:}
	if [[ $tab == /* ]]; then
		# name domain:selector:key ; the key can stand there itself and is not shown then
		${PRIV[@]+"${PRIV[@]}"} cat -- "$tab" 2>/dev/null | LC_ALL=C awk -v U="$U" "$AWK_LIB"'
			/^[ \t]*(#|$)/ { next }
			{ k = split($2, a, ":"); if (k < 3) next; p = a[3]; for (i = 4; i <= k; i++) p = p ":" a[i]; if (p !~ /^\//) p = "(written in the table)"; print clean(a[1]) U clean(a[2]) U clean(p) }' >>"$tmpd/keys"
		[[ -r $tab || -n ${PRIV[*]:-} ]] || rw_row 2 dk "$tab" "" "not read" y "" "the table of keys can only be read as root"
	elif [[ -n $tab ]]; then rw_row 2 dk KeyTable "" "not read" d "" "$tab: only plain files are read"; fi
	while IFS=$U read -r dom sel key; do
		[[ $dom == % ]] || host_ok "$dom" || continue
		[[ $sel =~ ^[A-Za-z0-9._-]+$ ]] || continue
		l="key is there" k=g v=$key
		if [[ $key != /* ]]; then k=y l="key in table"; elif ! ${PRIV[@]+"${PRIV[@]}"} test -e "$key"; then
			k=r l="no key file"
			[[ ${EUID:-1} == 0 || -n ${PRIV[*]:-} ]] || k=y l="not seen" v+=" (a key folder is closed to others: S reads as root)"
		elif [[ -n $(${PRIV[@]+"${PRIV[@]}"} find "$key" -prune -perm -004 2>/dev/null) ]]; then k=y l="open key" v+=": everybody on this machine can read it"; fi
		printf 'Y|2|key|%s|%s|%s|%s|%s|%s\n' "$dom" "$sel" "$l" "$k" "$sel$U$key" "$v" # rw_row takes no field marks
		[[ $dom == % ]] || DOMS+=" $dom"
		[[ " $SELS " == *" $sel "* ]] || SELS+="${SELS:+ }$sel"
	done <"$tmpd/keys"
	return 0
}

is_public() { # address
	local n
	nt_ip4 "$1" || nt_ip6 "$1" || return 1
	for n in $PRIV_NETS 0.0.0.0/8 224.0.0.0/3 ::/128 ff00::/8; do nt_in_net "$1" "$n" && return 1; done
	return 0
}
own_ips() { # -> IPS, the public addresses this server sends from, as far as they can be known here
	local a
	IPS=""
	for a in ${MAIL_IP:-${BINDIP:-}}; do is_public "$a" && [[ " $IPS " != *" $a "* ]] && IPS+="${IPS:+ }$a"; done
	[[ -n $IPS || -n ${MAIL_IP:-} ]] && return 0
	for a in $(ut_tmo 10 nt_addrs); do is_public "$a" && [[ " $IPS " != *" $a "* ]] && IPS+="${IPS:+ }$a"; done
	return 0
}

doms_pick() { # names -> DL_, those that can be asked about, at most 20
	local w g=1 n=0
	DL_=""
	[[ $- == *f* ]] && g=0
	set -f
	for w in ${1//[,;:]/ }; do
		host_ok "$w" || continue
		case .$w in .localhost.* | *.local | *.lan | *.internal | *.localdomain | *.home.arpa | *.corp | *.home | *.intranet | *.private) continue ;; esac
		[[ " $DL_ " == *" $w "* ]] || { ((n++ < 20)) && DL_+="${DL_:+ }$w"; }
	done
	((g)) && set +f
	return 0
}

scan_job() { # [rows at most, 0 = all] : everything that is on this machine; no DNS question
	local d max=${1:-0}
	bg_dir || return 1
	d=$(mktemp -d "$BG_DIR/scan.XXXXXX") || return 1
	pick_mta
	rw_fact mta "$MTA"
	MILTERS="" BINDIP="" DOMS="" SELS=${MAIL_SELECTORS:-}
	SELS=${SELS//[^A-Za-z0-9._ -]/}
	if [[ -n $MTA ]]; then
		log_rows "$d"
		if q_read "$d"; then q_rows "$d" "$max"; else rw_fact qerr "$QE"; fi
		if [[ $MTA == exim ]]; then running "$EX" || running exim || QDOWN=1; fi
		rw_fact down "$QDOWN"
		if [[ $MTA == exim ]]; then ex_conf "$d"; else pf_conf "$d"; fi
		dk_rows "$d"
		own_ips
		rw_fact ip "$IPS"
		doms_pick "${MAIL_DOMAINS:-$DOMS}"
		rw_fact doms "$DL_"
		rw_fact sels "$SELS"
	fi
	printf 'END\n'
	rm -rf -- "$d"
}

# --- Questions to DNS, only when asked for --------------------------------------------
dns_ptr() { # address -> PT, its name in reverse DNS ("" = none or no answer)
	PT=""
	if have getent; then PT=$(ut_tmo 15 getent hosts "$1" 2>/dev/null </dev/null); elif have dscacheutil; then
		PT=$(ut_tmo 15 dscacheutil -q host -a ip_address "$1" 2>/dev/null </dev/null | LC_ALL=C awk '/^name:/ { print "x", $2; exit }')
	fi
	read -r _ PT _ <<<"$PT"
	host_ok "$PT" || PT=""
}

auth_job() { # domains selectors addresses hostname : rows of sheet 2; the dns tool asks, this one reads its answer
	local d l z lab v rest c sel key=$4 a
	local root=$SCRIPT_DIR/../..
	bg_dir || return 1
	d=$(mktemp -d "$BG_DIR/auth.XXXXXX") || return 1
	rw_grp 2 "THIS SERVER'S ADDRESS"
	[[ -n $3 ]] || rw_row 2 ptr "address" "" "not known" d "" "it has no public address of its own (NAT?): name it in MAIL_IP"
	for a in $3; do
		dns_ptr "$a"
		if [[ -z $PT ]]; then
			rw_row 2 ptr "$a" "" "no name" y "" "no PTR name was found; many servers refuse mail from such an address. Your hoster sets it"
			rw_chk warn ptr "$a has no PTR name, or it could not be asked"
			continue
		fi
		nt_resolve "$PT"
		if [[ " $NT_RES " != *" $a "* ]]; then
			rw_row 2 ptr "$a" "" "no match" y "" "its name is $PT, but that name does not lead back to it"
			rw_chk warn ptr "$a: the name $PT does not lead back to it"
		else
			l="its name is $PT"
			[[ -z $key || $(printf '%s' "$PT" | tr '[:upper:]' '[:lower:]') == "$(printf '%s' "$key" | tr '[:upper:]' '[:lower:]')" ]] || l+=" (this server greets as $key)"
			rw_row 2 ptr "$a" "" ok g "" "$l"
			rw_chk ok ptr "$a: $PT"
		fi
	done
	if [[ -z $1 ]]; then
		rw_grp 2 DOMAINS
		rw_row 2 none "no sending domain" "" "" d "" "none is known from the settings: name them in MAIL_DOMAINS"
	elif [[ ! -r $root/tools/dns/run.sh || ! -r $root/cli.sh ]]; then
		rw_grp 2 DOMAINS
		rw_row 2 err "dns tool" "" missing y "" "SPF, DKIM and DMARC are asked through the dns tool of the toolbox"
		rw_chk unknown dns "the dns tool is not beside this one"
	else
		DNS_ZONES=$1 DNS_DKIM=${2:-default} TOOLBOX_NO_LOG=1 ut_tmo 120 "$BASH" "$root/cli.sh" dns --check spf dkim dmarc mx --json </dev/null >"$d/a" 2>"$d/a.err"
		# "zone: label: value (note)" in text, the level beside it
		LC_ALL=C awk -v U="$U" -v doms="$1" "$AWK_LIB$UT_ROWS_AWK"'
			/^}/ { whole = 1 }
			ut_row($0) == 1 && UTB == "findings" { n++; L[n] = J["level"]; N[n] = J["name"]; T[n] = clean(J["text"]) }
			END {
				k = split(doms, D, " ")
				if (!whole) { print "Y|2|group|DOMAINS|||h||"; print "Y|2|err|dns tool||not read|r||its answer was cut short"; print "C|unknown|dns|the answer of the dns tool was cut short"; exit }
				for (i = 1; i <= k; i++) {
					print "Y|2|group|" D[i] "|||h||"; dk = bad = spf = 0
					for (j = 1; j <= n; j++) {
						if (index(T[j], D[i] ": ") != 1) continue
						t = substr(T[j], length(D[i]) + 3); p = index(t, ": "); lab = substr(t, 1, p - 1); t = substr(t, p + 2)
						if (N[j] == "dkim") dk = 1
						if (N[j] == "spf") spf = 1
						if (L[j] == "unknown") bad = 1
						c = L[j] == "ok" ? "g" : L[j] == "crit" ? "r" : "y"
						v = L[j] == "ok" ? "ok" : L[j] == "crit" ? "broken" : L[j] == "warn" ? "check" : "not known"
						print "Y|2|dom|" lab "|" D[i] "|" v "|" c "|" N[j] "|" t
						print "C|" L[j] "|" N[j] "|" D[i] ": " lab ": " t
					}
					if (!spf && !bad) { print "Y|2|dom|SPF|" D[i] "|not found|y|spf|nothing says which servers may send for it (or the name is not in DNS)"; print "C|warn|spf|" D[i] ": no SPF record was found" }
					if (!dk && bad) { print "Y|2|dom|DKIM|" D[i] "|not known|y|dkim|DNS did not answer"; print "C|unknown|dkim|" D[i] ": DKIM: not known" }
					else if (!dk) { print "Y|2|dom|DKIM|" D[i] "|not found|y|dkim|no key in DNS under the selectors that were tried:" sels ". Name others in MAIL_SELECTORS"; print "C|warn|dkim|" D[i] ": no DKIM key found for" sels }
				}
			}' sels=" ${2:-default}" "$d/a"
	fi
	# Does the key in DNS belong to the key file? Needs to read the key: as root only.
	if have opendkim-testkey; then
		rw_grp 2 "KEY FILE AGAINST DNS"
		while IFS='|' read -r z sel v; do
			[[ -n $z && $z != % && $v == /* ]] || continue
			c=0
			${PRIV[@]+"${PRIV[@]}"} test -r "$v" || continue
			rest=$(ut_tmo 20 ${PRIV[@]+"${PRIV[@]}"} opendkim-testkey -d "$z" -s "$sel" -k "$v" </dev/null 2>&1) || c=$?
			rest=${rest##*$'\n'}
			rest=${rest#opendkim-testkey: }
			# It asks the root servers itself, not the resolver of this machine: where
			# that is blocked it finds no record, which says nothing about the key.
			if ((c == 0)); then lab=match l=g rest="the key in DNS belongs to $v"; elif [[ $rest == *match* ]]; then lab="no match" l=y c=warn; else lab="not compared" l=d c=unknown; fi
			rw_row 2 dom "$z" "$z" "$lab" "$l" dkim "$sel: $rest"
			[[ $c == 0 ]] || rw_chk "$c" dkim "$z: $sel: key file not the one in DNS, or not compared: $rest"
		done <<EOT
$5
EOT
	fi
	printf 'END\n'
	rm -rf -- "$d"
}

bl_res() {
	nt_resolve "$1"
	printf '%s' "$NT_RES"
}
bl_ask() { # reversed address, zone -> BA: the answer inside 127.0.0.0/8 · none · odd
	local a
	BA=none
	for a in $(ut_tmo 20 bl_res "$1.$2." </dev/null 2>/dev/null); do
		if [[ $a == 127.* ]]; then
			BA=$a
			return
		fi
		BA=odd
	done
	return 0
}
bl_job() { # addresses : is one of them on a blacklist. Only IPv4; only the address of this server
	local a z r t=0
	rw_grp 2 BLACKLISTS
	for a in $1; do
		nt_ip4 "$a" || {
			rw_row 2 bl "$a" "" "not asked" d "" "only IPv4 addresses are asked about"
			continue
		}
		t=1
		r=$((I4 & 255)).$((I4 >> 8 & 255)).$((I4 >> 16 & 255)).$((I4 >> 24 & 255))
		for z in $BL_ZONES; do
			host_ok "$z" || continue
			bl_ask "$r" "$z"
			case $BA in
			127.255.255.*)
				rw_row 2 bl "$z" "$a" "no answer" y "$z" "it refuses your resolver (code $BA): big public resolvers are not served. This is no listing"
				rw_chk unknown blacklist "$z refuses this resolver (code $BA)"
				;;
			127.*)
				rw_row 2 bl "$z" "$a" LISTED r "$z" "$a is listed (code $BA); x shows where to have it removed"
				rw_chk crit blacklist "$a is listed at $z (code $BA)"
				;;
			odd)
				rw_row 2 bl "$z" "$a" "no answer" y "$z" "your resolver gave an answer that is none of a blacklist's"
				rw_chk unknown blacklist "$z: your resolver gives answers of its own"
				;;
			none)
				# "Not listed" and "no answer" look the same. 127.0.0.2 is listed
				# everywhere as a test (RFC 5782): if that is missing, the list is not reached.
				bl_ask 2.0.0.127 "$z"
				if [[ $BA == 127.* && $BA != 127.255.255.* ]]; then
					rw_row 2 bl "$z" "$a" "not listed" g "$z" ""
					rw_chk ok blacklist "$a is not listed at $z"
				else
					rw_row 2 bl "$z" "$a" "no answer" y "$z" "it does not answer your resolver${BA:+ ($BA)}: nothing is known"
					rw_chk unknown blacklist "$z does not answer this resolver"
				fi
				;;
			esac
		done
	done
	((t)) || {
		[[ -n $1 ]] || rw_row 2 bl "address" "" "not known" d "" "name this server's public address in MAIL_IP"
		rw_chk unknown blacklist "the public address of this server is not known (MAIL_IP)"
	}
	printf 'END\n'
}

# --- Jobs -----------------------------------------------------------------------
merge() { # the parts -> the rows of all sheets
	local i
	rw_apply <<EOT
$P_SCAN
$P_DNS
$P_BL
EOT
	CNT[0]=$F_total
	[[ -z $F_qerr ]] || CNT[0]="?"
	MTA=$F_mta
	KEYS=""
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
		[[ ${Y_KIND[$i]} == key ]] || continue
		xsplit "${Y_X[$i]}"
		KEYS+="${Y_KEY[$i]}|${X[0]}|${X[1]}"$'\n'
	done
	return 0
}
whole() { [[ $1 == *$'\n'END || $1 == END ]]; }

start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="reading the queue, the settings and the log…"
	JOB=scan
	PRIV=()
	((ROOT_ON)) && PRIV=(sudo -n)
	((UI_ACTIVE)) && render # paint before forking
	bg_start scan_job "$ROW_MAX" && return 0
	JOB=""
	toast "could not start (no temporary folder)" "$RE"
}
start_auth() {
	[[ -n $MTA ]] || return 0
	AUTH_ON=1
	BUSY_MSG="asking DNS about the domains…"
	JOB=auth
	PRIV=()
	((ROOT_ON)) && PRIV=(sudo -n)
	bg_start auth_job "$F_doms" "$F_sels" "$F_ip" "$F_host" "$KEYS" && return 0
	JOB=""
	toast "could not start (no temporary folder)" "$RE"
}
need_auth() { # the domains sheet is open and DNS was not asked yet
	((SHEET == 2 && LOADED && ! AUTH_ON)) && ! bg_busy && start_auth
	return 0
}

job_collect() { # apply a finished job's result; 0 when the screen changed
	bg_busy || return 1
	local rc=0 j t=""
	bg_poll || rc=$?
	((rc == 1)) && return 1
	j=$JOB JOB=""
	((rc == 0)) && t=$(<"$BG_OUT")
	if ((rc == 0)) && whole "$t"; then
		case $j in
		scan) P_SCAN=$t ;;
		auth) P_DNS=$t ;;
		bl) P_BL=$t ;;
		esac
		merge
		build_list
		[[ $j != scan || -z $SCAN_DONE_MSG ]] || toast "$SCAN_DONE_MSG" "$GR"
	else
		((LOADED)) || { P_SCAN="F|qerr|the reading was stopped" && merge; }
		build_list
		toast "could not read it — press r to retry" "$RE"
	fi
	need_auth
	return 0
}
on_return() { ((NO_SCAN)) || start_scan; }

# --- Lists ------------------------------------------------------------------
age_to() { # seconds -> AGE ("3d")
	local s=$1
	AGE=""
	[[ $s =~ ^[0-9]{1,10}$ ]] || return 0
	s=$((10#$s))
	if ((s < 120)); then AGE="${s}s"; elif ((s < 7200)); then AGE="$((s / 60))m"; elif ((s < 172800)); then AGE="$((s / 3600))h"; else AGE="$((s / 86400))d"; fi
}
size_to() { # bytes -> SIZE
	SIZE=""
	[[ $1 =~ ^[0-9]{1,12}$ ]] || return 0
	if ((10#$1 < 1024)); then SIZE="${1}B"; else
		kb_human "$((10#$1 / 1024))"
		SIZE=$KBH
	fi
}
to_word() { # first, recipients -> TW
	TW=$1
	[[ ${2:-1} =~ ^[0-9]{1,7}$ ]] && ((10#${2:-1} > 1)) && TW="$1 +$((10#$2 - 1))"
	return 0
}

sheet_columns() {
	case $SHEET in
	0) COLH=(SENDER STATE AGE "RECIPIENT:36" "REASON:80" "SIZE:7:r" "ID:24") ;;
	1) COLH=(SETTING "" "" "VALUE:90") ;;
	2) COLH=(NAME RESULT "" "DETAIL:100") ;;
	*) COLH=("HOUR / SENDER" "" "" "SENT:6:r" "DEFERRED:8:r" "BOUNCED:7:r" "REJECTED:8:r") ;;
	esac
}
row_cols() { # item index -> ROWC, ROWA
	xsplit "${Y_X[$1]}"
	ROWA=""
	case ${Y_KIND[$1]} in
	msg)
		age_to "${X[1]:-}"
		ROWA=$AGE
		size_to "${X[2]:-}"
		to_word "${X[4]%%, *}" "${X[3]:-1}"
		ROWC=("$TW" "${Y_NOTE[$1]}" "$SIZE" "${Y_ARG[$1]}")
		;;
	set) ROWC=("${X[0]:-}") ;;
	relay | err) ROWC=("${Y_NOTE[$1]}") ;;
	hour) ROWC=("${X[0]}" "${X[1]}" "${X[2]}" "${X[3]}") ;;
	dk | key | ptr | dom | bl | none) ROWC=("${Y_NOTE[$1]}") ;;
	esac
	return 0
}
item_key() { # sheet index -> IK
	IK=""
	[[ $1 == 0 && ${Y_KIND[$2]} == msg ]] && IK=${Y_ARG[$2]}
	return 0
}
build_list() {
	NMARK=0
	rw_list
	sel_skip 1
	return 0
}

# --- Rendering (fork-free) --------------------------------------------------
prim_label() {
	PRIM=refresh
	sel_gi || return 0
	case ${Y_KIND[$GI]} in
	msg) PRIM="view it" ;;
	hour | from) PRIM="open the log" ;;
	dom | ptr | key | dk | none) PRIM="ask again" ;;
	bl) if [[ ${Y_CODE[$GI]} == r ]]; then PRIM="removal page"; else PRIM="ask again"; fi ;;
	esac
}

det_none() {
	if ((! LOADED)); then
		det_head mail
		DL+=("${TX}Reading…${R}")
	elif [[ -z $MTA ]]; then
		det_head "no mail server here"
		dl_wrap "$TX" "Neither Postfix nor Exim is installed on this machine${MAIL_MTA:+ (MAIL_MTA=$MAIL_MTA)}."
		DL+=("")
		if on_windows; then dl_wrap "$DI" "They do not run on Windows. Start the tool on the mail server: toolbox @host mail"; else DL+=("${DI}apt install postfix${R}" "${DI}dnf install postfix${R}"); fi
	elif [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}" "")
		DL+=("${TX}Another word, or${R} ${B}Esc${R}${TX} to clear the search.${R}")
	elif ((SHEET == 0)) && [[ -n $F_qerr ]]; then
		det_head "the queue could not be read"
		dl_wrap "$RE" "$F_qerr"
		DL+=("")
		dl_wrap "$TX" "So nothing can be said about it: it may hold mail."
		DL+=("") && dl_keys "S|read as root" "r|try again"
	elif ((SHEET == 0)); then
		DL+=("${DI}the queue is empty${R}" "")
		[[ $F_down == 1 ]] && dl_wrap "$YE" "But the mail server does not run."
		dl_wrap "$TX" "Every mail was delivered or sent back. T sends a test mail and follows it."
	elif ((SHEET == 3)); then
		det_head "no log"
		dl_wrap "$YE" "${F_logerr:-No line of the mail server was found in $F_log.}"
		DL+=("") && dl_keys "S|read as root"
	else DL+=("${DI}nothing here${R}"); fi
}

build_details() { # [visible rows]
	local i c v k
	DL=()
	CTA_AT=-1
	if ! sel_gi; then
		det_none
		return
	fi
	i=$GI c=${Y_CODE[$GI]} v=${Y_VAL[$GI]} k=${Y_KIND[$GI]}
	xsplit "${Y_X[$i]}"
	det_head "${Y_KEY[$i]}"
	[[ -z $v ]] || det_state "$c" "$v"
	case $k in
	msg)
		age_to "${X[1]:-}"
		size_to "${X[2]:-}"
		det_field id "${Y_ARG[$i]}"
		det_field age "$AGE"
		det_field size "$SIZE"
		det_field to "${X[3]} recipient$([[ ${X[3]} == 1 ]] || printf s)"
		dl_wrap "$MU" "${X[4]}"
		if [[ -n ${Y_NOTE[$i]} ]]; then
			det_sub "why it waits"
			dl_wrap "$YE" "${Y_NOTE[$i]}"
		elif [[ $MTA == exim && $v == deferred ]]; then dl_wrap "$DI" "Its reason is not in the part of the log that was read."; fi
		[[ ${X[6]:-0} == 1 ]] && dl_wrap "$DI" "Some characters of the sender cannot be shown."
		cta_mark
		dl_cta "$c" "$v" "view it"
		if [[ $v == hold || $v == frozen ]]; then dl_keys "t|release" "d|delete" "L|its log lines"; else dl_keys "R|deliver now" "t|hold" "d|delete" "L|its log lines"; fi
		;;
	relay)
		if [[ $c == g ]]; then dl_wrap "$TX" "${Y_NOTE[$i]}"; else
			dl_wrap "$YE" "Looks so because ${Y_NOTE[$i]}."
			DL+=("")
			dl_wrap "$TX" "Anybody who reaches port 25 could then send spam through this server, and its address would end on blacklists."
		fi
		dl_wrap "$DI" "This is read from the settings. Nobody was asked and nothing was sent."
		;;
	set)
		dl_wrap "$TX" "${X[0]:-}"
		[[ -z ${Y_NOTE[$i]} ]] || { DL+=("") && dl_wrap "$([[ $c == y ]] && printf '%s' "$YE" || printf '%s' "$DI")" "${Y_NOTE[$i]}"; }
		cta_mark
		dl_keys "y|copy the value"
		;;
	hour)
		det_bars 0 "sent|${X[0]}|${X[0]}|g" "deferred|${X[1]}|${X[1]}|y" "bounced|${X[2]}|${X[2]}|r" "rejected|${X[3]}|${X[3]}|d"
		DL+=("")
		dl_wrap "$DI" "sent, deferred and bounced count one per recipient and try; rejected are mails this server did not take."
		[[ -n $F_cut ]] && dl_wrap "$DI" "Only the newest $F_cut MB of the log were read."
		cta_mark
		dl_cta "$c" "$v" "open the log"
		;;
	from)
		dl_wrap "$TX" "Mails of this sender in the log since $F_logfrom."
		cta_mark
		dl_cta "$c" "$v" "open the log"
		;;
	more) dl_wrap "$DI" "${Y_NOTE[$i]}" ;;
	*)
		[[ -z ${Y_NOTE[$i]} ]] || dl_wrap "$([[ $c == [yr] ]] && printf '%s' "$YE" || printf '%s' "$TX")" "${Y_NOTE[$i]}"
		if [[ $k == key ]]; then det_field selector "${X[0]}"; fi
		if [[ $k == bl && $c == r ]]; then
			bl_page "${X[0]}"
			DL+=("")
			dl_wrap "$TX" "${BP:-See the website of this list.}"
			dl_wrap "$DI" "Find out why first (an infected account, an open relay), or it is listed again."
		fi
		cta_mark
		prim_label
		dl_cta "$c" "${v:-ready}" "$PRIM"
		dl_keys "O|the dns tool" "x|blacklists"
		;;
	esac
	det_trim "${1:-0}"
}
bl_page() { # zone -> BP
	local z u
	BP=""
	while IFS='|' read -r z u; do [[ $z == "$1" ]] && BP=$u; done <<EOT
$BL_PAGES
EOT
}

sheet_keys() {
	case $SHEET in
	0) KK=("R|deliver" "t|hold" "d|delete" "v|view" "w|group by" "T|test mail" "L|log") ;;
	1) KK=("T|test mail" "L|log" "y|copy") ;;
	2) KK=("x|blacklists" "O|dns tool" "T|test mail") ;;
	*) KK=("L|open the log" "T|test mail") ;;
	esac
	((SHEET == 0 || SHEET == 3)) && needs_sudo && ((! ROOT_ON)) && KK+=("S|as root")
	return 0
}
sheet_legend() {
	if ((SHEET == 0)); then
		ST_C="  ${GR}●${R}${DI} on its way  ${R}${YE}●${R}${DI} deferred  ${R}${DI}○ held${R}"
		ST_P="  ● on its way  ● deferred  ○ held"
	else
		ST_C="  ${GR}●${R}${DI} fine  ${R}${YE}●${R}${DI} attention  ${R}${RE}●${R}${DI} broken${R}"
		ST_P="  ● fine  ● attention  ● broken"
	fi
}
sheet_counts() {
	if ((SHEET == 0)) && [[ -z $F_qerr ]]; then CNP="${F_total:-0} mails  ·  ${F_deferred:-0} deferred  ·  ${F_held:-0} held"; else CNP="$((COUNT - NHEAD)) shown"; fi
}
header_right2() { # cols -> H2 / H2P
	local c=$DI
	if ((! LOADED)); then H2P="…"; elif [[ -z $MTA ]]; then H2P="no mail server"; else
		H2P=${F_ver:-$MTA}
		[[ $F_down == 1 ]] && H2P+=" · not running" c=$RE
	fi
	ctl_clean H2P "$H2P"
	H2="$c$H2P$R"
}
empty_msg() {
	if ((! LOADED)); then EMSG="reading…"; elif [[ -z $MTA ]]; then EMSG="Postfix or Exim is not installed"; elif [[ -n $QUERY ]]; then EMSG="nothing matches “${QUERY}” — Esc clears"; elif ((SHEET == 0)) && [[ -n $F_qerr ]]; then EMSG="the queue could not be read"; elif ((SHEET == 0)); then EMSG="the queue is empty"; else EMSG="nothing here"; fi
}

cmd_label() { # cmd… -> SHOWN, as the user would type it
	local w
	case $1 in
	mq_do) q_cmd "$2" "$3" ;;
	mq_flush) if [[ $MTA == exim ]]; then SHOWN="$EX -qf"; else SHOWN="postqueue -f"; fi ;;
	mq_send)
		SHOWN=sendmail
		[[ $MTA == exim ]] && SHOWN=$EX
		SHOWN+=" -i -f $2 -- $3"
		;;
	*)
		SHOWN=""
		for w in "$@"; do SHOWN+="$w "; done
		SHOWN=${SHOWN% }
		;;
	esac
}

render() { sheet_render; }

draw_help() {
	local -a leave
	if ((HOSTED)); then
		leave=("${B}q${R} / ${B}b${R}          back to the toolbox list" "${B}Q${R} / ${B}Ctrl-C${R}     quit the toolbox")
	else leave=("${B}q${R}              quit"); fi
	BOX=(
		""
		"${B}↑ ↓${R}${DI} / ${R}${B}j k${R}      move selection"
		"${B}g${R} / ${B}G${R}          first / last ${DI}·${R} ${B}PgUp PgDn${R} a page"
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}4${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet ${DI}·${R} ${B}r${R} refresh"
		""
		"${B}R${R}              deliver now: this one, the marked, or all"
		"${B}t${R}              hold / release"
		"${B}d${R}              delete: one, the marked, all of a sender"
		"${B}v${R}              view headers and the start (private!)"
		"${B}Space${R} ${DI}/${R} ${B}a${R}      mark / mark all"
		"${B}w${R}              group by reason, domain, sender, nothing"
		"${B}T${R}              send a test mail and follow it"
		"${B}L${R}              the log, or the lines of this mail"
		"${B}x${R}              ask the blacklists; where to be removed"
		"${B}O${R}              the dns tool ${DI}·${R} ${B}S${R} read as root ${DI}·${R} ${B}y${R} copy"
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

# --- Changes to the queue -------------------------------------------------------------
# TGT holds the mails an action is for, as "id, sender, arrival" lines. Postfix
# gives a short id again to a later mail, so before the change the queue is read
# once more and an id counts only when sender and arrival are still the same.
TGT="" TN=0
tgt_add() { # id sender arrival ; 1 = not an id
	id_ok "$1" || return 1
	TGT+="$1$U$2$U$3"$'\n'
	TN=$((TN + 1))
}
tgt_rows() { # the marked mails, else the selected one ; 1 with a toast
	local i
	TGT="" TN=0
	if [[ $SHEET != 0 ]] || { ((! NMARK)) && { ! sel_gi || [[ ${Y_KIND[$GI]} != msg ]]; }; }; then
		not_here "$1" "$2"
		return 1
	fi
	if ((NMARK)); then
		for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
			[[ ${Y_KIND[$i]} == msg && $MARKS == *" ${Y_ARG[$i]} "* ]] && tgt_add "${Y_ARG[$i]}" "${Y_KEY[$i]}" "${Y_X[$i]%%"$U"*}"
		done
	else tgt_add "${Y_ARG[$GI]}" "${Y_KEY[$GI]}" "${Y_X[$GI]%%"$U"*}"; fi
	((TN)) && return 0
	toast "its id does not have the form of a queue id: it is not passed on" "$YE"
	return 1
}

now_dir() {
	bg_dir || return 1
	[[ -d $BG_DIR/now ]] || mkdir -- "$BG_DIR/now"
}
q_now() { # the queue as it is now -> $BG_DIR/now/q ; 1 = QE
	QE="no temporary folder"
	now_dir || return 1
	((ACT_ON)) && act_status "reading the queue once more…"
	PRIV=()
	: >"$BG_DIR/now/reasons"
	q_read "$BG_DIR/now" && return 0
	needs_sudo || return 1
	as_root true || return 1
	PRIV=(as_root)
	q_read "$BG_DIR/now"
}
still() { # [state…] : how many mails of TGT are in now/q, unchanged -> SN ; their ids in now/ids
	printf '%s' "$TGT" >"$BG_DIR/now/tgt"
	LC_ALL=C awk -v FS="$U" -v st=" $* " '
		NR == FNR { s[$1] = $2; a[$1] = $3 + 0; want[$1] = 1; next }
		($1 in want) && s[$1] == $5 && a[$1] == $3 + 0 && (st == "  " || index(st, " " $2 " ")) { print $1 }' "$BG_DIR/now/tgt" "$BG_DIR/now/q" >"$BG_DIR/now/ids"
	SN=$(wc -l <"$BG_DIR/now/ids")
	SN=$((SN))
}

q_cmd() { # op file-with-ids -> SHOWN
	local l n=0 few="" o
	while IFS= read -r l; do ((n++ < 3)) && few+=" $l"; done <"$2"
	((n > 3)) && few+=" …"
	case $MTA:$1 in
	exim:hold) o="$EX -Mf$few" ;;
	exim:release) o="$EX -Mt$few" ;;
	exim:delete) o="$EX -Mrm$few" ;;
	exim:retry) o="$EX -M$few" ;;
	*:retry) o="postqueue -i${few}" ;;
	*:hold) o="postsuper -h -  <$few" ;;
	*:release) o="postsuper -H -  <$few" ;;
	*) o="postsuper -d -  <$few" ;;
	esac
	((n > 3)) && o+="  ($n ids)"
	SHOWN=$o
}
ex_bg() { # a delivery by Exim goes on by itself: ended halfway, a mail could arrive twice
	# shellcheck disable=SC2016
	as_root sh -c 'trap "" HUP INT; "$@" </dev/null >/dev/null 2>&1 &' sh "$EX" "$@"
}
mq_do() { # op file-with-ids : every line was checked by id_ok
	local l rc=0
	local -a a=()
	case $MTA:$1 in
	postfix:delete) as_root postsuper -d - <"$2" ;;
	postfix:hold) as_root postsuper -h - <"$2" ;;
	postfix:release) as_root postsuper -H - <"$2" ;;
	postfix:retry) while IFS= read -r l <&4; do postqueue -i "$l" </dev/null || rc=$?; done 4<"$2" && return "$rc" ;;
	exim:*)
		while :; do
			l=""
			IFS= read -r l <&4 && a+=("$l")
			if ((${#a[@]} >= 100)) || { [[ -z $l ]] && ((${#a[@]})); }; then
				case $1 in
				delete) as_root "$EX" -Mrm "${a[@]}" </dev/null || rc=$? ;;
				hold) as_root "$EX" -Mf "${a[@]}" </dev/null || rc=$? ;;
				release) as_root "$EX" -Mt "${a[@]}" </dev/null || rc=$? ;;
				retry) ex_bg -M "${a[@]}" || rc=$? ;;
				esac
				a=()
			fi
			[[ -n $l ]] || break
		done 4<"$2"
		return "$rc"
		;;
	*) return 1 ;;
	esac
}
mq_flush() { if [[ $MTA == exim ]]; then ex_bg -qf; else postqueue -f; fi; }

tgt_show() { # the mails of TGT, for a reader
	local id s a
	printf '%s' "$TGT" | while IFS=$U read -r id s a; do printf '    %-26s %s\n' "$id" "$s"; done | act_list
	printf '\n'
}
typed() { # what happens, text : the text typed, and the host's name on a production machine
	local a=""
	if [[ $GATE == ro ]]; then
		gate "$1"
		return 1
	fi
	ask_name a "  $1 Type $2 to go on: " "$2"
	if [[ $a != "$2" ]]; then
		printf '  %snot confirmed%s\n' "$YE" "$R"
		return 1
	fi
	prod_typed
}
mails() { if (($1 == 1)); then MW="1 mail"; else MW="$1 mails"; fi; }

run_op() { # op : after the yes. Reads again, changes what is still the same, looks at the result
	local op=$1 n
	if ! q_now; then
		term_close "nothing was changed: the queue could not be read again ($QE)" "$RE"
		cli_done 1
		return 1
	fi
	still
	if ((SN == 0)); then
		term_close "nothing was changed: not in the queue any more, or another mail has that id now" "$YE"
		cli_done 1
		return 1
	fi
	n=$SN
	((n < TN)) && printf '  %s%s of %s are not in the queue any more, or are other mails now: left alone.%s\n\n' "$YE" "$((TN - n))" "$TN" "$R"
	MARKS=" "
	run_shown mq_do "$op" "$BG_DIR/now/ids"
	mails "$n"
	if [[ -n $GATE ]]; then
		term_close ""
		return 0
	fi
	if [[ $op == retry ]]; then
		if ((RC)); then term_close "not tried" "$RE"; else term_close "$MW: a delivery was started" "$GR"; fi
		return "$RC"
	fi
	# Neither program says by its exit code what it did to which mail.
	if ! q_now; then
		term_close "sent, but the queue could not be read afterwards: look again" "$YE"
		cli_done 1
		return 1
	fi
	case $op in
	hold) still deferred active incoming maildrop ;;
	release) still hold frozen ;;
	*) still ;;
	esac
	if ((SN || RC)); then
		((SN)) && printf '  %s%s of %s unchanged: being delivered just now, or refused.%s\n' "$YE" "$SN" "$n" "$R"
		cli_done 1
		term_close "$op: $SN of $n not done" "$RE"
		return 1
	fi
	case $op in hold) op="on hold" ;; release) op="released" ;; *) op="deleted" ;; esac
	term_close "$MW $op" "$GR"
}

do_hold() { # [hold|release] ; t
	local w=${1:-} i any=0
	if [[ -z $w ]]; then
		tgt_rows t "it holds a mail back, or lets it go" || return
		for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
			[[ ${Y_KIND[$i]} == msg && $TGT == *"${Y_ARG[$i]}$U"* && ${Y_VAL[$i]} != hold && ${Y_VAL[$i]} != frozen ]] && any=1
		done
		w=release
		((any)) && w=hold
	fi
	mails "$TN"
	term_open "$w $MW"
	tgt_show
	if [[ $w == hold ]]; then printf '  Nothing tries to deliver it until it is released.\n\n'; else printf '  It is delivered with the next tries again.\n\n'; fi
	if ! confirm_yes "  $w $MW? [y/N] "; then
		term_close "nothing changed" "$YE"
		return
	fi
	run_op "$w"
}

do_retry() { # [all|one] ; R
	local w=${1:-} sel=0 one="the selected one" opt
	if [[ -z $MTA ]]; then
		not_here R "there is no mail server here"
		return
	fi
	if [[ -z $w ]]; then
		w=all
		((SHEET == 0)) && { ((NMARK)) || { sel_gi && [[ ${Y_KIND[$GI]} == msg ]]; }; } && sel=1
	fi
	if ((sel)); then
		tgt_rows R "it delivers now" || return
		mails "$TN"
		((NMARK)) && one="the marked ones"
		term_open "Deliver now"
		form_new
		opt=$one
		form_add opt deliver pick "$one" "←→ changes it" "$one|the whole queue"
		form_run Deliver || {
			TERM_NOWAIT=1
			term_close ""
			return
		}
		w=all
		[[ $opt == "$one" ]] && w=one
	else term_open "Deliver now"; fi
	if [[ $w == one ]]; then
		tgt_show
		[[ $'\n'"$(held_of)" == $'\n' ]] || printf '  %sA held mail stays: t releases it first.%s\n\n' "$YE" "$R"
		mails "$TN"
		if ! confirm_yes "  Try to deliver $MW now? [y/N] "; then
			term_close "nothing changed" "$YE"
			return
		fi
		run_op retry
		return
	fi
	printf '  Every deferred mail is tried now%s, without waiting for its turn.\n  Held mails stay. Servers that asked you to come back later may see it as pressure.\n\n' "${F_deferred:+ ($F_deferred)}"
	if ! confirm_yes "  Flush the whole queue? [y/N] "; then
		term_close "nothing changed" "$YE"
		return
	fi
	[[ $MTA == exim ]] && needs_sudo && { as_root true || {
		term_close "not flushed: it needs root" "$RE"
		cli_done 1
		return
	}; }
	run_shown mq_flush
	if ((RC)); then term_close "not flushed" "$RE"; else term_close "the queue is being delivered; r shows what is left" "$GR"; fi
}
held_of() { # the ids of TGT that are held in the list
	local i
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do [[ ${Y_KIND[$i]} == msg && $TGT == *"${Y_ARG[$i]}$U"* && (${Y_VAL[$i]} == hold || ${Y_VAL[$i]} == frozen) ]] && printf '%s\n' "${Y_ARG[$i]}"; done
}

sender_tgt() { # sender : every mail of theirs in now/q -> TGT TN ; 1 = names that are not shown exactly
	local id a odd
	TGT="" TN=0
	while IFS=$U read -r id a odd; do
		[[ $odd == 1 ]] && return 1
		tgt_add "$id" "$1" "$a"
	done < <(W="$1" LC_ALL=C awk -v FS="$U" '$5 == ENVIRON["W"] { print $1 FS $3 FS $6 }' "$BG_DIR/now/q")
	return 0
}
do_delete() { # d
	local what=one n=0 i s="" all
	tgt_rows d "it deletes mails of the queue" || return
	if ((! NMARK)); then
		s=${Y_KEY[$GI]}
		for ((i = 0; i < ${#Y_KIND[@]}; i++)); do [[ ${Y_KIND[$i]} == msg && ${Y_KEY[$i]} == "$s" ]] && n=$((n + 1)); done
	fi
	mails "$TN"
	term_open "Delete mail"
	if ((n > 1)); then
		all="all of this sender"
		what="only this one"
		form_new
		form_add what delete pick "$what" "←→ changes it; the sender has $n or more" "$what|$all"
		form_run Delete || {
			TERM_NOWAIT=1
			term_close ""
			return
		}
		if [[ $what == "$all" ]]; then
			delete_sender "$s"
			return
		fi
	fi
	delete_tgt
}
delete_tgt() { # on an open screen : the mails of TGT, one or the marked
	local all=$TN
	tgt_show
	mails "$TN"
	((TN == 1)) && all=${TGT%%"$U"*}
	if ! typed "$MW: deleted for good, nobody is told." "$all"; then
		term_close "nothing deleted" "$YE"
		return
	fi
	run_op delete
}
delete_sender() { # sender, on an open screen : counted now; what arrives later is not touched
	if ! q_now; then
		term_close "the queue could not be read: $QE" "$RE"
		cli_done 1
		return
	fi
	if ! sender_tgt "$1"; then
		term_close "this sender has characters that cannot be shown: mark the mails and delete those" "$YE"
		cli_done 1
		return
	elif ((TN == 0)); then
		term_close "no mail of $1 in the queue"
		cli_done 0
		return
	fi
	printf '  Every mail in the queue from %s%s%s:\n\n' "$B" "$1" "$R"
	tgt_show
	[[ $1 == "<>" ]] && printf '  %sThese are bounces: your users do not learn then that a mail of theirs failed.%s\n\n' "$YE" "$R"
	mails "$TN"
	if ! typed "$MW: deleted for good, nobody is told." "$TN"; then
		term_close "nothing deleted" "$YE"
		return
	fi
	run_op delete
}

# --- Looking ----------------------------------------------------------------------
CLEAN_TEXT='{ sub(/\r$/, ""); gsub(/[\001-\010\013-\037\177]/, "?"); gsub(/\302[\200-\237]/, "?"); print }'
mail_text() { # id : headers, and the first lines of the body
	local rc=0
	printf '%sPRIVATE — somebody'"'"'s mail. It is not logged and not kept.%s\n\n' "$RE" "$R"
	if [[ $MTA == exim ]]; then
		ut_tmo 30 as_root "$EX" -Mvc "$1" </dev/null 2>"$BG_DIR/now/err" >"$BG_DIR/now/mail" || rc=$?
	else
		{ ut_tmo 30 as_root postcat -hq "$1" </dev/null && printf '\n' && ut_tmo 30 as_root postcat -bq "$1" </dev/null; } 2>"$BG_DIR/now/err" >"$BG_DIR/now/mail" || rc=$?
	fi
	if ((rc)) || [[ ! -s $BG_DIR/now/mail ]]; then
		mta_err "$BG_DIR/now/err" "$rc"
		printf '%s\n' "$ET"
	else
		head -c 200000 "$BG_DIR/now/mail" | LC_ALL=C awk 'body && ++n > 40 { print "[… only the start is shown]"; exit } '"$CLEAN_TEXT"' /^$/ { body = 1 }'
	fi
	: >"$BG_DIR/now/mail"
}
do_view() { # v, Enter
	local id s a
	sel_gi && [[ $SHEET == 0 && ${Y_KIND[$GI]} == msg ]] || {
		not_here v "it shows a mail of the queue"
		return
	}
	id=${Y_ARG[$GI]} s=${Y_KEY[$GI]} a=${Y_X[$GI]%%"$U"*}
	TGT="" TN=0
	tgt_add "$id" "$s" "$a" || {
		toast "its id does not have the form of a queue id" "$YE"
		return
	}
	term_open "Mail $id"
	if needs_sudo && ! as_root true; then
		term_close "not opened: it needs root" "$YE"
		return
	fi
	if ! q_now || { still && ((SN == 0)); }; then
		term_close "this mail is not in the queue any more${QE:+ ($QE)}" "$YE"
		return
	fi
	page mail_text "$id"
	: >"$BG_DIR/page.$ACT_SEQ" # the copy of the viewer
	term_close ""
}

log_follow() { # line by line, without control characters
	local l
	if [[ $LOGK == journal ]]; then as_root journalctl --no-pager -q -o short-iso SYSLOG_FACILITY=2 -n 50 -f; else r_root "$LOGP" tail -n 50 -f "$LOGP"; fi 2>&1 | while IFS= read -r l; do
		ctl_clean l "$l"
		printf '%s\n' "$l"
	done
}
log_of() { # id
	log_cat | LC_ALL=C grep -F -- "$1" | LC_ALL=C awk "$CLEAN_TEXT" | grep . || printf 'no line about %s in the part of the log that was read\n' "$1"
}
do_log() { # L ; Enter on the log sheet
	local id=""
	[[ -n $MTA ]] || {
		not_here L "there is no mail server here"
		return
	}
	((SHEET == 0)) && sel_gi && [[ ${Y_KIND[$GI]} == msg ]] && id_ok "${Y_ARG[$GI]}" && id=${Y_ARG[$GI]}
	term_open "${id:+$id in the }mail log"
	log_find
	if [[ -z $LOGK ]]; then
		term_close "$LOGE" "$YE"
		return
	fi
	PRIV=()
	if needs_sudo && { [[ $LOGK == journal ]] || [[ ! -r $LOGP ]]; }; then
		if as_root true; then PRIV=(as_root); elif [[ $LOGK == file ]]; then
			term_close "not opened: it needs root" "$YE"
			return
		fi
	fi
	if [[ -n $id ]]; then page log_of "$id"; else
		PB_FOLLOW=(log_follow)
		if [[ $LOGK == journal ]]; then page_journal ${PRIV[@]+"${PRIV[@]}"} journalctl --no-pager -q -o short-iso SYSLOG_FACILITY=2; else page_file "$LOGP" end; fi
	fi
	term_close ""
}

# --- The test mail --------------------------------------------------------------------
mq_send() { # from to : MID its Message-ID
	printf 'From: <%s>\nTo: <%s>\nSubject: Test from the CLI Toolbox\nMessage-ID: %s\nAuto-Submitted: auto-generated\n\nThis is a test mail. It was sent with the mail tool of the CLI Toolbox.\n' "$1" "$2" "$MID" |
		"$([[ $MTA == exim ]] && printf '%s' "$EX" || printf sendmail)" -i -f "$1" -- "$2"
}
route_text() { # -> RTX, the server it goes to, as far as the settings say
	local i
	RTX="the mail server of its domain (MX), or what a transport table says"
	[[ $MTA == exim ]] && RTX="as the routers of Exim say"
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
		[[ ${Y_KIND[$i]} == set && ${Y_KEY[$i]} == relayhost && ${Y_X[$i]} != "(none)" ]] && RTX="the relayhost ${Y_X[$i]}"
	done
	return 0
}
test_check() { # form check
	addr_ok "$tf" || {
		form_bad tf "a plain address, please: name@example.com"
		return 1
	}
	addr_ok "$tt" || {
		form_bad tt "a plain address, please: name@example.com"
		return 1
	}
}
do_test() { # [to [from]] ; T
	local tt=${1:-} tf=${2:-} who=${USER:-root} MID off=1 rc
	[[ -n $MTA ]] || {
		not_here T "there is no mail server here"
		return
	}
	[[ $who =~ ^[A-Za-z0-9._-]+$ ]] || who=root
	[[ -n $tf ]] || tf="$who@${F_host:-localhost.localdomain}"
	route_text
	term_open "Test mail"
	if ((CLI_ON)); then
		if ! addr_ok "$tt" || ! addr_ok "$tf"; then
			cli_bad "TO and FROM are plain addresses: name@example.com"
			return
		fi
	else
		form_new
		form_add tt to text "$tt" "your own mailbox at another provider shows the most"
		form_add tf from text "$tf" "bounces go there"
		form_run Next test_check || {
			TERM_NOWAIT=1
			term_close ""
			return
		}
	fi
	((CLI_ON)) && printf '  to    %s\n  from  %s\n' "$tt" "$tf" # the form shows them on the screen
	printf '  over  %s\n\n' "$RTX"
	if ! confirm_yes "  Send it? [y/N] "; then
		term_close "nothing was sent" "$YE"
		return
	fi
	log_find
	PRIV=()
	if [[ -z $GATE && -n $LOGK ]] && needs_sudo && { [[ $LOGK == journal ]] || [[ ! -r $LOGP ]]; }; then as_root true && PRIV=(as_root); fi
	ut_now
	MID="<toolbox.$UT_AT.$$.$RANDOM@${F_host:-localhost.localdomain}>"
	if [[ $LOGK == file ]]; then
		off=$(${PRIV[@]+"${PRIV[@]}"} wc -c "$LOGP" 2>/dev/null)
		off=${off#"${off%%[![:space:]]*}"}
		off=${off%% *}
		[[ $off =~ ^[0-9]{1,15}$ ]] && off="+$((off + 1))" || off=+1
	else off="@$UT_AT"; fi
	run_shown mq_send "$tf" "$tt"
	rc=$RC
	if [[ -n $GATE ]] || ((rc)); then
		if ((rc)); then term_close "not sent" "$RE"; else term_close ""; fi
		return
	fi
	test_follow "$off"
}
AWK_TEST='
# The id of the mail with our Message-ID, its lines, and how it ended.
BEGIN { mid = ENVIRON["M"] }
{ line[NR] = $0 }
id == "" && index($0, mid) {
	if (mta == "exim") { k = split($0, w, " "); for (i = 3; i <= 5 && i < k; i++) if (w[i + 1] == "<=") id = w[i] }
	else if (match($0, / postfix[^ ]*\/cleanup\[[0-9]+\]: /)) { id = substr($0, RSTART + RLENGTH); sub(/:.*/, "", id) }
}
END {
	if (id == "") { print "W"; exit }
	r = "W"
	for (i = 1; i <= NR; i++) {
		if (!index(line[i], " " id)) continue
		if (line[i] ~ /, status=sent| => | -> /) r = "S"
		else if (line[i] ~ /, status=(bounced|expired)| \*\* /) r = "B"
		else if (line[i] ~ /, status=deferred| == /) r = "D"
	}
	print r, id
	for (i = 1; i <= NR; i++) if (index(line[i], " " id)) { print line[i] }
}'
test_follow() { # where the log was
	local i o="" l res=W id="" seen=0 n
	now_dir
	if [[ -z $LOGK ]]; then
		term_close "sent; it cannot be followed: $LOGE" "$YE"
		return
	fi
	printf '\n  %sIn the log (Ctrl-C stops looking, not the mail):%s\n\n' "$DI" "$R"
	act_status_on "waiting for its line in the log…"
	for ((i = 0; i < 40; i++)); do
		o=$(log_cat "$1" 2>/dev/null | M=${MID:1:${#MID}-2} LC_ALL=C awk -v mta="$MTA" "$AWK_TEST" | LC_ALL=C awk "$CLEAN_TEXT")
		read -r res id _ <<<"$o"
		n=0
		while IFS= read -r l; do
			((n++ > seen)) || continue
			((n > 1)) && printf '  %s\n' "$l" && seen=$((n - 1))
		done <<<"$o"
		[[ $res == [SBD] ]] && break
		sleep 1 || break
	done
	id_ok "$id" || id=""
	case $res in
	S) term_close "it was handed over: $id" "$GR" ;;
	B)
		cli_done 1
		term_close "it came back: $id, the log says why" "$RE"
		;;
	D)
		cli_done 1
		term_close "it waits in the queue: $id, the log says why" "$YE"
		;;
	*)
		cli_done 1
		if [[ -n $id ]]; then term_close "$id was taken; no result after $i s, look at the queue" "$YE"; else term_close "sent; no line about it was found in $LOGP" "$YE"; fi
		;;
	esac
}
act_status_on() { # text : in the dock of an action screen
	((ACT_ON)) && act_status "$1"
	return 0
}

# --- Blacklists --------------------------------------------------------------------------
do_blacklist() { # x
	local z u n=0 hit=""
	[[ -n $MTA ]] || {
		not_here x "there is no mail server here"
		return
	}
	if sel_gi && [[ ${Y_KIND[$GI]} == bl && ${Y_CODE[$GI]} == r ]]; then hit=${Y_X[$GI]}; fi
	if [[ -n $hit ]]; then
		bl_page "$hit"
		term_open "Removal from $hit"
		printf '  %s is listed there.\n\n' "${Y_ARG[$GI]}"
		printf '  1  Find the cause: the top senders on the log sheet, the queue, open relay.\n  2  Stop it. Without that the address is listed again.\n  3  Ask for removal: %s%s%s\n\n' "$B" "${BP:-see the website of $hit}" "$R"
		printf '  %sThis tool opens and sends nothing.%s\n' "$DI" "$R"
		term_close ""
		return
	fi
	term_open "Blacklists"
	if [[ -z $F_ip ]]; then
		printf '  This server has no public address of its own that is known here.\n  Name it: MAIL_IP=203.0.113.7 toolbox mail\n'
		term_close "nothing was asked" "$YE"
		return
	fi
	printf '  Asked through the resolver of this machine, about %s%s%s only:\n\n' "$B" "$F_ip" "$R"
	for z in $BL_ZONES; do printf '    %s\n' "$z"; done
	printf '\n  These lists then see this address and your resolver. Spamhaus and others do not\n  answer big public resolvers (8.8.8.8, 1.1.1.1): that is shown as "no answer".\n\n'
	GATE_READ=1
	if ! confirm_yes "  Ask them now? [y/N] "; then
		GATE_READ=0
		term_close "nobody was asked"
		return
	fi
	GATE_READ=0
	NO_SCAN=1 TERM_NOWAIT=1
	term_close ""
	NO_SCAN=0
	((SHEET == 2)) || set_sheet 2
	BUSY_MSG="asking the blacklists…"
	JOB=bl
	bg_start bl_job "$F_ip" || JOB=""
}

# --- Keys -------------------------------------------------------------------------
as_root_scan() { # S
	if ! needs_sudo; then
		toast "nothing to switch: there is no sudo, or you are root" "$YE"
		return
	elif ((ROOT_ON)); then
		ROOT_ON=0
		start_scan "read as you again"
		return
	fi
	term_open "Read as root"
	printf '  The log, and the queue of Exim, are often closed to others. Only reading is done so.\n\n'
	if run_read sudo -v; then
		ROOT_ON=1
		TERM_NOWAIT=1
		term_close ""
	else term_close "still reading as you" "$YE"; fi
}
toggle_mark() { # Space
	sel_gi || return 0
	item_key "$SHEET" "$GI"
	[[ -n $IK ]] || {
		not_here Space "marking works on mails of the queue"
		return 0
	}
	if [[ $MARKS == *" $IK "* ]]; then MARKS=${MARKS/ $IK / }; else MARKS+="$IK "; fi
	build_list
	move_sel 1
}
mark_all() { # a : every shown row, or none when all are marked
	local k all=1
	for ((k = 0; k < COUNT; k++)); do
		[[ ${F_IDX[$k]} == -1 ]] && continue
		item_key "$SHEET" "${F_IDX[$k]}"
		[[ -z $IK || $MARKS == *" $IK "* ]] || {
			all=0
			MARKS+="$IK "
		}
	done
	((all)) && MARKS=" "
	build_list
}
regroup() { # w
	((SHEET == 0)) || {
		not_here w "it groups the queue"
		return
	}
	cycle_word "$GROUP" 1 reason domain sender none
	GROUP=$CW
	start_scan "grouped by ${GROUP/none/nothing}"
}
jump_to() { case ${Y_KIND[$1]} in dom | ptr | bl | key | dk | none) JT=dns ;; esac }

activate() { # Enter / o / second click
	if ! sel_gi; then
		start_scan "refreshed"
		return
	fi
	case ${Y_KIND[$GI]} in
	msg) do_view ;;
	hour | from) do_log ;;
	dom | ptr | key | dk | none) start_auth ;;
	bl) do_blacklist ;;
	relay | set) toast "only shown: change it in the settings of the mail server" "$YE" ;;
	*) start_scan "refreshed" ;;
	esac
	return 0
}

handle_ev() {
	EV="${1:-$EV}"
	local rc=0
	sheet_ev || rc=$?
	((rc == 1)) && return 1
	need_auth
	((rc == 2)) || return 0
	case "$EV" in
	"KEY: ") toggle_mark ;;
	KEY:a) mark_all ;;
	KEY:R) do_retry ;;
	KEY:t) do_hold ;;
	KEY:d) do_delete ;;
	KEY:v) do_view ;;
	KEY:w) regroup ;;
	KEY:T) do_test ;;
	KEY:L) do_log ;;
	KEY:x) do_blacklist ;;
	KEY:S) as_root_scan ;;
	KEY:O) sheet_jump "it opens the dns tool from the sheet of the domains" ;;
	KEY:y)
		if sel_gi; then
			local s=${Y_KEY[$GI]}
			case ${Y_KIND[$GI]} in msg) s=${Y_ARG[$GI]} ;; set) s=${Y_X[$GI]} ;; esac
			if ut_clip "$s"; then toast "copied to the $UT_CLIPW" "$GR"; else toast "no clipboard was found" "$RE"; fi
		fi
		;;
	KEY:r)
		AUTH_ON=0
		start_scan "refreshed"
		;;
	esac
	return 0
}

# --- Without the screen ---------------------------------------------------------------
need_libs() { # what for
	[[ -n ${_UT_LIB_LOADED:-} && -n ${_CHECK_LIB_LOADED:-} && -n ${_ROWS_LIB_LOADED:-} && -n ${_NT_LIB_LOADED:-} && -n ${_TUI_LIB_LOADED:-} ]] && return 0
	printf 'mail: %s needs lib/ from the toolbox\n' "$1" >&2
	return 1
}
part() { # var job args… : a job in the open ; 1 = cut short
	local _t
	bg_dir || return 1
	_t=$("${@:2}")
	whole "$_t" || return 1
	printf -v "$1" '%s' "$_t"
}

cli_verb() { # verb args… : (act_cli, lib/tui.sh)
	local v=$1 a=${2:-} l
	pick_mta
	[[ -n $MTA ]] || {
		cli_bad "neither Postfix nor Exim is installed here"
		return
	}
	case $v in
	flush)
		do_retry all
		return
		;;
	test)
		part P_SCAN scan_job 1 && merge
		do_test "$a" "${3:-}"
		return
		;;
	delete-sender)
		[[ $a == MAILER-DAEMON ]] && a="<>"
		term_open "Delete all mail of $a"
		delete_sender "$a"
		return
		;;
	esac
	id_ok "$a" || {
		cli_bad "\"$a\" is not a queue id of ${MTA}"
		return
	}
	q_now || {
		printf 'mail: the queue could not be read: %s\n' "$QE" >&2
		cli_done 1
		return
	}
	l=$(LC_ALL=C awk -v FS="$U" -v id="$a" '$1 == id { print $5 FS $3 FS $2; exit }' "$BG_DIR/now/q")
	[[ -n $l ]] || {
		cli_bad "no mail $a in the queue"
		return
	}
	xsplit "$l"
	TGT="" TN=0
	tgt_add "$a" "${X[0]}" "${X[1]}"
	case $v in
	hold | release)
		l=release
		[[ ${X[2]} == hold || ${X[2]} == frozen ]] && l=hold
		if [[ $v == "$l" ]]; then 
			if [[ $v == hold ]]; then cli_same "$a is on hold already"; else cli_same "$a is not held"; fi
		else do_hold "$v"; fi
		;;
	delete)
		term_open "Delete mail"
		delete_tgt
		;;
	retry)
		[[ ${X[2]} == hold || ${X[2]} == frozen ]] && {
			cli_bad "$a is held: release it first"
			return
		}
		do_retry one
		;;
	esac
}

tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local w=0 n
	if [[ -z ${_CHECK_LIB_LOADED:-} ]] || ! need_libs --check; then return 3; fi
	ck_begin mail "$@" || return "$CK_RC"
	trap bg_cleanup EXIT
	if ! part P_SCAN scan_job 1; then
		ck_add unknown - "it could not be read"
		ck_end
		return
	fi
	merge
	if [[ -z $MTA ]]; then
		ck_add unknown - "neither Postfix nor Exim is installed here"
		ck_end
		return
	fi
	if [[ $F_down != 1 ]]; then ck_add ok service "${F_ver:-$MTA}"; elif [[ $MTA == exim || ${OSTYPE:-} == darwin* ]]; then ck_add na service "no daemon runs (it may be started for each mail)"; else ck_add crit service "Postfix does not run"; fi
	if [[ -n $F_qerr ]]; then
		ck_add unknown queue "$F_qerr"
		ck_add unknown deferred "$F_qerr"
	else
		ck_num MAIL_QUEUE_WARN 100
		n=$CK_N
		ck_num MAIL_QUEUE_CRIT 1000
		ck_level "$F_total" "$n" "$CK_N"
		ck_add "$CK_LV" queue "$F_total mails ($F_held held)"
		ck_num MAIL_DEFERRED_WARN 50
		n=$CK_N
		ck_num MAIL_DEFERRED_CRIT 500
		ck_level "$F_deferred" "$n" "$CK_N"
		age_to "$F_oldest"
		ck_add "$CK_LV" deferred "$F_deferred mails wait${AGE:+, the oldest mail is $AGE old}"
	fi
	case $F_relay in ok) ck_add ok relay "$F_relaytxt" ;; crit) ck_add crit relay "looks like an open relay: $F_relaytxt" ;; warn) ck_add warn relay "looks wide: $F_relaytxt" ;; *) ck_add unknown relay "$F_relaytxt" ;; esac
	[[ -n ${MAIL_DOMAINS:-} ]] && w=1
	for n in ${CK_ONLY[@]+"${CK_ONLY[@]}"}; do case $n in spf | dkim | dmarc | mx | ptr) w=1 ;; esac done
	if ((w)); then
		if part P_DNS auth_job "$F_doms" "$F_sels" "$F_ip" "$F_host" "$KEYS"; then
			merge
			rw_check
			[[ -n $F_doms ]] || for n in spf dkim dmarc mx; do ck_add na "$n" "no sending domain is known: name it in MAIL_DOMAINS"; done
			for n in ptr spf dkim dmarc mx; do [[ " ${RC_NM[*]:-} " == *" $n "* ]] || ck_add na "$n" "nothing is known about it"; done
		else ck_add unknown - "the DNS questions were cut short"; fi
	fi
	w=0
	case ${MAIL_BLACKLIST:-} in "" | 0 | no | off | false) ;; *) w=1 ;; esac
	for n in ${CK_ONLY[@]+"${CK_ONLY[@]}"}; do [[ $n == blacklist ]] && w=1; done
	if ((w)); then
		if part P_BL bl_job "$F_ip"; then
			P_DNS="" && merge
			rw_check
		else ck_add unknown blacklist "the questions were cut short"; fi
	fi
	ck_end
}

print_json() {
	local i k
	need_libs --json || return 1
	trap bg_cleanup EXIT
	part P_SCAN scan_job 0 && merge || {
		printf 'mail: it could not be read\n' >&2
		return 1
	}
	js_open mail
	js_val server "$F_mta" server_version "$F_ver" running? "$([[ -z $F_mta || -z $F_down ]] || printf '%s' "$((1 - F_down))")" host "$F_host" \
		mails# "$F_total" deferred# "$F_deferred" held# "$F_held" oldest_s# "$F_oldest" queue_error "$F_qerr" \
		relay "$F_relay" relay_why "$F_relaytxt" log "$F_log" log_error "$F_logerr" log_from "$F_logfrom" address "$F_ip" domains "$F_doms"
	for k in queue settings signing hours senders; do
		js_table "$k"
		for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
			xsplit "${Y_X[$i]}"
			case $k:${Y_KIND[$i]} in
			queue:msg) js_row id "${Y_ARG[$i]}" state "${Y_VAL[$i]}" sender "${Y_KEY[$i]}" recipients# "${X[3]:-}" to "${X[4]:-}" domain "${X[5]:-}" size# "${X[2]:-}" arrived# "${X[0]:-}" age_s# "${X[1]:-}" reason "${Y_NOTE[$i]}" ;;
			settings:set) js_row name "${Y_KEY[$i]}" value "${X[0]:-}" state "${Y_VAL[$i]}" note "${Y_NOTE[$i]}" ;;
			signing:dk) js_row name "${Y_KEY[$i]}" selector "" state "${Y_VAL[$i]}" note "${Y_NOTE[$i]}" ;;
			signing:key) js_row name "${Y_KEY[$i]}" selector "${X[0]:-}" state "${Y_VAL[$i]}" note "${Y_NOTE[$i]}" ;;
			hours:hour) js_row hour "${Y_KEY[$i]}" sent# "${X[0]}" deferred# "${X[1]}" bounced# "${X[2]}" rejected# "${X[3]}" ;;
			senders:from) js_row sender "${Y_KEY[$i]}" mails# "${X[0]}" ;;
			esac
		done
	done
	js_close
}

print_plain() {
	local i
	need_libs --list || return 1
	trap bg_cleanup EXIT
	part P_SCAN scan_job 0 && merge || {
		printf 'mail: it could not be read\n' >&2
		return 1
	}
	printf '\n  MAIL %s\n' "$TOOLBOX_VERSION"
	if [[ -z $MTA ]]; then
		printf '  not installed: neither Postfix nor Exim is on this machine\n\n'
		return 0
	fi
	printf '  %s%s\n' "${F_ver:-$MTA}" "$([[ $F_down == 1 ]] && printf ', not running')"
	for ((SHEET = 0; SHEET < SHEETS; SHEET++)); do
		printf '\n  %s%s\n' "${SHEET_FULL[$SHEET]}" "$( ((SHEET)) || printf ' (%s)' "${CNT[0]}")"
		((SHEET == 0)) && [[ -n $F_qerr ]] && printf '  could not be read: %s\n' "$F_qerr"
		((SHEET == 3)) && printf '  %s\n' "$F_log${F_logerr:+: $F_logerr}${F_cut:+ (the newest $F_cut MB)}"
		((SHEET == 2)) && printf '  DNS was not asked. Domains: %s\n' "${F_doms:-none known}"
		for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
			[[ ${Y_SH[$i]} == "$SHEET" ]] || continue
			xsplit "${Y_X[$i]}"
			case ${Y_KIND[$i]} in
			group) printf '  -- %s\n' "${Y_KEY[$i]}" ;;
			msg)
				row_cols "$i"
				printf '  %-24s %-10s %-5s %-8s %s -> %s  %s\n' "${Y_ARG[$i]}" "${Y_VAL[$i]}" "$ROWA" "$SIZE" "${Y_KEY[$i]}" "$TW" "${Y_NOTE[$i]:+(${Y_NOTE[$i]})}"
				;;
			set) printf '  %-34s %s\n' "${Y_KEY[$i]}" "${X[0]:-}" ;;
			hour) printf '  %-16s sent %-6s deferred %-6s bounced %-6s rejected %s\n' "${Y_KEY[$i]}" "${X[0]}" "${X[1]}" "${X[2]}" "${X[3]}" ;;
			*) printf '  %-34s %-14s %s\n' "${Y_KEY[$i]}" "${Y_VAL[$i]}" "${Y_NOTE[$i]}" ;;
			esac
		done
	done
	printf '\n  Run ./cli.sh mail in a terminal for the interactive UI.\n\n'
}

usage() { # the header comment of this file
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 3)) && continue
		[[ $l == "# ===="* ]] && break
		l=${l#\#}
		printf '%s\n' "${l#  }"
	done <"$SELF"
	if [[ -n ${_TUI_LIB_LOADED:-} ]]; then
		cli_help
		printf '\n delete wants --confirm ID, delete-sender --confirm with the number of mails.\n ADDRESS "<>" stands for bounces. test ends with 1 when the mail was not handed over.\n'
	fi
	return 0
}

main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'mail: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'mail: this tool needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		exit 1
	fi
	TUI_TITLE="MAIL"
	TUI_DWG="MAL-036"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	pick_sudo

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
		js=0
		for a in "$@"; do
			case $a in --json) js=1 ;; -l | --list) ;; *)
				printf 'mail: unknown argument "%s" (see --help)\n' "${a//[[:cntrl:]]/?}" >&2
				exit 2
				;;
			esac
		done
		if ((js)); then print_json; else print_plain; fi
		exit $?
		;;
	"") ;;
	*)
		if [[ -n ${_TUI_LIB_LOADED:-} ]] && need_libs "$1"; then
			act_cli mail "$@"
			exit $?
		fi
		printf 'mail: unknown argument "%s" (see --help)\n' "${1//[[:cntrl:]]/?}" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
