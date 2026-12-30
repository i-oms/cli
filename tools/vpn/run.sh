#!/usr/bin/env bash
# ============================================================================
#  VPN MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  WireGuard tunnels, peers and configs, and the Tailscale tailnet.
#  Sheets 01 tunnels   02 peers   03 configs   04 system
#  Keys   ↑↓ / j k  move        ←→ / Tab / h l  switch sheet
#         Enter  main action: tunnel → its peers · peer → ping · config → view
#         t up/down  x exit node  i new peer  e edit  K rotate the key
#         d remove a peer  p ping  y copy key / IP  v view  S rescan as root
#         O open firewall / net   r refresh  / find  ? help  s settings
#         q quit;  from the toolbox: q / b back,  Q / Ctrl-C quit all
#  Mouse  click row = select · click again = Enter · wheel = scroll
#  Flags  -l / --list   plain tables (also without a TTY); --list --json: JSON
#         --check [NAME]  problems, exit 0-3 (docs/guide.md)  -h / --help  this
#  Env    VPN_WG_DIR config folder (/etc/wireguard); VPN_FIXTURES=DIR
#         replays recorded output (tests only)
#  Needs  wg + wg-quick (wireguard-tools) and/or tailscale; root for wg.
#  Config settings.conf next to this script (saved by s)
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "VPN Manager needs bash."
	exit 1
}

SELF="${BASH_SOURCE[0]}"
# This script's folder without forking (see the nginx tool for why).
SCRIPT_DIR=${BASH_SOURCE[0]%/*}
[[ $SCRIPT_DIR == "${BASH_SOURCE[0]}" ]] && SCRIPT_DIR=.
[[ -n $SCRIPT_DIR ]] || SCRIPT_DIR=/
if [[ -d $PWD && -x $PWD ]] && CDPATH='' cd -- "$SCRIPT_DIR" 2>/dev/null; then
	SCRIPT_DIR=$PWD
	CDPATH='' cd -- "$OLDPWD" 2>/dev/null
elif [[ $SCRIPT_DIR != /* ]]; then
	SCRIPT_DIR=$PWD/$SCRIPT_DIR
fi
SETTINGS_FILE="${SCRIPT_DIR}/settings.conf"

# Shared TUI runtime and data libraries, resolved from this script. A lone
# copy of this folder still prints its tables with --list (Tailscale needs
# lib/util.sh's JSON flattener; without it that part says so).
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
# shellcheck source=../../lib/net.sh
[[ -r ${SCRIPT_DIR}/../../lib/net.sh ]] && . "${SCRIPT_DIR}/../../lib/net.sh"
# shellcheck source=../../lib/util.sh
[[ -r ${SCRIPT_DIR}/../../lib/util.sh ]] && . "${SCRIPT_DIR}/../../lib/util.sh"
CK_LIB="${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/check.sh
[[ -r $CK_LIB ]] && . "$CK_LIB"
# shellcheck source=../../lib/dates.sh
[[ -r ${SCRIPT_DIR}/../../lib/dates.sh ]] && . "${SCRIPT_DIR}/../../lib/dates.sh"
[[ -n ${_NT_LIB_LOADED:-} ]] || nt_nopc() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$@"; }
[[ -n ${_NT_LIB_LOADED:-} ]] || nt_ssh_session() { NT_SSH=0 NT_SSH_IN=0; } # lone copy: no SSH detection

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

# --- State ------------------------------------------------------------------
SHEETS=4 # 0 tunnels  1 peers  2 configs  3 system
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
TUI_NAME="VPN Manager"
SUBTITLE="wireguard, tailscale"
SHEET_FULL=(TUNNELS PEERS CONFIGS SYSTEM)
SHEET_ABBR=(TUN PEER CONF SYS)
SHEET_COUNTED=(1 1 1 0)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="refresh"
MARKS=" " # no multi-select in this tool
NMARK=0
F_MK=()

LOADED=0
JOB="" # scan | act
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
CNT=(0 0 0 0)
FX=${VPN_FIXTURES:-}
VP_TD="" # an action's 0700 temp folder (key material); removed on exit

# What the scan found (O / R / X / Z lines)
VP_OS=""   # linux | macos | windows | other
WG=""      # wg binary ("" = not installed)
WGQ=""     # wg-quick
TS=""      # tailscale CLI
WGEXE=""   # wireguard.exe (Windows)
VP_DIR=""  # the WireGuard config folder
VP_VIA=""  # how the scan reached root-only data: root | sudo | admin | none
WG_ST=""   # ok | denied | missing
WG_ERR=""  # why the dump could not be read
CONF_ST="" # ok | denied | none | unreadable
TS_ST=""   # ok | down | nolib | "" (not installed)
TS_ERR=""
NOW=0       # the scan's clock (epoch seconds)
TS_STATE="" # Running | Stopped | NeedsLogin | …
TS_NET=""   # tailnet name
TS_HOST=""  # this node's host name
SSH_DEV=""  # the interface that leads back to this session's client; "" = not known
TS_IPS=""   # this node's tailnet addresses
TS_DNS=""
TS_VER=""
TS_HEALTH=""
TS_AUTH="" # a login URL while it waits for one

# Tunnels: one per WireGuard interface or config, plus the tailnet
T_BK=() T_NAME=() T_IF=() T_UP=() T_ADDR=() T_PORT=() T_PUB=() T_NPEER=()
T_RX=() T_TX=() T_HS=() T_CONF=() T_AUTO=()
# Peers: WireGuard peers (live, or from a config while it is down) and
# Tailscale nodes
P_BK=() P_TUN=() P_NAME=() P_PUB=() P_EP=() P_ALLOW=() P_HS=() P_RX=() P_TX=()
P_KA=() P_ON=() P_OS=() P_DNS=() P_EXIT=() P_RELAY=() P_CUR=() P_LAST=() P_LIVE=()
# Configs (*.conf in the config folder; names only on Windows)
C_NAME=() C_PATH=() C_MODE=() C_UID=() C_ADDR=() C_PORT=() C_NPEER=() C_DNS=()
C_PRIV=() C_PUB=() C_AUTO=() C_TI=()
# Peers named in the configs (N lines), matched to live peers by key
N_CONF=() N_PUB=() N_NAME=() N_ALLOW=() N_EP=() N_KA=()
# System rows
Y_KEY=() Y_VAL=() Y_SC=() Y_NOTE=() Y_JT=()

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

# --- Library-free core (works for --list from a lone folder) ----------------
# `wg show all dump` -> I|iface|public key|listen port and
# P|iface|public key|endpoint|allowed ips|handshake|rx|tx|keepalive.
# The interface's private key ($2 of a 5-field line) and every preshared key
# ($3 of a 9-field line) are dropped here, before bash ever sees them.
VP_DUMP_AWK='BEGIN { FS = "\t" }
NF == 5 { print "I|" $1 "|" $3 "|" $4; next }
NF == 9 { print "P|" $1 "|" $2 "|" $4 "|" $5 "|" $6 "|" $7 "|" $8 "|" $9 }'

# wg-quick configs -> C|name|addresses|listen port|peers|dns|has a private key
# and N|config|public key|peer name|allowed ips|endpoint|keepalive. A peer's
# name is a "# Name = …" / "# Client: …" comment above or inside its block.
# PrivateKey and PresharedKey lines are never printed.
VP_CONF_AWK='
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t\r]+$/, "", s); gsub(/\|/, "!", s); gsub(/[\001-\037\177]/, "?", s); return s }
function flush_peer() {
	if (inpeer) print "N|" cname "|" pk "|" pn "|" pa "|" pe "|" pka
	inpeer = 0; pk = ""; pn = ""; pa = ""; pe = ""; pka = ""
}
function emitc() { print "C|" cname "|" addr "|" port "|" np "|" dns "|" hasp }
FNR == 1 {
	flush_peer()
	if (cname != "") emitc()
	cname = FILENAME; sub(/^.*\//, "", cname); sub(/\.conf$/, "", cname)
	addr = ""; port = ""; dns = ""; cm = ""; np = 0; hasp = 0
}
{ line = $0; sub(/\r$/, "", line) }
line ~ /^[ \t]*[#;]/ {
	c = line; sub(/^[ \t]*[#;]+[ \t]*/, "", c)
	if (match(c, /^(Name|name|NAME|Client|client|friendly_name|FriendlyName)[ \t]*[:=][ \t]*/)) {
		cm = trim(substr(c, RLENGTH + 1))
		# Before a block'"'"'s first key line the comment names that block.
		# After a key line it waits: a key line that follows gives it to
		# this block, a [Peer] header that follows to the next one.
		if (inpeer && pn == "" && nk == 0) { pn = cm; cm = "" }
	}
	next
}
line ~ /^[ \t]*\[/ {
	flush_peer()
	if (tolower(line) ~ /^[ \t]*\[peer\]/) { inpeer = 1; pn = cm; np++ }
	cm = ""; nk = 0
	next
}
{
	i = index(line, "="); if (!i) next
	k = tolower(trim(substr(line, 1, i - 1))); v = substr(line, i + 1)
	sub(/#.*$/, "", v); v = trim(v) # wg-quick ignores an inline comment
	nk++
	if (cm != "") { if (inpeer && pn == "") pn = cm; cm = "" }
}
k == "privatekey" { if (!inpeer) hasp = 1; next }
k == "presharedkey" { next }
inpeer && k == "publickey" { pk = v; next }
inpeer && k == "allowedips" { pa = pa (pa == "" ? "" : ",") v; gsub(/[ \t]/, "", pa); next }
inpeer && k == "endpoint" { pe = v; next }
inpeer && k == "persistentkeepalive" { pka = v; next }
!inpeer && k == "address" { addr = addr (addr == "" ? "" : ",") v; gsub(/[ \t]/, "", addr); next }
!inpeer && k == "listenport" { port = v; next }
!inpeer && k == "dns" { dns = v; next }
!inpeer && k == "postup" && tolower(v) ~ /private-key/ { hasp = 1; next }
END { flush_peer(); if (cname != "") emitc() }'

# Run in the config folder (as root when it needs root): the file modes, the
# configs, the public key of each (its PrivateKey line piped straight into
# `wg pubkey`, never into a variable) and the macOS utun names.
VP_CONF_SH='d=$1 p=$2 w=$3 q=$4
cd "$d" 2>/dev/null || { echo "X|conf|unreadable"; exit 0; }
echo "X|conf|ok"
set --
for f in *.conf; do
	[ -f "$f" ] || continue
	if [ ! -r "$f" ]; then
		echo "X|conf|partial"
		printf "C|%s||||0||0|unread\n" "${f%.conf}"
	elif [ -s "$f" ]; then
		set -- "$@" "$f"
	else
		printf "C|%s||||0||0\n" "${f%.conf}"
	fi
done
for f in *.conf; do [ -f "$f" ] && ls -ln -- "$f"; done | awk "{ n = \$NF; sub(/\\.conf\$/, \"\", n); print \"F|\" n \"|\" \$1 \"|\" \$3 }"
if [ $# -gt 0 ]; then
	awk "$p" "$@"
	if [ -n "$w" ]; then
		for f in "$@"; do
			printf "K|%s|" "${f%.conf}"
			awk "$q" "$f" | "$w" pubkey 2>/dev/null || echo
		done
	fi
fi
for f in /var/run/wireguard/*.name; do
	[ -f "$f" ] || continue
	n=${f##*/}
	printf "M|%s|%s\n" "$(cat "$f")" "${n%.name}"
done'

# `tailscale status --json`, flattened by UT_FLAT_AWK ->
# S|state|tailnet|host|ips|dns|version|health|login url and one
# Q|host|dns|ips|os|online|last seen|rx|tx|exit (1 in use, 2 offered)|address|relay
# per node.
VP_TS_AWK='BEGIN { FS = "\t" }
{ k = $1; v = $2; gsub(/\|/, "!", v) }
k == "BackendState" { bs = v }
k == "Version" { ver = v }
k == "CurrentTailnet.Name" { tn = v }
k == "Self.HostName" { sh = v }
k == "Self.DNSName" { sd = v }
k ~ /^Self\.TailscaleIPs\./ { si = si (si == "" ? "" : " ") v }
k ~ /^Health\./ { he = he (he == "" ? "" : "; ") v }
k == "AuthURL" { au = v }
k ~ /^Peer\./ {
	r = substr(k, 6); i = index(r, "."); if (!i) next
	id = substr(r, 1, i - 1); f = substr(r, i + 1)
	if (!(id in seen)) { seen[id] = 1; ord[++n] = id }
	if (f ~ /^TailscaleIPs\./) ip[id] = ip[id] (ip[id] == "" ? "" : " ") v
	else P[id SUBSEP f] = v
}
END {
	print "S|" bs "|" tn "|" sh "|" si "|" sd "|" ver "|" he "|" au
	for (j = 1; j <= n; j++) {
		id = ord[j]; ex = 0
		if (P[id, "ExitNodeOption"] == "true") ex = 2
		if (P[id, "ExitNode"] == "true") ex = 1
		print "Q|" P[id, "HostName"] "|" P[id, "DNSName"] "|" ip[id] "|" P[id, "OS"] "|" P[id, "Online"] "|" P[id, "LastSeen"] "|" P[id, "RxBytes"] "|" P[id, "TxBytes"] "|" ex "|" P[id, "CurAddr"] "|" P[id, "Relay"]
	}
}'

# The value of a config's first PrivateKey line (any case, comment and CR
# dropped), piped straight into `wg pubkey`.
VP_KEYLINE_AWK='{ t = tolower($0) } t ~ /^[ \t]*privatekey[ \t]*=/ { v = $0; sub(/^[^=]*=[ \t]*/, "", v); sub(/[ \t]*#.*$/, "", v); sub(/[ \t\r]+$/, "", v); print v; exit }'

# A config with its secrets masked, for v.
VP_MASK_AWK='{ t = tolower($0) } t ~ /^[ \t]*[#;]*[ \t]*(privatekey|presharedkey)[ \t]*=/ { sub(/=.*/, "= (hidden)") } { print }'

# The first PrivateKey line replaced by the key in the file kf (K).
VP_SETKEY_AWK='BEGIN { if ((getline k < kf) <= 0 || k !~ /^[A-Za-z0-9+\/]+=*$/) { bad = 1; exit 3 }; close(kf) }
{ t = tolower($0) }
!done && t ~ /^[ \t]*privatekey[ \t]*=/ { print "PrivateKey = " k; done = 1; next }
{ print }
END { if (bad || !done) exit 3 }'

# The [Peer] block whose PublicKey is pub removed, with the comments and blank
# lines right above it (its name). Exit 3 when no block matched.
VP_DELPEER_AWK='
function add(s) { buf[++n] = s }
function flush(   i) {
	if (inp && key == pub) dropped = 1
	else for (i = 1; i <= n; i++) print buf[i]
	n = 0
}
{ l = $0; t = l; sub(/\r$/, "", t) }
t ~ /^[ \t]*([#;].*)?$/ { pend[++np] = l; next }
t ~ /^[ \t]*\[/ {
	# Only the name comments right above the header belong to it; other
	# comments and blank lines stay with the section before.
	j = np
	while (j >= 1 && pend[j] ~ /^[ \t]*[#;]+[ \t]*(Name|name|NAME|Client|client|friendly_name|FriendlyName)[ \t]*[:=]/) j--
	for (i = 1; i <= j; i++) add(pend[i])
	flush()
	for (i = j + 1; i <= np; i++) add(pend[i])
	np = 0; add(l); key = ""
	inp = (tolower(t) ~ /^[ \t]*\[peer\]/)
	next
}
{
	for (i = 1; i <= np; i++) add(pend[i])
	np = 0; add(l)
	if (inp) {
		s = t; sub(/^[ \t]+/, "", s)
		if (tolower(s) ~ /^publickey[ \t]*=/) { sub(/^[^=]*=[ \t]*/, "", s); sub(/[ \t]*#.*$/, "", s); sub(/[ \t]+$/, "", s); key = s }
	}
}
END { for (i = 1; i <= np; i++) add(pend[i]); flush(); if (!dropped) exit 3 }'

FX_SYS=""  # the fixture's sys file, as one string (key=value lines)
fx_val() { # key -> FV from the fixture sys file; 1 when absent
	local l
	FV=""
	while IFS= read -r l; do
		[[ ${l%%=*} == "$1" ]] || continue
		FV=${l#*=}
		return 0
	done <<<"$FX_SYS"
	return 1
}

vp_fx() { # name : print a fixture file (nothing when it is missing)
	[[ -r $FX/$1 ]] && cat -- "$FX/$1"
	return 0
}

vp_os() { # -> VP_OS
	if [[ -n $FX ]]; then
		[[ -r $FX/sys ]] && FX_SYS=$(<"$FX/sys")
		fx_val os && VP_OS=$FV && return 0
	fi
	case ${OSTYPE:-} in
	darwin*) VP_OS=macos ;;
	msys* | cygwin* | win32*) VP_OS=windows ;;
	linux*) VP_OS=linux ;;
	*) VP_OS=other ;;
	esac
}

vp_bins() { # -> WG WGQ TS WGEXE VP_DIR (VP_OS set)
	local p
	WG="" WGQ="" TS="" WGEXE=""
	if [[ -n $FX ]]; then
		fx_val wg && WG=$FV
		fx_val wgq && WGQ=$FV
		fx_val ts && TS=$FV
		fx_val wgexe && WGEXE=$FV
		VP_DIR=$FX/conf
		return 0
	fi
	WG=$(command -v wg 2>/dev/null || command -v wg.exe 2>/dev/null)
	WGQ=$(command -v wg-quick 2>/dev/null)
	TS=$(command -v tailscale 2>/dev/null || command -v tailscale.exe 2>/dev/null)
	case $VP_OS in
	windows)
		p="/c/Program Files/WireGuard"
		[[ -d /cygdrive/c ]] && p="/cygdrive/c/Program Files/WireGuard"
		[[ -z $WG && -x $p/wg.exe ]] && WG=$p/wg.exe
		[[ -x $p/wireguard.exe ]] && WGEXE=$p/wireguard.exe
		VP_DIR="$p/Data/Configurations"
		p=${p%/WireGuard}/Tailscale
		[[ -z $TS && -x $p/tailscale.exe ]] && TS=$p/tailscale.exe
		;;
	macos)
		[[ -z $TS && -x /Applications/Tailscale.app/Contents/MacOS/Tailscale ]] &&
			TS=/Applications/Tailscale.app/Contents/MacOS/Tailscale
		VP_DIR=/etc/wireguard
		for p in /opt/homebrew/etc/wireguard /usr/local/etc/wireguard; do
			[[ -d $p ]] && VP_DIR=$p && break
		done
		;;
	*) VP_DIR=/etc/wireguard ;;
	esac
	[[ -n ${VPN_WG_DIR:-} ]] && VP_DIR=${VPN_WG_DIR%/}
	return 0
}

vp_via() { # -> VP_VIA: how root-only data is read (one sudo -n probe)
	if [[ -n $FX ]]; then
		fx_val via && VP_VIA=$FV && return 0
		VP_VIA=root
		return 0
	fi
	if [[ $VP_OS == windows ]]; then
		VP_VIA=none
		[[ -n ${_NT_LIB_LOADED:-} ]] && nt_is_admin && VP_VIA=admin
		return 0
	fi
	if ((${EUID:-1} == 0)); then
		VP_VIA=root
	elif command -v sudo >/dev/null 2>&1 && sudo -n true >/dev/null 2>&1; then
		VP_VIA=sudo
	else
		VP_VIA=none
	fi
}

vp_rrun() { # cmd... : as root when the scan may (sudo -n never asks)
	if [[ $VP_VIA == sudo ]]; then sudo -n "$@"; else nt_nopc "$@"; fi
}

vp_wg_dump() {
	local e=""
	if [[ -n $FX ]]; then
		if [[ -z $WG ]]; then
			printf 'X|wg|missing\n'
		elif fx_val dump && [[ $FV == denied ]]; then
			printf 'X|wg|denied|Unable to access interface: Operation not permitted\n'
		else
			[[ -r $FX/wg.dump ]] && awk "$VP_DUMP_AWK" "$FX/wg.dump"
			printf 'X|wg|ok\n'
		fi
		return 0
	fi
	[[ -n $WG ]] || {
		printf 'X|wg|missing\n'
		return 0
	}
	vp_rrun "$WG" show all dump 2>"$TD/dump.err" | awk "$VP_DUMP_AWK"
	if ((PIPESTATUS[0] == 0)); then
		printf 'X|wg|ok\n'
	else
		IFS= read -r e <"$TD/dump.err"
		e=${e%$'\r'}
		printf 'X|wg|denied|%s\n' "${e//|/!}"
	fi
}

vp_links() { # interfaces and their addresses: L|iface|up  A|iface|address
	case $VP_OS in
	linux)
		{
			if [[ -n $FX ]]; then
				vp_fx ip.link
				vp_fx ip.addr
			else
				ip -o link show type wireguard 2>/dev/null
				ip -o addr show 2>/dev/null
			fi
		} | awk '$3 ~ /^</ { n = $2; sub(/:$/, "", n); sub(/@.*/, "", n); print "L|" n "|" ($3 ~ /[<,]UP[,>]/ ? 1 : 0); next }
			$3 == "inet" || $3 == "inet6" { print "A|" $2 "|" $4 }'
		;;
	macos)
		{
			if [[ -n $FX ]]; then vp_fx ifconfig; else ifconfig 2>/dev/null; fi
		} | awk '/^[a-z]/ { i = $1; sub(/:$/, "", i); next }
			$1 == "inet" { print "A|" i "|" $2 }
			$1 == "inet6" { a = $2; sub(/%.*/, "", a); if (a !~ /^fe80/) print "A|" i "|" a }'
		;;
	esac
	return 0
}

vp_route() { # G|the interface that leads back to the client of this SSH session
	local from=${NT_SSH_FROM:-}
	from=${from#::ffff:} from=${from%%%*}
	[[ -z $FX && -n $from ]] || return 0
	case $VP_OS in
	linux) ip route get "$from" ${NT_SSH_LADDR:+from "${NT_SSH_LADDR#::ffff:}"} ;;
	macos) if [[ $from == *:* ]]; then route -n get -inet6 "$from"; else route -n get "$from"; fi ;;
	esac 2>/dev/null | awk '{ for (i = 1; i < NF; i++) if ($i == "dev" || $i == "interface:") { print "G|" $(i + 1); exit } }'
}

