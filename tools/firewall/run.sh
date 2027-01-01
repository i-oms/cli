#!/usr/bin/env bash
# ============================================================================
#  FIREWALL MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  ufw, firewalld, nftables, iptables, the macOS and the Windows firewall.
#  Sheets 01 status  02 rules  03 exposure (listening × rules)  04 presets
#  Keys   ↑↓ / j k  move     ←→ / Tab / h l  switch sheet     1–4  a sheet
#         Enter  set (status) · view (rules) · allow/deny (exposure) · apply
#         i add a rule (presets: new preset)  e edit  d delete  t on/off
#         v raw rules  L the log  B back up  U restore a backup
#         X switch backend  S rescan as root  p every rule (not just inbound)
#         K / J move a rule up / down where the order decides
#         r refresh  / find  ? help  s settings
#         q quit (toolbox: q / b back, Q / Ctrl-C quit all)
#  Safety over SSH a change that would cut your session needs the port typed
#         back; risky changes roll back on their own unless you keep them
#  Flags  -l / --list   plain tables (also without a TTY); --list --json: JSON
#         --check [NAME]  problems, exit 0-3 (docs/guide.md)  -h / --help  this
#  Env    FW_BACKEND=ufw|firewalld|nft|iptables|macos|netsh  FW_ROLLBACK=60
#  Needs  root (Linux, macOS) or an elevated Git Bash; lib/ports.sh: exposure
#  Config settings.conf, presets.conf, backups/, state/ next to this script
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Firewall Manager needs bash."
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
PRESETS_FILE=${FW_PRESETS:-"${SCRIPT_DIR}/presets.conf"}
BACKUP_DIR=${FW_BACKUPS:-"${SCRIPT_DIR}/backups"}
STATE_DIR=${FW_STATE:-"${SCRIPT_DIR}/state"}

# Shared TUI runtime, the socket parser (exposure) and the network helpers
# (Windows elevation), all resolved from this script. --list needs none.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
PT_LIB="${SCRIPT_DIR}/../../lib/ports.sh"
NT_LIB="${SCRIPT_DIR}/../../lib/net.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"
CK_LIB="${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/check.sh
[[ -r $CK_LIB ]] && . "$CK_LIB"
# shellcheck source=../../lib/ports.sh
[[ -r $PT_LIB ]] && . "$PT_LIB"
# shellcheck source=../../lib/undo.sh
[[ -r ${NT_LIB%/*}/undo.sh ]] && . "${NT_LIB%/*}/undo.sh"
# shellcheck source=../../lib/net.sh
[[ -r $NT_LIB ]] && . "$NT_LIB"

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

# --- State ------------------------------------------------------------------
SHEETS=4 # 0 status  1 rules  2 exposure  3 presets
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
TUI_NAME="Firewall Manager"
SUBTITLE="rules, exposure, presets, lockout guard"
SHEET_FULL=(STATUS RULES EXPOSURE PRESETS)
SHEET_ABBR=(STAT RULE EXPO PRST)
SHEET_COUNTED=(0 1 1 1)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="set"
MARKS=" " # no multi-select in this tool
NMARK=0
F_MK=()

BK=pending # pending | ufw | firewalld | nft | iptables | macos | netsh | none
AVAIL=""   # backends present on this host (space separated)
PICK=${FW_BACKEND:-}
BK_NOTE=""  # a problem worth showing (needs root, not running, …)
NEED_ROOT=0 # rules could not be read without root
ROOTOK=0    # the scan could read as root
SUDO_SCAN=0 # S: scan through sudo -n after a sudo -v in the open terminal
ADMIN=0     # Windows: elevated shell
FW_ON=""    # on | off | partial | always | unknown
POL_IN=""   # allow | deny | reject | "" (unknown)
POL_OUT=""
POL_IN6=""  # iptables: the same for IPv6 ("" = no ip6tables) ; ufw: "closed" = IPV6=no, all of it is dropped
POL_OUT6=""
SES_ZONE="" # firewalld: the zone this SSH session is in ("" = not known)
RT_IDX=" "  # firewalld: rules that a reload forgets (indexes; read over SSH only)
Z_KEY=() Z_POL=()
LOGV=""        # logging, in words
BINS=""        # "ufw=/usr/sbin/ufw nft=…" as found by the scan
ZONE=""        # firewalld: the default zone (where changes go)
NFT_T=""       # nft: "family table chain" new input rules go to
NFT_TO=""      # nft: … output rules go to
PROFILE=""     # Windows: the active profile(s)
PROF_OFF=0     # Windows: 1 = the active profile does not filter
SSHD_PORTS=""  # ports sshd listens on (from its config; 22 when unsure)
NT_SSH=0       # this session came in over SSH (nt_ssh_session, lib/net.sh)
NT_SSH_IN=0    # … the same, also when the port or the address is not known
NT_SSH_FROM="" # … from this address
NT_SSH_PORT="" # … to this port
LOADED=0
JOB="" # scan | act
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
CNT=("" 0 0 0)
SHOW_ALL=0 # p: every rule (outbound, disabled, non-input chains)
HAVE_PT=0  # lib/ports.sh present: exposure works
ROLLBACK=${FW_ROLLBACK:-60}
[[ $ROLLBACK =~ ^[0-9]+$ ]] && ((ROLLBACK >= 10 && ROLLBACK <= 900)) || ROLLBACK=60
# shellcheck disable=SC2034
UN_DIR=$STATE_DIR UN_SECS=$ROLLBACK UN_WHAT=firewall UN_KEEP="toolbox firewall keep" # lib/undo.sh
DEL_TWIN=-1 # a second rule do_delete takes along (the same rule for IPv6)
EXT=""   # backup file extension for the current backend

# Status rows: key | label | value | code
T_KEY=() T_LBL=() T_VAL=() T_CODE=() T_HINT=()
# Rules (normalized): backend id, action, direction, protocol, ports, source,
# interface, comment, enabled, v6, group (zone / chain / profile grouping),
# catch-all, main (inbound/primary), raw text
U_ID=() U_ACT=() U_DIR=() U_PROTO=() U_PORTS=() U_SRC=() U_IF=() U_CMT=()
U_EN=() U_V6=() U_GRP=() U_CATCH=() U_MAIN=() U_RAW=() U_PROF=()
U_PROG=() U_SVC=() # Windows: the rule only covers this program / service ("" = any)
U_UNK=()           # 1 = the rule has conditions nobody here can judge, 2 = only a source port, 3 = a rate limit
U_JMP=()           # where a rule without a verdict goes: a chain, "=chain" (goto), "<" (return), "?" (nobody can tell)
U_CNT=()           # packets the rule has counted ("" = it has no counter)
U_SHD=()           # an earlier rule that surely takes everything this one is for ("" = none)
U_PAR=()           # closed | open: what happens over the other IP version, where nothing does the same
# nft base chains: "family table chain", hook, policy
H_KEY=() H_HOOK=() H_POL=()
# Listeners (aggregated per proto + port)
X_PROTO=() X_PORT=() X_ADDRS=() X_NAME=() X_PID=() X_SC=() X_LC=() X_SVCS=()
# Ports Docker publishes (one entry per IP version): address on this machine ("" = every one),
# container address, port and name, local | open | closed | maybe, sources that get in anyway
D_FAM=() D_PROTO=() D_IP=() D_PORT=() D_CIP=() D_CPORT=() D_NAME=() D_VERD=() D_SRC=()
DK_ST="" DK_VER="" DK_IPT="" DK_IPT6="" DK_DRV="" DK_NOTE="" # on | none | stopped | vm | unknown | "" (no Docker) ; iptables with a DOCKER-USER in use
DK_STRICT=0                                                 # firewalld stops published ports (StrictForwardPorts)
IP6_ON=0 DK_IFS="" CNT_UP=""                                # IPv6 beyond the local link, the ways in, uptime in s
GAP6=0                                                      # 1 = IPv6 lets in what IPv4 stops when no rule matches
EV_PROC="" EV_SVCS="" # the listening program (lower case) a Windows evaluation is for
# Exposure rows
E_PORT=() E_PROTO=() E_NAME=() E_VERD=() E_CODE=() E_RULE=() E_LI=() E_WHY=() E_DK=()
# Presets: name | description | rules ("act proto ports [from src]" ;-separated)
PR_NAME=() PR_DESC=() PR_RULES=() PR_OWN=() PR_HAVE=() PR_TOT=()
# Backups of this backend (newest first)
K_FILE=()
VARS=""

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

PRESETS_BUILTIN=(
	"web|Web server: HTTP and HTTPS|allow tcp 80,443"
	"ssh|SSH on the port sshd uses (rate-limited on ufw)|limit tcp SSH"
	"mail|Mail server: SMTP, submission, IMAPS, POP3S|allow tcp 25,465,587,993,995"
	"dns|DNS server (TCP and UDP 53)|allow tcp 53;allow udp 53"
	"db-local|Keep databases off the network|deny tcp 3306,5432,6379,27017,9200"
	"swarm|Docker Swarm node (manager and overlay)|allow tcp 2377,7946;allow udp 7946,4789"
	"k8s-node|Kubernetes worker: kubelet and NodePorts|allow tcp 10250;allow tcp 30000-32767"
	"wireguard|WireGuard VPN|allow udp 51820"
	"rdp-lan|Remote Desktop from private networks only|allow tcp 3389 from 192.168.0.0/16;allow tcp 3389 from 10.0.0.0/8"
)

# firewalld service names -> ports (the common ones; others show by name)
svc_ports() { # service -> SP ("port/proto ..." or "")
	case $1 in
	ssh) SP="22/tcp" ;; http) SP="80/tcp" ;; https) SP="443/tcp" ;;
	http3) SP="443/udp" ;; dns) SP="53/tcp 53/udp" ;; smtp) SP="25/tcp" ;;
	smtps) SP="465/tcp" ;; smtp-submission) SP="587/tcp" ;; imap) SP="143/tcp" ;;
	imaps) SP="993/tcp" ;; pop3) SP="110/tcp" ;; pop3s) SP="995/tcp" ;;
	mysql) SP="3306/tcp" ;; postgresql) SP="5432/tcp" ;; redis) SP="6379/tcp" ;;
	mongodb) SP="27017/tcp" ;; cockpit) SP="9090/tcp" ;; dhcpv6-client) SP="546/udp" ;;
	dhcp) SP="67/udp" ;; mdns) SP="5353/udp" ;; samba) SP="139/tcp 445/tcp 137/udp 138/udp" ;;
	samba-client) SP="137/udp 138/udp" ;; ntp) SP="123/udp" ;; rdp) SP="3389/tcp" ;;
	vnc-server) SP="5900-5903/tcp" ;; wireguard) SP="51820/udp" ;; ftp) SP="21/tcp" ;;
	docker-swarm) SP="2377/tcp 7946/tcp 7946/udp 4789/udp" ;; kube-api) SP="6443/tcp" ;;
	prometheus) SP="9090/tcp" ;; grafana) SP="3000/tcp" ;; elasticsearch) SP="9200/tcp 9300/tcp" ;;
	*) SP="" ;;
	esac
}

svc_spec() { # service -> SPP (its ports, "" = not known), SPR (tcp, udp or any)
	local x
	SPP="" SPR=""
	svc_ports "$1"
	for x in $SP; do
		[[ ",$SPP," == *",${x%/*},"* ]] || SPP+="${SPP:+,}${x%/*}"
		[[ -z $SPR || $SPR == "${x#*/}" ]] && SPR=${x#*/} || SPR=any
	done
	SPR=${SPR:-any}
}

# ufw application profiles -> ports (the common ones)
app_ports() { # profile -> SP
	case $1 in
	OpenSSH) SP="22/tcp" ;; "Nginx HTTP" | "Apache" | "WWW") SP="80/tcp" ;;
	"Nginx HTTPS" | "Apache Secure" | "WWW Secure") SP="443/tcp" ;;
	"Nginx Full" | "Apache Full" | "WWW Full") SP="80,443/tcp" ;;
	Postfix) SP="25/tcp" ;; "Postfix SMTPS") SP="465/tcp" ;; "Postfix Submission") SP="587/tcp" ;;
	"Dovecot IMAP") SP="143/tcp" ;; "Dovecot Secure IMAP") SP="993/tcp" ;;
	Samba) SP="137,138/udp 139,445/tcp" ;; CUPS) SP="631/tcp" ;; Bind9) SP="53" ;;
	*) SP="" ;;
	esac
}

# --- Small helpers (tool-local; --list uses them without the library) --------
fw_win() {
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}
fw_mac() { [[ ${OSTYPE:-} == darwin* ]]; }
b01() { if "$@"; then B01=1; else B01=0; fi; } # test... -> B01 (no fork)
lc_to() {                                      # var text : ASCII lower case without a fork (bash 3.2 has no lower-case expansion)
	local _s=$2 _o="" _c _i
	for ((_i = 0; _i < ${#_s}; _i++)); do
		_c=${_s:_i:1}
		case $_c in
		A) _c=a ;; B) _c=b ;; C) _c=c ;; D) _c=d ;; E) _c=e ;; F) _c=f ;; G) _c=g ;; H) _c=h ;; I) _c=i ;;
		J) _c=j ;; K) _c=k ;; L) _c=l ;; M) _c=m ;; N) _c=n ;; O) _c=o ;; P) _c=p ;; Q) _c=q ;; R) _c=r ;;
		S) _c=s ;; T) _c=t ;; U) _c=u ;; V) _c=v ;; W) _c=w ;; X) _c=x ;; Y) _c=y ;; Z) _c=z ;;
		esac
		_o+=$_c
	done
	printf -v "$1" '%s' "$_o"
}
# nt_nopc (MSYS conversion off for netsh.exe / tasklist.exe) is lib/net.sh's;
# a lone copy of this folder gets the same one-liner so --list still reads
# the Windows firewall (the `[[` prefix keeps check-theme from counting it).
[[ -n ${_NT_LIB_LOADED:-} ]] || nt_nopc() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$@"; }
[[ -n ${_NT_LIB_LOADED:-} ]] || nt_in_net() { [[ ${1%/*} == "${2%/*}" ]]; } # … and no ranges
[[ -n ${_UT_LIB_LOADED:-} ]] || ut_tmo() { shift; "$@"; } # … and no watchdog
[[ -n ${_NT_LIB_LOADED:-} ]] || nt_ssh_session() { NT_SSH=0 NT_SSH_IN=0; } # lone copy: no SSH detection
trim_to() {                                                    # var text : leading/trailing whitespace removed
	local _t=$2
	_t=${_t#"${_t%%[![:space:]]*}"}
	_t=${_t%"${_t##*[![:space:]]}"}
	printf -v "$1" '%s' "$_t"
}
shq() { SQ="'${1//\'/\'\\\'\'}'"; } # text -> SQ, single-quoted for sh

findx() { # name -> FX, its path (PATH, then sbin dirs root uses); 1 when missing
	FX=""
	if FX=$(command -v "$1" 2>/dev/null) && [[ -n $FX ]]; then return 0; fi
	local d
	for d in /usr/sbin /sbin /usr/local/sbin /usr/bin /bin; do
		[[ -x $d/$1 ]] && FX="$d/$1" && return 0
	done
	FX=""
	return 1
}

bin_of() { # name -> BN, from BINS ("" when not found)
	local w
	BN=""
	for w in $BINS; do
		[[ ${w%%=*} == "$1" ]] && BN=${w#*=} && return 0
	done
	return 1
}

act_norm() { # backend word -> AN: allow | limit | deny | reject | log | other
	case $1 in
	allow | ALLOW | accept | ACCEPT | Allow | pass | Bypass) AN=allow ;;
	limit | LIMIT) AN=limit ;;
	deny | DENY | drop | DROP | block | Block | BLOCK) AN=deny ;;
	reject | REJECT) AN=reject ;;
	log | LOG | counter) AN=log ;;
	*) AN=other ;;
	esac
}

any_src() { # source -> 0 when it means "anyone"
	case $1 in "" | any | Any | anywhere | Anywhere | "Anywhere (v6)" | 0.0.0.0/0 | ::/0 | "0.0.0.0/0.0.0.0") return 0 ;; esac
	return 1
}

# --- Scan (background) ---------------------------------------------------------
# Lines:  B|backend|available|root|note        the chosen backend
#         S|on|policy in|policy out|logging|zone/target/profile
#         T|key|label|value|code|hint          extra status rows
#         U|id|act|dir|proto|ports|src|if|comment|enabled|v6|group|catch|main|profiles|raw|program|service|unknown|jump|packets
#         H|family table chain|hook|policy     nft base chains
#         L|…                                  listeners (lib/ports.sh)
#         P|ports                              sshd ports
#         E|message                            nothing usable
#         I|…  O|…  D|…                        this host, Docker, its published ports (scan_docker)

root_pre() { # -> PRE (prefix to read rules as root), ROOTOK
	PRE=()
	ROOTOK=0
	if fw_win; then
		ROOTOK=1
		return 0
	fi
	if [[ ${EUID:-1} == 0 ]]; then
		ROOTOK=1
		return 0
	fi
	command -v sudo >/dev/null 2>&1 || return 0
	if ((SUDO_SCAN)) || sudo -n true 2>/dev/null; then
		sudo -n true 2>/dev/null || return 0
		PRE=(sudo -n)
		ROOTOK=1
	fi
}

detect_bins() { # -> BINS, AVAIL
	BINS="" AVAIL=""
	if fw_win; then
		command -v netsh.exe >/dev/null 2>&1 && AVAIL=netsh BINS="netsh=netsh.exe"
		return 0
	fi
	if fw_mac || [[ -n ${FW_ALF:-} ]]; then
		local alf=${FW_ALF:-/usr/libexec/ApplicationFirewall/socketfilterfw}
		if [[ -x $alf ]]; then
			AVAIL=macos BINS="alf=$alf"
			findx pfctl && BINS+=" pfctl=$FX"
		fi
		fw_mac && return 0
	fi
	findx ufw && AVAIL+=" ufw" BINS+=" ufw=$FX"
	findx firewall-cmd && AVAIL+=" firewalld" BINS+=" firewall-cmd=$FX"
	findx nft && AVAIL+=" nft" BINS+=" nft=$FX"
	if findx iptables; then
		AVAIL+=" iptables"
		BINS+=" iptables=$FX"
		findx ip6tables && BINS+=" ip6tables=$FX"
		findx iptables-save && BINS+=" iptables-save=$FX"
		findx ip6tables-save && BINS+=" ip6tables-save=$FX"
		findx iptables-restore && BINS+=" iptables-restore=$FX"
		findx ip6tables-restore && BINS+=" ip6tables-restore=$FX"
	fi
	findx systemctl && BINS+=" systemctl=$FX"
	findx netfilter-persistent && BINS+=" netfilter-persistent=$FX"
	AVAIL=${AVAIL# }
	BINS=${BINS# }
}

choose_bk() { # -> BKC from AVAIL (PICK first); FWD_RUN known for firewalld
	local b
	BKC=none
	[[ -n $AVAIL ]] || return 0
	if [[ -n $PICK && " $AVAIL " == *" $PICK "* ]]; then
		BKC=$PICK
		return 0
	fi
	if [[ " $AVAIL " == *" firewalld "* ]] && ((FWD_RUN)); then
		BKC=firewalld
		return 0
	fi
	for b in ufw nft iptables firewalld macos netsh; do
		[[ " $AVAIL " == *" $b "* ]] && BKC=$b && return 0
	done
}

sshd_ports() { # -> P| line from sshd_config (+ its .d drop-ins)
	local f line ports="" k v seen=0 bare=0
	local -a files=(/etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf)
	fw_win && files=("${PROGRAMDATA:-C:/ProgramData}/ssh/sshd_config")
	[[ -n ${FW_SSHD_CONFIG:-} ]] && files=("$FW_SSHD_CONFIG")
	for f in "${files[@]}"; do
		[[ -r $f ]] || continue
		while read -r line || [[ -n $line ]]; do
			line=${line%$'\r'} # "Port 22", "port=22", "PORT = 22"
			read -r k v _ <<<"${line/=/ }"
			v=${v//\"/}
			case $k in
			[Pp][Oo][Rr][Tt]) seen=1 ;;
			[Ll][Ii][Ss][Tt][Ee][Nn][Aa][Dd][Dd][Rr][Ee][Ss][Ss])
				case $v in "["*"]:"*) v=${v##*:} ;; *:*:* | "["*) v="" ;; *:*) v=${v##*:} ;; *) v="" ;; esac
				[[ -n $v ]] || bare=1
				;;
			*) continue ;;
			esac
			[[ $v =~ ^[0-9]+$ && " $ports " != *" $v "* ]] && ports+=" $v"
		done <"$f"
	done
	[[ -n $ports ]] && ((seen || !bare)) || ports+=" 22"
	printf 'P|%s\n' "${ports# }"
}

emit_u() { # id act dir proto ports src if comment en v6 group catch main profiles raw program service unknown jump packets
	local a=("$@") i
	for ((i = 0; i < ${#a[@]}; i++)); do a[i]=${a[i]//|/!}; done
	printf 'U'
	printf '|%s' "${a[@]}"
	printf '\n'
}

split_words() { # text -> WORDS, split on blanks, '…' and "…" kept whole
	local s=$1 w="" q="" c i
	WORDS=()
	for ((i = 0; i < ${#s}; i++)); do
		c=${s:i:1}
		if [[ -n $q ]]; then
			if [[ $c == "$q" ]]; then q=""; else w+=$c; fi
			continue
		fi
		case $c in
		"'" | '"') q=$c ;;
		' ' | $'\t')
			[[ -n $w ]] && WORDS+=("$w")
			w=""
			;;
		*) w+=$c ;;
		esac
	done
	[[ -n $w ]] && WORDS+=("$w")
	return 0
}

ufw_spec() { # spec words (WORDS, after "ufw") -> UA UDIR UP UPORT USRC UIF UAPP ; UX 1 = also about a destination or a source port
	local i=0 n=${#WORDS[@]} w side="" to="" from=""
	UA="" UDIR=in UP=any UPORT="" USRC="" UIF="" UAPP="" UNK=0 UX=0
	[[ ${WORDS[0]:-} == route ]] && UDIR=fwd && i=1
	UA=${WORDS[$i]:-}
	i=$((i + 1))
	while ((i < n)); do
		w=${WORDS[$i]}
		case $w in
		log | log-all) ;;
		in) [[ $UDIR == fwd ]] || UDIR=in ;;
		out) [[ $UDIR == fwd ]] || UDIR=out ;;
		on)
			i=$((i + 1))
			UIF=${WORDS[$i]:-}
			;;
		proto)
			i=$((i + 1))
			UP=${WORDS[$i]:-any}
			;;
		from)
			i=$((i + 1))
			from=${WORDS[$i]:-any}
			side=from
			;;
		to)
			i=$((i + 1))
			to=${WORDS[$i]:-any}
			any_src "$to" || UNK=1 UX=1
			side=to
			;;
		port)
			i=$((i + 1))
			if [[ $side == from ]]; then UNK=1 UX=1; else UPORT=${WORDS[$i]:-}; fi
			;;
		app)
			i=$((i + 1))
			if [[ $side == from ]]; then UNK=1 UX=1; else UAPP=${WORDS[$i]:-}; fi
			;;
		comment) break ;;
		*)
			# short form: "22/tcp", "80", "8000:8100/udp" or an app profile
			if [[ -z $side ]]; then
				if [[ $w =~ ^[0-9][0-9,:]*(/(tcp|udp))?$ ]]; then
					UPORT=${w%/*}
					[[ $w == */* ]] && UP=${w#*/}
				else
					UAPP=$w
				fi
			fi
			;;
		esac
		i=$((i + 1))
	done
	USRC=${from:-any}
	if [[ -n $UAPP && -z $UPORT ]]; then
		app_ports "$UAPP"
		case $SP in
		*" "*) UPORT="" ;; # several protocols: shown by name, not matched
		*/*)
			UPORT=${SP%/*}
			UP=${SP#*/}
			;;
		*)
			UPORT=$SP
			[[ -n $SP ]] || UNK=1 # a profile this tool does not know
			;;
		esac
	fi
	UPORT=${UPORT//:/-}
}

# ufw keeps a list per IP version, and "ufw delete 3" takes a rule out of one of them
# only. "show added" does not tell, the files do: one key per rule, in order.
ufw_key() { # act proto ports src dir interface app -> UK
	local s=$4 p=${3//-/:} pr=$2
	any_src "$s" && s=any
	[[ -z $7 ]] || p="" pr=""
	UK="$1|$pr|$p|$s|$5|$6|$7"
}

ufw_list() { # text of user.rules -> UL, a key per line (the lines of one application are one rule)
	local l act proto dport dst sport src x y z dir ifc app
	UL=$'\n'
	while IFS= read -r l; do
		[[ $l == "### tuple ### "* ]] || continue
		read -r act proto dport dst sport src x y z <<<"${l#\#\#\# tuple \#\#\# }"
		dir=$x app=""
		case $y in "" | comment=*) ;; *) dir=${z%% *} app=$x ;; esac
		ifc=${dir#*_}
		[[ $ifc != "$dir" ]] || ifc=""
		dir=${dir%%_*}
		act=${act%%_log*}
		app=${app//%20/ }
		[[ $dport == any ]] && dport=""
		if any_src "$dst" && [[ $sport == any && $act != route:* && $app != - ]]; then
			ufw_key "$act" "$proto" "$dport" "$src" "$dir" "$ifc" "$app"
		else UK="other|$l"; fi # no key: nothing here compares it, but it has its place
		[[ $UL == *$'\n'"$UK"$'\n'* ]] || UL+=$UK$'\n'
	done <<<"$1"
}

ufw_hits() { # in | out : what the kernel counted per rule -> UH " key=packets" lines
	local b c out l act w i k neg
	local -a a
	UH=$'\n'
	for b in iptables:ufw ip6tables:ufw6; do
		bin_of "${b%%:*}" || continue
		out=$("${PRE[@]}" "$BN" -v -S "${b#*:}-user-${1}put" 2>/dev/null) || continue
		while IFS= read -r l; do
			[[ $l == "-A "* ]] || continue
			split_words "$l"
			a=("${WORDS[@]}")
			local p=any po="" s=any f="" ap="" n="" ok=1
			for ((i = 2; i < ${#a[@]}; i++)); do
				w=${a[$((i + 1))]:-}
				case ${a[$i]} in
				-p) p=$w ;;
				-s) s=${w%/32} s=${s%/128} ;;
				-i | -o) f=$w ;;
				--dport | --dports) po=$w ;;
				--comment) w=${w//[\\\']/} ap=${w#dapp_} ap=${ap//%20/ } ;;
				-c)
					n=$w
					i=$((i + 1))
					;;
				-j)
					case $w in ACCEPT | DROP | REJECT | ufw*-user-limit | ufw*-user-limit-accept) ;; *) ok=0 ;; esac
					break
					;;
				-d | --sport | --sports) ok=0 ;;
				*) continue ;;
				esac
				i=$((i + 1))
			done
			((ok)) && [[ ${a[$i]:-} == -j && $n =~ ^[0-9]+$ ]] || continue
			[[ -z $ap ]] || p="" po=""
			UH+="$p|$po|$s|$f|$ap=$n"$'\n'
		done <<<"$out"
	done
}

