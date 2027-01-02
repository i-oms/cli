#!/usr/bin/env bash
# ============================================================================
#  NETWORK TOOLKIT  (part of CLI TOOLBOX; shows the toolbox release version)
#  Interfaces, DNS, watched checks, trace route, network info, local devices.
#  Sheets 01 interfaces  02 dns  03 checks  04 path  05 info  06 lan
#  Keys   ↑↓ / j k  move   ←→ / Tab / 1–6  sheet   Enter / o  the action shown
#         i new   e edit (INTERFACES: address, DNS, MTU; undoes itself unless kept)
#         d remove   c clear history   v raw output   y copy
#         R run all checks / ping every hop   A auto-check off/30/60/300 s
#         m compare resolvers (DNS) / mute until a time (CHECKS)   W watch it
#         t pause a check / stop a trace / live rates (INTERFACES)   r refresh
#         S check in the background, tell a channel   p ping  T trace  w whois
#         C capture packets  M path MTU  B throughput  x scan ports of a host
#         O metrics / dns / env   F flush DNS cache   P public IP (asks first)
#         / find  ? help  s settings  q quit (toolbox: q / b back, Q quit all)
#  Flags  -h  -l / --list [--json]  --check [NAME] [--notify CHANNEL]  exit 0-3
#  Env    NET_WATCH NET_CONF NET_STATE files, NET_TIMEOUT (5 s), NET_ROLLBACK (the
#         undo, 120 s), NET_OUI vendor list, NET_IP4_URL NET_IP6_URL
#  Needs  ping, nslookup or dig; curl, traceroute, tcpdump, iperf3 for their part
#  Config watch.conf (kind|target|label|options), net.conf, state.conf
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Network Toolkit needs bash."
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
WATCH_FILE=${NET_WATCH:-"${SCRIPT_DIR}/watch.conf"}
CONF_FILE=${NET_CONF:-"${SCRIPT_DIR}/net.conf"}
STATE_FILE=${NET_STATE:-"${SCRIPT_DIR}/state.conf"}

# Shared runtime (lib/tui.sh), name-resolution helpers (lib/net.sh: DNS
# flush plan, system resolver, admin check) and the TCP probe (lib/ports.sh).
# --list works without any of them; it only loses the flush label, the
# system-resolver column and TCP checks.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
NT_LIB="${SCRIPT_DIR}/../../lib/net.sh"
PT_LIB="${SCRIPT_DIR}/../../lib/ports.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
# shellcheck source=../../lib/net.sh
[[ -r $NT_LIB ]] && . "$NT_LIB"
# shellcheck source=../../lib/ports.sh
[[ -r $PT_LIB ]] && . "$PT_LIB"
# The watchdog ut_tmo (lib/util.sh, shared with the db tool). A lone copy of
# this folder has no lib/: the fallback runs the command without one.
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"
DT_LIB="${SCRIPT_DIR}/../../lib/dates.sh"
# shellcheck source=../../lib/dates.sh
[[ -r $DT_LIB ]] && . "$DT_LIB"
SC_LIB="${SCRIPT_DIR}/../../lib/sched.sh"
# shellcheck source=../../lib/sched.sh
[[ -r $SC_LIB ]] && . "$SC_LIB"
CK_LIB="${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/check.sh
[[ -r $CK_LIB ]] && . "$CK_LIB"
# What a change of an interface needs: the undo timer and safe file writes.
UN_LIB="${SCRIPT_DIR}/../../lib/undo.sh"
# shellcheck source=../../lib/undo.sh
[[ -r $UN_LIB ]] && . "$UN_LIB"
WF_LIB="${SCRIPT_DIR}/../../lib/files.sh"
# shellcheck source=../../lib/files.sh
[[ -r $WF_LIB ]] && . "$WF_LIB"
UN_DIR="${SCRIPT_DIR}/state" UN_SECS=${NET_ROLLBACK:-120} UN_WHAT="network settings" UN_KEEP="toolbox net keep"
[[ $UN_SECS =~ ^[0-9]{1,3}$ ]] && UN_SECS=$((10#$UN_SECS)) && ((UN_SECS >= 10 && UN_SECS <= 900)) || UN_SECS=120
WF_DIR="$UN_DIR/backups" # lib/files.sh
[[ -n ${_UT_LIB_LOADED:-} ]] || ut_tmo() {
	shift
	"$@"
}
# prog_step/prog_total count a background job's units for the busy bar
# (lib/tui.sh). check_job/dns_job also run under --list / foreground from a
# lone folder without the library: there they are no-ops.
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."

# --- State ------------------------------------------------------------------
SHEETS=6 # 0 interfaces  1 dns  2 checks  3 path  4 info  5 lan
SHEET=0
SEL_MEM=(0 0 0 0 0 0)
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
TUI_NAME="Network Toolkit"
SUBTITLE="interfaces, dns, checks, path"
SHEET_FULL=(INTERFACES DNS CHECKS PATH INFO LAN)
SHEET_ABBR=(IF DNS CHK PATH INFO LAN)
SHEET_COUNTED=(1 1 1 1 0 1)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="view"
MARKS=" " # no multi-select in this tool
NMARK=0
F_MK=()
CNT=(0 0 0 0 0 0)

NOS=""     # win | mac | linux (set by the scan; NET_OS overrides for tests)
BK=pending # pending | ok | none
BKL=""     # what the scan used ("ipconfig", "ip", "ifconfig")
SCAN_NOTE=""
LOADED=0
JOB="" # scan | check | dns | trace | hops | public | rate
BUSY_MSG=""
SCAN_DONE_MSG=""
EPOCH0=0 # wall clock at start; now = EPOCH0 + SECONDS (no fork per frame)
LOC0=0   # the same for local time, as seconds of a clock without a zone (mutes)
LAST_AUTO=0
TO=${NET_TIMEOUT:-5}
[[ $TO =~ ^[0-9]+$ ]] && ((TO > 0 && TO <= 60)) || TO=5
IDLE_EVERY=1 # the idle tick drives auto-checks (sheet_idle)

# net.conf (key=value): interval, public, resolvers, hist, live, every, notify,
# and one wake=NAME|MAC|BROADCAST line per saved device
AUTO=0                              # auto-check every N seconds (0 = off)
PUBLIC=0                            # 1 = look up the public IP on every scan
RESOLVERS="1.1.1.1 8.8.8.8 9.9.9.9" # compared by m
HISTN=100                           # samples kept per check
NLIVE=0                              # 1 = traffic rates on the interfaces sheet
EVERY=0                             # the background check, in minutes (0 = none)
NCHAN=""                            # the notify channel it tells
IP4_URL=${NET_IP4_URL:-https://api.ipify.org}
IP6_URL=${NET_IP6_URL:-https://api6.ipify.org}

# Interfaces (I_ORD = display order)
I_NAME=() I_STATE=() I_KIND=() I_V4=() I_V6=() I_MAC=() I_MTU=() I_GW=()
I_DNS=() I_DHCP=() I_DESC=() I_LEASE=() I_RX=() I_TX=() I_ORD=()
# How they hang together: the interface above it, what it is, its state as a
# member, and the tree lines in front of its name
I_PAR=() I_LINK=() I_MST=() I_TREE=()
# Live rates: counters at the last sample, bytes/s now and before (RA_KEEP)
RA_KEY=() RA_RX=() RA_TX=() RA_IN=() RA_OUT=() RA_HI=() RA_HO=()
RA_T=0 RA_AT=0 RA_KEEP=60
# Routes and neighbours
RT_DST=() RT_GW=() RT_IF=() RT_MET=() RT_FAM=()
NB_IP=() NB_MAC=() NB_IF=() NB_ST=() NB_VEN=()
# Saved devices for wake-on-LAN (wake= in net.conf)
WK_NAME=() WK_MAC=() WK_BC=() WK_VEN=()
IX_SAVED=100000 # LAN rows: neighbours from 0, saved devices from here
# Host-wide facts
HOSTN="" DOMAIN="" GW4="" GW4IF="" GW6="" DNS_SRV="" DNS_VIA="" PROXY=""
SCHED_ST="" # on | off | "" (the scan asks the scheduler)
WIFI_IF="" WIFI_SSID="" WIFI_SIG="" WIFI_RATE="" WIFI_BAND="" WIFI_RADIO="" WIFI_CH=""
PUB4="" PUB6="" PUB_AT=0 PUB_ERR=""
# DNS queries (oldest first; shown newest first)
Q_NAME=() Q_TYPE=() Q_SRV=() Q_USED=() Q_ST=() Q_ANS=() Q_TTL=() Q_MS=()
Q_AT=() Q_TOOL=() Q_SYS=() Q_CMP=() Q_ERR=()
# Watched targets (watch.conf) and their results (by key = kind:target)
W_KIND=() W_TGT=() W_LBL=() W_OPT=() W_KEY=()
R_KEY=() R_RES=() R_MS=() R_MSG=() R_AT=() R_HIST=() R_INFO=()
WATCH_BAD=0
WATCH_TXT="" # watch.conf as it was read: a write is refused when it changed since
W_ERR=""
# What each notify channel was told last about a check: up | down
TL_CH=() TL_KEY=() TL_ST=()
# Trace route
TR_TGT="" TR_IP="" TR_ST="" TR_TOOL="" TR_AT=0 TR_MSG="" TR_SEEN=0
PM_HOST="" PM_TXT="" # the last path MTU found, and to where
H_N=() H_IP=() H_MS=() H_SENT=() H_RECV=() H_AVG=() H_HIST=()
INFO_ROWS=("Hostname" "Default route" "DNS resolvers" "Public IP" "Wi-Fi"
	"Routes" "Neighbours" "Proxy" "DNS cache" "Outside traffic" "Background checks")

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21
FOCUS=""      # the check key / query a single run was for (its result toasts)
JUMP_SHEET="" # switch sheets after an action

# --- Small helpers (tool-local: --list runs without lib/tui.sh) ---------------
nk_w() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$@"; }

nk_os() { # -> NOS
	if [[ -n ${NET_OS:-} ]]; then
		NOS=$NET_OS
		return
	fi
	case ${OSTYPE:-} in
	msys* | cygwin* | win32*) NOS=win ;;
	darwin*) NOS=mac ;;
	*) NOS=linux ;;
	esac
}

nk_trim() { # var text : surrounding whitespace removed
	local _t=$2
	_t=${_t#"${_t%%[![:space:]]*}"}
	_t=${_t%"${_t##*[![:space:]]}"}
	printf -v "$1" '%s' "$_t"
}

nk_add() { # var word : append to a space-separated list once
	local _cur=${!1}
	[[ -n $2 ]] || return 0
	case " $_cur " in *" $2 "*) return 0 ;; esac
	printf -v "$1" '%s' "${_cur:+$_cur }$2"
}

nk_now() { NOW=$((EPOCH0 + SECONDS)); }

nk_ago() { # epoch -> AGO ("12s ago", "3m ago", "2h ago", "4d ago", "never")
	local t=$1 d
	if ((t <= 0)); then
		AGO=never
		return
	fi
	nk_now
	d=$((NOW - t))
	((d < 0)) && d=0
	if ((d < 60)); then
		AGO="${d}s ago"
	elif ((d < 3600)); then
		AGO="$((d / 60))m ago"
	elif ((d < 86400)); then
		AGO="$((d / 3600))h ago"
	else
		AGO="$((d / 86400))d ago"
	fi
}

nk_bytes() { # bytes -> NB ("1.4 GB")
	local b=$1
	if [[ ! $b =~ ^[0-9]+$ ]]; then
		NB="-"
	elif ((b < 1024)); then
		NB="${b} B"
	elif ((b < 1048576)); then
		NB="$((b / 1024)).$(((b % 1024) * 10 / 1024)) KB"
	elif ((b < 1073741824)); then
		NB="$((b / 1048576)).$(((b % 1048576) * 10 / 1048576)) MB"
	else
		NB="$((b / 1073741824)).$(((b % 1073741824) * 10 / 1073741824)) GB"
	fi
}

nk_mask_len() { # dotted or 0x mask -> ML (prefix length, "" when unknown)
	local m=$1 o n=0 v
	ML=""
	if [[ $m == 0x* ]]; then
		[[ $m =~ ^0x[0-9a-fA-F]{8}$ ]] || return 0
		v=$((16#${m#0x}))
		while ((v & 0x80000000)); do
			n=$((n + 1))
			v=$(((v << 1) & 0xffffffff))
		done
		ML=$n
		return 0
	fi
	[[ $m =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 0
	local IFS=.
	for o in $m; do
		case $o in
		255) n=$((n + 8)) ;; 254) n=$((n + 7)) ;; 252) n=$((n + 6)) ;;
		248) n=$((n + 5)) ;; 240) n=$((n + 4)) ;; 224) n=$((n + 3)) ;;
		192) n=$((n + 2)) ;; 128) n=$((n + 1)) ;; 0) ;;
		*) return 0 ;;
		esac
	done
	ML=$n
}

nk_ms() { # curl seconds ("0.012345") -> MS (whole milliseconds)
	local s=$1 i f
	MS=""
	[[ $s =~ ^[0-9]+([.,][0-9]+)?$ ]] || return 0
	i=${s%%[.,]*}
	f=""
	[[ $s == *[.,]* ]] && f=${s#*[.,]}
	f="${f}000"
	f=${f:0:3}
	MS=$((10#$i * 1000 + 10#$f))
}

nk_is_ip() { # text -> 0 for an IPv4 or IPv6 literal
	[[ $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ || ($1 == *:*:* && $1 =~ ^[0-9a-fA-F:.%a-zA-Z0-9]+$) ]]
}

nk_valid_host() { # name or address -> 0 when it is safe to pass to a command
	local h=$1
	[[ -n $h && ${#h} -le 253 && $h != -* ]] || return 1
	nk_is_ip "$h" && return 0
	[[ $h =~ ^[A-Za-z0-9_]([A-Za-z0-9_.-]*[A-Za-z0-9_.])?$ ]]
}

nk_mac() { # any common spelling -> MAC (aa:bb:cc:dd:ee:ff) ; 1 when it is not one
	local m=$1 p o="" i
	local -a g
	case $m in
	*[:-]*)
		IFS=':-' read -r -a g <<<"$m"
		((${#g[@]} == 6)) || return 1
		for p in "${g[@]}"; do # macOS drops leading zeros
			((${#p} == 1)) && p=0$p
			((${#p} == 2)) || return 1
			o+=$p
		done
		;;
	*) o=${m//./} ;;
	esac
	[[ $o =~ ^[0-9A-Fa-f]{12}$ ]] || return 1
	MAC=""
	for ((i = 0; i < 12; i += 2)); do
		printf -v p '%02x' "$((16#${o:i:2}))"
		MAC+="${MAC:+:}$p"
	done
}

wake_ok() { # name mac broadcast -> MAC ; 1 when a saved device is not usable
	[[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9._\ -]{0,39}$ ]] && nk_mac "$2" && ((16#${MAC:1:1} % 2 == 0)) &&
		[[ $MAC != 00:00:00:00:00:00 && $3 =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]
}

nk_valid_url() { # url -> 0 for http(s)://host[...] without spaces or quotes
	# The pattern lives in a variable: quoted characters inside [[ =~ ]]
	# are treated differently across bash 3.2 and 5.
	local re='^https?://[^[:space:]"`<>]+$'
	[[ $1 =~ $re && $1 != *\'* ]]
}

# Which query value is a token nobody can tell (sig=, k=, a bare word): all of
# them are hidden. Masking twice changes nothing.
nk_url_mask() { # url, or a path of one -> UM without what may be a password or a token
	local u=$1 p="" h="" q="" x f=""
	[[ $u == *"#"* ]] && f="#***" u=${u%%"#"*}
	if [[ $u == *\?* ]]; then
		x=${u#*\?}
		u=${u%%\?*}
		while :; do
			case ${x%%&*} in
			"") ;;
			?*=*[!=]*) q+="${x%%=*}=***" ;;
			*) q+="***" ;; # no name, or only the = signs base64 ends with
			esac
			[[ $x == *"&"* ]] || break
			q+="&"
			x=${x#*&}
		done
		q="?$q"
	fi
	if [[ $u == *://* ]]; then
		p="${u%%://*}://"
		u=${u#*://}
		h=${u%%/*}
		u=${u#"$h"}
		x=${h#\[*\]} # the port, behind an IPv6 address too
		x=${x#*:}
		if [[ $h == *@* ]]; then
			h="***@${h##*@}"
		elif [[ $h == *:* && ($u == *@* || $x == *[!0-9]*) ]]; then
			h="***" # user:password with a / ? or # in the password
			[[ $u == *@* ]] && h+="@${u##*@}" u=""
		fi
		case $h$u in # here the path is the secret
		*hooks.slack.com/?* | *discord*.com/api/webhooks/?* | *.webhook.office.com/?* | *api.telegram.org/bot?*) u="/***" ;;
		esac
	fi
	UM="$p$h$u$q$f"
}

nk_proxy_mask() { # proxy address -> UM ; curl also takes user:password@host without http://
	nk_url_mask "$1"
	[[ $UM == *://* || $UM != *@* ]] || UM="***@${UM##*@}"
	return 0
}

nk_mask_words() { # text -> MT, every address and path in it masked (words end at a blank or ^)
	local r=$1 w
	MT=""
	while [[ -n $r ]]; do
		w=${r%%[ ^]*}
		r=${r#"$w"}
		case $w in
		*://* | *\?* | */*"#"*) nk_url_mask "$w" && MT+=$UM ;;
		*) MT+=$w ;;
		esac
		MT+=${r:0:1}
		r=${r:1}
	done
}

w_names() { # watch index -> WT (its target as it is shown) WN (its label, else the target)
	WT=${W_TGT[$1]}
	[[ ${W_KIND[$1]} == http ]] && nk_url_mask "$WT" && WT=$UM
	WN=${W_LBL[$1]:-$WT}
	[[ $WN == *://* ]] && nk_mask_words "$WN" && WN=$MT
	return 0
}

w_opts() { # watch index -> WO, its options as they are shown: the header's value may be a token
	WO=${W_OPT[$1]}
	nk_opt "$WO" header ""
	[[ -n $OV ]] || return 0
	[[ $OV == *:* ]] && OV="${OV%%:*}: ***" || OV="***"
	nk_opt_set "$WO" header "$OV"
	WO=$NEWO
}

nk_curl_cfg() { # url [header] -> CFG for curl -K - : in argv, every user of the machine could read it
	local a b='\' q='"'
	CFG=""
	for a in "url=$1" ${2:+"header=$2"}; do
		a=${a//"$b"/"$b$b"}
		a=${a//"$q"/"$b$q"}
		CFG+="${a%%=*} = \"${a#*=}\""$'\n'
	done
}

nk_curl_mask() { # stdin: what curl -v says -> without passwords, cookies and tokens
	local l nc=0
	shopt -q nocasematch || nc=1
	shopt -s nocasematch
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		if [[ $l =~ (authorization|cookie):\  || $l =~ \ with\ user\  ]]; then
			l="${l%%"${BASH_REMATCH[0]}"*}${BASH_REMATCH[0]}***"
		fi
		nk_mask_words "$l"
		act_mask "$MT"
		printf '%s\n' "$ACT_AM"
	done
	((nc)) && shopt -u nocasematch
	return 0
}

nk_url_host() { # url -> UH (host) UP (port)
	local u=${1#*://}
	u=${u%%/*}
	u=${u%%\?*}
	u=${u%%#*}
	u=${u##*@}
	UP=""
	if [[ $u == \[*\]* ]]; then
		UH=${u#\[}
		UH=${UH%%\]*}
		[[ $u == *\]:* ]] && UP=${u##*\]:}
	elif [[ $u == *:* ]]; then
		UH=${u%%:*}
		UP=${u##*:}
	else
		UH=$u
	fi
	if [[ -z $UP ]]; then
		case $1 in https:*) UP=443 ;; *) UP=80 ;; esac
	fi
}

nk_opt() { # options key [default] -> OV
	local o=";$1;" k=$2
	OV=${3:-}
	case $o in *";$k="*)
		OV=${o#*;"$k"=}
		OV=${OV%%;*}
		;;
	esac
}

nk_opt_set() { # options key value ("" drops it) -> NEWO
	local it
	local -a p
	NEWO=""
	IFS=';' read -r -a p <<<"$1"
	for it in ${p[@]+"${p[@]}"}; do
		[[ -z $it || $it == "$2="* ]] || NEWO+="${NEWO:+;}$it"
	done
	[[ -n $3 ]] && NEWO+="${NEWO:+;}$2=$3"
	return 0
}

nk_loc() { # "YYYY-MM-DD HH:MM" -> LOC_T (on the clock of LOC0) ; 1 when it is not one
	local re='^([0-9]{4})-([0-9]{2})-([0-9]{2}) ([0-9]{2}):([0-9]{2})$'
	[[ $1 =~ $re ]] || return 1
	local y=${BASH_REMATCH[1]} mo=$((10#${BASH_REMATCH[2]})) d=$((10#${BASH_REMATCH[3]}))
	local h=$((10#${BASH_REMATCH[4]})) mi=$((10#${BASH_REMATCH[5]}))
	((mo >= 1 && mo <= 12 && d >= 1 && d <= 31 && h < 24 && mi < 60)) || return 1
	nk_civil "$y" "$mo" "$d"
	LOC_T=$((CV * 86400 + h * 3600 + mi * 60))
}

nk_mute() { # options -> MUTE (the end of the mute) ; 0 while it applies
	nk_opt "$1" mute ""
	MUTE=$OV
	[[ -n $MUTE ]] && nk_loc "$MUTE" && ((LOC_T > LOC0 + SECONDS))
}

nk_mute_end() { # 30m | 2h | 3d | 18:30 | 2027-01-03 [18:30] -> MUTE (YYYY-MM-DD HH:MM) ; 1 when it is no time ahead
	local a=$1 now=$((LOC0 + SECONDS)) t h re='^([0-9]{1,2}):([0-9]{2})$'
	nk_trim a "$a"
	if [[ $a =~ ^([0-9]{1,5})([mhd])$ ]]; then
		t=$((10#${BASH_REMATCH[1]}))
		case ${BASH_REMATCH[2]} in h) t=$((t * 60)) ;; d) t=$((t * 1440)) ;; esac
		((t > 0)) || return 1
		t=$(((now + 59) / 60 * 60 + t * 60))
	elif [[ $a =~ $re ]]; then
		h=$((10#${BASH_REMATCH[1]})) t=$((10#${BASH_REMATCH[2]}))
		((h < 24 && t < 60)) || return 1
		t=$((now / 86400 * 86400 + h * 3600 + t * 60))
		((t > now)) || t=$((t + 86400))
	elif nk_loc "$a 00:00"; then # a date: that whole day
		t=$((LOC_T + 86400))
	else
		nk_loc "$a" || return 1
		t=$LOC_T
	fi
	((t > now)) || return 1
	dt_to_iso $((t / 86400))
	printf -v MUTE '%s %02d:%02d' "$DT" $((t % 86400 / 3600)) $((t % 3600 / 60))
}

nk_safe() { # text -> SV ("|" and newlines made harmless for scan lines)
	SV=${1//|/!}
	SV=${SV//$'\n'/ }
	SV=${SV//$'\r'/}
}

nk_tmpd() { # -> TD, a fresh private scratch dir
	TD="${TMPDIR:-/tmp}/netk.$$.$RANDOM$RANDOM"
	(umask 077 && mkdir -p "$TD") 2>/dev/null || TD=""
	[[ -n $TD ]]
}

nk_cap() { # name cmd... : output into $TD/name (NET_FIXTURES replays a capture)
	local n=$1
	shift
	if [[ -n ${NET_FIXTURES:-} ]]; then
		if [[ -r $NET_FIXTURES/$n ]]; then
			while IFS= read -r l || [[ -n $l ]]; do printf '%s\n' "$l"; done <"$NET_FIXTURES/$n" >"$TD/$n"
		else
			: >"$TD/$n"
		fi
		return 0
	fi
	nk_w "$@" >"$TD/$n" 2>/dev/null
}

nk_have() {
	[[ -n ${NET_FIXTURES:-} ]] && return 0
	command -v "$1" >/dev/null 2>&1
}

# --- Config files -------------------------------------------------------------
SCHED_MIN="1 2 5 10 15 20 30 60" # steps both crontab and Task Scheduler can say
load_conf() {
	local line k v n m b
	WK_NAME=() WK_MAC=() WK_BC=()
	[[ -r $CONF_FILE ]] || return 0
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		[[ $line == *=* && $line != \#* ]] || continue
		k=${line%%=*}
		v=${line#*=}
		nk_trim k "$k"
		nk_trim v "$v"
		case $k in
		interval) case $v in 0 | 30 | 60 | 300) AUTO=$v ;; esac ;;
		public) case $v in 0 | 1) PUBLIC=$v ;; esac ;;
		resolvers)
			local r ok=""
			for r in $v; do nk_is_ip "$r" && ok+="${ok:+ }$r"; done
			[[ -n $ok ]] && RESOLVERS=$ok
			;;
		hist) [[ $v =~ ^[0-9]{1,4}$ ]] && ((10#$v >= 5 && 10#$v <= 1000)) && HISTN=$((10#$v)) ;;
		live) case $v in 0 | 1) NLIVE=$v ;; esac ;;
		every) case " 0 $SCHED_MIN " in *" $v "*) EVERY=$v ;; esac ;;
		notify) [[ -z $v || $v =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] && NCHAN=$v ;;
		wake)
			IFS='|' read -r n m b <<<"$v"
			wake_ok "$n" "$m" "$b" && WK_NAME+=("$n") WK_MAC+=("$MAC") WK_BC+=("$b")
			;;
		esac
	done <"$CONF_FILE"
}

conf_set() { # variable value... : over what the file says now (net schedule or another window may have written it)
	load_conf
	while (($#)); do
		printf -v "$1" '%s' "$2"
		shift 2
	done
	save_conf
}

save_conf() {
	local i tmp="${CONF_FILE}.tmp.$$"
	{
		printf '# Network Toolkit options (edited by the tool: A, P, S, t, and i on LAN)\n'
		printf 'interval=%s\npublic=%s\nresolvers=%s\nhist=%s\n' "$AUTO" "$PUBLIC" "$RESOLVERS" "$HISTN"
		printf 'live=%s\nevery=%s\nnotify=%s\n' "$NLIVE" "$EVERY" "$NCHAN"
		for ((i = 0; i < ${#WK_NAME[@]}; i++)); do
			printf 'wake=%s|%s|%s\n' "${WK_NAME[$i]}" "${WK_MAC[$i]}" "${WK_BC[$i]}"
		done
	} 2>/dev/null >"$tmp" && cat "$tmp" 2>/dev/null >"$CONF_FILE"
	i=$?
	rm -f -- "$tmp"
	return "$i"
}

# watch.conf: one target per line, `kind|target|label|options`.
#   kind     ping | tcp | http | dns
#   target   ping: host · tcp: host:port · http: http(s)://… · dns: name
#   label    free text shown instead of the target (may be empty)
#   options  key=value pairs separated by ";" (all optional):
#            timeout=S  slow=MS  paused=1
#            mute=YYYY-MM-DD HH:MM (local time: it runs, but counts for nothing)
#            http: expect=200,3xx  contains=TEXT  method=GET|HEAD|POST
#                  header=Name: value  follow=1|0  insecure=0|1  cert=DAYS
#            dns:  type=A|AAAA|CNAME|MX|TXT|NS|SOA|CAA|SRV|PTR  server=IP
#                  expect=ANSWER
#            ping: count=N        tcp: expect=open|closed
# Lines that do not parse are skipped (and counted on the CHECKS sheet).
WATCH_HEAD="# Network Toolkit watch list: kind|target|label|options
# kind: ping | tcp | http | dns     options: key=value;key=value
# examples:
#   http|https://example.com/health|site|expect=200;contains=ok;slow=800
#   tcp|db.internal:5432|database|timeout=3
#   ping|192.168.1.1|router|count=3
#   dns|example.com|apex A|type=A;server=1.1.1.1"

watch_valid() { # kind target -> 0 when the pair is usable
	local h p
	case $1 in
	ping | dns) nk_valid_host "$2" ;;
	tcp)
		[[ $2 == *:* ]] || return 1
		h=${2%:*}
		p=${2##*:}
		h=${h#\[}
		h=${h%\]}
		[[ $p =~ ^[0-9]+$ ]] && ((p >= 1 && p <= 65535)) && nk_valid_host "$h"
		;;
	http) nk_valid_url "$2" ;;
	*) return 1 ;;
	esac
}

# W_KEY names a check in state.conf and in every job: kind:target, the target as
# it is shown, so no password gets there. Checks that differ only in what is
# hidden get ~2, ~3 in the order of the file.
load_watch() {
	local line k t l o key base n seen=" "
	W_KIND=() W_TGT=() W_LBL=() W_OPT=() W_KEY=()
	WATCH_BAD=0 WATCH_TXT=""
	[[ -r $WATCH_FILE ]] || return 0
	WATCH_TXT=$(<"$WATCH_FILE")
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		nk_trim line "$line"
		[[ -z $line || $line == \#* ]] && continue
		IFS='|' read -r k t l o <<<"$line"
		nk_trim k "$k"
		nk_trim t "$t"
		nk_trim l "$l"
		nk_trim o "$o"
		if ! watch_valid "$k" "$t" || [[ $seen == *" $k:$t "* ]]; then
			# invalid, or the same kind+target twice (results are kept per target)
			WATCH_BAD=$((WATCH_BAD + 1))
			continue
		fi
		seen+="$k:$t "
		base="$k:$t" n=1
		[[ $k == http ]] && nk_url_mask "$t" && base="http:$UM"
		key=$base
		while [[ " ${W_KEY[*]-} " == *" $key "* ]]; do
			n=$((n + 1))
			key="$base~$n"
		done
		W_KIND+=("$k") W_TGT+=("$t") W_LBL+=("$l") W_OPT+=("$o") W_KEY+=("$key")
	done <"$WATCH_FILE"
}

watch_shut() { # watch.conf exists, and only its owner can read it
	[[ -z $GATE ]] || return 1 # the caller has asked; no second message
	[[ -e $WATCH_FILE ]] || (umask 077 && : >"$WATCH_FILE") 2>/dev/null || return 1
	chmod 600 "$WATCH_FILE" 2>/dev/null
	declare -F own_like >/dev/null && own_like "$WATCH_FILE"
	return 0
}

save_watch() { # rewrite watch.conf from W_* (comments above the first target kept)
	local i head="" line now="" tmp="${WATCH_FILE}.tmp.$$"
	W_ERR="could not write $WATCH_FILE"
	gate "write $WATCH_FILE" || return 1
	[[ -r $WATCH_FILE ]] && now=$(<"$WATCH_FILE")
	if [[ $now != "$WATCH_TXT" ]]; then
		W_ERR="watch.conf was changed meanwhile: read again, nothing was written"
		return 1
	fi
	if [[ -r $WATCH_FILE ]]; then
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			[[ -z $line || $line == \#* ]] || break
			head+="$line"$'\n'
		done <"$WATCH_FILE"
	fi
	[[ -n $head ]] || head="$WATCH_HEAD"$'\n'
	( # an address or a header may hold a password: closed to others
		umask 077
		exec >"$tmp" || exit 1
		printf '%s' "$head"
		for ((i = 0; i < ${#W_KIND[@]}; i++)); do
			printf '%s|%s|%s|%s\n' "${W_KIND[$i]}" "${W_TGT[$i]}" "${W_LBL[$i]}" "${W_OPT[$i]}"
		done
	) 2>/dev/null && watch_shut && cat "$tmp" >"$WATCH_FILE" 2>/dev/null || { # cat keeps the owner
		rm -f -- "$tmp"
		return 1
	}
	rm -f -- "$tmp"
}

# state.conf: results and history that survive a restart (tool-written).
#   H|key|res|ms|msg|at|hist|info      one per watched target
#   N|channel|key|up or down           what a notify channel was told last
#   Q|name|type|srv|used|st|ans|ttl|ms|at|tool|sys|cmp|err   DNS history
#   U|v4|v6|at                         the last public-IP answer
# A scheduled --check writes it while the TUI is open. So whoever changes H or N
# calls state_open first (lock, read those again), and save_state ends it.
state_key() { # key read from state.conf -> SK, its W_KEY (older versions wrote the whole address)
	local i
	SK=$1
	[[ $SK == http:* && " ${W_KEY[*]-} " != *" $SK "* ]] || return 0
	for ((i = 0; i < ${#W_KEY[@]}; i++)); do
		[[ "${W_KIND[$i]}:${W_TGT[$i]}" == "$SK" ]] && SK=${W_KEY[$i]} && return 0
	done
}

load_state() { # [checks] : with "checks" only H and N
	local tag a b c d e f g h i j k l m n
	[[ -r $STATE_FILE ]] || return 0
	R_KEY=() R_RES=() R_MS=() R_MSG=() R_AT=() R_HIST=() R_INFO=()
	TL_CH=() TL_KEY=() TL_ST=()
	if [[ -z ${1:-} ]]; then
		Q_NAME=() Q_TYPE=() Q_SRV=() Q_USED=() Q_ST=() Q_ANS=() Q_TTL=() Q_MS=()
		Q_AT=() Q_TOOL=() Q_SYS=() Q_CMP=() Q_ERR=()
	fi
	while IFS='|' read -r tag a b c d e f g h i j k l m n; do
		[[ -n ${1:-} && $tag == [QU] ]] && continue
		case $tag in
		H)
			[[ $e =~ ^[0-9]+$ ]] || e=0
			[[ $a == http:* ]] && nk_mask_words "$g" && g=$MT
			state_key "$a"
			R_KEY+=("$SK") R_RES+=("$b") R_MS+=("$c") R_MSG+=("$d") R_AT+=("$e") R_HIST+=("$f") R_INFO+=("$g")
			;;
		N)
			state_key "$b"
			[[ $c == up || $c == down ]] && TL_CH+=("$a") TL_KEY+=("$SK") TL_ST+=("$c")
			;;
		Q)
			[[ $i =~ ^[0-9]+$ ]] || i=0
			Q_NAME+=("$a") Q_TYPE+=("$b") Q_SRV+=("$c") Q_USED+=("$d") Q_ST+=("$e") Q_ANS+=("$f")
			Q_TTL+=("$g") Q_MS+=("$h") Q_AT+=("$i") Q_TOOL+=("$j") Q_SYS+=("$k") Q_CMP+=("$l") Q_ERR+=("$m")
			;;
		U)
			PUB4=$a PUB6=$b
			[[ $c =~ ^[0-9]+$ ]] && PUB_AT=$c
			;;
		esac
	done <"$STATE_FILE"
}

ST_OPEN=0
state_open() { # [all] : lock state.conf and read what another process may have written
	local k=checks
	[[ ${1:-} == all ]] && k=""
	# Without the lock the worst case is one lost sample: never a reason to stop.
	declare -F ut_lock >/dev/null && ut_lock "$STATE_FILE.lock" 2 2>/dev/null
	load_state "$k"
	ST_OPEN=1
}

save_state() {
	local i keep=" " start=0 tmp="${STATE_FILE}.tmp.$$"
	((ST_OPEN)) || state_open
	for ((i = 0; i < ${#W_KEY[@]}; i++)); do keep+="${W_KEY[$i]} "; done
	((${#Q_NAME[@]} > 40)) && start=$((${#Q_NAME[@]} - 40))
	( # what you watch and look up is nobody else's business
		umask 077
		exec >"$tmp" || exit 1
		printf '# Network Toolkit state (written by the tool)\n'
		for ((i = 0; i < ${#R_KEY[@]}; i++)); do
			[[ $keep == *" ${R_KEY[$i]} "* ]] || continue
			printf 'H|%s|%s|%s|%s|%s|%s|%s\n' "${R_KEY[$i]}" "${R_RES[$i]}" "${R_MS[$i]}" \
				"${R_MSG[$i]}" "${R_AT[$i]}" "${R_HIST[$i]}" "${R_INFO[$i]}"
		done
		for ((i = 0; i < ${#TL_KEY[@]}; i++)); do
			[[ $keep == *" ${TL_KEY[$i]} "* ]] && printf 'N|%s|%s|%s\n' "${TL_CH[$i]}" "${TL_KEY[$i]}" "${TL_ST[$i]}"
		done
		for ((i = start; i < ${#Q_NAME[@]}; i++)); do
			printf 'Q|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "${Q_NAME[$i]}" "${Q_TYPE[$i]}" \
				"${Q_SRV[$i]}" "${Q_USED[$i]}" "${Q_ST[$i]}" "${Q_ANS[$i]}" "${Q_TTL[$i]}" "${Q_MS[$i]}" \
				"${Q_AT[$i]}" "${Q_TOOL[$i]}" "${Q_SYS[$i]}" "${Q_CMP[$i]}" "${Q_ERR[$i]}"
		done
		[[ -n $PUB4$PUB6 ]] && printf 'U|%s|%s|%s\n' "$PUB4" "$PUB6" "$PUB_AT"
		:
	) 2>/dev/null && mv -f -- "$tmp" "$STATE_FILE" 2>/dev/null
	i=$?
	if ((i)); then rm -f -- "$tmp" 2>/dev/null; else own_state; fi
	declare -F ut_unlock >/dev/null && ut_unlock "$STATE_FILE.lock"
	ST_OPEN=0
	return "$i"
}

own_state() { # run as root, the file still belongs to the owner of the toolbox
	declare -F own_like >/dev/null && own_like "$STATE_FILE"
	return 0
}

# --- Parsers (job side: they may fork, never on the render path) --------------
# Every parser reads a captured command output file and either sets globals or
# prints scan lines:
#   I|name|state|kind|v4|v6|mac|mtu|gw|dns|dhcp|desc|lease|rx|tx
#   T|dest|gw|iface|metric|fam      A|ip|mac|iface|state
#   W|iface|ssid|signal|rate|band|radio|channel
nk_if_reset() {
	IFX_N="" IFX_KIND=eth IFX_ST=up IFX_V4="" IFX_V6="" IFX_MAC="" IFX_MTU="" IFX_GW=""
	IFX_DNS="" IFX_DHCP="" IFX_DESC="" IFX_LEASE="" IFX_RX="" IFX_TX=""
}

nk_if_kind() { # name desc flags -> refines IFX_KIND
	local n=$1 d=$2
	case "$3" in *LOOPBACK* | *Loopback*) IFX_KIND=lo && return ;; esac
	case $d in
	*Loopback*) IFX_KIND=lo ;;
	*Bluetooth*) IFX_KIND=bt ;;
	*TAP-* | *WireGuard* | *Tailscale* | *OpenVPN* | *VPN* | *Wintun* | *ZeroTier*) IFX_KIND=vpn ;;
	*Hyper-V* | *VMware* | *VirtualBox* | *"Virtual Ethernet"* | *"Virtual Adapter"*) IFX_KIND=virt ;;
	esac
	case $n in
	lo | lo0) IFX_KIND=lo ;;
	docker* | br-* | veth* | virbr* | vmnet* | vboxnet* | cni* | flannel* | cali* | lxc* | lxdbr* | vEthernet*) IFX_KIND=virt ;;
	tun* | tap* | wg* | tailscale* | ppp* | zt* | utun* | ipsec*) IFX_KIND=vpn ;;
	wl* | ath* | wifi*) IFX_KIND=wifi ;;
	esac
}

nk_if_emit() {
	[[ -n $IFX_N ]] || return 0
	local n=${IFX_N//|/!}
	printf 'I|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$n" "$IFX_ST" "$IFX_KIND" "$IFX_V4" \
		"$IFX_V6" "$IFX_MAC" "$IFX_MTU" "$IFX_GW" "$IFX_DNS" "$IFX_DHCP" "${IFX_DESC//|/!}" \
		"${IFX_LEASE//|/!}" "$IFX_RX" "$IFX_TX"
}

# Windows -------------------------------------------------------------------
SB_N=() SB_MTU=() SB_ST=() SB_RX=() SB_TX=()
nk_parse_subif() { # netsh interface ipv4 show subinterfaces -> SB_*
	local line mtu ms bi bo name go=0
	SB_N=() SB_MTU=() SB_ST=() SB_RX=() SB_TX=()
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		line=${line%$'\r'}
		if [[ $line == ---* ]]; then
			go=1
			continue
		fi
		((go)) || continue
		read -r mtu ms bi bo name <<<"$line"
		[[ $mtu =~ ^[0-9]+$ && -n $name ]] || continue
		((mtu > 65535)) && mtu=""
		SB_N+=("$name") SB_MTU+=("$mtu") SB_ST+=("$ms") SB_RX+=("$bi") SB_TX+=("$bo")
	done <"$1"
}

nk_ipc_strip() { # value -> IV (no "(Preferred)", no "%zone", trimmed)
	IV=$1
	IV=${IV%%(*}
	nk_trim IV "$IV"
	IV=${IV%%\%*}
}

nk_parse_ipconfig() { # ipconfig /all file -> HOSTN DOMAIN, I| lines
	local line k v cur="" j
	nk_if_reset
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		line=${line%$'\r'}
		[[ -z ${line//[[:space:]]/} ]] && continue
		if [[ $line != [[:space:]]* ]]; then
			nk_if_emit
			nk_if_reset
			cur=""
			case $line in
			*" adapter "*:)
				IFX_N=${line#* adapter }
				IFX_N=${IFX_N%:}
				case $line in
				"Wireless LAN"*) IFX_KIND=wifi ;;
				PPP* | Tunnel* | Unknown*) IFX_KIND=vpn ;;
				esac
				;;
			esac
			continue
		fi
		k=${line%%:*}
		if [[ $line == *:* && $k == *" ."* ]]; then
			v=${line#*:}
			k=${k%%.*}
			nk_trim k "$k"
			nk_trim v "$v"
			cur=""
			if [[ -z $IFX_N ]]; then
				case $k in
				"Host Name") HOSTN=$v ;;
				"Primary Dns Suffix") DOMAIN=$v ;;
				esac
				continue
			fi
			case $k in
			"Media State") [[ $v == *isconnected* ]] && IFX_ST=down ;;
			Description)
				IFX_DESC=$v
				nk_if_kind "$IFX_N" "$v" ""
				;;
			"Physical Address") IFX_MAC=${v//-/:} ;;
			"DHCP Enabled") IFX_DHCP=$v ;;
			"IPv4 Address" | "Autoconfiguration IPv4 Address")
				nk_ipc_strip "$v"
				nk_add IFX_V4 "$IV"
				cur=v4
				;;
			"Subnet Mask")
				nk_mask_len "$v"
				if [[ -n $ML && -n $IFX_V4 && ${IFX_V4##* } != */* ]]; then IFX_V4+="/$ML"; fi
				;;
			"IPv6 Address" | "Temporary IPv6 Address" | "Link-local IPv6 Address")
				nk_ipc_strip "$v"
				nk_add IFX_V6 "$IV"
				cur=v6
				;;
			"Default Gateway")
				nk_ipc_strip "$v"
				nk_add IFX_GW "$IV"
				cur=gw
				;;
			"DNS Servers")
				nk_ipc_strip "$v"
				nk_add IFX_DNS "$IV"
				cur=dns
				;;
			"Lease Expires") IFX_LEASE=$v ;;
			esac
		else
			nk_ipc_strip "$line"
			[[ -n $IV && -n $IFX_N ]] || continue
			case $cur in
			v4) nk_add IFX_V4 "$IV" ;;
			v6) nk_add IFX_V6 "$IV" ;;
			gw) nk_add IFX_GW "$IV" ;;
			dns) nk_add IFX_DNS "$IV" ;;
			esac
		fi
		# MTU, link state and byte counters come from netsh, matched by name.
		if [[ -n $IFX_N && -z $IFX_MTU$IFX_RX ]]; then
			for ((j = 0; j < ${#SB_N[@]}; j++)); do
				[[ ${SB_N[$j]} == "$IFX_N" ]] || continue
				IFX_MTU=${SB_MTU[$j]} IFX_RX=${SB_RX[$j]} IFX_TX=${SB_TX[$j]}
				break
			done
		fi
	done <"$1"
	nk_if_emit
	# The loopback is not in ipconfig; netsh lists it.
	for ((j = 0; j < ${#SB_N[@]}; j++)); do
		[[ ${SB_N[$j]} == Loopback* ]] || continue
		nk_if_reset
		IFX_N=${SB_N[$j]} IFX_KIND=lo IFX_V4="127.0.0.1/8" IFX_V6="::1" IFX_RX=${SB_RX[$j]} IFX_TX=${SB_TX[$j]}
		IFX_DESC="Software Loopback Interface"
		nk_if_emit
	done
}

nk_parse_route_win() { # netstat -rn (Windows) -> T| lines, GW4/GW4IF/GW6
	local line sec="" a b c d e pend=""
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		case $line in
		"IPv4 Route Table"*) sec=4 && continue ;;
		"IPv6 Route Table"*) sec=6 && continue ;;
		"Persistent Routes"* | "Interface List"*) sec="" && continue ;;
		"Active Routes"*) continue ;;
		=*) continue ;;
		esac
		[[ -n $sec ]] || continue
		read -r a b c d e <<<"$line"
		if [[ $sec == 4 ]]; then
			[[ $a =~ ^[0-9.]+$ && $b =~ ^[0-9.]+$ && -n $d ]] || continue
			nk_mask_len "$b"
			[[ $c == On-link ]] && c=""
			printf 'T|%s/%s|%s|%s|%s|4\n' "$a" "${ML:-?}" "$c" "$d" "$e"
			if [[ $a == 0.0.0.0 && $b == 0.0.0.0 && -n $c && -z $GW4 ]]; then
				GW4=$c GW4IF=$d
			fi
		else
			# " If Metric Network Destination Gateway"; a long line wraps the
			# gateway onto the next one.
			if [[ -n $pend && -n $a && -z $b ]]; then
				set -- $pend
				[[ $a == On-link ]] && a=""
				printf 'T|%s|%s|if %s|%s|6\n' "$3" "$a" "$1" "$2"
				[[ $3 == ::/0 && -n $a && -z $GW6 ]] && GW6=$a
				pend=""
				continue
			fi
			[[ $a =~ ^[0-9]+$ && $b =~ ^[0-9]+$ && $c == *:* ]] || continue
			if [[ -z $d ]]; then
				pend="$a $b $c"
				continue
			fi
			[[ $d == On-link ]] && d=""
			printf 'T|%s|%s|if %s|%s|6\n' "$c" "$d" "$a" "$b"
			[[ $c == ::/0 && -n $d && -z $GW6 ]] && GW6=$d
		fi
	done <"$1"
}

nk_parse_arp() { # arp -a (Windows) / arp -an (BSD, Linux net-tools) -> A| lines
	local line ifc="" a b c d e f
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		case $line in
		Interface:*)
			read -r a ifc b <<<"$line"
			continue
			;;
		"? ("* | *" ("*")"*" at "*)
			# BSD: ? (192.168.1.1) at 8c:13:… on en0 ifscope [ethernet]
			a=${line#*(}
			a=${a%%)*}
			b=${line#* at }
			b=${b%% *}
			c=""
			[[ $line == *" on "* ]] && c=${line#* on } && c=${c%% *}
			[[ $b == "(incomplete)" ]] && continue
			printf 'A|%s|%s|%s|%s\n' "$a" "$b" "$c" "dynamic"
			continue
			;;
		esac
		read -r a b c d e f <<<"$line"
		[[ $a =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ && -n $b ]] || continue
		case $a in 224.* | 225.* | 226.* | 227.* | 228.* | 229.* | 23[0-9].* | 255.255.255.255) continue ;; esac
		[[ $b == ff-ff-ff-ff-ff-ff ]] && continue
		printf 'A|%s|%s|%s|%s\n' "$a" "${b//-/:}" "$ifc" "$c"
	done <"$1"
}

nk_parse_wlan_win() { # netsh wlan show interfaces -> W| line (connected only)
	local line k v n="" st="" ssid="" sig="" rate="" band="" radio="" ch=""
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		[[ $line == *:* ]] || continue
		k=${line%%:*}
		v=${line#*:}
		nk_trim k "$k"
		nk_trim v "$v"
		case $k in
		Name) [[ -z $n ]] && n=$v ;;
		State) [[ -z $st ]] && st=$v ;;
		SSID) [[ -z $ssid ]] && ssid=$v ;;
		Signal) [[ -z $sig ]] && sig=$v ;;
		"Receive rate (Mbps)") [[ -z $rate ]] && rate="$v Mbps" ;;
		Band) [[ -z $band ]] && band=$v ;;
		"Radio type") [[ -z $radio ]] && radio=$v ;;
		Channel) [[ -z $ch ]] && ch=$v ;;
		esac
	done <"$1"
	[[ $st == connected && -n $n ]] || return 0
	nk_safe "$ssid"
	printf 'W|%s|%s|%s|%s|%s|%s|%s\n' "$n" "$SV" "$sig" "$rate" "$band" "$radio" "$ch"
}

# Linux -----------------------------------------------------------------------
nk_parse_ip_addr() { # `ip addr show` (iproute2 or busybox) -> I| lines (GW/DNS added by the caller)
	local line re='^[0-9]+: ([^:@ ]+)(@[^:]*)?: <([^>]*)>(.*)$' w flags rest prev
	local -a t
	nk_if_reset
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		if [[ $line =~ $re ]]; then
			nk_if_emit_linux
			nk_if_reset
			IFX_N=${BASH_REMATCH[1]}
			flags=${BASH_REMATCH[3]}
			rest=${BASH_REMATCH[4]}
			IFX_ST=down
			[[ ,$flags, == *,UP,* ]] && IFX_ST=up
			[[ ,$flags, == *,NO-CARRIER,* ]] && IFX_ST=down
			read -r -a t <<<"$rest"
			prev=""
			for w in "${t[@]}"; do
				[[ $prev == mtu ]] && IFX_MTU=$w
				[[ $prev == state && $w == DOWN ]] && IFX_ST=down
				prev=$w
			done
			nk_if_kind "$IFX_N" "" "$flags"
			continue
		fi
		[[ -n $IFX_N ]] || continue
		read -r -a t <<<"$line"
		case ${t[0]:-} in
		link/ether | link/ieee802.11) IFX_MAC=${t[1]:-} ;;
		link/loopback) IFX_KIND=lo ;;
		inet) nk_add IFX_V4 "${t[1]:-}" ;;
		inet6) nk_add IFX_V6 "${t[1]:-}" ;;
		esac
	done <"$1"
	nk_if_emit_linux
}

nk_if_emit_linux() { # adds /sys facts (wireless, byte counters) on Linux
	[[ -n $IFX_N ]] || return 0
	local s=/sys/class/net/$IFX_N
	if [[ -z ${NET_FIXTURES:-} ]]; then
		[[ -d $s/wireless || -d $s/phy80211 ]] && IFX_KIND=wifi
		[[ -r $s/statistics/rx_bytes ]] && read -r IFX_RX <"$s/statistics/rx_bytes"
		[[ -r $s/statistics/tx_bytes ]] && read -r IFX_TX <"$s/statistics/tx_bytes"
	fi
	nk_if_emit
}

nk_link_put() { # the link read so far -> LK_* (nk_parse_links)
	[[ -n $n ]] || return 0
	[[ -n $mas ]] && { [[ $info == VLAN* && -n $par ]] && info+=" on $par"; par=$mas; }
	LK_N+=("$n") LK_P+=("$par") LK_I+=("${info//|/!}") LK_S+=("$st")
}

nk_parse_links() { # `ip -d link show` file -> L|name|parent|what it is|state lines
	local line n="" par="" mas="" info="" st="" w i j up all
	local re='^[0-9]+: ([^:@ ]+)(@([^:]*))?: <[^>]*>(.*)$'
	local -a t LK_N=() LK_P=() LK_I=() LK_S=()
	while IFS= read -r line || [[ -n $line ]]; do
		if [[ $line =~ $re ]]; then
			nk_link_put
			n=${BASH_REMATCH[1]} par=${BASH_REMATCH[3]} w=${BASH_REMATCH[4]} mas="" info="" st=""
			# The other end of a veth pair elsewhere ("if12") and NONE are no parents.
			[[ $par == NONE || $par =~ ^if[0-9]+$ || $n == veth* ]] && par=""
			[[ $w =~ \ master\ ([^ ]+) ]] && mas=${BASH_REMATCH[1]}
			continue
		fi
		read -r -a t <<<"$line"
		w=""
		case ${t[0]:-} in
		vlan) [[ $line =~ \ id\ ([0-9]+) ]] && info="VLAN ${BASH_REMATCH[1]}" ;;
		macvlan | macvtap | ipvlan | ipvtap) info="${t[0]} ${t[2]:-}" ;;
		veth) par="" info="veth pair" ;;
		bridge)
			info="bridge · STP off"
			[[ $line == *" stp_state 1 "* ]] && info="bridge · STP on"
			[[ $line == *" vlan_filtering 1 "* ]] && info+=" · VLAN aware"
			;;
		bond)
			info="bond · ${t[2]:-}"
			[[ $line =~ \ active_slave\ ([^ ]+) ]] && info+=" · active ${BASH_REMATCH[1]}"
			;;
		team) info="team" ;;
		vxlan | geneve)
			[[ $line =~ \ id\ ([0-9]+) ]] && w=${BASH_REMATCH[1]}
			info="${t[0]} $w"
			[[ $line =~ \ (remote|group)\ ([^ ]+) ]] && info+=" to ${BASH_REMATCH[2]}"
			[[ $line =~ \ dev\ ([^ ]+) ]] && par=${BASH_REMATCH[1]}
			;;
		gre | gretap | ipip | sit | erspan | vti | vti6 | ip6gre | ip6gretap | ip6tnl)
			info="${t[0]} tunnel"
			[[ $line != *" remote any "* && $line =~ \ remote\ ([^ ]+)\ local\ ([^ ]+) ]] && info+=" ${BASH_REMATCH[2]} to ${BASH_REMATCH[1]}"
			[[ $line =~ \ dev\ ([^ ]+) ]] && par=${BASH_REMATCH[1]}
			;;
		wireguard) info="WireGuard tunnel" ;;
		tun) info="${t[2]:-tun} device" ;;
		bridge_slave | team_slave) [[ $line =~ \ state\ ([a-z]+) ]] && st=${BASH_REMATCH[1]} ;;
		bond_slave)
			st=backup
			[[ $line == *" state ACTIVE "* ]] && st=active
			[[ $line == *" mii_status UP "* ]] || st="member down"
			;;
		esac
	done <"$1"
	nk_link_put
	for ((i = 0; i < ${#LK_N[@]}; i++)); do
		if [[ ${LK_I[$i]} == bond* ]]; then
			up=0 all=0
			for ((j = 0; j < ${#LK_N[@]}; j++)); do
				[[ ${LK_P[$j]} == "${LK_N[$i]}" && -n ${LK_S[$j]} ]] || continue
				all=$((all + 1))
				[[ ${LK_S[$j]} == "member down" ]] || up=$((up + 1))
			done
			LK_I[i]+=" · $up of $all members up"
			if ((up == 0)); then LK_S[i]="no member"; elif ((up < all)); then LK_S[i]=degraded; fi
		fi
		[[ -z ${LK_P[$i]}${LK_I[$i]} ]] || printf 'L|%s|%s|%s|%s\n' "${LK_N[$i]}" "${LK_P[$i]}" "${LK_I[$i]}" "${LK_S[$i]}"
	done
}

nk_parse_links_bsd() { # ifconfig -a file (macOS, BSD) -> the same L lines
	local line n="" w
	while IFS= read -r line || [[ -n $line ]]; do
		if [[ $line != [[:space:]]* ]]; then
			n=${line%%:*}
			[[ $n == bridge[0-9]* ]] && printf 'L|%s||bridge|\n' "$n"
			continue
		fi
		nk_trim line "$line"
		case $line in
		"member: "*)
			w=${line#member: }
			printf 'L|%s|%s|bridge member|\n' "${w%% *}" "$n"
			;;
		"laggport: "*)
			w=${line#laggport: }
			w=${w%% *}
			printf 'L|%s|%s|link aggregate member|%s\n' "$w" "$n" "$([[ $line == *ACTIVE* ]] && printf active || printf 'member down')"
			;;
		"bond interfaces: "*) for w in ${line#bond interfaces: }; do printf 'L|%s|%s|bond member|\n' "$w" "$n"; done ;;
		"vlan: "*" parent interface: "*)
			w=${line#vlan: }
			printf 'L|%s|%s|VLAN %s|\n' "$n" "${line##*: }" "${w%% *}"
			;;
		esac
	done <"$1"
}

nk_vendors() { # a file of A| lines -> V|aa:bb:cc|vendor lines, from a list this machine has
	local f tag m want=" " _
	while IFS='|' read -r tag _ m _; do
		[[ $tag == A ]] && nk_mac "$m" && [[ $want != *" ${MAC:0:8} "* ]] && want+="${MAC:0:8} "
	done <"$1"
	for m in ${WK_MAC[@]+"${WK_MAC[@]}"}; do [[ $want == *" ${m:0:8} "* ]] || want+="${m:0:8} "; done
	[[ $want != " " ]] || return 0
	for f in "${NET_OUI:-}" /usr/share/ieee-data/oui.txt /var/lib/ieee-data/oui.txt /usr/share/hwdata/oui.txt \
		/usr/share/misc/oui.txt /usr/share/arp-scan/ieee-oui.txt /usr/share/nmap/nmap-mac-prefixes \
		/usr/share/wireshark/manuf /usr/local/share/nmap/nmap-mac-prefixes /opt/homebrew/share/nmap/nmap-mac-prefixes \
		"/c/Program Files (x86)/Nmap/nmap-mac-prefixes" "/c/Program Files/Wireshark/manuf"; do
		[[ -n $f && -f $f && -r $f ]] || continue
		LC_ALL=C awk -v want="$want" '
			BEGIN { n = split(want, a, " "); for (i = 1; i <= n; i++) { k = toupper(a[i]); gsub(/:/, "", k); w[k] = a[i] } }
			/^#/ { next }
			{
				sub(/\r$/, "")
				k = toupper($1); gsub(/[:-]/, "", k)
				if (length(k) != 6 || !(k in w)) next
				v = $0
				sub(/^[ \t]*[^ \t]+[ \t]+/, "", v)
				sub(/^\((hex|base 16)\)[ \t]+/, "", v)
				sub(/^.*\t/, "", v) # wireshark: short name, tab, full name
				gsub(/[|\001-\037]/, " ", v)
				print "V|" w[k] "|" v
				delete w[k]
				if (--n == 0) exit
			}' "$f"
		return 0
	done
}

nk_parse_ip_route() { # `ip route show` / `ip -6 route show` file fam -> T| lines, GW4/GW6
	local line w prev dst gw dev met
	local -a t
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		read -r -a t <<<"$line"
		((${#t[@]})) || continue
		dst=${t[0]} gw="" dev="" met="" prev=""
		[[ $dst == unreachable || $dst == blackhole || $dst == prohibit ]] && continue
		[[ $dst == default ]] && { [[ $2 == 4 ]] && dst=0.0.0.0/0 || dst=::/0; }
		for w in "${t[@]}"; do
			case $prev in via) gw=$w ;; dev) dev=$w ;; metric) met=$w ;; esac
			prev=$w
		done
		printf 'T|%s|%s|%s|%s|%s\n' "$dst" "$gw" "$dev" "$met" "$2"
		if [[ -n $gw ]]; then
			[[ $dst == 0.0.0.0/0 && -z $GW4 ]] && GW4=$gw GW4IF=$dev
			[[ $dst == ::/0 && -z $GW6 ]] && GW6=$gw
		fi
	done <"$1"
}

nk_parse_ip_neigh() { # `ip neigh show` -> A| lines
	local line w prev ip mac dev st
	local -a t
	while IFS= read -r line || [[ -n $line ]]; do
		read -r -a t <<<"${line%$'\r'}"
		((${#t[@]})) || continue
		ip=${t[0]} mac="" dev="" prev=""
		st=${t[${#t[@]} - 1]}
		for w in "${t[@]}"; do
			case $prev in lladdr) mac=$w ;; dev) dev=$w ;; esac
			prev=$w
		done
		[[ $st == FAILED || $st == INCOMPLETE ]] && [[ -z $mac ]] && continue
		printf 'A|%s|%s|%s|%s\n' "$ip" "$mac" "$dev" "$st"
	done <"$1"
}

nk_parse_resolv() { # resolv.conf -> DNS_SRV, DOMAIN (search) ; NS_STUB=1 for 127.0.0.53
	local line k v
	NS_STUB=0
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		read -r k v _ <<<"$line"
		case $k in
		nameserver)
			[[ $v == 127.0.0.53 ]] && NS_STUB=1
			nk_add DNS_SRV "$v"
			;;
		search | domain) [[ -z $DOMAIN ]] && DOMAIN=$v ;;
		esac
	done <"$1"
}

nk_parse_resolvectl() { # `resolvectl dns` -> RDNS_<n> per link name (printed as R| lines), RDNS_G
	local line n v
	RDNS_G=""
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		[[ $line == *:* ]] || continue
		n=${line%%:*}
		v=${line#*: }
		[[ $v == "$line" ]] && v=""
		case $n in
		Global) RDNS_G=$v ;;
		Link*)
			n=${n#*(}
			n=${n%)*}
			printf 'R|%s|%s\n' "$n" "$v"
			;;
		esac
	done <"$1"
}

# ifconfig (macOS, BSD, busybox, net-tools) -------------------------------------
nk_parse_ifconfig() { # ifconfig -a -> I| lines
	local line flags w i n
	local -a t
	nk_if_reset
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		[[ -z ${line//[[:space:]]/} ]] && continue
		if [[ $line != [[:space:]]* ]]; then
			nk_if_emit_linux
			nk_if_reset
			read -r -a t <<<"$line"
			IFX_N=${t[0]%:}
			IFX_ST=down
			flags=""
			[[ $line == *flags=*\<*\>* ]] && flags=${line#*<} && flags=${flags%%>*}
			[[ ,$flags, == *,UP,* && ,$flags, == *,RUNNING,* ]] && IFX_ST=up
			[[ ,$flags, == *,UP,* && $line != *RUNNING* && $IFX_N == lo* ]] && IFX_ST=up
			n=${#t[@]}
			for ((i = 0; i < n; i++)); do
				case ${t[$i]} in
				mtu) IFX_MTU=${t[$((i + 1))]:-} ;;
				HWaddr) IFX_MAC=${t[$((i + 1))]:-} ;;
				esac
			done
			[[ $line == *"Local Loopback"* ]] && flags+=",LOOPBACK"
			nk_if_kind "$IFX_N" "" "$flags"
			continue
		fi
		[[ -n $IFX_N ]] || continue
		read -r -a t <<<"$line"
		n=${#t[@]}
		case ${t[0]} in
		ether | lladdr) IFX_MAC=${t[1]:-} ;;
		inet)
			w=${t[1]:-}
			if [[ $w == addr:* ]]; then
				w=${w#addr:}
				for ((i = 2; i < n; i++)); do
					[[ ${t[$i]} == Mask:* ]] && nk_mask_len "${t[$i]#Mask:}" && [[ -n $ML ]] && w+="/$ML"
				done
			else
				for ((i = 2; i < n; i++)); do
					[[ ${t[$i]} == netmask ]] && nk_mask_len "${t[$((i + 1))]:-}" && [[ -n $ML ]] && w+="/$ML"
				done
			fi
			nk_add IFX_V4 "$w"
			;;
		inet6)
			w=${t[1]:-}
			[[ $w == addr: ]] && w=${t[2]:-}
			w=${w%%\%*}
			for ((i = 2; i < n; i++)); do
				[[ ${t[$i]} == prefixlen ]] && w+="/${t[$((i + 1))]:-}"
			done
			nk_add IFX_V6 "$w"
			;;
		status:) [[ ${t[1]:-} == inactive ]] && IFX_ST=down ;;
		UP | RUNNING | BROADCAST | LOOPBACK | MULTICAST)
			IFX_ST=down
			[[ " ${t[*]} " == *" UP "* && " ${t[*]} " == *" RUNNING "* ]] && IFX_ST=up
			[[ " ${t[*]} " == *" LOOPBACK "* ]] && IFX_KIND=lo && [[ " ${t[*]} " == *" UP "* ]] && IFX_ST=up
			for w in "${t[@]}"; do [[ $w == MTU:* ]] && IFX_MTU=${w#MTU:}; done
			;;
		RX | TX)
			for ((i = 1; i < n; i++)); do
				if [[ ${t[$i]} == bytes && ${t[$((i + 1))]:-} =~ ^[0-9]+$ ]]; then
					[[ ${t[0]} == RX ]] && IFX_RX=${t[$((i + 1))]} || IFX_TX=${t[$((i + 1))]}
				elif [[ ${t[$i]} == bytes:* ]]; then
					w=${t[$i]#bytes:}
					# busybox: "RX bytes:123 (1.2 KiB)  TX bytes:456 (…)"
					if ((i < 3)); then IFX_RX=$w; else IFX_TX=$w; fi
				fi
			done
			;;
		esac
	done <"$1"
	nk_if_emit_linux
}

nk_parse_route_unix() { # netstat -rn / route -n (Linux net-tools, busybox, BSD) file fam -> T| lines
	local line style="" a b c d e f g h
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		case $line in
		Destination*Genmask*) style=linux && continue ;;
		Destination*Netif* | Destination*Gateway*Flags*) style=bsd && continue ;;
		esac
		[[ -n $style ]] || continue
		read -r a b c d e f g h <<<"$line"
		[[ -n $a && -n $b ]] || continue
		if [[ $style == linux ]]; then
			# Destination Gateway Genmask Flags Metric Ref Use Iface  (route -n)
			# Destination Gateway Genmask Flags MSS Window irtt Iface (netstat -rn)
			local ifn=${h:-$e}
			[[ -n $h ]] || ifn=$e
			nk_mask_len "$c"
			[[ $b == 0.0.0.0 ]] && b=""
			[[ $a == 0.0.0.0 && $c == 0.0.0.0 ]] && { [[ -n $b && -z $GW4 ]] && GW4=$b GW4IF=$ifn; }
			printf 'T|%s/%s|%s|%s|%s|4\n' "$a" "${ML:-?}" "$b" "$ifn" "$e"
		else
			# Destination Gateway Flags Netif [Expire]
			[[ $a == default ]] && { [[ $2 == 4 ]] && a=0.0.0.0/0 || a=::/0; }
			[[ $b == link#* ]] && b=""
			local ifn=$d
			if [[ $2 == 4 && $a == 0.0.0.0/0 && -n $b && -z $GW4 ]]; then GW4=$b GW4IF=$ifn; fi
			if [[ $2 == 6 && $a == ::/0 && -n $b && -z $GW6 ]]; then GW6=${b%%\%*}; fi
			printf 'T|%s|%s|%s||%s\n' "$a" "$b" "$ifn" "$2"
		fi
	done <"$1"
}

nk_parse_scutil() { # scutil --dns -> DNS_SRV, DOMAIN
	local line v
	while IFS= read -r line || [[ -n $line ]]; do
		case $line in
		*"nameserver["*)
			v=${line#*: }
			nk_add DNS_SRV "$v"
			;;
		*"search domain["*) [[ -z $DOMAIN ]] && DOMAIN=${line#*: } ;;
		esac
	done <"$1"
}

nk_parse_hwports() { # networksetup -listallhardwareports -> WIFI_IF (the Wi-Fi device)
	local line port=""
	while IFS= read -r line || [[ -n $line ]]; do
		case $line in
		"Hardware Port: "*) port=${line#Hardware Port: } ;;
		"Device: "*) [[ $port == Wi-Fi || $port == AirPort ]] && WIFI_IF=${line#Device: } ;;
		esac
	done <"$1"
}

nk_parse_nmcli() { # nmcli -t -f ACTIVE,SSID,SIGNAL,RATE,CHAN,DEVICE dev wifi -> W| line
	local line a
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line//\\:/$'\001'}
		IFS=: read -r -a a <<<"$line"
		[[ ${a[0]:-} == yes ]] || continue
		nk_safe "${a[1]//$'\001'/:}"
		printf 'W|%s|%s|%s%%|%s||%s|%s\n' "${a[5]:-}" "$SV" "${a[2]:-}" "${a[3]:-}" "" "${a[4]:-}"
		return 0
	done <"$1"
}

nk_parse_iw() { # iw dev X link -> W| line
	local line ssid="" sig="" rate="" freq=""
	while IFS= read -r line || [[ -n $line ]]; do
		nk_trim line "$line"
		case $line in
		SSID:*) ssid=${line#SSID: } ;;
		signal:*) sig=${line#signal: } ;;
		"tx bitrate:"*) rate=${line#tx bitrate: } && rate=${rate%% MBit*}" Mbps" ;;
		freq:*) freq=${line#freq: } ;;
		esac
	done <"$1"
	[[ -n $ssid ]] || return 0
	local band=""
	[[ $freq =~ ^[0-9]+ ]] && { if ((${freq%%[!0-9]*} >= 5900)); then band="6 GHz"; elif ((${freq%%[!0-9]*} >= 5000)); then band="5 GHz"; else band="2.4 GHz"; fi; }
	nk_safe "$ssid"
	printf 'W|%s|%s|%s|%s|%s||\n' "$2" "$SV" "$sig" "$rate" "$band"
}

# --- The scan job ---------------------------------------------------------------
# B|os|backend|host|domain|gw4|gw4if|gw6|dns|dnsvia|proxy|note, then I/T/A/W/R
# lines, and U|v4|v6|err when the public-IP lookup is switched on.
scan_job() {
	local note="" via="" proxy="" l rdns=0 bk="" i
	nk_os
	nk_tmpd || {
		printf 'E|no temporary folder\n'
		return 0
	}
	HOSTN=${HOSTNAME:-} DOMAIN="" GW4="" GW4IF="" GW6="" DNS_SRV="" WIFI_IF=""
	[[ -n ${NET_FIXTURES:-} ]] && HOSTN=fixture-host
	local out="$TD/out"
	: >"$out"
	case $NOS in
	win)
		bk=ipconfig
		nk_cap ipc ipconfig /all &
		nk_cap sub netsh interface ipv4 show subinterfaces &
		nk_cap rt netstat -rn &
		nk_cap arp arp -a &
		nk_cap wl netsh wlan show interfaces &
		nk_cap px netsh winhttp show proxy &
		wait
		nk_parse_subif "$TD/sub"
		nk_parse_ipconfig "$TD/ipc" >>"$out"
		nk_parse_route_win "$TD/rt" >>"$out"
		nk_parse_arp "$TD/arp" >>"$out"
		nk_parse_wlan_win "$TD/wl" >>"$out"
		while IFS= read -r l || [[ -n $l ]]; do
			l=${l%$'\r'}
			nk_trim l "$l"
			case $l in
			*"Direct access"*) proxy="direct (no proxy)" ;;
			"Proxy Server(s)"*) proxy="system: ${l#*: }" ;;
			esac
		done <"$TD/px"
		via="per adapter"
		[[ -s $TD/ipc ]] || note="ipconfig gave no output"
		;;
	mac)
		bk=ifconfig
		nk_cap ifc ifconfig -a &
		nk_cap rt4 netstat -rn -f inet &
		nk_cap rt6 netstat -rn -f inet6 &
		nk_cap arp arp -an &
		nk_cap dns scutil --dns &
		nk_cap hw networksetup -listallhardwareports &
		wait
		nk_parse_hwports "$TD/hw"
		if [[ -n $WIFI_IF ]]; then
			nk_cap ssid networksetup -getairportnetwork "$WIFI_IF"
			while IFS= read -r l || [[ -n $l ]]; do
				case $l in "Current Wi-Fi Network: "*)
					nk_safe "${l#*: }"
					printf 'W|%s|%s||||\n' "$WIFI_IF" "$SV" >>"$out"
					;;
				esac
			done <"$TD/ssid"
		fi
		nk_parse_ifconfig "$TD/ifc" >>"$out"
		nk_parse_links_bsd "$TD/ifc" >>"$out"
		nk_parse_route_unix "$TD/rt4" 4 >>"$out"
		nk_parse_route_unix "$TD/rt6" 6 >>"$out"
		nk_parse_arp "$TD/arp" >>"$out"
		nk_parse_scutil "$TD/dns"
		via="scutil"
		;;
	*)
		if nk_have ip; then
			bk=ip
			nk_cap addr ip addr show &
			nk_cap rt4 ip route show &
			nk_cap rt6 ip -6 route show &
			nk_cap nb ip neigh show &
			nk_cap links ip -d link show &
			wait
			[[ -s $TD/links ]] || nk_cap links ip link show # busybox
			nk_parse_links "$TD/links" >>"$out"
			nk_parse_ip_addr "$TD/addr" >>"$out"
			nk_parse_ip_route "$TD/rt4" 4 >>"$out"
			nk_parse_ip_route "$TD/rt6" 6 >>"$out"
			nk_parse_ip_neigh "$TD/nb" >>"$out"
		elif nk_have ifconfig; then
			bk=ifconfig
			nk_cap ifc ifconfig -a &
			if nk_have netstat; then nk_cap rt netstat -rn & else nk_cap rt route -n & fi
			nk_cap arp arp -an &
			wait
			nk_parse_ifconfig "$TD/ifc" >>"$out"
			nk_parse_route_unix "$TD/rt" 4 >>"$out"
			nk_parse_arp "$TD/arp" >>"$out"
		else
			rm -rf -- "$TD"
			printf 'E|no ip or ifconfig command found\n'
			return 0
		fi
		if [[ -n ${NET_FIXTURES:-} ]]; then
			nk_cap resolv true
		else
			: >"$TD/resolv"
			[[ -r /etc/resolv.conf ]] && while IFS= read -r l || [[ -n $l ]]; do printf '%s\n' "$l"; done </etc/resolv.conf >"$TD/resolv"
		fi
		nk_parse_resolv "$TD/resolv"
		via="resolv.conf"
		if ((NS_STUB)) && nk_have resolvectl; then
			nk_cap rdns resolvectl dns
			nk_parse_resolvectl "$TD/rdns" >>"$out"
			via="systemd-resolved"
			[[ -n $RDNS_G ]] && DNS_SRV=$RDNS_G
			rdns=1
		fi
		if nk_have nmcli; then
			nk_cap wl nmcli -t -f ACTIVE,SSID,SIGNAL,RATE,CHAN,DEVICE dev wifi
			nk_parse_nmcli "$TD/wl" >>"$out"
		elif nk_have iw; then
			while IFS='|' read -r l i _; do
				[[ $l == I && -n $i ]] || continue
				[[ -d /sys/class/net/$i/wireless ]] || continue
				nk_cap iw iw dev "$i" link
				nk_parse_iw "$TD/iw" "$i" >>"$out"
				break
			done <"$out"
		fi
		;;
	esac
	nk_vendors "$out" >"$TD/ven"
	while IFS= read -r l; do printf '%s\n' "$l"; done <"$TD/ven" >>"$out"
	[[ -z $proxy ]] && proxy=${HTTPS_PROXY:-${https_proxy:-${HTTP_PROXY:-${http_proxy:-}}}}
	[[ -n $proxy && $proxy != direct* && $proxy != system:* ]] && nk_proxy_mask "$proxy" && proxy="env: $UM"
	[[ -z $proxy ]] && proxy="none"
	nk_safe "$proxy"
	proxy=$SV
	printf 'B|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$NOS" "$bk" "${HOSTN//|/!}" "${DOMAIN//|/!}" \
		"$GW4" "$GW4IF" "$GW6" "$DNS_SRV" "$via" "$proxy" "$note"
	while IFS= read -r l || [[ -n $l ]]; do printf '%s\n' "$l"; done <"$out"
	if [[ -z ${NET_FIXTURES:-} ]]; then
		((PUBLIC)) && public_job
		declare -F sc_state >/dev/null && sc_state "$SC_TAG" && printf 'J|%s\n' "$SC_ST"
	fi
	rm -rf -- "$TD"
	return 0
}

# --- DNS engine (job side) -------------------------------------------------------
# nk_dns name type server rawfile -> DQ_ST (ok | nodata | nx | fail | timeout),
# DQ_ANS ("TYPE data^TYPE data"), DQ_TTL, DQ_MS, DQ_USED, DQ_TOOL, DQ_ERR.
DNS_TYPES="A AAAA CNAME MX TXT NS SOA CAA SRV PTR"

nk_dns_add() { # type data : one answer, filtered by the asked family
	local ty=$1 da=$2
	nk_trim da "$da"
	[[ -n $da ]] || return 0
	case $DQ_Q in
	A) [[ $ty == A && $da == *:* ]] && return 0 ;;
	AAAA) [[ $ty == AAAA && $da != *:* ]] && return 0 ;;
	esac
	da=${da//^/!}
	da=${da//|/!}
	case "^$DQ_ANS^" in *"^$ty $da^"*) return 0 ;; esac
	DQ_ANS+="${DQ_ANS:+^}$ty $da"
}

nk_parse_dig() { # file -> DQ_*
	local line nm ttl cls ty rest st="" to=0
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		case $line in
		*"status: "*)
			st=${line#*status: }
			st=${st%%,*}
			;;
		";; Query time: "*)
			DQ_MS=${line#;; Query time: }
			DQ_MS=${DQ_MS%% *}
			;;
		";; SERVER: "*)
			DQ_USED=${line#;; SERVER: }
			DQ_USED=${DQ_USED%%#*}
			;;
		*"timed out"* | *"no servers could be reached"*) to=1 ;;
		";"* | "") ;;
		*)
			read -r nm ttl cls ty rest <<<"$line"
			[[ $ttl =~ ^[0-9]+$ && -n $ty ]] || continue
			[[ -z $DQ_TTL || $ttl -lt $DQ_TTL ]] && DQ_TTL=$ttl
			rest=${rest%.}
			nk_dns_add "$ty" "$rest"
			;;
		esac
	done <"$1"
	case $st in
	NOERROR) if [[ -n $DQ_ANS ]]; then DQ_ST=ok; else DQ_ST=nodata; fi ;;
	NXDOMAIN) DQ_ST=nx ;;
	"") if ((to)); then DQ_ST=timeout; else DQ_ST=fail DQ_ERR="no answer from dig"; fi ;;
	*) DQ_ST=fail DQ_ERR=$st ;;
	esac
}

nk_parse_nslookup() { # file -> DQ_* (Windows, BIND and busybox nslookup)
	local line v mode="" srv=0 to=0 nx=0 nod=0 bad="" soa="" srvr="" t
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		line=${line%$'\r'}
		case $line in
		"Server:"*)
			srv=1
			continue
			;;
		"Address:"* | "Addresses:"*)
			v=${line#*:}
			nk_trim v "$v"
			if ((srv == 1)); then
				DQ_USED=${v%%#*}
				[[ $DQ_USED == *.*.*.*:53 ]] && DQ_USED=${DQ_USED%:53}
				srv=2
				continue
			fi
			if [[ $mode == addr ]] && [[ $DQ_Q == A || $DQ_Q == AAAA ]]; then
				if [[ $v == *:* && $v != *.* ]]; then nk_dns_add AAAA "$v"; else nk_dns_add A "$v"; fi
			fi
			continue
			;;
		"Name:"*)
			mode=addr
			continue
			;;
		"Aliases:"*)
			mode=alias
			continue
			;;
		*"can't find"* | *"Can't find"*)
			case $line in
			*NXDOMAIN* | *"Non-existent"*) nx=1 ;;
			*"No answer"* | *"No data"*) nod=1 ;;
			*SERVFAIL* | *"Server failed"* | *REFUSED* | *Refused*) bad=${line##*: } ;;
			*) bad=${line##*: } ;;
			esac
			continue
			;;
		*"timed out"* | *"timed-out"*)
			to=1
			continue
			;;
		*"unknown query type"* | *"invalid query type"*)
			bad="type not supported by this nslookup"
			continue
			;;
		*"No "*"records available"* | *"No records"*)
			nod=1
			continue
			;;
		*"canonical name = "*)
			nk_dns_add CNAME "${line#*canonical name = }"
			mode=""
			continue
			;;
		*"mail exchanger = "*)
			v=${line#*mail exchanger = }
			if [[ $line == *"preference = "* ]]; then
				t=${line#*preference = }
				t=${t%%,*}
				v="$t $v"
			fi
			nk_dns_add MX "$v"
			continue
			;;
		*"nameserver = "*)
			nk_dns_add NS "${line#*nameserver = }"
			continue
			;;
		*"text ="* | *"text = "*)
			v=${line#*text =}
			nk_trim v "$v"
			if [[ -n $v ]]; then nk_dns_add TXT "$v"; else mode=txt; fi
			continue
			;;
		*"primary name server = "*) soa=${line#*= } && continue ;;
		*"responsible mail addr = "*) soa+=" ${line#*= }" && continue ;;
		*"serial"*"= "*)
			v=${line#*= }
			soa+=" ${v%% *}"
			continue
			;;
		*"priority"*"= "*) srvr=${line#*= } && continue ;;
		*"weight"*"= "*) srvr+=" ${line#*= }" && continue ;;
		*"port"*"= "*) srvr+=" ${line#*= }" && continue ;;
		*"svr hostname"*"= "*)
			nk_dns_add SRV "$srvr ${line#*= }"
			srvr=""
			continue
			;;
		*"	name = "* | *" name = "*)
			[[ $DQ_Q == PTR ]] && nk_dns_add PTR "${line#*name = }"
			continue
			;;
		esac
		if [[ $line == [[:space:]]* ]]; then
			v=$line
			nk_trim v "$v"
			[[ -n $v ]] || continue
			case $mode in
			addr)
				[[ $DQ_Q == A || $DQ_Q == AAAA ]] || continue
				if [[ $v == *:* && $v != *.* ]]; then nk_dns_add AAAA "$v"; else nk_dns_add A "$v"; fi
				;;
			alias) nk_dns_add CNAME "$v" ;;
			txt) [[ $v == \"* ]] && nk_dns_add TXT "$v" ;;
			esac
		fi
	done <"$1"
	[[ -n $soa ]] && nk_dns_add SOA "$soa"
	if [[ $bad == "type not supported"* ]]; then
		DQ_ANS="" DQ_ST=fail DQ_ERR="$bad (dig can ask it)"
	elif [[ -n $DQ_ANS ]]; then
		DQ_ST=ok
	elif ((nx)); then
		DQ_ST=nx
	elif [[ -n $bad ]]; then
		DQ_ST=fail DQ_ERR=$bad
	elif ((to)); then
		DQ_ST=timeout
	elif ((srv == 2 || nod)); then
		DQ_ST=nodata
	else
		DQ_ST=fail DQ_ERR="no answer from nslookup"
	fi
}

nk_dns() { # name type server rawfile
	local n=$1 t=$2 s=$3 raw=$4 t0="" t1
	local -a c
	DQ_ST="" DQ_ANS="" DQ_TTL="" DQ_MS="" DQ_USED="" DQ_TOOL="" DQ_ERR="" DQ_Q=$t
	[[ -n ${EPOCHREALTIME:-} ]] && t0=${EPOCHREALTIME/[.,]/}
	if [[ ${NET_DNS_TOOL:-} != nslookup ]] && nk_have dig; then
		DQ_TOOL=dig
		c=(dig +noall +answer +comments +stats "+time=$TO" +tries=1)
		if [[ $t == PTR ]] && nk_is_ip "$n"; then c+=(-x "$n"); else c+=(-t "$t" "$n"); fi
		[[ -n $s ]] && c+=("@$s")
		if [[ -n ${NET_FIXTURES:-} ]]; then nk_cap_dns "$raw" dig "$t"; else nk_w "${c[@]}" >"$raw" 2>&1; fi
		nk_parse_dig "$raw"
	elif nk_have nslookup; then
		DQ_TOOL=nslookup
		# busybox nslookup takes "1.2.3.4" literally for PTR: ask the arpa name
		if [[ $t == PTR && $n =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
			n="${BASH_REMATCH[4]}.${BASH_REMATCH[3]}.${BASH_REMATCH[2]}.${BASH_REMATCH[1]}.in-addr.arpa"
		fi
		c=(nslookup "-type=$t" "-timeout=$TO" -retry=1 "$n")
		[[ -n $s ]] && c+=("$s")
		if [[ -n ${NET_FIXTURES:-} ]]; then
			nk_cap_dns "$raw" nslookup "$t"
		else
			nk_w "${c[@]}" >"$raw" 2>&1
			# busybox before 1.29 knows neither -timeout nor -retry
			if grep -q -e 'unrecognized option' -e 'invalid option' "$raw" 2>/dev/null; then
				c=(nslookup "-type=$t" "$n")
				[[ -n $s ]] && c+=("$s")
				nk_w "${c[@]}" >"$raw" 2>&1
			fi
		fi
		nk_parse_nslookup "$raw"
	elif [[ $t == A || $t == AAAA ]] && command -v getent >/dev/null 2>&1; then
		DQ_TOOL=getent
		getent ahosts "$n" >"$raw" 2>/dev/null
		local a r
		while read -r a r; do
			[[ -n $a ]] || continue
			if [[ $a == *:* ]]; then nk_dns_add AAAA "$a"; else nk_dns_add A "$a"; fi
		done <"$raw"
		if [[ -n $DQ_ANS ]]; then DQ_ST=ok; else DQ_ST=nx; fi
		DQ_USED=system
	else
		DQ_TOOL=none
		DQ_ST=fail DQ_ERR="no dig, nslookup or getent"
	fi
	if [[ -z $DQ_MS && -n $t0 && -n ${EPOCHREALTIME:-} ]]; then
		t1=${EPOCHREALTIME/[.,]/}
		DQ_MS=$(((t1 - t0) / 1000))
	fi
	[[ -z $DQ_USED && -z $s ]] && DQ_USED=system
	[[ -z $DQ_USED ]] && DQ_USED=$s
	return 0
}

nk_cap_dns() { # raw tool type : fixture replay for tests (dns.<tool>.<type>)
	local f="$NET_FIXTURES/dns.$2.$3" l
	[[ -r $f ]] || f="$NET_FIXTURES/dns.$2"
	if [[ -r $f ]]; then
		while IFS= read -r l || [[ -n $l ]]; do printf '%s\n' "$l"; done <"$f" >"$1"
	else
		: >"$1"
	fi
}

dns_line() { # name type srv sys cmp -> one Q| line from DQ_*
	nk_now_job
	local ans=$DQ_ANS err=$DQ_ERR
	nk_safe "$ans"
	ans=$SV
	nk_safe "$err"
	err=$SV
	printf 'Q|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$1" "$2" "$3" "$DQ_USED" "$DQ_ST" "$ans" \
		"$DQ_TTL" "$DQ_MS" "$NOWJ" "$DQ_TOOL" "$4" "$5" "$err"
}

nk_now_job() { # wall clock inside a job (one date fork, then SECONDS)
	if [[ -z ${NOWJ0:-} ]]; then
		if [[ -n ${EPOCHSECONDS:-} ]]; then
			NOWJ0=$((EPOCHSECONDS - SECONDS))
		else
			NOWJ0=$(($(date +%s 2>/dev/null || echo 0) - SECONDS))
		fi
	fi
	NOWJ=$((NOWJ0 + SECONDS))
}

dns_job() { # name type server [compare] -> Q| line (with the resolver comparison)
	local n=$1 t=$2 s=$3 cmp="" sys="" r i=0 f nres
	nk_os
	nk_tmpd || return 0
	if [[ ${4:-} == compare ]]; then
		set -- $RESOLVERS
		nres=$(($# + 1))
		prog_total "$nres"
		# Every resolver at once, plus the system one; then the query itself.
		for r in "" $RESOLVERS; do
			(
				nk_dns "$n" "$t" "$r" "$TD/c$i.raw"
				printf '%s#%s#%s#%s\n' "${r:-system}" "$DQ_ST" "${DQ_ANS//#/!}" "$DQ_MS" >"$TD/c$i"
				prog_step
			) &
			i=$((i + 1))
		done
		wait
		for ((r = 0; r < i; r++)); do
			[[ -r $TD/c$r ]] || continue
			IFS= read -r f <"$TD/c$r"
			cmp+="${cmp:+~}$f"
		done
	else
		prog_total 1
	fi
	nk_dns "$n" "$t" "$s" "$TD/q.raw"
	local keep_st=$DQ_ST keep_ans=$DQ_ANS keep_ttl=$DQ_TTL keep_ms=$DQ_MS keep_used=$DQ_USED keep_tool=$DQ_TOOL keep_err=$DQ_ERR
	# What the system resolver says (hosts file and cache included).
	if [[ -z $s && ($t == A || $t == AAAA) ]] && declare -F nt_resolve >/dev/null && [[ -z ${NET_FIXTURES:-} ]]; then
		nt_resolve "$n" && sys=$NT_RES
		[[ -z $sys ]] && sys="-"
	fi
	DQ_ST=$keep_st DQ_ANS=$keep_ans DQ_TTL=$keep_ttl DQ_MS=$keep_ms DQ_USED=$keep_used DQ_TOOL=$keep_tool DQ_ERR=$keep_err
	nk_safe "$cmp"
	dns_line "$n" "$t" "$s" "$sys" "$SV"
	prog_step
	rm -rf -- "$TD"
}

# --- Ping, TCP, HTTP, certificate (job side) --------------------------------------
nk_ping() { # host count timeout rawfile -> PG_SENT PG_RECV PG_MIN PG_AVG PG_MAX PG_ERR
	local h=$1 c=$2 w=$3 raw=$4 line v a b d
	PG_SENT=$c PG_RECV=0 PG_MIN="" PG_AVG="" PG_MAX="" PG_ERR=""
	if [[ -n ${NET_FIXTURES:-} ]]; then
		nk_cap_dns "$raw" ping "$NOS"
	else
		case $NOS in
		win) nk_w ping -n "$c" -w "$((w * 1000))" "$h" >"$raw" 2>&1 ;;
		mac) ping -n -c "$c" -t "$((c * w + 1))" "$h" >"$raw" 2>&1 ;;
		*) ping -n -c "$c" -W "$w" "$h" >"$raw" 2>&1 ;;
		esac
	fi
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		case $line in
		*nreachable* | *"TTL expired"*) ;;
		*"time="* | *"time<"*) PG_RECV=$((PG_RECV + 1)) ;;
		*"min/avg/max"*" = "*)
			v=${line#* = }
			v=${v%% *}
			IFS=/ read -r a b d _ <<<"$v"
			PG_MIN=${a%%.*} PG_AVG=${b%%.*} PG_MAX=${d%%.*}
			;;
		*"Minimum = "*)
			v=${line#*Minimum = }
			PG_MIN=${v%%ms*}
			v=${line#*Maximum = }
			PG_MAX=${v%%ms*}
			v=${line#*Average = }
			PG_AVG=${v%%ms*}
			;;
		*"could not find host"* | *"nknown host"* | *"not known"* | *"bad address"* | *"Unknown host"* | *"cannot resolve"*)
			PG_ERR="unknown host"
			;;
		*"not permitted"* | *"ermission denied"*) PG_ERR="no permission for ICMP" ;;
		esac
	done <"$raw"
	((PG_RECV > PG_SENT)) && PG_RECV=$PG_SENT
	return 0
}

nk_civil() { # y m d -> CV (days since 1970-01-01)
	local y=$((10#$1)) m=$((10#$2)) d=$((10#$3)) era yoe doy doe
	((m <= 2)) && y=$((y - 1))
	if ((y >= 0)); then era=$((y / 400)); else era=$(((y - 399) / 400)); fi
	yoe=$((y - era * 400))
	doy=$(((153 * ((m + 9) % 12) + 2) / 5 + d - 1))
	doe=$((yoe * 365 + yoe / 4 - yoe / 100 + doy))
	CV=$((era * 146097 + doe - 719468))
}

nk_mon() { # Jan..Dec -> MN (1..12, 0 unknown)
	case $1 in
	Jan) MN=1 ;; Feb) MN=2 ;; Mar) MN=3 ;; Apr) MN=4 ;; May) MN=5 ;; Jun) MN=6 ;;
	Jul) MN=7 ;; Aug) MN=8 ;; Sep) MN=9 ;; Oct) MN=10 ;; Nov) MN=11 ;; Dec) MN=12 ;;
	*) MN=0 ;;
	esac
}

nk_today() { # -> TODAY_D (days since epoch, from one `date -u`)
	[[ -n ${TODAY_D:-} ]] && return 0
	local d
	d=$(date -u +%Y-%m-%d 2>/dev/null)
	if [[ $d =~ ^([0-9]{4})-([0-9]{2})-([0-9]{2})$ ]]; then
		nk_civil "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}"
		TODAY_D=$CV
	else
		TODAY_D=0
	fi
}

nk_cert_fetch() { # host port file : the certificate's notAfter line into file
	printf '' | nk_w openssl s_client -connect "$1:$2" -servername "$1" 2>/dev/null |
		nk_w openssl x509 -noout -enddate >"$3" 2>/dev/null
}

nk_cert_days() { # host port -> CD (days until the certificate expires, "" unknown)
	local h=$1 p=$2 f="$TD/cert.$RANDOM" line mo dd tt yy
	CD=""
	command -v openssl >/dev/null 2>&1 || return 0
	[[ -n ${NET_FIXTURES:-} ]] && return 0
	# 6 s watchdog (ut_tmo, lib/util.sh); a timeout leaves CD unknown.
	ut_tmo 6 nk_cert_fetch "$h" "$p" "$f" 2>/dev/null
	(($? == 124)) && return 0
	[[ -r $f ]] || return 0
	IFS= read -r line <"$f"
	line=${line%$'\r'}
	[[ $line == notAfter=* ]] || return 0
	read -r mo dd tt yy _ <<<"${line#notAfter=}"
	nk_mon "$mo"
	((MN)) && [[ $dd =~ ^[0-9]+$ && $yy =~ ^[0-9]{4}$ ]] || return 0
	# nk_today first: it uses nk_civil too, and would overwrite CV.
	nk_today
	nk_civil "$yy" "$MN" "$dd"
	((TODAY_D > 0)) && CD=$((CV - TODAY_D))
}

nk_expect_code() { # code list -> 0 when code matches one item ("200", "2xx")
	local c=$1 it
	local IFS=,
	for it in $2; do
		nk_trim it "$it"
		case $it in
		[1-5]xx | [1-5]XX) [[ ${c:0:1} == "${it:0:1}" ]] && return 0 ;;
		*) [[ $c == "$it" ]] && return 0 ;;
		esac
	done
	return 1
}

nk_curl_err() { # rc -> CE (plain words)
	case $1 in
	3) CE="malformed URL" ;; 5) CE="cannot resolve proxy" ;; 6) CE="cannot resolve host" ;;
	7) CE="connection refused" ;; 28) CE="timed out" ;; 35) CE="TLS handshake failed" ;;
	47) CE="too many redirects" ;; 51 | 60) CE="certificate not trusted" ;;
	52) CE="empty reply" ;; 56) CE="connection reset" ;; 58 | 59) CE="TLS setup failed" ;;
	*) CE="curl error $1" ;;
	esac
}

check_http() { # index -> RES MS MSG INFO
	local u=${W_TGT[$1]} o=${W_OPT[$1]} d="$TD/h$1" b="h$1" out rc code tn tc ta tf tt nr ue sz ip
	local -a c
	local fol ins meth hdr to exp con slow cw line chain="" stxt="" cd="" cok=""
	nk_opt "$o" follow 1
	fol=$OV
	nk_opt "$o" insecure 0
	ins=$OV
	nk_opt "$o" method GET
	meth=$OV
	nk_opt "$o" header ""
	hdr=$OV
	nk_opt "$o" timeout 10
	to=$OV
	[[ $to =~ ^[0-9]+$ ]] || to=10
	if [[ $fol == 0 ]]; then nk_opt "$o" expect "2xx,3xx"; else nk_opt "$o" expect "2xx"; fi
	exp=$OV
	nk_opt "$o" contains ""
	con=$OV
	nk_opt "$o" slow 1000
	slow=$OV
	nk_opt "$o" cert 14
	cw=$OV
	if ! command -v curl >/dev/null 2>&1 && [[ -z ${NET_FIXTURES:-} ]]; then
		RES=fail MS="" MSG="curl is not installed" INFO=""
		return
	fi
	# Bare file names inside the job dir: Git Bash's curl.exe is a native
	# program and cannot open /tmp/... paths (and MSYS conversion is off).
	c=(curl -q -sS -o "$b.body" -D "$b.hdr" --max-time "$to" -A "cli-toolbox-net/1"
		-w '%{http_code}|%{time_namelookup}|%{time_connect}|%{time_appconnect}|%{time_starttransfer}|%{time_total}|%{num_redirects}|%{url_effective}|%{size_download}|%{remote_ip}')
	[[ $fol != 0 ]] && c+=(-L --max-redirs 10)
	[[ $ins == 1 ]] && c+=(-k)
	case $meth in
	GET) ;;
	HEAD) c+=(-I) ;;
	*) c+=(-X "$meth") ;;
	esac
	nk_curl_cfg "$u" "$hdr"
	if [[ -n ${NET_FIXTURES:-} ]]; then
		nk_cap_dns "$d.hdr" http hdr
		nk_cap_dns "$d.body" http body
		out=""
		[[ -r $NET_FIXTURES/http.w ]] && IFS= read -r out <"$NET_FIXTURES/http.w"
		rc=0
	else
		out=$(cd "$TD" && printf '%s' "$CFG" | nk_w "${c[@]}" -K - 2>"$b.err")
		rc=$?
	fi
	IFS='|' read -r code tn tc ta tf tt nr ue sz ip <<<"$out"
	nk_ms "$tt"
	MS=$MS
	local m_dns m_con m_tls m_ttfb x y
	nk_ms "$tn"
	m_dns=$MS
	nk_ms "$tc"
	x=$MS
	m_con=""
	[[ -n $x && -n $m_dns ]] && m_con=$((x - m_dns))
	nk_ms "$ta"
	y=$MS
	m_tls=""
	[[ -n $y && -n $x ]] && ((y > 0)) && m_tls=$((y - x))
	nk_ms "$tf"
	m_ttfb=""
	if [[ -n $MS ]]; then
		if [[ -n $y ]] && ((y > 0)); then m_ttfb=$((MS - y)); elif [[ -n $x ]]; then m_ttfb=$((MS - x)); fi
	fi
	nk_ms "$tt"
	local total=$MS
	# The redirect chain and the status text, from every header block.
	if [[ -r $d.hdr ]]; then
		local nc=0 lc
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			case $line in
			HTTP/*)
				read -r _ lc stxt <<<"$line"
				chain+="${chain:+ > }$lc"
				stxt="$lc${stxt:+ $stxt}"
				nc=$((nc + 1))
				;;
			[Ll]ocation:*) chain+=" ${line#*: }" ;;
			esac
		done <"$d.hdr"
	fi
	nk_safe "$chain"
	chain=${SV//^/!}
	if ((rc != 0)) && [[ -z $code || $code == 000 ]]; then
		nk_curl_err "$rc"
		RES=fail MSG=$CE
		INFO="000^$u^0^^$m_dns^$m_con^$m_tls^$m_ttfb^$total^0^$ip^^^$exp"
		return
	fi
	RES=ok
	MSG=${stxt:-$code}
	if ! nk_expect_code "$code" "$exp"; then
		RES=fail
		MSG="$code (expected $exp)"
	fi
	if [[ -n $con ]]; then
		if [[ -r $d.body ]] && grep -qF -- "$con" "$d.body" 2>/dev/null; then
			cok=1
		else
			cok=0
			[[ $RES == ok ]] && RES=fail MSG="body lacks \"$con\""
		fi
	fi
	if [[ $ue == https://* ]]; then
		nk_url_host "$ue"
		nk_cert_days "$UH" "$UP"
		cd=$CD
	fi
	if [[ $RES == ok ]]; then
		if [[ -n $cd ]] && ((cd < 0)); then
			RES=fail MSG="certificate expired"
		elif [[ -n $cd ]] && ((cd <= cw)); then
			RES=warn MSG="$MSG · cert ${cd}d"
		elif [[ -n $total && $slow =~ ^[0-9]+$ ]] && ((total > slow)); then
			RES=warn MSG="$MSG · slow"
		fi
	fi
	nk_safe "$ue"
	ue=${SV//^/!}
	INFO="$code^$ue^${nr:-0}^$chain^$m_dns^$m_con^$m_tls^$m_ttfb^$total^${sz%%.*}^$ip^$cd^$cok^$exp"
	MS=$total
}

check_one() { # index -> one K| line
	local i=$1 k=${W_KIND[$1]} t=${W_TGT[$1]} o=${W_OPT[$1]} slow cnt to h p ex
	RES="" MS="" MSG="" INFO=""
	nk_opt "$o" timeout "$TO"
	to=$OV
	[[ $to =~ ^[0-9]+$ ]] && ((to > 0)) || to=$TO
	case $k in
	http)
		check_http "$i"
		nk_mask_words "$INFO" # the addresses it was sent to
		INFO=$MT
		;;
	ping)
		nk_opt "$o" count 3
		cnt=$OV
		[[ $cnt =~ ^[0-9]+$ ]] && ((cnt >= 1 && cnt <= 20)) || cnt=3
		nk_opt "$o" slow 200
		slow=$OV
		nk_ping "$t" "$cnt" "$to" "$TD/p$i"
		MS=$PG_AVG
		INFO="$PG_SENT^$PG_RECV^$PG_MIN^$PG_AVG^$PG_MAX"
		if [[ -n $PG_ERR ]]; then
			RES=fail MSG=$PG_ERR MS=""
		elif ((PG_RECV == 0)); then
			RES=fail MSG="no reply (0/$PG_SENT)" MS=""
		elif ((PG_RECV < PG_SENT)); then
			RES=warn MSG="$PG_RECV/$PG_SENT replies · $((100 - PG_RECV * 100 / PG_SENT))% loss"
		elif [[ -n $PG_AVG && $slow =~ ^[0-9]+$ ]] && ((PG_AVG > slow)); then
			RES=warn MSG="slow · avg ${PG_AVG} ms"
		else
			RES=ok MSG="$PG_RECV/$PG_SENT replies"
		fi
		;;
	tcp)
		h=${t%:*}
		p=${t##*:}
		h=${h#\[}
		h=${h%\]}
		nk_opt "$o" expect open
		ex=$OV
		nk_opt "$o" slow 500
		slow=$OV
		if ! declare -F pt_tcp_probe >/dev/null; then
			RES=fail MSG="needs lib/ports.sh"
		else
			pt_tcp_probe "$h" "$p" "$to"
			MS=$PT_MS
			case $PT_PR in
			open) MSG=open ;; timeout) MSG="no answer in ${to}s" ;; *) MSG="refused / unreachable" ;;
			esac
			if [[ $PT_PR == open && $ex == open ]] || [[ $PT_PR != open && $ex == closed ]]; then
				RES=ok
				[[ $PT_PR == open && -n $MS && $slow =~ ^[0-9]+$ ]] && ((MS > slow)) && RES=warn MSG="open · slow"
			else
				RES=fail
				[[ $ex == closed ]] && MSG="open (expected closed)"
			fi
			INFO=$PT_PR
		fi
		;;
	dns)
		local ty sv ex2
		nk_opt "$o" type A
		ty=$OV
		nk_opt "$o" server ""
		sv=$OV
		nk_opt "$o" expect ""
		ex2=$OV
		nk_opt "$o" slow 300
		slow=$OV
		nk_dns "$t" "$ty" "$sv" "$TD/d$i"
		MS=$DQ_MS
		INFO=$DQ_ANS
		case $DQ_ST in
		ok)
			RES=ok
			MSG="${DQ_ANS%%^*}"
			MSG=${MSG#* }
			[[ $DQ_ANS == *^* ]] && MSG+=" +more"
			if [[ -n $ex2 && "^$DQ_ANS^" != *" $ex2^"* ]]; then
				RES=fail MSG="no $ex2 in the answer"
			elif [[ -n $MS && $slow =~ ^[0-9]+$ ]] && ((MS > slow)); then
				RES=warn MSG+=" · slow"
			fi
			;;
		nodata) RES=fail MSG="no $ty records" ;;
		nx) RES=fail MSG="no such name (NXDOMAIN)" ;;
		timeout) RES=fail MSG="resolver did not answer" ;;
		*) RES=fail MSG=${DQ_ERR:-lookup failed} ;;
		esac
		;;
	esac
	nk_safe "$MSG"
	local msg=$SV
	nk_safe "$INFO"
	nk_now_job
	printf 'K|%s|%s|%s|%s|%s|%s\n' "${W_KEY[$i]}" "$RES" "$MS" "$msg" "$SV" "$NOWJ"
}

check_job() { # index… -> K| lines (all targets at once)
	local i f l
	nk_os
	nk_tmpd || return 0
	prog_total "$#"
	nk_now_job
	for i in "$@"; do
		(
			check_one "$i" >"$TD/k$i" 2>/dev/null
			prog_step
		) &
	done
	wait
	for i in "$@"; do
		[[ -r $TD/k$i ]] || continue
		while IFS= read -r l || [[ -n $l ]]; do printf '%s\n' "$l"; done <"$TD/k$i"
	done
	rm -rf -- "$TD"
}

# --- Trace route (job side, streamed) -----------------------------------------------
# D|ip|tool once, P|hop|ip|ms per hop as it arrives (ms -1 = no reply), F|state|msg.
nk_trace_line() { # one line of traceroute / tracert / tracepath output -> D/P lines
	local line=$1 w n ip="" ms="" sum=0 cnt=0 i re_ms='^<?[0-9]+([.][0-9]+)?(ms)?$'
	local -a t
	line=${line%$'\r'}
	case $line in
	"traceroute to "* | "Tracing route to "* | "traceroute6 to "*)
		if [[ $line == *"["*"]"* ]]; then
			ip=${line#*[}
			ip=${ip%%]*}
		elif [[ $line == *"("*")"* ]]; then
			ip=${line#*(}
			ip=${ip%%)*}
		else
			ip=${line#Tracing route to }
			ip=${ip%% *}
		fi
		printf 'D|%s\n' "$ip"
		return
		;;
	esac
	read -r -a t <<<"$line"
	((${#t[@]})) || return
	n=${t[0]%%[:?]*}
	[[ $n =~ ^[0-9]+$ ]] || return
	[[ ${t[0]} == *"?"* || $line == *LOCALHOST* || $line == *"no reply"*"Resume"* ]] && return
	for ((i = 1; i < ${#t[@]}; i++)); do
		w=${t[$i]}
		if [[ $w =~ $re_ms ]] && [[ $w == *ms || ${t[$((i + 1))]:-} == ms ]]; then
			w=${w#<}
			w=${w%ms}
			w=${w%%.*}
			sum=$((sum + w))
			cnt=$((cnt + 1))
		elif nk_is_ip "$w"; then
			[[ -z $ip ]] && ip=$w
		elif [[ $w == \(* && $w == *\) ]]; then
			w=${w#(}
			w=${w%)}
			nk_is_ip "$w" && ip=$w
		fi
	done
	if ((cnt)); then ms=$((sum / cnt)); else ms=-1; fi
	[[ -z $ip ]] && ip="*"
	printf 'P|%s|%s|%s\n' "$n" "$ip" "$ms"
}

trace_job() { # target pidfile -> streamed D/P lines, then F|done|… or F|fail|…
	local tg=$1 pf=$2 raw tool="" pid line n=0 s0=$SECONDS
	local -a c
	nk_os
	nk_tmpd || {
		printf 'F|fail|no temporary folder\n'
		return 0
	}
	prog_total 30
	raw="$TD/trace"
	case $NOS in
	win)
		tool=tracert
		c=(tracert -d -w 1000 -h 30 "$tg")
		;;
	*)
		if nk_have traceroute; then
			tool=traceroute
			c=(traceroute -n -q 1 -w 2 -m 30 "$tg")
		elif nk_have tracepath; then
			tool=tracepath
			c=(tracepath -n -m 30 "$tg")
		else
			printf 'F|fail|no traceroute or tracepath installed\n'
			rm -rf -- "$TD"
			return 0
		fi
		;;
	esac
	printf 'S|%s\n' "$tool"
	if [[ -n ${NET_FIXTURES:-} ]]; then
		nk_cap_dns "$raw" trace "$NOS"
		while IFS= read -r line || [[ -n $line ]]; do
			nk_trace_line "$line"
			prog_step
		done <"$raw"
		printf 'F|done|\n'
		rm -rf -- "$TD"
		return 0
	fi
	: >"$raw"
	# A plain command (not the nk_w function) so $! is the tracer itself and
	# t on PATH can stop it; a function would leave it running in a subshell.
	MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "${c[@]}" >"$raw" 2>&1 &
	pid=$!
	[[ -n $pf ]] && printf '%s\n' "$pid" >"$pf"
	# Stream: re-read the file and emit the lines not seen yet (hops arrive
	# one by one, seconds apart).
	local done=0 k
	while :; do
		kill -0 "$pid" 2>/dev/null || done=1
		k=0
		while IFS= read -r line; do
			k=$((k + 1))
			((k > n)) || continue
			n=$k
			nk_trace_line "$line"
			prog_step
		done <"$raw"
		((done)) && break
		((SECONDS - s0 > 180)) && {
			kill "$pid" 2>/dev/null
			printf 'F|fail|gave up after 3 minutes\n'
			rm -rf -- "$TD"
			return 0
		}
		sleep 0.5
	done
	wait "$pid" 2>/dev/null
	# A last partial line (no newline) is still a hop.
	k=0
	while IFS= read -r line || [[ -n $line ]]; do
		k=$((k + 1))
		((k > n)) && {
			nk_trace_line "$line"
			prog_step
		}
	done <"$raw"
	if grep -q -i -e 'unable to resolve' -e 'unknown host' -e 'Name or service not known' -e 'bad address' "$raw" 2>/dev/null; then
		printf 'F|fail|cannot resolve %s\n' "$tg"
	else
		printf 'F|done|\n'
	fi
	rm -rf -- "$TD"
	return 0
}

hops_job() { # ip… -> H|ip|sent|recv|min|avg|max (5 pings each, all hops at once)
	local ip i=0 l
	nk_os
	nk_tmpd || return 0
	for ip in "$@"; do
		(
			nk_ping "$ip" 5 1 "$TD/r$i"
			printf 'H|%s|%s|%s|%s|%s|%s\n' "$ip" "$PG_SENT" "$PG_RECV" "$PG_MIN" "$PG_AVG" "$PG_MAX" >"$TD/h$i"
		) &
		i=$((i + 1))
	done
	wait
	for ((l = 0; l < i; l++)); do
		[[ -r $TD/h$l ]] && while IFS= read -r ip || [[ -n $ip ]]; do printf '%s\n' "$ip"; done <"$TD/h$l"
	done
	rm -rf -- "$TD"
}

public_job() { # -> U|v4|v6|err (the only call that leaves this machine on its own)
	local a="" b="" e="" TD
	if ! command -v curl >/dev/null 2>&1; then
		printf 'U|||curl is not installed|0\n'
		return 0
	fi
	nk_tmpd || return 0
	nk_w curl -s -4 --max-time 6 "$IP4_URL" >"$TD/4" 2>/dev/null &
	nk_w curl -s -6 --max-time 6 "$IP6_URL" >"$TD/6" 2>/dev/null &
	wait
	[[ -s $TD/4 ]] && IFS= read -r a <"$TD/4"
	[[ -s $TD/6 ]] && IFS= read -r b <"$TD/6"
	rm -rf -- "$TD"
	a=${a%%[[:space:]]*}
	b=${b%%[[:space:]]*}
	nk_is_ip "$a" || a=""
	nk_is_ip "$b" || b=""
	[[ -z $a$b ]] && e="no answer from the IP service"
	nk_now_job
	printf 'U|%s|%s|%s|%s\n' "$a" "$b" "$e" "$NOWJ"
}

# --- Live rates: the byte counters, read again and again ----------------------------
rate_ms() { # -> RA_NOW (milliseconds; whole seconds before bash 5)
	if [[ -n ${EPOCHREALTIME:-} ]]; then
		RA_NOW=${EPOCHREALTIME/[.,]/}
		RA_NOW=$((RA_NOW / 1000))
	else
		RA_NOW=$((SECONDS * 1000))
	fi
}

rate_job() { # Windows, macOS, BSD -> Y|milliseconds, then C|interface|bytes in|bytes out
	local i line o
	local -a t
	nk_os
	nk_tmpd || return 0
	if [[ $NOS == win ]]; then
		nk_cap sub netsh interface ipv4 show subinterfaces
		nk_parse_subif "$TD/sub"
		rate_ms
		printf 'Y|%s\n' "$RA_NOW"
		for ((i = 0; i < ${#SB_N[@]}; i++)); do printf 'C|%s|%s|%s\n' "${SB_N[$i]}" "${SB_RX[$i]}" "${SB_TX[$i]}"; done
	else
		nk_cap ib netstat -ibn
		rate_ms
		printf 'Y|%s\n' "$RA_NOW"
		while IFS= read -r line; do
			read -r -a t <<<"$line"
			[[ ${t[2]:-} == "<Link"* ]] || continue
			o=6 # some have no address column
			((${#t[@]} >= 11)) || o=5
			printf 'C|%s|%s|%s\n' "${t[0]%\*}" "${t[$o]:-}" "${t[$((o + 3))]:-}"
		done <"$TD/ib"
	fi
	rm -rf -- "$TD"
}

rate_of() { # interface [index to try first] -> RA_I or 1
	RA_I=${2:-0}
	[[ ${RA_KEY[$RA_I]:-} == "$1" ]] && return 0
	for ((RA_I = 0; RA_I < ${#RA_KEY[@]}; RA_I++)); do [[ ${RA_KEY[$RA_I]} == "$1" ]] && return 0; done
	return 1
}

rate_hist() { # "v1 v2 ..." new -> RH, the newest RA_KEEP of them
	set -- $1 "$2"
	(($# > RA_KEEP)) && shift
	RH="$*"
}

rate_put() { # index-to-try interface bytes-in bytes-out ms (since the last sample; 0 = a new start)
	local i rx=$3 tx=$4 dt=$5
	[[ $rx =~ ^[0-9]+$ && $tx =~ ^[0-9]+$ ]] || return 0
	if ! rate_of "$2" "$1"; then
		RA_KEY+=("$2") RA_RX+=("$rx") RA_TX+=("$tx") RA_IN+=("") RA_OUT+=("") RA_HI+=("") RA_HO+=("")
		return 0
	fi
	i=$RA_I
	if ((dt > 0 && rx >= RA_RX[i] && tx >= RA_TX[i])); then # smaller: the counter began again
		RA_IN[i]=$(((rx - RA_RX[i]) * 1000 / dt)) RA_OUT[i]=$(((tx - RA_TX[i]) * 1000 / dt))
		rate_hist "${RA_HI[$i]}" "${RA_IN[$i]}"
		RA_HI[i]=$RH
		rate_hist "${RA_HO[$i]}" "${RA_OUT[$i]}"
		RA_HO[i]=$RH
	fi
	RA_RX[i]=$rx RA_TX[i]=$tx
}

rate_step() { # milliseconds now -> RA_DT, 0 when the last sample is too old for one bar
	RA_DT=$(($1 - RA_T))
	((RA_T > 0 && RA_DT < 20000)) || RA_DT=0
	RA_T=$1
}

rate_read() { # Linux: straight from /sys, no fork
	local x s rx tx
	rate_ms
	rate_step "$RA_NOW"
	for ((x = 0; x < ${#I_NAME[@]}; x++)); do
		s=/sys/class/net/${I_NAME[$x]}/statistics
		[[ -r $s/rx_bytes ]] || continue
		read -r rx <"$s/rx_bytes" && read -r tx <"$s/tx_bytes" && rate_put "$x" "${I_NAME[$x]}" "$rx" "$tx" "$RA_DT"
	done 2>/dev/null
}

rate_apply() { # stdin: rate_job output
	local tag a b c x=0
	RA_DT=0
	while IFS='|' read -r tag a b c; do
		case $tag in
		Y) rate_step "$a" ;;
		C) rate_put "$x" "$a" "$b" "$c" "$RA_DT" && x=$((x + 1)) ;;
		esac
	done
}

# --- Applying job output (fork-free) ------------------------------------------------
scan_apply() { # stdin: scan_job output
	local tag a b c d e f g h i j k l m n got=0 x y
	local -a rdn=() rdv=() o0=() o1=() o2=() o3=() o4=() ln=() lp=() li=() ls=() vp=() vn=()
	I_NAME=() I_STATE=() I_KIND=() I_V4=() I_V6=() I_MAC=() I_MTU=() I_GW=()
	I_DNS=() I_DHCP=() I_DESC=() I_LEASE=() I_RX=() I_TX=() I_ORD=()
	RT_DST=() RT_GW=() RT_IF=() RT_MET=() RT_FAM=()
	NB_IP=() NB_MAC=() NB_IF=() NB_ST=() NB_VEN=()
	I_PAR=() I_LINK=() I_MST=() I_TREE=()
	WIFI_IF="" WIFI_SSID="" WIFI_SIG="" WIFI_RATE="" WIFI_BAND="" WIFI_RADIO="" WIFI_CH=""
	while IFS='|' read -r tag a b c d e f g h i j k l m n; do
		case $tag in
		E) BK=none SCAN_NOTE=$a got=1 ;;
		B)
			NOS=$a BKL=$b HOSTN=$c DOMAIN=$d GW4=$e GW4IF=$f GW6=$g DNS_SRV=$h DNS_VIA=$i PROXY=$j SCAN_NOTE=$k
			BK=ok got=1
			;;
		I)
			I_NAME+=("$a") I_STATE+=("$b") I_KIND+=("$c") I_V4+=("$d") I_V6+=("$e") I_MAC+=("$f")
			I_MTU+=("$g") I_GW+=("$h") I_DNS+=("$i") I_DHCP+=("$j") I_DESC+=("$k") I_LEASE+=("$l")
			I_RX+=("$m") I_TX+=("$n")
			;;
		T) RT_DST+=("$a") RT_GW+=("$b") RT_IF+=("$c") RT_MET+=("$d") RT_FAM+=("$e") ;;
		A)
			nk_mac "$b" && b=$MAC
			NB_IP+=("$a") NB_MAC+=("$b") NB_IF+=("$c") NB_ST+=("$d")
			;;
		L) ln+=("$a") lp+=("$b") li+=("$c") ls+=("$d") ;;
		V) vp+=("$a") vn+=("$b") ;;
		W) WIFI_IF=$a WIFI_SSID=$b WIFI_SIG=$c WIFI_RATE=$d WIFI_BAND=$e WIFI_RADIO=$f WIFI_CH=$g ;;
		R) rdn+=("$a") rdv+=("$b") ;;
		U) public_apply_line "$a" "$b" "$c" "$d" ;;
		J) SCHED_ST=$a ;;
		esac
	done
	((got)) || return 1
	for ((x = 0; x < ${#I_NAME[@]}; x++)); do
		# Linux/macOS: the gateway comes from the routing table, per device.
		if [[ -z ${I_GW[$x]} ]]; then
			for ((y = 0; y < ${#RT_DST[@]}; y++)); do
				[[ ${RT_IF[$y]} == "${I_NAME[$x]}" && -n ${RT_GW[$y]} ]] || continue
				[[ ${RT_DST[$y]} == 0.0.0.0/0 || ${RT_DST[$y]} == ::/0 ]] || continue
				I_GW[x]="${I_GW[$x]:+${I_GW[$x]} }${RT_GW[$y]}"
			done
		fi
		if [[ -z ${I_DNS[$x]} ]]; then
			for ((y = 0; y < ${#rdn[@]}; y++)); do
				[[ ${rdn[$y]} == "${I_NAME[$x]}" ]] && I_DNS[x]=${rdv[$y]}
			done
		fi
		I_PAR[x]="" I_LINK[x]="" I_MST[x]="" I_TREE[x]=""
		for ((y = 0; y < ${#ln[@]}; y++)); do
			[[ ${ln[$y]} == "${I_NAME[$x]}" ]] || continue
			# macOS says "bridge" and "member of" on two lines.
			I_PAR[x]=${lp[$y]:-${I_PAR[$x]}} I_LINK[x]=${li[$y]} I_MST[x]=${ls[$y]}
			if [[ ${I_KIND[$x]} == eth ]]; then
				case ${li[$y]} in bridge*member) ;; bridge*) I_KIND[x]=bridge ;; bond*up) I_KIND[x]=bond ;; VLAN*) I_KIND[x]=vlan ;; *tunnel* | vxlan* | geneve*) I_KIND[x]=vpn ;; esac
			fi
		done
		# macOS: networksetup said which device is the Wi-Fi one.
		[[ -n $WIFI_IF && ${I_NAME[$x]} == "$WIFI_IF" && ${I_KIND[$x]} == eth ]] && I_KIND[x]=wifi
		# Windows names the default route's interface by address.
		[[ -n $GW4IF && " ${I_V4[$x]} " == *" $GW4IF/"* ]] && GW4IF=${I_NAME[$x]}
		if [[ ${I_KIND[$x]} == lo ]]; then
			o4+=("$x")
		elif [[ ${I_STATE[$x]} != up ]]; then
			o3+=("$x")
		elif ! if_has_addr "$x"; then
			o2+=("$x")
		elif [[ ${I_KIND[$x]} == virt || ${I_KIND[$x]} == bt ]]; then
			o1+=("$x")
		else
			o0+=("$x")
		fi
	done
	if_tree ${o0[@]+"${o0[@]}"} ${o1[@]+"${o1[@]}"} ${o2[@]+"${o2[@]}"} ${o3[@]+"${o3[@]}"} ${o4[@]+"${o4[@]}"}
	WK_VEN=()
	for ((x = 0; x < ${#NB_MAC[@]}; x++)); do
		mac_vendor "${NB_MAC[$x]}"
		NB_VEN[x]=$VEN
	done
	for ((x = 0; x < ${#WK_MAC[@]}; x++)); do
		mac_vendor "${WK_MAC[$x]}"
		WK_VEN[x]=$VEN
	done
	# Windows: the resolvers are per adapter; the default route's adapter wins.
	if [[ -z $DNS_SRV ]]; then
		for x in ${I_ORD[@]+"${I_ORD[@]}"}; do
			[[ -n ${I_DNS[$x]} && ${I_STATE[$x]} == up ]] || continue
			if [[ ${I_NAME[$x]} == "$GW4IF" ]]; then
				DNS_SRV=${I_DNS[$x]}
				break
			fi
			[[ -z $DNS_SRV ]] && DNS_SRV=${I_DNS[$x]}
		done
	fi
	return 0
}

mac_vendor() { # mac -> VEN, from scan_apply's vp / vn
	local y
	VEN=""
	[[ $1 == ??:??:??:??:??:?? ]] || return 0
	for ((y = 0; y < ${#vp[@]}; y++)); do
		[[ ${1:0:8} == "${vp[$y]}" ]] && VEN=${vn[$y]} && return 0
	done
	# Second digit 2, 6, a or e: made up by the system, no vendor to look for.
	case ${1:1:1} in 2 | 6 | a | e) VEN="(set locally)" ;; esac
}

if_tree() { # index... in display order -> I_ORD with members under what holds them, and I_TREE
	local x y seen=" "
	local -a kid=() has=()
	for x in "$@"; do
		[[ -n ${I_PAR[$x]} ]] || continue
		for y in "$@"; do
			[[ ${I_NAME[$y]} == "${I_PAR[$x]}" && $x != "$y" ]] && kid[y]="${kid[y]:-} $x" && has[x]=1
		done
	done
	I_ORD=()
	for x in "$@"; do [[ -n ${has[x]:-} ]] || if_tree_put "$x" 0; done
	for x in "$@"; do if_tree_put "$x" 0; done # a loop has no top: nothing may go missing
}

if_tree_put() { # index depth : it and its members (the locals of if_tree)
	local x=$1 d=$2 p="" y
	[[ $seen != *" $x "* ]] || return 0
	seen+="$x "
	I_ORD+=("$x")
	((d)) && printf -v p '%*s|- ' $((d * 3 - 3)) ""
	I_TREE[x]=$p
	for y in ${kid[x]:-}; do if_tree_put "$y" $((d + 1)); done
}

if_has_addr() { # index -> 0 when it has an IPv4 or a non-link-local IPv6 address
	local i=$1 a
	[[ -n ${I_V4[$i]} ]] && return 0
	for a in ${I_V6[$i]}; do
		case $a in fe80:* | FE80:*) ;; *) return 0 ;; esac
	done
	return 1
}

public_apply_line() { # v4 v6 err at
	PUB4=$1 PUB6=$2 PUB_ERR=$3
	[[ $4 =~ ^[0-9]+$ ]] && PUB_AT=$4
	[[ -z $3 ]] || PUB_AT=${4:-0}
}

res_of() { # key -> RI (index into R_*) or 1
	local i
	for ((i = 0; i < ${#R_KEY[@]}; i++)); do
		[[ ${R_KEY[$i]} == "$1" ]] && RI=$i && return 0
	done
	return 1
}

watch_of() { # key -> WI or 1
	local i
	for ((i = 0; i < ${#W_KEY[@]}; i++)); do
		[[ ${W_KEY[$i]} == "$1" ]] && WI=$i && return 0
	done
	return 1
}

watch_tgt() { # kind target (the real one) -> WI or 1
	for ((WI = 0; WI < ${#W_KEY[@]}; WI++)); do
		[[ ${W_KIND[$WI]} == "$1" && ${W_TGT[$WI]} == "$2" ]] && return 0
	done
	return 1
}

CHG_DOWN="" CHG_UP=""
check_apply() { # stdin: check_job output
	local tag key res ms msg info at s h n old
	CHG_DOWN="" CHG_UP=""
	while IFS='|' read -r tag key res ms msg info at; do
		[[ $tag == K ]] || continue
		[[ $at =~ ^[0-9]+$ ]] || at=0
		s=-1
		[[ $res != fail ]] && s=${ms:-0}
		[[ $s =~ ^-?[0-9]+$ ]] || s=0
		if res_of "$key"; then
			old=${R_RES[$RI]}
			h="${R_HIST[$RI]} $s"
			R_RES[RI]=$res R_MS[RI]=$ms R_MSG[RI]=$msg R_AT[RI]=$at R_INFO[RI]=$info
		else
			old=""
			h=$s
			RI=${#R_KEY[@]}
			R_KEY+=("$key") R_RES+=("$res") R_MS+=("$ms") R_MSG+=("$msg") R_AT+=("$at") R_INFO+=("$info") R_HIST+=("")
		fi
		# keep the newest HISTN samples
		set -- $h
		while (($# > HISTN)); do shift; done
		R_HIST[RI]="$*"
		n=$key
		if watch_of "$key"; then
			w_names "$WI"
			n=$WN
			nk_mute "${W_OPT[$WI]}" && continue
		fi
		if [[ $res == fail && ($old == ok || $old == warn) ]]; then
			CHG_DOWN+="${CHG_DOWN:+, }$n"
		elif [[ $old == fail && $res != fail ]]; then
			CHG_UP+="${CHG_UP:+, }$n"
		fi
	done
}

# --- Telling a channel (lib/notify.sh) ------------------------------------------------
# What a channel was told last is kept per check in state.conf, so a change is
# told once, however many runs of --check see it. A muted check is left out: a
# change during the mute is told when it ends, if it still holds.
nk_channels() { # read notify.conf -> NT_NAME ; 1 + NT_ERR
	local root="${SCRIPT_DIR}/../.."
	NT_ERR="needs lib/notify.sh from the toolbox"
	# shellcheck source=../../lib/notify.sh
	[[ -r $root/lib/notify.sh ]] && . "$root/lib/notify.sh"
	[[ -n ${_NOTIFY_LIB_LOADED:-} ]] && nt_init "$root" && nt_load
}

told_of() { # channel key -> TI or 1
	for ((TI = 0; TI < ${#TL_KEY[@]}; TI++)); do
		[[ ${TL_KEY[$TI]} == "$2" && ${TL_CH[$TI]} == "$1" ]] && return 0
	done
	return 1
}

told_set() { # channel key up|down
	if told_of "$1" "$2"; then TL_ST[TI]=$3; else TL_CH+=("$1") TL_KEY+=("$2") TL_ST+=("$3"); fi
}

tell_plan() { # channel index... -> T_DN (went down) T_UP (came back) ; noted as told
	local ch=$1 i now was
	shift
	T_DN=() T_UP=()
	for i in "$@"; do
		nk_mute "${W_OPT[$i]}" && continue
		res_of "${W_KEY[$i]}" || continue
		now=up was=up # never told about: down is news, up is not
		[[ ${R_RES[$RI]} == fail ]] && now=down
		told_of "$ch" "${W_KEY[$i]}" && was=${TL_ST[$TI]}
		told_set "$ch" "${W_KEY[$i]}" "$now"
		[[ $now == "$was" ]] && continue
		if [[ $now == down ]]; then T_DN+=("$i"); else T_UP+=("$i"); fi
	done
}

tell_send() { # channel down|up index... : 0 told (or the channel does not want it), 1 = due again next time
	local ch=$1 st=$2 i names="" body="" lv=crit w="net down"
	shift 2
	[[ $st == up ]] && lv=ok w="net back up"
	for i in "$@"; do
		res_of "${W_KEY[$i]}" || continue
		w_names "$i"
		names+="${names:+, }$WN"
		body+="$st  ${W_KIND[$i]} $WT: ${R_MSG[$RI]}${R_MS[$RI]:+ (${R_MS[$RI]} ms)}"$'\n'
	done
	nk_channels || {
		printf 'net: not sent to %s: %s\n' "$ch" "$NT_ERR" >&2
		return 1
	}
	if nt_find "$ch"; then
		# Below the channel's min= it is never sent: that counts as told.
		nt_opt "${NT_OPT[$NT_I]}" min ok
		nt_rank "$NT_OV"
		i=$NT_RK
		nt_rank "$lv"
		((NT_RK < i)) && return 0
	fi
	nt_send "$ch" "${HOSTNAME:-host}: $w: $names" "$body" "$lv"
	case $? in
	0) return 0 ;;
	3) return 1 ;; # held back by quiet= (or a dry run): the next run tries again
	esac
	printf 'net: not sent to %s: %s\n' "$ch" "$NT_ERR" >&2
	return 1
}

dns_apply() { # stdin: dns_job output -> newest query (replaces a re-run of the same one)
	local tag a b c d e f g h i j k l m x
	while IFS='|' read -r tag a b c d e f g h i j k l m; do
		[[ $tag == Q ]] || continue
		[[ $i =~ ^[0-9]+$ ]] || i=0
		for ((x = 0; x < ${#Q_NAME[@]}; x++)); do
			[[ ${Q_NAME[$x]} == "$a" && ${Q_TYPE[$x]} == "$b" && ${Q_SRV[$x]} == "$c" ]] || continue
			# keep an earlier comparison when this run did not compare
			[[ -z $l ]] && l=${Q_CMP[$x]}
			dns_drop "$x"
			break
		done
		Q_NAME+=("$a") Q_TYPE+=("$b") Q_SRV+=("$c") Q_USED+=("$d") Q_ST+=("$e") Q_ANS+=("$f")
		Q_TTL+=("$g") Q_MS+=("$h") Q_AT+=("$i") Q_TOOL+=("$j") Q_SYS+=("$k") Q_CMP+=("$l") Q_ERR+=("$m")
		LASTQ=$((${#Q_NAME[@]} - 1))
	done
}

dns_drop() { # index : remove one query from Q_*
	local i=$1 v
	for v in Q_NAME Q_TYPE Q_SRV Q_USED Q_ST Q_ANS Q_TTL Q_MS Q_AT Q_TOOL Q_SYS Q_CMP Q_ERR; do
		eval "$v=(\"\${$v[@]:0:$i}\" \"\${$v[@]:$((i + 1))}\")"
	done
}

trace_apply_line() { # one trace_job line
	local tag a b c x
	IFS='|' read -r tag a b c <<<"$1"
	case $tag in
	S) TR_TOOL=$a ;;
	D) TR_IP=$a ;;
	P)
		[[ $a =~ ^[0-9]+$ ]] || return 0
		for ((x = 0; x < ${#H_N[@]}; x++)); do
			if [[ ${H_N[$x]} == "$a" ]]; then
				# tracepath repeats a hop; keep the one that answered
				[[ $b != "*" ]] && H_IP[x]=$b H_MS[x]=$c
				return 0
			fi
		done
		H_N+=("$a") H_IP+=("$b") H_MS+=("$c") H_SENT+=("") H_RECV+=("") H_AVG+=("") H_HIST+=("")
		;;
	F)
		TR_ST=$a TR_MSG=$b
		;;
	esac
}

# The whole file is re-read each poll, but the trace is capped at 30 hops
# (the traceroute -m/-w options), so the file stays tiny and this re-read is
# bounded by microseconds: left as is, deliberately.
trace_progress() { # read the hops a running trace has written so far; 0 when new ones came
	local f="$BG_OUT.part" line k=0 got=0
	[[ -r $f ]] || return 1
	while IFS= read -r line; do
		k=$((k + 1))
		((k > TR_SEEN)) || continue
		TR_SEEN=$k
		trace_apply_line "$line"
		got=1
	done <"$f"
	((got))
}

hops_apply() { # stdin: hops_job output
	local tag ip se re mi av ma x s h
	while IFS='|' read -r tag ip se re mi av ma; do
		[[ $tag == H ]] || continue
		for ((x = 0; x < ${#H_IP[@]}; x++)); do
			[[ ${H_IP[$x]} == "$ip" ]] || continue
			H_SENT[x]=$se H_RECV[x]=$re H_AVG[x]=$av
			s=-1
			[[ $re =~ ^[0-9]+$ ]] && ((re > 0)) && s=${av:-0}
			h="${H_HIST[$x]} $s"
			set -- $h
			while (($# > 20)); do shift; done
			H_HIST[x]="$*"
		done
	done
}

# --- Job control ----------------------------------------------------------------
job_free() { # 0 when no job runs (else a toast saying which one)
	[[ -z $JOB ]] && return 0
	if [[ $JOB == rate ]]; then # reads again in a moment: never in the way
		bg_stop
		JOB=""
		return 0
	fi
	if [[ $JOB == trace ]]; then
		toast "a trace is running — t on PATH stops it" "$YE"
	else
		toast "wait — ${BUSY_MSG}" "$YE"
	fi
	return 1
}

start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="reading interfaces…"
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

start_checks() { # [focus key] index…
	FOCUS=$1
	shift
	(($#)) || return 0
	BUSY_MSG="checking $# target(s)…"
	JOB=check
	prog_begin
	bg_start check_job "$@" || {
		JOB=""
		toast "cannot start a background job" "$RE"
		return 1
	}
	LAST_AUTO=$SECONDS
}

start_dns() { # name type server [compare]
	BUSY_MSG="asking DNS for $1…"
	[[ ${4:-} == compare ]] && BUSY_MSG="comparing resolvers for $1…"
	JOB=dns
	prog_begin
	bg_start dns_job "$@" || {
		JOB=""
		toast "cannot start a background job" "$RE"
	}
}

TR_PIDF="${TMPDIR:-/tmp}/netk.trace.$$"
start_trace() { # target
	TR_TGT=$1 TR_IP="" TR_ST=running TR_TOOL="" TR_MSG="" TR_SEEN=0
	nk_now
	TR_AT=$NOW
	H_N=() H_IP=() H_MS=() H_SENT=() H_RECV=() H_AVG=() H_HIST=()
	BUSY_MSG="tracing $1…"
	JOB=trace
	: >"$TR_PIDF" 2>/dev/null # truncate: a builtin, no rm fork
	prog_begin
	bg_start trace_job "$1" "$TR_PIDF" || {
		JOB=""
		TR_ST=fail TR_MSG="cannot start a background job"
	}
}

stop_trace() {
	local p=""
	[[ -r $TR_PIDF ]] && IFS= read -r p <"$TR_PIDF"
	[[ $p =~ ^[0-9]+$ ]] && kill "$p" 2>/dev/null
	bg_stop
	prog_end
	: >"$TR_PIDF" 2>/dev/null
	JOB=""
	TR_ST=stopped TR_MSG="stopped"
}

start_hops() {
	local x
	local -a ips=()
	for ((x = 0; x < ${#H_IP[@]}; x++)); do
		[[ ${H_IP[$x]} != "*" ]] && ips+=("${H_IP[$x]}")
	done
	((${#ips[@]})) || {
		toast "no hop answered — nothing to probe" "$YE"
		return
	}
	BUSY_MSG="probing ${#ips[@]} hop(s)…"
	JOB=hops
	bg_start hops_job "${ips[@]}" || JOB=""
}

start_public() {
	BUSY_MSG="asking for the public IP…"
	JOB=public
	bg_start public_job || JOB=""
}

sel_key() { # -> SK2, the selection's identity
	SK2=""
	sel_gi || return 1
	case $SHEET in
	0) SK2=${I_NAME[$GI]} ;;
	1) SK2="${Q_NAME[$GI]}/${Q_TYPE[$GI]}/${Q_SRV[$GI]}" ;;
	2) SK2=${W_KEY[$GI]} ;;
	3) SK2=${H_N[$GI]} ;;
	4) SK2=$GI ;;
	5) if ((GI >= IX_SAVED)); then SK2="s ${WK_NAME[$((GI - IX_SAVED))]}"; else SK2="n ${NB_IP[$GI]}"; fi ;;
	esac
}

restore_sel() { # key
	local k=$1 r i
	[[ -n $k ]] || return 0
	for ((r = 0; r < COUNT; r++)); do
		i=${F_IDX[$r]}
		case $SHEET in
		0) [[ ${I_NAME[$i]} == "$k" ]] ;;
		1) [[ "${Q_NAME[$i]}/${Q_TYPE[$i]}/${Q_SRV[$i]}" == "$k" ]] ;;
		2) [[ ${W_KEY[$i]} == "$k" ]] ;;
		3) [[ ${H_N[$i]} == "$k" ]] ;;
		5) if ((i >= IX_SAVED)); then [[ "s ${WK_NAME[$((i - IX_SAVED))]}" == "$k" ]]; else [[ "n ${NB_IP[$i]}" == "$k" ]]; fi ;;
		*) [[ $i == "$k" ]] ;;
		esac && {
			SEL=$r
			return 0
		}
	done
}

job_collect() { # apply a finished job (or a trace's new hops); 0 when the screen changed
	bg_busy || return 1
	local rc=0 j k line a b c d
	bg_poll || rc=$?
	if ((rc == 1)); then
		[[ $JOB == trace ]] && trace_progress && {
			((SHEET == 3)) && build_list
			return 0
		}
		return 1
	fi
	j=$JOB
	JOB=""
	prog_end
	sel_key
	k=$SK2
	case $j in
	scan)
		LOADED=1
		load_state checks # what scheduled runs found meanwhile
		if ((rc == 0)) && scan_apply <"$BG_OUT"; then
			[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
		else
			toast "could not read the network setup — press r to retry" "$RE"
		fi
		;;
	check)
		state_open
		((rc == 0)) && check_apply <"$BG_OUT"
		save_state
		check_toast
		;;
	dns)
		LASTQ=-1
		((rc == 0)) && dns_apply <"$BG_OUT"
		save_state
		dns_toast
		;;
	trace)
		if ((rc == 0)); then
			while IFS= read -r line || [[ -n $line ]]; do
				((TR_SEEN-- > 0)) && continue
				trace_apply_line "$line"
			done <"$BG_OUT"
		fi
		TR_SEEN=0
		[[ $TR_ST == running ]] && TR_ST=fail TR_MSG=${TR_MSG:-"the trace stopped unexpectedly"}
		: >"$TR_PIDF" 2>/dev/null
		trace_toast
		;;
	rate) ((rc == 0)) && rate_apply <"$BG_OUT" ;;
	hops)
		((rc == 0)) && hops_apply <"$BG_OUT"
		toast "✔ probed every hop (5 pings each)" "$GR"
		;;
	public)
		if ((rc == 0)); then
			while IFS='|' read -r line a b c d; do
				[[ $line == U ]] && public_apply_line "$a" "$b" "$c" "$d"
			done <"$BG_OUT"
		fi
		save_state
		if [[ -n $PUB_ERR ]]; then toast "public IP: $PUB_ERR" "$YE"; else toast "✔ public IP: ${PUB4:-no IPv4}${PUB6:+ · $PUB6}" "$GR"; fi
		;;
	esac
	build_list
	restore_sel "$k"
	if [[ -n $JUMP_SHEET ]]; then
		set_sheet "$JUMP_SHEET"
		JUMP_SHEET=""
	fi
	return 0
}

check_toast() {
	local i o=0 w=0 f=0
	if [[ -n $FOCUS ]] && res_of "$FOCUS" && watch_of "$FOCUS"; then
		w_names "$WI"
		local n=$WN
		case ${R_RES[$RI]} in
		ok) toast "✔ $n: ${R_MSG[$RI]}${R_MS[$RI]:+ · ${R_MS[$RI]} ms}" "$GR" ;;
		warn) toast "$n: ${R_MSG[$RI]}${R_MS[$RI]:+ · ${R_MS[$RI]} ms}" "$YE" ;;
		*) toast "✖ $n: ${R_MSG[$RI]}" "$RE" ;;
		esac
		FOCUS=""
		return
	fi
	FOCUS=""
	if [[ -n $CHG_DOWN ]]; then
		toast "✖ down: $CHG_DOWN" "$RE"
		return
	fi
	if [[ -n $CHG_UP ]]; then
		toast "✔ back up: $CHG_UP" "$GR"
		return
	fi
	((AUTO_RUN)) && return
	for ((i = 0; i < ${#W_KEY[@]}; i++)); do
		res_of "${W_KEY[$i]}" || continue
		case ${R_RES[$RI]} in ok) o=$((o + 1)) ;; warn) w=$((w + 1)) ;; fail) f=$((f + 1)) ;; esac
	done
	if ((f)); then
		toast "checked: $o ok · $w slow · $f down" "$RE"
	elif ((w)); then
		toast "checked: $o ok · $w slow" "$YE"
	else
		toast "✔ checked: all $o ok" "$GR"
	fi
}

dns_toast() {
	if ((LASTQ < 0)); then
		toast "✖ the lookup did not finish" "$RE"
		return
	fi
	local n=${Q_NAME[$LASTQ]} t=${Q_TYPE[$LASTQ]} a
	case ${Q_ST[$LASTQ]} in
	ok)
		nk_pick "${Q_ANS[$LASTQ]}" "$t"
		a=$PA
		toast "✔ $n $t → $a${Q_MS[$LASTQ]:+ (${Q_MS[$LASTQ]} ms)}" "$GR"
		;;
	nodata) toast "$n has no $t records" "$YE" ;;
	nx) toast "✖ $n does not exist (NXDOMAIN)" "$RE" ;;
	timeout) toast "✖ the resolver did not answer" "$RE" ;;
	*) toast "✖ lookup failed: ${Q_ERR[$LASTQ]:-unknown error}" "$RE" ;;
	esac
}

trace_toast() {
	local n=${#H_N[@]}
	case $TR_ST in
	done) toast "✔ trace to $TR_TGT: $n hop(s)" "$GR" ;;
	stopped) toast "trace stopped after $n hop(s)" "$YE" ;;
	*) toast "✖ trace: ${TR_MSG:-failed}" "$RE" ;;
	esac
}

AUTO_RUN=0
sheet_idle() { # live rates on the interfaces sheet, and auto-checks every AUTO seconds (lib idle tick)
	if ((NLIVE && SHEET == 0 && ! HELP && ! SETTINGS && ! SEARCHING)) && [[ -z $JOB && $BK == ok ]]; then
		if [[ $NOS == linux && -d /sys/class/net ]]; then
			if ((SECONDS - RA_AT >= 2)); then
				RA_AT=$SECONDS
				rate_read
				return 0
			fi
		elif ((SECONDS - RA_AT >= 5)); then
			RA_AT=$SECONDS
			BUSY_MSG="reading the counters…"
			JOB=rate
			bg_start rate_job || JOB=""
			return 1
		fi
	fi
	((AUTO > 0 && ${#W_KEY[@]} > 0)) || return 1
	((HELP || SETTINGS || SEARCHING)) && return 1
	[[ -z $JOB ]] || return 1
	((SECONDS - LAST_AUTO >= AUTO)) || return 1
	local i
	local -a ix=()
	for ((i = 0; i < ${#W_KEY[@]}; i++)); do
		nk_opt "${W_OPT[$i]}" paused 0
		[[ $OV == 1 ]] || ix+=("$i")
	done
	LAST_AUTO=$SECONDS
	((${#ix[@]})) || return 1
	AUTO_RUN=1
	start_checks "" "${ix[@]}"
	return 0
}

# --- Lists ------------------------------------------------------------------
i_state() { # iface index -> SS / SC2
	local i=$1
	case ${I_MST[$i]:-} in
	"member down" | "no member")
		SS=${I_MST[$i]} SC2=r
		return
		;;
	degraded | listening | learning | blocking)
		SS=${I_MST[$i]} SC2=y
		return
		;;
	active | backup | forwarding)
		if [[ ${I_STATE[$i]} == up ]]; then
			SS=${I_MST[$i]} SC2=g
			return
		fi
		;;
	esac
	if [[ ${I_STATE[$i]} != up ]]; then
		SS=down SC2=d
		[[ ${I_KIND[$i]} == wifi || ${I_KIND[$i]} == eth ]] && SS=unplugged
	elif ! if_has_addr "$i" && [[ -z ${I_PAR[$i]:-} || ${I_KIND[$i]} == vlan ]]; then
		SS="no address" SC2=y
	else
		SS=up SC2=g
	fi
}

q_state() { # query index -> SS / SC2
	case ${Q_ST[$1]} in
	ok) SS=ok SC2=g ;;
	nodata) SS="no data" SC2=y ;;
	nx) SS=NXDOMAIN SC2=r ;;
	timeout) SS=timeout SC2=r ;;
	*) SS=failed SC2=r ;;
	esac
	if [[ ${Q_ST[$1]} == ok && -n ${Q_SYS[$1]} && ${Q_SYS[$1]} != "-" ]]; then
		q_sys_differs "$1" && SS=override SC2=y
	fi
}

q_sys_differs() { # query index -> 0 when the system resolver answers differently
	local i=$1 a
	for a in ${Q_SYS[$i]}; do
		[[ "^${Q_ANS[$i]}^" == *" $a^"* ]] && return 1
	done
	return 0
}

w_state() { # watch index -> SS / SC2
	local i=$1
	nk_opt "${W_OPT[$i]}" paused 0
	if [[ $OV == 1 ]]; then
		SS=paused SC2=d
		return
	fi
	if nk_mute "${W_OPT[$i]}"; then
		SS=muted SC2=d
		return
	fi
	if ! res_of "${W_KEY[$i]}"; then
		SS=unchecked SC2=d
		return
	fi
	case ${R_RES[$RI]} in
	ok) SS=up SC2=g ;;
	warn) SS=slow SC2=y ;;
	*) SS=down SC2=r ;;
	esac
}

h_state() { # hop index -> SS / SC2
	local i=$1 ms=${H_MS[$1]}
	if [[ ${H_IP[$i]} == "*" ]]; then
		SS="no reply" SC2=d
	elif [[ -n ${H_RECV[$i]} && ${H_SENT[$i]} =~ ^[0-9]+$ ]] && ((H_SENT[i] > 0)); then
		local loss=$((100 - H_RECV[i] * 100 / H_SENT[i]))
		if ((loss >= 100)); then
			SS="100% loss" SC2=r
		elif ((loss > 0)); then
			SS="${loss}% loss" SC2=y
		else
			SS="${H_AVG[$i]:-?} ms" SC2=g
			[[ ${H_AVG[$i]} =~ ^[0-9]+$ ]] && ((H_AVG[i] > 150)) && SC2=y
		fi
	else
		SS="$ms ms" SC2=g
		[[ $ms =~ ^[0-9]+$ ]] && ((ms > 150)) && SC2=y
	fi
}

info_state() { # row -> SS / SC2
	case $1 in
	0) SS=${HOSTN:+set} SC2=g ;;
	1) if [[ -n $GW4$GW6 ]]; then SS=ok SC2=g; else SS=none SC2=r; fi ;;
	2)
		set -- $DNS_SRV
		if (($# == 1)); then SS="1 server" SC2=g; elif (($#)); then SS="$# servers" SC2=g; else SS=none SC2=r; fi
		;;
	3) if [[ -n $PUB4$PUB6 ]]; then SS=known SC2=g; else SS="not asked" SC2=d; fi ;;
	4) if [[ -n $WIFI_SSID ]]; then SS=${WIFI_SIG:-on} SC2=g; else SS=off SC2=d; fi ;;
	5) SS=${#RT_DST[@]} SC2=g ;;
	6) SS=${#NB_IP[@]} SC2=g ;;
	7) if [[ $PROXY == none || $PROXY == direct* ]]; then SS=none SC2=d; else SS=set SC2=y; fi ;;
	8) if [[ ${FL_LABEL:-none} == none ]]; then SS="no cache" SC2=d; else SS=flushable SC2=g; fi ;;
	9) if ((AUTO || PUBLIC)); then SS=online SC2=y; else SS=offline SC2=g; fi ;;
	10) if [[ $SCHED_ST == on ]]; then SS="every ${EVERY}m" SC2=g; else SS=off SC2=d; fi ;;
	esac
	[[ -n $SS ]] || SS="-"
}

first_v4() { # iface index -> FV (first IPv4 without the prefix, "" none)
	FV=${I_V4[$1]%% *}
	FV=${FV%/*}
}

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0)
		COLH=("INTERFACE ADDRESS" STATE KIND)
		((NLIVE)) && COLH+=(IN/S:9:r OUT/S:9:r)
		COLH+=(GATEWAY:16 IN:9:r OUT:9:r DNS:24 MAC:17 MTU:5:r ADAPTER:40)
		;;
	1) COLH=("LOOKUP" RESULT TIME ASKED:20 TTL:7:r WHEN:10:r SYSTEM:10) ;;
	2) COLH=(TARGET STATE TIME KIND:6 CHECKED:10:r MESSAGE:36 ADDRESS:40) ;;
	3) COLH=("HOP ADDRESS" STATE TRACE REPLIES:7:r AVERAGE:7:r) ;;
	4) COLH=(ITEM STATE "" VALUE:60) ;;
	5) COLH=(DEVICE STATE KIND MAC:17 VENDOR:30 ADDRESS:24 INTERFACE:14) ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1 a="" b=""
	case $SHEET in
	0)
		[[ -n ${I_RX[i]} ]] && nk_bytes "${I_RX[i]}" && a=$NB
		[[ -n ${I_TX[i]} ]] && nk_bytes "${I_TX[i]}" && b=$NB
		ROWC=()
		if ((NLIVE)); then
			if rate_of "${I_NAME[i]}" "$i" && [[ -n ${RA_IN[RA_I]} ]]; then
				nk_bytes "${RA_IN[RA_I]}"
				ROWC+=("$NB")
				nk_bytes "${RA_OUT[RA_I]}"
				ROWC+=("$NB")
			else ROWC+=("" ""); fi
		fi
		ROWC+=("${I_GW[i]%% *}" "$a" "$b" "${I_DNS[i]}" "${I_MAC[i]}" "${I_MTU[i]}" "${I_DESC[i]:-${I_LINK[i]:-}}")
		;;
	1)
		nk_ago "${Q_AT[i]}"
		b=${Q_SYS[i]}
		[[ $b == - ]] && b=""
		ROWC=("${Q_SRV[i]:-system}" "${Q_TTL[i]:+${Q_TTL[i]}s}" "$AGO" "$b")
		;;
	2)
		if res_of "${W_KEY[i]}"; then
			nk_ago "${R_AT[RI]}"
			a=$AGO b=${R_MSG[RI]}
		fi
		w_names "$i"
		ROWC=("${W_KIND[i]}" "$a" "$b" "$WT")
		;;
	3)
		[[ -n ${H_RECV[i]} ]] && a="${H_RECV[i]}/${H_SENT[i]}"
		ROWC=("$a" "${H_AVG[i]:+${H_AVG[i]}ms}")
		;;
	4)
		case $i in
		0) a="$HOSTN${DOMAIN:+ · $DOMAIN}" ;;
		1) a="$GW4${GW4IF:+ via $GW4IF}" ;;
		2) a=$DNS_SRV ;;
		3) a="$PUB4${PUB6:+ · $PUB6}" ;;
		4) a=$WIFI_SSID ;;
		7)
			[[ $PROXY == none ]] || a=$PROXY
			[[ $a == *://*@* ]] && a="${a%%://*}://***@${a##*@}" # never the password
			;;
		8) a=$FL_LABEL ;;
		10) [[ $SCHED_ST == on ]] && a="tells ${NCHAN:-nobody}" ;;
		esac
		ROWC=("${a# · }")
		;;
	5)
		if ((i >= IX_SAVED)); then
			i=$((i - IX_SAVED))
			lan_seen "$i"
			ROWC=("${WK_MAC[i]}" "${WK_VEN[i]:-}" "${LAN_IP%% *}" "$LAN_IF")
		else
			ROWC=("${NB_MAC[i]}" "${NB_VEN[i]:-}" "${NB_IP[i]}" "${NB_IF[i]}")
		fi
		;;
	esac
}

lan_seen() { # saved device -> LAN_IP (its addresses now) LAN_IF LAN_ST (the neighbour row) ; 1 = not there
	local y
	LAN_IP="" LAN_IF="" LAN_ST=-1
	for ((y = 0; y < ${#NB_MAC[@]}; y++)); do
		[[ ${NB_MAC[$y]} == "${WK_MAC[$1]}" ]] || continue
		LAN_IP+="${LAN_IP:+ }${NB_IP[$y]}" LAN_IF=${NB_IF[$y]}
		((LAN_ST < 0)) && LAN_ST=$y
	done
	((LAN_ST >= 0))
}

lan_saved() { # mac -> LAN_I or 1
	for ((LAN_I = 0; LAN_I < ${#WK_MAC[@]}; LAN_I++)); do [[ ${WK_MAC[$LAN_I]} == "$1" ]] && return 0; done
	return 1
}

lan_state() { # row -> SS / SC2
	local s
	if (($1 >= IX_SAVED)); then
		if ! lan_seen $(($1 - IX_SAVED)); then
			SS="not seen" SC2=d
			return
		fi
		s=${NB_ST[$LAN_ST]}
	else
		s=${NB_ST[$1]}
	fi
	case $s in
	REACHABLE | DELAY | PROBE) SS=reachable SC2=g ;;
	dynamic | "") SS=seen SC2=g ;;
	FAILED | INCOMPLETE) SS="no answer" SC2=r ;;
	PERMANENT | NOARP | static) SS=static SC2=d ;;
	*) SS=stale SC2=d ;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i nm aux hay nocase=0 a n
	CNT=("${#I_NAME[@]}" "${#Q_NAME[@]}" "${#W_KEY[@]}" "${#H_N[@]}" "" 0)
	n=${#WK_MAC[@]}
	for a in ${NB_MAC[@]+"${NB_MAC[@]}"}; do lan_saved "$a" || n=$((n + 1)); done
	CNT[5]=$n
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	case $SHEET in
	0)
		if [[ $BK == ok ]]; then
			for i in ${I_ORD[@]+"${I_ORD[@]}"}; do
				i_state "$i"
				first_v4 "$i"
				nm=${I_NAME[$i]}
				[[ -n $FV ]] && nm+="  $FV"
				# Sorted by a column, the tree has no meaning.
				((${SORT_C[0]:-0})) || nm="${I_TREE[$i]:-}$nm"
				add_row "$i" "$nm" "$SS" "$SC2" "${I_KIND[$i]}" \
					"${I_LINK[$i]:-} ${I_PAR[$i]:-} ${I_NAME[$i]} ${I_V4[$i]} ${I_V6[$i]} ${I_MAC[$i]} ${I_KIND[$i]} ${I_DESC[$i]} $SS"
			done
		fi
		;;
	1)
		for ((i = ${#Q_NAME[@]} - 1; i >= 0; i--)); do
			q_state "$i"
			nk_pick "${Q_ANS[$i]}" "${Q_TYPE[$i]}"
			a=$PA
			nm="${Q_TYPE[$i]} ${Q_NAME[$i]}"
			[[ -n $a ]] && nm+="  → $a"
			aux=""
			[[ -n ${Q_MS[$i]} ]] && aux="${Q_MS[$i]}ms"
			add_row "$i" "$nm" "$SS" "$SC2" "$aux" \
				"${Q_NAME[$i]} ${Q_TYPE[$i]} ${Q_SRV[$i]} ${Q_ANS[$i]} $SS"
		done
		;;
	2)
		for ((i = 0; i < ${#W_KEY[@]}; i++)); do
			w_state "$i"
			w_names "$i"
			nm=$WN
			aux=${W_KIND[$i]}
			if res_of "${W_KEY[$i]}" && [[ -n ${R_MS[$RI]} && $SS != paused ]]; then aux="${R_MS[$RI]}ms"; fi
			add_row "$i" "$nm" "$SS" "$SC2" "$aux" \
				"${W_KIND[$i]} ${W_TGT[$i]} ${W_LBL[$i]} ${W_OPT[$i]} $SS"
		done
		;;
	3)
		for ((i = 0; i < ${#H_N[@]}; i++)); do
			h_state "$i"
			printf -v nm '%2s  %s' "${H_N[$i]}" "${H_IP[$i]}"
			aux=""
			[[ ${H_IP[$i]} != "*" && ${H_MS[$i]} =~ ^[0-9]+$ ]] && aux="${H_MS[$i]}ms"
			add_row "$i" "$nm" "$SS" "$SC2" "$aux" "${H_N[$i]} ${H_IP[$i]} $SS"
		done
		;;
	4)
		for ((i = 0; i < ${#INFO_ROWS[@]}; i++)); do
			info_state "$i"
			add_row "$i" "${INFO_ROWS[$i]}" "$SS" "$SC2" "" "${INFO_ROWS[$i]} $SS"
		done
		;;
	5)
		for ((i = 0; i < ${#WK_NAME[@]}; i++)); do
			lan_state $((i + IX_SAVED))
			add_row $((i + IX_SAVED)) "${WK_NAME[$i]}" "$SS" "$SC2" saved \
				"${WK_NAME[$i]} ${WK_MAC[$i]} ${WK_VEN[$i]:-} $LAN_IP $SS saved"
		done
		for ((i = 0; i < ${#NB_IP[@]}; i++)); do
			lan_saved "${NB_MAC[$i]}" && continue # its addresses stand in the saved row
			lan_state "$i"
			aux=ipv4
			[[ ${NB_IP[$i]} == *:* ]] && aux=ipv6
			add_row "$i" "${NB_IP[$i]}" "$SS" "$SC2" "$aux" \
				"${NB_IP[$i]} ${NB_MAC[$i]} ${NB_VEN[$i]:-} ${NB_IF[$i]} $SS"
		done
		;;
	esac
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

# --- Details ----------------------------------------------------------------
det_missing() {
	DL=()
	if [[ $BK == pending ]]; then
		det_head "reading the network"
		DL+=("${DI}…${R}")
		return
	fi
	det_head "no network data"
	DL+=("${RE}${SCAN_NOTE:-the scan found nothing}${R}")
	DL+=("")
	dl_wrap "$TX" "Install iproute2 (ip) or net-tools (ifconfig), then press r. DNS, CHECKS and PATH still work."
}

det_empty() {
	if [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		return
	fi
	case $SHEET in
	0) DL+=("${DI}no interfaces${R}") ;;
	1)
		DL+=("${DI}no lookups yet${R}")
		DL+=("")
		dl_wrap "$TX" "Ask any record type (A, AAAA, CNAME, MX, TXT, NS, SOA, CAA, SRV, PTR) from the system resolver or a server you name; m compares the answer across resolvers (${RESOLVERS}). The dns tool checks a zone's mail records (SPF, DKIM, DMARC) and DNSSEC."
		DL+=("")
		dl_keys "i|new lookup" "O|open dns"
		;;
	2)
		DL+=("${DI}nothing watched${R}")
		DL+=("")
		dl_wrap "$TX" "Watch a host (ping), a port (tcp host:port), a URL (http: status, timings, redirects, certificate) or a DNS answer. Checks run when you ask (Enter, R), or every 30/60/300 s with A."
		((WATCH_BAD)) && DL+=("" "${YE}${WATCH_BAD} line(s) in watch.conf did not parse${R}")
		DL+=("")
		dl_keys "i|add a check" "E|edit watch.conf"
		;;
	3)
		if [[ $TR_ST == running ]]; then
			DL+=("${DI}tracing ${TR_TGT}…${R}")
		else
			DL+=("${DI}no trace yet${R}")
			DL+=("")
			dl_wrap "$TX" "Shows every router between this machine and a host, hop by hop as they answer; R then pings every hop to find where packets are lost."
			DL+=("")
			dl_keys "i|new trace" "M|path MTU" "B|throughput" "x|scan ports"
		fi
		;;
	5)
		DL+=("${DI}no neighbours${R}")
		DL+=("")
		dl_wrap "$TX" "Devices this machine talked to lately (ARP / NDP) stand here, and those you saved to wake them up."
		DL+=("")
		dl_keys "i|save a device"
		;;
	esac
}

det_rates() { # interface index : the live rates and how they went
	local nk_hist
	if rate_of "${I_NAME[$1]}" "$1" && [[ -n ${RA_IN[$RA_I]} ]]; then
		det_sub "traffic now"
		nk_bytes "${RA_IN[$RA_I]}"
		nk_hist=${RA_HI[$RA_I]} # det_spark_row (lib/tui.sh) reads it by name
		det_spark_row in nk_hist "$NB/s" 0
		nk_bytes "${RA_OUT[$RA_I]}"
		nk_hist=${RA_HO[$RA_I]}
		det_spark_row out nk_hist "$NB/s" 0 c
	else
		det_field "traffic" "measuring…"
	fi
}

det_iface() {
	local i=$1 v x
	i_state "$i"
	det_head "${I_NAME[$i]}"
	det_state "$SC2" "$SS"
	v=${I_KIND[$i]}
	case $v in eth) v=ethernet ;; wifi) v=Wi-Fi ;; virt) v=virtual ;; lo) v=loopback ;; vpn) v=tunnel/VPN ;; bt) v=bluetooth ;; esac
	det_field type "$v"
	[[ -n ${I_DESC[$i]} ]] && det_field adapter "${I_DESC[$i]}"
	[[ -n ${I_LINK[$i]:-} ]] && det_field link "${I_LINK[$i]}"
	[[ -n ${I_PAR[$i]:-} ]] && det_field "part of" "${I_PAR[$i]}${I_MST[$i]:+ · ${I_MST[$i]}}"
	v=""
	for ((x = 0; x < ${#I_NAME[@]}; x++)); do
		[[ ${I_PAR[$x]:-} == "${I_NAME[$i]}" && $x != "$i" ]] && v+="${v:+ }${I_NAME[$x]}"
	done
	[[ -n $v ]] && det_list holds "$v" " "
	det_list ipv4 "${I_V4[$i]}" " "
	[[ -n ${I_V6[$i]} ]] && det_list ipv6 "${I_V6[$i]}" " "
	[[ -n ${I_GW[$i]} ]] && det_list gateway "${I_GW[$i]}" " "
	[[ ${I_NAME[$i]} == "$GW4IF" ]] && det_field route "default (IPv4)"
	[[ -n ${I_DNS[$i]} ]] && det_list dns "${I_DNS[$i]}" " "
	[[ -n ${I_MAC[$i]} ]] && det_field mac "${I_MAC[$i]}"
	[[ -n ${I_MTU[$i]} ]] && det_field mtu "${I_MTU[$i]}"
	[[ -n ${I_DHCP[$i]} ]] && det_field dhcp "${I_DHCP[$i]}${I_LEASE[$i]:+ · until ${I_LEASE[$i]}}"
	if [[ -n ${I_RX[$i]}${I_TX[$i]} ]]; then
		nk_bytes "${I_RX[$i]}"
		v="in $NB"
		nk_bytes "${I_TX[$i]}"
		det_field traffic "$v · out $NB"
	fi
	if [[ -n $WIFI_SSID && $WIFI_IF == "${I_NAME[$i]}" ]]; then
		det_field ssid "$WIFI_SSID"
		[[ -n $WIFI_SIG ]] && det_field signal "$WIFI_SIG${WIFI_RATE:+ · $WIFI_RATE}"
		[[ -n $WIFI_BAND$WIFI_RADIO ]] && det_field band "${WIFI_BAND}${WIFI_RADIO:+ · $WIFI_RADIO}${WIFI_CH:+ · ch $WIFI_CH}"
	fi
	[[ -e $NI_RUN/meta ]] && det_field settings "a change waits to be kept (e), else it undoes itself"
	((NLIVE)) && det_rates "$i"
	det_if_traffic "$i"
	cta_mark
	dl_cta "$SC2" "$SS" "view raw"
	if [[ -n ${I_GW[$i]} ]]; then
		dl_keys "e|settings" "t|live rates" "C|capture" "p|ping gateway" "W|watch gateway" "T|trace" "y|copy ip" "v|raw" "O|history"
	else
		dl_keys "e|settings" "t|live rates" "C|capture" "y|copy ip" "v|raw" "F|flush dns" "O|history"
	fi
}

det_if_traffic() { # index : in + out of every interface that counts, the selection accented
	local i=$1 x t c
	local -a bars=()
	for ((x = 0; x < ${#I_NAME[@]} && ${#bars[@]} < 24; x++)); do
		[[ ${I_RX[$x]} =~ ^[0-9]+$ && ${I_TX[$x]} =~ ^[0-9]+$ ]] || continue
		t=$((I_RX[x] + I_TX[x]))
		((t > 0 || x == i)) || continue
		nk_bytes "$t"
		c=""
		((x == i)) && c=a
		bars+=("${I_NAME[$x]}|$t|$NB|$c")
	done
	((${#bars[@]} > 1)) || return 0
	det_sub "traffic by interface"
	det_bars 0 "${bars[@]}"
}

det_query() {
	local i=$1 a ty da rest n=0 agree=0 total=0 ent srv st ans ms ok
	q_state "$i"
	det_head "${Q_NAME[$i]}"
	det_state "$SC2" "$SS"
	det_field type "${Q_TYPE[$i]}"
	det_field asked "${Q_SRV[$i]:-system resolver}${Q_USED[$i]:+ · answered by ${Q_USED[$i]}}"
	rest=${Q_ANS[$i]}
	[[ -n $rest ]] && det_sub "answers"
	while [[ -n $rest ]]; do
		a=${rest%%^*}
		if [[ $a == "$rest" ]]; then rest=""; else rest=${rest#*^}; fi
		ty=${a%% *}
		da=${a#* }
		if ((n < 40)); then det_field "$ty" "$da"; fi
		n=$((n + 1))
	done
	((n > 40)) && det_field "" "(+$((n - 40)) more)"
	[[ ${Q_ST[$i]} == fail && -n ${Q_ERR[$i]} ]] && det_field error "${Q_ERR[$i]}"
	[[ -n ${Q_TTL[$i]} ]] && det_field ttl "${Q_TTL[$i]} s"
	[[ -n ${Q_MS[$i]} ]] && det_field time "${Q_MS[$i]} ms · ${Q_TOOL[$i]}"
	nk_ago "${Q_AT[$i]}"
	det_field when "$AGO"
	if [[ -n ${Q_SYS[$i]} && ${Q_SYS[$i]} != "-" ]]; then
		det_field system "${Q_SYS[$i]}"
		if q_sys_differs "$i"; then
			dl_wrap "$YE" "The system resolver answers differently — the hosts file or a cache overrides DNS for this name (see the hosts tool)."
		fi
	fi
	if [[ -n ${Q_CMP[$i]} ]]; then
		det_sub "resolvers"
		rest=${Q_CMP[$i]}
		while [[ -n $rest ]]; do
			ent=${rest%%~*}
			if [[ $ent == "$rest" ]]; then rest=""; else rest=${rest#*~}; fi
			IFS='#' read -r srv st ans ms <<<"$ent"
			total=$((total + 1))
			ok=0
			nk_same_set "$ans" "${Q_ANS[$i]}" && ok=1
			((ok)) && agree=$((agree + 1))
			nk_pick "$ans" "${Q_TYPE[$i]}"
			a=$PA
			[[ $st != ok ]] && a=$st
			local lbl col
			ctl_clean lbl "${srv:0:8}"
			printf -v lbl '%-9s' "$lbl"
			ctl_clean a "$a${ms:+ · ${ms} ms}"
			fit_to a "$a" $((DET_W - 11))
			if ((ok)); then col=$GR; else col=$YE; fi
			DL+=("${DI}${lbl}${R}${col}● ${R}${MU}${a}${R}")
		done
		if ((agree == total)); then
			dl_wrap "$GR" "all $total resolvers agree"
		else
			dl_wrap "$YE" "$((total - agree)) of $total resolvers answer differently (propagation, geo DNS or a filtering resolver)"
		fi
	fi
	cta_mark
	dl_cta "$SC2" "$SS" "ask again"
	dl_keys "m|compare" "i|new" "p|ping" "T|trace" "W|watch" "w|whois" "y|copy" "d|remove" "O|dns: SPF, DKIM, DMARC, DNSSEC"
}

nk_pick() { # "T a^T b" type -> PA (the first answer of that type, else the first)
	local all=$1 e
	PA=""
	local IFS=^
	for e in $all; do
		[[ -z $PA ]] && PA=${e#* }
		if [[ ${e%% *} == "$2" ]]; then
			PA=${e#* }
			return 0
		fi
	done
	return 0
}

nk_same_set() { # "T a^T b" "T a^T b" -> 0 when both hold the same data values
	local x=$1 y=$2 e
	[[ -n $x && -n $y ]] || return 1
	local IFS=^
	for e in $x; do [[ "^$y^" == *"^${e}^"* ]] || return 1; done
	for e in $y; do [[ "^$x^" == *"^${e}^"* ]] || return 1; done
	return 0
}

hist_stats() { # "samples" -> HS_N HS_FAIL HS_MIN HS_AVG HS_MAX (of the good ones)
	local s sum=0 k=0 g
	local -a by=() # samples counted by value: the indexes come back in order
	HS_N=0 HS_FAIL=0 HS_MIN="" HS_AVG="" HS_MAX="" HS_CODES="" HS_P50="" HS_P95="" HS_P99=""
	for s in $1; do
		HS_N=$((HS_N + 1))
		if ((s < 0)); then
			HS_FAIL=$((HS_FAIL + 1))
			HS_CODES+=r
			continue
		fi
		HS_CODES+=g
		sum=$((sum + s))
		by[s]=$((${by[s]:-0} + 1))
		[[ -z $HS_MIN || $s -lt $HS_MIN ]] && HS_MIN=$s
		[[ -z $HS_MAX || $s -gt $HS_MAX ]] && HS_MAX=$s
	done
	g=$((HS_N - HS_FAIL))
	((g > 0)) || return 0
	HS_AVG=$((sum / g))
	# Nearest rank: the smallest sample that at least P percent do not exceed.
	for s in "${!by[@]}"; do
		k=$((k + by[s]))
		[[ -z $HS_P50 ]] && ((k * 100 >= g * 50)) && HS_P50=$s
		[[ -z $HS_P95 ]] && ((k * 100 >= g * 95)) && HS_P95=$s
		[[ -z $HS_P99 ]] && ((k * 100 >= g * 99)) && HS_P99=$s
	done
	return 0
}

det_spark() {     # samples [nostrip] : the history rows (sparkline, numbers, replies strip)
	local nk_hist=$1 # det_spark_row (lib/tui.sh) reads the history by name
	hist_stats "$1"
	((HS_N)) || return 0
	det_sub "history"
	det_spark_row latency nk_hist "$HS_N runs" 0
	if [[ -n $HS_AVG ]]; then
		det_field "" "min $HS_MIN · avg $HS_AVG · max $HS_MAX ms"
		((HS_N - HS_FAIL >= 5)) && det_field percent "p50 $HS_P50 · p95 $HS_P95 · p99 $HS_P99 ms"
	fi
	# one cell per run: answered (mint) or failed (coral)
	if [[ -n ${2:-} ]]; then
		:
	elif ((HS_FAIL)); then
		det_strip results "$HS_CODES" "$HS_FAIL failed ($((HS_FAIL * 100 / HS_N))%)"
	else
		det_strip results "$HS_CODES" "none failed"
	fi
}

det_http_time() { # dns connect tls ttfb total (cumulative ms, curl) : where the time went
	local dn=$1 co=$2 tl=$3 tf=$4 tt=$5 a b c d e
	[[ $dn =~ ^[0-9]+$ && $co =~ ^[0-9]+$ && $tf =~ ^[0-9]+$ && $tt =~ ^[0-9]+$ ]] || return 1
	[[ $tl =~ ^[0-9]+$ ]] || tl=0
	((tt > 0)) || return 1
	a=$dn
	b=$((co - dn))
	c=0
	((tl > co)) && c=$((tl - co))
	d=$((tf - co - c))
	e=$((tt - tf))
	((b < 0)) && b=0
	((d < 0)) && d=0
	((e < 0)) && e=0
	det_stack timing "dns|$a|c|${a}ms" "connect|$b|a|${b}ms" "tls|$c|y|${c}ms" \
		"wait|$d|g|${d}ms" "transfer|$e|d|${e}ms"
	return 0
}

det_check() {
	local i=$1 k=${W_KIND[$1]} info code fin nr chain dn co tl tf tt sz ip cd cok exp
	w_state "$i"
	w_names "$i"
	w_opts "$i"
	det_head "$WN"
	det_state "$SC2" "$SS"
	det_field check "$k $WT"
	[[ -n $WO ]] && det_field options "$WO"
	nk_mute "${W_OPT[$i]}" && det_field muted "until $MUTE: it runs, but counts for nothing"
	if res_of "${W_KEY[$i]}"; then
		det_field result "${R_MSG[$RI]}"
		[[ -n ${R_MS[$RI]} ]] && det_field time "${R_MS[$RI]} ms"
		nk_ago "${R_AT[$RI]}"
		det_field checked "$AGO"
		info=${R_INFO[$RI]}
		case $k in
		http)
			IFS='^' read -r code fin nr chain dn co tl tf tt sz ip cd cok exp <<<"$info"
			[[ -n $code && $code != 000 ]] && det_field status "$code (want $exp)"
			[[ -n $fin && $fin != "$WT" ]] && det_field final "$fin"
			[[ -n $nr && $nr != 0 ]] && det_field redirs "$nr: $chain"
			if ! det_http_time "$dn" "$co" "$tl" "$tf" "$tt"; then
				[[ -n $dn ]] && det_field dns "$dn ms"
				[[ -n $co ]] && det_field connect "$co ms"
				[[ -n $tl ]] && det_field tls "$tl ms"
				[[ -n $tf ]] && det_field ttfb "$tf ms"
				[[ -n $tt ]] && det_field total "$tt ms"
			fi
			if [[ -n $sz && $sz != 0 ]]; then
				nk_bytes "$sz"
				det_field size "$NB"
			fi
			[[ -n $ip ]] && det_field server "$ip"
			[[ -n $cd ]] && det_field cert "expires in $cd days"
			[[ $cok == 1 ]] && det_field body "contains the text"
			;;
		ping)
			IFS='^' read -r code fin nr chain dn <<<"$info"
			[[ -n $code ]] && det_field replies "$fin of $code"
			[[ -n $chain ]] && det_field rtt "min $nr · avg $chain · max $dn ms"
			;;
		dns)
			[[ -n $info ]] && det_list answer "${info//^/ · }" " · "
			;;
		esac
		det_spark "${R_HIST[$RI]}"
	else
		dl_wrap "$DI" "Not checked yet — Enter runs it once."
	fi
	cta_mark
	dl_cta "$SC2" "$SS" "check now"
	dl_keys "R|all" "t|pause" "m|mute" "e|edit" "d|remove" "v|verbose" "c|clear" "A|auto" "S|background"
}

det_hop() {
	local i=$1
	h_state "$i"
	det_head "hop ${H_N[$i]}"
	det_state "$SC2" "$SS"
	det_field address "${H_IP[$i]}"
	[[ ${H_MS[$i]} =~ ^[0-9]+$ ]] && det_field trace "${H_MS[$i]} ms"
	if [[ -n ${H_RECV[$i]} ]]; then
		det_field probe "${H_RECV[$i]} of ${H_SENT[$i]} replies${H_AVG[$i]:+ · avg ${H_AVG[$i]} ms}"
		det_spark "${H_HIST[$i]}" nostrip # a round counts as lost only when no probe came back
	fi
	[[ ${H_IP[$i]} == "*" ]] && dl_wrap "$DI" "This router does not answer probes — common, and harmless when the hops after it answer."
	det_hop_bars "$i"
	det_sub "trace"
	det_field target "$TR_TGT${TR_IP:+ ($TR_IP)}"
	det_field trace "${TR_ST}${TR_TOOL:+ · $TR_TOOL}${TR_MSG:+ · $TR_MSG}"
	[[ -n $PM_TXT && $PM_HOST == "$TR_TGT" ]] && det_field "path mtu" "$PM_TXT"
	cta_mark
	dl_cta "$SC2" "$SS" "probe every hop"
	if [[ $TR_ST == running ]]; then
		dl_keys "t|stop" "p|ping" "w|whois"
	else
		dl_keys "R|probe" "i|new trace" "M|path MTU" "B|throughput" "p|ping" "W|watch" "w|whois" "y|copy"
	fi
}

det_hop_bars() { # index : the trace time of every hop, the selection accented
	local i=$1 x v t c
	local -a bars=()
	((${#H_N[@]} > 1)) || return 0
	for ((x = 0; x < ${#H_N[@]} && x < 40; x++)); do
		v=0 t="*"
		if [[ ${H_MS[$x]} =~ ^[0-9]+$ ]]; then
			v=${H_MS[$x]}
			t="$v ms"
		fi
		c=""
		((x == i)) && c=a
		bars+=("${H_N[$x]} ${H_IP[$x]}|$v|$t|$c")
	done
	det_sub "hops"
	det_bars 0 "${bars[@]}"
}

det_info() {
	local r=$1 x n=0 v pct m
	info_state "$r"
	det_head "${INFO_ROWS[$r]}"
	case $r in
	0)
		det_field host "${HOSTN:--}"
		[[ -n $DOMAIN ]] && det_field domain "$DOMAIN"
		det_field system "${OS_NAME:-$NOS}${BKL:+ · read with $BKL}"
		cta_mark
		dl_keys "y|copy"
		;;
	1)
		det_state "$SC2" "$SS"
		det_field ipv4 "${GW4:--}${GW4IF:+ via $GW4IF}"
		det_field ipv6 "${GW6:--}"
		cta_mark
		dl_cta "$SC2" "$SS" "ping the gateway"
		dl_keys "p|ping" "T|trace" "W|watch"
		;;
	2)
		det_state "$SC2" "$SS"
		det_list servers "$DNS_SRV" " "
		det_field from "${DNS_VIA:--}"
		det_field compare "$RESOLVERS"
		cta_mark
		dl_cta "$SC2" "$SS" "new lookup"
		dl_keys "i|lookup" "F|flush cache"
		;;
	3)
		det_state "$SC2" "$SS"
		det_field ipv4 "${PUB4:--}"
		det_field ipv6 "${PUB6:--}"
		nk_ago "$PUB_AT"
		det_field asked "$AGO"
		[[ -n $PUB_ERR ]] && det_field error "$PUB_ERR"
		if ((PUBLIC)); then
			det_field auto "on every scan (r)"
		else
			dl_wrap "$DI" "Only when you ask: the lookup contacts ${IP4_URL#https://} and ${IP6_URL#https://}."
		fi
		cta_mark
		dl_cta "$SC2" "$SS" "look it up"
		dl_keys "P|look up" "y|copy"
		;;
	4)
		det_state "$SC2" "$SS"
		if [[ -n $WIFI_SSID ]]; then
			det_field network "$WIFI_SSID"
			det_field device "$WIFI_IF"
			pct=${WIFI_SIG%\%}
			if [[ $pct =~ ^[0-9]+$ ]]; then
				# a strong signal is good: the meter shows what is missing
				meter_to m 10 "$((100 - pct))"
				local lbl
				printf -v lbl '%-9s' signal
				DL+=("${DI}${lbl}${R}${m} ${MU}${pct}%${R}")
			else
				[[ -n $WIFI_SIG ]] && det_field signal "$WIFI_SIG"
			fi
			[[ -n $WIFI_RATE ]] && det_field rate "$WIFI_RATE"
			[[ -n $WIFI_BAND ]] && det_field band "$WIFI_BAND"
			[[ -n $WIFI_RADIO ]] && det_field radio "$WIFI_RADIO"
			[[ -n $WIFI_CH ]] && det_field channel "$WIFI_CH"
		else
			dl_wrap "$DI" "No Wi-Fi connection (or no tool to read it: netsh, nmcli, iw, networksetup)."
		fi
		;;
	5 | 6)
		det_state "$SC2" "$SS"
		if ((r == 5)); then
			for ((x = 0; x < ${#RT_DST[@]} && n < 40; x++)); do
				v="${RT_GW[$x]:-link} · ${RT_IF[$x]}"
				det_field "ipv${RT_FAM[$x]}" "${RT_DST[$x]} → $v"
				n=$((n + 1))
			done
		else
			for ((x = 0; x < ${#NB_IP[@]} && n < 40; x++)); do
				det_field "${NB_ST[$x]:0:8}" "${NB_IP[$x]} · ${NB_MAC[$x]:-?}"
				n=$((n + 1))
			done
		fi
		cta_mark
		dl_cta "$SC2" "$SS" "view the whole table"
		dl_keys "v|view"
		;;
	7)
		det_state "$SC2" "$SS"
		det_field proxy "$PROXY"
		[[ -n ${NO_PROXY:-${no_proxy:-}} ]] && det_field bypass "${NO_PROXY:-${no_proxy:-}}"
		dl_wrap "$DI" "curl (HTTP checks, public IP) honours the http_proxy / https_proxy variables. O opens the env tool, where P sets them."
		dl_keys "v|view" "O|open env"
		;;
	8)
		det_state "$SC2" "$SS"
		det_field cache "${FL_LABEL:-unknown}"
		((FL_ROOT)) && det_field needs "root / an elevated shell"
		cta_mark
		dl_cta "$SC2" "$SS" "flush it"
		dl_keys "F|flush"
		;;
	9)
		det_state "$SC2" "$SS"
		if ((AUTO)); then det_field checks "every ${AUTO}s (A changes it)"; else det_field checks "only when you ask"; fi
		if ((PUBLIC)); then det_field publicip "on every scan"; else det_field publicip "only when you ask"; fi
		dl_wrap "$DI" "Offline by default: nothing leaves this machine until you run a lookup, a check or a trace."
		cta_mark
		dl_cta "$SC2" "$SS" "change"
		dl_keys "A|auto checks" "P|public ip"
		;;
	10)
		det_state "$SC2" "$SS"
		if [[ $SCHED_ST == on ]]; then
			det_field tells "${NCHAN:-nobody}"
			for x in ${R_AT[@]+"${R_AT[@]}"}; do ((x > n)) && n=$x; done
			nk_ago "$n"
			det_field "last run" "$AGO"
		fi
		dl_wrap "$DI" "Runs the checks from the system's scheduler, also while this tool is closed, keeps their history and tells a notify channel once when a check goes down or comes back."
		cta_mark
		dl_cta "$SC2" "$SS" "change"
		dl_keys "S|change"
		;;
	esac
}

det_lan() { # row
	local i=$1 s
	lan_state "$i"
	if ((i >= IX_SAVED)); then
		s=$((i - IX_SAVED))
		det_head "${WK_NAME[$s]}"
		det_state "$SC2" "$SS"
		det_field mac "${WK_MAC[$s]}"
		[[ -n ${WK_VEN[$s]:-} ]] && det_field vendor "${WK_VEN[$s]}"
		if lan_seen "$s"; then
			det_list address "$LAN_IP" " "
			det_field on "$LAN_IF"
		fi
		det_field "wake to" "${WK_BC[$s]} (UDP 9 and 7)"
		dl_wrap "$DI" "The packet reaches this network only, and the device must allow wake-on-LAN in its firmware and system. Nothing tells us whether it woke up: r shows when it answers."
		cta_mark
		dl_cta "$SC2" "$SS" "wake it"
		dl_keys "e|edit" "d|remove" "p|ping" "y|copy mac" "x|scan ports"
		return
	fi
	det_head "${NB_IP[$i]}"
	det_state "$SC2" "$SS"
	det_field mac "${NB_MAC[$i]:-unknown}"
	det_field vendor "${NB_VEN[$i]:-not in a list on this machine}"
	det_field on "${NB_IF[$i]:--}"
	dl_wrap "$DI" "From the neighbour (ARP / NDP) table: devices this machine talked to lately, not every device there is."
	cta_mark
	dl_cta "$SC2" "$SS" "save for wake-on-LAN"
	dl_keys "p|ping" "W|watch" "C|capture" "T|trace" "y|copy mac" "v|table"
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if [[ $BK != ok ]] && ((SHEET == 0 || SHEET == 4)); then
		det_missing
		return
	fi
	if ! sel_gi; then
		det_empty
		return
	fi
	case $SHEET in
	0) det_iface "$GI" ;;
	1) det_query "$GI" ;;
	2) det_check "$GI" ;;
	3) det_hop "$GI" ;;
	4) det_info "$GI" ;;
	5) det_lan "$GI" ;;
	esac
	det_trim "${1:-0}"
}

prim_label() { # -> PRIM, what Enter does for the selection
	if ! sel_gi; then
		case $SHEET in
		1) PRIM="new lookup" ;; 2) PRIM="add a check" ;; 3) PRIM="new trace" ;; 5) PRIM="save a device" ;; *) PRIM=refresh ;;
		esac
		return
	fi
	case $SHEET in
	0) PRIM="view raw" ;;
	1) PRIM="ask again" ;;
	2) PRIM="check now" ;;
	3) if [[ $TR_ST == running ]]; then PRIM="stop"; else PRIM="probe hops"; fi ;;
	4)
		case $GI in
		1) PRIM="ping gateway" ;; 2) PRIM="new lookup" ;; 3) PRIM="look up" ;;
		5 | 6) PRIM=view ;; 8) PRIM=flush ;; 9 | 10) PRIM=change ;; *) PRIM=view ;;
		esac
		;;
	5) if ((GI >= IX_SAVED)); then PRIM=wake; else PRIM="save device"; fi ;;
	esac
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("t|live" "e|settings" "C|capture" "p|ping gw" "W|watch gw" "T|trace" "y|copy" "v|raw" "B|throughput" "O|history" "F|flush dns") ;;
	1) KK=("i|new" "m|compare" "d|remove" "p|ping" "T|trace" "W|watch" "w|whois" "O|dns tool" "c|clear") ;;
	2) KK=("R|run all" "i|add" "e|edit" "t|pause" "m|mute" "S|background" "d|remove" "A|auto" "v|verbose" "c|clear") ;;
	3)
		if [[ $TR_ST == running ]]; then
			KK=("t|stop" "p|ping" "w|whois")
		else
			KK=("i|new trace" "R|probe" "M|mtu" "B|throughput" "x|scan ports" "p|ping" "W|watch" "w|whois" "d|clear")
		fi
		;;
	5) KK=("i|save" "e|edit" "d|remove" "p|ping" "W|watch" "C|capture" "x|scan ports" "y|copy mac" "v|table") ;;
	4) KK=("P|public ip" "F|flush dns" "A|auto" "S|background" "v|view" "i|lookup") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0)
		ST_C="  ${GR}●${R}${DI} up  ${R}${YE}●${R}${DI} no address  ${R}${DI}○ down${R}"
		ST_P="  ● up  ● no address  ○ down"
		;;
	1)
		ST_C="  ${GR}●${R}${DI} answered  ${R}${YE}●${R}${DI} no data / override  ${R}${RE}●${R}${DI} failed${R}"
		ST_P="  ● answered  ● no data / override  ● failed"
		;;
	2)
		ST_C="  ${GR}●${R}${DI} up  ${R}${YE}●${R}${DI} slow  ${R}${RE}●${R}${DI} down  ${R}${DI}○ paused${R}"
		ST_P="  ● up  ● slow  ● down  ○ paused"
		;;
	3)
		ST_C="  ${GR}●${R}${DI} reply  ${R}${YE}●${R}${DI} slow / loss  ${R}${DI}○ no reply${R}"
		ST_P="  ● reply  ● slow / loss  ○ no reply"
		;;
	5)
		ST_C="  ${GR}●${R}${DI} seen  ${R}${RE}●${R}${DI} no answer  ${R}${DI}○ stale / static${R}"
		ST_P="  ● seen  ● no answer  ○ stale / static"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} ok  ${R}${YE}●${R}${DI} attention  ${R}${DI}○ off${R}"
		ST_P="  ● ok  ● attention  ○ off"
		;;
	esac
}

sheet_counts() {
	local i u=0 d=0
	case $SHEET in
	0)
		for i in ${I_ORD[@]+"${I_ORD[@]}"}; do
			i_state "$i"
			[[ $SC2 == g && ${I_KIND[$i]} != lo ]] && u=$((u + 1))
		done
		CNP="${COUNT} shown  ·  ${u} up"
		;;
	1) CNP="${COUNT} lookups" ;;
	2)
		for ((i = 0; i < ${#W_KEY[@]}; i++)); do
			w_state "$i"
			case $SC2 in g) u=$((u + 1)) ;; r) d=$((d + 1)) ;; esac
		done
		CNP="${COUNT} watched  ·  ${u} up  ·  ${d} down"
		;;
	3) CNP="${COUNT} hops${TR_TGT:+  ·  $TR_ST}" ;;
	5) CNP="${COUNT} devices  ·  ${#WK_NAME[@]} saved" ;;
	*) CNP="" ;;
	esac
}

header_right2() { # cols -> H2 / H2P
	local mode=offline
	((AUTO)) && mode="auto ${AUTO}s"
	[[ $SCHED_ST == on ]] && mode+=" · cron ${EVERY}m"
	((PUBLIC)) && mode+=" · public ip"
	case $BK in
	pending)
		H2P="network …"
		H2="${DI}${H2P}${R}"
		;;
	none)
		H2P="no network data"
		H2="${RE}${H2P}${R}"
		;;
	*)
		H2P="${BKL}  ·  ${mode}"
		(($1 < 100)) && H2P=$mode
		if [[ $mode != offline ]]; then
			H2="${DI}${H2P%%"$mode"}${R}${YE}${mode}${R}"
		else
			H2="${DI}${H2P}${R}"
		fi
		;;
	esac
}

empty_msg() {
	if [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
		return
	fi
	case $SHEET in
	0) case $BK in pending) EMSG="reading the network…" ;; none) EMSG="no network data — r retries" ;; *) EMSG="no interfaces" ;; esac ;;
	1) EMSG="no lookups — i asks one" ;;
	2) EMSG="nothing watched — i adds a check" ;;
	3) if [[ $TR_ST == running ]]; then EMSG="tracing ${TR_TGT}…"; else EMSG="no trace — i starts one"; fi ;;
	5) EMSG="no neighbours — i saves a device" ;;
	*) EMSG="nothing here" ;;
	esac
}

on_return() { :; }

cmd_label() { # cmd... -> SHOWN, as the user would type it (sudo when it applies)
	local pre="" w
	case $1 in
	as_root)
		pre=${SUDO:+sudo }
		shift
		;;
	esac
	[[ $1 == nk_w ]] && shift
	case $1 in
	sc_cron_put) SHOWN="crontab: add the line  $3 $4 # $2" && return ;;
	sc_remove)
		SHOWN="crontab: remove the line ending in  # $2"
		[[ $SC_BE == schtasks ]] && SHOWN="schtasks /Delete /F /TN $2"
		return
		;;
	sc_win_put)
		SHOWN="schtasks /Create /F ${*:4} /TN $2 /TR $3"
		return
		;;
	nk_wake)
		SHOWN="wake-on-LAN: send the magic packet of $2 to $3, UDP ports 9 and 7"
		return
		;;
	nt_cap_run)
		SHOWN="${SUDO:+sudo }${NT_CAP_SHOW%%   #*} -w '$2'   #${NT_CAP_SHOW#*   #}"
		return
		;;
	esac
	set -- "${1%.exe}" "${@:2}"
	SHOWN=$pre
	for w in "$@"; do
		case $w in
		*[[:space:]\"\'\$\>\<\|\;\&]* | "") SHOWN+=\'${w//\'/\'\\\'\'}"' " ;;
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
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}6${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      the action the footer shows"
		"${B}/${R}              search this sheet"
		"${B}r${R}              re-read interfaces and routes"
		""
		"${A}interfaces${R}     ${B}t${R} live rates ${DI}·${R} ${B}C${R} capture packets ${DI}·${R} ${B}O${R} history (metrics)"
		"               ${B}e${R} address, gateway, DNS, MTU (undoes itself unless kept)"
		"${A}dns${R}            ${B}i${R} new lookup ${DI}·${R} ${B}m${R} compare resolvers ${DI}·${R} ${B}c${R} clear ${DI}·${R} ${B}O${R} dns tool"
		"${A}checks${R}         ${B}i${R} add ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}E${R} watch.conf ${DI}·${R} ${B}t${R} pause"
		"               ${B}R${R} run all ${DI}·${R} ${B}A${R} auto 30/60/300 s ${DI}·${R} ${B}v${R} verbose"
		"               ${B}m${R} mute until a time ${DI}·${R} ${B}S${R} in the background, tell a channel"
		"${A}path${R}           ${B}i${R} new trace ${DI}·${R} ${B}t${R} stop ${DI}·${R} ${B}R${R} ping every hop"
		"${A}lan${R}            ${B}Enter${R} save / wake a device ${DI}·${R} ${B}i${R} add ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}d${R} remove"
		"${A}measure${R}        ${B}M${R} path MTU ${DI}·${R} ${B}B${R} throughput ${DI}·${R} ${B}x${R} ports of one of your hosts"
		"${A}anywhere${R}       ${B}p${R} ping ${DI}·${R} ${B}T${R} trace ${DI}·${R} ${B}W${R} watch it ${DI}·${R} ${B}w${R} whois"
		"               ${B}y${R} copy ${DI}·${R} ${B}F${R} flush DNS ${DI}·${R} ${B}P${R} public IP ${DI}·${R} ${B}O${R} on Proxy: env"
		"${A}privacy${R}        offline until you ask: lookups, checks, traces"
		""
		"${B}s${R}              settings (accent, colors, layout)"
		"${B}?${R}              toggle this help"
		"${leave[@]}"
		""
		"${DI}mouse${R}          click to select · click again for Enter"
		""
	)
	help_box
}

# --- Actions ----------------------------------------------------------------
sel_host() { # -> SH (the host a ping / trace / whois / watch would use), SY (what y copies)
	SH="" SY=""
	sel_gi || return 1
	local v
	case $SHEET in
	0)
		SH=${I_GW[$GI]%% *}
		first_v4 "$GI"
		SY=$FV
		[[ -z $SY ]] && SY=${I_V6[$GI]%% *} && SY=${SY%/*}
		;;
	1)
		SH=${Q_NAME[$GI]}
		v=${Q_ANS[$GI]%%^*}
		SY=${v#* }
		[[ -z $SY ]] && SY=$SH
		;;
	2)
		v=${W_TGT[$GI]}
		case ${W_KIND[$GI]} in
		http)
			nk_url_host "$v"
			SH=$UH
			;;
		tcp)
			SH=${v%:*}
			SH=${SH#\[}
			SH=${SH%\]}
			;;
		*) SH=$v ;;
		esac
		SY=$v
		;;
	3)
		[[ ${H_IP[$GI]} != "*" ]] && SH=${H_IP[$GI]}
		SY=$SH
		;;
	4)
		case $GI in
		0) SY=$HOSTN ;;
		1) SH=$GW4 SY=$GW4 ;;
		2) SH=${DNS_SRV%% *} SY=$DNS_SRV ;;
		3) SY=${PUB4:-$PUB6} ;;
		esac
		;;
	5)
		if ((GI >= IX_SAVED)); then
			lan_seen $((GI - IX_SAVED))
			SH=${LAN_IP%% *} SY=${WK_MAC[$((GI - IX_SAVED))]}
		else
			SH=${NB_IP[$GI]} SY=${NB_MAC[$GI]}
		fi
		[[ $SH == fe80:* ]] && ((GI < IX_SAVED)) && SH+="%${NB_IF[$GI]}"
		;;
	esac
	return 0
}

do_ping() { # p
	sel_host
	if [[ -z $SH ]]; then
		toast "nothing to ping here" "$YE"
		return
	fi
	nk_valid_host "$SH" || {
		toast "not a host name or address: $SH" "$RE"
		return
	}
	term_open "Ping — $SH"
	nk_os
	case $NOS in
	win) run_read nk_w ping -n 4 "$SH" ;;
	*) run_read ping -c 4 "$SH" ;;
	esac
	if ((RC == 0)); then term_close "ping $SH: replies" "$GR"; else term_close "ping $SH: no reply" "$YE"; fi
}

do_trace() { # T : trace to the selection's host (PATH sheet shows it)
	sel_host
	[[ -n $SH ]] || {
		toast "nothing to trace here" "$YE"
		return
	}
	nk_valid_host "$SH" || {
		toast "not a host name or address: $SH" "$RE"
		return
	}
	job_free || return
	set_sheet 3
	start_trace "$SH"
	build_list
}

do_whois() { # w
	sel_host
	local h=${SH:-$SY}
	[[ -n $h ]] || {
		toast "nothing to look up here" "$YE"
		return
	}
	nk_valid_host "$h" || {
		toast "not a host name or address: $h" "$RE"
		return
	}
	command -v whois >/dev/null 2>&1 || {
		toast "whois is not installed" "$YE"
		return
	}
	term_open "whois — $h"
	page nk_w whois "$h"
	term_close
}

do_copy() { # y
	sel_host
	[[ -n $SY ]] || {
		toast "nothing to copy here" "$YE"
		return
	}
	busy_note "copying…"
	local r=0
	ut_clip "$SY" || r=1
	# The whole address is copied; the screen does not show its password.
	((SHEET == 2)) && w_names "$GI" && SY=$WT
	if ((r)); then
		toast "no clipboard tool found" "$YE"
	elif [[ $UT_CLIPW == clipboard ]]; then
		toast "✔ copied: $SY" "$GR"
	else
		toast "copied through the terminal: $SY" "$MU"
	fi
}

watch_add() { # kind target label options -> 0 added, 1 exists, 2 could not save
	local k="$1:$2"
	watch_of "$k" && return 1
	W_KIND+=("$1") W_TGT+=("$2") W_LBL+=("$3") W_OPT+=("$4") W_KEY+=("$k")
	save_watch || {
		load_watch
		return 2
	}
	load_watch
	return 0
}

do_watch() { # W : watch the selection
	local k="" t="" l="" o=""
	sel_host
	case $SHEET in
	0 | 4)
		[[ -n $SH ]] || {
			toast "no gateway here to watch" "$YE"
			return
		}
		k=ping t=$SH l="gateway"
		((SHEET == 0)) && l="gateway (${I_NAME[$GI]})"
		;;
	1)
		k=dns t=${Q_NAME[$GI]} l="${Q_TYPE[$GI]} ${Q_NAME[$GI]}"
		o="type=${Q_TYPE[$GI]}"
		[[ -n ${Q_SRV[$GI]} ]] && o+=";server=${Q_SRV[$GI]}"
		;;
	3)
		[[ -n $SH ]] || {
			toast "this hop does not answer — nothing to watch" "$YE"
			return
		}
		k=ping t=$SH l="hop ${H_N[$GI]} to $TR_TGT"
		;;
	5)
		[[ -n $SH ]] || {
			toast "its address is not known: it was not seen" "$YE"
			return
		}
		k=ping t=$SH
		((GI >= IX_SAVED)) && l=${WK_NAME[$((GI - IX_SAVED))]}
		;;
	*)
		not_here W "already a check — e edits it"
		return
		;;
	esac
	watch_add "$k" "$t" "$l" "$o"
	case $? in
	0) toast "✔ watching $t — CHECKS sheet, Enter checks it" "$GR" ;;
	1) toast "$t is already watched" "$YE" ;;
	*) toast "$W_ERR" "$RE" ;;
	esac
}

do_raw() { # v
	sel_gi || {
		toast "nothing selected" "$YE"
		return
	}
	nk_os
	case $SHEET in
	0)
		term_open "Interface — ${I_NAME[$GI]}"
		case $NOS in
		win) page nk_w ipconfig /all ;;
		mac) page ifconfig "${I_NAME[$GI]}" ;;
		*) if command -v ip >/dev/null 2>&1; then page ip -s addr show dev "${I_NAME[$GI]}"; else page ifconfig "${I_NAME[$GI]}"; fi ;;
		esac
		term_close
		;;
	1) raw_dns "${Q_NAME[$GI]}" "${Q_TYPE[$GI]}" "${Q_SRV[$GI]}" ;;
	2) raw_check "$GI" ;;
	3)
		term_open "Trace — $TR_TGT"
		page print_hops
		term_close
		;;
	5)
		term_open "Neighbours (ARP / NDP)"
		page print_neigh
		term_close
		;;
	4)
		case $GI in
		5)
			term_open "Routes"
			page print_routes
			term_close
			;;
		6)
			term_open "Neighbours (ARP / NDP)"
			page print_neigh
			term_close
			;;
		2)
			term_open "DNS resolvers"
			case $NOS in
			win) page nk_w ipconfig /all ;;
			mac) page scutil --dns ;;
			*) page cat /etc/resolv.conf ;;
			esac
			term_close
			;;
		7)
			term_open "Proxy"
			if [[ $NOS == win ]]; then run_read nk_w netsh winhttp show proxy; fi
			nk_proxy_mask "${http_proxy:-${HTTP_PROXY:-}}"
			printf '  http_proxy=%s\n' "$UM"
			nk_proxy_mask "${https_proxy:-${HTTPS_PROXY:-}}"
			printf '  https_proxy=%s\n  no_proxy=%s\n' "$UM" "${no_proxy:-${NO_PROXY:-}}"
			term_close
			;;
		*)
			term_open "${INFO_ROWS[$GI]}"
			case $NOS in win) run_read nk_w ipconfig ;; mac) run_read ifconfig ;; *) run_read ip -br addr 2>/dev/null || run_read ifconfig ;; esac
			term_close
			;;
		esac
		;;
	esac
}

raw_dns() { # name type server : the lookup's own output, in the open terminal
	local n=$1 t=$2 s=$3
	local -a c
	term_open "DNS — $t $n${s:+ @$s}"
	if command -v dig >/dev/null 2>&1; then
		c=(dig -t "$t" "$n")
		[[ -n $s ]] && c+=("@$s")
	else
		c=(nslookup "-type=$t" "$n")
		[[ -n $s ]] && c+=("$s")
	fi
	run_read nk_w "${c[@]}"
	term_close
}

nk_raw_http() { # curl... : with CFG on stdin, its output masked
	printf '%s' "$CFG" | nk_w "$@" -K - 2>&1 | nk_curl_mask
	return "${PIPESTATUS[1]}"
}

raw_check() { # index : run the check verbosely in the open terminal
	local i=$1 t=${W_TGT[$1]} o=${W_OPT[$1]} h p nul=/dev/null
	local -a c
	w_names "$i"
	case ${W_KIND[$i]} in
	http)
		nk_opt "$o" timeout 10
		nk_os
		[[ $NOS == win ]] && nul=NUL
		c=(curl -q -sS -v -o "$nul" --max-time "$OV")
		nk_opt "$o" follow 1
		[[ $OV != 0 ]] && c+=(-L --max-redirs 10)
		nk_opt "$o" insecure 0
		[[ $OV == 1 ]] && c+=(-k)
		nk_curl_cfg "$t"
		term_open "HTTP — $WT"
		SHOWN_AS="${c[*]} $WT"
		run_read nk_raw_http "${c[@]}"
		term_close
		;;
	ping)
		term_open "Ping — $t"
		nk_os
		if [[ $NOS == win ]]; then run_read nk_w ping -n 4 "$t"; else run_read ping -c 4 "$t"; fi
		term_close
		;;
	tcp)
		h=${t%:*}
		p=${t##*:}
		h=${h#\[}
		h=${h%\]}
		term_open "TCP — $t"
		if declare -F pt_tcp_probe >/dev/null; then
			printf '  connecting to %s port %s (%ss)…\n' "$h" "$p" "$TO"
			pt_tcp_probe "$h" "$p" "$TO"
			printf '  %s%s\n' "$PT_PR" "${PT_MS:+ in $PT_MS ms}"
		else
			printf '  needs lib/ports.sh from the toolbox\n'
		fi
		term_close
		;;
	dns)
		nk_opt "$o" type A
		local ty=$OV
		nk_opt "$o" server ""
		raw_dns "$t" "$ty" "$OV"
		;;
	esac
}

print_routes() {
	local x
	printf '%-44s %-28s %-26s %-7s %s\n' DESTINATION GATEWAY INTERFACE METRIC FAMILY
	for ((x = 0; x < ${#RT_DST[@]}; x++)); do
		printf '%-44s %-28s %-26s %-7s ipv%s\n' "${RT_DST[$x]}" "${RT_GW[$x]:-on-link}" "${RT_IF[$x]}" "${RT_MET[$x]:--}" "${RT_FAM[$x]}"
	done
}

print_neigh() {
	local x
	printf '%-40s %-18s %-16s %-11s %s\n' ADDRESS MAC INTERFACE STATE VENDOR
	for ((x = 0; x < ${#NB_IP[@]}; x++)); do
		printf '%-40s %-18s %-16s %-11s %s\n' "${NB_IP[$x]}" "${NB_MAC[$x]:--}" "${NB_IF[$x]:--}" "${NB_ST[$x]:--}" "${NB_VEN[$x]:--}"
	done
}

print_hops() {
	local x
	printf 'trace to %s %s via %s — %s\n\n' "$TR_TGT" "${TR_IP:+($TR_IP)}" "${TR_TOOL:-?}" "$TR_ST"
	printf '%-4s %-40s %-9s %s\n' HOP ADDRESS RTT PROBE
	for ((x = 0; x < ${#H_N[@]}; x++)); do
		local rt="-" pr="-"
		[[ ${H_MS[$x]} =~ ^[0-9]+$ ]] && rt="${H_MS[$x]} ms"
		[[ -n ${H_RECV[$x]} ]] && pr="${H_RECV[$x]}/${H_SENT[$x]} avg ${H_AVG[$x]:--} ms"
		printf '%-4s %-40s %-9s %s\n' "${H_N[$x]}" "${H_IP[$x]}" "$rt" "$pr"
	done
}

do_flush() { # F
	term_open "Flush the DNS cache"
	if [[ ${FL_LABEL:-none} == none ]]; then
		printf '  No DNS cache found on this machine (no systemd-resolved, nscd, dnsmasq;\n'
		printf '  lookups go straight to the resolvers). Nothing to flush.\n'
		term_close "no DNS cache to flush"
		return
	fi
	nk_os
	if [[ $NOS == win ]] && ! nt_is_admin; then
		printf '  %sipconfig /flushdns needs an elevated shell.%s\n' "$YE" "$R"
		printf '  Start Git Bash with "Run as administrator", then press F again.\n'
		term_close "flush needs an elevated shell" "$YE"
		return
	fi
	printf '  cache: %s\n\n' "$FL_LABEL"
	if ! confirm_yes "  Flush it now? [y/N] "; then
		term_close "flush cancelled"
		return
	fi
	local cmd ok=1
	local -a c
	for cmd in ${FL_CMDS[@]+"${FL_CMDS[@]}"}; do
		read -r -a c <<<"$cmd"
		if ((FL_ROOT)) && [[ $NOS != win ]]; then
			run_shown as_root "${c[@]}" || ok=0
		else
			run_shown nk_w "${c[@]}" || ok=0
		fi
	done
	if ((ok)); then term_close "✔ DNS cache flushed ($FL_LABEL)" "$GR"; else term_close "✖ flush failed" "$RE"; fi
}

do_public() { # P
	job_free || return
	if ((PUBLIC)); then
		start_public
		return
	fi
	local a
	term_open "Public IP address"
	printf '  This asks an outside service what address your traffic comes from:\n'
	printf '    IPv4  %s\n    IPv6  %s\n\n' "$IP4_URL" "$IP6_URL"
	printf '  %sThe services see your address; nothing else is sent.%s\n\n' "$DI" "$R"
	ask a "  Look it up now? [y]es once, [a]lways (on every scan), [N]o "
	case $a in
	[yY]*) term_close "" && start_public ;;
	[aA]*)
		conf_set PUBLIC 1
		term_close "public IP lookup on (P/INFO turns it off)" "$YE"
		start_public
		;;
	*) term_close "public IP not looked up" ;;
	esac
}

do_privacy() { # Enter on INFO "Outside traffic"
	local a
	term_open "Outside traffic"
	printf '  auto-checks     %s\n' "$( ((AUTO)) && printf 'every %ss' "$AUTO" || printf 'off')"
	printf '  background      %s\n' "$([[ $SCHED_ST == on ]] && printf 'every %s min, also while this tool is closed (S)' "$EVERY" || printf 'off')"
	printf '  public IP       %s\n\n' "$( ((PUBLIC)) && printf 'looked up on every scan' || printf 'only when you ask (P)')"
	printf '  Lookups, checks and traces always run when you ask for them.\n\n'
	ask a "  [o]ffline (auto-checks and public IP off), [p]ublic IP on every scan, Enter keeps "
	case $a in
	[oO]*)
		conf_set AUTO 0 PUBLIC 0
		term_close "offline mode: nothing runs on its own" "$GR"
		;;
	[pP]*)
		conf_set PUBLIC 1
		term_close "public IP lookup on every scan" "$YE"
		;;
	*) term_close ;;
	esac
}

SC_TAG=cli-toolbox-net-checks
sched_put() { # minutes (0 = remove) channel : 1 when the scheduler did not take it
	local m=$1 ch=$2 e
	local -a a=("$SCRIPT_DIR/${SELF##*/}" --check --quiet)
	if ((m == 0)); then
		run_shown sc_remove "$SC_TAG" || return 1
	else
		[[ -n $ch ]] && a+=(--notify "$ch")
		e="*/$m * * * *"
		((m == 60)) && e="0 * * * *"
		sc_backend
		sc_cmd "${a[@]}"
		case $SC_BE in
		crontab) run_shown sc_cron_put "$SC_TAG" "$e" "$SC_CRON >/dev/null 2>&1" || return 1 ;;
		schtasks)
			if ((${#SC_WIN} > 255)) || ! sc_win_sched "$e"; then
				say "the command is too long for Task Scheduler"
				return 1
			fi
			run_shown sc_win_put "$SC_TAG" "$SC_WIN" "${SC_WARGS[@]}" || return 1
			;;
		*) return 1 ;;
		esac
	fi
	[[ -z $GATE ]] || return 0
	SCHED_ST=on
	((m)) || SCHED_ST=off
	conf_set EVERY "$m" NCHAN "$ch"
}

sched_ok() { # -> 1 + W_ERR when nothing can be scheduled here
	W_ERR=""
	if ! declare -F sc_cmd >/dev/null; then
		W_ERR="needs lib/sched.sh from the toolbox"
	elif [[ -n ${NET_WATCH:-}${NET_CONF:-}${NET_STATE:-} ]]; then
		W_ERR="NET_WATCH, NET_CONF or NET_STATE is set: a scheduled run would not see them"
	else
		sc_backend
		[[ $SC_BE == none ]] && W_ERR="no scheduler here (crontab or schtasks)"
	fi
	[[ -z $W_ERR ]]
}

do_sched() { # S : run the checks without the tool, and tell a channel
	local ev=off ch=none names="" i n=0
	if ! sched_ok; then
		toast "$W_ERR" "$YE"
		return
	fi
	nk_channels || names="" # the reason is said below
	for i in ${NT_NAME[@]+"${NT_NAME[@]}"}; do names+="|$i"; done
	for ((i = 0; i < ${#W_KEY[@]}; i++)); do
		nk_opt "${W_OPT[$i]}" paused 0
		[[ $OV == 1 ]] || n=$((n + 1))
	done
	term_open "Check in the background"
	load_conf # net schedule may have changed it meanwhile
	sc_state "$SC_TAG"
	SCHED_ST=$SC_ST
	[[ $SCHED_ST == on && $EVERY != 0 ]] && ev="$EVERY min"
	[[ -n $NCHAN && "$names|" == *"|$NCHAN|"* ]] && ch=$NCHAN
	form_new
	form_add ev run pick "$ev" "" "off|1 min|2 min|5 min|10 min|15 min|20 min|30 min|60 min"
	form_add ch tell pick "$ch" "when a check goes down or comes back" "none$names"
	sc_where "$SC_TAG"
	form_note "Runs \"net --check\" from $SC_WHERE, also while this tool is closed: each run contacts the $n watched target(s) that are not paused."
	if [[ -n ${NT_ERR:-} ]]; then
		form_note "No channel: $NT_ERR"
	elif [[ -z $names ]]; then
		form_note "No channel yet: ./cli.sh notify add makes one."
	fi
	form_run Save || {
		term_close "schedule unchanged"
		return
	}
	[[ $ch == none ]] && ch=""
	ev=${ev% min}
	[[ $ev == off ]] && ev=0
	if ((ev == 0)) && [[ $SCHED_ST != on ]]; then
		term_close "nothing is scheduled"
		return
	fi
	if ! sched_put "$ev" "$ch"; then
		term_close "the schedule was not changed" "$RE"
	elif ((ev)); then
		term_close "checks run every $ev min${ch:+ and tell $ch}" "$GR"
	else
		term_close "the background check is removed" "$GR"
	fi
	build_list
}

do_auto() { # A
	case $AUTO in 0) set -- 30 ;; 30) set -- 60 ;; 60) set -- 300 ;; *) set -- 0 ;; esac
	conf_set AUTO "$1"
	build_list
	if ((AUTO)); then
		LAST_AUTO=$((SECONDS - AUTO))
		toast "auto-checks every ${AUTO}s (contacts every watched target)" "$YE"
	else
		toast "auto-checks off — checks run only when you ask" "$GR"
	fi
}

dns_type_ok() { # text -> DT (canonical type) or 1
	local t
	DT=""
	shopt -s nocasematch
	for t in $DNS_TYPES; do
		[[ $1 == "$t" ]] && DT=$t
	done
	shopt -u nocasematch
	[[ -n $DT ]]
}

do_new() { # i
	case $SHEET in
	1) new_lookup ;;
	2) check_form -1 ;;
	3) new_trace ;;
	4) if sel_gi && ((GI == 2)); then new_lookup; else not_here i "i adds on DNS, CHECKS, PATH and LAN"; fi ;;
	5) lan_form -1 ;;
	*) not_here i "i adds on DNS, CHECKS, PATH and LAN" ;;
	esac
}

lookup_check() { # form check -> n, s, DT
	nk_trim n "$n"
	nk_trim s "$s"
	nk_valid_host "$n" || {
		form_bad n "a host name or address"
		return 1
	}
	if [[ $t != automatic ]]; then
		dns_type_ok "$t"
	elif nk_is_ip "$n"; then
		DT=PTR
	else
		DT=A
	fi
	[[ -z $s ]] || nk_valid_host "$s" || {
		form_bad s "a resolver address"
		return 1
	}
}

new_lookup() {
	job_free || return
	local n t s c
	term_open "New DNS lookup"
	form_new
	form_add n "name or address" text
	form_add t "record type" pick automatic "automatic: A for a name, PTR for an address" "automatic|${DNS_TYPES// /|}"
	form_add s resolver text "" "empty = the system's"
	form_add c compare yn n "with $RESOLVERS too"
	form_run "Look up" lookup_check || {
		term_close "lookup cancelled"
		return
	}
	TERM_NOWAIT=1
	term_close ""
	set_sheet 1
	if [[ $c == y ]]; then start_dns "$n" "$DT" "$s" compare; else start_dns "$n" "$DT" "$s"; fi
}

new_trace() {
	job_free || return
	local t d=${TR_TGT:-${GW4:-}}
	term_open "New trace"
	printf '  %sEvery router on the way, hop by hop (30 at most). Empty cancels.%s\n\n' "$DI" "$R"
	ask t "  host or address " "$d"
	nk_trim t "$t"
	if [[ -z $t ]]; then
		term_close "trace cancelled"
		return
	fi
	nk_valid_host "$t" || {
		term_close "not a host name or address: $t" "$YE"
		return
	}
	term_close ""
	set_sheet 3
	start_trace "$t"
	build_list
}

WK_KEYS="expect contains method header follow insecure cert type server count slow timeout"
wk_keys() { # kind -> WKK, the options it takes
	case $1 in
	http) WKK="expect contains slow timeout follow method header insecure cert" ;;
	ping) WKK="count slow timeout" ;;
	tcp) WKK="expect slow timeout" ;;
	*) WKK="type server expect slow" ;;
	esac
}

check_live() { # form hook: the options of this kind
	local x
	wk_keys "$k"
	for x in $WK_KEYS; do form_off "o_$x" 1; done
	FORM_NOTES=()
	case $k in
	http) form_note "Target: a URL; https:// is added when missing." ;;
	ping) form_note "Target: a host name or address." ;;
	tcp) form_note "Target: host:port." ;;
	*) form_note "Target: the name to look up." ;;
	esac
	[[ $more == y ]] || return 0
	for x in $WKK; do form_off "o_$x" 0; done
	case $k in
	http) form_note "expect: status codes, 200,3xx" ;;
	tcp) form_note "expect: open or closed" ;;
	dns) form_note "expect: text the answer must hold" ;;
	esac
}

check_check() { # form check -> v (the target), l, newo (the options)
	local x c
	nk_trim v "$v"
	[[ $k == http && -n $v && $v != http://* && $v != https://* ]] && v="https://$v"
	[[ -n $v ]] && watch_valid "$k" "$v" || {
		form_bad v "\"$v\" is not a valid $k target"
		return 1
	}
	if [[ "$k:$v" != "$curkey" ]] && watch_tgt "$k" "$v"; then
		form_bad v "already watched"
		return 1
	fi
	newo=""
	wk_keys "$k"
	for x in $WKK; do
		c="o_$x"
		c=${!c}
		nk_trim c "$c"
		c=${c//|/!}
		c=${c//;/,}
		case $x in follow | insecure) case $c in yes) c=1 ;; no) c=0 ;; *) c="" ;; esac ;; esac
		[[ -n $c && $c != default ]] || continue
		case $x in
		slow | timeout | count | cert)
			[[ $c =~ ^[0-9]+$ ]] || {
				form_bad "o_$x" "$x must be a number"
				return 1
			}
			;;
		type)
			dns_type_ok "$c" || {
				form_bad o_type "one of: $DNS_TYPES"
				return 1
			}
			c=$DT
			;;
		server)
			nk_valid_host "$c" || {
				form_bad o_server "not a host name or address"
				return 1
			}
			;;
		esac
		newo+="${newo:+;}$x=$c"
	done
	return 0
}

check_form() { # index (-1 = new) : add or edit a watched target in the open terminal
	local i=$1 k=http v="" l="" o="" a x curkey="" newo="" more=n
	local o_expect o_contains o_method o_header o_follow o_insecure o_cert o_type o_server o_count o_slow o_timeout
	if ((i >= 0)); then
		k=${W_KIND[$i]} v=${W_TGT[$i]} l=${W_LBL[$i]} o=${W_OPT[$i]} curkey="${W_KIND[$i]}:${W_TGT[$i]}"
		nk_opt_set "$o" paused ""
		nk_opt_set "$NEWO" mute ""
		[[ -n $NEWO ]] && more=y
		w_names "$i"
		term_open "Edit check — $WN"
	else
		term_open "New check"
	fi
	form_new
	((i < 0)) && form_add k kind pick http "" "http|ping|tcp|dns"
	form_add v target text "$v"
	form_add l label text "$l" "optional"
	form_add more "more options" yn "$more"
	for x in $WK_KEYS; do
		nk_opt "$o" "$x" ""
		case $x in
		expect) form_add o_expect expect text "$OV" "empty = the default" ;;
		contains) form_add o_contains "page contains" text "$OV" ;;
		method) form_add o_method method text "$OV" "GET, HEAD or POST; empty = the default" ;;
		header) form_add o_header header text "$OV" "Name: value" ;;
		follow | insecure)
			case $OV in 1) OV=yes ;; 0) OV=no ;; *) OV=default ;; esac
			if [[ $x == follow ]]; then
				form_add o_follow "follow redirects" pick "$OV" "" "default|yes|no"
			else
				form_add o_insecure "skip TLS check" pick "$OV" "accept any certificate" "default|yes|no"
			fi
			;;
		cert) form_add o_cert "certificate days" text "$OV" "warn when fewer days are left" ;;
		type) form_add o_type "record type" text "$OV" "$DNS_TYPES" ;;
		server) form_add o_server resolver text "$OV" "empty = the system's" ;;
		count) form_add o_count count text "$OV" "packets per check" ;;
		slow) form_add o_slow "slow above (ms)" text "$OV" ;;
		timeout) form_add o_timeout timeout text "$OV" "seconds" ;;
		esac
	done
	form_run Save check_check check_live || {
		term_close "check cancelled"
		return
	}
	l=${l//|/!}
	nk_opt "$o" paused 0
	[[ $OV == 1 ]] && newo+="${newo:+;}paused=1"
	nk_opt "$o" mute ""
	[[ -n $OV ]] && newo+="${newo:+;}mute=$OV"
	if ((i >= 0)); then
		W_KIND[i]=$k W_TGT[i]=$v W_LBL[i]=$l W_OPT[i]=$newo W_KEY[i]="$k:$v"
	else
		W_KIND+=("$k") W_TGT+=("$v") W_LBL+=("$l") W_OPT+=("$newo") W_KEY+=("$k:$v")
	fi
	if ! save_watch; then
		load_watch
		term_close "$W_ERR" "$RE"
		return
	fi
	load_watch
	watch_tgt "$k" "$v" || {
		term_close "saved, but not found in $WATCH_FILE" "$YE"
		build_list
		return
	}
	i=$WI
	w_names "$i"
	w_opts "$i"
	printf '\n  %s|%s|%s|%s\n' "$k" "$WT" "${l:+$WN}" "$WO"
	ask a "  Check it now? [Y/n] "
	term_close "✔ saved $WN" "$GR"
	build_list
	restore_sel "${W_KEY[$i]}"
	if [[ $a != [nN]* ]] && job_free; then start_checks "${W_KEY[$i]}" "$i"; fi
}

do_edit() { # e
	if ((SHEET == 0)); then
		do_iface
		return
	fi
	if ((SHEET == 5)); then
		sel_gi && ((GI >= IX_SAVED)) && lan_form $((GI - IX_SAVED)) || not_here e "only a saved device can be edited"
		return
	fi
	((SHEET == 2)) || {
		not_here e "e edits an interface, a check (CHECKS) or a saved device (LAN)"
		return
	}
	sel_gi || return
	check_form "$GI"
}

do_edit_file() { # E : watch.conf in the editor
	((SHEET == 2)) || {
		not_here E "E edits watch.conf (CHECKS sheet)"
		return
	}
	gate "edit $WATCH_FILE" || return
	watch_shut && [[ ! -s $WATCH_FILE ]] && printf '%s\n' "$WATCH_HEAD" >"$WATCH_FILE"
	term_open "Edit — ${WATCH_FILE##*/}"
	edit_file "$WATCH_FILE"
	load_watch
	if ((WATCH_BAD)); then
		term_close "$WATCH_BAD line(s) did not parse — they are skipped" "$YE"
	else
		term_close "✔ ${#W_KEY[@]} check(s) loaded" "$GR"
	fi
	build_list
}

do_remove() { # d
	case $SHEET in
	1)
		sel_gi || return
		local n="${Q_TYPE[$GI]} ${Q_NAME[$GI]}"
		dns_drop "$GI"
		save_state
		build_list
		toast "removed the lookup $n" "$MU"
		;;
	2)
		sel_gi || return
		local i=$GI n x
		w_names "$i"
		w_opts "$i"
		n=$WN
		term_open "Remove check — $n"
		printf '  %s|%s|%s|%s\n\n' "${W_KIND[$i]}" "$WT" "${W_LBL[$i]:+$n}" "$WO"
		if ! confirm_yes "  Remove it (and its history)? [y/N] "; then
			term_close "kept $n"
			return
		fi
		local -a k2=() t2=() l2=() o2=() y2=()
		for ((x = 0; x < ${#W_KEY[@]}; x++)); do
			((x == i)) && continue
			k2+=("${W_KIND[$x]}") t2+=("${W_TGT[$x]}") l2+=("${W_LBL[$x]}") o2+=("${W_OPT[$x]}") y2+=("${W_KEY[$x]}")
		done
		W_KIND=(${k2[@]+"${k2[@]}"}) W_TGT=(${t2[@]+"${t2[@]}"}) W_LBL=(${l2[@]+"${l2[@]}"})
		W_OPT=(${o2[@]+"${o2[@]}"}) W_KEY=(${y2[@]+"${y2[@]}"})
		if save_watch; then
			load_watch
			save_state
			term_close "removed $n" "$GR"
		else
			load_watch
			term_close "$W_ERR" "$RE"
		fi
		build_list
		;;
	3)
		[[ $TR_ST == running ]] && {
			toast "t stops the running trace first" "$YE"
			return
		}
		TR_TGT="" TR_IP="" TR_ST="" TR_TOOL="" TR_MSG=""
		H_N=() H_IP=() H_MS=() H_SENT=() H_RECV=() H_AVG=() H_HIST=()
		build_list
		toast "trace cleared" "$MU"
		;;
	5)
		if ! sel_gi || ((GI < IX_SAVED)); then
			not_here d "only a saved device can be removed"
			return
		fi
		lan_drop $((GI - IX_SAVED))
		;;
	*) not_here d "d removes lookups, checks, traces and saved devices" ;;
	esac
}

do_clear() { # c
	case $SHEET in
	1)
		((${#Q_NAME[@]})) || return
		term_open "Clear DNS lookups"
		if confirm_yes "  Forget all ${#Q_NAME[@]} lookup(s)? [y/N] "; then
			Q_NAME=() Q_TYPE=() Q_SRV=() Q_USED=() Q_ST=() Q_ANS=() Q_TTL=() Q_MS=()
			Q_AT=() Q_TOOL=() Q_SYS=() Q_CMP=() Q_ERR=()
			save_state
			term_close "lookups cleared" "$GR"
		else
			term_close "kept the lookups"
		fi
		build_list
		;;
	2)
		sel_gi || return
		state_open
		if res_of "${W_KEY[$GI]}"; then
			R_HIST[RI]="" R_RES[RI]="" R_MS[RI]="" R_MSG[RI]="" R_AT[RI]=0 R_INFO[RI]=""
			local x
			local -a a1=() a2=() a3=() a4=() a5=() a6=() a7=()
			for ((x = 0; x < ${#R_KEY[@]}; x++)); do
				((x == RI)) && continue
				a1+=("${R_KEY[$x]}") a2+=("${R_RES[$x]}") a3+=("${R_MS[$x]}") a4+=("${R_MSG[$x]}")
				a5+=("${R_AT[$x]}") a6+=("${R_HIST[$x]}") a7+=("${R_INFO[$x]}")
			done
			R_KEY=(${a1[@]+"${a1[@]}"}) R_RES=(${a2[@]+"${a2[@]}"}) R_MS=(${a3[@]+"${a3[@]}"}) R_MSG=(${a4[@]+"${a4[@]}"})
			R_AT=(${a5[@]+"${a5[@]}"}) R_HIST=(${a6[@]+"${a6[@]}"}) R_INFO=(${a7[@]+"${a7[@]}"})
		fi
		save_state
		build_list
		w_names "$GI"
		toast "history cleared for $WN" "$MU"
		;;
	*) not_here c "c clears lookups (DNS) or a check's history (CHECKS)" ;;
	esac
}

do_toggle() { # t
	case $SHEET in
	2)
		sel_gi || return
		local n p
		w_names "$GI"
		n=$WN
		nk_opt "${W_OPT[$GI]}" paused 0
		p=$OV
		if [[ $p == 1 ]]; then nk_opt_set "${W_OPT[$GI]}" paused ""; else nk_opt_set "${W_OPT[$GI]}" paused 1; fi
		W_OPT[GI]=$NEWO
		if save_watch; then
			load_watch
			build_list
			if [[ $p == 1 ]]; then toast "resumed $n" "$GR"; else toast "paused $n (auto-checks and R skip it)" "$MU"; fi
		else
			load_watch
			toast "$W_ERR" "$RE"
		fi
		;;
	3)
		if [[ $TR_ST == running ]]; then
			stop_trace
			build_list
			trace_toast
		else
			not_here t "no trace is running"
		fi
		;;
	0)
		RA_T=0 RA_AT=0
		conf_set NLIVE $((1 - NLIVE))
		if ((NLIVE)); then toast "live rates on: the first ones in a few seconds" "$GR"; else toast "live rates off" "$MU"; fi
		;;
	*) not_here t "t pauses a check (CHECKS), stops a trace (PATH) or shows live rates (INTERFACES)" ;;
	esac
}

do_run_all() { # R
	case $SHEET in
	2)
		job_free || return
		local i
		local -a ix=()
		for ((i = 0; i < ${#W_KEY[@]}; i++)); do
			nk_opt "${W_OPT[$i]}" paused 0
			[[ $OV == 1 ]] || ix+=("$i")
		done
		((${#ix[@]})) || {
			toast "nothing to check — i adds a target" "$YE"
			return
		}
		AUTO_RUN=0
		start_checks "" "${ix[@]}"
		;;
	3)
		job_free || return
		start_hops
		;;
	*) not_here R "R runs every check (CHECKS) or probes every hop (PATH)" ;;
	esac
}

mute_apply() { # end ("" = unmute) index... : write it into watch.conf
	local u=$1 i
	shift
	for i in "$@"; do
		nk_opt_set "${W_OPT[$i]}" mute "$u"
		W_OPT[i]=$NEWO
	done
	save_watch
	i=$?
	load_watch
	return "$i"
}

mute_check() { # form check -> MUTE
	nk_mute_end "$until" && return 0
	form_bad until "30m, 2h, 3d, 18:30, 2027-01-31 or 2027-01-31 18:30, and ahead of now"
	return 1
}

do_mute() { # m on CHECKS : mute a check until a time, or end its mute
	local i n until="" all="this one"
	local -a ix=()
	sel_gi || return
	w_names "$GI"
	n=$WN
	if nk_mute "${W_OPT[$GI]}"; then
		if mute_apply "" "$GI"; then toast "$n counts again" "$GR"; else toast "$W_ERR" "$RE"; fi
		build_list
		return
	fi
	term_open "Mute — $n"
	form_new
	form_add until until text "2h" "30m, 2h, 3d, 18:30, or a date and time"
	form_add all which pick "this one" "" "this one|every check"
	form_note "A muted check still runs and keeps its history, but it does not count in --check and no channel is told about it."
	if ! form_run Mute mute_check; then
		term_close "nothing muted"
		return
	fi
	ix=("$GI")
	if [[ $all == every* ]]; then
		ix=() n="every check"
		for ((i = 0; i < ${#W_KEY[@]}; i++)); do ix+=("$i"); done
	fi
	if mute_apply "$MUTE" "${ix[@]}"; then
		term_close "muted $n until $MUTE" "$GR"
	else
		term_close "$W_ERR" "$RE"
	fi
	build_list
}

do_compare() { # m
	if ((SHEET == 2)); then
		do_mute
		return
	fi
	((SHEET == 1)) || {
		not_here m "m compares resolvers (DNS) or mutes a check (CHECKS)"
		return
	}
	sel_gi || return
	job_free || return
	start_dns "${Q_NAME[$GI]}" "${Q_TYPE[$GI]}" "${Q_SRV[$GI]}" compare
}

do_jump() { # O
	local n=""
	case $SHEET in 0) n=metrics ;; 1) n=dns ;; 4) sel_gi && ((GI == 7)) && n=env ;; esac
	if [[ -z $n ]]; then
		not_here O "opens metrics (INTERFACES: traffic over days) or dns (DNS: mail records, DNSSEC), or env on the Proxy row (INFO)"
		return
	fi
	sheet_open_tool "$n" && ((! QUIT_NOW)) && start_scan "back from $n"
	return 0
}

# --- Saved devices and wake-on-LAN ----------------------------------------------------
nk_bcast() { # interface name -> BC, the broadcast address of its IPv4 network
	local x n
	BC=255.255.255.255
	declare -F nt_ip4 >/dev/null || return 0
	for ((x = 0; x < ${#I_NAME[@]}; x++)); do
		first_v4 "$x"
		[[ -n $FV ]] && [[ ${I_NAME[$x]} == "$1" || $FV == "$1" ]] && nt_ip4 "$FV" || continue
		n=${I_V4[$x]%% *}
		n=${n#*/}
		[[ $n =~ ^[0-9]{1,2}$ ]] && ((n > 0 && n < 31)) || return 0
		n=$((I4 | ((1 << (32 - n)) - 1)))
		BC="$((n >> 24 & 255)).$((n >> 16 & 255)).$((n >> 8 & 255)).$((n & 255))"
		return 0
	done
}

lan_check() { # form check -> MAC
	local i
	nk_trim name "$name"
	nk_trim mac "$mac"
	nk_trim bc "$bc"
	if ! nk_mac "$mac"; then
		form_bad mac "six pairs of hex digits, like 00:11:22:aa:bb:cc"
	elif ! wake_ok x "$mac" 0.0.0.0; then
		form_bad mac "that is a group address, not one device"
	elif ! wake_ok "$name" "$mac" 0.0.0.0; then
		form_bad name "letters, digits, space . _ -, at most 40"
	elif ! { nt_ip4 "$bc" && wake_ok "$name" "$mac" "$bc"; }; then
		form_bad bc "an IPv4 address; 255.255.255.255 when in doubt"
	else
		for ((i = 0; i < ${#WK_NAME[@]}; i++)); do
			((i == idx)) && continue
			[[ ${WK_NAME[$i]} == "$name" ]] && form_bad name "this name is taken" && return 1
			[[ ${WK_MAC[$i]} == "$MAC" ]] && form_bad mac "already saved as ${WK_NAME[$i]}" && return 1
		done
		return 0
	fi
	return 1
}

lan_form() { # saved index (-1 = new) [neighbour it comes from]
	local idx=$1 name="" mac="" bc
	if ((idx >= 0)); then
		name=${WK_NAME[$idx]} mac=${WK_MAC[$idx]} bc=${WK_BC[$idx]}
		term_open "Edit device — $name"
	else
		nk_bcast "$GW4IF"
		if [[ -n ${2:-} ]]; then
			mac=${NB_MAC[$2]}
			nk_bcast "${NB_IF[$2]}"
		fi
		bc=$BC
		term_open "Save a device"
	fi
	form_new
	form_add name name text "$name"
	form_add mac "MAC address" text "$mac"
	form_add bc broadcast text "$bc" "where the wake-up packet goes"
	if ! form_run Save lan_check; then
		term_close "nothing saved"
		return
	fi
	if ! gate "write $CONF_FILE"; then
		term_close "" ""
		return
	fi
	load_conf # another copy of the tool may have saved one meanwhile
	((idx >= ${#WK_NAME[@]})) && idx=-1
	if ((idx < 0)); then
		WK_NAME+=("$name") WK_MAC+=("$MAC") WK_BC+=("$bc") WK_VEN+=("")
	else
		WK_NAME[idx]=$name WK_MAC[idx]=$MAC WK_BC[idx]=$bc
	fi
	if save_conf; then term_close "✔ saved $name" "$GR"; else term_close "could not write $CONF_FILE" "$RE"; fi
	build_list
}

lan_drop() { # saved index
	local s=$1 n=${WK_NAME[$1]} x
	local -a a=() b=() c=() v=()
	term_open "Remove device — $n"
	printf '  %s  %s\n\n' "$n" "${WK_MAC[$s]}"
	if ! confirm_yes "  Forget this device? [y/N] "; then
		term_close "kept $n"
		return
	fi
	gate "write $CONF_FILE" || {
		term_close "" ""
		return
	}
	for ((x = 0; x < ${#WK_NAME[@]}; x++)); do
		((x == s)) && continue
		a+=("${WK_NAME[$x]}") b+=("${WK_MAC[$x]}") c+=("${WK_BC[$x]}") v+=("${WK_VEN[$x]:-}")
	done
	WK_NAME=(${a[@]+"${a[@]}"}) WK_MAC=(${b[@]+"${b[@]}"}) WK_BC=(${c[@]+"${c[@]}"}) WK_VEN=(${v[@]+"${v[@]}"})
	if save_conf; then term_close "removed $n" "$GR"; else term_close "could not write $CONF_FILE" "$RE"; fi
	build_list
}

# Six times ff, then the MAC 16 times. Bash cannot send it: a broadcast needs a
# socket option that /dev/udp does not set.
# shellcheck disable=SC2016 # perl and PowerShell expand these
WAKE_PL='my ($m, $to) = @ARGV; $m =~ s/://g;
socket(S, PF_INET, SOCK_DGRAM, 17) or die "$!\n"; setsockopt(S, SOL_SOCKET, SO_BROADCAST, 1) or die "$!\n";
my $d = (chr(255) x 6) . (pack("H12", $m) x 16);
for my $p (9, 7) { defined(send(S, $d, 0, sockaddr_in($p, inet_aton($to)))) or die "$!\n" }'
WAKE_PS='$ErrorActionPreference = "Stop"; $b = [byte[]](@(255) * 6)
for ($r = 0; $r -lt 16; $r++) { for ($i = 0; $i -lt 12; $i += 2) { $b += [Convert]::ToByte("@MAC@".Substring($i, 2), 16) } }
$u = New-Object Net.Sockets.UdpClient; $u.EnableBroadcast = $true
foreach ($p in 9, 7) { [void]$u.Send($b, $b.Length, "@TO@", $p) }; $u.Close()'
nk_wake() { # mac broadcast : both checked by wake_ok, so they are only hex digits and dots
	local ps=${WAKE_PS//@MAC@/${1//:/}}
	if [[ $NOS == win ]]; then
		powershell.exe -NoProfile -NonInteractive -Command "${ps//@TO@/$2}"
	elif command -v perl >/dev/null 2>&1; then
		perl -MSocket -e "$WAKE_PL" "$1" "$2"
	elif command -v ether-wake >/dev/null 2>&1; then
		as_root ether-wake -b ${GW4IF:+-i "$GW4IF"} "$1"
	elif command -v etherwake >/dev/null 2>&1; then
		as_root etherwake -b ${GW4IF:+-i "$GW4IF"} "$1"
	else
		say "needs perl, ether-wake or etherwake"
		return 127
	fi
}

do_wake() { # name mac broadcast
	nk_os
	term_open "Wake — $1"
	printf '  Sends the wake-on-LAN packet of %s to %s. If the device allows it, it starts.\n\n' "$2" "$3"
	if ! confirm_yes "  Wake $1? [y/N] "; then
		term_close "not sent"
		return
	fi
	if run_shown nk_wake "$2" "$3"; then
		term_close "✔ sent to $1: give it a minute, then r" "$GR"
	else
		term_close "the packet was not sent" "$RE"
	fi
}

# --- Packet capture (nt_cap_*, lib/net.sh) ----------------------------------------------
capture_go() { # interface file seconds packets kb "filter"
	local f=$2
	local -a fw=()
	read -r -a fw <<<"$6"
	case $f in "~/"*) f=$HOME/${f#"~/"} ;; esac
	[[ $f == /* || $f == [A-Za-z]:/* ]] || f=$PWD/$f
	CAP_FILE=$f
	if ! nt_cap_plan "$1" "$3" "$4" "$5" ${fw[@]+"${fw[@]}"}; then
		W_ERR=$NT_CAP_ERR
		return 2
	elif [[ -e $f || -L $f ]]; then
		W_ERR="$f exists already"
		return 2
	elif [[ ! -d ${f%/*}/ ]]; then
		W_ERR="no folder ${f%/*}"
		return 2
	fi
	printf '  %s\n\n  %s%s%s\n\n' "$NT_CAP_SHOW" "$YE" "$NT_CAP_NOTE" "$R"
	W_ERR="nothing was captured"
	confirm_yes "  Capture into $f? [y/N] " || return 1
	run_shown nt_cap_run "$f" as_root
	if ((RC)); then
		W_ERR=$NT_CAP_ERR
		return 1
	fi
	return 0
}

cap_check() { # form check
	local -a fw=()
	nk_trim ifc "$ifc"
	nk_trim f "$f"
	read -r -a fw <<<"$flt"
	[[ $mb =~ ^[1-9][0-9]{0,2}$ ]] || {
		form_bad mb "1 to 999"
		return 1
	}
	if ! nt_cap_plan "$ifc" "$sec" "$pk" $((mb * 1024)) ${fw[@]+"${fw[@]}"}; then
		case $NT_CAP_ERR in
		*interface*) form_bad ifc "$NT_CAP_ERR" ;;
		*time*) form_bad sec "$NT_CAP_ERR" ;;
		*packet*) form_bad pk "$NT_CAP_ERR" ;;
		*) form_bad flt "$NT_CAP_ERR" ;;
		esac
		return 1
	fi
	[[ -n $f ]] && return 0
	form_bad f "a file name"
	return 1
}

do_capture() { # C : on the selected interface, or the traffic of the selected neighbour
	local ifc=$GW4IF f="" sec=30 pk=10000 mb=10 flt="" a rc t
	if sel_gi; then
		case $SHEET in
		0) ifc=${I_NAME[$GI]} ;;
		5) ((GI < IX_SAVED)) && ifc=${NB_IF[$GI]} flt="host ${NB_IP[$GI]}" ;;
		esac
	fi
	if ! declare -F nt_cap_plan >/dev/null || ! nt_cap_plan lo 1 1 1; then
		toast "${NT_CAP_ERR:-needs lib/net.sh from the toolbox}" "$YE"
		return
	fi
	now_text t
	t=${t//[^0-9]/}
	f="~/capture-${ifc//[^A-Za-z0-9]/_}-$t.pcap"
	term_open "Capture packets"
	form_new
	form_add ifc interface text "$ifc"
	form_add flt filter text "$flt" "tcpdump's own words: port 443 and host 192.0.2.7"
	form_add sec "at most seconds" text "$sec"
	form_add pk "at most packets" text "$pk"
	form_add mb "at most MB" text "$mb"
	form_add f "into file" text "$f"
	form_note "$NT_CAP_NOTE"
	if ! form_run Capture cap_check; then
		term_close "nothing was captured"
		return
	fi
	capture_go "$ifc" "$f" "$sec" "$pk" $((mb * 1024)) "$flt"
	rc=$?
	if ((rc)); then
		term_close "$W_ERR" "$YE"
		return
	fi
	if [[ -n $GATE ]]; then
		term_close "" ""
		return
	fi
	nk_bytes "$NT_CAP_BYTES"
	a="✔ $NB in $CAP_FILE"
	GATE_READ=1
	if confirm_yes "  Look at it now? [y/N] "; then
		page "${NT_FOR_CMD[5]}" -nn -r "$CAP_FILE"
	fi
	GATE_READ=0
	term_close "$a" "$GR"
}

# --- Path MTU ------------------------------------------------------------------------------
nk_df_ping() { # host data-bytes : two pings that may not be split -> PM_R (ok | big | lost | flag), PM_HINT (the MTU a router named)
	local out l re='[Mm][Tt][Uu][ =]+([0-9]+)'
	local -a v=()
	case $NOS in
	win) out=$(nk_w ping -4 -f -l "$2" -n 2 -w 1500 "$1" 2>&1) ;;
	mac) out=$(ping -n -D -s "$2" -c 2 -t 3 "$1" 2>&1) ;;
	*)
		nk_is_ip "$1" || v=(-4)
		out=$(ping ${v[@]+"${v[@]}"} -n -M "do" -s "$2" -c 2 -W 2 "$1" 2>&1)
		;;
	esac
	PM_R=lost PM_HINT=0
	while IFS= read -r l; do
		case $l in
		*nreachable* | *"TTL expired"*) ;;
		*"time="* | *"time<"*) PM_R=ok && return ;;
		*"Frag needed"* | *"frag needed"* | *"essage too long"* | *"needs to be fragmented"* | *"acket too big"*)
			PM_R=big
			[[ $l =~ $re ]] && PM_HINT=${BASH_REMATCH[1]}
			;;
		*"nvalid option"* | *"nrecognized option"* | *"llegal option"* | *"BusyBox"*) PM_R=flag ;;
		*"not known"* | *"could not find host"* | *"bad address"* | *"cannot resolve"* | *"o address associated"*) PM_R=name ;;
		esac
	done <<<"$out"
}

nk_mtu() { # host highest : narrows it down -> PM_MTU PM_TOP (1 = not below the highest) PM_HOLE ; 1 + PM_ERR
	local h=$1 hi=$2 lo=576 hdr=28 m hint=0 big=0 lost=0 n=0 w
	[[ $h == *:* ]] && hdr=48 lo=1280
	PM_MTU="" PM_TOP=0 PM_HOLE=0 PM_ERR="" PM_STOP=0
	trap 'PM_STOP=1' INT
	while ((hi - lo > 1 || n < 2)); do
		if ((n == 0)); then
			m=$lo
		elif ((n == 1)); then
			m=$hi
		elif ((hint > lo && hint < hi)); then
			m=$hint
		else
			m=$(((lo + hi) / 2))
		fi
		n=$((n + 1))
		nk_df_ping "$h" $((m - hdr))
		((PM_STOP)) && PM_ERR=stopped && break
		case $PM_R in
		flag) PM_ERR="this ping cannot forbid splitting packets (iputils can)" ;;
		name) PM_ERR="cannot resolve $h" ;;
		esac
		[[ -z $PM_ERR ]] || break
		if [[ $PM_R == ok ]]; then
			printf '  %5s bytes  arrive\n' "$m"
			if ((n == 2)); then
				lo=$hi PM_TOP=1
				break
			fi
			lo=$m
			((m == hint)) && break # the router said so, and it holds
			continue
		fi
		if ((n == 1)); then
			PM_ERR="$h does not answer pings of $lo bytes: nothing can be measured"
			break
		fi
		if [[ $PM_R == big ]]; then
			w=""
			((PM_HINT)) && w=", the way takes $PM_HINT"
			printf '  %5s bytes  too big%s\n' "$m" "$w"
			big=1
			((PM_HINT >= lo)) && hint=$PM_HINT
			((hint == lo)) && break
		else
			printf '  %5s bytes  no answer\n' "$m"
			lost=1
		fi
		hi=$m
	done
	trap ':' INT
	[[ -z $PM_ERR ]] || return 1
	PM_MTU=$lo
	((lost && ! big)) && PM_HOLE=1
	return 0
}

do_mtu() { # M : the largest packet that reaches a host unsplit
	local h hi=1500 x mss
	sel_host
	h=$SH
	((SHEET == 3)) && h=${TR_TGT:-$SH}
	term_open "Path MTU"
	printf '  %sThe largest packet that reaches a host without being split, found with pings that\n  forbid it. Empty cancels.%s\n\n' "$DI" "$R"
	ask h "  host or address " "$h"
	nk_trim h "$h"
	if [[ -z $h ]] || ! nk_valid_host "$h"; then
		term_close "${h:+not a host name or address: $h}" "$YE"
		return
	fi
	nk_os
	if [[ $h == *:* && $NOS != linux ]]; then
		term_close "IPv6 is measured on Linux only" "$YE"
		return
	fi
	for ((x = 0; x < ${#I_NAME[@]}; x++)); do
		[[ ${I_KIND[$x]} != lo && ${I_STATE[$x]} == up && ${I_MTU[$x]} =~ ^[0-9]{3,5}$ ]] || continue
		((I_MTU[x] > hi && I_MTU[x] <= 9216)) && hi=${I_MTU[$x]}
	done
	SHOWN_AS="ping $h, 576 to $hi bytes, do not split"
	if ! run_read nk_mtu "$h" "$hi"; then
		term_close "${PM_ERR:-not measured}" "$YE"
		return
	fi
	mss=$((PM_MTU - 40))
	[[ $h == *:* ]] && mss=$((PM_MTU - 60))
	PM_HOST=$h PM_TXT="$PM_MTU bytes · TCP data $mss"
	say "$h: packets of $PM_MTU bytes arrive whole (TCP segments of $mss bytes)."
	if ((PM_HOLE)); then
		say "${YE}Bigger ones vanish and no router says why (an MTU black hole): connections can open${R}"
		say "${YE}and then hang on the first large answer. Allow ICMP \"fragmentation needed\" on the way,${R}"
		say "${YE}or lower the MTU / clamp the MSS of the tunnel.${R}"
	elif ((! PM_TOP && PM_MTU < 1500)); then
		say "Below 1500: a tunnel, VPN or PPPoE link lies on the way. The routers report it, so TCP adapts."
	fi
	term_close "path MTU to $h: $PM_MTU" "$([[ $PM_HOLE == 1 ]] && printf '%s' "$YE" || printf '%s' "$GR")"
}

# --- Throughput -------------------------------------------------------------------------------
speed_live() { # form hook
	local x
	for x in host port sec rev url; do form_off "$x" 1; done
	FORM_NOTES=()
	case $how in
	"iperf3 to"*)
		for x in host port sec rev; do form_off "$x" 0; done
		form_note "The other side must run an iperf3 server. The test fills the line for its whole time."
		;;
	"iperf3 server"*)
		for x in port sec; do form_off "$x" 0; done
		form_note "Listens on ALL addresses of this machine, without a password, and ends by itself after that time, also when this tool is closed. The firewall may have to let the port in."
		;;
	*)
		form_off url 0
		form_note "Downloads from the URL for 30 seconds at most and keeps nothing."
		;;
	esac
}

speed_check() { # form check
	case $how in
	iperf3*)
		command -v iperf3 >/dev/null 2>&1 || {
			form_bad how "iperf3 is not installed"
			return 1
		}
		if ! [[ $port =~ ^[1-9][0-9]{0,4}$ ]] || ((port > 65535)); then
			form_bad port "1 to 65535"
			return 1
		fi
		if ! [[ $sec =~ ^[1-9][0-9]{0,3}$ ]] || ((sec > 3600)) || [[ $how == "iperf3 to"* && $sec -gt 60 ]]; then
			form_bad sec "1 to 60 for a test, to 3600 for the server"
			return 1
		fi
		[[ $how == "iperf3 server"* ]] && return 0
		nk_trim host "$host"
		nk_valid_host "$host" && return 0
		form_bad host "a host name or address"
		;;
	*)
		nk_trim url "$url"
		[[ -n $url && $url != *://* ]] && url="https://$url"
		if ! command -v curl >/dev/null 2>&1; then
			form_bad how "curl is not installed"
		elif nk_valid_url "$url"; then
			return 0
		else form_bad url "an http:// or https:// address"; fi
		;;
	esac
	return 1
}

nk_serve() { # seconds port : an iperf3 server that ends by itself
	local s0=$SECONDS rc
	nt_for "$1" iperf3 -s -p "$2"
	"${NT_FOR_CMD[@]}"
	rc=$?
	((SECONDS - s0 + 1 >= $1)) && rc=0 # stopped by its clock, as planned
	return "$rc"
}

nk_mbit() { # bytes per second -> MBIT ("93.4 Mbit/s")
	MBIT="$(($1 * 8 / 1000000)).$(($1 * 8 % 1000000 / 100000)) Mbit/s"
}

nk_download() { # url : timings of one download, 30 s at most
	local out rc code dn co tl tf tt sz sp nul=/dev/null
	[[ $NOS == win ]] && nul=NUL
	# The URL goes in on stdin: in argv, every user of the machine could read it.
	out=$(printf 'url = "%s"\n' "${1//\\/\\\\}" | nk_w curl -sS -L --max-redirs 10 --proto '=http,https' --proto-redir '=http,https' -o "$nul" --max-time 30 \
		-w '%{http_code}|%{time_namelookup}|%{time_connect}|%{time_appconnect}|%{time_starttransfer}|%{time_total}|%{size_download}|%{speed_download}' -K -)
	rc=$?
	IFS='|' read -r code dn co tl tf tt sz sp <<<"$out"
	sz=${sz%%[.,]*} sp=${sp%%[.,]*}
	if ((rc != 0 && rc != 28)) || ! [[ $sz =~ ^[0-9]+$ && $sp =~ ^[0-9]+$ ]] || ((sz == 0)); then
		nk_curl_err "$rc"
		((rc)) || CE="the answer was empty"
		say "$CE${code:+ (HTTP $code)}"
		return 1
	fi
	nk_bytes "$sz"
	nk_mbit "$sp"
	SPEED="$MBIT"
	say "speed       $MBIT ($NB in ${tt}s, HTTP $code)"
	((rc == 28)) && say "            stopped after 30 s: the file is larger"
	say "name        ${dn}s"
	say "connected   ${co}s"
	[[ $tl == 0 || $tl == 0.000000 ]] || say "TLS ready   ${tl}s"
	say "first byte  ${tf}s"
}

do_speed() { # B
	local how="iperf3 to a server" host="" port=5201 sec=10 rev=n url=""
	local -a c
	sel_host
	((SHEET == 0 || SHEET == 1)) || host=$SH
	command -v iperf3 >/dev/null 2>&1 || how="download a URL"
	nk_os
	term_open "Throughput test"
	form_new
	form_add how test pick "$how" "" "iperf3 to a server|iperf3 server here|download a URL"
	form_add host server text "$host"
	form_add url URL text ""
	form_add port port text "$port"
	form_add sec seconds text "$sec"
	form_add rev "other direction" yn n "y: the server sends"
	if ! form_run Start speed_check speed_live; then
		term_close "no test was run"
		return
	fi
	case $how in
	"iperf3 to"*)
		c=(iperf3 -c "$host" -p "$port" -t "$sec" --forceflush)
		[[ $rev == y ]] && c+=(-R)
		if run_read "${c[@]}"; then term_close "tested against $host" "$GR"; else term_close "no result from $host:$port" "$YE"; fi
		;;
	"iperf3 server"*)
		say "It listens on all addresses, port $port, until Ctrl-C or for $sec seconds."
		printf '\n'
		SHOWN_AS="iperf3 -s -p $port   # for $sec s"
		if run_shown nk_serve "$sec" "$port"; then term_close "the iperf3 server has ended" "$GR"; else term_close "the iperf3 server did not run" "$RE"; fi
		;;
	*)
		SPEED=""
		nk_url_mask "$url"
		SHOWN_AS="curl $UM"
		if run_read nk_download "$url"; then term_close "$SPEED" "$GR"; else term_close "no download" "$YE"; fi
		;;
	esac
}

# --- Ports of one host (TCP connect, nothing else) ------------------------------------------------
PS_MAX=1024 # ports in one scan
PS_JOBS=32  # connections at the same time
PS_TIME=180 # seconds for the whole scan
nk_ports() { # "22,80 8000-8100" -> PORTS (sorted, once each) ; 1 + PO_ERR
	local w a b
	local -a p=() want=()
	PORTS=() PO_ERR=""
	read -r -a want <<<"${1//,/ }"
	for w in ${want[@]+"${want[@]}"}; do
		a=${w%%-*} b=${w#*-}
		if ! [[ $a =~ ^[0-9]{1,5}$ && $b =~ ^[0-9]{1,5}$ ]]; then
			PO_ERR="not a port or a range: $w"
			return 1
		fi
		a=$((10#$a)) b=$((10#$b))
		if ((a < 1 || b > 65535 || a > b)); then
			PO_ERR="not a port or a range: $w"
			return 1
		fi
		if ((b - a >= PS_MAX)); then
			PO_ERR="at most $PS_MAX ports at once"
			return 1
		fi
		for (( ; a <= b; a++)); do p[a]=1; done
	done
	PORTS=(${p[@]+"${!p[@]}"})
	if ((${#PORTS[@]} == 0)); then
		PO_ERR="at least one port"
	elif ((${#PORTS[@]} > PS_MAX)); then PO_ERR="at most $PS_MAX ports at once"; fi
	[[ -z $PO_ERR ]]
}

nk_scan() { # address seconds : tries PORTS -> PS_OPEN PS_SHUT PS_QUIET PS_LEFT
	local h=$1 to=$2 s0=$SECONDS k=0 i p r n=${#PORTS[@]}
	local -a pid
	PS_OPEN=0 PS_SHUT=0 PS_QUIET=0 PS_LEFT=0 PS_STOP=0
	nk_tmpd || return 1
	trap 'PS_STOP=1' INT
	while ((k < n && ! PS_STOP && SECONDS - s0 < PS_TIME)); do
		pid=()
		for ((i = k; i < n && i < k + PS_JOBS; i++)); do
			(
				pt_tcp_probe "$h" "${PORTS[$i]}" "$to"
				printf '%s %s\n' "$PT_PR" "${PT_MS:--}" >"$TD/${PORTS[$i]}"
			) 2>/dev/null &
			pid+=($!)
		done
		wait "${pid[@]}" # only these: the action screen has a job of its own
		((PS_STOP)) && break # this round was cut short: its answers mean nothing
		for ((; k < i; k++)); do
			p=${PORTS[$k]} r=""
			[[ -r $TD/$p ]] && read -r r _ <"$TD/$p"
			case $r in
			open)
				PS_OPEN=$((PS_OPEN + 1))
				pt_wellknown "$p"
				pt_risk "$p"
				r=""
				((PT_RK == 2)) && r="${RE}must never be reachable from outside$R"
				((PT_RK == 1)) && r="${YE}usually for the machine itself only$R"
				printf '  %5s  open  %-16s %s\n' "$p" "$PT_WK" "$r"
				;;
			timeout) PS_QUIET=$((PS_QUIET + 1)) ;;
			*) PS_SHUT=$((PS_SHUT + 1)) ;;
			esac
		done
	done
	trap ':' INT
	PS_LEFT=$((n - k))
	rm -rf -- "$TD"
	return 0
}

ports_check() { # form check
	nk_trim host "$host"
	if ! nk_valid_host "$host"; then
		form_bad host "one host name or address"
	elif ! nk_ports "$list"; then
		form_bad list "$PO_ERR"
	elif ! [[ $sec =~ ^[1-9]$ ]]; then
		form_bad sec "1 to 9"
	else return 0; fi
	return 1
}

do_ports() { # x : which TCP ports of one host accept a connection
	local host="" list="21-23 25 53 80 110 143 443 445 465 587 993 995 2375 3000 3306 3389 5432 5672 5900 6379 8000 8080 8443 9000 9200 11211 15672 27017" sec=2 a
	if ! declare -F pt_tcp_probe >/dev/null; then
		toast "needs lib/ports.sh from the toolbox" "$YE"
		return
	fi
	term_open "Ports of a host"
	form_new
	form_add host host text "" "typed each time, never taken from a list"
	form_add list ports text "$list" "80 443 8000-8100, at most $PS_MAX"
	form_add sec "seconds per port" text "$sec"
	form_note "Scan only hosts that are your own: others see it as an attack. It opens a plain TCP connection to each port and closes it; the host's log shows this machine."
	if ! form_run Scan ports_check; then
		term_close "nothing was scanned"
		return
	fi
	a=$host SHOWN_AS=""
	if ! nk_is_ip "$host"; then
		# Once, here: a name that does not resolve would read as "all closed".
		if ! nt_resolve "$host"; then
			term_close "cannot resolve $host" "$YE"
			return
		fi
		a=${NT_RES%% *}
		SHOWN_AS=" ($a)"
	fi
	SHOWN_AS="connect to ${#PORTS[@]} TCP port(s) of $host$SHOWN_AS, $PS_JOBS at a time"
	run_read nk_scan "$a" "$sec"
	say "$PS_OPEN open · $PS_SHUT closed · $PS_QUIET without an answer (a firewall drops them)"
	((PS_LEFT)) && say "${YE}$PS_LEFT port(s) were not tried: stopped, or longer than $PS_TIME s.$R"
	((PS_QUIET == ${#PORTS[@]})) && say "No port answered at all: the host may be off, or a firewall hides it."
	term_close "$host: $PS_OPEN open port(s)" "$GR"
}

# --- Settings of an interface (e on INTERFACES) -------------------------------
# A wrong value here cuts people off, so three things hold for every change:
#  - one manager is asked, the one that really runs the interface. When that is
#    unclear, or the settings hold something this code does not know, nothing is done.
#  - until "keep" only the running state changes. The new settings stand in /run
#    (netplan, networkd) or in NetworkManager's memory, where a restart drops them,
#    and the file in /etc is the old one. So the undo is the same as a restart:
#    take the copy in /run away and let the manager read its files again.
#  - the undo timer (lib/undo.sh) runs before the first command.
# macOS and Windows write their settings at once, so a restart would keep a bad
# one: there the tool only says where to change them.
NI_RUN=/run/cli-toolbox-net # root's: meta (who, what), old, new; gone after a restart
NI_IF="" NI_MGR="" NI_WHY="" NI_FILE="" NI_OVR="" NI_UUID="" NI_TEXT="" NI_NEW="" NI_MAX=65535
NI_MODE="" NI_ADDR="" NI_GW="" NI_DNS="" NI_MTU="" # as they are set now
NI_RMTU="" NI_RADDR="" NI_OTHER="" NI_CARRY=0 NI_ARGS=()

shq() { SQ=\'${1//\'/\'\\\'\'}\'; } # text -> SQ, single-quoted for sh (lib/undo.sh needs it too)

ni_no() { # why : nothing can be changed here
	NI_WHY=$1
	return 1
}

# The two files are read and written by the same program. get prints facts:
# D dhcp, A address, G gateway, N dns, M mtu, X why it is not for us. put prints
# the file with only the changed keys written again. The values come from a file
# of root or passed the form, and are put into awk with ENVIRON, not into code.
# shellcheck disable=SC2016
NI_ND_AWK='
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t\r]+$/, "", s); return s }
function x(s) { if (op == "get") print "X " s }
function is4(s) { return s ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(\/[0-9]+)?$/ }
function is6(s) { return s ~ /^[0-9A-Fa-f:.]+(\/[0-9]+)?$/ && s ~ /:.*:/ }
function fresh(   a, n, i) { # the new lines of [Network]
	if (c_mode) { if (mode == "dhcp") print "DHCP=" (v6d ? "yes" : "ipv4"); else if (v6d) print "DHCP=ipv6" }
	if (c_addr) { n = split(addr, a, " "); for (i = 1; i <= n; i++) print "Address=" a[i] }
	if (c_gw && gw != "") print "Gateway=" gw
	if (c_dns) { n = split(dns, a, " "); for (i = 1; i <= n; i++) print "DNS=" a[i] }
}
BEGIN {
	op = ENVIRON["NI_OP"]; ifc = ENVIRON["NI_IF"]
	mode = ENVIRON["N_MODE"]; addr = ENVIRON["N_ADDR"]; gw = ENVIRON["N_GW"]; dns = ENVIRON["N_DNS"]; mtu = ENVIRON["N_MTU"]
	c_mode = ENVIRON["C_MODE"]; c_addr = ENVIRON["C_ADDR"]; c_gw = ENVIRON["C_GW"]; c_dns = ENVIRON["C_DNS"]; c_mtu = ENVIRON["C_MTU"]
	v6d = ENVIRON["NI_V6D"]
}
{ l = trim($0); drop = 0 }
l ~ /^\[/ {
	sec = l
	if (l == "[Address]" || l == "[Route]" || l == "[RoutingPolicyRule]") x("it has a section " l)
	if (op == "put") {
		print
		if (l == "[Network]" && !net) fresh()
		if (l == "[Link]" && !lnk && c_mtu && mtu != "") print "MTUBytes=" mtu
	}
	if (l == "[Network]") net = 1
	if (l == "[Link]") lnk = 1
	next
}
l != "" && l !~ /^[#;]/ {
	if (l ~ /\\$/) x("a line of it goes on in the next one")
	k = l; sub(/[ \t]*=.*/, "", k)
	v = l; sub(/^[^=]*=[ \t]*/, "", v)
	if (sec == "[Match]" && k == "Name") { names++; if (v == ifc) own = 1 }
	if (sec == "[Match]" && k ~ /^(Permanent)?MACAddress$/) { macs++; if (v ~ /^[0-9A-Fa-f:.-]+$/) mac = 1 }
	if (sec == "[Network]") {
		if (k ~ /^(Address|Gateway|DNS|DHCP)$/ && v == "") x(k "= is empty")
		if (k ~ /^(Bridge|Bond|VRF)$/) x("the interface is part of " v)
		if (k == "DHCP") { d = tolower(v); drop = c_mode }
		if (k == "Address") {
			if (is4(v) && v ~ /\//) { print4("A", v); drop = c_addr }
			else if (!is6(v)) x("the address " v " is not a plain one")
		}
		if (k == "Gateway") {
			if (is4(v)) { print4("G", v); drop = c_gw }
			else if (!is6(v)) x("the gateway is " v)
		}
		if (k == "DNS") {
			n = split(v, a, /[ \t]+/)
			for (i = 1; i <= n; i++) if (is4(a[i]) || is6(a[i])) print4("N", a[i]); else x("the DNS server " a[i] " is more than an address")
			drop = c_dns
		}
	}
	if (sec == "[Link]" && k == "MTUBytes") {
		if (v ~ /^[0-9]+$/) print4("M", v); else x("the MTU is " v)
		drop = c_mtu
	}
	if (sec == "[Link]" && k == "Unmanaged" && tolower(v) ~ /^(yes|true|1|on)$/) x("it says Unmanaged")
}
op == "put" && !drop { print }
function print4(t, v) { if (op == "get") print t " " v }
END {
	if (op == "put") { if (!lnk && c_mtu && mtu != "") printf "\n[Link]\nMTUBytes=%s\n", mtu; exit }
	if (!net) x("it has no [Network] section")
	if (!((own && names == 1) || (mac && macs == 1))) x("it is for more interfaces than " ifc ": give " ifc " a file of its own first")
	if (d ~ /^(yes|true|1|on|both)$/) { print "D dhcp"; print "6 1" }
	else if (d ~ /^(ipv4|v4)$/) print "D dhcp"
	else { print "D static"; if (d ~ /^(ipv6|v6)$/) print "6 1"; else if (d !~ /^(no|false|0|off|none|)$/) x("DHCP=" d) }
}'
# YAML is read only as far as netplan files are usually written: nested blocks with
# spaces, lists on one line or one item a line. Everything else is refused, and
# netplan itself checks the result (ni_np_scan).
# shellcheck disable=SC2016
NI_NP_AWK='
function x(s) { if (op == "get" && !xs[s]++) print "X " s }
function is4(s) { return s ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(\/[0-9]+)?$/ }
function is6(s) { return s ~ /^[0-9A-Fa-f:.]+(\/[0-9]+)?$/ && s ~ /:.*:/ }
function code(s) { if (match(s, /(^|[ \t])#/)) s = substr(s, 1, RSTART - 1); sub(/[ \t\r]+$/, "", s); return s }
function ind(s) { match(s, /^ */); return RLENGTH }
function bare(s) { sub(/^[ ]+/, "", s); sub(/[ ]+$/, "", s); if (s ~ /^".*"$/ || s ~ /^\047.*\047$/) s = substr(s, 2, length(s) - 2); return s }
function keyof(s) { sub(/:( .*)?$/, "", s); return bare(s) }
function valof(s) { sub(/^[^:]*:/, "", s); return bare(s) }
function sp(n,   s) { while (n-- > 0) s = s " "; return s }
function q(s) { return s ~ /:/ ? "\"" s "\"" : s }
# The items of a list in lines a..b whose key line is a: on one line, or "- x" lines. -> IT[1..n], IL[line of each]
function list(a, b, v,   i, t, n, p, m) {
	n = 0
	if (v != "") {
		if (v !~ /^\[.*\]$/) { x("a list is written in a way this tool does not read: " v); return 0 }
		m = split(substr(v, 2, length(v) - 2), p, ",")
		for (i = 1; i <= m; i++) if (bare(p[i]) != "") { IT[++n] = bare(p[i]); IL[n] = a }
		return n
	}
	for (i = a + 1; i <= b; i++) {
		if (C[i] == "") continue
		t = C[i]; sub(/^ */, "", t)
		if (t !~ /^- /) { x("a list holds more than plain values: " t); continue }
		IT[++n] = bare(substr(t, 3)); IL[n] = i
	}
	return n
}
BEGIN {
	op = ENVIRON["NI_OP"]; ifc = ENVIRON["NI_IF"]
	mode = ENVIRON["N_MODE"]; addr = ENVIRON["N_ADDR"]; gw = ENVIRON["N_GW"]; dns = ENVIRON["N_DNS"]; mtu = ENVIRON["N_MTU"]
	c_mode = ENVIRON["C_MODE"]; c_addr = ENVIRON["C_ADDR"]; c_gw = ENVIRON["C_GW"]; c_dns = ENVIRON["C_DNS"]; c_mtu = ENVIRON["C_MTU"]
}
{ raw[NR] = $0; C[NR] = code($0) }
END {
	for (i = 1; i <= NR; i++) {
		if (C[i] == "") continue
		if (C[i] ~ /^ *\t/) x("it has tabs")
		n = ind(C[i]); t = substr(C[i], n + 1)
		if (t == "---" && !net) continue
		if (n == 0) { inty = inif = 0; if (t == "network:" && !net++) { innet = 1; continue } innet = 0; x("it is not one plain \"network:\" block"); continue }
		if (!innet) continue
		if (!n1) n1 = n
		if (n <= n1) { inif = 0; ty = keyof(t); inty = (t ~ /:$/); n2 = 0; if (!inty && ty ~ /^(ethernets|bridges|bonds|vlans|wifis)$/) x(ty " is written on one line"); continue }
		if (!inty) continue
		if (!n2) n2 = n
		if (n <= n2) {
			inif = (keyof(t) == ifc)
			if (inif) { if (first) x(ifc " is in it twice"); first = last = i; type = ty; n3 = 0; if (t !~ /:$/) x(ifc " is written on one line") }
			continue
		}
		if (!inif) continue
		if (t ~ /(^|[][ :{,])[&*][A-Za-z]/ || t ~ /<<:/) x("it uses YAML anchors")
		if (!n3) n3 = n
		last = i
		if (n == n3 && t !~ /^-( |$)/) {
			g = keyof(t)
			if (t !~ /^["\047]?[A-Za-z0-9_-]+["\047]?:( |$)/) x("a line is not read: " t)
			if (g in A1) x(g " is in it twice")
			A1[g] = i; V[g] = valof(t)
		}
		G[i] = g; B1[g] = i
	}
	if (!first) { x("no " ifc " in it"); exit }
	if (!n3) { n3 = n2 + n2 - n1 }
	if (type != "ethernets" && type != "bridges") x(ifc " is one of its " type ", and only ethernets and bridges can be changed here")
	if ("match" in A1) {
		for (i = A1["match"] + 1; i <= B1["match"]; i++) if (C[i] != "") { t = C[i]; if (keyof(substr(t, ind(t) + 1)) == "macaddress") okm = 1; else if (valof(t) != ifc) okm = okm + 0 }
		if (!okm) x("its match: may mean more interfaces than " ifc)
	}
	dh = tolower(V["dhcp4"]); dh = (dh ~ /^(true|yes|on|y)$/)
	if (op == "get") print "D " (dh ? "dhcp" : "static")
	if ("addresses" in A1) {
		n = list(A1["addresses"], B1["addresses"], V["addresses"])
		for (i = 1; i <= n; i++) if (is4(IT[i]) && IT[i] ~ /\//) { if (op == "get") print "A " IT[i] } else if (is6(IT[i])) six[++n6] = IT[i]; else x("the address " IT[i] " is not a plain one")
	}
	if ("gateway4" in A1) { ng++; if (op == "get") print "G " V["gateway4"] }
	if ("routes" in A1) {
		if (V["routes"] != "") x("its routes are written on one line")
		it = 0
		for (i = A1["routes"] + 1; i <= B1["routes"]; i++) {
			if (C[i] == "") continue
			n = ind(C[i]); t = substr(C[i], n + 1)
			if (t ~ /^- /) { it++; ri = n; sub(/^- */, "", t) }
			if (t ~ /[{}]/ || !it) { x("its routes are written on one line"); continue }
			R[i] = it
			if (keyof(t) == "to") to[it] = valof(t); else if (keyof(t) == "via") via[it] = valof(t); else extra[it] = keyof(t)
		}
		for (i = 1; i <= it; i++) if ((to[i] == "default" && !is6(via[i])) || to[i] == "0.0.0.0/0") {
			def[i] = 1; ng++
			if (extra[i] != "") x("its default route has " extra[i])
			if (op == "get") print "G " via[i]
		} else others++
	}
	if (ng > 1) x("it has more than one default route")
	if ("nameservers" in A1) {
		if (V["nameservers"] != "") x("its nameservers are written on one line")
		for (i = A1["nameservers"] + 1; i <= B1["nameservers"]; i++) {
			if (C[i] == "") continue
			n = ind(C[i]); t = substr(C[i], n + 1)
			if (!nsi) nsi = n
			if (n == nsi && t !~ /^-( |$)/) { s = keyof(t); if (s == "addresses") { na = i; nv = valof(t) } else keep++ }
			if (s == "addresses") { NS[i] = 1; nb = i }
		}
		if (na) { n = list(na, nb, nv); for (i = 1; i <= n; i++) if (is4(IT[i]) || is6(IT[i])) { if (op == "get") print "N " IT[i] } else x("the DNS server " IT[i] " is not an address") }
	}
	if ("mtu" in A1) { if (V["mtu"] !~ /^[0-9]+$/) x("the MTU is " V["mtu"]); else if (op == "get") print "M " V["mtu"] }
	if (op == "get") exit
	# --- put: what goes, then the new lines, each where the old ones were
	p = sp(n3); step = n3 - n2; if (step < 2) step = 2; p2 = sp(n3 + step)
	if (c_mode) { del["dhcp4"] = 1; new["dhcp4"] = p "dhcp4: " (mode == "dhcp" ? "true" : "false") "\n" }
	if (c_addr) {
		del["addresses"] = 1
		n = split(addr, a, " ")
		if (n + n6) new["addresses"] = p "addresses:\n"
		for (i = 1; i <= n; i++) new["addresses"] = new["addresses"] p2 "- " a[i] "\n"
		for (i = 1; i <= n6; i++) new["addresses"] = new["addresses"] p2 "- " q(six[i]) "\n"
	}
	if (c_gw) {
		del["gateway4"] = 1
		if (gw != "") { ri = others ? ri : n3 + step; item = sp(ri) "- to: default\n" sp(ri) "  via: " gw "\n" }
		if (!others) { del["routes"] = 1; if (gw != "") new["routes"] = p "routes:\n" item }
	}
	if (c_dns) {
		n = split(dns, a, " ")
		if (!nsi) nsi = n3 + step
		if (n) ns = sp(nsi) "addresses:\n"
		for (i = 1; i <= n; i++) ns = ns sp(nsi + step) "- " q(a[i]) "\n"
		if (!keep) { del["nameservers"] = 1; if (n) new["nameservers"] = p "nameservers:\n" ns }
	}
	if (c_mtu) { del["mtu"] = 1; if (mtu != "") new["mtu"] = p "mtu: " mtu "\n" }
	for (i = 1; i <= NR; i++) {
		g = G[i]
		if (i > first && i <= last && g != "") {
			if (i == A1[g] && (g in new)) { printf "%s", new[g]; delete new[g] }
			gone = (C[i] != "") && ((g in del) || (c_gw && g == "routes" && def[R[i]]) || (c_dns && g == "nameservers" && NS[i]))
			if (!gone) print raw[i]
			if (c_dns && g == "nameservers" && keep && i == A1[g]) printf "%s", ns
			if (c_gw && g == "routes" && others && i == B1[g]) printf "%s", item
		} else print raw[i]
		if (i == last) for (k = 1; k <= 5; k++) { g = substr("dhcp4      addresses  routes     nameserversmtu        ", k * 11 - 10, 11); sub(/ +$/, "", g); if (g in new) printf "%s", new[g] }
	}
}'
# What netplan makes of the files: as they are (it must be what runs now) and with
# the new one (only this interface may differ). All in a folder of its own.
# shellcheck disable=SC2016
NI_NP_SH='
umask 077
t=$(mktemp -d) || exit 9
trap "rm -rf \"$t\"" EXIT
for k in a b; do
	mkdir -p "$t/$k/etc" && cp -R /etc/netplan "$t/$k/etc/" || exit 9
	for d in lib usr/lib; do [ ! -d "/$d/netplan" ] || { mkdir -p "$t/$k/$d" && cp -R "/$d/netplan" "$t/$k/$d/"; } || exit 9; done
done
cat >"$t/b/etc/netplan/$2" || exit 9
netplan generate --root-dir "$t/a" >/dev/null 2>"$t/err" || { cat "$t/err"; exit 1; }
[ -n "$3" ] || { netplan generate --root-dir "$t/b" >/dev/null 2>"$t/err" || { cat "$t/err"; exit 2; }; }
sums() { cd "$1/run/systemd/network" 2>/dev/null || return 0; for f in 10-netplan-*; do case $f in "10-netplan-$2."*) ;; *) [ ! -e "$f" ] || cksum "$f" ;; esac; done; }
[ "$(sums "$t/a" "")" = "$(sums "" "")" ] || exit 3
[ -n "$3" ] || [ "$(sums "$t/a" "$1")" = "$(sums "$t/b" "$1")" ] || exit 4
'
ni_np_scan() { # interface file-name [only-the-present] : stdin is the new text ; 1 + NI_WHY
	local out rc
	out=$(as_root sh -c "$NI_NP_SH" sh "$@")
	rc=$?
	out=${out##*$'\n'}
	case $rc in
	0) return 0 ;;
	1) ni_no "netplan does not accept its own files now: $out" ;;
	2) ni_no "netplan does not accept the new settings: $out" ;;
	3) ni_no "the netplan files were changed and not applied yet: this would apply that too. Run netplan try first" ;;
	4) ni_no "the new file would change other interfaces too" ;;
	*) ni_no "the netplan files could not be checked" ;;
	esac
}

ni_cloud() { # file text : 0 when cloud-init writes this file again, with CLOUD_OFF the way out
	local f
	[[ $1 == *cloud-init* || $2 == *"cloud-init"* || $2 == *"by the datasource"* ]] || return 1
	[[ -e /etc/cloud/cloud-init.disabled ]] && return 1
	for f in /etc/cloud/cloud.cfg /etc/cloud/cloud.cfg.d/*.cfg; do
		[[ -r $f ]] && LC_ALL=C awk '/^network:/ { n = 1; if ($0 ~ /config: *["\047]?disabled/) ok = 1; next } n && /^[ \t]+config: *["\047]?disabled/ { ok = 1 } /^[^ \t#]/ { n = 0 } END { exit !ok }' "$f" && return 1
	done
	NI_WHY="cloud-init writes $1 and may put the old settings back at a start. Nothing was changed. To take it over, put this line into /etc/cloud/cloud.cfg.d/99-disable-network-config.cfg, then press e again:  network: {config: disabled}"
	return 0
}

ni_owner() { # interface -> NI_MGR NI_FILE NI_UUID ; 1 + NI_WHY. Reads as root where the files are root's
	local i=$1 st="" out f own="" l k v n
	local -a yam=()
	NI_IF=$i NI_MGR="" NI_FILE="" NI_UUID="" NI_OVR="" NI_WHY=""
	[[ $NOS == linux ]] || ni_no "the settings can be changed here on Linux only" || return 1
	[[ $i =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ && -d /sys/class/net/$i && $i != lo ]] || ni_no "$i has no settings of its own" || return 1
	nk_have ip || ni_no "needs ip (iproute2)" || return 1
	if [[ -e /sys/class/net/$i/master ]]; then
		out=$(readlink "/sys/class/net/$i/master")
		ni_no "$i is part of ${out##*/}: that one has the settings"
		return 1
	fi
	if nk_have nmcli; then
		out=$(LC_ALL=C nmcli -g GENERAL.STATE,GENERAL.CON-UUID device show "$i" 2>/dev/null)
		st=${out%%$'\n'*}
		if [[ $st =~ ^[1-9][0-9]*\  && $st != 10\ * && $st != *externally* ]]; then
			own+=" NetworkManager"
			[[ $out == *$'\n'* ]] && NI_UUID=${out#*$'\n'}
		fi
	fi
	if nk_have networkctl; then
		out=$(LC_ALL=C networkctl --no-pager status "$i" 2>/dev/null)
		f="" st=""
		while IFS= read -r l; do
			case $l in
			*"Network File: "*) f=${l#*: } ;;
			*" State: "*) [[ -n $st ]] || st=${l#*: } ;;
			esac
		done <<<"$out"
		if [[ $f == /* && $st != *unmanaged* ]]; then
			NI_FILE=$f
			if [[ $f == /run/systemd/network/10-netplan-* ]]; then own+=" netplan"; else own+=" systemd-networkd"; fi
		fi
	fi
	for f in /etc/network/interfaces /etc/network/interfaces.d/*; do
		[[ -r $f ]] && grep -Eq "^[[:space:]]*iface[[:space:]]+$i([[:space:]]|\$)" "$f" 2>/dev/null && own+=" ifupdown" && break
	done
	if [[ $own != *NetworkManager* ]] && ps -eo args 2>/dev/null | grep -Eq "^[^ ]*(dhclient|dhcpcd|udhcpc)( .*)? $i( |\$)"; then own+=" a-DHCP-client-of-its-own"; fi
	own=${own# }
	case $own in
	"") ni_no "nothing this tool knows how to change runs $i (NetworkManager, netplan or systemd-networkd)" ;;
	*" "*) ni_no "more than one program claims $i: ${own// /, }. Settle that first: a change here could be undone by the other one" ;;
	ifupdown) ni_no "ifupdown runs $i (/etc/network/interfaces). It cannot try a change: the interface has to go down for it, with all its scripts. Edit the file, then run ifdown $i && ifup $i from a console" ;;
	NetworkManager)
		NI_MGR=nm
		[[ $NI_UUID =~ ^[0-9a-f-]{36}$ ]] || ni_no "NetworkManager has no active profile for $i" || return 1
		while IFS= read -r l; do
			l=${l//\\:/:}
			[[ ${l%%:*} == "$NI_UUID" ]] && NI_FILE=${l#*:}
		done < <(nmcli -g UUID,FILENAME connection show 2>/dev/null)
		case $NI_FILE in
		*/netplan-*) ni_no "netplan hands $i to NetworkManager: change it with netplan or nmcli" ;;
		/etc/*) ;;
		*) ni_no "the NetworkManager profile of $i is not a file in /etc (${NI_FILE:-none}): it was not made to last" ;;
		esac || return 1
		n=0
		while IFS= read -r l; do [[ $l == "$NI_UUID" ]] && n=$((n + 1)); done < <(nmcli -g UUID,DEVICE connection show --active 2>/dev/null | sed 's/:.*//')
		((n == 1)) || ni_no "the NetworkManager profile of $i runs on $n interfaces"
		;;
	netplan)
		NI_MGR=netplan
		[[ $NI_FILE == */"10-netplan-$i.network" ]] || ni_no "netplan has another name for $i (${NI_FILE##*/}): change it by hand" || return 1
		NI_FILE=""
		[[ -z $(as_root ls -A /run/netplan 2>/dev/null) ]] || ni_no "/run/netplan is not empty: it stands over the files in /etc/netplan" || return 1
		n=0
		while IFS= read -r f; do
			[[ -n $f ]] || continue
			out=$(as_root cat "$f" 2>/dev/null)
			[[ $out == *"$i"* ]] || continue
			out=$(NI_OP=get NI_IF=$NI_IF LC_ALL=C awk "$NI_NP_AWK" <<<"$out")
			[[ $out == "X no $i in it" ]] && continue
			n=$((n + 1)) NI_FILE=$f
		done < <(as_root find -L /etc/netplan /lib/netplan -name '*.yaml' 2>/dev/null)
		((n)) || ni_no "no netplan file names $i itself" || return 1
		((n == 1)) || ni_no "$i is in $n netplan files" || return 1
		[[ $NI_FILE == /etc/netplan/* ]] || ni_no "$NI_FILE is not in /etc/netplan" || return 1
		NI_OVR=/run/netplan/${NI_FILE##*/}
		;;
	*)
		[[ $own == systemd-networkd ]] || ni_no "a DHCP client of its own runs for $i" || return 1
		NI_MGR=networkd
		[[ $NI_FILE == /etc/systemd/network/* ]] || ni_no "$i is set by $NI_FILE, which is not a file in /etc" || return 1
		for f in /etc /run /usr/lib /usr/local/lib; do
			[[ ! -d $f/systemd/network/${NI_FILE##*/}.d ]] || ni_no "$NI_FILE has additions in $f/systemd/network/${NI_FILE##*/}.d" || return 1
		done
		# The first file that matches wins, and "-" sorts before every digit.
		NI_OVR=/run/systemd/network/0-cli-toolbox.network
		;;
	esac
}

ni_running() { # -> NI_RADDR (fixed IPv4) NI_RDYN (from DHCP) NI_RMTU NI_RGW NI_OTHER NI_MAX NI_HAND ; 1 + NI_WHY
	local l a d
	NI_RADDR="" NI_RDYN="" NI_RGW="" NI_OTHER=" " NI_RMTU="" NI_MAX=65535 NI_HAND=""
	while IFS= read -r l; do
		read -r _ d _ a _ <<<"$l"
		d=${d%%@*}
		if [[ $d != "$NI_IF" ]]; then
			NI_OTHER+="${a%/*} "
		elif [[ $l == *" peer "* ]]; then
			ni_no "$NI_IF is a point-to-point link"
			return 1
		elif [[ $l == *" dynamic "* ]]; then
			NI_RDYN+=" $a"
		elif [[ $a != 169.254.* ]]; then NI_RADDR+=" $a"; fi
	done < <(ip -4 -o addr show 2>/dev/null)
	while IFS= read -r l; do
		[[ $l =~ ^default\ via\ ([0-9.]+) ]] && NI_RGW=${BASH_REMATCH[1]}
		[[ -z $l || $l == *" proto "* ]] && continue
		NI_HAND=$l
	done < <(ip -4 route show dev "$NI_IF" 2>/dev/null)
	{ read -r NI_RMTU <"/sys/class/net/$NI_IF/mtu"; } 2>/dev/null
	[[ $NI_RMTU =~ ^[0-9]+$ ]] || ni_no "the MTU of $NI_IF cannot be read" || return 1
	l=$(ip -d link show dev "$NI_IF" 2>/dev/null)
	[[ $l =~ maxmtu\ ([0-9]+) ]] && ((BASH_REMATCH[1] > 0)) && NI_MAX=${BASH_REMATCH[1]}
	return 0
}

ni_facts() { # the facts of get -> NI_MODE NI_ADDR NI_GW NI_DNS NI_MTU NI_V6D ; 1 + NI_WHY
	local k v
	NI_MODE="" NI_ADDR="" NI_GW="" NI_DNS="" NI_MTU="" NI_V6D=""
	while read -r k v; do
		case $k in
		D) NI_MODE=$v ;;
		A) NI_ADDR+="${NI_ADDR:+ }$v" ;;
		G) NI_GW+="${NI_GW:+ }$v" ;;
		N) NI_DNS+="${NI_DNS:+ }$v" ;;
		M) NI_MTU=$v ;;
		6) NI_V6D=1 ;;
		X)
			ni_no "$NI_FILE: $v. Change it by hand"
			return 1
			;;
		esac
	done <<<"$1"
	[[ -n $NI_MODE ]] || ni_no "$NI_FILE could not be read"
}

ni_nm_facts() { # the profile of NetworkManager -> the same facts
	local o k
	local -a f=()
	for k in connection.type connection.multi-connect ipv4.method ipv4.addresses ipv4.gateway ipv4.dns 802-3-ethernet.mtu; do
		o=$(LC_ALL=C nmcli -g "$k" connection show uuid "$NI_UUID" 2>/dev/null) || {
			[[ $k == 802* ]] || ni_no "NetworkManager does not show the profile of $NI_IF" || return 1
			o=""
		}
		o=${o//, /,}
		f+=("${o//,/ }")
	done
	[[ ${f[0]} == 802-3-ethernet ]] || ni_no "a NetworkManager profile of the type ${f[0]:-unknown}: only ethernet can be changed here" || return 1
	case ${f[1]} in "" | 0 | 1 | 0\ * | 1\ * | default | single) ;; *) ni_no "its NetworkManager profile is for more than one interface" || return 1 ;; esac
	case ${f[2]} in auto) NI_MODE=dhcp ;; manual) NI_MODE=static ;; *) ni_no "its IPv4 method in NetworkManager is ${f[2]}" || return 1 ;; esac
	NI_ADDR=${f[3]} NI_GW=${f[4]} NI_DNS=${f[5]} NI_MTU=${f[6]} NI_V6D=""
	case $NI_MTU in 0 | auto) NI_MTU="" ;; esac
	[[ -z $NI_MTU || $NI_MTU =~ ^[0-9]+$ ]] || ni_no "its MTU in NetworkManager is $NI_MTU"
}

ni_read() { # the settings as they are written -> NI_MODE … NI_TEXT ; 1 + NI_WHY. They must be the ones that run
	local out a
	NI_TEXT=""
	if [[ $NI_MGR == nm ]]; then
		ni_nm_facts || return 1
	else
		NI_TEXT=$(as_root cat "$NI_FILE" 2>/dev/null && printf x) || ni_no "$NI_FILE cannot be read" || return 1
		NI_TEXT=${NI_TEXT%x}
		if [[ $NI_MGR == netplan ]]; then out=$NI_NP_AWK; else out=$NI_ND_AWK; fi
		out=$(NI_OP=get NI_IF=$NI_IF LC_ALL=C awk "$out" <<<"$NI_TEXT")
		ni_facts "$out" || return 1
	fi
	a=$NI_TEXT
	[[ $NI_MGR != nm ]] || a=$(as_root cat "$NI_FILE" 2>/dev/null)
	ni_cloud "$NI_FILE" "$a" && return 1
	[[ $NI_MODE != dhcp || -z $NI_ADDR$NI_GW ]] || ni_no "$NI_IF has both DHCP and a fixed address or gateway. Change that by hand" || return 1
	ni_running || return 1
	[[ -z $NI_HAND ]] || ni_no "a route was added by hand ($NI_HAND): neither a change nor its undo would bring it back" || return 1
	for a in $NI_ADDR; do [[ " $NI_RADDR " == *" $a "* ]] || ni_no "$a is written in the settings, but $NI_IF does not have it: they were changed and not applied, or something else runs it" || return 1; done
	for a in $NI_RADDR; do [[ " $NI_ADDR " == *" $a "* ]] || ni_no "$NI_IF has $a, which is not in its settings: neither a change nor its undo would bring it back" || return 1; done
	[[ -z $NI_MTU || $NI_MTU == "$NI_RMTU" ]] || ni_no "the MTU in the settings is $NI_MTU, but $NI_IF runs with $NI_RMTU" || return 1
	[[ $NI_MGR != netplan ]] || ni_np_scan "$NI_IF" "${NI_FILE##*/}" 1 </dev/null
}

ni_carries() { # -> NI_CARRY 1 = this interface may be what this session comes in on, NI_SADDR the address to type
	local d="" e x p
	nt_ssh_session
	NI_CARRY=0 NI_SADDR=""
	((NT_SSH_IN)) || return 0
	p=${NT_SSH_LADDR#::ffff:}
	p=${p%%%*}
	[[ -z $p ]] || while read -r _ x _ e _; do [[ ${e%/*} == "$p" ]] && d+=" ${x%%@*}"; done < <(ip -o addr show 2>/dev/null)
	x=${NT_SSH_FROM#::ffff:}
	[[ -z $x ]] || [[ ! $(ip route get "${x%%%*}" 2>/dev/null) =~ \ dev\ ([^ ]+) ]] || d+=" ${BASH_REMATCH[1]}"
	# An interface under it (the port of a bridge, the card of a VLAN) counts too.
	# shellcheck disable=SC2086
	set -- $d
	while (($#)); do
		for e in "/sys/class/net/$1"/lower_*; do [[ -e $e ]] && d+=" ${e##*/lower_}" && set -- "$@" "${e##*/lower_}"; done
		shift
	done
	[[ -n $d && " $d " != *" $NI_IF "* ]] && return 0
	NI_CARRY=1
	for e in $NI_RADDR $NI_RDYN; do
		[[ -n $NI_SADDR && ${e%/*} != "$p" ]] || NI_SADDR=${e%/*}
	done
	[[ -n $NI_SADDR ]] || NI_SADDR=$NI_IF
}

ni_way() { # the new values may change the way the answers to this session take, also on an interface it does not use
	local a x=${NT_SSH_FROM#::ffff:}
	((NT_SSH_IN && ! NI_CARRY)) || return 1
	[[ -n $C_GW && -n $gw || -n $C_MODE && $mode == dhcp ]] && return 0
	[[ -n $C_ADDR ]] && for a in $addr; do [[ -z $x ]] || nt_in_net "${x%%%*}" "$a" && return 0; done
	return 1
}

ni_text() { # text color : wrapped between words
	local t
	ctl_clean t "$1"
	printf '\n%s' "$2"
	fold -s -w $((COLS > 24 ? COLS - 4 : 20)) <<<"$t" | while IFS= read -r t; do printf '  %s\n' "$t"; done
	printf '%s' "$R"
}

ni_list() { # words with blanks or commas -> NI_L, once each, one blank between
	local w
	NI_L=""
	set -f
	for w in ${1//,/ }; do [[ " $NI_L " == *" $w "* ]] || NI_L+="${NI_L:+ }$w"; done
	set +f
}

ni_addr_ok() { # address/prefix -> NI_A, written plainly ; 1 + NI_E
	local p h m
	NI_E="like 192.0.2.10/24"
	[[ $1 == */* ]] && nt_ip4 "${1%/*}" || return 1
	p=${1#*/}
	[[ $p =~ ^[0-9]{1,2}$ ]] && p=$((10#$p)) && ((p >= 1 && p <= 32)) || return 1
	NI_A="$((I4 >> 24)).$((I4 >> 16 & 255)).$((I4 >> 8 & 255)).$((I4 & 255))/$p"
	NI_E="$NI_A is no address for one machine"
	h=$((I4 >> 24))
	((h != 0 && h != 127 && h < 224)) || return 1
	((p < 31)) || return 0
	m=$(((1 << (32 - p)) - 1))
	NI_E="$NI_A is the network itself, not an address in it"
	(((I4 & m) != 0)) || return 1
	NI_E="$NI_A is the broadcast address of its network"
	(((I4 & m) != m))
}

ni_check() { # form check -> mode addr gw dns mtu, written plainly
	local a o="" ok=0
	nk_trim gw "$gw"
	nk_trim mtu "$mtu"
	if [[ $mode == dhcp ]]; then
		addr="" gw=""
	else
		ni_list "$addr"
		for a in $NI_L; do
			ni_addr_ok "$a" || {
				form_bad addr "$NI_E"
				return 1
			}
			if [[ $NI_OTHER == *" ${NI_A%/*} "* ]]; then
				form_bad addr "${NI_A%/*} is on another interface of this machine"
				return 1
			fi
			[[ " $o" != *" ${NI_A%/*}/"* ]] || {
				form_bad addr "${NI_A%/*} is there twice"
				return 1
			}
			o+="${o:+ }$NI_A"
			[[ -n $gw ]] && nt_in_net "$gw" "$NI_A" && ok=1
			[[ $gw != "${NI_A%/*}" ]] || ok=2
		done
		addr=$o
		[[ -n $addr ]] || {
			form_bad addr "an address and its prefix, like 192.0.2.10/24"
			return 1
		}
		if [[ -n $gw ]]; then
			if ! nt_ip4 "$gw"; then
				form_bad gw "an IPv4 address, or nothing when this is not the way out"
				return 1
			elif ((ok != 1)); then
				form_bad gw "$([[ $ok == 2 ]] && printf 'that is this machine itself' || printf 'it is not in the network of %s' "$addr")"
				return 1
			fi
			gw="$((I4 >> 24)).$((I4 >> 16 & 255)).$((I4 >> 8 & 255)).$((I4 & 255))"
			for a in $addr; do
				nt_in_net "$gw" "$a" && ((${a#*/} < 31)) && ! ni_addr_ok "$gw/${a#*/}" && form_bad gw "$NI_E" && return 1
			done
		fi
	fi
	ni_list "$dns"
	dns=$NI_L
	for a in $dns; do
		if nt_ip4 "$a"; then
			((I4 >> 24 != 0 && I4 >> 24 < 224)) && continue
		elif nt_ip6 "$a" && [[ $a != *%* ]]; then
			[[ $NI_MGR != nm ]] && continue
			form_bad dns "NetworkManager keeps IPv6 servers apart: only IPv4 ones here"
			return 1
		fi
		form_bad dns "$a is not the address of a server"
		return 1
	done
	[[ -z $mtu ]] && return 0
	[[ $mtu =~ ^[0-9]{1,6}$ ]] && mtu=$((10#$mtu)) && ((mtu >= 1280 && mtu <= NI_MAX)) && return 0
	form_bad mtu "1280 to $NI_MAX (IPv6 stops below 1280), or nothing for the usual one"
	return 1
}

ni_live() { # form hook
	local h=0
	[[ $mode == dhcp ]] && h=1
	form_off addr $h
	form_off gw $h
	FORM_NOTES=()
	((h)) && form_note "Address and gateway come from the DHCP server. DNS servers named here are used beside the ones it gives."
	form_note "Only IPv4 addresses are changed; IPv6 ones stay as they are."
	form_note "The change is tried first and takes itself back after ${UN_SECS}s unless you keep it. A restart before that also brings the old settings back."
}

ni_changed() { # -> C_MODE C_ADDR C_GW C_DNS C_MTU ("" or 1) ; 1 = nothing is different
	C_MODE="" C_ADDR="" C_GW="" C_DNS="" C_MTU=""
	[[ $mode == "$NI_MODE" ]] || C_MODE=1
	[[ $addr == "$NI_ADDR" ]] || C_ADDR=1
	[[ $gw == "$NI_GW" ]] || C_GW=1
	[[ $dns == "$NI_DNS" ]] || C_DNS=1
	[[ $mtu == "$NI_MTU" ]] || C_MTU=1
	[[ -n $C_MODE$C_ADDR$C_GW$C_DNS$C_MTU ]]
}

ni_plan() { # the changed values -> NI_NEW (the file) or NI_ARGS (nmcli) ; 1 + NI_WHY
	local p
	NI_NEW="" NI_ARGS=()
	if [[ $NI_MGR == nm ]]; then
		p=auto
		[[ $mode == dhcp ]] || p=manual
		[[ -z $C_MODE$C_ADDR$C_GW ]] || NI_ARGS+=(ipv4.method "$p" ipv4.addresses "${addr// /,}" ipv4.gateway "$gw")
		[[ -z $C_DNS ]] || NI_ARGS+=(ipv4.dns "${dns// /,}")
		[[ -z $C_MTU ]] || NI_ARGS+=(802-3-ethernet.mtu "${mtu:-0}")
		return 0
	fi
	if [[ $NI_MGR == netplan ]]; then p=$NI_NP_AWK; else p=$NI_ND_AWK; fi
	NI_NEW=$(NI_OP=put NI_IF=$NI_IF N_MODE=$mode N_ADDR=$addr N_GW=$gw N_DNS=$dns N_MTU=$mtu \
		C_MODE=$C_MODE C_ADDR=$C_ADDR C_GW=$C_GW C_DNS=$C_DNS C_MTU=$C_MTU NI_V6D=$NI_V6D \
		LC_ALL=C awk "$p" <<<"${NI_TEXT%$'\n'}" && printf x) || ni_no "the new file could not be made" || return 1
	NI_NEW=${NI_NEW%x}
	# Read it back: it has to say what was asked for.
	p=$(NI_OP=get NI_IF=$NI_IF LC_ALL=C awk "$p" <<<"$NI_NEW")
	(
		ni_facts "$p" && [[ $NI_MODE == "$mode" && $NI_ADDR == "$addr" && $NI_GW == "$gw" && $NI_DNS == "$dns" && $NI_MTU == "$mtu" ]]
	) || ni_no "the new file does not read back as it should" || return 1
	[[ $NI_MGR != netplan ]] || ni_np_scan "$NI_IF" "${NI_FILE##*/}" <<<"${NI_NEW%$'\n'}"
}

ni_arp() { # address -> 0 when a machine on the link of NI_IF has it, NI_MAC
	local o
	NI_MAC=""
	if nk_have arping && [[ $(arping -V 2>&1) == *iputils* ]]; then
		o=$(as_root arping -D -c 2 -w 3 -I "$NI_IF" "$1" 2>/dev/null)
		[[ $o =~ \[([0-9A-Fa-f:]{17})\] ]] && NI_MAC=${BASH_REMATCH[1]}
	else # the ping makes the kernel ask; the answer stands in its table also when ping gets none
		ping -c 1 -W 1 -I "$NI_IF" "$1" >/dev/null 2>&1
		o=$(ip neigh show "$1" dev "$NI_IF" 2>/dev/null)
		[[ $o =~ lladdr\ ([0-9A-Fa-f:]{17}) && $o != *FAILED* ]] && NI_MAC=${BASH_REMATCH[1]}
	fi
	[[ -n $NI_MAC ]]
}

ni_probe() { # what the link says about the new values ; 1 + NI_WHY
	local a up=""
	{ read -r up <"/sys/class/net/$NI_IF/carrier"; } 2>/dev/null
	if [[ $up != 1 ]]; then
		say "The link is down: nobody can say whether the address is free."
		return 0
	fi
	for a in $addr; do
		[[ " $NI_ADDR " == *" ${a%/*}/"* ]] && continue
		ni_arp "${a%/*}" && {
			ni_no "${a%/*} is in use: $NI_MAC answers for it"
			return 1
		}
		say "${a%/*} is free: nobody on the link answers for it."
	done
	[[ -z $gw || (-z $C_GW && -z $C_ADDR) ]] || ni_arp "$gw" || printf '  %s! Nobody on the link answers for the gateway %s.%s\n' "$YE" "$gw" "$R"
	return 0
}

ni_same() { # 0 when the settings are still what the form showed
	local a="$NI_MODE|$NI_ADDR|$NI_GW|$NI_DNS|$NI_MTU"
	if [[ $NI_MGR == nm ]]; then
		ni_nm_facts && [[ $a == "$NI_MODE|$NI_ADDR|$NI_GW|$NI_DNS|$NI_MTU" ]]
	else
		[[ $(as_root cat "$NI_FILE" 2>/dev/null && printf x) == "${NI_TEXT}x" ]]
	fi
}

ni_line() { # label old new
	[[ $2 == "$3" ]] || printf '  %-10s %s → %s%s%s\n' "$1" "${2:-none}" "$B" "${3:-none}" "$R"
}
ni_show() { # what the change is
	local tmp a
	printf '  %s%s%s · %s\n\n' "$B" "$NI_IF" "$R" "$NI_FILE"
	ni_line address "$([[ $NI_MODE == dhcp ]] && printf 'DHCP (%s)' "${NI_RDYN# }" || printf '%s' "$NI_ADDR")" "$([[ $mode == dhcp ]] && printf 'DHCP%s' "$([[ $NI_MODE != dhcp ]] || printf ' (%s)' "${NI_RDYN# }")" || printf '%s' "$addr")"
	ni_line gateway "${NI_GW:-$([[ $NI_MODE == dhcp ]] && printf DHCP)}" "${gw:-$([[ $mode == dhcp ]] && printf DHCP)}"
	ni_line dns "$NI_DNS" "$dns"
	ni_line mtu "${NI_MTU:-usual}" "${mtu:-usual}"
	if [[ $NI_MGR == nm ]]; then
		printf '\n  %sNow, in memory only:%s\n' "$B" "$R"
		cmd_label as_root nmcli device modify "$NI_IF" "${NI_ARGS[@]}"
		printf '  %s\n  %sAfter you keep it:%s\n' "$SHOWN" "$B" "$R"
		cmd_label as_root nmcli connection modify uuid "$NI_UUID" "${NI_ARGS[@]}"
		printf '  %s\n\n' "$SHOWN"
	else
		wf_new < <(printf '%s' "$NI_TEXT") || return 1
		tmp=$TMPF
		wf_new < <(printf '%s' "$NI_NEW") || {
			rm -f -- "$tmp"
			return 1
		}
		wf_diff "$tmp" "$TMPF"
		rm -f -- "$tmp" "$TMPF"
		say "Now it stands in $NI_OVR, which a restart drops; in the file itself only after you keep it."
		printf '\n'
	fi
	[[ -z $NI_GW || -n $gw || $mode == dhcp ]] || printf '  %s! Without a gateway this interface is no way out of its own network any more.%s\n' "$YE" "$R"
	while IFS= read -r a; do
		[[ -z $a || $a == *" dev $NI_IF "* || -z $gw || -z $C_GW ]] || printf '  %s! There is a way out already (%s). Two of them get in the way of each other.%s\n' "$YE" "${a%% proto*}" "$R"
	done < <(ip -4 route show default 2>/dev/null)
	[[ -n $mtu || -z $C_MTU ]] || say "The usual MTU comes back with the next start; until then it stays $NI_RMTU."
}

# As root: FILE OVERRIDE INTERFACE, the new text from stdin.
# shellcheck disable=SC2016
NI_PUT_SH='umask 077; mkdir -p "${2%/*}" && chmod 755 "${2%/*}" && cp -p "$1" "$2" && cat >"$2" || exit 1'
NI_LOAD='networkctl reload && networkctl reconfigure'

ni_apply() { # the running state only
	local r="$NI_LOAD $NI_IF"
	[[ -z $GATE ]] || return 1
	if [[ $NI_MGR == nm ]]; then
		as_root nmcli device modify "$NI_IF" "${NI_ARGS[@]}"
		return
	fi
	[[ $NI_MGR == networkd ]] || r="netplan generate && $r"
	as_root sh -c "$NI_PUT_SH"$'\n'"$r" sh "$NI_FILE" "$NI_OVR" "$NI_IF" < <(printf '%s' "$NI_NEW")
}

ni_works() { # wait until the interface has what was asked for ; 1 + NI_WHY
	local n a ok
	local end=$((SECONDS + 20))
	while :; do
		ok=1 NI_WHY=""
		ni_running || return 1
		if [[ $mode == dhcp ]]; then
			[[ -n $NI_RDYN ]] || ok=0 NI_WHY="no DHCP server gave it an address"
		else
			for a in $addr; do [[ " $NI_RADDR " == *" $a "* ]] || ok=0 NI_WHY="$NI_IF did not get $a"; done
			[[ -z $gw || $NI_RGW == "$gw" ]] || ok=0 NI_WHY="the way out through $gw was not set"
		fi
		[[ -z $mtu || $NI_RMTU == "$mtu" ]] || ok=0 NI_WHY="the MTU is still $NI_RMTU"
		((ok)) && return 0
		((SECONDS < end)) || return 1
		sleep 1
	done
}

ni_rest() { # -> NI_REST, sh that brings the old settings back, files and running state. Safe to run twice, and after a keep
	local i=$NI_IF
	shq "$NI_OVR"
	NI_REST="r=0; rm -rf $NI_RUN"
	case $NI_MGR in
	nm) NI_REST+="; nmcli device reapply $i || nmcli connection up uuid $NI_UUID ifname $i || r=1" ;;
	netplan) NI_REST+="; rm -f $SQ || r=1; netplan generate || r=1; $NI_LOAD $i || r=1" ;;
	*) NI_REST+="; rm -f $SQ || r=1; $NI_LOAD $i || r=1" ;;
	esac
	# Nobody sets an MTU back that is not in the settings. After a keep the new one is.
	[[ -z $C_MTU ]] || NI_REST+="; [ -e $NI_RUN.kept ] || ip link set dev $i mtu $NI_RMTU || r=1"
	NI_REST+='; [ $r = 0 ]'
}

# As root: the folder of the change that waits. old and new may hold secrets of other
# interfaces, so they never go through argv; meta is for everybody, so that "net keep"
# of any session finds it. Only the one who made the folder takes it away again.
# shellcheck disable=SC2016
NI_META_SH='d=$1; rm -f "$d.kept"; mkdir "$d" && chmod 755 "$d" || exit 1
umask 077; { [ -z "$3" ] || cat "$3" >"$d/old"; } && cat >"$d/new" && printf "%s\n" "$4" >"$d/undo" &&
	printf "%s" "$2" >"$d/meta" && chmod 644 "$d/meta" && exit 0
rm -rf "$d"; exit 1'

ni_meta() { # stamp : write down what "keep" needs
	local m a
	[[ -z $GATE ]] || return 1
	m="mgr=$NI_MGR"$'\n'"if=$NI_IF"$'\n'"file=$NI_FILE"$'\n'"ovr=$NI_OVR"$'\n'"uuid=$NI_UUID"$'\n'"token=$UN_DIR/rollback-$1.token"$'\n'"was=$NI_MODE|$NI_ADDR|$NI_GW|$NI_DNS|$NI_MTU"$'\n'
	for a in ${NI_ARGS[@]+"${NI_ARGS[@]}"}; do m+="arg=$a"$'\n'; done
	as_root sh -c "$NI_META_SH" sh "$NI_RUN" "$m" "$([[ $NI_MGR == nm ]] || printf '%s' "$NI_FILE")" "$NI_REST" < <(printf '%s' "$NI_NEW")
}

ni_pending() { # 0 = a change waits to be kept -> NI_MGR NI_IF NI_FILE NI_OVR NI_UUID NI_ARGS P_TOKEN P_WAS
	local k v
	[[ -r $NI_RUN/meta ]] || return 1
	NI_ARGS=() P_TOKEN="" P_WAS=""
	while IFS='=' read -r k v; do
		case $k in
		mgr) NI_MGR=$v ;; if) NI_IF=$v ;; file) NI_FILE=$v ;; ovr) NI_OVR=$v ;; uuid) NI_UUID=$v ;;
		token) P_TOKEN=$v ;; was) P_WAS=$v ;; arg) NI_ARGS+=("$v") ;;
		esac
	done <"$NI_RUN/meta"
	[[ -n $P_TOKEN ]]
}

ni_keep() { # make the change that waits permanent -> 0 ; 1 + W_ERR
	local r="networkctl reload" ok=1
	ni_pending || {
		W_ERR="no change waits to be kept: there was none, or it has been undone"
		return 1
	}
	W_ERR="" TMPF=""
	gate "keep the new settings of $NI_IF" || return 1
	as_root true || {
		W_ERR="this needs root"
		return 1
	}
	# Somebody else wrote the settings meanwhile: the new file would drop that.
	if [[ $NI_MGR == nm ]]; then
		ni_nm_facts && [[ "$NI_MODE|$NI_ADDR|$NI_GW|$NI_DNS|$NI_MTU" == "$P_WAS" ]] || ok=0
	else as_root cmp -s "$NI_RUN/old" "$NI_FILE" || ok=0; fi
	((ok)) || {
		W_ERR="$NI_FILE was changed meanwhile: not kept, and the timer undoes the change"
		return 1
	}
	# A claim that was cut off before the file was written may be finished.
	if [[ -e $P_TOKEN || ! -e $NI_RUN/claimed ]]; then
		UN_TOKEN=$P_TOKEN
		[[ ! -e $P_TOKEN || -w ${P_TOKEN%/*} ]] || {
			W_ERR="another user made this change: only that user or root can keep it"
			return 1
		}
		if ! un_disarm; then
			W_ERR="too late: the timer has already undone it"
			return 1
		fi
		as_root touch "$NI_RUN/claimed"
	fi
	if [[ $NI_MGR == nm ]]; then
		wf_save "$NI_FILE" && run_shown as_root nmcli connection modify uuid "$NI_UUID" "${NI_ARGS[@]}"
	else
		[[ $NI_MGR == networkd ]] || r="netplan generate && $r"
		wf_new < <(as_root cat "$NI_RUN/new") && [[ -s $TMPF ]] && wf_put "$TMPF" "$NI_FILE"
	fi || {
		[[ -z ${TMPF:-} ]] || rm -f -- "$TMPF"
		W_ERR="$NI_FILE could not be written. The new settings run until a restart; $UN_KEEP tries it again"
		return 2
	}
	[[ -z ${TMPF:-} ]] || rm -f -- "$TMPF"
	if [[ $NI_MGR != nm ]]; then
		SHOWN_AS="${SUDO:+sudo }sh: rm $NI_OVR; ${r//&&/;}"
		run_shown as_root sh -c "rm -f \"\$1\" && $r" sh "$NI_OVR"
	fi
	as_root sh -c 'printf "%s\n" "$2" >"$1.kept"; rm -rf "$1"' sh "$NI_RUN" "$P_TOKEN"
	return 0
}

ni_undo() { # label [why]
	cli_done 1
	if un_now; then
		term_close "$1: ${2:+$2. }The old settings are back" "$YE"
	else
		term_close "✖ $1: the undo failed, look at $NI_IF. A restart also brings the old settings back" "$RE"
	fi
}

ni_ask() { # label : keep it? No answer is a no
	local a="" left=$((UN_SECS - (SECONDS - UN_AT))) t=$UN_TOKEN
	if ((left > 0)); then
		printf '\n  %sStill connected and working as expected?%s Keep it? [y/N] %s(undo in %ss)%s ' "$B" "$R" "$DI" "$left" "$R"
		read -r -t "$left" a || a=""
		printf '\n'
	fi
	if [[ $a == [yY]* ]]; then
		if ni_keep; then
			term_close "✔ $1 — kept" "$GR"
			return 0
		fi
		printf '  %s✖ %s%s\n' "$RE" "$W_ERR" "$R"
		UN_REST=$NI_REST
	elif [[ ! -e $t ]]; then # the timer was faster, or another session kept it
		sleep 1
		if [[ $(as_root cat "$NI_RUN.kept" 2>/dev/null) == "$t" ]]; then
			UN_ON=0 UN_TOKEN=""
			term_close "✔ $1 — kept from another session" "$GR"
			return 0
		fi
	fi
	ni_undo "$1"
}

ni_waiting() { # a change waits already: 0 = said or settled
	ni_pending || return 1
	term_open "Settings — $NI_IF"
	say "A change of $NI_IF waits to be kept. Until then it is not permanent and undoes itself."
	if confirm_yes "  Keep it? [y/N] "; then
		if ni_keep; then
			term_close "✔ the new settings of $NI_IF are permanent" "$GR"
			start_scan
		else term_close "$W_ERR" "$YE"; fi
	elif confirm_yes "  Undo it now? [y/N] " && gate "undo the change of $NI_IF"; then
		UN_TOKEN=$P_TOKEN UN_REST=$(as_root cat "$NI_RUN/undo" 2>/dev/null)
		if [[ -n $UN_REST ]]; then ni_undo "$NI_IF"; else term_close "it has been undone already"; fi
		start_scan
	else term_close "it is still waiting" "$YE"; fi
	return 0
}

do_iface() { # e on INTERFACES
	local mode addr gw dns mtu t a x
	local C_MODE C_ADDR C_GW C_DNS C_MTU
	sel_gi || return
	case $NOS in
	linux) ;;
	mac) toast "on macOS only System Settings or networksetup change this: a bad value could not undo itself" "$YE" ;;
	win) toast "on Windows only Settings or netsh change this: a bad value could not undo itself" "$YE" ;;
	*) toast "still reading the interfaces…" "$YE" ;;
	esac
	[[ $NOS == linux ]] || return
	if [[ -z ${_UN_LIB_LOADED:-} || -z ${_FILES_LIB_LOADED:-} || -z ${_NT_LIB_LOADED:-} ]]; then
		toast "needs lib/undo.sh, lib/files.sh and lib/net.sh from the toolbox" "$YE"
		return
	fi
	ni_waiting && return
	job_free || return
	t=${I_NAME[$GI]}
	term_open "Settings — $t"
	if needs_sudo && ! as_root true; then
		term_close "reading and changing the settings needs root" "$YE"
		return
	fi
	say "Reading who runs $t…"
	if ! ni_owner "$t" || ! ni_read; then
		ni_text "$NI_WHY" "$YE"
		term_close "$t was not touched" "$YE"
		return
	fi
	ni_carries
	case $NI_MGR in nm) a="NetworkManager" ;; netplan) a=netplan ;; *) a=systemd-networkd ;; esac
	form_new
	form_add mode IPv4 pick "$NI_MODE" "$a runs $t: $NI_FILE" "static|dhcp"
	form_add addr address text "$NI_ADDR" "with its prefix, like 192.0.2.10/24; more than one with a blank between"
	form_add gw gateway text "$NI_GW" "empty when this interface is not the way out"
	form_add dns "DNS servers" text "$NI_DNS" "their addresses, with a blank between"
	form_add mtu MTU text "$NI_MTU" "empty for the usual one; now $NI_RMTU"
	if ! form_run Review ni_check ni_live; then
		term_close "nothing changed"
		return
	fi
	if ! ni_changed; then
		term_close "these are the settings already"
		return
	fi
	say "Checking…"
	if ! ni_plan || ! ni_probe; then
		ni_text "✖ $NI_WHY" "$RE"
		term_close "$t was not touched" "$YE"
		return
	fi
	printf '\n'
	x=$NI_CARRY
	ni_way && NI_CARRY=1
	a=${NI_RADDR:-$NI_RDYN}
	a=${a# }
	[[ -n $NI_SADDR ]] || NI_SADDR=${a%%/*}
	[[ -n $NI_SADDR ]] || NI_SADDR=$t
	ni_show || {
		term_close "$t was not touched" "$RE"
		return
	}
	if ((NI_CARRY && ! x)); then
		printf '  %s! The answers to your SSH session could take the way over %s then. That cuts it.%s\n\n' "$YE" "$t" "$R"
	elif ((NI_CARRY)); then
		printf '  %s! Your SSH session comes in over %s%s. A wrong value cuts it.%s\n' "$YE" "$t" "${NT_SSH_FROM:+, from $NT_SSH_FROM}" "$R"
		[[ -z $C_ADDR$C_MODE ]] || printf '  After an address change this session stands still: connect to the new one and run  %s\n' "$UN_KEEP"
		printf '\n'
	fi
	if ! confirm_yes "  Try it, with an undo after ${UN_SECS}s? [y/N] "; then
		term_close "nothing changed"
		return
	fi
	if ((NI_CARRY)) && [[ $GATE != ro ]]; then
		ask_name a "  Type $NI_SADDR, the address you would risk, to go on: " "$NI_SADDR"
		if [[ $a != "$NI_SADDR" ]]; then
			term_close "not confirmed: nothing changed" "$YE"
			return
		fi
	fi
	ni_go "$t"
}

ni_armed() { # stamp : 0 when the undo really waits: its script is whole and a process runs it
	local f="$UN_DIR/rollback-$1.sh" n
	shq "$UN_TOKEN"
	grep -qF "rm $SQ" "$f" && grep -qF "$NI_REST" "$f" && sh -n "$f" || return 1
	for n in 1 2 3; do
		ps -eo args 2>/dev/null | grep -F "$f" | grep -qv grep && return 0
		sleep 1
	done
	return 1
}

ni_go() { # interface : arm, change, ask
	local t=$1 a
	gate "change the settings of $t, with an undo after ${UN_SECS}s" || {
		term_close "" ""
		return
	}
	# The questions took their time.
	if ! ni_same; then
		term_close "the settings of $t were changed meanwhile: nothing was done, try again" "$RE"
		return
	fi
	if [[ $(busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager KillUserProcesses 2>/dev/null) == "b true" ]] && { needs_sudo || [[ -n ${SUDO_USER:-} ]]; }; then
		ni_text "When a session ends, this system ends every program it started (KillUserProcesses in logind.conf). The undo would end with it. Log in as root for this." "$RE"
		term_close "$t was not touched" "$YE"
		return
	fi
	if [[ -e $NI_RUN ]] || un_pending; then
		term_close "an earlier change still waits to be kept or undone: nothing was done" "$YE"
		return
	fi
	for a in "$UN_DIR"/rollback-*.sh; do # of timers that are over
		[[ -e $a && ! -e ${a%.sh}.token ]] && rm -f -- "$a" "${a%.sh}.at"
	done
	UN_TOKEN=""
	wf_stamp
	ni_rest
	if ! ni_meta "$STAMP"; then
		term_close "✖ $NI_RUN could not be written: nothing was changed" "$RE"
		return
	elif ! un_arm "$NI_REST" "$STAMP" || ! ni_armed "$STAMP"; then
		[[ -z $UN_TOKEN ]] || un_disarm
		as_root rm -rf "$NI_RUN"
		term_close "✖ the undo timer could not be started: nothing was changed" "$RE"
		return
	fi
	say "The undo runs in $((UN_SECS + 5))s, also without this session. Changing $t now."
	case $NI_MGR in nm) ;; *) SHOWN_AS="${SUDO:+sudo }sh: write $NI_OVR; $([[ $NI_MGR == networkd ]] || printf 'netplan generate; ')networkctl reload; networkctl reconfigure $t" ;; esac
	[[ $NI_MGR != nm ]] || { cmd_label as_root nmcli device modify "$NI_IF" "${NI_ARGS[@]}" && SHOWN_AS=$SHOWN; }
	if ! run_shown ni_apply; then
		ni_undo "$t" "the change failed"
	elif ! ni_works; then
		printf '\n  %s✖ %s%s\n' "$RE" "$NI_WHY" "$R"
		ni_undo "$t" "$NI_WHY"
	else
		[[ -z $gw ]] || ni_arp "$gw" || printf '  %s! The gateway %s does not answer.%s\n' "$YE" "$gw" "$R"
		a="$addr"
		[[ $mode != dhcp ]] || a=${NI_RDYN# }
		printf '  %s%s has %s now.%s\n' "$GR" "$t" "${a// /, }" "$R"
		((! NI_CARRY)) || say "From a new connection to ${a%%/*} you can keep it with:  $UN_KEEP"
		ni_ask "settings of $t"
	fi
	start_scan
}

activate() { # Enter / o / second click
	if ! sel_gi; then
		case $SHEET in
		1) new_lookup ;;
		2) check_form -1 ;;
		3) new_trace ;;
		5) lan_form -1 ;;
		*) job_free && start_scan "refreshed" ;;
		esac
		return
	fi
	case $SHEET in
	0) do_raw ;;
	1)
		job_free || return
		start_dns "${Q_NAME[$GI]}" "${Q_TYPE[$GI]}" "${Q_SRV[$GI]}"
		;;
	2)
		job_free || return
		AUTO_RUN=0
		start_checks "${W_KEY[$GI]}" "$GI"
		;;
	3)
		if [[ $TR_ST == running ]]; then
			do_toggle
		else
			job_free && start_hops
		fi
		;;
	4)
		case $GI in
		1) do_ping ;;
		2) new_lookup ;;
		3) do_public ;;
		8) do_flush ;;
		9) do_privacy ;;
		10) do_sched ;;
		*) do_raw ;;
		esac
		;;
	5) if ((GI >= IX_SAVED)); then do_wake "${WK_NAME[$((GI - IX_SAVED))]}" "${WK_MAC[$((GI - IX_SAVED))]}" "${WK_BC[$((GI - IX_SAVED))]}"; else lan_form -1 "$GI"; fi ;;
	esac
}

handle_ev() {
	EV="${1:-$EV}"
	local rc=0
	sheet_ev || rc=$?
	((rc == 1)) && return 1
	((rc == 2)) && case "$EV" in
	KEY:i) do_new ;;
	KEY:e) do_edit ;;
	KEY:E) do_edit_file ;;
	KEY:d) do_remove ;;
	KEY:c) do_clear ;;
	KEY:t) do_toggle ;;
	KEY:R) do_run_all ;;
	KEY:m) do_compare ;;
	KEY:A) do_auto ;;
	KEY:p) do_ping ;;
	KEY:T) do_trace ;;
	KEY:w) do_whois ;;
	KEY:W) do_watch ;;
	KEY:y) do_copy ;;
	KEY:v) do_raw ;;
	KEY:F) do_flush ;;
	KEY:P) do_public ;;
	KEY:S) do_sched ;;
	KEY:C) do_capture ;;
	KEY:M) do_mtu ;;
	KEY:B) do_speed ;;
	KEY:x) do_ports ;;
	KEY:O) do_jump ;;
	KEY:r)
		job_free && {
			toast "" ""
			start_scan "refreshed"
		}
		;;
	esac
	return 0
}

# --- Non-interactive tables (no lib/tui.sh needed) ------------------------------
check_links() { # --check : a bond that lost a member still works, so nobody notices
	local tag n par what st TD
	nk_os
	[[ $NOS == linux ]] && nk_have ip && nk_tmpd || return 0
	nk_cap links ip -d link show
	while IFS='|' read -r tag n par what st; do
		[[ $what == bond*up ]] || continue
		case $st in
		degraded) ck_add warn "$n" "${what##* · }" ;;
		"no member") ck_add crit "$n" "no member is up" ;;
		*) ck_add ok "$n" "${what##* · }" ;;
		esac
	done <<<"$(nk_parse_links "$TD/links")"
	rm -rf -- "$TD"
}

cli_checks() { # a check's target (also as it is shown), label or kind:target, or "all" -> CX (indexes) ; 1 = none
	local i
	CX=()
	for ((i = 0; i < ${#W_KEY[@]}; i++)); do
		w_names "$i"
		case $1 in
		all | "${W_TGT[$i]}" | "${W_LBL[$i]}" | "${W_KIND[$i]}:${W_TGT[$i]}" | "${W_KEY[$i]}" | "$WT" | "$WN") CX+=("$i") ;;
		esac
	done
	((${#CX[@]}))
}

cli_mute() { # check end ("" = unmute)
	if ! cli_checks "$1"; then
		nk_mask_words "$1"
		cli_bad "no check named \"$MT\" (see --list)"
	elif [[ -n $2 ]] && ! nk_mute_end "$2"; then
		cli_bad "\"$2\" is no time ahead: 30m, 2h, 3d, 18:30, 2027-01-31 or \"2027-01-31 18:30\""
	else
		[[ -n $2 ]] || MUTE=""
		if mute_apply "$MUTE" "${CX[@]}"; then
			if [[ -n $MUTE ]]; then toast "muted ${#CX[@]} check(s) until $MUTE" "$GR"; else toast "${#CX[@]} check(s) count again" "$GR"; fi
			cli_done 0
		elif ((! GATE_HIT)); then
			toast "$W_ERR" "$RE"
			cli_done 1
		fi
	fi
}

cli_verb() { # one of tool.conf's verbs= (act_cli, lib/tui.sh)
	local v=$1 i
	shift
	nk_os
	nk_epoch
	load_conf
	load_watch
	case $v in
	keep) # the change of an interface that waits, also from another session
		if [[ -z ${_UN_LIB_LOADED:-} || -z ${_FILES_LIB_LOADED:-} ]]; then
			cli_bad "needs lib/undo.sh and lib/files.sh from the toolbox"
		elif ! ni_pending; then
			cli_bad "no change waits to be kept: there was none, or it has been undone"
		elif ni_keep; then
			toast "✔ kept: the new settings of $NI_IF are permanent" "$GR"
			cli_done 0
		elif [[ -z $GATE ]]; then
			toast "✖ $W_ERR" "$RE"
			cli_done 1
		fi
		;;
	mute) cli_mute "$1" "$2" ;;
	unmute) cli_mute "$1" "" ;;
	schedule)
		if ! sched_ok; then
			cli_bad "$W_ERR"
		elif [[ " $SCHED_MIN " != *" $1 "* ]]; then
			cli_bad "minutes: one of $SCHED_MIN"
		elif [[ -n ${2:-} ]] && ! { nk_channels && nt_find "$2"; }; then
			cli_bad "${NT_ERR:-no channel named $2 (./cli.sh notify list)}"
		else
			sc_where "$SC_TAG"
			say "Every $1 min from $SC_WHERE${2:+, telling $2}."
			confirm_yes "  Install it? [y/N] " && sched_put "$1" "${2:-}"
		fi
		;;
	unschedule)
		if ! sched_ok; then
			cli_bad "$W_ERR"
			return
		fi
		sc_state "$SC_TAG"
		if [[ $SC_ST != on ]]; then
			cli_same "no background check is scheduled"
		else
			confirm_yes "  Remove the background check? [y/N] " && sched_put 0 "$NCHAN"
		fi
		;;
	wake)
		for ((i = 0; i < ${#WK_NAME[@]}; i++)); do
			[[ $1 == "${WK_NAME[$i]}" ]] && break
		done
		if ((i < ${#WK_NAME[@]})); then
			do_wake "${WK_NAME[$i]}" "${WK_MAC[$i]}" "${WK_BC[$i]}"
		elif wake_ok device "$1" 255.255.255.255; then
			do_wake "$MAC" "$MAC" 255.255.255.255
		else
			cli_bad "no saved device named \"$1\", and no MAC address"
		fi
		;;
	capture)
		capture_go "$1" "$2" "$3" 1000000 102400 "${4:-}"
		case $? in
		0) [[ -n $GATE ]] || { nk_bytes "$NT_CAP_BYTES" && toast "$NB in $CAP_FILE" "$GR"; } ;;
		2) cli_bad "$W_ERR" ;;
		*) ((CLI_RAN)) && toast "$W_ERR" "$YE" ;;
		esac
		;;
	esac
}

tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local i n ch out
	if [[ -z ${_CHECK_LIB_LOADED:-} ]]; then
		printf 'net: --check needs lib/check.sh from the toolbox\n' >&2
		return 3
	fi
	ck_begin net "$@" || return "$CK_RC"
	ch=$CK_CH CK_CH="" # told here, and only when a check goes down or comes back
	nk_os
	nk_epoch
	load_conf
	load_watch
	local -a names=(${CK_ONLY[@]+"${CK_ONLY[@]}"}) ask=() ix=() down=() up=()
	if ((${#names[@]} == 0)); then
		cli_checks all
		ask=(${CX[@]+"${CX[@]}"})
	fi
	# lib/check.sh prints and compares names: it gets them as they are shown.
	for ((n = 0; n < ${#names[@]}; n++)); do
		if [[ ${names[$n]} == all ]] || ! cli_checks "${names[$n]}"; then
			nk_mask_words "${names[$n]}"
			CK_ONLY[n]=$MT
			continue
		fi
		CK_HIT[n]=1
		for i in "${CX[@]}"; do
			w_names "$i"
			CK_ONLY+=("$WT") CK_HIT+=(1)
			[[ " ${ask[*]-} " == *" $i "* ]] || ask+=("$i")
		done
	done
	for i in ${ask[@]+"${ask[@]}"}; do
		nk_opt "${W_OPT[$i]}" paused 0
		if [[ $OV != 1 ]]; then
			ix+=("$i")
		elif ((${#names[@]})); then # asked for by name: silence would read as "ok"
			w_names "$i"
			ck_add unknown "$WT" "paused, not checked (t in the tool resumes it)"
		fi
	done
	if ((${#ix[@]})); then
		out=$(check_job "${ix[@]}")
		state_open all
		check_apply <<<"$out"
		if [[ -n $ch ]]; then
			tell_plan "$ch" "${ix[@]}"
			down=(${T_DN[@]+"${T_DN[@]}"}) up=(${T_UP[@]+"${T_UP[@]}"})
		fi
		save_state || printf 'net: cannot write %s: no history, and a change may be told twice\n' "$STATE_FILE" >&2
		n=0
		((${#down[@]} == 0)) || tell_send "$ch" down "${down[@]}" || n=1
		((${#up[@]} == 0)) || tell_send "$ch" up "${up[@]}" || n=$((n + 2))
		if ((n)); then # not told after all
			state_open all
			((n & 1)) && for i in "${down[@]}"; do told_set "$ch" "${W_KEY[$i]}" up; done
			((n & 2)) && for i in "${up[@]}"; do told_set "$ch" "${W_KEY[$i]}" down; done
			save_state
		fi
	fi
	for i in ${ix[@]+"${ix[@]}"}; do
		w_state "$i"
		w_names "$i"
		n="${W_KIND[$i]} $WT"
		((${#names[@]})) && n=$WT
		res_of "${W_KEY[$i]}" || RI=-1
		case $SS in
		up) ck_add ok "$n" "up" ;;
		muted) ck_add ok "$n" "muted until $MUTE" ;;
		slow) ck_add warn "$n" "${R_MSG[$RI]:-slow}" ;;
		down) ck_add crit "$n" "${R_MSG[$RI]:-down}" ;;
		*) ck_add unknown "$n" "not checked" ;;
		esac
	done
	check_links
	((WATCH_BAD)) && ck_add warn - "$WATCH_BAD line(s) of watch.conf could not be read"
	ck_end
}

print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i ms msg
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'net: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	nk_epoch
	load_conf
	load_watch
	load_state
	scan_apply <<EOF
$(scan_job)
EOF
	js_open net
	js_val state "$BK" note "${SCAN_NOTE:-}"
	if [[ $BK != ok ]]; then
		js_close
		return 1
	fi
	js_val host "$HOSTN" domain "$DOMAIN" gateway "$GW4" gateway_interface "$GW4IF" gateway_v6 "$GW6" \
		dns_servers "$DNS_SRV" dns_source "$DNS_VIA" wifi "$WIFI_SSID" proxy "$PROXY"
	js_table interfaces
	for i in ${I_ORD[@]+"${I_ORD[@]}"}; do
		i_state "$i"
		first_v4 "$i"
		js_row name "${I_NAME[$i]}" state "$SS" kind "${I_KIND[$i]}" ipv4 "$FV" gateway "${I_GW[$i]}" mac "${I_MAC[$i]}" \
			part_of "${I_PAR[$i]}" link "${I_LINK[$i]}"
	done
	js_table checks # the last results: --json probes nothing
	for ((i = 0; i < ${#W_KEY[@]}; i++)); do
		w_state "$i"
		w_names "$i"
		ms="" msg="" HS_P50="" HS_P95=""
		res_of "${W_KEY[$i]}" && ms=${R_MS[$RI]} msg=${R_MSG[$RI]} && hist_stats "${R_HIST[$RI]}"
		[[ $SS == muted ]] || MUTE=""
		js_row kind "${W_KIND[$i]}" target "$WT" label "${W_LBL[$i]:+$WN}" state "$SS" ms# "$ms" result "$msg" \
			p50_ms# "$HS_P50" p95_ms# "$HS_P95" muted_until "$MUTE"
	done
	js_table neighbours
	for ((i = 0; i < ${#NB_IP[@]}; i++)); do
		js_row ip "${NB_IP[$i]}" mac "${NB_MAC[$i]}" vendor "${NB_VEN[$i]:-}" interface "${NB_IF[$i]}" state "${NB_ST[$i]}"
	done
	js_table saved_devices
	for ((i = 0; i < ${#WK_NAME[@]}; i++)); do
		lan_seen "$i"
		js_row name "${WK_NAME[$i]}" mac "${WK_MAC[$i]}" address "$LAN_IP"
	done
	js_close
}

print_plain() {
	local i x st t gw n
	nk_epoch
	load_conf
	load_watch
	load_state
	scan_apply <<EOF
$(scan_job)
EOF
	printf '\n  %s %s\n' "NETWORK TOOLKIT" "$TOOLBOX_VERSION"
	if [[ $BK != ok ]]; then
		printf '  %s\n\n' "${SCAN_NOTE:-could not read the network setup}"
		return 1
	fi
	printf '  host %s%s · read with %s\n' "${HOSTN:--}" "${DOMAIN:+ ($DOMAIN)}" "$BKL"
	printf '\n  INTERFACES\n'
	printf '  %-28s %-10s %-6s %-20s %-18s %s\n' NAME STATE KIND IPV4 GATEWAY MAC
	for i in ${I_ORD[@]+"${I_ORD[@]}"}; do
		i_state "$i"
		first_v4 "$i"
		n=${I_NAME[$i]}
		((${#n} > 28)) && n="${n:0:27}~"
		gw=${I_GW[$i]%% *}
		printf '  %-28s %-10s %-6s %-20s %-18s %s\n' "$n" "$SS" "${I_KIND[$i]}" "${FV:--}" "${gw:--}" "${I_MAC[$i]:--}"
	done
	n=0
	for i in ${I_ORD[@]+"${I_ORD[@]}"}; do
		[[ -n ${I_PAR[$i]}${I_LINK[$i]} ]] || continue
		((n++)) || printf '\n  LINKS\n'
		printf '  %s%s  %s%s%s\n' "${I_TREE[$i]}" "${I_NAME[$i]}" "${I_LINK[$i]}" "${I_PAR[$i]:+${I_LINK[$i]:+ · }part of ${I_PAR[$i]}}" "${I_MST[$i]:+ · ${I_MST[$i]}}"
	done
	printf '\n  default route  %s%s\n' "${GW4:-none}" "${GW4IF:+ via $GW4IF}"
	[[ -n $GW6 ]] && printf '  ipv6 route     %s\n' "$GW6"
	printf '  dns servers    %s (%s)\n' "${DNS_SRV:-none}" "${DNS_VIA:-?}"
	[[ -n $WIFI_SSID ]] && printf '  wi-fi          %s on %s%s\n' "$WIFI_SSID" "$WIFI_IF" "${WIFI_SIG:+ · $WIFI_SIG}"
	printf '  proxy          %s\n' "$PROXY"
	printf '  routes         %s · neighbours %s\n' "${#RT_DST[@]}" "${#NB_IP[@]}"
	[[ -n $PUB4$PUB6 ]] && printf '  public ip      %s %s (last asked)\n' "$PUB4" "$PUB6"
	if ((${#W_KEY[@]})); then
		local -a ix=()
		for ((i = 0; i < ${#W_KEY[@]}; i++)); do
			nk_opt "${W_OPT[$i]}" paused 0
			[[ $OV == 1 ]] || ix+=("$i")
		done
		((${#ix[@]})) && check_apply <<EOF
$(check_job "${ix[@]}")
EOF
		printf '\n  CHECKS\n'
		printf '  %-5s %-40s %-9s %-7s %s\n' KIND TARGET STATE MS RESULT
		for ((i = 0; i < ${#W_KEY[@]}; i++)); do
			w_state "$i"
			w_names "$i"
			t=$WT
			((${#t} > 40)) && t="${t:0:39}~"
			x="" st=""
			if res_of "${W_KEY[$i]}"; then
				x=${R_MS[$RI]}
				st=${R_MSG[$RI]}
			fi
			printf '  %-5s %-40s %-9s %-7s %s\n' "${W_KIND[$i]}" "$t" "$SS" "${x:--}" "${st:--}"
		done
		((WATCH_BAD)) && printf '  (%s line(s) in watch.conf did not parse)\n' "$WATCH_BAD"
	fi
	if ((${#Q_NAME[@]})); then
		printf '\n  RECENT DNS LOOKUPS\n'
		for ((i = ${#Q_NAME[@]} - 1, x = 0; i >= 0 && x < 5; i--, x++)); do
			q_state "$i"
			t=${Q_ANS[$i]%%^*}
			printf '  %-6s %-34s %-9s %s\n' "${Q_TYPE[$i]}" "${Q_NAME[$i]}" "$SS" "${t#* }"
		done
	fi
	printf '\n  %s\n\n' "Run ./cli.sh net in a terminal for the interactive UI."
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

nk_epoch() { # -> EPOCH0 LOC0 (the clock and the local time, minus SECONDS)
	local s=${EPOCHSECONDS:-} d="" y mo h mi se
	if [[ -n $s ]]; then
		printf -v d '%(%Y %m %d %H %M %S)T' "$s"
		d="$s $d"
	else
		d=$(date '+%s %Y %m %d %H %M %S' 2>/dev/null)
	fi
	read -r s y mo d h mi se <<<"$d"
	[[ $s$y$mo$d$h$mi$se =~ ^[0-9]{15,}$ ]] || s=0 y=1970 mo=1 d=1 h=0 mi=0 se=0
	EPOCH0=$((s - SECONDS))
	nk_civil "$y" "$mo" "$d"
	LOC0=$((CV * 86400 + 10#$h * 3600 + 10#$mi * 60 + 10#$se - SECONDS))
}

FL_LABEL=none FL_ROOT=0 FL_CMDS=()
flush_plan() {
	if declare -F nt_flush_plan >/dev/null; then
		nt_flush_plan
		FL_LABEL=$NT_FL_LABEL FL_ROOT=$NT_FL_ROOT
		FL_CMDS=(${NT_FL_CMDS[@]+"${NT_FL_CMDS[@]}"})
	fi
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'net: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'net: the TUI needs the toolbox root (lib/ two levels up).\n' >&2
		printf 'net: ./cli.sh net --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="NETWORK TOOLKIT"
	TUI_DWG="NET-013"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	pick_sudo
	nk_epoch
	nk_os
	load_conf
	load_watch
	load_state
	flush_plan

	init_term
	refresh_size
	trap 'stop_trace_quiet; bg_cleanup; restore_term' EXIT
	trap on_signal INT TERM HUP
	printf '\e[2J\e[H'
	build_list
	start_scan

	sheet_loop

	stop_trace_quiet
	bg_cleanup
	leave_term
	((HOSTED)) || printf '\n  %sBye.%s\n\n' "$A" "$R"
	exit "$EXIT_RC"
}

stop_trace_quiet() {
	local p=""
	[[ -r $TR_PIDF ]] || return 0
	IFS= read -r p <"$TR_PIDF"
	[[ $p =~ ^[0-9]+$ ]] && kill "$p" 2>/dev/null
	rm -f -- "$TR_PIDF" 2>/dev/null
	return 0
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
		if [[ $1 != -* && -n ${_TUI_LIB_LOADED:-} ]]; then
			act_cli net "$@"
			exit $?
		fi
		printf 'net: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