vp_confs() {
	local d=$VP_DIR f n
	if [[ $VP_OS == windows ]]; then
		# DPAPI-encrypted: names only (the folder is for administrators).
		if [[ ! -e $d ]]; then
			printf 'X|conf|none\n'
		elif [[ -r $d && -x $d ]]; then
			printf 'X|conf|ok\n'
			for f in "$d"/*.conf.dpapi; do
				[[ -f $f ]] || continue
				n=${f##*/}
				n=${n%.conf.dpapi}
				printf 'C|%s||||||dpapi\n' "${n//|/!}"
			done
		else
			printf 'X|conf|denied\n'
		fi
		return 0
	fi
	if [[ ! -e $d ]]; then
		printf 'X|conf|none\n'
	elif [[ -r $d && -x $d ]]; then
		# Root reads it when any config needs root and sudo is cached.
		local need=0
		for f in "$d"/*.conf; do [[ -f $f && ! -r $f ]] && need=1; done
		if ((need)) && [[ $VP_VIA == sudo && -z $FX ]]; then
			sudo -n sh -c "$VP_CONF_SH" sh "$d" "$VP_CONF_AWK" "$WG" "$VP_KEYLINE_AWK"
		else
			sh -c "$VP_CONF_SH" sh "$d" "$VP_CONF_AWK" "$WG" "$VP_KEYLINE_AWK"
		fi
		[[ -n $FX ]] && vp_fx conf.pub
	elif [[ $VP_VIA == sudo ]]; then
		sudo -n sh -c "$VP_CONF_SH" sh "$d" "$VP_CONF_AWK" "$WG" "$VP_KEYLINE_AWK"
	else
		printf 'X|conf|denied\n'
	fi
	return 0
}

vp_units() { # autostart: U|name|state
	case $VP_OS in
	linux)
		{
			if [[ -n $FX ]]; then
				vp_fx units
			elif command -v systemctl >/dev/null 2>&1; then
				systemctl list-unit-files 'wg-quick@*' --no-legend --no-pager 2>/dev/null
			fi
		} | awk '$1 ~ /^wg-quick@.+\.service$/ { n = $1; sub(/^wg-quick@/, "", n); sub(/\.service$/, "", n); print "U|" n "|" $2 }'
		;;
	windows)
		# A tunnel is a service named WireGuardTunnel$<name>; running = up.
		{
			if [[ -n $FX ]]; then vp_fx sc.query; else nt_nopc sc.exe query type= service state= all 2>/dev/null; fi
		} | awk '{ sub(/\r$/, "") }
			/SERVICE_NAME: WireGuardTunnel\$/ { n = $2; sub(/^WireGuardTunnel\$/, "", n); next }
			n != "" && $1 == "STATE" { print "U|" n "|" tolower($4); n = "" }'
		;;
	esac
	return 0
}

vp_ts() {
	local f e=""
	[[ -n $TS ]] || return 0
	if [[ -n $FX ]]; then
		f=$FX/ts.json
		[[ -r $f ]] || {
			printf 'X|ts|down|failed to connect to local tailscaled; it does not appear to be running\n'
			return 0
		}
	else
		f=$TD/ts.json
		if ! nt_nopc "$TS" status --json >"$f" 2>"$TD/ts.err"; then
			IFS= read -r e <"$TD/ts.err"
			e=${e%$'\r'}
			printf 'X|ts|down|%s\n' "${e//|/!}"
			return 0
		fi
	fi
	[[ -n ${UT_FLAT_AWK:-} ]] || {
		printf 'X|ts|nolib\n'
		return 0
	}
	LC_ALL=C awk "$UT_FLAT_AWK" "$f" | LC_ALL=C awk "$VP_TS_AWK"
	printf 'X|ts|ok\n'
}

vp_sys() { # Y|key|value|code|note|jump
	local v="" w=""
	if [[ -n $WG ]]; then
		if [[ -n $FX ]]; then
			fx_val wgver && v=$FV
		else
			read -r _ v _ < <(nt_nopc "$WG" --version 2>/dev/null)
		fi
		printf 'Y|wireguard-tools|%s|g|wg %s||\n' "${v:-installed}" "$WG"
	else
		printf 'Y|wireguard-tools|not installed|d|wireguard.com/install||\n'
	fi
	case $VP_OS in
	linux | macos)
		if [[ -n $WGQ ]]; then
			printf 'Y|wg-quick|%s|g|||\n' "$WGQ"
		elif [[ -n $WG ]]; then
			printf 'Y|wg-quick|not found|y|t (up / down) needs it: part of wireguard-tools||\n'
		fi
		;;
	windows)
		if [[ -n $WGEXE ]]; then
			printf 'Y|WireGuard for Windows|%s|g|tunnels run as services||\n' "$WGEXE"
		else
			printf 'Y|WireGuard for Windows|not installed|d|wireguard.com/install||\n'
		fi
		;;
	esac
	if [[ $VP_OS == linux ]]; then
		if [[ -n $FX ]]; then fx_val module && v=$FV; else
			v=0
			[[ -d /sys/module/wireguard ]] && v=1
		fi
		if [[ $v == 1 ]]; then
			printf 'Y|kernel module|loaded|g|WireGuard in the kernel||\n'
		elif command -v wireguard-go >/dev/null 2>&1; then
			printf 'Y|kernel module|not loaded|d|wireguard-go (userspace) is there||\n'
		else
			printf 'Y|kernel module|not loaded|d|loads on the first up (Linux 5.6 and later)||\n'
		fi
	elif [[ $VP_OS == macos && -n $WG ]]; then
		if [[ -n $FX ]]; then fx_val wggo && w=$FV; else w=$(command -v wireguard-go 2>/dev/null); fi
		if [[ -n $w ]]; then
			printf 'Y|wireguard-go|%s|g|the userspace tunnel wg-quick starts||\n' "$w"
		else
			printf 'Y|wireguard-go|not found|r|wg-quick needs it on macOS (brew install wireguard-go)||\n'
		fi
	fi
	# IP forwarding: a server that routes its peers onward needs it on.
	case $VP_OS in
	linux)
		v="" w=""
		if [[ -n $FX ]]; then
			fx_val fwd4 && v=$FV
			fx_val fwd6 && w=$FV
		else
			[[ -r /proc/sys/net/ipv4/ip_forward ]] && read -r v </proc/sys/net/ipv4/ip_forward
			[[ -r /proc/sys/net/ipv6/conf/all/forwarding ]] && read -r w </proc/sys/net/ipv6/conf/all/forwarding
		fi
		vp_fwd_row IPv4 "$v"
		vp_fwd_row IPv6 "$w"
		;;
	macos)
		if [[ -n $FX ]]; then fx_val fwd4 && v=$FV; else v=$(sysctl -n net.inet.ip.forwarding 2>/dev/null); fi
		vp_fwd_row IPv4 "$v"
		;;
	esac
	return 0
}

vp_fwd_row() { # family value
	case $2 in
	1) printf 'Y|forwarding %s|on|g|this host routes traffic for its peers|firewall\n' "$1" ;;
	0) printf 'Y|forwarding %s|off|d|needed only when peers reach the LAN or the internet through this host|firewall\n' "$1" ;;
	*) printf 'Y|forwarding %s|unknown|d|||\n' "$1" ;;
	esac
}

# Emits (one batch, one wait): O|os|wg|wg-quick|tailscale|wireguard.exe|config dir
#   R|via  Z|now  X|source|state[|why]  I / P (wg dump)  L / A (links)
#   C / F / K / N / M (configs)  U (autostart)  S / Q (tailscale)  Y (system)
scan_job() {
	local TD
	vp_os
	vp_bins
	vp_via
	TD=$(mktemp -d "${TMPDIR:-/tmp}/vpn-scan.XXXXXX") || return 1
	printf 'O|%s|%s|%s|%s|%s|%s\n' "$VP_OS" "$WG" "$WGQ" "$TS" "$WGEXE" "$VP_DIR"
	printf 'R|%s\n' "$VP_VIA"
	vp_route
	if [[ -n $FX ]] && fx_val now; then
		printf 'Z|%s\n' "$FV"
	else
		printf 'Z|%s\n' "${EPOCHSECONDS:-$(date +%s)}"
	fi
	vp_wg_dump >"$TD/dump" 2>/dev/null &
	vp_links >"$TD/links" 2>/dev/null &
	vp_confs >"$TD/conf" 2>/dev/null &
	vp_units >"$TD/units" 2>/dev/null &
	vp_ts >"$TD/ts" 2>/dev/null &
	vp_sys >"$TD/sys" 2>/dev/null &
	wait
	cat -- "$TD/dump" "$TD/links" "$TD/conf" "$TD/units" "$TD/ts" "$TD/sys"
	rm -rf -- "$TD"
	return 0
}

find_tun() { # name -> FT (tunnel index), 1 when none
	local k
	for ((k = 0; k < ${#T_NAME[@]}; k++)); do
		[[ ${T_BK[$k]} == wg && ${T_NAME[$k]} == "$1" ]] && FT=$k && return 0
	done
	FT=-1
	return 1
}

find_tun_if() { # kernel interface -> FT
	local k
	for ((k = 0; k < ${#T_IF[@]}; k++)); do
		[[ ${T_BK[$k]} == wg && ${T_IF[$k]} == "$1" ]] && FT=$k && return 0
	done
	FT=-1
	return 1
}

add_tun() { # bk name iface up
	T_BK+=("$1")
	T_NAME+=("$2")
	T_IF+=("$3")
	T_UP+=("$4")
	T_ADDR+=("") T_PORT+=("") T_PUB+=("") T_NPEER+=(0) T_RX+=(0) T_TX+=(0) T_HS+=(0) T_CONF+=(-1) T_AUTO+=("")
	FT=$((${#T_NAME[@]} - 1))
}

add_peer() { # bk tunnel name pub endpoint allowed hs rx tx ka online live
	P_BK+=("$1")
	P_TUN+=("$2")
	P_NAME+=("$3")
	P_PUB+=("$4")
	P_EP+=("$5")
	P_ALLOW+=("$6")
	P_HS+=("$7")
	P_RX+=("$8")
	P_TX+=("$9")
	P_KA+=("${10}")
	P_ON+=("${11}")
	P_LIVE+=("${12}")
	P_OS+=("") P_DNS+=("") P_EXIT+=(0) P_RELAY+=("") P_CUR+=("") P_LAST+=("")
}

conf_name() { # config name, public key -> CN (the peer's name from the config)
	local k
	CN=""
	for ((k = 0; k < ${#N_PUB[@]}; k++)); do
		[[ ${N_CONF[$k]} == "$1" && ${N_PUB[$k]} == "$2" ]] && CN=${N_NAME[$k]} && return 0
	done
	return 1
}

scan_apply() { # stdin: scan_job output
	local line tag a b c d e f g h i j k rl got=0 ti
	local -a IL=() PL=() LL=() AL=() CL=() FL=() KL=() ML=() UL=() QL=()
	T_BK=() T_NAME=() T_IF=() T_UP=() T_ADDR=() T_PORT=() T_PUB=() T_NPEER=()
	T_RX=() T_TX=() T_HS=() T_CONF=() T_AUTO=()
	P_BK=() P_TUN=() P_NAME=() P_PUB=() P_EP=() P_ALLOW=() P_HS=() P_RX=() P_TX=()
	P_KA=() P_ON=() P_OS=() P_DNS=() P_EXIT=() P_RELAY=() P_CUR=() P_LAST=() P_LIVE=()
	C_NAME=() C_PATH=() C_MODE=() C_UID=() C_ADDR=() C_PORT=() C_NPEER=() C_DNS=()
	C_PRIV=() C_PUB=() C_AUTO=() C_TI=()
	N_CONF=() N_PUB=() N_NAME=() N_ALLOW=() N_EP=() N_KA=()
	Y_KEY=() Y_VAL=() Y_SC=() Y_NOTE=() Y_JT=()
	WG_ST="" WG_ERR="" CONF_ST="" TS_ST="" TS_ERR=""
	TS_STATE="" TS_NET="" TS_HOST="" TS_IPS="" TS_DNS="" TS_VER="" TS_HEALTH="" TS_AUTH=""
	SSH_DEV=""
	# Read everything first: the derivation below needs it in a fixed order.
	while IFS= read -r line; do
		line=${line%$'\r'}
		tag=${line%%|*}
		case $tag in
		O)
			IFS="|" read -r _ VP_OS WG WGQ TS WGEXE VP_DIR <<<"$line"
			got=1
			;;
		R) VP_VIA=${line#R|} ;;
		G) SSH_DEV=${line#G|} ;;
		Z) NOW=${line#Z|} ;;
		X)
			IFS="|" read -r _ a b c <<<"$line"
			case $a in
			wg) WG_ST=$b WG_ERR=$c ;;
			conf) CONF_ST=$b ;;
			ts) TS_ST=$b TS_ERR=$c ;;
			esac
			;;
		I) IL+=("$line") ;;
		P) PL+=("$line") ;;
		L) LL+=("$line") ;;
		A) AL+=("$line") ;;
		C) CL+=("$line") ;;
		F) FL+=("$line") ;;
		K) KL+=("$line") ;;
		M) ML+=("$line") ;;
		U) UL+=("$line") ;;
		N)
			IFS="|" read -r _ a b c d e f <<<"$line"
			N_CONF+=("$a") N_PUB+=("$b") N_NAME+=("$c") N_ALLOW+=("$d") N_EP+=("$e") N_KA+=("$f")
			;;
		S)
			IFS="|" read -r _ TS_STATE TS_NET TS_HOST TS_IPS TS_DNS TS_VER TS_HEALTH TS_AUTH <<<"$line"
			;;
		Q) QL+=("$line") ;;
		Y)
			IFS="|" read -r _ a b c d e <<<"$line"
			Y_KEY+=("$a") Y_VAL+=("$b") Y_SC+=("$c") Y_NOTE+=("$d") Y_JT+=("$e")
			;;
		esac
	done
	((got)) || return 1
	[[ $NOW =~ ^[0-9]+$ ]] || NOW=0

	# 1. Live WireGuard interfaces (macOS: utunN, named by wg-quick's .name file).
	for line in "${IL[@]+"${IL[@]}"}"; do
		IFS="|" read -r _ a b c <<<"$line"
		d=$a
		for e in "${ML[@]+"${ML[@]}"}"; do
			IFS="|" read -r _ f g <<<"$e"
			[[ $f == "$a" ]] && d=$g
		done
		add_tun wg "$d" "$a" 1
		T_PUB[FT]=$b
		[[ $c == 0 ]] || T_PORT[FT]=$c
	done
	# 2. Interfaces seen without the dump (no root): up, details unknown.
	for line in "${LL[@]+"${LL[@]}"}"; do
		IFS="|" read -r _ a b <<<"$line"
		find_tun_if "$a" || add_tun wg "$a" "$a" "$b"
	done
	# 3. Windows: a running tunnel service is an up tunnel.
	for line in "${UL[@]+"${UL[@]}"}"; do
		IFS="|" read -r _ a b <<<"$line"
		[[ $VP_OS == windows && $b == running ]] || continue
		find_tun "$a" || add_tun wg "$a" "$a" 1
	done
	# 4. Configs, each tied to its tunnel (a down tunnel when none is up).
	for line in "${CL[@]+"${CL[@]}"}"; do
		IFS="|" read -r _ a b c d e f g <<<"$line"
		i=${#C_NAME[@]}
		C_NAME+=("$a")
		if [[ $g == dpapi ]]; then
			C_PATH+=("$VP_DIR/$a.conf.dpapi")
			C_MODE+=(dpapi)
			C_PRIV+=(1)
		elif [[ $g == unread ]]; then
			C_PATH+=("$VP_DIR/$a.conf")
			C_MODE+=("")
			C_PRIV+=(-1)
		else
			C_PATH+=("$VP_DIR/$a.conf")
			C_MODE+=("")
			C_PRIV+=("${f:-0}")
		fi
		C_UID+=("") C_ADDR+=("$b") C_PORT+=("$c") C_NPEER+=("${d:-0}") C_DNS+=("$e") C_PUB+=("") C_AUTO+=("")
		find_tun "$a" || add_tun wg "$a" "$a" 0
		C_TI+=("$FT")
		T_CONF[FT]=$i
		[[ -n ${T_PORT[$FT]} ]] || T_PORT[FT]=$c
		[[ -n ${T_ADDR[$FT]} ]] || T_ADDR[FT]=${b//,/ }
	done
	for line in "${FL[@]+"${FL[@]}"}"; do
		IFS="|" read -r _ a b c <<<"$line"
		for ((k = 0; k < ${#C_NAME[@]}; k++)); do
			[[ ${C_NAME[$k]} == "$a" ]] && C_MODE[k]=$b C_UID[k]=$c
		done
	done
	for line in "${KL[@]+"${KL[@]}"}"; do
		IFS="|" read -r _ a b <<<"$line"
		for ((k = 0; k < ${#C_NAME[@]}; k++)); do
			[[ ${C_NAME[$k]} == "$a" ]] && C_PUB[k]=$b
		done
		find_tun "$a" && [[ -z ${T_PUB[$FT]} ]] && T_PUB[FT]=$b
	done
	for line in "${UL[@]+"${UL[@]}"}"; do
		IFS="|" read -r _ a b <<<"$line"
		find_tun "$a" && T_AUTO[FT]=$b
		for ((k = 0; k < ${#C_NAME[@]}; k++)); do
			[[ ${C_NAME[$k]} == "$a" ]] && C_AUTO[k]=$b
		done
	done
	# 4b. macOS without root: wg-quick's utun names are root-only, so a
	# config is up when a utun carries its address.
	if [[ $VP_OS == macos && $WG_ST != ok ]]; then
		for ((k = 0; k < ${#T_NAME[@]}; k++)); do
			((T_UP[k])) || [[ ${T_BK[$k]} != wg ]] && continue
			for c in ${T_ADDR[$k]}; do
				for line in "${AL[@]+"${AL[@]}"}"; do
					IFS="|" read -r _ a b <<<"$line"
					[[ $a == utun* && ${b%/*} == "${c%/*}" ]] && T_UP[k]=1 T_IF[k]=$a
				done
			done
		done
	fi
	# 5. Addresses of the live interfaces (they win over the config's).
	for ((k = 0; k < ${#T_NAME[@]}; k++)); do
		((T_UP[k])) || continue
		c=""
		for line in "${AL[@]+"${AL[@]}"}"; do
			IFS="|" read -r _ a b <<<"$line"
			[[ $a == "${T_IF[$k]}" ]] && c+="$b "
		done
		[[ -n $c ]] && T_ADDR[k]=${c% }
	done
	# 6. Live peers, named from the config.
	for line in "${PL[@]+"${PL[@]}"}"; do
		IFS="|" read -r _ a b c d e f g h <<<"$line"
		find_tun_if "$a" || add_tun wg "$a" "$a" 1
		ti=$FT
		conf_name "${T_NAME[$ti]}" "$b"
		[[ $c == "(none)" ]] && c=""
		[[ $d == "(none)" ]] && d=""
		[[ $h == off ]] && h=""
		add_peer wg "$ti" "$CN" "$b" "$c" "$d" "${e:-0}" "${f:-0}" "${g:-0}" "$h" -1 1
		T_NPEER[ti]=$((T_NPEER[ti] + 1))
		T_RX[ti]=$((T_RX[ti] + ${f:-0}))
		T_TX[ti]=$((T_TX[ti] + ${g:-0}))
		((${e:-0} > T_HS[ti])) && T_HS[ti]=$e
	done
	# 7. Peers of down tunnels, from their configs.
	for ((k = 0; k < ${#N_CONF[@]}; k++)); do
		find_tun "${N_CONF[$k]}" || continue
		((T_UP[FT])) && continue
		add_peer wg "$FT" "${N_NAME[$k]}" "${N_PUB[$k]}" "${N_EP[$k]}" "${N_ALLOW[$k]}" "" 0 0 "${N_KA[$k]}" -1 0
		T_NPEER[FT]=$((T_NPEER[FT] + 1))
	done
	# 8. The tailnet and its nodes.
	if [[ -n $TS_STATE ]]; then
		add_tun ts "${TS_NET:-tailscale}" tailscale 0
		[[ $TS_STATE == Running ]] && T_UP[FT]=1
		T_ADDR[FT]=$TS_IPS
		ti=$FT
		for line in "${QL[@]+"${QL[@]}"}"; do
			# host dns ips os online last-seen rx tx exit address relay
			IFS="|" read -r _ a b c d e f g h i j rl <<<"$line"
			add_peer ts "$ti" "$a" "" "$j" "${c// /,}" "" "${g:-0}" "${h:-0}" "" 0 1
			k=$((${#P_BK[@]} - 1))
			[[ $e == true ]] && P_ON[k]=1
			P_OS[k]=$d P_DNS[k]=${b%.} P_EXIT[k]=${i:-0} P_LAST[k]=$f P_RELAY[k]=$rl
			T_NPEER[ti]=$((T_NPEER[ti] + 1))
			T_RX[ti]=$((T_RX[ti] + ${g:-0}))
			T_TX[ti]=$((T_TX[ti] + ${h:-0}))
		done
	fi
	sys_rows
	return 0
}

sys_rows() { # the access / config / tailscale rows of the SYSTEM sheet
	local v c n
	case $VP_VIA in
	root) Y_KEY+=(access) Y_VAL+=(root) Y_SC+=(g) Y_NOTE+=("") Y_JT+=("") ;;
	admin) Y_KEY+=(access) Y_VAL+=(administrator) Y_SC+=(g) Y_NOTE+=("") Y_JT+=("") ;;
	sudo) Y_KEY+=(access) Y_VAL+=("sudo (cached)") Y_SC+=(g) Y_NOTE+=("") Y_JT+=("") ;;
	*)
		n="WireGuard details need root: S asks for the sudo password once and rescans."
		[[ $VP_OS == windows ]] && n="WireGuard details need an elevated Git Bash (Run as administrator)."
		Y_KEY+=(access) Y_VAL+=("your user") Y_SC+=(y) Y_NOTE+=("$n") Y_JT+=("")
		;;
	esac
	if [[ $WG_ST == denied ]]; then
		Y_KEY+=("wg show") Y_VAL+=("not readable") Y_SC+=(y) Y_NOTE+=("${WG_ERR:-permission denied}") Y_JT+=("")
	fi
	case $CONF_ST in
	ok) v="$VP_DIR" c=g n="${#C_NAME[@]} config(s)" ;;
	partial) v="$VP_DIR" c=y n="some configs need root to read: S rescans through sudo" ;;
	none) v="$VP_DIR" c=d n="the folder does not exist yet" ;;
	*) v="$VP_DIR" c=y n="not readable without root" ;;
	esac
	[[ $VP_OS == windows ]] && n+=" · encrypted by WireGuard for Windows (names only)"
	Y_KEY+=("config folder") Y_VAL+=("$v") Y_SC+=("$c") Y_NOTE+=("$n") Y_JT+=("")
	if [[ -z $TS ]]; then
		Y_KEY+=(tailscale) Y_VAL+=("not installed") Y_SC+=(d) Y_NOTE+=("tailscale.com/download") Y_JT+=("")
	else
		case $TS_ST in
		ok)
			c=y
			[[ $TS_STATE == Running ]] && c=g
			[[ $TS_STATE == Stopped ]] && c=d
			Y_KEY+=(tailscale) Y_VAL+=("$TS_STATE") Y_SC+=("$c") Y_NOTE+=("${TS_VER:+version $TS_VER}") Y_JT+=("")
			[[ -n $TS_HEALTH ]] && Y_KEY+=("tailscale health") Y_VAL+=(warnings) Y_SC+=(y) Y_NOTE+=("$TS_HEALTH") Y_JT+=("")
			[[ -n $TS_AUTH ]] && Y_KEY+=("tailscale login") Y_VAL+=("waiting") Y_SC+=(y) Y_NOTE+=("$TS_AUTH") Y_JT+=("")
			;;
		nolib) Y_KEY+=(tailscale) Y_VAL+=("not read") Y_SC+=(y) Y_NOTE+=("needs lib/util.sh from the toolbox") Y_JT+=("") ;;
		*) Y_KEY+=(tailscale) Y_VAL+=("daemon down") Y_SC+=(r) Y_NOTE+=("${TS_ERR:-tailscaled did not answer}") Y_JT+=("") ;;
		esac
	fi
	# Each configured listen port (a server), to check in the firewall (O). A
	# client's port is random and needs no rule.
	for ((n = 0; n < ${#T_NAME[@]}; n++)); do
		[[ ${T_BK[$n]} == wg ]] || continue
		c=${T_PORT[$n]}
		((T_CONF[n] >= 0)) && c=${C_PORT[${T_CONF[$n]}]}
		[[ -n $c ]] || continue
		Y_KEY+=("port ${T_NAME[$n]}") Y_VAL+=("$c/udp") Y_SC+=(d)
		Y_NOTE+=("peers connect to this port: it must be open in the firewall (O opens it)") Y_JT+=(firewall)
	done
}

# --- Formatting (no fork) ------------------------------------------------------
age_of() { # seconds -> AGE ("12s", "4m", "3h", "2d")
	local s=$1
	if ((s < 0)); then
		AGE="now"
	elif ((s < 90)); then
		AGE="${s}s"
	elif ((s < 5400)); then
		AGE="$((s / 60))m"
	elif ((s < 172800)); then
		AGE="$((s / 3600))h"
	else
		AGE="$((s / 86400))d"
	fi
}

bytes_h() { # bytes -> BH
	local b=${1:-0}
	[[ $b =~ ^[0-9]+$ ]] || b=0
	if ((b < 1024)); then
		BH="${b}B"
	elif ((b < 1048576)); then
		BH="$((b / 1024)).$(((b % 1024) * 10 / 1024))K"
	elif ((b < 1073741824)); then
		BH="$((b / 1048576)).$(((b % 1048576) * 10 / 1048576))M"
	else
		BH="$((b / 1073741824)).$(((b % 1073741824) * 10 / 1073741824))G"
	fi
}

iso_epoch() { # 2026-12-17T10:00:00Z -> IE (epoch seconds); 1 when unknown
	IE=0
	[[ $1 =~ ^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2}) ]] || return 1
	[[ ${BASH_REMATCH[1]} == 0001 ]] && return 1
	declare -F dt_civil >/dev/null || return 1
	dt_civil "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}"
	IE=$((CIV * 86400 + 10#${BASH_REMATCH[4]} * 3600 + 10#${BASH_REMATCH[5]} * 60 + 10#${BASH_REMATCH[6]}))
}

VP_ELL="…"    # --list uses "..." (printf pads by bytes)
short_key() { # public key -> SK ("AbCdEf…xyz=")
	SK=$1
	((${#SK} > 12)) && SK="${SK:0:6}${VP_ELL}${SK:$((${#SK} - 4))}"
}

peer_label() { # peer index -> PL (its name, else its short key)
	PL=${P_NAME[$1]}
	[[ -n $PL ]] && return 0
	short_key "${P_PUB[$1]}"
	PL=$SK
	[[ -n $PL ]] || PL="(no key)"
}

peer_code() { # peer index -> SC (g recent, y stale, d never / offline) and PS (its status)
	local i=$1 hs=${P_HS[$1]}
	if [[ ${P_BK[$i]} == ts ]]; then
		if ((P_ON[i] == 1)); then
			SC=g PS=online
		else
			SC=d PS=offline
		fi
		((P_EXIT[i] == 1)) && PS="exit node"
		return 0
	fi
	if ((! P_LIVE[i])); then
		SC=d PS=down
	elif [[ -z $hs || $hs == 0 ]]; then
		SC=d PS=never
	else
		age_of $((NOW - hs))
		PS=$AGE
		if ((NOW - hs <= 180)); then SC=g; else SC=y; fi
	fi
}

tun_code() { # tunnel index -> SC and TSX (its status word)
	local i=$1
	if [[ ${T_BK[$i]} == ts ]]; then
		TSX=$TS_STATE
		case $TS_STATE in
		Running) SC=g ;;
		Stopped) SC=d ;;
		*) SC=y ;;
		esac
		return 0
	fi
	if ((T_UP[i])); then SC=g TSX=up; else SC=d TSX=down; fi
}

# --- Job control ------------------------------------------------------------
start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="reading WireGuard and Tailscale…"
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking
	bg_start scan_job && return 0
	JOB=""
	scan_apply <<EOF
$(scan_job)
EOF
	LOADED=1
	build_list
}

job_collect() { # apply a finished job's result; 0 when the screen changed
	bg_busy || return 1
	local rc=0 j
	bg_poll || rc=$?
	((rc == 1)) && return 1
	j=$JOB
	JOB=""
	case $j in
	scan)
		LOADED=1
		if ((rc == 0)) && scan_apply <"$BG_OUT"; then
			build_list
			[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
		else
			build_list
			toast "the scan failed — press r to retry" "$RE"
		fi
		;;
	act)
		if ((rc == 0)); then act_apply; else toast "✖ action failed" "$RE"; fi
		start_scan
		;;
	esac
	return 0
}

# --- Lists ------------------------------------------------------------------
up_count() { # -> UPN (tunnels up)
	local i
	UPN=0
	for ((i = 0; i < ${#T_UP[@]}; i++)); do ((T_UP[i])) && UPN=$((UPN + 1)); done
}

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(TUNNEL STATE KIND ADDRESS:30 PEERS:5:r IN:8:r OUT:8:r HANDSHAKE:9:r PORT:5:r BOOT:10) ;;
	1) COLH=(PEER STATE TUNNEL SEEN:6:r ENDPOINT:28 IN:8:r OUT:8:r ADDRESSES:36 OS:10) ;;
	2) COLH=(CONFIG STATE PORT ADDRESS:28 PEERS:5:r BOOT:10 MODE:10 DNS:20 FILE:36) ;;
	3) COLH=(ITEM STATE "" NOTE:80) ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1 a="" b="" c=""
	case $SHEET in
	0)
		b=${T_ADDR[i]}
		[[ ${T_BK[i]} == ts ]] && b=$TS_IPS
		if ((T_UP[i])); then
			bytes_h "${T_RX[i]}"
			a=$BH
			bytes_h "${T_TX[i]}"
			c=$BH
			AGE=""
			((${T_HS[i]:-0} > 0)) && age_of $((NOW - T_HS[i]))
		else
			AGE=""
		fi
		ROWC=("$b" "${T_NPEER[i]}" "$a" "$c" "$AGE" "${T_PORT[i]}" "${T_AUTO[i]}")
		;;
	1)
		AGE=""
		if [[ ${P_BK[i]} == ts ]]; then
			((P_ON[i] != 1)) && iso_epoch "${P_LAST[i]}" && age_of $((NOW - IE))
			[[ -z ${P_EP[i]} && -n ${P_RELAY[i]} ]] && b="relay ${P_RELAY[i]}"
		elif [[ ${P_HS[i]:-0} != 0 ]]; then
			age_of $((NOW - P_HS[i]))
		fi
		if [[ ${P_BK[i]} == ts ]] || ((P_LIVE[i])); then
			bytes_h "${P_RX[i]}"
			a=$BH
			bytes_h "${P_TX[i]}"
			c=$BH
		fi
		ROWC=("$AGE" "${P_EP[i]:-$b}" "$a" "$c" "${P_ALLOW[i]//,/, }" "${P_OS[i]}")
		;;
	2) ROWC=("${C_ADDR[i]//,/, }" "${C_NPEER[i]}" "${C_AUTO[i]}" "${C_MODE[i]}" "${C_DNS[i]}" "${C_PATH[i]}") ;;
	3) ROWC=("${Y_NOTE[i]}") ;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i st aux nocase=0
	CNT=("${#T_NAME[@]}" "${#P_BK[@]}" "${#C_NAME[@]}" "${#Y_KEY[@]}")
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	if ((LOADED)); then
		case $SHEET in
		0)
			for ((i = 0; i < ${#T_NAME[@]}; i++)); do
				tun_code "$i"
				aux=wireguard
				[[ ${T_BK[$i]} == ts ]] && aux=tailscale
				add_row "$i" "${T_NAME[$i]}" "$TSX" "$SC" "$aux" "${T_NAME[$i]} ${T_IF[$i]} $aux ${T_ADDR[$i]}"
			done
			;;
		1)
			for ((i = 0; i < ${#P_BK[@]}; i++)); do
				peer_code "$i"
				peer_label "$i"
				add_row "$i" "$PL" "$PS" "$SC" "${T_NAME[${P_TUN[$i]}]}" \
					"$PL ${T_NAME[${P_TUN[$i]}]} ${P_PUB[$i]} ${P_EP[$i]} ${P_ALLOW[$i]} ${P_DNS[$i]} ${P_OS[$i]}"
			done
			;;
		2)
			for ((i = 0; i < ${#C_NAME[@]}; i++)); do
				SC=d st=down
				((C_TI[i] >= 0 && T_UP[C_TI[i]])) && SC=g st=up
				conf_mode_bad "$i" && SC=y
				aux=${C_PORT[$i]}
				[[ -n $aux ]] && aux=":$aux"
				add_row "$i" "${C_NAME[$i]}" "$st" "$SC" "$aux" "${C_NAME[$i]} ${C_ADDR[$i]} ${C_PATH[$i]}"
			done
			;;
		3)
			for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
				add_row "$i" "${Y_KEY[$i]}" "${Y_VAL[$i]}" "${Y_SC[$i]}" "" "${Y_KEY[$i]} ${Y_VAL[$i]} ${Y_NOTE[$i]}"
			done
			;;
		esac
	fi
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

conf_mode_bad() { # config index : 0 when others may read it (keys inside)
	local m=${C_MODE[$1]}
	[[ $m == -* && ${#m} -ge 10 ]] || return 1
	[[ ${m:4:6} != "------" ]]
}

prim_label() { # -> PRIM, what Enter does for the selection
	if ! ((LOADED)); then
		PRIM=wait
		return
	fi
	if ! sel_gi; then
		PRIM=refresh
		return
	fi
	case $SHEET in
	0) PRIM="show its peers" ;;
	1) PRIM=ping ;;
	2) if [[ ${C_MODE[$GI]} == dpapi ]]; then PRIM="up / down"; else PRIM=view; fi ;;
	3) if [[ -n ${Y_JT[$GI]} ]]; then PRIM="open ${Y_JT[$GI]}"; else PRIM=refresh; fi ;;
	esac
}

# --- SSH guard ------------------------------------------------------------------
int_ip4() { # integer -> IP4
	IP4="$((($1 >> 24) & 255)).$((($1 >> 16) & 255)).$((($1 >> 8) & 255)).$(($1 & 255))"
}

tun_holds() { # tunnel index, all = 0.0.0.0/0 counts too : 0 when the AllowedIPs of a peer hold the client -> HELD
	local k x from=${NT_SSH_FROM#::ffff:} IFS=,
	from=${from%%%*}
	for ((k = 0; k < ${#P_ALLOW[@]}; k++)); do
		[[ ${P_TUN[$k]:-} == "$1" ]] || continue
		for x in ${P_ALLOW[$k]}; do
			[[ $x == */0 && ${2:-} != all ]] && continue
			nt_in_net "$from" "$x" && HELD=$k && return 0
		done
	done
	return 1
}