ufw_cnt() { # proto ports src interface app -> HN, the packets ("" = not known)
	local p s=${3%/32} l k ps=$1
	s=${s%/128}
	any_src "$s" && s=any
	HN=""
	[[ $ps == any && -n $2 ]] && ps="tcp udp"
	[[ -z $5 ]] || ps=-
	for p in $ps; do
		[[ $p != - ]] || p=""
		k="$p|${2//-/:}|$s|$4|$5"
		[[ -z $5 ]] || k="||$s|$4|$5"
		while IFS= read -r l; do
			[[ ${l%=*} == "$k" ]] && HN=$((${HN:-0} + ${l##*=}))
		done <<<"$UH"
	done
}

scan_ufw() {
	local out rc line v st="" lg="" din="" dout="" spec cmt en l4 l6 h_in="" h_out="" fam
	bin_of ufw
	out=$("${PRE[@]}" "$BN" status verbose 2>&1)
	rc=$?
	if ((rc != 0)); then
		st=unknown
		if [[ -r /etc/ufw/ufw.conf ]]; then
			while IFS= read -r line || [[ -n $line ]]; do
				case $line in ENABLED=yes*) st=on ;; ENABLED=no*) st=off ;; esac
			done </etc/ufw/ufw.conf
		fi
		printf 'S|%s||||\n' "$st"
		printf 'N|needs root to read the rules — S asks for sudo\n'
		return 0
	fi
	while IFS= read -r line; do
		line=${line%$'\r'}
		case $line in
		"Status: active"*) st=on ;;
		"Status: inactive"*) st=off ;;
		"Logging: "*) lg=${line#Logging: } ;;
		"Default: "*)
			v=${line#Default: }
			din=${v%% (incoming)*}
			din=${din##* }
			dout=${v%% (outgoing)*}
			dout=${dout##* }
			;;
		esac
	done <<<"$out"
	[[ -z $din ]] && [[ -r /etc/default/ufw ]] && while IFS= read -r line || [[ -n $line ]]; do
		case $line in
		DEFAULT_INPUT_POLICY=*)
			v=${line#*=}
			v=${v//\"/}
			act_norm "$v"
			din=$AN
			;;
		DEFAULT_OUTPUT_POLICY=*)
			v=${line#*=}
			v=${v//\"/}
			act_norm "$v"
			dout=$AN
			;;
		esac
	done </etc/default/ufw
	[[ -n $lg ]] || lg="off"
	printf 'S|%s|%s|%s|%s|\n' "${st:-unknown}" "$din" "$dout" "$lg"
	# Rules from "show added": works while inactive, in the user's order.
	out=$("${PRE[@]}" "$BN" show added 2>&1)
	ufw_list "$("${PRE[@]}" cat /etc/ufw/user.rules 2>/dev/null)"
	l4=$UL
	ufw_list "$("${PRE[@]}" cat /etc/ufw/user6.rules 2>/dev/null)"
	l6=$UL
	while IFS= read -r line || [[ -n $line ]]; do
		case $line in IPV6=*) [[ $line == IPV6=yes* ]] || l6=$l4 ;; esac
	done 2>/dev/null </etc/default/ufw
	if [[ $st == on ]]; then
		ufw_hits in
		h_in=$UH
		ufw_hits out
		h_out=$UH
	fi
	while IFS= read -r line; do
		line=${line%$'\r'}
		case $line in "ufw "*) ;; *) continue ;; esac
		spec=${line#ufw }
		cmt=""
		if [[ $spec == *" comment '"* ]]; then
			cmt=${spec#* comment \'}
			cmt=${cmt%\'}
			spec=${spec%% comment \'*}
		fi
		split_words "$spec"
		ufw_spec
		act_norm "$UA"
		b01 [ "$UDIR" = in ]
		fam=0 HN=""
		if ((!UX)) && [[ $UDIR != fwd ]]; then # IPV6=no: nothing to compare
			ufw_key "$UA" "$UP" "$UPORT" "$USRC" "$UDIR" "$UIF" "$UAPP"
			if [[ $l4 != *$'\n'"$UK"$'\n'* ]]; then
				[[ $l6 != *$'\n'"$UK"$'\n'* ]] || fam=1
			elif [[ $l6 != *$'\n'"$UK"$'\n'* ]] && any_src "$USRC"; then fam=4; fi
			UH=$h_in
			[[ $UDIR == in ]] || UH=$h_out
			[[ $UH == $'\n' || -z $UH ]] || ufw_cnt "$UP" "$UPORT" "$USRC" "$UIF" "$UAPP"
		fi
		emit_u "s:$spec" "$AN" "$UDIR" "$UP" "${UPORT:-${UAPP:+app}}" "$USRC" "$UIF" "${cmt:-${UAPP:+app: $UAPP}}" \
			1 "$fam" "user" 0 "$B01" "" "ufw $spec${cmt:+ comment '$cmt'}" "" "" "$UNK" "" "$HN"
	done <<<"$out"
	v="no"
	[[ -r /etc/default/ufw ]] && while IFS= read -r line || [[ -n $line ]]; do
		case $line in IPV6=yes*) v=yes ;; esac
	done </etc/default/ufw
	local c=y
	[[ $v == yes ]] && c=g
	printf 'T|ipv6|IPv6 rules|%s|%s|IPV6= in /etc/default/ufw\n' "$v" "$c"
}

# Targets that decide nothing: the next rule is looked at.
NO_VERDICT="LOG NFLOG ULOG AUDIT TRACE MARK CONNMARK SECMARK CONNSECMARK SET CT NOTRACK TCPMSS CHECKSUM DSCP TOS TTL HL"

nft_rule() { # rule text (no handle) chain-key hook -> one U line
	local r=$1 key=$2 hook=$3 proto=any ports="" src="" ifc="" cmt="" act=other ct=0 catch=0 w v6=0 dir jmp="" cat=0
	local -a t
	case $hook in input) dir=in ;; output) dir=out ;; forward) dir=fwd ;; prerouting | postrouting) dir=nat ;; *) dir=jump ;; esac
	if [[ $r == *'comment "'* ]]; then
		cmt=${r#*comment \"}
		cmt=${cmt%%\"*}
		r=${r%%comment \"*}
	fi
	if [[ $r == *'log prefix "'* ]]; then # its text is no condition
		w=${r#*log prefix \"}
		r="${r%%log prefix \"*}log ${w#*\"}"
	fi
	# "{ 80, 443 }" -> "80,443" so a set is one word
	while [[ $r == *"{"*"}"* ]]; do
		local pre=${r%%\{*} set=${r#*\{} post
		post=${set#*\}}
		set=${set%%\}*}
		set=${set// /}
		r="$pre$set$post"
	done
	[[ $r == *" . "* ]] && cat=1 # "ip saddr . tcp dport": two fields looked up as one
	read -r -a t <<<"$r"
	local i n=${#t[@]} unk=0 lim=0
	for ((i = 0; i < n; i++)); do
		w=${t[$i]}
		case $w in
		tcp | udp | th)
			[[ $w == th ]] || proto=$w
			case ${t[$((i + 1))]:-} in
			dport)
				ports=${t[$((i + 2))]:-}
				i=$((i + 2))
				if [[ $ports == "!=" ]]; then
					i=$((i + 1))
					ports="!${t[$i]:-}"
				fi
				[[ $ports == *[!0-9,-]* ]] && unk=1
				;;
			sport)
				i=$((i + 2))
				[[ ${t[$i]:-} == "!=" ]] && i=$((i + 1))
				((unk)) || unk=2
				;;
			*) unk=1 ;;
			esac
			;;
		l4proto | protocol | nexthdr)
			i=$((i + 1))
			case ${t[$i]:-} in
			tcp | udp) proto=${t[$i]} ;;
			tcp,udp | udp,tcp) ;;
			*tcp* | *udp* | vmap | @* | "!=") unk=1 ;;
			*) proto=${t[$i]:-any} ;;
			esac
			;;
		icmp | icmpv6 | igmp | sctp | dccp | udplite | esp | ah) proto=$w unk=1 ;; # never TCP or UDP
		ip | ip6)
			[[ $w == ip6 ]] && v6=1
			if [[ ${t[$((i + 1))]:-} == saddr ]]; then
				src=${t[$((i + 2))]:-}
				i=$((i + 2))
				if [[ $src == "!=" ]]; then
					i=$((i + 1))
					src="!${t[$i]:-}"
				fi
				[[ $src == *[!0-9A-Fa-f.:/,]* ]] && unk=1
			else unk=1; fi
			;;
		iif | iifname | oif | oifname)
			ifc=${t[$((i + 1))]:-}
			if [[ $ifc == "!=" ]]; then
				ifc="!${t[$((i + 2))]:-}"
				i=$((i + 1))
			fi
			ifc=${ifc//\"/}
			i=$((i + 1))
			[[ $ifc != vmap ]] || i=$((i + 1))
			;;
		ct) # ct: 1 = a new connection never matches, 2 = it does
			i=$((i + 1))
			case ${t[$i]:-} in
			state)
				i=$((i + 1))
				w=""
				case ${t[$i]:-} in "!=") w="!" i=$((i + 1)) ;; vmap) i=$((i + 1)) ;; esac
				if [[ ",${t[$i]:-}" == *,new* ]]; then w+=new; fi
				case $w in new | "!") ((ct)) || ct=2 ;; *) ct=1 ;; esac
				;;
			status) i=$((i + 1)) ct=1 ;;
			count) lim=1 ;;
			*) unk=1 ;;
			esac
			;;
		accept | drop | reject | return)
			act=$w
			break
			;;
		jump | goto)
			act=jump jmp=${t[$((i + 1))]:-}
			[[ $w == jump ]] || jmp="=$jmp"
			break
			;;
		log)
			[[ $act == other ]] && act=log
			while [[ " level group flags snaplen queue-threshold " == *" ${t[$((i + 1))]:-.} "* ]]; do i=$((i + 2)); done
			;;
		limit)
			lim=1
			i=$((i + 1))
			[[ ${t[$((i + 1))]:-} == over ]] && unk=1 i=$((i + 1))
			;;
		xt) # iptables-nft
			w=${t[$((i + 2))]:-}
			w=${w//\"/}
			case ${t[$((i + 1))]:-}/$w in
			match/comment | match/tcp | match/udp) i=$((i + 2)) ;;
			match/*) unk=1 i=$((i + 2)) ;;
			target/DROP | target/REJECT | target/ACCEPT | target/RETURN)
				act=$w
				break
				;;
			*)
				case " $NO_VERDICT " in *" $w "*) ;; *) jmp="?" ;; esac
				break
				;;
			esac
			;;
		counter) [[ ${t[$((i + 1))]:-} == name ]] && i=$((i + 2)) ;;
		fib) # "daddr type local": this machine, so always here
			if [[ "${t[*]:$i:4}" == "fib daddr type local" ]]; then i=$((i + 3)); else unk=1; fi
			;;
		queue) jmp="?" ;;
		*limitrateover* | *ctcountover*) lim=1 ;; # "add @set { ip saddr limit rate over … }"
		meta | burst | packets | bytes | [0-9]*) ;;
		*) unk=1 ;;
		esac
	done
	act_norm "$act"
	[[ $act == jump ]] && AN=other
	case $act in return | RETURN) AN=other jmp="<" ;; esac
	[[ $act == other && $r == *" vmap "* ]] && jmp="?"
	((lim)) && unk=3 # it stops only some of them
	if ((cat)); then
		unk=1
		[[ $r == *addr* ]] && src=@concat
		[[ $r == *dport* ]] && ports=@concat
		[[ $proto == . ]] && proto=any
		[[ $ifc == . ]] && ifc=""
	fi
	[[ $AN == deny || $AN == reject ]] && [[ $proto == any && -z $ports$src$ifc ]] && ((!ct && !unk)) && catch=1
	case $ct in 1) ifc="ct${ifc:+ $ifc}" ;; 2) ifc=${ifc:-ct new} ;; esac
	((ct)) && cmt=${cmt:-connection state}
	local main=0
	[[ $dir == in ]] && main=1
	emit_u "$key $HANDLE" "$AN" "$dir" "$proto" "${ports//:/-}" "${src:-any}" "$ifc" "$cmt" 1 "$v6" "$key" "$catch" "$main" "" "$1" "" "" "$unk" "$jmp"
}

scan_nft() {
	local out rc line fam="" tab="" ch="" hook="" pol="" key="" t
	bin_of nft
	out=$("${PRE[@]}" "$BN" -a list ruleset 2>&1)
	rc=$?
	if ((rc != 0)); then
		printf 'S|unknown||||\n'
		case $out in
		*"Operation not permitted"* | *"ermission denied"*) printf 'N|needs root to read the rules — S asks for sudo\n' ;;
		*) printf 'N|%s\n' "${out%%$'\n'*}" ;;
		esac
		return 0
	fi
	local -a hk=() hp=() hc=()
	local first_in="" first_out="" in_pol="" any_in=0 obj=0 dorm=0 DK_SEEN=0
	findx docker || [[ -S /var/run/docker.sock ]] && findx iptables && DK_SEEN=1
	while IFS= read -r line; do
		line=${line%$'\r'}
		trim_to t "$line"
		if [[ -n $tab && -z $ch && $t == *"{"* && $t != *"}"* && $t != "chain "* && $t != "table "* ]]; then
			obj=1 # a set, a map …: its "}" does not close the table
			continue
		fi
		case $t in
		"table "*)
			t=${t#table }
			fam=${t%% *}
			tab=${t#* }
			tab=${tab%% *}
			ch="" hook="" dorm=0
			;;
		"flags "*dormant*) dorm=1 ;; # its chains are switched off
		"chain "*)
			ch=${t#chain }
			ch=${ch%% *}
			key="$fam $tab $ch"
			hook="" pol=""
			;;
		"type "*"hook "*)
			((dorm)) && continue
			hook=${t#*hook }
			hook=${hook%% *}
			pol=accept
			[[ $t == *"policy "* ]] && pol=${t#*policy } && pol=${pol%%;*}
			[[ $t == "type nat "* ]] && t="nat $hook" || t=$hook
			printf 'H|%s|%s|%s\n' "$key" "$t" "$pol"
			if [[ $t == "$hook" && $hook == input && ($fam == inet || $fam == ip || $fam == ip6) ]]; then
				any_in=1
				if [[ -z $first_in ]] || [[ $fam == inet && $first_in != inet* ]]; then
					first_in=$key
					in_pol=$pol
				fi
			fi
			[[ $t == output && -z $first_out ]] && first_out=$key
			;;
		*"# handle "*)
			[[ -n $ch ]] || continue
			case $t in "type "* | "policy "* | "elements "* | "flags "* | "set "* | "map "*) continue ;; esac
			HANDLE=${t##*# handle }
			t=${t% # handle *}
			[[ $HANDLE =~ ^[0-9]+$ ]] || continue
			[[ $tab != docker-bridges ]] || continue # Docker's own, and it writes them anew
			[[ $key == "ip filter DOCKER-USER" || $key == "ip6 filter DOCKER-USER" ]] && ((DK_SEEN)) && continue # scan_docker reads them
			nft_rule "$t" "$key" "${hook:-}"
			;;
		"}"*) if ((obj)); then obj=0; elif [[ -n $ch ]]; then ch=""; else tab=""; fi ;;
		esac
	done <<<"$out"
	act_norm "$in_pol"
	local on=on
	((any_in)) || on=off
	[[ -n $in_pol ]] || AN=""
	printf 'S|%s|%s|%s|%s|%s\n' "$on" "$AN" "" "log rules" "$first_in"
	printf 'T|target|New rules go to|%s|d|the first input chain (inet preferred)\n' "${first_in:-(none — one will be created)}"
	[[ -n $first_out ]] && printf 'T|targetout|New out rules go to|%s|d|\n' "$first_out"
	local persist="not saved"
	[[ -r /etc/nftables.conf ]] && persist="/etc/nftables.conf"
	printf 'T|persist|Saved for boot|%s|d|Enter writes the live rules to /etc/nftables.conf\n' "$persist"
}

IPT_CNT='^(.*) -c ([0-9]+) ([0-9]+)( -[jg] .*)?$'
ipt_one() { # 4|6 output-of-S
	local fam=$1 out=$2 hit du line ch n act proto ports src ifc cmt catch main dir unk lim ct neg i w jmp names=" "
	local -a t
	local cnt_in=0 cnt_out=0 cnt_fwd=0
	local -a chains=() counts=()
	while IFS= read -r line; do
		line=${line%$'\r'}
		case $line in
		"-P "*)
			read -r _ ch w _ <<<"$line"
			act_norm "$w"
			[[ $fam == 4 ]] || ch+=6
			printf 'Q|%s|%s\n' "$ch" "$AN"
			continue
			;;
		"-N "*)
			names+="${line#-N } "
			continue
			;;
		"-A "*) ;;
		*) continue ;;
		esac
		# -v puts "-c PACKETS BYTES" in front of the target
		hit=""
		if [[ $line =~ $IPT_CNT ]]; then line="${BASH_REMATCH[1]}${BASH_REMATCH[4]}" hit=${BASH_REMATCH[2]}; fi
		split_words "$line"
		t=("${WORDS[@]}")
		ch=${t[1]} du=0
		[[ $ch != DOCKER-USER ]] || du=1
		# per-chain rule number (iptables -D CHAIN N)
		n=1
		for ((i = 0; i < ${#chains[@]}; i++)); do
			if [[ ${chains[$i]} == "$ch" ]]; then
				counts[i]=$((counts[i] + 1))
				n=${counts[$i]}
				break
			fi
		done
		if ((i == ${#chains[@]})); then
			chains+=("$ch")
			counts+=(1)
		fi
		act=other proto=any ports="" src=any ifc="" cmt="" catch=0 unk=0 lim=0 ct=0 neg="" jmp=""
		for ((i = 2; i < ${#t[@]}; i++)); do
			w=${t[$((i + 1))]:-}
			case ${t[$i]} in
			"!")
				neg="!"
				continue
				;;
			-p) if [[ -n $neg ]]; then unk=1; else proto=$w; fi ;;
			--dport | --dports)
				# Docker has put the container's port in by now.
				if ((du)); then
					[[ -z $ports ]] || unk=1
					ports=$neg"container:$w"
				else ports=$neg$w; fi
				[[ -z $neg ]] || unk=1
				;;
			--ctorigdstport)
				if ((du)) && [[ -z $ports ]]; then ports=$neg$w; else unk=1; fi
				[[ -z $neg ]] || unk=1
				;;
			--ctdir) ((du)) && [[ $neg$w == ORIGINAL ]] || unk=1 ;;
			-s) src=$neg$w; [[ -z $neg ]] || unk=1 ;;
			-i | -o) ifc=$neg$w ;;
			--comment) cmt=$w ;;
			--ctstate | --state) # ct: 1 = a new connection never matches, 2 = it does
				[[ ",$w," == *,NEW,* ]] && w=new || { ((du)) && [[ ",$w," == *,DNAT,* ]] && w=dnat; } || w=""
				[[ $neg$w != dnat ]] || { # a published port, which is what this chain is about
					neg=""
					i=$((i + 1))
					continue
				}
				case $neg$w in new | "!") ((ct)) || ct=2 ;; *) ct=1 ;; esac
				;;
			--ctstatus) ct=1 ;;
			--dst-type) [[ $neg$w == LOCAL ]] || unk=1 ;; # LOCAL: this machine, so always here
			-m) case $w in socket | rpfilter | eui64 | cpu | u32 | bpf) unk=1 ;; esac ;; # some of them need no option
			--limit | --limit-burst | --hitcount | --hashlimit-above | --hashlimit-upto | --connlimit-above) lim=1 ;;
			--sport | --sports) ((unk)) || unk=2 ;;
			-j | -g)
				act=$w
				if [[ $names == *" $w "* ]]; then
					act=other jmp=$w
					[[ ${t[$i]} == -j ]] || jmp="=$w"
				elif [[ $w == RETURN ]]; then jmp="<"
				else case " ACCEPT DROP REJECT $NO_VERDICT " in *" $w "*) ;; *) jmp="?" ;; esac; fi
				break # the rest belongs to the target
				;;
			-*)
				unk=1
				continue
				;;
			*) continue ;; # the value of an option this tool does not know
			esac
			neg=""
			i=$((i + 1))
		done
		act_norm "$act"
		if ((du)) && [[ $act == RETURN ]]; then AN=allow jmp=""; fi # back to Docker, which lets it in
		[[ $jmp == DOCKER-USER && $ch != FORWARD ]] && jmp="?"
		[[ $src == 0.0.0.0/0 || $src == ::/0 ]] && src=any
		((lim)) && unk=3 # it stops only some of them
		[[ $AN == deny || $AN == reject ]] && [[ $proto == any && -z $ports$ifc && $src == any ]] && ((!unk && !ct)) && catch=1
		case $ct in 1) ifc="ct${ifc:+ $ifc}" ;; 2) ifc=${ifc:-ct new} ;; esac
		((ct)) && cmt=${cmt:-connection state}
		((du)) && [[ $act == RETURN && $proto$ports$ifc == any && $src == any ]] && ((!unk && !ct)) && catch=1
		case $ch in DOCKER-USER) dir=docker main=0 ;; INPUT) dir=in main=1 ;; OUTPUT) dir=out main=0 ;; FORWARD) dir=fwd main=0 ;; *) dir=jump main=0 ;; esac
		b01 [ "$fam" = 6 ]
		emit_u "$fam $ch $n" "$AN" "$dir" "$proto" "${ports//:/-}" "$src" "$ifc" "$cmt" 1 "$B01" \
			"$ch" "$catch" "$main" "" "$line" "" "" "$unk" "$jmp" "$hit"
	done <<<"$out"
}

scan_ipt() {
	local out rc out6=""
	bin_of iptables
	out=$("${PRE[@]}" "$BN" -v -S 2>&1)
	rc=$?
	if ((rc != 0)); then
		printf 'S|unknown||||\n'
		case $out in
		*"ermission denied"* | *"must be root"* | *"not permitted"*) printf 'N|needs root to read the rules — S asks for sudo\n' ;;
		*) printf 'N|%s\n' "${out%%$'\n'*}" ;;
		esac
		return 0
	fi
	bin_of ip6tables && out6=$("${PRE[@]}" "$BN" -v -S 2>/dev/null)
	printf 'S|always||||
' # the Q lines (policies) follow
	ipt_one 4 "$out"
	[[ -n $out6 ]] && ipt_one 6 "$out6"
	local persist="not saved"
	if bin_of netfilter-persistent; then
		persist="netfilter-persistent"
	elif [[ -r /etc/iptables/rules.v4 ]]; then
		persist="/etc/iptables/rules.v4"
	fi
	printf 'T|persist|Saved for boot|%s|d|Enter saves the live rules for the next boot\n' "$persist"
}

fwd_list() { # zone list-all output -> U lines for that zone
	local z=$1 out=$2 line v w tgt="" rich=0 a i
	while IFS= read -r line; do
		line=${line%$'\r'}
		if ((rich)) && [[ $line == $'\t'* || $line == "        "* ]]; then
			trim_to v "$line"
			[[ -n $v ]] || continue
			local rs=any rp="" rpr=any ra=other ctx="" neg="" lim=0 unk=0
			split_words "$v"
			for ((i = 0; i < ${#WORDS[@]}; i++)); do
				w=${WORDS[$i]}
				case $w in
				rule | family=* | log | audit | nflog) ctx=$w ;;
				source | port | service | protocol) ctx=$w ;;
				NOT | not | invert=True | invert=yes) neg="!" unk=1 ;;
				icmp-type | icmp-block) ctx=$w rpr=icmp ;;
				address=*) if [[ $ctx == source ]]; then rs=${w#*=}; fi ;;
				port=*) [[ $ctx == port ]] && rp=${w#*=} ;;
				protocol=*) rpr=${w#*=} ;; # also of a source-port
				name=*) if [[ $ctx == service ]]; then
					svc_spec "${w#*=}"
					rp=$SPP rpr=$SPR
					[[ -n $rp ]] || unk=1
				fi ;;
				value=*) if [[ $ctx == protocol ]]; then rpr=${w#*=}; elif [[ $ra == reject || $ra == deny ]]; then lim=1; fi ;;
				accept) ra=allow ctx="" ;;
				reject) ra=reject ctx="" ;;
				drop) ra=deny ctx="" ;;
				limit | priority=* | prefix=* | level=* | type=* | group=* | queue-size=*) ;;
				ipset=* | mac=*) rs=$w unk=1 ;;
				*) ctx=$w unk=1 ;; # a destination, a source port …
				esac
			done
			((lim)) && unk=1
			B01=0
			[[ $v == *ipv6* ]] && B01=1
			emit_u "$z#rich#$v" "$ra" in "$rpr" "${rp//:/-}" "$neg$rs" "" "rich rule" 1 "$B01" "$z" 0 1 "" "$v" "" "" "$unk"
			continue
		fi
		rich=0
		trim_to v "$line"
		case $v in
		"target: "*) tgt=${v#target: } ;;
		"services: "* | "services:")
			for w in ${v#services:}; do
				svc_spec "$w"
				b01 [ -z "$SPP" ]
				emit_u "$z#service#$w" allow in "$SPR" "$SPP" any "" "service $w" 1 0 "$z" 0 1 "" "service $w" "" "" "$B01"
			done
			;;
		"ports: "* | "ports:")
			for w in ${v#ports:}; do
				emit_u "$z#port#$w" allow in "${w#*/}" "${w%/*}" any "" "" 1 0 "$z" 0 1 "" "port $w"
			done
			;;
		"protocols: "*)
			for w in ${v#protocols:}; do
				emit_u "$z#protocol#$w" allow in "$w" "" any "" "protocol $w" 1 0 "$z" 0 1 "" "protocol $w"
			done
			;;
		"sources: "*)
			for w in ${v#sources:}; do
				emit_u "$z#source#$w" allow in any "" "$w" "" "source (whole zone)" 1 0 "$z" 0 1 "" "source $w"
			done
			;;
		"rich rules:"*) rich=1 ;;
		esac
	done <<<"$out"
	case $tgt in
	ACCEPT) a=allow ;; DROP) a=deny ;; *) a=reject ;;
	esac
	printf 'Z|%s|%s|%s\n' "$z" "$a" "$tgt"
}

scan_fwd() {
	local out z dz act line zones="" w lg sz="" iz="" dev="" sure=0 rt perm from=${NT_SSH_FROM#::ffff:}
	from=${from%%%*}
	bin_of firewall-cmd
	local fc=$BN
	out=$("${PRE[@]}" "$fc" --state 2>&1)
	if [[ $out != running* ]]; then
		printf 'S|off||||\n'
		printf 'N|firewalld is not running — t on the Firewall row starts it\n'
		return 0
	fi
	dz=$("${PRE[@]}" "$fc" --get-default-zone 2>/dev/null)
	dz=${dz%$'\r'}
	out=$("${PRE[@]}" "$fc" --get-active-zones 2>/dev/null)
	# The zone of this session: its address decides, then the interface back to it.
	if [[ -n $from ]]; then
		dev=$(ip route get "$from" ${NT_SSH_LADDR:+from "${NT_SSH_LADDR#::ffff:}"} 2>/dev/null | awk '{ for (i = 1; i < NF; i++) if ($i == "dev") { print $(i + 1); exit } }')
		[[ -z $dev ]] || sure=1
	fi
	while IFS= read -r line; do
		line=${line%$'\r'}
		case $line in
		*" sources: "*)
			((sure)) && for rt in ${line#*sources:}; do
				if nt_in_net "$from" "$rt"; then sz=${sz:-$w}; elif [[ $rt == *[!0-9A-Fa-f.:/]* || $rt == ??:??:??:??:??:?? ]]; then sure=0; fi
			done
			continue
			;;
		*" interfaces: "*)
			[[ -n $dev && " ${line#*interfaces:} " == *" $dev "* ]] && iz=$w
			continue
			;;
		"" | " "* | $'\t'*) continue ;;
		esac
		w=${line%% *}
		[[ " $zones " == *" $w "* ]] || zones+=" $w"
	done <<<"$out"
	[[ -n $dz && " $zones " != *" $dz "* ]] && zones+=" $dz"
	lg=$("${PRE[@]}" "$fc" --get-log-denied 2>/dev/null)
	printf 'S|on|||%s|%s\n' "${lg:-off}" "$dz"
	for z in $zones; do
		out=$("${PRE[@]}" "$fc" --list-all --zone="$z" 2>/dev/null)
		rt=$(fwd_list "$z" "$out")
		printf '%s\n' "$rt"
		((NT_SSH_IN)) || continue
		perm=$'\n'$(fwd_list "$z" "$("${PRE[@]}" "$fc" --permanent --list-all --zone="$z" 2>/dev/null)")$'\n'
		while IFS= read -r line; do
			[[ $line != U\|* || $perm == *$'\n'"$line"$'\n'* ]] && continue
			line=${line#U|}
			printf 'R|%s\n' "${line%%|*}"
		done <<<"$rt"
	done
	((sure)) && printf 'G|%s\n' "${sz:-${iz:-$dz}}"
}

scan_netsh() {
	local out line k v st pol log cur="" name="" en dir prof grp lip rip proto lport act prf=""
	local on=0 off=0
	out=$(nt_nopc netsh.exe advfirewall show currentprofile 2>/dev/null)
	while IFS= read -r line; do
		line=${line%$'\r'}
		case $line in *"Profile Settings:"*)
			cur=${line%% Profile*}
			break
			;;
		esac
	done <<<"$out"
	out=$(nt_nopc netsh.exe advfirewall show allprofiles 2>&1)
	if [[ $out != *"Profile Settings"* ]]; then
		printf 'S|unknown||||\n'
		printf 'N|%s\n' "${out%%$'\n'*}"
		return 0
	fi
	local pin="" pout="" lg=""
	while IFS= read -r line; do
		line=${line%$'\r'}
		case $line in
		*"Profile Settings:"*) prf=${line%% Profile*} ;;
		"State "*)
			v=${line##* }
			[[ $v == ON ]] && on=$((on + 1)) || off=$((off + 1))
			st=$v
			;;
		"Firewall Policy "*)
			v=${line##* }
			local i=${v%%,*} o=${v#*,}
			case $i in BlockInboundAlways) i="deny (always)" ;; BlockInbound) i=deny ;; *) i=allow ;; esac
			case $o in BlockOutbound) o=deny ;; *) o=allow ;; esac
			local so=off sc=r sa=""
			[[ $st == ON ]] && so=on sc=g
			[[ $prf == "$cur" ]] && sa=active
			printf 'T|prof:%s|%s profile|%s · in %s · out %s|%s|%s\n' "$prf" "$prf" "$so" "$i" "$o" "$sc" "$sa"
			if [[ $prf == "$cur" || -z $pin ]]; then pin=${i%% *} pout=$o; fi
			;;
		"LogDroppedConnections "*) [[ ${line##* } == Enable ]] && lg="dropped" ;;
		esac
	done <<<"$out"
	local s=on
	((off > 0)) && s=partial
	((on == 0)) && s=off
	printf 'S|%s|%s|%s|%s|%s\n' "$s" "$pin" "$pout" "${lg:-off}" "$cur"
	out=$(nt_nopc netsh.exe advfirewall firewall show rule name=all verbose 2>/dev/null)
	name=""
	local prog="" svc="" unk=0
	flush_rule() {
		[[ -n $name ]] || return 0
		act_norm "$act"
		local d=in m=0
		[[ $dir == Out ]] && d=out
		[[ $d == in && $en == Yes ]] && m=1
		local pr=any
		case $proto in TCP) pr=tcp ;; UDP) pr=udp ;; Any) pr=any ;; *) pr=$proto ;; esac
		[[ $lport == Any ]] && lport=""
		[[ $rip == Any ]] && rip=any
		# LocalSubnet, a range, a dotted mask: nobody compares those here.
		[[ $rip == any || ($rip != *[!0-9A-Fa-f.:/,]* && $rip != */*.*) ]] || unk=1
		local e1=0 pg="" sv=""
		[[ $en == Yes ]] && e1=1
		if [[ -n $prog && $prog != Any ]]; then
			pg=${prog//\\//}
			pg=${pg##*/}
			lc_to pg "$pg"
		fi
		# No program, no protocol, no port: an app-package (or per-user) rule;
		# netsh does not show that scope, so it never counts for a listener.
		[[ -z $prog && $proto == Any && (-z $lport || $lport == Any) ]] && pg="(app package / user scope)"
		[[ -n $svc && $svc != Any ]] && lc_to sv "$svc"
		[[ $sv == "*" ]] && sv="(any service)"
		emit_u "$name" "$AN" "$d" "$pr" "${lport// /}" "$rip" "" "$grp" "$e1" 0 "$grp" 0 "$m" "$prof" \
			"$name · $dir · $proto ${lport:-any} · from $rip · $act${pg:+ · program $pg}${sv:+ · service $sv}" "$pg" "$sv" "$unk"
	}
	while IFS= read -r line; do
		line=${line%$'\r'}
		case $line in
		"Rule Name:"*)
			flush_rule
			trim_to name "${line#Rule Name:}"
			en="" dir="" prof="" grp="" lip="" rip="" proto="" lport="" act="" prog="" svc="" unk=0
			;;
		"Enabled:"*) trim_to en "${line#*:}" ;;
		"Direction:"*) trim_to dir "${line#*:}" ;;
		"Profiles:"*) trim_to prof "${line#*:}" ;;
		"Grouping:"*) trim_to grp "${line#*:}" ;;
		"RemoteIP:"*) trim_to rip "${line#*:}" ;;
		"Protocol:"*) trim_to proto "${line#*:}" ;;
		"LocalPort:"*) trim_to lport "${line#*:}" ;;
		"Action:"*) trim_to act "${line#*:}" ;;
		"LocalIP:"* | "RemotePort:"* | "InterfaceTypes:"*) [[ $line == *[[:space:]]Any* ]] || unk=1 ;;
		"Program:"*) trim_to prog "${line#*:}" ;;
		"Service:"*) trim_to svc "${line#*:}" ;;
		esac
	done <<<"$out"
	flush_rule
	return 0
}

scan_macos() {
	local alf out g=off st="" bl="" lg="" line path act pf="" v
	bin_of alf
	alf=$BN
	out=$("$alf" --getglobalstate 2>&1)
	case $out in *"State = 1"* | *"State = 2"* | *"is enabled"*) g=on ;; esac
	out=$("$alf" --getstealthmode 2>&1)
	case $out in *" on"* | *"enabled"*) st=on ;; *) st=off ;; esac
	out=$("$alf" --getblockall 2>&1)
	case $out in *"DISABLED"* | *"disabled"* | *" off"*) bl=off ;; *"ENABLED"* | *"enabled"* | *" on"*) bl=on ;; *) bl=off ;; esac
	out=$("$alf" --getloggingmode 2>&1)
	case $out in *" on"* | *"enabled"* | *"throttled"*) lg=on ;; *) lg=off ;; esac
	local pin=allow
	[[ $bl == on ]] && pin=deny
	printf 'S|%s|%s|allow|%s|\n' "$g" "$pin" "$lg"
	local c1=d c2=d
	[[ $st == on ]] && c1=g
	[[ $bl == on ]] && c2=y
	printf 'T|stealth|Stealth mode|%s|%s|no answer to pings and closed-port probes\n' "$st" "$c1"
	printf 'T|blockall|Block all incoming|%s|%s|only essential services get in\n' "$bl" "$c2"
	out=$("$alf" --listapps 2>&1)
	path=""
	while IFS= read -r line; do
		line=${line%$'\r'}
		case $line in
		[0-9]*" : "*)
			trim_to path "${line#*: }"
			;;
		*"Allow incoming"* | *"Block incoming"*)
			[[ -n $path ]] || continue
			act=allow
			[[ $line == *Block* ]] && act=deny
			emit_u "app:$path" "$act" in any "" any "" "${path##*/}" 1 0 app 0 1 "" "$path"
			path=""
			;;
		esac
	done <<<"$out"
	if bin_of pfctl; then
		out=$("${PRE[@]}" "$BN" -s info 2>/dev/null)
		case $out in *"Status: Enabled"*) pf=enabled ;; *"Status: Disabled"*) pf=disabled ;; *) pf="needs root" ;; esac
		printf 'T|pf|Packet filter (pf)|%s|d|read only here: pfctl -sr\n' "$pf"
		if [[ $pf == enabled ]]; then
			local n=0 pend="" hit
			out=$("${PRE[@]}" "$BN" -v -s rules 2>/dev/null)
			# -v: each rule is followed by "  [ Evaluations: 9  Packets: 3  Bytes: … ]"
			while IFS= read -r line; do
				hit=""
				if [[ $line == [[:space:]]*"["* ]]; then
					[[ $line == *" Packets: "* ]] || continue
					hit=${line#* Packets: }
					trim_to hit "$hit"
					hit=${hit%% *}
				fi
				if [[ -z $hit ]]; then v=$pend pend=$line; else v=$pend pend=""; fi
				line=$v
				[[ -n $line ]] || continue
				n=$((n + 1))
				act=other
				case $line in pass*) act=allow ;; block*) act=deny ;; esac
				local pp="" pr=any
				[[ $line == *" proto tcp"* ]] && pr=tcp
				[[ $line == *" proto udp"* ]] && pr=udp
				[[ $line == *" port = "* ]] && pp=${line#* port = } && pp=${pp%% *}
				local pd=in
				[[ $line == *" out "* ]] && pd=out
				emit_u "pf:$n" "$act" "$pd" "$pr" "$pp" any "" "pf rule $n" 1 0 pf 0 0 "" "$line" "" "" 0 "" "$hit"
			done <<<"$out"$'\n'
		fi
	fi
}

# --- Docker: ports that are published past the firewall ------------------------
# A published port is rewritten (DNAT) before the incoming rules are looked at and
# then forwarded, so ufw, firewalld zones and INPUT rules never see it. What counts
# are the rules in the kernel: they are read, and docker is asked (reading only, and
# only at its local socket) for the names. Docker's own place for rules is the chain
# DOCKER-USER; after the rewrite a packet has the port of the container, so a rule has
# to ask conntrack for the published one (--ctorigdstport).
virt_if() { # interface : 0 = a bridge or a tunnel of this machine, not the way in
	case $1 in lo | docker* | br-* | virbr* | veth* | podman* | cni* | flannel* | cali* | lxc* | lxd* | vnet*) return 0 ;; esac
	return 1
}

host_facts() { # -> I| line: 1 when IPv6 reaches further than the local link, outside interfaces, uptime in s
	local a scope dev i6=0 ifs="" up=""
	if [[ -r /proc/net/if_inet6 ]]; then
		while read -r a _ _ scope _ dev; do
			[[ $scope == 00 ]] && ! virt_if "$dev" && i6=1
		done </proc/net/if_inet6
	fi
	for a in /sys/class/net/*; do
		[[ -e $a ]] || continue
		dev=${a##*/} scope=""
		{ read -r scope <"$a/operstate"; } 2>/dev/null
		[[ $scope != down && $scope != notpresent ]] || continue
		[[ $dev == bonding_masters ]] || virt_if "$dev" || ifs+=" $dev"
	done
	[[ -r /proc/uptime ]] && read -r up _ </proc/uptime
	DK_IFS=${ifs# }
	printf 'I|%s|%s|%s\n' "$i6" "${ifs# }" "${up%%.*}"
}

dk_hit() { # rule text, proto, host ip ("" = any), port, container ip, container port -> 0 when a new connection from outside may match ; DM 1 = only perhaps, DS its source, DT its target, DO 1 = it names the bridge it goes out to
	local t=$1 proto=$2 hip=$3 port=$4 cip=$5 cport=$6 i w neg="" x
	local -a a
	DM=0 DS="" DT="" DO=0
	if [[ $t == *\"* ]]; then
		split_words "$t"
		a=("${WORDS[@]}")
	else read -r -a a <<<"$t"; fi
	for ((i = 2; i < ${#a[@]}; i++)); do
		w=${a[$((i + 1))]:-}
		case ${a[$i]} in
		"!")
			neg="!"
			continue
			;;
		-p) if [[ -n $neg ]]; then DM=1; else case $w in "$proto" | all) ;; tcp | udp | icmp* | ipv6-icmp) return 1 ;; *) DM=1 ;; esac; fi ;;
		-i)
			if virt_if "$w"; then
				[[ -n $neg ]] || return 1
			else
				x=1 # 1 every way in, 0 none of them, 2 some
				local d n=0 m=0
				for d in $DK_IFS; do
					n=$((n + 1))
					if [[ $d == "$w" ]] || [[ $w == *+ && $d == "${w%+}"* ]]; then m=$((m + 1)); fi
				done
				((m == n && n > 0)) || x=2
				((m == 0)) && x=0
				[[ -n $neg ]] && case $x in 1) x=0 ;; 0) x=1 ;; esac
				((x)) || return 1
				((x == 1)) || DM=1
			fi
			;;
		-o) DM=1 DO=1 ;;
		-s)
			any_src "$w" || DS=$neg$w
			;;
		-d)
			if nt_in_net "$cip" "$w"; then [[ -z $neg ]] || return 1; else [[ -n $neg ]] || return 1; fi
			;;
		--dport | --dports)
			if port_in "$cport" "$w"; then [[ -z $neg ]] || return 1; else [[ -n $neg ]] || return 1; fi
			;;
		--ctorigdstport)
			if port_in "$port" "$w"; then [[ -z $neg ]] || return 1; else [[ -n $neg ]] || return 1; fi
			;;
		--ctorigdst)
			if [[ -z $hip ]]; then DM=1; elif nt_in_net "$hip" "$w"; then [[ -z $neg ]] || return 1; else [[ -n $neg ]] || return 1; fi
			;;
		--ctdir)
			[[ $neg$w == ORIGINAL || $neg$w == !REPLY ]] || return 1
			;;
		--ctstate | --state)
			case ",$w," in *,NEW,* | *,DNAT,*) [[ -z $neg ]] || return 1 ;; *) [[ -n $neg ]] || return 1 ;; esac
			;;
		-m) case $w in tcp | udp | multiport | conntrack | state | comment) ;; *) DM=1 ;; esac ;;
		--comment) ;;
		-c)
			i=$((i + 2))
			neg=""
			continue
			;;
		-j | -g)
			DT=$w
			break
			;;
		*)
			DM=1
			continue
			;;
		esac
		neg=""
		i=$((i + 1))
	done
	return 0
}

dk_walk() { # chain depth proto hip port cip cport -> DV open | closed | "" (falls through) ; DX the sources that get in, DQ 1 = something may stop it, DA 1 = something may let it in
	local c=$1 d=$2 i n=${#DF_T[@]} m src t
	shift 2
	DV=""
	((d < 12)) || {
		DQ=1
		return 0
	}
	for ((i = 0; i < n; i++)); do
		[[ ${DF_C[$i]} == "$c" ]] || continue
		dk_hit "${DF_T[$i]}" "$@" || continue
		m=$DM src=$DS t=$DT
		# From here on Docker's own rules decide, and they let a published port in.
		if [[ $t == DOCKER* && $t != DOCKER-USER ]] || [[ $c == FORWARD && $t == ACCEPT && $DO == 1 ]]; then
			DV=open
			return 0
		fi
		case $t in
		ACCEPT | RETURN)
			if ((m)) || [[ $src == "!"* ]] || [[ $t == RETURN && -n $src && $c != DOCKER-USER ]]; then
				DA=1
			elif [[ -n $src ]]; then
				DX+=" $src"
			else
				[[ $t == RETURN ]] || DV=open
				return 0
			fi
			;;
		DROP | REJECT)
			if ((m)); then DQ=1; elif [[ $src == "!"* ]]; then
				DX+=" ${src#!}" DV=closed
				return 0
			elif [[ -z $src ]]; then
				DV=closed
				return 0
			fi # one address less: still open to the others
			;;
		"") ;;
		*)
			case " $NO_VERDICT " in *" $t "*) continue ;; esac
			[[ $DF_N == *" $t "* ]] || { # NFQUEUE, a module …
				DQ=1
				continue
			}
			local x0=$DX
			dk_walk "$t" $((d + 1)) "$@"
			if ((m)) || [[ -n $src ]]; then # only some of them went there
				[[ $DV == closed || $DX != "$x0" ]] && DQ=1
				DV="" DX=$x0
			elif [[ -n $DV ]]; then return 0; fi
			;;
		esac
	done
	DV=""
	return 0
}

dk_judge() { # proto hip port cip cport -> DV open | closed | maybe, DX
	DX="" DQ=$DK_Q DA=0
	dk_walk FORWARD 0 "$@"
	[[ -n $DV ]] || { [[ $DF_P == ACCEPT ]] && DV=open || DV=closed; }
	if [[ $DV == open && $DQ == 1 ]] || [[ $DV == closed && $DA == 1 ]]; then DV=maybe; fi
	DX=${DX# }
}

dk_filter() { # output of iptables -v -S -> DF_C, DF_T (its rules), DF_N (its chains), DF_P the forward policy
	local l w
	DF_C=() DF_T=() DF_N=" " DF_P=ACCEPT
	while IFS= read -r l; do
		case $l in
		"-P FORWARD "*) read -r _ _ DF_P _ <<<"$l" ;;
		"-N "*) DF_N+="${l#-N } " ;;
		"-A "*)
			w=${l#-A }
			DF_C+=("${w%% *}")
			DF_T+=("$l")
			;;
		esac
	done <<<"$1"
}

