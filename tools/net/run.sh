#!/usr/bin/env bash
# ============================================================================
#  NETWORK TOOLKIT  (part of CLI TOOLBOX; shows the toolbox release version)
#  Interfaces, DNS, watched checks, trace route and network info.
#  Sheets 01 interfaces  02 dns  03 checks  04 path  05 info
#  Keys   ↑↓ / j k  move     ←→ / Tab / h l  switch sheet     1–5  a sheet
#         Enter  view · re-run query · check now · probe hop · row action
#         i new query / check / trace   e edit   d remove   c clear history
#         R run all checks (CHECKS) · ping every hop (PATH)   m compare resolvers
#         t pause a check / stop a trace   A auto-check off/30/60/300 s
#         p ping  T trace  w whois  W watch it  y copy  v raw output
#         F flush the DNS cache   P public IP (asks first)   r refresh
#         / find  ? help  s settings  q quit (toolbox: q / b back, Q quit all)
#  Flags  -l / --list   plain tables (also without a TTY); --list --json: JSON
#         --check [NAME]  problems, exit 0-3 (docs/guide.md)  -h / --help  this
#  Env    NET_WATCH NET_CONF NET_STATE override the files below, NET_IP4_URL
#         NET_IP6_URL (public IP services), NET_TIMEOUT (default 5 s)
#  Needs  ping, nslookup or dig, curl (HTTP checks), traceroute or tracert;
#         nothing leaves this machine unless you ask (offline by default)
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
CK_LIB="${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/check.sh
[[ -r $CK_LIB ]] && . "$CK_LIB"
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
SHEETS=5 # 0 interfaces  1 dns  2 checks  3 path  4 info
SHEET=0
SEL_MEM=(0 0 0 0 0)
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
SHEET_FULL=(INTERFACES DNS CHECKS PATH INFO)
SHEET_ABBR=(IF DNS CHK PATH INFO)
SHEET_COUNTED=(1 1 1 1 0)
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
CNT=(0 0 0 0 0)

NOS=""     # win | mac | linux (set by the scan; NET_OS overrides for tests)
BK=pending # pending | ok | none
BKL=""     # what the scan used ("ipconfig", "ip", "ifconfig")
SCAN_NOTE=""
LOADED=0
JOB="" # scan | check | dns | trace | hops | public
BUSY_MSG=""
SCAN_DONE_MSG=""
EPOCH0=0 # wall clock at start; now = EPOCH0 + SECONDS (no fork per frame)
LAST_AUTO=0
TO=${NET_TIMEOUT:-5}
[[ $TO =~ ^[0-9]+$ ]] && ((TO > 0 && TO <= 60)) || TO=5
IDLE_EVERY=1 # the idle tick drives auto-checks (sheet_idle)