ssh_on_tun() { # tunnel index : 0 when this SSH session arrived on the tunnel, or nobody can tell
	local x
	((${NT_SSH_IN:-0})) || return 1
	SOT="may have arrived"
	((NT_SSH)) || return 0
	SOT=arrived
	for x in ${T_ADDR[$1]}; do
		[[ ${x%/*} == "$NT_SSH_LADDR" ]] && return 0
	done
	# Through the tunnel one can also reach another address of this machine.
	((${T_UP[$1]:-0})) || return 1
	x=${T_IF[$1]}
	[[ ${T_BK[$1]} == ts && $VP_OS == linux ]] && x=tailscale0
	[[ -n $SSH_DEV && $SSH_DEV == "$x" ]] && return 0
	SOT="may have arrived"
	if [[ ${T_BK[$1]} == ts ]]; then
		for x in 100.64.0.0/10 fd7a:115c:a1e0::/48; do nt_in_net "$NT_SSH_FROM" "$x" && return 0; done
	fi
	x=""
	[[ -n $SSH_DEV ]] || x=all # a full tunnel holds everybody: only when the route is not known
	tun_holds "$1" "$x"
}

up_cuts() { # tunnel index : 0 when bringing it up may take the way back to this session's client -> UPW, why
	local c=${T_CONF[$1]} x
	((${NT_SSH_IN:-0})) || return 1
	UPW="nobody can tell whether ${T_NAME[$1]} takes the way back to you"
	[[ -n $NT_SSH_FROM && ${T_BK[$1]} == wg ]] || return 0
	((c < 0 || C_PRIV[c] < 0)) && return 0
	[[ ${C_MODE[$c]} == dpapi ]] && return 0
	UPW="${T_NAME[$1]} sends $NT_SSH_FROM into the tunnel"
	tun_holds "$1" all && return 0
	for x in ${T_ADDR[$1]}; do nt_in_net "$NT_SSH_FROM" "$x" && return 0; done
	return 1
}

own_part() { # conf tunnel : what this session hangs on, to compare -> OWN ; 1 = the file cannot be read
	local l x t b="" hit=0 peer=0 on=0 case_off=0 IFS=$' \t\n' from=${NT_SSH_FROM#::ffff:}
	from=${from%%%*} OWN=""
	t=$(r_root "$1" cat "$1") || return 1
	ssh_on_tun "$2" && on=1
	shopt -q nocasematch || case_off=1
	shopt -s nocasematch
	while IFS= read -r l; do
		l=${l%%#*} l=${l//[[:space:]]/}
		case $l in
		"") ;;
		\[*)
			((hit)) && OWN+=$b
			b="" hit=0 peer=0
			[[ $l == "[peer]" ]] && peer=1
			;;
		allowedips=*)
			b+="$l;" t=${l#*=}
			for x in ${t//,/ }; do [[ -z $from ]] || nt_in_net "$from" "$x" && hit=1; done
			;;
		privatekey=* | listenport=* | fwmark=*) ((on)) && OWN+="$l;" ;;
		*) ((peer)) && b+="$l;" ;;
		esac
	done <<<"$t"$'\n[end]'
	((case_off)) && shopt -u nocasematch
	return 0
}

ssh_via_peer() { # peer index : 0 when this SSH session comes from the peer, or nobody can tell
	local x full=0 IFS=,
	((${NT_SSH_IN:-0})) || return 1
	SVP="may come"
	[[ -n $NT_SSH_FROM ]] || return 0
	for x in ${P_ALLOW[$1]}; do
		if [[ $x == */0 ]]; then
			full=1
		elif nt_in_net "$NT_SSH_FROM" "$x"; then
			SVP=comes
			return 0
		fi
	done
	# A full tunnel carries it only when no other peer is more exact about the client.
	((full)) && ssh_on_tun "${P_TUN[$1]}" && ! tun_holds "${P_TUN[$1]}"
}

# --- Detail panes -----------------------------------------------------------
det_empty() {
	if [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		DL+=("${TX}to clear the search.${R}")
		return
	fi
	if ! ((LOADED)); then
		det_head "VPN"
		DL+=("${TX}Reading WireGuard and Tailscale…${R}")
		return
	fi
	case $SHEET in
	0)
		DL+=("${DI}no tunnels${R}")
		DL+=("")
		if [[ -z $WG && -z $TS ]]; then
			dl_wrap "$TX" "Neither WireGuard (wg, wg-quick) nor Tailscale is installed. Install one, then press r."
		else
			dl_wrap "$TX" "No WireGuard interface or config, and no tailnet. Put a wg-quick config in $VP_DIR, or run tailscale up."
		fi
		;;
	1) DL+=("${DI}no peers${R}") ;;
	2)
		DL+=("${DI}no configs${R}")
		DL+=("")
		case $CONF_ST in
		denied | unreadable) dl_wrap "$TX" "$VP_DIR needs root to read: S rescans through sudo." ;;
		*) dl_wrap "$TX" "wg-quick reads NAME.conf from $VP_DIR (VPN_WG_DIR to use another folder)." ;;
		esac
		;;
	3) DL+=("${DI}nothing to show${R}") ;;
	esac
}