dk_name() { # proto port hip : the container that publishes it -> DN
	local l n p h hp
	DN=""
	while IFS='|' read -r n p h hp; do
		[[ ${p#*/} == "$1" && $hp == "$2" ]] || continue
		DN=${n#/}
		[[ -z $3 || $h == "$3" ]] && return 0
	done <<<"$DK_NAMES"
}

dk_port() { # fam proto hip port to : one DNAT rule -> a D| line
	local fam=$1 proto=$2 hip=${3%/*} port=$4 to=$5 cip cport v
	cport=${to##*:} cip=${to%:*}
	cip=${cip#[}
	cip=${cip%]}
	[[ $port =~ ^[0-9]+$ && $cport =~ ^[0-9]+$ ]] || return 0
	any_src "$hip" && hip=""
	dk_name "$proto" "$port" "$hip"
	case $hip in
	127.* | ::1) DV=local DX="" ;;
	*)
		if ((DK_STRICT)); then DV=closed DX=""; else dk_judge "$proto" "$hip" "$port" "$cip" "$cport"; fi
		;;
	esac
	printf 'D|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$fam" "$proto" "$hip" "$port" "$cip" "$cport" "$DN" "$DV" "$DX"
}

dk_nat() { # fam, output of iptables -t nat -S : its DNAT rules
	local l i p h to hip
	local -a a
	while IFS= read -r l; do
		case $l in "-A DOCKER "*" -j DNAT "* | "-A DOCKER-INGRESS "*" -j DNAT "*) ;; *) continue ;; esac
		read -r -a a <<<"$l"
		p="" h="" to="" hip=""
		for ((i = 2; i < ${#a[@]}; i++)); do
			case ${a[$i]} in
			-p) p=${a[$((i + 1))]:-} ;;
			--dport) h=${a[$((i + 1))]:-} ;;
			-d) hip=${a[$((i + 1))]:-} ;;
			--to-destination) to=${a[$((i + 1))]:-} ;;
			esac
		done
		dk_port "$1" "$p" "$hip" "$h" "$to"
	done <<<"$2"
}

dk_nft() { # fam, nft's listing of docker-bridges : its DNAT rules
	local l i p h to hip
	local -a a
	while IFS= read -r l; do
		[[ $l == *" dnat to "* ]] || continue
		read -r -a a <<<"$l"
		p="" h="" to="" hip=""
		for ((i = 0; i < ${#a[@]}; i++)); do
			case ${a[$i]} in
			tcp | udp) [[ ${a[$((i + 1))]:-} == dport ]] && p=${a[$i]} h=${a[$((i + 2))]:-} ;;
			daddr) hip=${a[$((i + 1))]:-} ;;
			dnat) to=${a[$((i + 2))]:-} ;;
			esac
		done
		dk_port "$1" "$p" "$hip" "$h" "$to"
	done <<<"$2"
}

dk_foreign() { # nft ruleset : 0 when a chain that is neither iptables', firewalld's nor Docker's may stop forwarded traffic
	local l t own=1 on=0
	while IFS= read -r l; do
		trim_to t "$l"
		case $t in
		"table "*)
			own=0 on=0
			case $t in "table ip filter "* | "table ip6 filter "* | "table ip raw "* | "table ip6 raw "* | "table ip mangle "* | "table ip6 mangle "* | "table ip nat "* | "table ip6 nat "* | "table inet firewalld "* | *" docker-bridges "*) own=1 ;; esac
			;;
		"chain "*) on=0 ;;
		"type filter hook forward "* | "type filter hook prerouting "* | "type filter hook ingress "*)
			((own)) && continue
			on=1
			[[ $t == *"policy drop"* ]] && return 0
			;;
		*) ((on)) && [[ " $t " == *" drop "* || " $t " == *" reject "* || " $t " == *" jump "* || " $t " == *" goto "* || " $t " == *" vmap "* ]] && return 0 ;;
		esac
	done <<<"$1"
	return 1
}

scan_docker() { # -> O|state|engine|iptables|ip6tables|driver|note , D| lines and the rules of DOCKER-USER (U|)
	local sock=${FW_DOCKER_SOCK:-/var/run/docker.sock} dk="" out ver="" os="" b n4="" f4="" n6="" f6="" b4="" b6="" drv="" note="" nft="" ids l q6
	local DK_NAMES="" DK_Q=0 DK_STRICT=0
	local -a DF_C DF_T
	if fw_win || fw_mac; then
		command -v docker >/dev/null 2>&1 && printf 'O|vm|||||\n'
		return 0
	fi
	findx docker && dk=$FX
	[[ -n $dk || -S $sock ]] || findx dockerd || return 0
	if ((! ROOTOK)); then
		printf 'O|unknown|||||needs root to read the rules of Docker\n'
		return 0
	fi
	if [[ -n $dk && -S $sock ]]; then
		out=$(ut_tmo 8 "${PRE[@]}" "$dk" -H "unix://$sock" info --format '{{.ServerVersion}}|{{.OperatingSystem}}' 2>/dev/null) || out=""
		IFS='|' read -r ver os <<<"${out%%$'\n'*}"
		if [[ $os == *"Docker Desktop"* ]]; then
			printf 'O|vm|%s||||\n' "$ver"
			return 0
		fi
		if [[ -n $ver ]]; then
			ids=$(ut_tmo 8 "${PRE[@]}" "$dk" -H "unix://$sock" ps -q --no-trunc 2>/dev/null)
			# shellcheck disable=SC2086
			[[ -z $ids ]] || DK_NAMES=$(ut_tmo 12 "${PRE[@]}" "$dk" -H "unix://$sock" inspect --format \
				'{{$n := .Name}}{{range $p, $b := .NetworkSettings.Ports}}{{range $b}}{{$n}}|{{$p}}|{{.HostIp}}|{{.HostPort}}{{println}}{{end}}{{end}}' $ids 2>/dev/null)
			DK_NAMES=${DK_NAMES//|0.0.0.0|/||}
			DK_NAMES=${DK_NAMES//|::|/||}
		else note="Docker does not answer: ports are shown without the container's name"; fi
	fi
	# Docker uses the iptables in its PATH; the other variant has tables of its own.
	for b in iptables iptables-legacy iptables-nft; do
		findx "$b" || continue
		l=$("${PRE[@]}" "$FX" -t nat -S 2>/dev/null) || {
			[[ $b != iptables ]] || note=iptables
			continue
		}
		[[ $'\n'$l == *$'\n'"-N DOCKER"$'\n'* ]] || continue
		n4=$l b4=$FX
		f4=$("${PRE[@]}" "$b4" -v -S 2>/dev/null) || b4=""
		[[ -n $b4 ]] && findx "ip6${b#ip}" && b6=$FX && f6=$("${PRE[@]}" "$b6" -v -S 2>/dev/null) && n6=$("${PRE[@]}" "$b6" -t nat -S 2>/dev/null)
		drv=iptables
		break
	done
	if findx nft; then
		b=$FX
		nft=$("${PRE[@]}" "$b" list ruleset 2>/dev/null)
		if [[ -z $drv && $nft == *"table ip docker-bridges "* ]]; then
			drv=nftables
			n4=$("${PRE[@]}" "$b" list table ip docker-bridges 2>/dev/null)
			n6=$("${PRE[@]}" "$b" list table ip6 docker-bridges 2>/dev/null)
		fi
		dk_foreign "$nft" && DK_Q=1
	fi
	if [[ $drv == iptables && -z $b4 ]] || [[ -z $drv && $note == iptables ]]; then
		printf 'O|unknown|%s||||iptables could not be read, so nothing is known about the ports Docker publishes\n' "$ver"
		return 0
	fi
	if [[ -z $drv ]]; then
		# No rules of its own: nothing is rewritten, docker-proxy is a listener like any other.
		if [[ -n $DK_NAMES ]]; then note="Docker makes no firewall rules here: its ports follow the rules of this machine"; fi
		b=none
		[[ -n $ver ]] || b=stopped
		printf 'O|%s|%s||||%s\n' "$b" "$ver" "$note"
		return 0
	fi
	if [[ $BKC == firewalld ]] && ((FWD_RUN)) && [[ -r /etc/firewalld/firewalld.conf ]]; then
		while IFS= read -r l; do case $l in [Ss]trict[Ff]orward[Pp]orts=[Yy]es*) DK_STRICT=1 ;; esac done </etc/firewalld/firewalld.conf
	fi
	if [[ $drv == nftables ]]; then
		# An iptables forward chain is asked as well; an accept in one is not the last word.
		findx iptables && f4=$("${PRE[@]}" "$FX" -v -S FORWARD 2>/dev/null)
		[[ $f4 == *"-P FORWARD DROP"* || $f4 == *$'\n'"-A "* ]] && DK_Q=1
		f4="" b4="" b6=""
	fi
	q6=$f6
	[[ $'\n'$f4 == *$'\n'"-N DOCKER-USER"* && $f4 == *"-A FORWARD "*"-j DOCKER-USER"* ]] || b4=""
	[[ $'\n'$f6 == *$'\n'"-N DOCKER-USER"* && $f6 == *"-A FORWARD "*"-j DOCKER-USER"* ]] || b6=""
	printf 'O|%s|%s|%s|%s|%s|%s\n' "on$DK_STRICT" "$ver" "$b4" "$b6" "$drv" "$note"
	dk_filter "$f4"
	if [[ $drv == nftables ]]; then dk_nft 4 "$n4"; else dk_nat 4 "$n4"; fi
	dk_filter "$q6"
	if [[ $drv == nftables ]]; then dk_nft 6 "$n6"; else dk_nat 6 "$n6"; fi
	# With the iptables backend its rules are in the list already.
	bin_of iptables
	[[ $BKC == iptables && $b4 == "$BN" ]] && return 0
	for l in "4$f4" "6$f6"; do
		[[ $l == 4* && -n $b4 ]] || [[ $l == 6* && -n $b6 ]] || continue
		out=""
		while IFS= read -r b; do [[ $b == "-A DOCKER-USER "* ]] && out+=$b$'\n'; done <<<"${l#?}"
		[[ -z $out ]] || ipt_one "${l%"${l#?}"}" "$out"
	done
}

scan_job() {  # -> B, S/T/U/H/Z/Q, L, P lines
	prog_total 4 # the fourth step is scan_full's
	local note=""
	FWD_RUN=0
	detect_bins
	root_pre
	if [[ " $AVAIL " == *" firewalld "* ]]; then
		bin_of firewall-cmd
		[[ $("${PRE[@]}" "$BN" --state 2>/dev/null) == running* ]] && FWD_RUN=1
	fi
	choose_bk
	if fw_win; then
		local adm=0
		if declare -F nt_is_admin >/dev/null; then nt_is_admin && adm=1; else net session >/dev/null 2>&1 && adm=1; fi
		ROOTOK=$adm
	fi
	printf 'B|%s|%s|%s|%s|%s\n' "$BKC" "$AVAIL" "$ROOTOK" "$BINS" "$note"
	fw_win || host_facts
	prog_step
	case $BKC in
	ufw) scan_ufw ;;
	firewalld) scan_fwd ;;
	nft) scan_nft ;;
	iptables) scan_ipt ;;
	netsh) scan_netsh ;;
	macos) scan_macos ;;
	*) printf 'E|no firewall tool found (ufw, firewalld, nft, iptables)\n' ;;
	esac
	[[ $BKC == none ]] || scan_docker
	prog_step
	sshd_ports
	if [[ -n ${_PT_LIB_LOADED:-} ]]; then
		local out line
		if out=$(pt_collect ${PRE[@]+"${PRE[@]}"} 2>/dev/null); then
			while IFS= read -r line; do
				case $line in L\|*) printf '%s\n' "$line" ;; esac
			done <<<"$out"
		fi
	fi
	prog_step
	return 0
}

# --- Applying the scan (fork-free) ----------------------------------------------
scan_apply() { # stdin: scan_job output
	local tag a b c d e f g h i j k l m n o q w y z cc got=0 v x
	for v in $VARS; do unset "$v"; done
	VARS=""
	T_KEY=() T_LBL=() T_VAL=() T_CODE=() T_HINT=()
	U_ID=() U_ACT=() U_DIR=() U_PROTO=() U_PORTS=() U_SRC=() U_IF=() U_CMT=()
	U_EN=() U_V6=() U_GRP=() U_CATCH=() U_MAIN=() U_RAW=() U_PROF=() U_PROG=() U_SVC=() U_UNK=() U_JMP=() U_CNT=() U_SHD=() U_PAR=()
	D_FAM=() D_PROTO=() D_IP=() D_PORT=() D_CIP=() D_CPORT=() D_NAME=() D_VERD=() D_SRC=()
	DK_ST="" DK_VER="" DK_IPT="" DK_IPT6="" DK_DRV="" DK_NOTE="" DK_STRICT=0 IP6_ON=0 DK_IFS="" CNT_UP="" GAP6=0
	H_KEY=() H_HOOK=() H_POL=()
	X_PROTO=() X_PORT=() X_ADDRS=() X_NAME=() X_PID=() X_SC=() X_LC=() X_SVCS=()
	local -a zt=()
	Z_KEY=() Z_POL=() POL_IN6="" POL_OUT6="" SES_ZONE="" RT_IDX=" "
	FW_ON="" POL_IN="" POL_OUT="" LOGV="" BK_NOTE="" NEED_ROOT=0 ZONE="" NFT_T="" NFT_TO="" PROFILE="" PROF_OFF=0
	SSHD_PORTS=22
	while IFS='|' read -r tag a b c d e f g h i j k l m n o q w y z cc; do
		case $tag in
		I) IP6_ON=${a:-0} DK_IFS=$b CNT_UP=$c ;;
		O)
			DK_ST=$a DK_VER=$b DK_IPT=$c DK_IPT6=$d DK_DRV=$e DK_NOTE=$f
			case $a in on1) DK_ST=on DK_STRICT=1 ;; on0) DK_ST=on ;; esac
			;;
		D)
			D_FAM+=("$a")
			D_PROTO+=("$b")
			D_IP+=("$c")
			D_PORT+=("$d")
			D_CIP+=("$e")
			D_CPORT+=("$f")
			D_NAME+=("$g")
			D_VERD+=("$h")
			D_SRC+=("$i")
			;;
		E)
			BK=none BK_NOTE=$a got=1
			;;
		B)
			BK=$a AVAIL=$b ROOTOK=${c:-0} BINS=$d got=1
			[[ -n $e ]] && BK_NOTE=$e
			fw_win && ADMIN=${c:-0}
			;;
		S)
			FW_ON=$a POL_IN=$b POL_OUT=$c LOGV=$d
			case $BK in
			firewalld) ZONE=$e ;;
			nft) NFT_T=$e ;;
			netsh) PROFILE=$e ;;
			esac
			;;
		N)
			BK_NOTE=$a
			[[ $a == *root* ]] && NEED_ROOT=1
			;;
		T)
			T_KEY+=("$a")
			T_LBL+=("$b")
			T_VAL+=("$c")
			T_CODE+=("${d:-d}")
			T_HINT+=("$e")
			[[ $a == targetout ]] && NFT_TO=$c
			[[ $a == ipv6 && $c == no ]] && POL_IN6=closed
			;;
		Q)
			case $a in INPUT) POL_IN=$b ;; OUTPUT) POL_OUT=$b ;; INPUT6) POL_IN6=$b ;; OUTPUT6) POL_OUT6=$b ;; esac
			;;
		Z)
			Z_KEY+=("$a")
			Z_POL+=("$b")
			zt+=("$c")
			[[ $a == "$ZONE" ]] && POL_IN=$b
			;;
		H)
			H_KEY+=("$a")
			H_HOOK+=("$b")
			act_norm "$c"
			H_POL+=("$AN")
			;;
		U)
			U_ID+=("$a")
			U_ACT+=("$b")
			U_DIR+=("$c")
			U_PROTO+=("${d:-any}")
			U_PORTS+=("$e")
			U_SRC+=("${f:-any}")
			U_IF+=("$g")
			U_CMT+=("$h")
			U_EN+=("${i:-1}")
			U_V6+=("${j:-0}")
			U_GRP+=("$k")
			U_CATCH+=("${l:-0}")
			U_MAIN+=("${m:-1}")
			U_PROF+=("$n")
			U_RAW+=("$o")
			U_PROG+=("$q")
			U_SVC+=("$w")
			U_UNK+=("${y:-0}")
			U_JMP+=("${z:-}")
			if [[ $BK == nft && -z $cc && $o == *"counter packets "* ]]; then
				cc=${o#*counter packets }
				cc=${cc%% *}
			fi
			[[ $cc =~ ^[0-9]{1,18}$ ]] || cc=""
			U_CNT+=("$cc")
			;;
		L)
			# a=proto b=fam c=addr d=port e=pid f=name
			v="_FX_${a}_${d}"
			if [[ -n ${!v:-} ]]; then
				x=${!v}
				[[ " ${X_ADDRS[$x]} " == *" $c "* ]] || X_ADDRS[x]+=" $c"
			else
				x=${#X_PORT[@]}
				printf -v "$v" '%s' "$x"
				VARS+=" $v"
				X_PROTO+=("$a")
				X_PORT+=("$d")
				X_ADDRS+=("$c")
				X_NAME+=("$f")
				X_PID+=("$e")
				X_SC+=(loopback)
				lc_to v "$f"
				X_LC+=("$v")
				lc_to v "$h"
				X_SVCS+=("$v")
			fi
			pt_scope "$c"
			case $PT_SC:${X_SC[$x]} in
			any:*) X_SC[x]=any ;;
			public:loopback | public:lan) X_SC[x]=public ;;
			lan:loopback) X_SC[x]=lan ;;
			esac
			;;
		P) SSHD_PORTS=$a ;;
		G) SES_ZONE=$a ;;
		R) for ((x = 0; x < ${#U_ID[@]}; x++)); do [[ ${U_ID[$x]} == "$a" ]] && RT_IDX+="$x "; done ;;
		esac
	done
	# An sshd that runs on a port its config does not name.
	for ((x = 0; x < ${#X_PORT[@]}; x++)); do
		case ${X_NAME[$x]} in sshd | sshd.exe) ;; *) continue ;; esac
		[[ ${X_SC[$x]} == loopback || " $SSHD_PORTS " == *" ${X_PORT[$x]} "* ]] || SSHD_PORTS+=" ${X_PORT[$x]}"
	done
	for ((x = 0; x < ${#T_KEY[@]}; x++)); do
		[[ ${T_KEY[$x]} == "prof:$PROFILE" && ${T_VAL[$x]} == off* ]] && PROF_OFF=1
	done
	# firewalld zones become status rows (the default zone is where changes go)
	for ((x = 0; x < ${#Z_KEY[@]}; x++)); do
		T_KEY+=("zone:${Z_KEY[$x]}")
		T_LBL+=("Zone ${Z_KEY[$x]}")
		v="target ${zt[$x]:-default}"
		[[ ${Z_KEY[$x]} == "$ZONE" ]] && v+=" · default zone"
		T_VAL+=("$v")
		if [[ ${Z_POL[$x]} == allow ]]; then T_CODE+=(r); else T_CODE+=(g); fi
		T_HINT+=("Enter cycles the zone target: default (reject) · DROP · ACCEPT")
	done
	case $BK in
	ufw) EXT=tgz ;; firewalld) EXT=tgz ;; nft) EXT=nft ;; iptables) EXT=v4 ;; netsh) EXT=wfw ;; macos) EXT=alf ;; *) EXT="" ;;
	esac
	((got)) || return 1
	return 0
}

# Parsing a few hundred rules and checking every listener against them takes
# seconds on Windows, so the TUI's scan job does it all and hands over finished
# arrays: one line per variable, array values joined with \037. Splitting such
# a line is about ten times faster than a `read` per rule.
FW_VALS="BK BK_NOTE AVAIL ROOTOK BINS ADMIN FW_ON POL_IN POL_OUT POL_IN6 POL_OUT6 SES_ZONE RT_IDX LOGV NEED_ROOT ZONE NFT_T NFT_TO PROFILE PROF_OFF
SSHD_PORTS EXT DK_ST DK_VER DK_IPT DK_IPT6 DK_DRV DK_NOTE DK_STRICT IP6_ON DK_IFS CNT_UP GAP6 TA_ALLOW TA_LIMIT TA_DENY TA_REJ TA_OTH TA_OFF TE_R TE_U TE_O TE_B TE_L TE_I TE_K TE_Y"
FW_ARRS="Z_KEY Z_POL T_KEY T_LBL T_VAL T_CODE T_HINT U_ID U_ACT U_DIR U_PROTO U_PORTS U_SRC U_IF U_CMT U_EN U_V6
U_GRP U_CATCH U_MAIN U_RAW U_PROF U_PROG U_SVC U_UNK U_JMP H_KEY H_HOOK H_POL X_PROTO X_PORT X_ADDRS X_NAME X_PID
X_SC X_LC X_SVCS E_PORT E_PROTO E_NAME E_VERD E_CODE E_RULE E_LI E_WHY E_DK U_CNT U_SHD U_PAR
D_FAM D_PROTO D_IP D_PORT D_CIP D_CPORT D_NAME D_VERD D_SRC PR_HAVE PR_TOT TG_NAME TG_N
TG_HL U_GI U_POS U_HIT"

scan_full() { # the TUI's job: scan, parse, derive -> V|name|value and A|name|v<US>v<US>
	local n
	local -a a
	scan_job >"$BG_OUT.raw"
	scan_apply <"$BG_OUT.raw" || return 0
	derive
	for n in $FW_VALS; do printf 'V|%s|%s\n' "$n" "${!n}"; done
	local IFS=$' \n\037'
	for n in $FW_ARRS; do
		eval "a=(\${$n[@]+\"\${$n[@]}\"})"
		printf 'A|%s|' "$n"
		((${#a[@]})) && printf '%s\037' "${a[@]}"
		printf '\n'
	done
	prog_step
}

full_apply() { # file with scan_full's output -> the arrays (fork-free on bash 5.2+); 1 when incomplete
	local line n v got=0
	local IFS=$'\n'
	local -a ln
	set -f
	ln=($(<"$1"))
	IFS=$'\037'
	for line in ${ln[@]+"${ln[@]}"}; do
		n=${line#?|}
		v=${n#*|}
		n=${n%%|*}
		case $line in
		V\|*) printf -v "$n" '%s' "$v" ;;
		A\|*) eval "$n=(\$v)" ;;
		esac
		got=$n
	done
	set +f
	[[ $got == U_HIT ]]
}

load_backups() { # -> K_FILE (this backend's backups, newest first; no fork)
	local f
	local -a all=()
	K_FILE=()
	[[ -n $EXT && -d $BACKUP_DIR ]] || return 0
	for f in "$BACKUP_DIR/$BK"-*."$EXT"; do
		[[ -f $f ]] && all+=("$f")
	done
	for ((f = ${#all[@]} - 1; f >= 0; f--)); do K_FILE+=("${all[$f]}"); done
}

load_presets() {
	local line n d r own
	PR_NAME=() PR_DESC=() PR_RULES=() PR_OWN=()
	for line in "${PRESETS_BUILTIN[@]}"; do
		IFS='|' read -r n d r <<<"$line"
		PR_NAME+=("$n")
		PR_DESC+=("$d")
		PR_RULES+=("$r")
		PR_OWN+=(0)
	done
	[[ -r $PRESETS_FILE ]] || return 0
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		case $line in "" | "#"*) continue ;; esac
		IFS='|' read -r n d r <<<"$line"
		[[ -n $n && -n $r ]] || continue
		PR_NAME+=("$n")
		PR_DESC+=("${d:-custom preset}")
		PR_RULES+=("$r")
		PR_OWN+=(1)
	done <"$PRESETS_FILE"
}

# --- The evaluator: would a new inbound packet get in? (fork-free) ------------
port_in() { # port spec -> 0 when the spec covers the port ("" / any = every port)
	local p=$1 s=$2 x a b
	[[ -z $s || $s == any || $s == Any ]] && return 0
	[[ $s == app ]] && return 1
	s=${s//:/-}
	local IFS=,
	for x in $s; do
		x=${x// /}
		if [[ $x == *-* ]]; then
			a=${x%-*} b=${x#*-}
			[[ $a =~ ^[0-9]+$ && $b =~ ^[0-9]+$ ]] && ((p >= a && p <= b)) && return 0
		else
			[[ $x == "$p" ]] && return 0
		fi
	done
	return 1
}

ip4_int() { # a.b.c.d -> IPI; 1 when not IPv4
	local a b c d
	IFS=. read -r a b c d <<<"$1"
	[[ $a =~ ^[0-9]+$ && $b =~ ^[0-9]+$ && $c =~ ^[0-9]+$ && $d =~ ^[0-9]+$ ]] || return 1
	IPI=$(((a << 24) + (b << 16) + (c << 8) + d))
}

src_in() { # address rule-source -> 0 when the rule's source covers the address
	local ip=$1 s=$2 net bits m ni
	any_src "$s" && return 0
	[[ -n $ip ]] || return 1 # "anyone": a restricted rule does not cover it
	[[ $s == "$ip" || $s == "$ip/32" || $s == "$ip/128" ]] && return 0
	local IFS=,
	for s in $s; do
		if [[ $ip == *:* ]]; then
			nt_in_net "$ip" "$s" && return 0
			continue
		fi
		[[ $s == */* ]] || {
			[[ $s == "$ip" ]] && return 0
			continue
		}
		net=${s%/*} bits=${s#*/}
		ip4_int "$net" || continue
		ni=$IPI
		ip4_int "$ip" || continue
		[[ $bits =~ ^[0-9]+$ ]] && ((bits <= 32)) || continue
		((bits == 0)) && return 0
		m=$(((0xFFFFFFFF << (32 - bits)) & 0xFFFFFFFF))
		(((IPI & m) == (ni & m))) && return 0
	done
	return 1
}

rule_hits() { # index proto port src -> 0 when inbound rule i matches a new packet ; RH_MAY 0 surely, 1 perhaps, 2 perhaps and it is about this port, interface or source
	local i=$1 u=${U_UNK[$1]} raw
	RH_MAY=0
	((U_EN[i])) || [[ $EVO_EN == *" $i "* ]] || return 1
	case $BK/${U_DIR[$i]} in */in | nft/jump | nft/nat | iptables/jump) ;; *) return 1 ;; esac
	case ${U_PROTO[$i]} in any | all | Any | "" | "$2") ;; *) return 1 ;; esac
	case ${U_IF[$i]} in
	"" | "ct new" | "!lo") ;;
	lo) [[ -n $4 && ($4 == 127.* || $4 == ::1 || $4 == "${NT_SSH_LADDR#::ffff:}") ]] || return 1 ;;
	ct | "ct "*) return 1 ;; # what is connected already
	docker* | br-* | virbr* | veth* | podman* | cni* | lxc* | lxd* | wg* | tun* | tap* | tailscale*)
		[[ -z $4 ]] && ((!EV_G)) && return 1 # the exposure sheet: not the way in from outside
		RH_MAY=1
		;;
	*) RH_MAY=1 ;;
	esac
	if [[ $4 == *:* ]]; then
		[[ $BK == iptables && ${U_V6[$i]} == 0 || ${U_V6[$i]} == 4 ]] && return 1
	else
		[[ $BK == iptables || $BK == ufw ]] && [[ ${U_V6[$i]} == 1 ]] && return 1
	fi
	port_in "$3" "${U_PORTS[$i]}" || { ((u)) && [[ ${U_PORTS[$i]} == *[!0-9,\ -]* ]]; } || return 1
	if [[ $BK == nft ]]; then # in an inet table each field belongs to one family
		raw=" ${U_RAW[$i]%%comment \"*}"
		case $raw in *" ip saddr "* | *" ip daddr "* | *" ip protocol "*) [[ $4 != *:* ]] || return 1 ;; esac
		case $raw in *" ip6 "*) [[ $4 == *:* ]] || return 1 ;; esac
	fi
	if [[ $BK == firewalld && -n $4 ]]; then # family="ipv4" without an address
		case ${U_RAW[$i]} in *'family="ipv4"'*) [[ $4 != *:* ]] || return 1 ;; *'family="ipv6"'*) [[ $4 == *:* ]] || return 1 ;; esac
	fi
	# Windows: the rule must belong to the active profile
	if [[ $BK == netsh && -n $PROFILE && -n ${U_PROF[$i]} && ${U_PROF[$i]} != Any ]]; then
		[[ ",${U_PROF[$i]}," == *",$PROFILE,"* ]] || return 1
	fi
	if [[ -n ${U_PROG[$i]:-} ]]; then
		[[ ${U_PROG[$i]} == "$EV_PROC" ]] || return 1
	fi
	if [[ -n ${U_SVC[$i]:-} ]]; then
		if [[ ${U_SVC[$i]} == "(any service)" ]]; then
			[[ -n $EV_SVCS ]] || return 1
		else
			[[ " ${EV_SVCS//,/ } " == *" ${U_SVC[$i]} "* ]] || return 1
		fi
	fi
	if ! src_in "$4" "${U_SRC[$i]}"; then
		# A set or "not from": may hold the address. A set never means everybody.
		if ! ((u)) || [[ ${U_SRC[$i]} != "!"* && (-z $4 || (${U_SRC[$i]} != *[!0-9A-Fa-f.:/,]* && ${U_SRC[$i]} != */*.*)) ]]; then
			[[ -z $4 && ${U_ACT[$i]} == allow ]] && EVS=$i
			return 1
		fi
	fi
	if ((u == 3)); then # a limit: an allow still lets in, a deny stops only the excess
		case ${U_ACT[$i]} in deny | reject) RH_MAY=1 ;; esac
	elif ((u)); then
		RH_MAY=1
		[[ -z ${U_PORTS[$i]} ]] && any_src "${U_SRC[$i]}" || RH_MAY=2
	elif ((RH_MAY)); then RH_MAY=2; fi
	return 0
}

ev_perhaps() { # rule, allow | deny, 1 or 2 (RH_MAY) : it may do that
	if [[ $2 == allow ]]; then
		EVA+="$1,"
	else
		EVD+="$1:$EVA "
		(($3 < 2)) || EVX=$1
	fi
}

ev_walk() { # chain ("" = all rules), 1|2 when it is only perhaps entered, policy of a base chain, depth, proto port src -> EVW allow | deny | "" (nothing decides)
	local k=$1 may=$2 pol=$3 d=$4 i j m q n=${#U_ID[@]}
	EVW=""
	((d < 16)) || return 0
	for ((q = 0; q < n; q++)); do
		i=$q
		if ((q == EVO_SA)); then i=$EVO_SB; elif ((q == EVO_SB)); then i=$EVO_SA; fi
		[[ ${U_DIR[$i]} != docker ]] || continue
		[[ -z $k || ${U_GRP[$i]} == "$k" ]] || continue
		# Where the pending rule lands; with iptables above the catch-all of each family.
		if ((d == 0)) && [[ -n $EVO_ADD ]] && { ((i == EVO_POS)) || { [[ $BK == iptables ]] && ((U_CATCH[i])); }; }; then
			if virt_hits "$5" "$6" "$7" && { [[ $BK != iptables ]] || rule_hits "$i" "$5" "$6" "$7"; }; then
				EVW=$EVO_ACT EVI=-2
				return 0
			fi
		fi
		((i == EVO_SKIP)) || [[ $EVO_SKIP2 == *" $i "* ]] && continue
		rule_hits "$i" "$5" "$6" "$7" || continue
		m=$RH_MAY
		((m >= may)) || m=$may
		case ${U_ACT[$i]} in
		allow | limit) j=allow ;;
		deny | reject) j=deny ;;
		*)
			j=${U_JMP[$i]:-}
			case $j in
			"") ;;
			"?")
				ev_perhaps "$i" deny "$m"
				ev_perhaps "$i" allow "$m"
				;;
			"<")
				((RH_MAY)) || return 0
				[[ $pol == allow ]] || ev_perhaps "$i" deny 1
				[[ -n $pol && $pol != allow ]] || ev_perhaps "$i" allow 1
				;;
			*)
				if [[ $BK == nft ]]; then ev_walk "${k% *} ${j#=}" "$m" "" $((d + 1)) "$5" "$6" "$7"; else ev_walk "${j#=}" "$m" "" $((d + 1)) "$5" "$6" "$7"; fi
				[[ -z $EVW ]] || return 0
				[[ $j == "="* && $m == 0 ]] && return 0
				;;
			esac
			continue
			;;
		esac
		if ((m)); then
			ev_perhaps "$i" "$j" "$m"
			((RH_MAY)) || return 0 # this way ends here
			continue
		fi
		EVW=$j EVI=$i
		return 0
	done
	return 0
}

ufw_no6() { [[ $BK == ufw && $1 == *:* && $POL_IN6 == closed ]]; } # address : ufw drops all IPv6

virt_hits() { # proto port src -> 0 when the pending rule (EVO_ADD, incoming) matches
	[[ -n $EVO_ADD ]] || return 1
	local p ports s d
	IFS='|' read -r p ports s d <<<"$EVO_ADD"
	[[ $d == in ]] || return 1
	[[ -z $EV_ZONE || $EV_ZONE == "${ZONE:-public}" ]] || return 1 # firewalld: it goes to the default zone
	case $p in any | "$1") ;; *) return 1 ;; esac
	port_in "$2" "$ports" || return 1
	src_in "$3" "$s" && return 0
	# A session from an address nobody knows may be in any network.
	[[ $EVO_ACT == deny ]] && ((EV_G && NT_SSH_IN)) || return 1
	[[ (-z $3 && $s != *:*) || ($3 == :: && $s == *:*) ]]
}

EV_CAND="" # build_expo: the enabled inbound rules, the only ones rule_hits can match ("" = try all)
# The pending change: EVO_ON on/off, EVO_POL / EVO_OPOL the incoming / outgoing
# policy, EVO_SKIP the rule that goes and EVO_SKIP2 " 3 7 " others with it, EVO_EN
# " 3 7 " rules being turned on, EVO_ADD "proto|ports|src|in or out" a new rule
# that does EVO_ACT at EVO_POS (-1 = the end), EVO_ZONE the zone it is about,
# EVO_RELOAD=1 when firewalld forgets what was never made permanent, EVO_SA and EVO_SB
# two rules that change places.
EVO_ON="" EVO_POL="" EVO_OPOL="" EVO_SKIP=-1 EVO_SKIP2="" EVO_EN="" EVO_ADD="" EVO_ACT=deny EVO_POS=-1 EVO_ZONE="" EVO_RELOAD=0 EVO_SA=-1 EVO_SB=-1
ev_clear() { EVO_ON="" EVO_POL="" EVO_OPOL="" EVO_SKIP=-1 EVO_SKIP2="" EVO_EN="" EVO_ADD="" EVO_ACT=deny EVO_POS=-1 EVO_ZONE="" EVO_RELOAD=0 EVO_SA=-1 EVO_SB=-1; }
as_now() { # cmd… : run it as if nothing were pending
	local EVO_ON EVO_POL EVO_OPOL EVO_SKIP EVO_SKIP2 EVO_EN EVO_ADD EVO_ACT EVO_POS EVO_ZONE EVO_RELOAD EVO_SA EVO_SB
	ev_clear
	"$@"
}
EV_G=0     # 1 = the guard asks: an address nobody knows may be in any network
# fw_eval: rules that only perhaps match. EVA "3,7," may let it in; EVD "9:3,7, " may
# stop it, each with the EVA rules in front of it; EVX the last of those that is about
# this port, interface or source; EVS an allow for some addresses only.
EVA="" EVD="" EVX=-1 EVS=-1 RH_MAY=0 EVW=""
EV_ZONE="" # firewalld: judge only this zone ("" = all of them together)

pol_of() { # src -> PO, the incoming policy for it (EVO_POL counts)
	local k
	PO=$POL_IN
	[[ $BK == iptables && $1 == *:* ]] && PO=$POL_IN6
	if [[ -n $EV_ZONE ]]; then
		for ((k = 0; k < ${#Z_KEY[@]}; k++)); do [[ ${Z_KEY[$k]} == "$EV_ZONE" ]] && PO=${Z_POL[$k]}; done
		[[ -z $EVO_ZONE || $EVO_ZONE == "$EV_ZONE" ]] || return 0
	fi
	[[ -z $EVO_POL ]] || PO=$EVO_POL
}

fw_eval() { # proto port src -> EVR allow | deny, EVI (deciding rule, -1 = policy / off)
	local proto=$1 port=$2 src=$3 i on=$FW_ON pol n=${#U_ID[@]} h k fam
	((PROF_OFF)) && on=off
	[[ -n $EVO_ON ]] && on=$EVO_ON
	pol_of "$src"
	pol=$PO
	EVR=allow EVI=-1 EVA="" EVD="" EVX=-1 EVS=-1
	case $on in on | partial | always) ;; *)
		# nft and iptables have no switch: a first rule or policy works at once.
		[[ ($BK == nft || $BK == iptables) && -n $EVO_ADD$EVO_POL ]] || return 0
		;;
	esac
	case $BK in
	netsh | firewalld)
		# block wins (Windows), rich deny before allows (firewalld, approximated)
		if [[ $EVO_ACT == deny ]] && virt_hits "$proto" "$port" "$src"; then
			EVR=deny EVI=-2
			return 0
		fi
		local allow_i=-1 cand=$EV_CAND
		[[ -n $cand ]] || for ((i = 0; i < n; i++)); do cand+=" $i"; done
		for i in $cand; do
			((i == EVO_SKIP)) || [[ $EVO_SKIP2 == *" $i "* ]] && continue
			[[ -z $EV_ZONE || ${U_GRP[$i]} == "$EV_ZONE" ]] || continue
			((EVO_RELOAD)) && [[ $RT_IDX == *" $i "* ]] && continue
			[[ $BK == firewalld && ${U_RAW[$i]} == "source "* ]] && continue # who is in the zone, not an allow
			rule_hits "$i" "$proto" "$port" "$src" || continue
			if ((RH_MAY)); then
				case ${U_ACT[$i]} in
				allow | limit) EVA+="$i," ;;
				deny | reject) # in no order: no allow is in front of it
					EVD+="$i: "
					((RH_MAY < 2)) || EVX=$i
					;;
				esac
				continue
			fi
			case ${U_ACT[$i]} in
			deny | reject)
				EVR=deny EVI=$i EVA=""
				return 0
				;;
			allow | limit) ((allow_i < 0)) && allow_i=$i ;;
			esac
		done
		if ((allow_i >= 0)); then
			EVI=$allow_i
			return 0
		fi
		virt_hits "$proto" "$port" "$src" && EVI=-2 && return 0
		[[ $pol == allow ]] || EVR=deny
		return 0
		;;
	macos)
		[[ $pol == deny ]] && EVR=deny
		return 0
		;;
	nft)
		# every input base chain (of a matching family) must let it through
		local hp seen=0
		for ((h = 0; h < ${#H_KEY[@]}; h++)); do
			case ${H_HOOK[$h]} in input | prerouting) ;; *) continue ;; esac
			k=${H_KEY[$h]}
			[[ $k == "$NFT_T" && -n $src ]] && seen=1 # of the other family: it cannot matter
			fam=${k%% *}
			case $fam in
			inet) ;;
			ip) [[ $src == *:* ]] && continue ;;
			ip6) [[ $src == *:* ]] || continue ;;
			*) continue ;;
			esac
			[[ $k == "$NFT_T" ]] && seen=1
			hp=${H_POL[$h]}
			[[ -n $EVO_POL && $k == "$NFT_T" ]] && hp=$EVO_POL
			[[ $hp == accept ]] && hp=allow
			EVA=""
			ev_walk "$k" 0 "$hp" 0 "$proto" "$port" "$src"
			if [[ -z $EVW && $k == "$NFT_T" && $EVO_POS == -1 ]] && virt_hits "$proto" "$port" "$src"; then
				EVW=$EVO_ACT EVI=-2
			fi
			[[ -n $EVW ]] || EVW=$hp
			if [[ $EVW != allow ]]; then
				EVR=deny
				return 0
			fi
		done
		EVA=""
		# The chain is made with the first rule.
		if ((!seen)); then
			if virt_hits "$proto" "$port" "$src"; then
				EVR=$EVO_ACT EVI=-2
			elif [[ -n $EVO_POL && $EVO_POL != allow ]]; then EVR=deny EVI=-2; fi
		fi
		return 0
		;;
	esac
	ufw_no6 "$src" && EVR=deny && return 0
	# ufw / iptables: first match in order, then the policy
	k=""
	[[ $BK == iptables ]] && k=INPUT
	ev_walk "$k" 0 "${pol:-allow}" 0 "$proto" "$port" "$src"
	if [[ -z $EVW && ($EVO_POS == -1 || $BK == iptables) ]] && virt_hits "$proto" "$port" "$src"; then
		EVW=$EVO_ACT EVI=-2
	fi
	[[ ${EVW:-${pol:-allow}} == allow ]] || EVR=deny
	return 0
}

ssh_eval() { # port src : fw_eval for sshd (Windows rules may be scoped to sshd.exe)
	EV_PROC="" EV_SVCS=""
	fw_win && EV_PROC=sshd.exe
	fw_eval tcp "$1" "${2#::ffff:}"
	[[ $EVR == allow ]] || EVD+="x:$EVA " # x: a rule or the policy that surely stops it
	EV_PROC=""
}

# --- What a rule is worth: order, the other IP version ---------------------------
spec_in() { # ports, ports of a wider rule : 0 when it surely holds all of them
	local x a b y c d ok IFS=,
	[[ -z $2 || $2 == "$1" ]] && return 0
	[[ -n $1 && $1$2 != *[!0-9,-]* ]] || return 1
	for x in $1; do
		a=${x%-*} b=${x#*-} ok=0
		for y in $2; do
			c=${y%-*} d=${y#*-}
			[[ -n $a && -n $b && -n $c && -n $d ]] && ((a >= c && b <= d)) && ok=1
		done
		((ok)) || return 1
	done
	return 0
}

net_in() { # source, source of a wider rule : 0 when it surely holds all of them
	local x y ok IFS=,
	any_src "$2" && return 0
	[[ $1 == "$2" ]] && return 0
	any_src "$1" && return 1
	[[ $1$2 != *[!0-9A-Fa-f.:/,]* ]] || return 1
	for x in $1; do
		ok=0
		for y in $2; do nt_in_net "$x" "$y" && ok=1; done
		((ok)) || return 1
	done
	return 0
}

ends_it() { # rule : 0 when it surely decides about whatever matches it, and everything about the match is known
	local raw=${U_RAW[$1]}
	((U_EN[$1])) && [[ ${U_UNK[$1]} == 0 && -z ${U_JMP[$1]} ]] || return 1
	case ${U_ACT[$1]} in allow | limit | deny | reject) ;; *) return 1 ;; esac
	[[ $BK != ufw || ${U_DIR[$1]} == docker ]] || return 0
	# "new only" and "this machine's address" are not in the fields.
	case $raw in *"ct state "* | *"ct status "* | *"--state "* | *--dst-type* | *"fib "*) return 1 ;; esac
	[[ $raw != *--ctstate* || $raw == *"--ctstate DNAT "* ]]
}

fam_of() { # rule -> FM 4 | 6 | "" (both)
	FM=""
	case ${U_V6[$1]} in 1) FM=6 ;; 4) FM=4 ;; *) [[ ${U_DIR[$1]} == docker || $BK == iptables ]] && FM=4 ;; esac
	[[ $BK == nft && ${U_DIR[$1]} != docker ]] || return 0
	FM=""
	case "${U_GRP[$1]} ${U_RAW[$1]%%comment \"*} " in "ip6 "* | *" ip6 "*) FM=6 ;; "ip "* | *" ip "*) FM=4 ;; esac
}

covers() { # earlier rule (ends_it), later rule : 0 when nothing the later one is for can get past the earlier one
	local j=$1 i=$2
	[[ ${U_GRP[$j]} == "${U_GRP[$i]}" && ${U_DIR[$j]} == "${U_DIR[$i]}" ]] || return 1
	case ${U_PROTO[$j]} in any | all | "") ;; *) [[ ${U_PROTO[$j]} == "${U_PROTO[$i]}" ]] || return 1 ;; esac
	[[ -z ${U_IF[$j]} || ${U_IF[$j]} == "${U_IF[$i]}" ]] || return 1
	spec_in "${U_PORTS[$i]}" "${U_PORTS[$j]}" || return 1
	net_in "${U_SRC[$i]}" "${U_SRC[$j]}" || return 1
	fam_of "$j"
	[[ -z $FM ]] && return 0
	j=$FM
	fam_of "$i"
	[[ $FM == "$j" ]]
}

other_ip() { # rule -> OI "" | closed | open: it is about one IP version, and this is what the other one does with the same port
	local i=$1 p me oth want
	OI=""
	[[ ${U_DIR[$i]} == in && ${U_EN[$i]} == 1 && -n ${U_PORTS[$i]} && ${U_PORTS[$i]} != *[!0-9,-]* ]] || return 0
	case ${U_UNK[$i]}/${U_IF[$i]} in 0/ | 3/ | "0/ct new" | "3/ct new") ;; *) return 0 ;; esac
	case ${U_ACT[$i]} in allow | limit) want=allow ;; deny | reject) want=deny ;; *) return 0 ;; esac
	case ${U_PROTO[$i]} in tcp | udp) ;; *) return 0 ;; esac
	any_src "${U_SRC[$i]}" || return 0 # an address belongs to one version
	fam_of "$i"
	case $FM in 4) me="" oth=:: ;; 6) me=:: oth="" ;; *) return 0 ;; esac
	for p in ${U_PORTS[$i]//,/ }; do
		p=${p%-*}
		fw_eval "${U_PROTO[$i]}" "$p" "$me"
		((EVI == i)) && [[ $EVR == "$want" ]] || continue # another rule decides: nothing hangs on this one
		fw_eval "${U_PROTO[$i]}" "$p" "$oth"
		[[ $EVR != "$want" && -z $EVA ]] && ((EVX < 0)) || continue
		[[ $want == allow ]] && OI=closed || OI=open
		return 0
	done
	return 0
}

build_flags() { # -> U_SHD, U_PAR, GAP6
	local i j c n=${#U_ID[@]} cand=" " tw=" "
	U_SHD=() U_PAR=() GAP6=0
	for ((i = 0; i < n; i++)); do
		U_SHD+=("")
		U_PAR+=("")
	done
	((NEED_ROOT)) && return 0
	for ((i = 0; i < n; i++)); do
		case $BK/${U_DIR[$i]} in */docker | ufw/in | ufw/out | nft/in | nft/out | iptables/in | iptables/out) ;; *) continue ;; esac
		if ((U_EN[i] && !U_CATCH[i])) && [[ ${U_UNK[$i]} == [03] ]] && { [[ $BK != ufw ]] || ((U_V6[i] != 1)); }; then
			for j in $cand; do
				# Two different single ports: the usual case in a long list.
				[[ -z ${U_PORTS[$j]} || ${U_PORTS[$j]} == "${U_PORTS[$i]}" || ${U_PORTS[$j]} == *[,-]* ]] || continue
				covers "$j" "$i" || continue
				U_SHD[i]=$j
				break
			done
		fi
		# A long list is mostly single addresses (bans): only rules for everybody are compared then.
		ends_it "$i" && { ((n <= 300)) || any_src "${U_SRC[$i]}"; } && cand+="$i "
	done
	case $BK/$FW_ON in ufw/on | iptables/* | nft/on) ;; *) return 0 ;; esac
	((IP6_ON)) || return 0
	if [[ $BK == iptables && -z $POL_IN6 ]]; then
		[[ $POL_IN == allow ]] || GAP6=2 # no ip6tables: nobody looked
		return 0
	fi
	ev_clear
	for ((i = 0; i < n; i++)); do
		[[ ${U_DIR[$i]} == in && -n ${U_PORTS[$i]} ]] && any_src "${U_SRC[$i]}" || continue
		fam_of "$i"
		tw+="$FM/${U_PROTO[$i]}/${U_PORTS[$i]}/${U_IF[$i]}/${U_UNK[$i]}/${U_ACT[$i]} "
	done
	c=0
	for ((i = 0; i < n && c < 100; i++)); do
		[[ ${U_DIR[$i]} == in && -n ${U_PORTS[$i]} ]] && any_src "${U_SRC[$i]}" || continue
		fam_of "$i"
		[[ -n $FM ]] || continue
		# The same rule for the other version: no need to walk through all of them.
		[[ $tw != *" $((10 - FM))/${U_PROTO[$i]}/${U_PORTS[$i]}/${U_IF[$i]}/${U_UNK[$i]}/${U_ACT[$i]} "* ]] || continue
		other_ip "$i"
		U_PAR[i]=$OI
		c=$((c + 1))
	done
	[[ $BK == ufw ]] && return 0
	# A port no rule is likely to name.
	fw_eval tcp 1 ""
	[[ $EVR == deny && -z $EVA ]] || return 0
	fw_eval tcp 1 ::
	[[ $EVR == allow ]] && ((EVX < 0)) && GAP6=1
	return 0
}

rule_notes() { # rule -> RN, what is wrong with it in a few words ("" = nothing)
	RN=""
	[[ -n ${U_SHD[$1]:-} ]] && RN="never reached"
	case ${U_PAR[$1]:-} in
	closed)
		fam_of "$1"
		RN+="${RN:+, }only IPv$FM"
		;;
	open) RN+="${RN:+, }open over the other IP version" ;;
	esac
}

# --- Exposure: ports of Docker ----------------------------------------------------
dk_of() { # proto port -> DGI the published port to judge by (the least protected one; -1 = none), DG its verdict, DG6 1 = only over IPv6, DGP 1 = no redirect for IPv6
	local i r top=0 o4="" o6=""
	DG="" DGI=-1 DG6=0 DGP=0
	for ((i = 0; i < ${#D_PORT[@]}; i++)); do
		[[ ${D_PORT[$i]} == "$2" && ${D_PROTO[$i]} == "$1" ]] || continue
		((IP6_ON)) || [[ ${D_FAM[$i]} == 4 ]] || continue
		case ${D_VERD[$i]} in local) r=1 ;; closed) r=2 ;; maybe) r=3 ;; *) r=4 ;; esac
		if [[ ${D_FAM[$i]} == 4 ]]; then o4=$r; else o6=$r; fi
		((r > top)) || continue
		top=$r DGI=$i DG=${D_VERD[$i]}
	done
	[[ -n $o4 && -n $o6 ]] && ((o6 > o4)) && DG6=1
	[[ -n $o6 ]] || DGP=1
	return 0
}

dk_row() { # listener (-1 = none) : the exposure row of what dk_of found
	local i=$DGI v c w who
	while ((${#E_DK[@]} < ${#E_PORT[@]})); do E_DK+=(""); done
	who="container ${D_NAME[$i]:-not known}, port ${D_CPORT[$i]} inside"
	E_PORT+=("${D_PORT[$i]}") E_PROTO+=("${D_PROTO[$i]}") E_NAME+=("${D_NAME[$i]:-?} (Docker)") E_LI+=("$1") E_RULE+=(-1) E_DK+=("$i")
	bk_label
	pt_risk "${D_PORT[$i]}"
	case $DG in
	local)
		v=local c=d w="Docker publishes it on ${D_IP[$i]} only ($who)"
		[[ $DK_VER =~ ^([0-9]+)\. ]] && ((BASH_REMATCH[1] < 28)) && w+="; before Docker 28 a machine in the same network segment can still reach it"
		;;
	closed)
		v=blocked c=d
		if ((DK_STRICT)); then w="published by Docker, but firewalld does not forward it (StrictForwardPorts)"; else
			w="a rule in DOCKER-USER or the forward policy stops it"
			[[ -z ${D_SRC[$i]} ]] || w="DOCKER-USER lets only ${D_SRC[$i]// /, } in"
		fi
		w+=" ($who)"
		# A container without IPv6: there Docker's proxy answers, a program like any other.
		if ((DGP && IP6_ON && $1 >= 0)) && v6_bound "$1"; then
			fw_eval "${D_PROTO[$i]}" "${D_PORT[$i]}" ::
			if [[ $EVR == allow ]] && ((EVX < 0)); then
				v=exposed c=r
				((EVI < 0)) || v=open c=y
				w="over IPv6 Docker's own proxy answers, and the rules of $BKL let it in: deny the port for this machine too. Over IPv4 $w"
			fi
		fi
		;;
	maybe)
		v=unknown c=y w="Docker publishes it past the rules of $BKL; a rule with a condition or another forward chain may stop it ($who)"
		((PT_RK >= 1)) && c=r
		;;
	*)
		w="Docker publishes it past the rules of $BKL"
		((DG6)) && w="over IPv6, $w"
		case $FW_ON in on | partial | always) fw_eval "${D_PROTO[$i]}" "${D_PORT[$i]}" "" ;; *) EVR=allow EVI=-1 EVX=-1 EVA="" w="the firewall is off, and $w" ;; esac
		if [[ $EVR != allow ]] || ((EVX >= 0)); then
			v=bypass c=r w+=": open, although they "
			if [[ -n $EVA ]] || ((EVX >= 0)); then w+="may stop it"; elif ((EVS >= 0)); then w+="let only ${U_SRC[$EVS]} in"; else w+="block it"; fi
		elif ((EVI >= 0)); then
			v=open c=g w+="; one of them allows it too"
			((PT_RK < 2)) || c=y
		elif ((PT_RK >= 1)); then v=exposed c=r; else v=unfiltered c=y; fi
		[[ -z ${D_IP[$i]} ]] || w+="; on ${D_IP[$i]}"
		w+=" ($who)"
		;;
	esac
	E_VERD+=("$v") E_CODE+=("$c") E_WHY+=("$w")
}

by_docker() { # listener : 0 when it can be the program that holds a published port for Docker
	case ${X_LC[$1]} in docker-proxy | dockerd | "" | "?") return 0 ;; esac
	return 1
}

v6_bound() { # listener : 0 when it listens beyond loopback over IPv6
	local a
	local -a w # not "for a in $x": one of the addresses can be a "*"
	read -r -a w <<<"${X_ADDRS[$1]}"
	for a in "${w[@]}"; do
		a=${a#\[}
		case $a in ::1 | ::1\] | ::ffff:* | [fF][eE]80:*) ;; *:* | "*") return 0 ;; esac
	done
	return 1
}

# --- Exposure: what listens × what the rules let in ---------------------------
build_expo() {
	local i x u p k six seen=" " lst=" " # lst: " proto/port any/port all/port … " of every listener
	E_PORT=() E_PROTO=() E_NAME=() E_VERD=() E_CODE=() E_RULE=() E_LI=() E_WHY=() E_DK=()
	ev_clear
	EV_CAND=" "
	for ((i = 0; i < ${#U_ID[@]}; i++)); do
		((U_EN[i])) && [[ ${U_DIR[$i]} == in && -z ${U_IF[$i]} ]] && EV_CAND+="$i "
	done
	for ((x = 0; x < ${#X_PORT[@]}; x++)); do
		lst+="${X_PROTO[$x]}/${X_PORT[$x]} any/${X_PORT[$x]} all/${X_PORT[$x]} "
		if by_docker "$x"; then
			EV_PROC="" EV_SVCS=""
			dk_of "${X_PROTO[$x]}" "${X_PORT[$x]}"
			if ((DGI >= 0)) && { [[ $DG != local ]] || [[ ${X_SC[$x]} == loopback ]]; }; then
				seen+="${X_PROTO[$x]}/${X_PORT[$x]} "
				dk_row "$x"
				continue
			fi
		fi
		E_PORT+=("${X_PORT[$x]}")
		E_PROTO+=("${X_PROTO[$x]}")
		E_NAME+=("${X_NAME[$x]:-?}")
		E_LI+=("$x")
		if [[ ${X_SC[$x]} == loopback ]]; then
			E_VERD+=(local) E_CODE+=(d) E_RULE+=(-1) E_WHY+=("listens on loopback only: not reachable from outside")
			continue
		fi
		if ((NEED_ROOT)) || [[ -z $FW_ON || $FW_ON == unknown ]]; then
			u="the state of the firewall is not known"
			((NEED_ROOT)) && u="not known: the rules need root to read"
			E_VERD+=(unknown) E_CODE+=(y) E_RULE+=(-1) E_WHY+=("$u")
			continue
		fi
		EV_PROC=${X_LC[$x]} EV_SVCS=${X_SVCS[$x]}
		fw_eval "${X_PROTO[$x]}" "${X_PORT[$x]}" ""
		six=0
		if [[ $EVR == deny && -z $EVA ]] && ((IP6_ON)) && [[ $BK == ufw || $BK == nft || $BK == iptables ]] && v6_bound "$x"; then
			fw_eval "${X_PROTO[$x]}" "${X_PORT[$x]}" ::
			if [[ $EVR == allow ]] && ((EVX < 0)); then six=1; else fw_eval "${X_PROTO[$x]}" "${X_PORT[$x]}" ""; fi
		fi
		EV_PROC="" EV_SVCS=""
		pt_risk "${X_PORT[$x]}"
		if [[ $EVR == deny && -n $EVA ]]; then
			E_VERD+=(unknown) E_CODE+=(y) E_RULE+=("${EVA%%,*}") E_WHY+=("cannot be judged: a rule with a condition or an interface may let it in")
		elif [[ $EVR == allow ]] && ((EVX >= 0)); then
			u=y
			((EVI < 0 && PT_RK >= 1)) && u=r
			E_VERD+=(unknown) E_CODE+=("$u") E_RULE+=("$EVX") E_WHY+=("cannot be judged: a rule with a condition or an interface may stop it")
		elif [[ $EVR == deny ]]; then
			E_VERD+=(blocked) E_CODE+=(d) E_RULE+=("$EVI")
			if ((EVI >= 0)); then E_WHY+=("a ${U_ACT[$EVI]} rule stops it"); elif ((EVS >= 0)); then E_WHY+=("the incoming policy drops it, except for ${U_SRC[$EVS]}"); else E_WHY+=("the incoming policy drops it"); fi
		elif ((EVI >= 0)); then
			E_RULE+=("$EVI")
			local by="allowed by a rule"
			[[ -n ${U_PROG[$EVI]:-} ]] && by="allowed by a rule for ${U_PROG[$EVI]}"
			[[ -n ${U_SVC[$EVI]:-} ]] && by="allowed by a rule for the service ${U_SVC[$EVI]}"
			if ((PT_RK == 2)); then
				E_VERD+=(open) E_CODE+=(y) E_WHY+=("$by — this service is unsafe on a network")
			else
				E_VERD+=(open) E_CODE+=(g) E_WHY+=("$by")
			fi
		else
			E_RULE+=(-1)
			if ((PT_RK >= 1)); then
				E_VERD+=(exposed) E_CODE+=(r)
			else
				E_VERD+=(unfiltered) E_CODE+=(y)
			fi
			case $FW_ON in
			on | partial | always) E_WHY+=("no rule matches and the incoming policy lets it in") ;;
			*) E_WHY+=("the firewall is off") ;;
			esac
		fi
		((six)) && E_WHY[${#E_WHY[@]}-1]+=" over IPv6, while IPv4 is stopped"
	done
	EV_CAND=""
	# Published ports nobody listens on (Docker without its userland proxy, Swarm).
	for ((i = 0; i < ${#D_PORT[@]}; i++)); do
		[[ $seen != *" ${D_PROTO[$i]}/${D_PORT[$i]} "* ]] || continue
		seen+="${D_PROTO[$i]}/${D_PORT[$i]} "
		lst+="${D_PROTO[$i]}/${D_PORT[$i]} any/${D_PORT[$i]} all/${D_PORT[$i]} "
		dk_of "${D_PROTO[$i]}" "${D_PORT[$i]}"
		((DGI < 0)) || dk_row -1
	done
	# Allowed ports nothing listens on (single ports and short lists only).
	for ((i = 0; i < ${#U_ID[@]}; i++)); do
		[[ ${U_DIR[$i]} == in && ${U_EN[$i]} == 1 ]] || continue
		[[ ${U_ACT[$i]} == allow || ${U_ACT[$i]} == limit ]] || continue
		p=${U_PORTS[$i]}
		[[ $p =~ ^[0-9]+(,[0-9]+){0,9}$ ]] || continue
		local -a ks
		IFS=, read -r -a ks <<<"$p"
		for k in "${ks[@]}"; do
			[[ $lst == *" ${U_PROTO[$i]}/$k "* ]] && continue
			u=${U_PROTO[$i]}
			[[ $u == all ]] && u=any
			E_PORT+=("$k") E_PROTO+=("$u") E_NAME+=("(nothing)") E_VERD+=(idle) E_CODE+=(y)
			E_RULE+=("$i") E_LI+=(-1) E_WHY+=("a rule lets it in but nothing listens: a leftover?")
		done
	done
	while ((${#E_DK[@]} < ${#E_PORT[@]})); do E_DK+=(""); done
}

# --- Presets ---------------------------------------------------------------------
preset_rule() { # "act proto ports [from src]" -> PA PP PPORTS PS
	local a p ports f s
	read -r a p ports f s <<<"$1"
	PA=$a PP=$p PPORTS=$ports PS=any
	[[ $f == from && -n $s ]] && PS=$s
	if [[ $PPORTS == SSH ]]; then
		PPORTS=${NT_SSH_PORT:-${SSHD_PORTS%% *}}
		[[ -n $PPORTS ]] || PPORTS=22
	fi
}

rule_present() { # act proto ports src -> 0 when enabled inbound rules already do this
	local a=$1 p=$2 ports=$3 s=$4 i k ok
	local -a ks
	[[ $a == limit ]] && a=allow
	IFS=, read -r -a ks <<<"${ports//-/,}"
	for k in "${ks[@]}"; do
		ok=0
		for ((i = 0; i < ${#U_ID[@]}; i++)); do
			[[ ${U_DIR[$i]} == in && ${U_EN[$i]} == 1 && (-z ${U_IF[$i]} || ${U_IF[$i]} == "ct new") ]] && ((!U_UNK[i] || U_UNK[i] == 3)) || continue
			local ua=${U_ACT[$i]}
			[[ $ua == limit ]] && ua=allow
			[[ $ua == reject ]] && ua=deny
			[[ $ua == "$a" ]] || continue
			case ${U_PROTO[$i]} in any | all | "$p") ;; *) continue ;; esac
			if any_src "$s"; then any_src "${U_SRC[$i]}" || continue; else [[ ${U_SRC[$i]} == "$s" ]] || continue; fi
			[[ -n ${U_PORTS[$i]} && ${U_PORTS[$i]} != app ]] || continue
			port_in "$k" "${U_PORTS[$i]}" && ok=1
			((ok)) && break
		done
		((ok)) || return 1
	done
	return 0
}

build_presets() {
	local i r have tot
	local -a parts
	PR_HAVE=() PR_TOT=()
	for ((i = 0; i < ${#PR_NAME[@]}; i++)); do
		have=0 tot=0
		IFS=';' read -r -a parts <<<"${PR_RULES[$i]}"
		for r in "${parts[@]}"; do
			trim_to r "$r"
			[[ -n $r ]] || continue
			preset_rule "$r"
			tot=$((tot + 1))
			rule_present "$PA" "$PP" "$PPORTS" "$PS" && have=$((have + 1))
		done
		PR_HAVE+=("$have")
		PR_TOT+=("$tot")
	done
}

# --- Status rows (the sheet-01 list) -----------------------------------------------
S_KEY=() S_LBL=() S_VAL=() S_CODE=() S_HINT=() S_WORD=()
srow() { # key label value code hint [state word]
	local w=${6:-}
	if [[ -z $w ]]; then
		case $4 in g) w=ok ;; y) w=check ;; r) w=risk ;; *) w=info ;; esac
	fi
	S_KEY+=("$1")
	S_LBL+=("$2")
	S_VAL+=("$3")
	S_CODE+=("$4")
	S_HINT+=("${5:-}")
	S_WORD+=("$w")
}

pol_word() { # allow|deny|reject|"" -> PW
	case $1 in
	allow) PW="allow" ;; deny) PW="deny (drop)" ;; reject) PW="reject" ;; "") PW="?" ;; *) PW=$1 ;;
	esac
}

build_status() {
	local i v c b
	S_KEY=() S_LBL=() S_VAL=() S_CODE=() S_HINT=() S_WORD=()
	case $FW_ON in
	on) v=on c=g ;; partial) v="on for some profiles" c=y ;; always) v="always on (no service to stop)" c=g ;;
	off) v=off c=r ;; *) v="unknown" c=y ;;
	esac
	local fw_w=on
	case $FW_ON in off) fw_w=off ;; partial) fw_w=partly ;; on | always) fw_w=on ;; *) fw_w="?" ;; esac
	srow fw "Firewall" "$v" "$c" "t / Enter turns it on or off (safe apply)" "$fw_w"
	if [[ $BK != macos ]]; then
		pol_word "$POL_IN"
		c=g
		[[ $POL_IN == allow ]] && c=r
		[[ -z $POL_IN ]] && c=y
		srow pin "Incoming default" "$PW" "$c" "what happens to traffic no rule matches" "${POL_IN:-?}"
		if [[ $BK != firewalld ]]; then
			pol_word "$POL_OUT"
			c=g
			[[ $POL_OUT == deny ]] && c=y
			[[ -z $POL_OUT ]] && c=d
			srow pout "Outgoing default" "$PW" "$c" "" "${POL_OUT:-?}"
		fi
	fi
	c=d
	[[ $LOGV != off && -n $LOGV ]] && c=g
	local lw=on
	[[ $c == d ]] && lw=off
	srow log "Logging" "${LOGV:-?}" "$c" "Enter toggles logging of dropped traffic" "$lw"
	for ((i = 0; i < ${#T_KEY[@]}; i++)); do
		v=${T_VAL[$i]%% *}
		((${#v} <= 8)) || v=""
		case ${T_KEY[$i]} in target | targetout) v=info ;; persist) [[ ${T_VAL[$i]} == "not saved" ]] && v=no || v=saved ;; esac
		srow "${T_KEY[$i]}" "${T_LBL[$i]}" "${T_VAL[$i]}" "${T_CODE[$i]}" "${T_HINT[$i]}" "$v"
	done
	case $GAP6 in
	1) srow gap6 "IPv6" "not filtered: what no rule names is stopped over IPv4 and let in over IPv6" r "the two have rules and a policy of their own" open ;;
	2) srow gap6 "IPv6" "not known: ip6tables is missing or cannot be read" y "this machine has IPv6 addresses, and IPv4 rules do not count for them" "?" ;;
	esac
	if [[ -n $DK_ST ]]; then
		local np=0 nb=0 nr=0
		for ((i = 0; i < ${#E_PORT[@]}; i++)); do
			[[ -n ${E_DK[$i]:-} && ${E_VERD[$i]} != local ]] || continue
			np=$((np + 1))
			[[ ${E_VERD[$i]} != bypass ]] || nb=$((nb + 1))
		done
		for ((i = 0; i < ${#U_DIR[@]}; i++)); do [[ ${U_DIR[$i]} != docker ]] || nr=$((nr + 1)); done
		case $DK_ST in
		on)
			v="$np published" c=g
			if ((nb)); then v+=" · $nb pass the firewall by" c=r; fi
			((nr)) && v+=" · rules in DOCKER-USER: $nr"
			local dh="Enter on one in EXPOSURE limits it. Docker does not save DOCKER-USER: after a restart of the machine it is empty"
			[[ -n $DK_IPT$DK_IPT6 ]] || { dk_can || dh=$MSG; }
			if ((DK_STRICT)); then dh="firewalld forwards no published port (StrictForwardPorts=yes)"; fi
			[[ -z $DK_NOTE ]] || dh="$DK_NOTE. $dh"
			srow docker "Docker ports" "$v" "$c" "$dh" "$( ((nb)) && printf bypass || printf ok)"
			;;
		unknown) srow docker "Docker ports" "not known: $DK_NOTE" y "published ports pass the incoming rules by" "?" ;;
		vm) srow docker "Docker ports" "Docker runs in a virtual machine" d "a normal program opens its ports here, so the rules of this machine count for them; the rules inside the virtual machine are not shown" vm ;;
		stopped) srow docker "Docker ports" "Docker is not running" d "${DK_NOTE:-}" off ;;
		*) srow docker "Docker ports" "no port passes the firewall by" d "${DK_NOTE:-}" ok ;;
		esac
	fi
	if ((NT_SSH)); then
		ev_clear
		EV_ZONE=$SES_ZONE
		ssh_eval "$NT_SSH_PORT" "$NT_SSH_FROM"
		EV_ZONE=""
		local gw=allowed
		c=g v="allowed"
		if ((NEED_ROOT)); then
			c=y gw=unknown v="not known: the rules need root to read"
		elif [[ $EVR == deny && -n $EVA ]] || [[ $EVR == allow && $EVX != -1 ]]; then
			c=y gw=unknown v="cannot be judged: a rule with a condition decides"
		elif [[ $EVR == deny ]]; then c=r gw=BLOCKED v="BLOCKED by the rules"; fi
		v="from $NT_SSH_FROM → :$NT_SSH_PORT · $v"
		srow guard "Your SSH session" "$v" "$c" "changes that would cut it need the port typed back" "$gw"
	elif ((NT_SSH_IN)); then
		srow guard "Your SSH session" "from ${NT_SSH_FROM:-an address sudo hides}, port not known" y "changes that would close an sshd port need it typed back" "not known"
	else
		srow guard "Lockout guard" "local session · sshd :${SSHD_PORTS// /, :}" d "over SSH, changes that would cut the session need the port typed back" local
	fi
	local tk at=""
	for tk in "$STATE_DIR"/rollback-*.token; do [[ -e $tk ]] && at=$tk; done
	if [[ -n $at ]]; then
		v="armed"
		[[ -r ${at%.token}.at ]] && read -r v <"${at%.token}.at"
		srow rollback "Rollback timer" "$v" y "Enter keeps the change (stops the timer) · U restores now" armed
	fi
	for b in $AVAIL; do
		[[ $b == "$BK" ]] && continue
		srow "bk:$b" "Also installed" "$b" d "Enter (or X) shows this backend instead" other
	done
	load_backups
	for ((i = 0; i < ${#K_FILE[@]}; i++)); do
		v=${K_FILE[$i]##*/}
		v=${v#"$BK"-}
		v=${v%."$EXT"}
		[[ $v =~ ^([0-9]{4})([0-9]{2})([0-9]{2})-([0-9]{2})([0-9]{2})([0-9]{2})$ ]] &&
			v="${BASH_REMATCH[1]}-${BASH_REMATCH[2]}-${BASH_REMATCH[3]} ${BASH_REMATCH[4]}:${BASH_REMATCH[5]}:${BASH_REMATCH[6]}"
		srow "backup:$i" "Backup" "$v" d "Enter restores it (safe apply) · d deletes it" saved
	done
}

# --- Lists ------------------------------------------------------------------
rule_label() { # index -> RL (the list name), RS (state word), RC (code)
	local i=$1 p=${U_PORTS[$1]} pr=${U_PROTO[$1]}
	case $BK in
	netsh) RL=${U_ID[$i]} ;;
	macos)
		RL=${U_CMT[$i]}
		[[ ${U_GRP[$i]} == pf ]] && RL=${U_RAW[$i]}
		;;
	*)
		[[ -z $p ]] && p=any
		[[ $p == app ]] && p=${U_CMT[$i]#app: }
		RL=$p
		if [[ $p == *container:* ]]; then RL="${p/container:/} in the container" pr=any; fi
		[[ $pr != any && $pr != all && ${U_PORTS[$i]} != app ]] && RL+="/$pr"
		any_src "${U_SRC[$i]}" || RL+=" ← ${U_SRC[$i]}"
		case ${U_IF[$i]} in "" | ct | "ct new") ;; *) RL+=" on ${U_IF[$i]#ct }" ;; esac
		[[ ${U_IF[$i]} == ct ]] && RL="(connection state)"
		((U_CATCH[i])) && RL="(everything else)"
		[[ -n ${U_CMT[$i]} && ${U_IF[$i]} != ct && ${U_PORTS[$i]} != app ]] && RL+="  # ${U_CMT[$i]}"
		;;
	esac
	RS=${U_ACT[$i]}
	case $RS in
	allow) RC=g ;; limit) RC=g RS=limit ;; deny) RC=r RS=deny ;; reject) RC=r ;; *) RC=d ;;
	esac
	if ((! U_EN[i])); then
		RS=off RC=d
	fi
}

