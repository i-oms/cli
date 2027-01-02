#!/usr/bin/env bash
# ============================================================================
#  VPN MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  WireGuard, the Tailscale tailnet, OpenVPN servers and strongSwan.
#  Sheets 01 tunnels   02 peers   03 configs   04 system
#  Keys   ↑↓ / j k  move   ←→ / Tab / h l  switch sheet   Enter  main action
#         t up/down, peer on/off  i new peer  N new tunnel  X expiry date
#         A switch expired peers off by schedule  R look an endpoint up again
#         x exit node  T leak test  e edit  v view  K rotate the key  d remove
#         p ping  y copy key / IP  S rescan as root  O open firewall / net
#         r refresh  / find  ? help  s settings  q quit (toolbox: b back, Q all)
#  Mouse  click row = select · click again = Enter · wheel = scroll
#  Flags  -l / --list   plain tables (also without a TTY); --list --json: JSON
#         --check [NAME]  problems, exit 0-3 (docs/guide.md)  -h / --help  this
#  Env    VPN_WG_DIR config folder (/etc/wireguard), VPN_EASYRSA, VPN_IP_URL,
#         VPN_STALE, VPN_EXPIRE_WARN; VPN_FIXTURES=DIR replays output (tests)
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
# shellcheck source=../../lib/sched.sh
[[ -r ${SCRIPT_DIR}/../../lib/sched.sh ]] && . "${SCRIPT_DIR}/../../lib/sched.sh"
# shellcheck source=../../lib/files.sh
[[ -r ${SCRIPT_DIR}/../../lib/files.sh ]] && . "${SCRIPT_DIR}/../../lib/files.sh"
# shellcheck source=../../lib/undo.sh
[[ -r ${SCRIPT_DIR}/../../lib/undo.sh ]] && . "${SCRIPT_DIR}/../../lib/undo.sh"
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
SUBTITLE="wireguard, tailscale, openvpn, ipsec"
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
STATE_DIR="$SCRIPT_DIR/state" # traffic per peer and day, the undo timer
UN_DIR=$STATE_DIR UN_SECS=60 UN_WHAT=VPN UN_KEEP="" # lib/undo.sh
WF_DIR="$STATE_DIR/backups"                         # lib/files.sh
VP_TAG=cli-toolbox-vpn-expire                       # the line in root's crontab
VP_LEAK_OK=0                                        # the address service may be asked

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
TODAY=""    # and its local date
TODAYC=""   # the same in days since 1970
EX_JOB=""   # the expiry check of root's crontab: on | off | ? (not readable)
EX_LOG=""   # the last line it wrote
CRL_LEFT="" # days until the OpenVPN revocation list ends
TS_STATE="" # Running | Stopped | NeedsLogin | …
TS_NET=""   # tailnet name
TS_HOST=""  # this node's host name
SSH_DEV=""  # the interface that leads back to this session's client; "" = not known
TS_IPS=""   # this node's tailnet addresses
TS_DNS=""
TS_VER=""
TS_HEALTH=""
TS_AUTH=""   # a login URL while it waits for one
TS_KEYX=""   # when this node's key ends (ISO), "" = never
TS_SSH=""    # Tailscale SSH on this node: true | false | "" (not known)
TS_ADV=""    # subnet routes it offers
TS_APP=""    # those the tailnet approved
W_HP=() W_PUB=() W_PATH=() W_TO=() # serve / funnel

# Tunnels: one per WireGuard interface or config, plus the tailnet
T_BK=() T_NAME=() T_IF=() T_UP=() T_ADDR=() T_PORT=() T_PUB=() T_NPEER=()
T_RX=() T_TX=() T_HS=() T_CONF=() T_AUTO=() T_NOTE=()
# Peers: WireGuard peers (live, or from a config while it is down) and
# Tailscale nodes
P_BK=() P_TUN=() P_NAME=() P_PUB=() P_EP=() P_ALLOW=() P_HS=() P_RX=() P_TX=()
P_KA=() P_ON=() P_OS=() P_DNS=() P_EXIT=() P_RELAY=() P_CUR=() P_LAST=() P_LIVE=()
# and: switched off in the config, its index in N_*, expiry and key date (ISO),
# first seen (epoch), bytes of 7 days, bytes per day, routes
P_OFF=() P_CFG=() P_EXP=() P_SINCE=() P_FIRST=() P_WEEK=() P_DAYS=() P_ROUTE=()
# Configs (*.conf in the config folder; names only on Windows)
C_NAME=() C_PATH=() C_MODE=() C_UID=() C_ADDR=() C_PORT=() C_NPEER=() C_DNS=()
C_PRIV=() C_PUB=() C_AUTO=() C_TI=() C_SAVE=() C_SINCE=()
# Peers named in the configs (N lines), matched to live peers by key
N_CONF=() N_PUB=() N_NAME=() N_ALLOW=() N_EP=() N_KA=() N_OFF=() N_EXP=() N_SINCE=()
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