det_tunnel() {
	local i=$1 c=${T_CONF[$1]} v
	det_head "${T_NAME[$i]}"
	tun_code "$i"
	det_state "$SC" "$TSX"
	if [[ ${T_BK[$i]} == ts ]]; then
		det_field backend tailscale
		[[ -n $TS_HOST ]] && det_field host "$TS_HOST"
		[[ -n $TS_IPS ]] && det_field address "$TS_IPS"
		[[ -n $TS_DNS ]] && det_field dns "${TS_DNS%.}"
		det_field nodes "${T_NPEER[$i]}"
		bytes_h "${T_RX[$i]}"
		v="rx $BH"
		bytes_h "${T_TX[$i]}"
		det_field traffic "$v · tx $BH"
		[[ -n $TS_HEALTH ]] && dl_wrap "$YE" "$TS_HEALTH"
		[[ -n $TS_AUTH ]] && dl_wrap "$YE" "log in: $TS_AUTH"
		if ssh_on_tun "$i"; then
			DL+=("")
			dl_wrap "$YE" "This SSH session $SOT over the tailnet: t (down) wants the name typed."
		fi
		cta_mark
		dl_cta "$SC" "$TSX" "show its nodes"
		if ((T_UP[i])); then dl_keys "t|down" "x|exit node" "y|copy IP" "O|net"; else dl_keys "t|up" "O|net"; fi
		return
	fi
	det_field backend wireguard
	[[ ${T_IF[$i]} != "${T_NAME[$i]}" ]] && det_field iface "${T_IF[$i]}"
	[[ -n ${T_ADDR[$i]} ]] && det_field address "${T_ADDR[$i]}"
	[[ -n ${T_PORT[$i]} ]] && det_field listen "${T_PORT[$i]}/udp"
	[[ -n ${T_PUB[$i]} ]] && det_long pubkey "${T_PUB[$i]}" 2
	det_field peers "${T_NPEER[$i]}"
	if ((T_UP[i])); then
		bytes_h "${T_RX[$i]}"
		v="rx $BH"
		bytes_h "${T_TX[$i]}"
		det_field traffic "$v · tx $BH"
		if ((T_HS[i] > 0)); then
			age_of $((NOW - T_HS[i]))
			det_field newest "handshake $AGE ago"
		fi
		[[ $WG_ST == denied ]] && dl_wrap "$YE" "Peers and keys need root: S rescans through sudo."
	fi
	if ((c >= 0)); then
		det_field config "${C_PATH[$c]}"
	else
		det_field config "none (made by hand: gone at reboot)"
	fi
	[[ -n ${T_AUTO[$i]} ]] && det_field boot "${T_AUTO[$i]}"
	if ssh_on_tun "$i"; then
		DL+=("")
		dl_wrap "$YE" "This SSH session $SOT through ${T_NAME[$i]}: t (down) and K want the name typed."
	fi
	cta_mark
	dl_cta "$SC" "$TSX" "show its peers"
	if ((c >= 0)) && [[ $VP_OS != windows ]]; then
		dl_keys "t|up/down" "i|new peer" "e|edit" "v|view" "K|rotate key" "y|copy key"
	else
		dl_keys "t|up/down" "y|copy key" "O|net"
	fi
}