rule_shown() { # index -> 0 when the rule is in the default view (p shows all)
	((SHOW_ALL)) && return 0
	case $BK in
	netsh) [[ ${U_DIR[$1]} == in && ${U_EN[$1]} == 1 ]] ;;
	nft | iptables) [[ ${U_DIR[$1]} == in || ${U_DIR[$1]} == out || ${U_DIR[$1]} == docker ]] ;;
	*) return 0 ;;
	esac
}

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(ITEM STATE "") ;;
	1) COLH=(RULE ACTION DIR PROTO:6 PORTS:16 FROM:20 HITS:7:r GROUP:22 PROGRAM:36) ;;
	2) COLH=("PORT PROCESS" STATE PROTO SERVICE:16 PID:7:r "BOUND TO:24" RULE:34) ;;
	3) COLH=(PRESET STATE RULES APPLIED:7 OPENS:34 ABOUT:48) ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1 h="" x p r
	case $SHEET in
	1)
		[[ -n ${U_HIT[i]:-} ]] && fw_num "${U_HIT[i]}" && h=$FN
		x=${U_PROG[i]:-}
		x=${x##*[\\/]}
		p=${U_PORTS[i]}
		[[ $p == app ]] && p=${U_CMT[i]#app: }
		ROWC=("${U_PROTO[i]}" "${p:-any}" "${U_SRC[i]:-any}" "$h" "${U_GRP[i]}" "${x:-${U_SVC[i]:-}}")
		;;
	2)
		x=${E_LI[i]} r=${E_RULE[i]} RL="" PT_WK=""
		[[ -n ${_PT_LIB_LOADED:-} ]] && pt_wellknown "${E_PORT[i]}"
		((r >= 0)) && rule_label "$r"
		if ((x >= 0)); then p=${X_PID[x]:-} h=${X_ADDRS[x]# }; else p=""; fi
		ROWC=("$PT_WK" "$p" "$h" "$RL")
		;;
	3) ROWC=("${PR_HAVE[i]}/${PR_TOT[i]}" "${PR_RULES[i]//;/, }" "${PR_DESC[i]}") ;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i nm aux hay nocase=0 nr=0
	for ((i = 0; i < ${#U_ID[@]}; i++)); do rule_shown "$i" && nr=$((nr + 1)); done
	CNT=("" "$nr" "${#E_PORT[@]}" "${#PR_NAME[@]}")
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	if [[ $BK != pending ]]; then
		case $SHEET in
		0)
			for ((i = 0; i < ${#S_KEY[@]}; i++)); do
				nm=${S_LBL[$i]}
				[[ ${S_VAL[$i]} == "${S_WORD[$i]}" ]] || nm+=": ${S_VAL[$i]}"
				add_row "$i" "$nm" "${S_WORD[$i]}" "${S_CODE[$i]}" "" "${S_LBL[$i]} ${S_VAL[$i]} ${S_KEY[$i]}"
			done
			;;
		1)
			for ((i = 0; i < ${#U_ID[@]}; i++)); do
				rule_shown "$i" || continue
				rule_label "$i"
				aux=${U_DIR[$i]}
				((U_V6[i] == 1)) && aux+=6
				rule_notes "$i"
				if [[ -n $RN ]]; then
					RL+="  ($RN)"
					((U_EN[i])) && RC=y
				fi
				hay="$RL $RS ${U_ID[$i]} ${U_PROTO[$i]} ${U_PORTS[$i]} ${U_SRC[$i]} ${U_CMT[$i]} ${U_GRP[$i]} $aux"
				add_row "$i" "$RL" "$RS" "$RC" "$aux" "$hay"
			done
			;;
		2)
			for ((i = 0; i < ${#E_PORT[@]}; i++)); do
				printf -v nm '%5s  %s' "${E_PORT[$i]}" "${E_NAME[$i]}"
				PT_WK=""
				[[ -n ${_PT_LIB_LOADED:-} ]] && pt_wellknown "${E_PORT[$i]}"
				add_row "$i" "$nm" "${E_VERD[$i]}" "${E_CODE[$i]}" "${E_PROTO[$i]}" "${E_PORT[$i]} ${E_NAME[$i]} ${E_VERD[$i]} ${E_PROTO[$i]} ${PT_WK:-}"
			done
			;;
		3)
			for ((i = 0; i < ${#PR_NAME[@]}; i++)); do
				if ((PR_HAVE[i] == PR_TOT[i] && PR_TOT[i] > 0)); then
					nm=applied aux=g
				elif ((PR_HAVE[i] > 0)); then
					nm=partial aux=y
				else
					nm="—" aux=d
				fi
				hay="${PR_TOT[$i]} rules"
				[[ ${PR_TOT[$i]} == 1 ]] && hay="1 rule"
				add_row "$i" "${PR_NAME[$i]}" "$nm" "$aux" "$hay" \
					"${PR_NAME[$i]} ${PR_DESC[$i]} ${PR_RULES[$i]}"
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

derive() { # the slow derived views: order, exposure, presets, tallies (scan_full runs it in the job)
	build_flags
	[[ -n ${_PT_LIB_LOADED:-} ]] && build_expo
	build_presets
	fw_tally
}

rebuild() { # derived views after a scan or a filter change
	derive
	build_status
	build_list
}

# --- Tallies for the detail pane (once per rebuild, never per frame) ----------
TA_ALLOW=0 TA_LIMIT=0 TA_DENY=0 TA_REJ=0 TA_OTH=0 TA_OFF=0
TG_NAME=() TG_N=() TG_HL=() U_GI=() U_POS=() U_HIT=()
TE_R=0 TE_U=0 TE_O=0 TE_B=0 TE_L=0 TE_I=0 TE_K=0 TE_Y=0
fw_tally() {
	local i g n h t
	TA_ALLOW=0 TA_LIMIT=0 TA_DENY=0 TA_REJ=0 TA_OTH=0 TA_OFF=0
	TG_NAME=() TG_N=() TG_HL=() U_GI=() U_POS=() U_HIT=()
	for ((i = 0; i < ${#U_ID[@]}; i++)); do
		if ((! U_EN[i])); then
			TA_OFF=$((TA_OFF + 1))
		else
			act_norm "${U_ACT[$i]}"
			case $AN in
			allow) TA_ALLOW=$((TA_ALLOW + 1)) ;;
			limit) TA_LIMIT=$((TA_LIMIT + 1)) ;;
			deny) TA_DENY=$((TA_DENY + 1)) ;;
			reject) TA_REJ=$((TA_REJ + 1)) ;;
			*) TA_OTH=$((TA_OTH + 1)) ;;
			esac
		fi
		# Its chain / zone (a short list: linear search), its place there.
		for ((g = 0; g < ${#TG_NAME[@]}; g++)); do
			[[ ${TG_NAME[$g]} == "${U_GRP[$i]}" ]] && break
		done
		if ((g == ${#TG_NAME[@]})); then
			TG_NAME+=("${U_GRP[$i]}") TG_N+=(0) TG_HL+=("")
		fi
		TG_N[g]=$((TG_N[g] + 1))
		U_GI+=("$g") U_POS+=("${TG_N[$g]}")
		h=${U_CNT[$i]:-}
		U_HIT+=("$h")
		if [[ -n $h ]]; then
			n=0
			for t in ${TG_HL[$g]}; do n=$((n + 1)); done
			((n < 24)) && TG_HL[g]+="${TG_HL[$g]:+ }$i"
		fi
	done
	TE_R=0 TE_U=0 TE_O=0 TE_B=0 TE_L=0 TE_I=0 TE_K=0 TE_Y=0
	for ((i = 0; i < ${#E_VERD[@]}; i++)); do
		case ${E_VERD[$i]} in
		exposed) TE_R=$((TE_R + 1)) ;;
		bypass) TE_Y=$((TE_Y + 1)) ;;
		unfiltered) TE_U=$((TE_U + 1)) ;;
		open) TE_O=$((TE_O + 1)) ;;
		blocked) TE_B=$((TE_B + 1)) ;;
		local) TE_L=$((TE_L + 1)) ;;
		unknown) TE_K=$((TE_K + 1)) ;;
		*) TE_I=$((TE_I + 1)) ;;
		esac
	done
	return 0
}

# --- Job control -------------------------------------------------------------
start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="reading the firewall…"
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking: a fork alone is ~250 ms on Windows
	prog_begin
	bg_start scan_full && return 0
	JOB=""
	scan_apply <<EOF
$(scan_job)
EOF
	prog_end
	LOADED=1
	rebuild
}

sel_key() { # -> SK2, the selection's identity (kept across rescans)
	SK2=""
	sel_gi || return 1
	case $SHEET in
	0) SK2=${S_KEY[$GI]} ;;
	1) SK2=${U_ID[$GI]} ;;
	2) SK2="${E_PROTO[$GI]}/${E_PORT[$GI]}" ;;
	3) SK2=${PR_NAME[$GI]} ;;
	esac
}

restore_sel() { # key : select the row with that identity again
	local k=$1 r i
	[[ -n $k ]] || return 0
	for ((r = 0; r < COUNT; r++)); do
		i=${F_IDX[$r]}
		case $SHEET in
		0) [[ ${S_KEY[$i]} == "$k" ]] ;;
		1) [[ ${U_ID[$i]} == "$k" ]] ;;
		2) [[ "${E_PROTO[$i]}/${E_PORT[$i]}" == "$k" ]] ;;
		*) [[ ${PR_NAME[$i]} == "$k" ]] ;;
		esac && {
			SEL=$r
			return 0
		}
	done
}

job_collect() { # apply a finished job's result; 0 when the screen changed
	bg_busy || return 1
	local rc=0 k
	bg_poll || rc=$?
	((rc == 1)) && return 1
	j=$JOB
	JOB=""
	prog_end
	sel_key
	k=$SK2
	LOADED=1
	if ((rc == 0)) && full_apply "$BG_OUT"; then
		build_status
		build_list
		for ((rc = 0; rc < ${#U_ID[@]}; rc++)); do
			[[ -n $MV_GRP && ${U_GRP[$rc]} == "$MV_GRP" && ${U_POS[$rc]} == "$MV_POS" ]] && k=${U_ID[$rc]}
		done
		MV_GRP=""
		restore_sel "$k"
		[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
	else
		if [[ $BK == pending ]]; then # nothing read yet: clears the arrays, so derive is instant
			scan_apply <<<"E|the firewall was not read"
			derive
		fi
		build_status
		build_list
		toast "could not read the firewall — press r to retry" "$RE"
	fi
	return 0
}

# --- Details ----------------------------------------------------------------
bk_label() { # -> BKL
	case $BK in
	ufw) BKL=ufw ;; firewalld) BKL=firewalld ;; nft) BKL=nftables ;; iptables) BKL=iptables ;;
	netsh) BKL="Windows Firewall" ;; macos) BKL="macOS firewall" ;; *) BKL=$BK ;;
	esac
}