# wg-quick configs -> C|name|addresses|listen port|peers|dns|has a private key,
# B|name|SaveConfig|key date and
# N|config|public key|peer name|allowed ips|endpoint|keepalive|off|expires|key date.
# A peer's name is a "# Name = …" / "# Client: …" comment above or inside its
# block; "# Expires = DATE" and "# Since = DATE" (its key's) follow the same rule.
# A peer that is switched off keeps its block behind the "#~ " marker.
# PrivateKey and PresharedKey lines are never printed.
VP_CONF_AWK='
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t\r]+$/, "", s); gsub(/\|/, "!", s); gsub(/[\001-\037\177]/, "?", s); return s }
function flush_peer() {
	if (inpeer) print "N|" cname "|" pk "|" pn "|" pa "|" pe "|" pka "|" po "|" px "|" ps
	inpeer = 0; pk = ""; pn = ""; pa = ""; pe = ""; pka = ""; po = 0; px = ""; ps = ""
}
function take() { # waiting comments go to the block that a key line continues
	if (inpeer) {
		if (pn == "") pn = cm
		if (px == "") px = cx
		if (ps == "") ps = cs
	} else if (isn == "") isn = cs
	cm = ""; cx = ""; cs = ""
}
function emitc() { print "C|" cname "|" addr "|" port "|" np "|" dns "|" hasp; print "B|" cname "|" save "|" isn }
FNR == 1 {
	flush_peer()
	if (cname != "") emitc()
	cname = FILENAME; sub(/^.*\//, "", cname); sub(/\.conf$/, "", cname)
	addr = ""; port = ""; dns = ""; cm = ""; cx = ""; cs = ""; np = 0; hasp = 0; save = 0; isn = ""
}
{ line = $0; sub(/\r$/, "", line); off = sub(/^[ \t]*#~ ?/, "", line) }
# A marker counts only in front of a whole [Peer] block.
off && !(inpeer && po) && tolower(line) !~ /^[ \t]*\[peer\]/ { next }
!off && inpeer && po && line !~ /^[ \t]*[#;\[]/ { next }
line ~ /^[ \t]*[#;]/ {
	c = line; sub(/^[ \t]*[#;]+[ \t]*/, "", c)
	# Before a block its first key line the comment names that block.
	# After a key line it waits: a key line that follows gives it to
	# this block, a [Peer] header that follows to the next one.
	if (match(c, /^(Name|name|NAME|Client|client|friendly_name|FriendlyName)[ \t]*[:=][ \t]*/)) {
		cm = trim(substr(c, RLENGTH + 1))
		if (inpeer && pn == "" && nk == 0) { pn = cm; cm = "" }
	} else if (match(c, /^(Expires|Since)[ \t]*[:=][ \t]*[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9][ \t]*$/)) {
		v = trim(c); sub(/^.*[:= \t]/, "", v)
		if (c ~ /^E/) { if (inpeer && nk == 0) px = v; else cx = v }
		else if (inpeer && nk == 0) ps = v
		else cs = v
	}
	next
}
line ~ /^[ \t]*\[/ {
	flush_peer()
	if (tolower(line) ~ /^[ \t]*\[peer\]/) { inpeer = 1; pn = cm; px = cx; ps = cs; po = off ? 1 : 0; if (!off) np++ }
	cm = ""; cx = ""; cs = ""; nk = 0
	next
}
{
	i = index(line, "="); if (!i) next
	k = tolower(trim(substr(line, 1, i - 1))); v = substr(line, i + 1)
	sub(/#.*$/, "", v); v = trim(v) # wg-quick ignores an inline comment
	nk++
	take()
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
!inpeer && k == "saveconfig" { save = (tolower(v) == "true") ? 1 : 0; next }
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

# `tailscale status --json`, and "prefs." / "serve." lines of two more answers,
# flattened by UT_FLAT_AWK ->
# S|state|tailnet|host|ips|dns|version|health|login url|key ends|ssh|routes offered|routes approved
# Q|host|dns|ips|os|online|last seen|rx|tx|exit (1 in use, 2 offered)|address|relay|key ends|routes
# per node, and w|host:port|public|path|target per thing that is served.
VP_TS_AWK='BEGIN { FS = "\t" }
function when(v) { return (v ~ /^0001/) ? "" : v }
function routes(list, own,   a, n, i, o) { # without the addresses of the node
	n = split(list, a, " "); o = ""
	for (i = 1; i <= n; i++) if (index(" " own " ", " " a[i] " ") == 0) o = o (o == "" ? "" : " ") a[i]
	return o
}
function own(ips,   a, n, i, o) {
	n = split(ips, a, " "); o = ""
	for (i = 1; i <= n; i++) o = o " " a[i] (a[i] ~ /:/ ? "/128" : "/32")
	return o
}
{ k = $1; v = $2; gsub(/\|/, "!", v) }
k == "BackendState" { bs = v }
k == "Version" { ver = v }
k == "CurrentTailnet.Name" { tn = v }
k == "Self.HostName" { sh = v }
k == "Self.DNSName" { sd = v }
k == "Self.KeyExpiry" { sx = when(v) }
k ~ /^Self\.AllowedIPs\./ { sa = sa (sa == "" ? "" : " ") v }
k == "prefs.RunSSH" { ssh = v }
k ~ /^prefs\.AdvertiseRoutes\./ { adv = adv (adv == "" ? "" : " ") v }
k ~ /^Self\.TailscaleIPs\./ { si = si (si == "" ? "" : " ") v }
k ~ /^Health\./ { he = he (he == "" ? "" : "; ") v }
k == "AuthURL" { au = v }
k ~ /^serve\./ {
	r = substr(k, 7); gsub(/\|/, "!", r)
	sub(/^Foreground\.[^.]+\./, "", r)
	if (r ~ /^AllowFunnel\./) { if (v == "true") fun[substr(r, 13)] = 1 }
	else if (r ~ /^Web\./ && (i = index(r, ".Handlers."))) {
		p = substr(r, i + 10)
		if (p ~ /\.(Proxy|Path|Text|Redirect)$/) {
			whp[++w] = substr(r, 5, i - 5); f = p; sub(/^.*\./, "", f); sub(/\.[A-Za-z]+$/, "", p)
			wpa[w] = p; wto[w] = (f == "Text") ? "a text" : v
		}
	} else if (r ~ /^TCP\.[0-9]+\.TCPForward$/) {
		split(r, x, "."); whp[++w] = ":" x[2]; wpa[w] = "tcp"; wto[w] = v
	}
}
k ~ /^Peer\./ {
	r = substr(k, 6); i = index(r, "."); if (!i) next
	id = substr(r, 1, i - 1); f = substr(r, i + 1)
	if (!(id in seen)) { seen[id] = 1; ord[++n] = id }
	if (f ~ /^TailscaleIPs\./) ip[id] = ip[id] (ip[id] == "" ? "" : " ") v
	else if (f ~ /^PrimaryRoutes\./) ro[id] = ro[id] (ro[id] == "" ? "" : " ") v
	else P[id SUBSEP f] = v
}
END {
	print "S|" bs "|" tn "|" sh "|" si "|" sd "|" ver "|" he "|" au "|" sx "|" ssh "|" adv "|" routes(sa, own(si))
	for (j = 1; j <= n; j++) {
		id = ord[j]; ex = 0
		if (P[id, "ExitNodeOption"] == "true") ex = 2
		if (P[id, "ExitNode"] == "true") ex = 1
		print "Q|" P[id, "HostName"] "|" P[id, "DNSName"] "|" ip[id] "|" P[id, "OS"] "|" P[id, "Online"] "|" P[id, "LastSeen"] "|" P[id, "RxBytes"] "|" P[id, "TxBytes"] "|" ex "|" P[id, "CurAddr"] "|" P[id, "Relay"] "|" when(P[id, "KeyExpiry"]) "|" ro[id]
	}
	for (j = 1; j <= w; j++) {
		pub = 0
		for (f in fun) { p = f; sub(/^.*:/, ":", p); if (f == whp[j] || p == whp[j]) pub = 1 }
		print "w|" whp[j] "|" pub "|" wpa[j] "|" wto[j]
	}
}'

# Traffic per peer and day. Files: the remembered lines
# id|first seen|last seen|last rx|last tx|day:bytes day:bytes …, then the scan
# (its P and Q lines). Counters start again at 0 when a tunnel or machine does.
# -> T|id|first seen|bytes of 7 days|bytes of each of 14 days, oldest first ;
# out = the new file (30 days; a peer not seen for 90 days is forgotten).
VP_HIST_AWK='BEGIN { FS = "|"; today = int(now / 86400) }
function num(v) { return v ~ /^[0-9]+$/ ? v + 0 : 0 }
function seen(id, rx, tx,   d) {
	if (id in got) return
	got[id] = 1
	if (!(id in first)) { first[id] = now; ord[++n] = id }
	else {
		d = (rx < lr[id] ? rx : rx - lr[id]) + (tx < lt[id] ? tx : tx - lt[id])
		if (d > 0) day[id, today] += d
	}
	last[id] = now; lr[id] = rx; lt[id] = tx
}
NR == FNR && FILENAME != "-" {
	if ($1 == "" || $2 !~ /^[0-9]+$/ || now - $3 > 7776000 || $1 in first) next
	ord[++n] = $1; first[$1] = $2; last[$1] = num($3); lr[$1] = num($4); lt[$1] = num($5)
	k = split($6, a, " ")
	for (i = 1; i <= k; i++) if (split(a[i], b, ":") == 2 && b[1] > today - 30 && b[1] <= today) day[$1, b[1]] = num(b[2])
	next
}
$1 == "P" { sub(/^utun.*/, "utun", $2); seen($2 "!" $3, num($7), num($8)) } # macOS numbers them anew each time
$1 == "Q" { seen("ts!" $3, num($8), num($9)) }
END {
	for (j = 1; j <= n; j++) {
		id = ord[j]; l = ""; w = 0; s = ""
		for (i = today - 29; i <= today; i++) {
			v = ((id, i) in day) ? day[id, i] : 0
			if (v > 0) l = l (l == "" ? "" : " ") i ":" sprintf("%.0f", v)
			if (i > today - 7) w += v
			if (i > today - 14) s = s (s == "" ? "" : " ") (i * 86400 + 86400 <= first[id] ? "-" : sprintf("%.0f", v))
		}
		if (id in got) printf "T|%s|%s|%.0f|%s\n", id, first[id], w, s
		if (out != "") printf "%s|%.0f|%.0f|%.0f|%.0f|%s\n", id, first[id], last[id], lr[id], lt[id], l >out
	}
}'

# OpenVPN servers, as root where that is possible: $1 is put in front of every
# path (tests), $2 is VPN_EASYRSA. Key files are never opened.
#   V|name|up|config|port/proto|revocation list in use|easy-rsa folder|server certificate|days the list is good for
#   W|server|client|real address|its address|rx|tx|connected since (epoch or text)
#   J|V, R or E|certificate end, YYYY-MM-DD|name
VP_OVPN_SH='r=$1 er=$2
[ -d "$r/etc/openvpn" ] || exit 0
for d in "$er" "$r/etc/openvpn/easy-rsa" "$r/etc/openvpn/server/easy-rsa" "$r/etc/openvpn/easyrsa"; do
	[ -n "$d" ] && [ -f "$d/pki/index.txt" ] && break
	d=
done
n=0
for c in "$r"/etc/openvpn/server/*.conf "$r"/etc/openvpn/*.conf; do
	[ -f "$c" ] && grep -Eq "^[[:space:]]*(server|server-bridge|mode[[:space:]]+server)([[:space:]]|$)" "$c" || continue
	b=${c##*/} b=${b%.conf} n=$((n + 1))
	get() { awk -v k="$1" "{ sub(/\r\$/, \"\") } \$1 == k { \$1 = \"\"; sub(/^ /, \"\"); gsub(/[|\\\"]/, \"\"); print; exit }" "$c"; }
	s=$(get status) s=${s%% [0-9]*}
	case $s in "") ;; /*) s=$r$s ;; *) s=${c%/*}/$s ;; esac
	for f in "$s" "$r/run/openvpn-server/status-$b.log" "$r/run/openvpn/$b.status" "$r/var/log/openvpn/$b.status"; do
		[ -n "$f" ] && [ -f "$f" ] && break
		f=
	done
	up=0
	[ -n "$f" ] && { [ -n "$r" ] || [ -n "$(find "$f" -prune -mmin -10 2>/dev/null)" ]; } && up=1
	p=$(get port) q=$(get proto) l=$(get crl-verify) z=$(get cert) left=
	l=${l%% *}
	case $l in "" | /*) ;; *) l=${c%/*}/$l ;; esac
	if [ -n "$l" ] && [ -f "$l" ] && command -v openssl >/dev/null 2>&1; then
		left=$(openssl crl -in "$l" -noout -nextupdate 2>/dev/null)
		left=${left#*=}
	fi
	z=${z##*/}
	printf "V|%s|%s|%s|%s/%s|%s|%s|%s|%s\n" "$b" "$up" "$c" "${p:-1194}" "${q:-udp}" "$l" "$d" "${z%.*}" "$left"
	[ "$up" = 1 ] && awk -v n="$b" "
		function out(c, re, v, rx, tx, s) { gsub(/[|]/, \"!\", c); if (c != \"\" && c != \"UNDEF\") print \"W|\" n \"|\" c \"|\" re \"|\" v \"|\" rx \"|\" tx \"|\" s }
		{ sub(/\r\$/, \"\") }
		FNR == 1 { FS = (\$0 ~ /\t/) ? \"\t\" : \",\"; \$0 = \$0 }
		\$1 == \"CLIENT_LIST\" { out(\$2, \$3, \$4, \$6, \$7, \$9); next }
		\$1 == \"Common Name\" { m = 1; next }
		\$1 == \"ROUTING TABLE\" { m = 0 }
		\$1 == \"Virtual Address\" { m = 2; next }
		\$1 == \"GLOBAL STATS\" { m = 0 }
		m == 1 { k++; cn[k] = \$1; ra[k] = \$2; rx[k] = \$3; tx[k] = \$4; si[k] = \$5 }
		m == 2 && !(\$3 in va) { va[\$3] = \$1 }
		END { for (i = 1; i <= k; i++) out(cn[i], ra[i], va[ra[i]], rx[i], tx[i], si[i]) }" "$f"
done
[ "$n" -gt 0 ] && [ -n "$d" ] && awk -F "\t" "/^[VRE]\t/ {
	e = \$2; y = (length(e) > 13) ? substr(e, 1, 4) : \"20\" substr(e, 1, 2)
	e = (length(e) > 13) ? substr(e, 5) : substr(e, 3)
	c = \$6; if (!sub(/^.*\\/CN=/, \"\", c)) next
	sub(/\\/.*\$/, \"\", c); gsub(/[|]/, \"!\", c)
	print \"J|\" \$1 \"|\" y \"-\" substr(e, 1, 2) \"-\" substr(e, 3, 2) \"|\" c }" "$d/pki/index.txt"
exit 0'

# `swanctl --list-conns`, then `--list-sas` ->
# D|connection|up|version|local|remote ; H|connection|child|state|local nets|remote nets|in|out|seconds up
VP_SWAN_AWK='
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t\r]+$/, "", s); gsub(/\|/, "!", s); return s }
function child() { if (ch != "") print "H|" cn "|" ch "|" cs "|" cl "|" cr "|" ci "|" co "|" ca; ch = "" }
function conn() { child(); if (cn != "") { if (!(cn in k)) ord[++n] = cn; k[cn] = 1; up[cn] = st; ver[cn] = iv; if (lo != "") loc[cn] = lo; if (re != "") rem[cn] = re }; cn = "" }
{ sub(/\r$/, "") }
/^[^ \t].*: #[0-9]+, / { conn(); cn = $0; sub(/: #[0-9]+, .*/, "", cn); cn = trim(cn); x = $0; sub(/^.*: #[0-9]+, /, "", x); split(x, a, ", "); st = a[1]; iv = a[2]; lo = ""; re = ""; next }
/^[^ \t].*: / { conn(); cn = $0; sub(/: .*/, "", cn); cn = trim(cn); st = ""; iv = $0; sub(/^.*: /, "", iv); sub(/,.*/, "", iv); lo = ""; re = ""; c = 1; next }
cn == "" { next }
/^  [^ \t].*: #[0-9]+, / { child(); ch = $0; sub(/: #[0-9]+, .*/, "", ch); ch = trim(ch); cs = ($0 ~ /INSTALLED/) ? "up" : "down"; cl = cr = ""; ci = co = ca = 0; next }
ch != "" && $1 == "installed" { ca = $2 + 0; next }
ch != "" && $1 == "in" { ci = $3 + 0; next }
ch != "" && $1 == "out" { co = $3 + 0; next }
ch != "" && $1 == "local" { $1 = ""; cl = trim($0); next }
ch != "" && $1 == "remote" { $1 = ""; cr = trim($0); next }
/^  local:? / && lo == "" { $1 = ""; lo = trim($0); next }
/^  remote:? / && re == "" && $0 !~ /authentication:/ { $1 = ""; re = trim($0); next }
END { conn(); for (i = 1; i <= n; i++) print "D|" ord[i] "|" (up[ord[i]] == "ESTABLISHED" ? 1 : 0) "|" ver[ord[i]] "|" loc[ord[i]] "|" rem[ord[i]] }'

# The value of a config's first PrivateKey line (any case, comment and CR
# dropped), piped straight into `wg pubkey`.
VP_KEYLINE_AWK='{ t = tolower($0) } t ~ /^[ \t]*privatekey[ \t]*=/ { v = $0; sub(/^[^=]*=[ \t]*/, "", v); sub(/[ \t]*#.*$/, "", v); sub(/[ \t\r]+$/, "", v); print v; exit }'

# A config with its secrets masked, for v.
VP_MASK_AWK='{ t = tolower($0) } t ~ /^[ \t#;~]*(privatekey|presharedkey)[ \t]*=/ { sub(/=.*/, "= (hidden)") } { print }'

# The first PrivateKey line replaced by the key in the file kf (K), its date d beside it.
VP_SETKEY_AWK='BEGIN { if ((getline k < kf) <= 0 || k !~ /^[A-Za-z0-9+\/]+=*$/) { bad = 1; exit 3 }; close(kf) }
{ t = tolower($0) }
!done && t ~ /^[ \t]*#[ \t]*since[ \t]*=/ { next }
!done && t ~ /^[ \t]*privatekey[ \t]*=/ { print "# Since = " d; print "PrivateKey = " k; done = 1; next }
{ print }
END { if (bad || !done) exit 3 }'

# One [Peer] block of a config, found by its public key. op = del: gone, with the
# comments about it right above; off / on: its lines behind the "#~ " marker or
# not; exp: "# Expires = val" set, replaced or (val = "") removed; only: nothing
# but its key lines is printed. Exit 3 when there is no such block in the state
# that op starts from: then the file changed since somebody looked.
VP_PEER_AWK='
function add(s) { buf[++n] = s }
function unmark(s) { sub(/^[ \t]*#~ ?/, "", s); return s }
function flush(   i, m, s) {
	m = (inp && key == pub && !(op == "off" && po) && !(op == "on" && !po))
	if (m) hit = 1
	if (op == "only") { if (m) for (i = h; i <= lk; i++) { s = unmark(buf[i]); if (s !~ /^[ \t]*[#;]/) print s } }
	else if (!(m && op == "del")) for (i = 1; i <= n; i++) {
		s = buf[i]
		if (m && op == "exp" && unmark(s) ~ /^[ \t]*[#;]+[ \t]*Expires[ \t]*[:=]/) continue
		if (m && i >= h && i <= lk && op == "off") s = "#~ " s
		if (m && i >= h && i <= lk && op == "on") s = unmark(s)
		print s
		if (m && i == h && op == "exp" && val != "") print (po ? "#~ " : "") "# Expires = " val
	}
	n = 0; h = 0; lk = 0
}
{ l = $0; sub(/\r$/, "", l); t = l; off = sub(/^[ \t]*#~ ?/, "", t) }
off && !(inp && po) && tolower(t) !~ /^[ \t]*\[peer\]/ { t = l } # an ordinary comment
t ~ /^[ \t]*([#;].*)?$/ { pend[++np] = l; next }
t ~ /^[ \t]*\[/ {
	# Only the comments about a peer right above the header belong to it; other
	# comments and blank lines stay with the section before.
	j = np
	while (j >= 1 && pend[j] ~ /^[ \t]*[#;]+[ \t]*(Name|name|NAME|Client|client|friendly_name|FriendlyName|Expires|Since)[ \t]*[:=]/) j--
	for (i = 1; i <= j; i++) add(pend[i])
	flush()
	for (i = j + 1; i <= np; i++) add(pend[i])
	np = 0; add(l); h = lk = n; key = ""; po = off
	inp = (tolower(t) ~ /^[ \t]*\[peer\]/)
	next
}
{
	for (i = 1; i <= np; i++) add(pend[i])
	np = 0; add(l); lk = n
	if (inp) {
		s = t; sub(/^[ \t]+/, "", s)
		if (tolower(s) ~ /^publickey[ \t]*=/) { sub(/^[^=]*=[ \t]*/, "", s); sub(/[ \t]*#.*$/, "", s); sub(/[ \t]+$/, "", s); key = s }
	}
}
END { for (i = 1; i <= np; i++) add(pend[i]); flush(); if (!hit) exit 3 }'

# A config edited by VP_PEER_AWK, as root: file, public key, op, value, program.
VP_EDIT_SH='umask 077
awk -v pub="$2" -v op="$3" -v val="$4" "$5" "$1" >"$1.new" && chmod 600 "$1.new" && mv -f "$1.new" "$1" || { rm -f "$1.new"; exit 1; }'
# The same program applied to a running tunnel: interface, config, key, program, wg.
VP_LOAD_SH='b=$(awk -v pub="$3" -v op=only "$4" "$2" >/dev/null && echo ok)
[ "$b" = ok ] || { echo "the config has no such peer" >&2; exit 1; }
awk -v pub="$3" -v op=only "$4" "$2" | "$5" addconf "$1" /dev/stdin'

# A new config: file, key file, the rest of it. set -C: an existing one stays.
VP_NEW_SH='umask 077
d=${1%/*}
[ -d "$d" ] || mkdir "$d" || exit 1
set -C
{ printf "[Interface]\n# Since = %s\nPrivateKey = " "$(date +%Y-%m-%d)"; cat "$2" "$3"; } >"$1"'

# Which peers of one config the expiry check acts on. t = today, sess = the
# addresses of SSH sessions that come in through this tunnel.
# -> off|key|name, last|key|name (the only peer left on) or ssh|key|name.
# The rule: the last peer of a tunnel that is on stays on, and so does one that
# carries an SSH session: nobody is locked out while nobody looks. With several
# expired peers the one with the latest date is kept.
VP_DUE_AWK='
function num(a,   p) { return split(a, p, ".") == 4 ? ((p[1] * 256 + p[2]) * 256 + p[3]) * 256 + p[4] : -1 }
function holds(net, a,   p, i) {
	i = index(net, "/"); p = i ? substr(net, i + 1) + 0 : (net ~ /:/ ? 128 : 32); if (i) net = substr(net, 1, i - 1)
	if (p == 0) return 1
	if (a ~ /:/) return net ~ /:/ && (p < 128 || tolower(net) == tolower(a)) # a v6 network: better once too often
	if (net ~ /:/) return 0
	return int(num(net) / 2 ^ (32 - p)) == int(num(a) / 2 ^ (32 - p))
}
BEGIN { FS = "|"; ns = split(sess, S, " ") }
$1 == "N" && $8 == 0 && $3 != "" { on++; if ($9 != "" && $9 "" < t "") { c++; K[c] = $3; M[c] = $4; X[c] = $9; A[c] = $5 } }
END {
	for (i = 2; i <= c; i++) for (j = i; j > 1 && X[j] "" < X[j - 1] ""; j--) {
		s = X[j]; X[j] = X[j-1]; X[j-1] = s; s = K[j]; K[j] = K[j-1]; K[j-1] = s
		s = M[j]; M[j] = M[j-1]; M[j-1] = s; s = A[j]; A[j] = A[j-1]; A[j-1] = s
	}
	for (i = 1; i <= c; i++) {
		w = "off"; n = split(A[i], a, ",")
		for (j = 1; j <= n; j++) for (k = 1; k <= ns; k++) if (holds(a[j], S[k])) w = "ssh"
		if (w == "off" && on < 2) w = "last"
		if (w == "off") on--
		print w "|" K[i] "|" M[i]
	}
}'

# The check itself: sh, run as root with the config folder and "run" or "plan"
# (only say what would happen). vp_expire_script puts the awk programs in front.
IFS= read -r -d '' VP_EXPIRE_SH <<'EOF'
PATH=$PATH:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/opt/homebrew/bin
umask 077
d=$1 m=$2 rc=0
cd "$d" || exit 1
told() { # text : to stdout, and of a real run also to the log and syslog
	printf '%s\n' "$*"
	[ "$m" = run ] || return 0
	printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M')" "$*" >>.toolbox-expire.log
	if [ "$(wc -l <.toolbox-expire.log)" -gt 500 ]; then
		tail -n 300 .toolbox-expire.log >.toolbox-expire.log.new && mv -f .toolbox-expire.log.new .toolbox-expire.log
	fi
	command -v logger >/dev/null 2>&1 && logger -t cli-toolbox-vpn -- "$*" 2>/dev/null
	return 0
}
sessions() { # interface : the clients of SSH sessions whose way back leads into it
	{
		who 2>/dev/null | sed -n 's/^.*(\([0-9A-Fa-f.:]*\)).*$/\1/p'
		ss -Htnp state established 2>/dev/null | awk '/"sshd/ { a = $4; sub(/:[0-9]*$/, "", a); gsub(/[][]/, "", a); sub(/^::ffff:/, "", a); print a }'
	} | sort -u | while read -r a; do
		if command -v ip >/dev/null 2>&1; then ip route get "$a"; else route -n get "$a"; fi 2>/dev/null |
			awk -v i="$1" -v a="$a" '{ for (k = 1; k < NF; k++) if (($k == "dev" || $k == "interface:") && $(k + 1) == i) { printf "%s ", a; exit } }'
	done
}
for f in *.conf; do
	[ -f "$f" ] && [ ! -L "$f" ] || continue
	n=${f%.conf} i=${f%.conf} s='' b=''
	[ -f "/var/run/wireguard/$n.name" ] && i=$(cat "/var/run/wireguard/$n.name")
	live=$(wg show "$i" peers 2>/dev/null)
	[ -n "$live" ] && s=$(sessions "$i")
	p=$(awk "$CONF_AWK" "$f" | awk -v t="$(date +%Y-%m-%d)" -v sess="$s" "$DUE_AWK")
	[ -n "$p" ] || continue
	while IFS='|' read -r w k nm; do
		[ -n "$nm" ] || nm=$(printf '%.8s' "$k")
		case $w in
		last) told "$n: $nm has expired but is the only peer that is on, so it stays on" ;;
		ssh) told "$n: $nm has expired but carries an SSH session, so it stays on for now" ;;
		off)
			if [ "$m" != run ]; then
				told "$n: $nm has expired and is switched off"
				continue
			fi
			if [ -z "$b" ]; then
				b=.$f.bak-$(date +%Y%m%d-%H%M%S)
				cp -p "$f" "$b" || { told "$n: no backup could be written, $nm stays on"; rc=1; break; }
				set -- ".$f".bak-*
				while [ $# -gt 5 ]; do rm -f -- "$1"; shift; done
			fi
			if awk -v pub="$k" -v op=off "$PEER_AWK" "$f" >"$f.new" && chmod 600 "$f.new" && mv -f "$f.new" "$f"; then
				if [ -z "$live" ] || wg set "$i" peer "$k" remove; then
					told "$n: $nm has expired and is switched off"
				else
					told "$n: $nm is off in the config but STILL IN the running tunnel"
					rc=1
				fi
			else
				rm -f "$f.new"
				told "$n: the config could not be written, $nm stays on"
				rc=1
			fi
			;;
		esac
	done <<E
$p
E
done
exit $rc
EOF

vp_expire_script() { # stdout: the whole check, for a file or for sh -c
	printf '#!/bin/sh\n# cli-toolbox vpn: switches off WireGuard peers whose "# Expires = DATE" is over.\n'
	printf '# Written by the vpn tool (key A), run from the crontab of root. Use: sh FILE FOLDER run|plan\n'
	printf "CONF_AWK='%s'\n\nDUE_AWK='%s'\n\nPEER_AWK='%s'\n\n%s" "$VP_CONF_AWK" "$VP_DUE_AWK" "$VP_PEER_AWK" "$VP_EXPIRE_SH"
}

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
	local f e="" st=$TD/ts.json
	[[ -n $TS ]] || return 0
	[[ -n $FX ]] && st=$FX/ts.json
	if [[ -n $FX && ! -r $st ]]; then
		printf 'X|ts|down|failed to connect to local tailscaled; it does not appear to be running\n'
		return 0
	elif [[ -z $FX ]] && ! nt_nopc "$TS" status --json >"$st" 2>"$TD/ts.err"; then
		IFS= read -r e <"$TD/ts.err"
		e=${e%$'\r'}
		printf 'X|ts|down|%s\n' "${e//|/!}"
		return 0
	fi
	[[ -n ${UT_FLAT_AWK:-} ]] || {
		printf 'X|ts|nolib\n'
		return 0
	}
	{
		LC_ALL=C awk "$UT_FLAT_AWK" "$st"
		# Only these two settings are taken over; the answer holds more.
		vp_ts_ask ts.prefs.json debug prefs | LC_ALL=C awk "$UT_FLAT_AWK" |
			awk -F '\t' '$1 == "RunSSH" || $1 ~ /^AdvertiseRoutes\.[0-9]+$/ { print "prefs." $0 }'
		vp_ts_ask ts.serve.json serve status --json | LC_ALL=C awk "$UT_FLAT_AWK" | awk '{ print "serve." $0 }'
	} | LC_ALL=C awk "$VP_TS_AWK"
	printf 'X|ts|ok\n'
}

vp_ts_ask() { # fixture args... : one more JSON answer of tailscale
	if [[ -n $FX ]]; then
		vp_fx "$1"
	else nt_nopc "$TS" "${@:2}" 2>/dev/null; fi
	return 0
}

vp_ovpn() { # OpenVPN servers: V / W / J
	[[ $VP_OS == linux || $VP_OS == macos ]] || return 0
	if [[ -n $FX ]]; then
		[[ -d $FX/root ]] && sh -c "$VP_OVPN_SH" sh "$FX/root" ""
	elif [[ -d /etc/openvpn ]]; then
		vp_rrun sh -c "$VP_OVPN_SH" sh "" "${VPN_EASYRSA:-}"
	fi
	return 0
}

vp_swan() { # strongSwan: D / H
	{
		if [[ -n $FX ]]; then
			vp_fx swan.conns
			vp_fx swan.sas
		elif command -v swanctl >/dev/null 2>&1; then
			vp_rrun swanctl --list-conns 2>/dev/null
			vp_rrun swanctl --list-sas 2>/dev/null
		fi
	} | LC_ALL=C awk "$VP_SWAN_AWK"
	return 0
}

vp_sched() { # E|on, off or ? |the last line of the expiry log
	[[ $VP_OS == linux || $VP_OS == macos ]] || return 0
	if [[ -n $FX ]]; then
		vp_fx sched
	elif [[ $VP_VIA == none ]]; then
		printf 'E|?|\n'
	else
		vp_rrun sh -c 'l=$(tail -n 1 "$1/.toolbox-expire.log" 2>/dev/null | tr "|" "!")
if crontab -l 2>/dev/null | grep -q " # $2\$"; then s=on; else s=off; fi
printf "E|%s|%s\n" "$s" "$l"' sh "$VP_DIR" "$VP_TAG"
	fi
	return 0
}

scan_traffic() { # T lines, and the counters remembered for the next scan
	local f=$STATE_DIR/traffic o="" old=/dev/null
	if [[ -n $FX ]]; then
		f=$FX/traffic
	elif [[ -n ${_UT_LIB_LOADED:-} && -n $WG$TS ]] && { [[ -d $STATE_DIR ]] || (umask 077 && mkdir -- "$STATE_DIR") 2>/dev/null; }; then
		[[ -n ${_TUI_LIB_LOADED:-} ]] && own_like "$STATE_DIR"
		ut_lock "$f.lock" && o=$TD/traffic
	fi
	[[ -r $f && -s $f ]] && old=$f
	# An empty first file would make the scan look like it.
	[[ $old == /dev/null ]] && printf '\n' >"$TD/none" && old=$TD/none
	cat -- "$TD/dump" "$TD/ts" | LC_ALL=C awk -v now="$1" -v out="$o" "$VP_HIST_AWK" "$old" -
	if [[ -n $o ]]; then
		if [[ -s $o ]] && (umask 077 && cat -- "$o" >"$f.new") 2>/dev/null; then
			mv -f -- "$f.new" "$f"
			[[ -n ${_TUI_LIB_LOADED:-} ]] && own_like "$f"
		fi
		ut_unlock "$f.lock"
	fi
	return 0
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
#   C / B / F / K / N / M (configs)  U (autostart)  S / Q / w (tailscale)
#   V / W / J (OpenVPN)  D / H (strongSwan)  E (expiry check)  T (traffic)  Y (system)
scan_job() {
	local TD now d=""
	vp_os
	vp_bins
	vp_via
	TD=$(mktemp -d "${TMPDIR:-/tmp}/vpn-scan.XXXXXX") || return 1
	printf 'O|%s|%s|%s|%s|%s|%s\n' "$VP_OS" "$WG" "$WGQ" "$TS" "$WGEXE" "$VP_DIR"
	printf 'R|%s\n' "$VP_VIA"
	vp_route
	if [[ -n $FX ]] && fx_val now; then
		now=$FV
		fx_val today && d=$FV
	else
		now=${EPOCHSECONDS:-$(date +%s)}
		printf -v d '%(%Y-%m-%d)T' -1 2>/dev/null || d=$(date +%Y-%m-%d)
	fi
	printf 'Z|%s|%s\n' "$now" "$d"
	vp_wg_dump >"$TD/dump" 2>/dev/null &
	vp_links >"$TD/links" 2>/dev/null &
	vp_confs >"$TD/conf" 2>/dev/null &
	vp_units >"$TD/units" 2>/dev/null &
	vp_ts >"$TD/ts" 2>/dev/null &
	vp_sys >"$TD/sys" 2>/dev/null &
	vp_ovpn >"$TD/ovpn" 2>/dev/null &
	vp_swan >"$TD/swan" 2>/dev/null &
	vp_sched >"$TD/sched" 2>/dev/null &
	wait
	scan_traffic "$now" >"$TD/hist" 2>/dev/null
	cat -- "$TD/dump" "$TD/links" "$TD/conf" "$TD/units" "$TD/ts" "$TD/sys" "$TD/ovpn" "$TD/swan" "$TD/sched" "$TD/hist"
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
	T_ADDR+=("") T_PORT+=("") T_PUB+=("") T_NPEER+=(0) T_RX+=(0) T_TX+=(0) T_HS+=(0) T_CONF+=(-1) T_AUTO+=("") T_NOTE+=("")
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
	P_OFF+=(0) P_CFG+=(-1) P_EXP+=("") P_SINCE+=("") P_FIRST+=("") P_WEEK+=("") P_DAYS+=("") P_ROUTE+=("")
}

peer_conf() { # the last peer, index in N_* or -1 : what the config says about it
	local p=$((${#P_BK[@]} - 1))
	P_CFG[p]=$1
	if (($1 < 0)); then return 0; fi
	P_NAME[p]=${N_NAME[$1]} P_OFF[p]=${N_OFF[$1]} P_EXP[p]=${N_EXP[$1]} P_SINCE[p]=${N_SINCE[$1]}
}

conf_peer() { # config name, public key -> CK, its index in N_* (-1 = not there)
	for ((CK = 0; CK < ${#N_PUB[@]}; CK++)); do
		[[ ${N_CONF[$CK]} == "$1" && ${N_PUB[$CK]} == "$2" ]] && return 0
	done
	CK=-1
	return 1
}

ck_date() { # an openssl date ("Apr  6 06:45:37 2029 GMT") -> CRL_LEFT, days from today
	local m=JanFebMarAprMayJunJulAugSepOctNovDec a b c d
	CRL_LEFT=""
	read -r a b _ c _ <<<"$1"
	d=${m%%"$a"*}
	[[ -n $a && $d != "$m" && $b$c =~ ^[0-9]+$ && -n $TODAYC ]] || return 1
	dt_civil "$c" $((${#d} / 3 + 1)) "$b"
	CRL_LEFT=$((CIV - TODAYC))
}

scan_apply() { # stdin: scan_job output
	local line tag a b c d e f g h i j k rl ro kx got=0 ti
	local -a IL=() PL=() LL=() AL=() CL=() FL=() KL=() ML=() UL=() QL=() BL=() HL=() VL=() WL=() JL=() DL_=() CHL=()
	T_BK=() T_NAME=() T_IF=() T_UP=() T_ADDR=() T_PORT=() T_PUB=() T_NPEER=()
	T_RX=() T_TX=() T_HS=() T_CONF=() T_AUTO=() T_NOTE=()
	P_OFF=() P_CFG=() P_EXP=() P_SINCE=() P_FIRST=() P_WEEK=() P_DAYS=() P_ROUTE=()
	P_BK=() P_TUN=() P_NAME=() P_PUB=() P_EP=() P_ALLOW=() P_HS=() P_RX=() P_TX=()
	P_KA=() P_ON=() P_OS=() P_DNS=() P_EXIT=() P_RELAY=() P_CUR=() P_LAST=() P_LIVE=()
	C_NAME=() C_PATH=() C_MODE=() C_UID=() C_ADDR=() C_PORT=() C_NPEER=() C_DNS=()
	C_PRIV=() C_PUB=() C_AUTO=() C_TI=() C_SAVE=() C_SINCE=()
	N_CONF=() N_PUB=() N_NAME=() N_ALLOW=() N_EP=() N_KA=() N_OFF=() N_EXP=() N_SINCE=()
	W_HP=() W_PUB=() W_PATH=() W_TO=()
	TS_KEYX="" TS_SSH="" TS_ADV="" TS_APP="" EX_JOB="" EX_LOG="" CRL_LEFT="" TODAY="" TODAYC=""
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
		Z) IFS="|" read -r _ NOW TODAY <<<"$line" ;;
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
			IFS="|" read -r _ a b c d e f g h i <<<"$line"
			N_CONF+=("$a") N_PUB+=("$b") N_NAME+=("$c") N_ALLOW+=("$d") N_EP+=("$e") N_KA+=("$f")
			N_OFF+=("${g:-0}") N_EXP+=("$h") N_SINCE+=("$i")
			;;
		B) BL+=("$line") ;;
		T) HL+=("$line") ;;
		V) VL+=("$line") ;;
		W) WL+=("$line") ;;
		J) JL+=("$line") ;;
		D) DL_+=("$line") ;;
		H) CHL+=("$line") ;;
		E) IFS="|" read -r _ EX_JOB EX_LOG <<<"$line" ;;
		w)
			IFS="|" read -r _ a b c d <<<"$line"
			W_HP+=("$a") W_PUB+=("$b") W_PATH+=("$c") W_TO+=("$d")
			;;
		S)
			IFS="|" read -r _ TS_STATE TS_NET TS_HOST TS_IPS TS_DNS TS_VER TS_HEALTH TS_AUTH TS_KEYX TS_SSH TS_ADV TS_APP <<<"$line"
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
	if [[ -n ${_DT_LIB_LOADED:-} ]]; then
		if dt_from_iso "$TODAY"; then TODAYC=$CIV; else TODAYC=$((NOW / 86400)); fi
	fi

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
		C_UID+=("") C_ADDR+=("$b") C_PORT+=("$c") C_NPEER+=("${d:-0}") C_DNS+=("$e") C_PUB+=("") C_AUTO+=("") C_SAVE+=(0) C_SINCE+=("")
		find_tun "$a" || add_tun wg "$a" "$a" 0
		C_TI+=("$FT")
		T_CONF[FT]=$i
		[[ -n ${T_PORT[$FT]} ]] || T_PORT[FT]=$c
		[[ -n ${T_ADDR[$FT]} ]] || T_ADDR[FT]=${b//,/ }
	done
	for line in "${BL[@]+"${BL[@]}"}"; do
		IFS="|" read -r _ a b c <<<"$line"
		for ((k = 0; k < ${#C_NAME[@]}; k++)); do
			[[ ${C_NAME[$k]} == "$a" ]] && C_SAVE[k]=$b C_SINCE[k]=$c
		done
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
		conf_peer "${T_NAME[$ti]}" "$b"
		[[ $c == "(none)" ]] && c=""
		[[ $d == "(none)" ]] && d=""
		[[ $h == off ]] && h=""
		add_peer wg "$ti" "" "$b" "$c" "$d" "${e:-0}" "${f:-0}" "${g:-0}" "$h" -1 1
		peer_conf "$CK"
		T_NPEER[ti]=$((T_NPEER[ti] + 1))
		T_RX[ti]=$((T_RX[ti] + ${f:-0}))
		T_TX[ti]=$((T_TX[ti] + ${g:-0}))
		((${e:-0} > T_HS[ti])) && T_HS[ti]=$e
	done
	# 7. Peers of down tunnels, and switched off ones, from their configs.
	for ((k = 0; k < ${#N_CONF[@]}; k++)); do
		find_tun "${N_CONF[$k]}" || continue
		if ((T_UP[FT])); then
			((N_OFF[k])) || continue
			for ((c = 0; c < ${#P_CFG[@]}; c++)); do ((P_CFG[c] == k)) && continue 2; done # still live
		fi
		add_peer wg "$FT" "${N_NAME[$k]}" "${N_PUB[$k]}" "${N_EP[$k]}" "${N_ALLOW[$k]}" "" 0 0 "${N_KA[$k]}" -1 0
		peer_conf "$k"
		((N_OFF[k])) || T_NPEER[FT]=$((T_NPEER[FT] + 1))
	done
	# 8. The tailnet and its nodes.
	if [[ -n $TS_STATE ]]; then
		add_tun ts "${TS_NET:-tailscale}" tailscale 0
		[[ $TS_STATE == Running ]] && T_UP[FT]=1
		T_ADDR[FT]=$TS_IPS
		ti=$FT
		for line in "${QL[@]+"${QL[@]}"}"; do
			# host dns ips os online last-seen rx tx exit address relay key-ends routes
			IFS="|" read -r _ a b c d e f g h i j rl kx ro <<<"$line"
			add_peer ts "$ti" "$a" "" "$j" "${c// /,}" "" "${g:-0}" "${h:-0}" "" 0 1
			k=$((${#P_BK[@]} - 1))
			[[ $e == true ]] && P_ON[k]=1
			P_OS[k]=$d P_DNS[k]=${b%.} P_EXIT[k]=${i:-0} P_LAST[k]=$f P_RELAY[k]=$rl P_EXP[k]=${kx%%T*} P_ROUTE[k]=$ro
			T_NPEER[ti]=$((T_NPEER[ti] + 1))
			T_RX[ti]=$((T_RX[ti] + ${g:-0}))
			T_TX[ti]=$((T_TX[ti] + ${h:-0}))
		done
	fi
	# 9. OpenVPN servers: who is connected, then the other certificates.
	for line in "${VL[@]+"${VL[@]}"}"; do
		IFS="|" read -r _ a b c d e f g h <<<"$line"
		add_tun ov "$a" "$a" "$b"
		ti=$FT
		T_PORT[ti]=${d%%/*} T_ADDR[ti]=${d#*/}
		T_NOTE[ti]="$c|$e|$f|$g" # config, revocation list, easy-rsa, server certificate
		[[ -n $h && -n ${_DT_LIB_LOADED:-} ]] && ck_date "$h"
		for i in "${WL[@]+"${WL[@]}"}"; do
			IFS="|" read -r _ j b c d e f g <<<"$i"
			[[ $j == "$a" ]] || continue
			add_peer ov "$ti" "$b" "" "$c" "${d:+$d/32}" "" "${e:-0}" "${f:-0}" "" 1 1
			P_LAST[${#P_BK[@]} - 1]=$g
			T_NPEER[ti]=$((T_NPEER[ti] + 1))
			T_RX[ti]=$((T_RX[ti] + ${e:-0}))
			T_TX[ti]=$((T_TX[ti] + ${f:-0}))
		done
	done
	for line in "${JL[@]+"${JL[@]}"}"; do
		IFS="|" read -r _ a b c <<<"$line"
		ti=-1 d=0
		for ((k = 0; k < ${#T_NAME[@]}; k++)); do
			[[ ${T_BK[$k]} == ov ]] || continue
			((ti < 0)) && ti=$k
			[[ ${T_NOTE[$k]##*|} == "$c" ]] && d=1 # the certificate of the server itself
		done
		((ti < 0 || d)) && continue
		for ((k = 0; k < ${#P_BK[@]}; k++)); do
			[[ ${P_BK[$k]} == ov && ${P_NAME[$k]} == "$c" ]] || continue
			d=1 P_EXP[k]=$b P_OFF[k]=0 # a later line is the newer certificate
			[[ $a == R ]] && P_OFF[k]=1
		done
		((d)) && continue
		add_peer ov "$ti" "$c" "" "" "" "" 0 0 "" 0 0
		k=$((${#P_BK[@]} - 1))
		[[ $a == R ]] && P_OFF[k]=1
		P_EXP[k]=$b
	done
	# 10. strongSwan: a connection is a tunnel, its children are the peers.
	for line in "${DL_[@]+"${DL_[@]}"}"; do
		IFS="|" read -r _ a b c d e <<<"$line"
		add_tun ip "$a" "$a" "$b"
		ti=$FT
		T_ADDR[ti]=$d T_NOTE[ti]="$c|$e"
		for i in "${CHL[@]+"${CHL[@]}"}"; do
			IFS="|" read -r _ j b c d e f g h <<<"$i"
			[[ $j == "$a" ]] || continue
			((T_UP[ti])) || c=down
			rl=0
			[[ $c == up ]] && rl=1
			add_peer ip "$ti" "$b" "" "${T_NOTE[$ti]#*|}" "${e// /,}" "" "${f:-0}" "${g:-0}" "" "$rl" "$rl"
			P_ROUTE[${#P_BK[@]} - 1]=$d
			[[ $h =~ ^[0-9]+$ ]] && P_LAST[${#P_BK[@]} - 1]=$((NOW - h))
			T_NPEER[ti]=$((T_NPEER[ti] + 1))
			T_RX[ti]=$((T_RX[ti] + ${f:-0}))
			T_TX[ti]=$((T_TX[ti] + ${g:-0}))
		done
	done
	# 11. What earlier scans counted.
	for line in "${HL[@]+"${HL[@]}"}"; do
		IFS="|" read -r _ a b c d <<<"$line"
		for ((k = 0; k < ${#P_BK[@]}; k++)); do
			if [[ ${P_BK[$k]} == ts ]]; then
				[[ $a == "ts!${P_DNS[$k]}" || $a == "ts!${P_DNS[$k]}." ]] || continue
			else
				[[ -n ${P_PUB[$k]} && ${a#*!} == "${P_PUB[$k]}" ]] || continue
				e=${T_IF[${P_TUN[$k]}]}
				[[ $e == utun* ]] && e=utun
				[[ ${a%%!*} == "$e" ]] || continue
			fi
			P_FIRST[k]=$b P_WEEK[k]=$c P_DAYS[k]=$d
			break
		done
	done
	sys_rows
	return 0
}

add_sys() { # key value code note jump : a row of the SYSTEM sheet
	Y_KEY+=("$1") Y_VAL+=("$2") Y_SC+=("$3") Y_NOTE+=("${4:-}") Y_JT+=("${5:-}")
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
	if [[ $TS_ST == ok ]]; then
		case $TS_SSH in
		true) add_sys "tailscale ssh" on g "the tailnet's access rules say who may log in; sshd is not asked" ;;
		false) add_sys "tailscale ssh" off d "" ;;
		esac
		for ((n = 0; n < ${#W_HP[@]}; n++)); do
			v="${W_PATH[$n]} goes to ${W_TO[$n]}"
			if ((W_PUB[n])); then
				add_sys "funnel ${W_HP[$n]}" PUBLIC r "everybody on the internet reaches it: $v"
			else
				add_sys "serve ${W_HP[$n]}" tailnet g "only your tailnet reaches it: $v"
			fi
		done
		for v in $TS_ADV; do
			[[ $v == */0 ]] && n="exit node" || n="subnet route"
			if [[ " $TS_APP " == *" $v "* ]]; then
				add_sys "route $v" approved g "$n offered by this machine"
			else
				add_sys "route $v" "not approved" y "$n offered by this machine: nobody uses it until it is approved in the Tailscale admin console"
			fi
		done
		if [[ -n $TS_KEYX ]] && days_to "${TS_KEYX%%T*}"; then
			c=g v="in $DLEFT days"
			((DLEFT <= EX_WARN)) && c=y
			((DLEFT < 0)) && c=r v=expired
			add_sys "tailscale key" "$v" "$c" "this machine leaves the tailnet on ${TS_KEYX%%T*} unless somebody logs in again"
		fi
	fi
	for ((n = 0; n < ${#T_NAME[@]}; n++)); do
		[[ ${T_BK[$n]} == ov ]] || continue
		IFS='|' read -r _ v _ <<<"${T_NOTE[$n]}"
		if [[ -z $v ]]; then
			add_sys "revocation ${T_NAME[$n]}" "not checked" y "the server has no crl-verify line: a revoked certificate still gets in"
		elif [[ -n $CRL_LEFT ]]; then
			c=g
			((CRL_LEFT <= EX_WARN)) && c=y
			((CRL_LEFT < 0)) && c=r
			add_sys "revocation ${T_NAME[$n]}" "$CRL_LEFT days" "$c" "how long the list $v is good for; after that OpenVPN turns every client away (easyrsa gen-crl makes a new one)"
		fi
	done
	v=0
	for ((n = 0; n < ${#N_EXP[@]}; n++)); do [[ -n ${N_EXP[$n]} && ${N_OFF[$n]} == 0 ]] && v=$((v + 1)); done
	case $EX_JOB in
	on) add_sys "expiry check" on g "hourly in the crontab of root${EX_LOG:+. Last: $EX_LOG}" ;;
	off)
		c=d n="A switches peers off by itself when their date (X) is over"
		((v)) && c=y n="$v peer(s) have an end date, but nothing switches them off: A sets up the hourly check"
		add_sys "expiry check" off "$c" "$n${EX_LOG:+. Last: $EX_LOG}"
		;;
	esac
	# Each configured listen port (a server), to check in the firewall (O). A
	# client's port is random and needs no rule.
	for ((n = 0; n < ${#T_NAME[@]}; n++)); do
		[[ ${T_BK[$n]} == wg ]] || continue
		c=${T_PORT[$n]}
		((T_CONF[n] >= 0)) && c=${C_PORT[${T_CONF[$n]}]}
		[[ -n $c ]] || continue
		add_sys "port ${T_NAME[$n]}" "$c/udp" d "peers connect to this port: it must be open in the firewall (O opens it)" firewall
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

# Days before an end date that it shows, and minutes without a handshake.
EX_WARN=${VPN_EXPIRE_WARN:-7}
[[ $EX_WARN =~ ^[0-9]{1,4}$ ]] || EX_WARN=7
HS_STALE=${VPN_STALE:-15}
[[ $HS_STALE =~ ^[1-9][0-9]{0,6}$ ]] || HS_STALE=15
days_to() { # YYYY-MM-DD -> DLEFT, days from today (negative = over); 1 when unknown
	[[ -n $TODAYC ]] && dt_from_iso "$1" || return 1
	DLEFT=$((CIV - TODAYC))
}

peer_due() { # peer index -> DLEFT ; 0 when its date is near or over
	[[ -n ${P_EXP[$1]} ]] && days_to "${P_EXP[$1]}" && ((DLEFT <= EX_WARN))
}

peer_quiet() { # peer index : 0 when it sends a keepalive and still was not heard for HS_STALE minutes
	[[ ${P_BK[$1]} == wg && ${P_KA[$1]} =~ ^[1-9] && ${P_HS[$1]} =~ ^[1-9] ]] || return 1
	((P_LIVE[$1] && NOW - P_HS[$1] > HS_STALE * 60))
}

key_age() { # peer index -> KA, its key's age ("40d"; ">12d" = seen for that long, made earlier)
	KA=""
	if [[ -n ${P_SINCE[$1]} ]] && days_to "${P_SINCE[$1]}"; then
		KA="$((-DLEFT))d"
	elif [[ ${P_BK[$1]} == wg && ${P_FIRST[$1]} =~ ^[0-9]+$ ]] && ((NOW - P_FIRST[$1] >= 86400)); then
		KA=">$(((NOW - P_FIRST[$1]) / 86400))d"
	fi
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

peer_code() { # peer index -> SC (g recent, y stale or its date is near, r past its date, d off) and PS (its status)
	local i=$1 hs=${P_HS[$1]}
	case ${P_BK[$i]} in
	ov | ip)
		SC=d PS=offline
		[[ ${P_BK[$i]} == ip ]] && PS=down
		((P_ON[i] == 1)) && SC=g PS=up
		[[ ${P_BK[$i]} == ov ]] && ((P_ON[i] == 1)) && PS=connected
		if ((P_OFF[i])); then
			PS=revoked
			((P_ON[i] == 1)) && SC=r
		elif peer_due "$i"; then
			SC=y
			((DLEFT < 0)) && SC=d PS=expired
		fi
		return 0
		;;
	esac
	if [[ ${P_BK[$i]} == ts ]]; then
		if ((P_ON[i] == 1)); then
			SC=g PS=online
		else
			SC=d PS=offline
		fi
		((P_EXIT[i] == 1)) && PS="exit node"
		if peer_due "$i"; then
			SC=y
			((DLEFT < 0)) && PS="key expired"
		fi
		return 0
	fi
	if ((P_OFF[i])); then
		SC=d PS=off
		((P_LIVE[i])) && SC=r PS="off, still live"
		return 0
	elif ((! P_LIVE[i])); then
		SC=d PS=down
	elif [[ -z $hs || $hs == 0 ]]; then
		SC=d PS=never
	else
		age_of $((NOW - hs))
		PS=$AGE
		if ((NOW - hs <= 180)); then SC=g; else SC=y; fi
	fi
	if peer_due "$i"; then
		SC=y
		((DLEFT < 0)) && SC=r PS=expired
	fi
	return 0
}

tun_code() { # tunnel index -> SC and TSX (its status word)
	local i=$1 hp
	if [[ ${T_BK[$i]} == ts ]]; then
		TSX=$TS_STATE
		case $TS_STATE in
		Running) SC=g ;;
		Stopped) SC=d ;;
		*) SC=y ;;
		esac
		for hp in ${W_PUB[@]+"${W_PUB[@]}"}; do ((hp)) && SC=r TSX="funnel on"; done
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
kind_of() { # backend code -> KIND
	case $1 in ts) KIND=tailscale ;; ov) KIND=openvpn ;; ip) KIND=ipsec ;; *) KIND=wireguard ;; esac
}

up_count() { # -> UPN (tunnels up)
	local i
	UPN=0
	for ((i = 0; i < ${#T_UP[@]}; i++)); do ((T_UP[i])) && UPN=$((UPN + 1)); done
}

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(TUNNEL STATE KIND ADDRESS:30 PEERS:5:r IN:8:r OUT:8:r HANDSHAKE:9:r PORT:5:r BOOT:10) ;;
	1) COLH=(PEER STATE TUNNEL SEEN:6:r ENDS:10 ENDPOINT:28 IN:8:r OUT:8:r 7DAYS:8:r KEY:6:r ADDRESSES:36 OS:10) ;;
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
		elif [[ ${P_BK[i]} != wg && ${P_LAST[i]} =~ ^[0-9]+$ ]]; then
			age_of $((NOW - P_LAST[i]))
		fi
		if [[ ${P_BK[i]} == ts ]] || ((P_LIVE[i])); then
			bytes_h "${P_RX[i]}"
			a=$BH
			bytes_h "${P_TX[i]}"
			c=$BH
		fi
		BH=""
		[[ ${P_WEEK[i]} =~ ^[0-9]+$ ]] && bytes_h "${P_WEEK[i]}"
		key_age "$i"
		ROWC=("$AGE" "${P_EXP[i]}" "${P_EP[i]:-$b}" "$a" "$c" "$BH" "$KA" "${P_ALLOW[i]//,/, }" "${P_OS[i]}")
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
				kind_of "${T_BK[$i]}"
				aux=$KIND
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
	local i=$1 c=${T_CONF[$1]} v k a b d
	det_head "${T_NAME[$i]}"
	tun_code "$i"
	det_state "$SC" "$TSX"
	if [[ ${T_BK[$i]} == ov || ${T_BK[$i]} == ip ]]; then
		kind_of "${T_BK[$i]}"
		det_field backend "$KIND"
		IFS='|' read -r a b d v <<<"${T_NOTE[$i]}"
		if [[ ${T_BK[$i]} == ov ]]; then
			det_field listen "${T_PORT[$i]}/${T_ADDR[$i]}"
			det_field config "$a"
			[[ -n $v ]] && det_field cert "$v"
			if [[ -n $b ]]; then
				det_field revoked "$b"
				[[ -n $CRL_LEFT ]] && ((CRL_LEFT <= EX_WARN)) && dl_wrap "$YE" "The revocation list is good for $CRL_LEFT days; after that every client is turned away. easyrsa gen-crl makes a new one."
			else
				dl_wrap "$YE" "No crl-verify line: a revoked certificate still gets in."
			fi
			[[ -n $d ]] && det_field easy-rsa "$d"
			det_field clients "${T_NPEER[$i]} connected"
		else
			[[ -n $a ]] && det_field version "$a"
			det_field local "${T_ADDR[$i]}"
			det_field remote "$b"
			det_field children "${T_NPEER[$i]}"
		fi
		bytes_h "${T_RX[$i]}"
		v="rx $BH"
		bytes_h "${T_TX[$i]}"
		((T_UP[i])) && det_field traffic "$v · tx $BH"
		cta_mark
		dl_cta "$SC" "$TSX" "show its peers"
		dl_keys "O|services"
		return
	fi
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
		[[ -n $TS_SSH ]] && case $TS_SSH in true) det_field ssh "on (by the rules of the tailnet)" ;; *) det_field ssh off ;; esac
		for v in $TS_ADV; do
			if [[ " $TS_APP " == *" $v "* ]]; then det_field route "$v"; else dl_wrap "$YE" "route $v is offered but not approved yet"; fi
		done
		[[ -n $TS_KEYX ]] && det_field "key ends" "${TS_KEYX%%T*}"
		for ((k = 0; k < ${#W_HP[@]}; k++)); do
			if ((W_PUB[k])); then
				dl_wrap "$RE" "PUBLIC on the internet (funnel): ${W_HP[$k]} ${W_PATH[$k]} → ${W_TO[$k]}"
			else
				dl_wrap "$TX" "served to the tailnet: ${W_HP[$k]} ${W_PATH[$k]} → ${W_TO[$k]}"
			fi
		done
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
		dl_keys "t|up/down" "i|new peer" "e|edit" "v|view" "K|rotate key" "T|leak test" "y|copy key"
	else
		dl_keys "t|up/down" "y|copy key" "O|net"
	fi
}

det_days() { # peer index : its traffic of the last 14 days
	[[ ${P_DAYS[$1]} == *[1-9]* ]] || return 0
	local days=${P_DAYS[$1]}
	bytes_h "${P_WEEK[$1]}"
	det_spark_row "14 days" days "$BH in 7d" 0 g
}

cfg_host() { # peer index -> CFH CFP, the host name and port its config has as endpoint; 1 when that is an address
	local e k=${P_CFG[$1]}
	((k >= 0)) || return 1
	e=${N_EP[$k]}
	CFP=${e##*:} CFH=${e%:*}
	[[ $e == *:* && $CFP =~ ^[0-9]{1,5}$ && $CFH =~ ^[A-Za-z0-9_]([A-Za-z0-9._-]*[A-Za-z0-9_])?\.?$ ]] && ! nt_ip4 "$CFH"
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
		[[ -n ${P_ROUTE[$i]} ]] && det_field routes "${P_ROUTE[$i]}"
		if [[ -n ${P_EXP[$i]} ]]; then
			det_field "key ends" "${P_EXP[$i]}"
			peer_due "$i" && dl_wrap "$YE" "After that date it leaves the tailnet until somebody logs in there again."
		fi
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
		det_days "$i"
		case ${P_EXIT[$i]} in
		1) det_field exit "in use: your traffic leaves through it" ;;
		2) det_field exit "offered (x uses it)" ;;
		esac
		cta_mark
		dl_cta "$SC" "$PS" ping
		if ((P_EXIT[i])); then dl_keys "p|ping" "x|exit node" "y|copy IP"; else dl_keys "p|ping" "y|copy IP"; fi
		return
	fi
	if [[ ${P_BK[$i]} == ov || ${P_BK[$i]} == ip ]]; then
		det_state "$SC" "$PS"
		det_field tunnel "${T_NAME[$t]}"
		[[ -n ${P_EP[$i]} ]] && det_field from "${P_EP[$i]}"
		if [[ ${P_BK[$i]} == ov ]]; then
			[[ -n ${P_ALLOW[$i]} ]] && det_field address "${P_ALLOW[$i]}"
			[[ -n ${P_EXP[$i]} ]] && det_field "valid to" "${P_EXP[$i]}"
			((P_OFF[i] && P_ON[i] == 1)) && dl_wrap "$RE" "Revoked but still connected: it is turned away when it renews its keys (within the hour) or the server restarts."
		else
			det_field here "${P_ROUTE[$i]}"
			det_field there "${P_ALLOW[$i]//,/ }"
		fi
		if [[ ${P_LAST[$i]} =~ ^[0-9]+$ ]]; then
			age_of $((NOW - P_LAST[i]))
			det_field since "$AGE"
		elif [[ -n ${P_LAST[$i]} ]]; then
			det_field since "${P_LAST[$i]}"
		fi
		if ((P_LIVE[i])); then
			bytes_h "${P_RX[$i]}"
			v="rx $BH"
			bytes_h "${P_TX[$i]}"
			det_field traffic "$v · tx $BH"
		fi
		cta_mark
		dl_cta "$SC" "$PS" ping
		if [[ ${P_BK[$i]} == ov ]] && ((! P_OFF[i])); then dl_keys "d|revoke"; fi
		return
	fi
	if ((P_OFF[i])); then
		det_state "$SC" "switched off"
		if ((P_LIVE[i])); then
			dl_wrap "$RE" "Off in the config, but the running tunnel still has it: t switches it off there too."
		else
			dl_wrap "$DI" "Its block is kept behind the #~ marker in the config: t switches it on again."
		fi
	elif [[ $PS == expired ]]; then
		det_state r "past its end date, still on"
	elif [[ $PS == down ]]; then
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
	det_days "$i"
	[[ -n ${P_KA[$i]} ]] && det_field keep "alive every ${P_KA[$i]}s"
	if peer_quiet "$i"; then
		v="No handshake for $(((NOW - P_HS[i]) / 60)) minutes, although it should call every ${P_KA[$i]} s."
		cfg_host "$i" && v+=" R looks ${CFH} up again."
		dl_wrap "$YE" "$v"
	fi
	key_age "$i"
	if [[ -n ${P_SINCE[$i]} ]]; then
		det_field key "from ${P_SINCE[$i]}"
	elif [[ -n $KA ]]; then
		det_field key "known here for ${KA#>}"
	fi
	if [[ -n ${P_EXP[$i]} ]]; then
		det_field ends "${P_EXP[$i]}"
		if ((! P_OFF[i])) && peer_due "$i"; then
			if [[ $EX_JOB == on ]]; then
				dl_wrap "$YE" "The hourly check switches it off after that day, unless it is the only peer that is on or carries an SSH session."
			else
				dl_wrap "$YE" "Nothing switches it off by itself: t does it now, A sets up the hourly check."
			fi
		fi
	fi
	if ssh_via_peer "$i"; then
		DL+=("")
		dl_wrap "$YE" "This SSH session $SVP from this peer: d wants its name typed."
	fi
	cta_mark
	dl_cta "$SC" "$PS" ping
	if ((P_CFG[i] >= 0)); then
		dl_keys "t|on/off" "X|end date" "p|ping" "R|look up" "d|remove" "y|copy key"
	else
		dl_keys "p|ping" "d|remove" "y|copy key"
	fi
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
	[[ -n ${C_SINCE[$i]} ]] && det_field key "from ${C_SINCE[$i]}"
	((C_SAVE[i])) && dl_wrap "$YE" "SaveConfig = true: wg-quick rewrites this file when the tunnel goes down and drops names, end dates and peers that are off."
	((C_PRIV[i] == 0)) && dl_wrap "$YE" "No PrivateKey line: wg-quick cannot bring this up."
	((C_PRIV[i] < 0)) && dl_wrap "$YE" "Not readable as you: S rescans through sudo."
	[[ -n ${C_AUTO[$i]} ]] && det_field boot "wg-quick@${C_NAME[$i]}: ${C_AUTO[$i]}"
	for ((k = 0; k < ${#N_CONF[@]}; k++)); do
		[[ ${N_CONF[$k]} == "${C_NAME[$i]}" ]] || continue
		n=$((n + 1))
		SK=${N_NAME[$k]}
		[[ -n $SK ]] || short_key "${N_PUB[$k]}"
		((N_OFF[k])) && SK+=" (off)"
		it+=("$SK ${N_ALLOW[$k]%%,*}")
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
	0) KK=("t|up/down" "i|new peer" "N|new tunnel" "x|exit node" "T|leak test" "e|edit" "K|rotate" "y|copy" "S|root") ;;
	1) KK=("t|on/off" "X|end date" "p|ping" "d|remove" "R|look up" "x|exit node" "y|copy" "S|root") ;;
	2) KK=("e|edit" "v|view" "i|new peer" "N|new tunnel" "t|up/down" "K|rotate" "S|root") ;;
	3) KK=("O|open" "A|expiry check" "T|leak test" "S|root") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0 | 2)
		ST_C="  ${GR}●${R}${DI} up  ${R}${DI}○ down  ${R}${YE}●${R}${DI} needs you  ${R}${RE}●${R}${DI} public${R}"
		ST_P="  ● up  ○ down  ● needs you  ● public"
		;;
	1)
		ST_C="  ${GR}●${R}${DI} online  ${R}${YE}●${R}${DI} stale / ends soon  ${R}${RE}●${R}${DI} past its date  ${R}${DI}○ off${R}"
		ST_P="  ● online  ● stale / ends soon  ● past its date  ○ off"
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
	0)
		JT=net
		case ${T_BK[$1]} in ov | ip) JT=services ;; esac
		;;
	1) JT=net ;;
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
	vp_edit_peer | vp_new_conf) writable "${2%/*}" || pre="${SUDO:+sudo }" ;;
	vp_backup | vp_set_privkey | vp_del_peer) writable "${2%/*}" || pre="${SUDO:+sudo }" ;;
	esac
	case $1 in
	vp_append_peer) SHOWN="${pre}append [Peer] “$3” (${4:0:8}…) to $2" && return ;;
	vp_backup) SHOWN="${pre}cp -p $2 ${2%/*}/.${2##*/}.bak-$3   # keeps the newest 5" && return ;;
	vp_set_privkey) SHOWN="${pre}set the new PrivateKey in $2 (from a 0600 temp file)" && return ;;
	vp_del_peer) SHOWN="${pre}remove the [Peer] ${3:0:8}… from $2" && return ;;
	vp_edit_peer)
		case $4 in
		off) SHOWN="${pre}put the [Peer] ${3:0:8}… behind the #~ marker in $2" ;;
		on) SHOWN="${pre}take the #~ marker off the [Peer] ${3:0:8}… in $2" ;;
		*) if [[ -n $5 ]]; then SHOWN="${pre}set \"# Expires = $5\" for the [Peer] ${3:0:8}… in $2"; else SHOWN="${pre}remove the end date of the [Peer] ${3:0:8}… in $2"; fi ;;
		esac
		return
		;;
	vp_load_peer) SHOWN="${SUDO:+sudo }wg addconf $2 <(the [Peer] ${4:0:8}… of $3)" && return ;;
	vp_new_conf) SHOWN="${pre}write $2 (0600) with a new private key" && return ;;
	vp_expire) SHOWN="${SUDO:+sudo }check the end dates in $VP_DIR ($2)" && return ;;
	vp_cron) if [[ $2 == on ]]; then SHOWN="${SUDO:+sudo }crontab: hourly, sh $VP_DIR/.toolbox-expire.sh   # $VP_TAG"; else SHOWN="${SUDO:+sudo }crontab: without the line # $VP_TAG"; fi && return ;;
	vp_syncconf) SHOWN="${SUDO:+sudo }wg syncconf $2 <(wg-quick strip $3)" && return ;;
	esac
	SHOWN=$pre
	[[ $1 == */* && ($1 == "$WG" || $1 == "$WGQ" || $1 == "$TS" || $1 == "$WGEXE") ]] && set -- "${1##*/}" "${@:2}"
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
		"${B}PgUp PgDn${R}      jump one page"
		"${B}g${R} / ${B}G${R}          first / last"
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}4${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet"
		"${B}r${R}              refresh  ${DI}·${R}  ${B}S${R} rescan as root"
		""
		"${A}tunnels${R}        ${B}Enter${R} its peers ${DI}·${R} ${B}t${R} up/down ${DI}·${R} ${B}x${R} exit node ${DI}·${R} ${B}N${R} new"
		"${A}peers${R}          ${B}t${R} on/off ${DI}·${R} ${B}X${R} end date ${DI}·${R} ${B}p${R} ping ${DI}·${R} ${B}d${R} remove"
		"               ${B}R${R} look its host up again ${DI}·${R} ${B}y${R} copy key / IP"
		"${A}configs${R}        ${B}e${R} edit ${DI}·${R} ${B}v${R} view ${DI}·${R} ${B}i${R} new peer ${DI}·${R} ${B}K${R} rotate key"
		"${A}system${R}         ${B}O${R} opens firewall / net ${DI}·${R} ${B}A${R} expiry check"
		"${A}anywhere${R}       ${B}T${R} leak test: public address and DNS"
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

shq() { SQ=\'${1//\'/\'\\\'\'}\'; } # text -> SQ, single-quoted for sh (lib/undo.sh too)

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

vp_append_peer() { # conf name pub pskfile address today [end date]
	w_root "$1" sh -c 'umask 077
{ printf "\n# Name = %s\n# Since = %s\n" "$2" "$6"; [ -z "$7" ] || printf "# Expires = %s\n" "$7"
printf "[Peer]\nPublicKey = %s\nPresharedKey = " "$3"; cat "$4"; printf "AllowedIPs = %s\n" "$5"; } >>"$1"' sh "$@"
}

vp_edit_peer() { # conf pub off|on|exp [date]
	w_root "${1%/*}" sh -c "$VP_EDIT_SH" sh "$1" "$2" "$3" "${4:-}" "$VP_PEER_AWK"
}

vp_load_peer() { # iface conf pub : this one peer into the running tunnel, keys through a pipe
	[[ -z $GATE ]] || return 1
	as_root sh -c "$VP_LOAD_SH" sh "$1" "$2" "$3" "$VP_PEER_AWK" "$WG"
}

vp_expire() { # run|plan
	[[ $1 == plan || -z $GATE ]] || return 1
	as_root sh -c "$(vp_expire_script)" sh "$VP_DIR" "$1"
}

vp_cron() { # on|off : the line in the crontab of root (lib/sched.sh, through sudo)
	local rc=0
	crontab() { as_root env crontab "$@"; }
	if [[ $1 == on ]]; then
		sc_sq "$VP_DIR"
		sc_cron_put "$VP_TAG" "7 * * * *" "/bin/sh ${SC_SQ%\'}/.toolbox-expire.sh' $SC_SQ run >/dev/null 2>&1" || rc=1
	else sc_remove "$VP_TAG" || rc=1; fi
	unset -f crontab
	return $rc
}

vp_new_conf() { # conf keyfile bodyfile : never over an existing file
	w_root "$1" sh -c "$VP_NEW_SH" sh "$@"
}

vp_set_privkey() { # conf keyfile
	w_root "${1%/*}" sh -c 'umask 077
awk -v kf="$2" -v d="$4" "$3" "$1" >"$1.new" && chmod 600 "$1.new" && mv -f "$1.new" "$1" || { rm -f "$1.new"; exit 1; }' sh "$1" "$2" "$VP_SETKEY_AWK" "$TODAY"
}

vp_del_peer() { # conf pub
	w_root "${1%/*}" sh -c 'umask 077
awk -v pub="$2" -v op=del "$3" "$1" >"$1.new" && chmod 600 "$1.new" && mv -f "$1.new" "$1" || { rm -f "$1.new"; exit 1; }' sh "$1" "$2" "$VP_PEER_AWK"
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
	if ((SHEET == 1)); then
		do_peer_toggle
		return
	fi
	sel_tun || {
		not_here t "up / down works on tunnels and configs"
		return
	}
	case ${T_BK[$TI]} in ov | ip)
		toast "read only here: the services tool (O) starts and stops it" "$YE"
		return
		;;
	esac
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

sel_peer_conf() { # key what : a WireGuard peer with a block in a config -> PI CI CP PUB ; 1 (and a toast)
	need_loaded || return 1
	action_busy && return 1
	((SHEET == 1)) && sel_gi || {
		not_here "$1" "$2 works on the PEERS sheet"
		return 1
	}
	PI=$GI
	if [[ ${P_BK[$PI]} != wg ]]; then
		toast "$2 is for WireGuard peers" "$YE"
		return 1
	fi
	need_wg_local || return 1
	if ((P_CFG[PI] < 0)); then
		toast "no config lists this peer (made by hand): d removes it" "$YE"
		return 1
	fi
	sel_conf || return 1
	if ((C_SAVE[CI])); then
		toast "SaveConfig = true: wg-quick would drop this again — take that line out first (e)" "$YE"
		return 1
	fi
	PUB=${P_PUB[$PI]}
	need_fx_off
}

do_peer_toggle() { # t on a peer : its block behind a marker (off) or back (on), and the running tunnel
	sel_peer_conf t "on / off" || return
	local i=$PI cp=$CP pub=$PUB ti=${P_TUN[$PI]} op=off w="switched off" x k n=0
	((P_OFF[i])) && op=on w="switched on"
	peer_label "$i"
	# Off in the config and still live: finish what was started.
	((P_OFF[i] && P_LIVE[i])) && op=live w="switched off"
	term_open "Peer ${op/live/off} — $PL"
	printf '  tunnel   %s\n  key      %s\n  allowed  %s\n\n' "${T_NAME[$ti]}" "$pub" "${P_ALLOW[$i]:--}"
	if [[ $op == on ]]; then
		if [[ -n ${P_EXP[$i]} ]] && days_to "${P_EXP[$i]}" && ((DLEFT < 0)); then
			printf '  %sIts end date %s is over: the expiry check switches it off again. X changes the date.%s\n\n' "$YE" "${P_EXP[$i]}" "$R"
		fi
	else
		for ((k = 0; k < ${#N_CONF[@]}; k++)); do [[ ${N_CONF[$k]} == "${T_NAME[$ti]}" && ${N_OFF[$k]} == 0 ]] && n=$((n + 1)); done
		((n == 1)) && printf '  %sIt is the only peer of %s that is on.%s\n\n' "$YE" "${T_NAME[$ti]}" "$R"
	fi
	if ssh_via_peer "$i"; then
		x="switching it off cuts the session"
		[[ $op == on ]] && x="switching it on sends your address to that peer, which can cut the session"
		typed_ok "$PL" "This SSH session $SVP from this peer${NT_SSH_FROM:+ ($NT_SSH_FROM)}: $x." || {
			term_close "cancelled — $PL is as it was"
			return
		}
	else
		confirm_yes "  Switch $PL ${op/live/off}? Its keys and address are kept. [y/N] " || {
			term_close "cancelled — $PL is as it was"
			return
		}
	fi
	printf '\n'
	if [[ $op != live ]]; then
		stamp_now
		run_shown vp_backup "$cp" "$STAMP" || {
			term_close "backup failed — nothing changed" "$RE"
			return
		}
		run_shown vp_edit_peer "$cp" "$pub" "$op" || {
			term_close "$cp was not changed: it no longer has this peer as it was read" "$RE"
			return
		}
	fi
	if ((T_UP[ti])); then
		if [[ $op == on ]]; then
			run_shown vp_load_peer "${T_IF[$ti]}" "$cp" "$pub" || {
				term_close "on in the config; the running tunnel did not take it (t down and up)" "$YE"
				return
			}
			for x in ${P_ALLOW[$i]//,/ }; do
				for k in ${T_ADDR[$ti]}; do nt_in_net "$x" "$k" && continue 2; done
				printf '  %s%s lies outside the tunnel'"'"'s own network: without a route to it, take %s down and up once.%s\n' "$YE" "$x" "${T_NAME[$ti]}" "$R"
			done
		elif ((P_LIVE[i])); then
			wg_shown "$WG" set "${T_IF[$ti]}" peer "$pub" remove || {
				term_close "off in the config, but the running tunnel STILL HAS it" "$RE"
				return
			}
		fi
	fi
	term_close "$PL is $w" "$GR"
}

read_date() { # text -> ND (YYYY-MM-DD, "" = never); 1 when it is neither a date, a number of days nor never
	ND=""
	case $1 in never | none | -) return 0 ;; esac
	if [[ $1 =~ ^\+?([0-9]{1,4})d?$ ]]; then
		dt_to_iso $((TODAYC + 10#${BASH_REMATCH[1]}))
		ND=$DT
		return 0
	fi
	dt_from_iso "$1" || return 1
	dt_to_iso "$CIV"
	[[ $DT == "$1" ]] && ND=$1 # 2027-02-30 comes back as another day
}

do_expiry() { # X : the last day of a peer
	sel_peer_conf X "an end date" || return
	[[ -n $TODAYC ]] || {
		toast "needs lib/dates.sh from the toolbox" "$RE"
		return
	}
	local i=$PI cp=$CP pub=$PUB a=${1:-} k n=0
	peer_label "$i"
	term_open "End date — $PL"
	printf '  Now: %s\n\n' "${P_EXP[$i]:-no end date}"
	if [[ -z $a ]]; then
		printf '  %sThe peer works until the end of that day. A number means days from today.%s\n\n' "$DI" "$R"
		ask a "  Last day (YYYY-MM-DD, a number of days, or never): "
	fi
	if [[ -z $a ]] || ! read_date "$a"; then
		((CLI_ON)) && cli_bad "\"$a\" is not a date (YYYY-MM-DD), a number of days or never"
		term_close "cancelled — end date unchanged" "$YE"
		return
	fi
	if [[ $ND == "${P_EXP[$i]}" ]]; then
		cli_done 0
		term_close "$PL: the end date is already ${ND:-never}"
		return
	fi
	if [[ -n $ND ]] && days_to "$ND" && ((DLEFT < 0)); then
		printf '  %s%s is over already: use t to switch the peer off now.%s\n' "$YE" "$ND" "$R"
		((CLI_ON)) && cli_bad "$ND is in the past"
		term_close "cancelled — end date unchanged" "$YE"
		return
	fi
	if [[ -n $ND ]]; then
		for ((k = 0; k < ${#N_CONF[@]}; k++)); do [[ ${N_CONF[$k]} == "${C_NAME[$CI]}" && ${N_OFF[$k]} == 0 ]] && n=$((n + 1)); done
		((n == 1 && ! P_OFF[i])) &&
			printf '  %sIt is the only peer of %s that is on: the check never switches the last one off, it reports it instead.%s\n\n' "$YE" "${C_NAME[$CI]}" "$R"
	fi
	stamp_now
	run_shown vp_backup "$cp" "$STAMP" || {
		term_close "backup failed — nothing changed" "$RE"
		return
	}
	run_shown vp_edit_peer "$cp" "$pub" exp "$ND" || {
		term_close "$cp was not changed: it no longer has this peer as it was read" "$RE"
		return
	}
	if [[ -n $ND && $EX_JOB == off ]]; then
		printf '\n  %sNothing switches it off by itself yet: A sets up the hourly check (or run "toolbox vpn expire-run" yourself).%s\n' "$YE" "$R"
	fi
	if [[ -n $ND ]]; then term_close "$PL works until $ND" "$GR"; else term_close "$PL has no end date" "$GR"; fi
}

do_expire_job() { # A : the hourly check in the crontab of root, on or off
	need_loaded || return
	action_busy && return
	need_wg_local || return
	need_fx_off || return
	local f="$VP_DIR/.toolbox-expire.sh" p
	[[ -n ${_SC_LIB_LOADED:-} && -n ${_FILES_LIB_LOADED:-} ]] || {
		toast "needs lib/sched.sh and lib/files.sh from the toolbox" "$RE"
		return
	}
	command -v crontab >/dev/null 2>&1 || {
		toast "no crontab here: let your own scheduler run \"toolbox vpn expire-run --yes\" as root" "$YE"
		return
	}
	case $EX_JOB in on | off) ;; *)
		toast "needs root to look: S first" "$YE"
		return
		;;
	esac
	if [[ $EX_JOB == on ]]; then
		term_open "Expiry check off"
		confirm_yes "  Stop switching peers off when their end date is over? [y/N] " || {
			term_close "cancelled — the check stays on"
			return
		}
		run_shown vp_cron off || {
			term_close "the crontab was not changed" "$RE"
			return
		}
		wf_rm "$f"
		if ((RC == 0)); then term_close "the expiry check is off" "$GR"; else term_close "the line is gone; $f is still there" "$YE"; fi
		return
	fi
	term_open "Expiry check on"
	# Root will run this file: a folder that somebody else can write to would
	# let them decide what it does.
	if [[ ${EUID:-1} != 0 && -w $VP_DIR ]] || ! wf_may "$f"; then
		printf '  %sRoot would run a script from %s, and others can change what is in there.%s\n' "$RE" "$VP_DIR" "$R"
		[[ -n $WF_WHY ]] && printf '  %s\n' "$WF_WHY"
		cli_done 1
		term_close "not set up — the folder must belong to root alone" "$RE"
		return
	fi
	printf '  Every hour, as root, without this toolbox: a peer whose last day is over goes behind the\n'
	printf '  #~ marker in its config and leaves the running tunnel. Its keys are kept.\n\n'
	printf '  %sNever switched off: the last peer of a tunnel that is on, and a peer that carries an SSH\n  session at that moment. --check and %s say so.%s\n\n' "$DI" "$VP_DIR/.toolbox-expire.log" "$R"
	if as_root true; then
		p=$(vp_expire plan 2>&1)
		if [[ -n $p ]]; then
			printf '  %sThe first run would act on:%s\n' "$YE" "$R"
			while IFS= read -r p; do
				ctl_clean p "$p"
				printf '    %s\n' "$p"
			done <<<"$p"
			printf '\n'
		fi
	else
		cli_done 1
		term_close "no root rights — nothing changed" "$RE"
		return
	fi
	confirm_yes "  Set it up? [y/N] " || {
		term_close "cancelled — nothing changed"
		return
	}
	wf_new < <(vp_expire_script) || {
		term_close "nothing changed" "$RE"
		return
	}
	p=$TMPF
	wf_set "$p" "$f"
	if ((RC == 0)) && run_shown vp_cron on; then
		term_close "expired peers are switched off every hour" "$GR"
	else term_close "the check was not set up" "$RE"; fi
	rm -f -- "$p"
}

do_expire_run() { # the check once, now (toolbox vpn expire-run)
	need_loaded || return
	need_wg_local || return
	need_fx_off || return
	local p
	term_open "Expired peers"
	as_root true || {
		cli_done 1
		term_close "no root rights — nothing changed" "$RE"
		return
	}
	p=$(vp_expire plan 2>&1)
	if [[ -z $p ]]; then
		cli_done 0
		term_close "no peer is past its end date"
		return
	fi
	while IFS= read -r p; do
		ctl_clean p "$p"
		printf '  %s\n' "$p"
	done <<<"$p"
	printf '\n'
	confirm_yes "  Do it? [y/N] " || {
		term_close "cancelled — nothing changed"
		return
	}
	if run_shown vp_expire run; then term_close "done" "$GR"; else term_close "not everything worked — see the output" "$RE"; fi
}

do_reresolve() { # R : a peer whose server has a new address; without a selected peer the stale ones
	need_loaded || return
	action_busy && return
	need_fx_off || return
	local i k one=-1 a ip same done_n=0 bad=0
	local -a l=()
	[[ -n $WG ]] || {
		toast "wg is not installed (wireguard-tools)" "$RE"
		return
	}
	if [[ ${1:-} != all ]]; then
		case $SHEET in
		1) sel_gi && one=$GI ;;
		0 | 2) sel_tun || TI=-1 ;;
		*)
			not_here R "look up works on peers and tunnels"
			return
			;;
		esac
	else TI=-1; fi
	for ((i = 0; i < ${#P_BK[@]}; i++)); do
		[[ ${P_BK[$i]} == wg ]] && ((P_LIVE[i])) || continue
		if ((one >= 0)); then
			((i == one)) || continue
		else
			((TI < 0 || P_TUN[i] == TI)) || continue
			# wireguard-tools' own re-resolve script takes the same 135 seconds.
			[[ ${P_HS[$i]} =~ ^[1-9] ]] && ((NOW - P_HS[i] <= 135)) && continue
		fi
		cfg_host "$i" && l+=("$i")
	done
	if ((${#l[@]} == 0)); then
		if ((one >= 0)); then
			toast "no running WireGuard peer with a host name as endpoint in its config" "$YE"
			((CLI_ON)) && cli_bad "no running peer with a host name as endpoint in its config"
		else
			cli_same "every peer with a host name has a recent handshake"
		fi
		return
	fi
	term_open "Look endpoints up again"
	for i in "${l[@]}"; do
		cfg_host "$i"
		peer_label "$i"
		peer_code "$i"
		a=${P_EP[$i]%:*} a=${a#[} a=${a%]}
		ctl_clean a "$a"
		printf '  %s%s%s on %s: handshake %s\n  uses      %s\n  config    %s\n' "$B" "$PL" "$R" "${T_NAME[${P_TUN[$i]}]}" "$PS" "${a:-nothing}" "$CFH:$CFP"
		if ! nt_resolve "$CFH"; then
			printf '  %sthe name has no address now%s\n\n' "$RE" "$R"
			bad=1
			continue
		fi
		same=0
		for k in $NT_RES; do [[ $k == "$a" ]] && same=1; done
		ip=${NT_RES%% *}
		if [[ ! $ip =~ ^[0-9A-Fa-f.:]+$ ]]; then
			bad=1
			continue
		fi
		printf '  now       %s\n' "$NT_RES"
		if ((same)); then
			printf '  %sthe address is still right: the other side or the way to it is the problem%s\n\n' "$DI" "$R"
			cli_done 0
			continue
		fi
		if ssh_via_peer "$i"; then
			typed_ok "$PL" "This SSH session $SVP through this peer: a wrong address cuts it." || {
				bad=1
				continue
			}
		else
			confirm_yes "  Use $ip for $PL? [y/N] " || continue
		fi
		[[ $ip == *:* ]] && ip="[$ip]"
		if wg_shown "$WG" set "${T_IF[${P_TUN[$i]}]}" peer "${P_PUB[$i]}" endpoint "$ip:$CFP"; then done_n=$((done_n + 1)); else bad=1; fi
		printf '\n'
	done
	((bad)) && cli_done 1
	if ((done_n)); then
		term_close "$done_n endpoint(s) changed — a handshake follows with the next packet" "$GR"
	elif ((bad)); then
		term_close "nothing changed" "$RE"
	else term_close "nothing to change"; fi
}

# --- Leak test ------------------------------------------------------------------
route_dev() { # address -> RD, the interface that packets to it take ("" = no route)
	RD=""
	case $VP_OS in
	linux) RD=$(ip route get "$1" 2>/dev/null) ;;
	macos) if [[ $1 == *:* ]]; then RD=$(route -n get -inet6 "$1" 2>/dev/null); else RD=$(route -n get "$1" 2>/dev/null); fi ;;
	esac
	case $RD in
	*" dev "*) RD=${RD#* dev } RD=${RD%%[[:space:]]*} ;;
	*interface:*) RD=${RD#*interface: } RD=${RD%%[[:space:]]*} ;;
	*) RD="" ;;
	esac
}

dns_list() { # -> DNS_L, "address where" per name server in use ; where = a link, or the file
	local l d a x only=""
	DNS_L=()
	if [[ $VP_OS == macos ]]; then
		while read -r _ _ _ a; do DNS_L+=("$a scutil"); done < <(scutil --dns 2>/dev/null | awk '/^resolver #2/ { exit } /nameserver\[/')
		return 0
	fi
	while read -r l a _; do
		[[ $l == nameserver && -n $a ]] && DNS_L+=("$a /etc/resolv.conf")
	done < <(cat /etc/resolv.conf 2>/dev/null)
	[[ " ${DNS_L[*]:-} " == *" 127.0.0.53 "* ]] && command -v resolvectl >/dev/null 2>&1 || return 0
	# systemd-resolved: a link with the domain "~." answers for everything.
	while IFS= read -r l; do
		[[ $l == *"("*"):"*"~."* ]] && d=${l#*(} && only+=" ${d%%)*} "
	done < <(resolvectl domain 2>/dev/null)
	DNS_L=()
	while IFS= read -r l; do
		d=global x=${l#*:}
		[[ $l == *"("*"):"* ]] && d=${l#*(} d=${d%%)*}
		[[ -z $only || $only == *" $d "* ]] || continue
		for a in $x; do DNS_L+=("${a%%#*} $d"); done
	done < <(resolvectl dns 2>/dev/null)
}

leak_row() { # code label text
	local c=$DI w
	case $1 in g) c=$GR ;; y) c=$YE LK_W=1 ;; r) c=$RE LK_BAD=1 ;; esac
	ctl_clean w "$3"
	printf '  %s●%s %-11s %s\n' "$c" "$R" "$2" "$w"
}

do_leak() { # T : where traffic, name lookups and IPv6 leave, and the address the internet sees
	need_loaded || return
	action_busy && return
	need_fx_off || return
	[[ $VP_OS == linux || $VP_OS == macos ]] || {
		toast "the leak test reads the routes of Linux and macOS" "$YE"
		return
	}
	local url=${VPN_IP_URL:-https://api.ipify.org} host k a d dev4 dev6 full=-1 want="" seen="" ep LK_BAD=0 LK_W=0
	host=${url#*://} host=${host%%/*}
	term_open "Leak test"
	# A route lookup sends nothing: any public address does.
	route_dev 1.1.1.1
	dev4=$RD
	route_dev 2606:4700:4700::1111
	dev6=$RD
	for ((k = 0; k < ${#T_NAME[@]}; k++)); do
		((T_UP[k])) || continue
		d=${T_IF[$k]}
		[[ ${T_BK[$k]} == ts && $VP_OS == linux ]] && d=tailscale0
		if [[ -n $dev4 && $dev4 == "$d" ]]; then full=$k; fi
		# A config that wants everything, while the routes say something else.
		[[ ${T_BK[$k]} == wg ]] && for ((a = 0; a < ${#P_BK[@]}; a++)); do
			[[ ${P_TUN[$a]} == "$k" && ",${P_ALLOW[$a]}," == *",0.0.0.0/0,"* ]] && ((P_LIVE[a])) && want=$k ep=${P_EP[$a]}
		done
		[[ ${T_BK[$k]} == ts ]] && for ((a = 0; a < ${#P_BK[@]}; a++)); do
			[[ ${P_TUN[$a]} == "$k" && ${P_EXIT[$a]} == 1 ]] && want=$k ep=""
		done
	done
	if ((full >= 0)); then
		leak_row g traffic "IPv4 leaves through ${T_NAME[$full]} ($dev4)"
	elif [[ -n $want ]]; then
		leak_row r traffic "${T_NAME[$want]} should take all traffic, but IPv4 leaves through ${dev4:-nothing}"
	else
		leak_row d traffic "no tunnel takes all traffic: it leaves through ${dev4:-nothing}, as a split tunnel does"
	fi
	if [[ -z $dev6 ]]; then
		leak_row d ipv6 "no way out"
	elif ((full >= 0)) && [[ $dev6 != "$dev4" ]]; then
		leak_row r ipv6 "IPv6 leaves through $dev6, beside the tunnel"
	else leak_row d ipv6 "leaves through $dev6"; fi
	dns_list
	((${#DNS_L[@]})) || leak_row y dns "no name server found"
	for k in "${DNS_L[@]+"${DNS_L[@]}"}"; do
		a=${k%% *} d=${k#* }
		case $a in
		127.* | ::1) leak_row y dns "$a ($d): a resolver on this machine; where it asks is not visible from here" && continue ;;
		esac
		route_dev "$a"
		if ((full < 0)); then
			leak_row d dns "$a ($d), through ${RD:-nothing}"
		elif [[ $RD == "$dev4" ]]; then
			leak_row g dns "$a ($d), through the tunnel"
		else leak_row r dns "$a ($d) is asked through ${RD:-nothing}, beside the tunnel"; fi
	done
	printf '\n  %sThe address that the internet sees has to be asked for: %s answers with it, and so learns it.%s\n' "$DI" "$host" "$R"
	k=""
	if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
		leak_row d address "not asked: neither curl nor wget is installed"
	elif ((VP_LEAK_OK)) || GATE_READ=1 confirm_yes "  Ask $host once? [y/N] "; then
		VP_LEAK_OK=1
		act_log 0 "ask $host for the public address"
		if command -v curl >/dev/null 2>&1; then
			seen=$(curl -fsS -4 -m 10 --max-filesize 1000 -- "$url" 2>/dev/null)
		else seen=$(wget -q -T 10 -O - -- "$url" 2>/dev/null | head -c 1000); fi
		seen=${seen//[[:space:]]/}
		ep=${ep:-} ep=${ep%:*}
		printf '\n'
		if ! nt_ip4 "$seen" && ! nt_ip6 "$seen"; then
			leak_row y address "no usable answer from $host"
		elif ((full < 0)); then
			leak_row d address "$seen (your own, without a tunnel for all traffic)"
		elif [[ -n $ep && $ep == "$seen" ]]; then
			leak_row g address "$seen, the server of ${T_NAME[$full]}"
		elif [[ -n $ep ]]; then
			leak_row y address "$seen; the server is $ep. It may leave under another address: compare it with the one you have without the tunnel"
		else leak_row g address "$seen, as the exit node shows it"; fi
	else leak_row d address "not asked"; fi
	cli_done "$LK_BAD"
	if ((LK_BAD)); then
		term_close "something goes around the tunnel" "$RE"
	elif ((LK_W)); then
		term_close "no leak found, but not everything could be judged" "$YE"
	elif ((full < 0)); then
		term_close "no tunnel takes all traffic here"
	else term_close "no leak found" "$GR"; fi
}

# --- New tunnel -----------------------------------------------------------------
vp_nets() { # "net where" per IPv4 network this machine has a route or a config for
	local k x
	case $VP_OS in
	linux) ip -4 route show table all 2>/dev/null | awk '{
		i = ($1 ~ /^[a-z]+$/ && $1 != "default") ? 2 : 1
		if ($i !~ /^[0-9]/) next
		d = "a route"; for (j = i; j < NF; j++) if ($j == "dev") d = $(j + 1)
		print $i (index($i, "/") ? "" : "/32"), d }' ;;
	macos) netstat -rn -f inet 2>/dev/null | awk '$1 ~ /^[0-9]/ {
		n = $1; p = ""; if (i = index(n, "/")) { p = substr(n, i + 1); n = substr(n, 1, i - 1) }
		c = split(n, a, "."); if (p == "") p = c * 8
		for (; c < 4; c++) n = n ".0"
		print n "/" p, $4 }' ;;
	esac
	for ((k = 0; k < ${#C_NAME[@]}; k++)); do
		for x in ${C_ADDR[$k]//,/ }; do printf '%s %s\n' "$x" "${C_NAME[$k]}.conf"; done
	done
	return 0
}

net_clash() { # address/prefix, nets of vp_nets -> CLASH ("" = free)
	local n d
	CLASH=""
	while read -r n d; do
		[[ $n == */* && $n != */0 ]] || continue
		if nt_in_net "$1" "$n" || nt_in_net "$n" "$1"; then
			CLASH="$n ($d)"
			return 0
		fi
	done <<<"$2"
	return 1
}

ok_range() { # a.b.c.d/p -> RNET (its network) ; 1 + RWHY
	local a=${1%/*} p=${1#*/} x n
	RWHY="write it as 10.8.0.1/24: this machine's address and the size of the network"
	[[ $1 == */* && $p =~ ^[0-9]{1,2}$ ]] && nt_ip4 "$a" || return 1
	p=$((10#$p)) x=$I4
	RWHY="the network must be between /16 and /29"
	((p >= 16 && p <= 29)) || return 1
	n=$(((x >> (32 - p)) << (32 - p)))
	RWHY="$a is the first or last address of the network, which no machine can have"
	((x != n && x != (n | ((1 << (32 - p)) - 1)))) || return 1
	RWHY="only private ranges: 10.0.0.0/8, 172.16.0.0/12 or 192.168.0.0/16"
	nt_in_net "$1" 10.0.0.0/8 || nt_in_net "$1" 172.16.0.0/12 || nt_in_net "$1" 192.168.0.0/16 || return 1
	int_ip4 "$n"
	RNET="$IP4/$p"
}

nat_lines() { # net interface -> the PostUp / PostDown lines ; %i is the tunnel (wg-quick)
	local f r a t
	# Only when it is off: in a container it can be on and not writable.
	printf 'PostUp = [ "$(cat /proc/sys/net/ipv4/ip_forward)" = 1 ] || sysctl -q -w net.ipv4.ip_forward=1\n'
	if [[ $NAT_BY == iptables ]]; then
		for f in Up:A:I Down:D:D; do
			r=${f%%:*} a=${f#*:}
			printf 'Post%s = iptables -t nat -%s POSTROUTING -s %s -o %s -j MASQUERADE\n' "$r" "${a%:*}" "$1" "$2"
			printf 'Post%s = iptables -%s FORWARD -i %%i -j ACCEPT; iptables -%s FORWARD -o %%i -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT\n' "$r" "${a#*:}" "${a#*:}"
		done
	else
		t="toolbox_${3//[!A-Za-z0-9]/_}"
		printf 'PostUp = nft add table ip %s; nft add chain ip %s post { type nat hook postrouting priority 100 \\; }; nft add rule ip %s post ip saddr %s oifname "%s" masquerade\n' "$t" "$t" "$t" "$1" "$2"
		printf 'PostDown = nft delete table ip %s\n' "$t"
	fi
}

do_new_tunnel() { # N : a server config with a new key pair, NAT lines, and its port through the firewall tool
	need_loaded || return
	action_busy && return
	need_wg_local || return
	need_fx_off || return
	[[ -n $WGQ ]] || {
		toast "wg-quick is not installed (wireguard-tools)" "$RE"
		return
	}
	case $CONF_ST in ok | none) ;; *)
		toast "$VP_DIR cannot be read: S first, or an address range in use would be missed" "$YE"
		return
		;;
	esac
	((${NT_SSH_IN:-0})) && un_waits && return
	local name a="" nets k net port=51820 nat="" NAT_BY="" f ssh=${NT_SSH_FROM:-} used=" " boot=0
	term_open "New tunnel"
	printf '  %sA WireGuard server: other machines connect to it. To use somebody else'"'"'s server, put their config into %s instead.%s\n\n' "$DI" "$VP_DIR" "$R"
	for ((k = 0; k < 10; k++)); do find_tun "wg$k" || break; done
	ask name "  Name (also the interface, up to 15 letters, digits, _ . - ): " "wg$k"
	[[ $name =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]{0,14}$ ]] || {
		term_close "cancelled — not a usable name" "$YE"
		return
	}
	f="$VP_DIR/$name.conf"
	if find_tun "$name" || as_root test -e "$f" || { [[ $VP_OS == linux ]] && ip link show dev "$name" >/dev/null 2>&1; }; then
		term_close "cancelled — $name is there already" "$YE"
		return
	fi
	nets=$(vp_nets)
	for k in 10.8.0 10.9.0 10.66.66 10.73.0 10.99.0 172.27.0 192.168.66; do
		net_clash "$k.0/24" "$nets" || { [[ -n $ssh ]] && nt_in_net "$ssh" "$k.0/24"; } || { a="$k.1/24" && break; }
	done
	ask a "  Address and network of the tunnel: " "$a"
	if ! ok_range "$a"; then
		term_close "cancelled — $RWHY" "$YE"
		return
	fi
	net=$RNET
	if net_clash "$net" "$nets"; then
		printf '  %s%s overlaps %s: those machines would no longer be reachable, or the tunnel would not work.%s\n' "$RE" "$net" "$CLASH" "$R"
		term_close "cancelled — choose another range" "$RE"
		return
	fi
	if [[ -n $ssh ]] && nt_in_net "$ssh" "$net"; then
		printf '  %sYour SSH session comes from %s, inside %s: the tunnel would cut it.%s\n' "$RE" "$ssh" "$net" "$R"
		term_close "cancelled — choose another range" "$RE"
		return
	fi
	for ((k = 0; k < ${#T_PORT[@]}; k++)); do used+="${T_PORT[$k]} "; done
	[[ $VP_OS == linux ]] && used+="$(ss -Hlun 2>/dev/null | awk '{ sub(/.*:/, "", $4); printf "%s ", $4 }')"
	while [[ $used == *" $port "* ]]; do port=$((port + 1)); done
	ask port "  UDP port it listens on: " "$port"
	[[ $port =~ ^[1-9][0-9]{0,4}$ ]] && ((port <= 65535)) && [[ $used != *" $port "* ]] || {
		term_close "cancelled — $port is not a free port" "$YE"
		return
	}
	if [[ $VP_OS == linux ]]; then
		route_dev 1.1.1.1
		if command -v iptables >/dev/null 2>&1; then NAT_BY=iptables; elif command -v nft >/dev/null 2>&1; then NAT_BY=nft; fi
		if [[ -z $RD || -z $NAT_BY ]]; then
			printf '  %sPeers will reach this machine only: %s.%s\n' "$DI" "$([[ -z $RD ]] && echo "it has no way to the internet" || echo "neither iptables nor nft is here")" "$R"
		elif confirm_extra "  May peers reach the internet and your networks through this machine (NAT over $RD)? [y/N] "; then
			nat=$RD
		fi
	fi
	vp_td || {
		term_close "cannot create a temp folder" "$RE"
		return
	}
	{
		printf 'Address = %s\nListenPort = %s\n' "$a" "$port"
		[[ -n $nat ]] && nat_lines "$net" "$nat" "$name"
	} >"$VP_TD/body"
	printf '\n  %s%s%s\n\n    [Interface]\n    PrivateKey = (made now, never shown)\n' "$B" "$f" "$R"
	while IFS= read -r k; do printf '    %s\n' "$k"; done <"$VP_TD/body"
	printf '\n'
	[[ -n $nat ]] && printf '  %sWhile the tunnel is up this machine forwards packets (ip_forward stays on afterwards) and hides the peers behind its own address on %s.%s\n' "$YE" "$nat" "$R"
	printf '  Port %s/udp must be open in the firewall; that is the next question.\n\n' "$port"
	confirm_yes "  Write it? [y/N] " || {
		vp_td_rm
		term_close "cancelled — nothing written"
		return
	}
	(umask 077 && "$WG" genkey >"$VP_TD/key") || {
		vp_td_rm
		term_close "wg could not make a key" "$RE"
		return
	}
	run_shown vp_new_conf "$f" "$VP_TD/key" "$VP_TD/body"
	k=$RC
	vp_td_rm
	((k == 0)) || {
		term_close "$f was not written" "$RE"
		return
	}
	if [[ -r $TUI_ROOT/tools/firewall/tool.conf ]] && confirm_extra "  Open $port/udp now, with the firewall tool? It shows its own steps. [y/N] "; then
		run_tty bash "$TUI_ROOT/cli.sh" firewall allow "$port/udp"
	fi
	if [[ $VP_OS == linux && $VP_DIR == /etc/wireguard ]] && command -v systemctl >/dev/null 2>&1 &&
		confirm_extra "  Bring it up at every start of the machine (wg-quick@$name)? [y/N] "; then
		run_shown as_root systemctl enable "wg-quick@$name" && boot=1
	fi
	if ! confirm_extra "  Bring $name up now? [y/N] "; then
		term_close "$name is written; t brings it up, i adds a peer" "$GR"
		return
	fi
	if ((${NT_SSH_IN:-0})) && [[ -z $GATE ]]; then
		rm -f -- "$UN_DIR"/rollback-*.sh "$UN_DIR"/rollback-*.at # of timers that are over (un_waits above)
		stamp_now
		shq "$WGQ"
		k=$SQ
		shq "$f"
		un_arm "$k down $SQ" "$STAMP" || {
			term_close "$name is written, not up: the undo timer could not be started" "$YE"
			return
		}
	fi
	if ((boot)); then run_shown as_root systemctl start "wg-quick@$name"; else run_shown as_root "$WGQ" up "$f"; fi
	if ((RC)); then
		((UN_ON)) && un_disarm
		term_close "$name is written, but did not come up — see the output" "$RE"
	elif ((UN_ON)); then
		un_keep "$name is up" && toast "$name is up — i adds its first peer" "$GR"
	else term_close "$name is up — i adds its first peer" "$GR"; fi
}

do_revoke() { # d on an OpenVPN client : its certificate, through easy-rsa
	local i=$1 ti=${P_TUN[$1]} cn=${P_NAME[$1]} conf crl dir srv pki er a
	IFS='|' read -r conf crl dir srv <<<"${T_NOTE[$ti]}"
	need_fx_off || return
	((P_OFF[i])) && {
		toast "$cn is revoked already" "$DI"
		return
	}
	[[ $cn =~ ^[A-Za-z0-9_][A-Za-z0-9_.@-]*$ ]] || {
		toast "this name has characters that easy-rsa commands cannot take" "$YE"
		return
	}
	[[ -n $dir ]] || {
		toast "no easy-rsa folder found (VPN_EASYRSA=FOLDER): revoke it where the certificates are made" "$YE"
		return
	}
	[[ -n $crl ]] || {
		toast "the server has no crl-verify line: revoking would change nothing. Add it first" "$RE"
		return
	}
	pki=$dir/pki er=""
	for a in "$dir/easyrsa" /usr/share/easy-rsa/easyrsa /usr/local/share/easy-rsa/easyrsa; do
		as_root test -x "$a" && er=$a && break
	done
	[[ -n $er ]] || er=$(command -v easyrsa 2>/dev/null)
	term_open "Revoke — $cn"
	if [[ -z $er ]]; then
		term_close "the easyrsa program was not found" "$RE"
		return
	fi
	# A server certificate by mistake would end the whole VPN.
	if [[ $cn == "$srv" ]] || as_root grep -q "TLS Web Server Authentication" "$pki/issued/$cn.crt" 2>/dev/null; then
		cli_done 1
		term_close "refused — $cn is a server certificate" "$RE"
		return
	fi
	printf '  certificate  %s, ends %s\n  server       %s (%s)\n  list         %s\n\n' "$cn" "${P_EXP[$i]:-?}" "${T_NAME[$ti]}" "$conf" "$crl"
	printf '  %sThis cannot be taken back: %s needs a new certificate to connect again.%s\n' "$RE" "$cn" "$R"
	((P_ON[i] == 1)) && printf '  %sIt is connected now and stays so until it renews its keys (within the hour) or the server restarts.%s\n' "$YE" "$R"
	typed_ok "$cn" "easy-rsa may ask for the password of the CA." || {
		term_close "cancelled — $cn can still connect"
		return
	}
	printf '\n'
	for a in "revoke $cn" gen-crl; do
		# On the real terminal: a CA password is asked there.
		printf '  %s$ %seasyrsa --batch %s%s\n\n' "$DI" "${SUDO:+sudo }" "$a" "$R"
		if [[ -n $GATE ]]; then
			gate "easyrsa $a"
			continue
		fi
		# shellcheck disable=SC2086 # two words; the name was checked above
		as_root sh -c 'cd "$1" && e=$2 && p=$3 && shift 3 && EASYRSA_PKI=$p exec "$e" --batch "$@"' sh "$dir" "$er" "$pki" $a
		RC=$?
		act_log "$RC" "easyrsa --batch $a"
		cli_done "$RC"
		((RC == 0)) || {
			if [[ $a == gen-crl ]]; then
				term_close "$cn is revoked, but NO NEW LIST was made: it can still connect" "$RE"
			else term_close "easy-rsa could not revoke $cn" "$RE"; fi
			return
		}
	done
	if ! as_root test "$pki/crl.pem" -ef "$crl"; then
		# The server reads its own copy. Its user must be able to read it: no secret in there.
		run_shown as_root install -m 644 "$pki/crl.pem" "$crl" || {
			term_close "$cn is revoked, but the server still uses the old list: copy $pki/crl.pem to $crl" "$RE"
			return
		}
	fi
	term_close "$cn is revoked; the server uses the new list from the next connection on" "$GR"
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

vp_qr() { # client config : as a QR code on a screen of its own ; 1 = not shown
	local n _k
	# Counted first: a code that scrolls cannot be scanned. Nothing of it is kept.
	n=$(qrencode -t ansiutf8 -m 2 <"$1" 2>/dev/null | awk 'END { print NR }')
	while :; do
		if ((${n:-0} == 0)); then
			printf '  %sqrencode could not make a code of it.%s\n' "$YE" "$R"
			return 1
		fi
		((n + 2 <= ROWS && n * 2 + 1 <= COLS)) && break
		GATE_READ=1 confirm_yes "  The code needs $((n * 2 + 1)) x $((n + 2)) cells, the window has $COLS x $ROWS. Make it larger, then: try again? [y/N] " || return 1
		refresh_size
	done
	# run_tty hands over the whole screen and draws ours again afterwards.
	run_tty vp_qr_draw "$1"
}

vp_qr_draw() { # client config
	local _k
	printf '\e[2J\e[3J\e[H'
	qrencode -t ansiutf8 -m 2 <"$1"
	printf '\e[0m  Scan it with the WireGuard app. Enter clears it.'
	read -rs _k
	printf '\e[0m\e[2J\e[3J\e[H'
	return 0
}

do_new_peer() { # i : a key pair, a [Peer] in the config, the client config shown once
	need_loaded || return
	action_busy && return
	need_wg_local || return
	sel_conf || return
	need_fx_off || return
	local ci=$CI cp=$CP ti=${C_TI[$CI]} name a ep allow dns spub pub k f last="" txt=1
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
	if [[ -n $TODAYC ]] && ((! C_SAVE[ci])); then
		ask last "  Last day, for a guest (YYYY-MM-DD or a number of days, empty = no end): "
		if [[ -n $last ]]; then
			read_date "$last" && { [[ -z $ND ]] || { days_to "$ND" && ((DLEFT >= 0)); }; } || {
				term_close "new peer cancelled — $last is not a day to come" "$YE"
				return
			}
			last=$ND
		fi
	fi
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
	run_shown vp_append_peer "$cp" "$name" "$pub" "$VP_TD/psk" "$a/32" "$TODAY" "$last" || {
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
	if ! command -v qrencode >/dev/null 2>&1; then
		printf '  %s(qrencode is not installed: with it a phone could scan the config)%s\n' "$DI" "$R"
	elif confirm_yes "  Show it as a QR code? Whoever photographs the screen has the key. [y/N] "; then
		vp_qr "$f" && { confirm_yes "  Print it as text too? [y/N] " || txt=0; }
	fi
	# Printed, not paged: the viewer keeps a copy of what it shows.
	if ((txt)); then
		printf '\n'
		while IFS= read -r a; do printf '    %s\n' "$a"; done <"$f"
		printf '\n'
	fi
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
	case ${P_BK[$i]} in
	ov)
		do_revoke "$i"
		return
		;;
	ip)
		toast "strongSwan is read only here" "$YE"
		return
		;;
	esac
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
	KEY:N) do_new_tunnel ;;
	KEY:X) do_expiry ;;
	KEY:A) do_expire_job ;;
	KEY:R) do_reresolve ;;
	KEY:T) do_leak ;;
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
cli_peer() { # [tunnel/]name or public key : select that peer -> GI ; 1 (said) when there is none, or several
	local i n=0
	GI=-1
	SHEET=1
	build_list
	for ((i = 0; i < ${#P_BK[@]}; i++)); do
		peer_label "$i"
		[[ $1 == "$PL" || $1 == "${P_PUB[$i]}" || $1 == "${T_NAME[${P_TUN[$i]}]}/$PL" ]] && GI=$i n=$((n + 1))
	done
	if ((n > 1)); then
		cli_bad "$n peers are named \"$1\": write TUNNEL/NAME or the public key"
	elif ((n == 0)) || ! cli_sel "$GI"; then
		cli_bad "no peer named \"$1\" (see --list)"
	else return 0; fi
	return 1
}

cli_verb() { # action [name] [date] : (act_cli, lib/tui.sh)
	local v=$1 n=${2:-} i gi=-1
	nt_ssh_session
	scan_apply <<EOF
$(scan_job)
EOF
	LOADED=1
	case $v in
	peer-on | peer-off)
		cli_peer "$n" || return 0
		i=$GI
		if [[ ${P_BK[$i]} == wg && $v == peer-on ]] && ((! P_OFF[i])); then
			cli_same "$n is already on"
		elif [[ $v == peer-off ]] && ((P_OFF[i] && ! P_LIVE[i])); then
			cli_same "$n is already off"
		elif [[ $v == peer-on ]] && ((P_LIVE[i])); then
			cli_bad "$n is still in the running tunnel: peer-off first"
		else do_peer_toggle; fi
		;;
	expire) cli_peer "$n" && do_expiry "$3" ;;
	expire-run) do_expire_run ;;
	auto-on | auto-off)
		if [[ $v == "auto-$EX_JOB" ]]; then cli_same "the expiry check is already $EX_JOB"; else do_expire_job; fi
		;;
	lookup) if [[ -z $n ]]; then do_reresolve all; else cli_peer "$n" && do_reresolve; fi ;;
	leak-test) do_leak ;;
	revoke)
		cli_peer "$n" || return 0
		if [[ ${P_BK[$GI]} == ov ]]; then do_remove_peer; else cli_bad "$n is not an OpenVPN client"; fi
		;;
	esac
	case $v in up | down) ;; *) return 0 ;; esac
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
	stale=$HS_STALE
	if [[ -z $WG && -z $TS && ${#T_NAME[@]} == 0 ]]; then
		ck_add unknown - "neither WireGuard, Tailscale, OpenVPN nor strongSwan found"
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
		elif [[ ${T_BK[$i]} == ip ]]; then
			ck_add ok "$n" "no session" # strongSwan starts many only when somebody needs them
		else
			ck_add ok "$n" "down, not set to start" # nobody asked for it
		fi
	done
	for ((i = 0; i < ${#P_BK[@]}; i++)); do
		peer_label "$i"
		if [[ ${P_BK[$i]} == wg ]]; then
			if ((P_OFF[i])); then
				if ((P_LIVE[i])); then
					ck_add crit "$PL" "switched off in the config, but still in the running tunnel (${T_NAME[${P_TUN[$i]}]})"
				elif ((${#CK_ONLY[@]})); then ck_add ok "$PL" "switched off"; fi
				continue
			elif peer_due "$i"; then
				if ((DLEFT < 0)); then
					ck_add crit "$PL" "its end date ${P_EXP[$i]} is over and it is still on (${T_NAME[${P_TUN[$i]}]})"
				elif [[ $EX_JOB == off ]]; then
					ck_add warn "$PL" "ends on ${P_EXP[$i]}, but nothing switches it off (key A)"
				else
					ck_add warn "$PL" "ends on ${P_EXP[$i]}"
				fi
			fi
		elif [[ ${P_BK[$i]} == ov ]]; then
			((P_OFF[i] && P_ON[i] == 1)) && ck_add crit "$PL" "revoked, but still connected"
			continue
		elif [[ ${P_BK[$i]} == ip ]]; then
			continue
		else # a tailnet node; one that is switched off is nobody's fault
			if peer_due "$i" && ((DLEFT >= 0)); then
				ck_add warn "$PL" "its tailnet key expires on ${P_EXP[$i]}"
			elif ((${#CK_ONLY[@]})); then
				if ((P_ON[i] == 1)); then ck_add ok "$PL" online; else ck_add crit "$PL" offline; fi
			fi
			continue
		fi
		# Only a peer with a keepalive must have shaken hands lately; others go
		# quiet whenever nobody sends anything. One asked for by name is judged.
		((P_LIVE[i])) && { [[ ${P_KA[$i]} =~ ^[1-9][0-9]*$ ]] || ((${#CK_ONLY[@]})); } || continue
		if [[ ! ${P_HS[$i]} =~ ^[1-9][0-9]*$ ]]; then
			ck_add warn "$PL" "no handshake yet (${T_NAME[${P_TUN[$i]}]})"
		elif ((NOW - P_HS[i] > stale * 60)); then
			ck_add warn "$PL" "last handshake $(((NOW - P_HS[i]) / 60)) minutes ago (${T_NAME[${P_TUN[$i]}]})"
		else
			ck_add ok "$PL" "handshake recent"
		fi
	done
	for ((i = 0; i < ${#W_HP[@]}; i++)); do
		if ((W_PUB[i])); then ck_add warn "funnel ${W_HP[$i]}" "public on the internet: ${W_PATH[$i]} goes to ${W_TO[$i]}"; fi
	done
	for n in $TS_ADV; do
		[[ " $TS_APP " == *" $n "* ]] || ck_add warn "route $n" "offered to the tailnet but not approved there"
	done
	if [[ -n $TS_KEYX ]] && days_to "${TS_KEYX%%T*}" && ((DLEFT <= EX_WARN)); then
		n=warn
		((DLEFT < 0)) && n=crit
		ck_add "$n" "tailscale key" "this machine leaves the tailnet on ${TS_KEYX%%T*}"
	fi
	if [[ -n $CRL_LEFT ]] && ((CRL_LEFT <= EX_WARN)); then
		n=warn
		((CRL_LEFT < 0)) && n=crit
		ck_add "$n" "openvpn revocation list" "good for $CRL_LEFT days; after that every client is turned away"
	fi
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
		kind_of "${T_BK[$i]}"
		b=$KIND
		js_row name "${T_NAME[$i]}" backend "$b" state "$TSX" up? "$((T_UP[i] ? 1 : 0))" port# "${T_PORT[$i]}" \
			peers# "${T_NPEER[$i]}" addresses "${T_ADDR[$i]}"
	done
	js_table peers
	for ((i = 0; i < ${#P_BK[@]}; i++)); do
		peer_code "$i"
		peer_label "$i"
		js_row name "$PL" tunnel "${T_NAME[${P_TUN[$i]}]}" status "$PS" endpoint "${P_EP[$i]}" allowed "${P_ALLOW[$i]}" \
			off? "${P_OFF[$i]}" ends "${P_EXP[$i]}" key_since "${P_SINCE[$i]}" bytes_7_days# "${P_WEEK[$i]}" routes "${P_ROUTE[$i]}"
	done
	js_table served
	for ((i = 0; i < ${#W_HP[@]}; i++)); do
		js_row host "${W_HP[$i]}" public? "${W_PUB[$i]}" path "${W_PATH[$i]}" target "${W_TO[$i]}"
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
		kind_of "${T_BK[$i]}"
		t=$KIND
		printf '  %-20s %-9s %-10s %-6s %-5s %s\n' "${T_NAME[$i]}" "$t" "$TSX" "${T_PORT[$i]:--}" "${T_NPEER[$i]}" "${T_ADDR[$i]:--}"
	done

	printf '\n  PEERS (%s)\n' "${#P_BK[@]}"
	printf '  %-24s %-14s %-10s %-10s %-24s %s\n' NAME TUNNEL STATUS ENDS ENDPOINT ALLOWED
	for ((i = 0; i < ${#P_BK[@]}; i++)); do
		peer_code "$i"
		peer_label "$i"
		hs=$PS
		[[ $SC == g && ${P_BK[$i]} == wg ]] && hs="$PS ago"
		printf '  %-24s %-14s %-10s %-10s %-24s %s\n' "$PL" "${T_NAME[${P_TUN[$i]}]}" "$hs" "${P_EXP[$i]:--}" "${P_EP[$i]:--}" "${P_ALLOW[$i]:--}"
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