det_peer() {
	local i=$1 v t=${P_TUN[$1]}
	peer_label "$i"
	det_head "$PL"
	peer_code "$i"
	if [[ ${P_BK[$i]} == ts ]]; then
		det_state "$SC" "$PS"
		det_field tailnet "${T_NAME[$t]}"
		[[ -n ${P_DNS[$i]} ]] && det_field dns "${P_DNS[$i]}"
		[[ -n ${P_ALLOW[$i]} ]] && det_field address "${P_ALLOW[$i]//,/ }"
		[[ -n ${P_OS[$i]} ]] && det_field os "${P_OS[$i]}"
		if ((P_ON[i] != 1)) && iso_epoch "${P_LAST[$i]}"; then
			age_of $((NOW - IE))
			det_field seen "$AGE ago"
		fi
		if [[ -n ${P_EP[$i]} ]]; then
			det_field path "direct · ${P_EP[$i]}"
		elif [[ -n ${P_RELAY[$i]} ]]; then
			det_field path "relayed (DERP ${P_RELAY[$i]})"
		fi
		bytes_h "${P_RX[$i]}"
		v="rx $BH"
		bytes_h "${P_TX[$i]}"
		det_field traffic "$v · tx $BH"
		case ${P_EXIT[$i]} in
		1) det_field exit "in use: your traffic leaves through it" ;;
		2) det_field exit "offered (x uses it)" ;;
		esac
		cta_mark
		dl_cta "$SC" "$PS" ping
		if ((P_EXIT[i])); then dl_keys "p|ping" "x|exit node" "y|copy IP"; else dl_keys "p|ping" "y|copy IP"; fi
		return
	fi
	if [[ $PS == down ]]; then
		det_state d "tunnel ${T_NAME[$t]} is down"
	else
		det_state "$SC" "handshake $PS"
	fi
	det_field tunnel "${T_NAME[$t]}"
	[[ -n ${P_PUB[$i]} ]] && det_long pubkey "${P_PUB[$i]}" 2
	[[ -n ${P_EP[$i]} ]] && det_field endpoint "${P_EP[$i]}"
	[[ -n ${P_ALLOW[$i]} ]] && det_long "allowed" "${P_ALLOW[$i]//,/, }" 3
	if ((P_LIVE[i])); then
		bytes_h "${P_RX[$i]}"
		v="rx $BH"
		bytes_h "${P_TX[$i]}"
		det_field traffic "$v · tx $BH"
	fi
	[[ -n ${P_KA[$i]} ]] && det_field keep "alive every ${P_KA[$i]}s"
	if ssh_via_peer "$i"; then
		DL+=("")
		dl_wrap "$YE" "This SSH session $SVP from this peer: d wants its name typed."
	fi
	cta_mark
	dl_cta "$SC" "$PS" ping
	dl_keys "p|ping" "d|remove" "y|copy key"
}

det_config() {
	local i=$1 k n=0
	local -a it=()
	det_head "${C_NAME[$i]}"
	if ((C_TI[i] >= 0 && T_UP[C_TI[i]])); then det_state g up; else det_state d down; fi
	det_field file "${C_PATH[$i]}"
	if [[ ${C_MODE[$i]} == dpapi ]]; then
		dl_wrap "$DI" "WireGuard for Windows keeps this config encrypted: edit it in the WireGuard app."
		cta_mark
		dl_cta d "${C_NAME[$i]}" "up / down"
		dl_keys "t|up/down" "O|firewall"
		return
	fi
	if [[ -n ${C_MODE[$i]} ]]; then
		if conf_mode_bad "$i"; then
			det_field mode "${C_MODE[$i]}"
			dl_wrap "$YE" "Others can read this file and the private key in it: chmod 600 ${C_PATH[$i]}"
		else
			det_field mode "${C_MODE[$i]} (uid ${C_UID[$i]})"
		fi
	fi
	[[ -n ${C_ADDR[$i]} ]] && det_field address "${C_ADDR[$i]//,/, }"
	[[ -n ${C_PORT[$i]} ]] && det_field listen "${C_PORT[$i]}/udp"
	[[ -n ${C_DNS[$i]} ]] && det_field dns "${C_DNS[$i]}"
	[[ -n ${C_PUB[$i]} ]] && det_long pubkey "${C_PUB[$i]}" 2
	((C_PRIV[i] == 0)) && dl_wrap "$YE" "No PrivateKey line: wg-quick cannot bring this up."
	((C_PRIV[i] < 0)) && dl_wrap "$YE" "Not readable as you: S rescans through sudo."
	[[ -n ${C_AUTO[$i]} ]] && det_field boot "wg-quick@${C_NAME[$i]}: ${C_AUTO[$i]}"
	for ((k = 0; k < ${#N_CONF[@]}; k++)); do
		[[ ${N_CONF[$k]} == "${C_NAME[$i]}" ]] || continue
		n=$((n + 1))
		if [[ -n ${N_NAME[$k]} ]]; then
			it+=("${N_NAME[$k]} ${N_ALLOW[$k]%%,*}")
		else
			short_key "${N_PUB[$k]}"
			it+=("$SK ${N_ALLOW[$k]%%,*}")
		fi
	done
	if ((n)); then
		det_sub "peers · $n"
		for k in "${it[@]}"; do
			ctl_clean k "$k"
			fit_to k "$k" "$DET_W"
			DL+=("${TX}${k}${R}")
		done
	fi
	cta_mark
	dl_cta g "${C_NAME[$i]}" view
	dl_keys "e|edit" "i|new peer" "t|up/down" "K|rotate key" "O|firewall"
}

det_system() {
	local i=$1
	det_head "${Y_KEY[$i]}"
	det_state "${Y_SC[$i]}" "${Y_VAL[$i]}"
	[[ -n ${Y_NOTE[$i]} ]] && {
		DL+=("")
		dl_wrap "$TX" "${Y_NOTE[$i]}"
	}
	cta_mark
	if [[ -n ${Y_JT[$i]} ]]; then
		dl_cta "${Y_SC[$i]}" "${Y_VAL[$i]}" "open ${Y_JT[$i]}"
		dl_keys "O|${Y_JT[$i]}" "S|rescan as root" "r|refresh"
	else
		dl_keys "S|rescan as root" "r|refresh"
	fi
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if ! ((LOADED)) || ! sel_gi; then
		det_empty
		return
	fi
	case $SHEET in
	0) det_tunnel "$GI" ;;
	1) det_peer "$GI" ;;
	2) det_config "$GI" ;;
	3) det_system "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("t|up/down" "i|new peer" "x|exit node" "e|edit" "K|rotate" "y|copy" "S|root") ;;
	1) KK=("p|ping" "d|remove" "x|exit node" "y|copy" "S|root") ;;
	2) KK=("e|edit" "v|view" "i|new peer" "t|up/down" "K|rotate" "S|root") ;;
	3) KK=("O|open" "S|root") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0 | 2)
		ST_C="  ${GR}●${R}${DI} up  ${R}${DI}○ down  ${R}${YE}●${R}${DI} needs you${R}"
		ST_P="  ● up  ○ down  ● needs you"
		;;
	1)
		ST_C="  ${GR}●${R}${DI} online / recent  ${R}${YE}●${R}${DI} stale  ${R}${DI}○ never / offline${R}"
		ST_P="  ● online / recent  ● stale  ○ never / offline"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} ok  ${R}${YE}●${R}${DI} check  ${R}${RE}●${R}${DI} problem${R}"
		ST_P="  ● ok  ● check  ● problem"
		;;
	esac
}

sheet_counts() {
	up_count
	CNP="${COUNT} shown  ·  ${UPN} up"
}