prim_label() { # -> PRIM, what Enter does for the selection
	case $BK in
	pending)
		PRIM=wait
		return
		;;
	none)
		PRIM=retry
		return
		;;
	esac
	if ! sel_gi; then
		PRIM=refresh
		((SHEET == 3)) && PRIM="new preset"
		return
	fi
	case $SHEET in
	0)
		case ${S_KEY[$GI]} in
		fw) if [[ $FW_ON == off ]]; then PRIM="turn on"; else PRIM="turn off"; fi ;;
		pin | pout) PRIM="set policy" ;;
		log | stealth | blockall | prof:*) PRIM="switch" ;;
		zone:*) PRIM="set target" ;;
		persist) PRIM="save for boot" ;;
		rollback) PRIM="keep the change" ;;
		bk:*) PRIM="show it" ;;
		backup:*) PRIM=restore ;;
		*) PRIM=view ;;
		esac
		;;
	1) PRIM=view ;;
	2)
		PRIM="allow / deny"
		[[ -z ${E_DK[$GI]:-} ]] || PRIM="limit it"
		;;
	3) PRIM=apply ;;
	esac
}

fw_num() { # n -> FN, a short count ("812", "12.4k", "3.1M")
	local n=$1
	if ((n < 10000)); then
		FN=$n
	elif ((n < 1000000)); then
		FN="$((n / 1000)).$((n % 1000 / 100))k"
	else
		FN="$((n / 1000000)).$((n % 1000000 / 100000))M"
	fi
}

det_fw_rules() { # the rule set: actions as one bar, rules per chain / zone
	local g w=chain
	local -a bars=()
	((${#U_ID[@]} > 1)) || return 0
	det_sub "rules"
	det_stack actions "allow|$TA_ALLOW|g|$TA_ALLOW" "limit|$TA_LIMIT|c|$TA_LIMIT" \
		"deny|$TA_DENY|r|$TA_DENY" "reject|$TA_REJ|y|$TA_REJ" "other|$TA_OTH|d|$TA_OTH" "off|$TA_OFF|d|$TA_OFF"
	((${#TG_NAME[@]} > 1)) || return 0
	[[ $BK == firewalld ]] && w=zone
	for ((g = 0; g < ${#TG_NAME[@]} && g < 24; g++)); do
		bars+=("${TG_NAME[$g]:-(none)}|${TG_N[$g]}|${TG_N[$g]}")
	done
	det_sub "rules per $w"
	det_bars 0 "${bars[@]}"
}

det_fw_expo() { # the exposure check as one bar
	((${#E_VERD[@]} > 1)) || return 0
	det_sub "exposure check"
	det_stack ports "past the rules|$TE_Y|r|$TE_Y" "exposed|$TE_R|r|$TE_R" "unfiltered|$TE_U|y|$TE_U" "open|$TE_O|g|$TE_O" \
		"blocked|$TE_B|c|$TE_B" "local|$TE_L|d|$TE_L" "idle|$TE_I|y|$TE_I" "unknown|$TE_K|y|$TE_K"
}

det_missing() {
	det_head "${BK}"
	if [[ $BK == pending ]]; then
		DL+=("${DI}reading the firewall…${R}")
		return
	fi
	DL+=("${RE}no firewall found${R}")
	DL+=("")
	dl_wrap "$TX" "${BK_NOTE:-Install ufw, firewalld, nftables or iptables (Windows and macOS have one built in), then press r.}"
}

det_empty() {
	if [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		DL+=("${TX}to clear the search.${R}")
		return
	fi
	case $SHEET in
	1)
		DL+=("${DI}no rules${R}")
		DL+=("")
		if ((NEED_ROOT)); then
			dl_wrap "$TX" "The rules need root to read. S asks for sudo once and rescans."
			DL+=("")
			dl_keys "S|rescan as root"
		else
			dl_wrap "$TX" "Nothing is configured yet. i adds a rule; the PRESETS sheet adds common sets."
			DL+=("")
			dl_keys "i|add a rule" "4|presets"
		fi
		;;
	2)
		DL+=("${DI}nothing to cross-check${R}")
		DL+=("")
		if [[ -z ${_PT_LIB_LOADED:-} ]]; then
			dl_wrap "$TX" "The exposure sheet needs lib/ports.sh from the toolbox."
		else
			dl_wrap "$TX" "No listening sockets were found (or they need root: S)."
		fi
		;;
	*) DL+=("${DI}nothing here${R}") ;;
	esac
}

det_status() {
	local i=$1 k=${S_KEY[$1]}
	det_head "${S_LBL[$i]}"
	det_state "${S_CODE[$i]}" "${S_VAL[$i]}"
	bk_label
	det_field backend "$BKL"
	case $k in
	fw)
		det_field incoming "${POL_IN:-?}"
		[[ $BK != firewalld && $BK != macos ]] && det_field outgoing "${POL_OUT:-?}"
		det_field rules "${#U_ID[@]}"
		[[ -n $ZONE ]] && det_field zone "$ZONE (changes go here)"
		[[ -n $PROFILE ]] && det_field profile "$PROFILE (active)"
		((NEED_ROOT)) && DL+=("${YE}rules need root to read — S${R}")
		[[ -n $BK_NOTE && $NEED_ROOT == 0 ]] && dl_wrap "$YE" "$BK_NOTE"
		;;
	guard)
		if ((NT_SSH)); then
			det_field from "$NT_SSH_FROM"
			det_field port "$NT_SSH_PORT"
		fi
		det_field sshd ":${SSHD_PORTS// /, :}"
		det_field undo "${ROLLBACK}s timer"
		;;
	backup:*)
		det_field file "${K_FILE[${k#backup:}]##*/}"
		det_long folder "$BACKUP_DIR" 2
		;;
	rollback)
		det_long state "$STATE_DIR" 2
		;;
	esac
	if [[ -n ${S_HINT[$i]} ]]; then
		DL+=("")
		dl_wrap "$DI" "${S_HINT[$i]}"
	fi
	if [[ $k == fw ]]; then
		det_fw_rules
		det_fw_expo
	fi
	cta_mark
	prim_label
	dl_cta "${S_CODE[$i]}" "${S_VAL[$i]}" "$PRIM"
	case $k in
	backup:*) dl_keys "U|restore" "d|delete" "B|new backup" ;;
	*) dl_keys "B|back up" "v|raw status" "L|log" "X|backend" ;;
	esac
}

det_rule() {
	local i=$1 v
	rule_label "$i"
	det_head "$RL"
	det_state "$RC" "$RS"
	det_field action "${U_ACT[$i]}"
	det_field dir "${U_DIR[$i]}"
	det_field proto "${U_PROTO[$i]}"
	v=${U_PORTS[$i]:-any}
	[[ $v == app ]] && v="(app profile)"
	det_field ports "$v"
	det_field from "${U_SRC[$i]}"
	case ${U_IF[$i]} in "" | ct | "ct new") ;; *) det_field iface "${U_IF[$i]#ct }" ;; esac
	[[ -n ${U_CMT[$i]} ]] && det_long note "${U_CMT[$i]}" 2
	case $BK in
	netsh)
		v=no
		[[ ${U_EN[$i]} == 1 ]] && v=yes
		det_field enabled "$v"
		[[ -n ${U_PROF[$i]} ]] && det_field profiles "${U_PROF[$i]}"
		[[ -n ${U_PROG[$i]:-} ]] && det_field program "${U_PROG[$i]}"
		[[ -n ${U_SVC[$i]:-} ]] && det_field service "${U_SVC[$i]}"
		;;
	nft) det_field chain "${U_GRP[$i]}" ;;
	iptables)
		v=${U_GRP[$i]}
		[[ ${U_V6[$i]} == 1 ]] && v+=" (v6)"
		det_field chain "$v"
		;;
	firewalld) [[ ${U_DIR[$i]} == docker ]] || det_field zone "${U_GRP[$i]}" ;;
	esac
	if [[ ${U_DIR[$i]} == docker ]]; then
		det_field for "ports Docker publishes"
		dl_wrap "$DI" "in DOCKER-USER, which Docker asks before its own rules; not kept after a restart of the machine"
	fi
	if [[ -n ${U_SHD[$i]:-} ]]; then
		rule_label "${U_SHD[$i]}"
		v="it says the same: this one can go"
		act_norm "${U_ACT[$i]}"
		[[ $AN == "${U_ACT[${U_SHD[$i]}]}" ]] || v="this one has no effect: K moves it up"
		dl_wrap "$YE" "never reached: an earlier rule (${U_ACT[${U_SHD[$i]}]} $RL) takes everything it is for; $v"
		rule_label "$i"
	fi
	fam_of "$i"
	case ${U_PAR[$i]:-} in
	closed) dl_wrap "$YE" "only for IPv$FM: over the other IP version this port is refused" ;;
	open) dl_wrap "$RE" "only for IPv$FM: over the other IP version this port is open" ;;
	esac
	case ${U_UNK[$i]} in 0) ;; 3) dl_wrap "$DI" "with a rate limit: see raw" ;; *) dl_wrap "$YE" "has conditions this tool cannot judge: see raw" ;; esac
	((U_CATCH[i])) && dl_wrap "$DI" "catch-all: new rules are inserted above it"
	det_long raw "${U_RAW[$i]}" 3
	det_fw_place "$i"
	cta_mark
	dl_cta "$RC" "$RS" "view"
	case $BK in
	netsh) dl_keys "t|on/off" "e|edit" "d|delete" "i|add" ;;
	macos) dl_keys "t|allow/block" "d|remove" "i|add app" ;;
	firewalld) dl_keys "e|edit" "d|delete" "i|add" "p|all rules" ;;
	*) dl_keys "K J|move" "e|edit" "d|delete" "i|add" ;;
	esac
}

det_fw_place() { # rule index : its place in the chain, the policy after it, hit counters
	local i=$1 g=${U_GI[$1]:-0} v="" k x w=chain
	local -a bars=()
	[[ $BK == macos ]] && return 0
	det_sub "evaluation"
	[[ $BK == firewalld ]] && w=zone
	# Order decides only where the first match wins (ufw, iptables, nft);
	# netsh and firewalld rules are not ordered.
	if [[ $BK == netsh || $BK == firewalld && ${U_DIR[$i]} != docker ]]; then
		det_field order "none: a deny wins"
	elif [[ -n ${U_GRP[$i]} ]]; then
		det_field order "${U_POS[$i]:-?} of ${TG_N[$g]:-?} in this $w"
	else
		det_field order "${U_POS[$i]:-?} of ${TG_N[$g]:-?}"
	fi
	if [[ ${U_DIR[$i]} == docker ]]; then
		v=""
		det_field after "Docker lets it in"
	elif [[ $BK == nft ]]; then
		for ((k = 0; k < ${#H_KEY[@]}; k++)); do
			[[ ${H_KEY[$k]} == "${U_GRP[$i]}" ]] && v="${H_POL[$k]} (${H_HOOK[$k]} hook)"
		done
	elif [[ ${U_DIR[$i]} == out ]]; then
		v=$POL_OUT
	else
		v=$POL_IN
	fi
	[[ -n $v ]] && det_field policy "$v when no rule matches"
	if [[ -n ${U_HIT[$i]:-} ]]; then
		fw_num "${U_HIT[$i]}"
		if ((U_HIT[i])); then det_field hits "$FN packets"; else det_field hits "never matched"; fi
		v=""
		if [[ -n $CNT_UP ]]; then
			v=" ($((CNT_UP / 3600)) h)"
			((CNT_UP < 172800)) || v=" ($((CNT_UP / 86400)) days)"
		fi
		[[ $BK == macos ]] || dl_wrap "$DI" "counted since the rules were last loaded, at the longest since this machine started$v"
		for x in ${TG_HL[$g]}; do
			rule_label "$x"
			fw_num "${U_HIT[$x]}"
			k=""
			((x == i)) && k=a
			bars+=("$RL|${U_HIT[$x]}|$FN|$k")
		done
		if ((${#bars[@]} > 1)); then
			det_sub "hits in this chain"
			det_bars 0 "${bars[@]}"
		fi
		rule_label "$i"
	else
		case $BK in
		netsh) v="no counter: Windows does not count" ;;
		firewalld) v="no counter: firewalld does not count per rule" ;;
		nft) v="no counter: the rule has no \"counter\"" ;;
		ufw) v="not known: ufw is off, or the rule could not be found in the kernel" ;;
		*) v="no counter" ;;
		esac
		dl_wrap "$DI" "hits: $v"
	fi
}

det_expo() {
	local i=$1 x=${E_LI[$1]} r=${E_RULE[$1]}
	det_head "${E_PORT[$i]}/${E_PROTO[$i]}"
	det_state "${E_CODE[$i]}" "${E_VERD[$i]}"
	PT_WK=""
	[[ -n ${_PT_LIB_LOADED:-} ]] && pt_wellknown "${E_PORT[$i]}"
	[[ -n $PT_WK ]] && det_field service "$PT_WK"
	if ((x >= 0)); then
		det_field process "${X_NAME[$x]:-?}${X_PID[$x]:+ (pid ${X_PID[$x]})}"
		det_list "bound" "${X_ADDRS[$x]# }" " "
		det_field scope "${X_SC[$x]}"
	fi
	x=${E_DK[$i]:-}
	if [[ -n $x ]]; then
		det_field docker "${D_NAME[$x]:-not known}"
		det_field goes\ to "${D_CIP[$x]} port ${D_CPORT[$x]}"
		[[ ${E_VERD[$i]} != bypass ]] || dl_wrap "$RE" "the rules on sheet 2 do not stop this port"
	fi
	if ((r >= 0)); then
		rule_label "$r"
		det_field rule "$RL"
	fi
	dl_wrap "$TX" "${E_WHY[$i]}"
	[[ $BK == netsh ]] && dl_wrap "$DI" "Program and service rules count only for the program that listens."
	det_fw_expo
	cta_mark
	prim_label
	dl_cta "${E_CODE[$i]}" "${E_VERD[$i]}" "$PRIM"
	dl_keys "i|add rule" "v|process" "2|rules"
}

det_preset() {
	local i=$1 r code=d st="not applied" t
	local -a parts
	if ((PR_HAVE[i] == PR_TOT[i] && PR_TOT[i] > 0)); then code=g st=applied; elif ((PR_HAVE[i] > 0)); then code=y st="partly applied"; fi
	det_head "${PR_NAME[$i]}"
	det_state "$code" "$st"
	dl_wrap "$TX" "${PR_DESC[$i]}"
	((PR_TOT[i] > 0)) && det_meter_row applied $((PR_HAVE[i] * 100 / PR_TOT[i])) "${PR_HAVE[$i]} of ${PR_TOT[$i]} rules"
	det_sub "rules"
	IFS=';' read -r -a parts <<<"${PR_RULES[$i]}"
	for r in "${parts[@]}"; do
		trim_to r "$r"
		[[ -n $r ]] || continue
		preset_rule "$r"
		t=""
		if ! any_src "$PS"; then
			ctl_clean t "$PS"
			t=" ${DI}← $t${R}"
		fi
		ctl_clean r "$PA $PPORTS/$PP"
		if rule_present "$PA" "$PP" "$PPORTS" "$PS"; then
			DL+=("${GR}✔${R} ${MU}$r${R}$t")
		else
			DL+=("${DI}·${R} ${MU}$r${R}$t")
		fi
	done
	((PR_OWN[i])) && det_field source "presets.conf"
	cta_mark
	dl_cta "$code" "$st" "apply"
	if ((PR_OWN[i])); then dl_keys "i|new preset" "d|delete preset"; else dl_keys "i|new preset"; fi
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if [[ $BK == pending || $BK == none ]]; then
		det_missing
		return
	fi
	if ! sel_gi; then
		det_empty
		return
	fi
	case $SHEET in
	0) det_status "$GI" ;;
	1) det_rule "$GI" ;;
	2) det_expo "$GI" ;;
	3) det_preset "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("t|on/off" "B|back up" "U|restore" "v|raw" "L|log" "X|backend" "S|sudo") ;;
	1)
		case $BK in
		netsh | macos) KK=("i|add" "d|delete" "t|on/off" "e|edit" "p|all" "v|view" "L|log") ;;
		firewalld) KK=("i|add" "d|delete" "e|edit" "p|all" "v|view" "B|back up" "L|log") ;;
		*) KK=("i|add" "d|delete" "e|edit" "K J|move" "p|all" "v|view" "B|back up" "L|log") ;;
		esac
		;;
	2) KK=("i|add rule" "v|process" "B|back up") ;;
	3) KK=("i|new preset" "d|delete" "B|back up") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0)
		ST_C="  ${GR}●${R}${DI} ok  ${R}${YE}●${R}${DI} attention  ${R}${RE}●${R}${DI} risk${R}"
		ST_P="  ● ok  ● attention  ● risk"
		;;
	1)
		ST_C="  ${GR}●${R}${DI} allow  ${R}${RE}●${R}${DI} deny / reject  ${R}${DI}○ off / other${R}"
		ST_P="  ● allow  ● deny / reject  ○ off / other"
		;;
	2)
		ST_C="  ${GR}●${R}${DI} open by rule  ${R}${YE}●${R}${DI} unfiltered / idle  ${R}${RE}●${R}${DI} exposed${R}"
		ST_P="  ● open by rule  ● unfiltered / idle  ● exposed"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} applied  ${R}${YE}●${R}${DI} partly  ${R}${DI}○ not applied${R}"
		ST_P="  ● applied  ● partly  ○ not applied"
		;;
	esac
	if ((SHOW_ALL && SHEET == 1)); then
		ST_C+="${DI}  ·  all rules${R}"
		ST_P+="  ·  all rules"
	fi
}

sheet_counts() {
	local i a=0 d=0 x=0
	case $SHEET in
	0)
		bk_label
		CNP="$BKL  ·  ${#U_ID[@]} rules"
		((${#U_ID[@]} == 1)) && CNP="$BKL  ·  1 rule"
		;;
	1)
		for ((i = 0; i < ${#U_ID[@]}; i++)); do
			rule_shown "$i" || continue
			case ${U_ACT[$i]} in allow | limit) a=$((a + 1)) ;; deny | reject) d=$((d + 1)) ;; esac
		done
		CNP="${COUNT} shown  ·  ${a} allow  ·  ${d} deny"
		;;
	2)
		for ((i = 0; i < ${#E_CODE[@]}; i++)); do [[ ${E_CODE[$i]} == r ]] && x=$((x + 1)); done
		CNP="${COUNT} ports  ·  ${x} exposed"
		;;
	*)
		for ((i = 0; i < ${#PR_NAME[@]}; i++)); do ((PR_HAVE[i] == PR_TOT[i] && PR_TOT[i] > 0)) && a=$((a + 1)); done
		CNP="${COUNT} presets  ·  ${a} applied"
		;;
	esac
}

header_right2() { # cols -> H2 / H2P
	local st c pre post
	case $BK in
	pending)
		H2P="firewall …"
		H2="${DI}${H2P}${R}"
		;;
	none)
		H2P="no firewall found"
		H2="${RE}${H2P}${R}"
		;;
	*)
		bk_label
		pre="$BKL  ·  "
		if ((NEED_ROOT)); then
			H2P="${pre}needs root (S)"
			H2="${DI}${pre}${R}${YE}needs root (S)${R}"
			return
		fi
		st=$FW_ON c=$GR
		case $FW_ON in off) c=$RE ;; on | always) st=on ;; partial) c=$YE ;; *) st="?" c=$YE ;; esac
		post="  ·  in ${POL_IN:-?}"
		(($1 < 100)) && post=""
		H2P="$pre$st$post"
		H2="${DI}${pre}${R}${c}${st}${R}${DI}${post}${R}"
		;;
	esac
}

empty_msg() {
	case $BK in
	pending) EMSG="reading the firewall…" ;;
	none) EMSG="${BK_NOTE:-no firewall tool found} — r retries" ;;
	*)
		if [[ -n $QUERY ]]; then
			EMSG="nothing matches “${QUERY}” — Esc clears"
		elif ((SHEET == 1 && NEED_ROOT)); then
			EMSG="rules need root — S rescans with sudo"
		elif ((SHEET == 1)); then
			EMSG="no rules — i adds one"
		else
			EMSG="nothing here"
		fi
		;;
	esac
}

on_return() { start_scan; }

cmd_label() { # cmd... -> SHOWN, as the user would type it (sudo when it applies)
	local pre="" w
	case $1 in
	as_root)
		pre=${SUDO:+sudo }
		shift
		;;
	esac
	case $1 in
	nt_nopc) set -- "${@:2}" ;;
	esac
	set -- "${1%.exe}" "${@:2}"
	set -- "${1##*/}" "${@:2}"
	SHOWN=$pre
	for w in "$@"; do
		case $w in
		*[[:space:]\"\'\$\>\<\|\;\&\{\}\(\)\*]* | "") SHOWN+="'${w//\'/\'\\\'\'}' " ;;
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
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}4${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      set · view · allow/deny · apply"
		"${B}/${R}              search this sheet"
		"${B}r${R}              refresh"
		""
		"${A}status${R}         ${B}t${R} firewall on/off ${DI}·${R} ${B}Enter${R} policies, logging"
		"${A}rules${R}          ${B}i${R} add ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}d${R} delete ${DI}·${R} ${B}t${R} on/off"
		"               ${B}K${R} / ${B}J${R} move up / down ${DI}(ufw, nft, iptables, Docker)${R}"
		"               ${B}p${R} every rule ${DI}·${R} ${B}v${R} raw ${DI}·${R} ${B}L${R} the log"
		"${A}exposure${R}       ${B}Enter${R} allow or deny a port; limit one of Docker"
		"${A}presets${R}        ${B}Enter${R} apply ${DI}·${R} ${B}i${R} new ${DI}·${R} ${B}d${R} delete your own"
		"${A}safety${R}         ${B}B${R} back up ${DI}·${R} ${B}U${R} restore ${DI}·${R} ${B}X${R} backend ${DI}·${R} ${B}S${R} sudo"
		"               risky changes undo themselves in ${ROLLBACK}s unless kept"
		"               over SSH, cutting your session needs the port typed"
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

# --- Plans: the commands a change runs (previewed, then run one by one) --------
# Each entry is an argv joined with \x1f; its first word is the mode:
# R as root (sudo when needed), W a Windows program, U as the user.
PLAN=()
pl() {
	local IFS=$'\x1f'
	PLAN+=("$*")
}

plan_argv() { # mode args… -> PX
	case $1 in
	R) PX=(as_root "${@:2}") ;;
	W) PX=(nt_nopc "${@:2}") ;;
	*) PX=("${@:2}") ;;
	esac
}

plan_show() {
	local e
	local -a a
	for e in ${PLAN[@]+"${PLAN[@]}"}; do
		IFS=$'\x1f' read -r -a a <<<"$e"
		plan_argv "${a[@]}"
		cmd_label "${PX[@]}"
		printf '    %s$ %s%s\n' "$DI" "$SHOWN" "$R"
	done
}

run_plan() { # -> 0 when every command succeeded (stops at the first failure)
	local e
	local -a a
	for e in ${PLAN[@]+"${PLAN[@]}"}; do
		IFS=$'\x1f' read -r -a a <<<"$e"
		plan_argv "${a[@]}"
		run_shown "${PX[@]}" || return 1
	done
	return 0
}

nft_set() { # ports -> NS ("80", "8000-8100" or "{ 80, 443 }")
	NS=$1
	[[ $NS == *,* ]] && NS="{ ${NS//,/, } }"
}

catch_of() { # group v6 -> CI (index of the first catch-all rule there; -1)
	local i
	CI=-1
	for ((i = 0; i < ${#U_ID[@]}; i++)); do
		((U_CATCH[i])) || continue
		[[ ${U_GRP[$i]} == "$1" ]] || continue
		[[ -z ${2:-} || ${U_V6[$i]} == "$2" ]] || continue
		CI=$i
		return 0
	done
	return 1
}

plan_add() { # act dir proto ports src comment -> PLAN entries; 1 + MSG when unsupported
	local act=$1 dir=$2 proto=$3 ports=$4 src=$5 cmt=$6 b x fam
	local -a a parts
	MSG=""
	[[ $ports == any ]] && ports=""
	any_src "$src" && src=any
	case $BK in
	ufw)
		bin_of ufw
		a=(R "$BN")
		[[ $dir == fwd ]] && a+=(route)
		a+=("$act")
		[[ $dir == in || $dir == out ]] && a+=("$dir")
		[[ $proto != any ]] && a+=(proto "$proto")
		a+=(from "$src" to any)
		[[ -n $ports ]] && a+=(port "${ports//-/:}")
		[[ -n $cmt ]] && a+=(comment "$cmt")
		pl "${a[@]}"
		;;
	firewalld)
		[[ $dir == in ]] || {
			MSG="firewalld zones filter incoming traffic only"
			return 1
		}
		bin_of firewall-cmd
		b=$BN
		local verdict=accept
		[[ $act == deny ]] && verdict=drop
		[[ $act == reject ]] && verdict=reject
		IFS=, read -r -a parts <<<"$ports"
		if [[ $verdict == accept && $src == any && -n $ports && $proto != any ]]; then
			a=(R "$b" --permanent "--zone=${ZONE:-public}")
			for x in "${parts[@]}"; do a+=("--add-port=$x/$proto"); done
			pl "${a[@]}"
		else
			fam=ipv4
			[[ $src == *:* ]] && fam=ipv6
			((${#parts[@]})) || parts=("")
			for x in "${parts[@]}"; do
				local rr="rule"
				[[ $src != any ]] && rr+=" family=\"$fam\" source address=\"$src\""
				[[ -n $x ]] && rr+=" port port=\"$x\" protocol=\"${proto/any/tcp}\""
				rr+=" $verdict"
				pl R "$b" --permanent "--zone=${ZONE:-public}" "--add-rich-rule=$rr"
			done
		fi
		pl R "$b" --reload
		;;
	nft)
		bin_of nft
		b=$BN
		local tgt=$NFT_T
		[[ $dir == out ]] && tgt=$NFT_TO
		if [[ $dir == fwd ]]; then
			MSG="forward rules: edit the ruleset by hand (v shows it)"
			return 1
		fi
		if [[ -z $tgt ]]; then
			if [[ $dir == out ]]; then
				MSG="there is no output chain to add to"
				return 1
			fi
			pl R "$b" add table inet filter
			pl R "$b" add chain inet filter input "{ type filter hook input priority 0 ; policy accept ; }"
			tgt="inet filter input"
		fi
		local -a e=()
		if [[ $src != any ]]; then
			if [[ $src == *:* ]]; then e+=(ip6 saddr "$src"); else e+=(ip saddr "$src"); fi
		fi
		if [[ -n $ports ]]; then
			nft_set "$ports"
			e+=("$proto" dport "$NS")
		elif [[ $proto != any ]]; then
			e+=(meta l4proto "$proto")
		fi
		case $act in allow | limit) e+=(accept) ;; deny) e+=(drop) ;; reject) e+=(reject) ;; esac
		[[ -n $cmt ]] && e+=(comment "\"${cmt//\"/}\"")
		read -r -a parts <<<"$tgt"
		if catch_of "$tgt"; then
			pl R "$b" insert rule "${parts[@]}" position "${U_ID[$CI]##* }" "${e[@]}"
		else
			pl R "$b" add rule "${parts[@]}" "${e[@]}"
		fi
		;;
	iptables)
		local ch=INPUT
		[[ $dir == out ]] && ch=OUTPUT
		[[ $dir == fwd ]] && ch=FORWARD
		local -a fams=(4)
		if [[ $src == any && -n ${EDITED:-} ]]; then
			[[ ${U_V6[$EDITED]} == 1 ]] && fams=(6) # the rule of the other family is one of its own
		elif bin_of ip6tables && [[ $src == any ]]; then fams+=(6); fi
		[[ $src == *:* ]] && fams=(6)
		for fam in "${fams[@]}"; do
			if [[ $fam == 6 ]]; then bin_of ip6tables; else bin_of iptables; fi
			a=(R "$BN")
			if catch_of "$ch" "$([[ $fam == 6 ]] && printf 1 || printf 0)"; then
				x=${U_ID[$CI]##* }
				# An edit deletes its rule first: what follows moves up by one.
				[[ -n ${EDITED:-} && ${U_GRP[$EDITED]} == "$ch" && ${U_V6[$EDITED]} == "${U_V6[$CI]}" ]] && ((EDITED < CI)) && x=$((x - 1))
				a+=(-I "$ch" "$x")
			else
				a+=(-A "$ch")
			fi
			[[ $proto != any ]] && a+=(-p "$proto")
			[[ $src != any ]] && a+=(-s "$src")
			if [[ -n $ports ]]; then
				if [[ $ports == *,* ]]; then
					a+=(-m multiport --dports "${ports//-/:}")
				else
					a+=(-m "$proto" --dport "${ports//-/:}")
				fi
			fi
			[[ -n $cmt ]] && a+=(-m comment --comment "$cmt")
			case $act in allow | limit) a+=(-j ACCEPT) ;; deny) a+=(-j DROP) ;; reject) a+=(-j REJECT) ;; esac
			pl "${a[@]}"
		done
		;;
	netsh)
		local nm=${cmt:-"cli-toolbox ${ports:-any}/$proto"} pr=any
		[[ $proto == tcp ]] && pr=TCP
		[[ $proto == udp ]] && pr=UDP
		a=(W netsh.exe advfirewall firewall add rule "name=$nm" "dir=$dir")
		case $act in allow | limit) a+=(action=allow) ;; *) a+=(action=block) ;; esac
		a+=("protocol=$pr")
		[[ -n $ports && $pr != any ]] && a+=("localport=$ports")
		a+=("remoteip=$src")
		pl "${a[@]}"
		;;
	*)
		MSG="adding rules is not supported here"
		return 1
		;;
	esac
	return 0
}