# net.conf (key=value): interval, public, resolvers, hist
AUTO=0                              # auto-check every N seconds (0 = off)
PUBLIC=0                            # 1 = look up the public IP on every scan
RESOLVERS="1.1.1.1 8.8.8.8 9.9.9.9" # compared by m
HISTN=30                            # samples kept per check
IP4_URL=${NET_IP4_URL:-https://api.ipify.org}
IP6_URL=${NET_IP6_URL:-https://api6.ipify.org}

# Interfaces (I_ORD = display order)
I_NAME=() I_STATE=() I_KIND=() I_V4=() I_V6=() I_MAC=() I_MTU=() I_GW=()
I_DNS=() I_DHCP=() I_DESC=() I_LEASE=() I_RX=() I_TX=() I_ORD=()
# Routes and neighbours
RT_DST=() RT_GW=() RT_IF=() RT_MET=() RT_FAM=()
NB_IP=() NB_MAC=() NB_IF=() NB_ST=()
# Host-wide facts
HOSTN="" DOMAIN="" GW4="" GW4IF="" GW6="" DNS_SRV="" DNS_VIA="" PROXY=""
WIFI_IF="" WIFI_SSID="" WIFI_SIG="" WIFI_RATE="" WIFI_BAND="" WIFI_RADIO="" WIFI_CH=""
PUB4="" PUB6="" PUB_AT=0 PUB_ERR=""
# DNS queries (oldest first; shown newest first)
Q_NAME=() Q_TYPE=() Q_SRV=() Q_USED=() Q_ST=() Q_ANS=() Q_TTL=() Q_MS=()
Q_AT=() Q_TOOL=() Q_SYS=() Q_CMP=() Q_ERR=()
# Watched targets (watch.conf) and their results (by key = kind:target)
W_KIND=() W_TGT=() W_LBL=() W_OPT=() W_KEY=()
R_KEY=() R_RES=() R_MS=() R_MSG=() R_AT=() R_HIST=() R_INFO=()
WATCH_BAD=0
# Trace route
TR_TGT="" TR_IP="" TR_ST="" TR_TOOL="" TR_AT=0 TR_MSG="" TR_SEEN=0
H_N=() H_IP=() H_MS=() H_SENT=() H_RECV=() H_AVG=() H_HIST=()
INFO_ROWS=("Hostname" "Default route" "DNS resolvers" "Public IP" "Wi-Fi"
	"Routes" "Neighbours" "Proxy" "DNS cache" "Outside traffic")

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

nk_valid_url() { # url -> 0 for http(s)://host[...] without spaces or quotes
	# The pattern lives in a variable: quoted characters inside [[ =~ ]]
	# are treated differently across bash 3.2 and 5.
	local re='^https?://[^[:space:]"`<>]+$'
	[[ $1 =~ $re && $1 != *\'* ]]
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
load_conf() {
	local line k v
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
		hist) [[ $v =~ ^[0-9]+$ ]] && ((v >= 5 && v <= 200)) && HISTN=$v ;;
		esac
	done <"$CONF_FILE"
}

save_conf() {
	{
		printf '# Network Toolkit options (edited by the tool: A, P)\n'
		printf 'interval=%s\npublic=%s\nresolvers=%s\nhist=%s\n' "$AUTO" "$PUBLIC" "$RESOLVERS" "$HISTN"
	} >"$CONF_FILE" 2>/dev/null
}

# watch.conf: one target per line, `kind|target|label|options`.
#   kind     ping | tcp | http | dns
#   target   ping: host · tcp: host:port · http: http(s)://… · dns: name
#   label    free text shown instead of the target (may be empty)
#   options  key=value pairs separated by ";" (all optional):
#            timeout=S  slow=MS  paused=1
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

load_watch() {
	local line k t l o
	W_KIND=() W_TGT=() W_LBL=() W_OPT=() W_KEY=()
	WATCH_BAD=0
	[[ -r $WATCH_FILE ]] || return 0
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		nk_trim line "$line"
		[[ -z $line || $line == \#* ]] && continue
		IFS='|' read -r k t l o <<<"$line"
		nk_trim k "$k"
		nk_trim t "$t"
		nk_trim l "$l"
		nk_trim o "$o"
		if ! watch_valid "$k" "$t" || [[ " ${W_KEY[*]-} " == *" $k:$t "* ]]; then
			# invalid, or the same kind+target twice (results are kept per target)
			WATCH_BAD=$((WATCH_BAD + 1))
			continue
		fi
		W_KIND+=("$k") W_TGT+=("$t") W_LBL+=("$l") W_OPT+=("$o") W_KEY+=("$k:$t")
	done <"$WATCH_FILE"
}

save_watch() { # rewrite watch.conf from W_* (comments above the first target kept)
	local i head="" line tmp="${WATCH_FILE}.tmp.$$"
	gate "write $WATCH_FILE" || return 1
	if [[ -r $WATCH_FILE ]]; then
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			[[ -z $line || $line == \#* ]] || break
			head+="$line"$'\n'
		done <"$WATCH_FILE"
	fi
	[[ -n $head ]] || head="$WATCH_HEAD"$'\n'
	{
		printf '%s' "$head"
		for ((i = 0; i < ${#W_KIND[@]}; i++)); do
			printf '%s|%s|%s|%s\n' "${W_KIND[$i]}" "${W_TGT[$i]}" "${W_LBL[$i]}" "${W_OPT[$i]}"
		done
	} >"$tmp" 2>/dev/null || return 1
	# cat over the old file keeps its owner and mode; no mv fork either way.
	cat "$tmp" >"$WATCH_FILE" 2>/dev/null || {
		rm -f -- "$tmp"
		return 1
	}
	rm -f -- "$tmp"
}

# state.conf: results and history that survive a restart (tool-written).
#   H|key|res|ms|msg|at|hist|info      one per watched target
#   Q|name|type|srv|used|st|ans|ttl|ms|at|tool|sys|cmp|err   DNS history
#   U|v4|v6|at                         the last public-IP answer
load_state() {
	local tag a b c d e f g h i j k l m n
	[[ -r $STATE_FILE ]] || return 0
	R_KEY=() R_RES=() R_MS=() R_MSG=() R_AT=() R_HIST=() R_INFO=()
	Q_NAME=() Q_TYPE=() Q_SRV=() Q_USED=() Q_ST=() Q_ANS=() Q_TTL=() Q_MS=()
	Q_AT=() Q_TOOL=() Q_SYS=() Q_CMP=() Q_ERR=()
	while IFS='|' read -r tag a b c d e f g h i j k l m n; do
		case $tag in
		H)
			[[ $e =~ ^[0-9]+$ ]] || e=0
			R_KEY+=("$a") R_RES+=("$b") R_MS+=("$c") R_MSG+=("$d") R_AT+=("$e") R_HIST+=("$f") R_INFO+=("$g")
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

save_state() {
	local i keep=" " start=0
	for ((i = 0; i < ${#W_KEY[@]}; i++)); do keep+="${W_KEY[$i]} "; done
	((${#Q_NAME[@]} > 40)) && start=$((${#Q_NAME[@]} - 40))
	{
		printf '# Network Toolkit state (written by the tool)\n'
		for ((i = 0; i < ${#R_KEY[@]}; i++)); do
			[[ $keep == *" ${R_KEY[$i]} "* ]] || continue
			printf 'H|%s|%s|%s|%s|%s|%s|%s\n' "${R_KEY[$i]}" "${R_RES[$i]}" "${R_MS[$i]}" \
				"${R_MSG[$i]}" "${R_AT[$i]}" "${R_HIST[$i]}" "${R_INFO[$i]}"
		done
		for ((i = start; i < ${#Q_NAME[@]}; i++)); do
			printf 'Q|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "${Q_NAME[$i]}" "${Q_TYPE[$i]}" \
				"${Q_SRV[$i]}" "${Q_USED[$i]}" "${Q_ST[$i]}" "${Q_ANS[$i]}" "${Q_TTL[$i]}" "${Q_MS[$i]}" \
				"${Q_AT[$i]}" "${Q_TOOL[$i]}" "${Q_SYS[$i]}" "${Q_CMP[$i]}" "${Q_ERR[$i]}"
		done
		[[ -n $PUB4$PUB6 ]] && printf 'U|%s|%s|%s\n' "$PUB4" "$PUB6" "$PUB_AT"
	} >"$STATE_FILE" 2>/dev/null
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
			wait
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
	[[ -z $proxy ]] && proxy=${HTTPS_PROXY:-${https_proxy:-${HTTP_PROXY:-${http_proxy:-}}}}
	[[ -n $proxy && $proxy != direct* && $proxy != system:* ]] && proxy="env: $proxy"
	[[ -z $proxy ]] && proxy="none"
	nk_safe "$proxy"
	proxy=$SV
	printf 'B|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$NOS" "$bk" "${HOSTN//|/!}" "${DOMAIN//|/!}" \
		"$GW4" "$GW4IF" "$GW6" "$DNS_SRV" "$via" "$proxy" "$note"
	while IFS= read -r l || [[ -n $l ]]; do printf '%s\n' "$l"; done <"$out"
	((PUBLIC)) && [[ -z ${NET_FIXTURES:-} ]] && public_job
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
	c=(curl -sS -o "$b.body" -D "$b.hdr" --max-time "$to" -A "cli-toolbox-net/1"
		-w '%{http_code}|%{time_namelookup}|%{time_connect}|%{time_appconnect}|%{time_starttransfer}|%{time_total}|%{num_redirects}|%{url_effective}|%{size_download}|%{remote_ip}')
	[[ $fol != 0 ]] && c+=(-L --max-redirs 10)
	[[ $ins == 1 ]] && c+=(-k)
	case $meth in
	GET) ;;
	HEAD) c+=(-I) ;;
	*) c+=(-X "$meth") ;;
	esac
	[[ -n $hdr ]] && c+=(-H "$hdr")
	if [[ -n ${NET_FIXTURES:-} ]]; then
		nk_cap_dns "$d.hdr" http hdr
		nk_cap_dns "$d.body" http body
		out=""
		[[ -r $NET_FIXTURES/http.w ]] && IFS= read -r out <"$NET_FIXTURES/http.w"
		rc=0
	else
		out=$(cd "$TD" && nk_w "${c[@]}" "$u" 2>"$b.err")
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
	http) check_http "$i" ;;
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

# --- Applying job output (fork-free) ------------------------------------------------
scan_apply() { # stdin: scan_job output
	local tag a b c d e f g h i j k l m n got=0 x y
	local -a rdn=() rdv=() o0=() o1=() o2=() o3=() o4=()
	I_NAME=() I_STATE=() I_KIND=() I_V4=() I_V6=() I_MAC=() I_MTU=() I_GW=()
	I_DNS=() I_DHCP=() I_DESC=() I_LEASE=() I_RX=() I_TX=() I_ORD=()
	RT_DST=() RT_GW=() RT_IF=() RT_MET=() RT_FAM=()
	NB_IP=() NB_MAC=() NB_IF=() NB_ST=()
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
		A) NB_IP+=("$a") NB_MAC+=("$b") NB_IF+=("$c") NB_ST+=("$d") ;;
		W) WIFI_IF=$a WIFI_SSID=$b WIFI_SIG=$c WIFI_RATE=$d WIFI_BAND=$e WIFI_RADIO=$f WIFI_CH=$g ;;
		R) rdn+=("$a") rdv+=("$b") ;;
		U) public_apply_line "$a" "$b" "$c" "$d" ;;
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
	I_ORD=(${o0[@]+"${o0[@]}"} ${o1[@]+"${o1[@]}"} ${o2[@]+"${o2[@]}"} ${o3[@]+"${o3[@]}"} ${o4[@]+"${o4[@]}"})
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
		watch_of "$key" && n=${W_LBL[$WI]:-${W_TGT[$WI]}} || n=$key
		if [[ $res == fail && ($old == ok || $old == warn) ]]; then
			CHG_DOWN+="${CHG_DOWN:+, }$n"
		elif [[ $old == fail && $res != fail ]]; then
			CHG_UP+="${CHG_UP:+, }$n"
		fi
	done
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
		if ((rc == 0)) && scan_apply <"$BG_OUT"; then
			[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
		else
			toast "could not read the network setup — press r to retry" "$RE"
		fi
		;;
	check)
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
		local n=${W_LBL[$WI]:-${W_TGT[$WI]}}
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
sheet_idle() { # auto-checks: every AUTO seconds, quietly (lib idle tick)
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
	if [[ ${I_STATE[$i]} != up ]]; then
		SS=down SC2=d
		[[ ${I_KIND[$i]} == wifi || ${I_KIND[$i]} == eth ]] && SS=unplugged
	elif ! if_has_addr "$i"; then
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
	esac
	[[ -n $SS ]] || SS="-"
}

first_v4() { # iface index -> FV (first IPv4 without the prefix, "" none)
	FV=${I_V4[$1]%% *}
	FV=${FV%/*}
}

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=("INTERFACE ADDRESS" STATE KIND GATEWAY:16 IN:9:r OUT:9:r DNS:24 MAC:17 MTU:5:r ADAPTER:40) ;;
	1) COLH=("LOOKUP" RESULT TIME ASKED:20 TTL:7:r WHEN:10:r SYSTEM:10) ;;
	2) COLH=(TARGET STATE TIME KIND:6 CHECKED:10:r MESSAGE:36 ADDRESS:40) ;;
	3) COLH=("HOP ADDRESS" STATE TRACE REPLIES:7:r AVERAGE:7:r) ;;
	4) COLH=(ITEM STATE "" VALUE:60) ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1 a="" b=""
	case $SHEET in
	0)
		[[ -n ${I_RX[i]} ]] && nk_bytes "${I_RX[i]}" && a=$NB
		[[ -n ${I_TX[i]} ]] && nk_bytes "${I_TX[i]}" && b=$NB
		ROWC=("${I_GW[i]%% *}" "$a" "$b" "${I_DNS[i]}" "${I_MAC[i]}" "${I_MTU[i]}" "${I_DESC[i]}")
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
		ROWC=("${W_KIND[i]}" "$a" "$b" "${W_TGT[i]}")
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
		esac
		ROWC=("${a# · }")
		;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i nm aux hay nocase=0 a n
	CNT=("${#I_NAME[@]}" "${#Q_NAME[@]}" "${#W_KEY[@]}" "${#H_N[@]}" "")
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
				add_row "$i" "$nm" "$SS" "$SC2" "${I_KIND[$i]}" \
					"${I_NAME[$i]} ${I_V4[$i]} ${I_V6[$i]} ${I_MAC[$i]} ${I_KIND[$i]} ${I_DESC[$i]} $SS"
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
			nm=${W_LBL[$i]:-${W_TGT[$i]}}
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
		dl_wrap "$TX" "Ask any record type (A, AAAA, CNAME, MX, TXT, NS, SOA, CAA, SRV, PTR) from the system resolver or a server you name; m compares the answer across resolvers (${RESOLVERS})."
		DL+=("")
		dl_keys "i|new lookup"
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
			dl_keys "i|new trace"
		fi
		;;
	esac
}

det_iface() {
	local i=$1 v
	i_state "$i"
	det_head "${I_NAME[$i]}"
	det_state "$SC2" "$SS"
	v=${I_KIND[$i]}
	case $v in eth) v=ethernet ;; wifi) v=Wi-Fi ;; virt) v=virtual ;; lo) v=loopback ;; vpn) v=tunnel/VPN ;; bt) v=bluetooth ;; esac
	det_field type "$v"
	[[ -n ${I_DESC[$i]} ]] && det_field adapter "${I_DESC[$i]}"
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
	det_if_traffic "$i"
	cta_mark
	dl_cta "$SC2" "$SS" "view raw"
	if [[ -n ${I_GW[$i]} ]]; then
		dl_keys "p|ping gateway" "W|watch gateway" "T|trace" "y|copy ip" "v|raw"
	else
		dl_keys "y|copy ip" "v|raw" "F|flush dns"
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
	dl_keys "m|compare" "i|new" "p|ping" "T|trace" "W|watch" "w|whois" "y|copy" "d|remove"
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
	local s sum=0
	HS_N=0 HS_FAIL=0 HS_MIN="" HS_AVG="" HS_MAX="" HS_CODES=""
	for s in $1; do
		HS_N=$((HS_N + 1))
		if ((s < 0)); then
			HS_FAIL=$((HS_FAIL + 1))
			HS_CODES+=r
			continue
		fi
		HS_CODES+=g
		sum=$((sum + s))
		[[ -z $HS_MIN || $s -lt $HS_MIN ]] && HS_MIN=$s
		[[ -z $HS_MAX || $s -gt $HS_MAX ]] && HS_MAX=$s
	done
	((HS_N - HS_FAIL > 0)) && HS_AVG=$((sum / (HS_N - HS_FAIL)))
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
	det_head "${W_LBL[$i]:-${W_TGT[$i]}}"
	det_state "$SC2" "$SS"
	det_field check "$k ${W_TGT[$i]}"
	[[ -n ${W_OPT[$i]} ]] && det_field options "${W_OPT[$i]}"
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
			[[ -n $fin && $fin != "${W_TGT[$i]}" ]] && det_field final "$fin"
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
	dl_keys "R|all" "t|pause" "e|edit" "d|remove" "v|verbose" "c|clear" "A|auto"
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
	cta_mark
	dl_cta "$SC2" "$SS" "probe every hop"
	if [[ $TR_ST == running ]]; then
		dl_keys "t|stop" "p|ping" "w|whois"
	else
		dl_keys "R|probe" "i|new trace" "p|ping" "W|watch" "w|whois" "y|copy"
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
		dl_wrap "$DI" "curl (HTTP checks, public IP) honours the http_proxy / https_proxy variables."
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
	esac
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
	esac
	det_trim "${1:-0}"
}

prim_label() { # -> PRIM, what Enter does for the selection
	if ! sel_gi; then
		case $SHEET in
		1) PRIM="new lookup" ;; 2) PRIM="add a check" ;; 3) PRIM="new trace" ;; *) PRIM=refresh ;;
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
		5 | 6) PRIM=view ;; 8) PRIM=flush ;; 9) PRIM=change ;; *) PRIM=view ;;
		esac
		;;
	esac
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("p|ping gw" "W|watch gw" "T|trace" "y|copy" "v|raw" "F|flush dns") ;;
	1) KK=("i|new" "m|compare" "d|remove" "p|ping" "T|trace" "W|watch" "w|whois" "c|clear") ;;
	2) KK=("R|run all" "i|add" "e|edit" "t|pause" "d|remove" "A|auto" "v|verbose" "c|clear") ;;
	3)
		if [[ $TR_ST == running ]]; then
			KK=("t|stop" "p|ping" "w|whois")
		else
			KK=("i|new trace" "R|probe" "p|ping" "W|watch" "w|whois" "d|clear")
		fi
		;;
	4) KK=("P|public ip" "F|flush dns" "A|auto" "v|view" "i|lookup") ;;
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
	*) CNP="" ;;
	esac
}

header_right2() { # cols -> H2 / H2P
	local mode=offline
	((AUTO)) && mode="auto ${AUTO}s"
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
		if ((AUTO || PUBLIC)); then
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
	set -- "${1%.exe}" "${@:2}"
	SHOWN=$pre
	for w in "$@"; do
		case $w in
		*[[:space:]\"\'\$\>\<\|\;\&]* | "") SHOWN+="'${w//\'/\'\\\'\'}' " ;;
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
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}5${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      the action the footer shows"
		"${B}/${R}              search this sheet"
		"${B}r${R}              re-read interfaces and routes"
		""
		"${A}dns${R}            ${B}i${R} new lookup ${DI}·${R} ${B}m${R} compare resolvers ${DI}·${R} ${B}c${R} clear"
		"${A}checks${R}         ${B}i${R} add ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}E${R} watch.conf ${DI}·${R} ${B}t${R} pause"
		"               ${B}R${R} run all ${DI}·${R} ${B}A${R} auto 30/60/300 s ${DI}·${R} ${B}v${R} verbose"
		"${A}path${R}           ${B}i${R} new trace ${DI}·${R} ${B}t${R} stop ${DI}·${R} ${B}R${R} ping every hop"
		"${A}anywhere${R}       ${B}p${R} ping ${DI}·${R} ${B}T${R} trace ${DI}·${R} ${B}W${R} watch it ${DI}·${R} ${B}w${R} whois"
		"               ${B}y${R} copy ${DI}·${R} ${B}F${R} flush DNS ${DI}·${R} ${B}P${R} public IP"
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
	if ! ut_clip "$SY"; then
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
	*)
		not_here W "already a check — e edits it"
		return
		;;
	esac
	watch_add "$k" "$t" "$l" "$o"
	case $? in
	0) toast "✔ watching $t — CHECKS sheet, Enter checks it" "$GR" ;;
	1) toast "$t is already watched" "$YE" ;;
	*) toast "could not write $WATCH_FILE" "$RE" ;;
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
			printf '  http_proxy=%s\n  https_proxy=%s\n  no_proxy=%s\n' "${http_proxy:-${HTTP_PROXY:-}}" \
				"${https_proxy:-${HTTPS_PROXY:-}}" "${no_proxy:-${NO_PROXY:-}}"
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

raw_check() { # index : run the check verbosely in the open terminal
	local i=$1 t=${W_TGT[$1]} o=${W_OPT[$1]} h p
	local -a c
	case ${W_KIND[$i]} in
	http)
		nk_opt "$o" timeout 10
		c=(curl -sS -v -o /dev/null --max-time "$OV")
		nk_opt "$o" follow 1
		[[ $OV != 0 ]] && c+=(-L --max-redirs 10)
		nk_opt "$o" insecure 0
		[[ $OV == 1 ]] && c+=(-k)
		term_open "HTTP — $t"
		run_read nk_w "${c[@]}" "$t"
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
	printf '%-40s %-20s %-24s %s\n' ADDRESS MAC INTERFACE STATE
	for ((x = 0; x < ${#NB_IP[@]}; x++)); do
		printf '%-40s %-20s %-24s %s\n' "${NB_IP[$x]}" "${NB_MAC[$x]:--}" "${NB_IF[$x]:--}" "${NB_ST[$x]:--}"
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
		PUBLIC=1
		save_conf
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
	printf '  public IP       %s\n\n' "$( ((PUBLIC)) && printf 'looked up on every scan' || printf 'only when you ask (P)')"
	printf '  Lookups, checks and traces always run when you ask for them.\n\n'
	ask a "  [o]ffline (auto-checks and public IP off), [p]ublic IP on every scan, Enter keeps "
	case $a in
	[oO]*)
		AUTO=0 PUBLIC=0
		save_conf
		term_close "offline mode: nothing runs on its own" "$GR"
		;;
	[pP]*)
		PUBLIC=1
		save_conf
		term_close "public IP lookup on every scan" "$YE"
		;;
	*) term_close ;;
	esac
}

do_auto() { # A
	case $AUTO in 0) AUTO=30 ;; 30) AUTO=60 ;; 60) AUTO=300 ;; *) AUTO=0 ;; esac
	save_conf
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
	4) if sel_gi && ((GI == 2)); then new_lookup; else not_here i "i adds on DNS, CHECKS and PATH"; fi ;;
	*) not_here i "i adds on DNS, CHECKS and PATH" ;;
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
	if [[ "$k:$v" != "$curkey" ]] && watch_of "$k:$v"; then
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
		k=${W_KIND[$i]} v=${W_TGT[$i]} l=${W_LBL[$i]} o=${W_OPT[$i]} curkey=${W_KEY[$i]}
		[[ -n $o && $o != paused=1 ]] && more=y
		term_open "Edit check — ${l:-$v}"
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
	if ((i >= 0)); then
		W_KIND[i]=$k W_TGT[i]=$v W_LBL[i]=$l W_OPT[i]=$newo W_KEY[i]="$k:$v"
	else
		W_KIND+=("$k") W_TGT+=("$v") W_LBL+=("$l") W_OPT+=("$newo") W_KEY+=("$k:$v")
	fi
	if ! save_watch; then
		load_watch
		term_close "could not write $WATCH_FILE" "$RE"
		return
	fi
	load_watch
	printf '\n  %s|%s|%s|%s\n' "$k" "$v" "$l" "$newo"
	ask a "  Check it now? [Y/n] "
	term_close "✔ saved ${l:-$v}" "$GR"
	build_list
	restore_sel "$k:$v"
	if [[ $a != [nN]* ]] && watch_of "$k:$v" && job_free; then start_checks "$k:$v" "$WI"; fi
}

do_edit() { # e
	((SHEET == 2)) || {
		not_here e "e edits a check (CHECKS sheet)"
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
	[[ -e $WATCH_FILE ]] || printf '%s\n' "$WATCH_HEAD" >"$WATCH_FILE"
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
		local i=$GI n=${W_LBL[$GI]:-${W_TGT[$GI]}} x
		term_open "Remove check — $n"
		printf '  %s|%s|%s|%s\n\n' "${W_KIND[$i]}" "${W_TGT[$i]}" "${W_LBL[$i]}" "${W_OPT[$i]}"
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
			term_close "could not write $WATCH_FILE" "$RE"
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
	*) not_here d "d removes lookups, checks and traces" ;;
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
			save_state
		fi
		build_list
		toast "history cleared for ${W_LBL[$GI]:-${W_TGT[$GI]}}" "$MU"
		;;
	*) not_here c "c clears lookups (DNS) or a check's history (CHECKS)" ;;
	esac
}

do_toggle() { # t
	case $SHEET in
	2)
		sel_gi || return
		local o=${W_OPT[$GI]} n=${W_LBL[$GI]:-${W_TGT[$GI]}} new="" p it
		nk_opt "$o" paused 0
		p=$OV
		local IFS=';'
		for it in $o; do [[ $it == paused=* || -z $it ]] || new+="${new:+;}$it"; done
		unset IFS
		[[ $p == 1 ]] || new+="${new:+;}paused=1"
		W_OPT[GI]=$new
		if save_watch; then
			load_watch
			build_list
			if [[ $p == 1 ]]; then toast "resumed $n" "$GR"; else toast "paused $n (auto-checks and R skip it)" "$MU"; fi
		else
			load_watch
			toast "could not write $WATCH_FILE" "$RE"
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
	*) not_here t "t pauses a check (CHECKS) or stops a trace (PATH)" ;;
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

do_compare() { # m
	((SHEET == 1)) || {
		not_here m "m compares resolvers for a DNS lookup"
		return
	}
	sel_gi || return
	job_free || return
	start_dns "${Q_NAME[$GI]}" "${Q_TYPE[$GI]}" "${Q_SRV[$GI]}" compare
}

activate() { # Enter / o / second click
	if ! sel_gi; then
		case $SHEET in
		1) new_lookup ;;
		2) check_form -1 ;;
		3) new_trace ;;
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
		*) do_raw ;;
		esac
		;;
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
tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local i n
	if [[ -z ${_CHECK_LIB_LOADED:-} ]]; then
		printf 'net: --check needs lib/check.sh from the toolbox\n' >&2
		return 3
	fi
	ck_begin net "$@" || return "$CK_RC"
	load_conf
	load_watch
	load_state
	scan_apply <<EOF
$(scan_job)
EOF
	local -a ix=()
	for ((i = 0; i < ${#W_KEY[@]}; i++)); do
		ck_want "${W_TGT[$i]}" || continue
		nk_opt "${W_OPT[$i]}" paused 0
		[[ $OV == 1 ]] || ix+=("$i")
	done
	((${#ix[@]})) && check_apply <<EOF
$(check_job "${ix[@]}")
EOF
	for i in ${ix[@]+"${ix[@]}"}; do
		w_state "$i"
		n="${W_KIND[$i]} ${W_TGT[$i]}"
		((${#CK_ONLY[@]})) && n=${W_TGT[$i]}
		res_of "${W_KEY[$i]}" || RI=-1
		case $SS in
		up) ck_add ok "$n" "up" ;;
		slow) ck_add warn "$n" "${R_MSG[$RI]:-slow}" ;;
		down) ck_add crit "$n" "${R_MSG[$RI]:-down}" ;;
		*) ck_add unknown "$n" "not checked" ;;
		esac
	done
	((WATCH_BAD)) && ck_add warn - "$WATCH_BAD line(s) of watch.conf could not be read"
	ck_end
}

print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i ms msg
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'net: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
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
		js_row name "${I_NAME[$i]}" state "$SS" kind "${I_KIND[$i]}" ipv4 "$FV" gateway "${I_GW[$i]}" mac "${I_MAC[$i]}"
	done
	js_table checks # the last results: --json probes nothing
	for ((i = 0; i < ${#W_KEY[@]}; i++)); do
		w_state "$i"
		ms="" msg=""
		res_of "${W_KEY[$i]}" && ms=${R_MS[$RI]} msg=${R_MSG[$RI]}
		js_row kind "${W_KIND[$i]}" target "${W_TGT[$i]}" state "$SS" ms# "$ms" result "$msg"
	done
	js_close
}

print_plain() {
	local i x st t gw n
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
			t=${W_TGT[$i]}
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
}

nk_epoch() { # -> EPOCH0 (wall clock minus SECONDS)
	if [[ -n ${EPOCHSECONDS:-} ]]; then
		EPOCH0=$((EPOCHSECONDS - SECONDS))
	else
		local d
		d=$(date +%s 2>/dev/null)
		[[ $d =~ ^[0-9]+$ ]] || d=0
		EPOCH0=$((d - SECONDS))
	fi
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