header_right2() { # cols -> H2 / H2P
	if ! ((LOADED)); then
		H2P="vpn …"
		H2="${DI}${H2P}${R}"
		return
	fi
	up_count
	H2P="${#T_NAME[@]} tunnels"
	((${#T_NAME[@]} == 1)) && H2P="1 tunnel"
	H2="${DI}${H2P}  ·  "
	H2P+="  ·  ${UPN} up"
	if ((UPN)); then
		H2+="${R}${GR}${UPN} up${R}"
	else
		H2="${DI}${H2P}${R}"
	fi
}

empty_msg() {
	if [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	elif ! ((LOADED)); then
		EMSG="reading WireGuard and Tailscale…"
	else
		EMSG="nothing here"
	fi
}

on_return() { start_scan; }

jump_to() { # index -> JT
	case $SHEET in
	0 | 1) JT=net ;;
	2) JT=firewall ;;
	3) JT=${Y_JT[$1]} ;;
	esac
}

cmd_label() { # cmd... -> SHOWN, as the user would type it (no secret is ever an argument)
	local w pre=""
	while (($#)); do
		case $1 in
		as_root)
			[[ -n ${SUDO:-} ]] && pre="sudo "
			shift
			;;
		w_root | r_root)
			{ [[ $1 == w_root ]] && writable "$2"; } || { [[ $1 == r_root && -r $2 ]]; } || pre="${SUDO:+sudo }"
			shift 2
			;;
		nt_nopc) shift ;;
		*) break ;;
		esac
	done
	case $1 in
	vp_append_peer) writable "$2" || pre="${SUDO:+sudo }" ;;
	vp_backup | vp_set_privkey | vp_del_peer) writable "${2%/*}" || pre="${SUDO:+sudo }" ;;
	esac
	case $1 in
	vp_append_peer) SHOWN="${pre}append [Peer] “$3” (${4:0:8}…) to $2" && return ;;
	vp_backup) SHOWN="${pre}cp -p $2 ${2%/*}/.${2##*/}.bak-$3   # keeps the newest 5" && return ;;
	vp_set_privkey) SHOWN="${pre}set the new PrivateKey in $2 (from a 0600 temp file)" && return ;;
	vp_del_peer) SHOWN="${pre}remove the [Peer] ${3:0:8}… from $2" && return ;;
	vp_syncconf) SHOWN="${SUDO:+sudo }wg syncconf $2 <(wg-quick strip $3)" && return ;;
	esac
	SHOWN=$pre
	[[ $1 == */* && ($1 == "$WG" || $1 == "$WGQ" || $1 == "$TS" || $1 == "$WGEXE") ]] && set -- "${1##*/}" "${@:2}"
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
		"${B}PgUp PgDn${R}      jump one page"
		"${B}g${R} / ${B}G${R}          first / last"
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}4${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet"
		"${B}r${R}              refresh  ${DI}·${R}  ${B}S${R} rescan as root"
		""
		"${A}tunnels${R}        ${B}Enter${R} its peers ${DI}·${R} ${B}t${R} up/down ${DI}·${R} ${B}x${R} exit node"
		"${A}peers${R}          ${B}p${R} ping ${DI}·${R} ${B}d${R} remove ${DI}·${R} ${B}y${R} copy key / IP"
		"${A}configs${R}        ${B}e${R} edit ${DI}·${R} ${B}v${R} view ${DI}·${R} ${B}i${R} new peer ${DI}·${R} ${B}K${R} rotate key"
		"${A}system${R}         ${B}O${R} opens firewall / net"
		"${A}guards${R}         secrets are never shown; a change to the tunnel"
		"               this SSH session uses wants its name typed"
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

# --- Actions ----------------------------------------------------------------
need_loaded() {
	((LOADED)) && return 0
	toast "still reading…" "$YE"
	return 1
}

need_fx_off() { # changes never run while fixtures replay a host
	[[ -z $FX ]] && return 0
	toast "VPN_FIXTURES is set — changes are off" "$YE"
	return 1
}

need_wg_local() { # the actions that write configs (not on Windows: DPAPI)
	if [[ $VP_OS == windows ]]; then
		toast "on Windows the WireGuard app owns the configs — use it for this" "$YE"
		return 1
	fi
	[[ -n $WG ]] && return 0
	toast "wg is not installed (wireguard-tools)" "$RE"
	return 1
}

sel_tun() { # -> TI, the tunnel of the selected row; 1 when none
	sel_gi || return 1
	case $SHEET in
	0) TI=$GI ;;
	1) TI=${P_TUN[$GI]} ;;
	2) TI=${C_TI[$GI]} ;;
	*) return 1 ;;
	esac
	((TI >= 0))
}

sel_conf() { # -> CI and CP, the config of the selected row; 1 (and a toast) when none
	CI=-1 CP=""
	sel_gi || return 1
	case $SHEET in
	0) CI=${T_CONF[$GI]} ;;
	1) [[ ${P_BK[$GI]} == wg ]] && CI=${T_CONF[${P_TUN[$GI]}]} ;;
	2) CI=$GI ;;
	esac
	if ((CI < 0)); then
		toast "no config file for this row" "$YE"
		return 1
	fi
	CP=${C_PATH[$CI]}
	return 0
}

vp_td() { # a fresh 0700 temp folder for key material -> VP_TD
	vp_td_rm
	VP_TD=$(umask 077 && mktemp -d "${TMPDIR:-/tmp}/vpn-keys.XXXXXX") || {
		VP_TD=""
		return 1
	}
}

vp_td_rm() {
	[[ -n $VP_TD && -d $VP_TD ]] && rm -rf -- "$VP_TD"
	VP_TD=""
}

typed_ok() { # name reason : the name typed back, or 1
	local a
	printf '  %s%s%s\n\n' "$YE" "$2" "$R"
	ask_name a "  Type the name ($1) to go on: " "$1"
	[[ $a == "$1" ]]
}

wg_shown() { # wg-ish cmd... : run_shown with root where the OS needs it
	case $VP_OS in
	windows) run_shown nt_nopc "$@" ;;
	*) run_shown as_root "$@" ;;
	esac
}

ts_shown() { # tailscale args... : root on Linux (unless you are its operator)
	case $VP_OS in
	linux) run_shown as_root "$TS" "$@" ;;
	windows) run_shown nt_nopc "$TS" "$@" ;;
	*) run_shown "$TS" "$@" ;;
	esac
}

unit_ok() { # tunnel index : 0 when systemd manages it (wg-quick@NAME enabled)
	[[ $VP_OS == linux && $VP_DIR == /etc/wireguard && ${T_AUTO[$1]} == enabled ]] &&
		command -v systemctl >/dev/null 2>&1
}

win_path() { # unix path -> WP, its Windows form (cygpath; a fork, actions only)
	WP=$(cygpath -w -- "$1" 2>/dev/null) || WP=$1
}

stamp_now() { # -> STAMP (YYYYmmdd-HHMMSS; one fork, actions only)
	STAMP=$(date +%Y%m%d-%H%M%S)
}