plan_del() { # rule index -> PLAN; 1 + MSG when it cannot be deleted here
	local i=$1 id=${U_ID[$1]} b z k v
	local -a w
	MSG=""
	if [[ ${U_DIR[$i]} == docker ]]; then
		b=$DK_IPT
		[[ $id == 4* ]] || b=$DK_IPT6
		pl R "$b" -D DOCKER-USER "${id##* }"
		return 0
	fi
	case $BK in
	ufw)
		bin_of ufw
		split_words "${id#s:}"
		if [[ ${WORDS[0]} == route ]]; then
			pl R "$BN" --force route delete "${WORDS[@]:1}"
		else
			pl R "$BN" --force delete "${WORDS[@]}"
		fi
		;;
	firewalld)
		bin_of firewall-cmd
		z=${id%%#*}
		k=${id#*#}
		v=${k#*#}
		k=${k%%#*}
		case $k in
		port) pl R "$BN" --permanent "--zone=$z" "--remove-port=$v" ;;
		service) pl R "$BN" --permanent "--zone=$z" "--remove-service=$v" ;;
		source) pl R "$BN" --permanent "--zone=$z" "--remove-source=$v" ;;
		protocol) pl R "$BN" --permanent "--zone=$z" "--remove-protocol=$v" ;;
		rich) pl R "$BN" --permanent "--zone=$z" "--remove-rich-rule=$v" ;;
		esac
		pl R "$BN" --reload
		;;
	nft)
		bin_of nft
		read -r -a w <<<"$id"
		pl R "$BN" delete rule "${w[0]}" "${w[1]}" "${w[2]}" handle "${w[3]}"
		;;
	iptables)
		read -r -a w <<<"$id"
		if [[ ${w[0]} == 6 ]]; then bin_of ip6tables; else bin_of iptables; fi
		pl R "$BN" -D "${w[1]}" "${w[2]}"
		;;
	netsh)
		local -a a=(W netsh.exe advfirewall firewall delete rule "name=$id" "dir=${U_DIR[$i]}")
		case ${U_PROTO[$i]} in
		tcp | udp)
			a+=("protocol=${U_PROTO[$i]}")
			[[ -n ${U_PORTS[$i]} ]] && a+=("localport=${U_PORTS[$i]}")
			;;
		esac
		pl "${a[@]}"
		;;
	macos)
		if [[ ${U_GRP[$i]} == pf ]]; then
			MSG="pf rules are read only here (edit /etc/pf.conf)"
			return 1
		fi
		bin_of alf
		pl R "$BN" --remove "${id#app:}"
		;;
	*) return 1 ;;
	esac
	return 0
}

plan_fw() { # on|off -> PLAN; 1 + MSG
	local v=$1
	MSG=""
	case $BK in
	ufw)
		bin_of ufw
		if [[ $v == on ]]; then pl R "$BN" --force enable; else pl R "$BN" disable; fi
		;;
	firewalld)
		bin_of systemctl && [[ -d ${FW_SYSTEMD_DIR:-/run/systemd/system} ]] || {
			MSG="systemd is not running here: start or stop firewalld by hand"
			return 1
		}
		if [[ $v == on ]]; then pl R "$BN" enable --now firewalld; else pl R "$BN" disable --now firewalld; fi
		;;
	nft)
		if bin_of systemctl && [[ -d ${FW_SYSTEMD_DIR:-/run/systemd/system} ]] &&
			[[ -f /lib/systemd/system/nftables.service || -f /usr/lib/systemd/system/nftables.service ]]; then
			if [[ $v == on ]]; then pl R "$BN" start nftables; else pl R "$BN" stop nftables; fi
		else
			MSG="nftables has no off switch here (no nftables service) — B backs up, then edit the rules"
			return 1
		fi
		;;
	iptables)
		MSG="iptables has no off switch: set the incoming policy to allow instead"
		return 1
		;;
	netsh) pl W netsh.exe advfirewall set allprofiles state "$v" ;;
	macos)
		bin_of alf
		pl R "$BN" --setglobalstate "$v"
		;;
	*) return 1 ;;
	esac
	return 0
}

plan_policy() { # in|out allow|deny|reject -> PLAN; 1 + MSG
	local d=$1 v=$2 b
	MSG=""
	case $BK in
	ufw)
		bin_of ufw
		if [[ $d == in ]]; then pl R "$BN" default "$v" incoming; else pl R "$BN" default "$v" outgoing; fi
		;;
	firewalld)
		bin_of firewall-cmd
		local t=default
		[[ $v == allow ]] && t=ACCEPT
		[[ $v == deny ]] && t=DROP
		pl R "$BN" --permanent "--zone=${ZONE:-public}" "--set-target=$t"
		pl R "$BN" --reload
		;;
	nft)
		bin_of nft
		local tgt=$NFT_T p=accept
		[[ $d == out ]] && tgt=$NFT_TO
		[[ $v != allow ]] && p=drop
		[[ -n $tgt ]] || {
			MSG="there is no $d chain to set a policy on"
			return 1
		}
		local -a w
		read -r -a w <<<"$tgt"
		pl R "$BN" chain "${w[@]}" "{ policy $p ; }"
		;;
	iptables)
		local ch=INPUT p=ACCEPT
		[[ $d == out ]] && ch=OUTPUT
		[[ $v != allow ]] && p=DROP
		bin_of iptables
		pl R "$BN" -P "$ch" "$p"
		bin_of ip6tables && pl R "$BN" -P "$ch" "$p"
		;;
	netsh)
		local i=$POL_IN o=$POL_OUT
		[[ $d == in ]] && i=$v || o=$v
		local pi=blockinbound po=allowoutbound
		[[ $i == allow ]] && pi=allowinbound
		[[ $o == deny || $o == reject ]] && po=blockoutbound
		pl W netsh.exe advfirewall set allprofiles firewallpolicy "$pi,$po"
		;;
	macos)
		bin_of alf
		[[ $d == in ]] || {
			MSG="the macOS firewall does not filter outgoing traffic"
			return 1
		}
		if [[ $v == allow ]]; then pl R "$BN" --setblockall off; else pl R "$BN" --setblockall on; fi
		;;
	*) return 1 ;;
	esac
	return 0
}

# --- Snapshots: back up and restore the whole firewall (sh text, run as root) --
snap_text() { # file -> SNAP_T (makes the snapshot) and REST_T (restores it)
	local f=$1 q q6 b w
	shq "$f"
	q=$SQ
	SNAP_T="" REST_T=""
	case $BK in
	dkuser) # only the chain: Docker changes the rest whenever a container starts
		local fam g
		for fam in 4 6; do
			b=$DK_IPT g=$f
			[[ $fam == 4 ]] || b=$DK_IPT6 g="$f.v6"
			[[ -n $b ]] || continue
			shq "$g"
			q=$SQ
			shq "$b"
			SNAP_T+="${SNAP_T:+ && }r=\$($SQ -S DOCKER-USER) && { echo '*filter'; echo ':DOCKER-USER - [0:0]'; echo \"\$r\" | grep '^-A '; echo COMMIT; } > $q"
			shq "$b-restore"
			# The chain is emptied and filled in one step.
			SNAP_T+=" && $SQ --noflush --test < $q" REST_T+="${REST_T:+ && }$SQ --noflush < $q"
		done
		[[ -n $SNAP_T ]] || return 1
		;;
	ufw)
		bin_of ufw
		shq "$BN"
		b=$SQ
		SNAP_T="tar czf $q -C / etc/ufw \$([ -f /etc/default/ufw ] && echo etc/default/ufw)"
		REST_T="tar xzf $q -C / && if grep -q '^ENABLED=yes' /etc/ufw/ufw.conf; then $b --force enable >/dev/null && $b reload >/dev/null; else $b --force disable >/dev/null; fi"
		;;
	firewalld)
		bin_of firewall-cmd
		shq "$BN"
		b=$SQ
		SNAP_T="tar czf $q -C / etc/firewalld"
		REST_T="tar xzf $q -C / && { $b --state >/dev/null 2>&1 && $b --reload >/dev/null || :; }"
		;;
	nft)
		bin_of nft
		shq "$BN"
		b=$SQ
		# Rules made by iptables can be listed by nft, but not always loaded again.
		SNAP_T="{ { echo 'flush ruleset'; $b list ruleset; } > $q && $b -c -f $q; } || { echo 'nft cannot load its own listing again (rules made by iptables?): use the iptables backend, X or FW_BACKEND=iptables' >&2; exit 1; }"
		REST_T="$b -f $q"
		;;
	iptables)
		shq "${f%.v4}.v6"
		q6=$SQ
		bin_of iptables-save && shq "$BN" && SNAP_T="$SQ > $q"
		bin_of ip6tables-save && shq "$BN" && SNAP_T+=" && { $SQ > $q6 2>/dev/null || :; }"
		bin_of iptables-restore && shq "$BN" && REST_T="$SQ < $q" && SNAP_T+=" && $SQ --test < $q"
		bin_of ip6tables-restore && shq "$BN" && REST_T+=" && { [ -s $q6 ] && $SQ < $q6 || :; }"
		[[ -n $SNAP_T && -n $REST_T ]] || return 1
		;;
	netsh)
		w=$f
		command -v cygpath >/dev/null 2>&1 && w=$(cygpath -w "$f")
		shq "$w"
		SNAP_T="MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' netsh.exe advfirewall export $SQ"
		REST_T="MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' netsh.exe advfirewall import $SQ"
		;;
	macos)
		bin_of alf
		shq "$BN"
		b=$SQ
		SNAP_T="{ $b --getglobalstate; $b --getstealthmode; $b --getblockall; } > $q"
		REST_T="if sed -n 1p $q | grep -qE 'State = [12]|enabled'; then $b --setglobalstate on; else $b --setglobalstate off; fi; if sed -n 3p $q | grep -qiE 'enabled| on'; then $b --setblockall on; else $b --setblockall off; fi"
		;;
	*) return 1 ;;
	esac
	return 0
}

stamp() { STAMP=$(date +%Y%m%d-%H%M%S); } # one fork, action paths only

# --- Safe apply: snapshot, an undo timer, the change, then "keep it?" ---------
arm_rollback() { # -> UN_ON=1 and UN_REST; 1 when no safety net could be set up
	local f
	UN_ON=0
	mkdir -p "$STATE_DIR" 2>/dev/null || return 1
	stamp
	STAMP+="-$$" # two calls in one second must not share a timer
	f="$STATE_DIR/rollback-$STAMP.$EXT"
	snap_text "$f" || return 1
	printf '  %sSafety net: a snapshot now, and an automatic undo in %ss unless you keep the change.%s\n' "$DI" "$ROLLBACK" "$R"
	run_shown as_root sh -c "$SNAP_T" || return 1
	[[ -s $f ]] || {
		printf '  %sthe snapshot file was not written%s\n' "$RE" "$R"
		return 1
	}
	un_arm "$REST_T" "$STAMP"
}

rule_may() { # rule port from : 0 when it could be what lets this session in, also when nobody can tell
	local s=${U_SRC[$1]} ports=${U_PORTS[$1]} v6=0
	((U_EN[$1])) || return 1
	case ${U_ACT[$1]} in allow | limit) ;; other) [[ -n ${U_JMP[$1]:-} ]] || return 1 ;; *) return 1 ;; esac
	case ${U_DIR[$1]} in in | jump) ;; *) return 1 ;; esac
	case ${U_PROTO[$1]} in tcp | any | all | Any | "") ;; *) return 1 ;; esac
	[[ $3 == *:* ]] && v6=1
	[[ $BK == iptables && ${U_V6[$1]} != "$v6" ]] && return 1
	[[ $BK == firewalld && -n $EV_ZONE && ${U_GRP[$1]} != "$EV_ZONE" ]] && return 1
	[[ -n ${U_PROG[$1]:-} && ${U_PROG[$1]} != sshd.exe ]] && return 1
	[[ ${U_IF[$1]} == lo && $3 != 127.* && $3 != ::1 ]] && return 1
	port_in "$2" "$ports" || [[ $ports == *[!0-9,\ -]* ]] || return 1
	[[ -z $3 || $3 == :: || $s == *[!0-9A-Fa-f.:/,\ ]* ]] || src_in "$3" "$s"
}

change_may() { # port from : the session is already not explained by the rules: 0 when the change could still cut it
	local i rt="" EV_PROC=""
	((EVO_RELOAD)) && rt=$RT_IDX
	for i in "$EVO_SKIP" $EVO_SKIP2 $rt; do
		((i >= 0)) && rule_may "$i" "$1" "$2" && return 0
	done
	fw_win && EV_PROC=sshd.exe
	for i in $EVO_EN; do
		case ${U_ACT[$i]} in deny | reject) rule_hits "$i" tcp "$1" "$2" && return 0 ;; esac
	done
	[[ $EVO_ACT == deny ]] && virt_hits tcp "$1" "$2" && return 0
	[[ -n $EVO_POL && $EVO_POL != allow ]] || return 1
	as_now pol_of "$2"
	[[ $PO != deny && $PO != reject ]]
}

zone_lost() { # from : 0 when a source binding goes that may put this session into its zone
	local i
	[[ $BK == firewalld ]] || return 1
	for i in "$EVO_SKIP" $RT_IDX; do
		((i >= 0)) && [[ ${U_ID[$i]} == *"#source#"* ]] || continue
		[[ -z $1 || $1 == :: || ${U_SRC[$i]} == *[!0-9A-Fa-f.:/]* ]] && return 0
		nt_in_net "$1" "${U_SRC[$i]}" && return 0
	done
	return 1
}

# nftables and iptables filter the answers to a session too (the others let what is
# connected pass). A rule meets them by the port of the client.
out_hit() { # 0 when the pending outgoing deny meets the answers to this session
	local p ports s d c
	IFS='|' read -r p ports s d <<<"$EVO_ADD"
	[[ $d == out && $EVO_ACT == deny ]] || return 1
	case $p in any | tcp) ;; *) return 1 ;; esac
	any_src "$s" || [[ -z $NT_SSH_LADDR ]] || src_in "${NT_SSH_LADDR#::ffff:}" "$s" || return 1
	read -r _ c _ <<<"${SSH_CONNECTION:-${NT_SC:-}}"
	if [[ $c =~ ^[0-9]+$ ]]; then port_in "$c" "$ports"; else [[ -z $ports || $ports == *-* ]]; fi
}

out_pass() { # port from : 0 when the answers to this session get out, as far as the rules tell
	local i q k=OUTPUT pol=$POL_OUT v6=0 raw
	[[ $2 == *:* ]] && v6=1
	case $BK in
	iptables) ((v6)) && pol=$POL_OUT6 ;;
	nft)
		k=$NFT_TO
		((EVO_SKIP >= 0)) && [[ ${U_DIR[$EVO_SKIP]} == out ]] && k=${U_GRP[$EVO_SKIP]}
		case $k in "" | netdev*) return 0 ;; "ip "*) ((v6)) && return 0 ;; "ip6 "*) ((v6)) || return 0 ;; esac
		for ((i = 0; i < ${#H_KEY[@]}; i++)); do [[ ${H_KEY[$i]} == "$k" ]] && pol=${H_POL[$i]}; done
		;;
	*) return 0 ;;
	esac
	[[ -z $EVO_OPOL ]] || pol=$EVO_OPOL
	for ((q = 0; q < ${#U_ID[@]}; q++)); do
		i=$q
		if ((q == EVO_SA)); then i=$EVO_SB; elif ((q == EVO_SB)); then i=$EVO_SA; fi
		[[ ${U_GRP[$i]} == "$k" ]] || continue
		[[ $BK == nft || ${U_V6[$i]} == "$v6" ]] || continue
		((i == EVO_SKIP)) || [[ $EVO_SKIP2 == *" $i "* ]] && continue
		((U_CATCH[i])) && return 1 # a new rule goes in front of it: no difference
		case "${U_ACT[$i]}|${U_PROTO[$i]}|${U_PORTS[$i]}" in "allow|tcp|" | "allow|any|" | "allow|all|") ;; *) continue ;; esac
		((U_UNK[i] == 1)) && continue
		raw=" ${U_RAW[$i]} "
		any_src "${U_SRC[$i]}" || continue
		case $raw in
		*"sport $1 "*) return 0 ;;
		*sport*) ;;
		*ESTABLISHED* | *established*) [[ ${U_IF[$i]} == ct || ${U_IF[$i]} == "ct new" ]] && return 0 ;;
		*) [[ -z ${U_IF[$i]} ]] && return 0 ;;
		esac
	done
	out_hit && return 1
	[[ $pol != deny && $pol != reject ]]
}

ev_weaker() { # EVD now, EVD after : 0 when a rule may newly stop it, or lost one that may let it in before that
	local w i n a
	for w in $2; do
		i=${w%%:*}
		[[ " $1" == *" $i:"* ]] || return 0
		n=" $1"
		n=${n#*" $i:"}
		n=${n%% *}
		for a in ${n//,/ }; do [[ ",${w#*:}" == *",$a,"* ]] || return 0; done
	done
	return 1
}

change_cuts() { # port from : 0 when the pending change cuts a connection from there -> CUTW would | may, CUTO=1 the answers
	local now stop
	CUTW=would CUTO=0
	as_now ssh_eval "$1" "$2"
	now=$EVR stop=$EVD
	ssh_eval "$1" "$2"
	[[ -z $EVA ]] || CUTW=may
	[[ $now == allow && $EVR == deny ]] && return 0
	((NT_SSH_IN)) || return 1
	CUTW=may
	ev_weaker "$stop" "$EVD" && return 0
	[[ $EVR == deny ]] && change_may "$1" "$2" && return 0
	zone_lost "$2" && return 0
	out_pass "$1" "$2" && return 1
	CUTO=1
	as_now out_pass "$1" "$2" && return 0
	out_hit && return 0
	for now in "$EVO_SKIP" $EVO_SKIP2; do # an accept that could be what lets them out
		((now >= 0)) && [[ ${U_DIR[$now]} == out && ${U_ACT[$now]} != deny && ${U_ACT[$now]} != reject ]] || continue
		case ${U_PROTO[$now]} in tcp | any | all) return 0 ;; esac
	done
	return 1
}

GUARD_NOTE=""
guard() { # -> 0 to go ahead (EVO_* describe the pending change)
	local a p f cut ports=$SSHD_PORTS EV_G=1 EV_ZONE=""
	local -a from
	f=${NT_SSH_FROM#::ffff:}
	from=("${f%%%*}")
	# Nobody knows the address: judged as an IPv4 and as an IPv6 one ("::").
	((NT_SSH_IN)) && [[ -z $f ]] && from=("" "::")
	((NT_SSH)) && ports=$NT_SSH_PORT
	if [[ $BK == firewalld ]]; then
		EVO_RELOAD=1
		((EVO_SKIP >= 0)) && EVO_ZONE=${U_GRP[$EVO_SKIP]}
		EVO_ZONE=${EVO_ZONE:-$ZONE}
		EV_ZONE=${SES_ZONE:-$EVO_ZONE}
	fi
	GUARD_NOTE=""
	for p in $ports; do
		cut=0
		for f in "${from[@]}"; do change_cuts "$p" "$f" && cut=1 && break; done
		((cut)) || continue
		if ((NT_SSH)); then
			printf '\n  %s✖ This change %s cut your SSH session%s (%s → port %s).\n' "$RE" "$CUTW" "$R" "$NT_SSH_FROM" "$p"
			if ufw_no6 "$f"; then
				printf '  ufw drops all IPv6 while IPV6=no is in /etc/default/ufw. Change that first, or type the port number to do it anyway.\n'
			elif ((CUTO)); then
				printf '  The answers to you would not get out. Type the port number to do it anyway.\n'
			else printf '  Allow port %s first, or type the port number to do it anyway.\n' "$p"; fi
			ask_name a "  Port number (anything else cancels): " "$p"
		else
			printf '\n  %s! sshd on port %s would no longer be reachable from other machines.%s\n' "$YE" "$p" "$R"
			((NT_SSH_IN)) || continue
			printf '  You came in over SSH, on a port this shell cannot see: this may cut your session.\n'
			ask_name a "  Type $p to go on (anything else cancels): " "$p"
		fi
		[[ $a == "$p" ]] || {
			ev_clear
			return 1
		}
		GUARD_NOTE="lockout acknowledged"
	done
	ev_clear
	return 0
}

apply_change() { # label risky : preview PLAN, confirm, run (with the undo timer when risky)
	local label=$1 risky=$2
	((NT_SSH_IN)) && risky=1
	printf '\n  %sThis runs:%s\n' "$B" "$R"
	plan_show
	printf '\n'
	if ! confirm_yes "  Apply? [y/N] "; then
		printf '  cancelled — nothing changed.\n'
		term_close "$label cancelled"
		return 1
	fi
	printf '\n'
	# The questions took their time: a rule that goes by its number may be another one now.
	if [[ -n ${AP_PRE:-} && -z $GATE ]] && ! "$AP_PRE"; then
		cli_done 1
		term_close "✖ $label: nothing changed, the rules are not the ones on the list any more" "$RE"
		return 1
	fi
	if ((risky)) && [[ -z $GATE ]]; then
		if ! arm_rollback; then
			printf '  %sCould not set up the automatic undo.%s\n' "$YE" "$R"
			if ! confirm_extra "  Apply without the safety net? [y/N] "; then
				CLI_REF=1
				term_close "$label cancelled"
				return 1
			fi
		fi
	fi
	if ! run_plan || { [[ -n ${AP_POST:-} && -z $GATE ]] && ! "$AP_POST"; }; then
		local armed=$UN_ON
		cli_done 1
		if ((UN_ON)) && ! un_now; then
			[[ -z ${AP_HINT:-} ]] || printf '\n  %s%s%s\n' "$YE" "$AP_HINT" "$R"
			term_close "✖ $label failed, and so did the undo" "$RE"
			return 1
		fi
		((armed)) || [[ -z ${AP_HINT:-} ]] || printf '\n  %s%s%s\n' "$YE" "$AP_HINT" "$R"
		term_close "✖ $label failed" "$RE"
		return 1
	fi
	if ((UN_ON)); then
		un_keep "$label"
		return
	fi
	term_close "✔ $label" "$GR"
}

# --- Actions ----------------------------------------------------------------
need_bk() { # 0 when there is a firewall to talk to
	case $BK in
	pending)
		toast "still reading the firewall…" "$YE"
		return 1
		;;
	none)
		toast "no firewall tool found" "$RE"
		return 1
		;;
	esac
	return 0
}

need_write() { # 0 when changes can be made from this shell
	need_bk || return 1
	action_busy && return 1
	if fw_win; then
		((ADMIN)) || {
			toast "changes need an elevated Git Bash (Run as administrator)" "$YE"
			return 1
		}
		return 0
	fi
	if [[ ${EUID:-1} != 0 && -z $SUDO ]]; then
		toast "changes need root, and sudo is not installed" "$RE"
		return 1
	fi
	return 0
}

need_rules() { # 0 when the rules were read (edits are blind otherwise)
	((NEED_ROOT)) || return 0
	toast "the rules need root to read — S rescans with sudo first" "$YE"
	return 1
}

valid_ports() { # text -> 0 when "80", "80,443", "8000-8100" (":" too), ≤ 15 items
	local s=${1//:/-} x a b n=0
	local -a parts
	[[ -n $s ]] || return 1
	IFS=, read -r -a parts <<<"$s"
	for x in "${parts[@]}"; do
		n=$((n + 1))
		if [[ $x =~ ^([0-9]+)-([0-9]+)$ ]]; then
			a=${BASH_REMATCH[1]} b=${BASH_REMATCH[2]}
			((a >= 1 && b <= 65535 && a < b)) || return 1
		elif [[ $x =~ ^[0-9]+$ ]]; then
			((x >= 1 && x <= 65535)) || return 1
		else
			return 1
		fi
	done
	((n <= 15))
}

valid_src() { # text -> 0 when any, an IPv4 / IPv6 address or network
	any_src "$1" && return 0
	if [[ $1 =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})(/([0-9]{1,2}))?$ ]]; then
		local k
		for k in 1 2 3 4; do ((BASH_REMATCH[k] <= 255)) || return 1; done
		[[ -z ${BASH_REMATCH[6]} ]] || ((BASH_REMATCH[6] <= 32)) || return 1
		return 0
	fi
	[[ $1 == *:* && $1 =~ ^[0-9A-Fa-f:]+(/[0-9]{1,3})?$ ]]
}

rule_check() { # form check
	if [[ $F_PORTS != any ]]; then
		[[ -n $F_PORTS ]] && valid_ports "$F_PORTS" || {
			form_bad F_PORTS "\"$F_PORTS\" is not a port, a list, a range or any"
			return 1
		}
		F_PORTS=${F_PORTS//:/-}
	fi
	if [[ ${F_TO:-} == containers ]]; then
		[[ $F_ACT != limit ]] || {
			form_bad F_ACT "a limit works for this machine only"
			return 1
		}
		[[ $F_DIR == in ]] || {
			form_bad F_DIR "rules for the containers are about connections from outside"
			return 1
		}
	fi
	F_SRC=${F_SRC:-any}
	valid_src "$F_SRC" || {
		form_bad F_SRC "\"$F_SRC\" is not an address or a network"
		return 1
	}
	any_src "$F_SRC" && F_SRC=any
	if [[ $F_PORTS == any && $F_SRC == any && $F_ACT == allow && $F_DIR == in ]]; then
		form_bad F_PORTS "that would let everything in — give ports or a source"
		return 1
	fi
	return 0
}

form_rule() { # [act] [dir] [proto] [ports] [src] [comment] -> F_*; 1 when cancelled. RULE_NOW: a note
	local acts="allow|deny|reject"
	F_ACT=${1:-allow} F_DIR=${2:-in} F_PROTO=${3:-tcp} F_PORTS=${4:-} F_SRC=${5:-any} F_CMT=${6:-}
	[[ $BK == ufw ]] && acts+="|limit"
	case "|$acts|" in *"|$F_ACT|"*) ;; *) if [[ $F_ACT == limit ]]; then F_ACT=allow; else F_ACT=deny; fi ;; esac
	form_new
	[[ -n ${RULE_NOW:-} ]] && form_note "$RULE_NOW"
	F_TO="this machine"
	if ((${EDIT_DK:-0})); then
		F_TO=containers
	elif [[ -n $DK_IPT$DK_IPT6 && -z ${RULE_NOW:-} ]]; then
		F_TO=${ADD_TO:-$F_TO}
		form_add F_TO "for" pick "$F_TO" "containers: ports Docker publishes" "this machine|containers"
	fi
	form_add F_ACT action pick "$F_ACT" "" "$acts"
	if [[ $BK == firewalld ]]; then
		F_DIR=in
	else
		form_add F_DIR direction pick "$F_DIR" "" "in|out"
	fi
	form_add F_PROTO protocol pick "$F_PROTO" "" "tcp|udp|any"
	form_add F_PORTS ports text "$F_PORTS" "80 · 80,443 · 8000-8100 · any$([[ -n $DK_IPT$DK_IPT6 ]] && printf ' · containers: the published port')"
	form_add F_SRC from text "$F_SRC" "any · an address · a network (10.0.0.0/8)"
	if [[ $BK == netsh ]]; then
		form_add F_CMT "rule name" text "$F_CMT" "empty = cli-toolbox <ports>/<protocol>"
	elif [[ $BK != firewalld ]]; then
		form_add F_CMT comment text "$F_CMT" "optional"
	fi
	if ((CLI_ON)); then # the fields came as arguments
		rule_check || {
			cli_bad "$FORM_ERR"
			return 1
		}
	else form_run Continue rule_check || return 1; fi
	[[ $BK == netsh ]] && F_CMT=${F_CMT:-cli-toolbox $F_PORTS/$F_PROTO}
	F_CMT=${F_CMT//|/}
	return 0
}

plan_rule() { # F_* -> PLAN (tcp+udp when "any" needs a protocol); 1 + MSG
	local need=0
	[[ $F_PORTS != any && $F_PROTO == any ]] && need=1
	[[ $BK == netsh && $F_PROTO == any && $F_PORTS != any ]] && need=1
	if ((need)); then
		plan_add "$F_ACT" "$F_DIR" tcp "$F_PORTS" "$F_SRC" "$F_CMT" || return 1
		plan_add "$F_ACT" "$F_DIR" udp "$F_PORTS" "$F_SRC" "${F_CMT:+$F_CMT (udp)}" || return 1
	else
		plan_add "$F_ACT" "$F_DIR" "$F_PROTO" "$F_PORTS" "$F_SRC" "$F_CMT" || return 1
	fi
	return 0
}

ssh_ack() { # [why] -> 0 when not over SSH, or the session's port was typed back
	local a p
	((NT_SSH_IN)) || return 0
	p=${NT_SSH_PORT:-${SSHD_PORTS%% *}} p=${p:-22}
	printf '\n  %s! You are connected over SSH%s (%s → port %s). %s\n' "$YE" "$R" "${NT_SSH_FROM:-from an address sudo hides}" "$p" "${1:-A backup without an allow rule for it cuts this session.}"
	ask_name a "  Type the port number to go on (anything else cancels): " "$p"
	[[ $a == "$p" ]]
}

same_ports() { # a b : 0 when both name the same ports, in any order
	local x IFS=,
	[[ ${#1} == "${#2}" ]] || return 1
	for x in $1; do [[ ",$2," == *",$x,"* ]] || return 1; done
}

deny_model() { # [rule that goes] : F_* -> EVO_ADD … for the guard (a rule being added)
	local ports=$F_PORTS k p=$F_PROTO
	ev_clear
	[[ $ports == any ]] && ports=""
	EVO_ADD="$F_PROTO|$ports|$F_SRC|$F_DIR"
	case $F_ACT in deny | reject) EVO_ACT=deny ;; *) EVO_ACT=allow ;; esac
	case $BK in
	nft) catch_of "$NFT_T" && EVO_POS=$CI ;;
	ufw)
		# A rule that differs only in what it does is replaced, where it stands.
		[[ $p == any && -n $ports ]] && p=tcp
		for ((k = 0; k < ${#U_ID[@]}; k++)); do
			((!U_UNK[k])) && [[ $k != "${1:-}" && ${U_DIR[$k]} == "$F_DIR" && ${U_PROTO[$k]} == "$p" && -z ${U_IF[$k]} && ${U_CMT[$k]} != "app: "* ]] || continue
			same_ports "${U_PORTS[$k]}" "$ports" || continue
			if any_src "$F_SRC"; then
				any_src "${U_SRC[$k]}" || continue
			else nt_in_net "$F_SRC" "${U_SRC[$k]}" && nt_in_net "${U_SRC[$k]}" "$F_SRC" || continue; fi
			EVO_POS=$k
			break
		done
		;;
	esac
	return 0
}

same_name() { # rule [any] -> SAME " 3 7 ", the other rules a netsh command by name changes too ("any": it names no protocol and ports)
	local i=$1 k
	SAME=" "
	[[ $BK == netsh ]] || return 0
	for ((k = 0; k < ${#U_ID[@]}; k++)); do
		((k != i)) && [[ ${U_ID[$k]} == "${U_ID[$i]}" && ${U_DIR[$k]} == "${U_DIR[$i]}" ]] || continue
		case ${2:-${U_PROTO[$i]}} in tcp | udp)
			[[ ${U_PROTO[$k]} == "${U_PROTO[$i]}" && (-z ${U_PORTS[$i]} || ${U_PORTS[$k]} == "${U_PORTS[$i]}") ]] || continue
			;;
		esac
		SAME+="$k "
	done
}

do_add() { # i
	need_write || return
	if ((SHEET == 3)); then
		do_new_preset
		return
	fi
	need_rules || return
	if [[ $BK == macos ]]; then
		do_add_app
		return
	fi
	local p="" pr=tcp ADD_TO=""
	if ((SHEET == 2)) && sel_gi; then
		p=${E_PORT[$GI]}
		pr=${E_PROTO[$GI]}
		[[ $pr == tcp || $pr == udp ]] || pr=tcp
		[[ -z ${E_DK[$GI]} ]] || ADD_TO=containers
	fi
	add_body allow in "$pr" "$p" any ""
}

add_body() { # defaults… (open terminal not yet)
	bk_label
	term_open "Add a rule — $BKL"
	PLAN=()
	if ! form_rule "$@"; then
		term_close "add cancelled"
		return
	fi
	if [[ $F_TO == containers ]]; then
		dk_add
		return
	fi
	[[ $F_DIR == in ]] && dk_warn "${F_PORTS%any}" "$F_PROTO"
	if ! plan_rule; then
		printf '\n  %s%s%s\n' "$YE" "$MSG" "$R"
		term_close "${MSG:-not supported here}" "$YE"
		return
	fi
	deny_model
	if ! guard; then
		ev_clear
		printf '\n  cancelled — nothing changed.\n'
		term_close "cancelled: it would cut your SSH session" "$YE"
		return
	fi
	ev_clear
	local risky=0
	[[ $F_ACT != allow && $F_ACT != limit ]] && risky=1
	apply_change "rule added" "$risky"
}

do_add_app() { # macOS: allow or block an application
	local path a
	bin_of alf
	term_open "Allow or block an app — macOS firewall"
	ask path "  application (path, e.g. /Applications/App.app) "
	if [[ -z $path || ! -e $path ]]; then
		printf '\n  %snot found — cancelled.%s\n' "$YE" "$R"
		term_close "add cancelled"
		return
	fi
	ask a "  (a)llow or (b)lock incoming " a
	PLAN=()
	pl R "$BN" --add "$path"
	if [[ $a == [bB]* ]]; then pl R "$BN" --blockapp "$path"; else pl R "$BN" --unblockapp "$path"; fi
	apply_change "${path##*/} added" 0
}

# --- Rules for the ports Docker publishes (the chain DOCKER-USER) -----------------
# Rules here are about connections Docker redirected (--ctstate DNAT), and only on
# their way in: without that a deny of 443 would also stop what the containers open.
dk_can() { # 0 when DOCKER-USER can be changed, else MSG
	MSG=""
	[[ -n $DK_IPT$DK_IPT6 ]] && return 0
	case $DK_DRV in
	nftables) MSG="Docker runs with its nftables backend, which has no DOCKER-USER: add a forward chain of your own, with a lower priority than Docker's" ;;
	*) MSG="Docker has no DOCKER-USER chain in use here" ;;
	esac
	return 1
}

dk_note() { # the two things to know about these rules
	local i x=""
	for ((i = 0; i < ${#D_PORT[@]}; i++)); do
		[[ ${D_VERD[$i]} != local && ${D_PORT[$i]} != "${D_CPORT[$i]}" ]] && x=" (${D_PORT[$i]} in ${D_PORT[$i]}->${D_CPORT[$i]})" && break
	done
	printf '  %sThe port is the published one%s, not the one inside the container: the rule asks conntrack for it.%s\n' "$DI" "$x" "$R"
	printf '  %sDocker does not save this chain: after a restart of the machine it is empty.%s\n' "$DI" "$R"
	[[ $BK == iptables ]] && printf '  %s"Saved for boot" on the status sheet keeps it with the other iptables rules.%s\n' "$DI" "$R"
	return 0
}

dk_warn() { # ports proto : a rule of this machine for a port Docker publishes does nothing for it
	local i hit=""
	for ((i = 0; i < ${#D_PORT[@]}; i++)); do
		[[ ${D_VERD[$i]} != local ]] && port_in "${D_PORT[$i]}" "$1" && [[ $2 == any || $2 == "${D_PROTO[$i]}" ]] || continue
		[[ " $hit " == *" ${D_PORT[$i]} "* ]] || hit+=" ${D_PORT[$i]}"
	done
	[[ -n $hit ]] || return 0
	printf '\n  %s! Docker publishes%s past the rules of this machine: this one does not reach it.%s\n' "$YE" "$hit" "$R"
	[[ -z $DK_IPT$DK_IPT6 ]] || printf '  To limit it, add the rule for the containers instead (i, "for"; or Enter on the port in EXPOSURE).\n'
	return 0
}

dk_place() { # 4|6 act ports -> DP, the number the rule goes to ("" = the end)
	local i v=0
	DP=""
	[[ $1 == 6 ]] && v=1
	for ((i = 0; i < ${#U_ID[@]}; i++)); do
		[[ ${U_DIR[$i]} == docker && ${U_V6[$i]} == "$v" ]] || continue
		if ((!U_CATCH[i])); then
			# An allow goes in front of what stops everybody, a deny in front of what lets everybody in.
			case $2/${U_ACT[$i]} in allow/deny | allow/reject | deny/allow | reject/allow) ;; *) continue ;; esac
			any_src "${U_SRC[$i]}" || [[ ${U_SRC[$i]} == "!"* ]] || continue
			[[ $2 == allow ]] || spec_in "$3" "${U_PORTS[$i]}" || continue
		fi
		DP=${U_ID[$i]##* }
		return 0
	done
	return 0
}

dk_spec() { # fam proto port-item -> DS_ (the match and the target, from F_*)
	local s=$F_SRC
	DS_=()
	if [[ $s == "!"* ]]; then # "only from": the other IP version has nobody to let in
		s=${s#!}
		if [[ $1 == 6 && $s == *:* ]] || [[ $1 == 4 && $s != *:* ]]; then DS_+=("!" -s "$s"); fi
	elif [[ $s != any ]]; then DS_+=(-s "$s"); fi
	[[ -z $2 ]] || DS_+=(-p "$2")
	DS_+=(-m conntrack --ctstate DNAT)
	[[ -z $3 ]] || DS_+=(--ctorigdstport "${3//-/:}")
	DS_+=(--ctdir ORIGINAL)
	[[ -z $F_CMT ]] || DS_+=(-m comment --comment "$F_CMT")
	case $F_ACT in allow) DS_+=(-j RETURN) ;; deny) DS_+=(-j DROP) ;; *) DS_+=(-j REJECT) ;; esac
}

dk_plan() { # F_* -> PLAN ; 1 + MSG
	local fam b x pr prs=$F_PROTO ports=$F_PORTS fams="4 6"
	local -a at parts
	dk_can || return 1
	[[ $F_DIR == in ]] || {
		MSG="rules for the containers are about connections from outside (direction in)"
		return 1
	}
	case $F_SRC in any | "!"*) ;; *:*) fams=6 ;; *) fams=4 ;; esac
	[[ $ports == any ]] && ports=""
	[[ $prs != any ]] || { [[ -z $ports ]] && prs=- || prs="tcp udp"; }
	IFS=, read -r -a parts <<<"$ports"
	((${#parts[@]})) || parts=("")
	for fam in $fams; do
		b=$DK_IPT
		[[ $fam == 4 ]] || b=$DK_IPT6
		if [[ -z $b ]]; then
			[[ $fams == "$fam" ]] || continue
			MSG="Docker has no DOCKER-USER chain for IPv$fam here"
			return 1
		fi
		dk_place "$fam" "$F_ACT" "$ports"
		at=(-A DOCKER-USER)
		[[ -z $DP ]] || at=(-I DOCKER-USER "$DP")
		for pr in $prs; do
			for x in "${parts[@]}"; do
				dk_spec "$fam" "${pr#-}" "$x"
				pl R "$b" "${at[@]}" "${DS_[@]}"
			done
		done
	done
	return 0
}

dk_guard() { # 0 to go ahead: a session to this machine does not pass DOCKER-USER, unless it comes through a container
	local i f=${NT_SSH_FROM#::ffff:} why=""
	((NT_SSH_IN)) || return 0
	[[ -n $f ]] || why="Nobody can tell whether your session comes through a container."
	for ((i = 0; i < ${#D_PORT[@]}; i++)); do
		[[ -n $f && ${D_CIP[$i]} == "$f" ]] && why="Your session comes from the container ${D_NAME[$i]:-$f}: a rule for its port can cut it."
		if [[ ${D_PROTO[$i]} == tcp && ${D_VERD[$i]} != local && ${D_PORT[$i]} == "${NT_SSH_PORT:-22}" ]]; then
			why="Docker publishes port ${D_PORT[$i]}, the one of your session."
		fi
	done
	[[ -n $why ]] || return 0
	ssh_ack "$why"
}

dk_apply() { # label : apply_change, with the chain alone as the snapshot
	local BK=dkuser EXT=dkr
	apply_change "$1" 1
}

dk_add() { # F_* : after the form (the screen is open)
	PLAN=()
	if ! dk_plan; then
		printf '\n  %s%s%s\n' "$YE" "$MSG" "$R"
		term_close "$MSG" "$YE"
		return
	fi
	printf '\n'
	dk_note
	dk_of "${F_PROTO/any/tcp}" "${F_PORTS%%[,-]*}"
	[[ $F_ACT == allow && $F_SRC != any && $DG != closed ]] &&
		printf '  %s! Docker lets everybody in: without a deny for the same port this allow changes nothing.%s\n' "$YE" "$R"
	if [[ $F_ACT != allow ]] && ! dk_guard; then
		term_close "cancelled: it may cut your SSH session" "$YE"
		return
	fi
	dk_apply "rule for the containers added"
}

dk_twin() { # rule -> DT_, the same rule for the other IP version (-1 = none)
	local i=$1 k
	DT_=-1
	any_src "${U_SRC[$i]}" || return 0
	for ((k = 0; k < ${#U_ID[@]}; k++)); do
		[[ ${U_DIR[$k]} == docker && ${U_V6[$k]} != "${U_V6[$i]}" && ${U_ACT[$k]} == "${U_ACT[$i]}" ]] || continue
		[[ "${U_PROTO[$k]}|${U_PORTS[$k]}|${U_IF[$k]}|${U_UNK[$k]}|${U_CATCH[$k]}|${U_CMT[$k]}" == "${U_PROTO[$i]}|${U_PORTS[$i]}|${U_IF[$i]}|${U_UNK[$i]}|${U_CATCH[$i]}|${U_CMT[$i]}" ]] || continue
		[[ ${U_RAW[$k]#-A DOCKER-USER } == "${U_RAW[$i]#-A DOCKER-USER }" ]] || continue
		DT_=$k
		return 0
	done
	return 0
}

dk_delete() { # rule
	local i=$1 AP_PRE=same_rules AP_RULES=$1
	rule_label "$i"
	term_open "Delete a rule — DOCKER-USER"
	printf '  rule : %s\n  raw  : %s\n' "$RL" "${U_RAW[$i]}"
	PLAN=()
	plan_del "$i"
	dk_twin "$i"
	if ((DT_ >= 0)); then
		AP_RULES+=" $DT_"
		plan_del "$DT_"
		printf '  %sThe same rule for the other IP version goes with it.%s\n' "$DI" "$R"
	fi
	if [[ ${U_ACT[$i]} == allow ]] && ! dk_guard; then
		term_close "cancelled: it may cut your SSH session" "$YE"
		return
	fi
	dk_apply "rule for the containers deleted"
}

dk_edit() { # rule : replaced in its place
	local i=$1 b fam=4 AP_PRE=same_rules AP_RULES=$1 RULE_NOW EDIT_DK=1
	if ((U_CATCH[i] || U_UNK[i])) || [[ -n ${U_IF[$i]} || ${U_PORTS[$i]} == *[!0-9,-]* || ${U_SRC[$i]} == "!"* ]]; then
		toast "this rule is more than a port and a source — delete it and add a new one (v shows it)" "$YE"
		return
	fi
	rule_label "$i"
	term_open "Edit a rule — DOCKER-USER"
	RULE_NOW="now: ${U_ACT[$i]}  $RL"
	if ! form_rule "${U_ACT[$i]}" in "${U_PROTO[$i]}" "${U_PORTS[$i]:-any}" "${U_SRC[$i]}" "${U_CMT[$i]}"; then
		term_close "edit cancelled"
		return
	fi
	b=$DK_IPT
	((U_V6[i] == 1)) && fam=6 b=$DK_IPT6
	MSG=""
	[[ $F_PORTS != *,* ]] || MSG="one port or range per rule: delete it and add a new one"
	[[ $F_PROTO != any || $F_PORTS == any ]] || MSG="with a port the protocol is tcp or udp"
	if [[ $F_SRC != any ]]; then
		case $fam/$F_SRC in 4/*:*) MSG="this is the rule for IPv4" ;; 6/*:*) ;; 6/*) MSG="this is the rule for IPv6" ;; esac
	fi
	if [[ -n $MSG ]]; then
		printf '\n  %s%s%s\n' "$YE" "$MSG" "$R"
		term_close "$MSG" "$YE"
		return
	fi
	PLAN=()
	dk_spec "$fam" "${F_PROTO%any}" "${F_PORTS%any}"
	pl R "$b" -R DOCKER-USER "${U_ID[$i]##* }" "${DS_[@]}"
	printf '  %sIPv4 and IPv6 have rules of their own: this changes IPv%s.%s\n' "$DI" "$fam" "$R"
	dk_note
	if ! dk_guard; then
		term_close "cancelled: it may cut your SSH session" "$YE"
		return
	fi
	dk_apply "rule for the containers changed"
}

dk_expo_enter() { # exposure row of a published port
	local i=$1 d=${E_DK[$1]} a s
	if [[ ${D_VERD[$d]} == local ]]; then
		toast "Docker publishes it on ${D_IP[$d]} only: nothing to limit" "$MU"
		return
	fi
	dk_can || {
		toast "$MSG" "$YE"
		return
	}
	term_open "Port ${E_PORT[$i]}/${E_PROTO[$i]} — ${E_NAME[$i]}"
	printf '  %s\n\n' "${E_WHY[$i]}"
	ask a "  (d)eny everybody · only from a (s)ource · (a)llow everybody · (c)ancel " c
	F_DIR=in F_PROTO=${E_PROTO[$i]} F_PORTS=${E_PORT[$i]} F_SRC=any F_CMT="" F_ACT=deny
	case $a in
	[dD]*) ;;
	[sS]*)
		ask s "  source (address or network) "
		if ! valid_src "$s" || any_src "$s"; then
			term_close "cancelled: not an address" "$YE"
			return
		fi
		# A second source gets a rule in front of the deny that is there.
		if [[ ${D_VERD[$d]} == closed ]]; then F_ACT=allow F_SRC=$s; else F_SRC="!$s"; fi
		;;
	[aA]*)
		F_ACT=allow
		if [[ ${D_VERD[$d]} == open ]]; then
			term_close "it is open to everybody already" "$MU"
			return
		fi
		;;
	*)
		term_close "cancelled"
		return
		;;
	esac
	dk_add
}

# --- The order of the rules (K up, J down) ----------------------------------------
# The two rules change places. nft and iptables do it in one transaction: both rules
# are there before and after, and when it fails nothing has changed. ufw cannot: it
# refuses the same rule twice, so one of the two is taken out and put back in. That
# is never the rule that lets this session in (the other one moves instead).
ipt_line() { # rule -> IB its program, IL the line that stands at its number now
	local fam ch n
	read -r fam ch n <<<"${U_ID[$1]}"
	if [[ ${U_DIR[$1]} == docker ]]; then
		IB=$DK_IPT
		[[ $fam == 4 ]] || IB=$DK_IPT6
	else
		if [[ $fam == 6 ]]; then bin_of ip6tables; else bin_of iptables; fi
		IB=$BN
	fi
	IL=$(as_root "$IB" -S "$ch" 2>/dev/null | awk -v n="$n" '/^-A / && ++k == n { print }')
}

same_rules() { # AP_RULES : 0 when they still stand where the list has them
	local k
	for k in $AP_RULES; do
		ipt_line "$k"
		[[ -n $IL && ${IL//|/!} == "${U_RAW[$k]}" ]] && continue
		printf '\n  %s✖ The rules have changed since the list was read: %s is not at its place any more.%s\n' "$RE" "${U_ID[$k]}" "$R"
		return 1
	done
	return 0
}

mv_ipt() { # upper, lower, the one that moves -> PLAN
	local a=$1 b=$2 ch l1 l2 na nb
	ipt_line "$3"
	read -r _ ch na <<<"${U_ID[$a]}"
	nb=${U_ID[$b]##* }
	l1="${IL#-A "$ch" }"
	if [[ $3 == "$b" ]]; then
		l1="-I $ch $na $l1" l2="-D $ch $((nb + 1))"
	else l1="-I $ch $((nb + 1)) $l1" l2="-D $ch $na"; fi
	shq "$l1"
	l1=$SQ
	shq "$IB-restore"
	pl R sh -c "printf '%s\\n' '*filter' $l1 '$l2' COMMIT | $SQ --noflush"
}

nft_line() { # rule -> NL, its text now (without the handle) ; 1 + MSG
	local out h=${U_ID[$1]##* }
	local -a w
	read -r -a w <<<"${U_GRP[$1]}"
	bin_of nft
	out=$(as_root "$BN" -a list chain "${w[@]}" 2>&1)
	case "$out${w[*]}" in *"managed by iptables-nft"* | *"ip filter INPUT" | *"ip filter OUTPUT" | *"ip6 filter INPUT" | *"ip6 filter OUTPUT")
		MSG="this chain was made by iptables: switch to the iptables backend (X) and move the rule there"
		return 1
		;;
	esac
	# A long set takes several lines; the handle is at the end of the last one.
	NL=$(awk -v h="$h" '
		/^[ \t]*(table|chain) .*\{/ || /^[ \t]*type .* hook / { b = ""; next }
		{ t = $0; gsub(/^[ \t]+/, "", t); b = b (b == "" ? "" : " ") t }
		/ # handle [0-9]+[ \t]*$/ { if ($NF == h) { sub(/ # handle [0-9]+[ \t]*$/, "", b); print b; exit } b = "" }' <<<"$out")
	[[ -n $NL ]] && return 0
	MSG="the rules have changed since the list was read: r refreshes it"
	return 1
}

mv_nft() { # upper, lower, the one that moves -> PLAN ; 1 + MSG
	local a=$1 b=$2 m=$3 g=${U_GRP[$1]} w=add p
	p=$b
	[[ $m != "$b" ]] || w=insert p=$a
	nft_line "$p" && nft_line "$m" || return 1
	case " $NL " in *" xt match "* | *" xt target "*)
		MSG="this rule was made by iptables: nft cannot write it again"
		return 1
		;;
	esac
	pl R "$BN" "$w rule $g position ${U_ID[$p]##* } $NL; delete rule $g handle ${U_ID[$m]##* }"
}

# A list is a text with a line per rule (ufw_list).
ul_no() { # list key -> LN, its number from 1 (0 = not in it), LC how many there are
	local l
	LN=0 LC=0
	while IFS= read -r l; do
		[[ -n $l ]] || continue
		LC=$((LC + 1))
		[[ $l == "$2" ]] && LN=$LC
	done <<<"$1"
}

ul_put() { # list key number (0 = the end) -> LX, the list with it there and nowhere else
	local l n=0 k=$2 ln=$1
	LX=$'\n'
	while IFS= read -r l; do
		[[ -n $l && $l != "$k" ]] || continue
		n=$((n + 1))
		((n == $3)) && LX+=$k$'\n'
		LX+=$l$'\n'
	done <<<"$ln"
	[[ $LX == *$'\n'"$k"$'\n'* ]] || LX+=$k$'\n'
}

ufw_read() { # -> UL4, UL6 as they are now
	ufw_list "$(as_root cat /etc/ufw/user.rules 2>/dev/null)"
	UL4=$UL
	ufw_list "$(as_root cat /etc/ufw/user6.rules 2>/dev/null)"
	UL6=$UL
	[[ $POL_IN6 != closed ]] || UL6=$'\n' # IPV6=no: ufw leaves that list alone
}

ufw_row() { # rule -> UK its key, UF its families " 4 6 "
	split_words "${U_ID[$1]#s:}"
	ufw_spec
	ufw_key "$UA" "$UP" "$UPORT" "$USRC" "$UDIR" "$UIF" "$UAPP"
	UF=" "
	[[ $UL4 == *$'\n'"$UK"$'\n'* ]] && UF+="4 "
	[[ $UL6 == *$'\n'"$UK"$'\n'* ]] && UF+="6 "
	((!UX)) && [[ $UF != " " ]]
}

mv_ufw_try() { # upper, lower, the one that moves -> UN_NO the number for "ufw insert" (0 = the end), EXP4, EXP6 ; 1 = ufw cannot put it there
	local ka kb km kr c4 n next="" l6
	ufw_row "$1" && ka=$UK || return 1
	ufw_row "$2" && kb=$UK || return 1
	ufw_row "$3"
	# A rule for everybody that is in one list only would come back in both.
	any_src "$USRC" && [[ $UF != " 4 6 " && $POL_IN6 != closed ]] && return 1
	km=$UK UN_NO=0 EXP4=$UL4 EXP6=$UL6
	[[ $3 == "$2" ]] && kr=$ka || kr=$kb
	# What it has to look like: next to the other one, in every list that has both.
	local f full
	for f in 4 6; do
		full=$UL4
		[[ $f == 4 ]] || full=$UL6
		[[ $full == *$'\n'"$km"$'\n'* && $full == *$'\n'"$kr"$'\n'* ]] || continue
		ul_put "$full" "$km" 0
		ul_no "$LX" "$kr"
		n=$LN
		[[ $3 == "$2" ]] || n=$((LN + 1))
		ul_put "$full" "$km" "$n"
		if [[ $f == 4 ]]; then EXP4=$LX; else EXP6=$LX; fi
	done
	# What "ufw insert N" does: N counts the IPv4 list, then the IPv6 one; the other
	# list follows the twin of the rule that stands at N, or gets it at the end.
	ul_no "$UL4" "$km"
	if ((LN)); then
		ul_no "$EXP4" "$km"
		UN_NO=$LN
		((LN < LC)) || UN_NO=0
		[[ $UL6 == *$'\n'"$km"$'\n'* ]] || return 0
		if ((UN_NO)); then
			n=0
			while IFS= read -r l6; do
				[[ -n $l6 ]] || continue
				n=$((n + 1))
				((n == UN_NO + 1)) && next=$l6
			done <<<"$EXP4"
		fi
		ul_put "$UL6" "$km" 0
		ul_no "$LX" "$next"
		ul_put "$UL6" "$km" "$LN"
		[[ $LX == "$EXP6" ]]
		return
	fi
	ul_no "$EXP6" "$km"
	n=$LN
	((n < LC)) || return 0
	ul_no "$UL4" ""
	c4=$LC
	UN_NO=$((c4 + n))
	return 0
}

in_without() { # rule : 0 when the session does not hang on it (it does not carry it, or the one that stays does)
	local f=${NT_SSH_FROM#::ffff:} p
	((NT_SSH_IN)) || return 0
	[[ ${U_DIR[$1]} == in ]] || return 0
	for p in ${NT_SSH_PORT:-$SSHD_PORTS}; do
		rule_may "$1" "$p" "${f%%%*}" || continue
		case ${U_ACT[$2]} in allow | limit) ;; *) return 1 ;; esac
		[[ -n $f ]] && rule_hits "$2" tcp "$p" "${f%%%*}" && ((RH_MAY == 0)) || return 1
	done
	return 0
}

mv_ufw() { # upper, lower -> PLAN, EXP4, EXP6 ; 1 + MSG
	local a=$1 b=$2 m o line spec order="$2 $1" safe=1
	ufw_read
	# One of them is missing for a moment: rather an allow than a deny.
	case ${U_ACT[$a]} in allow | limit) [[ ${U_ACT[$b]} == deny || ${U_ACT[$b]} == reject ]] && order="$1 $2" ;; esac
	for m in $order; do
		[[ $m == "$a" ]] && o=$b || o=$a
		mv_ufw_try "$a" "$b" "$m" || continue
		in_without "$m" "$o" || {
			safe=0
			continue
		}
		spec=${U_ID[$m]#s:} line=""
		while IFS= read -r line; do
			line=${line%$'\r'}
			[[ $line == "ufw $spec" || $line == "ufw $spec comment '"* ]] && break
			line=""
		done <<<"$(as_root "$BN" show added 2>/dev/null)"
		line=${line#ufw }
		[[ -n $line ]] || {
			MSG="the rules have changed since the list was read: r refreshes it"
			return 1
		}
		spec=${line#* comment \'}
		[[ $spec == "$line" || ${spec%\'} != *\'* ]] || {
			MSG="its comment has a quote in it: ufw would not take it back unchanged"
			return 1
		}
		plan_del "$m"
		split_words "$line"
		if ((UN_NO)); then pl R "$BN" insert "$UN_NO" "${WORDS[@]}"; else pl R "$BN" "${WORDS[@]}"; fi
		cmd_label as_root "$BN" "${WORDS[@]}"
		AP_HINT="One of the two rules may be gone now. This adds it again, at the end: $SHOWN"
		return 0
	done
	if ((safe)); then
		MSG="ufw cannot put it there: the two lists (IPv4 and IPv6) have different rules around it"
	else MSG="that would take out the rule your SSH session uses for a moment"; fi
	return 1
}

ufw_same() { # AP_PRE : nobody changed the rules since the plan was made
	local w4=$UL4 w6=$UL6
	ufw_read
	[[ $UL4 == "$w4" && $UL6 == "$w6" ]] && return 0
	printf '\n  %s✖ The rules have changed in the meantime.%s\n' "$RE" "$R"
	return 1
}

ufw_moved() { # AP_POST : they are in the order that was asked for
	ufw_read
	[[ $UL4 == "$EXP4" && $UL6 == "$EXP6" ]] && return 0
	printf '\n  %s✖ ufw did not put the rule where it was asked to.%s\n' "$RE" "$R"
	return 1
}

do_move() { # -1 up | 1 down
	need_write || return
	((SHEET == 1)) || {
		not_here K "moving works on rules (sheet 2)"
		return
	}
	need_rules || return
	sel_gi || return
	local i=$GI j k a b rc=0 AP_PRE="" AP_POST="" AP_HINT="" AP_RULES="" EXP4="" EXP6="" UL4="" UL6=""
	case $BK/${U_DIR[$i]} in
	*/docker | ufw/in | ufw/out | iptables/in | iptables/out | nft/in | nft/out) ;;
	netsh/*)
		toast "Windows rules have no order: a block always wins over an allow" "$MU"
		return
		;;
	firewalld/*)
		toast "a zone has no order: rich rules that deny come before everything that allows" "$MU"
		return
		;;
	macos/*)
		toast "the order of pf rules is the order in /etc/pf.conf" "$MU"
		return
		;;
	*)
		toast "only incoming, outgoing and container rules can be moved here" "$YE"
		return
		;;
	esac
	j=-1
	for ((k = i + $1; k >= 0 && k < ${#U_ID[@]}; k += $1)); do
		[[ ${U_GRP[$k]} == "${U_GRP[$i]}" && ${U_DIR[$k]} == "${U_DIR[$i]}" ]] || continue
		[[ $BK != iptables && ${U_DIR[$i]} != docker ]] || [[ ${U_V6[$k]} == "${U_V6[$i]}" ]] || continue
		j=$k
		break
	done
	if ((j < 0)); then
		toast "it is the $([[ $1 == -1 ]] && printf first || printf last) one of its list already" "$MU"
		return
	fi
	a=$i b=$j
	((i < j)) || a=$j b=$i
	bk_label
	term_open "Move a rule $([[ $1 == -1 ]] && printf up || printf down) — $BKL"
	rule_label "$a"
	k="${U_ACT[$a]}  $RL"
	rule_label "$b"
	printf '  now   1. %s\n        2. %s\n  then  1. %s\n        2. %s\n\n' "$k" "${U_ACT[$b]}  $RL" "${U_ACT[$b]}  $RL" "$k"
	PLAN=()
	MSG=""
	case $BK/${U_DIR[$i]} in
	*/docker | iptables/*)
		AP_RULES="$a $b" AP_PRE=same_rules
		if same_rules; then mv_ipt "$a" "$b" "$i"; else rc=1 MSG="the rules have changed since the list was read: r refreshes it"; fi
		((rc)) || printf '  %sOne transaction: when it fails, nothing has changed. The counter of the moved rule starts again.%s\n' "$DI" "$R"
		;;
	nft/*)
		mv_nft "$a" "$b" "$i" || rc=1
		((rc)) || printf '  %sOne transaction: when it fails, nothing has changed.%s\n' "$DI" "$R"
		;;
	ufw/*)
		AP_PRE=ufw_same AP_POST=ufw_moved
		bin_of ufw
		mv_ufw "$a" "$b" || rc=1
		((rc)) || printf '  %sufw takes one rule out and puts it back in: if the second step fails, the undo brings both back.%s\n' "$DI" "$R"
		;;
	esac
	if ((rc)); then
		printf '\n  %s%s%s\n' "$YE" "$MSG" "$R"
		term_close "$MSG" "$YE"
		return
	fi
	if [[ ${U_DIR[$i]} == docker ]]; then
		dk_guard || rc=1
	else
		ev_clear
		EVO_SA=$a EVO_SB=$b
		guard || rc=1
		ev_clear
		# The answers to a session: no model of the order of outgoing rules.
		if ((!rc)) && [[ ${U_DIR[$i]} == out && $BK != ufw && ${U_ACT[$b]} != allow ]]; then
			ssh_ack "The answers to your session pass the outgoing rules." || rc=1
		fi
	fi
	if ((rc)); then
		term_close "cancelled: it would cut your SSH session" "$YE"
		return
	fi
	if [[ ${U_DIR[$i]} == docker ]]; then dk_apply "rule moved"; else apply_change "rule moved" 1; fi && {
		MV_GRP=${U_GRP[$i]} MV_POS=${U_POS[$j]}
	}
}
MV_GRP="" MV_POS=0 # where the moved rule is after the next scan

do_delete() { # d
	need_write || return
	case $SHEET in
	0)
		sel_gi || return
		case ${S_KEY[$GI]} in
		backup:*) del_backup "${S_KEY[$GI]#backup:}" ;;
		*) not_here d "delete works on rules, backups and your presets" ;;
		esac
		return
		;;
	3)
		del_preset
		return
		;;
	1) ;;
	*)
		not_here d "delete works on rules (sheet 2)"
		return
		;;
	esac
	need_rules || return
	sel_gi || return
	local i=$GI AP_PRE="" AP_RULES=$GI
	if [[ ${U_DIR[$i]} == docker ]]; then
		dk_delete "$i"
		return
	fi
	if [[ $BK == iptables ]]; then # they go by number
		AP_PRE=same_rules
		((DEL_TWIN < 0)) || AP_RULES+=" $DEL_TWIN"
	fi
	rule_label "$i"
	bk_label
	term_open "Delete a rule — $BKL"
	printf '  rule : %s\n  raw  : %s\n' "$RL" "${U_RAW[$i]}"
	PLAN=()
	if ! plan_del "$i" || { ((DEL_TWIN >= 0)) && ! plan_del "$DEL_TWIN"; }; then
		printf '\n  %s%s%s\n' "$YE" "$MSG" "$R"
		term_close "${MSG:-cannot delete here}" "$YE"
		return
	fi
	same_name "$i"
	local k n=1
	for k in $SAME; do n=$((n + 1)); done
	((n > 1)) && printf '  %s%s rules share this name and match; all of them go.%s\n' "$YE" "$n" "$R"
	((DEL_TWIN >= 0)) && SAME=" $DEL_TWIN "
	ev_clear
	EVO_SKIP=$i EVO_SKIP2=$SAME
	if ! guard; then
		ev_clear
		term_close "cancelled: it would cut your SSH session" "$YE"
		return
	fi
	ev_clear
	local risky=0
	[[ ${U_ACT[$i]} == allow || ${U_ACT[$i]} == limit ]] && risky=1
	apply_change "rule deleted" "$risky"
}

do_edit() { # e : delete + add (Windows: set rule … new …)
	need_write || return
	((SHEET == 1)) || {
		not_here e "edit works on rules (sheet 2)"
		return
	}
	need_rules || return
	sel_gi || return
	local i=$GI AP_PRE="" AP_RULES=$GI
	if [[ ${U_DIR[$i]} == docker ]]; then
		dk_edit "$i"
		return
	fi
	[[ $BK != iptables ]] || AP_PRE=same_rules
	case $BK in
	macos)
		toast "macOS app rules: t switches allow/block" "$YE"
		return
		;;
	esac
	if ((U_CATCH[i] || U_UNK[i])) || [[ -n ${U_IF[$i]} || ${U_PORTS[$i]} == app ]]; then
		toast "this rule is not a port rule — edit it with the backend's own tools (v shows it)" "$YE"
		return
	fi
	# The form only knows these: anything else (ICMP, forward, log) would be
	# rewritten as a different, usually much wider rule.
	local a=1
	case ${U_PROTO[$i]} in tcp | udp | any | all) ;; *) a=0 ;; esac
	case "${U_DIR[$i]}|${U_ACT[$i]}" in
	in\|allow | in\|deny | in\|reject | in\|limit | out\|allow | out\|deny | out\|reject | out\|limit) ;;
	*) a=0 ;;
	esac
	((a)) || {
		toast "a ${U_PROTO[$i]} / ${U_DIR[$i]} / ${U_ACT[$i]} rule cannot be edited here — use the backend's own tools (v shows it)" "$YE"
		return
	}
	rule_label "$i"
	bk_label
	term_open "Edit a rule — $BKL"
	local RULE_NOW="now: ${U_ACT[$i]}  $RL"
	local act=${U_ACT[$i]} pr=${U_PROTO[$i]} po=${U_PORTS[$i]:-any}
	[[ $pr == all ]] && pr=any
	local nm=${U_CMT[$i]}
	[[ $BK == netsh ]] && nm=${U_ID[$i]} # its name (the comment field holds the group)
	if ! form_rule "$act" "${U_DIR[$i]}" "$pr" "$po" "${U_SRC[$i]}" "$nm"; then
		term_close "edit cancelled"
		return
	fi
	PLAN=()
	if [[ $BK == netsh ]]; then
		local -a a=(W netsh.exe advfirewall firewall set rule "name=${U_ID[$i]}" "dir=${U_DIR[$i]}" new)
		local p2=any
		[[ $F_PROTO == tcp ]] && p2=TCP
		[[ $F_PROTO == udp ]] && p2=UDP
		case $F_ACT in allow | limit) a+=(action=allow) ;; *) a+=(action=block) ;; esac
		a+=("protocol=$p2")
		[[ $F_PORTS != any && $p2 != any ]] && a+=("localport=$F_PORTS")
		a+=("remoteip=$F_SRC")
		[[ -n $F_CMT && $F_CMT != "${U_ID[$i]}" ]] && a+=("name=$F_CMT")
		pl "${a[@]}"
	else
		plan_del "$i" || {
			term_close "${MSG:-cannot edit here}" "$YE"
			return
		}
		local EDITED=$i # for plan_add
		plan_rule || {
			term_close "${MSG:-not supported here}" "$YE"
			return
		}
		[[ $BK == iptables ]] && printf '  %sIPv4 and IPv6 have rules of their own: this changes IPv%s.%s\n' "$DI" "$([[ ${U_V6[$i]} == 1 ]] && printf 6 || printf 4)" "$R"
		[[ $BK == ufw ]] && printf '  %sufw appends the new version at the end of the list.%s\n' "$DI" "$R"
	fi
	deny_model "$i"
	same_name "$i" any
	EVO_SKIP=$i EVO_SKIP2=$SAME
	if ! guard; then
		ev_clear
		term_close "cancelled: it would cut your SSH session" "$YE"
		return
	fi
	ev_clear
	apply_change "rule changed" 1
}

do_toggle() { # t : a rule on/off (Windows, macOS) or the firewall itself
	need_write || return
	case $SHEET in
	0)
		sel_gi || return
		case ${S_KEY[$GI]} in
		fw) do_fw ;;
		*) status_enter ;;
		esac
		;;
	1)
		need_rules || return
		sel_gi || return
		local i=$GI
		PLAN=()
		case $BK in
		netsh)
			local v=no
			((U_EN[i])) || v=yes
			term_open "Rule on/off — ${U_ID[$i]}"
			pl W netsh.exe advfirewall firewall set rule "name=${U_ID[$i]}" "dir=${U_DIR[$i]}" new "enable=$v"
			ev_clear
			same_name "$i" any
			if [[ $v == no ]]; then EVO_SKIP=$i EVO_SKIP2=$SAME; else EVO_EN=" $i$SAME"; fi
			if ! guard; then
				ev_clear
				term_close "cancelled: it would cut your SSH session" "$YE"
				return
			fi
			ev_clear
			apply_change "rule turned $([[ $v == yes ]] && printf on || printf off)" 0
			;;
		macos)
			[[ ${U_GRP[$i]} == app ]] || {
				toast "pf rules are read only here" "$YE"
				return
			}
			bin_of alf
			term_open "Allow / block — ${U_CMT[$i]}"
			if [[ ${U_ACT[$i]} == allow ]]; then pl R "$BN" --blockapp "${U_ID[$i]#app:}"; else pl R "$BN" --unblockapp "${U_ID[$i]#app:}"; fi
			apply_change "${U_CMT[$i]} switched" 0
			;;
		*)
			bk_label
			toast "$BKL rules have no off switch — d deletes (B backs up first)" "$YE"
			;;
		esac
		;;
	*) not_here t "on/off works on the status and rules sheets" ;;
	esac
}

do_fw() { # the firewall on/off (safe apply)
	local v=on
	[[ $FW_ON == on || $FW_ON == partial || $FW_ON == always ]] && v=off
	need_write || return
	[[ $v == off ]] || need_rules || return
	bk_label
	PLAN=()
	if ! plan_fw "$v"; then
		toast "$MSG" "$YE"
		return
	fi
	term_open "Turn the firewall $v — $BKL"
	ev_clear
	EVO_ON=$v
	if [[ $v == on && $BK == nft ]] && ! ssh_ack "The service loads its own rules (/etc/nftables.conf); without an allow rule for it there, they cut this session."; then
		ev_clear
		term_close "cancelled: it may cut your SSH session" "$YE"
		return
	fi
	if [[ $v == on ]]; then

		local sp=${NT_SSH_PORT:-${SSHD_PORTS%% *}} from=""
		((NT_SSH_IN)) && from=$NT_SSH_FROM
		ssh_eval "$sp" "$from"
		if [[ $EVR == deny ]] && ! ufw_no6 "$from"; then
			printf '  %sWith the current rules, SSH (port %s) would be blocked once it is on.%s\n' "$YE" "$sp" "$R"
			if ! confirm_yes "  Go on without allowing ${sp}/tcp first? [y/N] "; then
				local -a keep=(${PLAN[@]+"${PLAN[@]}"})
				PLAN=()
				plan_add allow in tcp "$sp" any "ssh (cli-toolbox)" || true
				PLAN+=("${keep[@]}")
				# The guard still looks: at other sshd ports, at a deny that comes first.
				F_ACT=allow F_DIR=in F_PROTO=tcp F_PORTS=$sp F_SRC=any
				deny_model
				EVO_ON=on
			fi
		fi
	fi
	if ! guard; then
		ev_clear
		term_close "cancelled: it would cut your SSH session" "$YE"
		return
	fi
	ev_clear
	apply_change "firewall $v" 1
}

choose_policy() { # in|out -> PCH; 1 when cancelled
	local a cur=$POL_IN
	[[ $1 == out ]] && cur=$POL_OUT
	ask a "  $1coming traffic no rule matches: (a)llow (d)eny (r)eject " "${cur:0:1}"
	case $a in [aA]*) PCH=allow ;; [dD]*) PCH=deny ;; [rR]*) PCH=reject ;; *) return 1 ;; esac
	[[ $BK == nft || $BK == iptables ]] && [[ $PCH == reject ]] && PCH=deny
	return 0
}

status_enter() { # Enter / t on a status row
	sel_gi || return
	local k=${S_KEY[$GI]} a
	case $k in
	fw) do_fw ;;
	pin | pout)
		need_write && need_rules || return
		local d=in
		[[ $k == pout ]] && d=out
		bk_label
		term_open "Default policy ($d) — $BKL"
		if ! choose_policy "$d"; then
			term_close "cancelled"
			return
		fi
		PLAN=()
		if ! plan_policy "$d" "$PCH"; then
			printf '\n  %s%s%s\n' "$YE" "$MSG" "$R"
			term_close "$MSG" "$YE"
			return
		fi
		ev_clear
		if [[ $d == in ]]; then EVO_POL=$PCH; elif [[ $PCH != allow ]]; then EVO_OPOL=$PCH; fi
		if ! guard; then
			ev_clear
			term_close "cancelled: it would cut your SSH session" "$YE"
			return
		fi
		ev_clear
		apply_change "default $d policy: $PCH" 1
		;;
	log) do_logging ;;
	prof:*)
		need_write || return
		local p=${k#prof:} v=off
		[[ ${S_VAL[$GI]} == off* ]] && v=on
		term_open "$p profile $v — Windows Firewall"
		PLAN=()
		local pl_=$p
		case $p in Domain) pl_=domainprofile ;; Private) pl_=privateprofile ;; Public) pl_=publicprofile ;; esac
		pl W netsh.exe advfirewall set "$pl_" state "$v"
		ev_clear
		[[ $v == on && $p == "${PROFILE:-$p}" ]] && EVO_ON=on # the others do not filter now
		if ! guard; then
			term_close "cancelled: it would cut your SSH session" "$YE"
			return
		fi
		apply_change "$p profile $v" 1
		;;
	zone:*)
		need_write || return
		bin_of firewall-cmd
		local z=${k#zone:} t p
		term_open "Zone target — $z"
		ask a "  target: (d)efault (reject) · d(r)op · (a)ccept " d
		case $a in [aA]*) t=ACCEPT p=allow ;; [rR]*) t=DROP p=deny ;; [dD]*) t=default p=reject ;; *)
			term_close "cancelled"
			return
			;;
		esac
		PLAN=()
		pl R "$BN" --permanent "--zone=$z" "--set-target=$t"
		pl R "$BN" --reload
		ev_clear
		EVO_POL=$p EVO_ZONE=$z
		if ! guard; then
			term_close "cancelled: it would cut your SSH session" "$YE"
			return
		fi
		apply_change "zone $z target $t" 1
		;;
	stealth | blockall)
		need_write || return
		bin_of alf
		local v=on f=--setstealthmode
		[[ ${S_VAL[$GI]} == on ]] && v=off
		[[ $k == blockall ]] && f=--setblockall
		term_open "${S_LBL[$GI]} $v — macOS firewall"
		PLAN=()
		pl R "$BN" "$f" "$v"
		ev_clear
		[[ $k == blockall && $v == on ]] && EVO_POL=deny
		if ! guard; then
			term_close "cancelled: it would cut your SSH session" "$YE"
			return
		fi
		apply_change "${S_LBL[$GI]} $v" "$([[ $k == blockall ]] && printf 1 || printf 0)"
		;;
	persist) do_persist ;;
	rollback)
		term_open "Rollback timer"
		printf '  %s\n\n' "${S_VAL[$GI]}"
		if confirm_yes "  Keep the change and stop the timer? [y/N] "; then
			if un_disarm; then
				term_close "✔ kept — the undo timer is stopped" "$GR"
			else
				term_close "too late: the timer has already undone it" "$YE"
			fi
		else
			term_close "the timer is still running"
		fi
		;;
	bk:*)
		PICK=${k#bk:}
		toast "" ""
		BK=pending
		build_status
		build_list
		start_scan "showing $PICK"
		;;
	backup:*) do_restore "${k#backup:}" ;;
	guard)
		if ((NT_SSH)); then
			toast "changes that would block $NT_SSH_FROM → :$NT_SSH_PORT need the port typed back" "$MU"
		elif ((NT_SSH_IN)); then
			toast "you came in over SSH: changes that would close an sshd port need it typed back" "$MU"
		else
			toast "local session: the guard warns when sshd would become unreachable" "$MU"
		fi
		;;
	docker) toast "Enter on a port in EXPOSURE limits it, i adds a rule for the containers" "$MU" ;;
	gap6) toast "set the IPv6 policy and rules with ip6tables or nft; the firewall tool adds rules for both where it can" "$MU" ;;
	ipv6) toast "IPv6 rules follow IPV6= in /etc/default/ufw (edit it, then ufw reload)" "$MU" ;;
	pf) toast "pf is read only here: pfctl -sr shows its rules" "$MU" ;;
	*) do_view ;;
	esac
}

do_logging() {
	need_write || return
	local v=on
	[[ -n $LOGV && $LOGV != off ]] && v=off
	PLAN=()
	case $BK in
	ufw)
		bin_of ufw
		pl R "$BN" logging "$v"
		;;
	firewalld)
		bin_of firewall-cmd
		if [[ $v == on ]]; then pl R "$BN" --set-log-denied=all; else pl R "$BN" --set-log-denied=off; fi
		;;
	netsh)
		local e=enable
		[[ $v == off ]] && e=disable
		pl W netsh.exe advfirewall set allprofiles logging droppedconnections "$e"
		;;
	macos)
		bin_of alf
		pl R "$BN" --setloggingmode "$v"
		;;
	*)
		toast "nft / iptables log through rules: add a log rule by hand (v shows the ruleset)" "$YE"
		return
		;;
	esac
	term_open "Logging $v"
	ev_clear
	if [[ $BK == firewalld ]] && ! guard; then # it reloads
		term_close "cancelled: it would cut your SSH session" "$YE"
		return
	fi
	apply_change "logging $v" 0
}

do_persist() { # save the live nft / iptables rules for the next boot
	need_write || return
	PLAN=()
	case $BK in
	nft)
		bin_of nft
		shq "$BN"
		term_open "Save the rules for boot — nftables"
		printf '  %sThe live ruleset replaces /etc/nftables.conf (the old file is kept as .bak).%s\n' "$DI" "$R"
		# Checked first: a file that does not load means no firewall after a restart.
		pl R sh -c "t=/etc/nftables.conf.new; { echo '#!/usr/sbin/nft -f'; echo 'flush ruleset'; $SQ list ruleset; } > \$t && $SQ -c -f \$t || { rm -f \$t; echo 'nft cannot load its own listing again (rules made by iptables?): nothing was saved' >&2; exit 1; }; [ ! -f /etc/nftables.conf ] || cp -p /etc/nftables.conf /etc/nftables.conf.bak; cat \$t > /etc/nftables.conf && rm -f \$t"
		;;
	iptables)
		term_open "Save the rules for boot — iptables"
		if bin_of netfilter-persistent; then
			pl R "$BN" save
		else
			local s4="" s6=""
			bin_of iptables-save && shq "$BN" && s4=$SQ
			bin_of ip6tables-save && shq "$BN" && s6=$SQ
			pl R sh -c "mkdir -p /etc/iptables && $s4 > /etc/iptables/rules.v4${s6:+ && $s6 > /etc/iptables/rules.v6}"
			printf '  %sWritten to /etc/iptables/; install iptables-persistent (or your distro'"'"'s service) to load it at boot.%s\n' "$DI" "$R"
		fi
		;;
	*)
		toast "this firewall keeps its own rules across reboots" "$MU"
		return
		;;
	esac
	apply_change "rules saved for boot" 0
}

do_backup() { # B
	need_write || return
	local f
	[[ -n $EXT ]] || return
	bk_label
	term_open "Back up — $BKL" # first: mkdir, date and cygpath below are forks
	[[ -n $GATE ]] || mkdir -p "$BACKUP_DIR" 2>/dev/null || {
		printf '  %sCannot create %s%s\n' "$RE" "$BACKUP_DIR" "$R"
		term_close "cannot create $BACKUP_DIR" "$RE"
		return
	}
	stamp
	f="$BACKUP_DIR/$BK-$STAMP.$EXT"
	snap_text "$f" || {
		printf '  %sBackups are not supported here.%s\n' "$YE" "$R"
		term_close "backups are not supported here" "$YE"
		return
	}
	if run_shown as_root sh -c "$SNAP_T" && [[ -s $f ]]; then
		printf '  %sSaved %s%s\n' "$DI" "$f" "$R"
		term_close "✔ backup saved: ${f##*/}" "$GR"
	else
		[[ -n $GATE ]] || rm -f -- "$f"
		term_close "✖ backup failed" "$RE"
	fi
}

do_restore() { # [backup index] : U / Enter on a backup row
	need_write || return
	local k=${1:-}
	load_backups
	if [[ -z $k ]]; then
		if ((SHEET == 0)) && sel_gi && [[ ${S_KEY[$GI]} == backup:* ]]; then
			k=${S_KEY[$GI]#backup:}
		else
			local f tk=""
			for f in "$STATE_DIR"/rollback-*.token; do [[ -e $f ]] && tk=$f; done
			if [[ -n $tk && -f ${tk%.token}.dkr ]]; then local BK=dkuser EXT=dkr; fi
			if [[ -n $tk && -f ${tk%.token}.$EXT ]]; then
				snap_text "${tk%.token}.$EXT"
				UN_REST=$REST_T
				UN_TOKEN=$tk
				term_open "Undo now — rollback snapshot"
				if confirm_yes "  Restore the snapshot taken before the last change? [y/N] "; then
					if un_now; then term_close "rolled back" "$YE"; else term_close "✖ the undo failed" "$RE"; fi
				else
					term_close "cancelled"
				fi
				return
			fi
		fi
		k=0
	fi
	if ((${#K_FILE[@]} == 0)); then
		toast "no backups yet — B makes one" "$YE"
		return
	fi
	local f=${K_FILE[$k]}
	[[ -f $f ]] || return
	snap_text "$f" || return
	bk_label
	term_open "Restore — $BKL"
	printf '  backup: %s\n' "${f##*/}"
	printf '  %sEvery current rule is replaced by the backup.%s\n' "$YE" "$R"
	if ! ssh_ack; then
		printf '\n  cancelled — nothing changed.\n'
		term_close "restore cancelled" "$YE"
		return
	fi
	PLAN=()
	pl R sh -c "$REST_T"
	apply_change "restored ${f##*/}" 1
}

del_backup() { # index
	local f=${K_FILE[$1]}
	[[ -f $f ]] || return
	term_open "Delete a backup"
	printf '  %s\n\n' "$f"
	if confirm_yes "  Delete it? [y/N] " && gate "rm $f"; then
		rm -f -- "$f" "${f%.v4}.v6"
		term_close "✔ backup deleted" "$GR"
	else
		term_close "cancelled"
	fi
}

preset_check() {
	local x ok
	local -a parts=()
	n=${n//|/}
	n=${n// /-}
	[[ -n $n ]] || {
		form_bad n "a name is needed"
		return 1
	}
	IFS=';' read -r -a parts <<<"$r"
	ok=${#parts[@]}
	((ok > 0)) && for x in "${parts[@]}"; do
		trim_to x "$x"
		preset_rule "$x"
		case $PA in allow | deny | reject | limit) ;; *) ok=0 ;; esac
		case $PP in tcp | udp) ;; *) ok=0 ;; esac
		valid_ports "$PPORTS" || ok=0
		valid_src "$PS" || ok=0
	done
	((ok > 0)) && return 0
	form_bad r "each rule is <allow|deny|reject|limit> <tcp|udp> <ports> [from <source>]"
	return 1
}

do_new_preset() {
	local n d r
	term_open "New preset"
	form_new
	form_note 'Rules: "allow tcp 80,443", "deny udp 53 from 10.0.0.0/8", ";" between rules.'
	form_add n name text
	form_add d description text
	form_add r rules text
	form_run Save preset_check || {
		term_close "cancelled"
		return
	}
	gate "add preset $n to $PRESETS_FILE" || {
		term_close
		return
	}
	printf '%s|%s|%s\n' "$n" "${d//|/}" "${r//|/}" >>"$PRESETS_FILE" || {
		term_close "could not write $PRESETS_FILE" "$RE"
		return
	}
	load_presets
	term_close "✔ preset $n saved" "$GR"
}

del_preset() {
	sel_gi || return
	local i=$GI line tmp n
	((PR_OWN[i])) || {
		toast "built-in presets cannot be deleted" "$YE"
		return
	}
	term_open "Delete preset — ${PR_NAME[$i]}"
	if ! { confirm_yes "  Delete it from presets.conf? [y/N] " && gate "delete preset ${PR_NAME[$i]}"; }; then
		term_close "cancelled"
		return
	fi
	tmp="$PRESETS_FILE.tmp.$$"
	while IFS= read -r line || [[ -n $line ]]; do
		n=${line%%|*}
		[[ ${line%$'\r'} != "" && $n == "${PR_NAME[$i]}" ]] && continue
		printf '%s\n' "$line"
	done <"$PRESETS_FILE" >"$tmp" && mv -f -- "$tmp" "$PRESETS_FILE"
	load_presets
	term_close "✔ preset deleted" "$GR"
}

do_apply_preset() { # Enter on PRESETS
	need_write || return
	need_rules || return
	sel_gi || return
	local i=$GI r n=0 deny=0 ack=0 F_ACT F_DIR=in F_PROTO F_PORTS F_SRC
	local -a parts
	bk_label
	term_open "Apply preset ${PR_NAME[$i]} — $BKL"
	printf '  %s\n\n' "${PR_DESC[$i]}"
	PLAN=()
	IFS=';' read -r -a parts <<<"${PR_RULES[$i]}"
	for r in "${parts[@]}"; do
		trim_to r "$r"
		[[ -n $r ]] || continue
		preset_rule "$r"
		if rule_present "$PA" "$PP" "$PPORTS" "$PS"; then
			printf '  %s✔ %s %s/%s already there%s\n' "$GR" "$PA" "$PPORTS" "$PP" "$R"
			continue
		fi
		local act=$PA
		[[ $act == limit && $BK != ufw ]] && act=allow
		if [[ $act == deny || $act == reject ]]; then
			deny=1
			# Each deny against today's rules; one typed port covers the preset.
			if ((! ack)); then
				F_ACT=$act F_PROTO=$PP F_PORTS=$PPORTS F_SRC=$PS
				deny_model
				if ! guard; then
					ev_clear
					printf '\n  cancelled — nothing changed.\n'
					term_close "cancelled: it would cut your SSH session" "$YE"
					return
				fi
				[[ -n $GUARD_NOTE ]] && ack=1
			fi
		fi
		dk_warn "$PPORTS" "$PP"
		if ! plan_add "$act" in "$PP" "$PPORTS" "$PS" "preset ${PR_NAME[$i]}"; then
			printf '  %s%s%s\n' "$YE" "$MSG" "$R"
			term_close "$MSG" "$YE"
			return
		fi
		n=$((n + 1))
	done
	if ((n == 0)); then
		term_close "${PR_NAME[$i]}: everything is already in place" "$GR"
		return
	fi
	ev_clear
	if [[ $BK == firewalld ]] && ((! deny)) && ! guard; then # it reloads
		term_close "cancelled: it would cut your SSH session" "$YE"
		return
	fi
	apply_change "preset ${PR_NAME[$i]} applied" "$deny"
}

do_expo_enter() { # Enter on EXPOSURE: allow / deny this port
	need_write || return
	need_rules || return
	sel_gi || return
	local i=$GI a s pr=${E_PROTO[$GI]}
	if [[ -n ${E_DK[$i]} ]]; then
		dk_expo_enter "$i"
		return
	fi
	[[ $pr == tcp || $pr == udp ]] || pr=tcp
	if [[ $BK == macos ]]; then
		toast "the macOS firewall works per app: RULES sheet, i adds one" "$YE"
		return
	fi
	term_open "Port ${E_PORT[$i]}/$pr — ${E_NAME[$i]}"
	printf '  %s\n\n' "${E_WHY[$i]}"
	ask a "  (a)llow from anywhere · allow from a (s)ource · (d)eny · (c)ancel " c
	case $a in
	[aA]*) s=any act=allow ;;
	[sS]*)
		ask s "  source (address or network) "
		valid_src "$s" || {
			term_close "cancelled: not an address" "$YE"
			return
		}
		act=allow
		;;
	[dD]*) s=any act=deny ;;
	*)
		term_close "cancelled"
		return
		;;
	esac
	F_ACT=$act F_DIR=in F_PROTO=$pr F_PORTS=${E_PORT[$i]} F_SRC=$s F_CMT=""
	[[ $BK == netsh ]] && F_CMT="cli-toolbox ${E_PORT[$i]}/$pr"
	PLAN=()
	if ! plan_rule; then
		term_close "${MSG:-not supported}" "$YE"
		return
	fi
	deny_model
	if ! guard; then
		ev_clear
		term_close "cancelled: it would cut your SSH session" "$YE"
		return
	fi
	ev_clear
	apply_change "port ${E_PORT[$i]} $act" "$([[ $act == deny ]] && printf 1 || printf 0)"
}

raw_status() { # stdout: the backend's own full listing
	case $BK in
	ufw)
		bin_of ufw
		as_root "$BN" status verbose
		printf '\n'
		as_root "$BN" show added
		;;
	firewalld)
		bin_of firewall-cmd
		as_root "$BN" --list-all-zones
		;;
	nft)
		bin_of nft
		as_root "$BN" -a list ruleset
		;;
	iptables)
		bin_of iptables
		as_root "$BN" -S
		bin_of ip6tables && {
			printf '\n# IPv6\n'
			as_root "$BN" -S
		}
		;;
	netsh)
		nt_nopc netsh.exe advfirewall show allprofiles
		;;
	macos)
		bin_of alf
		"$BN" --getglobalstate
		"$BN" --getstealthmode
		"$BN" --getblockall
		"$BN" --listapps
		;;
	esac
}

do_view() { # v
	need_bk || return
	action_busy && return
	case $SHEET in
	1)
		sel_gi || return
		local i=$GI
		rule_label "$i"
		term_open "Rule — $RL"
		rule_view() {
			printf '  %s\n\n' "${U_RAW[$i]}"
			if [[ ${U_DIR[$i]} == docker ]]; then
				[[ -z $DK_IPT ]] || as_root "$DK_IPT" -v -S DOCKER-USER
				if [[ -n $DK_IPT6 ]]; then
					printf '\n# IPv6\n'
					as_root "$DK_IPT6" -v -S DOCKER-USER
				fi
				return
			fi
			case $BK in
			netsh) nt_nopc netsh.exe advfirewall firewall show rule "name=${U_ID[$i]}" verbose ;;
			nft)
				local -a w
				read -r -a w <<<"${U_GRP[$i]}"
				bin_of nft
				as_root "$BN" -a list chain "${w[@]}"
				;;
			*) raw_status ;;
			esac
		}
		page rule_view
		term_close
		;;
	2)
		sel_gi || return
		local x=${E_LI[$GI]} p
		((x >= 0)) || {
			toast "$([[ -n ${E_DK[$GI]} ]] && printf 'Docker forwards it: no program of this machine listens' || printf 'nothing listens on this port')" "$YE"
			return
		}
		p=${X_PID[$x]}
		[[ -n $p ]] || {
			toast "the owner is not visible (S rescans as root)" "$YE"
			return
		}
		term_open "Process $p — ${X_NAME[$x]}"
		if fw_win; then
			nt_nopc tasklist.exe /V /FI "PID eq $p"
		else
			ps -o pid,user,etime,args -p "$p" 2>/dev/null || ps -p "$p"
		fi
		term_close
		;;
	*)
		bk_label
		term_open "Raw status — $BKL"
		page raw_status
		term_close
		;;
	esac
}

fw_logfile() { # file : in the viewer, f follows live
	PB_FOLLOW=(r_root "$1" tail -n 50 -f "$1")
	page_file "$1" end
}

fw_journal() { # extra filters : the kernel's journal in the viewer
	PB_FOLLOW=(as_root journalctl --no-pager -n 50 -f -k "$@")
	page_journal as_root journalctl --no-pager -q -o short-iso -k "$@"
}

do_log() { # L : the whole firewall log, opened at its newest lines
	need_bk || return
	action_busy && return
	bk_label
	term_open "Firewall log — $BKL"
	local f
	case $BK in
	ufw)
		if [[ -e /var/log/ufw.log ]]; then
			fw_logfile /var/log/ufw.log
		elif command -v journalctl >/dev/null 2>&1; then
			fw_journal -g UFW
		else
			printf '  no /var/log/ufw.log and no journal — is logging on (Enter on Logging)?\n'
		fi
		;;
	firewalld | nft | iptables)
		if command -v journalctl >/dev/null 2>&1; then
			fw_journal
		elif [[ -e /var/log/kern.log ]]; then
			fw_logfile /var/log/kern.log
		elif [[ -e /var/log/messages ]]; then
			fw_logfile /var/log/messages
		else
			printf '  no kernel log found (journalctl, kern.log, messages).\n'
		fi
		;;
	netsh)
		f="${SYSTEMROOT:-C:/Windows}/System32/LogFiles/Firewall/pfirewall.log"
		f=${f//\\//}
		if [[ -r $f ]]; then
			fw_logfile "$f"
		else
			printf '  %s is not readable.\n  Turn logging on (Enter on Logging) and use an elevated Git Bash.\n' "$f"
		fi
		;;
	macos)
		run_read log stream --style syslog --predicate 'process == "socketfilterfw"'
		;;
	esac
	term_close
}