# Config writes, as functions so run_shown can show them in words (cmd_label).
vp_backup() { # conf stamp : a copy next to it, the newest 5 kept
	# The stamp sorts by name (cp -p keeps the original's mtime, so -t cannot).
	w_root "${1%/*}" sh -c 'd=${1%/*} b=${1##*/}
cp -p "$1" "$d/.$b.bak-$2" || exit 1
set -- "$d/.$b".bak-*
while [ $# -gt 5 ]; do rm -f -- "$1"; shift; done' sh "$1" "$2"
}

vp_append_peer() { # conf name pub pskfile address
	w_root "$1" sh -c 'umask 077
{ printf "\n# Name = %s\n[Peer]\nPublicKey = %s\nPresharedKey = " "$2" "$3"; cat "$4"; printf "AllowedIPs = %s\n" "$5"; } >>"$1"' sh "$@"
}

vp_set_privkey() { # conf keyfile
	w_root "${1%/*}" sh -c 'umask 077
awk -v kf="$2" "$3" "$1" >"$1.new" && chmod 600 "$1.new" && mv -f "$1.new" "$1" || { rm -f "$1.new"; exit 1; }' sh "$1" "$2" "$VP_SETKEY_AWK"
}

vp_del_peer() { # conf pub
	w_root "${1%/*}" sh -c 'umask 077
awk -v pub="$2" "$3" "$1" >"$1.new" && chmod 600 "$1.new" && mv -f "$1.new" "$1" || { rm -f "$1.new"; exit 1; }' sh "$1" "$2" "$VP_DELPEER_AWK"
}

vp_syncconf() { # iface conf : apply the config to the running interface, keep it up
	as_root "$BASH" -c '"$1" syncconf "$2" <("$3" strip "$4")' _ "$WG" "$1" "$WGQ" "$2"
}

do_peers_of() { # Enter on a tunnel : its peers
	sel_gi || return
	set_sheet 1
	QUERY=${T_NAME[$GI]}
	SEARCHING=0 # a kept filter: keys act, Esc clears it
	build_list
	toast "peers of ${T_NAME[$GI]} — Esc clears the filter" "$DI"
}

do_toggle() { # t : up / down
	need_loaded || return
	action_busy && return
	sel_tun || {
		not_here t "up / down works on tunnels and configs"
		return
	}
	need_fx_off || return
	local i=$TI n=${T_NAME[$TI]} c=${T_CONF[$TI]} p=""
	((c >= 0)) && p=${C_PATH[$c]}
	if [[ ${T_BK[$i]} == ts ]]; then
		if ((T_UP[i])); then
			term_open "Tailscale down"
			if ssh_on_tun "$i"; then
				typed_ok "$n" "This SSH session $SOT over the tailnet${NT_SSH_LADDR:+ ($NT_SSH_LADDR)}: taking it down cuts the session." || {
					term_close "cancelled — still up"
					return
				}
			elif ! confirm_yes "  Disconnect this machine from the tailnet $n? [y/N] "; then
				term_close "cancelled — still up"
				return
			fi
			printf '\n'
			if ts_shown down; then term_close "tailscale is down" "$GR"; else term_close "tailscale down failed" "$RE"; fi
		else
			term_open "Tailscale up"
			printf '  %sA first login prints a URL to open in a browser; it waits until you log in (Ctrl-C stops waiting).%s\n\n' "$DI" "$R"
			# An exit node or routes accepted earlier come back with it.
			if up_cuts "$i"; then
				typed_ok "$n" "You are connected over SSH: $UPW." || {
					term_close "cancelled — still down"
					return
				}
			fi
			if ts_shown up; then term_close "tailscale is up" "$GR"; else term_close "tailscale up failed — see the output" "$RE"; fi
		fi
		return
	fi
	if [[ $VP_OS == windows ]]; then
		[[ -n $WGEXE ]] || {
			toast "WireGuard for Windows is not installed" "$RE"
			return
		}
		[[ -n ${_NT_LIB_LOADED:-} ]] && nt_is_admin || {
			toast "tunnel services need an elevated Git Bash (Run as administrator)" "$YE"
			return
		}
	elif [[ -z $WGQ ]]; then
		toast "wg-quick is not installed (wireguard-tools)" "$RE"
		return
	fi
	if ((T_UP[i])); then
		term_open "Down — $n"
		if ssh_on_tun "$i"; then
			typed_ok "$n" "This SSH session $SOT through $n${NT_SSH_LADDR:+ ($NT_SSH_LADDR)}: taking it down cuts the session." || {
				term_close "cancelled — $n is still up"
				return
			}
		else
			printf '  %s%s peer(s) lose the tunnel until it is up again.%s\n\n' "$DI" "${T_NPEER[$i]}" "$R"
			confirm_yes "  Take $n down? [y/N] " || {
				term_close "cancelled — $n is still up"
				return
			}
		fi
		printf '\n'
		if [[ $VP_OS == windows ]]; then
			wg_shown "$WGEXE" /uninstalltunnelservice "$n"
		elif unit_ok "$i"; then
			run_shown as_root systemctl stop "wg-quick@$n"
		elif [[ -n $p ]]; then
			wg_shown "$WGQ" down "$p"
		elif [[ $VP_OS == linux ]]; then
			printf '  %s%s has no config: it is deleted (it was made by hand).%s\n' "$DI" "$n" "$R"
			run_shown as_root ip link delete dev "${T_IF[$i]}"
		else
			term_close "$n has no config — take it down where it was made" "$YE"
			return
		fi
		if ((RC == 0)); then term_close "$n is down" "$GR"; else term_close "could not take $n down" "$RE"; fi
		return
	fi
	[[ -n $p ]] || {
		toast "$n has no config to bring up" "$YE"
		return
	}
	term_open "Up — $n"
	if up_cuts "$i"; then
		typed_ok "$n" "You are connected over SSH: $UPW. That can cut this session." || {
			term_close "cancelled — $n is still down"
			return
		}
	fi
	if [[ $VP_OS == windows ]]; then
		win_path "$p"
		wg_shown "$WGEXE" /installtunnelservice "$WP"
	elif unit_ok "$i"; then
		run_shown as_root systemctl start "wg-quick@$n"
	else
		wg_shown "$WGQ" up "$p"
	fi
	if ((RC == 0)); then term_close "$n is up" "$GR"; else term_close "could not bring $n up — see the output" "$RE"; fi
}

do_exit_node() { # x : pick a Tailscale exit node, or clear it
	need_loaded || return
	action_busy && return
	need_fx_off || return
	[[ -n $TS && $TS_STATE == Running ]] || {
		toast "Tailscale is not running" "$YE"
		return
	}
	local k n=0 cur="" a ip pick=""
	local -a opt=()
	for ((k = 0; k < ${#P_BK[@]}; k++)); do
		[[ ${P_BK[$k]} == ts ]] && ((P_EXIT[k])) || continue
		opt+=("$k")
		((P_EXIT[k] == 1)) && cur=${P_NAME[$k]}
	done
	if ((SHEET == 1)) && sel_gi && [[ ${P_BK[$GI]} == ts ]]; then
		((P_EXIT[GI])) || {
			toast "${P_NAME[$GI]} does not offer itself as an exit node" "$YE"
			return
		}
		pick=$GI
	fi
	((${#opt[@]})) || [[ -n $cur ]] || {
		toast "no node of this tailnet offers an exit node" "$YE"
		return
	}
	term_open "Exit node"
	if [[ -z $pick ]]; then
		printf '  Now: %s\n\n' "${cur:-none (traffic leaves from here)}"
		for k in "${opt[@]}"; do
			n=$((n + 1))
			a=${P_NAME[$k]}
			((P_EXIT[k] == 1)) && a+="   (in use)"
			((P_ON[k] == 1)) || a+="   (offline)"
			printf '  %s%2d%s  %s\n' "$B" "$n" "$R" "$a"
		done
		printf '  %s 0%s  none\n\n' "$B" "$R"
		ask a "  Number: "
		if [[ $a == 0 ]]; then
			pick=-1
		elif [[ $a =~ ^[0-9]+$ ]] && ((a >= 1 && a <= ${#opt[@]})); then
			pick=${opt[$((a - 1))]}
		else
			term_close "cancelled — exit node unchanged"
			return
		fi
	fi
	if ((pick >= 0)); then
		ip=${P_ALLOW[$pick]%%,*}
		printf '\n  %sAll internet traffic of this machine then leaves through %s.%s\n' "$DI" "${P_NAME[$pick]}" "$R"
	fi
	if ((${NT_SSH_IN:-0})); then
		typed_ok tailscale "You are connected over SSH: changing where traffic leaves can cut this session." || {
			term_close "cancelled — exit node unchanged"
			return
		}
	fi
	printf '\n'
	if ((pick < 0)); then
		ts_shown set --exit-node=
	else
		ts_shown set "--exit-node=$ip"
	fi
	if ((RC == 0)); then term_close "exit node updated" "$GR"; else term_close "could not change the exit node" "$RE"; fi
}

next_free() { # config index -> NF (a free IPv4 in the tunnel subnet) and NET4 (the subnet); 1 when none
	local a x p net bc h used=" " k y IFS=,
	NF="" NET4=""
	for a in ${C_ADDR[$1]}; do
		[[ $a == *.*/* ]] && break
		a=""
	done
	[[ -n ${a:-} ]] || return 1
	p=${a#*/}
	[[ $p =~ ^[0-9]{1,3}$ ]] || return 1
	p=$((10#$p))
	((p >= 8 && p <= 30)) || return 1
	nt_ip4 "${a%/*}" || return 1
	x=$I4
	used+="$x "
	net=$(((x >> (32 - p)) << (32 - p)))
	bc=$((net | ((1 << (32 - p)) - 1)))
	int_ip4 "$net"
	NET4="$IP4/$p"
	for ((k = 0; k < ${#N_CONF[@]}; k++)); do
		[[ ${N_CONF[$k]} == "${C_NAME[$1]}" ]] || continue
		for y in ${N_ALLOW[$k]}; do
			nt_ip4 "${y%/*}" && used+="$I4 "
		done
	done
	for ((h = net + 1; h < bc; h++)); do
		[[ $used == *" $h "* ]] && continue
		int_ip4 "$h"
		NF=$IP4
		return 0
	done
	return 1
}

ok_peer_name() { [[ -n $1 && ${#1} -le 32 && $1 != *[!A-Za-z0-9._\ -]* ]]; }

do_new_peer() { # i : a key pair, a [Peer] in the config, the client config shown once
	need_loaded || return
	action_busy && return
	need_wg_local || return
	sel_conf || return
	need_fx_off || return
	local ci=$CI cp=$CP ti=${C_TI[$CI]} name a ep allow dns spub pub k f
	term_open "New peer — ${C_NAME[$ci]}"
	if [[ -z ${C_PORT[$ci]} ]]; then
		printf '  %s%s has no ListenPort: it is a client config, and peers cannot reach it.%s\n' "$RE" "${C_NAME[$ci]}" "$R"
		term_close "new peer cancelled" "$YE"
		return
	fi
	if ! next_free "$ci"; then
		printf '  %sNo free IPv4 address in %s (or no IPv4 Address line).%s\n' "$RE" "${C_ADDR[$ci]:-the config}" "$R"
		term_close "new peer cancelled" "$YE"
		return
	fi
	ask name "  Peer name (letters, digits, . _ - and spaces): "
	if ! ok_peer_name "$name"; then
		term_close "new peer cancelled — not a usable name" "$YE"
		return
	fi
	for ((k = 0; k < ${#N_CONF[@]}; k++)); do
		[[ ${N_CONF[$k]} == "${C_NAME[$ci]}" && ${N_NAME[$k]} == "$name" ]] || continue
		term_close "new peer cancelled — ${C_NAME[$ci]} already has a peer named $name" "$YE"
		return
	done
	ask a "  Its address: " "$NF"
	nt_ip4 "$a" && nt_in_net "$a" "$NET4" || {
		term_close "new peer cancelled — $a is not inside $NET4" "$YE"
		return
	}
	for ((k = 0; k < ${#N_CONF[@]}; k++)); do
		[[ ${N_CONF[$k]} == "${C_NAME[$ci]}" && ",${N_ALLOW[$k]}," == *",$a/32,"* ]] || continue
		term_close "new peer cancelled — $a is taken by ${N_NAME[$k]:-another peer}" "$YE"
		return
	done
	[[ " ${T_ADDR[$ti]} ${C_ADDR[$ci]//,/ } " == *" $a/"* ]] && {
		term_close "new peer cancelled — $a is this server's own address" "$YE"
		return
	}
	ep=""
	((${NT_SSH:-0})) && ep=$NT_SSH_LADDR
	ask ep "  This server's public host name or IP (the peer connects to it): " "$ep"
	ep=${ep#[}
	ep=${ep%]}
	[[ -n $ep && $ep != *[!A-Za-z0-9.:_-]* ]] || {
		term_close "new peer cancelled — no usable host" "$YE"
		return
	}
	ask allow "  Route (s) only $NET4 or (a) all traffic through the tunnel? [s]: " s
	case $allow in
	a | A) allow="0.0.0.0/0, ::/0" ;;
	*) allow=$NET4 ;;
	esac
	ask dns "  DNS for the peer (empty = none): "
	[[ $dns != *[!A-Za-z0-9.:,\ ]* ]] || dns=""
	vp_td || {
		term_close "cannot create a temp folder" "$RE"
		return
	}
	# Keys: files only, never arguments or variables (the public key is public).
	if ! (umask 077 && "$WG" genkey >"$VP_TD/key" && "$WG" pubkey <"$VP_TD/key" >"$VP_TD/pub" && "$WG" genpsk >"$VP_TD/psk"); then
		vp_td_rm
		term_close "wg could not make keys" "$RE"
		return
	fi
	IFS= read -r pub <"$VP_TD/pub"
	spub=${T_PUB[$ti]}
	[[ -n $spub ]] || spub=${C_PUB[$ci]}
	if [[ -z $spub ]]; then
		spub=$(r_root "$cp" sh -c 'sed -n "s/^[[:space:]]*[Pp]rivate[Kk]ey[[:space:]]*=[[:space:]]*//p" "$1" | head -n 1 | "$2" pubkey' sh "$cp" "$WG" 2>/dev/null)
	fi
	[[ -n $spub ]] || {
		vp_td_rm
		term_close "cannot read the server's public key" "$RE"
		return
	}
	printf '\n  %sa key pair and a preshared key, made in a 0600 temp folder%s\n\n' "$DI" "$R"
	stamp_now
	run_shown vp_backup "$cp" "$STAMP" || {
		vp_td_rm
		term_close "backup failed — nothing changed" "$RE"
		return
	}
	run_shown vp_append_peer "$cp" "$name" "$pub" "$VP_TD/psk" "$a/32" || {
		vp_td_rm
		term_close "could not write ${C_NAME[$ci]} — nothing changed" "$RE"
		return
	}
	if ((T_UP[ti])); then
		wg_shown "$WG" set "${T_IF[$ti]}" peer "$pub" preshared-key "$VP_TD/psk" allowed-ips "$a/32" ||
			printf '  %sThe config has the peer; t down and up applies it.%s\n' "$YE" "$R"
	fi
	if ((GATE_HIT)); then # the peer was not added: no config to hand out
		vp_td_rm
		term_close
		return
	fi
	f=$VP_TD/client.conf
	(umask 077 && : >"$f")
	{
		printf '[Interface]\nPrivateKey = '
		cat -- "$VP_TD/key"
		printf 'Address = %s/32\n' "$a"
		[[ -n $dns ]] && printf 'DNS = %s\n' "$dns"
		printf '\n[Peer]\nPublicKey = %s\nPresharedKey = ' "$spub"
		cat -- "$VP_TD/psk"
		[[ $ep == *:* ]] && ep="[$ep]" # IPv6: [addr]:port
		printf 'Endpoint = %s:%s\nAllowedIPs = %s\nPersistentKeepalive = 25\n' "$ep" "${C_PORT[$ci]}" "$allow"
	} >"$f"
	printf '\n  %sThe client config holds the peer'"'"'s private key: it is shown once and not kept.%s\n' "$YE" "$R"
	# Printed, not paged: the viewer keeps a copy of what it shows.
	printf '\n'
	while IFS= read -r a; do printf '    %s\n' "$a"; done <"$f"
	printf '\n'
	ask a "  Save it to a file (empty = do not save): "
	if [[ -n $a ]]; then
		[[ $a == "~" || $a == "~/"* ]] && a="$HOME${a#\~}"
		if [[ -e $a ]]; then
			printf '  %s%s exists — not overwritten.%s\n' "$RE" "$a" "$R"
		elif (umask 077 && cat -- "$f" >"$a"); then
			printf '  saved %s (0600)\n' "$a"
		fi
	fi
	if declare -F ut_clip >/dev/null && GATE_READ=1 confirm_yes "  Copy it to the clipboard? [y/N] "; then
		ut_clip "$(<"$f")" && printf '  copied (%s)\n' "$UT_CLIPW"
	fi
	vp_td_rm
	term_close "peer $name added to ${C_NAME[$ci]}" "$GR"
}

do_edit() { # e : the config in the editor, then apply it to a running tunnel
	need_loaded || return
	action_busy && return
	need_wg_local || return
	sel_conf || return
	need_fx_off || return
	local ci=$CI cp=$CP ti=${C_TI[$CI]} own="" a=""
	term_open "Edit — ${C_NAME[$ci]}"
	((ti >= 0 && T_UP[ti] && ${NT_SSH_IN:-0})) && own_part "$cp" "$ti" && own=$OWN
	stamp_now
	run_shown vp_backup "$cp" "$STAMP" || {
		term_close "backup failed — not opened" "$RE"
		return
	}
	edit_file "$cp"
	case $? in
	1)
		term_close "${C_NAME[$ci]} unchanged"
		return
		;;
	2)
		term_close "cannot edit $cp" "$RE"
		return
		;;
	esac
	if ((ti >= 0 && T_UP[ti])) && [[ -n $WGQ ]]; then
		printf '\n  %swg syncconf applies peers and keys without dropping the tunnel; Address, DNS and MTU need t (down and up).%s\n' "$DI" "$R"
		if ((${NT_SSH_IN:-0})) && { ! own_part "$cp" "$ti" || [[ $OWN != "$own" ]]; }; then
			typed_ok "${C_NAME[$ci]}" "This changes the peer your SSH session comes from, or the tunnel under it: applying it can cut the session." || {
				term_close "${C_NAME[$ci]} saved, not applied"
				return
			}
			a=y
		elif confirm_yes "  Apply to the running ${C_NAME[$ci]} now? [y/N] "; then a=y; fi
		if [[ $a == y ]]; then
			printf '\n'
			if run_shown vp_syncconf "${T_IF[$ti]}" "$cp"; then
				term_close "${C_NAME[$ci]} saved and applied" "$GR"
			else
				term_close "saved, but syncconf failed — see the output" "$RE"
			fi
			return
		fi
	fi
	term_close "${C_NAME[$ci]} saved (a backup is next to it)" "$GR"
}

do_view() { # v / Enter on a config : secrets masked
	need_loaded || return
	action_busy && return
	sel_conf || return
	[[ ${C_MODE[$CI]} == dpapi ]] && {
		toast "encrypted by WireGuard for Windows — open it in the WireGuard app" "$YE"
		return
	}
	local cp=$CP
	term_open "View — ${C_NAME[$CI]}"
	if [[ ! -r $cp ]] && needs_sudo && [[ -z $FX ]]; then
		run_read sudo -v || {
			term_close "sudo failed — cannot read $cp" "$RE"
			return
		}
	fi
	page r_root "$cp" awk "$VP_MASK_AWK" "$cp"
	term_close
}

do_rotate() { # K : a new private key for the tunnel; every peer must update
	need_loaded || return
	action_busy && return
	need_wg_local || return
	sel_conf || return
	need_fx_off || return
	local ci=$CI cp=$CP ti=${C_TI[$CI]} n=${C_NAME[$CI]} pub
	term_open "Rotate the key — $n"
	printf '  %sEvery peer of %s stops working until its [Peer] PublicKey is the new key.%s\n' "$RE" "$n" "$R"
	printf '  %sThe new public key is shown at the end; the old config is backed up next to it.%s\n\n' "$DI" "$R"
	if ssh_on_tun "$ti"; then
		printf '  %sThis SSH session %s through %s: it drops as soon as the key changes.%s\n' "$YE" "$SOT" "$n" "$R"
	fi
	typed_ok "$n" "Rotating breaks the tunnel for every peer until they update." || {
		term_close "cancelled — key unchanged"
		return
	}
	vp_td || {
		term_close "cannot create a temp folder" "$RE"
		return
	}
	if ! (umask 077 && "$WG" genkey >"$VP_TD/key" && "$WG" pubkey <"$VP_TD/key" >"$VP_TD/pub"); then
		vp_td_rm
		term_close "wg could not make a key" "$RE"
		return
	fi
	IFS= read -r pub <"$VP_TD/pub"
	printf '\n'
	stamp_now
	run_shown vp_backup "$cp" "$STAMP" || {
		vp_td_rm
		term_close "backup failed — key unchanged" "$RE"
		return
	}
	run_shown vp_set_privkey "$cp" "$VP_TD/key" || {
		vp_td_rm
		term_close "could not write $n — key unchanged" "$RE"
		return
	}
	if ((ti >= 0 && T_UP[ti])); then
		wg_shown "$WG" set "${T_IF[$ti]}" private-key "$VP_TD/key" ||
			printf '  %sThe config has the new key; t down and up applies it.%s\n' "$YE" "$R"
	fi
	vp_td_rm
	if ((GATE_HIT)); then # this key was never installed: do not hand it out
		term_close
		return
	fi
	printf '\n  new public key   %s%s%s\n' "$B" "$pub" "$R"
	if declare -F ut_clip >/dev/null && GATE_READ=1 confirm_yes "  Copy it to the clipboard? [y/N] "; then
		ut_clip "$pub" && printf '  copied (%s)\n' "$UT_CLIPW"
	fi
	term_close "$n has a new key — update its peers" "$GR"
}

do_remove_peer() { # d : a WireGuard peer, live and from its config
	need_loaded || return
	action_busy && return
	((SHEET == 1)) && sel_gi || {
		not_here d "remove works on the PEERS sheet"
		return
	}
	local i=$GI ti=${P_TUN[$GI]} c cp="" pub=${P_PUB[$GI]} k
	[[ ${P_BK[$i]} == wg ]] || {
		toast "tailnet nodes are removed in the Tailscale admin console" "$YE"
		return
	}
	need_wg_local || return
	need_fx_off || return
	[[ -n $pub ]] || {
		toast "this peer has no public key" "$YE"
		return
	}
	c=${T_CONF[$ti]}
	if ((c >= 0)); then
		# Only a config that lists the peer is rewritten.
		for ((k = 0; k < ${#N_CONF[@]}; k++)); do
			[[ ${N_CONF[$k]} == "${C_NAME[$c]}" && ${N_PUB[$k]} == "$pub" ]] && cp=${C_PATH[$c]}
		done
	fi
	peer_label "$i"
	term_open "Remove peer — $PL"
	printf '  tunnel   %s\n  key      %s\n  allowed  %s\n\n' "${T_NAME[$ti]}" "$pub" "${P_ALLOW[$i]:--}"
	if ssh_via_peer "$i"; then
		typed_ok "$PL" "This SSH session $SVP from this peer${NT_SSH_FROM:+ ($NT_SSH_FROM)}: removing it cuts the session." || {
			term_close "cancelled — nothing removed"
			return
		}
	else
		confirm_yes "  Remove $PL from ${T_NAME[$ti]}? [y/N] " || {
			term_close "cancelled — nothing removed"
			return
		}
	fi
	printf '\n'
	if [[ -n $cp ]]; then
		stamp_now
		run_shown vp_backup "$cp" "$STAMP" || {
			term_close "backup failed — nothing removed" "$RE"
			return
		}
		run_shown vp_del_peer "$cp" "$pub" || {
			term_close "could not remove it from $cp" "$RE"
			return
		}
	else
		printf '  %sThe config does not list this peer: it is removed from the live tunnel only.%s\n' "$DI" "$R"
	fi
	if ((P_LIVE[i] && T_UP[ti])); then
		wg_shown "$WG" set "${T_IF[$ti]}" peer "$pub" remove || {
			term_close "removed from the config; the live tunnel still has it (t down and up)" "$YE"
			return
		}
	fi
	term_close "$PL removed" "$GR"
}

ping_target() { # peer index -> PT, a single address of the peer; 1 when none
	local x IFS=,
	PT=""
	if [[ ${P_BK[$1]} == ts ]]; then
		PT=${P_ALLOW[$1]%%,*}
		[[ -n $PT ]]
		return
	fi
	for x in ${P_ALLOW[$1]}; do
		case $x in
		*/32 | */128) PT=${x%/*} && return 0 ;;
		esac
	done
	return 1
}

do_ping() { # p / Enter on a peer
	need_loaded || return
	action_busy && return
	((SHEET == 1)) && sel_gi || {
		not_here p "ping works on the PEERS sheet"
		return
	}
	need_fx_off || return
	local i=$GI a
	peer_label "$i"
	term_open "Ping — $PL"
	if [[ ${P_BK[$i]} == ts ]]; then
		if ping_target "$i"; then
			ts_shown ping -c 3 "$PT"
			term_close "ping done"
		else
			term_close "$PL has no tailnet address" "$YE"
		fi
		return
	fi
	if ! ping_target "$i"; then
		printf '  %sAllowedIPs has no single address (%s).%s\n' "$DI" "${P_ALLOW[$i]:--}" "$R"
		ask a "  Address to ping: "
		nt_ip4 "$a" || [[ $a == *:* && $a != *[!0-9A-Fa-f:]* ]] || {
			term_close "ping cancelled"
			return
		}
		PT=$a
	fi
	if [[ $VP_OS == windows ]]; then run_read ping -n 3 "$PT"; else run_read ping -c 3 "$PT"; fi
	term_close "ping done"
}

do_copy() { # y : a public key or a tailnet address
	need_loaded || return
	sel_gi || return
	local v="" what
	case $SHEET in
	0)
		if [[ ${T_BK[$GI]} == ts ]]; then v=${T_ADDR[$GI]%% *} what="tailnet IP"; else v=${T_PUB[$GI]} what="public key"; fi
		;;
	1)
		if [[ ${P_BK[$GI]} == ts ]]; then v=${P_ALLOW[$GI]%%,*} what="tailnet IP"; else v=${P_PUB[$GI]} what="public key"; fi
		;;
	2) v=${C_PUB[$GI]} what="public key" ;;
	*)
		not_here y "copy works on tunnels, peers and configs"
		return
		;;
	esac
	[[ -n $v ]] || {
		toast "nothing to copy (unknown without root — S)" "$YE"
		return
	}
	if declare -F ut_clip >/dev/null && ut_clip "$v"; then
		toast "$what copied ($UT_CLIPW)" "$GR"
	else
		toast "no clipboard here" "$YE"
	fi
}

do_sudo() { # S : cache sudo so the scan can read root-only data
	need_loaded || return
	action_busy && return
	if [[ $VP_OS == windows ]]; then
		toast "on Windows: run Git Bash as administrator for WireGuard details" "$DI"
		return
	fi
	case $VP_VIA in
	root)
		toast "already root" "$DI"
		return
		;;
	sudo)
		start_scan "rescanned (sudo is still cached)"
		return
		;;
	esac
	command -v sudo >/dev/null 2>&1 || {
		toast "sudo is not installed" "$RE"
		return
	}
	need_fx_off || return
	term_open "Rescan as root"
	printf '  %sThe scan reads wg show and the config folder through sudo -n while sudo stays cached.%s\n\n' "$DI" "$R"
	if run_read sudo -v; then term_close "rescanning as root" "$GR"; else term_close "sudo failed — still your own view" "$RE"; fi
}

activate() { # Enter / o / second click
	if ! ((LOADED)); then
		return
	fi
	if ! sel_gi; then
		start_scan "refreshed"
		return
	fi
	case $SHEET in
	0) do_peers_of ;;
	1) do_ping ;;
	2) if [[ ${C_MODE[$GI]} == dpapi ]]; then do_toggle; else do_view; fi ;;
	3) if [[ -n ${Y_JT[$GI]} ]]; then sheet_jump "open works on rows that name a tool"; else start_scan "refreshed"; fi ;;
	esac
}

handle_ev() {
	EV="${1:-$EV}"
	sheet_ev
	case $? in
	0) return 0 ;;
	1) return 1 ;;
	esac
	case "$EV" in
	KEY:t) do_toggle ;;
	KEY:x) do_exit_node ;;
	KEY:i) do_new_peer ;;
	KEY:e) do_edit ;;
	KEY:v) do_view ;;
	KEY:K) do_rotate ;;
	KEY:d) do_remove_peer ;;
	KEY:p) do_ping ;;
	KEY:y) do_copy ;;
	KEY:S) do_sudo ;;
	KEY:O) sheet_jump "nothing to open here" ;;
	KEY:r)
		action_busy || {
			toast "" ""
			start_scan "refreshed"
		}
		;;
	esac
	return 0
}

# --- Non-interactive tables (work without lib/tui.sh) -----------------------
cli_verb() { # up|down tunnel : (act_cli, lib/tui.sh)
	local v=$1 n=$2 i gi=-1
	nt_ssh_session
	scan_apply <<EOF
$(scan_job)
EOF
	LOADED=1
	for ((i = 0; i < ${#T_NAME[@]}; i++)); do [[ $n == "${T_NAME[$i]}" ]] && gi=$i && break; done
	SHEET=0
	build_list
	if ((gi < 0)) || ! cli_sel "$gi"; then
		cli_bad "no tunnel named \"$n\" (see --list)"
	elif [[ $v == up ]] && ((T_UP[gi])); then
		cli_same "$n is already up"
	elif [[ $v == down ]] && ((! T_UP[gi])); then
		cli_same "$n is already down"
	elif [[ $v == up && ${T_BK[$gi]} == ts && $TS_STATE == NeedsLogin ]] && ((! CLI_TTY)); then
		cli_bad "tailscale needs a login first: run it in a terminal"
	else do_toggle; fi
}

tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local i n stale
	if [[ -z ${_CHECK_LIB_LOADED:-} ]]; then
		printf 'vpn: --check needs lib/check.sh from the toolbox\n' >&2
		return 3
	fi
	ck_begin vpn "$@" || return "$CK_RC"
	scan_apply <<EOF
$(scan_job)
EOF
	LOADED=1
	ck_num VPN_STALE 15
	stale=$CK_N
	if [[ -z $WG && -z $TS ]]; then
		ck_add unknown - "neither WireGuard nor Tailscale found"
		ck_end
		return
	fi
	for ((i = 0; i < ${#T_NAME[@]}; i++)); do
		n=${T_NAME[$i]}
		tun_code "$i"
		if [[ ${T_BK[$i]} == ts ]]; then
			case $TS_STATE in
			Running) ck_add ok "$n" "running" ;;
			Stopped) ck_add warn "$n" "stopped" ;;
			*) ck_add crit "$n" "${TS_STATE:-not running}" ;;
			esac
		elif ((T_UP[i])); then
			ck_add ok "$n" "up"
		elif [[ ${T_AUTO[$i]:-} == enabled || ${T_AUTO[$i]:-} == auto* ]]; then
			ck_add crit "$n" "down, but set to start at boot"
		elif ((${#CK_ONLY[@]})); then
			ck_add crit "$n" "down"
		else
			ck_add ok "$n" "down, not set to start" # nobody asked for it
		fi
	done
	# Only a peer with a keepalive must have shaken hands lately; others go
	# quiet whenever nobody sends anything.
	for ((i = 0; i < ${#P_BK[@]}; i++)); do
		[[ ${P_BK[$i]} != ts && ${P_KA[$i]} =~ ^[1-9][0-9]*$ ]] && ((P_LIVE[i])) || continue
		peer_label "$i"
		if [[ ! ${P_HS[$i]} =~ ^[1-9][0-9]*$ ]]; then
			ck_add warn "$PL" "no handshake yet (${T_NAME[${P_TUN[$i]}]})"
		elif ((NOW - P_HS[i] > stale * 60)); then
			ck_add warn "$PL" "last handshake $(((NOW - P_HS[i]) / 60)) minutes ago (${T_NAME[${P_TUN[$i]}]})"
		else
			ck_add ok "$PL" "handshake recent"
		fi
	done
	ck_end
}

print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i up b
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'vpn: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	scan_apply <<EOF
$(scan_job)
EOF
	LOADED=1
	js_open vpn
	js_val wireguard? "$((${#WG} > 0))" tailscale? "$((${#TS} > 0))" tailscale_state "$TS_STATE" \
		wg_show "$WG_ST" access "$VP_VIA" config_folder "$VP_DIR"
	js_table tunnels
	for ((i = 0; i < ${#T_NAME[@]}; i++)); do
		tun_code "$i"
		b=wireguard
		[[ ${T_BK[$i]} == ts ]] && b=tailscale
		js_row name "${T_NAME[$i]}" backend "$b" state "$TSX" up? "$((T_UP[i] ? 1 : 0))" port# "${T_PORT[$i]}" \
			peers# "${T_NPEER[$i]}" addresses "${T_ADDR[$i]}"
	done
	js_table peers
	for ((i = 0; i < ${#P_BK[@]}; i++)); do
		peer_code "$i"
		peer_label "$i"
		js_row name "$PL" tunnel "${T_NAME[${P_TUN[$i]}]}" status "$PS" endpoint "${P_EP[$i]}" allowed "${P_ALLOW[$i]}"
	done
	js_table configs
	for ((i = 0; i < ${#C_NAME[@]}; i++)); do
		up=0
		((C_TI[i] >= 0 && T_UP[C_TI[i]])) && up=1
		js_row name "${C_NAME[$i]}" up? "$up" mode "${C_MODE[$i]}" port# "${C_PORT[$i]}" peers# "${C_NPEER[$i]}" \
			autostart "${C_AUTO[$i]}" file "${C_PATH[$i]}"
	done
	js_close
}

print_plain() {
	local i t st v hs a
	VP_ELL="..."
	scan_apply <<EOF
$(scan_job)
EOF
	LOADED=1
	printf '\n  %s %s\n' "VPN MANAGER" "$TOOLBOX_VERSION"
	v="not installed"
	[[ -n $WG ]] && v="installed"
	t="not installed"
	[[ -n $TS ]] && t=${TS_STATE:-$TS_ST}
	[[ -n $TS && -z $t ]] && t="daemon down"
	case $VP_VIA in root) a=root ;; sudo) a="sudo (cached)" ;; admin) a=administrator ;; *) a="your user" ;; esac
	printf '  wireguard %s · tailscale %s · access %s · configs %s\n' "$v" "$t" "$a" "$VP_DIR"
	[[ $WG_ST == denied ]] && printf '  wg show: %s (run as root for peers)\n' "${WG_ERR:-permission denied}"

	printf '\n  TUNNELS (%s)\n' "${#T_NAME[@]}"
	printf '  %-20s %-9s %-10s %-6s %-5s %s\n' NAME BACKEND STATE PORT PEERS ADDRESSES
	for ((i = 0; i < ${#T_NAME[@]}; i++)); do
		tun_code "$i"
		t=wireguard
		[[ ${T_BK[$i]} == ts ]] && t=tailscale
		printf '  %-20s %-9s %-10s %-6s %-5s %s\n' "${T_NAME[$i]}" "$t" "$TSX" "${T_PORT[$i]:--}" "${T_NPEER[$i]}" "${T_ADDR[$i]:--}"
	done

	printf '\n  PEERS (%s)\n' "${#P_BK[@]}"
	printf '  %-24s %-14s %-10s %-24s %s\n' NAME TUNNEL STATUS ENDPOINT ALLOWED
	for ((i = 0; i < ${#P_BK[@]}; i++)); do
		peer_code "$i"
		peer_label "$i"
		hs=$PS
		[[ $SC == g && ${P_BK[$i]} == wg ]] && hs="$PS ago"
		printf '  %-24s %-14s %-10s %-24s %s\n' "$PL" "${T_NAME[${P_TUN[$i]}]}" "$hs" "${P_EP[$i]:--}" "${P_ALLOW[$i]:--}"
	done

	printf '\n  CONFIGS (%s)\n' "${#C_NAME[@]}"
	printf '  %-16s %-5s %-11s %-6s %-5s %-9s %s\n' NAME STATE MODE PORT PEERS AUTOSTART FILE
	for ((i = 0; i < ${#C_NAME[@]}; i++)); do
		st=down
		((C_TI[i] >= 0 && T_UP[C_TI[i]])) && st=up
		printf '  %-16s %-5s %-11s %-6s %-5s %-9s %s\n' "${C_NAME[$i]}" "$st" "${C_MODE[$i]:--}" "${C_PORT[$i]:--}" \
			"${C_NPEER[$i]:-0}" "${C_AUTO[$i]:--}" "${C_PATH[$i]}"
	done

	printf '\n  SYSTEM\n'
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
		printf '  %-20s %-14s %s\n' "${Y_KEY[$i]}" "${Y_VAL[$i]}" "${Y_NOTE[$i]}"
	done
	printf '\n  %s\n\n' "Run ./cli.sh vpn in a terminal for the interactive UI."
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

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'vpn: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'vpn: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'vpn: ./cli.sh vpn --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="VPN MANAGER"
	TUI_DWG="VPN-024"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	pick_sudo
	nt_ssh_session

	init_term
	refresh_size
	trap 'bg_cleanup; vp_td_rm; restore_term' EXIT
	trap on_signal INT TERM HUP
	printf '\e[2J\e[H'
	build_list
	start_scan

	sheet_loop

	bg_cleanup
	vp_td_rm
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
		if [[ $1 == --json || ${2:-} == --json ]]; then print_json; else print_plain; fi
		exit $?
		;;
	"") ;;
	*)
		if [[ -n ${_TUI_LIB_LOADED:-} ]]; then
			act_cli vpn "$@"
			exit $?
		fi
		printf 'vpn: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