do_switch() { # X : the next backend present on this host
	need_bk || return
	action_busy && return
	local b first="" next="" seen=0
	for b in $AVAIL; do
		[[ -z $first ]] && first=$b
		((seen)) && [[ -z $next ]] && next=$b
		[[ $b == "$BK" ]] && seen=1
	done
	[[ -n $next ]] || next=$first
	if [[ -z $next || $next == "$BK" ]]; then
		toast "only $BK is installed here" "$MU"
		return
	fi
	PICK=$next
	start_scan "showing $next"
}

do_sudo() { # S : rescan as root
	if fw_win; then
		toast "Windows: start Git Bash with Run as administrator to make changes" "$MU"
		return
	fi
	if [[ ${EUID:-1} == 0 ]]; then
		toast "already root" "$MU"
		return
	fi
	command -v sudo >/dev/null 2>&1 || {
		toast "sudo is not installed" "$RE"
		return
	}
	action_busy && return
	term_open "Rescan as root"
	printf '  %s$ sudo -v%s\n\n' "$DI" "$R"
	if sudo -v; then
		SUDO_SCAN=1
		term_close "rescanning as root…" "$GR"
	else
		term_close "sudo failed" "$RE"
	fi
}

do_all() { # p
	SHOW_ALL=$((1 - SHOW_ALL))
	build_list
	if ((SHOW_ALL)); then toast "showing every rule" "$MU"; else toast "showing inbound / main rules" "$MU"; fi
}

activate() { # Enter / o / second click
	if [[ $BK == none ]]; then
		start_scan
		return
	fi
	[[ $BK == pending ]] && return
	if ! sel_gi; then
		if ((SHEET == 3)); then do_add; else start_scan "refreshed"; fi
		return
	fi
	case $SHEET in
	0) status_enter ;;
	1) do_view ;;
	2) do_expo_enter ;;
	3) do_apply_preset ;;
	esac
}

handle_ev() {
	EV="${1:-$EV}"
	local rc=0
	sheet_ev || rc=$?
	((rc == 1)) && return 1
	((rc == 2)) && case "$EV" in
	KEY:i) do_add ;;
	KEY:d) do_delete ;;
	KEY:e) do_edit ;;
	KEY:t) do_toggle ;;
	KEY:v) do_view ;;
	KEY:L) do_log ;;
	KEY:B) do_backup ;;
	KEY:U) do_restore ;;
	KEY:X) do_switch ;;
	KEY:S) do_sudo ;;
	KEY:p) do_all ;;
	KEY:K) do_move -1 ;;
	KEY:J) do_move 1 ;;
	KEY:r)
		action_busy || {
			toast "" ""
			start_scan "refreshed"
		}
		;;
	esac
	return 0
}

# --- Non-interactive tables (no library needed; exposure needs lib/ports.sh) --
cli_verb() { # verb port[/proto] [from] : (act_cli, lib/tui.sh)
	local v=$1 port=${2:-} proto="" src=${3:-any} i gi=-1 f
	if [[ $v == keep ]]; then # the undo timer of an earlier call
		for f in "$STATE_DIR"/rollback-*.token; do [[ -e $f ]] && gi=0; done
		if ((gi < 0)); then
			cli_bad "no undo timer is running: nothing to keep, or it already undid the change"
		elif UN_TOKEN="" && un_disarm; then
			toast "✔ kept: the undo timer is stopped" "$GR"
			cli_done 0
		elif [[ -z $GATE ]]; then
			toast "✖ too late: the timer has already undone it" "$RE"
			cli_done 1
		fi
		return
	fi
	[[ $port == */* ]] && proto=${port##*/} port=${port%/*}
	port=${port//:/-}
	case $proto in "" | tcp | udp | any) ;; *)
		cli_bad "the protocol is tcp, udp or any, not \"$proto\""
		return
		;;
	esac
	if [[ $port != any ]] && ! valid_ports "$port"; then
		cli_bad "\"$port\" is not a port, a list or a range"
		return
	fi
	valid_src "$src" || {
		cli_bad "\"$src\" is not an address or a network"
		return
	}
	# A second change would snapshot the first one, and its undo would bring that
	# back after the first undo: a lockout for good.
	if [[ -z $GATE ]]; then
		for f in "$STATE_DIR"/rollback-*.token; do
			[[ -e $f ]] || continue
			cli_bad "an earlier change still waits for its undo timer: run \"toolbox firewall keep\" first, or let it be undone"
			return
		done
	fi
	nt_ssh_session
	load_presets
	scan_apply <<EOF
$(scan_job)
EOF
	SHEET=1
	rebuild
	need_write && need_rules || return
	if [[ $BK == macos ]]; then
		cli_bad "the macOS firewall knows applications, not ports"
	elif [[ $v != delete ]]; then
		add_body "$v" in "${proto:-tcp}" "$port" "$src" ""
	else cli_delete; fi
}

cli_delete() { # cli_verb's port, proto, src : the one rule they name (and its IPv6 twin)
	local i a=-1 b=-1 n4=0 n6=0 one=${src%/32} s
	one=${one%/128} # one address is listed with or without its /32
	if [[ $port == any ]]; then
		if any_src "$src"; then
			cli_bad "delete any needs an address: a rule for every port and every source is deleted in the tool"
			return
		fi
		port="" proto=${proto:-any}
	fi
	proto=${proto:-tcp}
	for ((i = 0; i < ${#U_ID[@]}; i++)); do
		[[ ${U_DIR[$i]} == in && ${U_PORTS[$i]//:/-} == "$port" ]] && ((! U_CATCH[i])) || continue
		# Rules for one interface or a connection state are more than a port.
		[[ -z ${U_IF[$i]} && ${U_PROTO[$i]} == "$proto" ]] || continue
		s=${U_SRC[$i]%/32}
		if any_src "$src"; then any_src "$s" || continue; else [[ ${s%/128} == "$one" ]] || continue; fi
		if [[ ${U_V6[$i]} == 1 ]]; then b=$i n6=$((n6 + 1)); else a=$i n4=$((n4 + 1)); fi
	done
	if ((n4 > 1 || n6 > 1)); then
		cli_bad "$((n4 > n6 ? n4 : n6)) rules match: use the tool"
		return
	elif ((n4 + n6 == 0)); then
		cli_bad "no incoming rule for ${port:-any}/$proto$(any_src "$src" || printf ' from %s' "$src") (see --list)"
		return
	fi
	DEL_TWIN=-1
	if ((a < 0)); then
		a=$b
	elif ((b >= 0)) && [[ $BK != ufw && $BK != netsh ]]; then # ufw deletes both by itself
		DEL_TWIN=$b
		# The guard looks at the rule that carries this session.
		[[ ${NT_SSH_FROM:-} == *:* ]] && DEL_TWIN=$a a=$b
	fi
	SHOW_ALL=1
	QUERY=""
	build_list
	cli_sel "$a" && do_delete
	DEL_TWIN=-1
}

tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local i v
	if [[ -z ${_CHECK_LIB_LOADED:-} ]]; then
		printf 'firewall: --check needs lib/check.sh from the toolbox\n' >&2
		return 3
	fi
	ck_begin firewall "$@" || return "$CK_RC"
	scan_apply <<EOF
$(scan_job)
EOF
	load_presets
	build_flags
	[[ -n ${_PT_LIB_LOADED:-} ]] && build_expo
	build_status
	if [[ $BK == none ]]; then
		ck_add unknown - "${BK_NOTE:-no firewall tool found}"
	elif ((NEED_ROOT)); then
		ck_add unknown - "the rules can only be read as root"
	else
		case $FW_ON in
		on | always) ck_add ok firewall "$FW_ON" ;;
		off) ck_add crit firewall "is off" ;;
		partial) ck_add warn firewall "is on for some networks only" ;;
		*) ck_add unknown firewall "state unknown" ;;
		esac
		for ((i = 0; i < ${#E_PORT[@]}; i++)); do
			if [[ ${E_VERD[$i]} == unknown && ${E_CODE[$i]} == r ]]; then
				ck_add unknown "${E_PORT[$i]}/${E_PROTO[$i]}" "${E_NAME[$i]}: ${E_WHY[$i]}"
				continue
			fi
			[[ ${E_VERD[$i]} == exposed || ${E_VERD[$i]} == bypass ]] || continue
			ck_add warn "${E_PORT[$i]}/${E_PROTO[$i]}" "${E_NAME[$i]} is reachable: ${E_WHY[$i]}"
		done
		[[ $DK_ST != unknown ]] || ck_add unknown docker "$DK_NOTE"
		case $GAP6 in
		1) ck_add warn ipv6 "IPv4 is filtered, IPv6 lets everything in that no rule names" ;;
		2) ck_add unknown ipv6 "ip6tables is missing or cannot be read, and this machine has IPv6 addresses" ;;
		esac
		for ((i = 0; i < ${#U_ID[@]}; i++)); do
			rule_label "$i"
			[[ ${U_PAR[$i]} != open || $GAP6 == 1 ]] || ck_add warn ipv6 "${U_ACT[$i]} $RL stops one IP version only: the port is open over the other"
			[[ -n ${U_SHD[$i]} ]] || continue
			case ${U_ACT[$i]}/${U_ACT[${U_SHD[$i]}]} in deny/allow | deny/limit | reject/allow | reject/limit)
				v=$RL
				rule_label "${U_SHD[$i]}"
				ck_add warn order "${U_ACT[$i]} $v never works: ${U_ACT[${U_SHD[$i]}]} $RL comes first"
				;;
			esac
		done
	fi
	ck_end
}

print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i st
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'firewall: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	scan_apply <<EOF
$(scan_job)
EOF
	load_presets
	build_flags
	[[ -n ${_PT_LIB_LOADED:-} ]] && build_expo
	build_status
	build_presets
	js_open firewall
	js_val backend "$BK" state "$FW_ON" incoming "$POL_IN" outgoing "$POL_OUT" note "$BK_NOTE" needs_root? "$((NEED_ROOT ? 1 : 0))" \
		docker "$DK_ST" docker_note "$DK_NOTE"
	if [[ $BK == none ]]; then
		js_close
		return 1
	fi
	js_table rules # every rule, not only the ones the list shows
	for ((i = 0; i < ${#U_ID[@]}; i++)); do
		st=${U_SHD[$i]}
		[[ -z $st ]] || st=${U_ID[$st]}
		js_row id "${U_ID[$i]}" action "${U_ACT[$i]}" direction "${U_DIR[$i]}" proto "${U_PROTO[$i]}" \
			ports "${U_PORTS[$i]:-any}" source "${U_SRC[$i]}" interface "${U_IF[$i]}" comment "${U_CMT[$i]}" \
			catch_all? "$((U_CATCH[i] ? 1 : 0))" conditional? "$((U_UNK[i] ? 1 : 0))" \
			packets# "${U_CNT[$i]}" shadowed_by "$st" other_ip_version "${U_PAR[$i]}"
	done
	js_table exposure
	for ((i = 0; i < ${#E_PORT[@]}; i++)); do
		js_row port# "${E_PORT[$i]}" proto "${E_PROTO[$i]}" process "${E_NAME[$i]}" verdict "${E_VERD[$i]}" why "${E_WHY[$i]}" \
			docker? "$([[ -n ${E_DK[$i]} ]] && printf 1 || printf 0)"
	done
	js_table docker_ports
	for ((i = 0; i < ${#D_PORT[@]}; i++)); do
		js_row port# "${D_PORT[$i]}" proto "${D_PROTO[$i]}" address "${D_IP[$i]}" ip_version# "${D_FAM[$i]}" container "${D_NAME[$i]}" \
			container_address "${D_CIP[$i]}" container_port# "${D_CPORT[$i]}" docker_user "${D_VERD[$i]}" only_from "${D_SRC[$i]}"
	done
	js_table presets
	for ((i = 0; i < ${#PR_NAME[@]}; i++)); do
		js_row name "${PR_NAME[$i]}" rules "${PR_RULES[$i]}" present# "${PR_HAVE[$i]}" total# "${PR_TOT[$i]}"
	done
	js_close
}

print_plain() {
	local i n
	scan_apply <<EOF
$(scan_job)
EOF
	load_presets
	build_flags
	[[ -n ${_PT_LIB_LOADED:-} ]] && build_expo
	build_status
	build_presets
	bk_label
	printf '\n  %s %s\n' "FIREWALL MANAGER" "$TOOLBOX_VERSION"
	if [[ $BK == none ]]; then
		printf '  %s\n\n' "${BK_NOTE:-no firewall tool found}"
		return 1
	fi
	printf '  %s · %s · incoming %s · outgoing %s%s\n' "$BKL" "${FW_ON:-?}" "${POL_IN:-?}" "${POL_OUT:-?}" "${AVAIL:+ · installed: $AVAIL}"
	[[ -n $BK_NOTE ]] && printf '  note: %s\n' "$BK_NOTE"
	printf '\n  STATUS\n'
	for ((i = 0; i < ${#S_KEY[@]}; i++)); do
		printf '  %-22s %s\n' "${S_LBL[$i]}" "${S_VAL[$i]}"
	done
	printf '\n  RULES%s\n' "$([[ $BK == netsh ]] && printf ' (enabled, inbound)')"
	printf '  %-7s %-4s %-6s %-14s %-20s %s\n' ACTION DIR PROTO PORTS FROM "NOTE / NAME"
	n=0
	for ((i = 0; i < ${#U_ID[@]}; i++)); do
		rule_shown "$i" || continue
		n=$((n + 1))
		local nt=${U_CMT[$i]} pp=${U_PORTS[$i]:-any} sr=${U_SRC[$i]}
		[[ $BK == netsh ]] && nt=${U_ID[$i]}
		((${#pp} > 14)) && pp="${pp:0:13}~"
		((${#sr} > 20)) && sr="${sr:0:19}~"
		((U_CATCH[i])) && nt="(everything else)"
		[[ ${U_IF[$i]} == ct ]] && nt="(connection state)"
		case ${U_IF[$i]} in "" | ct | "ct new") ;; *) nt+="${nt:+ · }on ${U_IF[$i]#ct }" ;; esac
		((U_UNK[i])) && nt+="${nt:+ · }with conditions"
		rule_notes "$i"
		[[ ${U_CNT[$i]} != 0 ]] || RN+="${RN:+, }never matched"
		[[ -z $RN ]] || nt+="${nt:+ · }$RN"
		printf '  %-7s %-4s %-6s %-14s %-20s %s\n' "${U_ACT[$i]}" "${U_DIR[$i]}" "${U_PROTO[$i]}" "$pp" "$sr" "$nt"
	done
	((n)) || printf '  (none%s)\n' "$([[ $NEED_ROOT == 1 ]] && printf ' read: needs root')"
	if [[ -n ${_PT_LIB_LOADED:-} ]]; then
		printf '\n  EXPOSURE (listening ports × rules)\n'
		printf '  %-6s %-5s %-22s %-11s %s\n' PORT PROTO PROCESS VERDICT WHY
		for ((i = 0; i < ${#E_PORT[@]}; i++)); do
			n=${E_NAME[$i]}
			((${#n} > 22)) && n="${n:0:21}~"
			printf '  %-6s %-5s %-22s %-11s %s\n' "${E_PORT[$i]}" "${E_PROTO[$i]}" "$n" "${E_VERD[$i]}" "${E_WHY[$i]}"
		done
	else
		printf '\n  EXPOSURE: needs lib/ports.sh from the toolbox (skipped).\n'
	fi
	printf '\n  PRESETS\n'
	for ((i = 0; i < ${#PR_NAME[@]}; i++)); do
		local st="-"
		((PR_HAVE[i] == PR_TOT[i] && PR_TOT[i] > 0)) && st=applied
		((PR_HAVE[i] > 0 && PR_HAVE[i] < PR_TOT[i])) && st=partial
		printf '  %-10s %-8s %s\n' "${PR_NAME[$i]}" "$st" "${PR_RULES[$i]}"
	done
	printf '\n  %s\n\n' "Run ./cli.sh firewall in a terminal for the interactive UI."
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
		printf 'firewall: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'firewall: the TUI needs the toolbox root (lib/ two levels up).\n' >&2
		printf 'firewall: ./cli.sh firewall --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="FIREWALL MANAGER"
	TUI_DWG="FWL-011"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	pick_sudo
	nt_ssh_session
	load_presets

	init_term
	refresh_size
	trap 'bg_cleanup; restore_term' EXIT
	trap on_signal INT TERM HUP
	printf '\e[2J\e[H'
	rebuild
	start_scan

	sheet_loop

	bg_cleanup
	leave_term
	((HOSTED)) || printf '\n  %sBye.%s\n\n' "$A" "$R"
	exit "$EXIT_RC"
}

nt_ssh_session
load_presets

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
			act_cli firewall "$@"
			exit $?
		fi
		printf 'firewall: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
